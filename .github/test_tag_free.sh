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
  # xreview r1 on #13 (Sen 00:16): only the exact registry answer is free; these must all refuse
  mixed)   printf 'manifest unknown\nunauthorized: authentication required\n' >&2; exit 1 ;;
  mixed2)  printf 'unauthorized: authentication required\nmanifest unknown\n' >&2; exit 1 ;;
  suffix)  echo "manifest unknownish" >&2; exit 1 ;;
  prefix)  echo "error: manifest unknown" >&2; exit 1 ;;
  upper)   echo "MANIFEST UNKNOWN" >&2; exit 1 ;;
  otherref) echo "no such manifest: ghcr.io/jphein/calcom-arm64:v-other" >&2; exit 1 ;;
  rc2)     echo "manifest unknown" >&2; exit 2 ;;
  throttle) echo "toomanyrequests: retry-after: 60" >&2; exit 1 ;;
  network) echo "Get \"https://ghcr.io/v2/\": dial tcp: lookup ghcr.io: no such host" >&2; exit 1 ;;
  crlf)    printf 'manifest unknown\r\n' >&2; exit 1 ;;
  # xreview r2 on #13 point 2: the contract is the exact answer AFTER $( ) strips trailing LFs, not byte equality
  lflf)    printf 'manifest unknown\n\n\n' >&2; exit 1 ;;
  embedlf) printf 'manifest unknown\n\nmanifest unknown\n' >&2; exit 1 ;;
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
case_ "manifest unknown plus unauthorized: refused" mixed  false 2
case_ "unauthorized plus manifest unknown: refused" mixed2 false 2
case_ "mixed diagnostics refused even with force"   mixed  true  2
case_ "mixed diagnostics, other order, with force"  mixed2 true  2
case_ "'manifest unknownish' is not free"           suffix false 2
case_ "'error: manifest unknown' is not free"       prefix false 2
case_ "a case variant is not the measured answer"   upper  false 2
case_ "no such manifest for another ref: refused"   otherref false 2
case_ "manifest unknown with rc 2: refused"         rc2    false 2
case_ "throttling is not free: refused"             throttle false 2
case_ "a network error is not free: refused"        network false 2
case_ "a trailing CR is not the measured answer"    crlf   false 2
case_ "trailing LFs are stripped: still free"       lflf   false 0
case_ "an LF inside the answer is not free"         embedlf false 2
out=$(PATH="$t/bin:$PATH" FAKE_MODE=missing FORCE_RETAG=false bash "$SUT" 2>&1); rc=$?
if [ "$rc" = 2 ]; then echo "ok   no argument is a usage error (rc 2)"; else echo "FAIL no argument: rc $rc: $out"; fail=1; fi
out=$(PATH="$t/bin:$PATH" FAKE_MODE=exists FORCE_RETAG=yes bash "$SUT" ghcr.io/jphein/calcom-arm64:v-test 2>&1); rc=$?
if [ "$rc" = 2 ]; then echo "ok   FORCE_RETAG other than true/false is refused (rc 2)"; else echo "FAIL FORCE_RETAG=yes: rc $rc: $out"; fail=1; fi
# xreview r1 on #13 finding 2 (Sen 00:16): two dispatches could both find a tag free and both push; the workflow holds
# one build at a time (a top-level concurrency group, queued, never cancelled mid-push). xreview r2 point 4: the group
# must be the CONSTANT name, since a per-run or per-ref group (any ${{ }} in it) would not serialize dispatches.
# Known limit (r2 point 3): GitHub keeps one pending run per group, so a third dispatch can replace a queued second.
wf=$here/workflows/build.yml
if python3 -c 'import sys,yaml; c=yaml.safe_load(open(sys.argv[1])).get("concurrency"); sys.exit(0 if isinstance(c,dict) and c.get("group") == "build-arm64-ghcr-push" and c.get("cancel-in-progress") is False else 1)' "$wf"; then
  echo "ok   build.yml has the constant concurrency group build-arm64-ghcr-push with cancel-in-progress: false"
else echo "FAIL build.yml concurrency is not the constant group build-arm64-ghcr-push with cancel-in-progress: false"; fail=1; fi
[ "$fail" = 0 ] && echo "tag_free: all cases pass" || echo "tag_free: FAILED"
exit $fail
