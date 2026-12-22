#!/usr/bin/env bash
# test-full-suite.sh — bin/full-suite gives one full suite at a time the machine's turn.
#
# Contract: two runs never overlap and the waiting one names the holder; a nested call and a
# call under the plain lockf form do not wait on themselves; the exit code is the command's;
# a stopped holder or a background child left behind does not keep the turn; workers are
# exported without overriding a value already set. Layer: the CLI, on a temporary lock file.
# Run with: bash tests/test-full-suite.sh
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
FS="$HERE/../bin/full-suite"
command -v perl >/dev/null 2>&1 || { echo "SKIP: no perl"; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/full-suite-XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
export FULL_SUITE_LOCK="$TMP/turn.lock"
unset FULL_SUITE_TURN VITEST_MAX_WORKERS AIDEX_TEST_JOBS   # the gate itself may run inside the turn
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }
ok() { printf '  ok: %s\n' "$*"; }
# until_ok <command...> — up to 60 s; bounded <command...> — killed after 60 s (a self-wait)
until_ok() { local n=0; until "$@" 2>/dev/null; do sleep 0.1; n=$((n + 1)); [[ $n -lt 600 ]] || return 1; done; }
bounded() { perl -e 'alarm 60; exec @ARGV or exit 127' "$@"; }

for B in bash /bin/bash; do
  D="$TMP/$(basename "$(dirname "$B")")-case"; mkdir -p "$D"; export D
  "$B" "$FS" bash -c 'echo a-in >> "$D/order"; touch "$D/up"; until [ -e "$D/go" ]; do sleep 0.1; done; echo a-out >> "$D/order"' &
  a=$!
  until_ok test -e "$D/up" || fail "$B: the first run never started"
  "$B" "$FS" bash -c 'echo b-in >> "$D/order"' 2> "$D/err" &
  b=$!
  until_ok grep -q waiting "$D/err" || fail "$B: the second run never said it waits"
  # waiting costs nothing: `lockf <fd>` spun at half a core (2026-12-22)
  waiter="$(pgrep -P "$b" | sed -n 1p)"; sleep 2
  used="$(ps -o time= -p "$waiter" | awk -F'[:.]' '{print $(NF-2) * 6000 + $(NF-1) * 100 + $NF}')"
  [[ -n "$used" && "$used" -lt 30 ]] && ok "$B: a waiting run uses no CPU (${used}0 ms)" || fail "$B: the waiter used ${used:-?}0 ms of CPU in 2 s"
  touch "$D/go"; wait "$a" "$b"
  [[ "$(paste -sd' ' "$D/order")" == "a-in a-out b-in" ]] && ok "$B: the second run waits for the first" \
    || fail "$B: order: $(paste -sd' ' "$D/order")"
  grep -q "holds the turn (pid=.*command=bash -c echo a-in" "$D/err" && grep -q 'turn taken after' "$D/err" \
    && ok "$B: the waiting run names the holder and says when it got the turn" || fail "$B: messages: $(cat "$D/err")"
  [[ ! -e "$FULL_SUITE_LOCK.holder" ]] && ok "$B: no holder file is left" || fail "$B: holder file left"

  "$B" "$FS" bash -c 'exit 7'; rc=$?
  [[ $rc -eq 7 ]] && ok "$B: the exit code is the command's" || fail "$B: rc=$rc"

  bounded "$B" "$FS" "$B" "$FS" touch "$D/nested" && [[ -e "$D/nested" ]] \
    && ok "$B: a nested call does not wait on itself" || fail "$B: nested call"
  if command -v lockf >/dev/null 2>&1; then
    bounded lockf -k "$FULL_SUITE_LOCK" bash -c '"$0" "$1" bash -c "echo \$FULL_SUITE_TURN" > "$D/plain"; exit $?' "$B" "$FS" \
      && [[ "$(cat "$D/plain")" == "$FULL_SUITE_LOCK" ]] \
      && ok "$B: a call under plain lockf does not wait on itself" || fail "$B: call under plain lockf"
  fi

  "$B" "$FS" bash -c 'sleep 300 >/dev/null 2>&1 & echo $! > "$D/left"'
  bounded "$B" "$FS" true && ok "$B: a child left in the background does not keep the turn" || fail "$B: leftover child keeps the turn"
  kill "$(cat "$D/left")" 2>/dev/null

  out="$("$B" "$FS" bash -c 'echo "$VITEST_MAX_WORKERS $AIDEX_TEST_JOBS"')"
  [[ "$out" =~ ^[1-9][0-9]*\ [1-9][0-9]*$ ]] && ok "$B: workers exported ($out)" || fail "$B: workers: $out"
  out="$(VITEST_MAX_WORKERS=3 "$B" "$FS" bash -c 'echo "$VITEST_MAX_WORKERS"')"
  [[ "$out" == 3 ]] && ok "$B: a worker count already set wins" || fail "$B: preset workers: $out"
