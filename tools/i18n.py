#!/usr/bin/env python3
"""Translation helper for assets/locales (see tools/locales.py).

Usage:
  tools/i18n.py status                 # translated share of every language
  tools/i18n.py missing de [prefix]    # untranslated keys of German as YAML, English text as value
  tools/i18n.py stale de               # German keys that are no longer in the data
  tools/i18n.py keys [prefix]          # every text key with its English text

`missing` prints a ready file to translate: copy it into assets/locales/<lang>/,
replace the English values and run tools/build_data.
"""
from __future__ import annotations

import sys
from pathlib import Path

import yaml

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_data  # noqa: E402
import locales  # noqa: E402


def source_texts() -> dict[str, dict]:
    report = build_data.Report()
    registry, schemas = build_data.load_schema_registry()
    data = build_data.build_data(registry, schemas, report, [])
    generators = build_data.build_generators(registry, schemas, report)
    if not report.ok:
        for e in report.errors:
            print(f"ERROR {e}", file=sys.stderr)
        sys.exit(1)
    return dict(locales.texts(data, generators)), data


def dump(d: dict) -> str:
    class Dumper(yaml.SafeDumper):
        pass

    def str_rep(dumper: yaml.SafeDumper, s: str) -> yaml.Node:
        return dumper.represent_scalar("tag:yaml.org,2002:str", s, style="|" if "\n" in s else None)

    Dumper.add_representer(str, str_rep)
    return yaml.dump(d, Dumper=Dumper, allow_unicode=True, sort_keys=False, width=1000)


def main(argv: list[str]) -> int:
    if not argv:
        print(__doc__)
        return 2
    cmd = argv[0]
    nodes, data = source_texts()
    langs = [str(x["id"]) for x in data["config"].get("languages", [])]
    if cmd == "status":
        total = len(nodes)
        chars = sum(len(str(n["en"])) for n in nodes.values())
        print(f"{total} texts, {chars} characters of English")
        for lang in langs:
            if lang in locales.INLINE_LANGS:
                done = [k for k, n in nodes.items() if lang in n]
            else:
                tr, _ = locales.load_locale(lang)
                done = [k for k in nodes if tr.get(k) not in (None, "", [])]
            print(f"  {lang}: {len(done)}/{total} ({100 * len(done) // max(total, 1)}%)")
        return 0
    if cmd == "keys":
        prefix = argv[1] if len(argv) > 1 else ""
        sys.stdout.write(dump(locales.nest({k: n["en"] for k, n in nodes.items() if k.startswith(prefix)})))
        return 0
    if cmd in ("missing", "stale") and len(argv) >= 2:
        lang = argv[1]
        tr, _ = locales.load_locale(lang)
        if cmd == "stale":
            for k in tr:
                if k not in nodes:
                    print(k)
            return 0
        prefix = argv[2] if len(argv) > 2 else ""
        miss = {k: n["en"] for k, n in nodes.items() if k.startswith(prefix) and tr.get(k) in (None, "", [])}
        sys.stdout.write(dump(locales.nest(miss)))
        return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
