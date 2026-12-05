#!/bin/bash
# Build the Claude desktop overlay and wrap it as BlackholeOverlay.app.
# A real bundle (not a bare binary) is what macOS lists under Screen & System
# Audio Recording, which the overlay needs in order to see the screen it bends.
# Rebuilding changes the ad-hoc signature, so macOS will ask again after a rebuild.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP=BlackholeOverlay.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/BlackholeOverlay "$APP/Contents/MacOS/BlackholeOverlay"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.blackholeinstrument.overlay</string>
  <key>CFBundleName</key><string>BlackholeOverlay</string>
  <key>CFBundleExecutable</key><string>BlackholeOverlay</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP" >/dev/null 2>&1
echo "built $(pwd)/$APP"
