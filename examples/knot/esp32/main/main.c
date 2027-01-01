/* The knot on a Waveshare ESP32-S3-Touch-AMOLED-1.75 (466 x 466, CO5300 over four data lines, CST9217 touch).
 *
 * Two things cost the time here: drawing, and sending. The whole screen takes longer to send than a picture lasts at 60 a
 * second, so only what changed goes out. Both cores draw, band by band, while the bands before are on their way. */
#include "boardglass.h"
#include "knot.h"
#include <stdatomic.h>
#include <string.h>
#include "driver/gpio.h"
#include "driver/i2c_master.h"
#include "driver/spi_master.h"
#include "esp_heap_caps.h"
#include "esp_lcd_panel_io.h"
#include "esp_log.h"
#include "esp_rom_sys.h"
#include "esp_timer.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"

#define SIDE 466
#define LEFT 6              /* the panel's own first column */
#define FRAME_US 16667      /* it shows 60 pictures a second; more would never be seen */

static esp_lcd_panel_io_handle_t panel;
static i2c_master_dev_handle_t glass;
static boardglass_config_t bg;
static volatile bool brighten;   /* the first picture is in: light it */
static bool gone_out(esp_lcd_panel_io_handle_t io, esp_lcd_panel_io_event_data_t *e, void *arg);

static void command(uint8_t c, const void *data, size_t n) { ESP_ERROR_CHECK(esp_lcd_panel_io_tx_param(panel, 0x02 << 24 | c << 8, data, n)); }

static void start_panel(void)
{
    const spi_bus_config_t bus = { .sclk_io_num = 38, .data0_io_num = 4, .data1_io_num = 5, .data2_io_num = 6, .data3_io_num = 7,
                                   .max_transfer_sz = SIDE * KNOT_BAND * 2, .flags = SPICOMMON_BUSFLAG_QUAD };
    ESP_ERROR_CHECK(spi_bus_initialize(SPI2_HOST, &bus, SPI_DMA_CH_AUTO));
    const esp_lcd_panel_io_spi_config_t io = { .cs_gpio_num = 12, .dc_gpio_num = -1, .pclk_hz = 40 * 1000 * 1000, .trans_queue_depth = 4,
                                               .lcd_cmd_bits = 32, .lcd_param_bits = 8, .on_color_trans_done = gone_out, .flags.quad_mode = true };
    ESP_ERROR_CHECK(esp_lcd_new_panel_io_spi((esp_lcd_spi_bus_handle_t)SPI2_HOST, &io, &panel));
    gpio_config(&(gpio_config_t){ .pin_bit_mask = 1ULL << 39, .mode = GPIO_MODE_OUTPUT });
    gpio_set_level(39, 0);
    vTaskDelay(pdMS_TO_TICKS(20));
    gpio_set_level(39, 1);
    vTaskDelay(pdMS_TO_TICKS(150));
    static const uint8_t setup[][2] = { { 0xFE, 0x20 }, { 0x19, 0x10 }, { 0x1C, 0xA0 }, { 0xFE, 0x00 }, { 0xC4, 0x80 }, { 0x36, 0x00 },
                                        { 0x3A, 0x55 }, { 0x35, 0x00 }, { 0x53, 0x20 }, { 0x51, 0x00 }, { 0x63, 0xFF } };
    for (size_t i = 0; i < sizeof(setup) / sizeof(setup[0]); i++) command(setup[i][0], &setup[i][1], 1);
    command(0x11, NULL, 0);               /* wake */
    vTaskDelay(pdMS_TO_TICKS(150));
    command(0x29, NULL, 0);               /* on, and still dark: brightness comes with the first picture */
}

static void send(const knot_area_t *a, const uint16_t *px)
{
    static int row = -1;
    const int x1 = a->x + LEFT, x2 = x1 + a->w - 1, y2 = a->y + a->h - 1;
    command(0x2A, (uint8_t[]){ x1 >> 8, x1, x2 >> 8, x2 }, 4);
    if (row != a->y) command(0x2B, (uint8_t[]){ a->y >> 8, a->y, y2 >> 8, y2 }, 4);   /* parts side by side share their rows */
    row = a->y;
    ESP_ERROR_CHECK(esp_lcd_panel_io_tx_color(panel, 0x32 << 24 | 0x2C << 8, px, (size_t)a->w * a->h * 2));
}

