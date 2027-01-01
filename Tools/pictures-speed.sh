#!/bin/bash
# Measures this version against earlier ones on a lit screen: Brim's own processor use, and macOS's window drawing.
# Also films what moves. Results in dist/speed.
cd "$(dirname "$0")/.."
ROOT=$PWD; OUT=$ROOT/dist/speed; rm -rf "$OUT"; mkdir -p "$OUT/bin" "$OUT/scripts"
build() { # name, commit or nothing for what's here
  D=$ROOT; if [ -n "$2" ]; then D=$(mktemp -d); git archive "$2" Sources Package.swift | tar -x -C "$D"
    python3 - "$D/Sources/Brim/SelfTest.swift" <<'P'
import sys
f = sys.argv[1]; s = open(f).read(); a = '            case "hover", "drag":\n'; assert s.count(a) == 1
open(f, "w").write(s.replace(a, '            case "onstage":\n                panel.ignoresMouseEvents = true; panel.level = .screenSaver; panel.orderFrontRegardless()\n' + a))
P
  fi
  (cd "$D" && swift build -c release --triple arm64-apple-macosx13.0 2>&1 | grep -E 'error:|Compiling|Build' | tail -1
   cp "$(swift build -c release --triple arm64-apple-macosx13.0 --show-bin-path)/Brim" "$OUT/bin/$1")
}
build installed d485104; build now
say() { f="$OUT/scripts/$1.txt"; shift; printf 'set reset\nnoicons\nset music off\n' > "$f"; printf '%s\n' "$@" onstage 'wait 19' quit >> "$f"; }
say idle
say music 'set music on' fakemusic 'music at 64'
say home 'set music on' fakemusic 'music at 64' expand
say lyrics 'set music on' fakemusic 'music answer synced' 'set lyrics on' 'music at 3' expand 'music open on'
say system 'tab system' expand
say focus 'set pomoactivity on' 'pomo start'
say timer 'tab timer' 'pomo start' expand
secs() { ps -o cputime= -p "$1" | awk -F: '{print $1*60+$2}'; }
W=$(pgrep -x WindowServer)
echo "situation version brim% window-drawing% memoryMB" | tee "$OUT/speed.txt"
for t in idle music home lyrics system focus timer; do for v in installed now now installed; do # both ways round, to see what's only noise
  "$OUT/bin/$v" --selftest "$OUT/scripts/$t.txt" "$OUT/run" >/dev/null 2>&1 & P=$!; sleep 5
  a=$(secs $P); w=$(secs "$W"); sleep 12; b=$(secs $P); x=$(secs "$W")
  m=$(footprint "$P" 2>/dev/null | grep -m1 -oE 'Footprint: [0-9.]+ [KMG]B' | cut -d' ' -f2-)
  echo "$t $v $(echo "$a $b $w $x" | awk '{printf "%.1f %.1f", ($2-$1)/12*100, ($4-$3)/12*100}') $m" | tee -a "$OUT/speed.txt"; wait $P
done; done
cat > "$OUT/scripts/film.txt" <<'T'
set reset
noicons
set music on
fakemusic
music answer synced
set lyrics on
music at 64
wait 1
onstage
film music 20 33 none
film open 20 33 open
wait 0.5
film close 20 33 close
music at 11.2
expand
music open on
wait 1
film lyrics 20 120 none
snap ly-13.9
music at 33.9
wait 0.6
snap ly-seek-34.5
wait 1.2
snap ly-35.7
music at 40.2 stop
wait 2
snap ly-paused-40
music at 40.2
wait 1.6
snap ly-41.8
music at 12.5
wait 1.9
snap ly-back-14.4
music at 200
wait 0.8
music at 24.5
wait 2.4
snap ly-after-end-26.9
collapse
set music off
tab system
wait 0.5
film system 40 40 open
set pomoactivity on
pomo start
tab timer
wait 1
film timer 30 40 none
collapse
wait 1
film focus 40 33 none
popup volume 0.4 0.62
wait 0.8
film volume 16 33 popup volume 0.62 0.9
quit
T
for v in installed now; do "$OUT/bin/$v" --selftest "$OUT/scripts/film.txt" "$OUT/film-$v" > "$OUT/film-$v.txt" 2>&1; echo "film $v: $(ls "$OUT/film-$v" | wc -l)"; done
rm -rf "$OUT/bin" "$OUT/run"
