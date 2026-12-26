#!/usr/bin/env python3
"""Fügt die Übersetzungen von Photo_sort (Sichten und Importfenster) zu denen im App-Bündel hinzu; bei gleichen Texten gilt die eigene.
Aufruf in make-app.sh: scripts/merge-localization.py "<App>/Contents/Resources" """
import glob, os, plistlib, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def shared():
    """Photo_sort: ein in Package.swift eingetragener lokaler Ordner gilt vor dem geholten Stand."""
    local = re.findall(r'\.package\(path:\s*"([^"]*Photo_sort)"', re.sub(r"(?m)^\s*//.*$", "", open(ROOT + "/Package.swift").read()))
    candidates = [os.path.normpath(os.path.join(ROOT, p)) for p in local]
    candidates.append(ROOT + "/.build/checkouts/Photo_sort")
    return next((p for p in candidates if os.path.isdir(p)), None)


SHARED = shared()


def table(path):
    return plistlib.loads(subprocess.run(["plutil", "-convert", "xml1", "-o", "-", path], capture_output=True, check=True).stdout)


for own in glob.glob(sys.argv[1] + "/*.lproj/Localizable.strings"):
    lang = os.path.basename(os.path.dirname(own))
    shared = f"{SHARED}/Localization/{lang}/Localizable.strings"
    if not os.path.exists(shared): sys.exit(f"Übersetzungen von Photo_sort fehlen: {shared}")
    merged = {**table(shared), **table(own)}
    with open(own, "wb") as f: plistlib.dump(merged, f, fmt=plistlib.FMT_BINARY)
    print(f"{lang}: {len(merged)} Texte")
