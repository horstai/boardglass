/* A knot of glossy tube that turns, breathes and ties itself into the next knot, drawn piece by piece in plain C. */
#pragma once
#include <stdbool.h>
#include <stdint.h>

#define KNOT_BAND 24        /* rows drawn at a time */
#define KNOT_AREAS 5        /* the most parts a band changes in */
#define KNOT_MOST 480       /* the largest width and height */

/* swapped: pixels come out as RGB565 with the high byte first, as most panels want them. */
void knot_start(int w, int h, bool round, bool swapped);

/* The frame for this moment: moves everything and sorts the pieces into bands. Then draw every band of it; bands only read, so two
 * cores can draw two of them at once. Gives the frame's number, 0 or 1: it stays good until the frame after the next one. */
int knot_frame(uint32_t now_us);
int knot_bands(void);
bool knot_still(int frame, int band);           /* nothing changed in it: no need to draw it */

typedef struct { int x, y, w, h; } knot_area_t;
/* `px` and `depth` hold KNOT_BAND rows of the screen's width. Draws the parts that changed, from left to right, each one's pixels right
 * after those of the one before, and gives how many there are. */
int knot_band(int frame, int band, uint16_t *px, uint16_t *depth, const knot_area_t **areas);

void knot_finger(int x, int y, bool pressed);   /* spins it */
void knot_next(void);                           /* ties the next knot now */
void knot_whole(void);                          /* the next frame gives every pixel, not only the changed ones */
void knot_always_whole(bool on);                /* every frame does: slower, and here to show how much */
