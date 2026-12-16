#!/usr/bin/env python3
"""Generate the leader portraits: one 48x48 pixel-art bust per civilization,
drawn in the chunky early-90s style of the rest of the art (original drawings,
not copies of any game's portraits).

Each leader is a small recipe below (skin, hair, beard, headwear, clothes) built
from shared parts; a civilization without a recipe gets a generic bust in its
player color. The painter works with "materials": every part fills a material
mask, and a shading pass lights each material from the upper left (light rim on
top/left edges, dark rim on bottom/right edges), then an ink layer adds the
details (eyes, mouth, jewels, stripes). Output is deterministic.

Output:
  assets/objects/civilizations/<id>/leader.png   48x48 (1x), listed in sprite.yaml

Usage: tools/gen_leaders.py [--force] [--preview out.png]
"""
from __future__ import annotations

import sys
from pathlib import Path

import yaml

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gen_sprites as gs  # noqa: E402
from gen_sprites import Canvas, mix, rgb, shade  # noqa: E402

SIZE = 48
CX = 24  # face center column

# ------------------------------------------------------------------ palette

K = rgb("0a0a12")
WHITE = rgb("f4f4f0")
SKIN_LIGHT = rgb("f0bc94")
SKIN_FAIR = rgb("f6cfae")
SKIN_OLIVE = rgb("d8a070")
SKIN_TAN = rgb("c08050")
SKIN_BROWN = rgb("9a5e34")
SKIN_DARK = rgb("6e3e20")
HAIR_BLACK = rgb("26222a")
HAIR_BROWN = rgb("5c3818")
HAIR_DARK_BROWN = rgb("3e2614")
HAIR_RED = rgb("c05a28")
HAIR_GREY = rgb("a8a8b0")
HAIR_BLOND = rgb("d8b060")
GOLD = rgb("e8b838")
GOLD_DARK = rgb("9a6a18")
RED = rgb("c42424")
DEEP_RED = rgb("8a1420")
BLUE = rgb("2c4cc4")
NAVY = rgb("1c2a60")
GREEN = rgb("2a8a3a")
JADE = rgb("40b080")
PURPLE = rgb("7a2a8a")
FUR = rgb("8a6440")
FUR_LIGHT = rgb("d8ccb4")
IRON = rgb("8890a0")
LIPS = rgb("b8484a")
EYE_BLUE = rgb("3a6ad0")
EYE_BROWN = rgb("4a2a14")


# ------------------------------------------------------------------ painter

class Painter:
    """Material masks plus an ink layer, rendered into a Canvas."""

    def __init__(self, background: tuple):
        self.mat: list[list[str | None]] = [[None] * SIZE for _ in range(SIZE)]
        self.ink: list[list[tuple | None]] = [[None] * SIZE for _ in range(SIZE)]
        self.colors: dict[str, tuple] = {}
        self.flat: set[str] = set()
        self.background = background

    # materials
    def material(self, name: str, color: tuple, flat: bool = False) -> str:
        self.colors[name] = color
        if flat:
            self.flat.add(name)
        return name

    def put(self, m: str | None, x: int, y: int) -> None:
        if 0 <= x < SIZE and 0 <= y < SIZE:
            self.mat[y][x] = m

    def rect(self, m: str | None, x: int, y: int, w: int, h: int) -> None:
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                self.put(m, xx, yy)

    def ellipse(self, m: str | None, cx: float, cy: float, rx: float, ry: float, only: set | None = None) -> None:
        for y in range(int(cy - ry) - 1, int(cy + ry) + 2):
            for x in range(int(cx - rx) - 1, int(cx + rx) + 2):
                if ((x + 0.5 - cx) / rx) ** 2 + ((y + 0.5 - cy) / ry) ** 2 <= 1.0:
                    if only is None or self.at(x, y) in only:
                        self.put(m, x, y)

    def poly(self, m: str | None, pts: list[tuple[float, float]], only: set | None = None) -> None:
        ys = [p[1] for p in pts]
        for y in range(int(min(ys)), int(max(ys)) + 1):
            for x in range(SIZE):
                if _in_poly(x + 0.5, y + 0.5, pts) and (only is None or self.at(x, y) in only):
                    self.put(m, x, y)

    def mirror_poly(self, m: str | None, pts: list[tuple[float, float]], only: set | None = None) -> None:
        """A polygon and its mirror image across the face center."""
        self.poly(m, pts, only)
        self.poly(m, [(2 * CX - x, y) for x, y in pts], only)

    def at(self, x: int, y: int) -> str | None:
        if 0 <= x < SIZE and 0 <= y < SIZE:
            return self.mat[y][x]
        return None

    # ink
    def dot(self, c: tuple, x: int, y: int) -> None:
        if 0 <= x < SIZE and 0 <= y < SIZE:
            self.ink[y][x] = c

    def hline(self, c: tuple, x0: int, x1: int, y: int) -> None:
        for x in range(x0, x1 + 1):
            self.dot(c, x, y)

    def vline(self, c: tuple, x: int, y0: int, y1: int) -> None:
        for y in range(y0, y1 + 1):
            self.dot(c, x, y)

    def ink_where(self, m: str, c: tuple, test) -> None:
        """Ink every pixel of material m for which test(x, y) holds."""
        for y in range(SIZE):
            for x in range(SIZE):
                if self.mat[y][x] == m and test(x, y):
                    self.ink[y][x] = c

    # render
    def render(self) -> Canvas:
        cv = Canvas(SIZE, SIZE)
        bg_top, bg_bottom = shade(self.background, -0.62), shade(self.background, -0.25)
        for y in range(SIZE):
            t = y / (SIZE - 1)
            for x in range(SIZE):
                # Two-tone ordered dither between bands, like a 16-color screen.
                band = t * 4
                lo = int(band)
                frac = band - lo
                c0 = mix(bg_top, bg_bottom, lo / 4)
                c1 = mix(bg_top, bg_bottom, min(4, lo + 1) / 4)
                cv.set(x, y, c1 if frac > _BAYER[y % 4][x % 4] else c0)
        for y in range(SIZE):
            for x in range(SIZE):
                m = self.mat[y][x]
                if m is None:
                    if any(self.at(x + dx, y + dy) is not None for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                        cv.set(x, y, K)
                    continue
                base = self.colors[m]
                c = base
                if m not in self.flat:
                    right = self.at(x + 1, y) != m or self.at(x + 2, y) != m and x > CX + 2
                    bottom = self.at(x, y + 1) != m
                    left = self.at(x - 1, y) != m
                    top = self.at(x, y - 1) != m
                    if right or bottom:
                        c = shade(base, -0.28)
                    elif left or top:
                        c = shade(base, 0.28)
                cv.set(x, y, c)
        for y in range(SIZE):
            for x in range(SIZE):
                if self.ink[y][x] is not None:
                    cv.set(x, y, self.ink[y][x])
        return cv


_BAYER = [[v / 16 for v in row] for row in ((0, 8, 2, 10), (12, 4, 14, 6), (3, 11, 1, 9), (15, 7, 13, 5))]


def _in_poly(x: float, y: float, pts: list[tuple[float, float]]) -> bool:
    inside = False
    j = len(pts) - 1
    for i in range(len(pts)):
        xi, yi = pts[i]
        xj, yj = pts[j]
        if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi + 1e-9) + xi:
            inside = not inside
        j = i
    return inside


