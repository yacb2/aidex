#!/bin/sh
# PreToolUse (Bash) hook — a file gets opened once per user turn, not once per fix.
#
# THE BEHAVIOUR IT EXISTS FOR. The artifact skill (skills/artifact/references/route-b.md, step
# "7. Open it locally") already says to
# open the file ONCE, when it is final — verify with the checker and DevTools first,
# `open` last. Nothing observed it, and the field behaviour was the opposite: the page
# was opened, then checked, then edited, then opened again, five to seven times for one
# artifact. The reader ends up with a stack of tabs of the same page and reads a stale
# one, because a new tab is what says "this is the version to read". Reported by the
# owner on 2026-09-01 as BL-294.
#
# WHY THE KEY IS "PER USER TURN" AND NOT "PER SESSION". A session-scoped block would be
# simpler and would be wrong: gate 6 of the same rule makes a consultation page
# *contractually* re-wrapped and re-opened every time the reader answers something, over
# and over inside one session. Blocking that loop would train the override into a habit,
# which is the rubber-stamp failure skills/conventions/references/autonomy-conventions.md describes and the reason three of
# this repo's four hooks are unwired. So the discriminator is arithmetic, not judgement:
# has the user said anything since the last time this exact path was opened? If yes the
# re-open is the reader's, and it goes through. If no it is the same turn opening the
# same file twice, which is the reported defect.
#
# That is deliberately the same line context-depth-nudge.sh's header draws about why it
# survived and the durability judge did not: counting is a thing that cannot misfire.
#
# WHAT THE PER-TURN RULE DOES NOT DO. It does not judge whether the page is finished,
# it does not read the file, and it blocks only a repeat `open` of a path that already
# exists on disk. A different file, a URL, a non-`open` command and a path that is not
# there yet all pass untouched. (The kit gate below DOES read the file, for one marker.)
#
# NO OVERRIDE FLAG, on purpose. The escape hatch is the user speaking, which is exactly
# when a re-open is legitimate; a flag would be reachable in the turn where it is not.
#
# KNOWN IMPRECISION, stated rather than hidden: an inbound cross-session message lands in
# the transcript as a user entry, so it also releases the budget. It is rare, and erring
# toward allowing an open is the right direction for a friction guard.
#
# THE ONE EXCEPTION TO THE PER-TURN RULE (open-then-grade). The artifact skill opens a page
# BEFORE the grader runs, so a fix round rebuilds the page after the open, in the same turn.
# Refusing the `open-page.sh` that reloads the tab left the owner on the stale build (and the
# page's send button later refused the reply, the title having changed). So a repeat in the
# same turn is allowed when it is `open-page.sh` (in Edge or Chrome it reloads the tab already
# showing the page and adds none; its fallback opens a tab) AND the file is newer than at the
# last open of it this turn. Plain `open` adds a tab and keeps the old rule; a reload with no
# rebuild in between is refused as before. A rebuild chained with the reload in ONE command is
# refused too: this check runs before the rebuild, so the reload goes in its own command.
#
# State: ${CLAUDE_CONFIG_DIR:-~/.claude}/aidex/open-once/<session>.tsv, one
# "<turn>\t<path>\t<mtime>" line per open (the page file mtime at that open; an old
# 2-field line has none and keeps the plain per-turn rule).
# `open-page.sh <page>` (skills/artifact/scripts/open-page.sh, BL-955) is an open too, in every
# rule below: the per-turn guard, the Stop check, the kit gate and the build lock treat it
# exactly like `open`, in any spelling (env assignments, any shell, run directly). A path named
# by two opens in ONE command (`open-page.sh P && open P`) is a repeat as well. The Stop
# message names open-page.sh as the command to run.
# Fails open on every path: no python3, no transcript, malformed JSON -> silent exit 0.
#
# THE OTHER DIRECTION (BL-678, owner decision 2026-10-06). The same turn counter also
# enforces that a wrap ENDS in an open: pages written or updated and never opened were
# about 20 prompts of USAGE-31. Two more events reach this script, keyed on
# `hook_event_name` (an event without one is the PreToolUse of above):
#   PostToolUse (Bash) records the --out path of every successful, final
#     `wrap-report.sh` run in <session>.wraps.tsv, as "<turn>\t<path>". Not `--building`
#     (a delegated build is opened after its hand-back) and not `--done`.
#   Stop: a page wrapped in THIS turn with no open of it in this turn blocks the stop,
#     naming the path and the `open-page.sh` command, ONCE per turn ("<turn>\tBLOCKED" in the
#     same file, plus stop_hook_active as a second guard). It never blocks twice.
# Exempt: any event carrying agent_id (only the main session opens pages) and a page
# under a temp dir (tests and evals wrap there). Fail open on any error.
#
# THE THIRD REFUSAL: A PAGE OUTSIDE THE KIT (owner decision 2026-10-06, LOOP-008 row
# gallery-kit-parity). Boards, contact sheets and hand-written review pages were being
# opened for the owner straight from a .context/ or ui-contract/ folder: no kit, no
# consultation composer, no contract check, a different look from every other page the
# owner reads. skills/artifact/SKILL.md already says they are never shown to the owner;
# nothing observed it. So an `open` of an EXISTING local .html whose path contains
# `/.context/reports/`, `/.context/artifacts/` or `/_tmp/ui-contract/` and whose text lacks the marker
# `<meta name="artifact-kit"` is denied, naming the route (`/aidex:artifact`, spec
# route; `::: gallery rows=` for galleries). The marker is what wrap-report.sh injects
# into EVERY page it builds (wrap_report.py, kit head), so a kit page cannot lack it:
# census 2026-10-06, 52 of 52 reports dated 2026-09 or later carry it, and no
# gallery_board.py board does. Pages from before the marker (<= 2026-08-18) lack it
# and are refused too; they are re-wrapped, not opened raw.
# The locations are an explicit allow-list of where artifact pages and boards live,
# NOT all of .context/: /.context/communications/sent/ holds email bodies the owner
# opens to copy and send, /.context/proofs/ holds proof pages, and a bare `/ui-contract/`
# would match the skills/ui-contract folder itself; none of those carry the kit and none
# are artifacts.
# What it does NOT do: judge content, touch a path outside those three locations
# (playwright reports, coverage html, /tmp pages), a URL, a non-html file, or a file
# that is missing or unreadable. It runs before the per-turn rule and needs no
# transcript. Same as the rest: no override flag, fails open on any error.
# The gate applies to subagents too (agent_id is NOT an exemption) and to every path in
# the three locations, temp dir or not: the agent_id and temp-dir exemptions belong to
# the wrap/Stop rule only. This matches agents/verify-ui.md (never open a contact sheet,
# never build an HTML page from one for the owner). The recognizer is check_artifact.py's
# KIT_STAMP (case-insensitive, any attribute order, optional quotes). `open -R`, `-t`
# and `-e` (reveal in Finder, text editor) are not a browser view and skip the gate.

