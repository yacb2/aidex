#!/usr/bin/env python3
"""PreToolUse/Bash: refuse sleep-polling and empty wait loops inside subagents.

Claude Code also runs this Bash-matched hook for Monitor, which is notification-based and so is
let through. The payload does not say so: it reads `"tool_name": "Bash"` with only `command` and
`description` in `tool_input` (measured 2026-12-11; BL-907 assumed tool_name "Monitor"). Only the
subagent's own transcript tells them apart: a command the guard would deny is let through when the
transcript records its `tool_use_id` as a Monitor call. That line is written 0.3-0.6 s after
PreToolUse starts (measured 2026-12-11), so on the deny path only the guard waits up to WAIT (3 s)
for it; a transcript or id that does not show up in time is judged as Bash.

A delegate that runs `until ...; do sleep N; done` (or the `while`/`for` form) sits on the Bash
timeout and reads as a hung run; most mid-run stalls of delegates come from the delegate
blocked on its own Bash call. The guard denies such a command when the call comes from a
subagent (the payload carries `agent_id`). The main session is never touched.

It also denies a `while`/`until` loop whose body runs nothing but `:`, `true` or `wait` (an empty
body included): `until grep -q X out; do :; done` spins a CPU core until the condition holds and
one stayed alive for about 20 h (BL-942). `for` loops, a `while` whose condition starts with `read` (it ends at EOF) and any body with a real
command, an assignment included, stay allowed.

It also denies `tail` in command position with a follow option (`-f`, `-F`, `--follow`, a short
cluster such as `-fn5`), unless a `timeout` wrapper runs it; `--pid` does not count. `stdbuf`, `sudo`
and `xargs` run it as `nohup` does.
In `tail -f X | grep -m1 P` grep exits on its match, but tail gets no SIGPIPE until it writes again,
so the pipeline never ends (BL-942).

The command is split into words and separators by one linear regex and walked token by
token: `sleep` counts only in command position inside a loop condition or body, and `tail` only in
command position, so `sleep`, `tail -f` or a
loop keyword inside an argument, a quoted string or a comment does not. The script of
`bash -c '...'` is walked too, past shell options and their values (`-o pipefail`, `+e`).
Known limits: heredoc bodies are read as shell, so prose in a heredoc that names `tail -f` is denied
too (write such prose with the Write tool); a `timeout` in front of `bash -c` does not carry into
the script, so `timeout 60 bash -c 'tail -f x | grep -m1 y'` is denied though bounded (0 of 20765
subagent commands in the BL-966 corpus; the script can background tail past the timeout, and
`--foreground` spares its children); a command with an unbalanced quote or an
unknown character (such as a non-breaking space outside quotes) is allowed.
"""
import json, os, re, sys, time

WAIT = 3  # seconds the deny path waits for the Monitor tool_use line to land in the transcript
PAUSE = 0.05  # seconds between reads of the transcript while waiting

