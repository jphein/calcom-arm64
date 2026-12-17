#!/usr/bin/env bash
# Tests for .github/lock_check.sh against stanzas of two real cal.com locks (fixtures/): lock-patched.txt is the lock
# after patch 0006's resolutions (lockfix, 2026-12-16), lock-control.txt the same lock before them. xreview r1 on #12
# (Sen 00:16): (1) @babel/traverse must sit at or above the fixed version, not merely avoid two named versions;
# (2) a multi-version allowance must also hold each consumer on its own line (form-data@^4 resolving to 2.5.7 passed).
# Usage: bash .github/test_lock_check.sh [path to lock_check.sh]   (the second form is for perturbation runs)
set -u
here=$(cd "$(dirname "$0")" && pwd)
SUT=${1:-$here/lock_check.sh}
P=$here/fixtures/lock-patched.txt
C=$here/fixtures/lock-control.txt
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0
case_() {   # case_ <name> <expected rc> <lock> <mode> <args>...
  local name=$1 want=$2 out rc; shift 2
  out=$(bash "$SUT" "$@" 2>&1); rc=$?
  if [ "$rc" = "$want" ]; then echo "ok   $name (rc $rc)"; else echo "FAIL $name: rc $rc, expected $want: $out"; fail=1; fi
}
# mutant <name> <header ERE> <new version>: a copy of the patched lock whose first stanza matching the header gets
# the new version
mutant() {
  RE=$2 awk -v nv="$3" '/^[^ \t#]/ { inside = (!done && $0 ~ ENVIRON["RE"]); if (inside) done = 1 }
    inside && /^  version: / { print "  version: " nv; next } { print }' "$P" > "$t/$1"
  echo "$t/$1"
}
FD=(form-data 2.5.7 3.0.6 4.0.7)
XD=(@xmldom/xmldom 0.7.13 0.8.15 0.9.8)

case_ "patched: form-data versions are allowed"               0 "$P" exact "${FD[@]}"
case_ "patched: form-data consumers stay on their lines"      0 "$P" line  "${FD[@]}"
case_ "patched: xmldom consumers stay on their lines"         0 "$P" line  "${XD[@]}"
case_ "patched: @babel/traverse is at or above 7.23.2"        0 "$P" floor @babel/traverse 7.23.2
case_ "patched: shell-quote single version"                   0 "$P" exact shell-quote 1.8.4
case_ "control: unpatched form-data is refused"               1 "$C" exact "${FD[@]}"
case_ "control: unpatched xmldom is refused"                  1 "$C" line  "${XD[@]}"
case_ "control: @babel/traverse 7.17.3/7.22.11 are refused"   1 "$C" floor @babel/traverse 7.23.2

m=$(mutant fd4 '^"form-data@npm:\^4\.0\.0"' 2.5.7)
case_ "form-data@^4 forced to 2.5.7 passes the version set"   0 "$m" exact "${FD[@]}"
case_ "form-data@^4 forced to 2.5.7 is refused by line"       1 "$m" line  "${FD[@]}"
m=$(mutant xd8 '^"@xmldom/xmldom@npm:\^0\.8\.1"' 0.7.13)
case_ "xmldom@^0.8.1 forced to 0.7.13 is refused by line"     1 "$m" line  "${XD[@]}"
m=$(mutant xd9 '^"@xmldom/xmldom@npm:0\.9\.8"' 0.8.15)
case_ "xmldom@0.9.8 forced to 0.8.15 is refused by line"      1 "$m" line  "${XD[@]}"
m=$(mutant bt10 '^"@babel/traverse@npm:\^7\.22\.11"' 7.22.10)
case_ "@babel/traverse 7.22.10 is refused by the floor"       1 "$m" floor @babel/traverse 7.23.2
m=$(mutant bt232 '^"@babel/traverse@npm:\^7\.22\.11"' 7.23.2)
case_ "@babel/traverse exactly 7.23.2 passes the floor"       0 "$m" floor @babel/traverse 7.23.2
m=$(mutant btpre '^"@babel/traverse@npm:\^7\.22\.11"' 7.23.2-alpha.1)
case_ "a prerelease version is refused by the floor"          1 "$m" floor @babel/traverse 7.23.2
m=$(mutant bt8 '^"@babel/traverse@npm:\^7\.22\.11"' 8.0.0)
case_ "a higher major passes the floor"                       0 "$m" floor @babel/traverse 7.23.2
m=$(mutant sq '^"shell-quote@npm:\^1\.6\.1"' 1.8.3)
case_ "one stanza outside the allowed set is refused"         1 "$m" exact shell-quote 1.8.4

# shapes the reader must not guess at
sed 's/^"form-data@npm:\^4\.0\.0":$/"form-data@npm:4.x":/' "$P" > "$t/range"
case_ "an unreadable descriptor range is refused by line"     1 "$t/range" line "${FD[@]}"
sed 's/^"form-data@npm:\^4\.0\.0":$/"fd@npm:form-data@^2.5.0, form-data@npm:^4.0.0":/' "$P" > "$t/alias"
case_ "an alias descriptor is read and its line checked"      1 "$t/alias" line "${FD[@]}"
sed 's/^"form-data@npm:\^4\.0\.0":$/"fd@npm:form-data@^4.0.0, form-data@npm:^4.0.0":/' "$P" > "$t/alias-ok"
case_ "an alias descriptor on the right line passes"          0 "$t/alias-ok" line "${FD[@]}"
awk '{ print } /^"form-data@npm:\^4\.0\.0":$/ { print "  version: 4.0.7" }' "$P" > "$t/twover"
case_ "a stanza with two versions is refused (exact)"         1 "$t/twover" exact "${FD[@]}"
case_ "a stanza with two versions is refused (line)"          1 "$t/twover" line  "${FD[@]}"
sed 's/^"@babel\/traverse@npm:\^7\.24\.0":$/"@babel\/traverse@npm:^7.24.0"/' "$P" > "$t/shape"
case_ "a header without its colon is refused (floor)"         1 "$t/shape" floor @babel/traverse 7.23.2
case_ "a package with no stanza is refused"                   1 "$P" exact left-pad 1.3.0
case_ "a package with no stanza is refused (floor)"           1 "$P" floor left-pad 1.3.0
case_ "a missing lock file is refused"                        1 "$t/no-such-lock" exact "${FD[@]}"
case_ "no argument is a usage error"                          2
case_ "an unknown mode is a usage error"                      2 "$P" newest form-data
case_ "floor needs exactly one minimum"                       2 "$P" floor @babel/traverse
case_ "floor with two minimums is a usage error"              2 "$P" floor @babel/traverse 7.23.2 7.24.0
case_ "exact needs at least one version"                      2 "$P" exact form-data
case_ "a minimum that is not x.y.z is a usage error"          2 "$P" floor @babel/traverse 7.23

[ "$fail" = 0 ] && echo "lock_check: all cases pass" || echo "lock_check: FAILED"
exit $fail
