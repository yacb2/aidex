#!/usr/bin/env python3
"""walk-table.py: keeps the table of a smoke honest.

usage: walk-table.py stamp --repo <repo> [--repo <repo>]
       walk-table.py start <smoke.tsv> --level <quick|quick-risky|module|full>
       walk-table.py check <smoke.tsv> --repo <repo> [--repo <repo>] [--level <level>]

stamp prints the code under test, one short commit per repo joined by '+', with '*' when
the repo has uncommitted changes to tracked files. Pass the repos always in the same order.
start is run before the first click: every check of the level in references/01-checks.md needs a
row whose `check` opens with its code, and no row but a not-tested one has a result yet.
quick-risky adds R1 to R9. Exit 0: ready to walk. Exit 1: what is missing.
check prints the counts, what was not tested and the passes that ran on older code; with --level, also the
checks that have no row. A pass whose evidence holds `[due] => [read]` with two different values is
refused, and C1, C2 and L8 pass only with at least one such pair.
Exit 0 of check: every row has a result and the evidence it needs, and no pass is old. Exit 1: not
closed yet, with the rows to look at. Exit 2: the table cannot be read.
"""
import csv
import os
import re
import subprocess
import sys

COLUMNS = ["id", "area", "element", "role", "check", "expect", "result", "evidence", "code"]
RESULTS = ["pass", "fail", "blocked", "not-tested"]


LEVELS = {"quick": ["Q"], "quick-risky": ["Q", "Q if risky, M"]}
LEVELS["module"] = LEVELS["quick-risky"] + ["M"]
LEVELS["full"] = LEVELS["module"] + ["F"]
PAIRED = ["C1", "C2", "L8"]
VALUE = r"\[([^\[\]]*)\]"
PAIR = re.compile(VALUE + r"\s*=>\s*(?=" + VALUE + ")")  # the second value stays, so a chain is compared link by link
CHAIN = re.compile(rf"{VALUE}(\s*=>\s*{VALUE})+")
CHECKS = os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "references", "01-checks.md")


def code_of(row):
    m = re.match(r"[A-Z]\d+\b", row["check"])
    return m[0] if m else None


def unequal(row):
    """Why the evidence of a pass does not show that what was due is what was read."""
    text, paired = row["evidence"], code_of(row) in PAIRED
    pairs = [(a.strip(), b.strip()) for a, b in PAIR.findall(text)]
    out = [f"pass, but due [{a}], read [{b}]" for a, b in pairs if a != b]
    if paired and not pairs:
        out.append(f"{code_of(row)} passes with [due] => [read] for each value")
    elif paired and re.search(r"[\[\]]|=>|->|→", CHAIN.sub("", text)):
        out.append("brackets and arrows are only for pairs here, [due] => [read], with no bracket inside a value")
    return out


def without_row(rows, level):
    """The checks of the level that open the `check` cell of no row."""
    with open(CHECKS, encoding="utf-8") as f:
        listed = re.findall(r"^\| ([A-Z]\d+) \| (Q|Q if risky, M|M|F) \|", f.read(), re.M)
    named = {code_of(r) for r in rows}
    return [k for k, when in listed if when in LEVELS[level] and k not in named]


def start(path, level):
    rows = read(path)
    holes = without_row(rows, level)
    filled = [r["id"] for r in rows if r["result"] not in ("", "not-tested")]
    if holes:
        print(f"checks without a row: {' '.join(holes)} (add them; one that applies to nothing here is a not-tested row)")
    if filled:
        print(f"already has results: {' '.join(filled)} (the table is written before the walk)")
    if not holes and not filled:
        print(f"ready: {len(rows)} rows cover the {level} level")
    return 1 if holes or filled else 0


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


def check(path, repos, level=None):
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
            if r["evidence"]:
                bad += [f"{r['id']}: {why}" for why in unequal(r)]
            if not r["code"]:
                bad.append(f"{r['id']}: pass without the code it ran on")
            elif r["code"] != now or "*" in now:  # uncommitted code has no name to come back to
                old.append(r)
    if level and (holes := without_row(rows, level)):
        bad.append(f"checks without a row: {' '.join(holes)}")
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
    repos, rest, level, it = [], [], None, iter(argv)
    for a in it:
        if a == "--repo":
            repos.append(next(it, ""))
        elif a == "--level":
            level = next(it, "")
        else:
            rest.append(a)
    if level is not None and level not in LEVELS:
        rest = []
    if level and not repos and len(rest) == 2 and rest[0] == "start":
        return start(rest[1], level)
    if repos and all(repos):
        if rest == ["stamp"]:
            print(stamp(repos))
            return 0
        if len(rest) == 2 and rest[0] == "check":
            return check(rest[1], repos, level)
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
