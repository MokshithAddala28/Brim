#!/bin/sh
# Builds Brim.app next to this script (Swift command-line tools are enough; no Xcode needed).
# The version comes from the VERSION file. If Tools/setup-signing.sh was run on this Mac,
# Brim is signed with that certificate, so macOS keeps its permissions across updates;
# otherwise the app is signed ad hoc (fine for trying things out, not for releases).
set -e
cd "$(dirname "$0")"
VERSION=$(cat VERSION 2>/dev/null || echo 0.1.0)
BUILD=$(date +%Y%m%d%H%M)
# GitHub repository ("owner/name") whose releases Brim checks for updates. Empty = no updates.
UPDATE_REPO=$(cat UPDATE_REPO 2>/dev/null | tr -d ' \n' || true)
# Public half of the key that signs updates. With it, Brim only installs updates signed by you.
UPDATE_KEY=$(cat UPDATE_KEY.pub 2>/dev/null | tr -d ' \n' || true)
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
# Tells photos and screens from real faces (made with Tools/convert-liveness.py).
if [ -d Resources/Liveness.mlmodelc ]; then cp -R Resources/Liveness.mlmodelc "$APP/Contents/Resources/"; fi
cp THIRD_PARTY.md "$APP/Contents/Resources/THIRD_PARTY.md"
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
  <key>BrimUpdateKey</key><string>$UPDATE_KEY</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSCalendarsFullAccessUsageDescription</key><string>Brim shows your upcoming events in the notch.</string>
  <key>NSCalendarsUsageDescription</key><string>Brim shows your upcoming events in the notch.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Brim shows your reminders and lets you add new ones from the notch.</string>
  <key>NSRemindersUsageDescription</key><string>Brim shows your reminders and lets you add new ones from the notch.</string>
  <key>NSCameraUsageDescription</key><string>Brim shows a live camera mirror in the notch when you turn it on, and can recognise your face to unlock your Mac if you set that up. No pictures are saved or sent anywhere.</string>
  <key>NSAudioCaptureUsageDescription</key><string>Brim changes the volume of apps you turn down in the Sound tab. Sound is played straight back to your speakers and is never recorded, saved or sent.</string>
  <key>NSAppleEventsUsageDescription</key><string>Brim asks Music and Spotify what's playing so it can show it in the notch.</string>
</dict>
</plist>
PLIST
SIGNING="$HOME/Library/Keychains/brim-signing-v2.keychain-db"
if [ -f "$SIGNING" ]; then
  # The keychain's password goes through stdin, so it never shows up in the process list.
  { printf 'unlock-keychain -p "%s" "%s"\n' "$(security find-generic-password -s brim-signing-keychain -w)" "$SIGNING"; } | security -i || {
    echo "Couldn't open Brim's signing keychain, so the app isn't signed. Restart the Mac and try again." >&2; exit 1; }
  IDENTITY=$(security find-certificate -c "Brim Local Signing" -Z "$SIGNING" | awk '/SHA-1 hash/{print $NF}')
  codesign --force --options runtime --timestamp=none --entitlements Resources/Brim.entitlements \
    --sign "$IDENTITY" --keychain "$SIGNING" "$APP" 2>/dev/null
  SIGNED="Brim Local Signing"
else
  codesign --force --sign - "$APP" 2>/dev/null
  SIGNED="ad hoc"
fi
codesign --verify --deep --strict "$APP"
echo "Built $(pwd)/$APP (version $VERSION, $(lipo -archs "$APP/Contents/MacOS/Brim" | tr " " "+"), signed: $SIGNED)"
