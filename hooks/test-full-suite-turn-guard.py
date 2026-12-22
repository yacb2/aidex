#!/usr/bin/env python3
"""Tests for full-suite-turn-guard.py. Run: python3 hooks/test-full-suite-turn-guard.py
One table through the script: the command, then the line the refusal must offer (None = allowed)."""
import json, os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

HOOK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "full-suite-turn-guard.py")
ROWS = [
    # refused: a runner with no path or filter
    ("cd frontend && pnpm test --reporter=dot", "full-suite pnpm test --reporter=dot"),
    ("pnpm exec vitest run 2>&1 | tail -20", "full-suite pnpm exec vitest run"),
    ("npm run test:unit", "full-suite npm run test:unit"),
    ("npx jest --ci", "full-suite npx jest --ci"),
    ("nohup pnpm test &", "full-suite nohup pnpm test"),
    ("time pnpm --filter web test", "full-suite time pnpm --filter web test"),
    ("docker compose exec -T backend pytest -n 8 --dist loadscope -q",
     "full-suite docker compose exec -T backend pytest -n 8 --dist loadscope -q"),
    ("docker compose run --rm backend pytest -q > out.log", "full-suite docker compose run --rm backend pytest -q"),
    ("uv run pytest -W error", "full-suite uv run pytest -W error"),
    ("python -m pytest", "full-suite python -m pytest"),
    ("pytest -m 'not slow'", "full-suite pytest -m 'not slow'"),
    ("VITEST_MAX_WORKERS=2 pnpm vitest run", "VITEST_MAX_WORKERS=2 full-suite pnpm vitest run"),
    ("bash -c 'cd frontend && pnpm test'", "full-suite pnpm test"),
    ("./test-e2e.sh", "full-suite ./test-e2e.sh"),
    ("bash test-e2e.sh", "full-suite bash test-e2e.sh"),
    ("full-suite pnpm lint && pnpm test", "full-suite pnpm test"),
    # allowed: already in the turn
    ("full-suite pnpm test", None),
    ("cd frontend && VITEST_MAX_WORKERS=2 full-suite pnpm vitest run", None),
    ("full-suite bash -c 'cd frontend && pnpm test'", None),
    ("/x/aidex/1.0.0/bin/full-suite pnpm test", None),
    # the plain lockf form of a session that has no full-suite yet
    ('VITEST_MAX_WORKERS=6 /usr/bin/lockf -k "$HOME/.cache/full-suite.lock" pnpm test --reporter=dot', None),
    ("cd backend && lockf -k ~/.cache/full-suite.lock docker compose exec -T backend pytest -n 6 -q", None),
    ("/usr/bin/lockf -k $HOME/.cache/full-suite.lock bash -c 'cd frontend && pnpm test' > out.log 2>&1", None),
    ('L="$HOME/.cache/full-suite.lock"; lockf -k "$L" pnpm test', None),
    # allowed: the tests of one change, or no run at all
    ("pnpm test src/lib", None), ("pnpm test -- src/lib", None), ("pnpm vitest run src/a.test.ts", None),
    ("docker compose exec -T backend pytest apps/users -q", None), ("pytest -k name", None),
    ("pnpm vitest run --changed", None), ("pnpm vitest", None),
    ("npx vitest run --config $S/vitest.config.mts --maxWorkers=2", None), ("pnpm vitest --version", None),
    ("npx jest --listTests", None), ("pytest --collect-only -q", None),
    ("./test-e2e.sh tests/e2e/a.spec.ts", None), ("./test-e2e.sh --stop", None),
    ("./test-e2e.sh --setup-template > $S/t.log 2>&1", None),
    # allowed: the runner is only a word there
    ("grep -rn 'pnpm test' .", None), ("echo pytest", None), ("git commit -m 'run pnpm test'", None),
    ("cat <<'EOF' > x\npnpm test\nEOF", None), ("pip install pytest", None), ("pnpm add -D jest", None),
    ("uv add --dev pytest", None), ("docker compose exec backend pip install pytest", None),
    ("docker compose exec backend which pytest", None), ("npm ls jest", None),
    # allowed: nothing to judge
    ("", None), ("echo 'unbalanced", None), (None, None),
]


def run(row):
    command, want = row
    payload = "not json" if command is None else json.dumps({"tool_input": {"command": command}})
    p = subprocess.run([sys.executable, HOOK], input=payload, capture_output=True, text=True)
    if p.returncode or p.stderr:
        return f"rc={p.returncode} {p.stderr}"
    if want is None:
        return p.stdout and f"refused: {p.stdout}"
    if not p.stdout:
        return "allowed"
    out = json.loads(p.stdout)["hookSpecificOutput"]
    if out["permissionDecision"] != "deny" or f"`{want}`" not in out["permissionDecisionReason"]:
        return p.stdout
    path = out["permissionDecisionReason"].rsplit(": ", 1)[-1]   # the way out when the command is not on PATH
    return None if os.access(path, os.X_OK) else f"no runnable full-suite at {path}"


with ThreadPoolExecutor(2) as pool:
    bad = [(row[0], why) for row, why in zip(ROWS, pool.map(run, ROWS)) if why]
for command, why in bad:
    print(f"FAIL {command!r}: {why}")
print(f"{len(ROWS) - len(bad)}/{len(ROWS)} passed")
sys.exit(1 if bad else 0)
