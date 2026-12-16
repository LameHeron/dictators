#!/usr/bin/env python3
"""Generate the pixel-art interface: 9-slice frames for panels, dialogs and
buttons, yield icons, and an icon.png for every buildable or researchable game
object (buildings, wonders, techs, civics, governments, beliefs, specialists).

Original art in the same style as tools/gen_sprites.py (whose canvas and palette
it reuses). Output is deterministic.

Output:
  assets/ui/frames/<name>.png       9-slice textures, drawn at 1x and saved at 2x;
                                    margins.json holds their 9-slice margins
  assets/ui/yields/<yield>.png      12x12 icons saved at 2x
  assets/ui/citizens/<mood>.png     citizen figures (happy, content, unhappy)
  assets/objects/civilizations/<id>/leader.png  48x48 leader portraits (drawn by tools/gen_leaders.py)
  assets/objects/<type>/<id>/icon.png  24x24 object icons (12x12 at 2x),
                                       listed in the folder's sprite.yaml

Usage: tools/gen_ui.py [--force] [--preview out.png]
"""
from __future__ import annotations

import sys
from pathlib import Path

import yaml

sys.path.insert(0, str(Path(__file__).resolve().parent))
import gen_leaders  # noqa: E402
import gen_sprites as gs  # noqa: E402
from gen_sprites import Canvas, rgb, shade, template  # noqa: E402

ROOT = gs.ROOT
UI = ROOT / "assets" / "ui"
SCALE = 2

BLACK = rgb("05070f")
NAVY = rgb("1b2142")
NAVY_DARK = rgb("10142a")
NAVY_LIGHT = rgb("2c3568")
STEEL = rgb("8b9bd6")
STEEL_DARK = rgb("3a4580")
GOLD = rgb("e0b040")
GOLD_LIGHT = rgb("ffe08a")
GOLD_DARK = rgb("8a6420")

# ------------------------------------------------------------------ frames


def bevel(cv: Canvas, x: int, y: int, w: int, h: int, light, dark) -> None:
    for xx in range(x, x + w):
        cv.set(xx, y, light)
        cv.set(xx, y + h - 1, dark)
    for yy in range(y, y + h):
        cv.set(x, yy, light)
        cv.set(x + w - 1, yy, dark)


def stud(cv: Canvas, x: int, y: int) -> None:
    """A small gold diamond used on frame corners."""
    for dx, dy, c in ((1, 0, GOLD_LIGHT), (0, 1, GOLD), (1, 1, GOLD_LIGHT), (2, 1, GOLD_DARK), (1, 2, GOLD_DARK)):
        cv.set(x + dx, y + dy, c)


def frame_panel() -> Canvas:
    cv = Canvas(16, 16, NAVY)
    cv.frame(0, 0, 16, 16, BLACK)
    bevel(cv, 1, 1, 14, 14, STEEL, STEEL_DARK)
    return cv


def frame_dialog() -> Canvas:
    cv = Canvas(24, 24, NAVY)
    cv.frame(0, 0, 24, 24, BLACK)
    bevel(cv, 1, 1, 22, 22, GOLD_LIGHT, GOLD_DARK)
    cv.frame(2, 2, 20, 20, GOLD)
    bevel(cv, 3, 3, 18, 18, GOLD_DARK, GOLD_LIGHT)
    cv.frame(4, 4, 16, 16, BLACK)
    for x, y in ((0, 0), (21, 0), (0, 21), (21, 21)):
        cv.rect(x, y, 3, 3, GOLD_DARK)
        stud(cv, x, y)
    return cv


def frame_gold() -> Canvas:
    """Picture frame for big events: wide gilded bevel."""
    cv = Canvas(24, 24, NAVY_DARK)
    shades = [BLACK, GOLD_LIGHT, GOLD_LIGHT, GOLD, GOLD, GOLD_DARK, BLACK]
    for i, c in enumerate(shades):
        cv.frame(i, i, 24 - 2 * i, 24 - 2 * i, c)
    for i in (2, 4):
        for xx in range(i, 24 - i, 3):
            cv.set(xx, i, GOLD_DARK)
            cv.set(xx, 23 - i, GOLD_LIGHT)
    return cv


def button(fill, light, dark, pressed: bool = False) -> Canvas:
    cv = Canvas(12, 12, fill)
    cv.frame(0, 0, 12, 12, BLACK)
    if pressed:
        bevel(cv, 1, 1, 10, 10, dark, light)
    else:
        bevel(cv, 1, 1, 10, 10, light, dark)
        for xx in range(2, 10):
            cv.set(xx, 2, shade(fill, 0.15))
    return cv


