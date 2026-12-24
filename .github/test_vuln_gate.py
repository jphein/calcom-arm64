#!/usr/bin/env python3
"""Fixture tests for vuln_gate.py (no network, no image). Run: python3 .github/test_vuln_gate.py [path to vuln_gate.py]
(the argument is for perturbation runs).
"""
import datetime, json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "vuln_gate.py")
TODAY = datetime.datetime.now(datetime.timezone.utc).date()


def day(n):
    return (TODAY + datetime.timedelta(days=n)).isoformat()


def vuln(vid="CVE-2000-1", pkg="tar", sev="CRITICAL", ver="6.2.1", fixed="7.0.0"):
    return {"VulnerabilityID": vid, "PkgName": pkg, "Severity": sev, "InstalledVersion": ver, "FixedVersion": fixed}


def scan(*vulns, os_vulns=(), image="sha256:abc", lang=True, os_result=True):
    res = []
    if lang:
        res.append({"Target": "node", "Class": "lang-pkgs", "Packages": [{"Name": "tar"}], "Vulnerabilities": list(vulns)})
    if os_result:
        r = {"Target": "debian", "Class": "os-pkgs", "Packages": [{"Name": "zlib1g"}]}
        if os_vulns:
            r["Vulnerabilities"] = list(os_vulns)
        res.append(r)
    return {"Metadata": {"ImageID": image}, "Results": res}


def line(vid="CVE-2000-1", pkg="tar", exp=10, reason="install-time only"):
    return f"{vid} {pkg} exp:{day(exp)} # {reason}\n"


fail = 0
tmp = tempfile.mkdtemp()


def run(name, want, s, base="", says=(), silent=(), raw=None, nofile=False, args=()):
    """says/silent: substrings the output must / must not hold. A refusal must be the script's own, never a traceback."""
    global fail
    sp, bp = os.path.join(tmp, "s.json"), os.path.join(tmp, "nofile.txt" if nofile else "b.txt")
    with open(sp, "w", encoding="utf-8") as f:
        f.write(raw if raw is not None else json.dumps(s))
    if not nofile:
        with open(bp, "w", encoding="utf-8") as f:
            f.write(base)
    r = subprocess.run([sys.executable, SUT, sp, bp, "--image-id", "sha256:abc", *args], capture_output=True, text=True)
    out = r.stdout + r.stderr
    why = []
    if "Traceback" in out:
        why.append("it crashed")
    why += [f"output lacks {x!r}" for x in says if x not in out]
    why += [f"output holds {x!r}" for x in silent if x in out]
    if r.returncode == want and not why:
        print(f"ok   {name} (rc {r.returncode})")
    else:
        print(f"FAIL {name}: rc {r.returncode}, expected {want} {why}: {out.strip()}")
        fail = 1


