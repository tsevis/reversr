#!/usr/bin/env python3
"""Writes Reversr's asset catalog: app icon, splash key art (1x and 2x) and studio mark.

    uv run --no-project --with pillow --with numpy Scripts/make_artwork.py

The icon is a strip of film frames running backwards under a rewind mark. The key art is
what Reversr does: a ball's fall, frame by frame, played from the last frame to the first.
The studio mark and the name are left out; SwiftUI draws them on top so they stay sharp.
"""

from __future__ import annotations

import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "Resources" / "Assets.xcassets"
STUDIO_MARK = ROOT / "Resources" / "artwork" / "TVDLogo.png"
FONT = "/System/Library/Fonts/HelveticaNeue.ttc"
SUPERSAMPLE = 4
TEAL, VIOLET = (38, 198, 218), (124, 77, 255)
INK_TOP, INK_BOTTOM = (58, 58, 63), (30, 30, 34)
ART_WIDTH, ART_HEIGHT = 660, 260  # points; SplashView lays the lockup out on the same grid
ICON_SIZES = [16, 32, 128, 256, 512]


def _gradient(size, top, bottom):
    width, height = size
    t = np.linspace(0.0, 1.0, height)[:, None, None]
    rows = (np.array(top) * (1 - t) + np.array(bottom) * t).astype(np.uint8)
    return Image.fromarray(np.repeat(rows, width, axis=1), "RGB")


def _mix(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


def _rewind(draw, cx, cy, size, fill):
    """Two left-pointing triangles, the universal reverse mark."""
    for offset in (0, size * 0.78):
        tip = cx - size * 0.78 + offset - size * 0.39
        draw.polygon([(tip, cy), (tip + size * 0.85, cy - size * 0.62), (tip + size * 0.85, cy + size * 0.62)],
                     fill=fill)


def make_icon(size=1024):
    """A film strip whose frames fade from bright to dim right to left, under a rewind mark."""
    s = size * SUPERSAMPLE
    k = s / 1024
    body = _gradient((s, s), INK_TOP, INK_BOTTOM)
    draw = ImageDraw.Draw(body)
    strip_top, strip_bottom = 600 * k, 820 * k
    draw.rectangle((100 * k, strip_top, s - 100 * k, strip_bottom), fill=(18, 18, 21))
    for i in range(14):
        x = 120 * k + i * 58 * k
        for y in (strip_top + 14 * k, strip_bottom - 40 * k):
            draw.rounded_rectangle((x, y, x + 30 * k, y + 26 * k), 6 * k, fill=(70, 70, 76))
    frames = 4
    frame_w, gap = 158 * k, 22 * k
    left = (s - (frames * frame_w + (frames - 1) * gap)) / 2
    for i in range(frames):
        x = left + i * (frame_w + gap)
        draw.rounded_rectangle((x, strip_top + 52 * k, x + frame_w, strip_bottom - 52 * k), 12 * k,
                               fill=_mix((70, 70, 80), _mix(TEAL, VIOLET, i / (frames - 1)), 0.25 + 0.75 * i / (frames - 1)))
    _rewind(draw, s / 2, 360 * k, 190 * k, (242, 242, 245))
    mask = Image.new("L", (s, s), 0)
    ImageDraw.Draw(mask).rounded_rectangle((100 * k, 100 * k, s - 100 * k, s - 100 * k), 185 * k, fill=255)
    icon = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    icon.paste(body, (0, 0), mask)
    return icon.resize((size, size), Image.Resampling.LANCZOS)


def make_key_art(scale):
    """A falling ball's frames, laid out from the last frame to the first: it rises."""
    s = SUPERSAMPLE * scale
    w, h = ART_WIDTH * s, ART_HEIGHT * s
    art = _gradient((w, h), (23, 23, 26), (12, 12, 14)).convert("RGBA")
    draw = ImageDraw.Draw(art)
    frames, left, right, top, bottom = 9, 30 * s, (ART_WIDTH - 30) * s, 22 * s, 150 * s
    step = (right - left) / frames
    font = ImageFont.truetype(FONT, 10 * s)
    for i in range(frames):
        source = frames - 1 - i  # reversed: the last source frame comes first
        x = left + i * step
        colour = _mix(TEAL, VIOLET, i / (frames - 1))
        draw.rounded_rectangle((x, top, x + step - 8 * s, bottom), 6 * s, outline=(60, 60, 66), width=s)
        fall = (source / (frames - 1)) ** 2  # free fall: distance grows with time squared
        cy = top + 18 * s + fall * (bottom - top - 36 * s)
        cx = x + (step - 8 * s) / 2
        r = 9 * s
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), fill=colour)
        draw.text((x + 5 * s, bottom - 5 * s), str(source + 1), font=font, fill=(120, 120, 128), anchor="ls")
    return art.resize((ART_WIDTH * scale, ART_HEIGHT * scale), Image.Resampling.LANCZOS).convert("RGB")


def _write_set(folder, images, contents):
    folder.mkdir(parents=True, exist_ok=True)
    for name, image in images.items():
        image.save(folder / name)
    (folder / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")


def main():
    info = {"author": "xcode", "version": 1}
    CATALOG.mkdir(parents=True, exist_ok=True)
    (CATALOG / "Contents.json").write_text(json.dumps({"info": info}, indent=2) + "\n")

    icon = make_icon()
    icons, entries = {}, []
    for size in ICON_SIZES:
        for factor in (1, 2):
            name = f"icon_{size}x{size}{'@2x' if factor == 2 else ''}.png"
            icons[name] = icon.resize((size * factor, size * factor), Image.Resampling.LANCZOS)
            entries.append({"idiom": "mac", "size": f"{size}x{size}", "scale": f"{factor}x", "filename": name})
    _write_set(CATALOG / "AppIcon.appiconset", icons, {"images": entries, "info": info})

    _write_set(CATALOG / "KeyArt.imageset",
               {"KeyArt.png": make_key_art(1), "KeyArt@2x.png": make_key_art(2)},
               {"images": [{"idiom": "universal", "scale": "1x", "filename": "KeyArt.png"},
                           {"idiom": "universal", "scale": "2x", "filename": "KeyArt@2x.png"}], "info": info})

    _write_set(CATALOG / "TVDLogo.imageset", {"TVDLogo.png": Image.open(STUDIO_MARK).convert("RGBA")},
               {"images": [{"idiom": "universal", "filename": "TVDLogo.png"}], "info": info,
                "properties": {"preserves-vector-representation": False}})
    print(f"Wrote {CATALOG}")


if __name__ == "__main__":
    main()
