#!/bin/bash
# Prüfbefehl: baut, testet und durchsucht den Code, ohne Oberfläche und ohne Netz.
# Ergebnis: Tabelle am Ende, Protokoll in build/check-DATUM.log, Rückgabe 0 = alles grün.
#
#   scripts/check.sh          Standard: Build (Debug + Release der App), swift test, Code-Regeln, App-Signatur,
#                             kurze lp-cli-Proben
#   scripts/check.sh --app    zusätzlich vorher scripts/make-app.sh (baut und signiert das App-Bündel neu)
#
# Umgebung:
#   LP_SWIFT_FLAGS   zusätzliche Flags für swift build/test, z. B. "--skip-update" ohne Netz
#   LP_TEST_WORKERS  gleichzeitige Testprozesse (Vorgabe 6)
#   LP_CHECK_IMAGES  Ordner mit einem Beispielfoto (jpg/png) für die lp-cli-Probe; Vorgabe: Beispielfotos/, sonst docs/screenshots/
#
# Hinweis: Die Tests und lp-cli-Proben schreiben nur in den temporären Ordner, nie in Einstellungen der App.

set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
# shellcheck disable=SC2206
SWIFT_FLAGS=(${LP_SWIFT_FLAGS:-})

MAKE_APP=0
for a in "$@"; do
  case $a in
    --app) MAKE_APP=1 ;;
    *) echo "Unbekannt: $a (erlaubt: --app)"; exit 2 ;;
  esac
done

mkdir -p build
LOG="build/check-$(date +%Y-%m-%d_%H%M).log"
WORK="$(mktemp -d -t lp-check)"
trap 'rm -rf "$WORK"' EXIT
SECONDS=0

NAMES=(); RESULTS=(); TIMES=()
FAILED=0

# step NAME FUNKTION: führt aus, schreibt ins Protokoll, merkt ok/FEHL/übersprungen (Rückgabe 77) und Dauer.
step() {
  local name=$1; shift
  local t0=$SECONDS rc=0
  printf '• %s … ' "$name"
  { printf '\n===== %s\n' "$name"; } >> "$LOG"
  set +e
  ( set -e; "$@" ) >> "$LOG" 2>&1
  rc=$?
  set -e
  local res
  if   (( rc == 0 ));  then res=ok
  elif (( rc == 77 )); then res=skip
  else res=FEHL; FAILED=$((FAILED + 1)); fi
  echo "$res ($((SECONDS - t0)) s)$([[ $res == FEHL ]] && echo " – siehe $LOG")"
  NAMES+=("$name"); RESULTS+=("$res"); TIMES+=($((SECONDS - t0)))
}

# ---------------------------------------------------------------- Build und Tests

