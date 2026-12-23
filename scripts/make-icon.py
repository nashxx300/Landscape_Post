#!/usr/bin/env python3
"""Zeichnet das App-Icon als Ebenen-Icon (Design/AppIcon.icon): Abendsonne hinter klaren Gipfeln, jede Bergkette eine
eigene Glasebene – wie die Ebenen der App. macOS macht daraus selbst die helle, dunkle und getönte Fassung.

  scripts/make-icon.py            Design/AppIcon.icon neu schreiben
  scripts/make-icon.py --png      dazu Design/AppIcon.png (1024 px) rendern; braucht Xcode mit Icon Composer

Das PNG dient make-app.sh als Ersatz, wenn actool (Xcode) fehlt."""
import json, math, os, shutil, subprocess, sys

OUT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "Design")


def svg(body, defs=""):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024"><defs>{defs}</defs>{body}</svg>\n'


def lin(stops, y1, y2):
    """Senkrechter Verlauf mit dem Namen g."""
    return (f'<linearGradient id="g" gradientUnits="userSpaceOnUse" x1="0" y1="{y1}" x2="0" y2="{y2}">'
            + "".join(f'<stop offset="{o}" stop-color="{c}"/>' for o, c in stops) + "</linearGradient>")


def poly(pts, radius):
    """Vieleck mit gerundeten Ecken (ein Radius oder einer je Punkt)."""
    n, p = len(pts), ""
    for i in range(n):
        a, b, c = pts[i - 1], pts[i], pts[(i + 1) % n]
        q = radius[i] if isinstance(radius, list) else radius

        def to(u, v):
            t = min(q / math.hypot(v[0] - u[0], v[1] - u[1]), 0.5)
            return u[0] + (v[0] - u[0]) * t, u[1] + (v[1] - u[1]) * t
        s, e = to(b, a), to(b, c)
        p += ("M" if i == 0 else "L") + f"{s[0]:.1f},{s[1]:.1f} Q{b[0]},{b[1]} {e[0]:.1f},{e[1]:.1f} "
    return f'<path d="{p}Z" fill="url(#g)"/>'


def p3(h):
    return "display-p3:%.5f,%.5f,%.5f,1.00000" % tuple(int(h[i:i + 2], 16) / 255 for i in (1, 3, 5))


def sky(top, bottom):
    return {"linear-gradient": [p3(top), p3(bottom)], "orientation": {"start": {"x": 0.5, "y": 0}, "stop": {"x": 0.5, "y": 0.75}}}


B = 1120  # unter dem Bildrand
LAYERS = {
    "sonne": svg('<circle cx="672" cy="372" r="164" fill="url(#g)"/>', lin([(0, "#FFFBEA"), (1, "#FFC65C")], 208, 536)),
    "kette": svg(poly([(-90, B), (-90, 640), (90, 520), (230, 640), (560, 600), (800, 452), (960, 560), (1110, 500), (1110, B)], 46),
                 lin([(0, "#FFB08A"), (1, "#EE5F96")], 440, 800)),
    "gipfel-licht": svg(poly([(398, 262), (1000, B), (330, B), (478, 700), (360, 560)], [34, 0, 0, 60, 60]),
                        lin([(0, "#E9A6FF"), (0.45, "#A04FE0"), (1, "#5B27B4")], 262, 900)),
    "gipfel-schatten": svg(poly([(398, 262), (360, 560), (478, 700), (330, B), (-160, B)], [34, 60, 60, 0, 0]),
                           lin([(0, "#8E55E6"), (0.45, "#5B2FC0"), (1, "#34188A")], 262, 900)),
    "vorne": svg(poly([(-90, B), (-90, 770), (150, 838), (330, 790), (560, 870), (800, 742), (1110, 850), (1110, B)], 60),
                 lin([(0, "#3D32A8"), (1, "#15104A")], 742, 1024)),
}
# Von vorne nach hinten: Ebenen, Schatten, Durchsicht.
GROUPS = [(["vorne"], 0.6, 0), (["gipfel-licht", "gipfel-schatten"], 0.55, 0), (["kette"], 0.4, 0.3), (["sonne"], 0.3, 0)]

icon = os.path.join(OUT, "AppIcon.icon")
shutil.rmtree(icon, ignore_errors=True)
os.makedirs(os.path.join(icon, "Assets"))
for name, text in LAYERS.items():
    with open(os.path.join(icon, "Assets", name + ".svg"), "w") as f:
        f.write(text)
with open(os.path.join(icon, "icon.json"), "w") as f:
    json.dump({
        "fill-specializations": [{"value": sky("#4A34D0", "#FF9A62")}, {"appearance": "dark", "value": sky("#17134F", "#A8436F")}],
        "groups": [{"layers": [{"image-name": n + ".svg", "name": n, "glass": True} for n in names],
                    "shadow": {"kind": "neutral", "opacity": shadow},
                    "translucency": {"enabled": clear > 0, "value": clear or 0.5}, "specular": True}
                   for names, shadow, clear in GROUPS],
        "supported-platforms": {"squares": ["macOS"]},
    }, f, indent=2)
    f.write("\n")
print("Icon:", icon)

if "--png" in sys.argv:
    dev = os.environ.get("DEVELOPER_DIR") or "/Applications/Xcode.app/Contents/Developer"
    tool = os.path.join(os.path.dirname(dev), "Applications/Icon Composer.app/Contents/Executables/ictool")
    png = os.path.join(OUT, "AppIcon.png")
    subprocess.run([tool, icon, "--export-image", "--output-file", png, "--platform", "macOS", "--rendition", "Default",
                    "--width", "1024", "--height", "1024", "--scale", "1"], check=True, stdout=subprocess.DEVNULL)
    print("Bild:", png)
