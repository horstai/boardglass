/* A simulator: any program that speaks over stdin and stdout. */
#include "boardglass.h"
#if BOARDGLASS_ENABLED && !defined(ESP_PLATFORM) && !defined(ARDUINO)
#include <fcntl.h>
#include <poll.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

static uint32_t micros(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint32_t)((uint64_t)t.tv_sec * 1000000u + (uint64_t)t.tv_nsec / 1000u);
}

static int read_in(void *to, size_t most)
{
    struct pollfd in = { .fd = STDIN_FILENO, .events = POLLIN };
    if (poll(&in, 1, 0) <= 0) return 0;
    const ssize_t n = read(STDIN_FILENO, to, most);
    if (n == 0) exit(0);   /* whoever started it is gone */
    return n > 0 ? (int)n : 0;
}

static void write_out(const void *from, size_t n)
{
    for (const char *p = from; n;) {
        const ssize_t sent = write(STDOUT_FILENO, p, n);
        if (sent <= 0) exit(0);
        p += sent;
        n -= (size_t)sent;
    }
}

void boardglass_posix(boardglass_config_t *c)
{
    c->micros = micros;
    c->read = read_in;
    c->write = write_out;
}
#endif
