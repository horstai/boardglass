/* The demo without hardware. Boardglass starts it and talks over stdin and stdout; that is all a simulator has to do. */
#include "boardglass_lvgl.h"
#include "demo.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static uint32_t now_ms(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (uint32_t)((uint64_t)t.tv_sec * 1000u + (uint64_t)t.tv_nsec / 1000000u);
}

static void flush(lv_display_t *d, const lv_area_t *a, uint8_t *px) { LV_UNUSED(a); LV_UNUSED(px); lv_display_flush_ready(d); }   /* no glass */
static void no_finger(lv_indev_t *i, lv_indev_data_t *data) { LV_UNUSED(i); data->state = LV_INDEV_STATE_RELEASED; }
static void next(void) { demo_page(1); }
static void previous(void) { demo_page(-1); }

int main(int argc, char **argv)
{
    setvbuf(stdout, NULL, _IOLBF, 0);   /* the log is read as it comes, not when a buffer is full */
    int w = 466, h = 466;
    bool round = false;
    const char *name = "Demo";
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--round")) round = true;
        else if (!strcmp(argv[i], "--name") && i + 1 < argc) name = argv[++i];
        else if (!strcmp(argv[i], "--size") && i + 1 < argc && sscanf(argv[i + 1], "%dx%d", &w, &h) == 2 && w >= 120 && h >= 120 && w <= 1280 && h <= 1280) i++;
        else { fprintf(stderr, "boardglass-demo [--size 466x466] [--round] [--name NAME]\n"); return 2; }
    }
    lv_init();
    lv_tick_set_cb(now_ms);
    lv_display_t *d = lv_display_create(w, h);
    const size_t bytes = (size_t)w * 60 * 2;
    void *buf = aligned_alloc(64, (bytes + 63) / 64 * 64);
    if (!buf) return 1;
    lv_display_set_buffers(d, buf, NULL, (uint32_t)bytes, LV_DISPLAY_RENDER_MODE_PARTIAL);
    lv_display_set_flush_cb(d, flush);
    lv_indev_t *finger = lv_indev_create();
    lv_indev_set_type(finger, LV_INDEV_TYPE_POINTER);
    lv_indev_set_read_cb(finger, no_finger);
    demo_start();
    static const boardglass_action_t actions[] = { { "Next page", next }, { "Previous page", previous }, { "Play or pause", demo_music } };
    boardglass_config_t bg = { .name = name, .board = "Simulator", .version = "0.1.0", .round = round, .actions = actions, .n_actions = 3 };
    boardglass_posix(&bg);
    boardglass_lvgl_start(&bg, d, finger);
    printf("demo: %dx%d%s ready\n", w, h, round ? " round" : "");
    fflush(stdout);
    for (;;) {
        uint32_t wait = lv_timer_handler();
        if (wait > 5) wait = 5;
        nanosleep(&(struct timespec){ .tv_nsec = (long)(wait ? wait : 1) * 1000000 }, NULL);
    }
}
