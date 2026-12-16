#!/usr/bin/env python3
"""Generate the era pictures shown on the full-screen "new era" screen.

One landscape per era, low-res pixel art in the same DOS-era style as
tools/gen_sprites.py (small palette, 1px black outlines, dithered sky bands).
The game scales the picture up with nearest filtering.

Output: assets/objects/eras/<id>/scene.png (240x96, the still background) and
scene_<name>.png (moving parts: ships, trains, clouds...), listed in the
folder's sprite.yaml. A file that is not listed there was drawn by hand and is
kept, unless --force is given. How the moving parts move is data: `scene_anim`
in the era's info.yaml, in scene pixels (see assets/objects/eras/README.md).
Smoke, turbine blades, flags, stars and water glints are drawn by the game.

Usage: tools/gen_era_art.py [--force] [--preview out.png]
"""
from __future__ import annotations

import math
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from gen_sprites import BLACK, CLEAR, MARKER, OUT, ROOT, Canvas, Color, generated_files, mix, rgb, shade  # noqa: E402

W, H = 240, 96
# Scenes are drawn in 192-wide coordinates and widened on both sides by OX, so
# the picture fits wide screens without cropping its sky and ground.
OX = 24
NAME = "scene.png"


# ------------------------------------------------------------------ helpers

class Scene(Canvas):
    """The W x H picture, addressed in scene coordinates shifted by OX."""

    def __init__(self) -> None:
        super().__init__(W, H)

    def get(self, x: int, y: int) -> Color:
        return super().get(x + OX, y)

    def set(self, x: int, y: int, c: Color) -> None:
        super().set(x + OX, y, c)


def poly(cv: Canvas, pts: list[tuple[float, float]], c: Color, outline: bool = True) -> None:
    """Fill a polygon (scanline, even-odd) and optionally outline it."""
    ys = [p[1] for p in pts]
    for y in range(int(min(ys)), int(max(ys)) + 1):
        yc = y + 0.5
        xs = []
        for i in range(len(pts)):
            (x0, y0), (x1, y1) = pts[i], pts[(i + 1) % len(pts)]
            if (y0 <= yc < y1) or (y1 <= yc < y0):
                xs.append(x0 + (yc - y0) * (x1 - x0) / (y1 - y0))
        xs.sort()
        for a, b in zip(xs[0::2], xs[1::2]):
            for x in range(int(round(a)), int(round(b))):
                cv.set(x, y, c)
    if outline:
        for i in range(len(pts)):
            (x0, y0), (x1, y1) = pts[i], pts[(i + 1) % len(pts)]
            cv.line(int(round(x0)), int(round(y0)), int(round(x1)), int(round(y1)), BLACK)


def box(cv: Canvas, x: int, y: int, w: int, h: int, fill: Color, light: bool = True) -> None:
    """Outlined block with a lit top and a shaded right side."""
    cv.rect(x - 1, y - 1, w + 2, h + 2, BLACK)
    cv.rect(x, y, w, h, fill)
    if light:
        cv.rect(x, y, w, 1, shade(fill, 0.3))
        cv.rect(x + w - 1, y, 1, h, shade(fill, -0.3))


def sky(cv: Canvas, top: Color, bottom: Color, horizon: int, bands: int = 6) -> None:
    """Banded sky with a checker dither between bands, like 16-color art."""
    for y in range(horizon):
        t = y / max(1, horizon - 1)
        band = min(bands - 1, int(t * bands))
        frac = t * bands - band
        c0 = mix(top, bottom, band / (bands - 1))
        c1 = mix(top, bottom, min(1.0, (band + 1) / (bands - 1)))
        for x in range(-OX, W - OX):
            use_next = frac > 0.66 and (x + y) % 2 == 0
            cv.set(x, y, c1 if use_next else c0)
    # Below the horizon too, so no gap shows where hills dip lower.
    cv.rect(-OX, horizon, W, H - horizon, bottom)


