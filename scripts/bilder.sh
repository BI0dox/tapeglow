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

shoot() { # state, file name, language
    local state="$1" name="$2" language="${3:-en}"
    rm -f "$work/fenster"
    VHS_DEMO="$state" VHS_DEMO_FENSTER="$work/fenster" "$app/Contents/MacOS/VHSDigitalisierer" -AppleLanguages "($language)" &
    local pid=$!
    for _ in $(seq 160); do [[ -s "$work/fenster" ]] && break; sleep 0.5; done
    [[ -s "$work/fenster" ]] || { echo "No window for $state"; kill $pid; return 1; }
    # The library takes its picture itself.
    if [[ -s "$work/fenster.png" ]]; then mv "$work/fenster.png" "$target/$name.png"
    else screencapture -x -o "$(cat "$work/fenster")" "$target/$name.png"; fi
    kill $pid
    wait $pid 2>/dev/null || true
}

shoot ordner ordner
shoot ordner ordner-deutsch de
shoot ordner ordner-fr fr
shoot bibliothek-film bibliothek-film
