#!/bin/bash
# Takes pictures of the app with sample data: scripts/bilder.sh target-folder
# Only a real window shows the toolbar and the glass the way macOS draws them.
set -euo pipefail
target="$(mkdir -p "$1" && cd "$1" && pwd)"
# With reduced transparency, as on the CI machines, a background shining through the sidebar stays hidden.
if [[ -n "${CI:-}" ]]; then
    defaults write com.apple.universalaccess reduceTransparency -bool false
    killall cfprefsd universalaccessd 2>/dev/null || true
fi
cd "$(dirname "$0")/.."

scripts/build-app.sh --demo
app="build/Tapeglow Demo.app"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# The system sometimes never answers screencapture, which would use up the time of the whole run.
capture() { # window, file
    local pid
    for _ in 1 2 3; do
        screencapture -x -o "$1" "$2" &
        pid=$!
        for _ in $(seq 40); do kill -0 $pid 2>/dev/null || break; sleep 0.5; done
        if ! kill -0 $pid 2>/dev/null; then
            if wait $pid; then return 0; fi
        fi
        kill -9 $pid 2>/dev/null || true
        wait $pid 2>/dev/null || true
        echo "No picture from screencapture for $2"
        sleep 2
    done
    return 1
}

shoot() { # state, file name, language
    local state="$1" name="$2" language="${3:-en}"
    rm -f "$work/fenster"
    VHS_DEMO="$state" VHS_DEMO_FENSTER="$work/fenster" "$app/Contents/MacOS/VHSDigitalisierer" -AppleLanguages "($language)" &
    local pid=$!
    for _ in $(seq 160); do [[ -s "$work/fenster" ]] && break; sleep 0.5; done
    [[ -s "$work/fenster" ]] || { echo "No window for $state"; kill $pid; return 1; }
    # The library takes its picture itself.
    if [[ -s "$work/fenster.png" ]]; then mv "$work/fenster.png" "$target/$name.png"
    else capture "$(cat "$work/fenster")" "$target/$name.png" || { kill $pid; return 1; }; fi
    kill $pid
    wait $pid 2>/dev/null || true
}

# Every view in several window sizes; fails if the app crashes along the way.
VHS_DEMO_PROBE=1 shoot ohne-geraet fenstergroessen

for state in ohne-geraet aufnahme raender verbessern infos teilen kapitel schneiden korrektur datum einrichtung einrichtung-fertig ordner erinnerung gesprochenes suche mehrere fernseher; do shoot "$state" "$state"; done
shoot aufnahme aufnahme-deutsch de
shoot infos infos-deutsch de
shoot ordner ordner-deutsch de
shoot ordner ordner-fr fr
shoot kapitel kapitel-deutsch de
shoot schneiden schneiden-deutsch de
shoot korrektur korrektur-deutsch de
shoot datum datum-deutsch de
shoot erinnerung erinnerung-deutsch de
shoot erinnerung erinnerung-fr fr
shoot entfernen entfernen-deutsch de
shoot entfernen-sicherung entfernen-sicherung-deutsch de
shoot einrichtung einrichtung-deutsch de
for state in suche mehrere fernseher; do shoot "$state" "$state-deutsch" de; done
shoot suche suche-fr fr
shoot mehrere mehrere-es es
# French and Spanish texts are often longer, so the fullest views are shown.
for language in fr es; do
    for state in aufnahme raender verbessern schneiden einrichtung; do
        shoot "$state" "$state-$language" "$language"
    done
done
for state in bibliothek bibliothek-film bibliothek-einband; do shoot "$state" "$state"; done
shoot bibliothek bibliothek-deutsch de
shoot bibliothek-einband bibliothek-einband-fr fr
export VHS_DEMO_DUNKEL=1
shoot aufnahme aufnahme-dunkel
shoot infos infos-dunkel
