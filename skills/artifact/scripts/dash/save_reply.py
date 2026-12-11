#!/usr/bin/env python3
"""save_reply.py — save a consultation reply BEFORE the next round is built
(unreadable-question.md § "The reply is saved before the next round is
built (BL-475)"). Logic lives here; save-reply.sh is the entry, the same
split every other dash/*.py script has.

The reader's marks live in browser storage and in the paste, never on disk.
This writes the paste verbatim (less a leading UTF-8 BOM) to
`.aidex-artifact-prev/<stem>.reply.md`, AND
snapshots the page as it stood when the reader answered it to
`.aidex-artifact-prev/<stem>.answered.html` — the FIXED reference every marker
check in check_artifact.py (`check_marker_duties`) judges the next round
against. Not the moving `.aidex-artifact-prev/<stem>.html` contract baseline:
that one is overwritten by every passing wrap (by design, for id stability),
so a check keyed to it silently stopped enforcing on the first re-wrap inside
a round (BL-504) — a round shipped 7 `[show-me]` items and 0 figures because
the show-me check had already been defeated by the visual grader's own fixes
before the reader ever saw the round.

A SECOND save must not be able to do the same thing from the other side
(review finding 1, 2026-09-29): saving a follow-up reply that marks nothing
used to unconditionally REPLACE reply.md/answered.html, which silently
cleared any duty the FIRST reply still had outstanding — a page whose Q1
never got its figure started passing once the reader's next message (however
unrelated) was saved. `save_reply` now checks the page on disk against the
reply that is already there before writing anything: while a duty is still
unmet, the new paste is APPENDED under a timestamped separator and
answered.html is left untouched; only once every outstanding duty is met
does a new reply replace the file and re-snapshot the page. The same append
happens when the page is the one the previous save came from (two saves in
one round, no rebuild between): the second paste must not erase the first.
Each separator carries that page's fingerprint; with none, the previous
page is the answered snapshot (BL-644). That page check wins over the duty
check: a page unchanged since the last save is labelled `same-round` even
with a duty unmet, so a later full composer paste from it supersedes the
earlier one (BL-598).

Usage: save-reply.sh <page.html> [<reply-file>|-]
  <reply-file> omitted or "-": read the paste from stdin.
"""
import base64
import contextlib
import datetime
import hashlib
import html
import io
import json
import os
import re
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from _usage import read_stdin, usage_exit  # noqa: E402
import check_artifact as ca  # noqa: E402
import gallery_reply  # noqa: E402
from reply_defect import is_block_head  # noqa: E402
from gallery_items import VERDICTS  # noqa: E402
import wrap_report  # noqa: E402


def _prev_dir(page_path):
    return os.path.join(os.path.dirname(os.path.abspath(page_path)),
                        ".aidex-artifact-prev")


def _paths(page_path):
    prev_dir = _prev_dir(page_path)
    stem = os.path.splitext(os.path.basename(page_path))[0]
    return (prev_dir, os.path.join(prev_dir, stem + ".reply.md"),
           os.path.join(prev_dir, stem + ".answered.html"))


_PAGE_FP = re.compile(r" page:([0-9a-f]+) ")
# The states each appended paste was parsed against (BL-762): base64 of the
# states_in_page JSON, so labels with spaces or accents round-trip and the
# separator can never hold `-->` or the word `same-round`.
_SEP_STATES = re.compile(r" states:([A-Za-z0-9+/=]*) ")


def _encode_states(states):
    return base64.b64encode(json.dumps(states, ensure_ascii=False)
                            .encode("utf-8")).decode("ascii")


def _answered_states(answered_path):
    """The states of the answered snapshot: the first paste's (BL-762)."""
    with open(answered_path, encoding="utf-8", errors="replace") as fh:
        return states_in_page(fh.read())


def _sep_states(sep, default):
    """The states a separator recorded; `default` (answered.html's, or the
    caller's) for the first paste and a separator written before BL-762."""
    m = _SEP_STATES.search(sep or "")
    return json.loads(base64.b64decode(m.group(1))) if m else default


def _fingerprint(path):
    # the decoded text, read the way the replace path below reads the page it
    # writes to answered.html: raw bytes of a CRLF page never match that copy
    with open(path, encoding="utf-8", errors="replace") as fh:
        return hashlib.sha256(fh.read().encode("utf-8")).hexdigest()[:16]


