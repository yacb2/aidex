#!/usr/bin/env python3
"""walk-table.py: keeps the table of a smoke honest.

usage: walk-table.py stamp --repo <repo> [--repo <repo>]
       walk-table.py check <smoke.tsv> --repo <repo> [--repo <repo>]

stamp prints the code under test, one short commit per repo joined by '+', with '*' when
the repo has uncommitted changes to tracked files. Pass the repos always in the same order.
check prints the counts, what was not tested and the passes that ran on older code.
Exit 0: every row has a result and the evidence it needs, and no pass is old. Exit 1: not
closed yet, with the rows to look at. Exit 2: the table cannot be read.
"""
import csv
import subprocess
import sys

COLUMNS = ["id", "area", "element", "role", "check", "expect", "result", "evidence", "code"]
RESULTS = ["pass", "fail", "blocked", "not-tested"]


def git(repo, *args):
    r = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True)
    if r.returncode:
        print(f"walk-table: git {args[0]} failed in {repo}: {r.stderr.strip()}", file=sys.stderr)
        sys.exit(2)
    return r.stdout.strip()


def stamp(repos):
    return "+".join(git(r, "rev-parse", "--short=8", "HEAD")
                    + ("*" if git(r, "status", "--porcelain", "-uno") else "") for r in repos)


def read(path):
    try:
        with open(path, encoding="utf-8", newline="") as f:
            table = csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE)
            rows, head = list(table), table.fieldnames
    except (OSError, UnicodeDecodeError) as e:
        print(f"walk-table: {e}", file=sys.stderr)
        sys.exit(2)
    if not rows or head != COLUMNS:
        print(f"walk-table: {path} needs at least one row and this header: {' '.join(COLUMNS)}", file=sys.stderr)
        sys.exit(2)
    return [{k: (r[k] or "").strip() for k in COLUMNS} for r in rows]


def check(path, repos):
    rows, now, bad, old, seen = read(path), stamp(repos), [], [], set()
    for r in rows:
        if not r["id"] or r["id"] in seen:
            bad.append(f"{r['id'] or '(no id)'}: the id is empty or repeated")
        seen.add(r["id"])
        if not r["result"]:
            bad.append(f"{r['id']}: pending")
        elif r["result"] not in RESULTS:
            bad.append(f"{r['id']}: unknown result '{r['result']}'")
        elif not r["evidence"]:
            bad.append(f"{r['id']}: {r['result']} without " + ("evidence" if r["result"] in RESULTS[:2] else "a reason"))
        if r["result"] == "pass":
            if not r["code"]:
                bad.append(f"{r['id']}: pass without the code it ran on")
            elif r["code"] != now or "*" in now:  # uncommitted code has no name to come back to
                old.append(r)
    counts = ", ".join(f"{sum(r['result'] == k for r in rows)} {k}" for k in RESULTS)
    print(f"Smoke table: {len(rows)} rows, {counts}, {sum(not r['result'] for r in rows)} pending. Code now: {now}")
    for title, items in (
        ("Not closed", bad),
        ("Not tested", [f"{r['id']} {r['element']}, {r['check']}: {r['evidence']}" for r in rows if r["result"] in RESULTS[2:]]),
        ("Passes on other code (walk again what the change can reach)", [f"{r['id']} {r['element']}: ran on {r['code']}" for r in old]),
    ):
        if items:
            print(f"{title} ({len(items)}):")
            print("\n".join("  " + i for i in items))
    return 1 if bad or old else 0


def main(argv):
    repos, rest, it = [], [], iter(argv)
    for a in it:
        if a == "--repo":
            repos.append(next(it, ""))
        else:
            rest.append(a)
    if repos and all(repos):
        if rest == ["stamp"]:
            print(stamp(repos))
            return 0
        if len(rest) == 2 and rest[0] == "check":
            return check(rest[1], repos)
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
