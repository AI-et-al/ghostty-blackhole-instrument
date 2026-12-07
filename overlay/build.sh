#!/bin/bash
# Build the Claude desktop overlay and wrap it as BlackholeOverlay.app.
# A real bundle (not a bare binary) is what macOS lists under Screen & System
# Audio Recording, which the overlay needs in order to see the screen it bends.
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

# Sign with the fixed local identity if there is one (scripts/signing-identity.sh
# makes it), so the build is the same app to macOS as the last one and keeps its
# permission. Without it, sign ad hoc, and macOS asks again after every rebuild.
IDENTITY="${BLACKHOLE_SIGN_IDENTITY:-Blackhole Instrument Local Signing}"
if security find-certificate -c "$IDENTITY" >/dev/null 2>&1; then
  if ! codesign --force --sign "$IDENTITY" "$APP" 2>/dev/null; then
    echo "could not sign as \"$IDENTITY\" (was the keychain prompt refused?); not built" >&2
    exit 1
  fi
  echo "built $(pwd)/$APP, signed as \"$IDENTITY\""
else
  codesign --force --sign - "$APP" >/dev/null 2>&1
  echo "built $(pwd)/$APP, signed ad hoc: macOS will ask for Screen Recording again."
  echo "To keep the permission across rebuilds, run scripts/signing-identity.sh once, then rebuild."
fi
