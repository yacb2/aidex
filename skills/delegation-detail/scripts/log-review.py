#!/usr/bin/env python3
"""Append one validated review row to the review ledger.

  log-review.py --ledger PATH --author ID --verdict defect|clean --note TEXT
                [--type missed-edge-case|wrong-reading|vacuous-test|other]
                --sha SHA|- [--date YYYY-MM-DD]

Six tab-separated fields: date, author, verdict, note, type, sha. Nothing is appended
unless every field is legal; a refusal exits 2 with one line naming the field.
The ledger must already exist: an install without one keeps no ledger.
"""
import argparse
import datetime
import fcntl
import os
import re
import sys

TYPES = ("missed-edge-case", "wrong-reading", "vacuous-test", "other")
AUTHOR_RE = re.compile(r"a[0-9a-f]{16}|(wf_[0-9a-f]{8}-[0-9a-f]{3})/(.+)|main", re.S)
LOCK = ".review-yield.lock"   # the file record_escape.py locks, next to the ledger
SHA_RE = re.compile(r"[0-9a-f]{7,12}|-")


def validate(author, verdict, note, ftype, sha, date):
    """-> error line, or None when the row is legal."""
    m = AUTHOR_RE.fullmatch(author)
    # a label is free text: only what would break a TSV line is refused
    if not m or (m.group(2) is not None and (not m.group(2).strip() or "\t" in author
                                             or len((author + "x").splitlines()) != 1)):
        return (f"author {author!r}: use an agentId (a + 16 hex), <runId>/<label> with runId wf_xxxxxxxx-xxx "
                "and a one-line label without tabs, or main for a diff the main session wrote")
    if verdict not in ("defect", "clean"):
        return f"verdict {verdict!r}: use defect or clean"
    if verdict == "defect" and ftype not in TYPES:
        return f"type {ftype!r}: a defect needs one of {', '.join(TYPES)}"
    if verdict == "clean" and ftype:
        return f"type {ftype!r}: a clean row takes no type"
    if not SHA_RE.fullmatch(sha):
        return f"sha {sha!r}: use 7 to 12 lowercase hex characters, or - if the diff never landed"
    if not note.strip():
        return "note '': one non-empty phrase"
    try:
        if datetime.date.fromisoformat(date).isoformat() != date:
            raise ValueError
    except ValueError:
        return f"date {date!r}: use YYYY-MM-DD"
    return None


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--ledger", required=True)
    p.add_argument("--author", required=True)
    p.add_argument("--verdict", required=True)
    p.add_argument("--note", required=True)
    p.add_argument("--type", default="")
    p.add_argument("--sha", required=True)
    p.add_argument("--date", default=datetime.date.today().isoformat())
    a = p.parse_args()
    note = " ".join(a.note.split())
    err = validate(a.author, a.verdict, note, a.type, a.sha, a.date)
    if err:
        print(err, file=sys.stderr)
        return 2
    if not os.path.isfile(a.ledger):
        print(f"ledger {a.ledger!r}: file does not exist; an install without a ledger keeps none", file=sys.stderr)
        return 2
    line = "\t".join([a.date, a.author, a.verdict, note, a.type, a.sha])
    lock_path = os.path.join(os.path.dirname(os.path.realpath(a.ledger)), LOCK)
    with open(lock_path, "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        with open(a.ledger, "rb") as f:
            f.seek(0, os.SEEK_END)
            lead = b""
            if f.tell():
                f.seek(-1, os.SEEK_END)
                lead = b"" if f.read(1) == b"\n" else b"\n"
        with open(a.ledger, "ab") as f:
            f.write(lead + line.encode("utf-8") + b"\n")
    print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
