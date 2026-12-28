#!/usr/bin/env python3
"""Test suite for context-depth-nudge.sh.

Self-contained: builds synthetic transcripts rather than depending on real ones,
so it runs anywhere and does not rot when transcripts are cleaned up.

  python3 hooks/test-context-depth-nudge.py
"""
import json, os, shutil, subprocess, sys, tempfile

HOOK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "context-depth-nudge.sh")
TMP = tempfile.mkdtemp(prefix="ctxdepth-test-")
# A temp HOME, never the real one, and no CLAUDE_CONFIG_DIR: the rows below read the
# $HOME/.claude default; section 9 sets the variable on purpose.
HOME = os.path.join(TMP, "home")
ENV = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin", "HOME": HOME}
STATE = os.path.join(HOME, ".claude", "tmp")

fails = []


def check(name, ok, detail=""):
    print(("  PASS  " if ok else "  FAIL  ") + name + (("   <- " + str(detail)[:120]) if detail and not ok else ""))
    if not ok:
        fails.append(name)


def transcript(name, *turns):
    """turns: each is either an int (single-iteration depth) or a list of ints
    (per-iteration depths, to exercise the max-over-iterations rule)."""
    path = os.path.join(TMP, name + ".jsonl")
    with open(path, "w") as f:
        f.write(json.dumps({"type": "user", "message": {"role": "user", "content": "hi"}}) + "\n")
        for t in turns:
            iters = t if isinstance(t, list) else None
            if iters:
                usage = {
                    "input_tokens": 2,
                    "cache_read_input_tokens": sum(iters),   # top-level SUMS iterations
                    "cache_creation_input_tokens": 0,
                    "output_tokens": 100,
                    "iterations": [{"cache_read_input_tokens": d, "cache_creation_input_tokens": 0,
                                    "input_tokens": 0, "output_tokens": 50} for d in iters],
                }
            else:
                usage = {"input_tokens": 2, "cache_read_input_tokens": t - 2,
                         "cache_creation_input_tokens": 0, "output_tokens": 100}
            f.write(json.dumps({"type": "assistant", "message": {
                "role": "assistant", "model": "claude-opus-5", "usage": usage,
                "content": [{"type": "text", "text": "ok"}]}}) + "\n")
    return path


def clean(sid):
    f = os.path.join(STATE, "ctx-band-" + sid)
    if os.path.exists(f):
        os.remove(f)


def run(payload, raw=None, env=ENV):
    data = raw if raw is not None else json.dumps(payload)
    p = subprocess.run(["/bin/sh", HOOK], input=data, capture_output=True, text=True, env=env, timeout=30)
    return p.stdout.strip(), p.stderr.strip(), p.returncode


def fire(path, sid):
    out, err, rc = run({"transcript_path": path, "session_id": sid, "prompt": "x"})
    if rc != 0 or err:
        return f"ERROR rc={rc} err={err[:80]}"
    if not out:
        return "SILENT"
    try:
        return json.loads(out)["hookSpecificOutput"]["additionalContext"]
    except Exception as e:
        return f"MALFORMED {e}: {out[:80]}"


print("=== 1. band boundaries are exact ===")
for depth, expect in [(199_999, "SILENT"),
                      # 250k was band 2 under the old 200k/250k/300k bands: now silent.
                      (250_000, "SILENT"),
                      (299_999, "SILENT"), (300_000, "Nothing to do yet"),
                      (349_999, "Nothing to do yet"), (350_000, "The next natural boundary"),
                      (399_999, "The next natural boundary"),
                      (400_000, "the deepest band"),
                      (900_000, "the deepest band")]:
    sid = f"TEST-b{depth}"
    clean(sid)
    got = fire(transcript(f"t{depth}", depth), sid)
    check(f"{depth:>9,} -> {expect}", (got == "SILENT") if expect == "SILENT" else (expect in got), got)
    # The 1.4x latency claim was an Opus 5 figure that no longer holds; no band may state a slowdown.
    check(f"{depth:>9,} -> no slowdown claim", "slower" not in got and "1.4x" not in got, got)
    # The price reason ("stops paying for itself") was withdrawn; no band may state it.
    check(f"{depth:>9,} -> no paying-for-itself claim", "paying for itself" not in got, got)
    # Band 3's "over half of input spend / plateaued" claim was Opus 5 only (BL-920).
    check(f"{depth:>9,} -> no spend or plateau claim",
          not any(w in got for w in ("Over half", "input spend", "plateaued")), got)
    clean(sid)

print("\n=== 2. depth is max-over-iterations, not the billed sum ===")
# Three iterations of 100k each: top-level cache_read reports 300k (band 1), real depth is 100k.
# Using the billed sum would fire the RED band at 100k of actual occupancy.
sid = "TEST-iter"
clean(sid)
got = fire(transcript("iter", [100_000, 100_000, 100_000]), sid)
check("3x100k iterations stays silent (real depth 100k)", got == "SILENT", got)
clean(sid)
got = fire(transcript("iter2", [360_000, 360_000]), sid)
check("2x360k iterations fires band 2 (real depth 360k)", "The next natural boundary" in got, got)
clean(sid)

