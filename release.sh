#!/bin/sh
# Publishes a new Brim version for everyone who has it.
#   ./release.sh 1.2.0
# 1. Sets the version, builds the .dmg and installs it on this Mac.
# 2. Opens the GitHub "new release" page; there, drag the .dmg and .dmg.sig in and press Publish.
# Copies of Brim (yours, your friends') notice the new release within a few hours,
# or straight away with "Check for Updates…".
set -e
cd "$(dirname "$0")"
REPO=$(cat UPDATE_REPO 2>/dev/null | tr -d ' \n' || true)
if [ -z "$REPO" ]; then
  echo "Put your GitHub repository (owner/name) in the UPDATE_REPO file first." >&2
  exit 1
fi
NEW="$1"
if [ -z "$NEW" ]; then
  echo "Current version: $(cat VERSION). Usage: ./release.sh <new version>, e.g. ./release.sh 1.2.0" >&2
  exit 1
fi
echo "$NEW" > VERSION
./make-dmg.sh
./install.sh >/dev/null
DMG="$(pwd)/dist/Brim-$NEW.dmg"
open -R "$DMG"
open "https://github.com/$REPO/releases/new?tag=v$NEW&title=Brim%20$NEW"
cat <<MSG

Brim $NEW is built and installed here.
On the GitHub page that just opened:
  1. Drag BOTH  dist/Brim-$NEW.dmg  and  dist/Brim-$NEW.dmg.sig  into the attachments box.
     (Without the .sig file, installed copies refuse the update.)
  2. Write what changed (optional) and press "Publish release".
MSG
