"""Adds translation keys to all language files.

Usage: python3 tool/add_i18n.py keys.json
keys.json: {"newKey": {"de": "...", "en": "...", ...}}. All languages are
required. Existing keys are only changed with --overwrite. Safe to run from
several processes at once.
"""
import fcntl, json, pathlib, sys

folder = pathlib.Path(__file__).parent.parent / "lib" / "i18n"
new = json.load(open(sys.argv[1], encoding="utf-8"))
with open("/tmp/pure_budget_i18n.lock", "w") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    files = sorted(folder.glob("*.json"))
    langs = {f.stem for f in files}
    for key, texts in new.items():
        if missing := langs - texts.keys():
            sys.exit(f"{key}: missing {sorted(missing)}")
    for f in files:
        data = json.loads(f.read_text(encoding="utf-8-sig"))
        for key, texts in new.items():
            if key in data and data[key] != texts[f.stem] and "--overwrite" not in sys.argv:
                sys.exit(f"{key} exists in {f.name}: {data[key]}")
            data[key] = texts[f.stem]
        f.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
print(f"{len(new)} keys added to {len(files)} files")