command -v python3 >/dev/null 2>&1 || exit 0

exec python3 -c '
import json, os, re, shlex, sys, time
from urllib.parse import unquote

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(sys.argv[1]))) if len(sys.argv) > 1 else ""


def out(payload):
    print(json.dumps(payload))


def candidates(arg):
    """The paths one `open` argument can mean, most literal first.

    `open` takes three spellings of the same page and only the bare one used to be
    seen: a `file://` URL and a `#fragment` both failed isfile(), so a locked page
    opened either way went through, and neither spelling ever spent the per-turn
    budget. The fragment is tried as a STRIPPED alternative rather than stripped
    outright, because a real filename may contain a `#` and the literal path is
    the one to prefer when it exists.
    """
    out_paths = []
    forms = [arg]
    if arg.startswith("file://"):
        rest = arg[len("file://"):]
        # file:///abs and file://localhost/abs are the two spellings in the wild.
        if rest.startswith("localhost/"):
            rest = rest[len("localhost"):]
        if rest.startswith("/"):
            # BOTH, literal first. Decoding INSTEAD of the literal loses a file
            # whose name really contains a percent escape (`a%20b.html` is a legal
            # name, and `open` on it works): it resolved to `a b.html`, which does
            # not exist, so that spelling had no lock lookup and no budget.
            forms = [rest, unquote(rest)]
    for f in list(forms):
        if "#" in f:
            forms.append(f.split("#", 1)[0])
    for f in forms:
        if not f:
            continue
        p = os.path.abspath(os.path.expanduser(f))
        if p not in out_paths:
            out_paths.append(p)
    return out_paths