APPROVED = {"Aprobada", "Approved"}
NEEDS_CHANGES = {pairs[1][0] for pairs in VERDICTS.values()}
# Every answer a reader can give that is not the approval: Needs changes,
# Cannot judge, the kit's two "Other" labels and "None of them" (the reader
# rejected every alternative). One definition, in gallery_reply.
OWING_VERDICTS = gallery_reply.OWING_ANSWERS
GALLERY_NEEDS_DUTY = ("the reader said this gallery row needs changes: read "
                      "its note and change what it names")
GALLERY_OTHER_DUTY = ("the reader did not approve this gallery row (Other / "
                      "Cannot judge): read its note and answer what it says")
GALLERY_NONE_DUTY = ("the reader rejected every alternative of this gallery row "
                     "(None of them): read its note, then offer new alternatives "
                     "or say what is missing")
GALLERY_MARK_DUTY = ("the reader marked regions of this gallery row's capture: "
                     "fix what each mark's note names")


def _drop_items(chunk, ordinary):
    """The chunk with every `### <id>` block whose id is an ordinary item of
    the page blanked out (lines kept, so refusal line numbers still match).
    A `### <ordinary-id> · ...` line pasted inside a gallery row's notes blanks
    what follows it too, marks included. The parser dies only on text AFTER a
    row's `[mark ` lines, so only there does a line that is not the row's own
    end the row: a chat-form head of an ordinary item (`Q2: ...`,
    `### Q2: ...`, check_artifact's chat_any rule) or a `### two words · x`
    line; both blank what follows, up to the next block head. Before the marks
    they stay the row's notes."""
    chat = re.compile(r"^[ \t]*(?:#{2,3}[ \t]+)?(?:"
                      + "|".join(re.escape(i) for i in sorted(ordinary, key=len, reverse=True))
                      + r")(?![\w-])[ \t]*[:\u00b7]") if ordinary else None
    out, keep, marked = [], True, False
    for line in chunk.splitlines(keepends=True):
        if is_block_head(line):
            marked = False
            if line.startswith("### "):
                keep = line[4:].partition(" ·")[0].strip() not in ordinary
            else:
                keep = True
        elif keep and line.startswith("[mark "):
            marked = True
        elif keep and marked and ((chat and chat.match(line))
                                  or (line.startswith("### ") and " \u00b7" in line)):
            keep = False
        out.append(line if keep else "\n")
    return "".join(out)


def _states_owe(row):
    """A states row owes changes when some declared state is ticked and some is
    not (partial approval: the rest needs changes), or when none is ticked and
    notes say why. All ticked owes nothing, even with notes; none ticked and no
    notes is a blank row, which owes nothing exactly like a review row with no
    verdict. Without the page's declared states (`id` absent) the ticked labels
    alone cannot say what is unticked, so only the notes count."""
    ticked = sum(1 for s in row["states"] if s["approved"])
    if row["states"] and "id" in row["states"][0]:
        if 0 < ticked < len(row["states"]):
            return True
        return ticked == 0 and bool(row["notes"].strip())
    return bool(row["notes"].strip())


_STATE_BOX = re.compile(r'<input\b[^>]*type="checkbox"[^>]*\bname="([^"]*)"'
                        r'[^>]*\bdata-label="([^"]*)"')


def states_in_page(page_text):
    """{states row id: [{id, label}]} read from the page's own states items, so
    a reply is parsed against the labels the reader was shown."""
    out = {}
    text = ca.strip_html_comments(page_text)
    for m in ca.ITEM_OPEN.finditer(text):
        if ca.GROUP_CLASS.search(m.group(0)):
            continue                  # a block is a context, never a row
        ident = html.unescape(next(g for g in m.groups()[1:] if g is not None))
        if not ident.endswith("-states"):
            continue
        body = ca.strip_script_style(ca._subtree(text, m.group(1), m.end()))
        boxes = [{"id": html.unescape(b.group(1))[len(ident) + 1:],
                  "label": html.unescape(b.group(2))}
                 for b in _STATE_BOX.finditer(body)]
        if boxes:
            out[ident] = boxes
    return out


