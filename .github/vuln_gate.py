#!/usr/bin/env python3
"""Baseline gate: fail when a trivy image scan holds a CRITICAL (or HIGH) finding that vuln-baseline.txt does not accept.

vuln-baseline.txt lines: `<id> <pkg> exp:YYYY-MM-DD # reason`. The id is trivy's VulnerabilityID, the reason is
required, and exp may be at most MAX_DAYS after the run's UTC date. An entry holds through its exp day. An entry
whose finding the scan no longer holds is reported STALE and does not fail. Exit 0 clean, 1 a finding not accepted,
2 bad input (an unreadable scan or baseline must fail the build, never pass it).

--fail-on names the lowest severity that fails: HIGH (the default, both fail) or CRITICAL, where a new or expired HIGH
is printed, one line per (id, package), counted, and does not fail. The workflow passes CRITICAL (2026-12-24, until
the HIGH burn-down of Flow d6fa297b); change that word to HIGH to gate HIGH.

This is in addition to kev_gate.py, not instead of it: a baseline entry never allows a Known-Exploited CVE.

Limits: an entry is per (id, package), so it covers every copy and version of that package in the image. MEDIUM, LOW
and UNKNOWN severities are not gated. As in kev_gate.py, the JSON cannot show that trivy ran its vulnerability
scanner; the workflow step that makes the scan runs `--scanners vuln` itself.
"""
import argparse, datetime, json, re, sys

MAX_DAYS = 30
GATED = ("CRITICAL", "HIGH")
ENTRY = re.compile(r"((?:CVE|GHSA|TEMP|DSA|DLA)-[0-9A-Za-z-]+)\s+(\S+)\s+exp:(\d{4}-\d{2}-\d{2})\s+#\s*(\S.*)")


class BadInput(Exception):
    pass


def load_baseline(path, today):
    """{(id, pkg): (expiry date, reason)}. A missing file is an error: an empty baseline is a file with no entries."""
    base = {}
    try:
        with open(path, encoding="utf-8") as f:
            lines = f.read().splitlines()
    except (OSError, ValueError) as e:
        raise BadInput(f"baseline unreadable ({e!r})")
    for n, raw in enumerate(lines, 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        m = ENTRY.fullmatch(line)
        if not m:
            raise BadInput(f"{path}:{n}: want '<id> <pkg> exp:YYYY-MM-DD # reason', got {line!r}")
        try:
            exp = datetime.date.fromisoformat(m[3])
        except ValueError:
            raise BadInput(f"{path}:{n}: {m[3]} is not a date")
        if (exp - today).days > MAX_DAYS:
            raise BadInput(f"{path}:{n}: {m[1]} {m[2]} exp:{m[3]} is more than {MAX_DAYS} days after {today}")
        if (m[1], m[2]) in base:
            raise BadInput(f"{path}:{n}: duplicate entry for {m[1]} {m[2]}")
        base[(m[1], m[2])] = (exp, m[4])
    return base


def load_findings(path, image_id):
    """{(id, pkg): set of (severity, installed, fixed, target)} for the gated severities."""
    try:
        with open(path, encoding="utf-8") as f:
            scan = json.load(f)
        if scan["Metadata"]["ImageID"] != image_id:
            raise BadInput(f"scan ImageID {scan['Metadata']['ImageID']} is not the built image {image_id}")
        results = scan["Results"]
        for cls in ("os-pkgs", "lang-pkgs"):
            if not any(r.get("Class") == cls and r.get("Packages") for r in results):
                raise BadInput(f"the scan lists no {cls} packages (run trivy with --list-all-pkgs)")
        found = {}
        for r in results:
            for v in r.get("Vulnerabilities") or []:
                vid, pkg, sev = v["VulnerabilityID"], v["PkgName"], v["Severity"]
                if sev in GATED:
                    row = (sev, v.get("InstalledVersion", "?"), v.get("FixedVersion") or "no fix", r.get("Target", "?"))
                    found.setdefault((vid, pkg), set()).add(row)
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as e:
        raise BadInput(f"scan unreadable ({e!r})")
    return found


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("scan"); ap.add_argument("baseline")
    ap.add_argument("--image-id", required=True)
    ap.add_argument("--fail-on", choices=GATED, default="HIGH")
    a = ap.parse_args(argv)
    today = datetime.datetime.now(datetime.timezone.utc).date()
    try:
        base = load_baseline(a.baseline, today)
        found = load_findings(a.scan, a.image_id)
    except BadInput as e:
        print(f"vuln gate: {e}; failing closed", file=sys.stderr)
        return 2
    failing = GATED[:GATED.index(a.fail_on) + 1]
    counts = {"NEW": 0, "EXPIRED": 0, "accepted": 0}
    reported = 0
    for key in sorted(found):
        if key not in base:
            state, note = "NEW", ""
        else:
            exp, reason = base[key]
            state, note = ("EXPIRED" if exp < today else "accepted"), f" (exp {exp}: {reason})"
        if state != "accepted" and not any(row[0] in failing for row in found[key]):
            reported += 1
            vers, fixes = (",".join(sorted({row[i] for row in found[key]})) for i in (1, 2))
            print(f"HIGH (reported): {key[0]} {key[1]} {vers} fixed: {fixes}{note}")
            continue
        counts[state] += 1
        for sev, ver, fixed, target in sorted(found[key]):
            print(f"{state}: {key[0]} {key[1]} {sev} {ver} fixed: {fixed} in {target}{note}")
    stale = sorted(set(base) - set(found))
    for vid, pkg in stale:
        print(f"STALE: {vid} {pkg} is in the baseline and not among the scan's {'/'.join(GATED)} findings; remove the line")
    print(f"vuln gate: {counts['NEW']} new, {counts['EXPIRED']} expired, {counts['accepted']} accepted, {len(stale)} stale; {reported} HIGH reported, not failing (--fail-on {a.fail_on})")
    return 1 if counts["NEW"] or counts["EXPIRED"] else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