build_debug()   { swift build ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}; }
build_release() { swift build ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} -c release --product LandscapePost; }
run_tests()     { swift test --parallel --num-workers "${LP_TEST_WORKERS:-6}" ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"}; }

# ---------------------------------------------------------------- Statische Suche

CODE_DIRS=(Sources/LandscapeCore Sources/LandscapeEditor Sources/LandscapePost)   # ohne lp-cli

# scan REGEX VERZEICHNIS…: Treffer in Swift-Code als „Datei:Zeile:Text“, reine Kommentarzeilen ausgenommen.
scan() {
  local re=$1; shift
  { grep -rnE --include='*.swift' -e "$re" "$@" || true; } | { grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true; }
}

code_rules() {
  local bad=0 hits n

  # try! stürzt bei jedem Fehler ab. Erlaubt nur in MetalContext.swift (höchstens 2): die gemeinsame Metal-Umgebung
  # und die Pipelines der fest eingebauten Shader – scheitert das, ist die Installation ohnehin unbrauchbar, und die
  # Tests (MetalSmokeTests) übersetzen jeden Kernel vorab.
  hits=$(scan 'try!' "${CODE_DIRS[@]}" | { grep -v '^Sources/LandscapeCore/MetalContext.swift:' || true; })
  n=$(scan 'try!' Sources/LandscapeCore/MetalContext.swift | wc -l | tr -d ' ')
  if [[ -n $hits ]]; then echo "FEHL: try! außerhalb der Erlaubnisliste:"; echo "$hits"; bad=1; fi
  if (( n > 2 )); then echo "FEHL: try! in MetalContext.swift: $n (erlaubt 2)"; bad=1; fi
  echo "try! (nur MetalContext erlaubt): $n"

  # print( gehört nur in lp-cli (dessen Ausgabe ist der Zweck); App und Kern melden Fehler über Rückgabewerte/Meldungen.
  hits=$(scan '(^|[^A-Za-z0-9_.])print\(' "${CODE_DIRS[@]}")
  if [[ -n $hits ]]; then echo "FEHL: print( außerhalb von lp-cli:"; echo "$hits"; bad=1; fi

  # Unverschlüsselte Adressen: keine http://-URLs. XML-Namensräume (XMP) sind Bezeichner, keine Verbindungen.
  hits=$(scan 'http://' Sources | { grep -vE 'xmlns|ns\.adobe\.com|purl\.org|www\.w3\.org|ns\.useplus\.org' || true; })
  if [[ -n $hits ]]; then echo "FEHL: http://-Adresse:"; echo "$hits"; bad=1; fi

  # Umgebungsvariablen: die App soll sich nicht davon steuern lassen (LP_MODEL_DIR u. a. nur in lp-cli).
  # Erlaubt (Messen/Fehlersuche, schreiben oder ändern keine Daten): MemoryBudget (LP_MEMORY_GB, schwächeres Gerät
  # simulieren), NightSky (LP_DEBUG), RenderScheduler (LP_RENDER_STATS).
  hits=$(scan 'environment\[|getenv\(|LP_MODEL_DIR|LP_MODEL_CORRUPT' "${CODE_DIRS[@]}" \
    | { grep -vE '^Sources/(LandscapeCore/(MemoryBudget|NightSky)|LandscapeEditor/RenderScheduler)\.swift:' || true; })
  if [[ -n $hits ]]; then echo "FEHL: Umgebungsvariable außerhalb von lp-cli:"; echo "$hits"; bad=1; fi

  # Nur zur Information (kein Fehler): Stellen, die man bei Gelegenheit prüfen sollte.
  echo "INFO try?:                $(scan 'try\?' Sources | wc -l | tr -d ' ')"
  echo "INFO @unchecked Sendable: $(scan '@unchecked Sendable' Sources | wc -l | tr -d ' ')"
  echo "INFO nonisolated(unsafe): $(scan 'nonisolated\(unsafe\)' Sources | wc -l | tr -d ' ')"
  return $bad
}

# Jeder sichtbare Text muss übersetzt sein (Localization/, scripts/check-localization.py).
localization() { /usr/bin/python3 scripts/check-localization.py; }

# ---------------------------------------------------------------- App-Bündel

APP="build/Landscape Post.app"
app_bundle() {
  if [[ ! -d $APP ]]; then echo "kein $APP (mit --app oder scripts/make-app.sh bauen)"; return 77; fi
  codesign --verify --strict "$APP"
  local info; info=$(codesign -dv "$APP" 2>&1)
  echo "$info" | grep -E 'flags|Identifier'
  # Hardened Runtime: flags=0x10002(adhoc,runtime)
  echo "$info" | grep -qE 'flags=.*\(.*runtime.*\)' || { echo "Hardened Runtime fehlt"; return 1; }
  [[ -f "$APP/Contents/Resources/Modelle/DepthAnythingV2SmallF16.mlmodelc/coremldata.bin" ]] \
    || { echo "FEHL: Tiefenmodell fehlt im Bündel (Contents/Resources/Modelle) – neu bauen mit scripts/make-app.sh"; return 1; }
}

# ---------------------------------------------------------------- lp-cli-Proben

cli() { echo ".build/debug/lp-cli"; }

cli_workspace() { "$(cli)" workspace-test; }
cli_editor() { "$(cli)" editor-test; }
cli_crop()      { "$(cli)" crop-test "$WORK/crop"; }

find_sample() {
  local d c root
  root=$(git rev-parse --show-toplevel 2>/dev/null || pwd)
  # Im Worktree liegt Beispielfotos/ (ignoriert) nur im Hauptprojekt.
  local common; common=$(git rev-parse --git-common-dir 2>/dev/null || true)
  for d in "${LP_CHECK_IMAGES:-}" "$root/Beispielfotos" "${common:+$(dirname "$common")/Beispielfotos}" "$root/docs/screenshots"; do
    [[ -n $d && -d $d ]] || continue
    c=$(find "$d" -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' \) -print -quit)
    if [[ -n $c ]]; then echo "$c"; return 0; fi
  done
  return 1
}

cli_preview() {
  local img
  img=$(find_sample) || { echo "kein Beispielfoto gefunden (LP_CHECK_IMAGES setzen)"; return 77; }
  echo "Beispielfoto: $img"
  "$(cli)" preview "$img" "$WORK/preview.png" 0.25
  [[ -s $WORK/preview.png ]]
}

# ---------------------------------------------------------------- Ablauf

{
  echo "Landscape Post – Prüfung, $(date '+%d.%m.%Y %H:%M'), $(git rev-parse --short HEAD 2>/dev/null || echo ohne-git)"
} | tee "$LOG"
echo "Protokoll: $LOG"
echo

(( MAKE_APP )) && step "App-Bündel bauen (make-app.sh)" scripts/make-app.sh
step "Build Debug (alle Ziele)" build_debug
step "Build Release (LandscapePost)" build_release
step "Tests (swift test)" run_tests
step "Code-Regeln (try!, print, http, Umgebung)" code_rules
step "Übersetzungen vollständig" localization
step "App: Signatur, Runtime, Tiefenmodell" app_bundle
if [[ ${RESULTS[*]} == *FEHL* && ! -x .build/debug/lp-cli ]]; then
  echo "lp-cli nicht gebaut – lp-cli-Proben entfallen."
else
  step "lp-cli workspace-test" cli_workspace
  step "lp-cli editor-test" cli_editor
  step "lp-cli crop-test" cli_crop
  step "lp-cli preview (Beispielfoto)" cli_preview
fi

echo
echo "─────────────────────────────────────────────────────────"
for i in "${!NAMES[@]}"; do printf '%-5s %-46s %4s s\n' "${RESULTS[$i]}" "${NAMES[$i]}" "${TIMES[$i]}"; done
echo "─────────────────────────────────────────────────────────"
if (( FAILED )); then echo "$FAILED Prüfung(en) fehlgeschlagen – Protokoll: $LOG"; exit 1; fi
echo "Alles grün ($SECONDS s). Übersprungene Schritte stehen oben als „skip“."
