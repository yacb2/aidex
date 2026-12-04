#!/usr/bin/env bash
# test-wt-parent.sh — WT_PARENT moves where worktrees live, and every script that
# finds them by directory follows it.
#
#   worktree.sh    DEST_FOR and the `list` glob were hardcoded to <root>/../<project>-wt-*,
#                  so a project could not keep its worktrees in a folder of their own.
#   orphan-sweep   builds its "live on disk" set from the same glob: a worktree under
#                  WT_PARENT would have its Docker resources reported as ORPHAN.
#   leftover-sweep scans the same wrappers and, run from inside one, finds the
#                  workspace by looking beside it.
#
# Behavioural, no daemon: docker is a stub.
# Run with: bash skills/worktree/tests/test-wt-parent.sh

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
WT="$DIR/../scripts/worktree.sh"
ORPHAN="$DIR/../scripts/orphan-sweep.sh"
LEFTOVER="$DIR/../scripts/leftover-sweep.sh"
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }

TMP="$(mktemp -d)"; TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export TMPDIR="$TMP/slots"; mkdir -p "$TMPDIR"
BIN="$TMP/bin"; mkdir -p "$BIN"
cat > "$BIN/docker" <<'FAKE'
#!/usr/bin/env bash
case "$*" in
  "info") exit 0 ;;
  *"ps -aq"*) exit 0 ;;   # no container: the slot reaper's proof (BL-947 row)
  *"ps -a"*) printf '%b' "${STUB_PS:-root-wt-p1\t\t\n}" ;;   # project, working_dir, mounts, state
  *"volume ls"*) echo "${STUB_VOLS:-root-wt-p1_db}" ;;
  *) exit 0 ;;
esac
FAKE
chmod +x "$BIN/docker"
export PATH="$BIN:$PATH"

git_q() { /usr/bin/git "$@" >/dev/null 2>&1; }

r="$TMP/root"
mkdir -p "$r/.context/worktrees"
printf 'WT_PARTICIPANTS="."\nWT_PARENT="../wts"\n' > "$r/.context/worktrees/config.env"
printf '.context/worktrees/\n' > "$r/.gitignore"
( cd "$r" && git_q init . && git_q config user.email t@example.com && git_q config user.name t \
  && echo hi > f.txt && git_q add -A && git_q commit -qm init )

# --- new creates WT_PARENT and lands there ------------------------------------
[[ -e "$TMP/wts" ]] && fail "fixture: wts must not exist before new"
( cd "$r" && bash "$WT" new p1 --branch wt/p1 --no-infra ) >/dev/null 2>&1 || fail "new p1 failed"
[[ -d "$TMP/wts/root-wt-p1" ]] || fail "new did not create the worktree under WT_PARENT"
[[ -e "$TMP/root-wt-p1" ]] && fail "new still created the sibling path"

# --- list sees it, and only this project's wrappers ---------------------------
mkdir -p "$TMP/wts/other-wt-x"
rows="$(cd "$r" && bash "$WT" list --porcelain 2>/dev/null)"
row="$(awk -F'\t' '$1 == "p1"' <<<"$rows")"
[[ -n "$row" ]] || fail "list did not show the worktree under WT_PARENT: $rows"
[[ "$(awk -F'\t' '{print $6}' <<<"$row")" == "$TMP/wts/root-wt-p1" ]] || fail "list DIR is not the WT_PARENT path: $row"
grep -q 'STRAY-DIR' <<<"$row" && fail "a live worktree under WT_PARENT read as STRAY-DIR: $row"
grep -q 'other-wt-x' <<<"$rows" && fail "list showed another project's wrapper: $rows"
[[ "$(wc -l <<<"$rows" | tr -d ' ')" -eq 1 ]] || fail "list must show exactly one row: $rows"

# --- orphan-sweep counts it as live -------------------------------------------
out="$(cd "$r" && bash "$ORPHAN" 2>&1)"
grep -q 'root-wt-p1' <<<"$out" && fail "orphan-sweep reported a live WT_PARENT worktree as orphan: $out"

# --- leftover-sweep scans WT_PARENT, from the root and from inside a wrapper ---
mkdir -p "$TMP/wts/root-wt-empty/backend"
out="$(cd "$r" && bash "$LEFTOVER" 2>&1)"
grep -q "removed empty leftover: $TMP/wts/root-wt-empty" <<<"$out" || fail "leftover-sweep missed an empty wrapper under WT_PARENT: $out"
[[ -d "$TMP/wts/other-wt-x" ]] || fail "leftover-sweep removed another project's wrapper"
mkdir -p "$TMP/wts/root-wt-empty2"
out="$(cd "$TMP/wts/root-wt-p1" && bash "$LEFTOVER" 2>&1)"
grep -q "removed empty leftover: $TMP/wts/root-wt-empty2" <<<"$out" || fail "leftover-sweep run inside a WT_PARENT wrapper did not find its workspace: $out"