# ------------------------------------------------------------------ shared parts

def body(p: Painter, m: str, top: int = 36, width: int = 19, slope: int = 3) -> None:
    """Shoulders and chest from `top` to the bottom edge."""
    p.poly(m, [(CX - 6, top), (CX + 6, top), (CX + width - 3, top + slope), (CX + width, top + slope + 4),
               (CX + width + 1, SIZE), (CX - width - 1, SIZE), (CX - width, top + slope + 4), (CX - width + 3, top + slope)])


def neck(p: Painter, m: str, top: int = 29, bottom: int = 38, half: int = 4) -> None:
    p.rect(m, CX - half, top, half * 2, bottom - top)


def head(p: Painter, m: str, female: bool = False, wide: float = 0.0) -> None:
    rx = (7.0 if female else 7.6) + wide
    p.ellipse(m, CX, 20.5, rx, 9.6)
    # Jaw: a squarer male chin, a narrow female one.
    if not female:
        p.poly(m, [(CX - rx + 1, 22), (CX + rx - 1, 22), (CX + 5, 30), (CX - 5, 30)])
    # Ears.
    p.ellipse(m, CX - rx - 0.2, 22, 1.4, 2.2)
    p.ellipse(m, CX + rx + 0.2, 22, 1.4, 2.2)


def face(p: Painter, skin: tuple, eye: tuple = EYE_BROWN, brow: tuple = HAIR_DARK_BROWN, female: bool = False,
         mouth: str = "flat", stern: bool = False) -> None:
    """Eyes, brows, nose and mouth on the head drawn by head()."""
    dark = shade(skin, -0.35)
    # Brows.
    if stern:
        p.hline(brow, CX - 5, CX - 2, 18)
        p.dot(brow, CX - 2, 19)
        p.hline(brow, CX + 2, CX + 4, 18)
        p.dot(brow, CX + 1, 19)
    else:
        p.hline(brow, CX - 5, CX - 3, 18)
        p.hline(brow, CX + 2, CX + 4, 18)
    # Eyes: white, iris, a lash line for women.
    for ex in (CX - 4, CX + 2):
        p.dot(WHITE, ex, 20)
        p.dot(eye, ex + 1, 20)
        if female:
            p.hline(K, ex - (1 if ex < CX else 0), ex + 1 + (1 if ex > CX else 0), 19)
    # Nose: a shadow line down the right side and nostrils.
    p.vline(dark, CX, 21, 23)
    p.dot(dark, CX + 1, 24)
    p.dot(dark, CX - 1, 24)
    # Mouth.
    if mouth == "smile":
        p.hline(LIPS if female else dark, CX - 2, CX + 2, 27)
        p.dot(dark, CX - 3, 26)
        p.dot(dark, CX + 3, 26)
    elif mouth == "frown":
        p.hline(dark, CX - 2, CX + 2, 27)
        p.dot(dark, CX - 3, 28)
        p.dot(dark, CX + 3, 28)
    else:
        p.hline(LIPS if female else dark, CX - 2, CX + 2, 27)
    if female:
        p.hline(shade(LIPS, -0.25), CX - 1, CX + 1, 28)
        p.dot(mix(skin, RED, 0.25), CX - 5, 24)
        p.dot(mix(skin, RED, 0.25), CX + 5, 24)


def beard(p: Painter, m: str, style: str) -> None:
    """Facial hair over the lower face. Drawn as a material so it shades."""
    skin_only = {"skin"}
    if style == "full":
        p.poly(m, [(CX - 8, 21), (CX - 6, 25), (CX - 3, 26), (CX + 3, 26), (CX + 6, 25), (CX + 8, 21), (CX + 8, 28),
                   (CX + 4, 33), (CX, 34), (CX - 4, 33), (CX - 8, 28)])
        p.poly("skin", [(CX - 2, 27), (CX + 2, 27), (CX + 2, 28), (CX - 2, 28)])
    elif style == "long":
        p.poly(m, [(CX - 8, 20), (CX - 6, 25), (CX - 3, 26), (CX + 3, 26), (CX + 6, 25), (CX + 8, 20), (CX + 8, 29),
                   (CX + 5, 36), (CX + 1, 40), (CX - 1, 40), (CX - 5, 36), (CX - 8, 29)])
        p.poly("skin", [(CX - 2, 27), (CX + 2, 27), (CX + 2, 28), (CX - 2, 28)])
    elif style == "chin":
        # Chin-strap beard without a mustache.
        p.poly(m, [(CX - 8, 20), (CX - 7, 26), (CX - 4, 29), (CX + 4, 29), (CX + 7, 26), (CX + 8, 20), (CX + 8, 28),
                   (CX + 4, 34), (CX, 35), (CX - 4, 34), (CX - 8, 28)], only=skin_only | {None})
    elif style == "goatee":
        p.poly(m, [(CX - 2, 29), (CX + 2, 29), (CX + 1, 33), (CX - 1, 33)], only=skin_only | {None})
    elif style == "walrus":
        p.poly(m, [(CX - 5, 25), (CX + 5, 25), (CX + 6, 28), (CX + 3, 27), (CX - 3, 27), (CX - 6, 28)], only=skin_only)
    elif style == "pointed_mustache":
        p.poly(m, [(CX - 4, 25), (CX + 4, 25), (CX + 7, 24), (CX + 4, 26.5), (CX - 4, 26.5), (CX - 7, 24)], only=skin_only)
    elif style == "stubble":
        p.poly(m, [(CX - 7, 24), (CX + 7, 24), (CX + 4, 31), (CX - 4, 31)], only=skin_only)


