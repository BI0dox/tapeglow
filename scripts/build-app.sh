#!/bin/bash
# Builds "build/Tapeglow.app". With --install, it ends up in /Applications.
# With --demo, "build/Tapeglow Demo.app" is created with sample data for scripts/bilder.sh.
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
# Swift Package Manager enters the oldest allowed macOS as the SDK. macOS then shows the app in its old look,
# so this sets the SDK that it is really built with.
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

# The icon (App/AppIcon.icon) needs Xcode 26 or later.
mkdir -p "$app/Contents/Resources"
plutil -lint App/*.lproj/*.strings
cp -R App/*.lproj "$app/Contents/Resources/"
# The pages of the VHS library, see ShelfView.swift
cp -R App/Library "$app/Contents/Resources/Library"
xcrun actool App/AppIcon.icon --compile "$app/Contents/Resources" \
    --app-icon AppIcon --output-partial-info-plist build/icon.plist --platform macosx --target-device mac \
    --minimum-deployment-target 14.0 --errors --warnings --output-format human-readable-text
# Assets.car contains the icon for macOS 26 and later, AppIcon.icns the one for older versions.
test -s "$app/Contents/Resources/Assets.car"
test -s "$app/Contents/Resources/AppIcon.icns"

sparkle="$app/Contents/Frameworks/Sparkle.framework"
codesign --force --sign - "$sparkle/Versions/B/Autoupdate"
codesign --force --sign - "$sparkle/Versions/B/Updater.app"
codesign --force --sign - "$sparkle"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

if [[ "${1:-}" == "--install" ]]; then
    # Up to version 1.4, the app was called "VHS Digitalisierer".
    rm -rf "/Applications/Tapeglow.app" "/Applications/VHS Digitalisierer.app"
    cp -R "$app" /Applications/
    echo "Installed: /Applications/Tapeglow.app"
else
    echo "Done: $app"
fi