def ground(cv: Canvas, y0: int, c: Color, rng: random.Random, speck: Color | None = None, n: int = 120) -> None:
    cv.rect(-OX, y0, W, H - y0, c)
    for x in range(-OX, W - OX):
        if (x // 2) % 2 == 0:
            cv.set(x, y0, shade(c, 0.2))
    if speck:
        for _ in range(n):
            cv.set(rng.randrange(-OX, W - OX), rng.randrange(y0 + 1, H), speck)


def hills(cv: Canvas, base: int, amp: float, freq: float, phase: float, c: Color, edge: bool = True) -> None:
    for x in range(-OX, W - OX):
        top = int(base - amp * (0.6 * math.sin(x * freq + phase) + 0.4 * math.sin(x * freq * 2.3 + phase * 1.7)))
        for y in range(top, H):
            cv.set(x, y, c)
        if edge:
            cv.set(x, top, shade(c, 0.25))


def sun(cv: Canvas, cx: int, cy: int, r: int, c: Color) -> None:
    cv.disc(cx, cy, r + 1, shade(c, -0.2))
    cv.disc(cx, cy, r, c)
    cv.disc(cx - r // 3, cy - r // 3, max(1, r // 3), shade(c, 0.5))


def stars(cv: Canvas, rng: random.Random, n: int, y_max: int) -> None:
    for _ in range(n):
        x, y = rng.randrange(-OX, W - OX), rng.randrange(y_max)
        cv.set(x, y, rgb("ffffff") if rng.random() < 0.3 else rgb("a0a0d0"))


def water(cv: Canvas, x0: int, y0: int, w: int, h: int, c: Color, rng: random.Random) -> None:
    cv.rect(x0, y0, w, h, c)
    for _ in range(w * h // 18):
        x, y = rng.randrange(x0, x0 + w), rng.randrange(y0, y0 + h)
        cv.rect(x, y, 3, 1, shade(c, 0.3))


def cloud(cv: Canvas, x: int, y: int, w: int, c: Color = rgb("f0f0f0")) -> None:
    for i, (dx, r) in enumerate(((0, 3), (4, 4), (9, 3), (w - 4, 3))):
        cv.disc(x + dx, y, r, c)
    cv.rect(x, y, w, 3, c)
    cv.rect(x - 2, y + 3, w + 4, 1, shade(c, -0.25))


def smoke(cv: Canvas, x: int, y: int, n: int, rng: random.Random, c: Color = rgb("a0a0a0")) -> None:
    for i in range(n):
        cv.disc(x + i * 2 + rng.randint(-1, 1), y - i * 3, 1.5 + i * 0.45, shade(c, 0.05 * i))


def tree(cv: Canvas, x: int, base: int, h: int, c: Color = rgb("30883a")) -> None:
    cv.rect(x, base - 3, 1, 3, rgb("5c3818"))
    cv.disc(x + 0.5, base - 3 - h / 2, h / 2 + 0.5, BLACK)
    cv.disc(x + 0.5, base - 3 - h / 2, h / 2 - 0.5, c)
    cv.set(x - 1, base - 3 - h // 2 - 1, shade(c, 0.35))


def cypress(cv: Canvas, x: int, base: int, h: int) -> None:
    c = rgb("1e5a28")
    poly(cv, [(x - 2, base), (x, base - h), (x + 2, base)], c)


def palm(cv: Canvas, x: int, base: int, h: int) -> None:
    for k in range(h):
        cv.set(x + (k * k) // (h * 3), base - k, rgb("94602c"))
    tx, ty = x + (h * h) // (h * 3), base - h
    for dx, dy in ((-4, 2), (-3, 0), (3, 0), (4, 2), (0, -2), (-2, -1), (2, -1)):
        cv.line(tx, ty, tx + dx, ty + dy, rgb("30883a"))


def house(cv: Canvas, x: int, base: int, w: int, h: int, wall: Color, roof: Color) -> None:
    box(cv, x, base - h, w, h, wall)
    rh = w // 2 + 1
    poly(cv, [(x - 1, base - h), (x + w / 2, base - h - rh + 1), (x + w + 1, base - h)], roof)
    cv.set(x + w // 2, base - 2, rgb("3c2410"))
    cv.set(x + w // 2, base - 1, rgb("3c2410"))


def windows(cv: Canvas, x: int, y: int, w: int, h: int, c: Color, sx: int = 2, sy: int = 3, rng: random.Random | None = None,
            off: Color | None = None) -> None:
    for yy in range(y, y + h, sy):
        for xx in range(x, x + w, sx):
            lit = rng is None or rng.random() < 0.7
            cv.set(xx, yy, c if lit else (off or c))


def ship_sail(cv: Canvas, x: int, base: int, w: int, masts: int, sail: Color = rgb("f0e8d0")) -> None:
    poly(cv, [(x, base - 4), (x + w, base - 4), (x + w - 3, base), (x + 3, base)], rgb("6c4020"))
    for m in range(masts):
        mx = x + (m + 1) * w // (masts + 1)
        cv.rect(mx, base - 4 - 14, 1, 14, rgb("3c2410"))
        poly(cv, [(mx - 4, base - 16), (mx + 4, base - 16), (mx + 5, base - 8), (mx - 5, base - 8)], sail)


# ------------------------------------------------------------------ sprites

# Moving parts of the current scene: name -> canvas, saved as scene_<name>.png.
# The game draws them over scene.png as the era's `scene_anim` in info.yaml says
# (smoke, turbine blades and flags are drawn by the game itself).
SPR: dict[str, Canvas] = {}


def sprite(name: str, w: int, h: int) -> Canvas:
    SPR[name] = Canvas(w, h)
    return SPR[name]


def cloud_sprite(name: str, w: int) -> None:
    cv = sprite(name, w + 8, 10)
    cloud(cv, 4, 4, w)


def ship_sprite(name: str, w: int, masts: int) -> None:
    cv = sprite(name, w + 4, 22)
    ship_sail(cv, 2, 21, w, masts)


# ------------------------------------------------------------------ scenes

def s_ancient(rng: random.Random) -> Canvas:
    cv = Scene()
    sky(cv, rgb("3c64c8"), rgb("f4c878"), 64)
    sun(cv, 150, 22, 9, rgb("f8e060"))
    hills(cv, 66, 3, 0.05, 1.0, rgb("c8a060"), True)
    ground(cv, 72, rgb("dcc490"), rng, rgb("c4a870"), 160)
    # Pyramids: lit left face, dark right face.
    for cx, base, hw in ((60, 76, 30), (104, 74, 18), (128, 75, 11)):
        poly(cv, [(cx - hw, base), (cx, base - hw), (cx, base)], rgb("e8c880"))
        poly(cv, [(cx, base - hw), (cx + hw, base), (cx, base)], rgb("a87c40"))
        for k in range(2, hw, 3):
            cv.line(cx - hw + k, base - k, cx + hw - k, base - k, shade(rgb("c8a060"), -0.1))
        cv.line(cx - hw, base, cx, base - hw, BLACK)
        cv.line(cx, base - hw, cx + hw, base, BLACK)
    # Ziggurat far right.
    for i, w in enumerate((26, 20, 14, 8)):
        box(cv, 168 - w // 2, 74 - (i + 1) * 5, w, 5, rgb("b08850"))
    for x in (14, 24, 152, 184):
        palm(cv, x, 84 + (x % 7), 12)
    # Nile strip; a reed boat sails on it.
    water(cv, -OX, 88, W, 8, rgb("2c64b8"), rng)
    boat = sprite("boat", 18, 12)
    poly(boat, [(1, 8), (17, 8), (14, 11), (4, 11)], rgb("c8a050"))
    boat.rect(8, 1, 1, 7, rgb("5c3818"))
    poly(boat, [(4, 1), (8, 1), (8, 7), (3, 7)], rgb("f0e8d0"))
    cloud_sprite("cloud", 16)
    return cv


def s_classical(rng: random.Random) -> Canvas:
    cv = Scene()
    sky(cv, rgb("2c64c8"), rgb("a8d8f8"), 72)
    sun(cv, 30, 18, 7, rgb("f8f0a0"))
    cloud_sprite("cloud", 20)
    water(cv, 120, 58, 72 + OX, 38, rgb("2c5cb8"), rng)
    hills(cv, 70, 10, 0.035, 0.0, rgb("7c9840"), True)
    for x in range(120, W - OX):
        for y in range(58, 96):
            if cv.get(x, y) == rgb("7c9840") and x > 128 + (y - 58) * 0.8:
                cv.set(x, y, rgb("2c5cb8"))
    # Temple on the acropolis.
    tx, base = 34, 62
    box(cv, tx - 4, base, 64, 4, rgb("e4dcc8"))
    box(cv, tx - 2, base - 3, 60, 3, rgb("ece4d0"))
    for i in range(9):
        box(cv, tx + i * 7, base - 22, 3, 19, rgb("f4ecdc"))
    box(cv, tx - 2, base - 26, 60, 4, rgb("e4dcc8"))
    poly(cv, [(tx - 3, base - 27), (tx + 28, base - 38), (tx + 58, base - 27)], rgb("ece4d0"))
    for x in (12, 18, 104, 110):
        cypress(cv, x, 78 - (x % 5), 16)
    # Trireme with oars (moves).
    tr = sprite("trireme", 32, 24)
    x, b = 2, 19
    poly(tr, [(x, b - 4), (x + 28, b - 4), (x + 24, b), (x + 3, b)], rgb("8c5428"))
    for k in range(6):
        tr.line(x + 4 + k * 4, b - 1, x + 2 + k * 4, b + 3, rgb("5c3818"))
    tr.rect(x + 14, b - 18, 1, 14, rgb("3c2410"))
    poly(tr, [(x + 9, b - 17), (x + 20, b - 17), (x + 20, b - 8), (x + 9, b - 8)], rgb("e8d8b8"))
    tr.rect(x + 9, b - 13, 11, 1, rgb("c42424"))
    return cv


def s_medieval(rng: random.Random) -> Canvas:
    cv = Scene()
    sky(cv, rgb("4c6cc0"), rgb("c8d8f0"), 60)
    cloud_sprite("cloud", 22)
    cloud_sprite("cloud_small", 16)
    hills(cv, 58, 8, 0.04, 2.0, rgb("4c8c3c"), True)
    ground(cv, 78, rgb("3c7c30"), rng, rgb("2c6420"), 120)
    # Castle: curtain wall with crenellations, two towers and a keep.
    stone, dark = rgb("a8a8a0"), rgb("787870")
    cx, base = 96, 74
    box(cv, cx - 40, base - 18, 80, 18, stone)
    for x in range(cx - 40, cx + 40, 4):
        box(cv, x, base - 21, 2, 2, stone, False)
    box(cv, cx - 12, base - 38, 24, 20, dark)
    for x in range(cx - 12, cx + 12, 4):
        box(cv, x, base - 41, 2, 2, dark, False)
    for tx in (cx - 46, cx + 36):
        box(cv, tx, base - 30, 10, 30, stone)
        poly(cv, [(tx - 2, base - 30), (tx + 5, base - 42), (tx + 12, base - 30)], rgb("2c4cc4"))
        cv.rect(tx + 4, base - 22, 2, 3, BLACK)
    # Gate; flag poles (the flags wave in the game).
    box(cv, cx - 5, base - 10, 10, 10, rgb("3c2410"))
    for k in range(cx - 4, cx + 5, 2):
        cv.rect(k, base - 10, 1, 10, rgb("5c3818"))
    for fx in (cx - 41, cx + 41, cx):
        top = base - 50 if fx == cx else base - 48
        cv.rect(fx, top, 1, 8, BLACK)
    for hx in (-18, 10, 24, 160, 174, 202):
        house(cv, hx, 88, 8, 6, rgb("e4d4b0"), rgb("8c5428"))
    for x in (-6, 40, 150, 186, 212):
        tree(cv, x, 92, 8)
    return cv


def s_renaissance(rng: random.Random) -> Canvas:
    cv = Scene()
    sky(cv, rgb("5078c8"), rgb("f8d8a8"), 64)
    sun(cv, 168, 24, 6, rgb("f8e8a0"))
    cloud_sprite("cloud", 18)
    hills(cv, 60, 6, 0.03, 0.5, rgb("6c8c48"), True)
    ground(cv, 72, rgb("c8a878"), rng)
    water(cv, -OX, 82, W, 14, rgb("2c64b0"), rng)
    # Town of red roofs.
    for i, hx in enumerate(range(2 - 2 * 12, 190 + 2 * 12, 12)):
        h = 8 + (i * 5) % 7
        house(cv, hx, 78, 10, h, rgb("e8d0a0") if i % 2 else rgb("d8b888"), rgb("b83820"))
    # The dome.
    cx, base = 80, 66
    box(cv, cx - 18, base - 10, 36, 12, rgb("e8dcc0"))
    box(cv, cx - 12, base - 16, 24, 6, rgb("e8dcc0"))
    for y in range(18):
        r = math.sqrt(max(0.0, 1 - (y / 18) ** 2)) * 13
        cv.rect(int(cx - r) - 1, base - 16 - y, int(2 * r) + 2, 1, BLACK)
        cv.rect(int(cx - r), base - 16 - y, int(2 * r), 1, rgb("c85830") if y % 4 else rgb("a04020"))
    for k in (-8, -3, 3, 8):
        cv.line(cx + k, base - 17, cx + k // 2, base - 32, rgb("f0e8d8"))
    box(cv, cx - 2, base - 38, 4, 5, rgb("f0e8d8"))
    cv.rect(cx, base - 42, 1, 4, rgb("f4d444"))
    # Campanile.
    box(cv, cx + 26, base - 34, 7, 36, rgb("e8dcc0"))
    windows(cv, cx + 28, base - 30, 4, 28, rgb("3c64a0"), 2, 6)
    poly(cv, [(cx + 25, base - 34), (cx + 29.5, base - 40), (cx + 34, base - 34)], rgb("b83820"))
    ship_sprite("ship", 30, 3)
    return cv


def s_industrial(rng: random.Random) -> Canvas:
    cv = Scene()
    sky(cv, rgb("6c6c78"), rgb("d8b890"), 64)
    sun(cv, 40, 26, 8, rgb("e8a060"))
    hills(cv, 64, 4, 0.05, 1.5, rgb("6c6c60"), True)
    ground(cv, 76, rgb("5c5448"), rng, rgb("4a4238"), 100)
    brick = rgb("a04c30")
    # Factory halls with saw-tooth roofs.
    for fx, fw, fh in ((70, 60, 20), (132, 44, 16)):
        box(cv, fx, 76 - fh, fw, fh, brick)
        for k in range(fx, fx + fw - 6, 8):
            poly(cv, [(k, 76 - fh), (k + 8, 76 - fh - 6), (k + 8, 76 - fh)], rgb("5c5c60"))
        windows(cv, fx + 3, 76 - fh + 4, fw - 6, fh - 8, rgb("f4d444"), 4, 5)
    # Chimneys (their smoke is animated).
    for chx, chh in ((80, 44), (98, 52), (120, 40), (150, 34)):
        box(cv, chx, 76 - chh, 5, chh - 20, rgb("8c3c28"))
        cv.rect(chx, 76 - chh + 3, 5, 1, rgb("e4d4b0"))
    # Railway; the steam train runs on it.
    cv.rect(-OX, 86, W, 1, rgb("3c2c20"))
    for x in range(-OX, W - OX, 4):
        cv.rect(x, 87, 2, 1, rgb("6c4020"))
    cv.rect(-OX, 85, W, 1, rgb("a0a0a0"))
    tr = sprite("train", 66, 18)
    tx, oy = 1, -69
    box(tr, tx, 76 + oy, 22, 8, rgb("2c2c34"))
    box(tr, tx + 14, 70 + oy, 8, 6, rgb("2c2c34"))
    box(tr, tx + 2, 71 + oy, 3, 5, rgb("2c2c34"))
    tr.rect(tx, 80 + oy, 22, 1, rgb("c42424"))
    for wx in (tx + 3, tx + 10, tx + 17):
        tr.disc(wx, 85 + oy, 2.5, BLACK)
        tr.disc(wx, 85 + oy, 1.5, rgb("848484"))
    for k in range(2):
        ox = tx + 25 + k * 20
        box(tr, ox, 77 + oy, 17, 7, rgb("6c4020"))
        tr.rect(ox - 2, 81 + oy, 2, 1, BLACK)
        for wx in (ox + 3, ox + 13):
            tr.disc(wx, 85 + oy, 2, BLACK)
    return cv


def s_modern(rng: random.Random) -> Canvas:
    cv = Scene()
    sky(cv, rgb("3c7cd8"), rgb("c0e0f8"), 70)
    cloud_sprite("cloud", 18)
    cloud_sprite("cloud_big", 22)
    ground(cv, 80, rgb("4c4c50"), rng)
    # Skyline: art-deco towers.
    xs = -OX
    i = 0
    while xs < W - OX:
        w = 10 + (i * 7) % 9
        h = 24 + (i * 13) % 30
        if i == 8:
            w, h = 14, 64
        col = [rgb("b0a898"), rgb("c8bca8"), rgb("989088")][i % 3]
        box(cv, xs, 80 - h, w, h, col)
        windows(cv, xs + 2, 80 - h + 3, w - 3, h - 5, rgb("4c6c98"), 2, 3)
        if i == 8:
            poly(cv, [(xs + 1, 80 - h), (xs + 7, 80 - h - 14), (xs + 13, 80 - h)], rgb("d8d0c0"))
            cv.rect(xs + 7, 80 - h - 22, 1, 8, BLACK)
        xs += w + 3
        i += 1
    # Road; cars drive on it.
    cv.rect(-OX, 86, W, 6, rgb("2c2c30"))
    for x in range(-OX, W - OX, 8):
        cv.rect(x, 89, 4, 1, rgb("f4d444"))
    for name, col in (("car_red", rgb("c42424")), ("car_blue", rgb("2c4cc4")), ("car_green", rgb("30883a"))):
        car = sprite(name, 16, 10)
        box(car, 2, 4, 12, 3, col)
        box(car, 5, 2, 6, 2, col)
        car.set(6, 2, rgb("c0e0f8"))
        car.disc(4, 8, 1.5, BLACK)
        car.disc(12, 8, 1.5, BLACK)
    # A propeller plane.
    pl = sprite("plane", 26, 14)
    px, py = 3, 5
    box(pl, px, py, 18, 3, rgb("98a0a8"))
    box(pl, px + 6, py - 3, 3, 9, rgb("787f88"))
    box(pl, px - 2, py - 3, 2, 4, rgb("787f88"))
    pl.rect(px + 19, py - 2, 1, 7, BLACK)
    return cv


def s_atomic(rng: random.Random) -> Canvas:
    cv = Scene()
    sky(cv, rgb("2c4c90"), rgb("f0a868"), 68)
    sun(cv, 30, 46, 10, rgb("f8c860"))
    hills(cv, 66, 5, 0.04, 3.0, rgb("586c48"), True)
    ground(cv, 78, rgb("5c6c48"), rng, rgb("4c5c3c"), 100)
    # Cooling towers (their steam is animated).
    for tx, tw, th in ((54, 26, 34), (86, 22, 28)):
        pts = []
        for k in range(th + 1):
            t = k / th
            r = tw / 2 * (0.72 + 0.28 * (2 * t - 1) ** 2)
            pts.append((tx + tw / 2 - r, 78 - k))
        right = [(2 * tx + tw - x, y) for x, y in reversed(pts)]
        poly(cv, pts + right, rgb("c8c4bc"))
        cv.rect(tx + 3, 78 - th // 3, tw - 6, 1, rgb("a8a49c"))
    # Reactor dome.
    box(cv, 116, 64, 20, 14, rgb("b0b0b0"))
    cv.disc(126, 64, 10, BLACK)
    cv.disc(126, 64, 9, rgb("d0d0d0"))
    cv.rect(116, 64, 20, 1, BLACK)
    # Rocket on its pad.
    rx = 164
    box(cv, rx - 8, 74, 22, 4, rgb("787878"))
    box(cv, rx - 6, 30, 2, 44, rgb("c42424"))
    for k in range(32, 74, 4):
        cv.rect(rx - 6, k, 2, 1, rgb("f4d444"))
    box(cv, rx, 34, 6, 40, rgb("f0f0f0"))
    poly(cv, [(rx - 1, 34), (rx + 3, 24), (rx + 7, 34)], rgb("f0f0f0"))
    poly(cv, [(rx - 1, 74), (rx - 4, 76), (rx - 1, 66)], rgb("c42424"))
    poly(cv, [(rx + 7, 74), (rx + 10, 76), (rx + 7, 66)], rgb("c42424"))
    cv.rect(rx, 50, 6, 1, BLACK)
    # Jet (flies with a contrail).
    jet = sprite("jet", 18, 10)
    poly(jet, [(1, 5), (15, 6), (1, 8)], rgb("98a0a8"))
    poly(jet, [(5, 6), (9, 1), (10, 6)], rgb("787f88"))
    return cv


def s_information(rng: random.Random) -> Canvas:
    cv = Scene()
    sky(cv, rgb("1c1c50"), rgb("c058a0"), 70)
    stars(cv, rng, 40, 30)
    cv.disc(150, 16, 6, rgb("e8e8f0"))
    cv.disc(153, 14, 6, rgb("1c1c50"))
    sat = sprite("satellite", 28, 8)
    box(sat, 12, 2, 4, 4, rgb("c8c8c8"))
    box(sat, 2, 3, 8, 2, rgb("2c4cc4"))
    box(sat, 18, 3, 8, 2, rgb("2c4cc4"))
    hills(cv, 70, 4, 0.03, 0.2, rgb("2c3c4c"), False)
    # Wind turbine towers (the blades turn in the game).
    for wx in (14, 30, 180):
        cv.rect(wx, 50, 1, 22, rgb("e0e0e0"))
        cv.rect(wx - 1, 49, 3, 2, rgb("c0c0c0"))
    # Glass towers with lit windows.
    for tx, tw, th, col in ((44, 14, 50, rgb("3c5c88")), (60, 18, 70, rgb("2c4c78")), (82, 12, 44, rgb("4c6c98")),
                            (98, 20, 60, rgb("34547c")), (122, 14, 38, rgb("3c5c88")), (140, 22, 54, rgb("2c4c78"))):
        box(cv, tx, 84 - th, tw, th, col)
        windows(cv, tx + 2, 84 - th + 3, tw - 3, th - 4, rgb("f8e890"), 3, 3, rng, shade(col, -0.2))
    cv.rect(70, 84 - 70 - 12, 1, 12, rgb("c8c8c8"))
    # Dish antenna.
    cv.disc(170, 76, 7, BLACK)
    cv.disc(170, 76, 6, rgb("e0e0e0"))
    for x in range(162, 179):
        for y in range(77, 84):
            cv.set(x, y, rgb("2c3c4c"))
    cv.rect(169, 76, 2, 8, rgb("a0a0a0"))
    ground(cv, 84, rgb("20202c"), rng)
    for x in range(-OX, W - OX, 6):
        cv.rect(x, 90, 3, 1, rgb("f8e890"))
    return cv


def s_future(rng: random.Random) -> Canvas:
    cv = Scene()
    sky(cv, rgb("080818"), rgb("3c2c70"), 70)
    stars(cv, rng, 60, 64)
    # A ringed planet.
    cv.disc(40, 24, 13, BLACK)
    cv.disc(40, 24, 12, rgb("d88850"))
    for y in range(13, 36, 4):
        cv.rect(29, y, 22, 1, rgb("b86830"))
    cv.line(18, 30, 62, 18, rgb("e8d0a0"))
    cv.line(18, 31, 62, 19, rgb("c8a870"))
    # Space elevator to orbit; its car rides up and down.
    cv.rect(120, 0, 1, 74, rgb("b0e0ff"))
    box(cv, 114, 4, 13, 3, rgb("c8c8d8"))
    car = sprite("lift_car", 9, 6)
    box(car, 1, 1, 7, 4, rgb("f0f0f0"))
    car.rect(4, 0, 1, 6, rgb("b0e0ff"))
    ground(cv, 78, rgb("3c3c58"), rng)
    # Domes and an arcology.
    for dx, r in ((24, 12), (64, 16), (170, 14)):
        cv.disc(dx, 78, r + 1, BLACK)
        cv.disc(dx, 78, r, rgb("80c8e8"))
        cv.disc(dx - r / 3, 78 - r / 2, r / 4, rgb("d0f0ff"))
        for k in range(dx - r + 3, dx + r - 2, 5):
            tree(cv, k, 78, 4, rgb("40c060"))
    poly(cv, [(96, 78), (110, 34), (130, 34), (144, 78)], rgb("707890"))
    for y in range(38, 78, 4):
        for x in range(100, 140, 3):
            if cv.get(x, y) == rgb("707890"):
                cv.set(x, y, rgb("f8e890") if rng.random() < 0.7 else rgb("b0f0ff"))
    cv.rect(-OX, 78, W, 1, rgb("80c8e8"))
    for x in range(-OX, W - OX, 10):
        cv.rect(x, 86, 5, 1, rgb("b0f0ff"))
    return cv


SCENES = {
    "ancient": s_ancient, "classical": s_classical, "medieval": s_medieval, "renaissance": s_renaissance,
    "industrial": s_industrial, "modern": s_modern, "atomic": s_atomic, "information": s_information,
    "future": s_future,
}


def frame(cv: Canvas) -> Canvas:
    cv.frame(-OX, 0, W, H, BLACK)
    return cv


def main(argv: list[str]) -> int:
    force = "--force" in argv
    folder_root = OUT / "eras"
    made: list[tuple[str, Canvas]] = []
    for era, fn in SCENES.items():
        folder = folder_root / era
        if not (folder / "info.yaml").exists():
            raise SystemExit(f"missing era {folder.relative_to(ROOT)}")
        SPR.clear()
        img = frame(fn(random.Random(era)))
        made.append((era, img))
        files = {NAME: img}
        files.update({f"scene_{k}.png": v for k, v in SPR.items()})
        written: list[str] = []
        for name, cv in files.items():
            path = folder / name
            if path.exists() and not force and name not in generated_files(folder):
                print(f"kept hand-drawn {path.relative_to(ROOT)}")
                continue
            cv.save(path)
            written.append(name)
        if written:
            (folder / MARKER).write_text(
                "# Written by tools/gen_era_art.py. Files listed here are regenerated;\n"
                "# remove a name to keep a hand-drawn replacement.\n"
                "generator: tools/gen_era_art.py\nfiles:\n" + "".join(f"  - {n}\n" for n in sorted(written)),
                encoding="utf-8")
    if "--preview" in argv:
        out = Path(argv[argv.index("--preview") + 1])
        sheet = Canvas(W * 3 + 8, H * 3 + 8, rgb("202020"))
        for i, (_, img) in enumerate(made):
            sheet.blit(img, 2 + (i % 3) * (W + 2), 2 + (i // 3) * (H + 2))
        sheet.scaled(2).save(out)
    print(f"era scenes: {len(made)}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
