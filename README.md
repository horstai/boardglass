<p align="center"><img src="design/icon-256.png" width="128" alt=""></p>

<h1 align="center">Boardglass</h1>

<p align="center"><b>The macOS device hub for ESP32 boards and simulators.</b><br>
See the screen, tap and swipe it, chart its frame rate, and let your coding agent check its own firmware over MCP.</p>

![Boardglass showing a simulator, its frame rate and what an agent did](docs/images/app-dark.png)

Your coding agent can write firmware. It can't see the screen. So you flash, look, describe what's wrong, and go round again.
Boardglass closes that loop: the agent builds, flashes, takes a screenshot, taps through the change, measures the frame rate, reads the log, and
fixes what it finds before it comes back to you.

It works for hard things, too. [The knot](examples/knot) is live 3D on an ESP32 without a graphics chip. An agent brought it from 17 frames a second to 60
on a real board, by measuring it here after every change.

- **Every board on USB, by itself.** Plug in two, see two. The log works with any firmware.
- **The real screen, live.** Mirrored over the USB cable, with your mouse as the finger. Round or rectangular.
- **Frame rate charts from the device's own clock.** A still screen is shown as still, not as 0 fps.
- **Simulators beside boards.** A demo at six screen sizes is included, and any program that speaks a small text protocol joins in.
- **An MCP server with 13 tools.** Claude Code, Codex, Cursor, or anything else that speaks MCP.
- **Native.** SwiftUI, no Electron, no account, nothing leaves your Mac. The downloaded app goes online only to look for updates, and asks first.

## Start

**[Download Boardglass](https://horstai.com/boardglass/download)** for macOS 14 or newer, drag it to Applications and open it. It asks once whether it may look for updates.

Or build it yourself, with Xcode 16 or newer and CMake (`brew install cmake`):

```bash
git clone https://github.com/horstai/boardglass && cd boardglass
scripts/build-app.sh
cp -R dist/Boardglass.app /Applications && open /Applications/Boardglass.app
```

No board at hand? Click **Start the Demo**.

## Connect your coding agent

**Claude Code**

```bash
claude mcp add --scope user boardglass -- /Applications/Boardglass.app/Contents/Resources/bin/boardglass mcp
```

**Codex**

```bash
codex mcp add boardglass -- /Applications/Boardglass.app/Contents/Resources/bin/boardglass mcp
```

**Cursor and others** (`~/.cursor/mcp.json`, or wherever yours keeps it)

```json
{
  "mcpServers": {
    "boardglass": { "command": "/Applications/Boardglass.app/Contents/Resources/bin/boardglass", "args": ["mcp"] }
  }
}
```

Then ask: *"Use Boardglass: start the demo simulator, open the timer, start it, and tell me how smooth the swipe is."*

| Tool | What the agent gets |
|---|---|
| `list_devices` | Boards and simulators, which of them show a screen, firmware versions |
| `screenshot` | The screen, pixel for pixel |
| `read_screen` | The texts on it and where they are, without a picture |
| `tap`, `swipe`, `run_action` | A finger, by place or by text, and the buttons your firmware offers |
| `wait_for_text` | No more guessed delays |
| `measure_frame_rate` | Frames a second, slowest frame and drawing time, during a swipe if asked |
| `read_logs` | The serial log, filtered |
| `flash` | Frees the port, runs your build command in the agent's own shell, connects again, returns the boot log |
| `start_simulator`, `stop_simulator` | The demo, or your own program |
| `setup` | How to add the library, so the agent can do that too |

Everything works from a terminal as well: `boardglass screenshot now.png`, `boardglass tap --text Start`, `boardglass help`.

## Add the library

Any board shows up with its log. To see and touch the screen, the firmware needs a small C library, which mirrors what you draw over the same cable.
Or say to your agent: *"Add Boardglass to this firmware"*. Its `setup` tool has the steps.

**ESP-IDF with LVGL 9**: copy `firmware/boardglass` into `components/`, then

```c
#include "boardglass_lvgl.h"

boardglass_config_t bg = { .name = "My gadget", .board = "ESP32-S3", .version = "1.0" };
boardglass_esp_idf(&bg);
boardglass_lvgl_start(&bg, lv_display_get_default(), lv_indev_get_next(NULL));
```

**Arduino with LVGL 9**: copy the same folder into `libraries/`, then at the end of `setup()`

```cpp
#include <boardglass_lvgl.h>
#include <boardglass_arduino.h>

boardglass_config_t bg = {};
bg.name = "My gadget"; bg.board = "ESP32-S3"; bg.version = "1.0";
boardglass_arduino(bg, Serial);
boardglass_lvgl_start(&bg, lv_display_get_default(), lv_indev_get_next(NULL));
```

**Without LVGL**: anything that draws RGB565 works. [`boardglass.h`](firmware/boardglass/include/boardglass.h) has the five calls.

Your flush and touch callbacks stay as they are. While somebody looks, the library keeps a copy of the screen (width x height x 2 bytes, usually in
PSRAM). It is for development builds: whoever holds the cable can see and touch the device, so build releases with `BOARDGLASS_ENABLED=0`, which
leaves nothing of it behind.

## Questions

**Which boards work?** The log: any board macOS gives a USB serial port. The screen: any chip that runs the library. It is made for
the ESP32 family (S3, C3, C6, P4 and the original). Chips with their own USB send pictures fastest; through a USB-to-serial chip (CP210x, CH34x), raise
the speed to 921600.

**Is this ESP32 screen mirroring for the Mac?** Yes, both ways: the screen comes to the Mac, touches go back.

**Is it an LVGL simulator for macOS?** It hosts one. Build your screens for the Mac, call `boardglass_posix(&bg)`, and your program appears beside your
boards. [`examples/demo`](examples/demo) is a complete one. Boardglass doesn't emulate the chip; it runs your own code natively.

**Does mirroring slow the device down?** Somewhat: pictures go out in slices between frames. `measure_frame_rate` stops them, so its numbers are the firmware's own.

**My flasher says the port is busy.** Boardglass holds the port while it is connected. Use `boardglass flash -- idf.py flash`, the agent's `flash` tool, or **Device > Release Port**.

**What does it send where?** Nothing. Agents reach the app through a socket that only your user can open.

## How it works

The firmware and the Mac speak [a small text protocol](docs/PROTOCOL.md) on the log's own line. The app holds the devices; `boardglass mcp` is a thin
process your agent starts, which passes its calls to the app. So you watch every tap the agent makes, as it makes it.

Contributions are welcome: [CONTRIBUTING.md](CONTRIBUTING.md). MIT license. ESP32 is a trademark of Espressif Systems; this project isn't affiliated with them.