def hairline(p: Painter, m: str, y: int) -> None:
    """Hair over the top of the head down to row y."""
    for yy in range(SIZE):
        for xx in range(SIZE):
            if p.at(xx, yy) == "skin" and yy < y and abs(xx - CX) < 10:
                p.put(m, xx, yy)


def collar_v(p: Painter, m: str, top: int = 36, depth: int = 8, half: int = 5) -> None:
    p.poly(m, [(CX - half, top), (CX + half, top), (CX, top + depth)])


# ------------------------------------------------------------------ the leaders


def _base(color: tuple, skin: tuple) -> Painter:
    p = Painter(color)
    p.material("skin", skin)
    return p


def lincoln(color):
    p = _base(color, SKIN_LIGHT)
    p.material("coat", rgb("22222a"))
    p.material("shirt", WHITE)
    p.material("tie", rgb("101014"), flat=True)
    p.material("hair", HAIR_BLACK)
    neck(p, "skin")
    body(p, "coat")
    collar_v(p, "shirt", depth=9, half=5)
    p.poly("tie", [(CX - 3, 37), (CX + 3, 37), (CX + 1, 39), (CX - 1, 39)])
    head(p, "skin", wide=-0.4)
    hairline(p, "hair", 15)
    p.ellipse("hair", CX + 1, 12.5, 8.6, 4.4)
    p.ellipse("hair", CX - 8, 18, 1.6, 4)
    p.ellipse("hair", CX + 8, 18, 1.6, 4)
    beard(p, "hair", "chin")
    face(p, SKIN_LIGHT, brow=HAIR_BLACK, mouth="flat")
    # Lapels.
    p.vline(shade(rgb("22222a"), 0.4), CX - 6, 38, 47)
    p.vline(shade(rgb("22222a"), 0.4), CX + 6, 38, 47)
    p.dot(shade(SKIN_LIGHT, -0.3), CX + 4, 23)  # cheek line, a lean face
    p.dot(shade(SKIN_LIGHT, -0.3), CX - 5, 23)
    return p


def saladin(color):
    p = _base(color, SKIN_OLIVE)
    p.material("robe", rgb("e8e0c8"))
    p.material("vest", GREEN)
    p.material("hair", HAIR_BLACK)
    p.material("turban", WHITE)
    p.material("jewel", RED, flat=True)
    neck(p, "skin")
    body(p, "robe")
    p.poly("vest", [(CX - 17, 40), (CX - 6, 38), (CX - 2, 48), (CX - 19, 48)])
    p.poly("vest", [(CX + 17, 40), (CX + 6, 38), (CX + 2, 48), (CX + 19, 48)])
    head(p, "skin")
    beard(p, "hair", "full")
    # Turban: a wide wrapped dome with a jewel and a plume.
    p.ellipse("turban", CX, 12, 11, 7)
    p.rect("turban", CX - 10, 12, 21, 4)
    p.ink_where("turban", rgb("c8c0b0"), lambda x, y: (x + y * 2) % 5 == 0)
    p.ellipse("jewel", CX, 13, 1.6, 1.6)
    p.dot(GOLD, CX - 1, 15)
    p.dot(GOLD, CX + 1, 15)
    p.dot(GOLD, CX, 15)
    p.dot(GOLD, CX, 11)
    face(p, SKIN_OLIVE, brow=HAIR_BLACK, stern=True)
    p.hline(GOLD, CX - 6, CX + 6, 47)
    return p


def montezuma(color):
    p = _base(color, SKIN_TAN)
    p.material("cloak", rgb("2a9a8a"))
    p.material("collar", GOLD)
    p.material("hair", HAIR_BLACK)
    p.material("plume", rgb("30a050"))
    p.material("plume2", rgb("40c0d0"))
    p.material("band", GOLD)
    neck(p, "skin")
    body(p, "cloak")
    p.ellipse("collar", CX, 38, 10, 3.6)
    p.ellipse("skin", CX, 37, 5, 2, only={"collar"})
    # Feather crown: a fan of long plumes behind the head.
    for i, ang in enumerate(range(-5, 6)):
        mat = "plume" if i % 2 == 0 else "plume2"
        tx = CX + ang * 2.6
        ty = 1 + abs(ang) * 0.9
        p.poly(mat, [(CX + ang * 0.9 - 1.2, 14), (CX + ang * 0.9 + 1.2, 14), (tx + 1.3, ty), (tx - 1.3, ty)])
    head(p, "skin")
    hairline(p, "hair", 15)
    p.rect("hair", CX - 8, 15, 2, 9)
    p.rect("hair", CX + 7, 15, 2, 9)
    p.rect("band", CX - 8, 12, 17, 3)
    for x in range(CX - 6, CX + 8, 3):
        p.dot(RED, x, 13)
    face(p, SKIN_TAN, brow=HAIR_BLACK, stern=True)
    # Jade earplugs and lip plug.
    p.dot(JADE, CX - 8, 23)
    p.dot(JADE, CX + 8, 23)
    p.dot(JADE, CX, 29)
    p.ink_where("collar", RED, lambda x, y: x % 3 == 0 and y == 39)
    return p


def bandit(color):
    p = _base(color, SKIN_LIGHT)
    p.material("fur", FUR)
    p.material("leather", rgb("6a4a2a"))
    p.material("hair", HAIR_RED)
    p.material("helm", IRON)
    p.material("horn", rgb("e8dcc0"))
    neck(p, "skin")
    body(p, "leather")
    p.ellipse("fur", CX, 38, 13, 4)
    p.ink_where("fur", shade(FUR, -0.35), lambda x, y: (x * 3 + y) % 4 == 0)
    head(p, "skin")
    p.ellipse("hair", CX - 8, 23, 2.4, 6)
    p.ellipse("hair", CX + 8, 23, 2.4, 6)
    beard(p, "hair", "long")
    p.ink_where("hair", shade(HAIR_RED, -0.3), lambda x, y: (x + y) % 3 == 0 and y > 28)
    p.ellipse("helm", CX, 15, 8.8, 6.8)
    p.rect("helm", CX - 9, 15, 19, 2)
    p.ellipse("skin", CX, 21.5, 6.5, 4.5, only={"helm"})
    p.rect("helm", CX - 1, 15, 2, 7)  # nasal guard
    p.poly("horn", [(CX - 8, 13), (CX - 9, 10), (CX - 13, 6), (CX - 15, 2), (CX - 12, 4), (CX - 9, 8), (CX - 6, 11)])
    p.poly("horn", [(CX + 8, 13), (CX + 9, 10), (CX + 13, 6), (CX + 15, 2), (CX + 12, 4), (CX + 9, 8), (CX + 6, 11)])
    face(p, SKIN_LIGHT, eye=EYE_BLUE, brow=HAIR_RED, mouth="frown", stern=True)
    p.vline(shade(IRON, -0.4), CX, 15, 21)
    p.dot(rgb("b03030"), CX - 4, 23)  # scar
    p.dot(rgb("b03030"), CX - 5, 24)
    return p


