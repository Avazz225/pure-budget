#!/usr/bin/env python3
"""Puts the raw captures into a frame with a headline, in the store formats.

  compose.py LANGUAGE CAPTURES FONTS WINDOWS_TARGET [APPLE_TARGET]

Google Play images go to fastlane/metadata/android/<locale>/images, App Store
images to APPLE_TARGET/<iphone|ipad|mac>/<App Store locale>. Colors come
from lib/design/theme.dart. Fails when a headline does not fit or an image is
missing. Needs Pillow with Raqm for Hindi.
"""
import json
import re
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, features

ROOT = Path(__file__).resolve().parents[2]
# canvas, folder below images/. Play: 9:16 or 16:9, each side 1080 to 3840 px
FORMATS = {
    "phone": ((1080, 1920), "phoneScreenshots"),
    "seven": ((1440, 2560), "sevenInchScreenshots"),
    "ten": ((2560, 1440), "tenInchScreenshots"),
    "windows": ((1920, 1080), None),
    # App Store: iPhone 6.9", iPad 13", Mac
    "iphone": ((1320, 2868), None),
    "ipad": ((2064, 2752), None),
    "mac": ((2880, 1800), None),
}
APPLE = {"iphone", "ipad", "mac"}
# Google Play locale -> App Store Connect locale
APPLE_LOCALES = {"hi-IN": "hi", "it-IT": "it", "ja-JP": "ja", "ko-KR": "ko", "pl-PL": "pl", "ru-RU": "ru", "tr-TR": "tr", "zh-CN": "zh-Hans"}
HEADLINE_SHARE = .17  # Google wants at most 20 % text


def colors(name: str) -> dict:
    block = re.search(rf"static const {name} = PBColors\((.*?)\);", (ROOT / "lib/design/theme.dart").read_text(), re.S)[1]
    return {key: "#" + value for key, value in re.findall(r"(\w+): Color\(0xFF([0-9A-Fa-f]{6})\)", block)}


def wrap(draw, text, font, width) -> list:
    if "，" in text and draw.textlength(text, font=font) > width:
        head, tail = text.split("，", 1)
        return [head + "，", tail]
    # languages without spaces break between characters
    parts = text.split(" ") if " " in text else list(text)
    joint = " " if " " in text else ""
    lines = [""]
    for part in parts:
        line = f"{lines[-1]}{joint}{part}" if lines[-1] else part
        if draw.textlength(line, font=font) <= width or not lines[-1]:
            lines[-1] = line
        else:
            lines.append(part)
    if len(lines) == 2:  # no single word in the second line
        splits = [(joint.join(parts[:i]), joint.join(parts[i:])) for i in range(1, len(parts))]
        lines = list(min(splits, key=lambda pair: max(draw.textlength(line, font=font) for line in pair)))
    return lines


def fit(draw, text, path, box, largest):
    """Largest size at which the text fits, in at most two lines."""
    width, height = box
    for size in range(largest, int(largest * .55), -2):
        font = ImageFont.truetype(str(path), size)
        lines = wrap(draw, text, font, width)
        if len(lines) <= 2 and len(lines) * size * 1.25 <= height and all(draw.textlength(l, font=font) <= width for l in lines):
            return font, lines, size * 1.25
    sys.exit(f"Headline does not fit: {text}")


def rounded(image, radius):
    mask = Image.new("L", (image.width * 2, image.height * 2), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, mask.width - 1, mask.height - 1), radius * 2, fill=255)
    return mask.resize(image.size, Image.LANCZOS)


def frame(capture, headline, size, font_path, theme) -> Image.Image:
    width, height = size
    margin = round(min(size) * .055)
    top = round(height * HEADLINE_SHARE)
    canvas = Image.new("RGB", size, theme["soft"])
    draw = ImageDraw.Draw(canvas)
    font, lines, step = fit(draw, headline, font_path, (width - 2 * margin, top - margin * .6), round(min(size) * .072))
    y = (top + margin * .3) / 2 - step * (len(lines) - 1) / 2
    for line in lines:
        draw.text((width / 2, y), line, font=font, fill=theme["onSoft"], anchor="mm")
        y += step
    room = (width - 2 * margin, height - top - margin)
    scale = min(room[0] / capture.width, room[1] / capture.height)
    shot = capture.convert("RGB").resize((round(capture.width * scale), round(capture.height * scale)), Image.LANCZOS)
    x, radius = (width - shot.width) // 2, round(min(size) * .03)
    draw.rounded_rectangle((x - 3, top - 3, x + shot.width + 2, top + shot.height + 2), radius + 3, fill=theme["line"])
    canvas.paste(shot, (x, top), rounded(shot, radius))
    return canvas


def feature(tagline, fonts, theme) -> Image.Image:
    canvas = Image.new("RGB", (1024, 500), theme["soft"])
    draw = ImageDraw.Draw(canvas)
    logo = Image.open(ROOT / "app_icon_rounded.png").convert("RGBA").resize((230, 230), Image.LANCZOS)
    canvas.paste(logo, (95, 135), logo)
    title = ImageFont.truetype(str(fonts / "Roboto-Bold.ttf"), 84)
    draw.text((375, 205), "Pure Budget", font=title, fill=theme["onSoft"], anchor="lm")
    font, lines, step = fit(draw, tagline, fonts / "Roboto-Medium.ttf", (565, 110), 44)
    for i, line in enumerate(lines):
        draw.text((378, 295 + i * step), line, font=font, fill=theme["onSoft"], anchor="lm")
    return canvas


def main() -> None:
    language, captures, fonts, windows = sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3]), Path(sys.argv[4])
    apple = Path(sys.argv[5]) if len(sys.argv) > 5 else ROOT / "build/store/apple"
    if language == "hi" and not features.check("raqm"):
        sys.exit("Pillow has no Raqm, Hindi would be drawn wrong")
    strings = json.loads((ROOT / "tool/store/strings.json").read_text(encoding="utf-8"))[language]
    locale = json.loads((ROOT / "tool/store/locales.json").read_text())[language]
    images = ROOT / "fastlane/metadata/android" / locale / "images"
    light, dark = colors("light"), colors("dark")
    for device, (size, folder) in FORMATS.items():
        if device in APPLE:
            target = apple / device / APPLE_LOCALES.get(locale, locale)
        else:
            target = images / folder if folder else windows / locale
        target.mkdir(parents=True, exist_ok=True)
        for old in target.glob("*.png"):
            old.unlink()
        for motif, headline in strings["headlines"].items():
            source = captures / device / f"{motif}.png"
            if not source.is_file():
                sys.exit(f"Missing: {source}")
            frame(Image.open(source), headline, size, fonts / "Roboto-Bold.ttf", dark if motif.endswith("dark") else light).save(target / f"{motif}.png", optimize=True)
    feature(strings["tagline"], fonts, light).save(images / "featureGraphic.png", optimize=True)
    print(f"{language}: done")


if __name__ == "__main__":
    main()
