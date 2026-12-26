#!/bin/zsh
# Baut LandscapePost im Release-Modus und verpackt es als build/Landscape Post.app
# Versionsnummer: VERSION=0.5 scripts/make-app.sh (Vorgabe: die aus der Datei VERSION)
# Anderer Zielordner (Probelauf, ersetzt build/Landscape Post.app nicht): APP_DIR=/pfad scripts/make-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
  if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
  else
    export DEVELOPER_DIR="$(xcode-select -p 2>/dev/null || echo /Library/Developer/CommandLineTools)"
  fi
fi

if [[ -z "${SDKROOT:-}" && -d "$DEVELOPER_DIR/SDKs/MacOSX26.5.sdk" ]]; then
  export SDKROOT="$DEVELOPER_DIR/SDKs/MacOSX26.5.sdk"
fi
# Eigene Werte für dieses Repository, z. B. BUNDLE_ID=…
[[ -f scripts/lokal.env ]] && source scripts/lokal.env
BUNDLE_ID=${BUNDLE_ID:-io.github.landscape-post.LandscapePost}
# Tiefenmodell, das mit der App kommt. Vor allem anderen, damit ein Abbruch das vorhandene Bündel stehen lässt.
MODELL=build/modelle/DepthAnythingV2SmallF16.mlmodelc
if ! scripts/fetch-depth-model.sh; then
  if [[ "${OHNE_MODELL:-}" != 1 ]]; then
    echo "Abbruch: Das Tiefenmodell fehlt (Netz?). Ohne Modell bauen: OHNE_MODELL=1 scripts/make-app.sh" >&2
    exit 1
  fi
  MODELL=""
  echo "ACHTUNG: Bau OHNE Tiefenmodell. Die Himmelserkennung fällt auf den Stand von 0.5.8 zurück. Nicht weitergeben."
fi
# Zum Weitergeben ohne Debug-Angaben und Symbole, darin stünden Pfade des eigenen Rechners. Am eigenen Mac bleiben sie,
# damit Absturzberichte lesbar sind.
FLAGS=()
[[ -z "${ZIP:-}" ]] || FLAGS=(-debug-info-format none -Xcc "-ffile-prefix-map=$PWD=.")
swift build -c release --product LandscapePost "${FLAGS[@]}"
VERSION=${VERSION:-$(cat VERSION 2>/dev/null || echo 0.1)}
BUILD=$(git rev-parse --short HEAD 2>/dev/null || echo 0)
APP_DIR=${APP_DIR:-build}
APP="$APP_DIR/Landscape Post.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/LandscapePost "$APP/Contents/MacOS/LandscapePost"
[[ -z "${ZIP:-}" ]] || strip -S -x "$APP/Contents/MacOS/LandscapePost"
# App-Icon: Ebenen-Icon Design/AppIcon.icon (gezeichnet von scripts/make-icon.py). actool macht daraus Assets.car mit
# heller, dunkler und getönter Fassung; ohne Xcode bleibt das fertige Bild.
ICONS=$APP_DIR/icon
rm -rf "$ICONS" && mkdir -p "$ICONS"
if xcrun --find actool >/dev/null 2>&1 && xcrun actool Design/AppIcon.icon --compile "$ICONS" --app-icon AppIcon \
     --platform macosx --target-device mac --minimum-deployment-target 26.0 --development-region en \
     --output-partial-info-plist "$ICONS"/icon.plist >"$ICONS"/actool.log 2>&1 && [[ -f "$ICONS"/Assets.car && -f "$ICONS"/AppIcon.icns ]]; then
  cp "$ICONS"/Assets.car "$APP/Contents/Resources/"
else
  echo "Hinweis: actool (Xcode) fehlt oder scheitert – einfaches App-Icon (siehe $ICONS/actool.log)"
  SET="$ICONS"/AppIcon.iconset
  mkdir -p "$SET"
  for s in 16 32 128 256 512; do
    sips -z $s $s Design/AppIcon.png --out "$SET"/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) Design/AppIcon.png --out "$SET"/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns "$SET" -o "$ICONS"/AppIcon.icns
fi
cp "$ICONS"/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Hilfe: Bedienungsanleitung mit Bildschirmfotos (Menü Hilfe)
mkdir -p "$APP/Contents/Resources/Hilfe"
cp docs/Bedienungsanleitung.md "docs/User Guide.md" "$APP/Contents/Resources/Hilfe/"
cp -R docs/screenshots "$APP/Contents/Resources/Hilfe/"
# Tiefenmodell samt Lizenzhinweis (ModelStore sucht in Resources/Modelle)
if [[ -n $MODELL ]]; then
  mkdir -p "$APP/Contents/Resources/Modelle"
  cp -R "$MODELL" "$APP/Contents/Resources/Modelle/"
  cp docs/Lizenz-Tiefenmodell.txt "$APP/Contents/Resources/Modelle/LIZENZ.txt"
  cp docs/Lizenz-Apache-2.0.txt "$APP/Contents/Resources/Modelle/LICENSE-2.0.txt"
fi
# Übersetzungen (Localization/<Sprache>.lproj, Prüfung: scripts/check-localization.py)
cp -R Localization/*.lproj "$APP/Contents/Resources/"
/usr/bin/python3 scripts/merge-localization.py "$APP/Contents/Resources"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Landscape Post</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>de</string><string>en</string></array>
  <key>CFBundleExecutable</key><string>LandscapePost</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Menüpunkt „Kaffee spendieren …“ nur in der veröffentlichten Fassung (dort liegt die Datei SPENDENLINK mit der Adresse).
if [[ -s SPENDENLINK ]]; then
  plutil -insert LPDonationLink -string "$(tr -d '[:space:]' < SPENDENLINK)" "$APP/Contents/Info.plist"
fi
# Hardened Runtime: kein Nachladen fremden Codes, kein Einschleusen per
# DYLD-Variablen oder Debugger. Ohne Entitlements – Metal, Core ML und Dateizugriff brauchen keine Ausnahme.
codesign --force --options runtime --sign - "$APP"
echo "Fertig: $APP ($VERSION, $BUILD)"
# Zum Weitergeben: ZIP=1 scripts/make-app.sh. Die Prüfsumme muss auf GitHub neben der Datei stehen (sha256:…).
if [[ -n "${ZIP:-}" ]]; then
  OUT="$APP_DIR/Landscape.Post.zip"
  rm -f "$OUT"
  ditto -c -k --norsrc --noextattr --keepParent "$APP" "$OUT"
  echo "ZIP: $OUT"
  echo "Prüfsumme: sha256:$(shasum -a 256 "$OUT" | cut -d' ' -f1)"
fi
