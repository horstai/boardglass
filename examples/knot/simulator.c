/* The knot without hardware. Boardglass starts it and talks over stdin and stdout. */
#include "boardglass.h"
#include "knot.h"
#include <stdio.h>
#include <string.h>
#include <time.h>

static bool whole;
static void slower(void) { knot_always_whole(whole = !whole); }

int main(int argc, char **argv)
{
    int w = 466, h = 466;
    bool round = false;
    const char *name = "Knot";
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--round")) round = true;
        else if (!strcmp(argv[i], "--name") && i + 1 < argc) name = argv[++i];
        else if (!strcmp(argv[i], "--size") && i + 1 < argc && sscanf(argv[i + 1], "%dx%d", &w, &h) == 2 && w >= 120 && h >= 120 && w <= KNOT_MOST && h <= KNOT_MOST) i++;
        else { fprintf(stderr, "boardglass-knot [--size 466x466] [--round] [--name NAME]   up to %dx%d\n", KNOT_MOST, KNOT_MOST); return 2; }
    }
    static uint16_t px[KNOT_BAND * KNOT_MOST], depth[KNOT_BAND * KNOT_MOST];
    static const boardglass_action_t actions[] = { { "Next knot", knot_next }, { "Send everything", slower } };
    boardglass_config_t bg = { .name = name, .board = "Simulator", .version = "0.1.0", .width = (uint16_t)w, .height = (uint16_t)h, .round = round,
                               .redraw = knot_whole, .actions = actions, .n_actions = 2 };
    boardglass_posix(&bg);
    knot_start(w, h, round, false);
    boardglass_start(&bg);
    uint32_t due = bg.micros();
    for (;;) {
        int x, y;
        bool down;
        if (boardglass_touch(&x, &y, &down)) knot_finger(x, y, down);
        boardglass_frame_begin();
        const int frame = knot_frame(bg.micros());
        for (int b = 0; b < knot_bands(); b++) {
            const knot_area_t *a;
            const uint16_t *from = px;
            for (int n = knot_band(frame, b, px, depth, &a); n > 0; n--, from += a->w * a->h, a++) boardglass_pixels(a->x, a->y, a->w, a->h, from, a->w);
        }
        boardglass_frame_end(true);
        boardglass_poll();
        due += 16667;   /* as often as a real panel shows a picture */
        const int32_t left = (int32_t)(due - bg.micros());
        if (left > 0) nanosleep(&(struct timespec){ .tv_nsec = left * 1000L }, NULL);
        else due = bg.micros();
    }
}
