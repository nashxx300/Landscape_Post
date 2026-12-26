#!/bin/bash
# Stellt das Tiefenmodell (Depth Anything V2 Small), das mit der App ausgeliefert wird, übersetzt unter
# build/modelle/ bereit. Ist es dort schon unverändert vorhanden, passiert nichts.
# Revision und SHA-256 kommen aus Sources/LandscapeCore/AIModels.swift (einzige Quelle).
#
#   LP_MODELL_QUELLE=ORDNER   statt aus dem Netz aus ORDNER/DepthAnythingV2SmallF16.mlpackage lesen
#                             (dieselben Prüfsummen)
#
# Ein bereits übersetztes Modell von anderswo (z. B. Application Support) wird nicht übernommen: Die Prüfsummen
# gelten für das Paket, nicht für das Übersetzte.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

NAME=DepthAnythingV2SmallF16
SOURCE=Sources/LandscapeCore/AIModels.swift
OUT=build/modelle
MODEL="$OUT/$NAME.mlmodelc"
STAMP="$OUT/$NAME.merk"

fail() { echo "Tiefenmodell: $*" >&2; exit 1; }

BASE=$(sed -n 's/^ *case \.depth: URL(string: "\(https:\/\/huggingface\.co\/[^"]*\/resolve\/[0-9a-f]\{40\}\/\)")!.*/\1/p' "$SOURCE")
[[ -n $BASE ]] || fail "Adresse mit fester Revision nicht in $SOURCE gefunden"
# Zeilen „sha256  Datei“
SUMS=$(sed -n "s/^ *\"$NAME\/\([A-Za-z0-9._\/]*\)\": *\"\([0-9a-f]\{64\}\)\",* *\$/\2  \1/p" "$SOURCE")
[[ $(printf '%s\n' "$SUMS" | grep -c .) -eq 3 ]] || fail "drei Prüfsummen in $SOURCE erwartet"

# Inhalt der Merkdatei: Herkunft, Prüfsummen des Pakets, Prüfsummen des Übersetzten.
stamp() {
  echo "$BASE"
  echo "$SUMS"
  (cd "$1" && find . -type f ! -name .DS_Store | LC_ALL=C sort | while IFS= read -r f; do shasum -a 256 "$f"; done)
}

if [[ -f $STAMP && -f $MODEL/coremldata.bin && "$(stamp "$MODEL")" == "$(cat "$STAMP")" ]]; then
  echo "Tiefenmodell: vorhanden ($MODEL)"
  exit 0
fi

TMP=$(mktemp -d -t lp-modell)
trap 'rm -rf "$TMP"' EXIT
PKG="$TMP/$NAME.mlpackage"

while read -r sum file; do
  mkdir -p "$(dirname "$PKG/$file")"
  if [[ -n ${LP_MODELL_QUELLE:-} ]]; then
    cp "$LP_MODELL_QUELLE/$NAME.mlpackage/$file" "$PKG/$file" || fail "$file fehlt in $LP_MODELL_QUELLE"
  else
    echo "Tiefenmodell: lade $file …"
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
      -o "$PKG/$file" "$BASE$NAME.mlpackage/$file" </dev/null || fail "Download fehlgeschlagen ($file)"
  fi
  got=$(shasum -a 256 "$PKG/$file" | cut -d' ' -f1)
  [[ $got == "$sum" ]] || fail "Prüfsumme stimmt nicht ($file) – verworfen"
done <<< "$SUMS"

mkdir -p "$TMP/out"
xcrun coremlcompiler compile "$PKG" "$TMP/out" >/dev/null || fail "Übersetzen fehlgeschlagen"
[[ -f $TMP/out/$NAME.mlmodelc/coremldata.bin ]] || fail "übersetztes Modell unvollständig"

mkdir -p "$OUT"
rm -rf "$MODEL" "$STAMP"
mv "$TMP/out/$NAME.mlmodelc" "$MODEL"
stamp "$MODEL" > "$STAMP"
echo "Tiefenmodell: bereit ($MODEL)"
