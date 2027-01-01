# Boardglass: notes for coding agents

A native macOS hub for ESP32 boards and simulators, with an MCP server. README.md says what it does; this says how to work on it.

| Where | What |
|---|---|
| `firmware/boardglass` | The C library for devices. Portable C11, no allocation but the screen's copy, everything on the thread that draws |
| `examples/demo` | An LVGL 9.4 app built as a simulator |
| `examples/knot` | Real-time 3D without LVGL, as a simulator and on a real board. Measure both after a change to the library |
| `Sources/BoardglassKit` | Ports, protocol, devices, tools, socket, MCP. No UI |
| `Sources/BoardglassApp` | The SwiftUI app |
| `Sources/BoardglassCLI` | The `boardglass` command, also the MCP server |
| `docs/PROTOCOL.md` | What device and Mac say to each other. Change it together with both sides |

## Build and test

```bash
cmake -B build/demo examples/demo && cmake --build build/demo       # Linux too
python3 tests/protocol_test.py build/demo/boardglass-demo           # the device's side
BOARDGLASS_DEMO=$PWD/build/demo/boardglass-demo swift test          # the Mac's side, and the whole loop
scripts/build-app.sh                                                # dist/Boardglass.app (FAST=1 for this Mac only)
```

## Before you say it's done

Use Boardglass on itself: build the app, open it, `boardglass start-simulator`, `boardglass screenshot /tmp/now.png`, and look at the picture. For a change you can
see, look at the window in light and dark. For firmware, run both test suites, and a real board if there is one; taps on a real board happen for real.

## Rules

- Nothing leaves the Mac: no analytics, no accounts, and no network calls but one. The downloaded app looks for updates (`Updates.swift`), after asking; a copy built from source doesn't.
- `scripts/release.sh` makes the download. The address of `appcast.xml` is in every installed copy, so it never changes.
- A tool's error says what is there and what to do next, because an agent reads it.
- A tool's command runs in the agent's process (see `flash`), never in the app.
- The library must cost nothing with `BOARDGLASS_ENABLED=0`, and never block drawing for a reader that is gone.
- Plain English in the app and the docs. Comments say why, not what.
- A new tool goes in `Tool.all`, `Desk.perform`, the README's table and a test.
