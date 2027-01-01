/* A knot of glossy tube that turns, breathes and ties itself into the next knot, drawn triangle by triangle in plain C. */
#pragma once
#include <stdbool.h>
#include <stdint.h>

#define KNOT_BAND 16        /* rows drawn at a time */
#define KNOT_MOST 480       /* the largest width and height */

/* swapped: pixels come out as RGB565 with the high byte first, as most panels want them. */
void knot_start(int w, int h, bool round, bool swapped);

/* The frame for this moment: moves everything and sorts the triangles into bands. Then draw every band; bands only read, so
 * two cores can draw two of them at once. */
void knot_frame(uint32_t now_us);
int knot_bands(void);

typedef struct { int x, y, w, h; } knot_area_t;
/* `px` and `depth` hold KNOT_BAND rows of the screen's width. Gives the part that changed, packed; w is 0 when nothing did. */
knot_area_t knot_band(int band, uint16_t *px, uint16_t *depth);

void knot_finger(int x, int y, bool pressed);   /* spins it */
void knot_next(void);                           /* ties the next knot now */
void knot_whole(void);                          /* the next frame gives every pixel, not only the changed ones */
void knot_always_whole(bool on);                /* every frame does: slower, and here to show how much */