def user_turn(transcript):
    """Count of real user messages: a `type: user` entry that is not a tool result
    and not meta. Counting tool results would make every tool call look like a new
    turn, which switches the whole hook off silently."""
    turn = 0
    with open(transcript) as fh:
        for line in fh:
            line = line.strip()
            if not line:
                continue
            try:
                entry = json.loads(line)
            except ValueError:
                continue
            if entry.get("type") != "user" or entry.get("isMeta"):
                continue
            content = (entry.get("message") or {}).get("content")
            if isinstance(content, str):
                turn += 1
            elif isinstance(content, list) and not any(
                    isinstance(c, dict) and c.get("type") == "tool_result"
                    for c in content):
                turn += 1
    return turn


def parse_row(line):
    """(turn, path, mtime) of a state line. A 2-field line has no mtime; with 3 or more
    fields the last is the mtime and the middle ones rejoin into the path (a filename may
    hold a tab). A last field that is not a number means the whole rest is the path."""
    parts = line.rstrip("\n").split("\t")
    if len(parts) < 2:
        return None
    if len(parts) >= 3:
        try:
            return parts[0], "\t".join(parts[1:-1]), float(parts[-1])
        except ValueError:
            pass
    return parts[0], "\t".join(parts[1:]), None


def state_files(data):
    session = str(data.get("session_id") or data.get("sessionId") or "unknown")
    session = "".join(c for c in session if c.isalnum() or c in "-_") or "unknown"
    cfg = (os.environ.get("CLAUDE_CONFIG_DIR") or "").strip(" \t\n\r\v\f")
    # Trimmed of surrounding whitespace; a leading ~ or ~/ is the home directory (never
    # ~user, as in the shell hooks); anything still relative means the default, never a
    # tree under the cwd.
    if cfg == "~" or cfg.startswith("~/"):
        cfg = os.path.expanduser("~") + cfg[1:]
    cfg = os.path.normpath(cfg) if os.path.isabs(cfg) else os.path.expanduser("~/.claude")
    state_dir = os.path.join(cfg, "aidex", "open-once")
    return state_dir, os.path.join(state_dir, session + ".tsv"), \
        os.path.join(state_dir, session + ".wraps.tsv")


def in_temp_dir(path):
    import tempfile
    roots = ["/tmp", "/private/tmp", "/var/tmp", "/var/folders", "/private/var/folders",
             tempfile.gettempdir()]
    real = os.path.realpath(path)
    return any(real == os.path.realpath(r) or
               real.startswith(os.path.realpath(r) + os.sep) for r in roots)


def open_args(tokens):
    """The arguments of an `open` or an `open-page.sh` command, else None. Leading
    `NAME=value` assignments are skipped; the script may be run through any shell
    (`bash`, `/bin/zsh -e`, ...) or directly."""
    while tokens and re.match(r"[A-Za-z_][A-Za-z0-9_]*=", tokens[0]):
        tokens = tokens[1:]
    if not tokens:
        return None, False

    def is_script(t):
        return t == "open-page.sh" or t.endswith("/open-page.sh")
    if tokens[0] == "open" or tokens[0].endswith("/open"):
        return tokens[1:], False
    if os.path.basename(tokens[0]) in ("bash", "sh", "zsh", "dash", "ksh"):
        rest = tokens[1:]
        while rest and rest[0].startswith("-"):
            rest = rest[1:]
        if rest and is_script(rest[0]):
            return rest[1:], True
        return None, False
    if is_script(tokens[0]):
        return tokens[1:], True
    return None, False


def open_paths(command):
    """Every path an `open` segment of `command` names, in all its spellings."""
    segments = [command]
    for sep in ["\n", ";", "&&", "||", "|", "&"]:
        segments = [piece for seg in segments for piece in seg.split(sep)]
    found = []
    for seg in segments:
        try:
            tokens = shlex.split(seg)
        except ValueError:
            continue
        args, _ = open_args(tokens)
        if args is None:
            continue
        i = 0
        while i < len(args):
            if args[i] in ("-a", "-b", "--args"):
                i += 2
                continue
            if not args[i].startswith("-"):
                found.extend(candidates(args[i]))
            i += 1
    return found