def qin(color):
    p = _base(color, SKIN_FAIR)
    p.material("robe", rgb("1c1c24"))
    p.material("trim", DEEP_RED)
    p.material("hair", HAIR_BLACK)
    p.material("board", rgb("202028"))
    p.material("cap", rgb("202028"))
    p.material("bead", JADE, flat=True)
    neck(p, "skin")
    body(p, "robe")
    # Crossed collar of a hanfu robe.
    p.poly("trim", [(CX - 7, 36), (CX - 4, 36), (CX + 5, 46), (CX + 2, 47)])
    p.poly("trim", [(CX + 7, 36), (CX + 4, 36), (CX + 1, 41), (CX - 1, 39)])
    head(p, "skin", wide=-0.2)
    hairline(p, "hair", 15)
    beard(p, "hair", "goatee")
    beard(p, "hair", "pointed_mustache")
    # Mianguan: a cap with a flat board and strings of beads in front.
    p.rect("cap", CX - 5, 7, 11, 6)
    p.rect("board", CX - 12, 5, 25, 2)
    for bx in range(CX - 11, CX + 13, 2):
        for by in range(7, 11 if abs(bx - CX) < 7 else 13):
            if (by - 7) % 2 == 0:
                p.dot(rgb("60d0a0") if (bx + by) % 4 else GOLD, bx, by)
    p.ink_where("cap", GOLD, lambda x, y: y == 12)
    face(p, SKIN_FAIR, brow=HAIR_BLACK, stern=True)
    p.dot(GOLD, CX, 41)
    return p


def ramesses(color):
    p = _base(color, SKIN_BROWN)
    p.material("nemes", rgb("2a4ab8"))
    p.material("collar", GOLD)
    p.material("cobra", GOLD)
    p.material("beard", rgb("3a2a1a"))
    neck(p, "skin")
    body(p, "skin", width=18)
    # Broad collar (usekh) of gold and lapis rows.
    p.ellipse("collar", CX, 37, 13, 6)
    p.ellipse("skin", CX, 35, 6, 2.5, only={"collar"})
    p.ink_where("collar", rgb("2a4ab8"), lambda x, y: y in (38, 41))
    p.ink_where("collar", RED, lambda x, y: y == 40 and x % 2 == 0)
    head(p, "skin")
    # Nemes headdress: striped cloth falling to the shoulders behind the ears.
    p.poly("nemes", [(CX - 8, 10), (CX + 8, 10), (CX + 10, 16), (CX + 10, 22), (CX + 13, 35), (CX + 8, 35),
                     (CX + 7, 22), (CX + 7, 16), (CX - 7, 16), (CX - 7, 22), (CX - 8, 35), (CX - 13, 35),
                     (CX - 10, 22), (CX - 10, 16)])
    p.ellipse("nemes", CX, 11, 8.6, 4.5)
    p.ink_where("nemes", GOLD, lambda x, y: y % 2 == 0)
    p.rect("cobra", CX - 1, 8, 2, 4)
    p.dot(RED, CX, 9)
    # Ceremonial false beard.
    p.rect("beard", CX - 1, 29, 3, 6)
    p.ink_where("beard", GOLD, lambda x, y: y % 2 == 1)
    face(p, SKIN_BROWN, brow=HAIR_BLACK, stern=False)
    # Kohl around the eyes.
    p.hline(K, CX - 6, CX - 2, 21)
    p.hline(K, CX + 1, CX + 5, 21)
    return p