# --- down removes it ------------------------------------------------------------
( cd "$r" && bash "$WT" down p1 ) >/dev/null 2>&1 || fail "down p1 failed"
[[ -e "$TMP/wts/root-wt-p1" ]] && fail "down left the WT_PARENT worktree on disk"

# --- BL-947: a worktree made BEFORE WT_PARENT was set stays reachable -----------
# Everything found a worktree only at the path the CURRENT WT_PARENT gives, so one
# created beside the root earlier was invisible: `down` skipped its removal and
# still printed "removed <WT_PARENT path>", exit 0. The worktree's own path in
# `git worktree list` decides instead. One row per site that looked it up.
mk_root() {  # mk_root <name> <participant-dir> <config> — a repo at <participant-dir>
  local d="$TMP/$1"
  mkdir -p "$d/.context/worktrees" "$d/$2"
  printf '%s\n' "$3" > "$d/.context/worktrees/config.env"
  printf '.context/worktrees/\n' > "$d/$2/.gitignore"
  ( cd "$d/$2" && git_q init . && git_q config user.email t@example.com && git_q config user.name t \
    && echo hi > f.txt && git_q add -A && git_q commit -qm init )
}
removed_lines() { grep -o 'removed /.*' <<<"$1"; }
only_removed() {  # only_removed <output> <path> — down's last line is "removed <path>", no line another path
  [[ "$(tail -n1 <<<"$1")" == "removed $2" && -z "$(removed_lines "$1" | grep -vxF "removed $2")" ]]
}
l="$TMP/legacy"
mk_root legacy . 'WT_PARTICIPANTS="."
WT_PORT_VARS="DB_PORT=7400"'
( cd "$l" && bash "$WT" new old --branch wt/old --no-infra --slot 1 ) >/dev/null 2>&1 || fail "BL-947: new old failed"
[[ -d "$TMP/legacy-wt-old" ]] || fail "BL-947 fixture: new old did not land beside the root"
( cd "$l" && bash "$WT" new gone --branch wt/gone --no-infra ) >/dev/null 2>&1 || fail "BL-947: new gone failed"
printf 'WT_PARTICIPANTS="."\nWT_PORT_VARS="DB_PORT=7400"\nWT_PARENT="../wts2"\n' > "$l/.context/worktrees/config.env"

# down of a slug with no worktree anywhere, WT_PARENT folder absent: the Docker
# teardown runs (the recovery path), and no directory is claimed removed.
out="$(cd "$l" && bash "$WT" down ghost 2>&1)"
[[ -z "$(removed_lines "$out")" ]] || fail "BL-947: down of a slug with no worktree claimed a removal: $(removed_lines "$out")"
grep -q 'wts2/legacy-wt-ghost' <<<"$out" && ! grep -q 'No such file' <<<"$out" \
  || fail "BL-947: down must name the WT_PARENT path it looked at, not a path cut at a failed cd: $out"

# A registration whose directory is gone (git: prunable) is no worktree: `new`
# makes the slug under WT_PARENT, not back beside the root.
rm -rf "$TMP/legacy-wt-gone"
( cd "$l" && bash "$WT" new gone --branch wt/gone2 --no-infra ) >/dev/null 2>&1
[[ -d "$TMP/wts2/legacy-wt-gone" && ! -e "$TMP/legacy-wt-gone" ]] \
  || fail "BL-947: new followed a registration whose directory is gone instead of WT_PARENT"

rows="$(cd "$l" && bash "$WT" list --porcelain 2>/dev/null)"
[[ "$(awk -F'\t' '$1 == "old" {print $6}' <<<"$rows")" == "$TMP/legacy-wt-old" ]] \
  || fail "BL-947: list did not show the pre-WT_PARENT worktree at its own path: $rows"

out="$(cd "$l" && bash "$WT" new old --branch wt/old-again --no-infra 2>&1)" \
  && fail "BL-947: new created a second worktree for a slug that already has one: $out"
grep >/dev/null -F "destination already exists: $TMP/legacy-wt-old" <<<"$out" \
  || fail "BL-947: new must refuse naming the live worktree: $out"
[[ -e "$TMP/wts2/legacy-wt-old" ]] && { fail "BL-947: new made $TMP/wts2/legacy-wt-old beside the live one"
  git_q -C "$l" worktree remove --force "$TMP/wts2/legacy-wt-old"; }   # so the rows below see only the real one

