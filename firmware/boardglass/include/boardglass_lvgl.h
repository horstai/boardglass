/* Boardglass for LVGL 9. After your display and touch are set up:
 *
 *     boardglass_config_t bg = { .name = "Kitchen timer", .board = "ESP32-S3", .version = "1.4", .round = true };
 *     boardglass_esp_idf(&bg);
 *     boardglass_lvgl_start(&bg, lv_display_get_default(), lv_indev_get_next(NULL));
 *
 * It reads the pixels before your flush callback gets them, puts its finger in front of your touch driver, and polls from an
 * LVGL timer. Your own callbacks stay as they are. RGB565, RGB888 and XRGB8888 displays; partial, direct and full buffers. */
#pragma once
#include "boardglass.h"
#include "lvgl.h"

#ifdef __cplusplus
extern "C" {
#endif
#if BOARDGLASS_ENABLED
void boardglass_lvgl_start(boardglass_config_t *config, lv_display_t *display, lv_indev_t *pointer);   /* pointer may be NULL */
#else
static inline void boardglass_lvgl_start(boardglass_config_t *c, lv_display_t *d, lv_indev_t *p) { (void)c; (void)d; (void)p; }
#endif
#ifdef __cplusplus
}
#endif
