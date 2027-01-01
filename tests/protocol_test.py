#!/usr/bin/env python3
"""Talks to a simulator the way the Mac app does, and checks the device's half of docs/PROTOCOL.md.

    python3 tests/protocol_test.py path/to/boardglass-demo [folder for pictures]
"""
import base64, json, os, queue, signal, struct, subprocess, sys, threading, time, zlib


class Device:
    def __init__(self, *command):
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        self.lines, self.stats, self.log, self.n, self.ready = queue.Queue(), [], [], 0, False
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for raw in self.process.stdout:
            line = raw.decode(errors="replace").rstrip("\n")
            if line.startswith("@bg ! stats "): self.stats.append(json.loads(line[12:]))
            elif line == "@bg ! ready": self.ready = True
            elif line.startswith("@bg "): self.lines.put(line[4:])
            else: self.log.append(line)

    def raw(self, text):
        self.process.stdin.write(text.encode()); self.process.stdin.flush()

    def ask(self, command, wait=5):
        """(ok, answer, data lines, base64 lines)"""
        self.n += 1
        mine, data, pixels = str(self.n), [], []
        self.raw(f"@bg {mine} {command}\n")
        until = time.monotonic() + wait
        while True:
            who, kind, *rest = self.lines.get(timeout=max(0.01, until - time.monotonic())).split(" ", 2)
            rest = rest[0] if rest else ""
            if who != mine: continue
            if kind == "+": data.append(json.loads(rest))
            elif kind == ":": pixels.append(rest)
            else: return kind == "ok", json.loads(rest) if kind == "ok" and rest else rest, data, pixels

    def screen(self, how="still"):
        for _ in range(50):
            ok, head, _, pixels = self.ask(how)
            if ok: break
            time.sleep(0.05)
        assert ok, head
        packed = b"".join(base64.b64decode(p) for p in pixels)
        assert len(packed) == head["bytes"], "bytes"
        assert f"{zlib.crc32(packed):08x}" == head["crc"], "crc"
        out, at = [], 0
        while at < len(packed):
            n, = struct.unpack_from("<H", packed, at); at += 2
            if n & 0x8000:
                n &= 0x7FFF; out += struct.unpack_from(f"<{n}H", packed, at); at += 2 * n
            else:
                out += struct.unpack_from("<H", packed, at) * n; at += 2
        assert len(out) == head["width"] * head["height"], "pixels"
        return head, out

    def texts(self): return [t["text"] for t in self.ask("texts")[2]]
    def stop(self): self.process.stdin.close(); return self.process.wait(3)


def png(path, w, h, px):
    rows = b"".join(b"\0" + b"".join(bytes(((p >> 11) * 255 // 31, (p >> 5 & 63) * 255 // 63, (p & 31) * 255 // 31)) for p in px[y * w:(y + 1) * w]) for y in range(h))
    part = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b""))


def main():
    program, pictures = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None
    for size, round_ in (((466, 466), True), ((320, 240), False), ((170, 320), False)):
        w, h = size
        d = Device(program, "--size", f"{w}x{h}", *(["--round"] if round_ else []))
        ok, hello, *_ = d.ask("hello")
        assert ok and (hello["protocol"], hello["width"], hello["height"], hello["round"]) == (1, w, h, round_), hello

        # What must be refused
        for wrong, why in (("screen", "not watching"), ("nonsense", "unknown command"), ("action Self destruct", "no such action"), ("touch 1 2 3", "touch X1 Y1 X2 Y2 MS")):
            ok, said, *_ = d.ask(wrong); assert not ok and said == why, (wrong, said)
        d.raw("@bg " + "x" * 5000 + "\n\n@bg\n@bg 9\nhello\n")   # too long, empty, not for us
        assert d.ask("ping")[0] and d.ready

        assert d.ask("watch on")[0] and d.ask("stats on")[0]
        pages = []
        for page in range(4):
            head, px = d.screen()
            assert len(set(px)) > 20, "an empty picture"
            if pictures: png(os.path.join(pictures, f"{w}x{h}-{page + 1}.png"), w, h, px)
            d.screen("screen")   # the same in slices, while it goes on drawing
            pages.append(d.texts())
            if page < 3:
                assert d.ask(f"touch {w * 8 // 10} {h // 2} {w * 2 // 10} {h // 2} 180")[0]
                time.sleep(0.7)
        assert "Lisbon" in pages[1] and "Tea" in pages[2] and "Night Drive" in pages[3], pages
        assert d.ask("action Previous page")[0]; time.sleep(0.7)
        before = d.texts()
        assert d.ask(f"touch {w // 2} {h // 2} {w // 2} {h // 2} 80")[0]; time.sleep(0.2)
        assert "Tap to start" in before and "Tap to pause" in d.texts(), d.texts()
        assert any("timer: running" in l for l in d.log), d.log
        d.raw("@bg 900 touch 5 5 5 5 300\n@bg 901 touch 5 5 5 5 300\n"); time.sleep(0.6)
        said = [d.lines.get(timeout=1) for _ in range(2)]
        assert said == ["901 err the finger is down already", "900 ok"], said

        assert d.ask("action Next page")[0]; time.sleep(0.7)   # music, where something always moves
        assert "Night Drive" in d.texts(), d.texts()
        frames = [f for s in d.stats for f in s["frames"]]
        gaps = sorted(f[0] / 100 for f in frames if f[0])
        assert len(gaps) > 60, len(gaps)
        assert gaps[-1] < 60, f"a rest was taken for a slow frame: {gaps[-3:]}"
        print(f"{w}x{h}: ok, {len(frames)} frames, usually {gaps[len(gaps) // 2]:.1f} ms apart, {1000 / (sum(gaps) / len(gaps)):.0f} fps, picture {head['bytes'] // 1024} KB")
        d.ask("stats on"); d.stats.clear(); time.sleep(0.2)
        os.kill(d.process.pid, signal.SIGSTOP); time.sleep(0.15); os.kill(d.process.pid, signal.SIGCONT); time.sleep(1)
        slowest = max(f[0] for s in d.stats for f in s["frames"]) / 100
        assert slowest > 140, f"a stall of 150 ms went unseen: {slowest}"
        assert d.stop() == 0


if __name__ == "__main__": main()
