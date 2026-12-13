#!/usr/bin/env python3
"""Test suite for primary-branch-nudge.sh (BL-1004).

Layer: the hook as a process, fed SessionStart stdin, on real git repos. The decision
(which checkout is off its default branch, and since when) is primary-branch-check.sh's and
is tested there; this suite protects the wiring: the session's cwd picks the project, a
finding reaches both the session (additionalContext) and the owner (systemMessage), and
anything else is silent with exit 0.

  python3 hooks/test-primary-branch-nudge.py
"""
import json, os, shutil, subprocess, sys, tempfile

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOOK = os.path.join(REPO, "hooks", "primary-branch-nudge.sh")

fails, total = [], [0]


def check(name, ok, detail=""):
    total[0] += 1
    print(("  PASS  " if ok else "  FAIL  ") + name + (("   <- " + str(detail)[:400]) if not ok else ""))
    if not ok:
        fails.append(name)


ROOT = os.path.realpath(tempfile.mkdtemp(prefix="pbnudge-"))
ENV = dict(os.environ, HOME=os.path.join(ROOT, "home"), GIT_CONFIG_GLOBAL="/dev/null",
           GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")
os.makedirs(ENV["HOME"])


def git(*a, date=None):
    env = dict(ENV, **({"GIT_COMMITTER_DATE": date} if date else {}))
    subprocess.run(["git", *a], env=env, check=True, capture_output=True)


def project(name, branch=None):
    p = os.path.join(ROOT, name)
    os.makedirs(os.path.join(p, ".context"))
    git("init", "-q", "-b", "main", os.path.join(p, "web"))
    git("-C", os.path.join(p, "web"), "commit", "-q", "--allow-empty", "-m", "init")
    if branch:
        git("-C", os.path.join(p, "web"), "checkout", "-q", "-b", branch, date="2026-11-07T10:00:00Z")
    return p


def hook(stdin, cwd=None):
    r = subprocess.run(["bash", HOOK], input=stdin, text=True, capture_output=True, env=ENV,
                       cwd=cwd or ROOT, timeout=30)
    return r.returncode, r.stdout, r.stderr


try:
    off = project("off", "sketch/hero")
    rc, out, err = hook(json.dumps({"cwd": os.path.join(off, "web"), "hook_event_name": "SessionStart"}))
    try:
        j = json.loads(out)
    except ValueError:
        j = {}
    ctx = j.get("hookSpecificOutput", {}).get("additionalContext", "")
    check("off-branch: exit 0", rc == 0, err)
    check("off-branch: the session gets the finding", j.get("hookSpecificOutput", {}).get("hookEventName") == "SessionStart"
          and "branch 'sketch/hero' since 2026-11-07" in ctx and os.path.join(off, "web") in ctx, out)
    check("off-branch: the owner sees it too", "branch 'sketch/hero' since 2026-11-07" in j.get("systemMessage", ""), out)

    on = project("on")
    rc, out, err = hook(json.dumps({"cwd": on}))
    check("on default: silent, exit 0", rc == 0 and out == "", out + err)

    for bad in ("", "not json", json.dumps({"cwd": os.path.join(ROOT, "gone")}), json.dumps({})):
        rc, out, err = hook(bad, cwd=on)
        check("stdin %r: silent, exit 0" % bad[:20], rc == 0 and out == "", out + err)
finally:
    shutil.rmtree(ROOT, ignore_errors=True)

print("%d passed, %d failed" % (total[0] - len(fails), len(fails)))
sys.exit(1 if fails else 0)
