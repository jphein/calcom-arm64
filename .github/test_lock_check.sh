#!/usr/bin/env bash
# Tests for .github/lock_check.sh against stanzas of two REAL cal.com locks (fixtures/), regenerated on gpu0
# 2026-12-17 by yarn 3.4.1 `install --mode update-lockfile` (xreview r2 on #12, finding 2: the old patched fixture was
# a version-line rewrite whose resolution: lines still named the old versions): lock-patched.txt is bf89991 after
# patches/series, lock-control.txt pristine bf89991. xreview r1 on #12 (Sen 00:16): (1) @babel/traverse must sit at or
# above the fixed version, not merely avoid two named versions; (2) a multi-version allowance must also hold each
# consumer on its own line. In the real patched lock every forced stanza has an EXACT header ("form-data@npm:4.0.7"),
# so `line` there sees no consumer range; the line cases run on "ranged", the control lock with each form-data and
# xmldom stanza moved to an allowed version on its own line (version: and resolution: together), as a lock would read
# with in-range upgrades and no resolutions. The resolutions themselves are checked by resolutions_check.py.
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
# setv <in> <out> <pkg> <header ERE> <new version>: copy <in>, giving the first stanza whose header matches the ERE
# the new version on BOTH its version: and its resolution: line (resolution "<pkg>@npm:<new version>")
setv() {
  RE=$4 awk -v pkg="$3" -v nv="$5" '/^[^ \t#]/ { inside = (!done && $0 ~ ENVIRON["RE"]); if (inside) done = 1 }
    inside && /^  version: / { print "  version: " nv; next }
    inside && /^  resolution: / { print "  resolution: \"" pkg "@npm:" nv "\""; next } { print }' "$1" > "$2"
}
mutant() {   # mutant <name> <lock> <pkg> <header ERE> <new version>: echo the path of the mutated copy
  setv "$2" "$t/$1" "$3" "$4" "$5"; echo "$t/$1"
}
FD=(form-data 2.5.7 3.0.6 4.0.7)
XD=(@xmldom/xmldom 0.7.13 0.8.15 0.9.8)

# ranged: the control lock with every form-data and xmldom consumer on an allowed version of its own line
cp "$C" "$t/r0"; i=0
for spec in 'form-data|^"form-data@npm:\^2\.5\.0"|2.5.7' 'form-data|^"form-data@npm:\^3\.0\.0, |3.0.6' \
            'form-data|^"form-data@npm:\^4\.0\.0"|4.0.7' 'form-data|^"form-data@npm:~2\.3\.2"|2.5.7' \
            '@xmldom/xmldom|^"@xmldom/xmldom@npm:\^0\.7\.5"|0.7.13' '@xmldom/xmldom|^"@xmldom/xmldom@npm:\^0\.8\.1"|0.8.15' \
            '@xmldom/xmldom|^"@xmldom/xmldom@npm:\^0\.8\.10"|0.8.15' '@xmldom/xmldom|^"@xmldom/xmldom@npm:\^0\.8\.5"|0.8.15' \
            '@xmldom/xmldom|^"@xmldom/xmldom@npm:\^0\.8\.8"|0.8.15'; do
  IFS='|' read -r pk re nv <<<"$spec"; setv "$t/r$i" "$t/r$((i+1))" "$pk" "$re" "$nv"; i=$((i+1))
done
R=$t/r$i

case_ "patched: form-data versions are allowed"               0 "$P" exact "${FD[@]}"
case_ "patched: form-data stanzas pass line (exact headers)"  0 "$P" line  "${FD[@]}"
case_ "patched: xmldom stanzas pass line (exact headers)"     0 "$P" line  "${XD[@]}"
case_ "patched: @babel/traverse is at or above 7.23.2"        0 "$P" floor @babel/traverse 7.23.2
case_ "patched: shell-quote single version 1.11.0"            0 "$P" exact shell-quote 1.11.0
case_ "control: unpatched form-data is refused"               1 "$C" exact "${FD[@]}"
case_ "control: unpatched xmldom is refused"                  1 "$C" line  "${XD[@]}"
case_ "control: @babel/traverse 7.17.3/7.22.11 are refused"   1 "$C" floor @babel/traverse 7.23.2
case_ "control: shell-quote 1.7.3/1.8.2 are refused"          1 "$C" exact shell-quote 1.11.0
case_ "ranged: form-data consumers on their lines pass"       0 "$R" line  "${FD[@]}"
case_ "ranged: xmldom consumers on their lines pass"          0 "$R" line  "${XD[@]}"

