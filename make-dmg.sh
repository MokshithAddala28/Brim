#!/bin/sh
# Builds Brim and packages it as dist/Brim-<version>.dmg: open it, drag Brim to Applications.
set -e
cd "$(dirname "$0")"
./build.sh
VERSION=$(cat VERSION)
OUT="dist/Brim-$VERSION.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

ditto Brim.app "$STAGE/Brim.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read Me.txt" <<'TXT'
Brim: your notch, extended
For macOS 13 or newer, on Apple silicon and Intel Macs.

1. Drag Brim onto the Applications folder. Don't open it in this window, or
   you may have to do step 3 twice.
2. Open Brim from Applications. macOS says it can't check it. Press Done.
3. Go to System Settings > Privacy & Security, scroll down and press
   "Open Anyway" next to Brim. You only need to do this once.

Easier: skip all of this and paste one line into Terminal. It's at
  https://github.com/MokshithAddala28/Brim#install

Brim lives in the notch: hover over it to open. Its menu-bar icon has Settings
and Quit.

Privacy: everything Brim shows (clipboard, calendar, reminders, camera, files)
stays on your Mac. Brim doesn't collect or send any of your data. It only goes
online to check for a newer version of itself, to load album covers for songs
playing in Spotify and, if you set up face unlock, to download its face model
once.

Face unlock (beta) is off until you set it up. It needs macOS 14. No pictures
are saved, and your password is kept in your keychain on this Mac. It's less
secure than Touch ID: a good photo or video of you might get through. Switch it
off before deleting Brim, so the saved password is removed too.

No warranty: Brim is free software provided "as is", without warranty of any
kind, express or implied. You use it at your own risk; the author isn't liable
for any damage, data loss or other problems that come from using it.
TXT

mkdir -p dist
rm -f "$OUT"
hdiutil create -volname "Brim $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "$OUT" >/dev/null
codesign --force --sign - "$OUT" >/dev/null 2>&1 || true
# Sign the update, so installed copies can check it really came from you.
if [ -f UPDATE_KEY.pub ]; then
  swift Tools/sign-update.swift sign "$VERSION" "$OUT" > "$OUT.sig"
  echo "Signed: $OUT.sig (attach it to the release together with the .dmg)"
fi
echo "Made $(pwd)/$OUT ($(du -h "$OUT" | cut -f1 | tr -d ' '))"