LOOPS = {"for", "while", "until"}
NOOPS = {":", "true", "wait"}
KEYWORDS = {"do", "then", "else", "elif", "if", "fi", "{", "}", "!", "while", "until"}
SHELLS = {"bash", "sh", "zsh"}
SHELL_VALUE_OPTS = {"--rcfile", "--init-file", "--emulate"}
# Short options that take a value, per shell: (letters, value attaches to the word; then one letter).
# bash/sh: each o and O takes the next word wherever it sits (`-oe NAME`, `-oO A B`).
# zsh: -O is CORRECT_ALL, and the first o takes the next word only when it ends the word;
# otherwise the rest of the word is its value (`-oerrexit`, `-eopipefail`, `-oposixargzero`).
SHORT_VALUE_OPTS = {"bash": ("oO", False), "sh": ("oO", False), "zsh": ("o", True)}
ASSIGN = re.compile(r"[A-Za-z_]\w*=")
WRAP_ARG = re.compile(r"-.*|\d+(\.\d+)?[smhd]?")
# Commands that run the next word as a command, each with the options that take the next word as a
# value (`timeout -s KILL`, `sudo -u postgres`, `xargs -I {}`); any other option is skipped alone.
_OLD_VALUE_OPTS = {"-s", "-k", "-n", "-u", "-C", "--signal", "--kill-after"}
WRAP_VALUE_OPTS = {
    **dict.fromkeys(("timeout", "nice", "env", "command", "exec", "nohup"), _OLD_VALUE_OPTS),
    "time": _OLD_VALUE_OPTS | {"-o"},
    "stdbuf": {"-i", "-o", "-e"},
    "sudo": {"-u", "-g", "-h", "-p", "-C", "-D", "-r", "-t", "-U"},
    "xargs": {"-d", "-a", "-E", "-I", "-J", "-L", "-n", "-P", "-R", "-s", "-S"},
}
# Separator runs, blanks (a backslash-newline is one), a comment (a `#` that starts a word),
# a word made of quoted runs, escapes and plain characters, or a stray quote. Each alternative starts on its own
# characters, so the scan never backtracks across tokens: linear.
TOKEN = re.compile(
    r"(?P<sep>[;&|()<>\n`]+)|(?:[ \t\r\f\v]|\\\n)+|#[^\n]*"
    r"|(?P<word>(?:'[^']*'|\"(?:\\.|[^\"\\])*\"|\\[^\n]|[^\s;&|()<>`'\"\\])+)|(?P<bad>.)",
    re.S,
)
UNQUOTE = re.compile(r"""'([^']*)'|"((?:\\.|[^"\\])*)"|\\(.)""", re.S)

REASON = (
    "Sleep loops are refused in subagents, even a short, bounded one, and so is an empty wait loop "
    "(`until ...; do :; done`), which spins a CPU core, and so is `tail -f` without `timeout` in "
    "front (macOS has no `timeout`), which never exits, not even after `grep -m1` has matched: a delegate waiting inside "
    "its own Bash call sits on the timeout and reads as hung. Never poll. Wait on the command that "
    "writes a file, not on the file, or read the file once for its closing line. Run a long command once "
    "in the foreground, with the Bash tool's timeout parameter raised toward its maximum; if the "
    "result says the command is running in the background, follow that result's own instruction "
    "on whether to wait for its notification. To wait for anything other than a command you "
    "started, use the Monitor tool, if your tool list has it; otherwise check once and report "
    "what you found instead of waiting. "
    "Run only the tests the brief names or the ones your change affects."
)


def tokens(cmd):
    """(is_separator, raw text) pairs, or None when a quote is left open."""
    out = []
    for m in TOKEN.finditer(cmd):
        if m.lastgroup == "bad":
            return None
        if m.lastgroup:
            out.append((m.lastgroup == "sep", m.group()))
    return out


def unquote(word):
    def part(m):
        single, double, escaped = m.groups()
        if single is not None:
            return single
        if double is not None:
            return re.sub(r'\\([\\"$`])', r"\1", double)
        return escaped
    return UNQUOTE.sub(part, word)


def follows(args):
    """True when the words up to the next separator hold a tail follow option: `--follow`,
    `--follow=...` or a short cluster with f or F (`-f`, `-F`, `-fn5`, `-qf`, the obsolete `-5f`).
    `--pid` does not bound it: tail then waits on a process the delegate did not start (BL-966)."""
    for sep, t in args:
        if sep:
            return False
        w = unquote(t)
        if w == "--follow" or w.startswith("--follow=") or (w[:1] == "-" and w[1:2] != "-" and ("f" in w or "F" in w)):
            return True
    return False


