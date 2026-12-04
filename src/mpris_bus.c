#include "mpris_bus.h"
#include <string.h>
#include <errno.h>

#define PATH "/org/mpris/MediaPlayer2"
#define ROOT "org.mpris.MediaPlayer2"
#define PLAYER ROOT ".Player"
#define TRY(x) do { int r_ = (x); if (r_ < 0) return r_; } while (0)

static int entry(sd_bus_message *m, const char *key, const char *sig, const void *value) {
    TRY(sd_bus_message_open_container(m, 'e', "sv"));
    TRY(sd_bus_message_append(m, "s", key));
    TRY(sd_bus_message_open_container(m, 'v', sig));
    if (!strcmp(sig, "as")) {
        TRY(sd_bus_message_open_container(m, 'a', "s"));
        TRY(sd_bus_message_append(m, "s", (const char *)value));
        TRY(sd_bus_message_close_container(m));
    } else {
        /* sd-bus expects the NUL-terminated string itself for 's'/'o',
         * not the address of a char* variable. For 'x', value points
         * to the numeric scalar. */
        TRY(sd_bus_message_append_basic(m, sig[0], value));
    }
    TRY(sd_bus_message_close_container(m));
    return sd_bus_message_close_container(m);
}

static int property(sd_bus *bus, const char *path, const char *interface,
                    const char *name, sd_bus_message *reply, void *userdata, sd_bus_error *error) {
    (void)bus; (void)path; (void)interface; (void)error;
    struct media_service *service = userdata;
    struct media_snapshot s = {0};
    service->snapshot(service->context, &s);
#define IS(n) (!strcmp(name, n))
    if (IS("Identity")) return sd_bus_message_append(reply, "s", s.identity);
    if (IS("DesktopEntry")) return sd_bus_message_append(reply, "s", s.desktop);
    if (IS("SupportedUriSchemes") || IS("SupportedMimeTypes")) return sd_bus_message_append(reply, "as", 0);
    if (IS("PlaybackStatus")) return sd_bus_message_append(reply, "s", s.playing ? "Playing" : "Paused");
    if (IS("Position")) return sd_bus_message_append(reply, "x", s.position);
    if (IS("Rate")) return sd_bus_message_append(reply, "d", s.rate);
    if (IS("MinimumRate")) return sd_bus_message_append(reply, "d", 0.25);
    if (IS("MaximumRate")) return sd_bus_message_append(reply, "d", 4.0);
    if (IS("Volume")) return sd_bus_message_append(reply, "d", 1.0);
    if (IS("Metadata")) {
        TRY(sd_bus_message_open_container(reply, 'a', "{sv}"));
        TRY(entry(reply, "mpris:trackid", "o", s.track));
        TRY(entry(reply, "xesam:title", "s", s.title));
        TRY(entry(reply, "xesam:url", "s", s.url));
        if (*s.artist) TRY(entry(reply, "xesam:artist", "as", s.artist));
        if (*s.album) TRY(entry(reply, "xesam:album", "s", s.album));
        if (*s.art) TRY(entry(reply, "mpris:artUrl", "s", s.art));
        if (s.duration > 0) TRY(entry(reply, "mpris:length", "x", &s.duration));
        return sd_bus_message_close_container(reply);
    }
    int value = IS("CanRaise") || IS("CanPlay") || IS("CanPause") || IS("CanControl");
    if (IS("CanGoNext")) value = s.next;
    if (IS("CanGoPrevious")) value = s.previous;
    if (IS("CanSeek")) value = s.seekable;
    return sd_bus_message_append(reply, "b", value);
#undef IS
}

static int volume_set(sd_bus *bus, const char *path, const char *interface,
                      const char *name, sd_bus_message *value, void *userdata, sd_bus_error *error) {
    (void)bus; (void)path; (void)interface; (void)name; (void)userdata; (void)error;
    double volume;
    return sd_bus_message_read(value, "d", &volume);
}

static int method(sd_bus_message *m, void *userdata, sd_bus_error *error) {
    (void)error;
    struct media_service *service = userdata;
    const char *member = sd_bus_message_get_member(m), *cmd = NULL;
    double to = 0;
    if (!strcmp(member, "Raise")) cmd = "raise";
    else if (!strcmp(member, "Play")) cmd = "play";
    else if (!strcmp(member, "Pause")) cmd = "pause";
    else if (!strcmp(member, "PlayPause")) cmd = "playpause";
    else if (!strcmp(member, "Stop")) cmd = "stop";
    else if (!strcmp(member, "Next")) cmd = "next";
    else if (!strcmp(member, "Previous")) cmd = "prev";
    else if (!strcmp(member, "Seek") || !strcmp(member, "SetPosition")) {
        struct media_snapshot s = {0};
        service->snapshot(service->context, &s);
        int64_t pos;
        if (!strcmp(member, "Seek")) {
            TRY(sd_bus_message_read(m, "x", &pos));
            to = ((double)s.position + (double)pos) / 1e6;
            if (to < 0) to = 0;
            cmd = "seek";
        } else {
            const char *track;
            TRY(sd_bus_message_read(m, "ox", &track, &pos));
            if (pos >= 0 && !strcmp(track, s.track)) {
                to = (double)pos / 1e6;
                cmd = "seek";
            }
        }
    }
    if (cmd) TRY(service->command(service->context, cmd, to));
    return sd_bus_reply_method_return(m, "");
}

