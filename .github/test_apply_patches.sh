#!/usr/bin/env bash
# Tests for .github/apply_patches.sh on a scratch git tree with three tiny patches (xreview r1 on #12, Sen 00:16:
# a failed apply must stop the run, and the applied set must be an exact ordered inventory, so a missing patch plus an
# extra one can no longer add up to the expected count, and a renamed patch can no longer move in the order).
# Usage: bash .github/test_apply_patches.sh [path to apply_patches.sh]   (the second form is for perturbation runs)
set -u
here=$(cd "$(dirname "$0")" && pwd)
SUT=${1:-$here/apply_patches.sh}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0

# a pristine tree with three files, and one patch per file
mk_tree() {   # mk_tree <dir>
  mkdir -p "$1"; git -C "$1" init -q
  printf 'a\n' > "$1/a.txt"; printf 'b\n' > "$1/b.txt"; printf 'c\n' > "$1/c.txt"
}
mk_tree "$t/base"
for f in a b c; do
  cp -r "$t/base" "$t/edit-$f"; printf '%s2\n' "$f" >> "$t/edit-$f/$f.txt"
  (cd "$t" && diff -u "base/$f.txt" "edit-$f/$f.txt" | sed -e "s|^--- base/|--- a/|" -e "s|^+++ edit-$f/|+++ b/|") > "$t/$f.patch"
done
mk_set() {   # mk_set <dir> <name>... : a patch dir holding the named patches; a name's leading letter picks the body
  local d=$1; shift; mkdir -p "$d"; printf 'readme\n' > "$d/README.md"
  local n; for n in "$@"; do cp "$t/${n:5:1}.patch" "$d/$n"; done
}
case_() {   # case_ <name> <expected rc> <expected stdout or -> <series file> <patch dir>
  local name=$1 want=$2 wantout=$3 out rc tree
  tree=$(mktemp -d "$t/tree.XXXX"); rmdir "$tree"; cp -r "$t/base" "$tree"
  out=$(bash "$SUT" "$4" "$5" "$tree" 2>"$t/err"); rc=$?
  if [ "$rc" != "$want" ]; then echo "FAIL $name: rc $rc, expected $want: $(cat "$t/err")"; fail=1; return; fi
  if [ "$wantout" != - ] && [ "$out" != "$wantout" ]; then echo "FAIL $name: stdout '$out', expected '$wantout'"; fail=1; return; fi
  echo "ok   $name (rc $rc)"
}
series() { local f; f=$(mktemp "$t/series.XXXX"); printf '%s\n' "$@" > "$f"; echo "$f"; }

good=(0001-a.patch 0002-b.patch 0003-c.patch)
mk_set "$t/p-good" "${good[@]}"
case_ "the exact series applies and prints its count"       0 3 "$(series "${good[@]}")" "$t/p-good"
s=$(series '# comment' '' "${good[@]}")
case_ "comments and blank lines in the series are ignored"  0 3 "$s" "$t/p-good"

mk_set "$t/p-missing" 0001-a.patch 0003-c.patch
case_ "a patch listed in the series but missing is refused" 1 - "$(series "${good[@]}")" "$t/p-missing"

mk_set "$t/p-extra" "${good[@]}" 0004-a.patch
case_ "a patch on disk but not in the series is refused"    1 - "$(series "${good[@]}")" "$t/p-extra"

mk_set "$t/p-swap" 0001-a.patch 0003-c.patch 0004-b.patch
case_ "missing 0002 plus an extra 0004 is refused (count 3)" 1 - "$(series "${good[@]}")" "$t/p-swap"

mk_set "$t/p-renum" 0001-a.patch 0003-c.patch 0009-b.patch
case_ "a renamed patch (0002 -> 0009) is refused"           1 - "$(series 0001-a.patch 0003-c.patch 0009-b.patch)" "$t/p-renum"

mk_set "$t/p-gap" 0001-a.patch 0003-b.patch
case_ "a numbering gap in the series is refused"            1 - "$(series 0001-a.patch 0003-b.patch)" "$t/p-gap"

case_ "a series out of order is refused"                    1 - "$(series 0002-b.patch 0001-a.patch 0003-c.patch)" "$t/p-good"

mk_set "$t/p-dup" 0001-a.patch 0002-a.patch
case_ "a patch that does not apply stops the run (rc 1)"    1 - "$(series 0001-a.patch 0002-a.patch)" "$t/p-dup"