def wrapped_outs(command, cwd):
    """The --out paths of the final `wrap-report.sh` invocations in `command`."""
    segments = [command]
    for sep in ["\n", ";", "&&", "||", "|", "&"]:
        segments = [piece for seg in segments for piece in seg.split(sep)]
    outs = []
    for seg in segments:
        try:
            tokens = shlex.split(seg)
        except ValueError:
            continue
        idx = [i for i, t in enumerate(tokens)
               if t == "wrap-report.sh" or t.endswith("/wrap-report.sh")]
        if not idx or "--building" in tokens or "--done" in tokens:
            continue
        args = tokens[idx[0] + 1:]
        out = None
        for i, a in enumerate(args):
            if a == "--out" and i + 1 < len(args):
                out = args[i + 1]
            elif a.startswith("--out="):
                out = a[len("--out="):]
        if out:
            outs.append(os.path.abspath(os.path.join(cwd, os.path.expanduser(out))))
    return outs


def wrap_events(data):
    """PostToolUse records a wrap; Stop blocks once when it was never opened.
    Returns after answering; every error propagates to the fail-open of the caller."""
    if data.get("agent_id"):
        return
    event = data.get("hook_event_name")
    state_dir, opens, wraps = state_files(data)
    if event == "Stop" and (data.get("stop_hook_active") or not os.path.isfile(wraps)):
        return
    command = (data.get("tool_input") or {}).get("command") or ""
    if event == "PostToolUse" and (data.get("tool_name") != "Bash"
                                   or "wrap-report.sh" not in command):
        return
    transcript = data.get("transcript_path") or ""
    if not transcript or not os.path.isfile(transcript):
        return
    turn = user_turn(transcript)
    if event == "PostToolUse":
        outs = [p for p in wrapped_outs(command, os.getcwd()) if not in_temp_dir(p)]
        if outs:
            os.makedirs(state_dir, exist_ok=True)
            # `wrap ... --out P && open P`: PreToolUse ran before P existed, so it
            # could not record that open. The same command opens it, so count it.
            opened = [p for p in open_paths(command) if p in outs]
            with open(wraps, "a") as fh:
                for p in outs:
                    fh.write("%d\t%s\n" % (turn, p))
            if opened:
                with open(opens, "a") as fh:
                    for p in dict.fromkeys(opened):
                        # the wrap has run, so P exists: record its mtime like Pre does
                        fh.write("%d\t%s\t%r\n" % (turn, p, os.path.getmtime(p)))
        return
    if event != "Stop":
        return

    def rows(path):
        found = []
        if os.path.isfile(path):
            with open(path) as fh:
                for line in fh:
                    row = parse_row(line)
                    if row and row[0] == str(turn):
                        found.append(row[1])
        return found

    if "BLOCKED" in rows(wraps):
        return
    opened = set(rows(opens))
    pending = [p for p in dict.fromkeys(rows(wraps))
               if p != "BLOCKED" and p not in opened and os.path.isfile(p)]
    if not pending:
        return
    with open(wraps, "a") as fh:
        fh.write("%d\tBLOCKED\n" % turn)
    lines = ["A page was wrapped in this turn and never opened:", ""]
    lines += ["  " + p for p in pending]
    lines += ["", "If it is ready, open it and say so in your reply:", ""]
    script = os.path.join(ROOT, "skills", "artifact", "scripts", "open-page.sh")
    lines += ["  bash %s %s" % (shlex.quote(script), shlex.quote(p)) for p in pending]
    lines += ["", "If it is still being graded or revised, or should not be opened, "
                  "stop again and say so; this check blocks only once per turn."]
    out({"decision": "block", "reason": "\n".join(lines)})


try:
    data = json.loads(sys.stdin.read())
except Exception:
    sys.exit(0)

if not isinstance(data, dict):
    sys.exit(0)
try:
    if isinstance(data.get("cwd"), str) and os.path.isdir(data["cwd"]):
        os.chdir(data["cwd"])
except OSError:
    pass

if data.get("hook_event_name") in ("PostToolUse", "Stop"):
    try:
        wrap_events(data)
    except Exception:
        pass
    sys.exit(0)

