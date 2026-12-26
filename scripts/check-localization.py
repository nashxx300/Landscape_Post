#!/usr/bin/env python3
"""Prüft die Übersetzungen: Jeder sichtbare Text muss in jeder Tabelle Localization/<Sprache>.lproj/Localizable.strings
stehen, mit denselben Platzhaltern. (de.lproj ist leer – die Texte im Code sind schon deutsch.)

  scripts/check-localization.py           prüfen (Fehler → Ende mit Status 1)
  scripts/check-localization.py --missing  fehlende Zeilen als Vorlage ausgeben (zum Einfügen und Übersetzen)
  scripts/check-localization.py --plain    deutsche Texte im Code, die noch nicht übersetzbar sind (Hinweise)

Quellen: tr("…") im Code (selbst gelesen), SwiftUI-Texte (meldet der Compiler), Texte, die zur Laufzeit mit loc(…)
übersetzt werden (Rohwerte und Namen, siehe runtime_keys)."""
import collections, glob, json, os, plistlib, re, subprocess, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = ROOT + "/.build/l10n"
OWN = ["LandscapeCore", "LandscapeEditor", "LandscapePost"]


def literals(s):
    """Alle Zeichenketten-Literale (Anfang, Ende, Inhalt), auch die in Interpolationen."""
    out = []

    def code(i, nested):
        depth = 0
        while i < len(s):
            if s.startswith("//", i): i = s.find("\n", i) % (len(s) + 1); continue
            if s.startswith("/*", i): i = s.index("*/", i) + 2; continue
            if s.startswith('#"', i): i = s.index('"#', i + 2) + 2; continue
            if s.startswith('"""', i): i = lit(i, '"""'); continue
            if s[i] == '"': i = lit(i, '"'); continue
            if nested and s[i] == "(": depth += 1
            if nested and s[i] == ")":
                if depth == 0: return i + 1
                depth -= 1
            i += 1
        return i

    def lit(i, q):
        j, k = i + len(q), len(out)
        out.append(None)
        while not s.startswith(q, j):
            if s.startswith("\\(", j): j = code(j + 2, True)
            else: j += 2 if s[j] == "\\" else 1
        out[k] = (i, j + len(q), s[i + len(q):j])
        return j + len(q)

    code(0, False)
    return out


ESC = {"n": "\n", "t": "\t", '"': '"', "\\": "\\", "0": "\0", "'": "'"}


def key(text, multiline=False):
    """Schlüssel wie LocalizedText ihn bildet: Interpolationen → %@."""
    if multiline:
        lines = text.split("\n")[1:]
        ind = len(lines[-1])
        text = re.sub(r"\\\n", "", "\n".join(l[ind:] for l in lines[:-1]))
    inner = [(a, b) for a, b in interpolations(text)]
    out, i = "", 0
    for a, b in inner + [(len(text), len(text))]:
        out += re.sub(r"\\(u\{([0-9a-fA-F]+)\}|.)", lambda m: chr(int(m[2], 16)) if m[2] else ESC.get(m[1], m[1]), text[i:a])
        if b > a: out += "%@"
        i = b
    return out


def interpolations(t):
    i = 0
    while i < len(t):
        if t.startswith("\\(", i):
            a, depth, i = i, 1, i + 2
            while depth:
                if t[i] == '"':
                    i = i + literals(t[i:] )[0][1]; continue
                depth += (t[i] == "(") - (t[i] == ")")
                i += 1
            yield a, i
        else:
            i += 2 if t[i] == "\\" else 1


def sources():
    for d in OWN:
        yield from sorted(glob.glob(f"{ROOT}/Sources/{d}/**/*.swift", recursive=True))


def checkout():
    local = re.findall(r'\.package\(path:\s*"([^"]*Photo_sort)"', re.sub(r"(?m)^\s*//.*$", "", open(ROOT + "/Package.swift").read()))
    candidates = [os.path.normpath(os.path.join(ROOT, p)) for p in local]
    for p in candidates + [ROOT + "/.build/checkouts/Photo_sort"]:
        if os.path.isdir(p): return p
    return None


def code_keys():
    for f in sources():
        s = open(f).read()
        for a, b, t in literals(s):
            if s[a - 3:a] == "tr(" and s[b:b + 1] == ")" and not re.match(r"\w", s[a - 4]):
                yield key(t, s.startswith('"""', a)), f"{os.path.basename(f)}:{s.count(chr(10), 0, a) + 1}"


def compiler_entries():
    """Was SwiftUI übersetzt, meldet der Compiler (eigener Ordner, der normale Build bleibt unberührt)."""
    os.makedirs(WORK + "/strings", exist_ok=True)
    r = subprocess.run(["swift", "build", "--product", "LandscapePost", "--scratch-path", WORK,
                        "-Xswiftc", "-emit-localized-strings", "-Xswiftc", "-emit-localized-strings-path",
                        "-Xswiftc", WORK + "/strings"], cwd=ROOT, capture_output=True, text=True)
    if r.returncode: sys.exit("Build für die Textliste fehlgeschlagen:\n" + (r.stdout + r.stderr)[-2000:])
    for f in glob.glob(WORK + "/**/*.stringsdata", recursive=True):
        j = json.load(open(f))
        if not os.path.exists(j["source"]): continue
        for t in j["tables"].values():
            for e in t: yield e["key"], j["source"], e["location"]["startingLine"], e["location"]["startingColumn"]


