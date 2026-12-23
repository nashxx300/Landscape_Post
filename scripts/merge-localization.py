#!/usr/bin/env python3
"""Fügt die Übersetzungen von Photo_sort (Importfenster) zu denen im App-Bündel hinzu; bei gleichen Texten gilt die eigene.
Aufruf in make-app.sh: scripts/merge-localization.py "<App>/Contents/Resources" """
import glob, os, plistlib, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SHARED = next((p for p in (ROOT + "/Packages/Photo_sort", ROOT + "/.build/checkouts/Photo_sort") if os.path.isdir(p)), None)


def table(path):
    return plistlib.loads(subprocess.run(["plutil", "-convert", "xml1", "-o", "-", path], capture_output=True, check=True).stdout)


for own in glob.glob(sys.argv[1] + "/*.lproj/Localizable.strings"):
    lang = os.path.basename(os.path.dirname(own))
    shared = f"{SHARED}/Localization/{lang}/Localizable.strings"
    if not os.path.exists(shared): sys.exit(f"Übersetzungen von Photo_sort fehlen: {shared}")
    merged = {**table(shared), **table(own)}
    with open(own, "wb") as f: plistlib.dump(merged, f, fmt=plistlib.FMT_BINARY)
    print(f"{lang}: {len(merged)} Texte")