done

# Another process's lockf on this lock is not our turn: a call beside it still waits.
if command -v lockf >/dev/null 2>&1; then
  lockf -k "$FULL_SUITE_LOCK" bash -c 'touch "$D/held"; until [ -e "$D/free" ]; do sleep 0.1; done' & h=$!
  until_ok test -e "$D/held" || fail "the plain holder never started"
  bash "$FS" touch "$D/beside" 2> "$D/err2" & b=$!
  until_ok grep -q waiting "$D/err2"
  [[ ! -e "$D/beside" ]] && grep -q 'plain lockf' "$D/err2" && ok "a plain lockf holder is waited for" || fail "plain holder: $(cat "$D/err2")"
  touch "$D/free"; wait "$h" "$b"
fi

# An ancestor that only mentions the lockf command does not hold the turn.
if command -v lockf >/dev/null 2>&1; then
  printf '#!/usr/bin/env bash\n"$FS" touch "$D/said"; exit $?\n' > "$TMP/agent"; chmod +x "$TMP/agent"; export FS
  lockf -k "$FULL_SUITE_LOCK" bash -c 'touch "$D/held2"; until [ -e "$D/free2" ]; do sleep 0.1; done' & h=$!
  until_ok test -e "$D/held2" || fail "the second plain holder never started"
  "$TMP/agent" -p "Run it as /usr/bin/lockf -k $FULL_SUITE_LOCK <command>" 2> "$D/err3" & b=$!
  bash -lc "/usr/bin/lockf -s -t 0 -k $FULL_SUITE_LOCK true; '$FS' touch '$D/login'; exit \$?" 2> "$D/err4" & c=$!
  until_ok grep -q waiting "$D/err3"; until_ok grep -q waiting "$D/err4"
  [[ ! -e "$D/said" && ! -e "$D/login" ]] && ok "a caller that only mentions lockf still waits" || fail "a mention of lockf skipped the turn"
  touch "$D/free2"; wait "$h" "$b" "$c"
fi

# TERM to the holder, or Ctrl-C to its process group, stops the whole suite (the child AND
# its children) before the turn is freed.
for sig in TERM INT; do
  printf 'sleep 300 & echo $! > "$D/gc.%s"; wait; true\n' "$sig" > "$D/suite.$sig"
  if [[ $sig == TERM ]]; then bash "$FS" bash "$D/suite.$sig" & else perl -e 'setpgrp; $SIG{INT}="DEFAULT"; exec @ARGV' bash "$FS" bash "$D/suite.$sig" & fi
  h=$!
  until_ok test -s "$D/gc.$sig" || fail "$sig: the run to stop never started"
  gc="$(cat "$D/gc.$sig")"
  if [[ $sig == TERM ]]; then kill -TERM "$h"; else kill -INT -- "-$h"; fi
  bounded bash "$FS" bash -c "kill -0 $gc 2>/dev/null && echo overlap || echo clean" > "$D/after.$sig"
  [[ "$(cat "$D/after.$sig")" == clean ]] && ok "$sig: the suite's children are gone when the turn is freed" \
    || { fail "$sig: next run saw: $(cat "$D/after.$sig")"; kill "$gc" 2>/dev/null; }
  wait "$h" 2>/dev/null
done

bash "$FS" >/dev/null 2>&1; rc=$?
[[ $rc -eq 64 ]] && ok "no command is a usage error" || fail "no command rc=$rc"
[[ $failures -eq 0 ]] || exit 1
echo "PASS: one full suite at a time"
