/* The device's half of docs/PROTOCOL.md. */
#include "boardglass.h"
#if BOARDGLASS_ENABLED
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MARK "@bg "
#define FRAMES 64              /* kept between two reports */
#define REPORT_US 500000
#define REST_US 60000          /* the loop ran on for this long and drew nothing: the screen rested, so the next frame isn't late */
#define STALL_US 20000         /* longer between two polls: something held the loop up, and that isn't rest */
#define ALONE_US 8000000       /* nobody has said anything: stop copying and reporting */
#define CHUNK 768
#define SLICE_US 3000          /* of a picture, between two frames */

static boardglass_config_t cfg;
static bool started;

/* ---------- lines out ---------- */

static char out[1536];
static size_t out_n;

static void put(const char *s, size_t n)
{
    if (n > sizeof(out) - 1 - out_n) n = sizeof(out) - 1 - out_n;
    memcpy(out + out_n, s, n);
    out_n += n;
}

static void putf(const char *format, ...)
{
    char part[96];
    va_list args;
    va_start(args, format);
    const int n = vsnprintf(part, sizeof(part), format, args);
    va_end(args);
    if (n > 0) put(part, (size_t)n < sizeof(part) ? (size_t)n : sizeof(part) - 1);
}

static void put_json(const char *s)
{
    put("\"", 1);
    for (; s && *s && out_n < sizeof(out) - 64; s++) {
        const unsigned char c = (unsigned char)*s;
        if (c == '"' || c == '\\') { put("\\", 1); put(s, 1); }
        else if (c == '\n') put("\\n", 2);
        else if (c < 32) putf("\\u%04x", c);
        else put(s, 1);
    }
    put("\"", 1);
}

static void begin(const char *id, const char *what) { out_n = 0; put(MARK, 4); put(id, strlen(id)); put(" ", 1); put(what, strlen(what)); }
static void send(void) { out[out_n++] = '\n'; cfg.write(out, out_n); }   /* whole lines only, so the log can't get in between */
static void ok(const char *id) { begin(id, "ok"); send(); }
static void err(const char *id, const char *why) { begin(id, "err "); put(why, strlen(why)); send(); }

/* ---------- the screen ---------- */

static uint16_t *copy;
static uint32_t seq, copy_from, asked_at, frame_px;   /* seq changes with the picture; the copy is whole once a frame after copy_from drew all */
static bool whole;

static void drop_sending(void);
static void live_end(void);
static void live_change(int x1, int y1, int x2, int y2);

static void watch(bool on)
{
    if (on == (copy != NULL)) return;
    drop_sending();
    live_end();
    if (on) {
        copy = cfg.borrow_screen ? cfg.borrow_screen() : malloc((size_t)cfg.width * cfg.height * 2);
        if (!copy) return;
        memset(copy, 0, (size_t)cfg.width * cfg.height * 2);
        whole = false;
        copy_from = asked_at = cfg.micros();
        if (cfg.redraw) cfg.redraw();
    } else {
        if (cfg.return_screen) cfg.return_screen(copy);
        else if (!cfg.borrow_screen) free(copy);
        copy = NULL;
    }
}

bool boardglass_watching(void) { return copy != NULL; }

void boardglass_pixels(int x, int y, int w, int h, const uint16_t *px, int stride)
{
    if (!copy) return;
    const int x1 = x < 0 ? 0 : x, y1 = y < 0 ? 0 : y;
    const int x2 = x + w > cfg.width ? cfg.width : x + w, y2 = y + h > cfg.height ? cfg.height : y + h;
    if (x1 >= x2 || y1 >= y2) return;
    for (int row = y1; row < y2; row++) memcpy(copy + row * cfg.width + x1, px + (row - y) * stride + x1 - x, (size_t)(x2 - x1) * 2);
    live_change(x1, y1, x2, y2);
    seq++;
    frame_px += (uint32_t)((x2 - x1) * (y2 - y1));
}

