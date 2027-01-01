#!/bin/sh
# Runs every test in this folder:  ./build.sh && Tests/run.sh
# A .txt is a script for Brim's built-in self-test, a .sh runs by itself. Both print PASS or FAIL lines.
# On a Mac with a notch each .txt also runs as if there were none. Your own settings and files aren't touched.
cd "$(dirname "$0")/.."
BRIM="${BRIM:-$PWD/Brim.app/Contents/MacOS/Brim}"
OUT="${OUT:-$PWD/dist/tests}"
[ -x "$BRIM" ] || { echo "No Brim at $BRIM. Run ./build.sh first."; exit 1; }
rm -rf "$OUT"; mkdir -p "$OUT"
BAD=0
report() { # name, lines
  if [ -z "$2" ] || echo "$2" | grep -q '^ *FAIL'; then BAD=$((BAD + 1)); echo "✗ $1"; echo "${2:-  no result: it crashed or hung}" | grep -v '^ *PASS'
  else echo "✓ $1 ($(echo "$2" | grep -c PASS))"; echo "$2" | grep SKIP; fi
}
brim() { # name, script
  perl -e 'alarm 150; exec @ARGV or die' "$BRIM" --selftest "$2" "$OUT/$1" >"$OUT/$1.out" 2>&1
  report "$1" "$(grep -aE '^ *(PASS|FAIL|SKIP|unknown)' "$OUT/$1/log.txt" 2>/dev/null | sed 's/^unknown/FAIL unknown/')"
}
for t in Tests/*.txt; do
  n=$(basename "$t" .txt)
  brim "$n" "$t"
  if [ -z "$CI" ]; then { echo nonotch; cat "$t"; } > "$OUT/$n.nonotch.txt"; brim "$n-without-notch" "$OUT/$n.nonotch.txt"; fi
done
for t in Tests/*.sh; do [ "$t" = Tests/run.sh ] || report "$(basename "$t" .sh)" "$(sh "$t" 2>&1 | grep -E '^(PASS|FAIL)')"; done
[ $BAD = 0 ] && echo "Everything passed." || { echo "$BAD failed."; exit 1; }
