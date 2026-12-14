#!/bin/zsh
# One-time setup on the Mac that publishes Brim. Creates:
#  1. a self-signed code-signing certificate, "Brim Local Signing", in its own keychain
#     (so macOS sees every build as the same app and keeps its permissions)
#  2. an Ed25519 key that signs updates, in the login keychain
#     (so installed copies refuse an update that didn't come from you)
# No private key is ever written into the repository.
# BACK THEM UP with Tools/backup-signing.sh: without them, installed copies can't be updated.
# Approach adapted from FakeID for Mac (MIT, see THIRD_PARTY.md).
set -euo pipefail
cd "$(dirname "$0")/.."
KEYCHAIN="$HOME/Library/Keychains/brim-signing-v2.keychain-db"
if [[ -f "$KEYCHAIN" ]]; then echo "Already set up."; exit 0; fi
TMP=$(mktemp -d); chmod 700 "$TMP"; trap 'rm -rf "$TMP"' EXIT

# Secrets go through stdin, so they never show up in the process list.
P=$(/usr/bin/openssl rand -hex 24)
print -r -- "add-generic-password -U -a brim -s brim-signing-keychain -w $P" | security -i
print -r -- "create-keychain -p $P \"$KEYCHAIN\"" | security -i
print -r -- "unlock-keychain -p $P \"$KEYCHAIN\"" | security -i
security set-keychain-settings -lut 900 "$KEYCHAIN"
cat > "$TMP/c.cnf" <<CNF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=Brim Local Signing
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CNF
/usr/bin/openssl req -x509 -newkey rsa:3072 -nodes -days 7300 -config "$TMP/c.cnf" \
  -keyout "$TMP/k.pem" -out "$TMP/c.pem" 2>/dev/null
export P
/usr/bin/openssl pkcs12 -export -inkey "$TMP/k.pem" -in "$TMP/c.pem" -name "Brim Local Signing" \
  -out "$TMP/i.p12" -passout env:P
print -r -- "import \"$TMP/i.p12\" -k \"$KEYCHAIN\" -P $P -T /usr/bin/codesign" | security -i >/dev/null
print -r -- "set-key-partition-list -S apple-tool:,apple:,codesign: -s -k $P \"$KEYCHAIN\"" | security -i >/dev/null
# Prove the saved password really opens it again once it's locked.
security lock-keychain "$KEYCHAIN"
print -r -- "unlock-keychain -p $(security find-generic-password -s brim-signing-keychain -w) \"$KEYCHAIN\"" | security -i
swift Tools/sign-update.swift keygen > UPDATE_KEY.pub
echo "Done. Public update key: $(<UPDATE_KEY.pub)"
echo "Now back up both keys: Tools/backup-signing.sh <folder>"
