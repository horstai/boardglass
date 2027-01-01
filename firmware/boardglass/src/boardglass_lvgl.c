#include "boardglass_lvgl.h"
#if BOARDGLASS_ENABLED
#include <string.h>

static lv_display_t *display;
static lv_indev_read_cb_t glass;
static bool flushed;

/* One row of a display that isn't RGB565. */
static void row_565(uint16_t *to, const uint8_t *from, int w, int bytes)
{
    for (; w--; from += bytes) *to++ = (uint16_t)((from[2] & 0xF8) << 8 | (from[1] & 0xFC) << 3 | from[0] >> 3);
}

static void on_flush(lv_event_t *e)
{
    flushed = true;
    if (!boardglass_watching()) return;
    const lv_area_t *a = lv_event_get_param(e);
    lv_draw_buf_t *buf = lv_display_get_buf_active(display);
    if (!a || !buf) return;
    const int w = lv_area_get_width(a), h = lv_area_get_height(a);
    const lv_color_format_t cf = lv_display_get_color_format(display);
    const int bytes = lv_color_format_get_size(cf);
    /* In a partial buffer the area starts at the front; in the others it is where it is on the screen. */
    const bool partial = buf->header.h < lv_display_get_vertical_resolution(display) || buf->header.w < lv_display_get_horizontal_resolution(display);
    const uint32_t stride = partial ? lv_draw_buf_width_to_stride(w, cf) : buf->header.stride;
    const uint8_t *px = buf->data + (partial ? 0 : a->y1 * stride + a->x1 * bytes);
    if (bytes == 2) { boardglass_pixels(a->x1, a->y1, w, h, (const uint16_t *)px, stride / 2); return; }
    if (bytes < 3) return;
    static uint16_t row[64];
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x += 64) {
            const int n = LV_MIN(64, w - x);
            row_565(row, px + y * stride + x * bytes, n, bytes);
            boardglass_pixels(a->x1 + x, a->y1 + y, n, 1, row, n);
        }
}

static void on_refresh(lv_event_t *e)
{
    if (lv_event_get_code(e) == LV_EVENT_REFR_START) { flushed = false; boardglass_frame_begin(); }
    else boardglass_frame_end(flushed);
}

static void read_finger(lv_indev_t *indev, lv_indev_data_t *data)
{
    int x, y;
    bool pressed;
    if (!boardglass_touch(&x, &y, &pressed)) { if (glass) glass(indev, data); return; }
    data->point.x = x;
    data->point.y = y;
    data->state = pressed ? LV_INDEV_STATE_PRESSED : LV_INDEV_STATE_RELEASED;
}

static void redraw(void)
{
    lv_obj_invalidate(lv_display_get_screen_active(display));
    lv_obj_invalidate(lv_display_get_layer_top(display));
}

static void list(lv_obj_t *o)
{
    if (!lv_obj_is_visible(o)) return;
    const char *text = NULL;
#if LV_USE_LABEL
    if (lv_obj_check_type(o, &lv_label_class)) text = lv_label_get_text(o);
#endif
    if (text) {
        lv_area_t a;
        lv_obj_get_coords(o, &a);
        boardglass_text(text, a.x1, a.y1, lv_area_get_width(&a), lv_area_get_height(&a));
    }
    for (uint32_t i = 0; i < lv_obj_get_child_count(o); i++) list(lv_obj_get_child(o, (int32_t)i));
}

static void texts(void)
{
    list(lv_display_get_screen_active(display));
    list(lv_display_get_layer_top(display));
}

static void poll(lv_timer_t *t) { (void)t; boardglass_poll(); }

void boardglass_lvgl_start(boardglass_config_t *config, lv_display_t *d, lv_indev_t *pointer)
{
    display = d;
    config->width = (uint16_t)lv_display_get_horizontal_resolution(d);
    config->height = (uint16_t)lv_display_get_vertical_resolution(d);
    config->swapped = lv_display_get_color_format(d) == LV_COLOR_FORMAT_RGB565_SWAPPED;
    if (!config->redraw) config->redraw = redraw;
    if (!config->texts) config->texts = texts;
    lv_display_add_event_cb(d, on_flush, LV_EVENT_FLUSH_START, NULL);
    lv_display_add_event_cb(d, on_refresh, LV_EVENT_REFR_START, NULL);
    lv_display_add_event_cb(d, on_refresh, LV_EVENT_REFR_READY, NULL);
    if (pointer) {
        glass = lv_indev_get_read_cb(pointer);
        lv_indev_set_read_cb(pointer, read_finger);
    }
    boardglass_start(config);
    lv_timer_create(poll, 5, NULL);
}
#endif