def card(fill, accent, border) -> Canvas:
    cv = Canvas(12, 12, fill)
    cv.frame(0, 0, 12, 12, border)
    for yy in range(1, 11):
        cv.set(1, yy, accent)
    return cv


def ribbon() -> Canvas:
    """Title banner with notched ends (9-slice, margins 6 x 3)."""
    w, h = 18, 12
    cv = Canvas(w, h)
    body = rgb("7a1e1e")
    for y in range(h):
        for x in range(w):
            notch = (x < 3 or x >= w - 3) and abs(y - h // 2) <= (2 - min(x, w - 1 - x))
            if not notch:
                cv.set(x, y, body)
    out = cv.outline(BLACK)
    for x in range(3, w - 3):
        out.set(x, 1, GOLD)
        out.set(x, h - 2, GOLD_DARK)
    return out


def bar(fill) -> Canvas:
    cv = Canvas(6, 6, fill)
    cv.frame(0, 0, 6, 6, BLACK)
    for x in range(1, 5):
        cv.set(x, 1, shade(fill, 0.3))
    return cv


PARCH = rgb("e6d3a8")
PARCH_DARK = rgb("cdb483")
INK = rgb("6a4020")


def parchment() -> Canvas:
    """A seamless parchment tile with fibres and stains (tiled as a background)."""
    import random
    rng = random.Random(42)
    cv = Canvas(48, 48, PARCH)
    for i in range(220):
        x, y = rng.randrange(48), rng.randrange(48)
        cv.set(x, y, shade(PARCH, -0.06) if i % 3 else shade(PARCH, 0.25))
    for i in range(14):
        x, y = rng.randrange(48), rng.randrange(48)
        for k in range(rng.randint(3, 7)):
            cv.set((x + k) % 48, (y + (k // 3)) % 48, shade(PARCH, -0.1))
    return cv


def node(fill, border, inner) -> Canvas:
    cv = Canvas(12, 12, fill)
    cv.frame(0, 0, 12, 12, border)
    bevel(cv, 1, 1, 10, 10, inner, shade(fill, -0.15))
    return cv


def ornate_button(top, bottom, light, mid, dark, pressed: bool = False) -> Canvas:
    """Dark (or gilded) plate in a thin gold frame with curled corners."""
    w, h = 26, 18
    cv = Canvas(w, h, top)
    for y in range(h):   # vertical gradient fill
        t = y / (h - 1)
        c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)) + (255,)
        for x in range(w):
            cv.set(x, y, c)
    cv.frame(0, 0, w, h, BLACK)
    # Gold frame: bright verticals, mid top, dark bottom (swapped when pressed).
    hi, lo = (dark, light) if pressed else (light, dark)
    for x in range(1, w - 1):
        cv.set(x, 1, mid if not pressed else dark)
        cv.set(x, h - 2, lo)
    for y in range(1, h - 1):
        cv.set(1, y, hi)
        cv.set(w - 2, y, hi)
    cv.frame(2, 2, w - 4, h - 4, shade(top, -0.45))
    # Curls in the lower corners and small ticks in the upper ones.
    for (x, y) in ((3, h - 4), (4, h - 4), (5, h - 4), (3, h - 5), (6, h - 3)):
        cv.set(x, y, mid)
        cv.set(w - 1 - x, y, mid)
    for (x, y) in ((3, 3), (4, 3), (3, 4)):
        cv.set(x, y, light)
        cv.set(w - 1 - x, y, light)
    return cv


def divider() -> Canvas:
    """Ornament for between groups of buttons: fading gold line with a double curl."""
    w, h = 96, 9
    cv = Canvas(w, h)
    cx = w // 2
    for x in range(w):
        a = max(0.0, 1.0 - abs(x - cx) / (w / 2))
        if a > 0.08:
            c = GOLD_DARK if a < 0.5 else GOLD
            cv.set(x, h // 2, c[:3] + (int(255 * min(1.0, a * 1.4)),))
    curl = ["..ggg...ggg..", ".g...g.g...g.", ".g.g.g.g.g.g.", "..gg.g.g.gg..", ".....ggg....."]
    for yy, row in enumerate(curl):
        for xx, ch in enumerate(row):
            if ch == "g":
                cv.set(cx - 6 + xx, 2 + yy, GOLD_LIGHT if yy < 2 else GOLD)
    for x in range(cx - 8, cx + 9):
        cv.set(x, h // 2, (0, 0, 0, 0)) if cx - 7 < x < cx + 7 else None
    return cv


FRAMES = {
    "parchment_frame": (lambda: node(PARCH, INK, PARCH_DARK), 3),
    "node": (lambda: node(rgb("f1e2bd"), INK, rgb("fff4d8")), 3),
    "node_known": (lambda: node(rgb("c9dfa8"), rgb("3a6a20"), rgb("e4f4c8")), 3),
    "node_current": (lambda: node(rgb("f6e08a"), GOLD_DARK, GOLD_LIGHT), 3),
    "node_available": (lambda: node(rgb("f1e2bd"), rgb("8a4a20"), rgb("fff4d8")), 3),
    "node_locked": (lambda: node(rgb("cfc3a6"), rgb("8a7a60"), rgb("ddd2b6")), 3),
    "node_path": (lambda: node(rgb("f4e6b0"), rgb("c08a20"), rgb("fff0c0")), 3),
    # name: (canvas factory, 9-slice margin in 1x pixels)
    "panel": (frame_panel, 3),
    "dialog": (frame_dialog, 6),
    "gold": (frame_gold, 7),
    "button": (lambda: ornate_button(rgb("44444a"), rgb("2a2a30"), GOLD_LIGHT, GOLD, GOLD_DARK), 6),
    "button_hover": (lambda: ornate_button(rgb("55555c"), rgb("34343a"), rgb("fff0b0"), GOLD_LIGHT, GOLD), 6),
    "button_pressed": (lambda: ornate_button(rgb("26262a"), rgb("36363c"), GOLD_LIGHT, GOLD, GOLD_DARK, True), 6),
    "button_disabled": (lambda: ornate_button(rgb("303034"), rgb("242428"), rgb("7a6a48"), rgb("5c5038"), rgb("3a3224")), 6),
    "button_primary": (lambda: ornate_button(rgb("b89a5c"), rgb("7c6030"), rgb("fff0b0"), GOLD_LIGHT, GOLD_DARK), 6),
    "button_primary_hover": (lambda: ornate_button(rgb("ccb070"), rgb("8c7038"), rgb("fff8d0"), GOLD_LIGHT, GOLD), 6),
    "button_primary_pressed": (lambda: ornate_button(rgb("7c6030"), rgb("a08448"), rgb("fff0b0"), GOLD_LIGHT, GOLD_DARK, True), 6),
    "card": (lambda: card(rgb("222a52"), STEEL_DARK, rgb("0c0f22")), 3),
    "card_hover": (lambda: card(rgb("2e3870"), GOLD, GOLD_DARK), 3),
    "card_selected": (lambda: card(rgb("3a3a20"), GOLD_LIGHT, GOLD), 3),
    "ribbon": (ribbon, 5),
    "bar_bg": (lambda: bar(rgb("0c0f22")), 2),
}

# ------------------------------------------------------------------ yield icons

YIELDS = {
    "food": [".y.y.y..", "..yyy...", ".yyyyy..", "..yyy...", "...b....", "..yyy...", ".yyyyy..", "y.yyy.y."],
    "shields": ["..mmmm..", ".mllllm.", ".mmmmmm.", "...bb...", "...bb...", "...bb...", "...bb...", "...nn..."],
    "trade": ["..y.....", ".yy.....", "yyyyyyy.", ".yy.....", ".....cc.", "ccccccc.", ".....cc.", "......c."],
    "science": ["...KK...", "...ll...", "...ll...", "..lccl..", ".lcccel.", "lcceccel", "lccccccl", ".llllll."],
    "gold": ["..oooo..", ".oyyyyo.", "oyywyyyo", "oywyyyyo", "oyyyyyyo", "oyyyyyyo", ".oyyyyo.", "..oooo.."],
    "culture": ["...pp...", "..pppp..", ".pp..pp.", "pp.pp.pp", "pp.pp.pp", ".pp..pp.", "..pppp..", "...pp..."],
    "faith": ["...ww...", "..wwww..", "wwwwwwww", ".wwwwww.", "..wwww..", ".ww..ww.", "ww....ww", "........"],
    "luxury": ["..pppp..", ".pwppqp.", "pppppqqp", ".pppqqp.", "..ppqp..", "...pp...", "........", "........"],
}

# ------------------------------------------------------------------ object icons

# Pictograms (8x8) combined with a colored round badge per object type.
MOTIFS = {
    "book": ["........", "ll....ll", "lwllllwl", "lwwllwwl", "lKwllwKl", "lwwllwwl", "llllllll", "...bb..."],
    "flask": YIELDS["science"],
    "gear": ["..m..m..", ".mmmmmm.", "mmllllmm", ".ml..lm.", ".ml..lm.", "mmllllmm", ".mmmmmm.", "..m..m.."],
    "coin": YIELDS["gold"],
    "temple": ["...yy...", "..yyyy..", ".llllll.", ".l.ll.l.", ".l.ll.l.", ".l.ll.l.", "llllllll", "mmmmmmmm"],
    "sword": [".......l", "......l.", ".....l..", "....l...", ".y.l....", "..y.....", ".n.y....", "n......."],
    "shield": [".rrrrrr.", "rrwrrwrr", "rrrrrrrr", "rrwwwwrr", ".rrrrrr.", "..rrrr..", "...rr...", "........"],
    "wheel": ["..bbbb..", ".b.bb.b.", "b..bb..b", "bbbnnbbb", "bbbnnbbb", "b..bb..b", ".b.bb.b.", "..bbbb.."],
    "ship": ["...l....", "...ll...", "...lll..", "...llll.", "...b....", "bbbbbbbb", ".bbbbbb.", "cccccccc"],
    "crown": YIELDS["gold"][:0] + ["y..y..y.", "yy.yy.yy", "yyyyyyyy", "yrywyryy", "yyyyyyyy", ".oooooo.", "........", "........"],
    "scroll": [".tttttt.", "tbttttbt", ".tlllll.", ".tttttt.", ".tlllll.", ".tttttt.", "tbttttbt", ".tttttt."],
    "tower": ["l.l.l.l.", "llllllll", ".llllll.", ".lldlll.", ".llllll.", ".lllldl.", ".llllll.", "mmmmmmmm"],
    "wall": ["l.l.l.l.", "llllllll", "lmllmlll", "llllllll", "llmlllml", "llllllll", "lmllmlll", "mmmmmmmm"],
    "house": ["...rr...", "..rrrr..", ".rrrrrr.", "rrrrrrrr", ".tttttt.", ".twttbt.", ".twttbt.", ".tttttt."],
    "wheat": YIELDS["food"],
    "star": ["...yy...", "...yy...", "yyyyyyyy", ".yyyyyy.", "..yyyy..", ".yy..yy.", "yy....yy", "........"],
    "anchor": ["...ll...", "..l..l..", "...ll...", ".llllll.", "...ll...", "l..ll..l", ".l.ll.l.", "..llll.."],
    "hammer": YIELDS["shields"],
    "column": ["llllllll", ".llllll.", "..l.ll..", "..l.ll..", "..l.ll..", "..l.ll..", ".llllll.", "llllllll"],
    "telescope": ["......ll", ".....ll.", "....ll..", "...ll...", "..ll....", ".nn.....", "n..n....", "n...n..."],
    "lightning": ["....yy..", "...yy...", "..yy....", ".yyyyy..", "...yy...", "..yy....", ".yy.....", "y......."],
    "rocket": ["...ww...", "..wwww..", "..wuuw..", "..wwww..", "..wwww..", ".rwwwwr.", "rr.oo.rr", "...yy..."],
    "factory": ["......mm", "......mm", ".m..m.mm", "mmmmmmmm", "mdmdmdmm", "mmmmmmmm", "mdmdmdmm", "mmmmmmmm"],
    "mask": [".yyyyyy.", "yyyyyyyy", "yKKyyKKy", "yyyyyyyy", "yyKyyKyy", ".yyKKyy.", "..yyyy..", "........"],
    "horse": ["..n.n...", "..bbbb..", ".nbbKbb.", ".nbbbbbb", ".nbbb.bb", ".nbb....", "nnbbb...", "........"],
    "mountain": ["...ww...", "..wmmm..", "..mmmmm.", ".mmmdmmm", ".mmddmmm", "mmmmmmmm", "mmmmmmmm", "........"],
    "pickaxe": [".mmmmm..", "m.....m.", "...b....", "...b....", "...b....", "...b....", "...b....", "...n...."],
    "globe": ["..cccc..", ".cggccc.", "ccggcgcc", "cgggcccc", "ccgccggc", "ccccgggc", ".ccccgc.", "..cccc.."],
    "scales": ["...y....", "yyyyyyy.", "y..y..y.", "y..y..y.", "yy.y.yy.", "...y....", "..yyy...", ".yyyyy.."],
    "handshake": ["ss....ss", "sss..sss", ".ssssss.", "..ssss..", "..ssss..", ".ss..ss.", ".uu..uu.", ".uu..uu."],
    "pyramid": ["...yy...", "..yyyo..", "..yyoo..", ".yyyooo.", ".yyyooo.", "yyyyoooo", "yyyyoooo", "tttttttt"],
    "statue": ["..y.y...", "..yyy...", "..ccc...", ".ccccc..", "..ccc...", "..ccc...", ".ccccc..", "mmmmmmm."],
    "garden": [".g.g.g..", "ggggggg.", ".ggpgg..", "lllllll.", "gg.gg.g.", "lllllll.", "ggggggg.", "lllllll."],
    "compass": ["..llll..", ".l.rr.l.", "l..rr..l", "l.lrrl.l", "l.lwwl.l", "l..ww..l", ".l.ww.l.", "..llll.."],
    "lyre": ["y......y", "y......y", ".y.ll.y.", ".yllllY.", "..yllly.", "..yyyy..", "...yy...", "........"],
    "barrel": ["..nnnn..", ".bbbbbb.", ".nnnnnn.", ".bbbbbb.", ".bbbbbb.", ".nnnnnn.", ".bbbbbb.", "..nnnn.."],
    "eye": ["........", "..llll..", ".lwwwwl.", "lwwuuwwl", "lwwuuwwl", ".lwwwwl.", "..llll..", "........"],
    "person": ["...ss...", "...ss...", "..uuuu..", ".suuuus.", "..uuuu..", "..u..u..", "..u..u..", ".nn..nn."],
    "people": [".ss..ss.", ".ss..ss.", "uuu.rrr.", "uuu.rrr.", "uuu.rrr.", ".u...r..", ".u...r..", "nn..nn.."],
    "dove": ["........", "ww...ww.", ".ww.ww..", "..wwwwwy", "...www..", "..www...", ".ww.....", "........"],
}
MOTIFS["chip"] = [".l.l.l..", "dddddd..", "dgggggd.", "dgyyygdl", "ldgyygd.", "dgggggd.", "dddddd..", ".l.l.l.."]
MOTIFS["wafer"] = ["..llll..", ".lcmcml.", "lmcmcmcl", "lcmcmcml", "lmcmcmcl", "lcmcmcml", ".lmcmcl.", "..llll.."]
MOTIFS["plane"] = ["...ll...", "...ll...", "l.llll.l", "llllllll", "...ll...", "...ll...", "..llll..", "...rr..."]
MOTIFS["crane"] = ["llllllll", "l.....l.", "l.....y.", "l.....y.", "l....bbb", "l....bbb", "l.......", "cccccccc"]
MOTIFS["crates"] = ["bbbb....", "bnnb....", "bbbbbbbb", "bnnbbnnb", "bbbbbbbb", "bnnbbnnb", "bbbbbbbb", "mmmmmmmm"]
MOTIFS["lyre"] = ["y......y", "y......y", ".y.ll.y.", ".yllll y".replace(" ", "."), "..yllly.", "..yyyy..", "...yy...", "........"]

MOTIFS["eiffel"] = ["...nn...", "...nn...", "...bb...", "..nbbn..", "..b..b..", ".nb..bn.", ".b....b.", "nn....nn"]
MOTIFS["clock"] = ["...nn...", "..tttt..", ".twwwwt.", ".twKwwt.", ".twwKwt.", ".twwwwt.", ".tttttt.", ".tttttt."]
MOTIFS["skyscraper"] = ["...l....", "...l....", "..lll...", "..lcl...", ".llcll..", ".lclcl..", "llclcll.", "lllllll."]
MOTIFS["dome"] = ["...yy...", "..llll..", ".llllll.", "llllllll", "wlwwlwwl", "wlwwlwwl", "wwwwwwww", "mmmmmmmm"]
MOTIFS["dam"] = ["cccccccc", "cccccccc", "llllllll", ".llllll.", ".lmllml.", "..llll..", "..cccc..", "..cccc.."]
MOTIFS["train"] = ["......m.", "..ddd.m.", "rrrrrddd", "rwwrrddd", "rrrrrddd", "ddddddd.", ".m.m.m..", "llllllll"]

# Badge colors by object type.
BADGE = {
    "buildings": rgb("5a6a9a"),
    "wonders": rgb("b08a30"),
    "projects": rgb("b04030"),
    "techs": rgb("2f6aa0"),
    "civics": rgb("7a3a90"),
    "governments": rgb("a03030"),
    "beliefs": rgb("2f8080"),
    "specialists": rgb("3a7a4a"),
}

# Which pictogram each object gets. Objects not listed fall back to a motif
# chosen from the first matching keyword, then to "star".
MOTIF_OF = {
    # buildings and wonders
    "palace": "crown", "monument": "statue", "granary": "wheat", "city_walls": "wall", "temple": "temple",
    "aqueduct": "column", "barracks": "sword", "library": "book", "university": "telescope", "workshop": "hammer",
    "factory": "factory", "marketplace": "coin", "bank": "scales", "shrine": "star", "cathedral": "temple",
    "amphitheater": "mask", "lighthouse": "tower", "pyramids": "pyramid", "great_library": "book",
    "colossus": "statue", "hanging_gardens": "garden", "space_colony": "rocket",
    "airport": "plane", "seaport": "crane", "industrial_warehouse": "crates",
    # beliefs added with dogma slots
    "pagoda": "temple", "meeting_house": "house", "minaret": "tower", "stupa": "pyramid", "great_cathedral": "temple",
    "missionary_zeal": "scroll", "itinerant_preachers": "person", "religious_unity": "people",
    "defender_of_the_faith": "shield", "crusade": "sword",
    # governments
    "anarchy": "people", "despotism": "sword", "monarchy": "crown", "republic": "scales", "democracy": "people",
    # specialists
    "entertainer": "mask", "scientist": "flask", "engineer": "gear", "merchant": "coin", "priest": "star", "artist": "lyre",
    # techs
    "alphabet": "scroll", "bronze_working": "hammer", "ceremonial_burial": "temple", "horseback_riding": "horse",
    "masonry": "wall", "pottery": "barrel", "warrior_code": "sword", "the_wheel": "wheel", "iron_working": "pickaxe",
    "map_making": "compass", "writing": "book", "code_of_laws": "scales", "mathematics": "gear", "currency": "coin",
    "mysticism": "eye", "monarchy_tech": "crown", "literacy": "book", "trade": "coin", "philosophy": "eye",
    "astronomy": "telescope", "construction": "column", "seafaring": "ship", "bridge_building": "column",
    "feudalism": "shield", "the_republic": "scales", "banking": "coin", "chivalry": "horse", "monotheism": "temple",
    "navigation": "compass", "invention": "gear", "gunpowder": "barrel", "physics": "lightning",
    "theory_of_gravity": "globe", "democracy_tech": "people", "metallurgy": "hammer", "chemistry": "flask",
    "magnetism": "compass", "economics": "scales", "steam_engine": "gear", "railroad": "wheel",
    "industrialization": "factory", "conscription": "shield", "electricity": "lightning", "refining": "barrel",
    "the_corporation": "factory", "electronics": "lightning", "combustion": "gear", "flight": "dove",
    "rocketry": "rocket", "space_flight": "rocket", "geology": "mountain", "mining": "pickaxe",
    # civics
    "oral_tradition": "people", "craftsmanship": "hammer", "early_empire": "crown", "military_tradition": "sword",
    "drama_and_poetry": "mask", "state_workforce": "pickaxe", "political_philosophy": "scales", "theology": "temple",
    "naval_tradition": "anchor", "guilds": "coin", "humanism": "person", "civil_engineering": "column",
    "nationalism": "shield", "urbanization": "house",
    # later eras
    "windmill": "wheel", "watermill": "wheel", "oil_power_plant": "barrel",
    "wafer_plant": "wafer", "chip_fab": "chip", "semiconductors": "wafer", "integrated_circuits": "chip",
    "oil_terminal": "barrel", "lng_terminal": "ship", "gas_power_plant": "lightning", "offshore_engineering": "anchor",
    "solar_farm": "lightning",
    # history, sciences, rubber and plastics, megaprojects
    "history": "scroll", "scientific_theory": "telescope", "vulcanization": "wheel", "archaeology": "pyramid",
    "archaeological_museum": "pyramid", "petrochemical_plant": "barrel",
    "triumphal_arch": "column", "academy_of_sciences": "book", "grand_opera": "lyre",
    "motherland_monument": "statue", "palace_of_science": "tower", "palace_of_the_people": "crown",
    # unique buildings of the civilizations
    "film_studio": "mask", "madrasa": "book", "tlachtli": "temple", "examination_hall": "scroll", "sphinx": "pyramid",
    "royal_dockyard": "anchor", "chateau": "tower", "hansa": "crates", "agora": "column", "stepwell": "wheat",
    "dojo": "sword", "ordu": "horse", "thermae": "column", "lavra": "temple", "mission": "dove", "ikanda": "shield",
    "sambadrome": "mask", "qullqa": "barrel", "marae": "star",
    "fusion_plant": "star",
    "nuclear_plant": "lightning",
    "flood_barrier": "wall",
    "carbon_capture": "garden",
    "arcology": "house",
    "moon_landing": "rocket",
    "space_elevator": "tower",
    "fusion_reactor": "star",
    "arcology_city": "house",
    "manhattan_project": "lightning",
    "satellite_launch": "rocket",
    "eiffel_tower": "eiffel",
    "big_ben": "clock",
    "statue_of_liberty": "statue",
    "trans_siberian": "train",
    "panama_canal": "ship",
    "empire_state": "skyscraper",
    "hoover_dam": "dam",
    "kola_borehole": "pickaxe",
    "sydney_opera": "lyre",
    "apollo_program": "rocket",
    "internet_hub": "globe",
    "large_hadron_collider": "flask",
    "burj_khalifa": "skyscraper",
    "iss": "globe",
    # specialized district buildings
    "stock_exchange": "scales", "shopping_mall": "coin", "research_lab": "flask", "monastery": "book",
    "cinema": "mask", "arsenal": "barrel", "military_academy": "shield", "apartment_block": "house", "park": "garden",
    "coal_power_plant": "lightning", "railway_station": "wheel", "hospital": "house", "sewer_system": "barrel", "stadium": "people", "steel_mill": "factory", "communism": "hammer", "fascism": "sword",
    "great_scientist": "flask", "great_engineer": "gear", "great_general": "sword", "great_prophet": "dove", "great_artist": "lyre",
    "caravan": "coin", "trade_ship": "ship",
    "stonehenge": "column",
    "ziggurat": "pyramid",
    "oracle": "eye",
    "parthenon": "column",
    "great_wall": "wall",
    "pharos": "tower",
    "hagia_sophia": "dome",
    "angkor_wat": "temple",
    "machu_picchu": "mountain",
    "himeji_castle": "tower",
    "sistine_chapel": "mask",
    "taj_mahal": "dome",
    "st_basils": "temple",
    "porcelain_tower": "tower",
    "castle": "wall",
    "printing_house": "book",
    "observatory": "telescope",
    "museum": "statue",
    "crop_rotation": "wheat",
    "forestry": "garden",
    "seismology": "mountain",
    "medicine": "flask",
    "printing_press": "book",
    "steel": "factory",
    "atomic_theory": "flask",
    "replaceable_parts": "gear",
    "sanitation": "house",
    "automobile": "wheel",
    "radio": "lightning",
    "mass_production": "factory",
    "advanced_flight": "rocket",
    "nuclear_fission": "lightning",
    "computers": "gear",
    "jet_propulsion": "rocket",
    "combined_arms": "sword",
    "nuclear_power": "lightning",
    "plastics": "barrel",
    "recycling": "gear",
    "satellites": "globe",
    "the_internet": "globe",
    "robotics": "gear",
    "lasers": "lightning",
    "genetic_engineering": "flask",
    "renewable_energy": "lightning",
    "stealth": "eye",
    "drones": "eye",
    "artificial_intelligence": "eye",
    "superconductors": "lightning",
    "nanotechnology": "gear",
    "fusion_power": "star",
    "climate_engineering": "globe",
    "advanced_robotics": "shield",
    "arcology": "tower",
    "mars_colonization": "rocket",
    "exploration": "compass",
    "mercantilism": "coin",
    "the_enlightenment": "book",
    "colonialism": "ship",
    "civil_service": "scales",
    "ideology": "star",
    "suffrage": "people",
    "class_struggle": "hammer",
    "totalitarianism": "crown",
    "mobilization": "shield",
    "cold_war": "eye",
    "cultural_heritage": "statue",
    "professional_sports": "person",
    "rapid_deployment": "sword",
    "globalization": "globe",
    "environmentalism": "garden",
    "social_media": "handshake",
    "digital_democracy": "eye",
    "corporate_libertarianism": "coin",
    "post_scarcity": "star",
    # beliefs
    "tithe": "coin", "world_church": "temple", "pilgrimage": "person", "church_property": "book",
    "lay_ministry": "people", "holy_order": "shield", "scripture": "scroll", "stewardship": "scales",
    "choral_music": "lyre", "feed_the_world": "wheat", "work_ethic": "hammer", "scholarship": "book",
    "monastic_isolation": "column", "religious_community": "house", "warrior_monks": "sword", "zeal": "star",
}
ICON_TYPES = ["buildings", "techs", "civics", "governments", "beliefs", "specialists"]


def badge(color) -> Canvas:
    """A round 12x12 badge with a light rim."""
    cv = Canvas(12, 12)
    for y in range(12):
        for x in range(12):
            d = ((x - 5.5) ** 2 + (y - 5.5) ** 2) ** 0.5
            if d <= 5.9:
                cv.set(x, y, color if d < 4.9 else shade(color, 0.35))
    return cv


def object_icon(type_name: str, oid: str, info: dict) -> Canvas:
    kind = type_name
    if type_name == "buildings":
        kind = "projects" if info.get("project") else "wonders" if info.get("wonder") else "buildings"
    motif = MOTIF_OF.get(oid) or MOTIF_OF.get(f"{oid}_tech") or "star"
    if type_name == "techs" and oid in ("monarchy", "democracy"):
        motif = MOTIF_OF[f"{oid}_tech"]
    cv = badge(BADGE[kind])
    pict = template(MOTIFS[motif], 8, outline=False)
    for y in range(8):
        for x in range(8):
            c = pict.get(x, y)
            if c[3] > 0:
                cv.set(x + 2, y + 2, c)
    return cv.outline(gs.PAL["K"])


# ------------------------------------------------------------------ citizens and leaders

CITIZEN = ["..ss..", "..ss..", ".cccc.", "scccc s".replace(" ", ""), ".cccc.", ".c..c.", ".c..c.", "nn..nn"]
MOODS = {"happy": rgb("e8c040"), "content": rgb("6a9ae0"), "unhappy": rgb("c04040")}


def citizen(color) -> Canvas:
    cv = Canvas(8, 10)
    rows = ["..ss....", "..ss....", ".cccc...", "scccc s.".replace(" ", "s"), ".cccc...", ".c..c...", ".c..c...", "nn..nn.."]
    for y, row in enumerate(rows):
        for x, ch in enumerate(row):
            if ch == "s":
                cv.set(x + 1, y + 1, gs.PAL["s"])
            elif ch == "c":
                cv.set(x + 1, y + 1, color)
            elif ch == "n":
                cv.set(x + 1, y + 1, gs.PAL["n"])
    return cv.outline(gs.PAL["K"])


# ------------------------------------------------------------------ main


def main(argv: list[str]) -> int:
    sheet: list[tuple[str, Canvas]] = []
    margins: dict[str, int] = {}
    for name, (fn, margin) in FRAMES.items():
        img = fn()
        img.scaled(SCALE).save(UI / "frames" / f"{name}.png")
        margins[name] = margin * SCALE
        sheet.append((f"frames/{name}", img))
    divider().scaled(SCALE).save(UI / "frames" / "divider.png")
    pimg = parchment()
    pimg.scaled(SCALE).save(UI / "frames" / "parchment.png")
    sheet.append(("frames/parchment", pimg))
    import json
    (UI / "frames" / "margins.json").write_text(json.dumps(margins, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    for y, rows in YIELDS.items():
        img = template(rows, 12)
        img.scaled(SCALE).save(UI / "yields" / f"{y}.png")
        sheet.append((f"yields/{y}", img))

    for mood, color in MOODS.items():
        img = citizen(color)
        img.scaled(SCALE).save(UI / "citizens" / f"{mood}.png")
        sheet.append((f"citizens/{mood}", img))

    out = gs.Writer("--force" in argv)
    for folder in sorted((gs.OUT / "civilizations").iterdir()):
        info_path = folder / "info.yaml"
        if info_path.exists():
            info = yaml.safe_load(info_path.read_text(encoding="utf-8")) or {}
            img = gen_leaders.portrait(folder.name, info)
            out.save(img, f"civilizations/{folder.name}", "leader.png")
            sheet.append((f"leader/{folder.name}", img))
    count = 0
    for type_name in ICON_TYPES:
        for folder in sorted((gs.OUT / type_name).iterdir()):
            info_path = folder / "info.yaml"
            if not info_path.exists():
                continue
            info = yaml.safe_load(info_path.read_text(encoding="utf-8")) or {}
            img = object_icon(type_name, folder.name, info)
            out.save(img.scaled(SCALE), f"{type_name}/{folder.name}", "icon.png")
            sheet.append((f"{type_name}/{folder.name}", img))
            count += 1
    out.write_markers()
    print(f"Wrote {len(FRAMES)} frames, {len(YIELDS)} yield icons and {count} object icons")
    for path in out.kept:
        print(f"Kept hand-drawn {path.relative_to(ROOT)} (use --force to overwrite)")

    if "--preview" in argv:
        path = Path(argv[argv.index("--preview") + 1])
        cell, cols, k = 26, 16, 4
        rows = (len(sheet) + cols - 1) // cols
        pv = Canvas(cols * cell, rows * cell, rgb("303848"))
        for i, (_, img) in enumerate(sheet):
            ox, oy = (i % cols) * cell, (i // cols) * cell
            pv.blit(img, ox + max(0, (cell - img.w) // 2), oy + max(0, (cell - img.h) // 2))
        pv.scaled(k).save(path)
        print(f"Preview: {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