run("clean scan, empty baseline passes", 0, scan())
run("a new CRITICAL fails", 1, scan(vuln()), says=("NEW: CVE-2000-1 tar CRITICAL 6.2.1",))
run("a new HIGH fails", 1, scan(vuln(sev="HIGH")), says=("NEW: CVE-2000-1 tar HIGH",))
run("a new HIGH in the OS packages fails", 1, scan(os_vulns=[vuln(pkg="zlib1g", sev="HIGH")]), says=("NEW: CVE-2000-1 zlib1g",))
run("a finding with no fix fails too", 1, scan(vuln(fixed="")), says=("no fix",))
run("MEDIUM, LOW and UNKNOWN do not fail", 0, scan(vuln(sev="MEDIUM"), vuln("CVE-2000-2", sev="LOW"), vuln("CVE-2000-3", sev="UNKNOWN")))
run("an accepted finding passes and is listed", 0, scan(vuln()), line(), says=("accepted: CVE-2000-1 tar", "install-time only"), silent=("STALE",))
run("acceptance is per package", 1, scan(vuln(pkg="node-tar")), line(), says=("NEW: CVE-2000-1 node-tar",))
run("acceptance is per id", 1, scan(vuln(), vuln("CVE-2000-2")), line(), says=("NEW: CVE-2000-2 tar",), silent=("NEW: CVE-2000-1",))
run("a GHSA id is accepted by its own id", 0, scan(vuln("GHSA-aaaa-bbbb-cccc")), line("GHSA-aaaa-bbbb-cccc"))
run("an entry past expiry fails", 1, scan(vuln()), line(exp=-1), says=("EXPIRED: CVE-2000-1 tar",))
run("an entry holds through its expiry day", 0, scan(vuln()), line(exp=0))
run("an expiry 30 days out is allowed", 0, scan(vuln()), line(exp=30))
run("an expiry 31 days out is refused", 2, scan(vuln()), line(exp=31), says=("more than 30 days",))
run("an entry no longer found is reported stale, and passes", 0, scan(), line(), says=("STALE: CVE-2000-1 tar",))
run("an expired entry no longer found is stale, and passes", 0, scan(), line(exp=-1), says=("STALE: CVE-2000-1 tar",))
run("an entry whose finding dropped to MEDIUM is stale", 0, scan(vuln(sev="MEDIUM")), line(), says=("STALE: CVE-2000-1 tar",))
run("comments and blank lines are not entries", 0, scan(), "# CVE-2000-1 tar exp:2000-01-01\n\n   \n", silent=("STALE",))
run("an entry with no reason is refused", 2, scan(), f"CVE-2000-1 tar exp:{day(5)}\n")
run("an entry with an empty reason is refused", 2, scan(), f"CVE-2000-1 tar exp:{day(5)} #   \n")
run("an entry with no expiry is refused", 2, scan(), "CVE-2000-1 tar # why\n")
run("an impossible date is refused", 2, scan(), "CVE-2000-1 tar exp:2026-02-30 # why\n")
run("a wildcard is refused", 2, scan(), f"* tar exp:{day(5)} # why\n")
run("a duplicate entry is refused", 2, scan(vuln()), line() + line(exp=20), says=("duplicate",))
run("a missing baseline file is refused", 2, scan(), nofile=True)
run("unreadable scan JSON is refused", 2, None, raw="{ not json")
run("a scan of another image is refused", 2, scan(image="sha256:zzz"))
run("a scan with no Results is refused", 2, {"Metadata": {"ImageID": "sha256:abc"}, "Results": []})
run("a scan with no os-pkgs is refused", 2, scan(os_result=False))
run("a scan with no lang-pkgs is refused", 2, scan(lang=False))
run("a finding with no severity is refused", 2, scan({"VulnerabilityID": "CVE-2000-1", "PkgName": "tar"}))
run("a finding with no package is refused", 2, scan({"VulnerabilityID": "CVE-2000-1", "Severity": "HIGH"}))

# --fail-on: the workflow passes CRITICAL, so HIGH is reported and does not fail (lead 2026-12-24, HIGH burn-down is Flow
# d6fa297b); without the flag both fail.
CRIT = ("--fail-on", "CRITICAL")
run("fail-on CRITICAL: a new CRITICAL fails", 1, scan(vuln()), says=("NEW: CVE-2000-1 tar CRITICAL",), args=CRIT)
run("fail-on CRITICAL: a new HIGH is reported and passes", 0, scan(vuln(sev="HIGH")),
    says=("HIGH (reported): CVE-2000-1 tar 6.2.1", "1 HIGH reported"), silent=("NEW:",), args=CRIT)
run("fail-on CRITICAL: one line per HIGH pair, both versions on it", 0,
    scan(vuln(sev="HIGH", ver="6.1.13"), vuln(sev="HIGH"), vuln("CVE-2000-2", sev="HIGH")),
    says=("HIGH (reported): CVE-2000-1 tar 6.1.13,6.2.1", "2 HIGH reported"), args=CRIT)
run("fail-on CRITICAL: an expired HIGH entry is reported and passes", 0, scan(vuln(sev="HIGH")), line(exp=-1),
    says=("HIGH (reported): CVE-2000-1 tar",), silent=("EXPIRED:", "STALE"), args=CRIT)
run("fail-on CRITICAL: an accepted HIGH entry is not stale and not in the reported count", 0, scan(vuln(sev="HIGH")), line(),
    says=("accepted: CVE-2000-1 tar", "0 HIGH reported"), silent=("STALE",), args=CRIT)
run("fail-on CRITICAL: an expired CRITICAL still fails", 1, scan(vuln()), line(exp=-1), says=("EXPIRED:",), args=CRIT)
run("fail-on CRITICAL: a pair that is CRITICAL in any copy fails", 1, scan(vuln(sev="HIGH"), os_vulns=[vuln()]), args=CRIT)
run("fail-on HIGH: a new HIGH fails", 1, scan(vuln(sev="HIGH")), says=("NEW: CVE-2000-1 tar HIGH",), args=("--fail-on", "HIGH"))
run("an unknown --fail-on value is refused", 2, scan(), args=("--fail-on", "MEDIUM"))

print("vuln_gate: all cases pass" if fail == 0 else "vuln_gate: FAILED")
sys.exit(fail)
