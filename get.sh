#!/bin/sh
# Installs the latest Brim from GitHub, checks it's really Brim, and opens it:
#   curl -fsSL https://raw.githubusercontent.com/MokshithAddala28/Brim/main/get.sh | sh
# macOS only holds back apps downloaded with a browser, so there's no trip to Privacy & Security.
set -eu

REPO="MokshithAddala28/Brim"
# Only an app signed with Brim's own certificate is installed.
SIGNER='identifier "local.brim.notch" and certificate leaf = H"441bb9986043d793c3737a1570d66b434a64b766"'

fail() { echo "$1" >&2; exit 1; }

# Everything is in a function, so a download cut off halfway runs nothing.
main() {
  [ "$(uname)" = Darwin ] || fail "Brim is for Macs."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || fail "Brim needs macOS 13 or newer."
  DEST=/Applications
  [ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
  if [ -e "$DEST/Brim.app" ]; then
    echo "Brim is already installed. To update it, click its menu-bar icon and choose Check for Updates."
    exit 0
  fi

  TMP=$(mktemp -d)
  trap 'hdiutil detach "$TMP/disk" -force -quiet 2>/dev/null || true; rm -rf "$TMP"' EXIT
  echo "Downloading Brim..."
  # The web page forwards to the newest version. GitHub's API stops answering after 60 installs
  # an hour from one school or office.
  TAG=$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/$REPO/releases/latest" | sed -n 's#.*/releases/tag/##p')
  [ -n "$TAG" ] || fail "Couldn't find the latest Brim. Try again later."
  URL="https://github.com/$REPO/releases/download/$TAG/Brim-${TAG#v}.dmg"
  curl -fL --progress-bar -o "$TMP/Brim.dmg" "$URL" || fail "The download failed. Try again."
  mkdir "$TMP/disk"
  hdiutil attach "$TMP/Brim.dmg" -nobrowse -readonly -noautoopen -mountpoint "$TMP/disk" -quiet || fail "The download was damaged. Try again."
  codesign --verify --deep --strict -R="$SIGNER" "$TMP/disk/Brim.app" 2>/dev/null || fail "This isn't a genuine copy of Brim, so it wasn't installed."
  ditto "$TMP/disk/Brim.app" "$DEST/Brim.app" || { rm -rf "$DEST/Brim.app"; fail "Couldn't copy Brim to $DEST."; }
  open "$DEST/Brim.app"
  echo "Done. Brim's setup window is open: allow what you want there, then move the pointer up to the notch."
}

main
