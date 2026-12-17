"""Interface languages: translations kept outside the source YAML.

English and Russian live inline in the data ({en: ..., ru: ...}). Every other
language lives in assets/locales/<lang>/*.yaml: flat mappings from a text key to
the translated text (a string, or a list for list texts such as era features).

Files may nest the keys (strings: {menu_new_game: ...}, techs: {pottery: {name: ...}})
or write them dotted (strings.menu_new_game: ...); both mean the same.

A text key names one localized text of the built data:
  strings.<key>                     UI string (assets/config/strings.yaml)
  pedia.concepts.<id>.text          any config text: <config key>.<path>
  techs.<id>.name                   object text: <type>.<id>.<path>
  units.<id>.description            object description (description.md)
  eras.<id>.features.0              list elements: their id, else their index
  generators.<id>.name              map generator presets

Missing keys fall back to English in the game. tools/i18n.py lists them.
"""
from __future__ import annotations

import re
from pathlib import Path
from typing import Any, Iterator

import yaml

ROOT = Path(__file__).resolve().parent.parent
LOCALES_DIR = ROOT / "assets" / "locales"
INLINE_LANGS = ("en", "ru")
LANG_RE = re.compile(r"^[a-z]{2}(_[A-Z]{2})?$")
PLACEHOLDER_RE = re.compile(r"%(?:%|[-+0]*\d*(?:\.\d+)?[sdifxXoc])")


def is_localized(v: Any) -> bool:
    return isinstance(v, dict) and "en" in v and all(isinstance(k, str) and LANG_RE.match(k) for k in v)


def _walk(node: Any, path: list[str]) -> Iterator[tuple[str, dict]]:
    if is_localized(node):
        yield ".".join(path), node
        return
    if isinstance(node, dict):
        for k, v in node.items():
            yield from _walk(v, path + [str(k)])
    elif isinstance(node, list):
        for i, v in enumerate(node):
            seg = str(v["id"]) if isinstance(v, dict) and isinstance(v.get("id"), str) else str(i)
            yield from _walk(v, path + [seg])


def texts(data: dict, generators: dict | None = None) -> Iterator[tuple[str, dict]]:
    """Every localized text of the built data as (key, {lang: text})."""
    for cname, cvalue in data.get("config", {}).items():
        yield from _walk(cvalue, [cname])
    for tname, items in data.get("types", {}).items():
        for item in items:
            yield from _walk({k: v for k, v in item.items() if k != "id"}, [tname, item["id"]])
    for gid, g in (generators or {}).items():
        yield from _walk(g, ["generators", gid])


def placeholders(s: Any) -> list[str]:
    if isinstance(s, list):
        return [p for x in s for p in placeholders(x)]
    return PLACEHOLDER_RE.findall(str(s))


def flatten(doc: dict, prefix: str = "") -> Iterator[tuple[str, Any]]:
    """Nested locale mapping -> (dotted key, text) pairs."""
    for k, v in doc.items():
        key = f"{prefix}{k}"
        if isinstance(v, dict):
            yield from flatten(v, key + ".")
        else:
            yield key, v


def nest(flat: dict[str, Any]) -> dict:
    """(dotted key -> text) -> nested mapping, as locale files are written."""
    out: dict = {}
    for key, v in flat.items():
        node = out
        parts = key.split(".")
        for p in parts[:-1]:
            node = node.setdefault(p, {})
        node[parts[-1]] = v
    return out


def load_locale(lang: str) -> tuple[dict[str, Any], dict[str, str]]:
    """Merged translations of one language: (key -> text, key -> source file)."""
    out: dict[str, Any] = {}
    where: dict[str, str] = {}
    d = LOCALES_DIR / lang
    for f in sorted(d.glob("*.yaml")) if d.is_dir() else []:
        rel = str(f.relative_to(ROOT))
        doc = yaml.safe_load(f.read_text(encoding="utf-8")) or {}
        if not isinstance(doc, dict):
            raise ValueError(f"{rel}: must be a mapping of text keys")
        for k, v in flatten(doc):
            if k in out:
                raise ValueError(f"{rel}: {k}: already set in {where[k]}")
            out[k] = v
            where[k] = rel
    return out, where


def apply(data: dict, generators: dict, langs: list[str]) -> tuple[list[str], list[str]]:
    """Merges assets/locales/<lang> into the data. Returns (errors, warnings)."""
    errors: list[str] = []
    warnings: list[str] = []
    nodes = dict(texts(data, generators))
    if LOCALES_DIR.is_dir():
        for d in sorted(LOCALES_DIR.iterdir()):
            if d.is_dir() and d.name not in langs:
                errors.append(f"{d.relative_to(ROOT)}: language '{d.name}' is not in assets/config/languages.yaml")
    for lang in langs:
        if lang in INLINE_LANGS:
            continue
        try:
            tr, where = load_locale(lang)
        except (ValueError, yaml.YAMLError) as e:
            errors.append(str(e))
            continue
        stale = 0
        for key, value in tr.items():
            node = nodes.get(key)
            if node is None:
                stale += 1
                continue
            en = node["en"]
            if isinstance(en, list) != isinstance(value, list) or (isinstance(en, list) and len(en) != len(value)):
                errors.append(f"{where[key]}: {key}: must be {'a list of %d texts' % len(en) if isinstance(en, list) else 'a string'} like English")
                continue
            if value in (None, "", []):
                continue
            if placeholders(en) != placeholders(value):
                errors.append(f"{where[key]}: {key}: placeholders {placeholders(value)} differ from English {placeholders(en)}")
                continue
            node[lang] = value
        if stale:
            warnings.append(f"assets/locales/{lang}: {stale} key(s) no longer in the data (run tools/i18n.py stale {lang})")
    return errors, warnings
