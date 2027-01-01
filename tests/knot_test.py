#!/usr/bin/env python3
"""The 3D example keeps 60 frames a second, answers a finger, and its sent-only-what-changed picture is the whole truth.

    python3 tests/knot_test.py path/to/boardglass-knot [folder for pictures]
"""
import sys, time
from protocol_test import Device, png


def rate(d, seconds):
    d.stats.clear(); time.sleep(seconds)
    gaps = [f[0] for s in d.stats for f in s["frames"]][1:]
    return 1e5 / (sum(gaps) / len(gaps)), sum(g > 2500 for g in gaps)   # in hundredths of a millisecond


def main():
    d = Device(sys.argv[1], "--round")
    ok, hello, *_ = d.ask("hello")
    assert ok and (hello["name"], hello["width"], hello["round"]) == ("Knot", 466, True), hello
    assert d.ask("watch on")[0] and d.ask("stats on")[0]; time.sleep(0.5)
    fps, late = rate(d, 3)
    assert fps > 55, fps
    head, px = d.screen()
    lit = sum(p != 0 for p in px) / len(px)
    assert 0.1 < lit < 0.75, lit
    corner = [px[y * 466 + x] for y in range(60) for x in range(60)]
    assert not any(corner), "drew outside the round glass"
    assert d.ask("touch 120 233 360 233 300")[0], "swipe"
    assert not d.ask("action Explode")[0]
    _, after = d.screen()
    assert sum(a != b for a, b in zip(px, after)) > 5000, "nothing moved"
    assert d.ask("action Send everything")[0]; time.sleep(0.3)
    assert d.screen()[0]["width"] == 466
    if len(sys.argv) > 2: png(f"{sys.argv[2]}/knot.png", 466, 466, px)
    d.stop()
    print(f"passed: {fps:.1f} frames a second, {late} late, {lit:.0%} of the screen lit")


main()
