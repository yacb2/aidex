#!/usr/bin/env bash
# test-primary-branch-check.sh — primary-branch-check.sh names a primary checkout (the
# project root or an immediate child repo) left on a branch other than the default, with the
# date it moved there, unless a live plan names the branch (BL-1004). Linked worktrees,
# detached HEADs and repos with no knowable default are never named.
#
# Layer: CLI on real git repos (the decision is git state, visible at the script's output).
# Run with: bash skills/worktree/tests/test-primary-branch-check.sh

set -uo pipefail

SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd -P)/primary-branch-check.sh"
failures=0 passes=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }
check() { if [ "$2" = 0 ]; then passes=$((passes + 1)); else fail "$1"; fi; }

TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t

# mkrepo DIR [default-branch] — a repo with one commit on that branch (default: main)
mkrepo() { git init -q -b "${2:-main}" "$1" && git -C "$1" commit -q --allow-empty -m init; }
# switch DIR BRANCH DATE — create and check out BRANCH, the reflog entry dated DATE
switch() { GIT_COMMITTER_DATE="$3" git -C "$1" checkout -q -b "$2"; }
run() { bash "$SCRIPT" --root "$1" 2>&1; }
days_since() { python3 -c 'import sys,time,calendar; print(int((time.time()-calendar.timegm(time.strptime(sys.argv[1],"%Y-%m-%dT%H:%M:%SZ")))//86400))' "$1"; }

# --- on the default branch: silent ---
W="$TMP/ondefault"; mkdir -p "$W/.context"; mkrepo "$W/app"
out="$(run "$W")"; check "on default: got [$out]" $([ -z "$out" ]; echo $?)

# --- a child repo left on a sketch branch: named, with branch, default, date and age ---
W="$TMP/sketch"; mkdir -p "$W/.context/plans"; mkrepo "$W/frontend"
switch "$W/frontend" sketch/hero 2026-11-07T10:00:00Z
n="$(days_since 2026-11-07T10:00:00Z)"
out="$(run "$W")"
want="$W/frontend: primary checkout on branch 'sketch/hero' since 2026-11-07 ($n days), not 'main', and no plan in .context/plans names it. Commits here land on 'sketch/hero'."
check "sketch: got [$out] want [$want]" $([ "$out" = "$want" ]; echo $?)

# --- a live plan naming the branch silences it; an archived one, a longer name or a lookalike does not ---
echo 'Work on `sketch/hero` until the review.' > "$W/.context/plans/p.md"
out="$(run "$W")"; check "plan names it: got [$out]" $([ -z "$out" ]; echo $?)
rm "$W/.context/plans/p.md"; mkdir -p "$W/.context/plans/_archive"
echo 'branch: sketch/hero' > "$W/.context/plans/_archive/old.md"
out="$(run "$W")"; check "archived plan silenced it: [$out]" $([[ "$out" == *"'sketch/hero'"* ]]; echo $?)
echo 'branch: sketch/hero-2' > "$W/.context/plans/q.md"
out="$(run "$W")"; check "a longer branch name silenced it: [$out]" $([[ "$out" == *"'sketch/hero'"* ]]; echo $?)
echo 'branch: sketchXhero' > "$W/.context/plans/q.md"
out="$(run "$W")"; check "a lookalike silenced it: [$out]" $([[ "$out" == *"'sketch/hero'"* ]]; echo $?)
rm -rf "$W/.context/plans/q.md" "$W/.context/plans/_archive"

# --- a regex-looking branch name: the plan match is literal; the age still reads the reflog ---
W="$TMP/dots"; mkdir -p "$W/.context/plans"; mkrepo "$W/app"
switch "$W/app" fix/a.b 2026-12-01T00:00:00Z
echo 'branch: fix/aXb' > "$W/.context/plans/p.md"
out="$(run "$W")"; check "dots: got [$out]" $([[ "$out" == *"branch 'fix/a.b' since 2026-12-01 ("* ]]; echo $?)