static uint32_t crc32(uint32_t crc, const uint8_t *p, size_t n)
{
    static const uint32_t t[16] = { 0x00000000, 0x1db71064, 0x3b6e20c8, 0x26d930ac, 0x76dc4190, 0x6b6b51f4, 0x4db26158, 0x5005713c,
                                    0xedb88320, 0xf00f9344, 0xd6d6a3e8, 0xcb61b38c, 0x9b64c2b0, 0x86d3d2d4, 0xa00ae278, 0xbdbdf21c };
    crc = ~crc;
    while (n--) {
        crc ^= *p++;
        crc = crc >> 4 ^ t[crc & 15];
        crc = crc >> 4 ^ t[crc & 15];
    }
    return ~crc;
}

static struct { uint8_t part[CHUNK]; size_t n; uint32_t bytes, crc; const char *id; } pack;

static size_t base64(char *to, const uint8_t *p, size_t n)
{
    static const char digits[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    char *at = to;
    for (size_t i = 0; i < n; i += 3) {
        const uint32_t v = (uint32_t)p[i] << 16 | (i + 1 < n ? (uint32_t)p[i + 1] << 8 : 0) | (i + 2 < n ? p[i + 2] : 0);
        *at++ = digits[v >> 18];
        *at++ = digits[v >> 12 & 63];
        *at++ = i + 1 < n ? digits[v >> 6 & 63] : '=';
        *at++ = i + 2 < n ? digits[v & 63] : '=';
    }
    return (size_t)(at - to);
}

static void pack_send(void)
{
    if (!pack.n) return;
    pack.crc = crc32(pack.crc, pack.part, pack.n);
    pack.bytes += pack.n;
    begin(pack.id, ": ");
    out_n += base64(out + out_n, pack.part, pack.n);
    send();
    pack.n = 0;
}

static void pack_16(uint16_t v)   /* low byte first */
{
    pack.part[pack.n++] = (uint8_t)v;
    pack.part[pack.n++] = (uint8_t)(v >> 8);
    if (pack.n == CHUNK) pack_send();
}

static uint16_t pixel(size_t i) { const uint16_t p = copy[i]; return cfg.swapped ? (uint16_t)(p << 8 | p >> 8) : p; }

/* A count and one pixel for a run of the same; with the top bit set, a count and that many pixels. Sending a picture takes longer
 * than drawing one, so `screen` goes out in slices between frames and measures honestly; `still` sends it whole, from one moment. */
static struct { bool on; size_t at; char id[12]; uint32_t seq; } sending;

static void send_screen(bool all_now)
{
    const size_t all = (size_t)cfg.width * cfg.height;
    const uint32_t from = cfg.micros();
    size_t i = sending.at;
    while (i < all) {
        size_t run = 1;
        while (i + run < all && run < 0x7FFF && copy[i + run] == copy[i]) run++;
        if (run > 1) {
            pack_16((uint16_t)run);
            pack_16(pixel(i));
            i += run;
        } else {
            size_t n = 1;   /* until three of the same begin */
            while (i + n < all && n < 512 && !(i + n + 2 < all && copy[i + n] == copy[i + n + 1] && copy[i + n] == copy[i + n + 2])) n++;
            pack_16((uint16_t)(0x8000 | n));
            for (size_t k = 0; k < n; k++) pack_16(pixel(i + k));
            i += n;
        }
        if (!all_now && cfg.micros() - from > SLICE_US) break;
    }
    sending.at = i;
    if (i < all) return;
    pack_send();
    sending.on = false;
    begin(sending.id, "ok ");
    putf("{\"width\":%u,\"height\":%u,\"seq\":%lu,\"bytes\":%lu,\"crc\":\"%08lx\"}", cfg.width, cfg.height, (unsigned long)sending.seq,
         (unsigned long)pack.bytes, (unsigned long)pack.crc);
    send();
}

static void drop_sending(void)
{
    if (sending.on) err(sending.id, "stopped watching");
    sending.on = false;
}

static void screen(const char *id, const char *args, bool all_now)
{
    if (!copy) { err(id, "not watching"); return; }
    if (!whole) { err(id, "no picture yet"); return; }
    if (sending.on) { err(id, "a picture is on its way already"); return; }
    if (*args && strtoul(args, NULL, 10) == seq) { begin(id, "ok {\"same\":true}"); send(); return; }
    memset(&pack, 0, sizeof(pack));
    memset(&sending, 0, sizeof(sending));
    snprintf(sending.id, sizeof(sending.id), "%s", id);
    pack.id = sending.id;
    sending.seq = seq;   /* from before the first slice: what changes meanwhile makes the next one differ */
    sending.on = true;
    send_screen(all_now);
}

/* ---------- the live picture ---------- */

/* What changed, pushed as soon as a frame is done and the line has room. All of it is packed in one go, so nothing is torn. When a lot
 * moves it goes out at half the size, which nobody sees in motion, and is made sharp when it rests. */
#define TILE 16
#define CHANGED 2
#define SOFT 1                 /* sent at half the size */
#define MOVING_US 7000         /* at most, to pack one picture; what is left goes first in the next */
#define RESTING_US 3000
#define RESTS_US 120000

static struct {
    uint8_t *tiles, *room;
    size_t size, n, sent;
    int across, down, row;
    uint32_t number, crc, changed;
    bool some, busy;           /* something isn't on the other side as it should be; a picture is on its way */
    char line[CHUNK / 3 * 4 + 16];
    size_t line_n;
} live;

static void live_end(void) { free(live.tiles); memset(&live, 0, sizeof(live)); }

static bool live_start(void)
{
    live_end();
    live.across = (cfg.width + TILE - 1) / TILE;
    live.down = (cfg.height + TILE - 1) / TILE;
    const size_t tiles = (size_t)live.across * (size_t)live.down;
    live.size = (size_t)cfg.width * cfg.height / 4;
    if (live.size > 65536) live.size = 65536;
    if (live.size < 4096) live.size = 4096;
    while (!(live.tiles = malloc(tiles + live.size)) && live.size > 4096) live.size /= 2;
    if (!live.tiles) return false;
    live.room = live.tiles + tiles;
    memset(live.tiles, CHANGED, tiles);
    live.some = true;
    return true;
}

static void live_change(int x1, int y1, int x2, int y2)
{
    if (!live.tiles) return;
    for (int y = y1 / TILE; y <= (y2 - 1) / TILE; y++) memset(live.tiles + y * live.across + x1 / TILE, CHANGED, (size_t)((x2 - 1) / TILE - x1 / TILE + 1));
    live.some = true;
    live.changed = cfg.micros();
}

/* One part of the picture, every pixel or every second one of every second row. See docs/PROTOCOL.md for the bytes. */
static uint8_t *live_area(uint8_t *to, int x1, int y1, int w, int h, int step)
{
    const uint16_t head[4] = { (uint16_t)x1, (uint16_t)y1, (uint16_t)w, (uint16_t)h };
    *to++ = (uint8_t)step;
    for (int i = 0; i < 4; i++) { *to++ = (uint8_t)head[i]; *to++ = (uint8_t)(head[i] >> 8); }
    uint16_t seen[64] = { 0 };
    uint32_t last = 0, run = 0;
    for (int y = y1; y < y1 + h; y += step) {
        const uint16_t *from = copy + (size_t)y * cfg.width + x1, *const end = from + w;
        for (; from < end; from += step) {
            uint32_t p = *from;
            if (cfg.swapped) p = (p << 8 | p >> 8) & 0xFFFF;
            if (p == last) { if (++run == 64) { *to++ = 63; run = 0; } continue; }
            if (run) { *to++ = (uint8_t)(run - 1); run = 0; }
            const uint32_t place = (p * 0x9E35u & 0xFFFF) >> 10;
            if (place < 62 && seen[place] == p) *to++ = (uint8_t)(0xC0 | place);
            else {
                seen[place] = (uint16_t)p;
                /* each colour's step from the pixel before, going round at the ends */
                const int r = (int)(((p >> 11) - (last >> 11) + 16) & 31) - 16, g = (int)(((p >> 5) - (last >> 5) + 32) & 63) - 32, b = (int)((p - last + 16) & 31) - 16;
                const int half = g >> 1, rh = r - half, bh = b - half;
                if (r >= -2 && r < 2 && g >= -2 && g < 2 && b >= -2 && b < 2) *to++ = (uint8_t)(0x40 | (r + 2) << 4 | (g + 2) << 2 | (b + 2));
                else if (rh >= -8 && rh < 8 && bh >= -8 && bh < 8) { *to++ = (uint8_t)(0x80 | (g + 32)); *to++ = (uint8_t)((rh + 8) << 4 | (bh + 8)); }
                else { *to++ = 0xFE; *to++ = (uint8_t)p; *to++ = (uint8_t)(p >> 8); }
            }
            last = p;
        }
    }
    if (run) *to++ = (uint8_t)(run - 1);
    return to;
}

/* Packs the tiles in one state; false when time or room ran out first. */
static bool live_tiles(uint8_t state, int step, uint32_t from, uint32_t most)
{
    const size_t worst = (size_t)(TILE / step) * (TILE / step) * 3;
    for (int k = 0; k < live.down; k++) {
        const int y = live.row;
        uint8_t *const row = live.tiles + y * live.across;
        for (int x = 0; x < live.across;) {
            if (row[x] != state) { x++; continue; }
            if (live.size - live.n < worst + 9 || cfg.micros() - from > most) return false;
            int end = x + 1;
            while (end < live.across && row[end] == state && live.n + 9 + worst * (size_t)(end + 1 - x) <= live.size) end++;
            const int x1 = x * TILE, x2 = end * TILE < cfg.width ? end * TILE : cfg.width, y1 = y * TILE, y2 = y1 + TILE < cfg.height ? y1 + TILE : cfg.height;
            live.n = (size_t)(live_area(live.room + live.n, x1, y1, x2 - x1, y2 - y1, step) - live.room);
            memset(row + x, step == 1 ? 0 : SOFT, (size_t)(end - x));
            x = end;
        }
        live.row = y + 1 == live.down ? 0 : y + 1;
    }
    return true;
}

static void live_pack(bool resting)
{
    if (!live.some || live.busy || !whole) return;
    const size_t tiles = (size_t)live.across * (size_t)live.down;
    const uint32_t from = cfg.micros(), most = resting ? RESTING_US : MOVING_US;
    size_t changed = 0;
    for (size_t i = 0; i < tiles; i++) changed += live.tiles[i] == CHANGED;
    const int step = resting || changed * 8 <= tiles ? 1 : 2;
    live.n = live.sent = live.crc = 0;
    if (live_tiles(CHANGED, step, from, most) && (step == 2 || live_tiles(SOFT, 1, from, RESTING_US)) && step == 1) live.some = false;
    live.busy = live.n > 0;
}

static void live_send(uint32_t from)
{
    while (live.busy) {
        if (!live.line_n) {
            if (live.sent < live.n) {
                const size_t n = live.n - live.sent < CHUNK ? live.n - live.sent : CHUNK;
                live.crc = crc32(live.crc, live.room + live.sent, n);
                memcpy(live.line, MARK "! : ", 8);
                live.line_n = 8 + base64(live.line + 8, live.room + live.sent, n);
                live.line[live.line_n++] = '\n';
                live.sent += n;
            } else {
                live.line_n = (size_t)snprintf(live.line, sizeof(live.line), MARK "! picture {\"number\":%lu,\"bytes\":%lu,\"crc\":\"%08lx\"}\n",
                                               (unsigned long)live.number, (unsigned long)live.n, (unsigned long)live.crc);
            }
        }
        if (!cfg.offer) cfg.write(live.line, live.line_n);
        else if (!cfg.offer(live.line, live.line_n)) return;   /* the line is full: go on at the next poll */
        if (live.sent == live.n && live.line[6] == 'p') { live.busy = false; live.number++; }
        live.line_n = 0;
        if (cfg.micros() - from > SLICE_US) return;
    }
}

/* ---------- speed ---------- */

static struct { uint16_t gap, work; } frames[FRAMES];   /* in units of 10 microseconds */
static uint32_t n_frames, lost, began, last_frame, ended, polled, reported;
static bool reporting, moving;

void boardglass_frame_begin(void) { if (started) { began = cfg.micros(); frame_px = 0; } }

void boardglass_frame_end(bool drawn)
{
    if (!started || !drawn) return;
    const uint32_t now = cfg.micros();
    /* A round glass is 78% of its square. A part of the screen doesn't make a picture, unless nothing more ever comes. */
    if (copy && !whole && (int32_t)(began - copy_from) >= 0 && (frame_px >= (uint32_t)cfg.width * cfg.height / 10 * 7 || now - copy_from > 2000000)) whole = true;
    if (reporting) {
        const uint32_t gap = moving ? (began - last_frame) : 0, work = (now - began) / 10;
        if (n_frames == FRAMES) lost++;
        else {
            frames[n_frames].gap = (uint16_t)(gap / 10 > 0xFFFF ? 0xFFFF : gap / 10);   /* 0: the first after a rest */
            frames[n_frames++].work = (uint16_t)(work > 0xFFFF ? 0xFFFF : work);
        }
    }
    last_frame = began;
    ended = polled = now;
    moving = true;
    live_pack(false);
}

static void report(uint32_t now)
{
    if (!reporting || now - reported < REPORT_US) return;
    begin("!", "stats ");
    putf("{\"span\":%lu,\"lost\":%lu", (unsigned long)((now - reported) / 1000), (unsigned long)lost);
    if (cfg.heap_free) putf(",\"heap\":%lu", (unsigned long)cfg.heap_free());
    if (cfg.heap_least) putf(",\"heapLeast\":%lu", (unsigned long)cfg.heap_least());
    put(",\"frames\":[", 11);
    for (uint32_t i = 0; i < n_frames; i++) putf("%s[%u,%u]", i ? "," : "", frames[i].gap, frames[i].work);
    put("]}", 2);
    send();
    n_frames = lost = 0;
    reported = now;
}

/* ---------- the finger ---------- */

static struct { int x1, y1, x2, y2; uint32_t ms, from, asked; enum { NONE, WAITS, DOWN, UP } at; char id[12]; } finger;

bool boardglass_touch(int *x, int *y, bool *pressed)
{
    if (!started || finger.at == NONE) return false;
    const uint32_t now = cfg.micros();
    if (finger.at == WAITS) { finger.from = now; finger.at = DOWN; }   /* its time runs from when it is first seen */
    const uint32_t t = (now - finger.from) / 1000;
    const float part = t >= finger.ms ? 1 : (float)t / (float)finger.ms;
    *x = finger.x1 + (int)((float)(finger.x2 - finger.x1) * part);
    *y = finger.y1 + (int)((float)(finger.y2 - finger.y1) * part);
    *pressed = t < finger.ms;
    if (!*pressed) finger.at = UP;
    return true;
}

static void touch(const char *id, const char *args)
{
    int x1, y1, x2, y2, ms;
    if (sscanf(args, "%d %d %d %d %d", &x1, &y1, &x2, &y2, &ms) != 5 || ms < 1 || ms > 30000) { err(id, "touch X1 Y1 X2 Y2 MS"); return; }
    if (finger.at != NONE) { err(id, "the finger is down already"); return; }
    finger.x1 = x1; finger.y1 = y1; finger.x2 = x2; finger.y2 = y2;
    finger.ms = (uint32_t)ms;
    finger.asked = cfg.micros();
    snprintf(finger.id, sizeof(finger.id), "%s", id);
    finger.at = WAITS;
}

static void finger_done(uint32_t now)
{
    if (finger.at == UP) { finger.at = NONE; if (*finger.id) ok(finger.id); }
    else if (finger.at == WAITS && now - finger.asked > 3000000) { finger.at = NONE; err(finger.id, "nothing on the device reads touch"); }
    else if (finger.at == DOWN && *finger.id && now - finger.from > finger.ms * 1000 + 3000000) {
        err(finger.id, "the device stopped reading touch");
        *finger.id = 0;   /* answered, but still down: the next look at it lifts it, however late */
    }
}

/* ---------- commands ---------- */

static const char *text_id;

void boardglass_text(const char *text, int x, int y, int w, int h)
{
    if (!text_id || !text || !*text) return;
    begin(text_id, "+ {\"text\":");
    put_json(text);
    putf(",\"x\":%d,\"y\":%d,\"w\":%d,\"h\":%d}", x, y, w, h);
    send();
}

static void hello(const char *id)
{
    begin(id, "ok {\"protocol\":1,\"name\":");
    put_json(cfg.name ? cfg.name : "Device");
    put(",\"board\":", 9);
    put_json(cfg.board ? cfg.board : "");
    put(",\"version\":", 11);
    put_json(cfg.version ? cfg.version : "");
    putf(",\"width\":%u,\"height\":%u,\"round\":%s,\"texts\":%s,\"actions\":[", cfg.width, cfg.height, cfg.round ? "true" : "false", cfg.texts ? "true" : "false");
    for (int i = 0; i < cfg.n_actions; i++) {
        if (i) put(",", 1);
        put_json(cfg.actions[i].name);
    }
    put("]}", 2);
    send();
}

static void run(char *line)
{
    char id[12], what[16];
    int used = 0;
    if (sscanf(line, "%11s %15s %n", id, what, &used) < 2) return;
    const char *args = line + used;
    if (!strcmp(what, "hello")) hello(id);
    else if (!strcmp(what, "screen")) screen(id, args, false);
    else if (!strcmp(what, "still")) screen(id, args, true);
    else if (!strcmp(what, "touch")) touch(id, args);
    else if (!strcmp(what, "live")) {
        if (strcmp(args, "on")) { live_end(); ok(id); }
        else if (!copy) err(id, "not watching");
        else if (!live_start()) err(id, "no memory for a live picture");
        else ok(id);
    }
    else if (!strcmp(what, "watch")) {
        watch(!strcmp(args, "on"));
        if (!strcmp(args, "on") && !copy) err(id, "no memory for a copy of the screen");
        else ok(id);
    } else if (!strcmp(what, "stats")) {
        reporting = !strcmp(args, "on");
        n_frames = lost = 0;
        reported = cfg.micros();
        ok(id);
    } else if (!strcmp(what, "texts")) {
        text_id = id;
        if (cfg.texts) cfg.texts();
        text_id = NULL;
        ok(id);
    } else if (!strcmp(what, "action")) {
        for (int i = 0; i < cfg.n_actions; i++)
            if (!strcmp(args, cfg.actions[i].name)) { cfg.actions[i].run(); ok(id); return; }
        err(id, "no such action");
    } else if (!strcmp(what, "ping")) ok(id);
    else err(id, "unknown command");
}

void boardglass_start(const boardglass_config_t *config)
{
    cfg = *config;
    started = cfg.read && cfg.write && cfg.micros && cfg.width && cfg.height;
    if (!started) return;
    begin("!", "ready");   /* whoever listens says hello now, also after a restart */
    send();
}

void boardglass_poll(void)
{
    static char line[128];
    static size_t n;
    static uint32_t heard;
    char some[64];
    if (!started) return;
    for (int got; (got = cfg.read(some, sizeof(some))) > 0;) {
        for (int i = 0; i < got; i++) {
            if (some[i] != '\n' && some[i] != '\r') { if (n < sizeof(line)) line[n++] = some[i]; continue; }
            if (n > 4 && n < sizeof(line)) {
                line[n] = 0;
                if (!memcmp(line, MARK, 4)) { heard = cfg.micros(); run(line + 4); }
            }
            n = 0;
        }
    }
    const uint32_t now = cfg.micros();   /* after the commands, which note when they came */
    if (sending.on) send_screen(false);
    if (now - live.changed > RESTS_US) live_pack(true);
    live_send(now);
    if (copy && !whole && now - asked_at > 200000) { asked_at = now; if (cfg.redraw) cfg.redraw(); }   /* the app may have been too busy to hear it */
    finger_done(now);
    if (now - polled > STALL_US) ended = now;   /* count the rest from here */
    else if (now - ended > REST_US) moving = false;
    polled = now;
    report(now);
    if ((copy || reporting) && now - heard > ALONE_US) { watch(false); reporting = false; }
}
#endif
