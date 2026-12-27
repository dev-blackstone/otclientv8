#!/usr/bin/env python3
"""Write data/sounds/rc/grounds.json: which footstep every ground makes, by client id.

The surface comes from the ground's name in the server's items.xml, so run it again after new grounds were added:

    python tools/sounds/ground_surfaces.py

It reads items.otb/items.xml of ../rising-continents-server and needs tools/assetlib.py of ../rising-continents-assets.
Grounds without a match are left out; the client then plays "default" from sounds.json. BY_ID names single grounds.
"""
import json
import os
import re
import sys
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
DEV = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
sys.path.insert(0, os.path.join(DEV, "rising-continents-assets", "tools"))
from assetlib import OtbFile  # noqa: E402

# the first match counts; "none" makes no sound
RULES = [
    ("none", r"\b(gap|hole|void|vortex|lava|teleport|nothing)\b"),
    ("stone", r"\bice\b"),
    ("snow", r"\bsnow\b"),
    ("water", r"water|brook|swamp|bog|\bmud$|slime"),
    ("earth", r"soil|ground$"),
    ("wood", r"wood|plank|parquet|timber|bridge|raft|\bsail|turtle|\bmill board"),
    ("grass", r"grass|leaves|branches|flowers|moss|forest|fungus|\bfur\b|carpet"),
    ("sand", r"^(dark |gray )?sand(y)?( floor)?$|sea floor|ocean floor|salt|sugar"),
    ("stone", r"stone|marble|pavement|cobble|tile|temple|basalt|rock|gravel|granite|crystal|iron|metal|"
              r"sandstone|ornament|terracotta|roof|stairs?|sewer|grille|grate|board|grimy|pebble"),
    ("earth", r"dirt|earth|mud|soil|ground|dry floor|wasteland|mountain|sandy|chalk|grotto|floor"),
]
BY_ID = {}


def surface(name):
    return next((s for s, rule in RULES if re.search(rule, name)), None)


def main():
    items = os.path.join(DEV, "rising-continents-server", "data", "items")
    names = {}
    for item in ET.parse(os.path.join(items, "items.xml")).getroot().iter("item"):
        name = (item.get("name") or "").lower()
        if item.get("id"):
            names[int(item.get("id"))] = name
        elif item.get("fromid"):
            for i in range(int(item.get("fromid")), int(item.get("toid")) + 1):
                names[i] = name
    out, missing = {}, set()
    for item in OtbFile(os.path.join(items, "items.otb")).items:
        if item.group != 1 or not item.client_id:
            continue
        name = names.get(item.server_id, "")
        found = BY_ID.get(item.client_id) or surface(name)
        if found:
            out.setdefault(found, set()).add(item.client_id)
        else:
            missing.add(name or "(no name)")
    path = os.path.join(HERE, "..", "..", "data", "sounds", "rc", "grounds.json")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("{\n" + ",\n".join('  "%s": %s' % (s, json.dumps(sorted(out[s]))) for s in sorted(out)) + "\n}\n")
    print({s: len(v) for s, v in out.items()})
    print("default for:", ", ".join(sorted(missing)))


if __name__ == "__main__":
    main()
