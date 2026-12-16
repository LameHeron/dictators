#!/usr/bin/env python3
"""Generate the main menu background picture.

A landscape at sunset (the pyramids on the left, the Great Wall running over
the hills on the right) that dissolves, toward the top-left corner, into an old
hand-coloured world map with sea monsters: a sea serpent, a kraken taking a
ship and a spouting whale.

Low-res pixel art in the same DOS-era style as tools/gen_era_art.py (small
palette, 1px black outlines, checker dithering). The game scales it up to cover
the screen with nearest filtering. The menu panel covers the middle
(about x 170..310 at 150% interface scale), so the monsters sit left of it.

Output: assets/ui/menu_background.png (480x270, 16:9).

Usage: tools/gen_menu_art.py [--preview out.png]
"""
from __future__ import annotations

import math
import random
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from gen_sprites import BLACK, ROOT, Canvas, Color, mix, rgb, shade  # noqa: E402

W, H = 480, 270
HORIZON = 150
OUT_FILE = ROOT / "assets" / "ui" / "menu_background.png"

# 4x4 ordered dither thresholds (0..1).
BAYER = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]


def bayer(x: int, y: int) -> float:
    return (BAYER[y % 4][x % 4] + 0.5) / 16.0


# ------------------------------------------------------------------ helpers

def poly(cv: Canvas, pts: list[tuple[float, float]], c: Color, outline: Color | None = BLACK) -> None:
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
    if outline is not None:
        for i in range(len(pts)):
            (x0, y0), (x1, y1) = pts[i], pts[(i + 1) % len(pts)]
            cv.line(int(round(x0)), int(round(y0)), int(round(x1)), int(round(y1)), outline)


def box(cv: Canvas, x: int, y: int, w: int, h: int, fill: Color) -> None:
    """Outlined block with a lit top and a shaded right side."""
    cv.rect(x - 1, y - 1, w + 2, h + 2, BLACK)
    cv.rect(x, y, w, h, fill)
    cv.rect(x, y, w, 1, shade(fill, 0.3))
    cv.rect(x + w - 1, y, 1, h, shade(fill, -0.3))


def ellipse(cv: Canvas, cx: float, cy: float, rx: float, ry: float, c: Color) -> None:
    for y in range(int(cy - ry - 1), int(cy + ry + 2)):
        for x in range(int(cx - rx - 1), int(cx + rx + 2)):
            if ((x + 0.5 - cx) / rx) ** 2 + ((y + 0.5 - cy) / ry) ** 2 <= 1.0:
                cv.set(x, y, c)


def outlined(draw, cv: Canvas, c: Color = BLACK) -> None:
    """Run draw(canvas) on a scratch layer and blit it with a 1px outline."""
    layer = Canvas(cv.w, cv.h)
    draw(layer)
    cv.blit(layer.outline(c), 0, 0)


def ridge(x: float, base: float, amp: float, seed: float) -> float:
    """Height line of a jagged mountain ridge."""
    v = 0.55 * math.sin(x * 0.045 + seed) + 0.3 * math.sin(x * 0.11 + seed * 2.1) \
        + 0.15 * abs(math.sin(x * 0.29 + seed * 0.7))
    return base - amp * v


