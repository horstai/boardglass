#include "knot.h"
#include <math.h>
#include <string.h>
#ifdef ESP_PLATFORM
#include "esp_attr.h"
#else
#define IRAM_ATTR
#define DRAM_ATTR
#endif

#define RINGS 168
#define SIDES 12
#define VERTS (RINGS * SIDES)
#define FACING (VERTS * 5 / 8)          /* of as many quads as there are corners, at most this many face the eye; about half do */
#define PLACES (FACING * 2)             /* and lie in this many bands together */
#define BANDS ((KNOT_MOST + KNOT_BAND - 1) / KNOT_BAND)
#define SPARKS 56
#define KNOTS 3
#define GLOSS 128              /* the picture of the light, by where a surface faces */
#define HUES 32
#define CELL 16
#define TAU 6.2831853f

typedef struct { float x, y, z; } v3;
/* A corner on the screen, in whole numbers: x and y in 64ths of a pixel, u and v in 256ths, and near, which is 1 / distance,
 * because that is straight across a flat tile. Small, and quicker than floats: the chip turns those into pixels slowly. */
typedef struct { int16_t x, y; uint16_t near; int16_t u, v; } vertex;
typedef struct { int16_t x, y; uint16_t near, color; } spark;

static int W, H, n_bands;
static bool is_round, swap_bytes, all_next, all_always;
static uint8_t gloss[GLOSS * GLOSS];
static uint16_t paint[HUES][256];
static v3 shapes[KNOTS][RINGS];
static float ring_cos[SIDES], ring_sin[SIDES];
static uint32_t now_in[BANDS], before[BANDS];   /* what each band covers, now and in the last frame: a bit for every CELL pixels across */
/* All that drawing needs to know. There are two, so that one frame can be worked out while the one before is still being drawn. */
typedef struct {
    vertex verts[VERTS];
    uint16_t order[PLACES];                 /* quads, band after band */
    uint16_t first[BANDS + 1];
    uint8_t hue_of[RINGS];
    spark sparks[SPARKS];
    struct { knot_area_t area[KNOT_AREAS]; int n; uint8_t of[32]; } parts[BANDS];   /* what to draw of a band, and which part a cell is in */
} scene;
static scene scenes[2];
static int latest;

static int shape_from, shape_to;
static float tied = 1, hold;                /* how far into the next shape, and how long this one has been there */
static float turn_x = 0.5f, turn_y, speed_x, speed_y = 0.7f;
static bool held;
static int held_x, held_y;
static float moved_x, moved_y;