#define PROP(n,s,f) SD_BUS_PROPERTY(n,s,property,0,f)
#define CONST SD_BUS_VTABLE_PROPERTY_CONST
#define CHANGE SD_BUS_VTABLE_PROPERTY_EMITS_CHANGE
#define METHOD(n,s) SD_BUS_METHOD(n,s,"",method,SD_BUS_VTABLE_UNPRIVILEGED)
static const sd_bus_vtable root[] = {
    SD_BUS_VTABLE_START(0),
    METHOD("Raise",""), METHOD("Quit",""),
    PROP("CanQuit","b",CONST), PROP("CanRaise","b",CONST),
    PROP("HasTrackList","b",CONST), PROP("Identity","s",CONST),
    PROP("DesktopEntry","s",CONST), PROP("SupportedUriSchemes","as",CONST),
    PROP("SupportedMimeTypes","as",CONST),
    SD_BUS_VTABLE_END
};
static const sd_bus_vtable player[] = {
    SD_BUS_VTABLE_START(0),
    METHOD("Next",""), METHOD("Previous",""), METHOD("Pause",""),
    METHOD("PlayPause",""), METHOD("Stop",""), METHOD("Play",""),
    METHOD("Seek","x"), METHOD("SetPosition","ox"), METHOD("OpenUri","s"),
    PROP("PlaybackStatus","s",CHANGE), PROP("Metadata","a{sv}",CHANGE),
    PROP("Position","x",0), PROP("Rate","d",CHANGE),
    PROP("MinimumRate","d",CONST), PROP("MaximumRate","d",CONST),
    SD_BUS_WRITABLE_PROPERTY("Volume","d",property,volume_set,0,0),
    PROP("CanGoNext","b",CHANGE), PROP("CanGoPrevious","b",CHANGE),
    PROP("CanPlay","b",CONST), PROP("CanPause","b",CONST),
    PROP("CanSeek","b",CHANGE), PROP("CanControl","b",CONST),
    SD_BUS_SIGNAL("Seeked","x",0),
    SD_BUS_VTABLE_END
};

int media_open(struct media_service *s, const char *name) {
    int r = sd_bus_open_user(&s->bus);
    if (r < 0) goto fail;
    r = sd_bus_add_object_vtable(s->bus, NULL, PATH, ROOT, root, s);
    if (r < 0) goto fail;
    r = sd_bus_add_object_vtable(s->bus, NULL, PATH, PLAYER, player, s);
    if (r < 0) goto fail;
    r = sd_bus_request_name(s->bus, name, 0);
    if (r < 0) goto fail;
    return 0;
fail:
    media_close(s);
    return r;
}

void media_close(struct media_service *s) {
    s->bus = sd_bus_close_unref(s->bus);
}

#include <poll.h>
#include <time.h>
#include <unistd.h>
#include <limits.h>
#include <sys/random.h>
#include <signal.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>

int report_error(const char *name) {
    return fprintf(stderr, "rediwm native host: %s\n", name);
}

/* Single-threaded bounded output queue. Never block a D-Bus callback. */
static unsigned char output[65536];
static unsigned output_start, output_end;

static int flush_output(void) {
    while (output_start < output_end) {
        ssize_t n = write(1, output + output_start, output_end - output_start);
        if (n < 0 && errno == EINTR) continue;
        if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) return 0;
        if (n <= 0) return n < 0 ? -errno : -EIO;
        output_start += n;
    }
    output_start = output_end = 0;
    return 0;
}

uint64_t media_now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint64_t)t.tv_sec * 1000000 + t.tv_nsec / 1000;
}

/* Browser-provided native hosts normally have the browser as their parent.
 * The override makes standalone tests deterministic. Sanitize both sources
 * because the result becomes a D-Bus name component and an object path. */
static char browser[41] = "firefox";

