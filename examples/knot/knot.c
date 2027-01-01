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
#define TRIS (VERTS * 2)
#define FACING (TRIS * 5 / 8)         /* at most this many face the eye at once; about half do */
#define PLACES (FACING * 2)           /* and lie in this many bands together */
#define BANDS ((KNOT_MOST + KNOT_BAND - 1) / KNOT_BAND)
#define SPARKS 56
#define KNOTS 3
#define GLOSS 128              /* the picture of the light, by where a surface faces */
#define HUES 32
#define TAU 6.2831853f

typedef struct { float x, y, z; } v3;
typedef struct { float x, y, near, u, v; } vertex;   /* on the screen; near is 1 / distance, which is straight across a triangle */
typedef struct { int16_t x, y; uint16_t near, color; } spark;

static int W, H, n_bands;
static bool is_round, swap_bytes, all_next, all_always;
static uint8_t gloss[GLOSS * GLOSS];
static uint16_t paint[HUES][256];
static v3 shapes[KNOTS][RINGS];
static float ring_cos[SIDES], ring_sin[SIDES];
static vertex verts[VERTS];
static uint16_t order[PLACES];            /* triangles, band after band */
static uint16_t first[BANDS + 1];
static uint8_t hue_of[RINGS];
static spark sparks[SPARKS];
static struct { int16_t l, r; } span[BANDS], before[BANDS];   /* what each band covers, now and in the last frame */

static int shape_from, shape_to;
static float tied = 1, hold;                /* how far into the next shape, and how long this one has been there */
static float turn_x = 0.5f, turn_y, speed_x, speed_y = 0.7f;
static bool held;
static int held_x, held_y;
static float moved_x, moved_y;

static v3 add(v3 a, v3 b, float k) { return (v3){ a.x + b.x * k, a.y + b.y * k, a.z + b.z * k }; }
static v3 cross(v3 a, v3 b) { return (v3){ a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x }; }
static float dot(v3 a, v3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static v3 unit(v3 a) { const float k = 1 / sqrtf(dot(a, a) + 1e-12f); return (v3){ a.x * k, a.y * k, a.z * k }; }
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
    light_studio();
    static const struct { int p, q; float R, r; } knots[KNOTS] = { { 2, 3, 1.0f, .46f }, { 3, 4, 1.02f, .42f }, { 2, 5, 1.06f, .40f } };
    for (int k = 0; k < KNOTS; k++)
        for (int i = 0; i < RINGS; i++) {
            const float s = TAU * i / RINGS, p = knots[k].p * s, q = knots[k].q * s, out = knots[k].R + knots[k].r * cosf(q);
            shapes[k][i] = (v3){ out * cosf(p), out * sinf(p), knots[k].r * 1.25f * sinf(q) };
        }
    for (int i = 0; i < SIDES; i++) { ring_cos[i] = cosf(TAU * i / SIDES); ring_sin[i] = sinf(TAU * i / SIDES); }
    for (int b = 0; b < n_bands; b++) { before[b].l = 0; before[b].r = (int16_t)(w - 1); }
    all_next = true;
}

