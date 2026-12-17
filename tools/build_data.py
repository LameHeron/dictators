#!/usr/bin/env python3
"""Game data build: YAML -> validation -> JSON.

What it does:
  * reads one folder per game object, assets/objects/<type>/<id>/ (info.yaml,
    sprites, description.md, sounds/), and validates info.yaml against
    assets/schemas/<type>.schema.json; the folder name is the object id;
  * reads assets/config/*.yaml (rules, UI strings);
  * checks unique ids, cross references (unit -> tech, building -> district, ...)
    and cycles in the tech and civic trees;
  * reads assets/sounds/*.yaml and object sounds (FM) and resolves note names;
  * merges the translations of assets/locales/<lang>/*.yaml (see tools/locales.py);
  * reads maps/**/*.yaml (maps) and maps/generators/*.yaml (generator presets);
  * writes assets/build/data.json, sounds.json, maps/**.json and generators/*.json.

Errors are printed as "file:line: path: message". On any error the exit code is 1
and no output file is touched.

Usage:
  tools/build_data            # build once
  tools/build_data --watch    # rebuild on every change
  tools/build_data --check    # validate only, write nothing
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterable

import yaml
from jsonschema import Draft202012Validator
from referencing import Registry, Resource

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(Path(__file__).resolve().parent))
import locales  # noqa: E402
OBJECTS_DIR = ROOT / "assets" / "objects"
CONFIG_DIR = ROOT / "assets" / "config"
SOUNDS_DIR = ROOT / "assets" / "sounds"
SCHEMA_DIR = ROOT / "assets" / "schemas"
MAPS_DIR = ROOT / "maps"
GENERATORS_DIR = MAPS_DIR / "generators"
BUILD_DIR = ROOT / "assets" / "build"

FORMAT_VERSION = 2

# Cross references: (type, field path, target type).
#   "*"     - every element of a list
#   "@keys" - every key of a mapping
CROSS_REFS: list[tuple[str, str, str]] = [
    ("resources", "terrain.*", "terrain"),
    ("resources", "requires_tech", "techs"),
    ("improvements", "terrain.*", "terrain"),
    ("improvements", "bonus.@keys", "terrain"),
    ("improvements", "requires_tech", "techs"),
    ("improvements", "upgrades_from", "improvements"),
    ("improvements", "max_road", "improvements"),
    ("techs", "requires.*", "techs"),
    ("techs", "era", "eras"),
    ("civics", "era", "eras"),
    ("civics", "requires.*", "civics"),
    ("units", "requires_tech", "techs"),
    ("units", "obsoleted_by", "units"),
    ("civilizations", "start_units.*", "units"),
    ("civilizations", "start_techs.*", "techs"),
    ("districts", "requires_tech", "techs"),
    ("districts", "terrain.*", "terrain"),
    ("districts", "specialists.@keys", "specialists"),
    ("buildings", "district", "districts"),
    ("buildings", "requires_tech", "techs"),
    ("buildings", "requires_building", "buildings"),
    ("buildings", "specialists.@keys", "specialists"),
    ("governments", "requires_tech", "techs"),
    ("governments", "requires_civic", "civics"),
    ("natural_wonders", "terrain.*", "terrain"),
    ("natural_wonders", "near_terrain.*", "terrain"),
    ("natural_wonders", "yields_tech.tech", "techs"),
    ("units", "unique_to", "civilizations"),
    ("units", "requires_project", "buildings"),
    ("buildings", "requires_project", "buildings"),
    ("great_people", "era", "eras"),
    ("units", "requires_resource.*", "resources"),
    ("buildings", "requires_resource.*", "resources"),
    ("buildings", "produces_resource", "resources"),
    ("improvements", "requires_resource.*", "resources"),
    ("improvements", "plantation", "resources"),
    ("resources", "plantation.terrain.*", "terrain"),
    ("resources", "plantation.tech", "techs"),
    ("units", "replaces", "units"),
    ("buildings", "tile.terrain.*", "terrain"),
    ("buildings", "tile.near_district", "districts"),
    ("resources", "deposit.extract_tech.@values", "techs"),
    ("terrain", "deposits.extract_tech", "techs"),
]
EFFECT_OWNERS = ["techs", "civics", "districts", "buildings", "governments", "beliefs"]
ADJACENCY_TARGETS = {"terrain": "terrain", "resource": "resources", "district": "districts"}

NOTE_RE = re.compile(r"^([A-G])([#b]?)(\d)$")
NOTE_OFFSETS = {"C": -9, "D": -7, "E": -5, "F": -4, "G": -2, "A": 0, "B": 2}


@dataclass
class Report:
    errors: list[str] = field(default_factory=list)

    def error(self, src: "Source | None", path: Iterable[Any], message: str) -> None:
        path = list(path)
        where = "?"
        if src is not None:
            line = src.line_of(path)
            where = f"{src.rel}:{line}" if line else src.rel
        dotted = format_path(path)
        self.errors.append(f"{where}: {dotted + ': ' if dotted else ''}{message}")

    @property
    def ok(self) -> bool:
        return not self.errors


class Source:
    """A YAML file plus its parse tree, used to map a data path to a line number."""

    def __init__(self, path: Path):
        self.path = path
        self.rel = str(path.relative_to(ROOT))
        text = path.read_text(encoding="utf-8")
        self.node = yaml.compose(text, Loader=yaml.SafeLoader)
        self.data = yaml.safe_load(text)

    def line_of(self, path: list[Any]) -> int | None:
        node = self.node
        last_line = node.start_mark.line + 1 if node is not None else None
        for key in path:
            if isinstance(node, yaml.MappingNode):
                found = None
                for k, v in node.value:
                    if k.value == key:
                        found = v
                        break
                if found is None:
                    break
                node = found
            elif isinstance(node, yaml.SequenceNode) and isinstance(key, int) and key < len(node.value):
                node = node.value[key]
            else:
                break
            last_line = node.start_mark.line + 1
        return last_line


def format_path(path: list[Any]) -> str:
    out = ""
    for p in path:
        out += f"[{p}]" if isinstance(p, int) else (f".{p}" if out else str(p))
    return out


def load_source(f: Path, report: Report) -> Source | None:
    try:
        return Source(f)
    except yaml.YAMLError as e:
        report.errors.append(f"{f.relative_to(ROOT)}: YAML error: {e}")
        return None


def load_schema_registry() -> tuple[Registry, dict[str, dict]]:
    schemas: dict[str, dict] = {}
    resources = []
    for f in sorted(SCHEMA_DIR.glob("*.schema.json")):
        schema = json.loads(f.read_text(encoding="utf-8"))
        schemas[f.name.removesuffix(".schema.json")] = schema
        resources.append((schema.get("$id", f.name), Resource.from_contents(schema)))
    return Registry().with_resources(resources), schemas


def validate(src: Source, schema: dict, registry: Registry, report: Report) -> bool:
    validator = Draft202012Validator(schema, registry=registry)
    errors = sorted(validator.iter_errors(src.data), key=lambda e: list(e.absolute_path))
    for e in errors:
        report.error(src, e.absolute_path, e.message)
    return not errors


def get_values(item: Any, dotted: str) -> list[tuple[list[Any], Any]]:
    """Values of a field path such as 'a.b', 'a.*' or 'a.@keys', with their paths."""
    results: list[tuple[list[Any], Any]] = [([], item)]
    for part in dotted.split("."):
        nxt = []
        for path, value in results:
            if part == "*":
                if isinstance(value, list):
                    nxt.extend((path + [i], v) for i, v in enumerate(value))
            elif part == "@keys":
                if isinstance(value, dict):
                    nxt.extend((path + [k], k) for k in value)
            elif part == "@values":
                if isinstance(value, dict):
                    nxt.extend((path + [k], v) for k, v in value.items())
            elif isinstance(value, dict) and part in value and value[part] is not None:
                nxt.append((path + [part], value[part]))
        results = nxt
    return results


def note_to_freq(note: str) -> float:
    m = NOTE_RE.match(note)
    assert m, note
    letter, accidental, octave = m.groups()
    semis = NOTE_OFFSETS[letter] + {"#": 1, "b": -1, "": 0}[accidental] + (int(octave) - 4) * 12
    return round(440.0 * 2 ** (semis / 12), 2)


def hex_distance(a: tuple[int, int], b: tuple[int, int]) -> int:
    """Distance between two odd-r offset hex cells."""
    def axial(c: tuple[int, int]) -> tuple[int, int]:
        x, y = c
        return x - (y - (y & 1)) // 2, y
    aq, ar = axial(a)
    bq, br = axial(b)
    dq, dr = aq - bq, ar - br
    return (abs(dq) + abs(dq + dr) + abs(dr)) // 2


OBJECT_FILES = {"info.yaml", "description.md", "sprite.yaml"}
IGNORED_FILES = {".DS_Store"}


def parse_description(text: str) -> dict[str, str]:
    """description.md: sections "## en" and "## ru" hold the text in each language."""
    out: dict[str, str] = {}
    lang = None
    lines: list[str] = []
    for line in text.splitlines():
        if line.startswith("## "):
            if lang:
                out[lang] = "\n".join(lines).strip()
            lang = line[3:].strip()
            lines = []
        elif lang:
            lines.append(line)
    if lang:
        out[lang] = "\n".join(lines).strip()
    return out


def load_objects(registry: Registry, schemas: dict, report: Report,
                 types: dict[str, list[dict]], item_sources: dict[str, list[Source]],
                 object_sounds: list[tuple[str, Path]]) -> None:
    """Reads assets/objects/<type>/<id>/ folders into types, sorted by (order, id)."""
    if not OBJECTS_DIR.exists():
        return
    id_re = re.compile(r"^[a-z][a-z0-9_]*$")
    for type_dir in sorted(p for p in OBJECTS_DIR.iterdir()):
        rel_type = type_dir.relative_to(ROOT)
        if not type_dir.is_dir():
            if type_dir.name not in IGNORED_FILES:
                if type_dir.name != "README.md":
                    report.errors.append(f"{rel_type}: unexpected file, expected type folders only")
            continue
        tname = type_dir.name
        if tname not in schemas:
            report.errors.append(f"{rel_type}: unknown object type (no assets/schemas/{tname}.schema.json)")
            continue
        entries: list[tuple[int, str, dict, Source]] = []
        for obj_dir in sorted(type_dir.iterdir()):
            rel = obj_dir.relative_to(ROOT)
            if not obj_dir.is_dir():
                if obj_dir.name not in IGNORED_FILES | {"README.md"}:
                    report.errors.append(f"{rel}: unexpected file, expected object folders only")
                continue
            oid = obj_dir.name
            if not id_re.match(oid):
                report.errors.append(f"{rel}: folder name must be a lowercase id (a-z, 0-9, _)")
                continue
            info = obj_dir / "info.yaml"
            if not info.exists():
                report.errors.append(f"{rel}: missing info.yaml")
                continue
            sprites: dict[str, str] = {}
            sounds: dict[str, str] = {}
            description: dict[str, str] = {}
            bad = False
            for f in sorted(obj_dir.iterdir()):
                frel = f.relative_to(ROOT)
                if f.is_dir():
                    if f.name != "sounds":
                        report.errors.append(f"{frel}: unexpected folder (only sounds/ is allowed)")
                        bad = True
                        continue
                    for snd in sorted(f.iterdir()):
                        if snd.suffix == ".yaml":
                            sid = f"{tname}/{oid}/{snd.stem}"
                            sounds[snd.stem] = sid
                            object_sounds.append((sid, snd))
                        elif snd.name not in IGNORED_FILES:
                            report.errors.append(f"{snd.relative_to(ROOT)}: only .yaml sounds are allowed")
                            bad = True
                elif f.suffix == ".png":
                    sprites[f.stem] = "res://" + str(f.relative_to(ROOT))
                elif f.name.endswith(".png.import") or f.name in IGNORED_FILES:
                    continue
                elif f.name == "description.md":
                    description = parse_description(f.read_text(encoding="utf-8"))
                elif f.name not in OBJECT_FILES:
                    report.errors.append(f"{frel}: unexpected file in an object folder")
                    bad = True
            src = load_source(info, report)
            if src is None or bad:
                continue
            if not isinstance(src.data, dict):
                report.error(src, [], "info.yaml must be a mapping")
                continue
            if not validate(src, schemas[tname], registry, report):
                continue
            item = {"id": oid, **{k: v for k, v in src.data.items() if k != "order"}}
            if sprites:
                item["sprites"] = sprites
            if sounds:
                item["sounds"] = sounds
            if description:
                item["description"] = description
            entries.append((int(src.data.get("order", 1_000_000)), oid, item, src))
        entries.sort(key=lambda e: (e[0], e[1]))
        types[tname] = [e[2] for e in entries]
        item_sources[tname] = [e[3] for e in entries]


def build_data(registry: Registry, schemas: dict, report: Report, object_sounds: list[tuple[str, Path]]) -> dict[str, Any]:
    types: dict[str, list[dict]] = {}
    config: dict[str, Any] = {}
    item_sources: dict[str, list[Source]] = {}
    config_sources: dict[str, Source] = {}
    for f in sorted(CONFIG_DIR.glob("*.yaml")):
        src = load_source(f, report)
        if src is None:
            continue
        if f.stem not in schemas:
            report.error(src, [], f"missing schema assets/schemas/{f.stem}.schema.json")
            continue
        if not validate(src, schemas[f.stem], registry, report):
            continue
        for key, value in src.data.items():
            config[key] = value
            config_sources[key] = src
    load_objects(registry, schemas, report, types, item_sources, object_sounds)

    ids: dict[str, set[str]] = {t: {item["id"] for item in items} for t, items in types.items()}

    def check_ref(tname: str, i: int, path: list[Any], value: Any, target: str) -> None:
        if value not in ids.get(target, set()):
            report.error(item_sources[tname][i], path, f"unknown {target} '{value}'")

    for tname, dotted, target in CROSS_REFS:
        for i, item in enumerate(types.get(tname, [])):
            for path, value in get_values(item, dotted):
                check_ref(tname, i, path, value, target)

    for tname in EFFECT_OWNERS:
        for i, item in enumerate(types.get(tname, [])):
            for path, value in get_values(item, "effects.*.terrain.*"):
                check_ref(tname, i, path, value, "terrain")
            for path, value in get_values(item, "effects.*.specialist"):
                check_ref(tname, i, path, value, "specialists")

    for i, item in enumerate(types.get("districts", [])):
        for j, adj in enumerate(item.get("adjacency", [])):
            target = ADJACENCY_TARGETS.get(adj["match"])
            path = ["adjacency", j]
            if target is not None:
                if "id" not in adj:
                    report.error(item_sources["districts"][i], path, f"match '{adj['match']}' needs an id")
                else:
                    check_ref("districts", i, path + ["id"], adj["id"], target)

    max_depth = int(config.get("rules", {}).get("resources", {}).get("max_depth", 2))
    for i, item in enumerate(types.get("resources", [])):
        src = item_sources["resources"][i]
        if item.get("kind") == "manufactured":
            makers = [b["id"] for b in types.get("buildings", []) if b.get("produces_resource") == item["id"]]
            if not makers:
                report.error(src, ["kind"], "a manufactured resource needs a building with produces_resource")
            if item.get("terrain") or "deposit" in item:
                report.error(src, ["kind"], "a manufactured resource is never on the map (no terrain, no deposit)")
            continue
        dep = item["deposit"]
        lo, hi = dep["depth"]["min"], dep["depth"]["max"]
        if lo > hi or hi > max_depth:
            report.error(src, ["deposit", "depth"], f"depth must be 0..{max_depth} with min <= max")
        if "amount" in dep and dep["amount"]["min"] > dep["amount"]["max"]:
            report.error(src, ["deposit", "amount"], "amount min is larger than max")
        if "depth_weights" in dep and len(dep["depth_weights"]) != hi + 1:
            report.error(src, ["deposit", "depth_weights"], f"needs {hi + 1} weights (depth 0..{hi})")
        for k in dep.get("extract_tech", {}):
            if int(k) > hi:
                report.error(src, ["deposit", "extract_tech", k], f"depth {k} is deeper than max {hi}")

    if "rules" in config:
        gov = config["rules"]["government"]
        for key in ("start", "anarchy"):
            if gov[key] not in ids.get("governments", set()):
                report.error(config_sources["rules"], ["rules", "government", key], f"unknown governments '{gov[key]}'")
        for t in config["rules"].get("vision", {}).get("elevated_terrain", []):
            if t not in ids.get("terrain", set()):
                report.error(config_sources["rules"], ["rules", "vision", "elevated_terrain"], f"unknown terrain '{t}'")

    for tree in ("techs", "civics"):
        if tree in types:
            check_cycles(types[tree], item_sources[tree], report)
    return {"format": FORMAT_VERSION, "types": types, "config": config}


def check_cycles(items: list[dict], srcs: list[Source], report: Report) -> None:
    graph = {t["id"]: t.get("requires", []) for t in items}
    index = {t["id"]: i for i, t in enumerate(items)}
    state: dict[str, int] = {}

    def visit(node: str, stack: list[str]) -> None:
        if state.get(node) == 2 or node not in graph:
            return
        if state.get(node) == 1:
            cycle = stack[stack.index(node):] + [node]
            report.error(srcs[index[node]], ["requires"], "cycle: " + " -> ".join(cycle))
            return
        state[node] = 1
        for dep in graph[node]:
            visit(dep, stack + [node])
        state[node] = 2

    for t in graph:
        visit(t, [])


def build_sounds(registry: Registry, schemas: dict, report: Report, object_sounds: list[tuple[str, Path]]) -> dict[str, Any]:
    instruments: dict[str, dict] = {}
    inst_file = SOUNDS_DIR / "instruments.yaml"
    src = load_source(inst_file, report) if inst_file.exists() else None
    if src is not None and validate(src, schemas["instruments"], registry, report):
        for item in src.data["instruments"]:
            instruments[item["id"]] = item
    files = [(f.stem, f) for f in sorted(SOUNDS_DIR.glob("*.yaml")) if f != inst_file] + object_sounds
    sounds: dict[str, Any] = {}
    for sid, f in files:
        src = load_source(f, report)
        if src is None or not validate(src, schemas["sound"], registry, report):
            continue
        voices = []
        for vi, voice in enumerate(src.data["voices"]):
            if voice["instrument"] not in instruments:
                report.error(src, ["voices", vi, "instrument"], f"unknown instrument '{voice['instrument']}'")
                continue
            notes = []
            for n in voice["notes"]:
                if "rest" in n:
                    notes.append({"freq": 0.0, "ms": n["rest"]})
                elif "note" in n:
                    notes.append({"freq": note_to_freq(n["note"]), "ms": n["ms"]})
                else:
                    notes.append({"freq": float(n["freq"]), "ms": n["ms"]})
            voices.append({"instrument": instruments[voice["instrument"]], "notes": notes})
        sounds[sid] = {"volume": float(src.data.get("volume", 0.5)), "voices": voices}
    return {"format": FORMAT_VERSION, "sounds": sounds}


def build_maps(registry: Registry, schemas: dict, data: dict, report: Report) -> dict[str, Any]:
    types = data["types"]
    terrain = {t["id"]: t for t in types.get("terrain", [])}
    resources = {r["id"]: r for r in types.get("resources", [])}
    improvements = {r["id"]: r for r in types.get("improvements", [])}
    units = {u["id"] for u in types.get("units", [])}
    civs = {c["id"] for c in types.get("civilizations", [])}
    out: dict[str, Any] = {}
    for f in sorted(MAPS_DIR.rglob("*.yaml")):
        if GENERATORS_DIR in f.parents:
            continue
        src = load_source(f, report)
        if src is None or not validate(src, schemas["map"], registry, report):
            continue
        m = src.data
        w, h = m["width"], m["height"]
        before = len(report.errors)
        for sym, tid in m["legend"].items():
            if tid not in terrain:
                report.error(src, ["legend", sym], f"unknown terrain '{tid}'")
        if len(m["rows"]) != h:
            report.error(src, ["rows"], f"{len(m['rows'])} rows, but height is {h}")
        cells: list[str] = []
        for y, row in enumerate(m["rows"]):
            if len(row) != w:
                report.error(src, ["rows", y], f"row length {len(row)}, but width is {w}")
            for x, ch in enumerate(row):
                if ch not in m["legend"]:
                    report.error(src, ["rows", y], f"symbol '{ch}' at column {x} is not in legend")
                cells.append(m["legend"].get(ch, ""))
        if len(report.errors) > before:
            continue

        def in_bounds(item: dict, path: list[Any]) -> bool:
            if item["x"] >= w or item["y"] >= h:
                report.error(src, path, f"cell ({item['x']}, {item['y']}) is outside the {w}x{h} map")
                return False
            return True

        def terrain_at(x: int, y: int) -> dict:
            return terrain[cells[y * w + x]]

        for i, r in enumerate(m.get("resources", [])):
            path = ["resources", i]
            if r["id"] in resources and "deposit" in resources[r["id"]]:
                dep = resources[r["id"]]["deposit"]
                if "depth" in r and not dep["depth"]["min"] <= r["depth"] <= dep["depth"]["max"]:
                    report.error(src, path + ["depth"], f"depth {r['depth']} is outside {dep['depth']['min']}..{dep['depth']['max']} of '{r['id']}'")
                if "amount" in r and "amount" in dep and not dep["amount"]["min"] <= r["amount"] <= dep["amount"]["max"]:
                    report.error(src, path + ["amount"], f"amount {r['amount']} is outside {dep['amount']['min']}..{dep['amount']['max']} of '{r['id']}'")
            if r["id"] not in resources:
                report.error(src, path, f"unknown resource '{r['id']}'")
            elif in_bounds(r, path) and terrain_at(r["x"], r["y"])["id"] not in resources[r["id"]].get("terrain", []):
                report.error(src, path, f"resource '{r['id']}' cannot be on '{terrain_at(r['x'], r['y'])['id']}'")
        for i, r in enumerate(m.get("improvements", [])):
            path = ["improvements", i]
            if r["id"] not in improvements:
                report.error(src, path, f"unknown improvement '{r['id']}'")
            elif in_bounds(r, path) and terrain_at(r["x"], r["y"])["id"] not in improvements[r["id"]]["terrain"]:
                report.error(src, path, f"improvement '{r['id']}' cannot be on '{terrain_at(r['x'], r['y'])['id']}'")
        for i, river in enumerate(m.get("rivers", [])):
            for j, (x, y) in enumerate(river):
                path = ["rivers", i, j]
                if x >= w or y >= h:
                    report.error(src, path, f"river cell ({x}, {y}) is outside the map")
                elif j > 0 and hex_distance(tuple(river[j - 1]), (x, y)) != 1 and not m.get("wrap_x"):
                    report.error(src, path, "river cells must be neighbors")
                elif j < len(river) - 1 and terrain_at(x, y)["domain"] != "land":
                    report.error(src, path, "only the last river cell may be water")
        for key in ("starts", "cities", "units"):
            for i, s in enumerate(m.get(key, [])):
                path = [key, i]
                if "civ" in s and s["civ"] not in civs:
                    report.error(src, path, f"unknown civilization '{s['civ']}'")
                if key == "units" and s["id"] not in units:
                    report.error(src, path, f"unknown unit '{s['id']}'")
                if in_bounds(s, path) and key != "units" and terrain_at(s["x"], s["y"])["domain"] != "land":
                    report.error(src, path, "must be on land")

        rel = f.relative_to(MAPS_DIR).with_suffix(".json")
        out[str(rel)] = {
            "format": FORMAT_VERSION,
            "name": m["name"],
            "source": str(f.relative_to(ROOT)),
            "grid": "hex",
            "width": w,
            "height": h,
            "wrap_x": m.get("wrap_x", False),
            "terrain": cells,
            "resources": m.get("resources", []),
            "improvements": [{**r, "layer": improvements[r["id"]]["layer"]} for r in m.get("improvements", [])],
            "rivers": m.get("rivers", []),
            "deltas": m.get("deltas", []),
            "starts": m.get("starts", []),
            "cities": m.get("cities", []),
            "units": m.get("units", []),
        }
        if "volcanoes" in m:
            out[str(rel)]["volcanoes"] = m["volcanoes"]
        if "natural_wonders" in m:
            out[str(rel)]["natural_wonders"] = m["natural_wonders"]
        for key in ("temperature", "humidity", "soil", "fertility"):
            if key in m:
                if len(m[key]) != w * h:
                    report.error(src, [key], f"{len(m[key])} values, expected {w * h}")
                else:
                    out[str(rel)][key] = m[key]
    return out


def build_generators(registry: Registry, schemas: dict, report: Report) -> dict[str, Any]:
    out: dict[str, Any] = {}
    for f in sorted(GENERATORS_DIR.glob("*.yaml")):
        src = load_source(f, report)
        if src is None or not validate(src, schemas["generator"], registry, report):
            continue
        out[f.stem] = {"format": FORMAT_VERSION, "id": f.stem, **src.data}
    return out


def write_json(path: Path, payload: Any) -> bool:
    text = json.dumps(payload, ensure_ascii=False, indent=1) + "\n"
    if path.exists() and path.read_text(encoding="utf-8") == text:
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(text, encoding="utf-8")
    tmp.replace(path)
    return True


def run(check_only: bool) -> bool:
    report = Report()
    registry, schemas = load_schema_registry()
    object_sounds: list[tuple[str, Path]] = []
    data = build_data(registry, schemas, report, object_sounds)
    sounds = build_sounds(registry, schemas, report, object_sounds)
    generators = build_generators(registry, schemas, report)
    if report.ok:
        langs = [str(lang["id"]) for lang in data["config"].get("languages", [])]
        errors, warnings = locales.apply(data, generators, langs)
        report.errors.extend(errors)
        for w in warnings:
            print(f"WARNING {w}", file=sys.stderr)
    maps = build_maps(registry, schemas, data, report) if report.ok else {}
    if not report.ok:
        for e in report.errors:
            print(f"ERROR {e}", file=sys.stderr)
        print(f"Data build failed: {len(report.errors)} error(s)", file=sys.stderr)
        return False
    counts = ", ".join(f"{k}: {len(v)}" for k, v in data["types"].items())
    summary = f"{counts}; sounds: {len(sounds['sounds'])}; maps: {len(maps)}; generators: {len(generators)}"
    if check_only:
        print(f"Data is valid ({summary})")
        return True
    changed = 0
    changed += write_json(BUILD_DIR / "data.json", data)
    changed += write_json(BUILD_DIR / "sounds.json", sounds)
    for rel, payload in maps.items():
        changed += write_json(BUILD_DIR / "maps" / rel, payload)
    for gid, payload in generators.items():
        changed += write_json(BUILD_DIR / "generators" / f"{gid}.json", payload)
    index = {
        "format": FORMAT_VERSION,
        "maps": sorted(maps.keys()),
        "generators": sorted(generators.keys()),
    }
    changed += write_json(BUILD_DIR / "index.json", index)
    print(f"Data built ({summary}); files changed: {changed}")
    return True


def snapshot() -> dict[Path, float]:
    files: list[Path] = []
    for base, pattern in ((OBJECTS_DIR, "**/*"), (CONFIG_DIR, "*.yaml"), (SOUNDS_DIR, "*.yaml"), (SCHEMA_DIR, "*.json"), (MAPS_DIR, "**/*.yaml"), (locales.LOCALES_DIR, "*/*.yaml")):
        files.extend(base.glob(pattern))
    return {f: f.stat().st_mtime for f in files if f.is_file()}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--watch", action="store_true", help="rebuild whenever a source file changes")
    parser.add_argument("--check", action="store_true", help="validate only, write nothing")
    args = parser.parse_args()
    ok = run(args.check)
    if not args.watch:
        return 0 if ok else 1
    print("Watching assets/objects, assets/config, assets/locales, assets/sounds, assets/schemas, maps (Ctrl+C to stop)")
    last = snapshot()
    try:
        while True:
            time.sleep(0.5)
            now = snapshot()
            if now != last:
                last = now
                print(time.strftime("[%H:%M:%S]"), end=" ")
                run(False)
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    sys.exit(main())