/* ---------- drawing, on both cores ---------- */

/* Bands have a number that goes on from frame to frame. Whoever is free draws the next one into an ink; then the sender puts it
 * on the panel and the helper shows it to Boardglass, each in order, and after both the ink is free again. So nobody waits for
 * the panel, and the next picture is begun while the last bands of this one still go out. */
#define INKS 6
#define JOBS 64
static struct { uint8_t frame, band; bool begins, ends; } job[JOBS];   /* of band n at n % JOBS; two frames fit */
static atomic_int left[2];                          /* bands of a frame that aren't drawn yet */
static uint16_t *ink[INKS], *depth[2];
static atomic_int uses[INKS];                       /* 2 while neither has had it, 0 when free */
static struct { knot_area_t area[KNOT_AREAS]; int n; } parts[INKS];   /* what is in an ink */
static atomic_int to_send[INKS], to_show[INKS];     /* of band n at n % INKS: its ink + 1. There are never more under way */
static atomic_uint next_band, open_to;   /* the next to draw, and the first that isn't there yet */
static atomic_bool going_out;
static TaskHandle_t sender;
static volatile uint32_t draw_us[2], panel_us, panel_from, show_us, sent_px, trips;   /* for the log */

static void finished(int k) { atomic_fetch_sub(&uses[k], 1); }

static bool IRAM_ATTR draw_one(int me)
{
    if (atomic_load(&next_band) >= atomic_load(&open_to)) return false;
    int k = 0;
    for (; k < INKS; k++) { int free = 0; if (atomic_compare_exchange_strong(&uses[k], &free, 2)) break; }
    if (k == INKS) return false;
    unsigned n = atomic_load(&next_band);
    do if (n >= atomic_load(&open_to)) { atomic_store(&uses[k], 0); return false; }
    while (!atomic_compare_exchange_weak(&next_band, &n, n + 1));
    const uint32_t from = bg.micros();
    const knot_area_t *areas;
    parts[k].n = knot_band(job[n % JOBS].frame, job[n % JOBS].band, ink[k], depth[me], &areas);
    memcpy(parts[k].area, areas, sizeof(*areas) * (size_t)parts[k].n);
    draw_us[me] += bg.micros() - from;
    atomic_store(&to_show[n % INKS], k + 1);
    atomic_store(&to_send[n % INKS], k + 1);
    atomic_fetch_sub(&left[job[n % JOBS].frame], 1);
    xTaskNotifyGive(sender);
    return true;
}

static bool IRAM_ATTR gone_out(esp_lcd_panel_io_handle_t io, esp_lcd_panel_io_event_data_t *e, void *arg)
{
    (void)io; (void)e; (void)arg;
    BaseType_t woken = pdFALSE;
    panel_us += bg.micros() - panel_from;
    atomic_store(&going_out, false);
    vTaskNotifyGiveFromISR(sender, &woken);
    portYIELD_FROM_ISR(woken);   /* the driver ignores what this returns, and then the sender would sleep until the next tick */
    return woken;
}

/* The only one that talks to the panel: its driver isn't made for two. */
static void IRAM_ATTR send_bands(void *arg)
{
    (void)arg;
    unsigned n = 0;
    int out = -1, part = 0;   /* the ink that is going out, and how much of it has */
    const uint16_t *px = NULL;
    for (;;) {
        ulTaskNotifyTake(pdTRUE, portMAX_DELAY);
        while (!atomic_load(&going_out)) {
            if (out >= 0 && part == parts[out].n) { finished(out); out = -1; }
            if (out < 0) {
                out = atomic_exchange(&to_send[n % INKS], 0) - 1;
                if (out < 0) break;
                n++;
                part = 0;
                px = ink[out];
                if (brighten) { brighten = false; command(0x51, (uint8_t[]){ 0xD0 }, 1); }
                continue;
            }
            const knot_area_t *const a = &parts[out].area[part++];
            panel_from = bg.micros();
            atomic_store(&going_out, true);
            sent_px += (uint32_t)(a->w * a->h);
            trips++;
            send(a, px);
            px += a->w * a->h;
        }
    }
}

