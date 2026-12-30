#!/usr/bin/env bash
# test-id-range.sh
# BL-1063: two clones that share a backlog through git and register before they pull must
# not mint the same id once each one has its range (`git config aidex.backlogIdRange`).
# The clones are real: nothing is shared between them but the bare origin.
set -uo pipefail
SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd -P)"
FAIL=0
eq() { [[ "$2" == "$3" ]] && echo "ok: $1" || { printf 'FAIL: %s: expected [%s], got [%s]\n' "$1" "$3" "$2" >&2; FAIL=1; }; }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test

item() { printf -- '---\ntitle: "%s"\n%sstatus: open\n---\n' "$2" "$3" > "$1"; }
sync() { ( cd "$TMP/$1" && git add -A && git commit -qm x >/dev/null; git pull -q --rebase origin main 2>/dev/null; git push -q origin HEAD:main ); }
fresh() { # a new origin whose backlog ends at BL-1062, cloned twice: $TMP/a and $TMP/b
  rm -rf "$TMP/o" "$TMP/a" "$TMP/b"; git init -q --bare -b main "$TMP/o"; git clone -q "$TMP/o" "$TMP/a" 2>/dev/null
  mkdir -p "$TMP/a/.context/backlog"; item "$TMP/a/.context/backlog/2026-01-01-seed.md" Seed $'id: BL-1062\n'
  sync a; git clone -q "$TMP/o" "$TMP/b"
}
range() { git -C "$TMP/$1" config aidex.backlogIdRange "$2"; }
reg() { # reg <checkout> <title>: register, print the id (or rc=N; stderr in $TMP/err)
  local f; f="$(cd "$TMP/$1" && bash "$SCRIPTS/register-item.sh" --origin manual --title "$2" --no-index 2>"$TMP/err")" || { echo "rc=$?"; return; }
  sed -n 's/^id: //p' "$f"
}
migrate()  { ( cd "$TMP/a" && bash "$SCRIPTS/migrate-ids.sh" 2>&1 ); }
renumber() { python3 "$SCRIPTS/renumber-ids.py" --root "$TMP/a" 2>&1; }

fresh
eq "no range: the next id is the highest plus one" "$(reg a One)" BL-1063
eq "no range: the other clone mints the same id (why the range exists)" "$(reg b Two)" BL-1063

fresh; range a 1-4999; range b 5000-9999
eq "a registers before the pull" "$(reg a "A one")" BL-1063
eq "b registers before the pull" "$(reg b "B one")" BL-5000
sync a; sync b; sync a
eq "a holds both items" "$(ls "$TMP/a/.context/backlog" | grep -c -- '-one')" 2
eq "a stays in its range with b's ids pulled" "$(reg a "A two")" BL-1064
eq "b goes on in its range" "$(reg b "B two")" BL-5001
git -C "$TMP/b" worktree add -q "$TMP/b-wt" -b side
eq "a linked worktree has the range of its clone" "$(reg b-wt "B side")" BL-5002

# a number taken in the other range before this clone had its own: the marker must not count
: > "$TMP/a/.context/backlog/_claims/BL-5007"

# the two maintenance scripts that also mint ids
item "$TMP/a/.context/backlog/2026-01-02-noid.md" Noid ""
eq "migrate-ids.sh stays in the range" "$(migrate | grep -o 'BL-[0-9]*')" BL-1065
eq "renumber-ids.py stays in the range" "$(renumber | sed -n 's/.*-> \(BL-[0-9]*\).*/\1/p')" BL-1065

eq "a claim outside the range does not count" "$(reg a "A three")" BL-1065
range a 1060-1066
eq "the last id of a range is given" "$(reg a Last)" BL-1066
eq "a full range is refused" "$(reg a Full)" rc=2
eq "... and the error says so" "$(grep -c '1060-1066 is full' "$TMP/err")" 1
eq "migrate-ids.sh refuses a full range" "$(migrate | grep -c '1060-1066 is full')" 1
eq "renumber-ids.py refuses a full range" "$(renumber | grep -c '1060-1066 is full')" 1
for bad in 5000 9-1 0-10 5000-100000 a-b ""; do
  range a "$bad"
  eq "range '$bad' is refused" "$(reg a Bad)" rc=2
  eq "... and named" "$(grep -c 'aidex.backlogIdRange' "$TMP/err")" 1
  eq "... by renumber-ids.py too" "$(renumber | grep -c 'aidex.backlogIdRange')" 1
  eq "... and by migrate-ids.sh" "$(migrate | grep -c 'aidex.backlogIdRange')" 1
done
range a 0088-0099; eq "a zero-padded range is decimal" "$(reg a Padded)" BL-088
range a 700-700;   eq "a range of one id gives it" "$(reg a Single)" BL-700
range a 1-99999;   eq "the widest range is accepted" "$(reg a Widest)" BL-5008
range a 1-4999; echo '[broken' >> "$TMP/a/.git/config"
eq "an unreadable git config is refused" "$(reg a Broken)" rc=2
eq "a refused registration writes no item" "$(ls "$TMP/a/.context/backlog" | grep -cE 'full|bad|broken')" 0

[[ $FAIL -eq 0 ]] && echo "OK — id range" || exit 1
