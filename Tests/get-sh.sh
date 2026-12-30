#!/bin/sh
# The one-line install still finds the newest Brim when GitHub's API refuses to answer.
# Installs nothing: hdiutil is replaced by a stand-in that only looks at the download.
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/curl" <<'END'
#!/bin/sh
case "$*" in *api.github.com*) echo "curl: (22) The requested URL returned error: 403" >&2; exit 22 ;; esac
exec /usr/bin/curl "$@"
END
cat > "$T/hdiutil" <<'END'
#!/bin/sh
[ "$1" = attach ] && [ "$(tail -c 512 "$2" | head -c 4)" = koly ] && echo yes > "$FOUND"
exit 1
END
chmod +x "$T/curl" "$T/hdiutil"
# An empty folder in place of Applications, so it doesn't stop at "already installed".
sed "s#DEST=/Applications#DEST=$T#" get.sh > "$T/get.sh"
FOUND="$T/found" PATH="$T:$PATH" sh "$T/get.sh" > "$T/out" 2>&1
if [ -e "$T/found" ]; then echo "PASS the newest Brim is downloaded without GitHub's API"; else echo "FAIL $(tail -1 "$T/out")"; exit 1; fi