def runtime_keys():
    """Rohwerte und feste Namen, die gespeichert werden und erst beim Anzeigen durch loc(…) gehen."""
    def cases(f, name):
        s = open(f"{ROOT}/Sources/{f}").read()
        body = s[s.index("enum " + name):]
        return re.findall(r'(?:case|,) *\w+ = "([^"]+)"', body[:body.index("\n}")] if name != "RecipeTab" else body.split("\n")[0])

    out = []
    for f, n in [("LandscapeEditor/MaskVisibility.swift", "MaskDisplay"), ("LandscapePost/CombineStationView.swift", "CombineDisplay"),
                 ("LandscapePost/AlignView.swift", "AlignMode"), ("LandscapePost/ToolOptionsBar.swift", "InspectorCategory"),
                 ("LandscapePost/ExportStationView.swift", "RecipeTab")]:
        out += cases(f, n)
    tools = open(ROOT + "/Sources/LandscapeEditor/Tools.swift").read()
    out += re.findall(r'ToolTab\("([^"]+)"', tools) + re.findall(r'(?:WorkspaceLayout\(name: |l\.name = )"([^"]+)"', tools)
    out += ["Himmel (Auto)", "Wildlife (Auto)", "Rot", "Gelb", "Grün", "Blau", "Lila"]
    if p := checkout():
        for f, names in [("Series.swift", ["Role", "SeriesKind"]), ("Session.swift", ["SessionFolderRole", "Rejected"])]:
            s = open(p + "/Sources/PhotoSortCore/" + f).read()
            for n in names:
                body = s[s.index("enum " + n + ":"):]
                body = body[body.index("var title"):]
                out += re.findall(r'case [^:]*: (?:L\()?"([^"]+)"', body[:body.index("}")])
    return out


def visible(k):
    """Texte ohne Wörter (nur Zahlen, Zeichen, Platzhalter) brauchen keine Übersetzung."""
    return re.search(r"[A-Za-zÄÖÜäöü]{2}|[„“]", re.sub(FORMAT, "", k))


FORMAT = r"%(?:\d\$)?[+]?(?:\.\d)?(?:lld|@|f|d|%)"


def esc(s): return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def main():
    entries = list(compiler_entries())
    want = {}
    for k, where in code_keys(): want.setdefault(k, where)
    for k, src, line, _ in entries:
        if "/Sources/LandscapePost/" in src:
            want.setdefault(k, f"{os.path.basename(src)}:{line}")
    for k in runtime_keys(): want.setdefault(k, "zur Laufzeit")
    want = {k: w for k, w in want.items() if visible(k)}

    if "--plain" in sys.argv:
        seen = {(s, l, c) for _, s, l, c in entries}
        for f in sources():
            s = open(f).read()
            for a, b, t in literals(s):
                line, start = s.count("\n", 0, a) + 1, s.rfind("\n", 0, a) + 1
                if s[a - 3:a] == "tr(" or (f, line, len(s[start:a].encode()) + 1) in seen: continue
                if re.search(r"[äöüß]|[A-ZÄÖÜ]?[a-zäöüß]{2,} [A-ZÄÖÜa-zäöüß]{2,}", re.sub(r"\\\(.*?\)", "", t)):
                    print(f"{os.path.basename(f)}:{line}: {t[:110]!r}")
        return 0

    if not (p := checkout()) or not os.path.exists(p + "/Localization/en.lproj/Localizable.strings"):
        sys.exit("Übersetzungen von Photo_sort (Importfenster) nicht gefunden")
    errors = 0
    for d in sorted(glob.glob(ROOT + "/Localization/*.lproj")):
        lang = os.path.basename(d)[:-6]
        if lang == "de": continue
        r = subprocess.run(["plutil", "-convert", "xml1", "-o", "-", d + "/Localizable.strings"], capture_output=True)
        if r.returncode: sys.exit(f"{lang}: Tabelle nicht lesbar: {r.stdout.decode()}")
        have = plistlib.loads(r.stdout)
        missing = [k for k in want if k not in have]
        if "--missing" in sys.argv:
            for k in missing: print(f'"{esc(k)}" = "";')
            continue
        for k in missing: print(f"{lang}: fehlt: {k!r} ({want[k]})")
        plain = lambda t: collections.Counter(re.sub(r"\d\$", "", x) for x in re.findall(FORMAT, t))
        wrong = [k for k, v in have.items() if plain(k) != plain(v) or not v]
        for k in wrong: print(f"{lang}: Platzhalter passen nicht: {k!r} → {have[k]!r}")
        old = [k for k in have if k not in want and "##" not in k]
        for k in old: print(f"{lang}: nicht mehr benutzt: {k!r}")
        errors += len(missing) + len(wrong)
        print(f"{lang}: {len(want)} Texte, {len(missing)} fehlen, {len(wrong)} fehlerhaft, {len(old)} unbenutzt")
    return 1 if errors else 0


if __name__ == "__main__": sys.exit(main())