int knot_bands(void) { return n_bands; }
void knot_whole(void) { all_next = true; }
void knot_always_whole(bool on) { all_always = on; all_next = true; }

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
    if (y2 < 0 || y1 >= H) return;
    const int a = y1 < 0 ? 0 : y1 / KNOT_BAND, b = y2 >= H ? n_bands - 1 : y2 / KNOT_BAND;
    for (int i = a; i <= b; i++) {
        if (x1 < span[i].l) span[i].l = (int16_t)x1;
        if (x2 > span[i].r) span[i].r = (int16_t)x2;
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

/* The corners of triangle t: two for every four neighbours on the tube. */
static inline void corners(int t, int *a, int *b, int *c)
{
    const int quad = t >> 1, ring = quad / SIDES, side = quad % SIDES;
    const int on = ring + 1 == RINGS ? 0 : ring + 1, next = side + 1 == SIDES ? 0 : side + 1;
    const int v00 = ring * SIDES + side, v01 = ring * SIDES + next, v10 = on * SIDES + side, v11 = on * SIDES + next;
    *a = v00;
    if (t & 1) { *b = v11; *c = v01; } else { *b = v10; *c = v11; }
}

void IRAM_ATTR knot_frame(uint32_t now_us)
{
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
    vertex *out = verts;
    for (int i = 0; i < RINGS; i++) {
        const v3 c = LOOK(centre[i]), a = LOOK(side1[i]), b = LOOK(side2[i]);
        const v3 a2 = { a.x * rc + b.x * rs, a.y * rc + b.y * rs, a.z * rc + b.z * rs }, b2 = { b.x * rc - a.x * rs, b.y * rc - a.y * rs, b.z * rc - a.z * rs };
        const float keep = rc * step_c - rs * step_s;
        rs = rs * step_c + rc * step_s;
        rc = keep;
        const float thick = .235f * (1 + .16f * sinf(TAU * 6 * i / RINGS - t * 3.4f));
        for (int k = 0; k < SIDES; k++, out++) {
            const v3 f = { a2.x * ring_cos[k] + b2.x * ring_sin[k], a2.y * ring_cos[k] + b2.y * ring_sin[k], a2.z * ring_cos[k] + b2.z * ring_sin[k] };
            const float near = 1 / (4.6f - (c.z + f.z * thick));
            out->x = mx + (c.x + f.x * thick) * near * size;
            out->y = my + (c.y + f.y * thick) * near * size;
            out->near = near * 180000.0f;
            out->u = (f.x * .5f + .5f) * (GLOSS - 1);
            out->v = (f.y * .5f + .5f) * (GLOSS - 1);
        }
        hue_of[i] = (uint8_t)((int)(HUES * (2.0f * i / RINGS + t * .11f)) % HUES);
    }

    /* Which triangles face the eye, and which bands they touch. */
    for (int b = 0; b < n_bands; b++) { span[b].l = (int16_t)W; span[b].r = -1; }
    static uint16_t count[BANDS + 1];
    static struct { uint16_t t; uint8_t from, to; } seen[FACING];
    int n_seen = 0;
    memset(count, 0, sizeof(count));
    for (int q = 0; q < TRIS && n_seen < FACING; q++) {
        int ia, ib, ic;
        corners(q, &ia, &ib, &ic);
        const vertex *a = &verts[ia], *b = &verts[ib], *c = &verts[ic];
        if ((b->x - a->x) * (c->y - a->y) - (b->y - a->y) * (c->x - a->x) >= 0) continue;
        float top = a->y, low = a->y, l = a->x, r = a->x;
        if (b->y < top) top = b->y; else if (b->y > low) low = b->y;
        if (c->y < top) top = c->y; else if (c->y > low) low = c->y;
        if (b->x < l) l = b->x; else if (b->x > r) r = b->x;
        if (c->x < l) l = c->x; else if (c->x > r) r = c->x;
        int y1 = (int)top, y2 = (int)low;
        if (low < 0 || y1 >= H) continue;
        if (y2 >= H) y2 = H - 1;
        if (top < 0) y1 = 0;
        cover(y1, y2, (int)l, (int)r + 1);
        seen[n_seen].t = (uint16_t)q;
        seen[n_seen].from = (uint8_t)(y1 / KNOT_BAND);
        seen[n_seen].to = (uint8_t)(y2 / KNOT_BAND);
        for (int k = seen[n_seen].from; k <= seen[n_seen].to; k++) count[k]++;
        n_seen++;
    }
    static uint16_t fill[BANDS];
    first[0] = 0;
    for (int b = 0; b < n_bands; b++) {
        fill[b] = first[b];
        first[b + 1] = (uint16_t)(first[b] + count[b] > PLACES ? PLACES : first[b] + count[b]);
    }
    for (int i = 0; i < n_seen; i++)
        for (int k = seen[i].from; k <= seen[i].to; k++)
            if (fill[k] < first[k + 1]) order[fill[k]++] = seen[i].t;

    /* Sparks that circle it, in front of it and behind it. */
    for (int i = 0; i < SPARKS; i++) {
        const float s = i * 2.399963f, lane = 1.15f + .42f * ((i * 37) % SPARKS) / SPARKS, a = s + t * (.5f + .35f * ((i * 17) % 7) / 7);
        const v3 p = LOOK(((v3){ lane * cosf(a), lane * sinf(a) * .94f, .62f * sinf(s * 3 + t * .8f) }));
        const float near = 1 / (4.6f - p.z), glow = .35f + .65f * fabsf(sinf(s * 5 + t * 1.7f));
        sparks[i].x = (int16_t)(mx + p.x * near * size);
        sparks[i].y = (int16_t)(my + p.y * near * size);
        sparks[i].near = (uint16_t)(near * 180000.0f);
        sparks[i].color = rgb(glow, glow * .82f, glow * (.62f + .38f * (i & 1)));
        cover(sparks[i].y - 1, sparks[i].y + 1, sparks[i].x - 1, sparks[i].x + 1);
    }
#undef LOOK

    const float rim = W * .5f;
    for (int b = 0; b < n_bands; b++) {
        int l = span[b].l < before[b].l ? span[b].l : before[b].l, r = span[b].r > before[b].r ? span[b].r : before[b].r;
        before[b] = span[b];
        if (all_next || all_always) { l = 0; r = W - 1; }
        int reach = W;
        if (is_round) {   /* the corners of a round glass are never seen */
            const float y1 = b * KNOT_BAND, y2 = y1 + KNOT_BAND, d = y1 > my ? y1 - my : y2 < my ? my - y2 : 0;
            reach = d >= rim ? 0 : (int)sqrtf(rim * rim - d * d) + 1;
        }
        if (l < mx - reach) l = (int)mx - reach;
        if (r > mx + reach) r = (int)mx + reach;
        span[b].l = (int16_t)(l < 0 ? 0 : l & ~1);          /* many panels only take even beginnings and odd ends */
        span[b].r = (int16_t)(r > W - 1 ? W - 1 : r | 1);
    }
    all_next = false;
}

knot_area_t IRAM_ATTR knot_band(int band, uint16_t *px, uint16_t *depth)
{
    const int y0 = band * KNOT_BAND, h = H - y0 < KNOT_BAND ? H - y0 : KNOT_BAND, x0 = span[band].l, w = span[band].r - x0 + 1;
    if (w <= 0) return (knot_area_t){ 0, y0, 0, h };
    memset(px, 0, (size_t)w * h * 2);
    memset(depth, 0, (size_t)w * h * 2);
    for (int i = first[band]; i < first[band + 1]; i++) {
        int ia, ib, ic;
        corners(order[i], &ia, &ib, &ic);
        const vertex *a = &verts[ia], *b = &verts[ib], *c = &verts[ic], *s;
        const uint16_t *const ink = paint[hue_of[order[i] / (2 * SIDES)]];
        if (b->y < a->y) { s = a; a = b; b = s; }
        if (c->y < a->y) { s = a; a = c; c = s; }
        if (c->y < b->y) { s = b; b = c; c = s; }
        int top = (int)ceilf(a->y - .5f), low = (int)ceilf(c->y - .5f);
        if (top < y0) top = y0;
        if (low > y0 + h) low = y0 + h;
        if (top >= low) continue;
        /* near, u and v are planes over the screen. */
        const float abx = b->x - a->x, aby = b->y - a->y, acx = c->x - a->x, acy = c->y - a->y, area = abx * acy - acx * aby;
        if (area > -.01f && area < .01f) continue;
        const float k = 1 / area;
#define PLANE(f, dx, dy) const float d1##f = b->f - a->f, d2##f = c->f - a->f, dx = (d1##f * acy - d2##f * aby) * k, dy = (d2##f * abx - d1##f * acx) * k
        PLANE(near, nx, ny);
        PLANE(u, ux, uy);
        PLANE(v, vx, vy);
        const float ac = acx / acy, ab = aby > 0 ? abx / aby : 0, bc = c->y > b->y ? (c->x - b->x) / (c->y - b->y) : 0;
        const int32_t inx = (int32_t)(nx * 4096), iux = (int32_t)(ux * 65536), ivx = (int32_t)(vx * 65536);
        for (int y = top; y < low; y++) {
            const float yc = y + .5f, e1 = a->x + (yc - a->y) * ac, e2 = yc < b->y ? a->x + (yc - a->y) * ab : b->x + (yc - b->y) * bc;
            int l = (int)ceilf((e1 < e2 ? e1 : e2) - .5f), r = (int)ceilf((e1 < e2 ? e2 : e1) - .5f);
            if (l < x0) l = x0;
            if (r > x0 + w) r = x0 + w;
            if (l >= r) continue;
            const float gx = l + .5f - a->x, gy = yc - a->y;
            int32_t in = (int32_t)((a->near + gx * nx + gy * ny) * 4096), iu = (int32_t)((a->u + gx * ux + gy * uy) * 65536),
                    iv = (int32_t)((a->v + gx * vx + gy * vy) * 65536);
            uint16_t *to = px + (y - y0) * w + l - x0, *far = depth + (y - y0) * w + l - x0;
            for (uint16_t *const stop = to + (r - l); to < stop; to++, far++) {
                const uint16_t d = (uint16_t)(in >> 12);
                if (d > *far) {
                    *far = d;
                    *to = ink[gloss[((iv >> 16) & (GLOSS - 1)) * GLOSS + ((iu >> 16) & (GLOSS - 1))]];
                }
                in += inx; iu += iux; iv += ivx;
            }
        }
    }
    for (int i = 0; i < SPARKS; i++)
        for (int dy = -1; dy <= 1; dy++)
            for (int dx = -1; dx <= 1; dx++) {
                if (dx && dy) continue;
                const int x = sparks[i].x + dx - x0, y = sparks[i].y + dy - y0;
                if (x >= 0 && x < w && y >= 0 && y < h && sparks[i].near > depth[y * w + x]) px[y * w + x] = sparks[i].color;
            }
    return (knot_area_t){ x0, y0, w, h };
}
