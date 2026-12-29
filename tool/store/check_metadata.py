#!/usr/bin/env python3
"""Checks the Google Play texts: limits, languages, required and forbidden claims.

  check_metadata.py          every language that exists
  check_metadata.py --all    all 14 languages have to exist
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
METADATA = ROOT / "fastlane/metadata/android"
LIMITS = {"title.txt": 30, "short_description.txt": 80, "full_description.txt": 4000}
NOTES_LIMIT = 500
# claims the app does not keep, in German and English
FORBIDDEN = [
    r"keine daten (werden )?(gesammelt|erhoben)", r"kein(erlei)? tracking", r"100 ?% (privat|privacy|private|offline)",
    r"no data (is )?collected", r"no tracking", r"open[- ]source", r"automatischer? (bank|konto)abruf", r"bank sync",
    r"\bbeste[rsn]?\b", r"\bbest\b", r"#1", r"\bnr\. ?1\b",
]


def main() -> int:
    locales = json.loads((ROOT / "tool/store/locales.json").read_text())
    version, code = re.search(r"^version:\s*([^\s+]+)\+(\d+)", (ROOT / "pubspec.yaml").read_text(), re.M).groups()
    errors = []
    found = {p.name for p in METADATA.iterdir() if p.is_dir()}
    errors += [f"{name}: not a language of the app" for name in found - set(locales.values())]
    if "--all" in sys.argv:
        errors += [f"{name}: missing" for name in sorted(set(locales.values()) - found)]
    for locale in sorted(found):
        files = {**LIMITS, f"changelogs/{code}.txt": NOTES_LIMIT}
        lengths = []
        for name, limit in files.items():
            path = METADATA / locale / name
            if not path.is_file():
                errors.append(f"{locale}/{name}: missing")
                continue
            text = path.read_text(encoding="utf-8").strip()
            lengths.append(f"{Path(name).stem} {len(text)}/{limit}")
            if not text or len(text) > limit:
                errors.append(f"{locale}/{name}: {len(text)} characters, limit {limit}")
            for pattern in FORBIDDEN:
                if match := re.search(pattern, text, re.I):
                    errors.append(f"{locale}/{name}: do not claim \"{match[0]}\"")
            if name.startswith("changelogs") and version not in text:
                errors.append(f"{locale}/{name}: the note to update all synced devices to {version} is missing")
        print(f"{locale}: {', '.join(lengths)}")
    print("\n".join(errors) or "OK")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
