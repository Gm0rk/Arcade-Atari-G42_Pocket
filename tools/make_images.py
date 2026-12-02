#!/usr/bin/env python3
"""make_images.py -- placeholder platform images for the Atari G42 cores.

Writes, in the Analogue Pocket's graphic format (521 x 165):
    dist/platforms/_images/atari_g42.bin       the placeholder (dist/games.json
                                               placeholder_image)
    dist/platforms/_images/<platform>.bin      one per core in dist/games.json:
                                               the game's name, maker and year (or the
                                               core's image_subtitle: the system core's
                                               games); the system core's platform,
                                               atari_g42, is the placeholder's name, so
                                               its picture is also the placeholder
Text only. Replace any of them with a real picture of the same size and format;
make_release.py uses <platform>.bin if it is there, else the placeholder. An existing
file is kept unless --force is given. (The author icon, dist/icon.bin, is not made here.)

Format (Analogue "Packaging a Core", and the core template's own files):
16 bits a pixel, stored rotated 90 degrees counter-clockwise; the first
byte of each pixel is its level (the template's background is FF 00, its
drawing 00 00) and the second byte is 0. The Pocket's UI may show the
image inverted.

    python tools/make_images.py [--font path/to/font.ttf] [--force]

Needs Pillow (pip install pillow). Text only, no logos.
"""

import argparse
import os
import sys

from PIL import Image, ImageDraw, ImageFont

HERE = os.path.dirname(os.path.abspath(__file__))
DIST = os.path.join(HERE, "..", "dist")

FONT_CANDIDATES = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "C:/Windows/Fonts/arialbd.ttf",
    "/Library/Fonts/Arial Bold.ttf",
]


def find_font(path):
    for p in ([path] if path else []) + FONT_CANDIDATES:
        if p and os.path.exists(p):
            return p
    return None


def font_at(path, size):
    return ImageFont.truetype(path, size) if path else ImageFont.load_default()


def fit_text(draw, text, font_path, max_w, max_h):
    """Largest font size at which text fits max_w x max_h."""
    size = max_h
    while size > 6:
        f = font_at(font_path, size)
        l, t, r, b = draw.textbbox((0, 0), text, font=f)
        if r - l <= max_w and b - t <= max_h:
            return f, (l, t, r, b)
        size -= 1
    f = font_at(font_path, 6)
    return f, draw.textbbox((0, 0), text, font=f)


def to_pocket(img):
    """8-bit grayscale image (white background) -> Pocket .bin bytes."""
    rot = img.rotate(90, expand=True)          # counter-clockwise
    out = bytearray()
    for v in rot.tobytes():
        out += bytes((v, 0))
    return bytes(out)


def platform_image(font_path, title, sub):
    w, h = 521, 165
    img = Image.new("L", (w, h), 255)
    d = ImageDraw.Draw(img)
    f, (l, t, r, b) = fit_text(d, title, font_path, w - 40, 80)
    d.text(((w - (r - l)) // 2 - l, 25 - t), title, font=f, fill=0)
    f2, (l2, t2, r2, b2) = fit_text(d, sub, font_path, w - 40, 26)
    d.text(((w - (r2 - l2)) // 2 - l2, 125 - t2), sub, font=f2, fill=0)
    return img


def main():
    import json
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--font", help="TrueType font to use")
    ap.add_argument("--force", action="store_true", help="overwrite existing images")
    args = ap.parse_args()
    font_path = find_font(args.font)
    if not font_path:
        print("warning: no TrueType font found, using Pillow's default", file=sys.stderr)

    with open(os.path.join(DIST, "games.json"), encoding="utf-8") as fh:
        table = json.load(fh)
    images = os.path.join(DIST, "platforms", "_images")
    targets = []
    for core in table["cores"]:
        sub = core.get("image_subtitle") or "%s %d" % (table["manufacturer"], core["year"])
        targets.append((platform_image(font_path, core["name"].upper() if core["bitstream"] == "system" else core["name"], sub),
                        os.path.join(images, core["platform"] + ".bin")))
    placeholder = os.path.join(images, table["placeholder_image"])
    if placeholder not in [p for _, p in targets]:
        targets.insert(0, (platform_image(font_path, "ATARI G42", "Guardians of the 'Hood  /  Danger Express"), placeholder))
    for img, path in targets:
        if os.path.exists(path) and not args.force:
            print(f"kept {os.path.relpath(path, os.path.join(HERE, '..'))} (--force to replace it)")
            continue
        data = to_pocket(img)
        assert len(data) == 521 * 165 * 2, (path, len(data))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as fh:
            fh.write(data)
        print(f"wrote {os.path.relpath(path, os.path.join(HERE, '..'))} ({len(data)} bytes)")


if __name__ == "__main__":
    main()
