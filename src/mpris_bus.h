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
#endif
