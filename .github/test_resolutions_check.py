#!/usr/bin/env python3
"""Tests for resolutions_check.py. fixtures/resolutions-patched.json is the `resolutions` object of the REAL patched
cal.com package.json (bf89991 + patches/series, regenerated on gpu0 2026-12-17). xreview r2 on #12 (finding 2): the
regenerated lock writes forced stanzas under exact headers, so the consumer-to-version mapping is checked here.
Run: python3 .github/test_resolutions_check.py [path to resolutions_check.py]   (the argument is for perturbation runs)
"""
import json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
SUT = sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "resolutions_check.py")
with open(os.path.join(HERE, "fixtures", "resolutions-patched.json"), encoding="utf-8") as f:
    REAL = json.load(f)["resolutions"]
FD, XD = "form-data", "@xmldom/xmldom"
fail = 0
tmp = tempfile.mkdtemp()


def run(name, want, res, *pkgs, raw=None, says=None):
    """A refusal must be the script's own (never a traceback) and, with says=, name its reason."""
    global fail
    p = os.path.join(tmp, "package.json")
    with open(p, "w", encoding="utf-8") as f:
        f.write(raw if raw is not None else json.dumps({"name": "calcom-monorepo", "resolutions": res}))
    r = subprocess.run([sys.executable, SUT, p, *pkgs], capture_output=True, text=True)
    why = ""
    if "Traceback" in r.stderr:
        why = "it crashed"
    elif says is not None and says not in r.stderr:
        why = f"stderr does not say {says!r}"
    if r.returncode == want and not why:
        print(f"ok   {name} (rc {r.returncode})")
    else:
        print(f"FAIL {name}: rc {r.returncode}, expected {want} {why}: {r.stdout.strip()} {r.stderr.strip()}")
        fail = 1


def with_(key, val, drop=None):
    d = dict(REAL)
    if drop:
        del d[drop]
    d[key] = val
    return d


run("real patched resolutions: form-data and xmldom on their lines", 0, REAL, FD, XD)
run("real: form-data alone", 0, REAL, FD)
run("form-data@^4.0.0 forced to 2.5.7 is refused", 1, with_("form-data@^4.0.0", "2.5.7"), FD, says="leaves the 4 line")
run("form-data@^2.5.0 forced to 4.0.7 is refused", 1, with_("form-data@^2.5.0", "4.0.7"), FD)
run("xmldom@^0.8.1 forced to 0.7.13 is refused (0.x holds major.minor)", 1, with_("@xmldom/xmldom@^0.8.1", "0.7.13"), XD)
run("xmldom@^0.8.10 forced to 0.9.8 is refused", 1, with_("@xmldom/xmldom@^0.8.10", "0.9.8"), XD)
run("a tilde is held to the major line: ~2.3.2 -> 2.5.7 passes", 0, {"form-data@~2.3.2": "2.5.7"}, FD)
run("a tilde across majors is refused: ~2.3.2 -> 3.0.6", 1, {"form-data@~2.3.2": "3.0.6"}, FD)
run("a bare key pins every consumer and is refused", 1, with_("form-data", "4.0.7"), FD, says="cannot hold a line")
run("a parent path key is read by its target: a/form-data@^4.0.0 -> 2.5.7", 1, with_("jsdom/form-data@^4.0.0", "2.5.7"), FD)
run("a parent path key on its line passes", 0, {"jsdom/form-data@^4.0.0": "4.0.7"}, FD)
run("a scoped parent path key is read: @a/b/@xmldom/xmldom@^0.8.1 -> 0.7.13", 1, {"@a/b/@xmldom/xmldom@^0.8.1": "0.7.13"}, XD)
run("form-data as a PARENT is not a form-data pin", 0, {"form-data/combined-stream@^1.0.8": "1.0.8", "form-data@^4.0.0": "4.0.7"}, FD)
run("another package ending in form-data is not form-data", 1, {"@x/form-data@^4.0.0": "4.0.7"}, FD)
run("a range with spaces is refused", 1, with_("form-data@^4.0.0 || ^2.5.0", "4.0.7"), FD)
run("an npm: alias value is refused", 1, with_("form-data@^4.0.0", "npm:form-data@4.0.7"), FD, says="through an npm: alias")
run("a patch: value is refused", 1, with_("form-data@^4.0.0", "patch:form-data@4.0.7#./x.patch"), FD, says="not a plain x.y.z")
run("a range that is not [~^]x.y.z is refused", 1, with_("form-data@^4.0.0", "4.0.7", drop=None) | {"form-data@4.x": "4.0.7"}, FD)
run("a prerelease value is refused", 1, with_("form-data@^4.0.0", "4.0.7-rc.1"), FD, says="not a plain x.y.z")
# xreview r3 on #12 (finding 1): an override of an npm ALIAS names neither checked package as its key target, so it
# was skipped, and yarn would then write "fd@npm:form-data@4.0.7" for a 2.x consumer; lock_check line reads only the
# replacement's range. Any key or value that reaches a checked package through npm: is refused.
run("r3 f1: an alias key overridden to another form-data line is refused", 1, with_("fd", "npm:form-data@4.0.7"), FD, says="through an npm: alias")
run("r3 f1: an alias key overridden on the SAME line is refused too (no line to hold)", 1, with_("fd", "npm:form-data@2.5.7"), FD, says="through an npm: alias")
run("r3 f1: an alias descriptor key is refused", 1, with_("fd@npm:form-data@^2.5.0", "4.0.7"), FD, says="through an npm: alias")
run("r3 f1: an xmldom alias override across 0.x minors is refused", 1, with_("xd", "npm:@xmldom/xmldom@0.8.15"), XD, says="through an npm: alias")
run("r3 f1: a parent-path alias override is refused", 1, with_("jsdom/fd", "npm:form-data@4.0.7"), FD, says="through an npm: alias")
run("r3 f1: an unrelated alias is not refused", 0, with_("my-lodash", "npm:lodash@4.17.21"), FD, XD)
run("a package no key names is refused", 1, REAL, FD, "left-pad")
run("no resolutions object is refused", 1, None, FD, raw=json.dumps({"name": "x"}))
run("an unreadable package.json is refused", 1, None, FD, raw="{ not json")
run("no package argument is a usage error", 2, REAL)

print("resolutions_check: all cases pass" if fail == 0 else "resolutions_check: FAILED")
sys.exit(fail)
