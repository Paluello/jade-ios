#!/usr/bin/env python3
"""Checks that every text the compiler finds in Jade has an English translation.

    python3 scripts/check_translations.py <derived data folder>

The build must run with SWIFT_EMIT_LOC_STRINGS=YES: the compiler then writes the texts of each
source file in a .stringsdata file. The app is written in Italian; English is in Jade/*.xcstrings.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SPECIFIER = re.compile(r"%(?:\d+\$)?(?:lld|llu|ld|lf|d|f|@|%)|\$\{\w+\}")


def has_words(text):
    return re.search(r"[^\W\d_]{2}", SPECIFIER.sub("", text)) is not None


def english(entry):
    unit = entry.get("localizations", {}).get("en", {})
    if "stringSet" in unit:
        return unit["stringSet"]["values"]
    return unit.get("stringUnit", {}).get("value")


found = {}
for path in pathlib.Path(sys.argv[1]).rglob("*.stringsdata"):
    data = json.loads(path.read_text())
    source = data.get("source", "")
    if f"{ROOT}/Jade/" not in source and "/JadeKit/Sources/" not in source:
        continue
    for table, entries in data.get("tables", {}).items():
        for entry in entries:
            found.setdefault(table, {})[entry["key"]] = (entry.get("value"), pathlib.Path(source).name)

if not found:
    sys.exit("No .stringsdata files found: was the build run with SWIFT_EMIT_LOC_STRINGS=YES?")

missing = []
for table, texts in sorted(found.items()):
    if table == "AppShortcuts":  # one entry per shortcut, checked by the App Intents build step
        continue
    path = ROOT / "Jade" / f"{table}.xcstrings"
    catalog = json.loads(path.read_text())["strings"] if path.exists() else {}
    for key, (value, source) in sorted(texts.items()):
        translation = english(catalog.get(key, {}))
        if translation is None:
            if has_words(value or key):
                missing.append((table, key, value, source))
        elif sorted(re.sub(r"\d+\$", "", s) for s in SPECIFIER.findall(value or key)) != sorted(
            re.sub(r"\d+\$", "", s) for s in SPECIFIER.findall(translation)
        ):
            missing.append((table, key, f"different placeholders: {translation}", source))
    unused = [k for k, e in catalog.items() if k not in texts and e.get("extractionState") != "manual"]
    print(f"{table}: {len(texts)} texts, {len(unused)} in the catalog but no longer in the code")
    for key in unused:
        print("  unused:", json.dumps(key, ensure_ascii=False))

for item in missing:
    print("MISSING", json.dumps(item, ensure_ascii=False))
sys.exit(1 if missing else 0)
