#!/bin/sh
# Every icon must exist in macOS 13, the oldest Brim runs on: a newer one shows as nothing at all.
cd "$(dirname "$0")/.."
LIST=/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
find Sources -name '*.swift' ! -name 'SelfTest*' -exec cat {} + | grep -oE '"[a-z0-9]+([.][a-z0-9]+)*"' | tr -d '"' | sort -u > "$T/names"
plutil -convert json -o "$T/list" "$LIST" || exit 1
osascript -l JavaScript - "$T/names" "$T/list" <<'END'
function run(a) {
  ObjC.import("Foundation")
  const read = p => ObjC.unwrap($.NSString.stringWithContentsOfFileEncodingError(p, 4, null))
  const list = JSON.parse(read(a[1])), names = read(a[0]).split("\n").filter(n => list.symbols[n])
  const late = names.filter(n => parseFloat(list.year_to_release[list.symbols[n]].macOS) > 13.0)
  if (names.length < 50) return "FAIL only " + names.length + " icons found"
  return late.length ? "FAIL not in macOS 13: " + late.join(", ") : "PASS all " + names.length + " icons exist in macOS 13"
}
END