/* ---------- the finger ---------- */

static atomic_uint finger;   /* down << 31 | x << 16 | y */

static void feel(void *arg)
{
    (void)arg;
    const uint8_t ask[] = { 0xD0, 0x00 };
    for (;; vTaskDelay(pdMS_TO_TICKS(10))) {
        uint8_t d[10];
        if (i2c_master_transmit(glass, ask, 2, 20) != ESP_OK) continue;
        vTaskDelay(pdMS_TO_TICKS(2));
        if (i2c_master_receive(glass, d, sizeof(d), 20) != ESP_OK || d[6] != 0xAB) continue;
        const bool down = (d[5] & 0x7F) && (d[0] & 0x0F) == 6;
        const unsigned x = SIDE - 1 - (d[1] << 4 | d[3] >> 4), y = SIDE - 1 - (d[2] << 4 | (d[3] & 0x0F));
        if (!down) atomic_fetch_and(&finger, 0x7FFFFFFFu);
        else if (x < SIDE && y < SIDE) atomic_store(&finger, 1u << 31 | x << 16 | y);
    }
}

static void start_touch(void)
{
    const i2c_master_bus_config_t wires = { .i2c_port = I2C_NUM_0, .sda_io_num = 15, .scl_io_num = 14, .clk_source = I2C_CLK_SRC_DEFAULT,
                                            .glitch_ignore_cnt = 7, .flags.enable_internal_pullup = true };
    const i2c_device_config_t chip = { .device_address = 0x5A, .scl_speed_hz = 400000 };
    i2c_master_bus_handle_t bus;
    gpio_config(&(gpio_config_t){ .pin_bit_mask = 1ULL << 40, .mode = GPIO_MODE_OUTPUT });
    gpio_set_level(40, 0);
    vTaskDelay(pdMS_TO_TICKS(10));
    gpio_set_level(40, 1);
    vTaskDelay(pdMS_TO_TICKS(50));
    if (i2c_new_master_bus(&wires, &bus) != ESP_OK || i2c_master_bus_add_device(bus, &chip, &glass) != ESP_OK) return;
    esp_log_level_set("i2c.master", ESP_LOG_NONE);   /* the chip doesn't answer while it sleeps */
    xTaskCreatePinnedToCore(feel, "feel", 3072, NULL, 8, NULL, 1);
}

/* ---------- what Boardglass may ask ---------- */

static atomic_uint pointed;                         /* the computer's finger: as `finger`, and bit 30 while it is in charge */
static atomic_bool want_next, want_whole, always_whole, alone;

static void next(void) { atomic_store(&want_next, true); }
static void redraw(void) { atomic_store(&want_whole, true); }
static void send_whole(void) { const bool on = !atomic_load(&always_whole); atomic_store(&always_whole, on); ESP_LOGI("knot", "sends %s", on ? "the whole screen" : "only what changed"); }
static void one_core(void) { const bool on = !atomic_load(&alone); atomic_store(&alone, on); ESP_LOGI("knot", "draws on %s", on ? "one core" : "both cores"); }

/* On the other core, and the only one that calls Boardglass: shows it every band, and draws in between. */
static void IRAM_ATTR help(void *arg)
{
    (void)arg;
    for (unsigned n = 0;;) {
        const int k = atomic_load(&to_show[n % INKS]) - 1;
        if (k >= 0) {
            atomic_store(&to_show[n % INKS], 0);
            const uint32_t from = bg.micros();
            if (job[n % JOBS].begins) boardglass_frame_begin();
            const uint16_t *px = ink[k];
            for (const knot_area_t *a = parts[k].area; a < parts[k].area + parts[k].n; px += a->w * a->h, a++) boardglass_pixels(a->x, a->y, a->w, a->h, px, a->w);
            finished(k);
            if (job[n++ % JOBS].ends) {
                int x, y;
                bool down;
                boardglass_frame_end(true);
                atomic_store(&pointed, boardglass_touch(&x, &y, &down) ? (down ? 1u << 31 : 0) | 1u << 30 | (unsigned)x << 16 | (unsigned)y : 0);
            }
            boardglass_poll();   /* after every band, so that the cable always has something to carry */
            show_us += bg.micros() - from;
        } else if (atomic_load(&alone) || !draw_one(1)) esp_rom_delay_us(5);
    }
}

