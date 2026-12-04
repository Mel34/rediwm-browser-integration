#ifndef REDIWM_MPRIS_BUS_H
#define REDIWM_MPRIS_BUS_H
#include <stdint.h>
#include <systemd/sd-bus.h>

struct media_snapshot {
    const char *identity, *desktop, *track, *title, *url, *artist, *album, *art;
    int playing, next, previous, seekable;
    int64_t position, duration;
    double rate;
};
struct media_service {
    sd_bus *bus;
    void *context;
    void (*snapshot)(void *, struct media_snapshot *);
    int (*command)(void *, const char *, double);
};
int media_open(struct media_service *, const char *name);
void media_close(struct media_service *);
const char *media_browser(void);
uint64_t media_now(void);
int media_init(uint64_t *nonce);
/* 0: no input, 1: input ready, 2: failed service at failed_index; <0: host failure */
int media_poll(struct media_service **services, unsigned count, unsigned *failed_index);
int media_read(void *buffer, unsigned size);
int media_write(const void *buffer, unsigned size);
int media_changed(struct media_service *service, unsigned mask, int seeked, int64_t position);
int report_error(const char *name);
#endif
