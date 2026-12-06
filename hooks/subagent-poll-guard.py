#!/usr/bin/env python3
"""PreToolUse/Bash: refuse sleep-polling and empty wait loops inside subagents.

Claude Code also runs this Bash-matched hook for Monitor, whose payload carries a command
too; Monitor is notification-based, so any tool_name other than Bash is let through (BL-907).

A delegate that runs `until ...; do sleep N; done` (or the `while`/`for` form) sits on the Bash
timeout and reads as a hung run; most mid-run stalls of delegates come from the delegate
blocked on its own Bash call. The guard denies such a command when the call comes from a
subagent (the payload carries `agent_id`). The main session is never touched.

It also denies a `while`/`until` loop whose body runs nothing but `:`, `true` or `wait` (an empty
body included): `until grep -q X out; do :; done` spins a CPU core until the condition holds and
one stayed alive for about 20 h (BL-942). `for` loops, a `while` whose condition starts with `read` (it ends at EOF) and any body with a real
command, an assignment included, stay allowed.

The command is split into words and separators by one linear regex and walked token by
token: `sleep` counts only in command position inside a loop condition or body, so `sleep` or a
loop keyword inside an argument, a quoted string or a comment does not. The script of
`bash -c '...'` is walked too, past shell options and their values (`-o pipefail`, `+e`).
Known limits: heredoc bodies are read as shell; a command with an unbalanced quote or an
unknown character (such as a non-breaking space outside quotes) is allowed.
"""
import json, re, sys

LOOPS = {"for", "while", "until"}
NOOPS = {":", "true", "wait"}
KEYWORDS = {"do", "then", "else", "elif", "if", "fi", "{", "}", "!", "while", "until"}
WRAPPERS = {"timeout", "nice", "env", "command", "exec", "nohup", "time"}
SHELLS = {"bash", "sh", "zsh"}
SHELL_VALUE_OPTS = {"--rcfile", "--init-file", "--emulate"}
# Short options that take a value, per shell: (letters, value attaches to the word; then one letter).
# bash/sh: each o and O takes the next word wherever it sits (`-oe NAME`, `-oO A B`).
# zsh: -O is CORRECT_ALL, and the first o takes the next word only when it ends the word;
# otherwise the rest of the word is its value (`-oerrexit`, `-eopipefail`, `-oposixargzero`).
SHORT_VALUE_OPTS = {"bash": ("oO", False), "sh": ("oO", False), "zsh": ("o", True)}
ASSIGN = re.compile(r"[A-Za-z_]\w*=")
WRAP_ARG = re.compile(r"-.*|\d+(\.\d+)?[smhd]?")
WRAP_VALUE_OPTS = {"-s", "-k", "-n", "-u", "-C", "--signal", "--kill-after"}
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
    "(`until ...; do :; done`), which spins a CPU core: a delegate waiting inside "
    "its own Bash call sits on the timeout and reads as hung. Never poll. Run a long command once "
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


def polls(cmd, in_loop=False):
    """True when `sleep` runs in command position inside a loop condition or body, or when a
    `while`/`until` body runs only no-ops (`:`, `true`, `wait`)."""
    toks = tokens(cmd)
    if toks is None:
        return False
    loops, header, cmd_pos, wrapped, skip_word = [], False, True, False, False  # loops: [word, in body, ran a command, condition starts with read]
    cond_first = False  # the next command word is the first of a new while condition
    for i, (sep, t) in enumerate(toks):
        if header:  # `for` header words are not commands; it ends at `do`
            header = t != "do"
            if not header:
                loops[-1][1] = True
        elif sep:
            skip_word = "<" in t or ">" in t  # a redirect takes the next word as a filename
            if not skip_word:
                cmd_pos, wrapped = True, False
        elif skip_word:
            skip_word = False
        elif wrapped and t in WRAP_VALUE_OPTS:  # `timeout -s KILL`: the value is not the command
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
            wrapped = cmd_pos = base in WRAPPERS
    return False


def decide(data):
    if not data.get("agent_id") or data.get("tool_name", "Bash") != "Bash":
        return None
    if polls(data.get("tool_input", {}).get("command", "")):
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