def elizabeth(color):
    p = _base(color, rgb("f8dcc4"))
    p.material("gown", rgb("8a1430"))
    p.material("ruff", WHITE)
    p.material("hair", HAIR_RED)
    p.material("crown", GOLD)
    p.material("pearl", rgb("f0f0ff"), flat=True)
    neck(p, "skin", half=3)
    body(p, "gown", width=17)
    p.ink_where("gown", GOLD, lambda x, y: (x + y) % 6 == 0 and y > 40)
    # Ruff: a wide pleated lace collar.
    p.ellipse("ruff", CX, 33, 12, 4.5)
    p.ink_where("ruff", rgb("c8c8d8"), lambda x, y: x % 2 == 0)
    head(p, "skin", female=True)
    # Curled red hair framing the face.
    p.ellipse("hair", CX - 7, 15, 4, 5)
    p.ellipse("hair", CX + 7, 15, 4, 5)
    p.ellipse("hair", CX, 12, 7, 3.5)
    p.ink_where("hair", shade(HAIR_RED, -0.3), lambda x, y: (x * 2 + y) % 4 == 0)
    p.poly("crown", [(CX - 5, 10), (CX + 5, 10), (CX + 5, 6), (CX + 3, 8), (CX, 4), (CX - 3, 8), (CX - 5, 6)])
    p.dot(RED, CX, 8)
    p.dot(BLUE, CX - 3, 9)
    p.dot(BLUE, CX + 3, 9)
    face(p, rgb("f8dcc4"), eye=EYE_BROWN, brow=HAIR_RED, female=True, mouth="flat")
    for x in range(CX - 5, CX + 6, 2):
        p.dot(WHITE, x, 38 + abs(x - CX) // 3)
    return p


def napoleon(color):
    p = _base(color, SKIN_FAIR)
    p.material("coat", rgb("1c2e78"))
    p.material("collar", DEEP_RED)
    p.material("hat", rgb("16161c"))
    p.material("hair", HAIR_DARK_BROWN)
    p.material("epaulette", GOLD)
    p.material("shirt", WHITE)
    neck(p, "skin")
    body(p, "coat")
    p.poly("collar", [(CX - 7, 34), (CX + 7, 34), (CX + 7, 38), (CX - 7, 38)])
    collar_v(p, "shirt", top=36, depth=6, half=3)
    p.ellipse("epaulette", CX - 15, 40, 4.5, 2.2)
    p.ellipse("epaulette", CX + 15, 40, 4.5, 2.2)
    p.ink_where("epaulette", GOLD_DARK, lambda x, y: y == 42)
    head(p, "skin", wide=0.3)
    hairline(p, "hair", 14)
    p.rect("hair", CX - 3, 14, 3, 2)  # the famous forelock
    # Bicorne worn sideways.
    p.poly("hat", [(CX - 17, 14), (CX - 10, 9), (CX - 4, 3), (CX + 4, 3), (CX + 10, 9), (CX + 17, 14), (CX + 9, 13),
                   (CX - 9, 13)])
    p.ink_where("hat", GOLD, lambda x, y: y == 13 or (y == 12 and abs(x - CX) > 9))
    p.ellipse("collar", CX + 5, 8, 1.6, 1.6)
    p.dot(WHITE, CX + 5, 8)
    p.dot(BLUE, CX + 6, 8)
    face(p, SKIN_FAIR, eye=rgb("6a6a7a"), brow=HAIR_DARK_BROWN, stern=True, mouth="flat")
    for y in range(40, 48, 3):
        p.dot(GOLD, CX + 3, y)
        p.dot(GOLD, CX - 3, y)
    return p


def bismarck(color):
    p = _base(color, SKIN_LIGHT)
    p.material("coat", rgb("3a4a3a"))
    p.material("collar", rgb("b02424"))
    p.material("helm", rgb("1c1c1c"))
    p.material("spike", GOLD)
    p.material("hair", HAIR_GREY)
    neck(p, "skin", half=5)
    body(p, "coat", width=20)
    p.poly("collar", [(CX - 8, 33), (CX + 8, 33), (CX + 8, 38), (CX - 8, 38)])
    p.ink_where("collar", GOLD, lambda x, y: y == 33)
    head(p, "skin", wide=0.8)
    # Pickelhaube with a gold spike and front plate.
    p.ellipse("helm", CX, 13, 9.4, 6)
    p.rect("helm", CX - 10, 14, 21, 2)
    p.rect("spike", CX - 1, 2, 2, 6)
    p.rect("spike", CX - 2, 6, 4, 2)
    p.poly("spike", [(CX - 3, 9), (CX + 3, 9), (CX + 2, 13), (CX, 14), (CX - 2, 13)])
    p.dot(shade(GOLD, -0.3), CX, 11)
    beard(p, "hair", "walrus")
    face(p, SKIN_LIGHT, eye=EYE_BLUE, brow=HAIR_GREY, stern=True, mouth="frown")
    p.hline(shade(SKIN_LIGHT, -0.3), CX - 2, CX + 2, 30)  # double chin
    p.dot(rgb("101010"), CX - 4, 44)
    p.dot(WHITE, CX - 4, 43)  # an iron cross
    p.hline(rgb("101010"), CX - 5, CX - 3, 44)
    p.vline(rgb("101010"), CX - 4, 43, 45)
    return p


def alexander(color):
    p = _base(color, SKIN_OLIVE)
    p.material("armor", rgb("d8a840"))
    p.material("cloak", rgb("b02a2a"))
    p.material("hair", HAIR_BLOND)
    p.material("diadem", GOLD)
    neck(p, "skin")
    body(p, "cloak")
    # Muscled cuirass with a cloak pinned on one shoulder.
    p.poly("armor", [(CX - 10, 37), (CX + 10, 37), (CX + 13, 48), (CX - 13, 48)])
    p.ink_where("armor", shade(rgb("d8a840"), -0.35), lambda x, y: (x == CX and y > 40) or (y == 43 and abs(x - CX) in range(2, 7)))
    p.ellipse("diadem", CX + 12, 39, 2, 2)
    head(p, "skin", wide=-0.2)
    # Flowing curly hair (the lion's mane look).
    p.ellipse("hair", CX, 13, 9.5, 6)
    p.ellipse("hair", CX - 8.5, 19, 3, 7)
    p.ellipse("hair", CX + 8.5, 19, 3, 7)
    p.ellipse("skin", CX, 21.5, 6.6, 8, only={"hair"})
    p.ink_where("hair", shade(HAIR_BLOND, -0.32), lambda x, y: (x * 2 + y * 3) % 5 == 0)
    p.rect("diadem", CX - 8, 13, 17, 1)
    face(p, SKIN_OLIVE, eye=EYE_BLUE, brow=shade(HAIR_BLOND, -0.3), mouth="flat")
    return p


def ashoka(color):
    p = _base(color, SKIN_BROWN)
    p.material("robe", rgb("e88a20"))
    p.material("sash", rgb("f0e8d0"))
    p.material("turban", rgb("f0d040"))
    p.material("jewel", rgb("2aa060"), flat=True)
    p.material("hair", HAIR_BLACK)
    neck(p, "skin")
    body(p, "robe")
    p.poly("sash", [(CX - 14, 38), (CX - 10, 37), (CX + 14, 48), (CX + 8, 48)])
    p.ink_where("robe", GOLD, lambda x, y: (x + y) % 5 == 0 and y > 41)
    head(p, "skin")
    beard(p, "hair", "pointed_mustache")
    # Tall jeweled turban.
    p.ellipse("turban", CX, 11, 9.4, 6.4)
    p.rect("turban", CX - 9, 11, 19, 5)
    p.ink_where("turban", shade(rgb("f0d040"), -0.3), lambda x, y: (x - y) % 4 == 0)
    p.ellipse("jewel", CX, 12, 2, 2.4)
    p.dot(RED, CX, 12)
    p.vline(WHITE, CX + 1, 3, 9)
    p.vline(WHITE, CX + 2, 2, 6)
    face(p, SKIN_BROWN, brow=HAIR_BLACK, mouth="smile")
    p.ellipse("jewel", CX - 9, 26, 0.8, 1.2)
    p.dot(GOLD, CX - 9, 26)
    p.dot(GOLD, CX + 9, 26)
    for x in range(CX - 6, CX + 7, 2):
        p.dot(GOLD, x, 37 + abs(x - CX) // 3)
    return p


def tokugawa(color):
    p = _base(color, SKIN_FAIR)
    p.material("kimono", rgb("3a3a58"))
    p.material("under", WHITE)
    p.material("kataginu", rgb("6a6a88"))
    p.material("hair", HAIR_BLACK)
    p.material("eboshi", rgb("18181c"))
    neck(p, "skin")
    body(p, "kimono")
    # Stiff kataginu shoulder wings over a crossed collar.
    p.poly("kataginu", [(CX - 20, 38), (CX - 6, 36), (CX - 3, 48), (CX - 21, 48)])
    p.poly("kataginu", [(CX + 20, 38), (CX + 6, 36), (CX + 3, 48), (CX + 21, 48)])
    p.poly("under", [(CX - 6, 36), (CX - 3, 36), (CX + 1, 43), (CX - 1, 44)])
    p.poly("under", [(CX + 6, 36), (CX + 3, 36), (CX - 1, 43), (CX + 1, 44)])
    head(p, "skin")
    hairline(p, "hair", 14)
    beard(p, "hair", "goatee")
    beard(p, "hair", "pointed_mustache")
    # Eboshi court hat.
    p.poly("eboshi", [(CX - 7, 14), (CX - 6, 6), (CX - 2, 1), (CX + 5, 2), (CX + 7, 8), (CX + 7, 14)])
    p.ink_where("eboshi", rgb("3a3a40"), lambda x, y: (x + y) % 4 == 0)
    face(p, SKIN_FAIR, brow=HAIR_BLACK, stern=True, mouth="flat")
    # Family crest (mon) on each wing.
    for mx in (CX - 13, CX + 13):
        p.dot(WHITE, mx, 41)
        p.dot(WHITE, mx - 1, 42)
        p.dot(WHITE, mx + 1, 42)
        p.dot(WHITE, mx, 43)
    return p


def temujin(color):
    p = _base(color, SKIN_OLIVE)
    p.material("deel", rgb("6a3a9a"))
    p.material("fur", FUR)
    p.material("hat_fur", rgb("6a4a2a"))
    p.material("hat", rgb("b02a2a"))
    p.material("hair", HAIR_BLACK)
    neck(p, "skin")
    body(p, "deel")
    p.poly("fur", [(CX - 7, 36), (CX - 3, 36), (CX + 7, 48), (CX + 2, 48)])
    p.ellipse("fur", CX, 37, 9, 2.5)
    p.ink_where("deel", GOLD, lambda x, y: y == 46)
    head(p, "skin", wide=0.6)
    beard(p, "hair", "goatee")
    p.poly("hair", [(CX - 4, 25), (CX + 4, 25), (CX + 7, 31), (CX + 5, 31), (CX + 3, 26.5), (CX - 3, 26.5),
                    (CX - 5, 31), (CX - 7, 31)], only={"skin", None})
    # Fur-brimmed pointed hat.
    p.poly("hat", [(CX - 8, 12), (CX - 4, 5), (CX, 1), (CX + 4, 5), (CX + 8, 12)])
    p.ellipse("hat_fur", CX, 13, 10.5, 3.2)
    p.ink_where("hat_fur", shade(FUR, -0.4), lambda x, y: (x * 3 + y) % 4 == 0)
    p.dot(GOLD, CX, 2)
    face(p, SKIN_OLIVE, brow=HAIR_BLACK, stern=True, mouth="frown")
    # Narrow eyes.
    p.dot(SKIN_OLIVE, CX - 4, 20)
    p.dot(SKIN_OLIVE, CX + 3, 20)
    p.hline(K, CX - 5, CX - 3, 19)
    p.hline(K, CX + 2, CX + 4, 19)
    return p


def caesar(color):
    p = _base(color, SKIN_OLIVE)
    p.material("toga", rgb("eeeae0"))
    p.material("stripe", rgb("6a1a7a"))
    p.material("hair", HAIR_BROWN)
    p.material("laurel", GREEN)
    neck(p, "skin")
    body(p, "toga")
    # Toga drape across the chest with the purple border of a senator.
    p.poly("stripe", [(CX - 18, 41), (CX - 14, 38), (CX + 13, 48), (CX + 7, 48)])
    p.poly("toga", [(CX - 17, 42), (CX - 14, 40), (CX + 10, 48), (CX + 8, 48)])
    p.ink_where("toga", rgb("c0bcb0"), lambda x, y: (x - y) % 5 == 0 and y > 38)
    head(p, "skin", wide=-0.3)
    hairline(p, "hair", 14)
    p.ink_where("hair", shade(HAIR_BROWN, 0.3), lambda x, y: (x + y) % 3 == 0)
    # Laurel wreath: leaves along the brow.
    for x in range(CX - 8, CX + 9):
        y = 13 + abs(x - CX) // 3
        p.put("laurel", x, y)
        if x % 2 == 0:
            p.put("laurel", x, y - 1)
    p.ink_where("laurel", rgb("70c050"), lambda x, y: x % 3 == 0)
    face(p, SKIN_OLIVE, brow=HAIR_BROWN, stern=False, mouth="flat")
    # Thin, sharp features.
    p.dot(shade(SKIN_OLIVE, -0.3), CX - 5, 25)
    p.dot(shade(SKIN_OLIVE, -0.3), CX + 4, 25)
    return p


def ivan(color):
    p = _base(color, SKIN_LIGHT)
    p.material("robe", rgb("b02020"))
    p.material("fur", FUR)
    p.material("cap", GOLD)
    p.material("hair", HAIR_DARK_BROWN)
    neck(p, "skin")
    body(p, "robe")
    p.ink_where("robe", GOLD, lambda x, y: (x * 2 + y) % 7 == 0)
    p.ellipse("fur", CX, 39, 15, 3.4)
    head(p, "skin", wide=-0.3)
    p.ellipse("hair", CX - 8, 20, 2.4, 6)
    p.ellipse("hair", CX + 8, 20, 2.4, 6)
    beard(p, "hair", "long")
    p.ink_where("hair", shade(HAIR_DARK_BROWN, 0.25), lambda x, y: (x + y) % 3 == 0 and y > 27)
    # Cap of Monomakh: gold filigree dome, sable brim, a cross on top.
    p.ellipse("cap", CX, 11, 8, 6.4)
    p.ellipse("fur", CX, 14.5, 10.4, 2.6)
    p.ink_where("cap", GOLD_DARK, lambda x, y: (x + y) % 3 == 0)
    p.dot(RED, CX - 3, 10)
    p.dot(JADE, CX + 3, 10)
    p.vline(GOLD, CX, 1, 5)
    p.hline(GOLD, CX - 1, CX + 1, 2)
    face(p, SKIN_LIGHT, eye=rgb("2a2a3a"), brow=HAIR_DARK_BROWN, stern=True, mouth="flat")
    p.hline(shade(SKIN_LIGHT, -0.35), CX - 1, CX + 1, 17)  # a furrowed brow
    return p


def isabella(color):
    p = _base(color, SKIN_FAIR)
    p.material("gown", rgb("1c1c2a"))
    p.material("bodice", rgb("8a1a2a"))
    p.material("veil", rgb("f0ece0"))
    p.material("hair", HAIR_BROWN)
    p.material("crown", GOLD)
    neck(p, "skin", half=3)
    body(p, "gown", width=17)
    p.poly("bodice", [(CX - 7, 37), (CX + 7, 37), (CX + 5, 48), (CX - 5, 48)])
    p.ink_where("bodice", GOLD, lambda x, y: x == CX or (y % 3 == 0 and abs(x - CX) < 4))
    # Veil falling behind the head to the shoulders.
    p.poly("veil", [(CX - 9, 14), (CX + 9, 14), (CX + 12, 36), (CX + 7, 37), (CX - 7, 37), (CX - 12, 36)])
    head(p, "skin", female=True)
    p.ellipse("hair", CX, 13.5, 7.4, 4)
    p.rect("hair", CX - 7, 14, 2, 6)
    p.rect("hair", CX + 6, 14, 2, 6)
    p.ellipse("skin", CX, 21.5, 5.6, 7.5, only={"hair"})
    p.poly("crown", [(CX - 7, 11), (CX + 7, 11), (CX + 7, 6), (CX + 5, 8), (CX + 3, 5), (CX, 7), (CX - 3, 5),
                     (CX - 5, 8), (CX - 7, 6)])
    p.dot(RED, CX, 9)
    p.dot(GREEN, CX - 4, 9)
    p.dot(GREEN, CX + 4, 9)
    face(p, SKIN_FAIR, eye=rgb("4a6a9a"), brow=HAIR_BROWN, female=True, mouth="flat")
    p.vline(GOLD, CX, 32, 34)  # a pendant cross
    p.hline(GOLD, CX - 1, CX + 1, 33)
    return p


def shaka(color):
    p = _base(color, SKIN_DARK)
    p.material("pelt", rgb("d8a040"))
    p.material("feather", rgb("1a1a1a"))
    p.material("band", rgb("e8dcc0"))
    p.material("hair", HAIR_BLACK)
    p.material("shield", WHITE)
    neck(p, "skin", half=5)
    body(p, "skin", width=19)
    # Leopard-skin cape over one shoulder.
    p.poly("pelt", [(CX - 20, 41), (CX - 12, 36), (CX - 4, 38), (CX + 4, 48), (CX - 21, 48)])
    p.ink_where("pelt", rgb("4a2a10"), lambda x, y: (x * 5 + y * 3) % 7 == 0)
    # Chest muscle shading.
    p.ink_where("skin", shade(SKIN_DARK, -0.3), lambda x, y: y == 42 and CX - 1 < x < CX + 9)
    # Cowhide shield edge on the right.
    p.ellipse("shield", CX + 22, 42, 6, 12)
    p.ink_where("shield", rgb("4a2a10"), lambda x, y: ((x // 3) * 5 + (y // 3) * 3) % 4 == 0)
    p.rect("band", CX + 21, 30, 1, 24)  # the shield's center stick
    head(p, "skin")
    hairline(p, "hair", 14)
    p.rect("band", CX - 8, 13, 17, 2)
    p.ink_where("band", rgb("6a4a2a"), lambda x, y: x % 3 == 0)
    # Crane and ostrich feathers.
    p.poly("feather", [(CX - 5, 12), (CX - 3, 12), (CX - 6, 1), (CX - 8, 2)])
    p.poly("feather", [(CX + 3, 12), (CX + 5, 12), (CX + 8, 2), (CX + 6, 1)])
    p.poly("feather", [(CX - 1, 12), (CX + 1, 12), (CX + 1, 3), (CX - 1, 3)])
    face(p, SKIN_DARK, eye=rgb("1a0e06"), brow=HAIR_BLACK, stern=True, mouth="frown")
    p.dot(WHITE, CX - 4, 20)
    p.dot(WHITE, CX + 2, 20)
    return p


def pedro(color):
    p = _base(color, SKIN_LIGHT)
    p.material("coat", rgb("1a2a5a"))
    p.material("sash", rgb("2a9a3a"))
    p.material("epaulette", GOLD)
    p.material("collar", rgb("1a2a5a"))
    p.material("hair", rgb("d8d8d0"))
    neck(p, "skin")
    body(p, "coat")
    p.poly("collar", [(CX - 7, 34), (CX + 7, 34), (CX + 7, 38), (CX - 7, 38)])
    p.ink_where("collar", GOLD, lambda x, y: y == 37)
    # Imperial sash, green with a yellow stripe, across the chest.
    p.poly("sash", [(CX - 16, 39), (CX - 12, 37), (CX + 14, 48), (CX + 8, 48)])
    p.ink_where("sash", rgb("f0d040"), lambda x, y: (x - CX) * 2 - (y - 36) * 4 in range(-3, 4))
    p.ellipse("epaulette", CX - 15, 40, 4.5, 2.2)
    p.ellipse("epaulette", CX + 15, 40, 4.5, 2.2)
    head(p, "skin")
    hairline(p, "hair", 13)
    p.ellipse("hair", CX - 8, 18, 2.2, 4.5)
    p.ellipse("hair", CX + 8, 18, 2.2, 4.5)
    # A big white patriarch's beard.
    beard(p, "hair", "long")
    p.ink_where("hair", rgb("a8a8a0"), lambda x, y: (x + y) % 3 == 0 and y > 27)
    face(p, SKIN_LIGHT, eye=EYE_BLUE, brow=rgb("c8c8c0"), mouth="flat")
    p.dot(GOLD, CX - 5, 44)
    p.dot(rgb("2a9a3a"), CX - 5, 43)
    return p


def pachacuti(color):
    p = _base(color, SKIN_TAN)
    p.material("tunic", rgb("c03028"))
    p.material("tocapu", rgb("e8c040"))
    p.material("hair", HAIR_BLACK)
    p.material("band", rgb("e8c040"))
    p.material("fringe", rgb("d02020"))
    p.material("spool", GOLD)
    p.material("plume", rgb("f0f0e8"))
    neck(p, "skin")
    body(p, "tunic")
    # Unku tunic with a band of checkered tocapu squares.
    p.rect("tocapu", CX - 18, 41, 37, 4)
    p.ink_where("tocapu", K, lambda x, y: (x // 2 + y // 2) % 2 == 0)
    p.ink_where("tunic", rgb("2a2a6a"), lambda x, y: y == 40 or y == 45)
    head(p, "skin", wide=0.2)
    hairline(p, "hair", 15)
    p.rect("hair", CX - 8, 15, 2, 7)
    p.rect("hair", CX + 7, 15, 2, 7)
    # Llautu headband with the royal red fringe (mascapaicha) and a feather.
    p.rect("band", CX - 8, 12, 17, 3)
    p.ink_where("band", rgb("2a6a2a"), lambda x, y: x % 3 == 0)
    p.rect("fringe", CX - 4, 15, 9, 3)
    p.ink_where("fringe", rgb("8a1010"), lambda x, y: x % 2 == 0)
    p.poly("plume", [(CX - 1, 12), (CX + 1, 12), (CX + 3, 3), (CX + 1, 3)])
    p.vline(K, CX + 2, 4, 6)
    # Large gold ear spools.
    p.ellipse("spool", CX - 8, 23, 2.2, 2.2)
    p.ellipse("spool", CX + 8, 23, 2.2, 2.2)
    face(p, SKIN_TAN, brow=HAIR_BLACK, stern=True, mouth="flat")
    p.dot(shade(GOLD, -0.4), CX - 8, 23)
    p.dot(shade(GOLD, -0.4), CX + 8, 23)
    return p


def kupe(color):
    p = _base(color, SKIN_BROWN)
    p.material("cloak", rgb("8a5a2a"))
    p.material("feather", rgb("d84a2a"))
    p.material("hair", HAIR_BLACK)
    p.material("pendant", rgb("40c090"))
    p.material("comb", rgb("e8dcc0"))
    neck(p, "skin", half=5)
    body(p, "skin", width=19)
    # Feather cloak (kahu huruhuru) over the shoulders.
    p.poly("cloak", [(CX - 20, 40), (CX - 10, 36), (CX + 10, 36), (CX + 20, 40), (CX + 21, 48), (CX + 9, 48),
                     (CX + 5, 40), (CX - 5, 40), (CX - 9, 48), (CX - 21, 48)])
    p.ink_where("cloak", rgb("d84a2a"), lambda x, y: (x + y * 3) % 4 == 0)
    p.ink_where("cloak", rgb("f0e0a0"), lambda x, y: (x * 3 + y) % 7 == 0)
    # Greenstone (pounamu) hei-tiki pendant on a cord.
    p.ellipse("pendant", CX, 43, 2, 2.6)
    head(p, "skin", wide=0.4)
    hairline(p, "hair", 14)
    # Topknot with a bone comb.
    p.ellipse("hair", CX, 8, 3.6, 3.6)
    p.rect("comb", CX - 3, 5, 6, 2)
    face(p, SKIN_BROWN, eye=rgb("1a0e06"), brow=HAIR_BLACK, stern=True, mouth="flat")
    # Ta moko: spiral lines on the chin and cheeks.
    ink = rgb("2a1a10")
    for x0 in (CX - 6, CX + 3):
        p.hline(ink, x0, x0 + 2, 23)
        p.dot(ink, x0 + (0 if x0 < CX else 2), 24)
        p.hline(ink, x0, x0 + 2, 25)
    p.vline(ink, CX - 1, 29, 30)
    p.vline(ink, CX + 1, 29, 30)
    p.dot(ink, CX, 31)
    p.vline(rgb("3a2a1a"), CX - 3, 37, 41)
    p.vline(rgb("3a2a1a"), CX + 3, 37, 41)
    return p


def generic(color):
    """Fallback for a civilization without its own recipe: a crowned bust."""
    p = _base(color, SKIN_LIGHT)
    p.material("robe", color)
    p.material("hair", HAIR_BROWN)
    p.material("crown", GOLD)
    neck(p, "skin")
    body(p, "robe")
    head(p, "skin")
    hairline(p, "hair", 15)
    p.poly("crown", [(CX - 7, 13), (CX + 7, 13), (CX + 7, 8), (CX + 4, 10), (CX, 6), (CX - 4, 10), (CX - 7, 8)])
    face(p, SKIN_LIGHT)
    return p


LEADERS = {
    "americans": lincoln, "arabs": saladin, "aztecs": montezuma, "barbarians": bandit, "chinese": qin,
    "egyptians": ramesses, "english": elizabeth, "french": napoleon, "germans": bismarck, "greeks": alexander,
    "indians": ashoka, "japanese": tokugawa, "mongols": temujin, "romans": caesar, "russians": ivan,
    "spanish": isabella, "zulus": shaka,
    "brazilians": pedro, "incas": pachacuti, "polynesians": kupe,
}


def portrait(civ_id: str, info: dict) -> Canvas:
    color = rgb(str(info.get("color", "#808080")).lstrip("#"))
    return LEADERS.get(civ_id, generic)(color).render()


def main(argv: list[str]) -> int:
    out = gs.Writer("--force" in argv)
    sheet: list[tuple[str, Canvas]] = []
    for folder in sorted((gs.OUT / "civilizations").iterdir()):
        info_path = folder / "info.yaml"
        if not info_path.exists():
            continue
        info = yaml.safe_load(info_path.read_text(encoding="utf-8")) or {}
        img = portrait(folder.name, info)
        out.save(img, f"civilizations/{folder.name}", "leader.png")
        sheet.append((folder.name, img))
    out.write_markers()
    if "--preview" in argv:
        path = Path(argv[argv.index("--preview") + 1])
        k, cols = 4, 6
        rows = (len(sheet) + cols - 1) // cols
        cv = Canvas(cols * (SIZE * k + 8), rows * (SIZE * k + 8), rgb("101018"))
        for i, (_, img) in enumerate(sheet):
            cv.blit(img.scaled(k), (i % cols) * (SIZE * k + 8) + 4, (i // cols) * (SIZE * k + 8) + 4)
        cv.save(path)
    print(f"leaders: {len(sheet)} portraits")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
