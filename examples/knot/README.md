# Knot

A glossy tube that ties itself into one knot after another, in real time: 2,016 corners and as many four-cornered tiles, each moved, lit and drawn in plain C, with no
graphics chip and no graphics library. Drag it to spin it.

It is also an example of what Boardglass is for. Drawing 3D at 60 frames a second on a small chip takes measuring, and two of its actions switch off what
makes it fast, so you (or your agent) can see what each is worth on your own board:

| Action | What it does |
|---|---|
| `Send everything` | sends the whole screen each frame, not only what changed |
| `One core` | leaves the chip's second core idle |
| `Next knot` | ties the next one now |

On that board, an ESP32-S3 at 240 MHz with a 466 x 466 screen, an agent measured it with Boardglass, changed it, and measured again:

| | Frames a second | What the numbers showed |
|---|---|---|
| The simple way: one core, the whole screen | 17 | The screen alone takes 20 ms |
| Both cores, and only what changed | 25 | Drawing takes 20 ms on each core |
| Whole numbers instead of fractions for every pixel | 39 | The chip's divisions and square roots are slow too |
| Quick divisions, roots and sines | 41 | Both cores wait for the screen, and the screen waits for them |
| Tiles instead of pairs of triangles, and the next frame begins while the last goes out | 55 | It dips when the knot is large, and the screen's time doesn't explain it |
| The sender wakes the moment the screen is free, not at the next tick | **60** | 0 of 1,830 frames late in 30 seconds |

All with the board keeping a copy of its screen for Boardglass, which costs 5 to 8 ms a frame on one core, but with no pictures on the cable: Boardglass
pauses them while it measures. With the live picture on, the app shows about 30 new pictures a second of it over USB, and the board draws 56 to 59. One round in between made it slower, and the last row's number
showed why. Today `Send everything` gives 49, and with `One core` too it gives 44.

```bash
cmake -B build/knot examples/knot && cmake --build build/knot                       # as a simulator
boardglass start-simulator -- $PWD/build/knot/boardglass-knot --round
python3 tests/knot_test.py build/knot/boardglass-knot

cd examples/knot/esp32 && idf.py build flash                                        # on a Waveshare ESP32-S3-Touch-AMOLED-1.75
```

`knot.c` knows nothing about the board: it fills strips of RGB565 pixels. For another screen, change `esp32/main/main.c`.
