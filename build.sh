#!/bin/bash
# Builds Brightop.app next to this script.
#   ./build.sh           build only
#   ./build.sh install   build, copy to /Applications and open it
#   ./build.sh zip       build, then pack Brightop-<version>.zip for a GitHub release
set -euo pipefail
cd "$(dirname "$0")"

VERSION="1.1.0"
APP="Brightop.app"

swift build -c release --product Brightop
swift build -c release --product BrightopFanHelper
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Brightop .build/release/BrightopFanHelper "$APP/Contents/MacOS/"
strip -S "$APP/Contents/MacOS/"*   # debug symbols hold the folder names of the Mac that built it
cp -R Resources/ "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>io.github.huyhoang0805.brightop</string>
    <key>CFBundleName</key><string>Brightop</string>
    <key>CFBundleExecutable</key><string>Brightop</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP/Contents/MacOS/BrightopFanHelper"
codesign --force --sign - "$APP"
echo "Built $PWD/$APP"

case "${1:-}" in
    install)
        pkill -x Brightop || true
        rm -rf "/Applications/$APP"
        cp -R "$APP" /Applications/
        open "/Applications/$APP"
        ;;
    zip)
        ditto -c -k --keepParent "$APP" "Brightop-$VERSION.zip"
        shasum -a 256 "Brightop-$VERSION.zip"
        ;;
esac
