#!/usr/bin/env bash
# Tests for .github/tag_free.sh against a fake docker. The fake's answers are the ones measured against ghcr.io on
# 2026-12-17 (familiar, docker manifest inspect): an existing tag exits 0 with the manifest JSON; a missing tag in a
# readable repository exits 1 with "manifest unknown"; a repository the caller cannot read exits 1 with "... denied".
# Usage: bash .github/test_tag_free.sh [path to tag_free.sh]   (the second form is for perturbation runs)
set -u
here=$(cd "$(dirname "$0")" && pwd)
SUT=${1:-$here/tag_free.sh}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir "$t/bin"
cat > "$t/bin/docker" <<'FAKE'
#!/usr/bin/env bash
[ "$1 $2" = "manifest inspect" ] || { echo "fake docker: unexpected $*" >&2; exit 99; }
case "$FAKE_MODE" in
  exists)  printf '{\n\t"schemaVersion": 2\n}\n'; exit 0 ;;
  missing) echo "manifest unknown" >&2; exit 1 ;;
  nosuch)  echo "no such manifest: $3" >&2; exit 1 ;;
  denied)  echo "Get \"https://ghcr.io/v2/x/manifests/v1\": denied" >&2; exit 1 ;;
  silent)  exit 1 ;;
  timeout) exit 124 ;;
esac
FAKE
chmod +x "$t/bin/docker"
fail=0
case_() {   # case_ <name> <fake mode> <FORCE_RETAG> <expected rc>
  local out rc
  out=$(PATH="$t/bin:$PATH" FAKE_MODE=$2 FORCE_RETAG=$3 bash "$SUT" ghcr.io/jphein/calcom-arm64:v-test 2>&1); rc=$?
  if [ "$rc" = "$4" ]; then echo "ok   $1 (rc $rc)"; else echo "FAIL $1: rc $rc, expected $4: $out"; fail=1; fi
}
case_ "existing tag is refused"                    exists  false 1
case_ "existing tag passes only with force_retag"  exists  true  0
case_ "missing tag (manifest unknown) is free"     missing false 0
case_ "missing tag (no such manifest) is free"     nosuch  false 0
case_ "denied is not free: refused"                denied  false 2
case_ "denied is refused even with force_retag"    denied  true  2
case_ "silent failure is not free: refused"        silent  false 2
case_ "timeout is not free: refused"               timeout false 2
out=$(PATH="$t/bin:$PATH" FAKE_MODE=missing FORCE_RETAG=false bash "$SUT" 2>&1); rc=$?
if [ "$rc" = 2 ]; then echo "ok   no argument is a usage error (rc 2)"; else echo "FAIL no argument: rc $rc: $out"; fail=1; fi
out=$(PATH="$t/bin:$PATH" FAKE_MODE=exists FORCE_RETAG=yes bash "$SUT" ghcr.io/jphein/calcom-arm64:v-test 2>&1); rc=$?
if [ "$rc" = 2 ]; then echo "ok   FORCE_RETAG other than true/false is refused (rc 2)"; else echo "FAIL FORCE_RETAG=yes: rc $rc: $out"; fail=1; fi
[ "$fail" = 0 ] && echo "tag_free: all cases pass" || echo "tag_free: FAILED"
exit $fail