m=$(mutant fd4 "$R" form-data '^"form-data@npm:\^4\.0\.0"' 2.5.7)
case_ "form-data@^4 forced to 2.5.7 passes the version set"   0 "$m" exact "${FD[@]}"
case_ "form-data@^4 forced to 2.5.7 is refused by line"       1 "$m" line  "${FD[@]}"
m=$(mutant xd8 "$R" @xmldom/xmldom '^"@xmldom/xmldom@npm:\^0\.8\.1"' 0.7.13)
case_ "xmldom@^0.8.1 forced to 0.7.13 is refused by line"     1 "$m" line  "${XD[@]}"
m=$(mutant xd9 "$R" @xmldom/xmldom '^"@xmldom/xmldom@npm:0\.9\.8"' 0.8.15)
case_ "xmldom@0.9.8 forced to 0.8.15 is refused by line"      1 "$m" line  "${XD[@]}"
m=$(mutant bt10 "$P" @babel/traverse '^"@babel/traverse@npm:\^7\.24\.0"' 7.22.10)
case_ "@babel/traverse 7.22.10 is refused by the floor"       1 "$m" floor @babel/traverse 7.23.2
m=$(mutant bt232 "$P" @babel/traverse '^"@babel/traverse@npm:\^7\.24\.0"' 7.23.2)
case_ "@babel/traverse exactly 7.23.2 passes the floor"       0 "$m" floor @babel/traverse 7.23.2
m=$(mutant btpre "$P" @babel/traverse '^"@babel/traverse@npm:\^7\.24\.0"' 7.23.2-alpha.1)
case_ "a prerelease version is refused by the floor"          1 "$m" floor @babel/traverse 7.23.2
m=$(mutant bt8 "$P" @babel/traverse '^"@babel/traverse@npm:\^7\.24\.0"' 8.0.0)
case_ "a higher major passes the floor"                       0 "$m" floor @babel/traverse 7.23.2
m=$(mutant sq "$C" shell-quote '^"shell-quote@npm:\^1\.6\.1"' 1.11.0)
case_ "one stanza outside the allowed set is refused"         1 "$m" exact shell-quote 1.11.0

# xreview r2 on #12, finding 1: a range holding a space must not push the rest of the descriptors out of the check
sed 's/^"form-data@npm:\^4\.0\.0":$/"form-data@npm:^4.0.0 || ^4.0.1, form-data@npm:^2.5.0":/' "$R" > "$t/sp-fd"
case_ "r2 f1: a range with a space hides no consumer (form-data)" 1 "$t/sp-fd" line "${FD[@]}"
sed 's/^"@xmldom\/xmldom@npm:\^0\.8\.1":$/"@xmldom\/xmldom@npm:^0.8.1 || ^0.8.2, @xmldom\/xmldom@npm:^0.7.5":/' "$R" > "$t/sp-xd"
case_ "r2 f1: a range with a space hides no consumer (xmldom)"    1 "$t/sp-xd" line "${XD[@]}"
printf '"form-data@npm:^4.0.0\tx":\n  version: 4.0.7\n  resolution: "form-data@npm:4.0.7"\n' > "$t/tab"
case_ "r2 f1: a header holding a TAB is refused"              1 "$t/tab" exact "${FD[@]}"
# xreview r2 on #12, finding 2: the resolution: locator is what yarn fetches; it must agree with version:
awk '{ if (!d && $0 ~ /^  resolution: "@babel\/traverse@npm:7\.24\.0"$/) { print "  resolution: \"@babel/traverse@npm:7.17.3\""; d = 1; next } print }' "$P" > "$t/res-bt"
case_ "r2 f2: version 7.24.0 over resolution 7.17.3 is refused (floor)" 1 "$t/res-bt" floor @babel/traverse 7.23.2
awk '{ if (!d && $0 ~ /^  resolution: "form-data@npm:4\.0\.7"$/) { print "  resolution: \"form-data@npm:2.5.7\""; d = 1; next } print }' "$P" > "$t/res-fd"
case_ "r2 f2: version 4.0.7 over resolution 2.5.7 is refused (exact)"  1 "$t/res-fd" exact "${FD[@]}"
awk '{ print } /^  resolution: "form-data@npm:4\.0\.7"$/ { print }' "$P" > "$t/res-two"
case_ "r2 f2: a stanza with two resolution lines is refused"  1 "$t/res-two" exact "${FD[@]}"
grep -v '^  resolution: "form-data@npm:4\.0\.7"$' "$P" > "$t/res-none"
case_ "r2 f2: a stanza with no resolution line is refused"    1 "$t/res-none" exact "${FD[@]}"
sed 's|^  resolution: "form-data@npm:4\.0\.7"$|  resolution: "form-data@patch:form-data@npm%3A4.0.7#./x.patch::locator=calcom-monorepo%40workspace%3A."|' "$P" > "$t/res-patch"
case_ "r2 f2: a patch: resolution is refused"                 1 "$t/res-patch" exact "${FD[@]}"
sed 's|^  resolution: "form-data@npm:4\.0\.7"$|  resolution: "form-data@https://example.invalid/form-data-4.0.7.tgz"|' "$P" > "$t/res-url"
case_ "r2 f2: a URL resolution is refused"                    1 "$t/res-url" exact "${FD[@]}"
sed 's|^  resolution: "form-data@npm:4\.0\.7"$|  resolution: "fd@npm:4.0.7"|' "$P" > "$t/res-name"
case_ "r2 f2: a resolution naming another package is refused" 1 "$t/res-name" exact "${FD[@]}"

# shapes the reader must not guess at
sed 's/^"form-data@npm:\^4\.0\.0":$/"form-data@npm:4.x":/' "$R" > "$t/range"
case_ "an unreadable descriptor range is refused by line"     1 "$t/range" line "${FD[@]}"
sed 's/^"form-data@npm:\^4\.0\.0":$/"fd@npm:form-data@^2.5.0, form-data@npm:^4.0.0":/' "$R" > "$t/alias"
case_ "an alias descriptor is read and its line checked"      1 "$t/alias" line "${FD[@]}"
sed 's/^"form-data@npm:\^4\.0\.0":$/"fd@npm:form-data@^4.0.0, form-data@npm:^4.0.0":/' "$R" > "$t/alias-ok"
case_ "an alias descriptor on the right line passes"          0 "$t/alias-ok" line "${FD[@]}"
awk '{ print } /^"form-data@npm:4\.0\.7":$/ { print "  version: 4.0.7" }' "$P" > "$t/twover"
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
