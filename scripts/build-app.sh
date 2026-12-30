#!/bin/bash
# Baut "build/Tapeglow.app". Mit --install landet sie in /Applications.
# Mit --demo entsteht "build/Tapeglow Demo.app" mit Beispieldaten für scripts/bilder.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

configuration=release
app="build/Tapeglow.app"
if [[ "${1:-}" == "--demo" ]]; then
    configuration=debug
    app="build/Tapeglow Demo.app"
fi

scripts/check-strings.py
swift build -c "$configuration" --product VHSDigitalisierer
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
# Swift Package trägt das älteste erlaubte macOS als SDK ein. Dann zeigt macOS die App im alten Aussehen,
# deshalb steht hier das SDK, mit dem sie wirklich gebaut ist.
vtool -set-build-version macos "$(plutil -extract LSMinimumSystemVersion raw App/Info.plist)" \
    "$(xcrun --sdk macosx --show-sdk-version)" -replace \
    -output "$app/Contents/MacOS/VHSDigitalisierer" \
    "$(swift build -c "$configuration" --show-bin-path)/VHSDigitalisierer"
cp App/Info.plist "$app/Contents/Info.plist"

# Sparkle installs updates. Its XPC services are only for sandboxed apps.
mkdir -p "$app/Contents/Frameworks"
ditto "$(swift build -c "$configuration" --show-bin-path)/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
rm -rf "$app/Contents/Frameworks/Sparkle.framework/XPCServices" \
    "$app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices"
install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/VHSDigitalisierer"

# Das Icon (App/AppIcon.icon) braucht Xcode 26 oder neuer.
mkdir -p "$app/Contents/Resources"
plutil -lint App/*.lproj/*.strings
cp -R App/*.lproj "$app/Contents/Resources/"
xcrun actool App/AppIcon.icon --compile "$app/Contents/Resources" \
    --app-icon AppIcon --output-partial-info-plist build/icon.plist --platform macosx --target-device mac \
    --minimum-deployment-target 14.0 --errors --warnings --output-format human-readable-text
# Assets.car trägt das Icon ab macOS 26, AppIcon.icns das für ältere Versionen.
test -s "$app/Contents/Resources/Assets.car"
test -s "$app/Contents/Resources/AppIcon.icns"

sparkle="$app/Contents/Frameworks/Sparkle.framework"
codesign --force --sign - "$sparkle/Versions/B/Autoupdate"
codesign --force --sign - "$sparkle/Versions/B/Updater.app"
codesign --force --sign - "$sparkle"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

if [[ "${1:-}" == "--install" ]]; then
    # Bis Version 1.4 hieß die App "VHS Digitalisierer".
    rm -rf "/Applications/Tapeglow.app" "/Applications/VHS Digitalisierer.app"
    cp -R "$app" /Applications/
    echo "Installiert: /Applications/Tapeglow.app"
else
    echo "Fertig: $app"
fi
