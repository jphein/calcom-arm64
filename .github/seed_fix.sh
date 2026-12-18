#!/usr/bin/env bash
# seed_fix.sh: make the image's app-store seed run (Flow e0fd867c). Run from the calcom/docker checkout root, after
# the arm64 step has normalised the Dockerfile's line endings. Tests: .github/test_seed_fix.sh.
#
# Measured 2026-12-17 on the p5 (live) and p8 images: start.sh runs
#   npx ts-node --transpile-only /calcom/packages/prisma/seed-app-store.ts
# on every start, but cal.com moved that file to scripts/seed-app-store.ts, and calcom/docker's Dockerfile copies
# only its OWN scripts/ (start.sh, replace-placeholder.sh, wait-for-it.sh), never cal.com's. So the seed is absent
# and every start logs a ts-node failure while the app store's App rows are never written. cal.com v5.9.10's own
# scripts/start.sh calls /calcom/scripts/seed-app-store.ts; this does the same:
#   1. Dockerfile: right after builder-two's single `COPY scripts scripts`, copy cal.com's seed into /calcom/scripts
#      (the runner takes /calcom whole from builder-two; the seed's @calcom/* imports resolve from /calcom/node_modules);
#   2. scripts/start.sh: the one seed line now names /calcom/scripts/seed-app-store.ts.
# Everything is checked before anything is written, so a refusal leaves both files as they were. A second run is a
# no-op. An upstream calcom/docker that already calls scripts/ keeps its start.sh; the COPY is still added.
set -euo pipefail
OLD='npx ts-node --transpile-only /calcom/packages/prisma/seed-app-store.ts'
NEW='npx ts-node --transpile-only /calcom/scripts/seed-app-store.ts'
ANCHOR='COPY scripts scripts'
COPYLINE='COPY calcom/scripts/seed-app-store.ts ./scripts/seed-app-store.ts'
die() { echo "seed_fix: refusing: $*" >&2; exit 1; }
[ -s calcom/scripts/seed-app-store.ts ] || die "cal.com checkout has no scripts/seed-app-store.ts (moved again? read cal.com's scripts/start.sh)"
[ -f Dockerfile ] && [ -f scripts/start.sh ] || die "run from the calcom/docker checkout root (Dockerfile, scripts/start.sh)"
n=$(grep -cxF "$ANCHOR" Dockerfile || true)
[ "$n" = 1 ] || die "Dockerfile has $n '$ANCHOR' lines, expected 1"
stage=$(awk -v a="$ANCHOR" '/^FROM /{s=$NF} $0==a{print s}' Dockerfile)
[ "$stage" = builder-two ] || die "'$ANCHOR' is in stage '$stage', expected builder-two"
seeds=$(grep -c 'seed-app-store' scripts/start.sh || true)
olds=$(grep -cxF "$OLD" scripts/start.sh || true)
news=$(grep -cxF "$NEW" scripts/start.sh || true)
[ "$seeds" = 1 ] && [ $((olds + news)) = 1 ] \
  || die "start.sh must have exactly one seed line, at the old or the new path (seed lines $seeds, old $olds, new $news)"
have=$(grep -cxF "$COPYLINE" Dockerfile || true)
case $have in
  0) awk -v a="$ANCHOR" -v c="$COPYLINE" '{print} $0==a{print c}' Dockerfile > Dockerfile.seedfix
     mv Dockerfile.seedfix Dockerfile ;;
  1) [ "$(grep -A1 -xF "$ANCHOR" Dockerfile | tail -n 1)" = "$COPYLINE" ] || die "the seed COPY exists but not right after '$ANCHOR'" ;;
  *) die "the seed COPY appears $have times" ;;
esac
if [ "$olds" = 1 ]; then
  awk -v o="$OLD" -v n="$NEW" '$0==o{print n; next} {print}' scripts/start.sh > scripts/start.sh.seedfix
  chmod --reference=scripts/start.sh scripts/start.sh.seedfix
  mv scripts/start.sh.seedfix scripts/start.sh
fi
grep -qxF "$NEW" scripts/start.sh && [ "$(grep -cxF "$COPYLINE" Dockerfile)" = 1 ] || die "post-check failed"
echo "seed_fix: Dockerfile copies cal.com's scripts/seed-app-store.ts in builder-two; start.sh calls /calcom/scripts/seed-app-store.ts"
