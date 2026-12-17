#!/usr/bin/env bash
# tag_free.sh <image ref>: exit 0 when the tag does not exist in the registry yet, so pushing it overwrites nothing.
# Exit 1 when it exists (unless FORCE_RETAG=true, the force_retag dispatch input); exit 2 when existence cannot be
# established (no access, timeout, silent failure, usage). Only "manifest unknown" / "no such manifest" count as free:
# a denied read also exits 1 from docker, and treating that as free is how an overwrite would slip through.
# Why (calcom-arm64 PR 12, 2026-12-17): the tag suffix is -p<applied patch count> and the stamp is the UTC day, so a
# rebuild with the same count on the same day mints the same tag, and docker push replaced the scanned p7 image's tag
# without a word. Measured answers from ghcr.io: .github/test_tag_free.sh.
set -u
ref=${1:-}
[ -n "$ref" ] || { echo "usage: tag_free.sh <image ref>" >&2; exit 2; }
force=${FORCE_RETAG:-false}
case "$force" in true|false) ;; *) echo "FORCE_RETAG must be true or false, got '$force'" >&2; exit 2 ;; esac
out=$(timeout 120 docker manifest inspect "$ref" 2>&1); rc=$?
if [ "$rc" = 0 ]; then
  if [ "$force" = true ]; then
    echo "tag $ref already exists; force_retag=true, so it will be overwritten" >&2; exit 0
  fi
  echo "tag $ref already exists in the registry: refusing to overwrite it (dispatch with force_retag=true to replace it on purpose)" >&2
  exit 1
fi
if [ "$rc" = 1 ] && grep -qiE '(^|[^a-z])(manifest unknown|no such manifest)' <<<"$out"; then
  echo "tag $ref is free"; exit 0
fi
echo "cannot tell whether $ref exists (docker manifest inspect rc $rc: $(head -c 300 <<<"$out")): refusing" >&2
exit 2
