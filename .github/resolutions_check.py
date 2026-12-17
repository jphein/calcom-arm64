#!/usr/bin/env python3
"""Hold each yarn `resolutions` pin of a package on its consumer's line.

Usage: resolutions_check.py <package.json> <pkg>...

xreview r2 on calcom-arm64#12 (finding 2, Sen 07:5x): once patch 0006's resolutions are applied, yarn writes each
forced stanza under an exact header ("form-data@npm:4.0.7"), so the lock no longer names the consumer's range and
lock_check.sh `line` cannot see which consumer was moved where. The mapping lives in package.json `resolutions`
("form-data@^4.0.0": "4.0.7"); this checks it there. lock_check.sh `line` still checks every consumer that no
resolution names (its header keeps the range).

For each resolutions key whose TARGET package (the last element of a `parent/child` path) is one of <pkg>:
  - the key must read "<path/>pkg@<range>" with range [~^]?x.y.z, and the value a plain x.y.z;
  - the value must be on the range's line: the same major for 1.x and up, the same major.minor for 0.x (the rule
    lock_check.sh uses). A tilde is held to the major line too: "form-data@~2.3.2": "2.5.7" passes on purpose, since
    2.3.x has no release with the fix (CVE-2025-7783) and 2.5.7 is the same major.
  - a bare key ("form-data": "4.0.7", every consumer) cannot hold a line and is refused.
  - any key or value that reaches a checked package through an npm: alias ("fd": "npm:form-data@4.0.7", or a key
    "fd@npm:form-data@^2.5.0") is refused: its target is not the package, so the rules above would skip it, and the
    lock would then show only the replacement's range (xreview r3 on #12, finding 1).
Every <pkg> must be named by at least one key. Exit 0 when the check holds; 1 when it does not or the file cannot be
read; 2 on a usage error.
"""
import json
import re
import sys

VER = re.compile(r"(\d+)\.(\d+)\.(\d+)")
RANGE = re.compile(r"[~^]?(\d+\.\d+\.\d+)")
# one package path element: an optional @scope/, a name, an optional @range (no '/' in the range)
ELEM = r"(?:@[A-Za-z0-9._-]+/)?[A-Za-z0-9._-]+(?:@[^/]+)?"
KEY = re.compile(r"(?:(?:%s)/)*(?P<target>(?:@[A-Za-z0-9._-]+/)?[A-Za-z0-9._-]+)(?:@(?P<range>[^/]+))?" % ELEM)


def line_of(v):
    m = VER.fullmatch(v)
    if not m:
        return None
    return m.group(1) if m.group(1) != "0" else "0." + m.group(2)


def main(argv):
    if len(argv) < 3:
        print("usage: resolutions_check.py <package.json> <pkg>...", file=sys.stderr)
        return 2
    path, pkgs = argv[1], argv[2:]
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        print(f"resolutions_check: cannot read {path}: {e}", file=sys.stderr)
        return 1
    res = data.get("resolutions") if isinstance(data, dict) else None
    if not isinstance(res, dict):
        print(f"resolutions_check: {path} has no resolutions object", file=sys.stderr)
        return 1
    bad = 0
    seen = {p: 0 for p in pkgs}
    for key, val in res.items():
        m = KEY.fullmatch(key)
        if not m:
            if any(p in key for p in pkgs):
                print(f"resolutions_check: key {key!r} names a checked package but cannot be read", file=sys.stderr)
                bad = 1
            continue
        target, rng = m.group("target"), m.group("range")
        aliased = [p for p in pkgs if f"npm:{p}@" in key or (isinstance(val, str) and f"npm:{p}@" in val)]
        if aliased:
            print(f"resolutions_check: {key!r} -> {val!r} reaches {aliased[0]} through an npm: alias; no line can be held",
                  file=sys.stderr)
            bad = 1
            continue
        if target not in seen:
            continue
        seen[target] += 1
        if rng is None:
            print(f"resolutions_check: {key!r} pins every consumer of {target}; it cannot hold a line", file=sys.stderr)
            bad = 1
            continue
        rm = RANGE.fullmatch(rng)
        if not rm:
            print(f"resolutions_check: range {rng!r} in {key!r} is not [~^]x.y.z", file=sys.stderr)
            bad = 1
            continue
        if not isinstance(val, str) or not VER.fullmatch(val):
            print(f"resolutions_check: {key!r} resolves to {val!r}, not a plain x.y.z", file=sys.stderr)
            bad = 1
            continue
        want, have = line_of(rm.group(1)), line_of(val)
        if want != have:
            print(f"resolutions_check: {key!r} -> {val} leaves the {want} line (it is on {have})", file=sys.stderr)
            bad = 1
    for p, n in seen.items():
        if n == 0:
            print(f"resolutions_check: no resolution names {p}", file=sys.stderr)
            bad = 1
    if bad:
        return 1
    print("resolutions on their lines: " + ", ".join(f"{p} {n}" for p, n in seen.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
