/* Verify one disconnected per-tab bus does not invalidate other connections.
 * Build: cc -Isrc tests/bus_failure.c src/mpris_bus.c -lsystemd -o /tmp/rediwm-bus-failure-test
 */
#include "mpris_bus.h"
#include <stdio.h>

#define CHECK(cond) do { if (!(cond)) { \
    fprintf(stderr, "bus isolation test failed: %s (line %d)\n", #cond, __LINE__); \
    return 1; \
} } while (0)

int main(void) {
    sd_bus *lost = NULL, *survivor = NULL;
    CHECK(sd_bus_open_user(&lost) >= 0);
    CHECK(sd_bus_open_user(&survivor) >= 0);
    struct media_service first = {.bus = lost};
    struct media_service second = {.bus = survivor};
    struct media_service *services[] = {&first, &second};
    sd_bus_close(lost);
    unsigned failed_index = 99;
    int result = media_poll(services, 2, &failed_index);
    CHECK(result == 2);
    CHECK(failed_index == 0);
    CHECK(sd_bus_get_fd(survivor) >= 0);
    sd_bus_unref(lost);
    sd_bus_flush_close_unref(survivor);
    puts("PASS: one failed D-Bus player is identified; survivor remains usable");
    return 0;
}
