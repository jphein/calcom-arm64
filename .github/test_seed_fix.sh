#!/usr/bin/env bash
# Tests for .github/seed_fix.sh on fixture trees shaped like the calcom/docker checkout the build uses
# (Dockerfile with LF endings, as the arm64 step leaves it; scripts/start.sh; calcom/ = the cal.com submodule).
# Measured 2026-12-17 on the p5 (live) and p8 images: no seed-app-store.ts anywhere, and calcom/docker v5.9.10's
# start.sh calls /calcom/packages/prisma/seed-app-store.ts, a path cal.com moved to scripts/ (cal.com v5.9.10's
# own scripts/start.sh calls /calcom/scripts/seed-app-store.ts). Flow e0fd867c.
# Usage: bash .github/test_seed_fix.sh [path to seed_fix.sh]   (the second form is for perturbation runs)
set -u
here=$(cd "$(dirname "$0")" && pwd)
SUT=${1:-$here/seed_fix.sh}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
OLD='npx ts-node --transpile-only /calcom/packages/prisma/seed-app-store.ts'
NEW='npx ts-node --transpile-only /calcom/scripts/seed-app-store.ts'
COPYLINE='COPY calcom/scripts/seed-app-store.ts ./scripts/seed-app-store.ts'
fail=0
mk() {  # mk <dir> <start.sh seed line or ""> <number of "COPY scripts scripts" lines> <seed present 1|0>
  local d=$1 line=$2 n=$3 seed=$4 i
  mkdir -p "$d/scripts" "$d/calcom/scripts"
  {
    printf 'FROM node:18 AS builder\nWORKDIR /calcom\nCOPY calcom/packages ./packages\n\n'
    printf 'FROM node:18 AS builder-two\nWORKDIR /calcom\nCOPY --from=builder /calcom/packages ./packages\n'
    for ((i = 0; i < n; i++)); do printf 'COPY scripts scripts\n'; done
    printf 'RUN scripts/replace-placeholder.sh a b\n\nFROM node:18 AS runner\nCOPY --from=builder-two /calcom ./\n'
    printf 'CMD ["/calcom/scripts/start.sh"]\n'
  } > "$d/Dockerfile"
  {
    printf '#!/bin/sh\nset -x\nnpx prisma migrate deploy --schema /calcom/packages/prisma/schema.prisma\n'
    [ -z "$line" ] || printf '%s\n' "$line"
    printf 'yarn start\n'
  } > "$d/scripts/start.sh"
  [ "$seed" = 0 ] || printf 'import prisma from "@calcom/prisma";\n' > "$d/calcom/scripts/seed-app-store.ts"
}
run() { (cd "$1" && bash "$SUT") > "$1.out" 2>&1; }
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
# 1. the measured shape: both edits land, in builder-two, exactly once
d=$t/c1; mk "$d" "$OLD" 1 1
if run "$d"; then
  c=$(grep -cxF "$COPYLINE" "$d/Dockerfile")
  after=$(grep -A1 -xF 'COPY scripts scripts' "$d/Dockerfile" | tail -n 1)
  stage=$(awk -v l="$COPYLINE" '/^FROM /{s=$NF} $0==l{print s}' "$d/Dockerfile")
  if [ "$c" = 1 ] && [ "$after" = "$COPYLINE" ] && [ "$stage" = builder-two ] \
     && grep -qxF "$NEW" "$d/scripts/start.sh" && ! grep -qF 'packages/prisma/seed-app-store.ts' "$d/scripts/start.sh"; then
    ok "measured shape: COPY after 'COPY scripts scripts' in builder-two, start.sh calls scripts/"
  else bad "measured shape: copies=$c after='$after' stage='$stage'; start.sh: $(grep seed "$d/scripts/start.sh")"; fi
else bad "measured shape: exit $? ($(tail -n 1 "$d.out"))"; fi
# 2. running twice changes nothing more (the step can be re-run on a dirty checkout)
cp "$d/Dockerfile" "$t/df1"; cp "$d/scripts/start.sh" "$t/ss1"
if run "$d" && cmp -s "$d/Dockerfile" "$t/df1" && cmp -s "$d/scripts/start.sh" "$t/ss1"; then ok "idempotent"
else bad "idempotent: second run exit or diff ($(tail -n 1 "$d.out"))"; fi
# 3. calcom/docker already fixed upstream: start.sh untouched, COPY still added
d=$t/c3; mk "$d" "$NEW" 1 1
if run "$d" && grep -qxF "$NEW" "$d/scripts/start.sh" && [ "$(grep -cxF "$COPYLINE" "$d/Dockerfile")" = 1 ]; then
  ok "upstream start.sh already on scripts/: kept, COPY added"
else bad "upstream already fixed ($(tail -n 1 "$d.out"))"; fi
# refusals: each must exit non-zero AND leave both files as they were (no half-applied tree)
refuse() {  # refuse <name> <start.sh line> <n copies> <seed present>
  local d=$t/r$RANDOM$RANDOM; mk "$d" "$2" "$3" "$4"
  cp "$d/Dockerfile" "$d.df"; cp "$d/scripts/start.sh" "$d.ss"
  if run "$d"; then bad "$1: exited 0"
  elif ! cmp -s "$d/Dockerfile" "$d.df" || ! cmp -s "$d/scripts/start.sh" "$d.ss"; then bad "$1: refused but changed a file"
  else ok "$1: refused, nothing changed ($(tail -n 1 "$d.out" | cut -c1-90))"; fi
}
refuse "cal.com ships no scripts/seed-app-store.ts" "$OLD" 1 0
refuse "start.sh calls no seed at all" "" 1 1
refuse "start.sh calls a third path" 'npx ts-node --transpile-only /calcom/apps/web/seed-app-store.ts' 1 1
refuse "no 'COPY scripts scripts' line" "$OLD" 0 1
refuse "two 'COPY scripts scripts' lines" "$OLD" 2 1
refuse "start.sh calls the old path twice" "$OLD
$OLD" 1 1
# the anchor in the wrong stage (the runner): the seed must land in builder-two, whose /calcom the runner copies
d=$t/rstage; mk "$d" "$OLD" 0 1
printf 'COPY scripts scripts\n' >> "$d/Dockerfile"
cp "$d/Dockerfile" "$d.df"; cp "$d/scripts/start.sh" "$d.ss"
if run "$d"; then bad "anchor in the runner stage: exited 0"
elif ! cmp -s "$d/Dockerfile" "$d.df" || ! cmp -s "$d/scripts/start.sh" "$d.ss"; then bad "anchor in the runner stage: refused but changed a file"
else ok "anchor in the runner stage: refused, nothing changed ($(tail -n 1 "$d.out" | cut -c1-90))"; fi
[ "$fail" = 0 ] && echo "test_seed_fix: all passed" || echo "test_seed_fix: FAILED"
exit "$fail"
