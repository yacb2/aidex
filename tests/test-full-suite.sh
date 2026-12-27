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

# Every run leaves one line: start, seconds waited, seconds run, exit code, folder, code state, runner, command hash. The state
# follows the CONTENT of the workspace's repos, so the log says which runs repeated the same code.
LOG="$TMP/turn.tsv"
WS="$TMP/my_ws"; mkdir -p "$WS/.context" "$WS/web/src" "$WS/api"
for r in "$WS" "$WS/web" "$WS/api"; do git init -q "$r"; git -C "$r" config user.email t@example.com; git -C "$r" config user.name t; done
printf 'web/\n' > "$WS/.gitignore"   # api/ is not ignored: a nested repo git would record by its commit
echo note > "$WS/.context/a.md"; echo one > "$WS/web/src/a.ts"; echo x > "$WS/api/a.py"
for r in "$WS/web" "$WS/api"; do git -C "$r" add -A; git -C "$r" commit -qm first; done
git -C "$WS" add .gitignore .context; git -C "$WS" commit -qm first
state() { ( cd "$WS/${1:-web}" && bash "$FS" true ); tail -1 "$LOG" | cut -f6; }
rm -f "$LOG"
( cd "$WS/web" && bash "$FS" bash -c $'sleep 1; exit 3 #\tpytest' )
IFS=$'\t' read -r l_start l_wait l_ran l_rc l_cwd l_state l_suite l_hash < "$LOG"
[[ "$l_start" =~ ^[0-9]{10}$ && "$l_wait" == 0 && "$l_ran" -ge 1 && "$l_rc" == 3 && "$l_cwd" == */my_ws/web && "$l_suite" == pytest && "$l_hash" =~ ^[0-9]+-[0-9]+$ ]] \
  && ok "a run is logged with its wait, time, exit code, folder, runner and command hash" || fail "log line: $(cat "$LOG")"
[[ "$l_state" =~ ^\.=[0-9a-f]{40},api=[0-9a-f]{40},web=[0-9a-f]{40}$ ]] && ok "the state names each repo of the workspace" || fail "state: $l_state"
[[ "$(stat -f %Lp "$LOG" 2>/dev/null || stat -c %a "$LOG")" == 600 ]] && ok "the log is private" || fail "log mode"
first="$(state)"
[[ "$first" == "$l_state" && "$(state api)" == "$first" ]] && ok "unchanged code keeps its state, from any folder of the workspace" || fail "state moved: $first"
echo two > "$WS/web/src/a.ts"; edited="$(state)"
[[ "$edited" != "$first" && "${edited%%,web=*}" == "${first%%,web=*}" ]] && ok "an edit changes the state of its repo only" || fail "edit: $edited"
git -C "$WS/web" commit -qam second; [[ "$(state)" == "$edited" ]] && ok "committing the same content keeps the state" || fail "commit changed the state"
git -C "$WS/api" commit -q --allow-empty -m empty; [[ "$(state)" == "$edited" ]] && ok "an empty commit of a nested repo keeps it too" || fail "a nested commit changed the state"
echo new > "$WS/web/src/b.ts"; added="$(state)"
[[ "$added" != "$edited" ]] && ok "an untracked file changes the state" || fail "untracked file not seen"
git -C "$WS/web" add -A; git -C "$WS/web" commit -qm third; [[ "$(state)" == "$added" ]] && ok "committing that file keeps the state" || fail "commit of a new file changed the state"
echo more >> "$WS/.context/a.md"; git -C "$WS" commit -qam note; [[ "$(state)" == "$added" ]] && ok "a committed note in .context does not" || fail ".context changed the state"
echo six > "$WS/web/src/a.ts"; same_size="$(state)"   # as long as "two", in the same second as a commit
[[ "$same_size" != "$added" ]] && ok "an edit of the same size right after a commit is seen" || fail "same-size edit not seen"
printf '#!/bin/sh\ntouch "%s/hook-ran"\n' "$TMP" > "$WS/web/.git/hooks/post-index-change"; chmod +x "$WS/web/.git/hooks/post-index-change"
git -C "$WS/web" config core.splitIndex true
listing() { ( cd "$WS/web/.git" && find . -type f -exec shasum {} + | sort ); }
before="$(listing)"; state >/dev/null
[[ "$(listing)" == "$before" && ! -e "$TMP/hook-ran" ]] && ok "nothing is written in the repo and no hook runs" || fail "the repo's .git changed"
( cd "$WS" && bash "$FS" true ); [[ "$(tail -1 "$LOG" | cut -f6)" == "$same_size" ]] && ok "the workspace root gives the same state" || fail "root state differs"
rm -rf "$WS/.git"; [[ "$(state)" =~ ^api=[0-9a-f]{40},web=[0-9a-f]{40}$ ]] && ok "a workspace that is no repo still names its repos" || fail "no-git workspace: $(state)"
# A folder of workspaces is not a workspace: a lone repo in it is logged by itself.
mkdir "$TMP/.context" "$TMP/lone repo"; git init -q "$TMP/lone repo"; echo a > "$TMP/lone repo/a"
( cd "$TMP/lone repo" && bash "$FS" true ); [[ "$(tail -1 "$LOG" | cut -f6)" =~ ^\.=[0-9a-f]{40}$ ]] && ok "a lone repo beside workspaces is logged alone" || fail "lone repo: $(tail -1 "$LOG")"
rmdir "$TMP/.context"
hash_of() { bash "$FS" "$@"; tail -1 "$LOG" | cut -f7,8; }
one="$(hash_of env DATABASE_URL=postgres://u:hunter2@db/x true -H 'Authorization: Bearer hunter2')"
[[ "$one" == other$'\t'* ]] && ! grep -q hunter2 "$LOG" && ok "no text of the command reaches the log" || fail "log: $(tail -1 "$LOG")"
[[ "$(hash_of true a b)" == "$(hash_of true a b)" && "$(hash_of true a b)" != "$(hash_of true 'a b')" ]] && ok "the hash tells two commands apart" || fail "command hash"
# A listing that hangs is cut, with its children, and the suite still runs.
mkdir "$TMP/slowbin"; printf '#!/bin/sh\nsleep 60\n' > "$TMP/slowbin/shasum"; chmod +x "$TMP/slowbin/shasum"
t0=$(date +%s); ( cd "$WS/web" && PATH="$TMP/slowbin:$PATH" bash "$FS" true ); took=$(($(date +%s) - t0))
[[ $took -lt 45 && "$(tail -1 "$LOG" | cut -f6)" == - ]] && ! pgrep -f "$TMP/slowbin/shasum" >/dev/null && ok "a hung listing is stopped (${took} s) and logged as -" || fail "hung listing: ${took} s, $(tail -1 "$LOG" | cut -f6)"
mkdir "$TMP/plain"; ( cd "$TMP/plain" && bash "$FS" true ); [[ "$(tail -1 "$LOG" | cut -f6)" == - ]] && ok "outside a repo the state is -" || fail "no-repo state: $(tail -1 "$LOG")"
rm -f "$LOG"; mkdir "$LOG"; out="$(cd "$TMP/plain" && bash "$FS" bash -c 'exit 5' 2>&1)"; rc=$?
[[ $rc -eq 5 && -z "$out" ]] && ok "a log that cannot be written changes nothing" || fail "unwritable log: rc=$rc $out"

bash "$FS" >/dev/null 2>&1; rc=$?
[[ $rc -eq 64 ]] && ok "no command is a usage error" || fail "no command rc=$rc"
[[ $failures -eq 0 ]] || exit 1
echo "PASS: one full suite at a time"