( cd "$l" && bash "$WT" new cur --branch wt/cur --no-infra ) >/dev/null 2>&1 || fail "BL-947: new cur failed"
out="$(cd "$l" && bash "$WT" up cur --slot 1 2>&1)"
grep -q "recorded by worktree 'old'" <<<"$out" \
  || fail "BL-947: up took slot 1, which the pre-WT_PARENT worktree records: $out"
rm -f "$TMPDIR/aidex-wt-slots-legacy/slot-1"

dead="$(sh -c 'echo $$')"
mkdir -p "$TMPDIR/aidex-wt-slots-legacy"
printf '%s old\n' "$dead" > "$TMPDIR/aidex-wt-slots-legacy/slot-1"
rows="$(cd "$l" && bash "$WT" list --porcelain 2>/dev/null)"
grep -q 'MISSING-DIR' <<<"$rows" && fail "BL-947: list read the pre-WT_PARENT worktree's claim as MISSING-DIR: $rows"
# The reaper and the allocator run under the slot lock (fd 9); a git they start
# must not hold it (the rule above acquire_slot_lock).
cat > "$BIN/git" <<GIT
#!/bin/sh
case "\$*" in *"worktree list"*) [ -e /dev/fd/9 ] && echo "\$*" >> "$TMP/git-fd9" ;; esac
exec /usr/bin/git "\$@"
GIT
chmod +x "$BIN/git"
( cd "$l" && bash "$WT" new p3 --branch wt/p3 ) >/dev/null 2>&1
rm -f "$BIN/git"
[[ -e "$TMP/git-fd9" ]] && fail "BL-947: git worktree list ran with the slot lock's fd 9 open: $(cat "$TMP/git-fd9")"
[[ "$(awk '{print $2}' "$TMPDIR/aidex-wt-slots-legacy/slot-1" 2>/dev/null)" == old ]] \
  || fail "BL-947: new reaped the claim of a pre-WT_PARENT worktree whose directory exists"

# BL-948: orphan-sweep built its live set from the WT_PARENT glob only, so the
# pre-WT_PARENT worktree's resources read as ORPHAN, with a `down` printed for them
# (a container label pointing elsewhere: the worktree was moved with git). A
# registration whose directory is gone stays orphan-eligible.
sweep() {  # sweep <root> <slug>... — orphan-sweep output, docker listing a container and a volume per slug
  local root="$1" ps="" vols="" n; shift
  for n in "$@"; do ps="$ps$n\t$TMP/moved-away\t\texited\n"; vols="$vols$n"_db$'\n'; done
  (cd "$root" && STUB_PS="$ps" STUB_VOLS="$vols" bash "$ORPHAN" 2>&1)
}
git_q -C "$l" worktree add -b wt/lost "$TMP/legacy-wt-lost" || fail "BL-948 fixture: worktree add lost failed"
rm -rf "$TMP/legacy-wt-lost"
# A registered worktree whose basename only ends like <ws>-wt-<slug> is not that slug.
git_q -C "$l" worktree add -b wt/z "$TMP/xlegacy-wt-z" || fail "BL-948 fixture: worktree add xlegacy-wt-z failed"
out="$(sweep "$l" legacy-wt-old legacy-wt-lost legacy-wt-z)"
grep >/dev/null 'legacy-wt-old' <<<"$out" && fail "BL-948: orphan-sweep reported the live pre-WT_PARENT worktree: $out"
grep >/dev/null 'ORPHAN compose project: legacy-wt-lost' <<<"$out" \
  || fail "BL-948: a registration whose directory is gone must stay orphan-eligible: $out"
grep >/dev/null 'ORPHAN compose project: legacy-wt-z' <<<"$out" \
  || fail "BL-948: xlegacy-wt-z made the slug z of legacy live: $out"
git_q -C "$l" worktree remove --force "$TMP/xlegacy-wt-z"
git_q -C "$l" worktree prune

# A stray directory at the WT_PARENT path (a dev server recreating its cache, the
# shape `list` calls STRAY-DIR) must not hide the registered worktree.
mkdir -p "$TMP/wts2/legacy-wt-old/x"
out="$(cd "$l" && bash "$WT" down old 2>&1)" || fail "BL-947: down old failed: $out"
[[ -e "$TMP/legacy-wt-old" ]] && fail "BL-947: down left the pre-WT_PARENT worktree on disk"
git -C "$l" worktree list | grep >/dev/null 'legacy-wt-old' && fail "BL-947: legacy-wt-old is still registered"
only_removed "$out" "$TMP/legacy-wt-old" \
  || fail "BL-947: down must report exactly the path it removed: $(removed_lines "$out")"

