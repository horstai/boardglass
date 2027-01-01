/* A small smart dial: clock, weather, timer, music. It sizes itself to the display, round or not. */
#include "demo.h"
#include "lvgl.h"
#include <stdio.h>
#include <string.h>
#include <time.h>

LV_FONT_DECLARE(digits_44)
LV_FONT_DECLARE(digits_64)
LV_FONT_DECLARE(digits_108)

#define INK lv_color_hex(0xF5F7FA)
#define SOFT lv_color_hex(0x8B95A5)
#define LINE lv_color_hex(0x1C222C)
#define MINT lv_color_hex(0x3DDBB4)
#define SUN lv_color_hex(0xFFB84D)
#define CORAL lv_color_hex(0xFF6B5E)
#define VIOLET lv_color_hex(0x9B8CFF)
#define PAGES 4
#define BARS 9

static int32_t w, h, side;       /* side: the shorter one; everything is a share of it */
static lv_obj_t *tiles, *tile[PAGES], *dot[PAGES];
static lv_obj_t *time_text, *date_text, *seconds;
static lv_obj_t *timer_arc, *timer_text, *timer_hint;
static lv_obj_t *bar[BARS], *play_icon, *song_arc;
static int32_t left_ms = 90000;
static uint32_t last_tick, song_ms = 74000;
static bool running, playing = true;

static int32_t part(int32_t thousandths) { return side * thousandths / 1000; }
static const lv_font_t *big(void) { return side >= 360 ? &digits_108 : side >= 220 ? &digits_64 : &digits_44; }
static const lv_font_t *middle(void) { return side >= 360 ? &lv_font_montserrat_32 : side >= 220 ? &lv_font_montserrat_24 : &lv_font_montserrat_18; }
static const lv_font_t *small(void) { return side >= 360 ? &lv_font_montserrat_24 : side >= 220 ? &lv_font_montserrat_18 : &lv_font_montserrat_12; }

static lv_obj_t *label(lv_obj_t *on, const char *text, const lv_font_t *font, lv_color_t color, int32_t y)
{
    lv_obj_t *l = lv_label_create(on);
    lv_label_set_text(l, text);
    lv_obj_set_style_text_font(l, font, 0);
    lv_obj_set_style_text_color(l, color, 0);
    lv_obj_align(l, LV_ALIGN_CENTER, 0, y);
    return l;
}

static lv_obj_t *ring(lv_obj_t *on, lv_color_t color, int32_t most)
{
    lv_obj_t *a = lv_arc_create(on);
    const int32_t size = side - part(50);
    lv_obj_set_size(a, size, size);
    lv_obj_center(a);
    lv_arc_set_rotation(a, 270);
    lv_arc_set_bg_angles(a, 0, 360);
    lv_arc_set_range(a, 0, most);
    lv_obj_remove_style(a, NULL, LV_PART_KNOB);
    lv_obj_remove_flag(a, LV_OBJ_FLAG_CLICKABLE);
    lv_obj_set_style_arc_width(a, part(22), LV_PART_MAIN);
    lv_obj_set_style_arc_width(a, part(22), LV_PART_INDICATOR);
    lv_obj_set_style_arc_color(a, LINE, LV_PART_MAIN);
    lv_obj_set_style_arc_color(a, color, LV_PART_INDICATOR);
    return a;
}

static lv_obj_t *blank(lv_obj_t *on, int32_t ww, int32_t hh, lv_color_t color, int32_t radius)
{
    lv_obj_t *o = lv_obj_create(on);
    lv_obj_remove_style_all(o);
    lv_obj_set_size(o, ww, hh);
    lv_obj_set_style_bg_color(o, color, 0);
    lv_obj_set_style_bg_opa(o, LV_OPA_COVER, 0);
    lv_obj_set_style_radius(o, radius, 0);
    lv_obj_remove_flag(o, LV_OBJ_FLAG_CLICKABLE | LV_OBJ_FLAG_SCROLLABLE);
    return o;
}

