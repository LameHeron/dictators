#!/usr/bin/env python3
"""Generate the game's pixel-art sprites into the object folders.

Original low-res art in the spirit of early-90s DOS strategy games: a small
fixed palette, 1px black outlines, dithering instead of gradients. Everything
is drawn from code and ASCII templates in this file, so the output is fully
reproducible (no randomness outside seeded RNGs) and needs no third-party
packages: PNGs are written with zlib + struct.

Output (in assets/objects/<type>/<id>/, one folder per object):
  terrain/<id>/sprite.png, sprite_<n>.png      28x32 hex tiles, n = 1..3 variants
  units/<id>/sprite.png                        16x16, drawn on the owner-colored box
  districts/city_center/city_<tier>.png        20x20 buildings over the owner color
  districts/city_center/walls.png              24x24 ring for cities with walls
  districts/<id>/sprite.png                    28x32 hex overlay
  resources/<id>/sprite.png                    10x10 icon
  improvements/<id>/sprite.png                 28x32 hex overlay (land layer only)
  improvements/<id>/lit.png                    28x32 burning watch post (signal_fire, watchtower)
And toolbar icons for the HUD: assets/ui/icons/<name>.png (12x12 drawn at 2x).

Every folder it writes gets a sprite.yaml listing the generated files. A PNG
that is not listed there was drawn by hand and is never overwritten, unless
--force is given.

Usage: tools/gen_sprites.py [--force] [--preview out.png]
"""
from __future__ import annotations

import math
import random
import yaml
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "objects"
MARKER = "sprite.yaml"

TILE_W, TILE_H = 28, 32
VARIANTS = 4

Color = tuple  # (r, g, b, a)


def rgb(h: str, a: int = 255) -> Color:
    h = h.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), a)


def shade(c: Color, k: float) -> Color:
    """k < 0 darkens toward black, k > 0 lightens toward white."""
    if k < 0:
        return (int(c[0] * (1 + k)), int(c[1] * (1 + k)), int(c[2] * (1 + k)), c[3])
    return (int(c[0] + (255 - c[0]) * k), int(c[1] + (255 - c[1]) * k), int(c[2] + (255 - c[2]) * k), c[3])


def mix(a: Color, b: Color, t: float) -> Color:
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3)) + (255,)


BLACK = rgb("000000")
CLEAR = (0, 0, 0, 0)

# Shared palette for templates. One letter per color.
PAL = {
    "K": rgb("000000"), "w": rgb("ffffff"), "l": rgb("c4c4c4"), "m": rgb("848484"),
    "d": rgb("4a4a4a"), "s": rgb("f0b484"), "b": rgb("94602c"), "n": rgb("5c3818"),
    "y": rgb("f4d444"), "o": rgb("d87020"), "r": rgb("c42424"), "u": rgb("2c4cc4"),
    "c": rgb("5ca8e8"), "g": rgb("30883a"), "t": rgb("dcc490"), "k": rgb("6c7438"),
    "p": rgb("d048d0"), "q": rgb("802080"), "e": rgb("70b0ff"),
}


# ------------------------------------------------------------------ canvas

