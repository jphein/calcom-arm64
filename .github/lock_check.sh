#!/usr/bin/env bash
# lock_check.sh <yarn.lock> <mode> <package> <args>...: check every yarn.lock stanza of <package>.
#   exact <pkg> <version>...  every stanza resolves to one of the listed versions
#   line  <pkg> <version>...  as exact, and each descriptor's range stays on its own line: the resolved version has the
#                             range's major (for 1.x and up) or major.minor (for 0.x), so ^4.0.0 can never be served 2.5.7
#   floor <pkg> <x.y.z>       every stanza resolves to a plain x.y.z at or above the minimum
# Exit 0 when the check holds; 1 when it does not, or when the lock cannot be read (a header not ending in ':' or holding
# a TAB, a stanza with no or two `version:` lines, a `resolution:` that is not exactly "<pkg>@npm:<version>", a range
# `line` cannot read, no stanza of the package); 2 on a usage error.
#
# A stanza is a column-0 header ending in ':' and its indented lines; it belongs to <pkg> when ANY descriptor in its
# header, split on ", ", names the package: `<pkg>@...` under any protocol, or an alias `<other>@npm:<pkg>@...`
# (the reader of patches 0005/0006, moved here from build.yml so the tests can run it). xreview r1 on #12 (Sen 00:16):
# @babel/traverse used to be checked only for two named old versions; form-data and xmldom only for membership.
set -euo pipefail
usage() { echo "usage: lock_check.sh <yarn.lock> exact|line <package> <version>... | floor <package> <x.y.z>" >&2; exit 2; }
[ $# -ge 3 ] || usage
lock=$1 mode=$2 pkg=$3; shift 3
case "$mode" in
  exact|line) [ $# -ge 1 ] || usage ;;
  floor) [ $# = 1 ] || usage; [[ "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || usage ;;
  *) usage ;;
esac
[ -f "$lock" ] || { echo "lock_check: no lock at $lock" >&2; exit 1; }

# One record per stanza of the package, fields separated by TAB: "<version>\t<range>\x1f<range>...\t<header>", or a
# BADVER / BADRES / BADSHAPE line. xreview r2 on #12 (Sen 07:5x): (1) the record used to be space separated and read
# with `read -r ver ranges hdr`, so a range holding a space ("^4.0.0 || ^4.0.1") pushed the rest of the range list,
# and a second consumer's descriptor, into the header field unchecked; a TAB cannot occur in a yarn.lock header or
# range (a header holding one is BADSHAPE), and the ranges are joined by \x1f. (2) the `resolution:` locator, not the
# `version:` metadata, is what yarn fetches: every stanza must carry exactly one `resolution: "<pkg>@npm:<version>"`
# whose version is the stanza's `version:` (BADRES otherwise, including any non-npm protocol: patch:, git, file).
out=$(awk -v pkg="$pkg" '
  function flush(   n, i, d, r, ranges, hit) {
    if (!inst) return
    n = split(hdr, d, ", ")
    hit = 0; ranges = ""
    for (i = 1; i <= n; i++) {
      sub(/:$/, "", d[i]); gsub(/^"|"$/, "", d[i]); r = ""
      if (index(d[i], pkg "@") == 1) { r = substr(d[i], length(pkg) + 2); sub(/^npm:/, "", r) }
      else if (index(d[i], "@npm:" pkg "@") > 0) { r = substr(d[i], index(d[i], "@npm:" pkg "@") + length(pkg) + 6) }
      else continue
      hit = 1; ranges = ranges (ranges == "" ? "" : "\037") r
    }
    if (!hit) return
    if (nver != 1) { print "BADVER " nver " " hdr; return }
    if (nres != 1) { print "BADRES " nres " resolution lines in " hdr; return }
    if (res != pkg "@npm:" ver) { print "BADRES resolution " res " is not " pkg "@npm:" ver " in " hdr; return }
    print ver "\t" ranges "\t" hdr
  }
  /^[^ \t#]/ { if ($0 !~ /:$/ || index($0, "\t") > 0) { print "BADSHAPE " $0; next } flush(); hdr = $0; inst = 1; ver = ""; nver = 0; res = ""; nres = 0; next }
  inst && /^  version: / { ver = $2; nver++ }
  inst && /^  resolution: / { res = substr($0, 15); gsub(/^"|"$/, "", res); nres++ }
  END { flush() }' "$lock")

if grep -qE '^(BADVER|BADRES|BADSHAPE) ' <<<"$out"; then
  echo "lock_check: yarn.lock stanza the $pkg check cannot read:" >&2; grep -E '^(BADVER|BADRES|BADSHAPE) ' <<<"$out" >&2; exit 1
fi
[ -n "$out" ] || { echo "lock_check: yarn.lock has no $pkg stanza" >&2; exit 1; }

lineof() {   # lineof <x.y.z...>: 2 for 2.5.7, 0.8 for 0.8.15; empty when not a plain version
  [[ "$1" =~ ^([0-9]+)\.([0-9]+)\.[0-9]+([-+].*)?$ ]] || return 0
  if [ "${BASH_REMATCH[1]}" = 0 ]; then echo "0.${BASH_REMATCH[2]}"; else echo "${BASH_REMATCH[1]}"; fi
}
bad=0
while IFS=$'\t' read -r ver ranges hdr; do
  [ -n "$ver" ] && [ -n "$ranges" ] && [ -n "$hdr" ] || { echo "lock_check: $pkg record without its three fields: $ver" >&2; bad=1; continue; }
  case "$mode" in
    exact|line)
      ok=0; for a in "$@"; do [ "$ver" = "$a" ] && ok=1; done
      [ "$ok" = 1 ] || { echo "lock_check: $pkg $ver is outside $* in $hdr" >&2; bad=1; continue; }
      [ "$mode" = line ] || continue
      have=$(lineof "$ver")
      IFS=$'\x1f' read -r -a rs <<<"$ranges"
      for r in "${rs[@]}"; do
        [[ "$r" =~ ^[~^]?([0-9]+\.[0-9]+\.[0-9]+)$ ]] || { echo "lock_check: $pkg range '$r' is not [~^]x.y.z, line check cannot read it, in $hdr" >&2; bad=1; continue; }
        want=$(lineof "${BASH_REMATCH[1]}")
        [ "$want" = "$have" ] || { echo "lock_check: $pkg range '$r' asks for the $want line and resolves to $ver in $hdr" >&2; bad=1; }
      done ;;
    floor)
      [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "lock_check: $pkg $ver is not a plain x.y.z (floor $1) in $hdr" >&2; bad=1; continue; }
      [ "$(printf '%s\n%s\n' "$1" "$ver" | sort -V | head -n 1)" = "$1" ] || { echo "lock_check: $pkg $ver is below $1 in $hdr" >&2; bad=1; } ;;
  esac
done <<<"$out"
[ "$bad" = 0 ] || exit 1
echo "$pkg ($mode): $(grep -c . <<<"$out") stanza(s), versions $(cut -f1 <<<"$out" | sort -uV | paste -sd,)"
