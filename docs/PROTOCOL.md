# The Boardglass protocol, version 1

Lines of text over whatever the device prints its log on: USB serial, or a simulator's stdin and stdout. Every line of ours starts with
`@bg `; everything else is log. A line ends with `\n`. Any program that speaks this is a device.

The Mac asks with a number of its choice, and every answer carries that number, so an answer that comes late is never taken for another's.

A log that is printed in pieces can be cut in two by a line of ours, so `@bg ` counts wherever it stands in a line: what is before it belongs to the log
line that goes on after it.

| Line | Meaning |
|---|---|
| `@bg 7 hello` | a question, number 7 |
| `@bg 7 + {...}` | data that belongs to the answer, JSON |
| `@bg 7 : aGk=` | bytes that belong to the answer, base64, in order |
| `@bg 7 ok` or `@bg 7 ok {...}` | answered |
| `@bg 7 err why` | refused |
| `@bg ! ready` | nobody asked: the firmware has just started |
| `@bg ! : aGk=`, `@bg ! picture {...}` | nobody asked: bytes of a live picture, and its end, after `live on` |
| `@bg ! stats {...}` | nobody asked: frame times, about twice a second after `stats on` |

## Questions

| Question | Answer |
|---|---|
| `hello` | `{"protocol":1,"name","board","version","width","height","round","texts","actions":[...]}` |
| `ping` | nothing. A device stops copying and reporting when it hears nothing for 8 seconds |
| `watch on`, `watch off` | keeps a copy of the screen, or stops |
| `screen [SEQ]` | the picture, sent in slices between frames so that the screen stays smooth. With the number of the picture you have: `{"same":true}` when nothing was drawn since |
| `still [SEQ]` | the same picture sent in one go, all from one moment |
| `live on`, `live off` | pushes the picture as it changes, from the whole of it on, or stops. `watch` must be on. An older device says `unknown command` |
| `touch X1 Y1 X2 Y2 MS` | a finger from one point to another. Answered when it is lifted |
| `texts` | a `+` line for each text: `{"text","x","y","w","h"}` |
| `stats on`, `stats off` | starts a fresh count, or stops |
| `action NAME` | runs one of the actions from `hello` |

## Pictures

`ok {"width","height","seq","bytes","crc"}` follows the `:` lines. `bytes` and `crc` (CRC-32, hex) are of the packed data.

Packed data is 16-bit numbers, low byte first. A count *n* below 0x8000 is followed by one pixel, repeated *n* times; a count with the top
bit set (0x8000 + *n*) is followed by *n* pixels. Pixels are RGB565, row by row from the top left.

## Live pictures

`@bg ! picture {"number":12,"bytes":15321,"crc":"0a1b2c3d"}` follows the bytes of one picture, all packed at one moment. `number` counts from 0 after each
`live on`. When a number is missing or the CRC is wrong, ask for `live on` again. `still` works beside it.

Only what changed is in it. When much changes at once it comes at half the size, and is sent again in full once it rests, so after a while the picture is
exactly what is on the screen. The bytes are one part after another:

- the step, 1 or 2 (every pixel, or every second one of every second row), then x, y, width and height in the screen's pixels, 16 bits each, low byte first;
- the pixels row by row, beginning after a black one and with 64 remembered colors that are all black:

| First byte | Meaning |
|---|---|
| `00`-`3F` | the last pixel again, *n* + 1 times |
| `40`-`7F` | the last pixel plus red, green and blue steps of 2 bits each, from -2 to 1 |
| `80`-`BF` | green's step is the low 6 bits - 32; in the next byte, red's step is half of that (rounded down) + the high 4 bits - 8, and blue's the same with the low 4 |
| `C0`-`FD` | the remembered color at this place |
| `FE` | a pixel, low byte first |

Steps go round at the ends (31 + 1 is 0 for red and blue, 63 + 1 is 0 for green). Every pixel but a repeated one is then remembered at place
`(pixel * 0x9E35 & 0xFFFF) >> 10`. Once all parts are in their places, fill the gaps of those with step 2 from their neighbors, also across the edge of a part: along the rows of all parts first, then the rows between.
`unpack_live` in `tests/protocol_test.py` does all of it.

## Stats

`{"span":500,"lost":0,"heap":181000,"heapLeast":150000,"frames":[[1670,420],[0,380]]}`. Each frame is the time since the one before it began and
the time it took to draw, in units of 10 microseconds. The first is 0 after a rest, when the
device's loop ran on but had nothing to draw: nothing was moving, so the frame wasn't slow. A loop that was held up is not a rest. `span` is in milliseconds, `lost` counts frames that didn't fit into the report.