try:
    if data.get("tool_name") != "Bash":
        sys.exit(0)

    command = (data.get("tool_input") or {}).get("command") or ""
    if "open" not in command:
        sys.exit(0)

    # Every place a new command can start. `open` anywhere else is an argument.
    seps = ["\n", ";", "&&", "||", "|", "&"]
    segments = [command]
    for sep in seps:
        nxt = []
        for seg in segments:
            nxt.extend(seg.split(sep))
        segments = nxt

    targets = []
    no_gate = set()
    hits = []
    via_script = set()   # only to word the refusal; every rule treats both alike
    for seg in segments:
        try:
            tokens = shlex.split(seg)
        except ValueError:
            continue
        if not tokens:
            continue
        args, is_script = open_args(tokens)
        if args is None:
            continue
        not_a_view = any(x in ("-R", "-t", "-e") for x in args)
        i = 0
        while i < len(args):
            a = args[i]
            # -a/-b take a value that is an application, not the file we track.
            if a in ("-a", "-b", "--args"):
                i += 2
                continue
            if a.startswith("-"):
                i += 1
                continue
            for p in candidates(a):
                if os.path.isfile(p):
                    hits.append(p)
                if os.path.isfile(p) and p not in targets:
                    targets.append(p)
                    if is_script:
                        via_script.add(p)
                    if not_a_view:
                        no_gate.add(p)
                    break
            i += 1

    if not targets:
        sys.exit(0)

    # The kit gate (see the header). Owner-facing folders only; fail open on a read error.
    outside = []
    for p in targets:
        if p in no_gate or not p.lower().endswith((".html", ".htm")):
            continue
        low = os.path.realpath(p).lower()
        if not any(loc in low for loc in ("/.context/reports/", "/.context/artifacts/",
                                        "/_tmp/ui-contract/")):
            continue
        try:
            with open(p, errors="replace") as fh:
                text = fh.read()
        except OSError:
            continue
        if not re.search(r"<meta[^>]+name=[\"" + chr(39) + r"]?artifact-kit", text, re.I):
            outside.append(p)
    if outside:
        lines = ["This page is outside the artifact kit and is not opened for the owner:", ""]
        lines += ["  " + p for p in outside]
        lines += ["",
                  "A page built without the kit has no contract check and no composer, "
                  "and boards, contact sheets and hand-written review pages are never "
                  "shown to the owner (skills/artifact/SKILL.md). Build it through the "
                  "spec route of /aidex:artifact (wrap-report.sh); a gallery of options "
                  "is a `::: gallery rows=` block in that spec, not a separate board. "
                  "Then open the wrapped page."]
        out({"hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": "\n".join(lines)}})
        sys.exit(0)

    # THE BUILD LOCK, added 2026-09-20. A delegated artifact agent writes its final
    # `--out` path two or three times mid-run, so a file watcher — or a passing
    # contract check — says "done" while the agent is still working; the reported
    # incident opened the page 1 min 41 s before the hand-back, on an intermediate
    # wrap that had passed the gate. `wrap-report.sh --building` refreshes
    # <dir>/.aidex-artifact-prev/<page>.building on every wrap of that build and
    # `--done` removes it, so the state is per PAGE. That is the whole reason this
    # is not "refuse while any agent is pending": replayed over the sessions since
    # 2026-09-14, the transcript-scoped guard blocked 18 of 26 real opens, nearly
    # all of them pages no pending agent was touching.
    #
    # STALE MEANS ALLOW. A lock older than STALE_AFTER is an agent that died, was
    # cancelled, or forgot its last step; holding the page hostage on that would be
    # the misfire that unwired the other hooks in this repo. It is announced instead of
    # ignored silently, because "the page may be half-written" is exactly what the
    # reader needs to know when the guard steps aside.
    STALE_AFTER = 20 * 60
    locked, stale = [], []
    now = time.time()
    for p in targets:
        lock = os.path.join(os.path.dirname(p), ".aidex-artifact-prev",
                            os.path.basename(p) + ".building")
        try:
            age = now - os.path.getmtime(lock)
        except OSError:
            continue
        # A mtime in the FUTURE has two bands, and collapsing them either way is a
        # defect. A few seconds or minutes ahead is ordinary clock skew (a
        # container, a network share, a restored tree) over a lock an agent is
        # really holding — calling that stale would disarm the guard on exactly the
        # machines that produce it. Further ahead than the whole window is a date
        # nothing can age out of: it would hold the page forever and announce a
        # negative number of minutes, and a guard whose worst case is permanent is
        # the one shape this hook must never have. So: skew is fresh, absurd is
        # stale, and the age printed is never negative.
        absurd = age < -STALE_AFTER
        (stale if age > STALE_AFTER or absurd else locked).append(
            (p, lock, max(age, 0), absurd))

    # ONE hook answer, always. The stale notice used to be printed on its own and
    # then fall through to the per-turn rule, so a second open of a stale-locked
    # page in the same turn wrote two JSON objects on stdout — which parses as
    # neither, and the deny in the second one was lost. The notice is a rider on
    # whatever this invocation decides, never an answer of its own.
    stale_msg = None
    if stale:
        p, lock, age, future = stale[0]
        when = ("dated more than %d minutes in the future" % (STALE_AFTER // 60)
                if future else "last touched %d minutes ago" % int(age // 60))
        stale_msg = ("stale build lock ignored (%s, %s): the "
                     "agent that was building %s never ran `wrap-report.sh --done`, so "
                     "this page may be a half-finished state. Opening anyway."
                     % (lock, when, p))

    if locked:
        lines = ["An agent is still building this page:", ""]
        lines += ["  %s" % p for p, _, _, _ in locked]
        lines += ["",
                  "The build lock beside it (.aidex-artifact-prev/<page>.building) was "
                  "refreshed %d minute(s) ago by the last wrap of that agent. An artifact "
                  "agent writes its --out path several times mid-run, so neither the "
                  "file changing nor check-artifact.sh passing means it has finished: "
                  "an intermediate wrap passes the contract."
                  % int(min(a for _, _, a, _ in locked) // 60),
                  "",
                  "The only signal that the agent is done is its own hand-back. Wait "
                  "for it — do not watch the file, do not poll it — and open the page "
                  "after it arrives. The lock is ignored after 20 minutes, so a dead "
                  "agent cannot block the page for longer than that."]
        payload = {"hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": "\n".join(lines)}}
        if stale_msg:
            payload["systemMessage"] = stale_msg
        out(payload)
        sys.exit(0)

    transcript = data.get("transcript_path") or ""
    if not transcript or not os.path.isfile(transcript):
        sys.exit(0)

    turn = user_turn(transcript)
    state_dir, state, _ = state_files(data)

    seen = {}   # path -> mtime recorded at its last open this turn (None: old line)
    if os.path.isfile(state):
        with open(state) as fh:
            for line in fh:
                row = parse_row(line)
                if row and row[0] == str(turn):
                    seen[row[1]] = row[2]

    def rebuilt(p):
        """A reload through open-page.sh of a page rebuilt since its last open."""
        if p not in via_script or seen.get(p) is None:
            return False
        try:
            return os.path.getmtime(p) > seen[p]
        except OSError:
            return False

    old = [p for p in targets if p in seen and not rebuilt(p)]
    # a path named twice in one command is a repeat too, rebuilt or not (nothing opened yet)
    repeats = old + [p for p in dict.fromkeys(hits) if hits.count(p) > 1 and p not in old]
    if repeats:
        lines = ["This file was already opened since the last thing the user said:", ""]
        lines += ["  " + p for p in repeats]
        if any(p not in old for p in repeats):
            # one command naming the page twice: nothing has opened yet, the deny stops both
            lines += ["",
                      "This command opens the same page twice. Run "
                      "`bash \"${CLAUDE_SKILL_DIR}/scripts/open-page.sh\" <page>.html` once, "
                      "alone; it opens the page, or reloads the tab already showing it."]
        elif all(p in via_script for p in repeats):
            lines += ["",
                      "The page was already opened this turn by open-page.sh and has not been "
                      "rebuilt since. A reload is allowed after the page is rebuilt: rebuild "
                      "it, then run open-page.sh again in its own command, after the "
                      "rebuild has finished (chained with the rebuild it is refused, "
                      "because this check runs before the rebuild). Otherwise say in your reply that the "
                      "owner should reload that tab; their next message clears this."]
        else:
            lines += ["",
                      "skills/artifact/references/route-b.md, step 7 (Open it locally): open the page ONCE, when it "
                      "is final. Finish verifying it — check-artifact.sh, DevTools, whatever "
                      "is left — and let the open you already did stand. A second tab of the "
                      "same page is how the reader ends up reading a stale one.",
                      "",
                      "If the page changed in a way the reader has to see, say so in your "
                      "reply and let them ask; their next message clears this."]
        payload = {"hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": "\n".join(lines)}}
        if stale_msg:
            payload["systemMessage"] = stale_msg
        out(payload)
        sys.exit(0)

    os.makedirs(state_dir, exist_ok=True)
    with open(state, "a") as fh:
        for p in targets:
            fh.write("%d\t%s\t%r\n" % (turn, p, os.path.getmtime(p)))
    if stale_msg:
        out({"systemMessage": stale_msg})
except Exception:
    pass
sys.exit(0)
' "$0"