mk_set "$t/p-bad" 0001-a.patch 0002-b.patch
printf 'not a patch\n' > "$t/p-bad/0002-b.patch"
case_ "a corrupt patch stops the run (rc 1)"                1 - "$(series 0001-a.patch 0002-b.patch)" "$t/p-bad"

mk_set "$t/p-name" "0001-a b.patch"
case_ "a name outside NNNN-<name>.patch is refused"         1 - "$(series "0001-a b.patch")" "$t/p-name"

# xreview r2 on #12 (finding 4, Sen 07:5x): a listed name that is a symlink was counted and read by git apply, so a
# patch could come from outside the patch dir; every listed patch must be a regular file, never a symlink
mkdir -p "$t/outside"; cp "$t/b.patch" "$t/outside/evil.patch"
mk_set "$t/p-symout" 0001-a.patch 0003-c.patch; ln -s "$t/outside/evil.patch" "$t/p-symout/0002-b.patch"
case_ "a symlinked patch pointing outside the dir is refused" 1 - "$(series "${good[@]}")" "$t/p-symout"
mk_set "$t/p-symrel" 0001-a.patch 0003-c.patch; ln -s ../outside/evil.patch "$t/p-symrel/0002-b.patch"
case_ "a relative symlink out of the dir is refused"        1 - "$(series "${good[@]}")" "$t/p-symrel"
mk_set "$t/p-symin" 0001-a.patch 0003-c.patch; cp "$t/b.patch" "$t/p-symin/b-body"; ln -s b-body "$t/p-symin/0002-b.patch"
case_ "a symlinked patch inside the dir is refused too"     1 - "$(series "${good[@]}")" "$t/p-symin"
mk_set "$t/p-dirent" 0001-a.patch 0003-c.patch; mkdir "$t/p-dirent/0002-b.patch"
case_ "a directory named like a patch is refused"           1 - "$(series "${good[@]}")" "$t/p-dirent"
s=$(mktemp "$t/series.XXXX"); printf '0001-a.patch\r\n0002-b.patch\r\n0003-c.patch\r\n' > "$s"
case_ "a CRLF series is refused"                            1 - "$s" "$t/p-good"

case_ "an empty series is refused"                          1 - "$(series '# nothing')" "$t/p-good"
mkdir -p "$t/p-none"
case_ "an empty series over an empty patch dir is refused"  1 - "$(series '# nothing')" "$t/p-none"
case_ "a missing series file is refused"                    1 - "$t/no-such-series" "$t/p-good"

# a refused run must not leave a partly patched tree behind it unnoticed: the stop is at the failing patch, and the
# patches before it stay applied (git apply is per patch), so the caller must treat rc != 0 as fatal; check the stop
tree=$(mktemp -d "$t/tree.XXXX"); rmdir "$tree"; cp -r "$t/base" "$tree"
bash "$SUT" "$(series 0001-a.patch 0002-a.patch)" "$t/p-dup" "$tree" >/dev/null 2>&1
if [ "$(cat "$tree/a.txt")" = "$(printf 'a\na2')" ] && [ "$(cat "$tree/b.txt")" = b ]; then echo "ok   the run stops at the failing patch"
else echo "FAIL the run did not stop at the failing patch: a=$(cat "$tree/a.txt" | paste -sd,) b=$(cat "$tree/b.txt" | paste -sd,)"; fail=1; fi

out=$(bash "$SUT" 2>&1); rc=$?
if [ "$rc" = 2 ]; then echo "ok   no argument is a usage error (rc 2)"; else echo "FAIL no argument: rc $rc: $out"; fail=1; fi

# the real series: patches/series must list exactly the patches in patches/, in order (a cheap check on every run)
real=$(cd "$here/.." && pwd)
if [ -f "$real/patches/series" ]; then
  want=$(cd "$real/patches" && ls -1 -- *.patch | LC_ALL=C sort)
  have=$(grep -vE '^[[:space:]]*(#|$)' "$real/patches/series")
  if [ "$want" = "$have" ]; then echo "ok   patches/series lists every patch in patches/, in order"
  else echo "FAIL patches/series differs from patches/*.patch:"; diff <(printf '%s\n' "$have") <(printf '%s\n' "$want"); fail=1; fi
else echo "FAIL patches/series is missing"; fail=1; fi

[ "$fail" = 0 ] && echo "apply_patches: all cases pass" || echo "apply_patches: FAILED"
exit $fail