# --- the project root itself is the repo; origin/HEAD names the default ---
W="$TMP/rootrepo"; mkrepo "$W" trunk; mkdir -p "$W/.context"
git -C "$W" update-ref refs/remotes/origin/trunk HEAD
git -C "$W" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk
git -C "$W" branch -q main
GIT_COMMITTER_DATE=2026-12-10T00:00:00Z git -C "$W" checkout -q main
out="$(run "$W")"; check "origin/HEAD default: got [$out]" $([[ "$out" == "$W: primary checkout on branch 'main' since 2026-12-10 ("*"), not 'trunk',"* ]]; echo $?)

# --- moved back and forth: the newest move to the branch dates it ---
W="$TMP/backforth"; mkdir -p "$W/.context"; mkrepo "$W/app"
switch "$W/app" feat 2026-11-01T00:00:00Z
GIT_COMMITTER_DATE=2026-11-02T00:00:00Z git -C "$W/app" checkout -q main
GIT_COMMITTER_DATE=2026-11-20T00:00:00Z git -C "$W/app" checkout -q feat
out="$(run "$W")"; check "newest move: got [$out]" $([[ "$out" == *"since 2026-11-20 ("* ]]; echo $?)

# --- no reflog entry for the move: named, date unknown ---
W="$TMP/noreflog"; mkdir -p "$W/.context"; mkrepo "$W/app"
switch "$W/app" feat 2026-11-01T00:00:00Z
git -C "$W/app" reflog expire --expire=all --all
out="$(run "$W")"; check "no reflog: got [$out]" $([[ "$out" == *"branch 'feat' since an unknown date, not 'main',"* ]]; echo $?)

# --- silent: detached HEAD, no knowable default, a linked worktree, no repo at all ---
W="$TMP/detached"; mkdir -p "$W/.context"; mkrepo "$W/app"; git -C "$W/app" checkout -q --detach
out="$(run "$W")"; check "detached: got [$out]" $([ -z "$out" ]; echo $?)
W="$TMP/nodefault"; mkdir -p "$W/.context"; mkrepo "$W/app" work; switch "$W/app" other 2026-11-01T00:00:00Z
out="$(run "$W")"; check "no default: got [$out]" $([ -z "$out" ]; echo $?)
W="$TMP/linked"; mkdir -p "$W/.context"; mkrepo "$W/app"
git -C "$W/app" worktree add -q -b wtbranch "$TMP/linked-wt-x/app"
out="$(run "$TMP/linked-wt-x")"; check "linked worktree as root: got [$out]" $([ -z "$out" ]; echo $?)
out="$(run "$W")"; check "linked worktree on a branch beside a primary on main: got [$out]" $([ -z "$out" ]; echo $?)
W="$TMP/norepo"; mkdir -p "$W/.context"
out="$(run "$W")"; rc=$?; check "no repo: rc=$rc got [$out]" $([ -z "$out" ] && [ $rc = 0 ]; echo $?)

# --- master as the fallback default, and two repos both named ---
W="$TMP/two"; mkdir -p "$W/.context"; mkrepo "$W/a" master; mkrepo "$W/b"
switch "$W/a" x 2026-12-01T00:00:00Z; switch "$W/b" y 2026-12-02T00:00:00Z
out="$(run "$W")"
check "two repos: got [$out]" $([ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" = 2 ] && [[ "$out" == *"$W/a: "*"'x'"*"not 'master'"* ]] && [[ "$out" == *"$W/b: "*"'y'"*"not 'main'"* ]]; echo $?)

# --- usage ---
bash "$SCRIPT" --bogus >/dev/null 2>&1; check "unknown argument exits 2" $([ $? = 2 ]; echo $?)

if [[ $failures -eq 0 ]]; then echo "ok: primary-branch-check ($passes)"; exit 0; fi
echo "$failures failure(s), $passes passed"; exit 1
