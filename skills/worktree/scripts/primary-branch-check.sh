#!/usr/bin/env bash
# primary-branch-check.sh — name each primary checkout of a project that sits on a branch
# other than its default, with the date it moved there (BL-1004). A session that starts in
# such a checkout commits onto that branch without noticing: one frontend stayed on a sketch
# branch for five weeks while later sessions committed real work onto it.
#
# Repos: the project root when it is a git repo, plus each immediate child that is. Only
# primary checkouts (git dir == common dir); a linked worktree on a branch is the normal
# case. Silent for a detached HEAD, for a repo whose default cannot be known (origin/HEAD,
# else a local main, else master), and when a live plan (.context/plans/, not _archive/)
# names the branch as a whole word (letters, digits and . _ / - bound it).
# The date is the newest reflog move to the branch (`checkout: moving from X to <branch>`).
#
# Usage: primary-branch-check.sh [--root <project-dir>]   (default: find_project_root)
# Prints one line per checkout named; exits 0, 2 on a wrong argument. Read-only.
set -uo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../conventions/scripts" && pwd -P)/_lib.sh"

ROOT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --root) ROOT="${2:?--root needs a value}"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done
[ -n "$ROOT" ] || ROOT="$(find_project_root)"
ROOT="$(cd "$ROOT" && pwd -P)" || exit 0

default_branch() { # repo
  local d
  d="$(git -C "$1" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" && { printf '%s\n' "${d#origin/}"; return; }
  for d in main master; do
    git -C "$1" show-ref -q --verify "refs/heads/$d" && { printf '%s\n' "$d"; return; }
  done
}

plan_names() { # branch — a live plan names it as a whole word
  local plans="$ROOT/.context/plans" re
  [ -d "$plans" ] || return 1
  re="$(printf '%s' "$1" | sed 's/[][\.*^$+?(){}|]/\\&/g')"
  grep -rqE --exclude-dir=_archive "(^|[^A-Za-z0-9._/-])$re([^A-Za-z0-9._/-]|\$)" "$plans" 2>/dev/null
}

repos=()
[ -e "$ROOT/.git" ] && repos+=("$ROOT")
for d in "$ROOT"/*/; do
  [ -e "${d}.git" ] && repos+=("${d%/}")
done

now="$(date +%s)"
for r in ${repos[@]+"${repos[@]}"}; do
  gd="$(git -C "$r" rev-parse --absolute-git-dir 2>/dev/null)" || continue
  cd_="$(git -C "$r" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || continue
  [ "$gd" = "$cd_" ] || continue
  branch="$(git -C "$r" symbolic-ref -q --short HEAD 2>/dev/null)" || continue
  def="$(default_branch "$r")"
  [ -n "$def" ] && [ "$branch" != "$def" ] || continue
  plan_names "$branch" && continue
  ts="$(git -C "$r" reflog --date=unix --format='%gd %gs' HEAD 2>/dev/null \
        | awk -v b="$branch" '{ t = $1; gsub(/[^0-9]/, "", t); sub(/^[^ ]* /, "") } /^checkout: moving from / && substr($0, length($0) - length(b) - 3) == " to " b { print t; exit }')"
  if [ -n "$ts" ]; then
    days=$(( (now - ts) / 86400 ))
    since="since $(date -u -r "$ts" +%Y-%m-%d 2>/dev/null || date -u -d "@$ts" +%Y-%m-%d) ($days days)"
  else
    since="since an unknown date"
  fi
  echo "$r: primary checkout on branch '$branch' $since, not '$def', and no plan in .context/plans names it. Commits here land on '$branch'."
done
exit 0