def polls(cmd, in_loop=False):
    """True when `sleep` runs in command position inside a loop condition or body, or when a
    `while`/`until` body runs only no-ops (`:`, `true`, `wait`), or when `tail` follows a file with no
    `timeout` wrapper in front of it."""
    toks = tokens(cmd)
    if toks is None:
        return False
    loops, header, cmd_pos, wrapped, skip_word = [], False, True, "", False  # loops: [word, in body, ran a command, condition starts with read]
    timed = False  # a `timeout` wrapper runs the current simple command
    cond_first = False  # the next command word is the first of a new while condition
    for i, (sep, t) in enumerate(toks):
        if header:  # `for` header words are not commands; it ends at `do`
            header = t != "do"
            if not header:
                loops[-1][1] = True
        elif sep:
            skip_word = "<" in t or ">" in t  # a redirect takes the next word as a filename
            if not skip_word:
                cmd_pos, wrapped, timed = True, "", False
        elif skip_word:
            skip_word = False
        elif wrapped and t in WRAP_VALUE_OPTS[wrapped]:  # `timeout -s KILL`: the value is not the command
            skip_word = True
        elif cmd_pos and ASSIGN.match(t):  # an assignment is a real statement of the body
            for lp in loops:
                lp[2] |= lp[1]
        elif not cmd_pos or (wrapped and WRAP_ARG.fullmatch(t)):
            continue
        elif t in KEYWORDS or t in LOOPS:
            if t in LOOPS:
                for lp in loops:  # a nested loop is a command of the enclosing body
                    lp[2] |= lp[1]
                loops.append([t, False, False, False])
                cond_first = t == "while"
            elif t == "do" and loops:
                loops[-1][1], cond_first = True, False
            elif t == "!":  # `while ! read` waits for input: it spins like `until read`
                cond_first = False
            header = t == "for"
        elif t == "done":
            cmd_pos = False
            if loops:
                word, in_body, ran, reads = loops.pop()
                if word != "for" and in_body and not ran and not reads:  # no `do` seen: not a shell loop (heredoc prose)
                    return True
        else:
            base = unquote(t).rsplit("/", 1)[-1]
            if cond_first:  # `while read ...` ends at EOF, so a no-op body does not spin
                loops[-1][3], cond_first = base == "read", False
            if base not in NOOPS:
                for lp in loops:
                    lp[2] |= lp[1]
            if base == "sleep" and (loops or in_loop):
                return True
            if base == "tail" and not timed and follows(toks[i + 1:]):
                return True
            if base in SHELLS:  # walk the script of `bash -c`, `sh -lc`, `bash -o pipefail -c`, ...
                j, has_c = i + 1, False
                while j < len(toks) and toks[j][1][0] in "-+":  # separators never start with - or +
                    opt = toks[j][1]
                    short = not opt.startswith("--")
                    has_c |= short and "c" in opt
                    letters, attached = SHORT_VALUE_OPTS[base]
                    if attached:
                        values = opt.find(letters) == len(opt) - 1
                    else:
                        values = sum(opt.count(x) for x in letters)
                    j += 1 + (values if short else opt in SHELL_VALUE_OPTS)
                if has_c and j < len(toks) and polls(unquote(toks[j][1]), in_loop or bool(loops)):
                    return True
            wrapped = base if base in WRAP_VALUE_OPTS else ""
            cmd_pos = bool(wrapped)
            timed |= base == "timeout"
    return False


def monitor_call(data):
    """True when the subagent's own transcript records this tool_use_id as a Monitor call. The line
    lands 0.3-0.6 s after PreToolUse starts (measured 2026-12-11), so the file is read line by line
    and, at its end, re-read for new bytes every PAUSE seconds up to WAIT; a line without its newline
    is incomplete and kept until the rest arrives. The first tool_use with that id decides. A file or
    id that does not show up in time, or anything unreadable or malformed, is False: judged as Bash."""
    try:
        use = data["tool_use_id"]
        path = data["transcript_path"].removesuffix(".jsonl") + f"/subagents/agent-{data['agent_id']}.jsonl"
        end = time.monotonic() + WAIT
        while not os.path.exists(path):
            if time.monotonic() >= end:
                return False
            time.sleep(PAUSE)
        with open(path, "rb") as f:
            line = b""
            while True:
                chunk = f.readline()
                if not chunk:
                    if time.monotonic() >= end:
                        return False
                    time.sleep(PAUSE)
                    continue
                line += chunk
                if not line.endswith(b"\n"):
                    continue
                if use.encode() in line:
                    for block in json.loads(line)["message"]["content"]:
                        if block.get("id") == use:
                            return block.get("name") == "Monitor"
                line = b""
    except Exception:
        pass
    return False


def decide(data):
    if not data.get("agent_id") or data.get("tool_name", "Bash") != "Bash":
        return None
    if polls(data.get("tool_input", {}).get("command", "")) and not monitor_call(data):
        return REASON
    return None


if __name__ == "__main__":
    reason = decide(json.load(sys.stdin))
    if reason:
        print(json.dumps({"hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": reason,
        }}))
