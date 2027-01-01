#!/usr/bin/env python3
"""Writes icon.svg: a chip whose middle is a round, lit screen. Change it here, then run render.js."""
import math
C = 512
def squircle(half, n=5.0):
    pts = []
    for i in range(240):
        t = i / 240 * 2 * math.pi
        c, s = math.cos(t), math.sin(t)
        pts.append(f"{C + half * abs(c) ** (2 / n) * (1 if c >= 0 else -1):.1f},{C + half * abs(s) ** (2 / n) * (1 if s >= 0 else -1):.1f}")
    return "M" + "L".join(pts) + "Z"
def arc(r, a, b):
    p = lambda d: f"{C + r * math.sin(math.radians(d)):.1f} {C - r * math.cos(math.radians(d)):.1f}"
    return f"M{p(a)}A{r} {r} 0 {1 if b - a > 180 else 0} 1 {p(b)}"
pins = ""
for k in range(-2, 3):
    at = C + k * 82
    for x, y, w, h in ((at - 17, 176, 34, 74), (at - 17, 774, 34, 74), (176, at - 17, 74, 34), (774, at - 17, 74, 34)):
        pins += f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="13" fill="url(#gold)"/>'
open(__file__.replace("make_icon.py", "icon.svg"), "w").write(f'''<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
<defs>
<linearGradient id="back" x1="0" y1="0" x2="0.35" y2="1"><stop offset="0" stop-color="#1FA88E"/><stop offset=".55" stop-color="#0F6F66"/><stop offset="1" stop-color="#0A3F44"/></linearGradient>
<linearGradient id="gold" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#FFE2A0"/><stop offset="1" stop-color="#E5A94A"/></linearGradient>
<linearGradient id="chip" x1="0" y1="0" x2="0.4" y2="1"><stop offset="0" stop-color="#343B45"/><stop offset="1" stop-color="#12161C"/></linearGradient>
<radialGradient id="glass" cx=".5" cy=".38" r=".7"><stop offset="0" stop-color="#16323A"/><stop offset=".6" stop-color="#0A1419"/><stop offset="1" stop-color="#05090C"/></radialGradient>
<linearGradient id="lit" x1="1" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#8DFFE0"/><stop offset="1" stop-color="#2FCBA6"/></linearGradient>
<linearGradient id="shine" x1="0" y1="0" x2="0.5" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".30"/><stop offset=".6" stop-color="#fff" stop-opacity="0"/></linearGradient>
<filter id="soft" x="-30%" y="-30%" width="160%" height="160%"><feGaussianBlur stdDeviation="20"/></filter>
<filter id="drop" x="-20%" y="-20%" width="140%" height="140%"><feDropShadow dx="0" dy="14" stdDeviation="16" flood-color="#00110F" flood-opacity=".5"/></filter>
<clipPath id="round"><circle cx="{C}" cy="{C}" r="218"/></clipPath>
</defs>
<path d="{squircle(412)}" fill="url(#back)" filter="url(#drop)"/>
<path d="{squircle(409)}" fill="none" stroke="#fff" stroke-opacity=".22" stroke-width="4"/>
<g filter="url(#drop)">{pins}<rect x="234" y="234" width="556" height="556" rx="104" fill="url(#chip)"/></g>
<rect x="236" y="236" width="552" height="552" rx="102" fill="none" stroke="#fff" stroke-opacity=".16" stroke-width="4"/>
<circle cx="{C}" cy="{C}" r="230" fill="#04070A"/><circle cx="{C}" cy="{C}" r="218" fill="url(#glass)"/>
<path d="{arc(172, 0, 359.9)}" fill="none" stroke="#1D3B40" stroke-width="30"/>
<path d="{arc(172, 0, 262)}" fill="none" stroke="#3DDBB4" stroke-width="34" stroke-linecap="round" filter="url(#soft)" opacity=".75"/>
<path d="{arc(172, 0, 262)}" fill="none" stroke="url(#lit)" stroke-width="30" stroke-linecap="round"/>
<path d="M404 524H456L486 446L534 590L566 524H620" fill="none" stroke="#F4FBFA" stroke-width="26" stroke-linecap="round" stroke-linejoin="round"/>
<g clip-path="url(#round)"><ellipse cx="450" cy="330" rx="300" ry="170" fill="url(#shine)"/></g>
</svg>
''')
