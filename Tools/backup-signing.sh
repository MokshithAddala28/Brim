#!/bin/zsh
# Saves Brim's signing certificate and update key into one password-protected file.
#   Tools/backup-signing.sh <folder>
# You choose the password; keep it somewhere other than next to the file.
# To look inside later: openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -in <file> | tar x
set -euo pipefail
DEST=${1:?usage: Tools/backup-signing.sh <folder>}
[[ -d "$DEST" ]] || { echo "No such folder: $DEST" >&2; exit 1; }
KEYCHAIN="$HOME/Library/Keychains/brim-signing.keychain-db"
[[ -f "$KEYCHAIN" ]] || { echo "Nothing to back up: run Tools/setup-signing.sh first." >&2; exit 1; }
TMP=$(mktemp -d); chmod 700 "$TMP"; trap 'rm -rf "$TMP"' EXIT
cp "$KEYCHAIN" "$TMP/brim-signing.keychain-db"
security find-generic-password -s brim-signing-keychain -w > "$TMP/keychain-password.txt"
security find-generic-password -s brim-update-key -w > "$TMP/update-key.txt"
OUT="$DEST/Brim-signing-backup-$(date +%Y-%m-%d).enc"
echo "Choose a password for the backup (you'll type it twice)."
tar c -C "$TMP" . | /usr/bin/openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -salt -out "$OUT"
chmod 600 "$OUT"
echo "Saved $OUT"
