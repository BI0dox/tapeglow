#!/bin/bash
# Fotografiert die App mit Beispieldaten: scripts/bilder.sh Zielordner
# Nur ein echtes Fenster zeigt Symbolleiste und Glas so, wie macOS sie zeichnet.
set -euo pipefail
target="$(mkdir -p "$1" && cd "$1" && pwd)"
cd "$(dirname "$0")/.."

scripts/build-app.sh --demo
app="build/Tapeglow Demo.app"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

shoot() { # Zustand, Dateiname, Sprache
    local state="$1" name="$2" language="${3:-en}"
    rm -f "$work/fenster"
    VHS_DEMO="$state" VHS_DEMO_FENSTER="$work/fenster" "$app/Contents/MacOS/VHSDigitalisierer" -AppleLanguages "($language)" &
    local pid=$!
    for _ in $(seq 80); do [[ -s "$work/fenster" ]] && break; sleep 0.5; done
    [[ -s "$work/fenster" ]] || { echo "Kein Fenster für $state"; kill $pid; return 1; }
    screencapture -x -o "-l$(cat "$work/fenster")" "$target/$name.png"
    if [[ "$state" == vorschau ]]; then
        for n in 2 3 4; do sleep 2.5; screencapture -x -o "-l$(cat "$work/fenster")" "$target/$name$n.png"; done
        for f in "$target/$name"*.png; do
            sips --cropToHeightWidth 700 1100 --cropOffset 1 1 "$f" >/dev/null || true
            sips -Z 900 -s format jpeg -s formatOptions 60 "$f" --out "$f.jpg" >/dev/null
            echo "IMG-BEGIN $(basename "$f")"; base64 -i "$f.jpg" | fold -w 200; echo "IMG-END"
        done
    fi
    kill $pid
    wait $pid 2>/dev/null || true
}

# Every view in several window sizes; fails if the app crashes along the way.
shoot vorschau vorschau
VHS_DEMO_PROBE=1 shoot ohne-geraet fenstergroessen

for state in ohne-geraet aufnahme raender verbessern infos teilen kapitel schneiden korrektur datum einrichtung einrichtung-fertig; do shoot "$state" "$state"; done
shoot aufnahme aufnahme-deutsch de
shoot infos infos-deutsch de
shoot kapitel kapitel-deutsch de
shoot schneiden schneiden-deutsch de
shoot korrektur korrektur-deutsch de
shoot datum datum-deutsch de
shoot einrichtung einrichtung-deutsch de
export VHS_DEMO_DUNKEL=1
shoot aufnahme aufnahme-dunkel
shoot infos infos-dunkel
