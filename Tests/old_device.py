#!/usr/bin/env python3
"""A device from before live pictures, whose log is cut in two by an answer. For the Mac's tests."""
import base64, json, struct, sys, zlib

def say(line): sys.stdout.write(line + "\n"); sys.stdout.flush()

packed = struct.pack("<HH", 120 * 120, 0xF800)
seq = 0
for line in sys.stdin:
    parts = line.split()
    if len(parts) < 3 or parts[0] != "@bg": continue
    n, command = parts[1], parts[2]
    if command == "hello":
        say(f'@bg {n} ok ' + json.dumps({"protocol": 1, "name": "Old", "board": "Test", "version": "0", "width": 120, "height": 120, "round": False, "texts": False, "actions": []}))
    elif command in ("screen", "still"):
        sys.stdout.write("I (1) app: half of a li")
        say(f"@bg {n} : {base64.b64encode(packed).decode()}")
        say("ne, and the rest")
        say(f'@bg {n} ok ' + json.dumps({"width": 120, "height": 120, "seq": 1, "bytes": len(packed), "crc": f"{zlib.crc32(packed):08x}"}))
    elif command in ("watch", "ping", "stats"): say(f"@bg {n} ok")
    else: say(f"@bg {n} err unknown command")
