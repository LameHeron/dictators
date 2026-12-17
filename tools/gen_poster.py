#!/usr/bin/env python3
"""Generate the 2:3 cover (poster) for game launchers and stores.

Pixel art built from the game's own pictures: the sunset with the Great Wall
from the main menu background (assets/ui/menu_background.png, right part) with
extra sky above it, three dictators standing on the hill in full height (drawn
at half resolution, 2x pixels), shaking hands and laughing: one with a pipe, one
with a burger. The title in a blocky DOS-era font on top and a short line at
the bottom. Drawn at 200x300 and scaled up with nearest filtering, like the
game does.

Output: launchplay/media/poster.jpg (800x1200, JPEG).

Usage: tools/gen_poster.py [--out path] [--scale N]
"""
from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
MENU = ROOT / "assets" / "ui" / "menu_background.png"
OUT = ROOT / "launchplay" / "media" / "poster.jpg"

W, H = 200, 300
BLACK = (16, 12, 20)
GOLD = (240, 196, 64)
GOLD_LIGHT = (255, 236, 140)
GOLD_DARK = (176, 112, 24)
RED_DARK = (96, 16, 16)
CREAM = (250, 236, 200)

# 5x7 glyphs, enough for the title and the bottom line.
FONT = {
    "A": ["01110", "10001", "10001", "11111", "10001", "10001", "10001"],
    "B": ["11110", "10001", "10001", "11110", "10001", "10001", "11110"],
    "C": ["01111", "10000", "10000", "10000", "10000", "10000", "01111"],
    "D": ["11110", "10001", "10001", "10001", "10001", "10001", "11110"],
    "E": ["11111", "10000", "10000", "11110", "10000", "10000", "11111"],
    "I": ["11111", "00100", "00100", "00100", "00100", "00100", "11111"],
    "L": ["10000", "10000", "10000", "10000", "10000", "10000", "11111"],
    "M": ["10001", "11011", "10101", "10101", "10001", "10001", "10001"],
    "N": ["10001", "11001", "10101", "10011", "10001", "10001", "10001"],
    "O": ["01110", "10001", "10001", "10001", "10001", "10001", "01110"],
    "P": ["11110", "10001", "10001", "11110", "10000", "10000", "10000"],
    "R": ["11110", "10001", "10001", "11110", "10100", "10010", "10001"],
    "S": ["01111", "10000", "10000", "01110", "00001", "00001", "11110"],
    "T": ["11111", "00100", "00100", "00100", "00100", "00100", "00100"],
    "U": ["10001", "10001", "10001", "10001", "10001", "10001", "01110"],
    "Y": ["10001", "10001", "01010", "00100", "00100", "00100", "00100"],
    " ": ["00000"] * 7,
}


def text_width(text: str, scale: int) -> int:
    return len(text) * 6 * scale - scale


def draw_text(img: Image.Image, text: str, x0: int, y0: int, scale: int,
              fill, light, dark) -> None:
    """Letters with a 1px black outline, a lit top row and a dark bottom row."""
    px = img.load()
    cells = set()
    for i, ch in enumerate(text):
        glyph = FONT[ch]
        for gy, row in enumerate(glyph):
            for gx, bit in enumerate(row):
                if bit == "1":
                    for sy in range(scale):
                        for sx in range(scale):
                            cells.add((x0 + (i * 6 + gx) * scale + sx, y0 + gy * scale + sy))
    # Outline and a drop shadow one pixel down-right.
    for x, y in cells:
        for dx in (-1, 0, 1, 2):
            for dy in (-1, 0, 1, 2):
                p = (x + dx, y + dy)
                if p not in cells and 0 <= p[0] < W and 0 <= p[1] < H:
                    px[p] = BLACK
    for x, y in cells:
        top = (x, y - 1) not in cells
        bottom = (x, y + 1) not in cells
        px[x, y] = light if top else dark if bottom else fill


def sky_color(y: int, top, bottom, height: int):
    t = y / max(1, height - 1)
    return tuple(round(a + (b - a) * t) for a, b in zip(top, bottom))


# ------------------------------------------------------------------ dictators
# Drawn on a 100x150 layer (half the poster), so every pixel is 2x2 on it.
LW, LH = 100, 150
FEET = 135


