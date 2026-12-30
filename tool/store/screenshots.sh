#!/usr/bin/env bash
# Creates all store images without a device:
#   tool/store/screenshots.sh de en      (no argument: every language in strings.json)
# FLUTTER  command to start Flutter, default ~/.local/bin/pbflutter
# FLUTTER_ROOT  the Flutter SDK, found on its own when `flutter` is in the PATH
set -euo pipefail
cd "$(dirname "$0")/../.."

flutter="${FLUTTER:-$HOME/.local/bin/pbflutter}"
if [ -z "${FLUTTER_ROOT:-}" ]; then
  FLUTTER_ROOT="$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")"
fi
export FLUTTER_ROOT
material="$FLUTTER_ROOT/bin/cache/artifacts/material_fonts"
[ -f "$material/Roboto-Bold.ttf" ] || { echo "No fonts in $material" >&2; exit 1; }

# the arrow between two accounts is not part of Roboto
PB_SYMBOLS="$(fc-match -f '%{file}' ':charset=2192')"
export PB_SYMBOLS

languages=("$@")
if [ ${#languages[@]} -eq 0 ]; then
  mapfile -t languages < <(python3 -c 'import json; print("\n".join(json.load(open("tool/store/strings.json"))))')
fi

# one process per language and never two at once
for language in "${languages[@]}"; do
  raw="$PWD/build/store/raw/$language"
  mkdir -p "$raw"
  fonts="$material"
  unset PB_FONTS
  case "$language" in
    hi|ja|ko|zh)
      fonts="$PWD/build/store/fonts/$language"
      python3 tool/store/prepare_fonts.py "$language" "$fonts" "$material/MaterialIcons-Regular.otf"
      export PB_FONTS="$fonts"
      ;;
  esac
  PB_SHOTS="$raw" PB_LANG="$language" "$flutter" test tool/store/capture_test.dart
  python3 tool/store/compose.py "$language" "$raw" "$fonts" "$PWD/build/store/windows" "$PWD/build/store/apple"
done
echo "Google Play: fastlane/metadata/android/*/images, Windows: build/store/windows, App Store: build/store/apple"