def gallery_duties_for(reply_text, ordinary=(), states=None):
    """[(id, tag, duty text)] for gallery rows (gallery_reply's parser) whose
    answer is anything but Approved, or that carry region marks even when
    approved (BL-632). An approved row with no mark owes nothing. Each saved
    paste is parsed on its own (the separator an appended save writes would
    read as text after a row's marks) and the LATEST paste wins per row id: a
    row a later paste turns Approved with no marks leaves the list. A paste
    gallery_reply refuses yields an `unreadable` row instead of nothing, so
    "nothing owed" cannot print over rows nobody read. Saves a later full
    paste of the same round supersedes are dropped first (BL-755, the rule of
    check_artifact._live_reply), unless that paste was refused. `ordinary`: ids the
    page shows as ordinary items, never read as gallery rows (BL-654)."""
    by_id, unreadable = {}, []

    def read(chunk, sep):
        err = io.StringIO()
        try:
            with contextlib.redirect_stderr(err):
                return gallery_reply.parse(_drop_items(chunk, ordinary),
                                           lenient=True,
                                           states=_sep_states(sep, states))["rows"]
        except SystemExit:
            msg = err.getvalue().strip().replace("gallery-reply: ", "", 1)
            if msg not in unreadable:
                unreadable.append(msg)
            return None

    # A refused paste is blanked before supersession, so it never withdraws the
    # rows an earlier readable paste of its round still owes.
    # Each paste is read with the states its own separator recorded (BL-762).
    split = re.compile("(" + ca._SAVE_SEP.pattern + ")", re.M).split
    parts = split(reply_text)
    for k in range(0, len(parts), 2):
        if read(parts[k], parts[k - 1] if k else None) is None:
            parts[k] = ""
    live = split(ca._live_reply("".join(parts)))
    for k in range(0, len(live), 2):
        rows = read(live[k], live[k - 1] if k else None)
        if rows is None:
            continue
        for row in rows:
            duties = []
            if row["verdict"] in NEEDS_CHANGES:
                duties.append((row["id"], "needs-changes", GALLERY_NEEDS_DUTY))
            elif row["verdict"] in gallery_reply.NONE_LABELS:
                duties.append((row["id"], "other-verdict", GALLERY_NONE_DUTY))
            elif row["verdict"] in OWING_VERDICTS:
                duties.append((row["id"], "other-verdict", GALLERY_OTHER_DUTY))
            elif row["kind"] == "states" and _states_owe(row):
                duties.append((row["id"], "needs-changes", GALLERY_NEEDS_DUTY))
            if row["marks"]:
                duties.append((row["id"], "region-marks", GALLERY_MARK_DUTY))
            by_id.pop(row["id"], None)
            by_id[row["id"]] = duties
    out = [d for duties in by_id.values() for d in duties]
    for msg in unreadable:
        out.append(("(gallery)", "unreadable",
                    "gallery rows in this paste could not be read: %s; list "
                    "their duties by hand" % msg))
    return out


def _quote_report(text):
    """The reader's page-defect text on one quoted line, cut at 140 characters."""
    one = " ".join(text.split())
    return '"' + (one[:139] + "\u2026" if len(one) > 140 else one) + '"'


def duties_for(reply_text, ordinary=(), states=None):
    """[(id, marker, duty text)]. 3+ REAL asks (excluding `[page-defect]` and
    `[not-now]`, review finding 2) collapse to a single STACKED_DUTY row
    instead of one per marker — that is the duty: rewrite the item, not each
    ask. `[page-defect]` and `[not-now]` always print their own line, stacked
    or not: neither is answered by a rewrite of the item."""
    out = []
    reports = ca.defect_reports_of(reply_text)
    for ident, marks in ca.marker_duties_of(reply_text):
        stack_eligible = [m for m in marks if m not in ca.NO_STACK_MARKERS]
        if len(stack_eligible) >= 3:
            out.append((ident, "3+ asks (" + ", ".join(stack_eligible) + ")",
                       ca.STACKED_DUTY))
            # The gate still demands a new source of a stacked go-deep/investigate.
            for m in stack_eligible:
                if m in ca.SOURCE_MARKERS:
                    out.append((ident, m, ca.MARKER_DUTIES[m]))
        else:
            for m in stack_eligible:
                duty = ca.MARKER_DUTIES.get(m)
                if duty is not None:
                    out.append((ident, m, duty))
        for m in marks:
            if m in ca.NO_STACK_MARKERS:
                duty = ca.MARKER_DUTIES.get(m)
                if duty is not None:
                    if m == "page-defect" and ident in reports:
                        duty += ": " + _quote_report(reports[ident])
                    out.append((ident, m, duty))
    return out + gallery_duties_for(reply_text, ordinary, states)


