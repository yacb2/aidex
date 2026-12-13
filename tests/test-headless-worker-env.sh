#!/usr/bin/env bash
# test-headless-worker-env.sh — every script that launches a headless `claude -p`
# session marks it as an automated worker with ENGLISH_TUTOR_WORKER=1.
#
# WHY THIS EXISTS. Tools that read session transcripts to learn from what the owner
# typed (a language-review queue, for one) cannot tell a scripted eval or bench prompt
# from a human one. Over 100 bench prompts reached such a queue in one week. The marker
# is the contract those tools filter on, so a new launcher that forgets it leaks again.
#
# Layer: a static census over the repo, the lowest layer that sees a launcher.
# A launcher is a non-comment line in a .sh/.py/.mjs script that runs `claude -p`
# (shell) or `[CLAUDE, "-p"` / `["claude", "-p"` (Python). docs/retired is out of scope.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
LAUNCH='(^|[;&|(`$ ]|\$TO )claude -p |\[(CLAUDE|"claude"), *"-p"'
fails=0 found=0

# Pattern self-check: a launch line must match, a mention must not.
printf '%s\n' '  ( cd "$FIX" && $TO claude -p "$p" \' 'r = subprocess.run([CLAUDE, "-p", cmd])' \
  | grep -cE "$LAUNCH" | grep -x 2 >/dev/null || { echo "  FAIL  launch pattern misses a known launch shape"; exit 1; }
printf '%s\n' '# runs claude -p in the project' 'tool claude-p-like x' \
  | grep -E "$LAUNCH" | grep -vE '^\s*#' | grep . >/dev/null && { echo "  FAIL  launch pattern matches a non-launch line"; exit 1; }

while IFS= read -r f; do
  [ -n "$f" ] || continue
  # keep only files where a launch line is code, not a comment or an echoed message
  grep -E "$LAUNCH" "$f" | grep -vE '^\s*#' | grep -vE '^\s*(echo|fail|need|\[\[)' | grep . >/dev/null || continue
  found=$((found+1))
  if grep -qE 'ENGLISH_TUTOR_WORKER(=|"?\]? *= *"|": *")1' "$f"; then
    echo "  PASS  ${f#"$ROOT"/} marks its headless sessions"
  else
    echo "  FAIL  ${f#"$ROOT"/} launches claude -p without ENGLISH_TUTOR_WORKER=1"
    fails=$((fails+1))
  fi
done < <(grep -rlE --include='*.sh' --include='*.py' --include='*.mjs' "$LAUNCH" \
           "$ROOT/skills" "$ROOT/tests" "$ROOT/hooks" 2>/dev/null \
         | grep -v '/docs/retired/' | grep -v '/test-headless-worker-env.sh$')

[ "$found" -ge 3 ] || { echo "  FAIL  census found only $found launchers (3 known): the pattern went blind"; fails=$((fails+1)); }
[ "$fails" -eq 0 ] && { echo "OK — headless-worker-env: $found launchers, all marked"; exit 0; }
echo "FAILED — headless-worker-env: $fails of $found"; exit 1