void app_main(void)
{
    static const boardglass_action_t actions[] = { { "Next knot", next }, { "Send everything", send_whole }, { "One core", one_core } };
    bg = (boardglass_config_t){ .name = "Knot", .board = "ESP32-S3 1.75\" AMOLED", .version = "0.1.0", .width = SIDE, .height = SIDE, .round = true,
                                .swapped = true, .redraw = redraw, .actions = actions, .n_actions = 3 };
    boardglass_esp_idf(&bg);
    for (int i = 0; i < 2 + INKS; i++) {
        uint16_t *const room = heap_caps_malloc(SIDE * KNOT_BAND * 2, MALLOC_CAP_INTERNAL | (i < 2 ? MALLOC_CAP_8BIT : MALLOC_CAP_DMA));
        assert(room);
        if (i < 2) depth[i] = room; else ink[i - 2] = room;
    }
    start_panel();
    start_touch();
    knot_start(SIDE, SIDE, true, true);
    boardglass_start(&bg);
    xTaskCreatePinnedToCore(send_bands, "send", 4096, NULL, 10, &sender, 0);
    xTaskCreatePinnedToCore(help, "help", 4096, NULL, 5, NULL, 1);
    ESP_LOGI("knot", "ready, %u bytes of fast memory left", (unsigned)heap_caps_get_free_size(MALLOC_CAP_INTERNAL));

    uint32_t due = bg.micros(), told = due, frames = 0, move_us = 0;
    int next_frame = 1;
    for (bool lit = false;;) {
        unsigned f = atomic_load(&pointed);
        if (!f) f = atomic_load(&finger);
        knot_finger(f >> 16 & 0x3FFF, f & 0xFFFF, f >> 31);
        if (atomic_exchange(&want_next, false)) knot_next();
        if (atomic_exchange(&want_whole, false)) knot_whole();
        knot_always_whole(atomic_load(&always_whole));

        /* Works out the next picture while the other core draws this one, then draws along until its turn comes. */
        while (atomic_load(&left[next_frame])) if (!draw_one(0)) esp_rom_delay_us(5);
        const uint32_t began = bg.micros();
        const int frame = knot_frame(due);
        move_us += bg.micros() - began;
        next_frame = frame ^ 1;
        for (int32_t early; (early = (int32_t)(due - bg.micros())) > 0;) if (!draw_one(0)) { if (early > 1500 && atomic_load(&next_band) == atomic_load(&open_to)) vTaskDelay(1); else esp_rom_delay_us(5); }
        unsigned n = atomic_load(&open_to), from = n;
        for (int b = 0; b < knot_bands(); b++) {
            if (knot_still(frame, b) && (b + 1 < knot_bands() || n > from)) continue;
            job[n % JOBS].frame = (uint8_t)frame;
            job[n % JOBS].band = (uint8_t)b;
            job[n % JOBS].begins = n == from;
            job[n++ % JOBS].ends = false;
        }
        job[(n - 1) % JOBS].ends = true;
        atomic_store(&left[frame], (int)(n - from));
        atomic_store(&open_to, n);
        due += FRAME_US;
        if ((int32_t)(bg.micros() - due) > FRAME_US) due = bg.micros();   /* too slow to catch up: go on from here */

        if (++frames == 2 && !lit) { lit = true; brighten = true; }
        if (bg.micros() - told > 2000000) {
            const float k = 1e-3f / frames;
            ESP_LOGI("knot", "%.1f frames/s | of each frame, in ms: moving %.1f, drawing %.1f and %.1f on the other core, Boardglass %.1f | panel busy %.1f for %u pixels in %u parts",
                     frames * 1e6f / (bg.micros() - told), move_us * k, draw_us[0] * k, draw_us[1] * k, show_us * k, panel_us * k, (unsigned)(sent_px / frames), (unsigned)(trips / frames));
            told = bg.micros();
            frames = move_us = draw_us[0] = draw_us[1] = show_us = panel_us = sent_px = trips = 0;
        }
    }
}