def withdrawn_for(reply_text, ordinary=(), states=None):
    """[(id, marker)] that a later full paste of the same round withdrew: owed
    if every save were its own round, not owed under the live reply (BL-598).
    The rule stays supersession; this only keeps a withdrawal from being
    silent when the reader's browser lost the composer state."""
    def asks(text):    # per mark, never a stacked "3+ asks" duty row
        return ([(i, m) for i, marks in ca.marker_duties_of(text) for m in marks]
                + [(i, t) for i, t, _ in gallery_duties_for(text, ordinary, states)])

    live = set(asks(reply_text))
    as_rounds = re.sub(r" same-round -->", " duty -->", reply_text)
    return [a for a in asks(as_rounds) if a not in live]


def save_reply(page_path, reply_text):
    """Writes the reply and the answered snapshot (or appends/keeps them when
    a duty is still outstanding or the round has not been rebuilt — see the
    module docstring). Returns (duties, reply_path, answered_path, appended),
    where appended is False, "duty" or "same-round"."""
    reply_text = reply_text.replace("\r\n", "\n").replace("\r", "\n")   # the gate reads universal newlines
    prev_dir, reply_path, answered_path = _paths(page_path)
    os.makedirs(prev_dir, exist_ok=True)
    had_previous = os.path.isfile(reply_path) and os.path.isfile(answered_path)
    # The duty check of the OLD reply against the CURRENT page — run BEFORE
    # anything is written, so it reads the files this save is about to touch.
    outstanding = had_previous and bool(ca.check_marker_duties(page_path)[0])
    appended = "duty" if outstanding else False
    # Two saves inside one round: this paste comes from the same page as the
    # save before it, so it adds to that one instead of replacing it. Checked
    # even when a duty is outstanding: a later full paste from the same page
    # may supersede the earlier one (BL-598). The page of the save before is
    # the fingerprint its separator carries; with none (the first save, or a
    # separator written before BL-644) it is the answered snapshot. Comparing
    # only with answered.html made two saves from one rebuilt, duty-failing
    # page both `duty`, i.e. two rounds (BL-644).
    with open(page_path, encoding="utf-8", errors="replace") as fh:
        page_text = fh.read()
    ordinary = ca.ordinary_item_ids(page_text)
    states = states_in_page(page_text)
    if had_previous:
        page_fp = _fingerprint(page_path)
        with open(reply_path, encoding="utf-8", errors="replace") as fh:
            seps = ca._SAVE_SEP.findall(fh.read())
        last = _PAGE_FP.search(seps[-1]) if seps else None
        if page_fp == (last.group(1) if last else _fingerprint(answered_path)):
            appended = "same-round"
    if appended:
        stamp = datetime.datetime.now().isoformat(timespec="seconds")
        with open(reply_path, "a", encoding="utf-8") as fh:
            # the mode tells check_artifact._live_reply whether this paste
            # is from the same page as the one before it (BL-598); the page
            # fingerprint is what the next save compares with (BL-644)
            # and the states are the ones this paste is parsed with (BL-762),
            # written before them so `page:<fp> <mode> -->` stays as it was
            fh.write(f"\n\n<!-- reply saved {stamp} states:{_encode_states(states)} "
                     f"page:{page_fp} {appended} -->"
                     f"\n\n{reply_text}")
        with open(reply_path, encoding="utf-8") as fh:
            combined = fh.read()
        # the first paste answered the snapshot, not this page (BL-762)
        return (duties_for(combined, ordinary, _answered_states(answered_path)),
                reply_path, answered_path, appended)
    with open(reply_path, "w", encoding="utf-8") as fh:
        fh.write(reply_text)
    with open(answered_path, "w", encoding="utf-8") as fh:
        fh.write(page_text)
    return duties_for(reply_text, ordinary, states), reply_path, answered_path, False


SAVE_FORM = "save-reply.sh <page.html> [<reply-file>|-]  (or pipe the reply on stdin)"


def _note_if_ignored(*paths):
    """Print one NOTE when git ignores the saved paths: sessions kept trying to
    `git add` them. No git, or not a repo, says nothing."""
    for path in paths:
        folder = os.path.dirname(os.path.abspath(path))
        try:
            ignored = subprocess.run(["git", "check-ignore", "-q", path], cwd=folder,
                                     capture_output=True).returncode == 0
        except OSError:
            return
        if ignored:
            print(f"NOTE: {folder} is ignored by git: local state, not a record — "
                  f"do not git add it; record the decisions in the work item.")
            return


