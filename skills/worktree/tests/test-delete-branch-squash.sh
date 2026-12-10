#!/usr/bin/env bash
# test-delete-branch-squash.sh — `down --delete-branch` and a squash-merged PR.
#
# `git branch -d` refuses a branch whose commits are not ancestors of HEAD. A PR
# merged by SQUASH lands as one new commit, so its branch is never an ancestor
# and a team that squash-merges every PR kept every branch after teardown.
#
# The gate: when `-d` refuses, the branch is deleted only if its tip IS the head
# of a MERGED PR for that branch (gh pr list --head <br> --state merged). Any
# other outcome keeps it, and the warning names which case applied.
#
# Layer: the script boundary (`worktree.sh down` on a real git worktree), because
# the decision is the script's and its inputs are git refs plus one gh call. `gh`
# is a stub on PATH that honours --head and --state, so a call that dropped
# either filter (an OPEN PR at the same tip, a PR of another branch) turns a row
# red. No network, no docker daemon.
#
# Run with: bash skills/worktree/tests/test-delete-branch-squash.sh

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
WT="$DIR/../scripts/worktree.sh"
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }

TMP="$(mktemp -d)"; TMP="$(cd "$TMP" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export TMPDIR="$TMP/slots"; mkdir -p "$TMPDIR"

# docker: present and silent. gh: a separate dir so the "missing" row can leave it out.
BIN="$TMP/bin"; GHBIN="$TMP/ghbin"; mkdir -p "$BIN" "$GHBIN"
printf '#!/bin/sh\nexit 0\n' > "$BIN/docker"; chmod +x "$BIN/docker"
# The stub reads "<state> <branch> <oid>" lines from $GH_PRS and prints, one per
# line, the oids matching --state and --head: what `--jq '.[].headRefOid'` prints.
# GH_FAIL=1 makes it fail the way an unauthenticated gh does.
cat > "$GHBIN/gh" <<'GH'
#!/bin/sh
[ "${GH_FAIL:-0}" = 1 ] && { echo "gh: authentication required" >&2; exit 1; }
[ "$1 $2" = "pr list" ] || { echo "stub: unexpected gh $*" >&2; exit 2; }
[ -n "${GH_RAW:-}" ] && { printf '%s\n' "$GH_RAW"; exit 0; }
[ -e .git ] || { echo "stub: not run inside the participant repo ($PWD)" >&2; exit 1; }
head=""; state=""
while [ $# -gt 0 ]; do
  case "$1" in --head) head="$2"; shift ;; --state) state="$2"; shift ;; esac
  shift
done
[ -s "$GH_PRS" ] || exit 0
while read -r s b o; do
  [ "$s" = "$state" ] && [ "$b" = "$head" ] && echo "$o"
done < "$GH_PRS"
exit 0
GH
chmod +x "$GHBIN/gh"

# Real gh must not leak into the "missing" row: drop every PATH dir holding one.
nogh_path() {
  local d out=""
  while IFS= read -r d; do
    [[ -n "$d" && ! -x "$d/gh" ]] && out+="$d:"
  done < <(printf '%s\n' "$1" | tr ':' '\n')
  printf '%s\n' "${out%:}"
}

# Row: name | gh (stub|fail|missing) | PR lines | expect (deleted|kept) | pattern
#      the output must contain | flag:
#        busy   = the branch is also checked out in a second worktree, so `-d`
#                 refuses for a reason that is NOT "not fully merged": git's own
#                 text must be shown, and never the PR gate's "not merged into HEAD"
#        behind = the local branch is reset to its 2nd commit; the 3rd stays a
#                 local object (a PR head updated on the forge, then squashed)
#        lock   = refs/heads/wt/s.lock exists, so even `-D` fails
#        de     = `down` runs under LC_ALL=de_DE.UTF-8 (git translates its refusal)
#        blank  = gh prints only whitespace (no oid at all)
#      | pattern the output must NOT contain (optional)
#      The branch gets three commits; PR lines name them FIRST/SECOND/THIRD, the
#      branch tip as TIP, and a commit this clone does not have as FAKE.
row() {
  local name="$1" gh="$2" prs="$3" want="$4" pat="$5" flag="${6:-}" nopat="${7:-}"
  local P="$TMP/p$name" w first second third tip path out rc lc=""
  mkdir -p "$P/.context/worktrees" "$P/backend"
  printf 'WT_PARTICIPANTS="backend"\nWT_LINKS=""\nWT_PORT_VARS="DB_PORT=6400"\n' \
    > "$P/.context/worktrees/config.env"
  ( cd "$P/backend" && /usr/bin/git init -q . && /usr/bin/git config user.email t@example.com \
    && /usr/bin/git config user.name t && echo x > f && /usr/bin/git add -A \
    && /usr/bin/git commit -qm i ) >/dev/null 2>&1
  ( cd "$P" && bash "$WT" new s --branch wt/s --no-infra ) >/dev/null 2>&1
  w="$P-wt-s/backend"
  ( cd "$w" && for c in a b c; do echo "$c" > "$c" && /usr/bin/git add "$c" \
      && /usr/bin/git commit -qm "$c" || exit 1; done ) >/dev/null 2>&1
  first="$(/usr/bin/git -C "$w" rev-parse HEAD~2)"; second="$(/usr/bin/git -C "$w" rev-parse HEAD~1)"
  third="$(/usr/bin/git -C "$w" rev-parse HEAD)"
  [[ "$flag" == behind ]] && /usr/bin/git -C "$w" reset -q --hard HEAD~1
  tip="$(/usr/bin/git -C "$w" rev-parse HEAD)"
  prs="${prs//FIRST/$first}"; prs="${prs//SECOND/$second}"; prs="${prs//THIRD/$third}"
  prs="${prs//TIP/$tip}"; prs="${prs//FAKE/0123456789abcdef0123456789abcdef01234567}"
  printf '%s\n' "$prs" > "$TMP/prs-$name"
  [[ "$flag" == busy ]] && /usr/bin/git -C "$P/backend" worktree add -qf "$TMP/busy-$name" wt/s >/dev/null 2>&1
  [[ "$flag" == lock ]] && : > "$P/backend/.git/refs/heads/wt/s.lock"
  [[ "$flag" == de ]] && lc=de_DE.UTF-8

  case "$gh" in
    missing) path="$(nogh_path "$BIN:$PATH")" ;;
    *)       path="$BIN:$GHBIN:$PATH" ;;
  esac
  out="$( cd "$P" && GH_PRS="$TMP/prs-$name" GH_FAIL="$([[ $gh == fail ]] && echo 1 || echo 0)" \
          GH_RAW="$([[ $flag == blank ]] && printf ' ')" \
          env ${lc:+LC_ALL=$lc LANG=$lc} PATH="$path" bash "$WT" down s --force --delete-branch 2>&1 )"; rc=$?
  out="$(grep -i 'branch' <<<"$out")"   # the teardown chatter is not this test's subject
  [[ "$rc" -eq 0 ]] || fail "$name: the teardown succeeded, so down must exit 0, got $rc: $out"
  if /usr/bin/git -C "$P/backend" show-ref --verify --quiet refs/heads/wt/s; then
    [[ "$want" == kept ]] || fail "$name: wt/s must be deleted, it was kept: $out"
  else
    [[ "$want" == deleted ]] || fail "$name: wt/s must be kept, it was deleted: $out"
  fi
  grep -qiE "$pat" <<<"$out" || fail "$name: output must match /$pat/, got: $out"
  if [[ -n "$nopat" ]] && grep -qiE "$nopat" <<<"$out"; then
    fail "$name: output must NOT match /$nopat/, got: $out"
  fi
  if [[ "$flag" == busy ]] && grep -qi 'not merged into HEAD' <<<"$out"; then
    fail "$name: git refused for another reason, yet the PR gate's text replaced it: $out"
  fi
}

