#!/usr/bin/env bash
# SessionStart hook (matcher: startup) — tell the session, and the owner, when a primary
# checkout of its project sits on a branch other than the default (BL-1004): a session
# that starts there commits onto that branch without noticing (one frontend stayed on a
# sketch branch for five weeks while later sessions committed real work onto it).
# The judgement is skills/worktree/scripts/primary-branch-check.sh, run from the stdin cwd
# (its project root, as the worktree skill resolves it). Reports only; fails open and
# silent: no cwd, no project, nothing found -> exit 0 with no output.
PLUGIN="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cwd="$(python3 -c 'import json,sys; print(json.load(sys.stdin).get("cwd") or "")' 2>/dev/null)"
[ -n "$cwd" ] && cd "$cwd" 2>/dev/null || exit 0
out="$(bash "$PLUGIN/skills/worktree/scripts/primary-branch-check.sh" 2>/dev/null)"
[ -n "$out" ] || exit 0
python3 - "$out" <<'PY' 2>/dev/null
import json, sys
m = ("Branch check: " + sys.argv[1].replace("\n", " ") +
     " Before committing there, confirm the branch is meant, or move the work to a worktree (/aidex:worktree).")
print(json.dumps({"systemMessage": m,
                  "hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": m}}))
PY
exit 0
