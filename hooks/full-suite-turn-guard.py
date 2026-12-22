#!/usr/bin/env python3
"""PreToolUse/Bash: refuse a FULL test suite started outside the machine's single turn.

A full suite is a test runner call (pytest, vitest run, jest, a package's `test` script,
test-e2e.sh) that names no path or filter. The refusal gives the line to run instead, through
`bin/full-suite`. One change's tests, watch mode and anything not recognised pass, and so does any
internal error: a missed suite costs less than a blocked command.
"""
import json, os, re, shlex, sys

FULL_SUITE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "bin", "full-suite")

VALUE_FLAGS = {"-n", "--dist", "-p", "-m", "-o", "-c", "--reporter", "--maxWorkers", "--config", "--project",
               "--projects", "--tb", "--ds", "--maxfail", "--root", "--dir", "-w", "--workers", "-W"}
NARROW_FLAGS = ("-k", "-t", "--testNamePattern", "--changed", "--related", "--findRelatedTests", "--lf", "--last-failed",
                "--collect-only", "--co", "--listTests", "--showConfig", "--markers", "--fixtures", "--help", "-h", "--version", "--shard", "--ui", "--deselect",
                "--config", "--root", "--rootdir")   # another config or root is not the project's suite
# `pnpm add -D jest`, `uv add pytest`, `pip install pytest`, `which pytest`: the runner is only a name there
PACKAGE_VERBS = {"add", "install", "i", "remove", "uninstall", "rm", "update", "upgrade", "up", "show", "info", "view", "why",
                 "ls", "list", "outdated", "which", "echo"}
E2E_MODES = {"--stop", "--up", "--setup-template", "--help", "-h", "--demo", "--ui", "--headed"}


def positional(args):
    out, skip = [], False
    for a in args:
        if skip:
            skip = False
        elif a in VALUE_FLAGS:
            skip = True
        elif re.fullmatch(r"\d*(>|<|>>|>&|&>).*", a):
            skip = a[-1] in "<>"
        elif not a.startswith("-"):
            out.append(a)
    return out


def narrow(args):
    return any(a == f or a.startswith(f + "=") for a in args for f in NARROW_FLAGS)


def is_full_suite(words):
    """words: one simple command. True when it is a whole suite outside the turn."""
    while words and re.fullmatch(r"[A-Za-z_]\w*=.*", words[0]):
        words = words[1:]
    if not words or any(w.endswith("full-suite") or w.endswith("full-suite.lock") for w in words[:6]):
        return False
    head = words[0].rsplit("/", 1)[-1]
    if head == "test-e2e.sh" or (head in ("bash", "sh") and len(words) > 1 and words[1].endswith("test-e2e.sh")):
        args = words[1:] if head == "test-e2e.sh" else words[2:]
        return not (set(args) & E2E_MODES) and not positional(args) and not narrow(args)
    if head not in ("pnpm", "npm", "npx", "yarn", "docker", "docker-compose", "vitest", "jest", "pytest", "python",
                    "python3", "uv", "poetry", "env", "time", "rtk", "nice", "timeout", "nohup"):
        return False
    for i, w in enumerate(words):
        name = w.rsplit("/", 1)[-1]
        if w in PACKAGE_VERBS:
            return False
        if name in ("pytest", "vitest", "jest"):
            args = words[i + 1:]
            if name == "vitest":
                if args[:1] != ["run"]:
                    return False   # watch mode, related, list, --version
                args = args[1:]
            return not positional(args) and not narrow(args)
        if name in ("test", "test:unit") and {"pnpm", "npm", "yarn"} & set(words[:i]):
            args = [a for a in words[i + 1:] if a != "--"]
            return not positional(args) and not narrow(args)
    return False


def segments(cmd):
    cmd = re.sub(r"<<-?\s*(['\"]?)(\w+)\1.*?\n\s*\2\b", "", cmd, flags=re.S)   # heredoc bodies are data
    lex = shlex.shlex(cmd.replace("\n", " ; "), posix=True, punctuation_chars="();|&")
    lex.whitespace_split = True
    lex.commenters = ""
    seg = []
    for tok in lex:
        if tok and set(tok) <= set("();|&"):
            yield seg
            seg = []
        else:
            seg.append(tok)
    yield seg


def offending(cmd):
    if "full-suite.lock" in cmd:
        return None
    for s in segments(cmd):
        if s[:1] in (["bash"], ["sh"], ["zsh"]) and "-c" in s and s.index("-c") + 1 < len(s):
            hit = offending(s[s.index("-c") + 1])
            if hit:
                return hit
        if is_full_suite(s):
            return s
    return None


def suggestion(words):
    """The same command through full-suite: assignments stay in front, the redirection is dropped."""
    n = next(i for i, w in enumerate(words) if not re.fullmatch(r"[A-Za-z_]\w*=.*", w, re.S))
    words = [f"'{w}'" if re.search(r"\s", w) else w for w in words]
    end = next((i for i, w in enumerate(words) if re.match(r"\d*>", w)), len(words))
    return " ".join(words[:n] + ["full-suite"] + words[n:end])


def main():
    try:
        words = offending(json.load(sys.stdin)["tool_input"]["command"])
        if not words:
            return
        reason = (f"This is a full test suite outside the machine's single turn. Run it as `{suggestion(words)}` in the "
                  "background (it waits for the turn), or name the tests of what you changed. "
                  f"If `full-suite` is not found, call it by its path: {FULL_SUITE}")
    except Exception:
        return
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "deny",
                                             "permissionDecisionReason": reason}}))


if __name__ == "__main__":
    main()