class Canvas:
    def __init__(self, w: int, h: int, fill: Color = CLEAR):
        self.w, self.h = w, h
        self.px = [[fill] * w for _ in range(h)]

    def get(self, x: int, y: int) -> Color:
        if 0 <= x < self.w and 0 <= y < self.h:
            return self.px[y][x]
        return CLEAR

    def set(self, x: int, y: int, c: Color) -> None:
        if 0 <= x < self.w and 0 <= y < self.h:
            self.px[y][x] = c

    def rect(self, x: int, y: int, w: int, h: int, c: Color) -> None:
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                self.set(xx, yy, c)

    def frame(self, x: int, y: int, w: int, h: int, c: Color) -> None:
        for xx in range(x, x + w):
            self.set(xx, y, c)
            self.set(xx, y + h - 1, c)
        for yy in range(y, y + h):
            self.set(x, yy, c)
            self.set(x + w - 1, yy, c)

    def line(self, x0: int, y0: int, x1: int, y1: int, c: Color) -> None:
        dx, dy = abs(x1 - x0), -abs(y1 - y0)
        sx, sy = (1 if x0 < x1 else -1), (1 if y0 < y1 else -1)
        err = dx + dy
        while True:
            self.set(x0, y0, c)
            if x0 == x1 and y0 == y1:
                break
            e2 = 2 * err
            if e2 >= dy:
                err += dy
                x0 += sx
            if e2 <= dx:
                err += dx
                y0 += sy

    def disc(self, cx: float, cy: float, r: float, c: Color) -> None:
        for y in range(int(cy - r - 1), int(cy + r + 2)):
            for x in range(int(cx - r - 1), int(cx + r + 2)):
                if (x + 0.5 - cx) ** 2 + (y + 0.5 - cy) ** 2 <= r * r:
                    self.set(x, y, c)

    def blit(self, other: "Canvas", ox: int, oy: int) -> None:
        for y in range(other.h):
            for x in range(other.w):
                c = other.px[y][x]
                if c[3] > 0:
                    self.set(ox + x, oy + y, c)

    def outline(self, c: Color = BLACK) -> "Canvas":
        """Return a copy with a 1px outline around every opaque area."""
        out = Canvas(self.w, self.h)
        for y in range(self.h):
            for x in range(self.w):
                if self.px[y][x][3] > 0:
                    out.px[y][x] = self.px[y][x]
                elif any(self.get(x + dx, y + dy)[3] > 0 for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                    out.px[y][x] = c
        return out

    def scaled(self, k: int) -> "Canvas":
        out = Canvas(self.w * k, self.h * k)
        for y in range(out.h):
            for x in range(out.w):
                out.px[y][x] = self.px[y // k][x // k]
        return out

    def save(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        raw = bytearray()
        for row in self.px:
            raw.append(0)
            for c in row:
                raw.extend(c if c[3] > 0 else CLEAR)

        def chunk(tag: bytes, data: bytes) -> bytes:
            return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

        png = b"\x89PNG\r\n\x1a\n"
        png += chunk(b"IHDR", struct.pack(">IIBBBBB", self.w, self.h, 8, 6, 0, 0, 0))
        png += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
        png += chunk(b"IEND", b"")
        path.write_bytes(png)


def template(rows: list[str], size: int | None = None, outline: bool = True) -> Canvas:
    """Turn an ASCII template (letters from PAL, '.' = clear) into a canvas,
    centered in a size x size square with a 1px margin, then outlined."""
    th, tw = len(rows), max(len(r) for r in rows)
    w = h = size if size is not None else max(tw, th) + 2
    cv = Canvas(w, h)
    ox, oy = (w - tw) // 2, (h - th) // 2
    for y, row in enumerate(rows):
        for x, ch in enumerate(row):
            if ch != ".":
                cv.set(ox + x, oy + y, PAL[ch])
    return cv.outline() if outline else cv


# ------------------------------------------------------------------ hex shape

def inside(px: float, py: float) -> bool:
    """Same pointy-top hex test as TileArt.inside in libs/gdcore/ui/tile_art.gd."""
    cx = TILE_W / 2.0
    dx = abs(px - cx)
    dy = abs(py - TILE_H / 2.0)
    if dx > cx:
        return False
    return dy <= TILE_H / 2.0 - dx * (TILE_H / 4.0) / cx


def inside_inset(x: int, y: int, inset: float) -> bool:
    cx, cy = TILE_W / 2.0, TILE_H / 2.0
    k = 1.0 / (1.0 - inset)
    return inside(cx + (x + 0.5 - cx) * k, cy + (y + 0.5 - cy) * k)


def hex_finish(img: Canvas, rim: float = -0.2) -> Canvas:
    """Clip to the hex and darken the 1px rim, like the procedural tiles."""
    for y in range(TILE_H):
        for x in range(TILE_W):
            if not inside(x + 0.5, y + 0.5):
                img.px[y][x] = CLEAR
            elif not (inside(x + 1.5, y + 0.5) and inside(x - 0.5, y + 0.5) and inside(x + 0.5, y + 1.6) and inside(x + 0.5, y - 0.6)):
                img.px[y][x] = shade(img.px[y][x], rim)
    return img


# ------------------------------------------------------------------ terrain

def speckle(img: Canvas, rng: random.Random, c: Color, n: int) -> None:
    for _ in range(n):
        img.set(rng.randrange(TILE_W), rng.randrange(TILE_H), c)


def dither_band(img: Canvas, rng: random.Random, c: Color, bands: int) -> None:
    for _ in range(bands):
        y0 = rng.randrange(2, TILE_H - 4)
        x0 = rng.randrange(0, TILE_W - 8)
        for y in range(y0, y0 + rng.randint(2, 4)):
            for x in range(x0, x0 + rng.randint(8, 16)):
                if (x + y) % 2 == 0:
                    img.set(x, y, c)


def t_ocean(rng: random.Random) -> Canvas:
    base = rgb("1c3c9c")
    img = Canvas(TILE_W, TILE_H, base)
    dither_band(img, rng, rgb("2850bc"), 5)
    crest, foam = rgb("5c8cf0"), rgb("d8ecff")
    for _ in range(6):
        x, y = rng.randrange(2, TILE_W - 6), rng.randrange(5, TILE_H - 5)
        if not inside(x + 2, y):
            continue
        img.set(x, y + 1, crest)
        img.set(x + 1, y, crest)
        img.set(x + 2, y, crest)
        img.set(x + 3, y + 1, crest)
        if rng.random() < 0.5:
            img.set(x + 1, y, foam)
    return img


def tufts(img: Canvas, rng: random.Random, c: Color, n: int) -> None:
    for _ in range(n):
        x, y = rng.randrange(1, TILE_W - 3), rng.randrange(2, TILE_H - 2)
        img.set(x, y, c)
        img.set(x + 1, y - 1, c)
        img.set(x + 2, y, c)


def t_grassland(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("3ca030"))
    dither_band(img, rng, rgb("349028"), 3)
    speckle(img, rng, rgb("2c7820"), 18)
    tufts(img, rng, rgb("246c1c"), 9)
    speckle(img, rng, rgb("68c848"), 16)
    for _ in range(rng.randint(0, 2)):
        img.set(rng.randrange(5, 23), rng.randrange(8, 24), rgb("f4e060"))
    return img


def t_plains(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("b0a848"))
    dither_band(img, rng, rgb("a09838"), 3)
    stroke, light = rgb("887c2c"), rgb("d8cc68")
    for _ in range(12):
        x, y = rng.randrange(0, TILE_W - 3), rng.randrange(1, TILE_H - 1)
        for k in range(rng.randint(2, 4)):
            img.set(x + k, y, stroke)
    tufts(img, rng, rgb("7c8c30"), 5)
    speckle(img, rng, light, 16)
    return img


def t_desert(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("e0c070"))
    speckle(img, rng, rgb("c8a458"), 16)
    light, dark = rgb("f4dca0"), rgb("b89448")
    for _ in range(3):
        cx, cy, r = rng.randrange(5, 23), rng.randrange(8, 26), rng.randint(4, 7)
        for dx in range(-r, r + 1):
            yy = cy - (r * r - dx * dx) // (2 * r)
            img.set(cx + dx, yy, light)
            img.set(cx + dx, yy + 1, dark if dx > 0 else light)
    speckle(img, rng, rgb("fcecc0"), 8)
    return img


def t_tundra(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("8c9a84"))
    for _ in range(4):
        cx, cy = rng.randrange(3, 25), rng.randrange(4, 28)
        for y in range(cy - 2, cy + 2):
            for x in range(cx - 3, cx + 3):
                if (x + y) % 2 == 0 or rng.random() < 0.3:
                    img.set(x, y, rgb("a8b4a0"))
    speckle(img, rng, rgb("687860"), 22)
    tufts(img, rng, rgb("5c6c50"), 5)
    speckle(img, rng, rgb("f0f4f4"), 7)
    return img


def t_arctic(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("e4eef4"))
    dither_band(img, rng, rgb("c8d8e8"), 4)
    crack = rgb("98b0cc")
    for _ in range(3):
        x, y = rng.randrange(3, 22), rng.randrange(6, 26)
        for k in range(rng.randint(4, 7)):
            img.set(x + k, y + (k // 2) * (1 if rng.random() < 0.7 else 0), crack)
    speckle(img, rng, rgb("ffffff"), 12)
    return img


def tree_round(img: Canvas, x: int, y: int, body: Color, light: Color, dark: Color) -> None:
    for dy in range(-2, 3):
        for dx in range(-2, 3):
            if abs(dx) + abs(dy) <= 3:
                img.set(x + dx, y + dy, body)
    for dx, dy in ((-1, -1), (-1, -2), (0, -2), (-2, -1)):
        img.set(x + dx, y + dy, light)
    for dx, dy in ((2, 1), (1, 2), (0, 3), (-1, 3), (1, 3), (2, 2), (3, 0), (3, 1)):
        img.set(x + dx, y + dy, dark)
    img.set(x, y + 3, rgb("5a3818"))


def tree_conifer(img: Canvas, x: int, y: int, body: Color, light: Color, dark: Color) -> None:
    for dy in range(6):
        half = (dy + 1) // 2
        for dx in range(-half, half + 1):
            img.set(x + dx, y - 4 + dy, light if dx < 0 and dy > 1 else body)
        img.set(x + half + 1, y - 4 + dy, dark)
    for dx in range(-3, 5):
        img.set(x + dx, y + 2, dark)
    img.set(x, y + 2, rgb("5a3818"))


def forest_like(rng: random.Random, base: Color, kinds: list[str], pal: tuple) -> Canvas:
    img = Canvas(TILE_W, TILE_H, base)
    speckle(img, rng, shade(base, -0.3), 30)
    off = 0
    for y in range(7, 30, 5):
        off = 3 - off
        for x in range(2 + off, 27, 6):
            tx, ty = x + rng.randint(-1, 1), y + rng.randint(-1, 1)
            if not inside(tx + 0.5, ty + 2.5) or not inside(tx + 0.5, ty - 2.5):
                continue
            kind = rng.choice(kinds)
            if kind == "conifer":
                tree_conifer(img, tx, ty, *pal)
            else:
                tree_round(img, tx, ty, *pal)
    return img


def t_forest(rng: random.Random) -> Canvas:
    return forest_like(rng, rgb("285c24"), ["conifer", "conifer", "round"], (rgb("2c7c30"), rgb("54a444"), rgb("143c14")))


def t_jungle(rng: random.Random) -> Canvas:
    img = forest_like(rng, rgb("287c3c"), ["round"], (rgb("38a848"), rgb("80d460"), rgb("185028")))
    vine = rgb("a0d850")
    for _ in range(6):
        img.set(rng.randrange(TILE_W), rng.randrange(TILE_H), vine)
    return img


def t_swamp(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("4a6648"))
    speckle(img, rng, rgb("3a5238"), 24)
    water, glint = rgb("345a7c"), rgb("78a8cc")
    for _ in range(5):
        x, y, w = rng.randrange(3, 19), rng.randrange(7, 26), rng.randint(5, 8)
        for k in range(w):
            img.set(x + k, y, water)
            if 0 < k < w - 1:
                img.set(x + k, y + 1, water)
        img.set(x + 1, y, glint)
    reed, top = rgb("8ca45c"), rgb("6c4c24")
    for _ in range(7):
        x, y = rng.randrange(3, 25), rng.randrange(8, 28)
        h = rng.randint(2, 3)
        for k in range(h):
            img.set(x, y - k, reed)
        img.set(x, y - h, top)
    return img


def hump(img: Canvas, cx: int, by: int, r: int, light: Color, mid: Color, dark: Color, edge: Color) -> None:
    hgt = int(r * 0.75)
    for dx in range(-r, r + 1):
        top = by - int(math.sqrt(max(0.0, r * r - dx * dx)) * hgt / r)
        for y in range(top, by + 1):
            c = light if dx < -r // 3 else (mid if dx < r // 3 else dark)
            if (dx + y) % 2 == 0 and abs(dx + r // 3) <= 1:
                c = mid
            img.set(cx + dx, y, c)
        img.set(cx + dx, top, edge if dx > -r // 2 else light)
        img.set(cx + dx, top - 1, edge)


def t_hills(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("8c8040"))
    speckle(img, rng, rgb("74682c"), 18)
    tufts(img, rng, rgb("5c7c2c"), 4)
    spots = [(9 + rng.randint(-1, 1), 16 + rng.randint(-1, 1), rng.randint(6, 7)),
             (19 + rng.randint(-1, 1), 20 + rng.randint(-1, 1), rng.randint(6, 8)),
             (11 + rng.randint(-1, 1), 26, rng.randint(5, 6))]
    for cx, by, r in spots:
        hump(img, cx, by, r, rgb("c4b060"), rgb("a08c44"), rgb("6c5c28"), rgb("4c3c18"))
    return img


def peak(img: Canvas, cx: int, by: int, h: int, rng: random.Random) -> None:
    light, dark, edge, snow = rgb("b4aca0"), rgb("6c645c"), rgb("38302a"), rgb("f8f8fc")
    for dy in range(h):
        half = int(dy * 0.8) + 1
        y = by - h + dy
        for dx in range(-half, half + 1):
            c = light if dx < 0 else dark
            if dy < h // 3 + (1 if (dx + dy) % 3 == 0 else 0):
                c = snow if dx <= 0 else rgb("c8d0dc")
            img.set(cx + dx, y, c)
        img.set(cx - half - 1, y, edge)
        img.set(cx + half + 1, y, edge)
    img.set(cx, by - h - 1, edge)
    for k in range(2):
        x = cx + rng.randint(-2, 2)
        img.set(x, by - h // 2 + k, edge)


def t_mountains(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("7a6c58"))
    speckle(img, rng, rgb("5c503c"), 20)
    peak(img, 8 + rng.randint(-1, 1), 22, 11 + rng.randint(0, 2), rng)
    peak(img, 20 + rng.randint(-1, 1), 23, 12 + rng.randint(0, 2), rng)
    peak(img, 14 + rng.randint(-1, 1), 28, 14 + rng.randint(0, 2), rng)
    return img


def t_lake(rng: random.Random) -> Canvas:
    base = rgb("2c6cc8")
    img = Canvas(TILE_W, TILE_H, base)
    dither_band(img, rng, rgb("3a80dc"), 4)
    for _ in range(5):
        x, y = rng.randrange(4, TILE_W - 6), rng.randrange(6, TILE_H - 6)
        img.set(x, y, rgb("7ab4f4"))
        img.set(x + 1, y, rgb("7ab4f4"))
    # Reeds along the shore.
    for _ in range(7):
        x, y = rng.randrange(1, TILE_W - 1), rng.randrange(1, TILE_H - 1)
        if inside(x + 0.5, y + 0.5) and not inside_inset(x, y, 0.2):
            img.set(x, y, rgb("4c8a2c"))
            img.set(x, y - 1, rgb("6caa3c"))
    return img


def t_oasis(rng: random.Random) -> Canvas:
    img = t_desert(rng)
    pond, deep = rgb("3a8ce0"), rgb("2468b8")
    cx, cy = 13 + rng.randint(-2, 2), 18 + rng.randint(-1, 2)
    for y in range(cy - 3, cy + 4):
        for x in range(cx - 5, cx + 6):
            if ((x - cx) / 5.5) ** 2 + ((y - cy) / 3.2) ** 2 <= 1.0:
                img.set(x, y, deep if y > cy else pond)
    for y in range(cy - 4, cy + 5):
        for x in range(cx - 7, cx + 8):
            if 1.0 < ((x - cx) / 6.8) ** 2 + ((y - cy) / 4.2) ** 2 <= 1.35:
                img.set(x, y, rgb("5c9a34"))
    # Palms.
    for px, py in ((cx - 6, cy - 3), (cx + 5, cy - 4), (cx + 1, cy - 7)):
        for k in range(5):
            img.set(px, py - k, rgb("7a5028"))
        for dx, dy in ((-3, -5), (-2, -6), (-1, -6), (1, -6), (2, -6), (3, -5), (-2, -4), (2, -4), (0, -7)):
            img.set(px + dx, py + dy, rgb("2c8a2c"))
        img.set(px, py - 6, rgb("4cb04c"))
    return img


def t_shallow_sea(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("2a7ccc"))
    dither_band(img, rng, rgb("3a90d8"), 5)
    speckle(img, rng, rgb("5aa8e0"), 10)
    for _ in range(5):
        x, y = rng.randrange(2, TILE_W - 6), rng.randrange(5, TILE_H - 5)
        if inside(x + 2, y):
            for k in range(4):
                img.set(x + k, y + (1 if k in (0, 3) else 0), rgb("9cd0f4"))
    speckle(img, rng, rgb("c8b878"), 5)   # sandbanks seen through the water
    return img


def t_deep_ocean(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("0c2266"))
    dither_band(img, rng, rgb("102a78"), 6)
    speckle(img, rng, rgb("081a50"), 18)
    for _ in range(3):
        x, y = rng.randrange(2, TILE_W - 6), rng.randrange(5, TILE_H - 5)
        if inside(x + 2, y):
            img.set(x, y + 1, rgb("2c4ca0"))
            img.set(x + 1, y, rgb("2c4ca0"))
            img.set(x + 2, y, rgb("2c4ca0"))
            img.set(x + 3, y + 1, rgb("2c4ca0"))
    return img


def t_steppe(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("b8ac5c"))
    dither_band(img, rng, rgb("a89c4c"), 3)
    speckle(img, rng, rgb("948840"), 18)
    for _ in range(9):   # feather grass
        x, y = rng.randrange(1, TILE_W - 2), rng.randrange(3, TILE_H - 1)
        img.set(x, y, rgb("d8d090"))
        img.set(x + 1, y - 1, rgb("e8e4b0"))
        img.set(x - 1, y - 1, rgb("c8c078"))
    speckle(img, rng, rgb("7c7c38"), 8)
    return img


def palm(img: Canvas, px: int, py: int, rng: random.Random) -> None:
    trunk = rgb("8a5a28")
    for k in range(7):
        img.set(px + (1 if k > 4 else 0), py - k, trunk)
        img.set(px + 1 + (1 if k > 4 else 0), py - k, rgb("5a3818"))
    top = py - 7
    fronds = ((-4, 1), (-3, 0), (-2, -1), (-1, -1), (0, -2), (1, -1), (2, -1), (3, 0), (4, 1), (5, 2), (-5, 2), (0, -1), (1, 0), (-1, 0))
    for dx, dy in fronds:   # dark outline first, then the leaves
        for ox, oy in ((0, 1), (1, 0), (-1, 0), (0, -1)):
            if img.get(px + dx + ox, top + dy + oy) != rgb("0c3c10"):
                img.set(px + dx + ox, top + dy + oy, rgb("0c3c10"))
    for dx, dy in fronds:
        img.set(px + dx, top + dy, rgb("d8e048") if dy < 0 else rgb("78c030"))
    img.set(px, top + 1, rgb("6c3c14"))


def t_palm_grove(rng: random.Random) -> Canvas:
    img = t_grassland(rng)
    speckle(img, rng, rgb("d8c878"), 10)
    for px, py in ((6, 15), (16, 12), (22, 20), (10, 24), (18, 28)):
        x, y = px + rng.randint(-1, 1), py + rng.randint(-1, 1)
        if inside(x + 0.5, y - 7.5) and inside(x + 0.5, y + 0.5):
            palm(img, x, y, rng)
    return img


def t_taiga(rng: random.Random) -> Canvas:
    img = forest_like(rng, rgb("1e4434"), ["conifer"], (rgb("1c5c44"), rgb("3c7c5c"), rgb("0c2c20")))
    speckle(img, rng, rgb("e8f0f4"), 10)   # snow between the firs
    return img


def t_canyon(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("c4703c"))
    dither_band(img, rng, rgb("b0602c"), 4)
    speckle(img, rng, rgb("e0985c"), 14)
    # A winding gorge across the tile.
    y = rng.randint(10, 14)
    for x in range(0, TILE_W):
        y += rng.choice((-1, 0, 0, 1))
        y = max(6, min(TILE_H - 8, y))
        for k in range(4):
            img.set(x, y + k, rgb("4c2410") if 0 < k < 3 else rgb("80401c"))
        img.set(x, y - 1, rgb("f0b070"))
    for _ in range(4):
        x, yy = rng.randrange(2, 24), rng.randrange(18, 28)
        for k in range(rng.randint(3, 6)):
            img.set(x + k, yy, rgb("8c4820"))
    return img


def t_volcano(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("4c3a32"))
    speckle(img, rng, rgb("2c2220"), 24)
    cx, by, h = 14, 27, 17
    for dy in range(h):
        half = int(dy * 0.75) + 2
        y = by - h + dy
        for dx in range(-half, half + 1):
            img.set(cx + dx, y, rgb("6c5448") if dx < 0 else rgb("3c2c26"))
        img.set(cx - half - 1, y, rgb("1c1410"))
        img.set(cx + half + 1, y, rgb("1c1410"))
    for dx in range(-2, 3):   # glowing crater and lava streams
        img.set(cx + dx, by - h, rgb("f0a020"))
        img.set(cx + dx, by - h + 1, rgb("d04010"))
    for k in range(7):
        img.set(cx - 1 - k // 3, by - h + 2 + k, rgb("e05010"))
        img.set(cx + 2 + k // 4, by - h + 2 + k, rgb("c03010"))
    for k in range(6):   # smoke
        img.set(cx + rng.randint(-2, 2), by - h - 2 - k, rgb("9a9a9a") if k % 2 else rgb("c8c8c8"))
    return img


def t_snow_mountains(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("b8c4d4"))
    speckle(img, rng, rgb("8c98ac"), 18)
    for cx, by, h in ((7, 23, 14), (21, 24, 15), (14, 30, 19)):
        x0 = cx + rng.randint(-1, 1)
        for dy in range(h):
            half = int(dy * 0.85) + 1
            y = by - h + dy
            for dx in range(-half, half + 1):
                c = rgb("ffffff") if dx <= 0 else rgb("c8d4e8")
                if dy > h * 0.7:
                    c = rgb("8c94a8") if dx <= 0 else rgb("5c6478")
                img.set(x0 + dx, y, c)
            img.set(x0 - half - 1, y, rgb("2c3448"))
            img.set(x0 + half + 1, y, rgb("2c3448"))
    return img


def t_lava(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("c03010"))
    speckle(img, rng, rgb("f0a020"), 30)
    speckle(img, rng, rgb("801808"), 24)
    speckle(img, rng, rgb("ffe080"), 6)
    return img


def t_basalt(rng: random.Random) -> Canvas:
    img = Canvas(TILE_W, TILE_H, rgb("3a3434"))
    speckle(img, rng, rgb("26201f"), 30)
    speckle(img, rng, rgb("5a5250"), 16)
    return img


TERRAIN = {
    "lava": t_lava, "basalt": t_basalt,
    "ocean": t_ocean, "grassland": t_grassland, "plains": t_plains, "desert": t_desert,
    "tundra": t_tundra, "arctic": t_arctic, "forest": t_forest, "jungle": t_jungle,
    "swamp": t_swamp, "hills": t_hills, "mountains": t_mountains, "lake": t_lake, "oasis": t_oasis,
    "shallow_sea": t_shallow_sea, "deep_ocean": t_deep_ocean, "steppe": t_steppe, "palm_grove": t_palm_grove,
    "taiga": t_taiga, "canyon": t_canyon, "volcano": t_volcano, "snow_mountains": t_snow_mountains,
}


def gen_terrain() -> dict[str, list[Canvas]]:
    out: dict[str, list[Canvas]] = {}
    for tid, fn in TERRAIN.items():
        tiles = []
        for v in range(VARIANTS):
            rng = random.Random(f"{tid}/{v}")
            # Blending ground has no dark rim, so its tiles flow into each other.
            # No dark rim: neighboring tiles flow into each other (the grid is a toggle).
            tiles.append(hex_finish(fn(rng), 0.0))
        out[tid] = tiles
    return out


# ------------------------------------------------------------------ units
# 14x14 templates; the generator adds a 1px margin and a black outline.

UNITS = {
    "settlers": [
        "..............",
        "...wwwwwww....",
        "..wwlwwwlww...",
        ".wwlwwwwwlww..",
        ".wlwwwwwwwlw..",
        ".wlwwwwwwwlw..",
        ".bbbbbbbbbbb..",
        ".bnbbnbbnbbbbb",
        ".bbbbbbbbbbb..",
        "..nn.....nn...",
        ".nmmn...nmmn..",
        ".nmmn...nmmn..",
        "..nn.....nn...",
    ],
    "geologist": [
        "......kkk.....",
        ".....kkkkk....",
        "....kkkkkkk...",
        "......sss.....",
        "......sss.....",
        ".......s......",
        ".....ttttt.m..",
        "....s.ttt.sm..",
        "....s.ttt..m..",
        ".....kkkk.mmm.",
        ".....k..k.....",
        ".....k..k.....",
        "....nn..nn....",
    ],
    "workers": [
        "......ttt.....",
        ".....ttttt....",
        "......sss.....",
        "......sss.....",
        ".......s......",
        ".....wwwwws...",
        "....s.www..s..",
        "....s.www..b..",
        ".....uuuu..b..",
        ".....u..u..b..",
        ".....u..u..b..",
        ".....u..u.lll.",
        "....nn..nnlll.",
    ],
    "warriors": [
        ".........nnn..",
        "........nnnn..",
        ".....nnn.nn...",
        ".....sss.n....",
        ".....sss.s....",
        "......s..s....",
        "....sssssss...",
        "...s.sssss....",
        "...s.sssss....",
        "....sbbbbb....",
        ".....bbbbb....",
        ".....s...s....",
        ".....s...s....",
        "....ss...ss...",
    ],
    "phalanx": [
        ".........l....",
        ".....rrr.l....",
        "....yyyy.b....",
        ".....yss.b....",
        "......s..b....",
        "..ooo.rrsb....",
        ".oyyyorrrb....",
        ".oyoyorr.b....",
        ".oyyyorr.b....",
        "..ooo.rr.b....",
        "......ss.b....",
        ".....s..sb....",
        ".....s..sb....",
        "....ss..ssb...",
    ],
    "archers": [
        "..b...........",
        ".b....ggg.....",
        ".b....sss.....",
        "b.....sss.....",
        "b......s......",
        "bwsssggggs....",
        "b.....ggg.s...",
        "b.....ggg..s..",
        "b.....nnn.....",
        ".b....ggg.....",
        ".b....s.s.....",
        "..b...s.s.....",
        ".....nn.nn....",
    ],
    "horsemen": [
        ".....nn.......",
        ".....ss....l..",
        ".....ss...b...",
        "....rrrr.b....",
        "...s.rrsb..bb.",
        "....rrr...bbbb",
        "...bbrrbbbbb.b",
        ".nbbbbrbbbb...",
        ".n.bbbbbbbb...",
        ".n.bbbbbbbb...",
        "...b.b...b.b..",
        "...b.b...b.b..",
        "...n.n...n.n..",
    ],
    "chariot": [
        "..nn..........",
        "..ss......bb..",
        ".rrrr....bbbb.",
        ".rrrr...bbb.b.",
        "yyyyy..bbb....",
        "yyyyynbbbbbb..",
        "yyyyy..bbbbbb.",
        ".nn....bbbbbb.",
        "nmmn...b.b.b.b",
        "nmmn...b.b.b.b",
        ".nn....n.n.n.n",
    ],
    "legion": [
        "......rrr.....",
        ".....llll.....",
        ".....lss......",
        "......s.......",
        ".rrrr.rrrs....",
        ".ryyr.lll.s...",
        ".ryyr.lll..l..",
        ".ryyr.lll..l..",
        ".rrrr.rrr.....",
        ".rrrr.rrr.....",
        "......s.s.....",
        "......s.s.....",
        ".....nn.nn....",
    ],
    "catapult": [
        "..dd..........",
        ".dmmd.........",
        "..dnb.........",
        "....b.........",
        ".....b........",
        "......b.......",
        ".......b..b...",
        "........bbb...",
        "...bbbbbbbbbb.",
        "...b...bb...b.",
        "..bbbbbbbbbbbb",
        "..nn......nn..",
        ".nmmn....nmmn.",
        "..nn......nn..",
    ],
    "pikemen": [
        "..........l...",
        ".....lll..l...",
        "....lllll.b...",
        ".....sss..b...",
        ".....sss..b...",
        "......s...b...",
        "....uuyuusb...",
        "...s.uyuu.b...",
        "...s.uyuu.b...",
        "....suyuu.b...",
        ".....uuuu.b...",
        ".....m..m.b...",
        ".....m..m.b...",
        "....nn..nnb...",
    ],
    "knights": [
        "............l.",
        "...........l..",
        ".....ll...b...",
        ".....ll..b....",
        "....lllbb..ll.",
        "....lllb..llll",
        "...wwlwwwlll..",
        ".wwwwlwwwww...",
        ".wwrwwwwwww...",
        ".wrrrwwwwww...",
        ".wwrwwwwwww...",
        "..b.b...b.b...",
        "..n.n...n.n...",
    ],
    "musketeers": [
        "....dddd......",
        "...dddddd...d.",
        ".....sss...d..",
        ".....sss..b...",
        "......s..b....",
        "....uuuusb....",
        "...uuwuuu.....",
        "...s.uwuu.....",
        "...s.uuuu.....",
        ".....uuuu.....",
        ".....w..w.....",
        ".....w..w.....",
        "....dd..dd....",
    ],
    "cannon": [
        "..........ddd.",
        ".......ddddddd",
        "....ddddddddd.",
        "...bbddddd....",
        "..bbbnnn......",
        ".bbbnmmmn.....",
        "bbb.nm.mn.....",
        "b...nmmmn.....",
        ".....nnn......",
    ],
    "riflemen": [
        ".....kkk......",
        "....kkkkk.....",
        ".....sss...l..",
        ".....sss...d..",
        "......s...d...",
        "....kkkksd....",
        "...kkkkkd.....",
        "...s.kkbk.....",
        "...sbkkkk.....",
        ".....kkkk.....",
        ".....k..k.....",
        ".....k..k.....",
        "....nn..nn....",
    ],
    "cavalry": [
        ".......l......",
        "......l.......",
        "....dd.l......",
        "....ss.s......",
        "....ss.s......",
        "...uuuus...nn.",
        "...uuuu...nnnn",
        "...nuuunnnnn.n",
        ".nnnnynnnnn...",
        ".n.nnnnnnnn...",
        "...n.n...n.n..",
        "...n.n...n.n..",
        "...d.d...d.d..",
    ],
    "artillery": [
        ".............d",
        "...........dd.",
        ".........dd...",
        ".....kkdd.....",
        "....kkkkk.....",
        "....kkkkk.....",
        "..kkkkkkkk....",
        "kkk..nnn......",
        "k...nmmmn.....",
        "....nm.mn.....",
        "....nmmmn.....",
        ".....nnn......",
    ],
    "trireme": [
        "......b.......",
        "....wwwww.....",
        "....wrwrw.....",
        "....wwwww.....",
        "....wrwrw.....",
        "......b.......",
        ".b....b.....b.",
        ".bbbbbbbbbbbb.",
        "..byybyybyybb.",
        "...bbbbbbbbb..",
        "..n.n.n.n.n...",
        ".n.n.n.n.n....",
    ],
    "galleon": [
        "...b...b...b..",
        "..www.www.www.",
        "..www.www.www.",
        "...b...b...b..",
        "..www.www.www.",
        "..www.www.www.",
        "..www.www.www.",
        "bb.b...b...b..",
        "bbbbbbbbbbbbbb",
        "bbybbbbbbbbbb.",
        ".bbnbnbnbnbb..",
        "..bbbbbbbbb...",
    ],
    "frigate": [
        "....b.....b...",
        "...www...www..",
        "...www...www..",
        "....b.....b...",
        "..wwwww.wwwww.",
        "..wwwww.wwwww.",
        "..wwwww.wwwww.",
        "....b.....b...",
        ".dddddddddddd.",
        ".ydydydydydyd.",
        "..dddddddddd..",
    ],
    "ironclad": [
        "......mm......",
        ".....mm.......",
        "......dd......",
        "......dd......",
        "....lllll.....",
        "..dllllllldd..",
        "mmmmmmmmmmmmmm",
        ".mmmmmmmmmmmm.",
        "..dddddddddd..",
    ],
}


# ------------------------------------------------------------------ buildings

def house(cv: Canvas, x: int, y: int, w: int, h: int, wall: Color, roof: Color, roof_h: int = 3) -> None:
    """A small building: pitched roof on top of a wall box, all outlined.
    (x, y) is the top-left of the wall box; the roof sits above it."""
    for k in range(roof_h):
        inset = roof_h - 1 - k
        cv.rect(x + inset - 1, y - roof_h + k, w - 2 * inset + 2, 1, roof)
        cv.set(x + inset - 2, y - roof_h + k, BLACK)
        cv.set(x + w - inset + 1, y - roof_h + k, BLACK)
    cv.rect(x + roof_h - 2, y - roof_h - 1, w - 2 * roof_h + 4, 1, BLACK)
    cv.rect(x, y, w, h, wall)
    cv.rect(x - 1, y + h, w + 2, 1, BLACK)
    cv.rect(x - 1, y, 1, h, BLACK)
    cv.rect(x + w, y, 1, h, BLACK)
    cv.rect(x - 1, y - 1, w + 2, 1, shade(roof, -0.35))
    if w >= 3 and h >= 3:
        cv.set(x + w // 2, y + h - 1, rgb("3c2410"))
        cv.set(x + w // 2, y + h - 2, rgb("3c2410"))


def block(cv: Canvas, x: int, y: int, w: int, h: int, fill: Color) -> None:
    cv.rect(x - 1, y - 1, w + 2, h + 2, BLACK)
    cv.rect(x, y, w, h, fill)
    cv.rect(x, y, w, 1, shade(fill, 0.3))
    cv.rect(x + w - 1, y, 1, h, shade(fill, -0.25))


def windows(cv: Canvas, x: int, y: int, w: int, h: int, c: Color, step: int = 2) -> None:
    for yy in range(y, y + h, step):
        for xx in range(x, x + w, step):
            cv.set(xx, yy, c)


WALL = rgb("e4d4b0")
ROOF_RED = rgb("b83820")
ROOF_BROWN = rgb("8c5428")


def gen_cities() -> dict[str, Canvas]:
    out: dict[str, Canvas] = {}
    # Tier 1: a hut and a house.
    c1 = Canvas(20, 20)
    house(c1, 3, 9, 6, 5, WALL, ROOF_BROWN)
    house(c1, 11, 11, 6, 5, WALL, ROOF_RED)
    out["city_1"] = c1
    # Tier 2: a cluster with a tower.
    c2 = Canvas(20, 20)
    block(c2, 9, 2, 3, 9, rgb("b0a890"))
    c2.set(10, 1, ROOF_RED)
    house(c2, 2, 8, 6, 4, WALL, ROOF_RED)
    house(c2, 13, 7, 5, 4, WALL, ROOF_BROWN)
    house(c2, 3, 15, 5, 3, WALL, ROOF_BROWN)
    house(c2, 11, 14, 6, 4, WALL, ROOF_RED)
    out["city_2"] = c2
    # Tier 3: a dense town with a domed hall.
    c3 = Canvas(20, 20)
    block(c3, 7, 4, 6, 6, rgb("d8d0c0"))
    c3.rect(8, 2, 4, 2, rgb("e8c040"))
    c3.rect(7, 2, 1, 2, BLACK)
    c3.rect(12, 2, 1, 2, BLACK)
    c3.rect(8, 1, 4, 1, BLACK)
    windows(c3, 8, 6, 4, 3, rgb("404060"))
    house(c3, 1, 6, 4, 4, WALL, ROOF_RED, 2)
    house(c3, 15, 6, 4, 4, WALL, ROOF_BROWN, 2)
    house(c3, 1, 14, 5, 4, WALL, ROOF_BROWN, 2)
    house(c3, 8, 14, 4, 4, WALL, ROOF_RED, 2)
    house(c3, 14, 14, 5, 4, WALL, ROOF_RED, 2)
    out["city_3"] = c3
    # Walls: a crenellated stone ring around the 20x20 city box.
    wl = Canvas(24, 24)
    stone, dark = rgb("a8a098"), rgb("686058")
    for i in range(24):
        for edge in ((i, 0), (i, 23), (0, i), (23, i), (i, 1), (i, 22), (1, i), (22, i)):
            wl.set(*edge, stone)
    for i in range(0, 24, 3):
        for p in ((i, 0), (i, 23), (0, i), (23, i)):
            wl.set(*p, dark)
    for p in ((0, 0), (23, 0), (0, 23), (23, 23)):
        wl.rect(p[0] - 1 if p[0] else 0, p[1] - 1 if p[1] else 0, 2, 2, dark)
    out["walls"] = wl
    return out


# ------------------------------------------------------------------ districts

def district_ground(tint: str, inset: float = 0.12) -> Canvas:
    """Paved plaza inside an inset hex, tinted with the district color."""
    cv = Canvas(TILE_W, TILE_H)
    base = mix(rgb("a8a090"), rgb(tint), 0.45)
    dark = shade(base, -0.15)
    for y in range(TILE_H):
        for x in range(TILE_W):
            if inside_inset(x, y, inset):
                cv.set(x, y, dark if (x // 2 + y // 2) % 2 == 0 and (x + y) % 2 == 0 else base)
    edge = Canvas(TILE_W, TILE_H)
    for y in range(TILE_H):
        for x in range(TILE_W):
            if cv.get(x, y)[3] == 0 and any(cv.get(x + dx, y + dy)[3] > 0 for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                edge.set(x, y, shade(rgb(tint), -0.55))
    cv.blit(edge, 0, 0)
    return cv


def recolor(rows: list[str], swaps: dict[str, str], marks: list[tuple[int, int, str]] = ()) -> list[str]:
    """A unit template with some palette letters swapped and a few pixels set."""
    out = ["".join(swaps.get(ch, ch) for ch in row) for row in rows]
    for x, y, ch in marks:
        r = list(out[y])
        r[x] = ch
        out[y] = "".join(r)
    return out


UNITS.update({
    "scout": recolor(UNITS["warriors"], {"b": "g", "n": "k"}, [(9, 0, "."), (10, 0, "."), (11, 0, "."), (8, 1, "."), (9, 1, "."), (10, 1, "."), (11, 1, ".")]),
    "crossbowmen": recolor(UNITS["archers"], {"g": "u", "b": "n"}),
    "trebuchet": recolor(UNITS["catapult"], {"n": "b", "b": "n"}),
    "caravel": recolor(UNITS["galleon"], {"w": "t"}),
    "conquistadors": recolor(UNITS["knights"], {"r": "y", "u": "o"}),
    # Unique units: the common unit in their civilization's style, with a gold mark.
    "praetorians": recolor(UNITS["legion"], {"r": "q"}, [(0, 0, "y")]),
    "hoplites": recolor(UNITS["phalanx"], {"r": "u", "o": "y"}, [(0, 0, "y")]),
    "war_chariot": recolor(UNITS["chariot"], {"r": "y"}, [(0, 0, "y")]),
    "chu_ko_nu": recolor(UNITS["archers"], {"g": "r", "b": "n"}, [(0, 12, "y")]),
    "keshig": recolor(UNITS["horsemen"], {"r": "o"}, [(0, 0, "y")]),
    "jaguar_warriors": recolor(UNITS["warriors"], {"b": "y", "n": "o"}, [(0, 0, "y")]),
    "longbowmen": recolor(UNITS["archers"], {"g": "k"}, [(0, 12, "y")]),
    "cossacks": recolor(UNITS["cavalry"], {"u": "r"}, [(0, 0, "y")]),
    "caravan": recolor(UNITS["settlers"], {"w": "y", "l": "o"}),
    "engineers": recolor(UNITS["workers"], {"b": "o", "n": "d"}),
    "infantry": recolor(UNITS["riflemen"], {"u": "k", "r": "k"}),
    "anti_aircraft": recolor(UNITS["artillery"], {"n": "k"}),
    "transport": recolor(UNITS["ironclad"], {"d": "m", "r": "l"}),
    "pipelayer": recolor(UNITS["ironclad"], {"d": "y", "r": "o"}),
    "destroyer": recolor(UNITS["ironclad"], {"d": "l"}),
    "battleship": recolor(UNITS["ironclad"], {"m": "d", "l": "m"}),
    "tank": [
        "..............",
        "..............",
        "..............",
        ".....kkkk.....",
        "....kkkkkdddd.",
        "....kkkkk.....",
        "..kkkkkkkkkk..",
        ".kkkkkkkkkkkk.",
        ".dmdmdmdmdmdd.",
        ".dddddddddddd.",
        "..dd.dd.dd.d..",
        "..............",
    ],
    "submarine": [
        "..............",
        "..............",
        "..............",
        "......dd......",
        "......dd......",
        ".....dddd.....",
        "..dddddddddd..",
        ".dmmmmmmmmmmd.",
        "..dddddddddd..",
        "cccccccccccccc",
        "cc.cc.cc.cc.cc",
    ],
    "fighter": [
        "......mm......",
        "......mm......",
        "......ll......",
        ".....lmml.....",
        "mmmmmmmmmmmmmm",
        "mlllllmmlllllm",
        "......mm......",
        "......mm......",
        "......mm......",
        "....mmmmmm....",
        "......rr......",
    ],
    "bomber": [
        "......dd......",
        ".....dmmd.....",
        ".....dmmd.....",
        "dddddddmmddddd",
        "dmmmmmmmmmmmmd",
        "dlmlmlmmlmlmld",
        "......mm......",
        "......mm......",
        "....dmmmmd....",
        "....dddddd....",
    ],
    "missile_cruiser": recolor(UNITS["ironclad"], {"d": "u"}),
    "carrier": [
        "..............",
        "..............",
        "..........dd..",
        "..........dd..",
        "mmmmmmmmmmmmmm",
        "mlwlwlwlwlwlwm",
        ".mmmmmmmmmmmm.",
        "..dddddddddd..",
        "cccccccccccccc",
        "cc.cc.cc.cc.cc",
    ],
    "helicopter": [
        "mmmmmmmmmmmm..",
        "......d.......",
        "....ddddd.....",
        "...dcccddddddd",
        "...dddddd....d",
        "....ddddd.....",
        "....d...d.....",
        "...ddddddd....",
    ],
    "cruise_missile": [
        "..............",
        "............r.",
        "...........ll.",
        "..........lll.",
        ".........lll..",
        "........lll...",
        "...mm..lll....",
        "...mmmlll.....",
        "....mlll......",
        "...olll.......",
        "..oo.mm.......",
        ".oo..mm.......",
    ],
    "nuclear_missile": [
        "......ll......",
        ".....lyyl.....",
        ".....lyyl.....",
        ".....llll.....",
        ".....lKKl.....",
        ".....lyyl.....",
        ".....llll.....",
        ".....llll.....",
        "....mllllm....",
        "...mm.oo.mm...",
        "......oo......",
        ".....o..o.....",
    ],
    "drone": [
        "..............",
        "..d........d..",
        ".ddd......ddd.",
        "..d.mmmmmm.d..",
        "....mlllllm...",
        "..d.mmmmmm.d..",
        ".ddd......ddd.",
        "..d........d..",
    ],
    # Great people: robed figures in their color with a golden halo mark.
    "great_scientist": recolor(UNITS["geologist"], {"k": "u", "t": "c"}, [(0, 0, "y"), (1, 0, "y")]),
    "great_engineer": recolor(UNITS["workers"], {"b": "o"}, [(0, 0, "y"), (1, 0, "y")]),
    "great_general": recolor(UNITS["knights"], {"r": "y"}, [(0, 0, "y"), (1, 0, "y")]),
    "great_prophet": recolor(UNITS["geologist"], {"k": "w", "t": "l"}, [(0, 0, "y"), (1, 0, "y")]),
    "great_artist": recolor(UNITS["geologist"], {"k": "p", "t": "q"}, [(0, 0, "y"), (1, 0, "y")]),
    "trade_ship": recolor(UNITS["galleon"], {"w": "y"}),
})


# Religious units: robed figures (missionary with a book, inquisitor in red with
# a staff, prophet in white with a golden halo).
UNITS.update({
    "missionary": [
        "..............",
        "......nnn.....",
        "......sss.....",
        "......sss.....",
        ".......s......",
        ".....nnnnn....",
        "....snnnnnwl..",
        "....snnnnnll..",
        ".....nnnnn....",
        ".....nnnnn....",
        "....nnnnnnn...",
        "....nnnnnnn...",
        ".....n...n....",
    ],
    "inquisitor": [
        "......rrr..y..",
        ".....rrrrr.y..",
        "......sss..n..",
        "......sss..n..",
        ".......s...n..",
        ".....rrrrr.n..",
        "....srrrrrsn..",
        "....s.rKr..n..",
        ".....rrrrr.n..",
        ".....rrrrr.n..",
        "....rrrrrrrn..",
        "....rrrrrrr...",
        ".....K...K....",
    ],
    "prophet": [
        ".....yyyyy....",
        "....y.....y...",
        "......sss.....",
        "......sss.....",
        ".......s......",
        ".....wwwww....",
        "...swwwwwws...",
        "...s.wwlww.s..",
        ".....wwlww....",
        ".....wwwww....",
        "....wwwwwww...",
        "....wwwwwww...",
        ".....t...t....",
    ],
})


def d_spaceport() -> Canvas:
    cv = district_ground("#c0d0ff")
    cv.rect(6, 24, 16, 2, rgb("707070"))
    cv.rect(12, 6, 4, 18, rgb("f0f0f0"))
    cv.rect(12, 6, 4, 1, rgb("e04040"))
    cv.rect(11, 18, 1, 6, rgb("c0c0c0"))
    cv.rect(16, 18, 1, 6, rgb("c0c0c0"))
    cv.rect(18, 10, 2, 14, rgb("8a8a8a"))
    return cv


UNITS.update({
    "samurai": recolor(UNITS["knights"], {"r": "q"}, [(0, 0, "y")]),
    "war_elephant": recolor(UNITS["horsemen"], {"b": "m", "n": "d"}, [(0, 0, "y")]),
    "mamluks": recolor(UNITS["knights"], {"r": "g"}, [(0, 0, "y")]),
    "garde_imperiale": recolor(UNITS["riflemen"], {"u": "u", "r": "w"}, [(0, 0, "y")]),
    "panzer": recolor(UNITS["tank"], {"k": "m"}, [(0, 0, "y")]),
    "tercio": recolor(UNITS["pikemen"], {"u": "y"}, [(0, 0, "y")]),
    "p51_mustang": recolor(UNITS["fighter"], {"m": "l"}, [(0, 0, "y")]),
    "impi": recolor(UNITS["pikemen"], {"u": "n"}, [(0, 0, "y")]),
    "minas_geraes": recolor(UNITS["battleship"], {"d": "g"}, [(0, 0, "y")]),
    "warakaq": recolor(UNITS["archers"], {"g": "o"}, [(0, 0, "y")]),
    "waka": recolor(UNITS["trireme"], {"w": "o", "r": "y"}, [(0, 0, "y")]),
    "combat_robot": [
        "....mmmmmm....",
        "....mrmmrm....",
        "....mmmmmm....",
        "..llmmmmmmll..",
        ".lllmmmmmmlll.",
        ".l.lmmmmmml.l.",
        ".l.lmmyymml.l.",
        ".m..mmmmmm..m.",
        "....mm..mm....",
        "....mm..mm....",
        "...mmm..mmm...",
    ],
    "mech_infantry": recolor(UNITS["infantry"], {"k": "g"}),
    "modern_armor": recolor(UNITS["tank"], {"k": "t", "d": "n"}),
    "jet_fighter": recolor(UNITS["fighter"], {"m": "l", "l": "w"}),
    "stealth_bomber": recolor(UNITS["bomber"], {"m": "d", "l": "m", "d": "K"}),
})


def d_hydro_station() -> Canvas:
    cv = district_ground("#4a9ae0")
    cv.rect(4, 12, 20, 8, rgb("9aa4ae"))
    cv.rect(4, 12, 20, 1, rgb("d0d8e0"))
    for x in range(6, 23, 4):
        cv.rect(x, 20, 2, 6, rgb("c8ecff"))
    cv.rect(9, 6, 10, 6, rgb("e8e8e0"))
    cv.frame(9, 6, 10, 6, BLACK)
    cv.rect(13, 8, 2, 2, rgb("f0d040"))
    return cv


UNITS.update({
    "rocket_artillery": recolor(UNITS["tank"], {"k": "g"}, [(2, 2, "l"), (3, 2, "l"), (4, 2, "l"), (5, 2, "l"), (2, 3, "l"), (3, 3, "l"), (4, 3, "l")]),
    "sam": recolor(UNITS["tank"], {"k": "k"}, [(9, 1, "l"), (10, 0, "r"), (11, 1, "l"), (12, 0, "r")]),
    "ballistic_missile": recolor(UNITS["nuclear_missile"], {"y": "r", "K": "m"}),
    "icbm": recolor(UNITS["nuclear_missile"], {"l": "w", "y": "y"}, [(6, 0, "r"), (7, 0, "r")]),
    "nuclear_submarine": recolor(UNITS["submarine"], {"d": "K", "m": "d"}, [(7, 3, "y")]),
    "strike_drone": recolor(UNITS["drone"], {"m": "d", "l": "r"}),
    "unmanned_tank": recolor(UNITS["tank"], {"k": "l", "d": "m"}, [(6, 3, "c"), (7, 3, "c")]),
    "ai_interceptor": recolor(UNITS["fighter"], {"m": "c", "l": "w"}),
    "robot_engineer": recolor(UNITS["combat_robot"], {"r": "y", "m": "o"}),
    "marines": recolor(UNITS["infantry"], {"k": "u"}),
    "paratroopers": recolor(UNITS["infantry"], {"k": "g"}, [(5, 0, "w"), (6, 0, "w"), (7, 0, "w"), (8, 0, "w")]),
})


def d_wonder() -> Canvas:
    cv = district_ground("#e8c040")
    cv.rect(8, 20, 12, 3, rgb("d8c8a0"))
    cv.rect(10, 12, 8, 8, rgb("f0e0b0"))
    cv.frame(10, 12, 8, 8, BLACK)
    cv.rect(12, 8, 4, 4, rgb("e8c040"))
    cv.set(14, 6, rgb("e8c040"))
    return cv


def d_city_center() -> Canvas:
    cv = district_ground("#d0d0d0")
    block(cv, 7, 12, 14, 9, rgb("ece4d0"))
    for x in range(8, 21, 2):
        cv.rect(x, 14, 1, 7, rgb("b8ac94"))
    cv.rect(10, 8, 8, 4, rgb("e8c040"))
    cv.rect(11, 6, 6, 2, rgb("e8c040"))
    cv.frame(9, 7, 10, 5, BLACK)
    cv.set(14, 5, BLACK)
    cv.set(14, 4, rgb("c42424"))
    cv.rect(13, 18, 2, 3, rgb("3c2410"))
    return cv


def d_residential() -> Canvas:
    cv = district_ground("#e0a070")
    house(cv, 6, 9, 6, 4, WALL, ROOF_RED)
    house(cv, 16, 9, 6, 4, WALL, ROOF_BROWN)
    house(cv, 4, 18, 6, 4, WALL, ROOF_BROWN)
    house(cv, 13, 17, 5, 4, WALL, ROOF_RED)
    house(cv, 19, 19, 4, 3, WALL, ROOF_RED, 2)
    house(cv, 10, 25, 7, 3, WALL, ROOF_RED, 2)
    return cv


def d_campus() -> Canvas:
    cv = district_ground("#60a0ff")
    block(cv, 6, 14, 16, 8, rgb("e8e8f0"))
    for x in range(7, 22, 2):
        cv.rect(x, 16, 1, 6, rgb("a8b0c8"))
    cv.rect(9, 10, 10, 4, rgb("3c70d8"))
    cv.rect(11, 8, 6, 2, rgb("3c70d8"))
    cv.rect(12, 8, 2, 1, rgb("a0c4ff"))
    cv.frame(8, 9, 12, 6, BLACK)
    cv.set(14, 7, BLACK)
    cv.set(14, 6, BLACK)
    cv.rect(13, 19, 2, 3, rgb("2c2c50"))
    block(cv, 10, 25, 8, 2, rgb("7898e0"))
    return cv


def d_industrial() -> Canvas:
    cv = district_ground("#ff9040")
    block(cv, 4, 16, 20, 7, rgb("9c6c48"))
    for k in range(4):
        x = 5 + k * 5
        cv.line(x, 15, x + 3, 12, BLACK)
        cv.line(x + 3, 12, x + 3, 15, BLACK)
        for yy in range(13, 16):
            for xx in range(x + 1, x + 3):
                if yy >= 15 - (xx - x):
                    cv.set(xx, yy, rgb("707070"))
    windows(cv, 6, 18, 17, 3, rgb("f0c040"), 3)
    for sx in (8, 19):
        block(cv, sx, 5, 2, 8, rgb("883820"))
        cv.set(sx, 5, rgb("c0c0c0"))
    for p in ((7, 3), (8, 2), (10, 3), (18, 2), (19, 1), (20, 3), (21, 2)):
        cv.set(*p, rgb("b0b0b0"))
    block(cv, 9, 25, 9, 2, rgb("606060"))
    return cv


def d_commercial() -> Canvas:
    cv = district_ground("#ffd040")
    for i, (x, y) in enumerate(((5, 11), (16, 11), (4, 20), (15, 20))):
        awning = rgb("d83030") if i % 2 == 0 else rgb("3070d8")
        block(cv, x, y + 2, 7, 4, rgb("c89c58"))
        for k in range(9):
            cv.set(x - 1 + k, y, awning if k % 2 == 0 else rgb("ffffff"))
            cv.set(x - 1 + k, y + 1, awning if k % 2 == 0 else rgb("ffffff"))
        cv.rect(x - 1, y - 1, 9, 1, BLACK)
        cv.set(x + 1, y + 4, rgb("f4d444"))
        cv.set(x + 4, y + 4, rgb("50b050"))
    cv.disc(14, 28, 2, BLACK)
    cv.disc(14, 28, 1.4, rgb("f4d444"))
    return cv


def d_holy_site() -> Canvas:
    cv = district_ground("#e0e0ff")
    stone, shadow = rgb("f0ecdc"), rgb("c0b8a0")
    tiers = [(6, 22, 16, 4), (8, 18, 12, 4), (10, 14, 8, 4), (12, 10, 4, 4)]
    for x, y, w, h in tiers:
        cv.rect(x - 1, y - 1, w + 2, h + 2, BLACK)
    for x, y, w, h in tiers:
        cv.rect(x, y, w, h, stone)
        cv.rect(x + w - 2, y, 2, h, shadow)
    cv.rect(13, 5, 2, 5, rgb("f4d444"))
    cv.frame(12, 4, 4, 7, BLACK)
    cv.rect(13, 23, 2, 3, rgb("5040a0"))
    cv.set(14, 3, rgb("f4d444"))
    return cv


def d_theater() -> Canvas:
    cv = district_ground("#c060ff")
    cx, cy = 14, 22
    for r, col in ((11, rgb("8c5cb4")), (9, rgb("d4c8dc")), (7, rgb("8c5cb4")), (5, rgb("d4c8dc"))):
        for y in range(cy - r, cy + 1):
            for x in range(cx - r, cx + r + 1):
                if (x - cx) ** 2 + (y - cy) ** 2 <= r * r:
                    cv.set(x, y, col)
    for x in range(cx - 12, cx + 13):
        for y in range(cy - 12, cy + 1):
            if cv.get(x, y) in ((140, 92, 180, 255), (212, 200, 220, 255)) and (x - cx) ** 2 + (y - cy) ** 2 > 121 - 22:
                cv.set(x, y, BLACK)
    cv.rect(cx - 4, cy - 3, 9, 3, rgb("e8c040"))
    block(cv, cx - 7, cy + 1, 15, 3, rgb("a07850"))
    cv.set(cx - 2, cy - 2, rgb("c42424"))
    cv.set(cx + 2, cy - 2, rgb("2c4cc4"))
    return cv


def tent(cv: Canvas, x: int, y: int, c: Color) -> None:
    for k in range(5):
        cv.rect(x - k, y + k, 2 * k + 1, 1, c if k < 4 else shade(c, -0.3))
        cv.set(x - k - 1, y + k, BLACK)
        cv.set(x + k + 1, y + k, BLACK)
    cv.set(x, y - 1, BLACK)
    cv.rect(x - 5, y + 5, 11, 1, BLACK)
    cv.set(x, y + 3, rgb("3c2410"))
    cv.set(x, y + 4, rgb("3c2410"))


def d_encampment() -> Canvas:
    cv = district_ground("#c04040")
    tent(cv, 9, 9, rgb("d8c8a0"))
    tent(cv, 19, 11, rgb("d8c8a0"))
    tent(cv, 13, 17, rgb("b8a880"))
    for x in range(5, 24, 2):
        cv.rect(x, 24, 1, 4, rgb("8c5828"))
        cv.set(x, 23, BLACK)
    cv.rect(4, 26, 21, 1, rgb("5c3818"))
    cv.rect(22, 3, 1, 9, BLACK)
    cv.rect(23, 3, 4, 3, rgb("d02020"))
    return cv


def d_harbor() -> Canvas:
    cv = district_ground("#40c0c0")
    water, wave = rgb("2850b0"), rgb("6c9cf0")
    for y in range(TILE_H):
        for x in range(TILE_W):
            if cv.get(x, y)[3] > 0 and y >= 15 and inside_inset(x, y, 0.12):
                cv.set(x, y, wave if (x + y * 3) % 7 == 0 else water)
    block(cv, 6, 13, 16, 3, rgb("a07040"))
    for x in range(8, 22, 4):
        cv.rect(x, 16, 1, 3, rgb("5c3818"))
    block(cv, 9, 16, 2, 9, rgb("a07040"))
    # Crane.
    cv.rect(18, 4, 1, 9, BLACK)
    cv.rect(12, 4, 7, 1, BLACK)
    cv.rect(13, 5, 1, 3, rgb("404040"))
    block(cv, 12, 8, 3, 2, rgb("c06030"))
    # Moored boat.
    block(cv, 13, 22, 8, 2, rgb("f0f0f0"))
    cv.rect(17, 18, 1, 4, BLACK)
    cv.rect(15, 19, 2, 2, rgb("f4d444"))
    block(cv, 4, 9, 4, 3, rgb("c8b088"))
    return cv


DISTRICTS = {
    "city_center": d_city_center, "residential": d_residential, "campus": d_campus,
    "industrial": d_industrial, "commercial": d_commercial, "holy_site": d_holy_site,
    "theater": d_theater, "encampment": d_encampment, "harbor": d_harbor, "wonder": d_wonder, "spaceport": d_spaceport, "hydro_station": d_hydro_station,
}


# Own silhouettes for units that used to be recolors of another unit and could
# not be told apart from it (the ships, the war elephant, the APC, the flak gun,
# the caravel and the great people).
UNITS.update({
    "destroyer": [
        "..............",
        "..............",
        "........l.....",
        "........l.....",
        ".......dll....",
        "......lllll...",
        ".ddm.llllllll.",
        "mmmmmmmmmmmmmm",
        ".mmmmmmmmmmmm.",
        "..cccccccccc..",
    ],
    "battleship": [
        "......d.......",
        ".....ddd......",
        ".....dmd......",
        "....ddmdd.....",
        "lllmm.m..mmlll",
        "...mmmmmmmmm..",
        "mmmmmmmmmmmmmm",
        "dmmmmmmmmmmmmd",
        ".dddddddddddd.",
        "cccccccccccccc",
    ],
    "samurai": [
        "....y...y.....",
        "....yqqqy.....",
        "....qqqqq.....",
        ".....sss......",
        ".....sss....l.",
        "......s....l..",
        "....qqqqq.l...",
        "...sqqyqqs....",
        "....qqqqq.....",
        "....qqqqq.....",
        "....qq.qq.....",
        "....qq.qq.....",
        "...nn..nn.....",
    ],
    "missile_cruiser": [
        "..............",
        "........c.....",
        ".......lll....",
        "........m.....",
        ".......mmm....",
        "..r.r.mmmmm...",
        "..l.l.mmmmmm..",
        ".mlmlmmmmmmmm.",
        "uuuuuuuuuuuuuu",
        ".uuuuuuuuuuuu.",
        "..cccccccccc..",
    ],
    "transport": [
        "..............",
        "..........dd..",
        "..........ll..",
        "..........ll..",
        ".oruog...llll.",
        ".ugorr...llll.",
        "mmmmmmmmmmmmmm",
        ".rrrrrrrrrrrr.",
        "..cccccccccc..",
    ],
    "pipelayer": [
        "..........m...",
        "..nnnn....mm..",
        ".nbbbbn...m.m.",
        ".nbnnbn...m..m",
        ".nbbbbn...m..d",
        "..nnnn..llm..d",
        "yyyyyyyyyyyy.d",
        ".oyyyyyyyyyy.d",
        "..cccccccccc.d",
    ],
    "caravel": [
        "......b.......",
        ".....wb.......",
        "....wwb...b...",
        "...wrwb..wb...",
        "..rrrwb.wwb...",
        ".wwrwwbwwwb...",
        "......b...b...",
        "bbbbbbbbbbbbb.",
        ".bnbnbnbnbbb..",
        "..bbbbbbbbb...",
    ],
    "war_elephant": [
        "...rr.........",
        "...ss.........",
        ".yryyry.......",
        ".yyyyyy..mm...",
        ".mmmmmmmmmmm..",
        "mmmmmmmmlmmKm.",
        "mmmmmmmmlmmmmm",
        "mmmmmmmmmmwlmm",
        ".mmmmmmmm.w.mm",
        ".mm.mm.mm...m.",
        ".mm.mm.mm...m.",
        ".dd.dd.dd...d.",
    ],
    "mech_infantry": [
        "..............",
        "..............",
        "......kkkd....",
        "......kkkdddd.",
        "..kkkkkkkkkk..",
        ".kkkkkkkkkkkkk",
        ".kckkkkckkkkkk",
        ".kkkkkkkkkkkkk",
        ".ddd.ddd.ddd..",
        ".dmd.dmd.dmd..",
        "..d...d...d...",
    ],
    "anti_aircraft": [
        "...........d.d",
        "..........d.d.",
        ".........d.d..",
        "........d.d...",
        ".......d.d....",
        "......kkkk....",
        ".....kkkkkk...",
        "...kkkkkkkkk..",
        ".kkkkkkkkkkkk.",
        ".dddddddddddd.",
        "..nmn....nmn..",
        "...n......n...",
    ],
    "great_scientist": [
        "..............",
        "......lll.....",
        ".....lsssl....",
        "......sss.....",
        ".......s......",
        ".....wwwww....",
        "....swwwwws...",
        "....swwuwww.l.",
        ".....wwuww.lgl",
        ".....wwuww.ggg",
        "....wwwwwww...",
        "....wwwwwww...",
        ".....n...n....",
    ],
    "great_artist": [
        "..............",
        ".....qqqq.....",
        "....qqqqqq....",
        "......sss.....",
        "......sss.....",
        ".......s......",
        ".....ppppp....",
        ".ttt.pppppps.n",
        "trut.ppppp..n.",
        "tyttsppppp....",
        ".tt..ppppp....",
        "....ppppppp...",
        ".....n...n....",
    ],
    "great_prophet": [
        "............y.",
        "......lll...n.",
        ".....lsssl..n.",
        "......sss...n.",
        "......www...n.",
        ".......w....n.",
        ".....ttttt..n.",
        "....sttyttt.n.",
        ".....ttyttt.n.",
        ".....ttyttt.n.",
        "....ttttttt.n.",
        "....ttttttt.n.",
        ".....n...n..n.",
    ],
})
for _gid in ("great_scientist", "great_artist", "great_prophet"):
    UNITS[_gid] = recolor(UNITS[_gid], {}, [(0, 0, "y"), (1, 0, "y")])
UNITS["minas_geraes"] = recolor(UNITS["battleship"], {"d": "g"}, [(0, 0, "y")])
UNITS["samurai"] = recolor(UNITS["samurai"], {}, [(0, 0, "y")])


# ------------------------------------------------------------------ wonders of the world
# Drawn on the wonder's own tile, by its sprite_kind (buildings/<id>/sprite.png).

STONE, STONE_D, SAND_C, GOLD_C, ROOF_G = rgb("d8ccb0"), rgb("8c8068"), rgb("e8c878"), rgb("e8c040"), rgb("3c8c5c")


def w_base(cv: Canvas) -> None:
    for y in range(24, 28):
        for x in range(4, 24):
            if inside_inset(x, y, 0.1):
                cv.set(x, y, rgb("c8b890") if y > 24 else rgb("e0d4b0"))


# Wonders that share a sprite_kind with others get their own drawing here, so
# no two wonders look alike (the kind stays as a fallback for new wonders).


def ellipse(cv: Canvas, cx: float, cy: float, rx: float, ry: float, c: Color, inner: tuple[float, float] | None = None) -> None:
    """A filled ellipse, or a ring when inner (rx, ry) is given."""
    for y in range(int(cy - ry - 1), int(cy + ry + 2)):
        for x in range(int(cx - rx - 1), int(cx + rx + 2)):
            dx, dy = x + 0.5 - cx, y + 0.5 - cy
            if (dx / rx) ** 2 + (dy / ry) ** 2 > 1:
                continue
            if inner and (dx / inner[0]) ** 2 + (dy / inner[1]) ** 2 < 1:
                continue
            cv.set(x, y, c)


def minaret(cv: Canvas, x: int, top: int, bottom: int, body: Color, cap: Color) -> None:
    cv.rect(x, top + 2, 2, bottom - top - 2, body)
    cv.rect(x, top + 1, 2, 1, cap)
    cv.set(x, top, cap)
    cv.rect(x - 1, top + 5, 4, 1, shade(body, -0.25))


def a_eiffel(cv: Canvas) -> None:
    iron, light, dark = rgb("8c6440"), rgb("b48450"), rgb("5c3c20")
    for y in range(3, 24):
        t = (y - 3) / 20
        half = int(1 + 9.5 * t ** 2.1)
        for x in range(14 - half, 14 + half):
            edge = min(x - (14 - half), (14 + half - 1) - x)
            if y >= 19 and edge > 1 + (y - 19) // 2:
                continue                       # the arch between the legs
            if edge <= 0:
                cv.set(x, y, dark if x >= 14 else light)
            elif (x + y) % 2 == 0 or edge == 1:
                cv.set(x, y, iron)
    for y, half in ((9, 3), (16, 6)):           # the two viewing platforms
        cv.rect(14 - half, y, half * 2, 1, dark)
    cv.rect(13, 0, 2, 3, iron)
    cv.set(13, 0, rgb("f0e0a0"))


def a_big_ben(cv: Canvas) -> None:
    stone, sd, slate = rgb("d4b46c"), rgb("a0844c"), rgb("3c4c50")
    # Palace of Westminster wing on the right
    cv.rect(16, 17, 9, 7, stone)
    for x in range(17, 25, 2):
        cv.rect(x, 19, 1, 3, sd)
    for x in (16, 20, 24):
        cv.rect(x, 15, 1, 2, stone)
    cv.rect(16, 16, 9, 1, slate)
    # the clock tower
    cv.rect(9, 11, 6, 13, stone)
    for y in range(12, 23, 3):
        cv.rect(10, y, 1, 2, sd)
        cv.rect(13, y, 1, 2, sd)
    cv.rect(14, 11, 1, 13, sd)
    cv.rect(8, 5, 8, 6, stone)                  # clock stage
    cv.rect(15, 5, 1, 6, sd)
    cv.rect(10, 6, 4, 4, rgb("fffbe8"))
    for x, y in ((10, 6), (13, 6), (10, 9), (13, 9)):
        cv.set(x, y, rgb("e8dcb8"))
    cv.set(11, 7, rgb("3c3c3c"))                # hands
    cv.set(12, 8, rgb("3c3c3c"))
    cv.set(12, 7, rgb("8c7c5c"))
    cv.rect(9, 4, 6, 1, slate)                  # belfry and spire
    for k in range(5):
        half = 3 - (k + 1) // 2
        cv.rect(12 - half, 3 - k, half * 2, 1, slate if k % 2 == 0 else rgb("5c7070"))
    cv.set(8, 4, slate)
    cv.set(15, 4, slate)
    cv.set(11, 0, GOLD_C)


def a_empire_state(cv: Canvas) -> None:
    lit, sh, win = rgb("d0ccc0"), rgb("8c8a84"), rgb("6c7488")
    for x, y, w_ in ((7, 18, 14), (9, 12, 10), (10, 7, 8), (12, 4, 4)):
        cv.rect(x, y, w_, 24 - y, lit)
        cv.rect(x + w_ - 2, y, 2, 24 - y, sh)
        for xx in range(x + 1, x + w_ - 2, 2):
            for yy in range(y + 1, 24, 2):
                cv.set(xx, yy, win)
    cv.rect(13, 1, 2, 3, sh)
    cv.rect(13, 0, 1, 1, lit)


def a_burj(cv: Canvas) -> None:
    glass, gd, band = rgb("d8e4f0"), rgb("8ca0bc"), rgb("b0c4dc")
    steps = [(8, 20, 12), (9, 16, 10), (10, 12, 8), (11, 8, 6), (12, 5, 4)]
    for x, y, w_ in steps:
        cv.rect(x, y, w_, 24 - y, glass)
        cv.rect(x + w_ // 2 + 1, y, w_ - w_ // 2 - 1, 24 - y, gd)
    for y in range(6, 24, 2):
        for x in range(8, 20):
            if cv.get(x, y) == glass:
                cv.set(x, y, band)
    cv.rect(13, 0, 2, 5, glass)
    cv.rect(14, 0, 1, 5, gd)


def a_apollo(cv: Canvas) -> None:
    white, grey, red = rgb("f4f4f0"), rgb("b8b8b4"), rgb("c43c2c")
    # launch umbilical tower
    for y in range(4, 24):
        cv.set(19, y, red)
        cv.set(22, y, red)
        if y % 3 == 0:
            cv.rect(19, y, 4, 1, red)
        if y % 3 == 1:
            cv.set(20, y, red)
            cv.set(21, y + 1, red)
    for y in (8, 14, 19):
        cv.rect(16, y, 3, 1, red)
    # Saturn V
    cv.rect(12, 6, 4, 17, white)
    cv.rect(15, 6, 1, 17, grey)
    for y in (9, 15, 20):
        cv.rect(12, y, 4, 1, BLACK)
    cv.rect(12, 16, 2, 2, BLACK)
    cv.rect(13, 4, 2, 2, white)
    cv.set(13, 3, white)
    cv.rect(13, 1, 1, 2, grey)
    cv.rect(10, 21, 2, 3, white)
    cv.rect(16, 21, 2, 3, grey)
    cv.rect(12, 23, 4, 1, rgb("f0a020"))


def a_arcology(cv: Canvas) -> None:
    glass, gd, green = rgb("88c8e8"), rgb("4c88b0"), rgb("4ca040")
    for k in range(8):
        y = 22 - k * 2
        half = 11 - k * 1.2
        x0, x1 = int(14 - half), int(14 + half)
        cv.rect(x0, y, x1 - x0, 2, glass)
        cv.rect(14, y, x1 - 14, 2, gd)
        for x in range(x0, x1):
            if (x + k) % 3 == 0:
                cv.set(x, y, green)
        for x in range(x0 + 1, x1 - 1, 2):
            cv.set(x, y + 1, rgb("f8f0a0") if (x * 7 + k) % 5 == 0 else cv.get(x, y + 1))
    cv.rect(13, 3, 2, 4, rgb("d8e8f0"))
    cv.set(13, 2, rgb("e04040"))


def a_iss(cv: Canvas) -> None:
    pan, pl, truss, mod = rgb("2c4cc4"), rgb("5c88e8"), rgb("a8a8a8"), rgb("f0f0ea")
    cv.rect(3, 11, 22, 1, truss)
    for x0 in (3, 7, 17, 21):
        for y in range(4, 19):
            if y in (10, 11, 12):
                continue
            cv.rect(x0, y, 3, 1, pl if (y % 2) else pan)
        cv.rect(x0 + 1, 4, 1, 15, truss)
    cv.rect(11, 8, 6, 7, mod)
    cv.rect(10, 10, 8, 3, mod)
    cv.rect(16, 8, 1, 7, rgb("c8c8c0"))
    cv.rect(13, 6, 2, 2, mod)
    cv.rect(13, 15, 2, 2, mod)
    # mission-control dish on the ground
    ellipse(cv, 14, 20, 4, 2, rgb("e8e8e0"))
    cv.rect(13, 21, 2, 3, rgb("8c8c8c"))
    cv.set(14, 19, rgb("6c6c6c"))


def a_kola(cv: Canvas) -> None:
    steel, sd, shed, roof = rgb("9ca4ac"), rgb("5c646c"), rgb("5c7c9c"), rgb("3c4c6c")
    for y in range(1, 18):
        half = 1 + (y - 1) * 4 // 17
        cv.set(13 - half, y, steel)
        cv.set(14 + half, y, sd)
        if y % 4 == 1:
            cv.rect(13 - half, y, half * 2 + 2, 1, steel)
        elif y % 4 in (2, 3, 0):
            k = (y % 4)
            cv.set(13 - half + k, y, sd)
            cv.set(14 + half - k, y, sd)
    cv.rect(12, 0, 4, 1, sd)
    # the drill hall wrapped around the tower foot
    cv.rect(5, 16, 18, 8, shed)
    cv.rect(5, 15, 18, 1, roof)
    for x in range(7, 22, 3):
        cv.rect(x, 18, 2, 2, rgb("c8dce8"))
    cv.rect(12, 21, 4, 3, roof)
    cv.rect(22, 12, 2, 4, rgb("c43c2c"))       # red banner
    cv.set(22, 11, sd)


def a_space_elevator(cv: Canvas) -> None:
    cable, pod, base, bd = rgb("d8f0ff"), rgb("e8c040"), rgb("6c7480"), rgb("3c4450")
    cv.rect(13, 0, 2, 17, cable)
    cv.rect(14, 0, 1, 17, rgb("88b8d8"))
    cv.rect(11, 6, 6, 3, pod)
    cv.rect(11, 8, 6, 1, rgb("b08c20"))
    cv.rect(12, 5, 4, 1, pod)
    ellipse(cv, 14, 20, 10, 4, base)
    ellipse(cv, 14, 21, 10, 3, bd)
    cv.rect(10, 16, 8, 3, base)
    for x in (6, 10, 18, 22):
        cv.set(x, 21, rgb("70e0ff"))


def a_hagia_sophia(cv: Canvas) -> None:
    wall, wd, dome, dd = rgb("e0a888"), rgb("b07858"), rgb("98a4ac"), rgb("68747c")
    cv.rect(6, 15, 16, 9, wall)
    cv.rect(18, 15, 4, 9, wd)
    for x in range(8, 21, 3):
        cv.rect(x, 18, 1, 3, wd)
    ellipse(cv, 9, 15, 3, 2, dome)            # semidomes
    ellipse(cv, 19, 15, 3, 2, dome)
    for dy in range(6):
        half = int((36 - (5 - dy) ** 2) ** 0.5) + 1
        cv.rect(14 - half, 9 + dy, half * 2, 1, dome)
        cv.rect(14 + half - 2, 9 + dy, 2, 1, dd)
    cv.rect(8, 14, 12, 1, wd)
    cv.set(13, 8, GOLD_C)
    for x, top in ((2, 6), (25, 6)):
        minaret(cv, x, top, 24, rgb("f0e8dc"), rgb("68747c"))


def a_taj_mahal(cv: Canvas) -> None:
    marble, md = rgb("fcfcf8"), rgb("d4d4d8")
    cv.rect(6, 16, 16, 8, marble)
    cv.rect(18, 16, 4, 8, md)
    cv.rect(11, 17, 6, 7, rgb("e0dcd0"))       # the great iwan
    cv.rect(12, 19, 4, 5, rgb("8c8c98"))
    cv.set(12, 19, rgb("e0dcd0"))
    cv.set(15, 19, rgb("e0dcd0"))
    # bulbous onion dome: wider than its drum, pointed tip
    for dy, half in enumerate((1, 2, 3, 4, 5, 5, 5, 4)):
        cv.rect(14 - half, 7 + dy, half * 2, 1, marble)
        cv.rect(14 + half - 2, 7 + dy, 2, 1, md)
    cv.rect(11, 15, 6, 1, md)
    cv.rect(13, 4, 2, 3, marble)
    cv.rect(13, 3, 2, 1, GOLD_C)
    for x in (8, 19):                          # chhatris
        cv.rect(x, 13, 2, 3, marble)
        cv.rect(x - 1, 12, 4, 1, md)
        cv.set(x, 11, marble)
    for x in (2, 25):
        minaret(cv, x, 7, 24, marble, md)
    cv.rect(4, 24, 20, 1, rgb("5ca8e8"))       # reflecting pool


def a_sistine(cv: Canvas) -> None:
    brick, bd = rgb("c07048"), rgb("8c4830")
    cv.rect(5, 9, 18, 15, brick)
    cv.rect(19, 9, 4, 15, bd)
    for x in range(5, 23, 2):                  # battlements
        cv.set(x, 8, brick if x < 19 else bd)
    cv.rect(5, 9, 18, 1, bd)
    for x in range(7, 22, 3):
        cv.rect(x, 11, 1, 2, rgb("3c2c24"))
    # the frescoed vault, seen through the open side
    cv.rect(7, 15, 14, 7, rgb("7ca8d8"))
    cv.rect(7, 15, 14, 1, rgb("d8c088"))
    cv.rect(7, 21, 14, 1, rgb("d8c088"))
    cv.rect(8, 17, 4, 2, rgb("f0b484"))        # two reaching hands
    cv.rect(16, 17, 4, 2, rgb("f0b484"))
    cv.set(12, 18, rgb("f0b484"))
    cv.set(15, 17, rgb("f0b484"))
    cv.set(9, 19, rgb("d87020"))
    cv.set(18, 19, rgb("c42424"))


def a_fusion(cv: Canvas) -> None:
    metal, md, plasma = rgb("a0a8b8"), rgb("5c6478"), rgb("e070f0")
    cv.rect(4, 17, 20, 7, rgb("7c8494"))
    for x in range(6, 23, 4):
        cv.rect(x, 19, 2, 2, rgb("c8d0dc"))
    ellipse(cv, 14, 12, 11, 6, metal, inner=(5, 2.2))
    ellipse(cv, 14, 13, 11, 5, md, inner=(10, 4.6))
    ellipse(cv, 14, 12, 8, 4, plasma, inner=(6.5, 3))
    ellipse(cv, 14, 12, 5, 2.2, rgb("40206c"))
    cv.rect(13, 11, 2, 1, rgb("ffc8ff"))


def a_lhc(cv: Canvas) -> None:
    ring, field = rgb("3c70d8"), rgb("6cb858")
    ellipse(cv, 14, 18, 12, 6, field)
    ellipse(cv, 14, 18, 12, 6, ring, inner=(10.5, 4.6))
    ellipse(cv, 16, 18, 4, 2, ring, inner=(3, 1.2))
    # the detector, a giant octagonal drum with radial magnets
    cv.disc(9, 12, 6.2, rgb("7c8494"))
    cv.disc(9, 12, 4.5, rgb("e8c040"))
    cv.disc(9, 12, 2.5, rgb("c43c2c"))
    for dx, dy in ((0, -5), (0, 5), (-5, 0), (5, 0), (-3, -3), (3, 3), (-3, 3), (3, -3)):
        cv.set(9 + dx, 12 + dy, rgb("3c4450"))
    cv.rect(8, 11, 2, 2, rgb("3c4450"))


def a_hoover(cv: Canvas) -> None:
    rock, rd, conc, cd, water = rgb("b87848"), rgb("84502c"), rgb("e4dccc"), rgb("b0a898"), rgb("3c80d0")
    for x in range(3, 25):
        # concave dam face: lower in the middle
        top = 9 + int(abs(x - 13.5) < 7) * (2 - int(abs(x - 13.5) / 4))
        cv.rect(x, top, 1, 24 - top, conc if x < 17 else cd)
    for y in range(13, 24, 3):
        cv.rect(8, y, 12, 1, cd)
    cv.rect(3, 7, 22, 2, water)               # Lake Mead behind the crest
    for x in (9, 18):                          # intake towers
        cv.rect(x, 5, 2, 5, conc)
        cv.set(x, 4, cd)
    for x in range(3, 25):
        cv.set(x, 23, water if 11 <= x <= 16 else cv.get(x, 23))
    for x0, side in ((0, 1), (27, -1)):        # canyon walls
        for k in range(7):
            x = x0 + side * k
            cv.rect(x, 4 + k, 1, 20 - k, rock if k % 2 else rd)


def a_panama(cv: Canvas) -> None:
    water, conc, gate, jungle = rgb("3c80d0"), rgb("c8c4b8"), rgb("5c3818"), rgb("3c8c3c")
    cv.rect(2, 9, 24, 15, jungle)
    for x in range(3, 25, 3):
        cv.set(x, 9, rgb("58b048"))
    for k, y in enumerate((11, 15, 19)):     # three lock chambers, stepping down
        x0 = 4 + k * 2
        cv.rect(x0, y, 20 - k * 2, 4, conc)
        cv.rect(x0 + 1, y + 1, 18 - k * 2, 2, water)
        cv.rect(x0 + 1, y + 1, 1, 2, gate)
    cv.rect(10, 15, 9, 1, rgb("c43c2c"))       # a ship in the middle lock
    cv.rect(12, 14, 6, 2, rgb("c43c2c"))
    cv.rect(15, 12, 2, 2, rgb("f0f0ea"))
    cv.set(15, 11, rgb("3c3c3c"))


def a_trans_siberian(cv: Canvas) -> None:
    for x in (4, 8, 21, 24):                  # birches
        cv.rect(x, 8, 1, 12, rgb("f4f4ec"))
        cv.set(x, 11, BLACK)
        cv.set(x, 15, BLACK)
        cv.disc(x + 0.5, 8, 2.4, rgb("58a048"))
    for x in range(2, 26):                    # track
        cv.set(x, 23, rgb("6c5c4c") if x % 2 else rgb("8c7c6c"))
        cv.set(x, 22, rgb("a8a8b0"))
    loco, red = rgb("2c3034"), rgb("c43c2c")
    cv.rect(17, 15, 8, 6, loco)                # locomotive
    cv.rect(22, 12, 3, 4, loco)
    cv.rect(23, 13, 1, 2, rgb("f8e070"))
    cv.rect(17, 19, 8, 1, red)
    cv.rect(18, 12, 2, 3, loco)
    cv.rect(17, 9, 3, 2, rgb("e0e0e0"))
    cv.rect(16, 7, 2, 2, rgb("c8c8c8"))
    cv.rect(3, 15, 13, 6, rgb("3c7c4c"))       # green carriages
    cv.rect(9, 15, 1, 6, rgb("2c5c38"))
    for x in (4, 6, 11, 13):
        cv.rect(x, 16, 1, 2, rgb("f8e8a0"))
    for x in (5, 12, 19, 23):
        cv.rect(x, 21, 2, 1, BLACK)


def a_oracle(cv: Canvas) -> None:
    rock, rd, stone = rgb("a09078"), rgb("74685a"), rgb("f0ece0")
    for k in range(8):                        # Mount Parnassus behind
        cv.rect(2 + k, 23 - k * 2, 24 - k * 2, 2, rock if k % 2 else rd)
    cv.rect(6, 21, 16, 3, rgb("d8ccb0"))       # stepped base
    cv.rect(7, 20, 14, 1, rgb("e8dcc0"))
    for x in (8, 11, 14, 17, 20):              # round tholos colonnade
        cv.rect(x, 13, 1 if x in (8, 20) else 2, 7, stone)
    cv.rect(7, 12, 14, 1, stone)
    cv.rect(8, 11, 12, 1, rgb("c8bca0"))
    cv.rect(13, 17, 2, 3, rgb("b08040"))       # the tripod and its fumes
    for x, y in ((13, 9), (14, 8), (13, 7), (12, 6), (13, 5), (14, 4)):
        cv.set(x, y, rgb("b088c8"))
        cv.set(x + 1, y, rgb("d0b8e0"))


def a_internet_hub(cv: Canvas) -> None:
    body, bd, rack = rgb("4c5464"), rgb("2c3240"), rgb("1c2028")
    cv.rect(4, 14, 20, 10, body)
    cv.rect(20, 14, 4, 10, bd)
    for y in range(16, 23, 2):
        cv.rect(6, y, 13, 1, rack)
        for x in range(6, 19, 3):
            cv.set(x, y, rgb("50f080") if (x + y) % 2 else rgb("40c8ff"))
    cv.rect(16, 4, 1, 10, rgb("8c8c8c"))       # mast with beacon
    cv.set(16, 3, rgb("ff4040"))
    ellipse(cv, 9, 10, 4, 2.5, rgb("e8e8e0"))   # satellite dish
    cv.rect(9, 12, 1, 2, rgb("8c8c8c"))
    cv.set(9, 10, rgb("8c8c8c"))
    for x in range(4, 24, 4):                  # fibre lines leaving the hall
        cv.set(x, 24, rgb("40c8ff"))


def a_liberty(cv: Canvas) -> None:
    cu, cd, ped = rgb("70c0a0"), rgb("3c8870"), rgb("c8bca0")
    cv.rect(9, 16, 10, 8, ped)                 # pedestal on its star fort
    cv.rect(16, 16, 3, 8, rgb("9c9078"))
    cv.rect(7, 22, 14, 2, rgb("a89c80"))
    cv.rect(11, 18, 6, 1, rgb("9c9078"))
    cv.rect(12, 8, 4, 8, cu)                   # robed figure
    cv.rect(15, 8, 1, 8, cd)
    cv.rect(11, 12, 1, 4, cu)
    cv.rect(10, 11, 2, 2, cd)                  # the tablet
    cv.rect(13, 6, 2, 2, cu)
    for x, y in ((12, 5), (13, 4), (14, 4), (15, 5)):   # crown rays
        cv.set(x, y, cu)
    cv.rect(16, 3, 1, 6, cu)                   # raised arm and torch
    cv.rect(15, 2, 3, 1, cd)
    cv.rect(16, 0, 1, 2, rgb("f0a020"))
    cv.set(15, 1, rgb("f8d040"))


def a_colossus(cv: Canvas) -> None:
    bronze, bd, sea = rgb("c88848"), rgb("8c5428"), rgb("3c80d0")
    cv.rect(4, 21, 20, 3, sea)                # the harbour mouth
    for x in (4, 18):                          # two quay pedestals
        cv.rect(x, 18, 6, 6, STONE)
        cv.rect(x + 4, 18, 2, 6, STONE_D)
    for k in range(7):                         # legs astride the entrance
        cv.rect(7 + k // 2, 17 - k, 2, 1, bronze)
        cv.rect(19 - k // 2, 17 - k, 2, 1, bd)
    cv.rect(11, 6, 6, 6, bronze)               # torso
    cv.rect(15, 6, 2, 6, bd)
    cv.rect(10, 10, 8, 2, bronze)
    cv.rect(12, 3, 4, 3, bronze)               # head with sun rays
    for x, y in ((11, 2), (13, 1), (15, 1), (17, 2)):
        cv.set(x, y, GOLD_C)
    cv.rect(17, 2, 1, 6, bronze)               # arm raising the beacon
    cv.rect(17, 0, 2, 2, rgb("f0a020"))
    cv.rect(9, 7, 2, 4, bd)


def a_great_wall(cv: Canvas) -> None:
    hill, hd, wall, wd = rgb("6cb058"), rgb("4c8c40"), rgb("b4a088"), rgb("7c6c58")
    for x in range(1, 27):                    # rolling hills
        top = 15 + int(3 * math.sin(x / 4.0))
        cv.rect(x, top, 1, 24 - top, hill if x % 5 else hd)
    prev = None
    for x in range(1, 27):                    # wall snaking over the ridge
        y = 13 + int(3 * math.sin(x / 4.0))
        cv.rect(x, y, 1, 3, wall)
        cv.set(x, y + 2, wd)
        if x % 2 == 0:
            cv.set(x, y - 1, wall)
        prev = y
    for x in (5, 18):                         # watchtowers
        y = 13 + int(3 * math.sin(x / 4.0))
        cv.rect(x - 1, y - 5, 5, 7, wall)
        cv.rect(x + 2, y - 5, 1, 7, wd)
        cv.rect(x, y - 3, 1, 2, rgb("3c3028"))
        for k in range(0, 5, 2):
            cv.set(x - 1 + k, y - 6, wall)


def a_sydney_opera(cv: Canvas) -> None:
    shell, sd = rgb("fcfcf4"), rgb("c8ccd0")
    cv.rect(2, 20, 24, 4, rgb("d8b890"))       # podium
    cv.rect(2, 23, 24, 1, rgb("5ca8e8"))
    for ox, h in ((3, 9), (9, 13), (16, 10)):
        for dy in range(h):
            y = 20 - h + dy
            w_ = 1 + dy * 7 // h               # a sail: narrow tip, wide base, leaning left
            x0 = ox + (h - dy) // 3
            for x in range(x0, x0 + w_):
                cv.set(x, y, shell if (x - y) % 3 else sd)
            cv.set(x0 + w_ - 1, y, sd)


def a_st_basils(cv: Canvas) -> None:
    wall, wd = rgb("c04838"), rgb("8c3028")
    cols = [rgb("e8c040"), rgb("40a050"), rgb("3c70d8"), rgb("e08030"), rgb("e04040")]
    cv.rect(4, 17, 20, 7, wall)
    cv.rect(20, 17, 4, 7, wd)
    for x in range(6, 22, 3):
        cv.rect(x, 19, 1, 2, rgb("f0e0c0"))
    cv.rect(12, 6, 4, 11, wall)                # the central tent tower
    cv.rect(15, 6, 1, 11, wd)
    for k in range(5):
        cv.rect(14 - (5 - k) // 2, 1 + k, (5 - k) // 2 * 2 or 1, 1, rgb("40a050") if k % 2 else rgb("e8c040"))
    cv.set(13, 0, GOLD_C)
    for i, (x, top) in enumerate(((6, 10), (21, 10), (9, 8), (18, 8))):
        cv.rect(x - 1, top + 4, 3, 17 - top - 4, wall)
        c = cols[i]
        for dy, half in enumerate((0, 1, 2, 2, 1)):
            for dx in range(-half, half + 1):
                cv.set(x + dx, top - 1 + dy, c if (dx + dy) % 2 else shade(c, 0.35))
        cv.set(x, top - 2, GOLD_C)


def a_angkor(cv: Canvas) -> None:
    st, sd = rgb("a8987c"), rgb("74684e")
    cv.rect(3, 19, 22, 5, st)                  # outer gallery
    for x in range(4, 24, 2):
        cv.rect(x, 20, 1, 3, sd)
    cv.rect(3, 18, 22, 1, sd)
    for x, base, h in ((6, 18, 7), (21, 18, 7), (10, 17, 9), (17, 17, 9), (14, 16, 14)):
        for dy in range(h):                    # lotus-bud tower: bulging, then a point
            t = dy / h
            half = max(0, int(2.6 * math.sin(math.pi * min(1.0, t * 1.15)) + (0.6 if t > 0.25 else 0)))
            y = base - h + dy
            if t < 0.12:
                half = 0
            cv.rect(x - half, y, half * 2 + 1, 1, st if dy % 2 else sd)
            cv.set(x + half, y, sd)


def a_machu_picchu(cv: Canvas) -> None:
    rock, rg, terr = rgb("6c7c6c"), rgb("4c8c48"), rgb("70b858")
    for dy in range(18):                       # Huayna Picchu peak behind
        half = 1 + dy * 5 // 17
        cv.rect(19 - half, 2 + dy, half * 2 + 1, 1, rg if (dy // 3) % 2 else rock)
    for k in range(4):                         # terraces
        cv.rect(3 + k, 21 - 2 * k, 22 - 2 * k, 2, terr if k % 2 else rgb("58a048"))
        cv.rect(3 + k, 22 - 2 * k, 22 - 2 * k, 1, STONE_D)
    for x, y in ((5, 13), (9, 12), (13, 13)):  # granite houses with thatch
        cv.rect(x, y, 3, 2, rgb("c8c0b0"))
        cv.rect(x - 1, y - 1, 5, 1, rgb("a08040"))
        cv.set(x, y - 2, rgb("a08040"))
        cv.set(x + 1, y - 2, rgb("a08040"))


def a_ziggurat(cv: Canvas) -> None:
    for k, (w_, h) in enumerate(((20, 5), (14, 5), (8, 4))):
        y = 23 - sum(hh for _, hh in ((20, 5), (14, 5), (8, 4))[: k + 1]) + 1
        cv.rect(14 - w_ // 2, y, w_, h, rgb("c8a060") if k % 2 == 0 else rgb("b08848"))
        for x in range(14 - w_ // 2, 14 + w_ // 2, 2):
            cv.set(x, y + h - 1, rgb("8c6c3c"))
    cv.rect(12, 10, 4, 3, rgb("d8b878"))       # shrine on top
    cv.rect(13, 8, 2, 2, rgb("3c70d8"))
    cv.rect(13, 11, 2, 13, rgb("e0c890"))      # the great stair
    for y in range(12, 24, 2):
        cv.rect(13, y, 2, 1, rgb("a88848"))


WONDER_ART = {
    "colossus": a_colossus, "great_wall": a_great_wall, "st_basils": a_st_basils, "angkor_wat": a_angkor,
    "machu_picchu": a_machu_picchu, "ziggurat": a_ziggurat,
    "eiffel_tower": a_eiffel, "big_ben": a_big_ben, "empire_state": a_empire_state, "burj_khalifa": a_burj,
    "apollo_program": a_apollo, "arcology_city": a_arcology, "iss": a_iss, "kola_borehole": a_kola,
    "space_elevator": a_space_elevator, "hagia_sophia": a_hagia_sophia, "taj_mahal": a_taj_mahal,
    "sistine_chapel": a_sistine, "sydney_opera": a_sydney_opera, "fusion_reactor": a_fusion,
    "large_hadron_collider": a_lhc, "hoover_dam": a_hoover, "panama_canal": a_panama,
    "trans_siberian": a_trans_siberian, "oracle": a_oracle, "internet_hub": a_internet_hub,
    "statue_of_liberty": a_liberty,
}


def wonder_sprite(kind: str, wid: str) -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    rng = random.Random(f"wonder/{wid}")
    w_base(cv)
    if wid in WONDER_ART:
        WONDER_ART[wid](cv)
    elif kind == "pyramid":
        for dy in range(14):
            half = dy + 1
            for dx in range(-half, half):
                cv.set(14 + dx, 10 + dy, SAND_C if dx < 0 else rgb("b89448"))
        cv.set(14, 9, GOLD_C)
    elif kind == "ziggurat":
        for k, (w_, h) in enumerate(((18, 4), (12, 4), (6, 4))):
            cv.rect(14 - w_ // 2, 23 - 4 * (k + 1), w_, h, rgb("c8a060") if k % 2 == 0 else rgb("b08848"))
        cv.rect(13, 9, 2, 2, GOLD_C)
    elif kind == "stones":
        for x in (5, 9, 13, 17, 21):
            cv.rect(x, 14, 2, 9, rgb("9c9c9c"))
            cv.rect(x, 14, 1, 9, rgb("c8c8c8"))
        cv.rect(5, 12, 6, 2, rgb("8c8c8c"))
        cv.rect(13, 12, 6, 2, rgb("8c8c8c"))
    elif kind == "temple":
        cv.rect(5, 21, 18, 3, STONE)
        for x in range(6, 23, 3):
            cv.rect(x, 13, 2, 8, rgb("f0ece0"))
        for k in range(5):
            cv.rect(5 + k, 12 - k, 18 - 2 * k, 1, STONE)
    elif kind == "wall":
        for x in range(2, 26):
            y = 16 + (x // 5) % 2
            cv.rect(x, y, 1, 7, rgb("a89070"))
            if x % 3 == 0:
                cv.set(x, y - 1, rgb("a89070"))
        cv.rect(12, 11, 5, 11, rgb("98805c"))
        cv.rect(12, 10, 1, 1, rgb("98805c"))
        cv.rect(16, 10, 1, 1, rgb("98805c"))
    elif kind == "tower":
        for y in range(6, 24):
            half = 2 + (y - 6) // 6
            cv.rect(14 - half, y, half * 2, 1, rgb("f0e8d8") if y % 6 else rgb("c8b898"))
        cv.rect(13, 3, 2, 3, rgb("f0a020"))
        cv.set(14, 2, rgb("ffe080"))
    elif kind == "statue":
        cv.rect(10, 20, 8, 4, STONE)
        cv.rect(12, 9, 4, 11, rgb("c08040"))
        cv.rect(11, 12, 1, 5, rgb("c08040"))
        cv.rect(16, 6, 1, 7, rgb("c08040"))
        cv.rect(16, 4, 1, 2, rgb("f0a020"))
        cv.rect(12, 6, 4, 3, rgb("d09050"))
    elif kind in ("dome", "onion"):
        cv.rect(6, 16, 16, 8, rgb("ece4d4"))
        for x in range(7, 22, 3):
            cv.rect(x, 18, 1, 4, rgb("8c8070"))
        if kind == "dome":
            for dy in range(7):
                half = int((49 - (6 - dy) ** 2) ** 0.5)
                cv.rect(14 - half, 9 + dy, half * 2, 1, rgb("e8e0d0") if wid != "taj_mahal" else rgb("ffffff"))
            cv.set(14, 7, GOLD_C)
            cv.set(14, 8, GOLD_C)
            if wid == "taj_mahal":
                for x in (5, 22):
                    cv.rect(x, 9, 1, 15, rgb("ffffff"))
        else:
            cols = [rgb("e04040"), rgb("40a040"), rgb("4060e0"), rgb("e8c040"), rgb("e08030")]
            for k, x in enumerate((8, 14, 20, 11, 17)):
                top = 8 if k == 1 else 11
                for dy in range(5):
                    half = (2, 3, 3, 2, 1)[dy]
                    cv.rect(x - half, top + 4 - dy, half * 2 + 1, 1, cols[k])
                cv.set(x, top - 1, GOLD_C)
                cv.rect(x - 1, top + 5, 3, 16 - top - 5 + 6, rgb("ece4d4"))
    elif kind == "gardens":
        for k in range(3):
            cv.rect(6 + 2 * k, 20 - 4 * k, 16 - 4 * k, 4, rgb("c8a878"))
            for x in range(6 + 2 * k, 22 - 2 * k, 2):
                cv.set(x, 20 - 4 * k, rgb("3ca030"))
                cv.set(x + 1, 19 - 4 * k, rgb("58c048"))
    elif kind == "library":
        cv.rect(6, 14, 16, 10, rgb("ece4d0"))
        for x in range(7, 22, 3):
            cv.rect(x, 16, 1, 8, rgb("a89878"))
        for k in range(4):
            cv.rect(6 + k * 2, 13 - k, 16 - k * 4, 1, rgb("c8a060"))
        cv.rect(12, 18, 4, 3, rgb("3c70d8"))
    elif kind == "terraces":
        for k in range(5):
            cv.rect(3 + k * 2, 22 - 3 * k, 22 - k * 4, 2, rgb("58a048") if k % 2 else rgb("70b858"))
            cv.rect(3 + k * 2, 24 - 3 * k, 22 - k * 4, 1, rgb("8c8068"))
        cv.rect(12, 6, 4, 3, rgb("9c9c9c"))
    elif kind == "angkor":
        for x, h in ((6, 8), (14, 14), (22, 8), (10, 10), (18, 10)):
            for dy in range(h):
                half = 1 + dy // 3
                cv.rect(x - half, 23 - h + dy, half * 2 + 1, 1, rgb("9c8c6c") if dy % 3 else rgb("7c6c50"))
    elif kind == "castle":
        cv.rect(6, 14, 16, 10, rgb("f0f0ec"))
        for k, (w_, y) in enumerate(((18, 13), (14, 10), (10, 7))):
            cv.rect(14 - w_ // 2, y, w_, 2, rgb("3c4c5c"))
            cv.rect(14 - w_ // 2 + 2, y + 2, w_ - 4, 2, rgb("f0f0ec"))
        cv.rect(13, 20, 2, 4, rgb("3c4c5c"))
    elif kind == "pagoda":
        for k in range(6):
            y = 22 - k * 3
            cv.rect(9 + k // 2, y, 10 - k, 2, rgb("f8f8f0"))
            cv.rect(7 + k // 2, y - 1, 14 - k, 1, rgb("3c8c9c"))
        cv.set(14, 4, GOLD_C)
    for _ in range(3):
        x, y = rng.randrange(4, 24), rng.randrange(4, 10)
        if cv.get(x, y)[3] == 0:
            cv.set(x, y, rgb("fff0a0"))
    return cv.outline(rgb("1c1810"))


def nw_sprite(kind: str, nid: str) -> Canvas:
    """A natural wonder tile, drawn over the terrain: the place plus a gold sparkle."""
    cv = Canvas(TILE_W, TILE_H)
    rng = random.Random(f"nw/{nid}")
    if kind in ("summit", "flat_top", "cone"):
        h = {"summit": 20, "flat_top": 14, "cone": 17}[kind]
        for dy in range(h):
            half = int(dy * (0.6 if kind == "summit" else 0.9)) + (3 if kind == "flat_top" else 1)
            y = 26 - h + dy
            for dx in range(-half, half + 1):
                snow = dy < h * (0.45 if kind != "flat_top" else 0.3)
                c = (rgb("ffffff") if dx <= 0 else rgb("c8d4e8")) if snow else (rgb("8c7c68") if dx <= 0 else rgb("5c5044"))
                if kind == "cone" and not snow:
                    c = rgb("6c6480") if dx <= 0 else rgb("48405c")
                cv.set(14 + dx, y, c)
        if kind == "summit":
            cv.rect(14, 2, 1, 5, rgb("303030"))
            cv.rect(15, 2, 3, 2, rgb("e04040"))
    elif kind == "abyss":
        for y in range(4, 28):
            for x in range(3, 25):
                if inside_inset(x, y, 0.08):
                    d = ((x - 14) ** 2 / 90 + (y - 16) ** 2 / 110)
                    if d < 1:
                        cv.set(x, y, rgb("020818") if d < 0.4 else rgb("061030"))
    elif kind == "canyon":
        for y in range(6, 28):
            for x in range(3, 25):
                if inside_inset(x, y, 0.1) and abs(x - 14 - (y % 7 - 3)) < 4 + y // 8:
                    cv.set(x, y, [rgb("a04020"), rgb("c86030"), rgb("e08840")][(y // 2) % 3])
        for y in range(8, 28):
            cv.set(14 + (y % 7 - 3), y, rgb("3a80dc"))
    elif kind in ("lake", "salt_lake"):
        for y in range(6, 28):
            for x in range(3, 25):
                d = ((x - 14) / 10) ** 2 + ((y - 17) / 8) ** 2
                if d < 1:
                    cv.set(x, y, (rgb("0c3c90") if d < 0.5 else rgb("1a5ac0")) if kind == "lake" else (rgb("6aa8c0") if d < 0.7 else rgb("f0f0e8")))
    elif kind == "falls":
        cv.rect(4, 8, 20, 6, rgb("6a5040"))
        cv.rect(8, 8, 12, 18, rgb("9cd0f4"))
        for y in range(8, 26, 2):
            cv.rect(9 + (y % 4), y, 1, 2, rgb("ffffff"))
        cv.rect(4, 24, 20, 4, rgb("d8f0ff"))
    elif kind == "reef":
        for _ in range(40):
            x, y = rng.randrange(4, 24), rng.randrange(6, 28)
            if inside_inset(x, y, 0.1):
                cv.set(x, y, rng.choice([rgb("f07080"), rgb("f0a040"), rgb("40d0c0"), rgb("a060e0")]))
    elif kind == "oasis":
        for y in range(14, 26):
            for x in range(5, 23):
                if ((x - 14) / 8) ** 2 + ((y - 20) / 5) ** 2 < 1:
                    cv.set(x, y, rgb("2a7ad0"))
        palm(cv, 7, 18, rng)
        palm(cv, 21, 17, rng)
        palm(cv, 14, 13, rng)
    elif kind == "rock":
        for y in range(12, 26):
            half = 9 if y > 15 else 6 + (y - 12)
            cv.rect(14 - half, y, half * 2, 1, rgb("c04a20") if y % 4 else rgb("a03a18"))
    elif kind == "geysers":
        for x in (8, 15, 21):
            for y in range(6, 24):
                cv.set(x + (y % 3 == 0), y, rgb("ffffff") if y % 2 else rgb("c8e0f0"))
            cv.rect(x - 2, 24, 5, 2, rgb("4ab0c0"))
    elif kind == "rainforest":
        for _ in range(14):
            x, y = rng.randrange(5, 23), rng.randrange(8, 26)
            tree_round(cv, x, y, rgb("1a7a30"), rgb("40b050"), rgb("0c4018"))
        for y in range(10, 28):
            cv.set(14 + (y % 5 - 2), y, rgb("4a9ae0"))
    for k in range(4):
        x, y = 4 + rng.randrange(20), 3 + rng.randrange(6)
        cv.set(x, y, rgb("ffe060"))
    return cv


# ------------------------------------------------------------------ resources

RESOURCES = {
    "fish": ["..cccc.c", ".cdcccwc", "ccwccc..", ".cccccww", "..cccc.c"],
    "wheat": ["y.y.y.y.", ".yyyyy..", "..yyy...", "..ooo...", "..yyy...", ".yyyyy..", "y.y.y.y."],
    "game": ["b.b..b.b", ".bb..bb.", "..bbbb..", "..Kbbk..", "..bbbb..", "...bb...", "...nn..."],
    "horses": ["..n.n...", "..bbbb..", ".nbbKbb.", ".nbbbbbb", ".nbbb.bb", ".nbb....", "nnbbb..."],
    "coal": ["..dd....", ".dmdd.d.", ".ddd.dmd", "dmd.dddd", "dddd.dd."],
    "natural_gas": ["...y....", "..yoy...", ".yowoy..", ".yowwoy.", "yowwwoy.", ".yoooy..", "mmmmmmm."],
    "gold": ["...yy...", ".yywyy..", "yywyyyo.", "yyyyyyoo", ".yyyyoo.", "..yooo.."],
    "gems": ["..pppp..", ".pwppqp.", "pppppqqp", ".pppqqp.", "..ppqp..", "...pp..."],
    "furs": ["b.....b.", ".bbbbb..", ".btbtb..", ".bbbbb..", ".btbtb..", ".bbbbb..", "b..b..b."],
    "iron": ["..mm....", ".mllm.m.", ".mmm.mlm", "mlm.mmmm", "mmmm.mm."],
    "copper": ["..oo....", ".owoo.o.", ".ooo.owo", "owo.oooo", "oooo.oo."],
    "stone": ["...ll...", "..lwll..", ".llllml.", "llmllllm", "lllmlll."],
    "marble": ["..ww....", ".wlwww..", "wwwwlww.", ".wlwwww.", "wwwwwlw."],
    "salt": ["...w....", "..www...", ".wwlww..", "wwwwwww.", "tttttttt"],
    "sheep": ["..ww.ww.", ".wwwwwww", "Kwwwwwww", ".wwwwww.", "..K..K..", "..K..K.."],
    "oil": ["...d....", "...d....", "..ddd...", ".ddmdd..", ".dmddd..", ".ddddd..", "..ddd..."],
    "niter": ["........", "..www...", ".wlwlw..", "wwlwwlw.", ".wwwww..", "..lll..."],
    "grapes": ["...g....", "..gq....", ".qqqq...", "qpqpq...", ".qqqq...", "..qq....", "...q...."],
    "olives": ["..g.g...", ".gkgkg..", "gkgggkg.", ".gkgkg..", "...n....", "...n...."],
    "bananas": [".g.g....", "gggg....", ".yyy....", "yyyy....", ".yyyy...", "..yyy..."],
    "sugar": ["g.g.g...", "g.g.g...", "k.k.k...", "k.k.k...", "k.k.k...", "nnnnn..."],
    "cotton": [".w.w.w..", "wwwwwww.", ".w.w.w..", "..k.k...", "..k.k...", "..nnn..."],
    "tea": ["..gg....", ".gkkg...", "gkggkg..", ".gkkg...", "..gg....", "..nn...."],
    "coffee": ["..nn....", ".nbbn...", ".nbbn...", "..nn.r..", "....rrr.", ".....r.."],
    "spices": ["...r....", "..oro...", ".oyyyo..", "..oro...", "...r....", "...n...."],
    "tobacco": [".kk.....", "kkkk....", ".kkkk...", "..kkk...", "...k....", "...n...."],
    "uranium": ["..gg....", ".gKKg...", "gKggKg..", ".gKKg...", "..gg....", "........"],
    "aluminum": [".llll...", "lwwwwl..", "lwllwl..", "lwwwwl..", ".llll...", "........"],
    "rubber": ["..k.....", ".kgk....", "kgggk...", ".kdk....", "..d.....", ".ddd...."],
    "silk": ["..pp....", ".pwwp...", "pwwwwp..", ".pwwp...", "..pp....", "........"],
    "quartz": ["...w....", "..wlw...", "..wlw.w.", ".wllwwlw", ".wllwwlw", "tttttttt"],
    "silicon_wafers": ["..llll..", ".lcmcml.", "lmcmcmcl", "lcmcmcml", ".lmcmcl.", "..llll.."],
    "microchips": [".l.l.l..", "dddddd..", "dgggggd.", "dgyyygd.", "dgggggd.", "dddddd..", ".l.l.l.."],
    "plastics": ["..ww....", ".wccw...", ".wccw...", "wwwwww..", "wcwwcw..", "wwwwww..", ".wwww..."],
    "lithium": ["...ww...", "..wcwl..", ".wcwwcl.", "wwcwwlll", ".wwlll..", "..ll....", "tttttttt"],
    "pearls": ["........", "..ww....", ".wlww.w.", ".wwww.lw", "..ww.ww.", "ccccccc.", "cccccccc"],
    "diamonds": ["........", ".eeeee..", "eweeeee.", "eeewceee", ".eecce..", "..ece...", "...e...."],
}


# ------------------------------------------------------------------ UI icons

# Toolbar icons for the game HUD (assets/ui/icons/<name>.png, 12x12 drawn at 2x).
UI_ICONS = {
    "techs": ["...KK...", "...ll...", "...ll...", "..lccl..", ".lcccel.", "lcceccel", "lccccccl", ".llllll."],
    "civics": [".tttttt.", "tbttttbt", ".tlllll.", ".tttttt.", ".tlllll.", ".tttttt.", "tbttttbt", ".tttttt."],
    "government": ["y..y..y.", "yy.yy.yy", "yyyyyyyy", "yrywyryy", "yyyyyyyy", ".oooooo."],
    "religion": ["...yy...", "..yyyy..", ".llllll.", ".l.ll.l.", ".l.ll.l.", ".l.ll.l.", "llllllll", "mmmmmmmm"],
    "energy": ["..nnnn..", ".bbbbbb.", ".nnnnnn.", ".bbybbb.", ".bbyybb.", ".nnnnnn.", ".bbbbbb.", "..nnnn.."],
    "diplomacy": ["ss....ss", "sss..sss", ".ssssss.", "..ssss..", "..ssss..", ".ss..ss.", ".uu..uu.", ".uu..uu."],
    "cities": ["..r.....", ".rrr..r.", "rrrrrrrr", "lwlrrrrr", "lllllwll", "lwlllwll", "llllllll"],
    "menu": ["lllllll", ".......", "lllllll", ".......", "lllllll"],
    "end_turn": ["yyyyyy", ".yttY.", "..tt..", "..yy..", ".yyyy.", "yyyyyy"],
}
UI_ICONS["end_turn"] = ["yyyyyy", ".yty..", "..yy..", "..yy..", ".yyty.", "yyyyyy"]
# The turn button's states (16x16 art, shown large in the round button).
UI_ICONS.update({
    "turn_hourglass": [
        ".tttttttttttt.", ".bnnnnnnnnnnb.", "..ewwwwwwwwe..", "..eyyyyyyyye..", "...eyyyyyye...",
        "....eyyyye....", ".....eyye.....", "......ey......", ".....e.ye.....", "....e..y.e....",
        "...e...y..e...", "..e..yyyy..e..", "..eyyyyyyyye..", ".bnnnnnnnnnnb.", ".tttttttttttt.",
    ],
    "turn_unit": [
        "......yy......", ".....yyyy.....", "....yyyyyy....", "...yyyyyyyy...", "..yyyyyyyyyy..",
        ".....yyyy.....", ".....yyyy.....", ".....yyyy.....", ".....yyyy.....", ".....yyyy.....",
        ".....yyyy.....", ".....yyyy.....",
    ],
    "turn_city": [
        "......r.......", ".....rrr...r..", "....rrrrr.rrr.", "...lllllllllll", "...lwlllwlllwl",
        ".rrlllllllllll", "rrrrlwllwlllwl", "lllllllllllll.", "lwllwlllllwll.", "lllllllllllll.",
    ],
    "turn_tech": [
        ".....eeee.....", "....e.ww.e....", "....e.ww.e....", "....e.ww.e....", "...e..ww..e...",
        "..e..cccc..e..", ".e..cccccc..e.", "e..cccccccc..e", "e.cccccccccc.e", ".eeeeeeeeeeee.",
    ],
})

# Map display modes (switches above the minimap).
UI_ICONS.update({
    "map_terrain": ["...gg...", "..gggg..", ".gggmgg.", "ggmmmmgg", "gmmwmmmg", ".gmmmmg.", "..gggg..", "...gg..."],
    "map_resources": ["...y....", "..yyy...", ".yyoyy..", "yyyoyyy.", ".yyoyy..", "..yyy...", "...y..b.", "......bb"],
    "map_trade": ["..y.....", ".yy.....", "yyyyyyy.", ".yy.....", ".....oo.", "ooooooo.", ".....oo.", "......o."],
    "map_religion": ["...ww...", "...ww...", "wwwwwwww", "wwwwwwww", "...ww...", "...ww...", "...ww...", "...ww..."],
    "map_support": [".gggggg.", "gggwgggg", "ggwwwggg", "gggwgggg", ".gggggg.", "..gggg..", "...gg...", "........"],
    "map_climate": ["...ww..e", "..wrrw..", "..wrrw.e", "..wrrw..", "..wrrw.e", ".rrrrrr.", ".rrrrrr.", "..rrrr.."],
})


# ------------------------------------------------------------------ improvements

def i_farm() -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    crop, soil, water = rgb("d8d050"), rgb("7c5a2c"), rgb("5cb0f0")
    for y in range(8, 26):
        for x in range(4, 24):
            if not inside_inset(x, y, 0.18):
                continue
            if y % 3 == 0:
                cv.set(x, y, soil)
            elif y % 3 == 1 and x % 2 == 0:
                cv.set(x, y, crop)
    for y in range(6, 28):
        if inside_inset(14, y, 0.12):
            cv.set(14, y, water)
            cv.set(13, y, rgb("2c6cb0"))
    return cv


def i_mine() -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    # Timber-framed shaft entrance.
    cv.rect(4, 17, 9, 8, BLACK)
    cv.rect(5, 18, 7, 7, rgb("8c5828"))
    cv.rect(7, 20, 3, 5, rgb("101010"))
    cv.rect(5, 18, 7, 1, rgb("c08040"))
    # Ore cart on a short rail.
    cv.rect(13, 25, 8, 1, rgb("707070"))
    block(cv, 14, 21, 5, 3, rgb("606060"))
    cv.set(15, 20, rgb("c0c0c0"))
    cv.set(17, 20, rgb("f4d444"))
    cv.set(15, 24, BLACK)
    cv.set(18, 24, BLACK)
    return cv


def i_deep_quarry() -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    # Stepped open pit: terraced rims around a dark floor.
    for i, col in enumerate(("a08060", "806040", "604020", "402810")):
        cv.rect(4 + i * 2, 14 + i * 2, 20 - i * 4, 12 - i * 4, rgb(col))
    cv.rect(11, 21, 6, 2, rgb("202020"))
    # Haul road down the rim and a dump truck.
    cv.line(5, 15, 12, 22, rgb("c0a070"))
    block(cv, 18, 10, 5, 3, rgb("e0b020"))
    cv.set(19, 13, BLACK)
    cv.set(22, 13, BLACK)
    cv.set(19, 9, rgb("707070"))
    cv.set(20, 9, rgb("707070"))
    return cv


def i_saplings() -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    for x, y in ((7, 12), (14, 10), (21, 12), (9, 20), (17, 19), (13, 25)):
        cv.set(x, y + 2, rgb("6c4a20"))
        cv.set(x, y + 1, rgb("6c4a20"))
        for dx, dy in ((0, 0), (-1, 0), (1, 0), (0, -1)):
            cv.set(x + dx, y + dy, rgb("58b040"))
        cv.set(x, y - 1, rgb("8cd860"))
    return cv


def i_dam_works() -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    cv.rect(3, 14, 22, 5, rgb("8a929a"))
    cv.rect(3, 14, 22, 1, rgb("c8d0d8"))
    cv.rect(3, 18, 22, 1, rgb("4a525a"))
    for x in range(5, 24, 4):
        cv.rect(x, 15, 2, 3, rgb("6a727a"))
    for x in range(6, 23, 3):
        cv.set(x, 20, rgb("9cd0f4"))
        cv.set(x + 1, 21, rgb("5ca8e8"))
    return cv


def i_plantation(color: str, crop: str) -> Canvas:
    """Rows of a crop in its own color on tilled soil."""
    cv = Canvas(TILE_W, TILE_H)
    rng = random.Random(f"plantation/{crop}")
    c, soil = rgb(color.lstrip("#")), rgb("7c5a2c")
    for y in range(9, 26, 4):
        for x in range(5, 24):
            if not inside_inset(x, y, 0.16):
                continue
            cv.set(x, y + 1, soil)
            if x % 3 == 0:
                cv.set(x, y, rgb("3c8c30"))
                cv.set(x, y - 1, c if rng.random() < 0.7 else rgb("58b040"))
    return cv


def i_wind_farm() -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    for x0, y0 in ((8, 10), (19, 13), (12, 19)):
        cv.rect(x0, y0, 1, 9, rgb("e8e8e8"))
        cv.rect(x0 - 3, y0 - 1, 3, 1, rgb("ffffff"))
        cv.rect(x0 + 1, y0 - 3, 1, 3, rgb("ffffff"))
        cv.rect(x0 + 1, y0, 3, 1, rgb("ffffff"))
        cv.set(x0, y0 - 1, rgb("909090"))
    return cv


def i_airfield() -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    for x in range(4, 24):
        for y in (15, 16, 17):
            if inside_inset(x, y, 0.12):
                cv.set(x, y, rgb("5a5a5a"))
        if x % 3 == 0:
            cv.set(x, 16, rgb("f0f0f0"))
    block(cv, 6, 20, 6, 4, rgb("8a8a7a"))
    cv.rect(18, 9, 1, 6, rgb("303030"))
    cv.rect(19, 9, 3, 2, rgb("e04040"))
    return cv


def i_solar_plant() -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    for x0, y0 in ((6, 9), (15, 9), (10, 17), (18, 18)):
        for dx in range(6):
            for dy in range(3):
                cv.set(x0 + dx + dy, y0 + dy, rgb("2c4cc4") if (dx + dy) % 2 else rgb("5ca8e8"))
        cv.rect(x0 + 1, y0 + 3, 1, 2, rgb("4a4a4a"))
        cv.rect(x0 + 6, y0 + 3, 1, 2, rgb("4a4a4a"))
    return cv


def i_tidal_plant() -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    for x in range(3, 25):
        if inside_inset(x, 16, 0.1):
            cv.set(x, 15, rgb("848484"))
            cv.set(x, 16, rgb("c4c4c4"))
            cv.set(x, 17, rgb("4a4a4a"))
    for x0 in (8, 13, 18):
        cv.rect(x0, 13, 2, 2, rgb("e8e8e8"))
        cv.set(x0, 18, rgb("ffffff"))
        cv.set(x0 + 1, 19, rgb("ffffff"))
    return cv


def i_nuclear_station() -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    # Two cooling towers and a reactor dome.
    for x0 in (5, 12):
        for y in range(10, 22):
            w = 3 if 13 <= y <= 17 else 4
            cv.rect(x0 + (4 - w), y, w * 2, 1, rgb("c4c4c4") if y % 3 else rgb("a8a8a8"))
        cv.rect(x0, 9, 8, 1, rgb("848484"))
        for i, (dx, dy) in enumerate(((2, 7), (4, 6), (3, 5), (5, 4))):
            cv.set(x0 + dx, dy, rgb("f0f0f0"))
    cv.disc(22, 19, 3.5, rgb("e8e8e8"))
    cv.rect(18, 19, 9, 4, rgb("d0d0d0"))
    cv.rect(18, 22, 9, 1, rgb("4a4a4a"))
    return cv


def i_signal_fire(lit: bool = False) -> Canvas:
    """A teepee of logs on a ring of stones in the upper corner (a farm or mine fills the rest)."""
    cv = Canvas(TILE_W, TILE_H)
    x0, y0 = 19, 13
    for dx in range(-4, 5):
        cv.set(x0 + dx, y0 + 1, rgb("8a8a80") if dx % 2 else rgb("5a5a52"))
    for dy in range(6):
        cv.set(x0 - 3 + dy // 2, y0 - dy, rgb("6c4420"))
        cv.set(x0 + 3 - dy // 2, y0 - dy, rgb("8c5828"))
    cv.set(x0, y0 - 6, rgb("4a2c10"))
    cv.set(x0, y0, rgb("4a2c10"))
    if lit:
        for dx, dy, c in ((0, -1, "f4d444"), (-1, -2, "f08020"), (0, -2, "fff0a0"), (1, -2, "f08020"),
                          (0, -3, "f4d444"), (-1, -4, "e04010"), (0, -4, "f08020"), (1, -5, "f4d444"),
                          (0, -6, "e04010"), (-1, -3, "f4d444"), (1, -3, "f4d444"), (-2, -1, "e04010"), (2, -1, "e04010")):
            cv.set(x0 + dx, y0 + dy, rgb(c))
        for dx, dy in ((1, -8), (0, -9), (2, -10), (1, -11)):
            cv.set(x0 + dx, y0 + dy, rgb("a0a0a0"))
            cv.set(x0 + dx + 1, y0 + dy, rgb("c8c8c8"))
    return cv


def i_watchtower(lit: bool = False) -> Canvas:
    """A narrow stone tower with battlements and a brazier, in the upper corner."""
    cv = Canvas(TILE_W, TILE_H)
    x0, top, base = 17, 5, 17
    for y in range(top + 2, base + 1):
        w = 5 if y < base - 2 else 7
        ox = x0 + (7 - w) // 2
        for x in range(ox, ox + w):
            light = x < ox + w // 2
            c = rgb("b8ad98") if light else rgb("8a7f6c")
            if (y + (x // 2)) % 4 == 0:
                c = rgb("6a6050")
            cv.set(x, y, c)
        cv.set(ox - 1, y, BLACK)
        cv.set(ox + w, y, BLACK)
    for x in range(x0, x0 + 7):
        cv.set(x, top + 1, rgb("d8ccb4"))
        if x % 2 == 0:
            cv.set(x, top, rgb("d8ccb4"))
    cv.rect(x0 + 3, top + 6, 1, 2, rgb("202020"))
    cv.rect(x0 + 3, base - 2, 1, 3, rgb("4a2c10"))
    for x in range(x0 - 1, x0 + 8):
        cv.set(x, base + 1, BLACK)
    if lit:
        for dx, dy, c in ((3, -1, "f4d444"), (2, -2, "f08020"), (3, -2, "fff0a0"), (4, -2, "f08020"),
                          (3, -3, "f4d444"), (2, -4, "e04010"), (3, -4, "f08020"), (4, -5, "f4d444")):
            cv.set(x0 + dx, top + dy, rgb(c))
    else:
        cv.set(x0 + 3, top - 1, rgb("e04040"))
        cv.set(x0 + 3, top, rgb("303030"))
    return cv


IMPROVEMENTS = {"signal_fire": i_signal_fire, "watchtower": i_watchtower, "farm": i_farm, "mine": i_mine, "deep_quarry": i_deep_quarry, "saplings": i_saplings, "dam_works": i_dam_works, "airfield": i_airfield, "wind_farm": i_wind_farm,
                "solar_plant": i_solar_plant, "tidal_plant": i_tidal_plant, "nuclear_station": i_nuclear_station}
for _crop_dir in sorted((ROOT / "assets" / "objects" / "improvements").glob("plantation_*")):
    _info = yaml.safe_load((_crop_dir / "info.yaml").read_text(encoding="utf-8")) or {}
    IMPROVEMENTS[_crop_dir.name] = (lambda col=str(_info.get("color", "#40a040")), crop=_crop_dir.name: i_plantation(col, crop))


# ------------------------------------------------------------------ roads

# Road sprites: one per road type and set of connected directions (6-bit mask,
# bit d = a road leads toward Hex direction d: E, SE, SW, W, NW, NE). Every
# stroke leaves the hex at the middle of an edge, perpendicular to it, with the
# same width as the neighbor's stroke, so roads join without seams. Two
# connections bend through the center on a smooth curve; three or more meet in
# a rounded crossing.
HEX_CORNERS = [(14, -8), (14, 8), (0, 16), (-14, 8), (-14, -8), (0, -16)]
CENTER = (TILE_W / 2, TILE_H / 2)


def edge_mid(d: int, extend: float = 1.0) -> tuple[float, float]:
    a, b = HEX_CORNERS[d], HEX_CORNERS[(d + 1) % 6]
    mx, my = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
    ln = (mx * mx + my * my) ** 0.5
    return CENTER[0] + mx + mx / ln * extend, CENTER[1] + my + my / ln * extend


def road_paths(mask: int) -> list[list[tuple[float, float]]]:
    """Polylines (densely sampled) the road follows for a mask."""
    dirs = [d for d in range(6) if mask & (1 << d)]
    paths = []
    if len(dirs) == 2:
        p0, p2 = edge_mid(dirs[0]), edge_mid(dirs[1])
        pts = []
        for i in range(61):
            t = i / 60
            x = (1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * CENTER[0] + t * t * p2[0]
            y = (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * CENTER[1] + t * t * p2[1]
            pts.append((x, y))
        paths.append(pts)
    else:
        for d in dirs:
            m = edge_mid(d)
            paths.append([(CENTER[0] + (m[0] - CENTER[0]) * i / 40, CENTER[1] + (m[1] - CENTER[1]) * i / 40) for i in range(41)])
    return paths


ROAD_STYLES = {
    # id: (core radius, core, outline, detail)
    "road": (1.0, rgb("9a7444"), rgb("5c4020"), "dirt"),
    "road_stone": (1.3, rgb("aaa498"), rgb("54504a"), "stone"),
    "road_asphalt": (1.5, rgb("46464e"), rgb("1c1c22"), "asphalt"),
    "railroad": (1.7, rgb("8c806c"), rgb("3c3428"), "rail"),
}


def road_sprite(rid: str, mask: int) -> Canvas:
    r, core, edge, detail = ROAD_STYLES[rid]
    cv = Canvas(TILE_W, TILE_H)
    paths = road_paths(mask)
    hub = bin(mask).count("1") != 2
    for pts in paths:
        for x, y in pts:
            cv.disc(x, y, r + 0.8, edge)
    if hub:
        cv.disc(CENTER[0], CENTER[1], r + 1.6, edge)
    for pts in paths:
        for x, y in pts:
            cv.disc(x, y, r, core)
    if hub:
        cv.disc(CENTER[0], CENTER[1], r + 0.8, core)
    rng = random.Random(mask * 31 + len(rid))
    if detail == "dirt":
        for y in range(TILE_H):
            for x in range(TILE_W):
                if cv.get(x, y) == core and rng.random() < 0.18:
                    cv.set(x, y, shade(core, 0.18))
    elif detail == "stone":
        for y in range(TILE_H):
            for x in range(TILE_W):
                if cv.get(x, y) == core and (x + 2 * y) % 4 == 0:
                    cv.set(x, y, shade(core, -0.25))
    for pts in paths:
        travelled = 0.0
        for i in range(1, len(pts)):
            (x0, y0), (x1, y1) = pts[i - 1], pts[i]
            dx, dy = x1 - x0, y1 - y0
            seg = (dx * dx + dy * dy) ** 0.5 or 1.0
            nx, ny = -dy / seg, dx / seg
            before = travelled
            travelled += seg
            if detail == "asphalt" and int(travelled / 2) % 2 == 0 and int(before) != int(travelled):
                cv.set(int(x1), int(y1), rgb("d8c050"))
            elif detail == "rail":
                if int(before / 3) != int(travelled / 3):
                    for k in (-1.8, -0.9, 0.0, 0.9, 1.8):
                        cv.set(int(x1 + nx * k), int(y1 + ny * k), rgb("5a3c1c"))
                for k in (-1.0, 1.0):
                    cv.set(int(x1 + nx * k), int(y1 + ny * k), rgb("34343c"))
    if mask == 0:
        cv.disc(CENTER[0], CENTER[1], r + 1.8, edge)
        cv.disc(CENTER[0], CENTER[1], r + 1.0, core)
    return cv


# Bridge decks: one sprite per bridge type and road direction, a short deck from
# the center toward that edge, laid over the river under the road.
BRIDGE_STYLES = {
    "bridge_wood": (rgb("9a6a34"), rgb("4a2c10"), "planks"),
    "bridge_stone": (rgb("b4ae9e"), rgb("5a564c"), "arch"),
    "bridge_steel": (rgb("6a7488"), rgb("262a34"), "truss"),
}


def bridge_sprite(bid: str, d: int) -> Canvas:
    deck, edge, kind = BRIDGE_STYLES[bid]
    cv = Canvas(TILE_W, TILE_H)
    mx, my = edge_mid(d, 0.0)
    dx, dy = mx - CENTER[0], my - CENTER[1]
    ln = (dx * dx + dy * dy) ** 0.5
    ux, uy = dx / ln, dy / ln
    nx, ny = -uy, ux
    length = 9.0
    steps = int(length * 3)
    for i in range(-3, steps + 1):
        t = i / 3
        x, y = CENTER[0] + ux * t, CENTER[1] + uy * t
        for k in (-3.0, -2.5, 2.5, 3.0):
            cv.set(int(x + nx * k), int(y + ny * k), edge)
        for k in (-2.0, -1.0, 0.0, 1.0, 2.0):
            c = deck
            if kind == "planks" and i % 3 == 0:
                c = shade(deck, -0.3)
            elif kind == "arch" and abs(k) == 2.0:
                c = shade(deck, -0.2)
            elif kind == "truss" and (i + int(k * 2)) % 4 == 0 and abs(k) >= 1.0:
                c = edge
            cv.set(int(x + nx * k), int(y + ny * k), c)
    return cv




# ------------------------------------------------------------------ seamless ground

# Seamless ground textures (ground.png in the terrain folder). The map draws
# every hex as a polygon textured by world position, so the pattern runs on
# from tile to tile instead of repeating inside each hex. Drawing wraps at the
# edges so the texture tiles without seams.
GROUND_W, GROUND_H = 112, 96
GROUND_K = (GROUND_W * GROUND_H) / (TILE_W * TILE_H)   # area relative to one tile


class WrapCanvas(Canvas):
    def set(self, x: int, y: int, c: Color) -> None:
        self.px[y % self.h][x % self.w] = c

    def get(self, x: int, y: int) -> Color:
        return self.px[y % self.h][x % self.w]


def g_speckle(img: Canvas, rng: random.Random, c: Color, per_tile: float) -> None:
    for _ in range(int(per_tile * GROUND_K)):
        img.set(rng.randrange(img.w), rng.randrange(img.h), c)


def g_dither(img: Canvas, rng: random.Random, c: Color, per_tile: float) -> None:
    for _ in range(int(per_tile * GROUND_K)):
        x0, y0 = rng.randrange(img.w), rng.randrange(img.h)
        for y in range(y0, y0 + rng.randint(2, 4)):
            for x in range(x0, x0 + rng.randint(8, 16)):
                if (x + y) % 2 == 0:
                    img.set(x, y, c)


def g_tufts(img: Canvas, rng: random.Random, c: Color, per_tile: float) -> None:
    for _ in range(int(per_tile * GROUND_K)):
        x, y = rng.randrange(img.w), rng.randrange(img.h)
        img.set(x, y, c)
        img.set(x + 1, y - 1, c)
        img.set(x + 2, y, c)


def g_strokes(img: Canvas, rng: random.Random, c: Color, per_tile: float, lo: int = 2, hi: int = 4) -> None:
    for _ in range(int(per_tile * GROUND_K)):
        x, y = rng.randrange(img.w), rng.randrange(img.h)
        for k in range(rng.randint(lo, hi)):
            img.set(x + k, y, c)


def g_dunes(img: Canvas, rng: random.Random, light: Color, dark: Color, per_tile: float) -> None:
    for _ in range(int(per_tile * GROUND_K)):
        cx, cy, r = rng.randrange(img.w), rng.randrange(img.h), rng.randint(4, 7)
        for dx in range(-r, r + 1):
            yy = cy - (r * r - dx * dx) // (2 * r)
            img.set(cx + dx, yy, light)
            img.set(cx + dx, yy + 1, dark if dx > 0 else light)


def g_waves(img: Canvas, rng: random.Random, crest: Color, foam: Color | None, per_tile: float) -> None:
    for _ in range(int(per_tile * GROUND_K)):
        x, y = rng.randrange(img.w), rng.randrange(img.h)
        img.set(x, y + 1, crest)
        img.set(x + 1, y, crest)
        img.set(x + 2, y, crest)
        img.set(x + 3, y + 1, crest)
        if foam is not None and rng.random() < 0.5:
            img.set(x + 1, y, foam)


def g_pools(img: Canvas, rng: random.Random, water: Color, glint: Color, per_tile: float) -> None:
    for _ in range(int(per_tile * GROUND_K)):
        x, y, w = rng.randrange(img.w), rng.randrange(img.h), rng.randint(5, 8)
        for k in range(w):
            img.set(x + k, y, water)
            if 0 < k < w - 1:
                img.set(x + k, y + 1, water)
        img.set(x + 1, y, glint)


def ground(tid: str) -> Canvas | None:
    rng = random.Random(f"ground/{tid}")
    def base(h: str) -> Canvas:
        return WrapCanvas(GROUND_W, GROUND_H, rgb(h))
    if tid == "grassland":
        img = base("3ca030")
        g_dither(img, rng, rgb("349028"), 3)
        g_speckle(img, rng, rgb("2c7820"), 18)
        g_tufts(img, rng, rgb("246c1c"), 9)
        g_speckle(img, rng, rgb("68c848"), 16)
        g_speckle(img, rng, rgb("f4e060"), 0.6)
    elif tid == "plains":
        img = base("b0a848")
        g_dither(img, rng, rgb("a09838"), 3)
        g_strokes(img, rng, rgb("887c2c"), 12)
        g_tufts(img, rng, rgb("7c8c30"), 5)
        g_speckle(img, rng, rgb("d8cc68"), 16)
    elif tid == "steppe":
        img = base("b8ac5c")
        g_dither(img, rng, rgb("a89c4c"), 3)
        g_speckle(img, rng, rgb("948840"), 18)
        g_tufts(img, rng, rgb("d8d090"), 9)
        g_speckle(img, rng, rgb("7c7c38"), 8)
    elif tid in ("desert", "oasis"):
        img = base("e0c070")
        g_speckle(img, rng, rgb("c8a458"), 16)
        g_dunes(img, rng, rgb("f4dca0"), rgb("b89448"), 3)
        g_speckle(img, rng, rgb("fcecc0"), 8)
    elif tid in ("tundra", "taiga"):
        img = base("8c9a84")
        g_dither(img, rng, rgb("a8b4a0"), 4)
        g_speckle(img, rng, rgb("687860"), 22)
        g_tufts(img, rng, rgb("5c6c50"), 5)
        g_speckle(img, rng, rgb("f0f4f4"), 7)
    elif tid in ("arctic", "snow_mountains"):
        img = base("e4eef4")
        g_dither(img, rng, rgb("c8d8e8"), 4)
        g_strokes(img, rng, rgb("98b0cc"), 3, 4, 7)
        g_speckle(img, rng, rgb("ffffff"), 12)
    elif tid == "swamp":
        img = base("4a6648")
        g_speckle(img, rng, rgb("3a5238"), 24)
        g_pools(img, rng, rgb("345a7c"), rgb("78a8cc"), 5)
        g_tufts(img, rng, rgb("8ca45c"), 5)
    elif tid == "ocean":
        img = base("1c3c9c")
        g_dither(img, rng, rgb("2850bc"), 5)
        g_waves(img, rng, rgb("5c8cf0"), rgb("d8ecff"), 6)
    elif tid == "shallow_sea":
        img = base("2a7ccc")
        g_dither(img, rng, rgb("3a90d8"), 5)
        g_speckle(img, rng, rgb("5aa8e0"), 10)
        g_waves(img, rng, rgb("9cd0f4"), None, 5)
        g_speckle(img, rng, rgb("c8b878"), 3)
    elif tid == "deep_ocean":
        img = base("0c2266")
        g_dither(img, rng, rgb("102a78"), 6)
        g_speckle(img, rng, rgb("081a50"), 18)
        g_waves(img, rng, rgb("2c4ca0"), None, 3)
    elif tid == "lake":
        img = base("2c6cc8")
        g_dither(img, rng, rgb("3a80dc"), 4)
        g_strokes(img, rng, rgb("7ab4f4"), 5, 2, 2)
    elif tid == "canyon":
        img = base("c4703c")
        g_dither(img, rng, rgb("b0602c"), 4)
        g_speckle(img, rng, rgb("e0985c"), 14)
    elif tid == "lava":
        img = base("c03010")
        g_dither(img, rng, rgb("e05018"), 4)
        g_strokes(img, rng, rgb("f0a020"), 10)
        g_speckle(img, rng, rgb("ffe080"), 6)
        g_speckle(img, rng, rgb("701408"), 18)
    elif tid == "basalt":
        img = base("3a3434")
        g_dither(img, rng, rgb("2c2626"), 4)
        g_strokes(img, rng, rgb("1c1818"), 8)
        g_speckle(img, rng, rgb("5c5452"), 14)
    elif tid in ("hills", "mountains", "volcano"):
        img = base({"hills": "8c8040", "mountains": "7a6c58", "volcano": "4c3a32"}[tid])
        g_speckle(img, rng, rgb({"hills": "74682c", "mountains": "5c503c", "volcano": "2c2220"}[tid]), 20)
        g_tufts(img, rng, rgb({"hills": "5c7c2c", "mountains": "4c4434", "volcano": "3c2c26"}[tid]), 4)
    elif tid in ("forest", "jungle", "palm_grove"):
        img = base({"forest": "2f6a2a", "jungle": "2c7a34", "palm_grove": "3ca030"}[tid])
        g_speckle(img, rng, rgb("245a20"), 24)
        g_tufts(img, rng, rgb("1c4c18"), 8)
        g_speckle(img, rng, rgb("58a848"), 10)
    else:
        return None
    return img


# ------------------------------------------------------------------ terrain features

# Things standing on the seamless ground (feature_<i>.png in the terrain
# folder): single trees the map scatters across forest cells, peaks it groups
# into ranges, or one centered decal. Transparent around the drawing.
def f_tree(kind: str, v: int) -> Canvas:
    rng = random.Random(f"tree/{kind}/{v}")
    if kind == "palm_grove":
        cv = Canvas(13, 13)
        palm(cv, 6, 12, rng)
        return cv
    cv = Canvas(11, 12)
    if kind == "taiga":
        tree_conifer(cv, 5, 8, rgb("1c5c44"), rgb("3c7c5c"), rgb("0c2c20"))
        for _ in range(3):
            cv.set(rng.randint(3, 7), rng.randint(4, 8), rgb("f0f4f8"))
    elif kind == "jungle":
        tree_round(cv, 5, 6, rgb("38a848"), rgb("80d460"), rgb("185028"))
        cv.set(rng.randint(3, 7), rng.randint(3, 7), rgb("a0d850"))
    elif v % 2 == 0:
        tree_conifer(cv, 5, 8, rgb("2c7c30"), rgb("54a444"), rgb("143c14"))
    else:
        tree_round(cv, 5, 6, rgb("2c7c30"), rgb("54a444"), rgb("143c14"))
    return cv.outline(rgb("0c240c"))


def f_peak(kind: str, v: int) -> Canvas:
    rng = random.Random(f"peak/{kind}/{v}")
    if kind == "hills":
        cv = Canvas(16, 9)
        hump(cv, 8, 8, 6 + v % 2, rgb("c4b060"), rgb("a08c44"), rgb("6c5c28"), rgb("4c3c18"))
        return cv
    if kind == "snow_mountains":
        cv = Canvas(22, 20)
        h = 16 + v
        for dy in range(h):
            half = int(dy * 0.8) + 1
            y = 19 - h + dy
            for dx in range(-half, half + 1):
                c = rgb("ffffff") if dx <= 0 else rgb("c8d4e8")
                if dy > h * 0.72:
                    c = rgb("8c94a8") if dx <= 0 else rgb("5c6478")
                cv.set(11 + dx, y, c)
            cv.set(11 - half - 1, y, rgb("2c3448"))
            cv.set(11 + half + 1, y, rgb("2c3448"))
        return cv
    cv = Canvas(18, 16)
    peak(cv, 9, 15, 11 + v, rng)
    return cv


def f_decal(kind: str) -> Canvas:
    cv = Canvas(TILE_W, TILE_H)
    rng = random.Random(f"decal/{kind}")
    if kind == "volcano":
        cx, by, h = 14, 26, 16
        for dy in range(h):
            half = int(dy * 0.75) + 2
            y = by - h + dy
            for dx in range(-half, half + 1):
                cv.set(cx + dx, y, rgb("6c5448") if dx < 0 else rgb("3c2c26"))
            cv.set(cx - half - 1, y, rgb("1c1410"))
            cv.set(cx + half + 1, y, rgb("1c1410"))
        for dx in range(-2, 3):
            cv.set(cx + dx, by - h, rgb("f0a020"))
            cv.set(cx + dx, by - h + 1, rgb("d04010"))
        for k in range(7):
            cv.set(cx - 1 - k // 3, by - h + 2 + k, rgb("e05010"))
            cv.set(cx + 2 + k // 4, by - h + 2 + k, rgb("c03010"))
        for k in range(6):
            cv.set(cx + rng.randint(-2, 2), by - h - 2 - k, rgb("9a9a9a") if k % 2 else rgb("c8c8c8"))
    elif kind == "oasis":
        pond, deep = rgb("3a8ce0"), rgb("2468b8")
        cx, cy = 13, 18
        for y in range(cy - 4, cy + 5):
            for x in range(cx - 7, cx + 8):
                v = ((x - cx) / 6.8) ** 2 + ((y - cy) / 4.2) ** 2
                if v <= 1.0:
                    cv.set(x, y, deep if y > cy else pond)
                elif v <= 1.35:
                    cv.set(x, y, rgb("5c9a34"))
        for px, py in ((cx - 6, cy - 2), (cx + 6, cy - 3), (cx + 1, cy - 5)):
            palm(cv, px, py, rng)
    elif kind == "canyon":
        y = 13
        for x in range(4, TILE_W - 4):
            y += rng.choice((-1, 0, 0, 1))
            y = max(9, min(TILE_H - 12, y))
            for k in range(4):
                cv.set(x, y + k, rgb("4c2410") if 0 < k < 3 else rgb("80401c"))
            cv.set(x, y - 1, rgb("f0b070"))
    return cv


# ------------------------------------------------------------------ fog paper

def fog_paper() -> Canvas:
    """Seamless old-map paper for the fog of war (assets/ui/fog_paper.png):
    warm parchment with blotches, fibers, faint ink grid lines and creases."""
    rng = random.Random("fog/paper")
    w = h = 192
    img = WrapCanvas(w, h, rgb("d6c094"))
    def blot(c: Color, n: int, rmin: int, rmax: int) -> None:
        for _ in range(n):
            cx, cy, r = rng.randrange(w), rng.randrange(h), rng.randint(rmin, rmax)
            for y in range(-r, r + 1):
                for x in range(-r, r + 1):
                    if x * x + y * y <= r * r and rng.random() < 0.55:
                        img.set(cx + x, cy + y, c)
    blot(rgb("cdb486"), 40, 6, 16)
    blot(rgb("e0cda4"), 30, 5, 12)
    blot(rgb("c4a878"), 14, 3, 8)
    for _ in range(int(w * h * 0.08)):
        img.set(rng.randrange(w), rng.randrange(h), rgb("bfa272") if rng.random() < 0.5 else rgb("e4d4ae"))
    for _ in range(260):   # paper fibers
        x, y = rng.randrange(w), rng.randrange(h)
        dx, dy = rng.choice(((1, 0), (1, 1), (0, 1), (1, -1)))
        for k in range(rng.randint(2, 5)):
            img.set(x + dx * k, y + dy * k, rgb("b89a6a"))
    ink = rgb("c2a676")
    for i in range(0, w, 96):   # faint surveyor grid
        for y in range(h):
            if y % 3 != 0:
                img.set(i, y, ink)
    for j in range(0, h, 96):
        for x in range(w):
            if x % 3 != 0:
                img.set(x, j, ink)
    for _ in range(3):   # folds: a long faint crease with a light edge
        x0, y0 = rng.randrange(w), rng.randrange(h)
        steep = rng.random() < 0.5
        for k in range(w):
            x = x0 + (k if not steep else k // 6)
            y = y0 + (k // 7 if not steep else k)
            img.set(x, y, rgb("b0956a"))
            img.set(x + (0 if steep else 0), y + 1, rgb("e8dab8"))
    return img


# ------------------------------------------------------------------ main

def generated_files(folder: Path) -> set[str]:
    marker = folder / MARKER
    if not marker.exists():
        return set()
    files: set[str] = set()
    for line in marker.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("- "):
            files.add(line[2:].strip())
    return files


class Writer:
    """Saves sprites into object folders, keeping hand-drawn PNGs."""

    def __init__(self, force: bool):
        self.force = force
        self.written: dict[Path, list[str]] = {}
        self.kept: list[Path] = []

    def save(self, img: Canvas, rel_folder: str, name: str) -> None:
        folder = OUT / rel_folder
        if not folder.is_dir():
            raise SystemExit(f"missing object folder {folder.relative_to(ROOT)} (add its info.yaml first)")
        path = folder / name
        if path.exists() and not self.force and name not in generated_files(folder):
            self.kept.append(path)
            return
        img.save(path)
        self.written.setdefault(folder, []).append(name)

    def write_markers(self) -> None:
        for folder, names in self.written.items():
            keep = generated_files(folder) - set(names)
            all_names = sorted(set(names) | {n for n in keep if (folder / n).exists()})
            text = ("# Written by tools/gen_sprites.py. Files listed here are regenerated;\n"
                    "# remove a name to keep a hand-drawn replacement.\n"
                    "generator: tools/gen_sprites.py\nfiles:\n" + "".join(f"  - {n}\n" for n in all_names))
            (folder / MARKER).write_text(text, encoding="utf-8")


def main(argv: list[str]) -> int:
    preview_path = None
    if "--preview" in argv:
        preview_path = Path(argv[argv.index("--preview") + 1])
    out = Writer("--force" in argv)

    sheet: list[tuple[str, Canvas]] = []
    for tid, tiles in gen_terrain().items():
        for v, img in enumerate(tiles):
            out.save(img, f"terrain/{tid}", "sprite.png" if v == 0 else f"sprite_{v}.png")
            sheet.append((f"terrain/{tid}_{v}", img))
    import yaml as _yaml
    for tid in TERRAIN:
        info = _yaml.safe_load((OUT / "terrain" / tid / "info.yaml").read_text(encoding="utf-8")) or {}
        feat = info.get("features") or {}
        for i in range(int(feat.get("sprites", 0))):
            kind = feat.get("kind")
            img = f_tree(tid, i) if kind == "trees" else (f_peak(tid, i) if kind == "peaks" else f_decal(tid))
            out.save(img, f"terrain/{tid}", f"feature_{i}.png")
    for tid in TERRAIN:
        g = ground(tid)
        if g is not None:
            out.save(g, f"terrain/{tid}", "ground.png")
    for uid, rows in UNITS.items():
        img = template(rows, 16)
        out.save(img, f"units/{uid}", "sprite.png")
        sheet.append((f"units/{uid}", img))
    for cid, img in gen_cities().items():
        out.save(img, "districts/city_center", f"{cid}.png")
        sheet.append((f"cities/{cid}", img))
    for btype, maker in (("buildings", wonder_sprite), ("natural_wonders", nw_sprite)):
        for folder in sorted((OUT / btype).iterdir()):
            ip = folder / "info.yaml"
            if not ip.exists():
                continue
            info = yaml.safe_load(ip.read_text(encoding="utf-8")) or {}
            if "sprite_kind" not in info:
                continue
            img = maker(str(info["sprite_kind"]), folder.name)
            out.save(img, f"{btype}/{folder.name}", "sprite.png")
            sheet.append((f"{btype}/{folder.name}", img))
    for did, fn in DISTRICTS.items():
        img = fn()
        out.save(img, f"districts/{did}", "sprite.png")
        sheet.append((f"districts/{did}", img))
    for rid, rows in RESOURCES.items():
        img = template(rows, 10)
        out.save(img, f"resources/{rid}", "sprite.png")
        sheet.append((f"resources/{rid}", img))
    for iid, fn in IMPROVEMENTS.items():
        img = fn()
        out.save(img, f"improvements/{iid}", "sprite.png")
        sheet.append((f"improvements/{iid}", img))
    for iid, fn in (("signal_fire", i_signal_fire), ("watchtower", i_watchtower)):
        img = fn(lit=True)
        out.save(img, f"improvements/{iid}", "lit.png")
        sheet.append((f"improvements/{iid}/lit", img))
    for rid in ROAD_STYLES:
        for mask in range(64):
            out.save(road_sprite(rid, mask), f"improvements/{rid}", f"mask_{mask:02d}.png")
        icon = road_sprite(rid, 0b001001)
        out.save(icon, f"improvements/{rid}", "sprite.png")
        sheet.append((f"improvements/{rid}", road_sprite(rid, 0b011011)))
    for bid in BRIDGE_STYLES:
        for d in range(6):
            out.save(bridge_sprite(bid, d), f"improvements/{bid}", f"deck_{d}.png")
        icon = bridge_sprite(bid, 0)
        icon.blit(bridge_sprite(bid, 3), 0, 0)
        out.save(icon, f"improvements/{bid}", "sprite.png")
        sheet.append((f"improvements/{bid}", icon))
    out.write_markers()
    fog_paper().save(ROOT / "assets" / "ui" / "fog_paper.png")
    icons = ROOT / "assets" / "ui" / "icons"
    icons.mkdir(parents=True, exist_ok=True)
    for name, rows in UI_ICONS.items():
        img = template(rows, 12)
        img.scaled(2).save(icons / f"{name}.png")
        sheet.append((f"ui/{name}", img))
    count = sum(len(v) for v in out.written.values())
    print(f"Wrote {count} sprites into {len(out.written)} object folders under {OUT.relative_to(ROOT)}")
    for path in out.kept:
        print(f"Kept hand-drawn {path.relative_to(ROOT)} (use --force to overwrite)")

    if preview_path is not None:
        cell, cols, k = 34, 12, 4
        rows = (len(sheet) + cols - 1) // cols
        pv = Canvas(cols * cell, rows * cell, rgb("303848"))
        for i, (name, img) in enumerate(sheet):
            ox, oy = (i % cols) * cell, (i // cols) * cell
            pv.rect(ox + 1, oy + 1, cell - 2, cell - 2, rgb("586070") if not name.startswith("units") else rgb("c8a040"))
            pv.blit(img, ox + (cell - img.w) // 2, oy + (cell - img.h) // 2)
        pv.scaled(k).save(preview_path)
        print(f"Preview: {preview_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