static v3 add(v3 a, v3 b, float k) { return (v3){ a.x + b.x * k, a.y + b.y * k, a.z + b.z * k }; }
static v3 cross(v3 a, v3 b) { return (v3){ a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x }; }
static float dot(v3 a, v3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
/* Dividing and square roots are functions on this chip, called thousands of times a frame. These are good to six digits. */
static inline float over(float x)            /* 1 / x */
{
    union { float f; uint32_t i; } n = { .f = x };
    n.i = (n.i & 0x80000000u) | (0x7EF311C7u - (n.i & 0x7FFFFFFFu));
    n.f *= 2 - x * n.f;
    n.f *= 2 - x * n.f;
    return n.f * (2 - x * n.f);
}
static inline float over_root(float x)       /* 1 / sqrt(x) */
{
    union { float f; uint32_t i; } n = { .f = x };
    n.i = 0x5F3759DFu - (n.i >> 1);
    n.f *= 1.5f - .5f * x * n.f * n.f;
    n.f *= 1.5f - .5f * x * n.f * n.f;
    return n.f * (1.5f - .5f * x * n.f * n.f);
}
static float waves[257];
static inline float wave(float x)            /* sin(x), straight between 256 points */
{
    const float at = x * (256 / TAU);
    const int i = (int)at - (at < 0);
    const float a = waves[i & 255];
    return a + (waves[(i & 255) + 1] - a) * (at - (float)i);
}
static v3 unit(v3 a) { const float k = over_root(dot(a, a) + 1e-12f); return (v3){ a.x * k, a.y * k, a.z * k }; }
static float clamp(float x, float lo, float hi) { return x < lo ? lo : x > hi ? hi : x; }
static float smooth(float a, float b, float x) { x = clamp((x - a) / (b - a), 0, 1); return x * x * (3 - 2 * x); }

static uint16_t rgb(float r, float g, float b)
{
    const int R = (int)(clamp(r, 0, 1) * 31 + .5f), G = (int)(clamp(g, 0, 1) * 63 + .5f), B = (int)(clamp(b, 0, 1) * 31 + .5f);
    const uint16_t c = (uint16_t)(R << 11 | G << 5 | B);
    return swap_bytes ? (uint16_t)(c << 8 | c >> 8) : c;
}

/* A studio: a large soft box above left, a strip of light on the right, a faint floor, and dark where the surface turns away. */
static void light_studio(void)
{
    for (int j = 0; j < GLOSS; j++)
        for (int i = 0; i < GLOSS; i++) {
            float x = (i + .5f) / GLOSS * 2 - 1, y = (j + .5f) / GLOSS * 2 - 1, d = x * x + y * y;
            if (d > .998f) { const float k = sqrtf(.998f / d); x *= k; y *= k; d = .998f; }
            const float z = sqrtf(1 - d);
            const v3 away = { 2 * z * x, 2 * z * y, 2 * z * z - 1 };   /* where the eye's ray bounces to */
            const float facing = clamp(-.45f * x - .65f * y + .61f * z, 0, 1);
            float s = .05f + .62f * facing;
            s += .9f * smooth(-.78f, -.66f, away.x) * smooth(-.02f, -.14f, away.x) * smooth(-.86f, -.76f, away.y) * smooth(-.24f, -.34f, away.y);
            s += .55f * smooth(.74f, .8f, away.x) * smooth(.98f, .93f, away.x) * smooth(-.6f, -.3f, away.y) * smooth(.6f, .3f, away.y);
            s += .16f * smooth(.35f, .95f, away.y);
            s *= smooth(.0f, .30f, z);
            gloss[j * GLOSS + i] = (uint8_t)(clamp(s / 1.5f, 0, 1) * 255);
        }
    for (int h = 0; h < HUES; h++) {
        const float a = TAU * h / HUES;
        /* Copper, rose, violet, blue, and back: never through green, which would make it a toy. */
        const float r = .62f + .40f * cosf(a), g = .30f + .16f * cosf(a * 2 + .5f), b = .58f - .42f * cosf(a + .35f);
        for (int i = 0; i < 256; i++) {
            const float s = i / 255.0f * 1.5f, body = s < 1 ? s : 1, white = smooth(.72f, 1.45f, s), deep = 1 - body;
            paint[h][i] = rgb(body * (r + .10f * deep) + white * (1 - r), body * g * (1 - .35f * deep) + white * (1 - g), body * (b + .22f * deep) + white * (1 - b));
        }
    }
}

void knot_start(int w, int h, bool round, bool swapped)
{
    W = w; H = h; is_round = round; swap_bytes = swapped;
    n_bands = (h + KNOT_BAND - 1) / KNOT_BAND;
    for (int i = 0; i <= 256; i++) waves[i] = sinf(TAU * i / 256);
    light_studio();
    static const struct { int p, q; float R, r; } knots[KNOTS] = { { 2, 3, 1.0f, .46f }, { 3, 4, 1.02f, .42f }, { 2, 5, 1.06f, .40f } };
    for (int k = 0; k < KNOTS; k++)
        for (int i = 0; i < RINGS; i++) {
            const float s = TAU * i / RINGS, p = knots[k].p * s, q = knots[k].q * s, out = knots[k].R + knots[k].r * cosf(q);
            shapes[k][i] = (v3){ out * cosf(p), out * sinf(p), knots[k].r * 1.25f * sinf(q) };
        }
    for (int i = 0; i < SIDES; i++) { ring_cos[i] = cosf(TAU * i / SIDES); ring_sin[i] = sinf(TAU * i / SIDES); }
    all_next = true;
}

int knot_bands(void) { return n_bands; }
void knot_whole(void) { all_next = true; }
void knot_always_whole(bool on) { all_always = on; }

void knot_next(void)
{
    if (tied < 1) return;
    shape_from = shape_to;
    shape_to = (shape_to + 1) % KNOTS;
    tied = 0;
}

void knot_finger(int x, int y, bool pressed)
{
    if (pressed && held) { moved_x += x - held_x; moved_y += y - held_y; }
    held = pressed;
    held_x = x;
    held_y = y;
}

static void cover(int y1, int y2, int x1, int x2)
{
    if (y2 < 0 || y1 >= H || x2 < 0 || x1 >= W) return;
    const int a = y1 < 0 ? 0 : y1 / KNOT_BAND, b = y2 >= H ? n_bands - 1 : y2 / KNOT_BAND;
    const int l = x1 < 0 ? 0 : x1 / CELL, r = (x2 >= W ? W - 1 : x2) / CELL;
    const uint32_t cells = (2u << r) - (1u << l);
    for (int i = a; i <= b; i++) now_in[i] |= cells;
}

/* What of a band goes to the screen: where something is, and where something was. The holes between are left out when they are wide
 * enough to be worth another trip. A quad never lies across a hole, so it belongs to one part. */
static void part(scene *s, int b, uint32_t cells, int reach)
{
    const int y = b * KNOT_BAND, h = H - y < KNOT_BAND ? H - y : KNOT_BAND, mid = W / 2;
    s->parts[b].n = 0;
    memset(s->parts[b].of, KNOT_AREAS, sizeof(s->parts[b].of));
    for (int i = 0; i * CELL < W;) {
        if (!(cells >> i & 1)) { i++; continue; }
        int end = i + 1;
        for (int k = end; k * CELL < W && (k <= end + 1 || s->parts[b].n == KNOT_AREAS - 1); k++) if (cells >> k & 1) end = k + 1;
        int l = i * CELL, r = end * CELL < W ? end * CELL : W;
        if (l < mid - reach) l = mid - reach;
        if (r > mid + reach) r = mid + reach;
        l = l < 0 ? 0 : l & ~1;          /* many panels only take even beginnings and odd ends */
        r = r > W ? W : (r + 1) & ~1;
        if (l < r) {
            memset(s->parts[b].of + i, s->parts[b].n, (size_t)(end - i));
            s->parts[b].area[s->parts[b].n++] = (knot_area_t){ l, y, r - l, h };
        }
        i = end;
    }
}

static void move(float dt)
{
    const float per = 3.2f / (W < H ? W : H);
    if (held) {
        const float k = dt > 0 ? per / dt : 0;
        turn_y += moved_x * per;
        turn_x -= moved_y * per;
        speed_y += (moved_x * k - speed_y) * .35f;
        speed_x += (-moved_y * k - speed_x) * .35f;
    } else {
        turn_y += speed_y * dt;
        turn_x += speed_x * dt;
        const float slow = 1 - expf(-dt * 1.1f);
        speed_y += (.7f - speed_y) * slow;
        speed_x += (.23f - speed_x) * slow;
    }
    moved_x = moved_y = 0;
    if (tied < 1) { tied += dt / 1.9f; if (tied >= 1) { tied = 1; hold = 0; } }
    else if ((hold += dt) > 4.5f) knot_next();
}

int IRAM_ATTR knot_frame(uint32_t now_us)
{
    scene *const s = &scenes[latest ^= 1];
    static uint32_t last;
    static float t;
    static v3 centre[RINGS];
    float dt = last ? (now_us - last) * 1e-6f : 0;
    last = now_us;
    if (dt > .1f) dt = .1f;
    t += dt;
    move(dt);

    /* The line the tube follows, with a small overshoot when a knot is tied. */
    const float e = tied, mix = e * e * (3 - 2 * e) + .10f * sinf(e * TAU / 2) * sinf(e * TAU);
    for (int i = 0; i < RINGS; i++) centre[i] = add(shapes[shape_from][i], add(shapes[shape_to][i], shapes[shape_from][i], -1), mix);

    /* A frame that is carried along it, and turned a little at every ring so that the end meets the beginning. */
    static v3 side1[RINGS], side2[RINGS];
    v3 ahead = unit(add(centre[1], centre[RINGS - 1], -1)), n = unit(cross(ahead, (v3){ .1f, .2f, 1 }));
    for (int i = 0; i < RINGS; i++) {
        ahead = unit(add(centre[i + 1 == RINGS ? 0 : i + 1], centre[i ? i - 1 : RINGS - 1], -1));
        n = unit(add(n, ahead, -dot(n, ahead)));
        side1[i] = n;
        side2[i] = cross(ahead, n);
    }
    ahead = unit(add(centre[1], centre[RINGS - 1], -1));
    const v3 end = unit(add(n, ahead, -dot(n, ahead)));
    const float off = atan2f(dot(end, side2[0]), dot(end, side1[0]));

    const float cx = cosf(turn_x), sx = sinf(turn_x), cy = cosf(turn_y), sy = sinf(turn_y);
    const float size = (W < H ? W : H) * 1.16f, mx = W * .5f, my = H * .5f;
#define LOOK(p) ({ const v3 q = (p); const float z1 = q.z * cy - q.x * sy; (v3){ q.x * cy + q.z * sy, q.y * cx - z1 * sx, q.y * sx + z1 * cx }; })
    const float step_c = cosf(-off / RINGS), step_s = sinf(-off / RINGS);
    float rc = 1, rs = 0;
    vertex *out = s->verts;
    for (int i = 0; i < RINGS; i++) {
        const v3 c = LOOK(centre[i]), a = LOOK(side1[i]), b = LOOK(side2[i]);
        const v3 a2 = { a.x * rc + b.x * rs, a.y * rc + b.y * rs, a.z * rc + b.z * rs }, b2 = { b.x * rc - a.x * rs, b.y * rc - a.y * rs, b.z * rc - a.z * rs };
        const float keep = rc * step_c - rs * step_s;
        rs = rs * step_c + rc * step_s;
        rc = keep;
        const float thick = .235f * (1 + .16f * wave(i * (TAU * 6 / RINGS) - t * 3.4f));
        for (int k = 0; k < SIDES; k++, out++) {
            const v3 f = { a2.x * ring_cos[k] + b2.x * ring_sin[k], a2.y * ring_cos[k] + b2.y * ring_sin[k], a2.z * ring_cos[k] + b2.z * ring_sin[k] };
            const float near = over(4.6f - (c.z + f.z * thick));
            const float grow = near * size * 64;
            out->x = (int16_t)(mx * 64 + (c.x + f.x * thick) * grow);
            out->y = (int16_t)(my * 64 + (c.y + f.y * thick) * grow);
            out->near = (uint16_t)(near * 180000.0f);
            out->u = (int16_t)((f.x * .5f + .5f) * ((GLOSS - 1) * 256));
            out->v = (int16_t)((f.y * .5f + .5f) * ((GLOSS - 1) * 256));
        }
        s->hue_of[i] = (uint8_t)((int)(i * (HUES * 2.0f / RINGS) + t * (HUES * .11f)) % HUES);
    }

    /* Which quads face the eye, and which bands they touch. */
    memset(now_in, 0, sizeof(now_in));
    static uint16_t count[BANDS + 1];
    static struct { uint16_t quad; uint8_t from, to; } seen[FACING];
    int n_seen = 0;
    memset(count, 0, sizeof(count));
    const vertex *here = s->verts;
    for (int ring = 0; ring < RINGS; ring++, here += SIDES) {
        const vertex *const on = ring + 1 == RINGS ? s->verts : here + SIDES;
        for (int side = 0, next = 1; side < SIDES && n_seen < FACING; side++, next = next + 1 == SIDES ? 0 : next + 1) {
            const vertex *a = here + side, *b = here + next, *c = on + side, *d = on + next;
            if ((d->x - a->x) * (b->y - c->y) - (d->y - a->y) * (b->x - c->x) >= 0) continue;
            int top = a->y, low = top, l = a->x, r = l;
#define REACH(p) if (p->y < top) top = p->y; if (p->y > low) low = p->y; if (p->x < l) l = p->x; if (p->x > r) r = p->x
            REACH(b); REACH(c); REACH(d);
#undef REACH
            top >>= 6; low >>= 6;
            if (low < 0 || top >= H) continue;
            if (top < 0) top = 0;
            if (low >= H) low = H - 1;
            cover(top, low, l >> 6, (r >> 6) + 1);
            const int from = top / KNOT_BAND, to = low / KNOT_BAND;
            seen[n_seen].quad = (uint16_t)(ring * SIDES + side);
            seen[n_seen].from = (uint8_t)from;
            seen[n_seen].to = (uint8_t)to;
            n_seen++;
            for (int k = from; k <= to; k++) count[k]++;
        }
    }
    static uint16_t fill[BANDS];
    s->first[0] = 0;
    for (int b = 0; b < n_bands; b++) {
        fill[b] = s->first[b];
        s->first[b + 1] = (uint16_t)(s->first[b] + count[b] > PLACES ? PLACES : s->first[b] + count[b]);
    }
    for (int i = 0; i < n_seen; i++)
        for (int k = seen[i].from; k <= seen[i].to; k++)
            if (fill[k] < s->first[k + 1]) s->order[fill[k]++] = seen[i].quad;

    /* Sparks that circle it, in front of it and behind it. */
    for (int i = 0; i < SPARKS; i++) {
        const float own = i * 2.399963f, lane = 1.15f + .42f * ((i * 37) % SPARKS) / SPARKS, a = own + t * (.5f + .35f * ((i * 17) % 7) / 7);
        const v3 p = LOOK(((v3){ lane * wave(a + TAU / 4), lane * wave(a) * .94f, .62f * wave(own * 3 + t * .8f) }));
        const float near = over(4.6f - p.z), glow = .35f + .65f * fabsf(wave(own * 5 + t * 1.7f));
        s->sparks[i].x = (int16_t)(mx + p.x * near * size);
        s->sparks[i].y = (int16_t)(my + p.y * near * size);
        s->sparks[i].near = (uint16_t)(near * 180000.0f);
        s->sparks[i].color = rgb(glow, glow * .82f, glow * (.62f + .38f * (i & 1)));
        cover(s->sparks[i].y - 1, s->sparks[i].y + 1, s->sparks[i].x - 1, s->sparks[i].x + 1);
    }
#undef LOOK

    const float rim = W * .5f;
    for (int b = 0; b < n_bands; b++) {
        int reach = W;
        if (is_round) {   /* the corners of a round glass are never seen */
            const float y1 = b * KNOT_BAND, y2 = y1 + KNOT_BAND, d = y1 > my ? y1 - my : y2 < my ? my - y2 : 0;
            reach = d >= rim ? 0 : (int)sqrtf(rim * rim - d * d) + 1;
        }
        part(s, b, all_next || all_always ? 0xFFFFFFFFu : now_in[b] | before[b], reach);
        before[b] = now_in[b];
    }
    all_next = false;
    return latest;
}

/* Where the side from p to q crosses the middle of each row of this band: the first pixel to its right. Two quads that share a
 * side get the same answer, so there is never a gap between them. */
static inline __attribute__((always_inline)) void edge(const vertex *p, const vertex *q, int16_t *at, int y0, int h)
{
    if (q->y < p->y) { const vertex *s = p; p = q; q = s; }
    int top = (p->y + 31) >> 6, low = (q->y + 31) >> 6;   /* a row belongs to it when the middle of the row does */
    if (top < y0) top = y0;
    if (low > y0 + h) low = y0 + h;
    if (top >= low) return;
    const int32_t step = ((q->x - p->x) * 65536) / (q->y - p->y);
    int32_t x = p->x * 1024 + ((step * (top * 64 + 32 - p->y)) >> 6) + 0x7FFF;
    for (at += top - y0; top < low; top++, x += step) *at++ = (int16_t)(x >> 16);
}

/* Four corners that face the eye, a b d c around it, drawn in one go as if they were flat; the tube is fine enough for that. */
static inline __attribute__((always_inline)) void quad(const vertex *a, const vertex *b, const vertex *c, const vertex *d, const uint16_t *ink,
                                                       uint16_t *px, uint16_t *depth, int x0, int y0, int w, int h)
{
    int top = a->y, low = top;
    if (b->y < top) top = b->y; else if (b->y > low) low = b->y;
    if (c->y < top) top = c->y; else if (c->y > low) low = c->y;
    if (d->y < top) top = d->y; else if (d->y > low) low = d->y;
    top = (top + 31) >> 6;
    low = (low + 31) >> 6;
    if (top < y0) top = y0;
    if (low > y0 + h) low = y0 + h;
    if (top >= low) return;

    int16_t from[KNOT_BAND], to[KNOT_BAND];
#define SIDE(p, q) edge(p, q, q->y < p->y ? to : from, y0, h)   /* going down is on the left */
    SIDE(a, c); SIDE(c, d); SIDE(d, b); SIDE(b, a);
#undef SIDE

    /* near, u and v are planes over the screen, laid through the two diagonals: their steps to the right and down, near in 16.16,
     * v and u in 7.9 in one number. */
    const int px1 = d->x - a->x, py1 = d->y - a->y, px2 = b->x - c->x, py2 = b->y - c->y, area = px1 * py2 - px2 * py1;
    if (area > -96 && area < 96) return;
    const float k = 64 * over((float)area);
#define RIGHT(f, scale) (int32_t)((float)((d->f - a->f) * py2 - (b->f - c->f) * py1) * (k * (scale)))
#define DOWN(f, scale) (int32_t)((float)((b->f - c->f) * px1 - (d->f - a->f) * px2) * (k * (scale)))
    const int32_t nr = RIGHT(near, 65536), nd = DOWN(near, 65536), ur = RIGHT(u, 2), ud = DOWN(u, 2), vr = RIGHT(v, 2), vd = DOWN(v, 2);
#undef RIGHT
#undef DOWN
    const uint32_t tr = ((uint32_t)vr << 16) + (uint32_t)ur, td = ((uint32_t)vd << 16) + (uint32_t)ud;
    /* All three in the middle of the pixel at (xa, top), from the middle of the four. */
    const int mx = (a->x + b->x + c->x + d->x) >> 2, my = (a->y + b->y + c->y + d->y) >> 2;
    const int xa = mx >> 6, fx = 32 - (mx & 63), fy = 32 - (my & 63), down = top - (my >> 6);
    uint32_t n0 = (((uint32_t)a->near + b->near + c->near + d->near) << 14) + (uint32_t)((nr >> 6) * fx + (nd >> 6) * fy) + (uint32_t)nd * (uint32_t)down;
    const int32_t u0 = ((a->u + b->u + c->u + d->u) >> 1) + ((ur * fx + ud * fy) >> 6) + ud * down,
                  v0 = ((a->v + b->v + c->v + d->v) >> 1) + ((vr * fx + vd * fy) >> 6) + vd * down;
    uint32_t t0 = ((uint32_t)v0 << 16) + (uint32_t)u0;

    uint16_t *row = px + (top - y0) * w - x0, *deep = depth + (top - y0) * w - x0;
    for (int y = top; y < low; y++, row += w, deep += w, n0 += (uint32_t)nd, t0 += td) {
        int l = from[y - y0], r = to[y - y0];
        if (l < x0) l = x0;
        if (r > x0 + w) r = x0 + w;
        int left = r - l;
        if (left <= 0) continue;
        uint32_t n = n0 + (uint32_t)nr * (uint32_t)(l - xa), t = t0 + tr * (uint32_t)(l - xa);
        uint16_t *out = row + l, *far = deep + l;
        for (; left > 0; left--) {
            const uint32_t now = n >> 16;
            if (now > *far) {
                *far = (uint16_t)now;
                *out = ink[gloss[(t >> 25) * GLOSS + (t >> 9 & (GLOSS - 1))]];
            }
            n += (uint32_t)nr; t += tr; out++; far++;
        }
    }
}

bool knot_still(int frame, int band) { return scenes[frame].parts[band].n == 0; }

int IRAM_ATTR knot_band(int frame, int band, uint16_t *px, uint16_t *depth, const knot_area_t **areas)
{
    const scene *const s = &scenes[frame];
    const int n = s->parts[band].n, y0 = band * KNOT_BAND;
    const knot_area_t *const area = *areas = s->parts[band].area;
    size_t at[KNOT_AREAS + 1];
    at[0] = 0;
    for (int i = 0; i < n; i++) at[i + 1] = at[i] + (size_t)(area[i].w * area[i].h);
    memset(px, 0, at[n] * 2);
    memset(depth, 0, at[n] * 2);
    for (int i = s->first[band]; i < s->first[band + 1]; i++) {
        const int q = s->order[i], ring = q / SIDES, side = q - ring * SIDES;
        const vertex *const here = s->verts + ring * SIDES, *const on = ring + 1 == RINGS ? s->verts : here + SIDES;
        const int next = side + 1 == SIDES ? 0 : side + 1, x = here[side].x >> 6;
        const int p = s->parts[band].of[x < 0 ? 0 : x >= W ? (W - 1) / CELL : x / CELL];
        if (p >= n) continue;
        quad(here + side, here + next, on + side, on + next, paint[s->hue_of[ring]], px + at[p], depth + at[p], area[p].x, y0, area[p].w, area[p].h);
    }
    for (int i = 0; i < SPARKS; i++) {
        const int sx = s->sparks[i].x, sy = s->sparks[i].y - y0;
        if (sx < 0 || sx >= W || sy < -1 || sy > KNOT_BAND) continue;
        const int p = s->parts[band].of[sx / CELL];
        if (p >= n) continue;
        const int w = area[p].w;
        for (int dy = -1; dy <= 1; dy++)
            for (int dx = -1; dx <= 1; dx++) {
                if (dx && dy) continue;
                const int x = sx + dx - area[p].x, y = sy + dy;
                if (x >= 0 && x < w && y >= 0 && y < area[p].h && s->sparks[i].near > depth[at[p] + (size_t)(y * w + x)]) px[at[p] + (size_t)(y * w + x)] = s->sparks[i].color;
            }
    }
    return n;
}