print("\n=== 3. reads the LAST turn, not the deepest ===")
sid = "TEST-last"
clean(sid)
got = fire(transcript("shrink", 400_000, 150_000), sid)
check("post-compaction drop returns to silent", got == "SILENT", got)
clean(sid)

print("\n=== 4. once per band, but bands still escalate ===")
sid = "TEST-gate"
clean(sid)
p1, p3 = transcript("g1", 310_000), transcript("g3", 450_000)
r = [fire(p1, sid) for _ in range(3)]
check("band 1 fires once", "Nothing to do yet" in r[0] and r[1] == "SILENT" and r[2] == "SILENT", r)
check("band 3 still escalates", "the deepest band" in fire(p3, sid), "")
check("no downgrade re-fire", fire(p1, sid) == "SILENT", "")
clean(sid)

print("\n=== 5. never blocks, never emits junk ===")
empty = os.path.join(TMP, "empty.jsonl")
open(empty, "w").write('{"type":"user","message":{"role":"user"}}\n')
for name, payload, raw in [
    ("missing transcript_path", {"session_id": "x", "prompt": "y"}, None),
    ("nonexistent file", {"transcript_path": "/nope/none.jsonl", "session_id": "x"}, None),
    ("empty json object", {}, None),
    ("transcript with no usage", {"transcript_path": empty, "session_id": "TEST-nu"}, None),
    ("malformed stdin", None, "this is not json"),
    ("empty stdin", None, ""),
]:
    out, err, rc = run(payload, raw)
    check(name, rc == 0 and out == "", f"rc={rc} out={out[:60]} err={err[:60]}")

print("\n=== 6. output shape is a non-blocking UserPromptSubmit context injection ===")
sid = "TEST-shape"
clean(sid)
out, _, _ = run({"transcript_path": transcript("shape", 420_000), "session_id": sid, "prompt": "x"})
try:
    j = json.loads(out)
    check("valid JSON", True)
    check("hookEventName is UserPromptSubmit", j["hookSpecificOutput"]["hookEventName"] == "UserPromptSubmit")
    check("carries no decision/block key", "decision" not in j, list(j.keys()))
    txt = j["hookSpecificOutput"]["additionalContext"]
    check("states the measured depth", "k tokens" in txt, txt[:90])
except Exception as e:
    check("valid JSON", False, e)
clean(sid)

print("\n=== 7. the hook counts and does not prescribe ===")
# The header says: "this hook counts, states the number, and stops there."
# Bands 2 and 3 did not. They told the assistant who decides a handoff, which
# `skills/conventions/references/autonomy-conventions.md` already owns and answers differently inside an unattended
# run -- there the handoff is a mandated step, not the user's call. Measured
# 2026-08-17: band-3's wording came back as a near-verbatim translation in six
# real sessions, one of which declined to launch a remaining gate in order to ask.
#
# Asserting on the emitted message, not on a helper: a test that pinned band
# numbers would stay green against a re-introduced prescription. The previous
# version of this file asserted the prescription was PRESENT, which is why it
# shipped.
PRESCRIPTIONS = [
    "do not hand off on your own",
    "the decision is theirs",
    "let them decide",
    "offer to draft",
    "mention this to the user",
    "tell the user",
]
for band_name, depth in [("band 2 (350k)", 360_000), ("band 3 (400k)", 420_000)]:
    sid = f"TEST-noprescribe-{depth}"
    clean(sid)
    out, _, _ = run({"transcript_path": transcript(f"np{depth}", depth),
                     "session_id": sid, "prompt": "x"})
    try:
        txt = json.loads(out)["hookSpecificOutput"]["additionalContext"].lower()
    except Exception as e:
        check(f"{band_name} emits parseable context", False, e)
        clean(sid)
        continue
    found = [p for p in PRESCRIPTIONS if p in txt]
    check(f"{band_name} prescribes no handoff decision", not found, found)
    check(f"{band_name} still reports the number", "k tokens" in txt, txt[:70])
    clean(sid)

print("\n=== 8. API-error entries and a torn last line do not void the depth (BL-295) ===")
# Claude Code appends an assistant entry on every API error: isApiErrorMessage true,
# model "<synthetic>", usage all zeros. While the user is throttled that is the LAST
# entry, so "last assistant usage" read 0 and no band fired -- during the minutes a
# handoff nudge matters most. Mirrors claude-statusline's select(.d > 0), which
# CLAUDE.md there requires both readers to agree on.
ZERO = {"input_tokens": 0, "cache_read_input_tokens": 0, "cache_creation_input_tokens": 0, "output_tokens": 0}
sid = "TEST-apierr"
clean(sid)
path = transcript("apierr", 420_000)
with open(path, "a") as f:
    f.write(json.dumps({"type": "assistant", "isApiErrorMessage": True, "message": {
        "role": "assistant", "model": "<synthetic>", "usage": ZERO,
        "content": [{"type": "text", "text": "API Error: 429"}]}}) + "\n")
