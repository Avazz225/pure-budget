#!/usr/bin/env python3
"""Builds a font folder for scripts that Roboto does not have (hi, ja, ko, zh).

  prepare_fonts.py LANGUAGE TARGET MATERIAL_ICONS

The files are called Roboto-*.ttf because the theme asks for that family.
Fails when a character of the app or of strings.json would be missing.
Needs fonttools, Noto Sans CJK and Noto Sans Devanagari.
"""
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from fontTools import merge
from fontTools.ttLib import TTCollection, TTFont

ROOT = Path(__file__).resolve().parents[2]
CJK = {"ja": "JP", "ko": "KR", "zh": "SC"}
WEIGHTS = ["Regular", "Medium", "Bold"]


def find(pattern: str) -> Path:
    path = subprocess.run(["fc-match", "-f", "%{file}|%{family}", pattern], capture_output=True, text=True, check=True).stdout.split("|")
    if pattern.split(":")[0].lower() not in path[1].lower():
        sys.exit(f"Font not installed: {pattern}")
    return Path(path[0])


def static(path: Path, weight: str) -> TTFont:
    font = TTFont(path)
    if "fvar" in font:
        from fontTools.varLib.instancer import instantiateVariableFont
        axes = {axis.axisTag: axis.defaultValue for axis in font["fvar"].axes}
        axes["wght"] = {"Regular": 400, "Medium": 500, "Bold": 700}[weight]
        font = instantiateVariableFont(font, axes)
    return font


def build(language: str, weight: str, target: Path) -> TTFont:
    if language in CJK:
        family = f"Noto Sans CJK {CJK[language]}"
        for font in TTCollection(find(f"{family}:style={weight}")).fonts:
            # one collection can hold every weight, the first one is not always the right one
            if font["name"].getDebugName(1).startswith(family) and "Mono" not in font["name"].getDebugName(1) \
                    and font["OS/2"].usWeightClass == {"Regular": 400, "Medium": 500, "Bold": 700}[weight]:
                font.save(target)
                return TTFont(target)
        sys.exit(f"{family} {weight} not found")
    with tempfile.TemporaryDirectory() as folder:
        parts = []
        for family in ["Noto Sans Devanagari", "Noto Sans"]:
            part = Path(folder) / f"{len(parts)}.ttf"
            font = static(find(f"{family}:style={weight}"), weight)
            for table in ("STAT", "MVAR", "HVAR", "avar", "vhea", "vmtx"):
                if table in font:
                    del font[table]
            font.save(part)
            parts.append(str(part))
        merge.Merger().merge(parts).save(target)
    return TTFont(target)


def main() -> None:
    language, target, icons = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3])
    target.mkdir(parents=True, exist_ok=True)
    shutil.copy(icons, target / "MaterialIcons-Regular.otf")
    text = "".join(str(v) for v in json.loads((ROOT / f"lib/i18n/{language}.json").read_text(encoding="utf-8")).values())
    text += json.dumps(json.loads((ROOT / "tool/store/strings.json").read_text(encoding="utf-8")).get(language, {}), ensure_ascii=False)
    # emoji come from another font on every device
    needed = {c for c in text if c.isprintable() and not c.isspace() and ord(c) < 0x1F000 and ord(c) not in range(0x2600, 0x2800)}
    for weight in WEIGHTS:
        cmap = build(language, weight, target / f"Roboto-{weight}.ttf").getBestCmap()
        if missing := sorted(c for c in needed if ord(c) not in cmap):
            sys.exit(f"{language} {weight}: no glyph for {' '.join(missing)}")
    print(f"{language}: {len(needed)} characters covered")


if __name__ == "__main__":
    main()