# The root participant spelled "./", which worktree-multi.sh accepts as the root too.
d2="$TMP/dotslash"
mk_root dotslash . 'WT_PARTICIPANTS="./"'
( cd "$d2" && bash "$WT" new old --branch wt/old --no-infra ) >/dev/null 2>&1 || fail "BL-947: new old (./) failed"
printf 'WT_PARTICIPANTS="./"\nWT_PARENT="../wts5"\n' > "$d2/.context/worktrees/config.env"
out="$(sweep "$d2" dotslash-wt-old)"
grep >/dev/null 'dotslash-wt-old' <<<"$out" && fail "BL-948: orphan-sweep reported the ./ root participant's live worktree: $out"
out="$(cd "$d2" && bash "$WT" down old 2>&1)" || fail "BL-947: down old (./) failed: $out"
git -C "$d2" worktree list | grep >/dev/null 'dotslash-wt-old' && fail "BL-947: down left the ./ root participant's worktree registered"
only_removed "$out" "$TMP/dotslash-wt-old" \
  || fail "BL-947: down old (./) must report exactly the path it removed: $(removed_lines "$out")"

# A participant that is not the root: its checkout is <dir>/<basename>.
s="$TMP/split"
mk_root split apps/backend 'WT_PARTICIPANTS="apps/backend"'
( cd "$s" && bash "$WT" new sx --branch wt/sx --no-infra ) >/dev/null 2>&1 || fail "BL-947: new sx failed"
# sy's checkout deleted without a prune, its wrapper kept: the checkout decides, not the wrapper.
( cd "$s" && bash "$WT" new sy --branch wt/sy --no-infra ) >/dev/null 2>&1 || fail "BL-948 fixture: new sy failed"
[[ -d "$TMP/split-wt-sy/backend" ]] || fail "BL-948 fixture: sy's checkout is not at $TMP/split-wt-sy/backend"
rm -rf "$TMP/split-wt-sy/backend"
printf 'WT_PARTICIPANTS="apps/backend"\nWT_PARENT="../wts3"\n' > "$s/.context/worktrees/config.env"
out="$(sweep "$s" split-wt-sx split-wt-sy)"
grep >/dev/null 'split-wt-sx' <<<"$out" && fail "BL-948: orphan-sweep reported the nested participant's live worktree: $out"
grep >/dev/null 'ORPHAN compose project: split-wt-sy' <<<"$out" \
  || fail "BL-948: a nested checkout gone with its wrapper kept must stay orphan-eligible: $out"
git_q -C "$s/apps/backend" worktree prune
out="$(cd "$s" && bash "$WT" down sx 2>&1)" || fail "BL-947: down sx failed: $out"
git -C "$s/apps/backend" worktree list | grep >/dev/null 'split-wt-sx' && fail "BL-947: down left the nested participant's pre-WT_PARENT worktree registered"
only_removed "$out" "$TMP/split-wt-sx" \
  || fail "BL-947: down sx must report exactly the path it removed: $(removed_lines "$out")"

# The field layout (command_center_ws): root and a sub-repo both participate and
# WT_PARENT already exists. Both repos register the one worktree: one list row.
f="$TMP/field"
mk_root field . 'WT_PARTICIPANTS=". cc"'
mkdir -p "$f/cc" && printf 'cc/\n' >> "$f/.gitignore"
( cd "$f/cc" && git_q init . && git_q config user.email t@example.com && git_q config user.name t \
  && echo hi > f.txt && git_q add -A && git_q commit -qm init )
( cd "$f" && bash "$WT" new fx --branch wt/fx --no-infra ) >/dev/null 2>&1 || fail "BL-947: new fx failed"
mkdir -p "$TMP/wts4/field-wt-fx/x"   # and a stray at the WT_PARENT path, no claim
printf 'WT_PARTICIPANTS=". cc"\nWT_PARENT="../wts4"\n' > "$f/.context/worktrees/config.env"
rows="$(cd "$f" && bash "$WT" list --porcelain 2>/dev/null | awk -F'\t' '$1 == "fx" {print $6}')"
[[ "$rows" == "$TMP/field-wt-fx"$'\n'"STRAY-DIR:$TMP/wts4/field-wt-fx" ]] \
  || fail "BL-947: list must show the field-layout worktree once at its own path, then the stray: $rows"
out="$(cd "$f" && bash "$WT" down fx 2>&1)" || fail "BL-947: down fx failed: $out"
[[ -e "$TMP/field-wt-fx" ]] && fail "BL-947: down left the field-layout worktree on disk"
only_removed "$out" "$TMP/field-wt-fx" || fail "BL-947: down fx must report exactly the path it removed: $(removed_lines "$out")"

if [[ "$failures" -eq 0 ]]; then echo "PASS: test-wt-parent.sh"; else echo "$failures failure(s)"; exit 1; fi