got = fire(path, sid)
check("API-error entry after a 320k turn still fires band 3", "the deepest band" in got, got)
clean(sid)

sid = "TEST-torn"
clean(sid)
path = transcript("torn", 420_000)
with open(path, "a") as f:
    f.write('{"type":"assistant","message":{"usage":{"input_tok')   # no newline: mid-write
got = fire(path, sid)
check("partially written last line is skipped, not fatal", "the deepest band" in got, got)
clean(sid)

print("\n=== 9. state follows CLAUDE_CONFIG_DIR, never a hard-coded ~/.claude ===")
# A session started with CLAUDE_CONFIG_DIR=~/.claude-work wrote its band markers into the
# personal ~/.claude (fired 10 times at work). Surrounding whitespace is trimmed (BL-892).
# A leading ~ or ~/ is the home directory; unset, empty, relative or ~user (~root: it
# exists on every POSIX host) means $HOME/.claude, never a tree under the cwd.
for label, cfg_value, where in [("set", os.path.join(TMP, "cfg"), os.path.join(TMP, "cfg", "tmp")),
                                ("padded", " %s \t" % os.path.join(TMP, "cfg-padded"),
                                 os.path.join(TMP, "cfg-padded", "tmp")),
                                ("tilde-user", "~root/x",
                                 os.path.join(TMP, "h-tilde-user", ".claude", "tmp")),
                                # Only ASCII whitespace is trimmed, as in the Python hooks: a
                                # UTF-8 [:space:] also matched U+00A0, so the shell read
                                # <TMP>/cfg-nbsp where the Python hooks fell back.
                                ("nbsp", "\u00a0" + os.path.join(TMP, "cfg-nbsp"),
                                 os.path.join(TMP, "h-nbsp", ".claude", "tmp")),
                                ("empty", "", os.path.join(TMP, "h-empty", ".claude", "tmp")),
                                ("tilde", "~/x", os.path.join(TMP, "h-tilde", "x", "tmp")),
                                ("relative", "rel", os.path.join(TMP, "h-relative", ".claude", "tmp"))]:
    h = os.path.join(TMP, "h-" + label)
    env = dict(ENV, HOME=h, CLAUDE_CONFIG_DIR=cfg_value, LC_ALL="en_US.UTF-8")
    CWD = os.path.join(TMP, "cwd-" + label)
    os.makedirs(CWD)
    subprocess.run(["/bin/sh", HOOK], input=json.dumps({
        "transcript_path": transcript("cfg-" + label, 420_000), "session_id": "TEST-cfg",
        "prompt": "x"}), capture_output=True, text=True, env=env, cwd=CWD, timeout=30)
    check(f"CLAUDE_CONFIG_DIR {label}: band marker under {os.path.relpath(where, TMP)}",
          os.path.isfile(os.path.join(where, "ctx-band-TEST-cfg")),
          f"$HOME/.claude exists={os.path.exists(os.path.join(h, '.claude'))}")
    check(f"CLAUDE_CONFIG_DIR {label}: nothing created in the cwd", os.listdir(CWD) == [], os.listdir(CWD))
    if label in ("set", "padded", "tilde"):
        check(f"CLAUDE_CONFIG_DIR {label}: nothing written under $HOME/.claude",
              not os.path.exists(os.path.join(h, ".claude")))

print("\n=== 10. AIDEX_DEPTH_NUDGE=off silences one session, and only that exact value ===")
for value, silent in [("off", True), ("OFF", False), ("off ", False), ("", False), ("on", False), ("0", False)]:
    sid = "TEST-switch-" + (value.replace(" ", "_") or "empty")
    clean(sid)
    out, err, rc = run({"transcript_path": transcript("switch", 420_000), "session_id": sid,
                        "prompt": "x"}, env=dict(ENV, AIDEX_DEPTH_NUDGE=value))
    check(f"AIDEX_DEPTH_NUDGE={value!r} is {'silent' if silent else 'heard'}",
          rc == 0 and not err and (out == "" if silent else "the deepest band" in out), (rc, out, err))
    # Silent means nothing announced: a marker would mute the band if the switch came off.
    check(f"AIDEX_DEPTH_NUDGE={value!r}: band marker {'absent' if silent else 'written'}",
          os.path.exists(os.path.join(STATE, "ctx-band-" + sid)) != silent)

shutil.rmtree(TMP, ignore_errors=True)

print("\n" + ("ALL PASS" if not fails else f"{len(fails)} FAILURES: {fails}"))
sys.exit(1 if fails else 0)
