#!/bin/sh
# Builds Brim.app next to this script (Swift command-line tools are enough; no Xcode needed).
# The version comes from the VERSION file. If a code-signing certificate named
# "Brim Local Signing" exists in your keychain it is used, so macOS keeps Brim's
# permissions across updates; otherwise the app is signed ad hoc.
set -e
cd "$(dirname "$0")"
VERSION=$(cat VERSION 2>/dev/null || echo 0.1.0)
BUILD=$(date +%Y%m%d%H%M)
# GitHub repository ("owner/name") whose releases Brim checks for updates. Empty = no updates.
UPDATE_REPO=$(cat UPDATE_REPO 2>/dev/null | tr -d ' \n' || true)
# Universal: one build for Apple silicon, one for Intel, joined with lipo.
# Each is copied out right after building because both can share an output folder.
BIN=$(mktemp -d)
for ARCH in arm64 x86_64; do
  swift build -c release --triple "$ARCH-apple-macosx13.0"
  cp "$(swift build -c release --triple "$ARCH-apple-macosx13.0" --show-bin-path)/Brim" "$BIN/Brim-$ARCH"
done
APP=Brim.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "$BIN/Brim-arm64" "$BIN/Brim-x86_64" -output "$APP/Contents/MacOS/Brim"
rm -rf "$BIN"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Brim</string>
  <key>CFBundleDisplayName</key><string>Brim</string>
  <key>CFBundleIdentifier</key><string>local.brim.notch</string>
  <key>CFBundleExecutable</key><string>Brim</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>BrimUpdateRepo</key><string>$UPDATE_REPO</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Brim shows your upcoming events in the notch.</string>
  <key>NSCalendarsUsageDescription</key><string>Brim shows your upcoming events in the notch.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Brim shows your reminders and lets you add new ones from the notch.</string>
  <key>NSRemindersUsageDescription</key><string>Brim shows your reminders and lets you add new ones from the notch.</string>
  <key>NSCameraUsageDescription</key><string>Brim shows a live camera mirror in the notch when you turn it on. Nothing is recorded.</string>
  <key>NSAppleEventsUsageDescription</key><string>Brim asks Music and Spotify what's playing so it can show it in the notch.</string>
</dict>
</plist>
PLIST
IDENTITY="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "Brim Local Signing"; then
  IDENTITY="Brim Local Signing"
fi
codesign --force --sign "$IDENTITY" "$APP" >/dev/null 2>&1 || codesign --force --sign - "$APP"
echo "Built $(pwd)/$APP (version $VERSION, $(lipo -archs "$APP/Contents/MacOS/Brim" | tr " " "+"), signed: $([ "$IDENTITY" = "-" ] && echo ad hoc || echo "$IDENTITY"))"