def palm(cv: Canvas, x: int, base: int, h: int) -> None:
    for k in range(h):
        cv.set(x + (k * k) // (h * 3), base - k, rgb("94602c"))
    tx, ty = x + (h * h) // (h * 3), base - h
    for dx, dy in ((-5, 3), (-4, 0), (4, 0), (5, 3), (0, -2), (-2, -2), (2, -2)):
        cv.line(tx, ty, tx + dx, ty + dy, rgb("30883a"))
    cv.set(tx, ty, rgb("1e5a28"))


def cloud(cv: Canvas, x: int, y: int, w: int, c: Color) -> None:
    for dx, r in ((0, 3), (4, 4.5), (9, 3.5), (w - 4, 3)):
        cv.disc(x + dx, y, r, c)
    cv.rect(x, y, w, 3, c)
    cv.rect(x - 2, y + 3, w + 4, 1, shade(c, -0.25))


# ------------------------------------------------------------------ landscape

def landscape(rng: random.Random) -> Canvas:
    cv = Canvas(W, H)
    # Sunset sky: deep blue, violet, orange, gold, with checker bands.
    stops = [rgb("24307c"), rgb("5a3c8c"), rgb("b45c6c"), rgb("e88848"), rgb("f6c872")]
    bands = 12
    for y in range(HORIZON + 30):
        t = min(1.0, y / HORIZON)
        band = min(bands - 1, int(t * bands))
        frac = t * bands - band

        def at(v: float) -> Color:
            v = min(1.0, max(0.0, v)) * (len(stops) - 1)
            i = min(len(stops) - 2, int(v))
            return mix(stops[i], stops[i + 1], v - i)

        c0, c1 = at(band / (bands - 1)), at((band + 1) / (bands - 1))
        for x in range(W):
            cv.set(x, y, c1 if frac > 0.6 and (x + y) % 2 == 0 else c0)
    # Low sun behind the far mountains.
    sx, sy, r = 330, 128, 15
    cv.disc(sx, sy, r + 3, mix(rgb("f6c872"), rgb("fff0b0"), 0.4))
    cv.disc(sx, sy, r + 1, shade(rgb("f8d860"), -0.15))
    cv.disc(sx, sy, r, rgb("f8d860"))
    cv.disc(sx - 5, sy - 5, 4, rgb("fff4c0"))
    for x, y, w in ((268, 36, 30), (392, 58, 22), (440, 28, 18), (300, 92, 16)):
        cloud(cv, x, y, w, rgb("f0b0a0"))

    # Far hazy mountains on the right half.
    far = rgb("7c6c9c")
    for x in range(180, W):
        k = min(1.0, (x - 180) / 60)
        top = int(ridge(x, HORIZON - 6, 26 * k, 0.8) + (1 - k) * 14)
        for y in range(top, H):
            cv.set(x, y, far)
        cv.set(x, top, shade(far, 0.25))
    # Middle ridge that carries the Great Wall.
    mid = rgb("4c6c54")
    tops: dict[int, int] = {}
    for x in range(200, W):
        k = min(1.0, (x - 200) / 50)
        top = int(ridge(x, HORIZON + 8, 22 * k, 3.4) + (1 - k) * 12)
        tops[x] = top
        for y in range(top, H):
            cv.set(x, y, mid if (x + y) % 7 else shade(mid, -0.15))
        cv.set(x, top, shade(mid, 0.3))
    great_wall(cv, tops, 236, W, 4, 46, rgb("b8a080"))

    # Desert on the left, fading into green land on the right.
    sand, grass = rgb("dcc490"), rgb("5c9c48")
    dunes = rgb("c8a060")
    for x in range(W):
        top = int(HORIZON + 6 + 3 * math.sin(x * 0.07) + 2 * math.sin(x * 0.19 + 1))
        if x > 210:
            continue
        for y in range(top, HORIZON + 22):
            cv.set(x, y, dunes)
        cv.set(x, top, shade(dunes, 0.25))
    ground_top = HORIZON + 18
    for y in range(ground_top, H):
        for x in range(W):
            edge = 236 + 22 * math.sin(y * 0.045) + (y - ground_top) * 0.7
            t = (x - edge) / 12.0 + bayer(x, y) - 0.5
            c = sand if t < 0.5 else grass
            cv.set(x, y, c)
        if y == ground_top:
            for x in range(W):
                if (x // 2) % 2 == 0:
                    cv.set(x, y, shade(cv.get(x, y), 0.2))
    for _ in range(600):
        x, y = rng.randrange(W), rng.randrange(ground_top + 1, H)
        c = cv.get(x, y)
        cv.set(x, y, shade(c, -0.12) if rng.random() < 0.7 else shade(c, 0.2))

    # Near green hill on the right with a big wall section coming down it.
    near = rgb("3c7c34")
    near_tops: dict[int, int] = {}
    for x in range(300, W):
        top = int(176 + 0.0028 * (x - 470) ** 2 - 14 * math.sin((x - 300) * 0.03))
        near_tops[x] = top
        for y in range(top, H):
            cv.set(x, y, near if (x * 3 + y) % 11 else shade(near, -0.2))
        cv.set(x, top, shade(near, 0.3))
    great_wall(cv, near_tops, 318, W, 7, 52, rgb("c8b088"), big=True)
    for x in (306, 330, 352, 400, 452, 470):
        tree(cv, x, (near_tops.get(x, 200)) + 22 + (x % 5) * 3, 6 + x % 3)

    # Pyramids of Giza: lit left face, shaded right face, stone courses.
    for cx, base, hw in ((78, 196, 56), (160, 188, 34), (206, 184, 18)):
        poly(cv, [(cx - hw, base), (cx, base - hw), (cx, base)], rgb("eccc84"), None)
        poly(cv, [(cx, base - hw), (cx + hw, base), (cx, base)], rgb("a87840"), None)
        for k in range(3, hw, 4):
            cv.line(cx - hw + k, base - k, cx - 1, base - k, rgb("c8a060"))
            cv.line(cx + 1, base - k, cx + hw - k, base - k, rgb("8c6030"))
        cv.line(cx - hw, base, cx, base - hw, BLACK)
        cv.line(cx, base - hw, cx + hw, base, BLACK)
        cv.line(cx - hw, base, cx + hw, base, BLACK)
        # Long evening shadow to the right.
        for y in range(base + 1, base + 4):
            for x in range(cx, cx + hw + 14 - (y - base) * 3):
                cv.set(x, y, shade(cv.get(x, y), -0.3))
    # Sphinx in front of the great pyramid.
    sph = rgb("c89c5c")
    box(cv, 124, 200, 22, 5, sph)
    box(cv, 140, 193, 7, 8, sph)
    for k in range(6):
        cv.set(139 + k % 2, 193 + k, rgb("3c5cb0") if k % 2 else rgb("e8c050"))
    cv.set(145, 196, BLACK)

    # The Nile along the bottom, with reeds, palms and a felucca.
    water = rgb("2c5cb0")
    for y in range(240, H):
        for x in range(W):
            edge = 240 + int(3 * math.sin(x * 0.05))
            if y >= edge and x < 312 - (y - 240) * 1.4 + 4 * math.sin(y * 0.4):
                cv.set(x, y, water)
    for _ in range(140):
        x, y = rng.randrange(W), rng.randrange(242, H)
        if cv.get(x, y) == water:
            cv.rect(x, y, 3, 1, rgb("7ca4e0") if rng.random() < 0.4 else shade(water, 0.25))
    for x in range(0, 300, 7):
        y = 240 + int(3 * math.sin(x * 0.05))
        cv.line(x, y, x - 1, y - 3, rgb("6c8c30"))
    for x, b, h in ((14, 236, 18), (30, 230, 14), (214, 234, 16), (232, 238, 13), (262, 230, 15)):
        palm(cv, x, b, h)
    felucca(cv, 120, 258)
    return cv


def tree(cv: Canvas, x: int, base: int, h: int) -> None:
    c = rgb("26683a")
    cv.rect(x, base - 3, 1, 3, rgb("5c3818"))
    cv.disc(x + 0.5, base - 3 - h / 2, h / 2 + 0.5, BLACK)
    cv.disc(x + 0.5, base - 3 - h / 2, h / 2 - 0.5, c)
    cv.set(x - 1, base - 3 - h // 2 - 1, shade(c, 0.35))


def felucca(cv: Canvas, x: int, base: int) -> None:
    poly(cv, [(x, base - 5), (x + 24, base - 5), (x + 20, base), (x + 4, base)], rgb("8c5428"))
    cv.rect(x + 12, base - 26, 1, 21, rgb("3c2410"))
    poly(cv, [(x + 13, base - 26), (x + 13, base - 7), (x + 26, base - 7)], rgb("f4ecd8"))
    cv.line(x + 4, base - 16, x + 24, base - 30, rgb("3c2410"))


def great_wall(cv: Canvas, tops: dict[int, int], x0: int, x1: int, h: int, step: int, stone: Color,
               big: bool = False) -> None:
    """A crenellated wall riding the ridge line, with watchtowers."""
    dark = shade(stone, -0.35)
    ys = {}
    for x in range(x0, x1):
        top = tops.get(x)
        if top is None:
            continue
        y = top + (2 if big else 1)
        ys[x] = y
        cv.rect(x, y - h, 1, h, stone)
        cv.set(x, y - h, shade(stone, 0.3))
        cv.set(x, y - 1, dark)
        if big and x % 3 == 0:
            cv.set(x, y - h // 2, dark)
        if x % 2 == 0:
            cv.set(x, y - h - 1, stone)
            cv.set(x, y - h - 2, BLACK)
        else:
            cv.set(x, y - h - 1, BLACK)
        cv.set(x, y, BLACK)
    # Outline the top where the ridge steps.
    for x in range(x0 + 1, x1):
        if x in ys and x - 1 in ys and abs(ys[x] - ys[x - 1]) > 1:
            lo, hi = sorted((ys[x], ys[x - 1]))
            cv.rect(x, lo - h - 1, 1, hi - lo + 1, BLACK)
    tw, th = (11, 15) if big else (7, 9)
    for tx in range(x0 + step // 2, x1 - 4, step):
        if tx not in ys:
            continue
        by = ys[tx]
        box(cv, tx - tw // 2, by - th, tw, th, stone)
        for k in range(0, tw, 2):
            cv.rect(tx - tw // 2 + k, by - th - 3, 1, 2, stone)
            cv.set(tx - tw // 2 + k, by - th - 4, BLACK)
        cv.rect(tx - 1, by - th + 3, 2, 3 if big else 2, BLACK)
        if big:
            cv.rect(tx - 3, by - 4, 1, 1, BLACK)
            cv.rect(tx + 3, by - 4, 1, 1, BLACK)


# ------------------------------------------------------------------ old map

PAPER = rgb("ead6a2")
PAPER_DARK = rgb("cfae72")
SEA = rgb("c9d0a2")
INK = rgb("5c3c1c")
WAVE = rgb("8e9c74")


def map_mask(x: int, y: int) -> float:
    """1 inside the map corner, 0 in the landscape; a ragged diagonal edge."""
    d = x / 330.0 + y / 185.0
    d += 0.035 * math.sin(x * 0.21) + 0.03 * math.sin(y * 0.33 + x * 0.05)
    return max(0.0, min(1.0, (1.02 - d) / 0.16))


def land_shape(cx: float, cy: float, r: float, seed: int, n: int = 28) -> list[tuple[float, float]]:
    rr = random.Random(seed)
    pts = []
    k = [rr.uniform(0, 6.28) for _ in range(3)]
    for i in range(n):
        a = i / n * 6.283
        v = r * (1 + 0.22 * math.sin(3 * a + k[0]) + 0.14 * math.sin(5 * a + k[1]) + 0.08 * math.sin(9 * a + k[2]))
        pts.append((cx + v * math.cos(a), cy + v * 0.8 * math.sin(a)))
    return pts


def old_map(rng: random.Random) -> Canvas:
    cv = Canvas(W, H)
    cv.rect(0, 0, W, H, SEA)
    # Aged blotches.
    for _ in range(26):
        cx, cy, r = rng.randrange(0, 280), rng.randrange(0, 160), rng.uniform(5, 16)
        for y in range(int(cy - r), int(cy + r)):
            for x in range(int(cx - r), int(cx + r)):
                if (x - cx) ** 2 + (y - cy) ** 2 < r * r and bayer(x, y) < 0.35:
                    cv.set(x, y, shade(cv.get(x, y), -0.07))
    # Rhumb lines from the compass rose.
    ccx, ccy = 118, 90
    for i in range(16):
        a = i / 16 * 6.283
        cv.line(ccx, ccy, int(ccx + 330 * math.cos(a)), int(ccy + 330 * math.sin(a)),
                rgb("a89468") if i % 2 else rgb("b07858"))
    # Lands, coloured by hand like a 16th-century chart.
    lands = [land_shape(34, 26, 30, 7), land_shape(184, 6, 26, 11), land_shape(70, 132, 12, 3),
             land_shape(-6, 120, 22, 5)]
    for pts in lands:
        poly(cv, pts, PAPER, INK)
    for pts in lands:
        # Coast hatching just outside the shore.
        for (x0, y0), (x1, y1) in zip(pts, pts[1:] + pts[:1]):
            mx, my = (x0 + x1) / 2, (y0 + y1) / 2
            cx = sum(p[0] for p in pts) / len(pts)
            cy = sum(p[1] for p in pts) / len(pts)
            dx, dy = mx - cx, my - cy
            n = math.hypot(dx, dy) or 1
            for k in (2, 4):
                cv.set(int(mx + dx / n * k), int(my + dy / n * k), WAVE)
    # Mountains, forests and a castle on land.
    for x, y in ((24, 18), (32, 16), (40, 20), (20, 34), (170, 4), (180, 8), (196, 10)):
        mountain_glyph(cv, x, y)
    for x, y in ((48, 32), (52, 36), (14, 26), (190, 2), (68, 130)):
        cv.disc(x, y, 1.6, rgb("5c8c3c"))
        cv.set(x, y + 2, INK)
    castle_glyph(cv, 44, 22)
    # Wave strokes over the sea.
    for _ in range(170):
        x, y = rng.randrange(0, 300), rng.randrange(0, 170)
        if cv.get(x, y) == SEA and cv.get(x + 4, y) == SEA:
            cv.set(x, y + 1, WAVE)
            cv.set(x + 1, y, WAVE)
            cv.set(x + 2, y + 1, WAVE)
            cv.set(x + 3, y, WAVE)
    compass_rose(cv, ccx, ccy, 15)
    sea_serpent(cv, 70, 48)
    kraken(cv, 30, 98)
    whale(cv, 136, 18)
    galleon(cv, 200, 30, rgb("f4ecd8"))
    # Graduated border on the top and left edges.
    for x in range(W):
        cv.set(x, 0, INK)
        cv.set(x, 4, INK)
        for y in (1, 2, 3):
            cv.set(x, y, INK if (x // 8) % 2 == 0 else PAPER)
    for y in range(H):
        cv.set(0, y, INK)
        cv.set(4, y, INK)
        for x in (1, 2, 3):
            cv.set(x, y, INK if (y // 8) % 2 == 0 else PAPER)
    return cv


def mountain_glyph(cv: Canvas, x: int, y: int) -> None:
    poly(cv, [(x - 4, y + 3), (x, y - 3), (x + 4, y + 3)], rgb("c8a070"), None)
    poly(cv, [(x, y - 3), (x + 4, y + 3), (x, y + 3)], rgb("9c7448"), None)
    cv.line(x - 4, y + 3, x, y - 3, INK)
    cv.line(x, y - 3, x + 4, y + 3, INK)


def castle_glyph(cv: Canvas, x: int, y: int) -> None:
    red = rgb("b0402c")
    cv.rect(x - 4, y - 2, 9, 5, red)
    cv.rect(x - 1, y - 6, 3, 4, red)
    for k in (-4, -2, 0, 2, 4):
        cv.set(x + k, y - 3, red)
    cv.frame(x - 5, y - 3, 11, 7, INK)
    cv.set(x, y - 8, INK)
    cv.set(x + 1, y - 8, rgb("f0d040"))


def compass_rose(cv: Canvas, cx: int, cy: int, r: int) -> None:
    for rad in (r - 3, r - 4):
        for i in range(72):
            a = i / 72 * 6.283
            cv.set(int(round(cx + rad * math.cos(a))), int(round(cy + rad * math.sin(a))), INK)
    # Eight points: long ones on the main winds, alternating halves.
    for i in range(8):
        a = i / 8 * 6.283 - 1.5708
        ln = r if i % 2 == 0 else r * 0.6
        tip = (cx + ln * math.cos(a), cy + ln * math.sin(a))
        lft = (cx + 3 * math.cos(a - 1.5708), cy + 3 * math.sin(a - 1.5708))
        rgt = (cx + 3 * math.cos(a + 1.5708), cy + 3 * math.sin(a + 1.5708))
        dark = rgb("b0402c") if i % 2 == 0 else rgb("3c5c8c")
        poly(cv, [lft, tip, (cx, cy)], PAPER, INK)
        poly(cv, [(cx, cy), tip, rgt], dark, INK)
    cv.disc(cx + 0.5, cy + 0.5, 1.6, rgb("f0d040"))
    # North fleur.
    cv.set(cx, cy - r - 2, INK)
    cv.set(cx - 1, cy - r - 3, INK)
    cv.set(cx + 1, cy - r - 3, INK)


def sea_serpent(cv: Canvas, x0: int, y: int) -> None:
    body, belly, fin = rgb("3c8c5c"), rgb("a8d878"), rgb("c03c2c")

    def draw(layer: Canvas) -> None:
        # Tail curl on the left.
        for i in range(14):
            a = i / 13 * 4.2
            layer.disc(x0 - 2 + 4 * math.cos(a), y - 3 - 4 * math.sin(a), 1.4, body)
        # Three humps above the water.
        for hump in range(3):
            hx = x0 + 6 + hump * 15
            for i in range(13):
                a = i / 12 * math.pi
                layer.disc(hx + 6 - 6 * math.cos(a), y - 8 * math.sin(a), 2.0 - 0.15 * hump * 0, body)
        # Neck rising to the head.
        for i in range(12):
            layer.disc(x0 + 52 + i * 0.6, y - i * 1.4, 2.3, body)
        layer.disc(x0 + 61, y - 18, 3.5, body)
        poly(layer, [(x0 + 62, y - 20), (x0 + 72, y - 19), (x0 + 70, y - 17), (x0 + 63, y - 16)], body, None)
        poly(layer, [(x0 + 62, y - 15), (x0 + 70, y - 13), (x0 + 63, y - 13)], body, None)

    outlined(draw, cv)
    # Belly stripes, fins, eye, tongue.
    for hump in range(3):
        hx = x0 + 6 + hump * 15
        for i in range(2, 11):
            a = i / 12 * math.pi
            cv.set(int(hx + 6 - 6 * math.cos(a)), int(y - 8 * math.sin(a)) + 1, belly)
        for k in (3, 6, 9):
            cv.set(hx + k, y - 11 + abs(k - 6) // 2, fin)
            cv.set(hx + k, y - 12 + abs(k - 6) // 2, BLACK)
    for i in range(4):
        cv.set(x0 + 57 - i, y - 21 - i % 2, fin)
    cv.set(x0 + 63, y - 19, rgb("f0d040"))
    cv.set(x0 + 64, y - 19, BLACK)
    cv.line(x0 + 71, y - 16, x0 + 75, y - 16, fin)
    cv.set(x0 + 76, y - 17, fin)
    cv.set(x0 + 76, y - 15, fin)
    # Water rings where the humps break the surface.
    for hump in range(4):
        hx = x0 + 3 + hump * 15
        cv.line(hx - 2, y + 2, hx + 4, y + 2, WAVE)


def kraken(cv: Canvas, cx: int, cy: int) -> None:
    body = rgb("b04c34")
    spots = rgb("e08c5c")

    # A small ship caught in the tentacles, drawn first so they wrap over it.
    galleon(cv, cx + 24, cy + 4, rgb("e8dcc0"), tilt=True)

    def draw(layer: Canvas) -> None:
        ellipse(layer, cx, cy - 6, 8, 10, body)
        # Tentacles rising out of the sea with curled tips.
        for base_x, height, bend, curl in ((cx - 12, 18, -6, 1), (cx + 10, 22, 8, -1), (cx + 20, 24, 14, -1),
                                           (cx - 4, 8, -10, 1), (cx + 44, 12, -6, 1)):
            pts = []
            for i in range(16):
                t = i / 15
                pts.append((base_x + bend * t * t, cy + 6 - height * t))
            for i, (px, py) in enumerate(pts):
                layer.disc(px, py, 2.2 - i * 0.09, body)
            tx, ty = pts[-1]
            for i in range(8):
                a = i / 7 * 4.5
                layer.disc(tx + curl * 3 * math.sin(a), ty - 3 + 3 * math.cos(a), 1.0, body)

    outlined(draw, cv)
    for dx, dy in ((-4, -10), (3, -12), (-2, -4), (5, -5), (0, -14)):
        cv.set(cx + dx, cy + dy, spots)
    cv.rect(cx - 4, cy - 6, 3, 2, rgb("f8f0c0"))
    cv.rect(cx + 2, cy - 6, 3, 2, rgb("f8f0c0"))
    cv.set(cx - 3, cy - 6, BLACK)
    cv.set(cx + 3, cy - 6, BLACK)
    for x in range(cx - 18, cx + 40, 3):
        cv.set(x, cy + 7 + (x % 2), WAVE)


def galleon(cv: Canvas, x: int, base: int, sail: Color, tilt: bool = False) -> None:
    hull = rgb("7c4820")
    t = 3 if tilt else 0
    poly(cv, [(x, base - 5 - t), (x + 18, base - 5 + t), (x + 15, base + t), (x + 3, base - t)], hull)
    for m, mh in ((5, 13), (11, 15)):
        mx = x + m
        my = base - 5 - t + (m * 2 * t) // 18
        cv.rect(mx, my - mh, 1, mh, rgb("3c2410"))
        poly(cv, [(mx - 4, my - mh + 2), (mx + 4, my - mh + 2), (mx + 5, my - 4), (mx - 5, my - 4)], sail)
        cv.set(mx, my - mh - 1, rgb("c03c2c"))
        cv.set(mx + 1, my - mh - 1, rgb("c03c2c"))


def whale(cv: Canvas, cx: int, cy: int) -> None:
    body = rgb("5c6c94")

    def draw(layer: Canvas) -> None:
        poly(layer, [(cx - 16, cy + 4), (cx - 12, cy - 3), (cx - 2, cy - 7), (cx + 10, cy - 6), (cx + 16, cy - 1),
                     (cx + 17, cy + 4)], body, None)
        # Tail flukes on the left.
        poly(layer, [(cx - 18, cy + 2), (cx - 24, cy - 6), (cx - 20, cy - 4), (cx - 16, cy - 8), (cx - 15, cy + 2)],
             body, None)

    outlined(draw, cv)
    cv.line(cx - 10, cy - 2, cx + 10, cy - 4, shade(body, 0.35))
    cv.set(cx + 11, cy - 2, BLACK)
    cv.line(cx + 12, cy + 2, cx + 16, cy + 2, BLACK)
    # Spout.
    spray = rgb("f4f8ff")
    for i in range(9):
        cv.set(cx + 4, cy - 8 - i, rgb("9cc4ec"))
    for side in (-1, 1):
        for i in range(6):
            cv.set(cx + 4 + side * (1 + i), cy - 17 - int(2.5 * math.sin(i / 5 * 3.0)), spray)
            cv.set(cx + 4 + side * (1 + i), cy - 16 - int(2.5 * math.sin(i / 5 * 3.0)), rgb("9cc4ec"))
    for x in range(cx - 20, cx + 22, 3):
        cv.set(x, cy + 5, WAVE)


# ------------------------------------------------------------------ compose

def compose(seed: int = 1492) -> Canvas:
    rng = random.Random(seed)
    land = landscape(rng)
    chart = old_map(rng)
    out = Canvas(W, H)
    for y in range(H):
        for x in range(W):
            m = map_mask(x, y)
            if m <= 0.0:
                out.set(x, y, land.get(x, y))
                continue
            c = chart.get(x, y)
            # Paper browns toward the fading edge, like an old sheet.
            if m < 0.75 and bayer(x + 1, y + 2) > m + 0.2:
                c = mix(c, PAPER_DARK, 0.55)
            out.set(x, y, c if bayer(x, y) < m else land.get(x, y))
    # A thin dark frame around the whole picture.
    out.frame(0, 0, W, H, BLACK)
    return out


def save(cv: Canvas, path: Path, scale: int = 1) -> None:
    from PIL import Image
    img = Image.new("RGBA", (cv.w, cv.h))
    img.putdata([c for row in cv.px for c in row])
    if scale > 1:
        img = img.resize((cv.w * scale, cv.h * scale), Image.NEAREST)
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path)


def main(argv: list[str]) -> int:
    cv = compose()
    save(cv, OUT_FILE)
    print(f"wrote {OUT_FILE.relative_to(ROOT)}")
    if "--preview" in argv:
        out = Path(argv[argv.index("--preview") + 1])
        save(cv, out, 3)
        print(f"wrote preview {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
