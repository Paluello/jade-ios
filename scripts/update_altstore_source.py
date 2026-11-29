#!/usr/bin/env python3
"""Adds a release to altstore.json, the AltStore/SideStore source of Jade.

Usage: update_altstore_source.py <tag> <path to Jade.ipa> [release notes file]
Reads version, build and minimum iOS from the .ipa itself, so the source always
matches the file AltStore downloads. The newest version goes first.
"""
import json, os, plistlib, sys, zipfile
from datetime import datetime, timezone

tag, ipa = sys.argv[1], sys.argv[2]
notes_path = sys.argv[3] if len(sys.argv) > 3 else None
source_path = os.path.join(os.path.dirname(__file__), "..", "altstore.json")

with zipfile.ZipFile(ipa) as z:
    name = next(n for n in z.namelist() if n.endswith(".app/Info.plist") and n.count("/") == 2)
    info = plistlib.loads(z.read(name))

version = {
    "version": info["CFBundleShortVersionString"],
    "buildVersion": info["CFBundleVersion"],
    "date": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "localizedDescription": open(notes_path).read().strip() if notes_path and os.path.exists(notes_path) else f"Jade {tag}",
    "downloadURL": f"https://github.com/Paluello/jade-ios/releases/download/{tag}/Jade.ipa",
    "size": os.path.getsize(ipa),
    "minOSVersion": info.get("MinimumOSVersion", "26.0"),
}

source = json.load(open(source_path))
app = source["apps"][0]
if app["bundleIdentifier"] != info["CFBundleIdentifier"]:
    sys.exit(f"bundle id mismatch: {info['CFBundleIdentifier']}")
app["versions"] = [version] + [v for v in app["versions"] if v["version"] != version["version"]]
with open(source_path, "w") as f:
    json.dump(source, f, ensure_ascii=False, indent=2)
    f.write("\n")
print(f"altstore.json: {version['version']} ({version['buildVersion']}), {version['size']} bytes")
