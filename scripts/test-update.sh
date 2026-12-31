#!/bin/bash
# Updates a copy of build/Tapeglow.app from a local server, with a key made up for this test.
# A genuine update has to be installed, a forged one has to be refused.
set -euo pipefail
cd "$(dirname "$0")/.."
OPENSSL="$(brew --prefix openssl@3)/bin/openssl"
SPARKLE_PRIVATE_KEY="$("$OPENSSL" rand -base64 32)"
export OPENSSL SPARKLE_PRIVATE_KEY
port=8437
work="$(mktemp -d)"
mkdir "$work/server"
python3 -u -m http.server "$port" --bind 127.0.0.1 --directory "$work/server" 2>"$work/requests.log" &
server=$!
trap 'kill $server 2>/dev/null || true; rm -rf "$work"' EXIT

version() { plutil -extract CFBundleVersion raw "$1/Contents/Info.plist"; }

prepare() { # folder, bundle ID, build number, feed
    mkdir -p "$1"
    cp -R build/Tapeglow.app "$1/"
    local plist="$1/Tapeglow.app/Contents/Info.plist"
    plutil -replace CFBundleIdentifier -string "$2" "$plist"
    plutil -replace CFBundleVersion -string "$3" "$plist"
    plutil -replace SUPublicEDKey -string "$(scripts/appcast.py public-key)" "$plist"
    plutil -replace SUFeedURL -string "http://localhost:$port/$4" "$plist"
    plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$plist"
    plutil -replace SUEnableAutomaticChecks -bool true "$plist"
    plutil -replace SUAutomaticallyUpdate -bool true "$plist"
    codesign --force --sign - "$1/Tapeglow.app"
}

try_update() ( # "genuine" or "forged"; a subshell, so that both can run at the same time
    app_pid=""
    trap '[[ -z "$app_pid" ]] || kill "$app_pid" 2>/dev/null || true' EXIT
    id="de.vhs-digitalisierer.updatetest.$1" installed="$work/$1/installed/Tapeglow.app"
    prepare "$work/$1/installed" "$id" 1 "$1.xml"
    # The forged update is flawless, except that it comes from someone with a different key.
    [[ "$1" != forged ]] || SPARKLE_PRIVATE_KEY="$("$OPENSSL" rand -base64 32)"
    prepare "$work/$1/new" "$id" 2 "$1.xml"
    zip="$work/server/$1.zip"
    ditto -c -k --keepParent "$work/$1/new/Tapeglow.app" "$zip"
    scripts/appcast.py feed "$zip" "http://localhost:$port/$1.zip" "$work/server/$1.xml"
    # Someone just checked for updates. The app still has to look for them when it starts.
    defaults write "$id" SULastCheckTime -date "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    "$installed/Contents/MacOS/VHSDigitalisierer" >"$work/$1.log" 2>&1 &
    app_pid=$!
    for _ in $(seq 60); do grep -q "GET /$1.zip" "$work/requests.log" && break; kill -0 "$app_pid" 2>/dev/null || break; sleep 1; done
    grep -q "GET /$1.zip" "$work/requests.log" || { echo "$1: the app quit or never downloaded the update"; cat "$work/$1.log" "$work/requests.log"; exit 1; }
    sleep 15 # Sparkle checks and unpacks the update, then waits for the app to quit.
    kill "$app_pid" || { echo "$1: the app quit by itself"; cat "$work/$1.log"; exit 1; }
    wait "$app_pid" 2>/dev/null || true
    app_pid=""
    for _ in $(seq 30); do [[ "$(version "$installed")" == 2 ]] && break; sleep 1; done
    expected=2
    [[ "$1" != forged ]] || expected=1
    if [[ "$(version "$installed")" != "$expected" ]]; then
        echo "$1: build $(version "$installed") is installed, expected $expected"
        cat "$work/$1.log"
        exit 1
    fi
    codesign --verify --deep --strict "$installed"
    echo "$1 update: as expected, build $expected is installed"
)

try_update genuine &
genuine=$!
try_update forged &
forged=$!
failed=0
wait "$genuine" || failed=1
wait "$forged" || failed=1
exit "$failed"
