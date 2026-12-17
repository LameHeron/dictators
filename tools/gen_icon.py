#!/usr/bin/env python3
"""Generate the application icon for every desktop platform.

The icon is DOS-era pixel art in the style of the rest of the game: a stern
dictator in a peaked cap, sunglasses and medals, in front of red propaganda
sun rays inside a gold frame. It is drawn on a 32x32 grid (with a separate,
simplified 16x16 drawing for the smallest sizes) and scaled up with nearest
filtering, so every size stays crisp.

Outputs (apps/desktop/icons/):
  icon.png        512x512, Godot project icon (window/taskbar icon on Linux
                  and Windows, fallback for exports)
  icon.ico        Windows: 16, 24, 32, 48, 64, 128, 256
  icon.icns       macOS: 16..1024 (macOS style: rounded tile with margin)
  linux/<N>x<N>/dictators.png   hicolor sizes for a .desktop entry
  dictators.desktop             Linux desktop entry

Usage: tools/gen_icon.py [--preview out.png]
"""
from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
OUT_DIR = ROOT / "apps" / "desktop" / "icons"

PALETTE = {
    ".": None,
    "K": (0, 0, 0),           # outline
    "R": (168, 0, 0),         # red ray
    "D": (96, 0, 0),          # dark red ray / mouth
    "Y": (252, 220, 84),      # gold
    "O": (168, 100, 0),       # dark gold
    "g": (92, 124, 36),       # uniform green
    "G": (56, 84, 20),        # uniform shadow
    "S": (252, 184, 128),     # skin
    "s": (200, 120, 80),      # skin shadow
    "W": (252, 252, 252),     # glint
    "B": (84, 84, 252),       # lens glint / ribbon
}

# 24 columns. Placed at (4, 4) on the 32x32 tile; the uniform runs on to the frame.
FIGURE_32 = [
    "......KKKKKKKKKKKK......",
    "....KKggggggggggggKK....",
    "...KggggggOYYOggggggK...",
    "..KgggggggYRRYgggggggK..",
    "..KGggggggYRRYggggggGK..",
    "..KGGgggggOYYOgggggGGK..",
    "...KYOYOYOYOYOYOYOYOK...",
    "...KKKKKKKKKKKKKKKKKK...",
    ".....KsSSSSSSSSSSsK.....",
    ".....KSKKSSSSSSKKSK.....",
    ".....KKKKKKSSKKKKKK.....",
    ".....KKWBKKKKKWBKKK.....",
    ".....KsKKKSSSSKKKsK.....",
    ".....KSSSSSssSSSSSK.....",
    ".....KsSSSSssSSSSsK.....",
    ".....KSSKKKKKKKKSSK.....",
    "....KKKKKKKKKKKKKKKK....",
    ".....KsSSSSDDSSSSsK.....",
    "......KsSSSSSSSSsK......",
    ".......KKsSSSSsKK.......",
    "...KKGGgKYsSSsYKgGGKK...",
    "..KGgggggKYKKYKgggggGK..",
    ".KYYYgggggKYYKgggggYYYK.",
    "KOYOYgRYBggKKgggggggOYOK",
    "KGgggYgYgggYgggggggggggK",
    "KGggggggggggggggggggggGK",
    "KGgggggggggYgggggggggggK",
]

# Simplified 16x16 figure (12 columns, placed at (2, 2) inside the 2px frame).
FIGURE_16 = [
    "..KKKKKKKK..",
    ".KgggYYgggK.",
    "KgggYRRYgggK",
    "KYOYOYOYOYOK",
    ".KKKKKKKKKK.",
    "..KKKSSKKK..",
    "..KWKKKKWK..",
    "..KSSssSSK..",
    ".KKKKKKKKKK.",
    "..KSSDDSSK..",
    ".KgKSSSSKgK.",
    "KYYgKYYKgYYK",
]


def rays(size: int) -> Image.Image:
    """Red propaganda sun rays from a point behind the head."""
    import math

    img = Image.new("RGBA", (size, size))
    cx, cy = size / 2 - 0.5, size * 0.42
    n = 16
    for y in range(size):
        for x in range(size):
            a = math.atan2(y - cy, x - cx)
            k = int((a + math.pi) / (2 * math.pi) * n) % 2
            img.putpixel((x, y), PALETTE["R"] + (255,) if k else PALETTE["D"] + (255,))
    return img


