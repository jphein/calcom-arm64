#!/usr/bin/env bash
# apply_patches.sh <series file> <patch dir> <tree>: apply the patches named in the series file to <tree>, in order.
# Prints the applied count on stdout (and one "applied <name>" line per patch on stderr). Exit 0 when every patch in
# the series applied; 1 on any refusal; 2 on a usage error.
#
# xreview r1 on #12 (Sen 00:16): the old loop chained `apply --check && apply && n=$((n+1))`; a failed link of an &&
# list does not trip errexit, so a patch that stopped applying was skipped silently and only the count noticed, and a
# missing patch plus an extra one still added up to 8. Here:
#   - the series is an exact ordered inventory: every non-comment line is NNNN-<name>.patch with NNNN equal to its
#     position (0001, 0002, ...), so a renamed, reordered or skipped number is refused;
#   - the *.patch files in <patch dir> must be exactly the series, no more, no fewer;
#   - every `git apply` runs as its own command and a refusal exits 1 at once, naming the patch.
set -euo pipefail
usage() { echo "usage: apply_patches.sh <series file> <patch dir> <tree>" >&2; exit 2; }
[ $# = 3 ] || usage
series=$1 dir=$2 tree=$3
die() { echo "apply_patches: $*" >&2; exit 1; }
[ -f "$series" ] || die "no series file at $series"
[ -d "$dir" ] || die "no patch dir at $dir"
[ -d "$tree" ] || die "no tree at $tree"

mapfile -t want < <(grep -vE '^[[:space:]]*(#|$)' "$series" || true)
[ "${#want[@]}" -gt 0 ] || die "the series lists no patch"
i=0
for name in "${want[@]}"; do
  i=$((i + 1))
  [[ "$name" =~ ^([0-9]{4})-[A-Za-z0-9._-]+\.patch$ ]] || die "series line $i is not NNNN-<name>.patch: '$name'"
  [ "$((10#${BASH_REMATCH[1]}))" = "$i" ] || die "series line $i is $name: its number must be $(printf '%04d' "$i") (renamed, reordered or a gap)"
done

have=$(cd "$dir" && find . -maxdepth 1 -name '*.patch' -printf '%f\n' | LC_ALL=C sort)
listed=$(printf '%s\n' "${want[@]}" | LC_ALL=C sort)
if [ "$have" != "$listed" ]; then
  echo "apply_patches: the patches in $dir are not the series:" >&2
  diff <(printf '%s\n' "$listed") <(printf '%s\n' "$have") | sed -n 's/^</  in the series, not on disk:/p; s/^>/  on disk, not in the series:/p' >&2
  exit 1
fi

# xreview r2 on #12 (finding 4, Sen 07:5x): `find -name` lists a symlink too, and git apply follows it, so a listed
# name could read a patch from outside <patch dir>. Every listed patch must be a regular file and not a symlink; the
# names are basenames (the regex above), so with no symlink the file is inside <patch dir>.
for name in "${want[@]}"; do
  [ ! -L "$dir/$name" ] || die "$name is a symlink; a patch must be a regular file inside $dir"
  [ -f "$dir/$name" ] || die "$name is not a regular file"
done

n=0
for name in "${want[@]}"; do
  p=$(cd "$dir" && pwd)/$name
  if ! out=$(git -C "$tree" apply --check "$p" 2>&1); then die "$name does not apply: $out"; fi
  if ! out=$(git -C "$tree" apply "$p" 2>&1); then die "$name failed to apply after its check passed: $out"; fi
  n=$((n + 1))
  echo "applied $name" >&2
done
[ "$n" = "${#want[@]}" ] || die "applied $n of ${#want[@]}"
echo "$n"
