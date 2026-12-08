#!/bin/sh
# One-step update: build Brim, quit the running copy, replace the installed app, reopen it.
#   ./install.sh            installs to /Applications (or ~/Applications if that isn't writable)
#   ./install.sh <folder>   installs into <folder>
set -e
cd "$(dirname "$0")"
./build.sh

DEST_DIR=${1:-/Applications}
if [ ! -w "$DEST_DIR" ]; then
  DEST_DIR="$HOME/Applications"
  mkdir -p "$DEST_DIR"
fi
DEST="$DEST_DIR/Brim.app"

# Quit any running Brim (installed or a dev build) and wait for it to exit.
pkill -x Brim 2>/dev/null || true
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Brim >/dev/null || break; sleep 0.3; done

rm -rf "$DEST"
ditto Brim.app "$DEST"
open "$DEST"
echo "Installed $(defaults read "$DEST/Contents/Info" CFBundleShortVersionString) at $DEST and launched it."
