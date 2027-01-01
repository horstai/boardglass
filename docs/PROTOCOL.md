# The Boardglass protocol, version 1

Lines of text over whatever the device prints its log on: USB serial, or a simulator's stdin and stdout. Every line of ours starts with
`@bg `; everything else is log. A line ends with `\n`. Any program that speaks this is a device.

The Mac asks with a number of its choice, and every answer carries that number, so an answer that comes late is never taken for another's.

| Line | Meaning |
|---|---|
| `@bg 7 hello` | a question, number 7 |
| `@bg 7 + {...}` | data that belongs to the answer, JSON |
| `@bg 7 : aGk=` | bytes that belong to the answer, base64, in order |
| `@bg 7 ok` or `@bg 7 ok {...}` | answered |
| `@bg 7 err why` | refused |
| `@bg ! ready` | nobody asked: the firmware has just started |
| `@bg ! stats {...}` | nobody asked: frame times, about twice a second after `stats on` |

## Questions

| Question | Answer |
|---|---|
| `hello` | `{"protocol":1,"name","board","version","width","height","round","texts","actions":[...]}` |
| `ping` | nothing. A device stops copying and reporting when it hears nothing for 8 seconds |
| `watch on`, `watch off` | keeps a copy of the screen, or stops |
| `screen [SEQ]` | the picture, sent in slices between frames so that the screen stays smooth. With the number of the picture you have: `{"same":true}` when nothing was drawn since |
| `still [SEQ]` | the same picture sent in one go, all from one moment |
| `touch X1 Y1 X2 Y2 MS` | a finger from one point to another. Answered when it is lifted |
| `texts` | a `+` line for each text: `{"text","x","y","w","h"}` |
| `stats on`, `stats off` | starts a fresh count, or stops |
| `action NAME` | runs one of the actions from `hello` |

## Pictures

`ok {"width","height","seq","bytes","crc"}` follows the `:` lines. `bytes` and `crc` (CRC-32, hex) are of the packed data.

Packed data is 16-bit numbers, low byte first. A count *n* below 0x8000 is followed by one pixel, repeated *n* times; a count with the top
bit set (0x8000 + *n*) is followed by *n* pixels. Pixels are RGB565, row by row from the top left.

## Stats

`{"span":500,"lost":0,"heap":181000,"heapLeast":150000,"frames":[[1670,420],[0,380]]}`. Each frame is the time since the one before it began and
the time it took to draw, in units of 10 microseconds. The first is 0 after a rest, when the
device's loop ran on but had nothing to draw: nothing was moving, so the frame wasn't slow. A loop that was held up is not a rest. `span` is in milliseconds, `lost` counts frames that didn't fit into the report.