BUSY='kept branch wt/s .*(used by worktree|checked out at)'
row merged   stub    'merged wt/s TIP'                      deleted 'deleted branch wt/s .*merged PR'
row twoprs   stub    $'merged wt/s FIRST\nmerged wt/s TIP'   deleted 'deleted branch wt/s .*merged PR'
row moved    stub    'merged wt/s FIRST'                    kept    'kept branch wt/s .*moved past the merged PR head'
row behind   stub    'merged wt/s THIRD'                    kept    'kept branch wt/s .*behind the merged PR head' behind
row behind2  stub    $'merged wt/s THIRD\nmerged wt/s FIRST' kept    'kept branch wt/s .*behind the merged PR head' behind
row behind3  stub    $'merged wt/s THIRD\nmerged wt/s FAKE'  kept    'kept branch wt/s .*behind the merged PR head' behind
row differs  stub    'merged wt/s FAKE'                     kept    'kept branch wt/s .*differs from the merged PR head'
row mixed    stub    $'merged wt/s FIRST\nmerged wt/s FAKE'  kept    'kept branch wt/s .*differs from the merged PR head' '' 'did not merge'
row mixed2   stub    $'merged wt/s FAKE\nmerged wt/s FIRST'  kept    'kept branch wt/s .*differs from the merged PR head' '' 'did not merge'
row superstr stub    'merged wt/s 0TIP'                     kept    'kept branch wt/s .*differs from the merged PR head'
row open     stub    'open wt/s TIP'                        kept    'kept branch wt/s .*no merged PR'
row other    stub    'merged wt/other TIP'                  kept    'kept branch wt/s .*no merged PR'
row none     stub    ''                                     kept    'kept branch wt/s .*no merged PR'
row ghfail   fail    'merged wt/s TIP'                      kept    'kept branch wt/s .*gh failed'
row nogh     missing 'merged wt/s TIP'                      kept    'kept branch wt/s .*gh is not installed'
row busy     stub    'merged wt/s TIP'                      kept    "$BUSY" busy
row busynopr stub    ''                                     kept    "$BUSY" busy
row busynogh missing 'merged wt/s TIP'                      kept    "$BUSY" busy
row blank    stub    ''                                     kept    'kept branch wt/s in backend — [a-z]' blank
row locked   stub    'merged wt/s TIP'                      kept    'kept branch wt/s .*git branch -D failed.*lock' lock
# The squash gate reads git's English refusal, so it must not depend on the
# caller's locale. Only meaningful where git ships a German translation.
/usr/bin/git init -q "$TMP/locale-probe" 2>/dev/null
if [[ "$(LC_ALL=de_DE.UTF-8 LANG=de_DE.UTF-8 git -C "$TMP/locale-probe" branch -d no-such-branch 2>&1)" == Fehler* ]]; then
  row de     stub    'merged wt/s TIP'                      deleted 'deleted branch wt/s .*merged PR' de
else
  echo "SKIP de: this host's git has no German translation, so the locale row cannot run"
  de_note=" (locale row skipped)"
fi

if [[ "$failures" -gt 0 ]]; then
  echo "$failures failure(s)"
  exit 1
fi
echo "OK — delete-branch squash gate: merged-PR tip deleted; behind, moved, differs, open, other-branch, none, gh failing, gh missing, a non-merge refusal and a failing -D kept with the reason; mixed heads say differs; translated git still gated${de_note:-}"
