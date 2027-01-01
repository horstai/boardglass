# Knot

A glossy tube that ties itself into one knot after another, in real time: 2,016 corners and 4,032 triangles, each moved, lit and drawn in plain C, with no
graphics chip and no graphics library. Drag it to spin it.

It is also an example of what Boardglass is for. Drawing 3D at 60 frames a second on a small chip takes measuring, and two of its actions switch off what
makes it fast, so you (or your agent) can see what each is worth on your own board:

| Action | What it does |
|---|---|
| `Send everything` | sends the whole screen each frame, not only what changed |
| `One core` | leaves the chip's second core idle |
| `Next knot` | ties the next one now |

```bash
cmake -B build/knot examples/knot && cmake --build build/knot                       # as a simulator
boardglass start-simulator -- $PWD/build/knot/boardglass-knot --round
python3 tests/knot_test.py build/knot/boardglass-knot

cd examples/knot/esp32 && idf.py build flash                                        # on a Waveshare ESP32-S3-Touch-AMOLED-1.75
```

`knot.c` knows nothing about the board: it fills strips of RGB565 pixels. For another screen, change `esp32/main/main.c`.
