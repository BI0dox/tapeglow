#!/bin/bash
# Baut "build/VHS Digitalisierer.app". Mit --install landet sie in /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product VHSDigitalisierer
app="build/VHS Digitalisierer.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/VHSDigitalisierer" "$app/Contents/MacOS/"
cp App/Info.plist "$app/Contents/Info.plist"

# Das Icon (App/AppIcon.icon) braucht Xcode 26 oder neuer.
mkdir -p "$app/Contents/Resources"
xcrun actool App/AppIcon.icon --compile "$app/Contents/Resources" \
    --app-icon AppIcon --output-partial-info-plist build/icon.plist --platform macosx --target-device mac \
    --minimum-deployment-target 14.0 --errors --warnings --output-format human-readable-text
# Assets.car trägt das Icon ab macOS 26, AppIcon.icns das für ältere Versionen.
test -s "$app/Contents/Resources/Assets.car"
test -s "$app/Contents/Resources/AppIcon.icns"

codesign --force --sign - "$app"
codesign --verify --strict "$app"

if [[ "${1:-}" == "--install" ]]; then
    rm -rf "/Applications/VHS Digitalisierer.app"
    cp -R "$app" /Applications/
    echo "Installiert: /Applications/VHS Digitalisierer.app"
else
    echo "Fertig: $app"
fi