static void clock_page(lv_obj_t *on)
{
    seconds = ring(on, MINT, 60000);
    date_text = label(on, "", small(), SOFT, -part(185));
    time_text = label(on, "", big(), INK, -part(10));
    label(on, "Coffee in 20 min", small(), MINT, part(170));
}

static void weather_page(lv_obj_t *on)
{
    label(on, "Lisbon", small(), SOFT, -part(330));
    lv_obj_t *sun = blank(on, part(190), part(190), SUN, LV_RADIUS_CIRCLE);
    lv_obj_align(sun, LV_ALIGN_CENTER, 0, -part(165));
    lv_obj_t *c1 = blank(on, part(210), part(80), INK, LV_RADIUS_CIRCLE);
    lv_obj_align(c1, LV_ALIGN_CENTER, part(55), -part(95));
    lv_obj_t *c2 = blank(on, part(110), part(110), INK, LV_RADIUS_CIRCLE);
    lv_obj_align(c2, LV_ALIGN_CENTER, part(65), -part(125));
    label(on, "24\xC2\xB0", big(), INK, part(75));
    label(on, "Mostly sunny", small(), SOFT, part(210));
    label(on, "H 26   L 17", small(), SUN, part(285));
}

static void timer_tap(lv_event_t *e)
{
    LV_UNUSED(e);
    if (left_ms <= 0) left_ms = 90000;
    running = !running;
    lv_label_set_text(timer_hint, running ? "Tap to pause" : "Tap to start");
    printf("timer: %s at %d s\n", running ? "running" : "paused", (int)(left_ms / 1000));
}

static void timer_page(lv_obj_t *on)
{
    timer_arc = ring(on, CORAL, 90000);
    label(on, "Tea", small(), SOFT, -part(185));
    timer_text = label(on, "1:30", big(), INK, -part(10));
    timer_hint = label(on, "Tap to start", small(), CORAL, part(170));
    lv_obj_add_flag(on, LV_OBJ_FLAG_CLICKABLE);
    lv_obj_add_event_cb(on, timer_tap, LV_EVENT_CLICKED, NULL);
}

void demo_music(void)
{
    playing = !playing;
    lv_label_set_text(play_icon, playing ? LV_SYMBOL_PAUSE : LV_SYMBOL_PLAY);
    printf("music: %s\n", playing ? "playing" : "paused");
}

static void play_tap(lv_event_t *e) { LV_UNUSED(e); demo_music(); }

static void music_page(lv_obj_t *on)
{
    song_arc = ring(on, VIOLET, 214000);
    label(on, "Night Drive", middle(), INK, -part(250));
    label(on, "The Breadboards", small(), SOFT, -part(165));
    for (int i = 0; i < BARS; i++) {
        bar[i] = blank(on, part(26), part(40), VIOLET, LV_RADIUS_CIRCLE);
        lv_obj_align(bar[i], LV_ALIGN_CENTER, part(46) * (i - BARS / 2), part(10));
    }
    lv_obj_t *play = blank(on, part(170), part(170), INK, LV_RADIUS_CIRCLE);
    lv_obj_align(play, LV_ALIGN_CENTER, 0, part(225));
    lv_obj_add_flag(play, LV_OBJ_FLAG_CLICKABLE);
    lv_obj_add_event_cb(play, play_tap, LV_EVENT_CLICKED, NULL);
    play_icon = label(play, LV_SYMBOL_PAUSE, middle(), lv_color_black(), 0);
}

