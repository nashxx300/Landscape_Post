#!/bin/zsh
# Baut LandscapePost im Release-Modus und verpackt es als build/Landscape Post.app
# Versionsnummer: VERSION=0.5 scripts/make-app.sh (Vorgabe: die aus der Datei VERSION)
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
# Keine Pfade des eigenen Rechners ins Programm schreiben.
swift build -c release --product LandscapePost \
  -Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xcc "-ffile-prefix-map=$PWD=."
VERSION=${VERSION:-$(cat VERSION 2>/dev/null || echo 0.1)}
BUILD=$(git rev-parse --short HEAD 2>/dev/null || echo 0)
APP="build/Landscape Post.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/LandscapePost "$APP/Contents/MacOS/LandscapePost"
strip -S -x "$APP/Contents/MacOS/LandscapePost"
# App-Icon: aus scripts/make-icon.swift, nur neu zeichnen, wenn das Skript neuer ist.
ICNS=build/AppIcon.icns
if [[ ! -f $ICNS || scripts/make-icon.swift -nt $ICNS ]]; then
  SET=build/AppIcon.iconset
  rm -rf $SET && mkdir -p $SET
  swift scripts/make-icon.swift $SET/icon_512x512@2x.png
  for s in 16 32 128 256 512; do
    sips -z $s $s $SET/icon_512x512@2x.png --out $SET/icon_${s}x${s}.png >/dev/null
    [[ $s != 512 ]] && sips -z $((s*2)) $((s*2)) $SET/icon_512x512@2x.png --out $SET/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns $SET -o $ICNS
  rm -rf $SET
fi
cp $ICNS "$APP/Contents/Resources/AppIcon.icns"
# Hilfe: Bedienungsanleitung mit Bildschirmfotos (Menü Hilfe)
mkdir -p "$APP/Contents/Resources/Hilfe"
cp docs/Bedienungsanleitung.md "docs/User Guide.md" "$APP/Contents/Resources/Hilfe/"
cp -R docs/screenshots "$APP/Contents/Resources/Hilfe/"
# Übersetzungen (Localization/<Sprache>.lproj, Prüfung: scripts/check-localization.py)
cp -R Localization/*.lproj "$APP/Contents/Resources/"
python3 scripts/merge-localization.py "$APP/Contents/Resources"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Landscape Post</string>
  <key>CFBundleIdentifier</key><string>io.github.landscape-post.LandscapePost</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>de</string><string>en</string></array>
  <key>CFBundleExecutable</key><string>LandscapePost</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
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
  OUT="build/Landscape.Post.zip"
  rm -f "$OUT"
  ditto -c -k --norsrc --noextattr --keepParent "$APP" "$OUT"
  echo "ZIP: $OUT"
  echo "Prüfsumme: sha256:$(shasum -a 256 "$OUT" | cut -d' ' -f1)"
fi
