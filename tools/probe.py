#!/usr/bin/env python3
"""Describe a world-coordinate region of a capture as text.

    tools/probe.py shot.png X Y W H [MANIFEST] [step] [offset_x offset_y [scale]]

X,Y,W,H are **world** pixels, not image pixels: the last arguments come from the
`capture: world 0,0 is at png X,Y scale S` line the screenshot tool prints, and
the mapping is `png = world * scale + offset`. A shot whose window is bigger than
the 1536x1088 world has scale 1.000; a smaller window crops and the offset goes
negative. Never reuse an offset from an older capture.

Output is one line per world row (`r` is the tile row, so the scan can be read
against the layout code) and a legend naming every colour from
assets/manifest.json, the vocabulary the generator and the game share. A colour
that is not in the palette prints as `??`, which is how a modulated sprite (the
aim cursor, a night grade) shows up: tinted, therefore deliberate.
"""
import json, os, re, subprocess, sys

ALPHABET = "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
TILE = 32  # matches Grid.TILE; only used to label rows


def palette(manifest):
    path = manifest or os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                   "..", "assets", "manifest.json")
    return {name: value.lstrip("#").lower()
            for name, value in json.load(open(path))["colors"].items()}


def main():
    png, x, y, w, h = (sys.argv[1], int(sys.argv[2]), int(sys.argv[3]),
                       int(sys.argv[4]), int(sys.argv[5]))
    manifest = sys.argv[6] if len(sys.argv) > 6 else None
    step = int(sys.argv[7]) if len(sys.argv) > 7 else 1
    ox, oy = (int(v) for v in (sys.argv[8], sys.argv[9])) if len(sys.argv) > 9 else (0, 0)
    scale = float(sys.argv[10]) if len(sys.argv) > 10 else 1.0
    colors = palette(manifest)

    px0, py0 = (int(round(x * scale)) + ox, int(round(y * scale)) + oy)
    pw, ph = (max(1, int(round(w * scale))), max(1, int(round(h * scale))))
    out = subprocess.run(["magick", png, "-crop", "%dx%d+%d+%d" % (pw, ph, px0, py0),
                         "+repage", "-depth", "8", "-colorspace", "sRGB", "txt:"],
                         capture_output=True, text=True).stdout
    legend, rows = {}, {}
    for line in out.splitlines():
        if ":" not in line or not line[0].isdigit():
            continue
        coords, _, colour = line.partition(":")
        cx, cy = (int(v) for v in coords.split(","))
        # +repage restarts txt: coordinates at 0,0; go back to png, then world.
        wx = int(round((px0 + cx - ox) / scale))
        wy = int(round((py0 + cy - oy) / scale))
        colour = colour.strip()
        hexm = re.search(r"#([0-9A-Fa-f]{6,8})", colour)
        if hexm:
            hx = hexm.group(1)
            rgb = tuple(int(hx[i:i + 2], 16) for i in (0, 2, 4))
        else:
            # magick prints "(0,0,0)  #000000 black" for named colours, so a
            # hex may follow the decimal triple on the same line.
            nums = re.findall(r"-?[\d.]+", colour)[:3]
            if len(nums) < 3:
                continue
            rgb = tuple(int(float(v)) for v in nums)
        best, dist = "??", 1 << 30
        for name, hexv in colors.items():
            ref = tuple(int(hexv[i:i + 2], 16) for i in (0, 2, 4))
            d = sum((a - b) ** 2 for a, b in zip(ref, rgb))
            if d < dist:
                best, dist = name, d
        if dist > 1200:
            best = "??"
        if best not in legend:
            legend[best] = ALPHABET[len(legend) % len(ALPHABET)]
        rows.setdefault(wy, {})[wx] = legend[best]

    for wy in sorted(rows):
        if (wy - y) % step:
            continue
        chars = rows[wy]
        line = "".join(chars.get(wx, " ")
                      for wx in range(x, x + w, step)).rstrip()
        print("y%4d r%2d|%s|" % (wy, wy // TILE, line))
    print("legend " + " ".join(ch + name for name, ch in
                               sorted(legend.items(), key=lambda kv: kv[1])))


main()