static void tick(lv_timer_t *t)
{
    LV_UNUSED(t);
    const uint32_t now = lv_tick_get(), past = now - last_tick;
    last_tick = now;
    char s[32];
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    struct tm tm;
    localtime_r(&ts.tv_sec, &tm);
    strftime(s, sizeof(s), "%H:%M", &tm);
    if (strcmp(s, lv_label_get_text(time_text))) lv_label_set_text(time_text, s);
    strftime(s, sizeof(s), "%a, %b %d", &tm);
    if (strcmp(s, lv_label_get_text(date_text))) lv_label_set_text(date_text, s);
    lv_arc_set_value(seconds, tm.tm_sec * 1000);

    if (running) {
        left_ms -= (int32_t)past;
        if (left_ms <= 0) {
            left_ms = 0;
            running = false;
            lv_label_set_text(timer_hint, "Tea is ready");
            printf("timer: done\n");
        }
    }
    const int32_t shown = (left_ms + 999) / 1000;
    snprintf(s, sizeof(s), "%d:%02d", (int)(shown / 60), (int)(shown % 60));
    if (strcmp(s, lv_label_get_text(timer_text))) lv_label_set_text(timer_text, s);
    lv_arc_set_value(timer_arc, left_ms);

    if (playing) {
        song_ms = (song_ms + past) % 214000;
        lv_arc_set_value(song_arc, (int32_t)song_ms);
        for (int i = 0; i < BARS; i++) {
            const int32_t a = lv_trigo_sin((int16_t)((song_ms / 3 + (uint32_t)i * 47) % 360)), b = lv_trigo_sin((int16_t)((song_ms / 2 + (uint32_t)i * 113) % 360));
            lv_obj_set_height(bar[i], part(40) + part(95) * ((a + b) / 2 + 32768) / 65536);
        }
    }
    fflush(stdout);
}

static void turned(lv_event_t *e)
{
    lv_obj_t *now = e ? lv_tileview_get_tile_active(tiles) : tile[0];
    for (int i = 0; i < PAGES; i++) {
        lv_obj_set_width(dot[i], tile[i] == now ? part(50) : part(18));
        lv_obj_set_style_bg_color(dot[i], tile[i] == now ? INK : SOFT, 0);
    }
}

void demo_page(int by)
{
    for (int i = 0; i < PAGES; i++)
        if (tile[i] == lv_tileview_get_tile_active(tiles)) {
            const int to = (i + by + PAGES) % PAGES;
            lv_tileview_set_tile_by_index(tiles, (uint32_t)to, 0, LV_ANIM_ON);
            return;
        }
}

void demo_start(void)
{
    w = lv_display_get_horizontal_resolution(NULL);
    h = lv_display_get_vertical_resolution(NULL);
    side = LV_MIN(w, h);
    lv_obj_t *screen = lv_screen_active();
    lv_obj_set_style_bg_color(screen, lv_color_black(), 0);
    tiles = lv_tileview_create(screen);
    lv_obj_set_style_bg_opa(tiles, LV_OPA_TRANSP, 0);
    lv_obj_set_scrollbar_mode(tiles, LV_SCROLLBAR_MODE_OFF);
    static void (*const build[PAGES])(lv_obj_t *) = { clock_page, weather_page, timer_page, music_page };
    for (int i = 0; i < PAGES; i++) {
        tile[i] = lv_tileview_add_tile(tiles, (uint8_t)i, 0, (lv_dir_t)((i ? LV_DIR_LEFT : 0) | (i < PAGES - 1 ? LV_DIR_RIGHT : 0)));
        build[i](tile[i]);
    }
    lv_obj_t *dots = lv_obj_create(screen);
    lv_obj_remove_style_all(dots);
    lv_obj_set_size(dots, LV_SIZE_CONTENT, LV_SIZE_CONTENT);
    lv_obj_set_flex_flow(dots, LV_FLEX_FLOW_ROW);
    lv_obj_set_style_pad_column(dots, part(14), 0);
    lv_obj_align(dots, LV_ALIGN_BOTTOM_MID, 0, -part(82));
    for (int i = 0; i < PAGES; i++) dot[i] = blank(dots, part(18), part(18), SOFT, LV_RADIUS_CIRCLE);
    lv_obj_add_event_cb(tiles, turned, LV_EVENT_VALUE_CHANGED, NULL);
    turned(NULL);
    last_tick = lv_tick_get();
    lv_timer_create(tick, 16, NULL);
}
