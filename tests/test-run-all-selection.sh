#!/usr/bin/env bash
# test-run-all-selection.sh — `tests/run-all.sh <test>...` runs exactly the named tests, through
# the same pool and report, and can never turn a bad selection into a green nothing.
#
# Contract: a selection runs only the tests it names (in discovery order), prints that it is a
# selection, reports FAIL / SKIP exactly as a full run does and exits 1 on a failure; a name the
# runner does not discover is refused (exit 2) instead of shrinking the run; the full run keeps
# its floor. Layer: the runner's CLI, in a throwaway tree holding a copy of run-all.sh and
# planted tests, under both the PATH bash and macOS /bin/bash 3.2 (an empty array is unbound
# there under `set -u`, which is how the empty-parity path first broke).
# Run with: bash tests/test-run-all-selection.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/run-all-sel-XXXXXX")"
TMP="$(cd "$TMP" && pwd -P)"   # the runner resolves its root physically; so must an absolute path
trap 'rm -rf "$TMP"' EXIT
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }
ok() { printf '  ok: %s\n' "$*"; }

export AIDEX_TEST_JOBS=2   # nested pools inside the suite's own pool: keep them small
# The rows below assert the default modes; a gate run with RUN_INSTALL_PARITY=full or
# RUN_DOCKER_TESTS=1 in its environment must not change what they see (each docker row sets it).
unset RUN_INSTALL_PARITY RUN_DOCKER_TESTS
mkdir -p "$TMP/tests" "$TMP/skills/zz/tests" "$TMP/skills/worktree/scripts"
cp "$HERE/run-all.sh" "$TMP/tests/run-all.sh"
printf '#!/usr/bin/env bash\necho fine; exit 0\n' > "$TMP/tests/test-zz-pass.sh"
printf '#!/usr/bin/env bash\necho "planted failure"; exit 1\n' > "$TMP/tests/test-zz-fail.sh"
printf '#!/usr/bin/env bash\necho "SKIP: planted"; exit 2\n' > "$TMP/tests/test-zz-skip.sh"
printf '#!/usr/bin/env bash\necho "RAN-UNSELECTED"; exit 1\n' > "$TMP/tests/test-zz-unselected.sh"
printf '#!/usr/bin/env bash\necho fine; exit 0\n' > "$TMP/skills/zz/tests/test-zz-skill.sh"
# The worktree set: the two the default run keeps, one docker test, and the production
# script whose name starts with test- (it must never run, nor count as a skipped test).
for w in test-orphan-sweep test-leftover-sweep test-x; do
  printf '#!/usr/bin/env bash\necho fine; exit 0\n' > "$TMP/skills/worktree/scripts/$w.sh"
done
printf '#!/usr/bin/env bash\necho "RAN-PREFLIGHT"; exit 1\n' > "$TMP/skills/worktree/scripts/test-db-preflight.sh"

