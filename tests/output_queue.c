/* Standalone backpressure test: no browser or user D-Bus session needed.
 * Build: cc -Isrc tests/output_queue.c src/mpris_bus.c -lsystemd -o /tmp/rediwm-queue-test
 */
#include "mpris_bus.h"
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

#define CAPACITY 65536
#define CHECK(cond) do { if (!(cond)) { \
    fprintf(stderr, "queue test failed: %s (line %d)\n", #cond, __LINE__); \
    return 1; \
} } while (0)

int main(void) {
    int pipefd[2];
    CHECK(pipe(pipefd) == 0);
    int saved_out = dup(STDOUT_FILENO);
    int saved_in = dup(STDIN_FILENO);
    CHECK(saved_out >= 0 && saved_in >= 0);
    int devnull = open("/dev/null", O_RDONLY);
    CHECK(devnull >= 0);
    CHECK(dup2(devnull, STDIN_FILENO) == STDIN_FILENO);
    close(devnull);
    CHECK(dup2(pipefd[1], STDOUT_FILENO) == STDOUT_FILENO);
    close(pipefd[1]);
    CHECK(fcntl(pipefd[0], F_SETFL, fcntl(pipefd[0], F_GETFL) | O_NONBLOCK) == 0);

    uint64_t nonce;
    CHECK(media_init(&nonce) == 0);
    unsigned char expected[CAPACITY], actual[CAPACITY];
    for (unsigned i = 0; i < CAPACITY; ++i) expected[i] = (unsigned char)(i % 251);

    for (unsigned i = 0; i < CAPACITY; i += 256)
        CHECK(media_write(expected + i, 256) == 0);
    CHECK(media_write(expected, 1) == -ENOBUFS);

    size_t got = 0;
    for (int attempt = 0; attempt < 10000 && got < CAPACITY; ++attempt) {
        CHECK(media_poll(NULL, 0, NULL) >= 0);
        for (;;) {
            ssize_t n = read(pipefd[0], actual + got, CAPACITY - got);
            if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) break;
            CHECK(n > 0);
            got += (size_t)n;
            if (got == CAPACITY) break;
        }
    }
    CHECK(got == CAPACITY);
    CHECK(memcmp(expected, actual, CAPACITY) == 0);

    close(pipefd[0]);
    CHECK(media_write(expected, 1) == 0);
    CHECK(media_poll(NULL, 0, NULL) == -EPIPE);

    CHECK(dup2(saved_out, STDOUT_FILENO) == STDOUT_FILENO);
    CHECK(dup2(saved_in, STDIN_FILENO) == STDIN_FILENO);
    close(saved_out);
    close(saved_in);
    puts("PASS: 64 KiB queue bound, FIFO drain, nonblocking writes, broken pipe");
    return 0;
}