static void detect_browser(void) {
    const char *name = getenv("REDIWM_MEDIA_BROWSER");
    char parent_name[64] = {0};
    if (!name || !*name) {
        char path[64];
        snprintf(path, sizeof(path), "/proc/%ld/comm", (long)getppid());
        FILE *f = fopen(path, "r");
        if (f) {
            if (fgets(parent_name, sizeof(parent_name), f))
                name = parent_name;
            fclose(f);
        }
    }
    if (!name || !*name) return;
    size_t len = strcspn(name, "\r\n");
    if (len >= 4 && !strncmp(name + len - 4, "-bin", 4)) len -= 4;
    size_t used = 0;
    for (size_t i = 0; i < len && used < sizeof(browser) - 1; ++i) {
        unsigned char ch = (unsigned char)name[i];
        if (ch >= 'A' && ch <= 'Z') ch += 'a' - 'A';
        browser[used++] = (ch >= 'a' && ch <= 'z') ||
                          (ch >= '0' && ch <= '9') || ch == '_' ? ch : '_';
    }
    if (!used) return;
    browser[used] = '\0';
    if (browser[0] >= '0' && browser[0] <= '9') browser[0] = 'b';
}

const char *media_browser(void) { return browser; }

int media_init(uint64_t *nonce) {
    detect_browser();
    signal(SIGPIPE, SIG_IGN);
    int flags = fcntl(1, F_GETFL);
    if (flags < 0 || fcntl(1, F_SETFL, flags | O_NONBLOCK) < 0) return -errno;
    return getrandom(nonce, sizeof(*nonce), 0) == sizeof(*nonce) ? 0 : -EIO;
}

int media_poll(struct media_service **services, unsigned count, unsigned *failed_index) {
    struct pollfd fds[258] = {{.fd = 0, .events = POLLIN}};
    if (count > 256 || (count && !failed_index)) return -EINVAL;
    uint64_t deadline = UINT64_MAX;
    for (unsigned i = 0; i < count; ++i) {
        sd_bus *bus = services[i]->bus;
        int r = sd_bus_process(bus, NULL);
        if (r < 0) { *failed_index = i; return 2; }
        if (r > 0) deadline = 0;
        int fd = sd_bus_get_fd(bus), events = sd_bus_get_events(bus);
        if (fd < 0 || events < 0) { *failed_index = i; return 2; }
        fds[i+1] = (struct pollfd){.fd = fd, .events = events};
        uint64_t timeout;
        r = sd_bus_get_timeout(bus, &timeout);
        if (r < 0) { *failed_index = i; return 2; }
        if (timeout < deadline) deadline = timeout;
    }
    uint64_t now = media_now();
    uint64_t delta = deadline > now ? deadline - now : 0;
    int ms = deadline == UINT64_MAX ? -1 : delta / 1000 >= INT_MAX ? INT_MAX : (int)((delta + 999) / 1000);
    int r = flush_output();
    if (r < 0) return r;
    fds[count + 1] = (struct pollfd){.fd = 1, .events = output_start < output_end ? POLLOUT : 0};
    r = poll(fds, count + 2, ms);
    if (r < 0) return errno == EINTR ? 0 : -errno;
    if (fds[count + 1].revents & (POLLERR | POLLHUP | POLLNVAL)) return -EPIPE;
    for (unsigned i = 0; i < count; ++i) {
        if (fds[i+1].revents & (POLLERR | POLLHUP | POLLNVAL)) {
            *failed_index = i;
            return 2;
        }
    }
    if (fds[count + 1].revents & POLLOUT) {
        r = flush_output();
        if (r < 0) return r;
    }
    return fds[0].revents ? 1 : 0;
}

int media_read(void *buffer, unsigned size) {
    ssize_t n;
    do { n = read(0, buffer, size); } while (n < 0 && errno == EINTR);
    return n < 0 ? -errno : (int)n;
}

int media_write(const void *buffer, unsigned size) {
    if (size > sizeof(output) - (output_end - output_start)) return -ENOBUFS;
    if (size > sizeof(output) - output_end) {
        memmove(output, output + output_start, output_end - output_start);
        output_end -= output_start;
        output_start = 0;
    }
    memcpy(output + output_end, buffer, size);
    output_end += size;
    return 0;
}

int media_changed(struct media_service *s, unsigned mask, int seeked, int64_t position) {
    char *names[7];
    unsigned n = 0;
    if (mask & 1) names[n++] = "PlaybackStatus";
    if (mask & 2) names[n++] = "Metadata";
    if (mask & 4) names[n++] = "CanGoNext";
    if (mask & 8) names[n++] = "CanGoPrevious";
    if (mask & 16) names[n++] = "CanSeek";
    if (mask & 32) names[n++] = "Rate";
    names[n] = NULL;
    if (n) TRY(sd_bus_emit_properties_changed_strv(s->bus, PATH, PLAYER, names));
    if (seeked) TRY(sd_bus_emit_signal(s->bus, PATH, PLAYER, "Seeked", "x", position));
    return 0;
}