for B in bash /bin/bash; do
  out="$(cd "$TMP" && "$B" tests/run-all.sh tests/test-zz-skip.sh tests/test-zz-fail.sh tests/test-zz-pass.sh 2>&1)"; rc=$?
  [[ $rc -eq 1 ]] && ok "$B: a failing selected test exits 1" || fail "$B: failing selection rc=$rc"
  grep -q '^FAIL  tests/test-zz-fail.sh (exit 1)' <<<"$out" && grep -q 'planted failure' <<<"$out" \
    && ok "$B: the failure is named and its log reprinted" || fail "$B: FAIL line or log missing: $out"
  grep -q '^SKIP  tests/test-zz-skip.sh' <<<"$out" && ok "$B: a skip is a skip" || fail "$B: SKIP line missing: $out"
  grep -q '^ran 3 tests: 1 passed, 1 skipped, 1 failed' <<<"$out" && ok "$B: tally covers the selection only" \
    || fail "$B: tally: $out"
  grep -q '^selection: 3 of 7 discovered tests' <<<"$out" && ok "$B: says it is a selection" \
    || fail "$B: selection line missing: $out"
  grep -q 'RAN-UNSELECTED\|test-zz-unselected' <<<"$out" && fail "$B: an unselected test ran: $out" \
    || ok "$B: an unselected test does not run"
  grep -q 'discovery FAIL' <<<"$out" && fail "$B: the full run's floor applied to a selection" \
    || ok "$B: the floor does not apply to a selection"
  lf="$(grep -n '^FAIL  tests/test-zz-fail' <<<"$out" | cut -d: -f1)"
  lp="$(grep -n '^PASS  tests/test-zz-pass' <<<"$out" | cut -d: -f1)"
  ls_="$(grep -n '^SKIP  tests/test-zz-skip' <<<"$out" | cut -d: -f1)"
  [[ -n "$lf" && -n "$lp" && -n "$ls_" && $lf -lt $lp && $lp -lt $ls_ ]] \
    && ok "$B: reported in discovery order, not argument order" || fail "$B: order fail=$lf pass=$lp skip=$ls_"

  out="$(cd "$TMP" && "$B" tests/run-all.sh tests/test-zz-pass.sh ./tests/test-zz-pass.sh "$TMP/tests/test-zz-pass.sh" 2>&1)"; rc=$?
  [[ $rc -eq 0 ]] && grep -q '^ran 1 tests: 1 passed' <<<"$out" && ok "$B: the same test named three ways runs once" \
    || fail "$B: duplicates rc=$rc: $out"

  out="$(cd "$TMP" && "$B" tests/run-all.sh "./tests/test-zz-pass.sh" "$TMP/skills/zz/tests/test-zz-skill.sh" 2>&1)"; rc=$?
  [[ $rc -eq 0 ]] && grep -q '^ran 2 tests: 2 passed, 0 skipped, 0 failed' <<<"$out" \
    && ok "$B: ./ and absolute paths select; a passing selection exits 0" || fail "$B: path forms rc=$rc: $out"

  out="$(cd "$TMP" && "$B" tests/run-all.sh tests/test-zz-pass.sh 2>&1)"; rc=$?
  [[ $rc -eq 0 ]] && ok "$B: a selection with no root-reaching test is not a parity failure" \
    || fail "$B: empty parity rc=$rc: $out"

  out="$(cd "$TMP" && "$B" tests/run-all.sh --verbose tests/test-zz-pass.sh 2>&1)"; rc=$?
  [[ $rc -eq 0 ]] && grep -qx 'fine' <<<"$out" && ok "$B: --verbose streams a selected test's output" \
    || fail "$B: --verbose selection rc=$rc: $out"

  out="$(cd "$TMP" && "$B" tests/run-all.sh tests/test-zz-pass.sh tests/test-zz-typo.sh 2>&1)"; rc=$?
  [[ $rc -eq 2 ]] && grep -q 'not a test this runner discovers: tests/test-zz-typo.sh' <<<"$out" \
    && ! grep -q '^PASS' <<<"$out" && ok "$B: an unknown name is refused before anything runs" \
    || fail "$B: unknown name rc=$rc: $out"

  for empty in "" "./" "$TMP/"; do
    for dk in 0 1; do
      out="$(cd "$TMP" && RUN_DOCKER_TESTS=$dk "$B" tests/run-all.sh "$empty" 2>&1)"; rc=$?
      [[ $rc -eq 2 ]] && ! grep -q '^ran ' <<<"$out" && ok "$B: an empty name ('$empty', docker=$dk) is refused" \
        || fail "$B: empty name '$empty' docker=$dk rc=$rc: $out"
    done
  done

  # The worktree module's glob, as the per-fix command expands it, in both modes.
  out="$(cd "$TMP" && RUN_DOCKER_TESTS=1 "$B" tests/run-all.sh skills/worktree/scripts/test-*.sh 2>&1)"; rc=$?
  [[ $rc -eq 0 ]] && grep -q '^PASS  skills/worktree/scripts/test-x.sh' <<<"$out" && ! grep -q 'RAN-PREFLIGHT\|test-db-preflight' <<<"$out" \
    && ok "$B: docker mode runs the worktree glob and never the production script" || fail "$B: docker glob rc=$rc: $out"
  out="$(cd "$TMP" && "$B" tests/run-all.sh skills/worktree/scripts/test-*.sh 2>&1)"; rc=$?
  [[ $rc -eq 0 ]] && grep -q '^skipped 1 docker-dependent' <<<"$out" && grep -q '^PASS  skills/worktree/scripts/test-orphan-sweep.sh' <<<"$out" \
    && ok "$B: default mode skips only the docker test, never counts the production script" || fail "$B: default glob rc=$rc: $out"
  out="$(cd "$TMP" && "$B" tests/run-all.sh skills/worktree/scripts/test-x.sh 2>&1)"; rc=$?
  [[ $rc -eq 0 ]] && grep -q '^skipped 1 docker-dependent' <<<"$out" && grep -q '^ran 0 tests' <<<"$out" \
    && ok "$B: a docker-only selection says it skipped, exit 0" || fail "$B: docker-only rc=$rc: $out"

  out="$(cd "$TMP" && "$B" tests/run-all.sh --bogus 2>&1)"; rc=$?
  [[ $rc -eq 2 ]] && ok "$B: an unknown option is a usage error" || fail "$B: unknown option rc=$rc: $out"
done

# The full run still has its floor: seven discovered (five planted, plus the two worktree tests the runner always adds) are far under it, so it must fail.
out="$(cd "$TMP" && bash tests/run-all.sh 2>&1)"; rc=$?
[[ $rc -eq 1 ]] && grep -q '^discovery FAIL: 7 tests discovered' <<<"$out" \
  && grep -q 'parity: FAIL — the root-reaching selector matched 0' <<<"$out" \
  && ok "the full run keeps its floor and its empty-parity failure" || fail "full run floor rc=$rc: $out"

# A full run goes through bin/full-suite once, with its arguments; a selection does not, and a
# run already inside the turn does not ask for it again.
mkdir -p "$TMP/bin"
printf '#!/usr/bin/env bash\necho "TURN $*"; export FULL_SUITE_TURN=x; exec "$@"\n' > "$TMP/bin/full-suite"; chmod +x "$TMP/bin/full-suite"
out="$(cd "$TMP" && env -u FULL_SUITE_TURN bash tests/run-all.sh --verbose 2>&1)"
[[ "$(grep -c '^TURN .*tests/run-all.sh --verbose$' <<<"$out")" == 1 ]] && grep -q '^ran 7 tests' <<<"$out" \
  && ok "a full run takes the turn once and runs inside it" || fail "full run and the turn: $out"
out="$(cd "$TMP" && env -u FULL_SUITE_TURN bash tests/run-all.sh tests/test-zz-pass.sh 2>&1)"
grep -q '^TURN' <<<"$out" && fail "a selection took the turn: $out" || ok "a selection does not take the turn"
out="$(cd "$TMP" && FULL_SUITE_TURN=x bash tests/run-all.sh 2>&1)"
grep -q '^TURN' <<<"$out" && fail "a run inside the turn asked for it again: $out" || ok "a run inside the turn does not ask again"

[[ $failures -eq 0 ]] && echo "all passed" || { echo "$failures failure(s)"; exit 1; }
