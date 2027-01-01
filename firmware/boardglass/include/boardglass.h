/* Boardglass: lets a computer see, touch and measure the screen of this device. https://github.com/horstai/boardglass
 *
 * With LVGL 9, one call is enough (boardglass_lvgl.h). Without it, fill in a boardglass_config_t and call
 * boardglass_pixels, boardglass_frame_begin/_end, boardglass_touch and boardglass_poll yourself.
 *
 * Everything runs on the thread that draws, and nothing here allocates except the copy of the screen and the packed picture on
 * its way out (a byte for every four pixels, 64 KB at most), which exist only while somebody is looking. Build with BOARDGLASS_ENABLED=0 for a release: every call becomes nothing. */
#pragma once
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#ifndef BOARDGLASS_ENABLED
#define BOARDGLASS_ENABLED 1
#endif

/* Something the computer may ask for besides touch: a side button, "next page", "reset". */
typedef struct {
    const char *name;
    void (*run)(void);
} boardglass_action_t;

typedef struct {
    const char *name;      /* what people call it: "Kitchen timer" */
    const char *board;     /* what it runs on: "ESP32-S3 1.75\" AMOLED" */
    const char *version;   /* of your firmware; lets an agent see that its flash arrived */
    uint16_t width, height;
    bool round;            /* the glass is a circle */
    bool swapped;          /* boardglass_pixels gets RGB565 with the high byte first */

    /* The platform. boardglass_esp_idf(), boardglass_arduino() and boardglass_posix() fill these in. */
    uint32_t (*micros)(void);
    int (*read)(void *to, size_t most);              /* what has come in, at once, 0 when nothing */
    void (*write)(const void *from, size_t n);       /* may wait a little, must not wait forever */
    bool (*offer)(const void *from, size_t n);       /* optional: all of it at once without waiting, or false; for the live picture */
    uint32_t (*heap_free)(void);                     /* optional */
    uint32_t (*heap_least)(void);                    /* optional: the least there ever was */

    /* The application. */
    void (*redraw)(void);                            /* draw all of the screen again, soon */
    void (*texts)(void);                             /* optional: call boardglass_text for every text on the screen */
    const boardglass_action_t *actions;
    int n_actions;
    /* Optional: where the copy of the screen lives (width x height x 2 bytes). Without them it is malloc'd. */
    uint16_t *(*borrow_screen)(void);
    void (*return_screen)(uint16_t *px);
} boardglass_config_t;

#if BOARDGLASS_ENABLED

void boardglass_start(const boardglass_config_t *config);   /* copied; the strings and actions must stay */
void boardglass_poll(void);                                  /* often, on the thread that draws; between parts of a frame is fine too */

/* RGB565 pixels on their way to the screen; `stride` is in pixels from one row to the next. */
void boardglass_pixels(int x, int y, int w, int h, const uint16_t *px, int stride);
bool boardglass_watching(void);                              /* somebody looks: pixels are wanted */

void boardglass_frame_begin(void);
void boardglass_frame_end(bool drawn);                       /* drawn: something went to the screen */

/* True while the computer's finger is in charge; then use its point instead of the glass. */
bool boardglass_touch(int *x, int *y, bool *pressed);

void boardglass_text(const char *text, int x, int y, int w, int h);

void boardglass_esp_idf(boardglass_config_t *config);
void boardglass_posix(boardglass_config_t *config);

#else
static inline void boardglass_start(const boardglass_config_t *c) { (void)c; }
static inline void boardglass_poll(void) {}
static inline void boardglass_pixels(int x, int y, int w, int h, const uint16_t *p, int s) { (void)x; (void)y; (void)w; (void)h; (void)p; (void)s; }
static inline bool boardglass_watching(void) { return false; }
static inline void boardglass_frame_begin(void) {}
static inline void boardglass_frame_end(bool d) { (void)d; }
static inline bool boardglass_touch(int *x, int *y, bool *p) { (void)x; (void)y; (void)p; return false; }
static inline void boardglass_text(const char *t, int x, int y, int w, int h) { (void)t; (void)x; (void)y; (void)w; (void)h; }
static inline void boardglass_esp_idf(boardglass_config_t *c) { (void)c; }
static inline void boardglass_posix(boardglass_config_t *c) { (void)c; }
#endif

#ifdef __cplusplus
}
#endif