def main(argv):
    if not argv:
        usage_exit(SAVE_FORM, "no page given")
    page_path = argv[0]
    # A page archived with its work (reports/ -> reports/_archive/) is still addressed by
    # its old path; the .aidex-artifact-prev it writes into is then the archived one.
    if not os.path.exists(page_path):
        pdir, base = os.path.split(os.path.abspath(page_path))
        archived = os.path.join(pdir, "_archive", base)
        if os.path.basename(pdir) == "reports" and os.path.isfile(archived):
            print(f"archived page: using {archived}", file=sys.stderr)
            page_path = archived
    if not os.path.isfile(page_path):
        usage_exit(SAVE_FORM, f"{page_path} is not a file")
    reply_arg = argv[1] if len(argv) > 1 else "-"
    where = "on stdin" if reply_arg == "-" else reply_arg
    try:
        if reply_arg == "-":
            # utf-8-sig: a BOM alone (Windows clipboards) is an empty reply
            reply_text = read_stdin(SAVE_FORM, binary=True).decode("utf-8-sig")
        else:
            with open(reply_arg, encoding="utf-8-sig") as fh:
                reply_text = fh.read()
    except OSError as exc:
        print(f"ERROR: cannot read the reply {where}: {exc}", file=sys.stderr)
        return 2
    except UnicodeDecodeError as exc:
        print(f"ERROR: the reply {where} is not UTF-8 (byte "
              f"0x{exc.object[exc.start]:02x} at offset {exc.start}) — save it "
              f"as UTF-8", file=sys.stderr)
        return 2
    if not reply_text.strip():
        print("ERROR: the reply is empty — nothing to save", file=sys.stderr)
        return 2
    lock = wrap_report.lock_path(page_path)
    if os.path.exists(lock):
        age = time.time() - os.path.getmtime(lock)
        # The page on disk is the delegate's intermediate wrap, not what the reader
        # answered; snapshotting it would skip a round (BL-507). No copy of the
        # reader's version is kept, so refuse rather than guess.
        if not -ca.BUILD_LOCK_STALE_AFTER <= age <= ca.BUILD_LOCK_STALE_AFTER:
            # Past the window artifact-open-once.sh honours (BL-542): no build is
            # running, the lock is left over from one that died or never ran --done.
            # A lock dated beyond the window in the FUTURE is stale too (the hook's
            # "absurd" band), but it is not older than anything (BL-562).
            window = ca.BUILD_LOCK_STALE_AFTER // 60
            when = (f"older than {window} min" if age > 0 else
                    f"dated more than {window} min in the future")
            print(f"ERROR: {lock} is a stale build lock ({when}): no build is running, but "
                  f"{page_path} may be a half-finished wrap. If it is the page the "
                  f"reader answered, clear the lock (wrap-report.sh --done --out "
                  f"{page_path}) and save the reply again.", file=sys.stderr)
            return 2
        shown = max(int(age), 0)
        print(f"ERROR: {lock} exists (age {shown // 60} min {shown % 60} s) — a build is still running, so {page_path} is "
              f"not the page the reader answered. End the build first "
              f"(wrap-report.sh --done --out {page_path}), then save the reply.",
              file=sys.stderr)
        return 2
    duties, reply_path, answered_path, appended = save_reply(page_path, reply_text)
    if appended == "same-round":
        print(f"reply APPENDED to {reply_path} — the page has not been rebuilt "
              f"since the last save, so this paste adds to that one and the "
              f"answered snapshot at {answered_path} was kept")
    elif appended:
        print(f"reply APPENDED to {reply_path} — an earlier duty is still "
              f"outstanding, so the answered snapshot at {answered_path} was "
              f"kept, not re-captured")
    else:
        print(f"reply saved: {reply_path}")
        print(f"answered snapshot: {answered_path}")
    _note_if_ignored(reply_path, answered_path)
    if appended == "same-round":
        with open(page_path, encoding="utf-8", errors="replace") as fh:
            page_text = fh.read()
        with open(reply_path, encoding="utf-8") as fh:
            withdrawn = withdrawn_for(fh.read(), ca.ordinary_item_ids(page_text),
                                      _answered_states(answered_path))
        if withdrawn:
            print("WITHDRAWN in this round (an earlier paste asked, this full "
                  "paste of the same page does not; confirm with the reader if "
                  "unsure):")
            for ident, marker in withdrawn:
                print(f"{ident} [{marker}]")
    if not duties:
        print("no marked items — nothing owed by the next round")
        return 0
    print("DUTIES the next round owes:")
    for ident, marker, duty in duties:
        print(f"{ident} [{marker}]: {duty}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
