#!/bin/bash
# Fail unless every payload entry is root:wheel with the modes Installer should apply.
set -euo pipefail
if (( $# != 1 )); then
  echo "Usage: $0 Kinwall-Helper.pkg" >&2
  exit 2
fi
OUT=$(mktemp -d "${TMPDIR:-/tmp}/kinwall-check-pkg.XXXXXX")
trap 'rm -r "$OUT"' EXIT
pkgutil --expand "$1" "$OUT/pkg"
status=0
# Leave existing /Applications and /Library directories as they are.
if ! grep -q 'overwrite-permissions="false"' "$OUT/pkg/PackageInfo"; then
  echo "PackageInfo must set overwrite-permissions=\"false\"." >&2
  status=1
fi
lsbom -p MUGf "$OUT/pkg/Bom" | awk -F '\t' '
  {
    mode = $1; sub(/ +$/, "", mode); owner = $2 ":" $3; path = $4
    if (path == "./Library/PrivilegedHelperTools") want = "drwxr-xr-t"
    else if (mode ~ /^d/) want = "drwxr-xr-x"
    else if (path ~ /\.app\/Contents\/MacOS\/[^\/]+$/ || path ~ /^\.\/Library\/PrivilegedHelperTools\/family\.kinwall\.mac\.(daemon|uninstall)$/) want = "-rwxr-xr-x"
    else want = "-rw-r--r--"
    # AppleDouble entries carry extended attributes such as com.apple.provenance, not files.
    if (path ~ /\/\._[^\/]+$/) next
    if (mode != want || owner != "root:wheel") {
      printf "%s %s %s: expected %s root:wheel\n", mode, owner, path, want > "/dev/stderr"; bad = 1
    }
    n++
  }
  /PrivilegedHelperTools\/family\.kinwall\.mac\.uninstall$/ { uninstaller = 1 }
  END { if (!uninstaller) { print "Missing the uninstall script." > "/dev/stderr"; bad = 1 }
        if (bad || n == 0) exit 1; printf "%d payload entries are root:wheel with expected modes.\n", n }' || status=1
exit "$status"
