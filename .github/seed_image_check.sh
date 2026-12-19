#!/bin/sh
# seed_image_check.sh: run INSIDE the built image (build.yml mounts it read-only), Flow e0fd867c. Proves the app-store
# seed that .github/seed_fix.sh wires up is in the image, that start.sh calls it at that path (one seed line only),
# and that the seed's @calcom/* imports resolve from its directory. It does not run the seed (that needs the
# database): the first real start does, and the smoke after the re-pin reads the App rows it writes.
set -eu
seed=/calcom/scripts/seed-app-store.ts
test -s "$seed" || { echo "seed_image_check: $seed missing or empty" >&2; exit 1; }
n=$(grep -c 'seed-app-store' /calcom/scripts/start.sh || true)
[ "$n" = 1 ] || { echo "seed_image_check: start.sh has $n seed lines, expected 1" >&2; exit 1; }
grep -qxF "npx ts-node --transpile-only $seed" /calcom/scripts/start.sh \
  || { echo "seed_image_check: start.sh does not call $seed" >&2; exit 1; }
cd /calcom/scripts
for m in @calcom/prisma/package.json @calcom/app-store/package.json; do
  node -e 'process.stdout.write(require.resolve(process.argv[1]) + "\n")' "$m" \
    || { echo "seed_image_check: $m does not resolve from /calcom/scripts" >&2; exit 1; }
done
echo "seed_image_check: $seed present, start.sh calls it, its @calcom imports resolve"
