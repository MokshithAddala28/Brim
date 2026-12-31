#!/bin/sh
# Takes the pictures described by each script in Tools/pictures, into dist/pictures/<script name>.
cd "$(dirname "$0")/.."
OUT="$PWD/dist/pictures"; rm -rf "$OUT"; mkdir -p "$OUT"
for t in Tools/pictures/*.txt; do
  n=$(basename "$t" .txt)
  perl -e 'alarm 90; exec @ARGV or die' "$PWD/Brim.app/Contents/MacOS/Brim" --selftest "$t" "$OUT/$n" >/dev/null 2>&1
  echo "$n: $(ls "$OUT/$n" 2>/dev/null | grep -c png) pictures"
done