def tile(size: int, figure: list[str], at: tuple[int, int], radius: int) -> Image.Image:
    """A rounded tile: gold frame, red rays, the figure on top."""
    img = rays(size)
    fx, fy = at
    for j, row in enumerate(figure):
        assert len(row) == len(figure[0]), (j, row)
        for i, ch in enumerate(row):
            c = PALETTE[ch]
            if c is not None:
                img.putpixel((fx + i, fy + j), c + (255,))
    # Uniform continues down to the frame below the drawn figure.
    last = figure[-1]
    for y in range(fy + len(figure), size):
        for i, ch in enumerate(last):
            c = PALETTE[ch]
            if c is not None:
                img.putpixel((fx + i, y), c + (255,))
    # Frame: outer black, gold, dark gold. Corners rounded by `radius`.
    def inside(x: int, y: int, inset: int) -> bool:
        lo, hi = inset, size - 1 - inset
        if x < lo or y < lo or x > hi or y > hi:
            return False
        r = max(radius - inset, 0)
        cx = min(max(x, lo + r), hi - r)
        cy = min(max(y, lo + r), hi - r)
        return (x - cx) ** 2 + (y - cy) ** 2 <= r * r + r * 0.6

    for y in range(size):
        for x in range(size):
            if not inside(x, y, 0):
                img.putpixel((x, y), (0, 0, 0, 0))
            elif not inside(x, y, 1):
                img.putpixel((x, y), PALETTE["K"] + (255,))
            elif not inside(x, y, 2):
                img.putpixel((x, y), PALETTE["Y"] + (255,))
            elif size >= 32 and not inside(x, y, 3):
                img.putpixel((x, y), PALETTE["O"] + (255,))
    return img


def art32() -> Image.Image:
    return tile(32, FIGURE_32, (4, 4), 5)


def art16() -> Image.Image:
    return tile(16, FIGURE_16, (2, 2), 3)


def render(size: int, margin: float = 0.0) -> Image.Image:
    """Icon at `size` pixels. Integer nearest upscale of the best base drawing;
    `margin` (fraction per side) leaves transparent space around the tile."""
    inner = round(size * (1 - 2 * margin))
    base = art16() if inner < 32 else art32()
    scale = max(inner // base.width, 1)
    scaled = base.resize((base.width * scale, base.height * scale), Image.NEAREST)
    if scaled.width != inner:
        scaled = scaled.resize((inner, inner), Image.NEAREST)
    out = Image.new("RGBA", (size, size))
    off = (size - inner) // 2
    out.paste(scaled, (off, off))
    return out


def main(argv: list[str]) -> int:
    if "--preview" in argv:
        path = Path(argv[argv.index("--preview") + 1])
        sheet = Image.new("RGBA", (1024 + 256 + 64 + 32 + 16 + 5 * 16, 1024), (60, 60, 60, 255))
        x = 0
        for s in (1024, 256, 64, 32, 16):
            sheet.paste(render(s, 0.1 if s == 1024 else 0.0), (x, 0))
            x += s + 16
        sheet.save(path)
        return 0

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    render(512).save(OUT_DIR / "icon.png")

    ico_sizes = [16, 24, 32, 48, 64, 128, 256]
    ico_imgs = [render(s) for s in ico_sizes]
    ico_imgs[-1].save(OUT_DIR / "icon.ico", format="ICO", sizes=[(s, s) for s in ico_sizes],
                      append_images=ico_imgs[:-1])

    # macOS (Big Sur and later) icons keep ~10% transparent margin around the tile.
    icns = render(1024, 0.1)
    icns.save(OUT_DIR / "icon.icns", format="ICNS",
              append_images=[render(s, 0.1) for s in (16, 32, 64, 128, 256, 512)])

    for s in (16, 24, 32, 48, 64, 128, 256, 512):
        d = OUT_DIR / "linux" / f"{s}x{s}"
        d.mkdir(parents=True, exist_ok=True)
        render(s).save(d / "dictators.png")
    (OUT_DIR / "dictators.desktop").write_text(
        "[Desktop Entry]\n"
        "Type=Application\n"
        "Name=Dictators\n"
        "Comment=Turn-based strategy in the spirit of Civilization 1\n"
        "Exec=Dictators.x86_64\n"
        "Icon=dictators\n"
        "Categories=Game;StrategyGame;\n"
        "Terminal=false\n"
    )
    print(f"icons written to {OUT_DIR.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