class Layer:
    def __init__(self) -> None:
        self.px: dict[tuple[int, int], tuple[int, int, int]] = {}

    def set(self, x: int, y: int, c) -> None:
        if 0 <= x < LW and 0 <= y < LH:
            self.px[(x, y)] = c

    def rect(self, x0: int, y0: int, x1: int, y1: int, c) -> None:
        for y in range(y0, y1 + 1):
            for x in range(x0, x1 + 1):
                self.set(x, y, c)

    def ellipse(self, cx: float, cy: float, rx: float, ry: float, c) -> None:
        for y in range(int(cy - ry) - 1, int(cy + ry) + 2):
            for x in range(int(cx - rx) - 1, int(cx + rx) + 2):
                if ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1.0:
                    self.set(x, y, c)

    def line(self, x0: int, y0: int, x1: int, y1: int, w: int, c) -> None:
        n = max(abs(x1 - x0), abs(y1 - y0), 1)
        for i in range(n + 1):
            x = round(x0 + (x1 - x0) * i / n)
            y = round(y0 + (y1 - y0) * i / n)
            self.rect(x - w // 2, y - w // 2, x - w // 2 + w - 1, y - w // 2 + w - 1, c)

    def outlined(self) -> "Layer":
        out = Layer()
        for (x, y) in self.px:
            for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                if (x + dx, y + dy) not in self.px:
                    out.set(x + dx, y + dy, BLACK)
        out.px.update(self.px)
        return out


def shade(c, k: float):
    return tuple(max(0, min(255, round(v * k))) for v in c)


SKIN = [(240, 188, 140), (214, 150, 104), (250, 208, 164)]
MOUTH = (120, 20, 24)
TEETH = (255, 250, 240)
TONGUE = (232, 96, 104)
BLUSH = (236, 120, 110)
BOOT = (28, 24, 28)
GOLD_P = (248, 204, 72)
RED_P = (200, 32, 32)


def draw_figure(L: Layer, A: Layer, cx: int, *, jacket, trousers, skin, cap: str, cap_color,
                eyes: str, moustache: bool, belly: bool, medals: int, sash=None,
                left_arm: str, right_arm: str, shake_left: int = 0, shake_right: int = 0) -> None:
    F = FEET
    hy = F - 56  # head centre
    dark = shade(jacket, 0.72)
    # Legs and boots, a general's stripe on the trousers.
    L.rect(cx - 7, F - 22, cx - 1, F - 5, trousers)
    L.rect(cx + 1, F - 22, cx + 7, F - 5, trousers)
    L.rect(cx, F - 22, cx, F - 12, shade(trousers, 0.7))
    for x in (cx - 7, cx + 7):
        L.rect(x, F - 22, x, F - 6, RED_P)
    L.rect(cx - 8, F - 5, cx - 1, F - 1, BOOT)
    L.rect(cx + 1, F - 5, cx + 8, F - 1, BOOT)
    L.set(cx - 6, F - 4, (90, 90, 100))
    L.set(cx + 3, F - 4, (90, 90, 100))
    # Jacket (a round belly for the burger lover).
    L.rect(cx - 8, F - 47, cx + 8, F - 20, jacket)
    if belly:
        L.ellipse(cx, F - 31, 11, 11, jacket)
        L.ellipse(cx + 1, F - 30, 9, 8, shade(jacket, 1.08))
    L.rect(cx - 8, F - 21, cx + 8, F - 20, dark)
    # Belt and buckle.
    by = F - 28
    bw = 10 if belly else 8
    L.rect(cx - bw, by, cx + bw, by + 1, (70, 40, 20))
    L.rect(cx - 1, by, cx + 1, by + 1, GOLD_P)
    # Buttons, collar, epaulettes.
    for y in range(F - 44, F - 21, 4):
        if y not in (by, by + 1):
            L.set(cx, y, GOLD_P)
    L.rect(cx - 3, F - 48, cx + 3, F - 47, dark)
    L.rect(cx - 10, F - 47, cx - 6, F - 46, GOLD_P)
    L.rect(cx + 6, F - 47, cx + 10, F - 46, GOLD_P)
    if sash:
        for i in range(17):
            L.rect(cx - 8 + i, F - 46 + i, cx - 7 + i, F - 46 + i, sash)
    # Medals on the chest.
    cols = [RED_P, GOLD_P, (60, 120, 220), (255, 255, 255), (60, 170, 80)]
    for i in range(medals):
        mx = cx - 7 + (i % 4) * 2
        my = F - 43 + (i // 4) * 3
        L.set(mx, my, cols[i % len(cols)])
        L.set(mx, my + 1, GOLD_P)
    # Neck and head.
    L.rect(cx - 2, F - 50, cx + 2, F - 48, shade(skin, 0.85))
    L.ellipse(cx, hy, 6.5, 7.5, skin)
    L.set(cx - 7, hy, shade(skin, 0.85))
    L.set(cx + 7, hy, shade(skin, 0.85))
    # Laughing face.
    if eyes == "closed":
        for ex in (cx - 3, cx + 3):
            L.set(ex - 1, hy - 1, BLACK)
            L.set(ex, hy - 2, BLACK)
            L.set(ex + 1, hy - 1, BLACK)
    else:  # sunglasses
        L.rect(cx - 5, hy - 2, cx - 1, hy - 1, BLACK)
        L.rect(cx + 1, hy - 2, cx + 5, hy - 1, BLACK)
        L.set(cx, hy - 2, BLACK)
        L.set(cx - 4, hy - 2, (110, 140, 255))
        L.set(cx + 2, hy - 2, (110, 140, 255))
    L.rect(cx - 4, hy - 4, cx - 2, hy - 4, shade(skin, 0.45))
    L.rect(cx + 2, hy - 4, cx + 4, hy - 4, shade(skin, 0.45))
    L.set(cx - 5, hy + 1, BLUSH)
    L.set(cx + 5, hy + 1, BLUSH)
    L.set(cx, hy, shade(skin, 0.8))
    L.rect(cx - 3, hy + 2, cx + 3, hy + 5, MOUTH)
    L.rect(cx - 2, hy + 6, cx + 2, hy + 6, MOUTH)
    L.rect(cx - 3, hy + 2, cx + 3, hy + 2, TEETH)
    L.rect(cx - 1, hy + 5, cx + 1, hy + 6, TONGUE)
    if moustache:
        L.rect(cx - 5, hy + 1, cx + 5, hy + 1, (36, 26, 20))
        L.rect(cx - 3, hy, cx + 3, hy, (36, 26, 20))
        L.set(cx - 6, hy + 2, (36, 26, 20))
        L.set(cx + 6, hy + 2, (36, 26, 20))
    # Headgear.
    if cap == "peaked":
        L.ellipse(cx, hy - 9, 8, 3, cap_color)
        L.rect(cx - 6, hy - 8, cx + 6, hy - 6, cap_color)
        L.rect(cx - 6, hy - 6, cx + 6, hy - 5, RED_P)
        L.rect(cx - 7, hy - 4, cx + 3, hy - 4, BOOT)
        L.rect(cx - 1, hy - 10, cx + 1, hy - 8, GOLD_P)
        L.set(cx, hy - 9, RED_P)
    elif cap == "marshal":
        L.ellipse(cx, hy - 11, 9, 4, cap_color)
        L.rect(cx - 6, hy - 11, cx + 6, hy - 6, cap_color)
        L.rect(cx - 6, hy - 6, cx + 6, hy - 5, GOLD_P)
        L.rect(cx - 7, hy - 4, cx + 4, hy - 4, BOOT)
        L.rect(cx - 2, hy - 13, cx + 2, hy - 9, GOLD_P)
        L.set(cx, hy - 11, RED_P)
        for x in range(cx - 5, cx + 6, 2):
            L.set(x, hy - 7, shade(GOLD_P, 0.8))
    elif cap == "beret":
        L.ellipse(cx - 1, hy - 7, 8, 3.5, cap_color)
        L.ellipse(cx - 4, hy - 9, 5, 2.5, cap_color)
        L.rect(cx - 6, hy - 5, cx + 6, hy - 5, shade(cap_color, 0.6))
        L.rect(cx + 2, hy - 8, cx + 4, hy - 6, GOLD_P)

    shoulder_y = F - 44

    def arm(side: int, kind: str, meet_x: int) -> None:
        sx = cx + side * 9
        sleeve = shade(jacket, 0.88)
        if kind == "shake":
            hx, hyy = meet_x, F - 35
            A.line(sx, shoulder_y + 1, hx - side * 3, hyy, 4, sleeve)
            A.rect(hx - side * 4 - 1, hyy - 1, hx - side * 4 + 1, hyy + 2, GOLD_P)  # cuff
            A.ellipse(hx, hyy + 0.5, 2.5, 2.5, skin)
        elif kind == "hip":
            ex, ey = cx + side * 14, F - 36
            A.line(sx, shoulder_y + 1, ex, ey, 4, sleeve)
            A.line(ex, ey, cx + side * 10, F - 28, 4, sleeve)
            A.ellipse(cx + side * 9, F - 28, 2, 2, skin)
        elif kind == "burger":
            ex, ey = cx + side * 14, F - 40
            hx, hyy = cx + side * 13, F - 54
            A.line(sx, shoulder_y + 1, ex, ey, 4, sleeve)
            A.line(ex, ey, hx, hyy + 3, 4, sleeve)
            A.ellipse(hx, hyy + 1, 2.5, 2.5, skin)
            # The burger above the hand.
            bx, byy = hx, hyy - 4
            A.ellipse(bx, byy - 3, 6, 3, (214, 140, 56))
            for dx, dy in ((-3, -4), (0, -5), (3, -4), (-1, -3), (2, -3)):
                A.set(bx + dx, byy + dy, (255, 240, 200))
            A.rect(bx - 6, byy - 1, bx + 6, byy - 1, (90, 190, 60))
            A.rect(bx - 5, byy, bx + 5, byy, (240, 200, 40))
            A.rect(bx - 5, byy + 1, bx + 5, byy + 2, (110, 56, 30))
            A.ellipse(bx, byy + 3.5, 5.5, 1.6, (214, 140, 56))
            A.set(bx - 6, byy - 1, (60, 150, 40))
            A.set(bx + 6, byy, (200, 40, 40))
        elif kind == "pipe":
            # Hand holds the pipe at the mouth corner.
            mx, my = cx + side * 4, hy + 4
            ex, ey = cx + side * 15, F - 38
            A.line(sx, shoulder_y + 1, ex, ey, 4, sleeve)
            A.line(ex, ey, cx + side * 10, my + 5, 4, sleeve)
            A.ellipse(cx + side * 9, my + 4, 2.2, 2.2, skin)
            A.line(mx, my, cx + side * 9, my + 2, 1, (70, 40, 20))
            A.rect(cx + side * 9 - 1, my - 2, cx + side * 9 + 2, my + 2, (120, 70, 30))
            A.rect(cx + side * 9 - 1, my - 2, cx + side * 9 + 2, my - 2, (60, 34, 16))
            A.set(cx + side * 9, my - 3, (255, 150, 40))

    arm(-1, left_arm, shake_left)
    arm(1, right_arm, shake_right)


def smoke(L: Layer, x: int, y: int) -> None:
    for dx, dy, r in ((0, 0, 1.6), (2, -4, 2.0), (1, -9, 2.4), (4, -13, 2.0)):
        L.ellipse(x + dx, y + dy, r, r, (226, 226, 236))
        L.set(x + dx - 1, y + dy - 1, (255, 255, 255))


def draw_dictators() -> Image.Image:
    L = Layer()
    A = Layer()  # arms: outlined on their own so they stand out on the jackets
    # Left: the pipe smoker in green with a peaked cap and a moustache.
    draw_figure(L, A, 16, jacket=(86, 120, 52), trousers=(70, 96, 44), skin=SKIN[0], cap="peaked",
                cap_color=(86, 120, 52), eyes="closed", moustache=True, belly=False, medals=6,
                left_arm="pipe", right_arm="shake", shake_right=32)
    # Middle: the marshal in white, shaking both hands.
    draw_figure(L, A, 48, jacket=(236, 232, 220), trousers=(40, 44, 70), skin=SKIN[2], cap="marshal",
                cap_color=(236, 232, 220), eyes="closed", moustache=False, belly=False, medals=11,
                sash=(180, 30, 40), left_arm="shake", right_arm="shake", shake_left=32, shake_right=64)
    # Right: the burger lover in khaki with a beret and sunglasses.
    draw_figure(L, A, 80, jacket=(176, 150, 96), trousers=(130, 110, 70), skin=SKIN[1], cap="beret",
                cap_color=(150, 30, 60), eyes="glasses", moustache=True, belly=True, medals=8,
                left_arm="shake", right_arm="burger", shake_left=64)
    out = L.outlined()
    out.px.update(A.outlined().px)
    smoke(out, 4, 72)
    img = Image.new("RGBA", (LW, LH), (0, 0, 0, 0))
    p = img.load()
    # Shadows on the grass under the feet.
    for cx in (16, 48, 80):
        for y in range(FEET - 1, FEET + 2):
            for x in range(cx - 12, cx + 13):
                if ((x - cx) / 12) ** 2 + ((y - FEET) / 2) ** 2 <= 1:
                    p[x, y] = (40, 80, 30, 255)
    for (x, y), c in out.px.items():
        p[x, y] = (*c, 255)
    return img


def build() -> Image.Image:
    img = Image.new("RGB", (W, H), BLACK)
    menu = Image.open(MENU).convert("RGB")
    # Right part of the menu art: sunset, the sun, the Great Wall on the hills.
    # Rows 0-1 are the menu's frame; skip them.
    crop = menu.crop((280, 2, 480, 270))
    # The old-map dissolve reaches into the top-left corner of this part: paint
    # it over with the sky of the same row (an offset of 80 keeps the dither).
    cp = crop.load()
    for y in range(30):
        for x in range(90):
            r, g, b = cp[x, y]
            if not (b > r and b > g):
                cp[x, y] = cp[x + 80, y]
    extra = H - crop.height
    img.paste(crop, (0, extra))
    # Extra night sky above, from deep indigo down to the menu's top colour,
    # dithered like the rest of the game's art.
    joint = crop.getpixel((150, 0))
    night = (24, 20, 56)
    px = img.load()
    bayer = [[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]
    for y in range(extra):
        t = y / extra
        for x in range(W):
            # Two-colour ordered dither between the band above and below.
            lo = sky_color(int(t * 8) * extra // 8, night, joint, extra)
            hi = sky_color(min(extra - 1, (int(t * 8) + 1) * extra // 8), night, joint, extra)
            frac = (t * 8) % 1.0
            px[x, y] = hi if (bayer[y % 4][x % 4] + 0.5) / 16 < frac else lo
    # A few stars in the night part.
    for sx, sy in [(14, 6), (37, 22), (61, 9), (150, 14), (171, 31), (188, 7), (122, 4), (9, 40),
                   (183, 52), (92, 3)]:
        px[sx, sy] = CREAM

    # Three dictators on the hill, shaking hands and laughing.
    figures = draw_dictators()
    img.paste(figures.resize((W, H), Image.NEAREST), (0, 0), figures.resize((W, H), Image.NEAREST))

    # Title.
    title = "DICTATORS"
    scale = 3
    tw = text_width(title, scale)
    draw_text(img, title, (W - tw) // 2, 24, scale, GOLD, GOLD_LIGHT, GOLD_DARK)

    # Bottom line on a dark band.
    line = "BUILD AN EMPIRE"
    band_top = H - 26
    for y in range(band_top, H - 6):
        for x in range(8, W - 8):
            px[x, y] = BLACK if y in (band_top, H - 7) or x in (8, W - 9) else RED_DARK
    lw = text_width(line, 2)
    draw_text(img, line, (W - lw) // 2, band_top + 3, 2, CREAM, (255, 255, 255), (200, 176, 140))
    return img


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", type=Path, default=OUT)
    ap.add_argument("--scale", type=int, default=4)
    args = ap.parse_args()
    img = build().resize((W * args.scale, H * args.scale), Image.NEAREST)
    args.out.parent.mkdir(parents=True, exist_ok=True)
    img.save(args.out, "JPEG", quality=92, subsampling=0, optimize=True)
    print(f"Wrote {args.out} ({img.width}x{img.height})")


if __name__ == "__main__":
    main()
