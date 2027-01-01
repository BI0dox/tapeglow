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

export VHS_DEMO_DUNKEL=1
for s in aufnahme korrektur datum erinnerung; do shoot "$s" "$s"; done
