#!/usr/bin/env bash
# worktree.sh — create and destroy fully isolated worktrees, one path only.
#
# WHY THIS EXISTS. The skill used to *describe* a recipe and leave each project
# to hand-write its own worktree-up.sh. Every project then implemented it
# differently and wrong: images pinned to the main project, container names that
# could not be namespaced, ports that could not move, teardowns that skipped the
# resources no `compose down` reclaims. Measured across a real workspace, all 15
# projects with a compose file shipped a stack that could not run a second copy
# of itself. A recipe that every reader implements differently is not a recipe.
#
# So the mechanism lives HERE, and a project supplies only parameters
# (.context/worktrees/config.env). There is no tier interview and no tier
# decision: a worktree is born with its full isolated stack, always. `--no-infra`
# is the explicit opt-out for the rare code-only case.
#
# Usage:
#   worktree.sh new  <slug> --branch <branch> [--base <commit-ish>] [--repo R]... [--no-infra] [--slot N]
#   worktree.sh up   <slug>
#   worktree.sh down <slug> [--keep-dir] [--force] [--reap] [--delete-branch]
#   worktree.sh list [--porcelain]
#
#   new  : fork the branch from --base (default: the repo's default branch tip,
#          never the ambient checkout), allocate a free port slot, create one git worktree per participant,
#          link the unversioned wrapper files, bring the isolated stack up.
#   up   : bring an EXISTING worktree's stack back on its recorded slot. Without
#          it, a worktree whose stack is down has no way back and the directory
#          is stranded — the state a failed `down` leaves behind.
#   down : tear the stack down and reclaim what compose does not (untagged
#          layers, the network), verify nothing else is left attributable to the
#          slug, then remove the directory. A volume that is name-pinned or
#          mounted by another project is KEPT: down runs without -v and warns
#          "keeping volume".
#          --force discards uncommitted work (git refuses otherwise). NEVER pass
#          it without the user asking: it destroys work no one can recover.
#          Host processes still holding the directory are REPORTED, never killed;
#          --reap opts into killing them, always by PID and only the ones just
#          reported. There is deliberately no way to kill by name: `pkill vite`
#          takes the main tree's dev server and every sibling project's with it.
#          --delete-branch also deletes the worktree's branch in each participant
#          repo, with `git branch -d` — which refuses an unmerged branch. A
#          refused branch is deleted (-D) only when its tip equals the head of a
#          MERGED PR for it (`gh pr list`), the squash-merge case; otherwise it is
#          kept and the warning says why (no merged PR; tip behind, past or
#          unlike its head; gh missing or failing). A refusal for any other
#          reason is printed in git's words. Only the
#          branch `new` created is ever a candidate: it is recorded in .wt-branch
#          at creation, and a checkout that has since moved on is skipped with a
#          warning rather than having its current branch deleted. When .wt-branch
#          is missing or empty the branch cannot be named at all: that is REFUSED
#          with exit 3, never reported as success — the teardown itself still
#          completes, and 3 is not 1 (a failed teardown) for that reason.
#          Default off:
#          the branch is the only trace a torn-down worktree leaves, and deleting
#          it by default would destroy unmerged work. This deliberately does NOT
#          merge anything — an unrequested merge consumes the review window the
#          worktree existed to create.
#   list : every worktree with slot, branch, stack state, and whether it holds
#          uncommitted work. --porcelain emits one tab-separated record per
#          worktree for a supervising agent to parse. Also flags an unclaimed
#          slot whose port is still held (PORT-HELD): a host process outlived
#          its worktree, and that is why the next `new` skips or collides there.
#
# SUPERVISION. These worktrees are created and destroyed by an agent, not by a
# person reading errors at a prompt. So every state must be both recoverable and
# legible: `list --porcelain` reports what is actually true, `up` recovers a
# stack that went down, and a claim is released only when the worktree is really
# gone — never leaving a slot free while its directory still exists.
#
# Config (.context/worktrees/config.env), all optional except WT_PARTICIPANTS:
#   WT_PARTICIPANTS   "backend frontend"     repos that can participate
#                     ". backend frontend"   the ROOT repo participates too: $DEST is
#                                            itself a checkout of it, the others nest
#                                            inside, and the worktree owns its own
#                                            .context/ so find_project_root stops there
#                                            instead of walking back into the main tree.
#                                            Position does not matter — the root token is
#                                            always created first. WT_LINKS/WT_COPIES
#                                            entries that checkout already carries are
#                                            skipped with a notice (BL-259)
#   WT_LINKS          "docker-compose.yml dev.sh .docker"
#                                            unversioned wrapper paths to symlink
#   WT_COPIES         "backend/poetry.lock"  same, but COPIED — for files a Docker
#                                            build context reads (it cannot follow a
#                                            symlink that escapes the context)
#   WT_SERVICES       "db backend"           services to start (must cover every
#                                            profile-less compose service)
#   WT_SERVICES_BY_HOOK "backend-test # <what starts it>"
#                                            profile-gated services that legitimately
#                                            run here; allowlist for the running check
#   WT_SERVICES_EXCLUDE "heavy-svc # <reason>"
#                                            profile-less services deliberately NOT
#                                            started; the reason is required
#   WT_ENV_RENDER     "frontend/.env.local"  host env files rendered per slot from
#                                            .context/worktrees/env-templates/<path>.tmpl
#   WT_PORT_VARS      "DB_PORT=4400 BACKEND_PORT=4500"
#                                            var=dev-base pairs; slot N adds N*WT_PORT_STRIDE
#   WT_PORT_STRIDE    100                    per-slot offset
#   WT_MAX_SLOTS      9
#   WT_SUFFIX_VAR     WT_SUFFIX              var carrying -<slug> into container_name
#   WT_SEED_CMD       ""                     shell run inside the new stack to seed data
#   WT_READY_CMD      ""                     shell that must succeed before seeding
#   WT_POST_CMD       ""                     shell run after seeding (E2E template, fixtures)
#   WT_PRE_DOWN_CMD   ""                     shell run in the worktree BEFORE the Docker
#                                            teardown; its failure is reported, not fatal
#   WT_PARENT         ""                     where worktrees live, relative to the project
#                                            root or absolute; empty = beside it
#                                            (<root>/../<project>-wt-<slug>). "../_worktrees"
#                                            gives <root>/../_worktrees/<project>-wt-<slug>;
#                                            `new` creates the directory. The sweeps read it too.
#                                            Setting or changing it moves only NEW worktrees; an
#                                            existing one is still found by its path in `git
#                                            worktree list` (BL-947)

set -uo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
. "$(cd "$SELF_DIR/../../conventions/scripts" && pwd -P)/_lib.sh"
. "$SELF_DIR/wt-common.sh"   # wt_usage (also in the check-*.sh scripts), wt_default_start (also in worktree-multi.sh)
. "$SELF_DIR/wt-config.sh"   # wt_parent_resolve (WT_PARENT), shared with the sweeps
set +e   # this script reports and decides; it does not want inherited errexit

SWEEP="$SELF_DIR/orphan-sweep.sh"
MULTI="$SELF_DIR/worktree-multi.sh"

cmd="${1:-}"; shift 2>/dev/null
# Before config loading: reading the usage must work in any directory.
for _a in "$cmd" "$@"; do
  case "$_a" in -h|--help) wt_usage "${BASH_SOURCE[0]}"; exit 0 ;; esac
done
case "$cmd" in new|up|down|list) ;; *) wt_usage "${BASH_SOURCE[0]}"; exit 2 ;; esac

ROOT="$(find_project_root)"
PROJECT="$(basename "$ROOT")"
CONFIG="$ROOT/.context/worktrees/config.env"

# --- defaults, then the project's own values ---
WT_PARTICIPANTS=""; WT_LINKS=""; WT_COPIES=""; WT_SERVICES=""
WT_SERVICES_BY_HOOK=""; WT_SERVICES_EXCLUDE=""; WT_ENV_RENDER=""
WT_PORT_VARS=""; WT_PORT_STRIDE=100; WT_MAX_SLOTS=9
WT_SUFFIX_VAR="WT_SUFFIX"; WT_SEED_CMD=""; WT_READY_CMD=""; WT_POST_CMD=""; WT_PRE_DOWN_CMD=""; WT_PARENT=""
# `set -a` so everything the project defines here is EXPORTED. WT_READY_CMD and
# WT_SEED_CMD run in a subshell, so a plain shell variable would be empty there
# — a profile that referenced its own $WT_DB_USER probed as an empty role, never
# became ready, and rolled back after 60s. Exporting makes a project's own
# config values usable by its own commands, which is the least surprising rule.
set -a
# A project may declare WT_PROFILE="<name>" to LOAD a family profile from this
# skill rather than copy it. Loaded first so the project's own config.env wins
# on every line — the override path is "state the value plus the reason".
#
# Copying was the old shape and it did not work: this script read only
# config.env, so a fix to the profile reached zero existing projects and each
# project quietly held its own drifted copy of "the family default" — the same
# failure the shipped mechanism was built to end, one level up.
#
# grep, not source, for the peek: config.env has not been vetted yet at this
# point, and reading one declarative line is all that is needed to find the
# profile.
if [[ -f "$CONFIG" ]]; then
  _prof="$(sed -n 's/^[[:space:]]*WT_PROFILE=["'"'"']\{0,1\}\([A-Za-z0-9._-]*\).*/\1/p' "$CONFIG" | sed -n 1p)"
  if [[ -n "$_prof" ]]; then
    _profile_file="$SELF_DIR/../assets/profiles/$_prof.defaults.env"
    if [[ -f "$_profile_file" ]]; then
      . "$_profile_file"
    else
      set +a
      die "config.env declares WT_PROFILE=\"$_prof\" but no such profile ships with this skill (looked for $_profile_file)"
    fi
  fi
  . "$CONFIG"
fi
set +a

# A profile is a template with holes in it. Filling none of them and running
# anyway is the failure mode a copied profile invites: the readiness probe then
# authenticates as a role literally named CHANGEME_user, times out after 60s and
# rolls the whole create back, reporting nothing about why.
_unfilled=""
for _v in WT_PARTICIPANTS WT_DB_USER WT_DB_NAME WT_LINKS WT_PORT_VARS WT_SERVICES; do
  case "${!_v:-}" in *CHANGEME*) _unfilled="$_unfilled $_v" ;; esac
done
if [[ -n "$_unfilled" ]]; then
  err "config.env still carries profile placeholders:$_unfilled"
  err "Fill them from the project's compose file (DB identity), a live port probe"
  err "(port band) and a deliberate decision (participants, services). Config: $CONFIG"
  exit 2
fi

# The upper bound of every slot (VALID_SLOT, the allocator, list's PORT-HELD scan).
# A typo here read as an unbound variable inside VALID_SLOT's arithmetic, and
# list and up exited 0 with no message (BL-803). The digit form of VALID_SLOT.
[[ "${WT_MAX_SLOTS-}" =~ ^[1-9][0-9]{0,3}$ ]] \
  || die "WT_MAX_SLOTS must be a positive integer (at most 4 digits), got '${WT_MAX_SLOTS-}'. Config: $CONFIG"

SLUG=""; BRANCH=""; BASE=""; SLOT=""; NO_INFRA=false; KEEP_DIR=false; FORCE=false; PORCELAIN=false; REAP=false; DELETE_BRANCH=false
REPOS=()
[[ $# -gt 0 && "$1" != -* ]] && { SLUG="$1"; shift; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --branch) BRANCH="${2-}"; shift 2 ;;
    --base)   BASE="${2-}"; shift 2 ;;
    --repo)   REPOS+=("${2-}"); shift 2 ;;
    --slot)   SLOT="${2-}"; shift 2 ;;
    --no-infra) NO_INFRA=true; shift ;;
    --keep-dir) KEEP_DIR=true; shift ;;
    --force) FORCE=true; shift ;;
    --reap) REAP=true; shift ;;
    --delete-branch) DELETE_BRANCH=true; shift ;;
    --porcelain) PORCELAIN=true; shift ;;
    *) die "unknown argument: $1" ;;
  esac
done

if [[ -n "$WT_PARENT" ]]; then
  [[ "$cmd" == new ]] && { mkdir -p "$(wt_parent_resolve "$ROOT" "$WT_PARENT")" || die "cannot create WT_PARENT directory: $WT_PARENT (config: $CONFIG)"; }
  WT_PARENT_DIR="$(wt_parent_resolve "$ROOT" "$WT_PARENT")"
else
  WT_PARENT_DIR="$ROOT/.."
fi
DEST_FOR() { printf '%s/%s-wt-%s\n' "$WT_PARENT_DIR" "$PROJECT" "$1"; }
# Every worktree directory of this project. First each one git has registered
# under the <project>-wt-<slug> name, wherever it is: one made before WT_PARENT
# was set (or changed) lives where the old value put it, and finding worktrees
# only through the current value made `down` skip it and still report it
# removed (BL-947). The root participant's checkout IS the directory; another
# participant's sits at <dir>/<basename>. A registration whose directory is gone
# (git: prunable) is no worktree. Then each WT_PARENT entry git does not know: a
# stray directory (STRAY-DIR in `list`) never hides the registered worktree, and
# a slug with no registration still resolves to WT_PARENT. Compared resolved:
# git prints real paths. A subshell with fd 9 closed: the slot lock's holders
# call this, and a git it starts must not keep the lock (acquire_slot_lock).
WT_DIRS() (
  exec 9>&-
  local d pp p seen=$'\n'
  for pp in $WT_PARTICIPANTS; do
    while IFS= read -r p; do
      [[ "$pp" == . || "$pp" == ./ ]] || p="${p%/*}"   # both spellings of the root, as worktree-multi.sh
      [[ "${p##*/}" == "$PROJECT"-wt-* && -d "$p" && "$seen" != *$'\n'"$p"$'\n'* ]] || continue
      printf '%s\n' "$p"; seen="$seen$p"$'\n'
    done < <(git -C "$ROOT/$pp" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
  done
  for d in "$WT_PARENT_DIR/$PROJECT"-wt-*; do
    [[ -d "$d" && "$seen" != *$'\n'"$(cd "$d" && pwd -P)"$'\n'* ]] && printf '%s\n' "$d"
  done
)
WT_DIR_FOR() {  # slug -> its directory from WT_DIRS, else where WT_PARENT puts it
  local d
  while IFS= read -r d; do
    [[ "${d##*/}" == "$PROJECT-wt-$1" ]] && { printf '%s\n' "$d"; return 0; }
  done < <(WT_DIRS)
  DEST_FOR "$1"
}
# The compose project name, normalised the way Compose requires
# (compose_project_name, _lib.sh). Only this name: DEST_FOR and the slot dir keep
# the raw directory name.
PROJ_FOR() { printf '%s-wt-%s\n' "$(compose_project_name "$PROJECT")" "$1"; }

# Defined above `list`, which reads it for the PORT-HELD row (BL-376).
port_env() {
  local slot="$1" pair var base
  for pair in $WT_PORT_VARS; do
    var="${pair%%=*}"; base="${pair##*=}"
    printf '%s=%s\n' "$var" "$(( base + slot * WT_PORT_STRIDE ))"
  done
}

# ---------------------------------------------------------------- list
#
# Reports what is TRUE, not what was intended: a directory can exist with its
# stack down (a failed teardown leaves exactly that), and a worktree can hold
# uncommitted work that blocks its own removal. A supervising agent needs both
# facts before it decides anything, so both are columns.
SLOTDIR_FOR() { printf '%s/aidex-wt-slots-%s\n' "${TMPDIR:-/tmp}" "$PROJECT"; }

# The claim directory is shared, mutable state in /tmp. Its path is deliberately
# NOT uid-scoped: scoping it would be tidier, but it makes every existing claim
# invisible, and a live worktree's `down` would then find no slot recorded. What
# is checked instead is that the directory is ours and is not a symlink.
ensure_slotdir() {
  local d; d="$(SLOTDIR_FOR)"
  [[ -L "$d" ]] && die "refusing slot directory $d: it is a symlink"
  mkdir -p "$d" 2>/dev/null
  [[ -d "$d" ]] || die "could not create the slot directory $d"
  [[ -O "$d" ]] || die "refusing slot directory $d: it is not owned by this user"
  printf '%s' "$d"
}

# A dangling symlink named `slot-N` turns this write into an arbitrary-file
# create/truncate as the invoking user -- and, because a dangling symlink is not
# `-e`, the same slot also reads as FREE to the allocator.
write_claim() {  # write_claim <slotdir> <slot> <slug>
  local f="$1/slot-$2"
  [[ -L "$f" ]] && die "refusing claim $f: it is a symlink, not a claim file"
  printf '%s %s %s\n' "$$" "$3" "$(proc_start "$$")" > "$f"
}
# A claim is `<pid> <slug> <start>`. The PID alone is not the run: once it exits
# the PID is reused, and a bare `kill -0` then kept an abandoned claim alive for
# as long as the unrelated process lived (worktree-c40). One token, because `ps`
# pads the date differently across platforms. In UTC: `ps` prints local time, and
# a claim written in one zone read as dead in another, so a live run was reaped.
proc_start() { ( exec 9>&-; TZ=UTC LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | tr -d ' ' ); }
claim_live() {  # claim_live <pid> <start>: is the run that wrote the claim still running?
  kill -0 "$1" 2>/dev/null || return 1
  # A two-field claim written before the start time was recorded: the PID is all there is.
  [[ -z "$2" || "$(proc_start "$1")" == "$2" ]]
}
slot_taken() { [[ -e "$1/slot-$2" || -L "$1/slot-$2" ]]; }
# The claim is not the only record of a held slot (BL-929): a worktree whose claim
# was gone from /tmp still had `.wt-slot` = 1, and `new` handed slot 1 to the next
# one. String equality to a slot the caller has validated, never arithmetic: the
# file is untrusted, and only a value that IS the slot holds it.
SLOT_SIBLING() {  # slot -> slug of a worktree whose .wt-slot records it
  local d
  while IFS= read -r d; do
    [[ "$(cat "$d/.wt-slot" 2>/dev/null)" == "$1" ]] || continue
    d="${d##*/}"; printf '%s' "${d#"${PROJECT}-wt-"}"; return 0
  done < <(WT_DIRS)
  return 1
}

# A kernel lock (`lock_take`, perl flock) on `<slotdir>/.flock`, one section at a
# time: take, decide, write the claim, drop. Its two predecessors each had a
# stale state to recover from. The bare `mkdir` carried no owner, so one
# interrupted `new` wedged allocation until somebody removed it by hand; the
# PID-anchored symlink after it reclaimed a dead owner's lock, and every reclaim
# (a bare `rm`, then a second "ticket" link) let two contenders both end up
# holding it (worktree-c32). A flock dies with its holder: nothing is reclaimed,
# so there is nothing to race over. A new file name, because `>>` on a dangling
# `.lock -> <pid>` left by the old scheme would create a file named after the PID.
# The section is held only around the reservation, never across the stack start
# (a whole-run lock was the earlier defect). Anything that may outlive this
# script must not inherit fd 9, or it keeps the lock after the script is killed.
# In a `$( )` the subshell itself holds fd 9, so `cmd 9>&-` is not enough there:
# the substitution runs `exec 9>&-` first (and `exec cmd 9>&-` does not close it
# on bash 3.2, which saves fd 9 without close-on-exec). Direct children (lsof)
# take a plain `9>&-`. The reaper's `docker ps` is also bounded (with_timeout).
# AIDEX_WT_LOCK_WAIT (seconds, default 30) exists ONLY so the regression tests can
# assert "a live holder is waited for" in a second. Never set in normal use.
acquire_slot_lock() {  # acquire_slot_lock <slotdir>
  lock_take "$1/.flock" "${AIDEX_WT_LOCK_WAIT:-30}" || exit 2
}
release_slot_lock() { lock_drop; }
CLAIMED_SLOT() {  # slug -> slot number held in the claim files, or ""
  local sl f
  for f in "$(SLOTDIR_FOR)"/slot-*; do
    [[ -e "$f" ]] || continue
    [[ "$(awk '{print $2}' "$f" 2>/dev/null)" == "$1" ]] || continue
    sl="$(basename "$f")"; sl="${sl#slot-}"
    # The value returned here reaches `$(( ))` in port_env. A claim directory
    # under a shared /tmp is writable by anything running as this user, so the
    # FILENAME is untrusted input -- and arithmetic evaluation does execute an
    # array-subscript payload like `a[$(cmd)]`. A claim that is not a plain
    # number is not a slot.
    [[ "$sl" =~ ^[0-9]+$ ]] || continue
    printf '%s' "$sl"; return 0
  done
  return 1
}
# A worktree slot: an integer in 1..WT_MAX_SLOTS (slot 0 is the main tree). The
# rule for --slot, the slot `up` reads and the slot column of a worktree's `list`
# row; `down` uses the same digit form without the range (see there). Digits with
# no leading zero, at most 4: `08` is an octal error inside `[[ -ge ]]`, `03`
# names a claim file (slot-03) no lookup of slot-3 finds, and 2^64+1 wraps back
# into range. The regex already rules out 0, so only the upper bound is checked.
VALID_SLOT() { [[ "$1" =~ ^[1-9][0-9]{0,3}$ ]] && (( 10#$1 <= WT_MAX_SLOTS )); }
# WT_PARTICIPANTS may name a NESTED repo ("apps/backend"), whose checkout lands
# at $DEST/backend. Anything that starts from a basename and needs the repo back
# must come through here -- resolving it by hand at each site is what produced
# three separate silent skips.
PARTICIPANT_PATH() {  # basename -> the WT_PARTICIPANTS entry it came from, or ""
  local want="$1" pp
  for pp in $WT_PARTICIPANTS; do
    [[ "$(basename "$pp")" == "$want" ]] && { printf '%s' "$pp"; return 0; }
  done
  return 1
}

# The participants' status lines, and the root checkout's when $DEST is one.
# Both refusal sites print this; writing the loop twice is how the root half
# was missed at one of them.
DIRTY_LINES() {  # dest -> "<label> <porcelain line>" per uncommitted change
  local d="$1" pp b
  for pp in $WT_PARTICIPANTS; do
    b="$(basename "$pp")"; [[ -d "$d/$b" ]] || continue
    git -C "$d/$b" status --porcelain 2>/dev/null | sed "s|^|    $b |"
  done
  # $DEST itself, when it is a root-repo checkout rather than a plain directory
  # (BL-267). It is not in WT_PARTICIPANTS, so without this the refusal that
  # protects uncommitted work could not see the work it was protecting, and the
  # message named nothing.
  [[ -f "$d/.git" ]] && git -C "$d" status --porcelain 2>/dev/null | sed "s|^|    (root checkout) |"
  return 0
}

# The `worktree-multi.sh remove` arguments `new`'s rollback and `down` share, in
# REMOVE_ARGS; each caller adds its own --force. Without --copy, a root-level
# WT_COPIES entry survives the removal and $DEST stays non-empty.
remove_args() {
  local c
  REMOVE_ARGS=(remove --slug "$SLUG" --dest "$DEST" --skip-teardown)
  for c in $WT_COPIES; do REMOVE_ARGS+=(--copy "$c"); done
}

IS_DIRTY() {  # dest -> 0 when any participant has uncommitted or untracked work
  [[ -n "$(DIRTY_LINES "$1")" ]]
}

if [[ "$cmd" == "list" ]]; then
  found=0
  HAVE_DOCKER=true
  command -v docker >/dev/null 2>&1 \
    || { HAVE_DOCKER=false; warn "docker is not on PATH — STACK shows '?' (unknown), not down"; }
  hdr() { $PORCELAIN && return 0; [[ "$found" -eq 0 ]] && printf '%-20s %-5s %-28s %-9s %-7s %s\n' SLUG SLOT BRANCH STACK DIRTY DIR; }
  while IFS= read -r d; do
    [[ -d "$d" ]] || continue
    hdr; found=1
    sg="$(basename "$d")"; sg="${sg#"${PROJECT}-wt-"}"

    # A directory is not a worktree. A dev server that outlived the teardown
    # rewrote frontend/.vite/deps/ and so recreated the tree it had been started
    # in; `list` then showed a row for something git has never heard of, and an
    # agent reading that row would try to `up` a worktree that does not exist.
    #
    # BOTH signals must be absent, and that is the whole difficulty: either one
    # alone marks ordinary states as stray. `--keep-dir` deliberately leaves the
    # directory with its claim, and a failed removal leaves exactly the same
    # shape — the claim is held precisely so the state stays resumable. Absent
    # registration alone would condemn both.
    #
    # $d comes from a glob rooted at "$ROOT/.." so it is not canonical; git
    # prints resolved paths, and comparing the two forms directly matches
    # nothing.
    #
    # The SOURCE repo is at "$ROOT/<participant>" with the participant's full
    # relative path — that is where worktree-multi.sh runs `worktree add`, and a
    # nested participant like `apps/backend` does not live at "$ROOT/backend".
    # Its worktree copy, though, is at "$DEST/<basename>", which is why the grep
    # anchors on the directory and not on a full path.
    dr="$( cd "$d" && pwd -P )"
    registered=false
    for pp in $WT_PARTICIPANTS; do
      git -C "$ROOT/$pp" worktree list --porcelain 2>/dev/null \
        | D="$dr" awk '$0 == "worktree " ENVIRON["D"] || index($0, "worktree " ENVIRON["D"] "/") == 1 { f = 1 } END { exit !f }' \
        && { registered=true; break; }
    done
    if ! $registered && ! CLAIMED_SLOT "$sg" >/dev/null; then
      if $PORCELAIN; then printf '%s\t-\t-\t-\tno\tSTRAY-DIR:%s\n' "$sg" "$d"
      else warn "'$sg' is a directory with no git worktree and no slot claim — something recreated it after the teardown; it is not a worktree: $d"; fi
      continue
    fi

    # An empty field would collapse under a consumer's `IFS=$'\t' read`, shifting
    # every column after it: `cat` of an empty .wt-slot succeeds (`new --no-infra`
    # writes one) and a detached HEAD prints an empty branch, so each is checked
    # by its value, not for failure: the slot must be a slot (VALID_SLOT, which
    # also rejects garbage, BL-776), the branch non-empty. A nested participant's
    # checkout is at $d/<basename>, not at $d/<its full path>.
    slot="$(cat "$d/.wt-slot" 2>/dev/null)"
    VALID_SLOT "$slot" || slot="$(CLAIMED_SLOT "$sg")"
    VALID_SLOT "$slot" || slot='-'
    br="$(git -C "$d/$(basename "$(echo "$WT_PARTICIPANTS" | awk '{print $1}')")" branch --show-current 2>/dev/null)"
    [[ -n "$br" ]] || br='-'
    if $HAVE_DOCKER; then
      n_up="$(docker ps -q --filter "label=com.docker.compose.project=$(PROJ_FOR "$sg")" 2>/dev/null | wc -l | tr -d ' ')"
      stack="down"; [[ "${n_up:-0}" -gt 0 ]] && stack="up:$n_up"
    else
      stack="?"   # unknown, never `down`: the stack may be running (BL-890)
    fi
    dirty=no; IS_DIRTY "$d" && dirty=YES
    if $PORCELAIN; then
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$sg" "$slot" "$br" "$stack" "$dirty" "$d"
    else
      printf '%-20s %-5s %-28s %-9s %-7s %s\n' "$sg" "$slot" "$br" "$stack" "$dirty" "$d"
    fi
  done < <(WT_DIRS)
  # A claim with no directory is a leak the agent must see, not a silent oddity.
  for f in "$(SLOTDIR_FOR)"/slot-*; do
    [[ -e "$f" ]] || continue
    cs="$(awk '{print $2}' "$f" 2>/dev/null)"
    [[ -d "$(WT_DIR_FOR "$cs")" ]] && continue
    found=1
    # The claim's number by the slot rule, as for a worktree row (BL-804).
    ms="$(basename "$f")"; ms="${ms#slot-}"; VALID_SLOT "$ms" || ms='-'
    if $PORCELAIN; then printf '%s\t%s\t-\t-\tno\tMISSING-DIR\n' "$cs" "$ms"
    else warn "claim for '$cs' (slot $ms) has no directory — run: worktree.sh down $cs"; fi
  done
  # A slot nobody claims whose port is still held (BL-376): the tree is gone and a
  # host process — a Vite dev server, in this family — survived the teardown. It is
  # the row that explains why the next `new` will skip or collide on that slot,
  # and without it nothing on screen names the holder. By listener, never by name.
  if [[ -n "$WT_PORT_VARS" ]] && command -v lsof >/dev/null 2>&1; then
    for cand in $(seq 1 "$WT_MAX_SLOTS"); do
      slot_taken "$(SLOTDIR_FOR)" "$cand" && continue
      while IFS= read -r line; do
        hp="${line##*=}"
        hpid="$(lsof -nP -ti :"$hp" -sTCP:LISTEN 2>/dev/null | sed -n 1p)"
        [[ -n "$hpid" ]] || continue
        found=1
        hcmd="$(ps -o comm= -p "$hpid" 2>/dev/null)"
        if $PORCELAIN; then printf -- '-\t%s\t-\t-\tno\tPORT-HELD:%s:%s:%s\n' "$cand" "$hp" "$hpid" "${hcmd##*/}"
        else warn "slot $cand is unclaimed but its port $hp is held by pid $hpid (${hcmd##*/}) — a host process outlived its worktree; kill it by PID"; fi
      done < <(port_env "$cand")
    done
  fi
  [[ "$found" -eq 1 ]] || { $PORCELAIN || echo "no worktrees for $PROJECT"; }
  exit 0
fi

# A deadline of 0 or text would mean "no deadline" (or an error inside perl); more
# than 6 digits (~11 days) would overflow perl's alarm.
for _k in AIDEX_DOCKER_TIMEOUT AIDEX_DOWN_TIMEOUT; do
  [[ -z "${!_k:-}" || "${!_k}" =~ ^[1-9][0-9]{0,5}$ ]] \
    || { err "$_k must be a positive integer (seconds, at most 6 digits), got '${!_k}'"; exit 2; }
done
[[ -n "$SLUG" ]] || die "a <slug> is required"
is_valid_slug "$SLUG" || die "invalid slug: $SLUG (kebab-case, [a-z0-9-])"
case "$SLUG" in "$PROJECT"|dev|prod|main) die "refusing dev/prod-like slug: $SLUG" ;; esac

# An explicit --slot was never checked. Two consequences, both live: `--slot 0`
# is the MAIN tree, so the worktree was handed dev's exact ports and wrote them
# into its own .env and rendered env files; and a non-numeric value flows into
# `$(( base + slot * WT_PORT_STRIDE ))` in port_env, which executes an
# array-subscript substitution. Validated here, at the parse boundary, so `up`
# is covered as well as `new`.
if [[ -n "$SLOT" ]]; then
  VALID_SLOT "$SLOT" \
    || die "invalid --slot '$SLOT': must be an integer in 1..$WT_MAX_SLOTS (slot 0 is the main tree)"
fi

# Resolved through its PARENT (lsof reports resolved paths, see `holders`). A
# parent that does not exist leaves it as written: the empty `cd` result made it
# "/<project>-wt-<slug>" (BL-947).
DEST="$(WT_DIR_FOR "$SLUG")"
_p="$(cd "${DEST%/*}" 2>/dev/null && pwd -P)" && DEST="$_p/${DEST##*/}"
CPROJ="$(PROJ_FOR "$SLUG")"

# The offset scheme is only sound when one slot's whole port block clears the
# next one's. With bases spanning 4400..4610 and a stride of 100, slot 1's
# DB_PORT lands on 4500 — dev's BACKEND_PORT. The probe caught it and skipped to
# slot 2, so it merely looked like "slot 1 was busy": a structural
# misconfiguration wearing the costume of a transient collision. Assert the
# invariant instead of letting the allocator paper over it.
assert_port_scheme() {
  [[ -n "$WT_PORT_VARS" ]] || return 0
  local pair base min="" max=""
  for pair in $WT_PORT_VARS; do
    base="${pair##*=}"
    [[ -z "$min" || "$base" -lt "$min" ]] && min="$base"
    [[ -z "$max" || "$base" -gt "$max" ]] && max="$base"
  done
  local span=$(( max - min ))
  if [[ "$WT_PORT_STRIDE" -le "$span" ]]; then
    err "WT_PORT_STRIDE=$WT_PORT_STRIDE does not clear the port bases (span $min..$max = $span)."
    err "Slot N would reuse a port from slot N-1's block. Set WT_PORT_STRIDE > $span,"
    err "or move the bases into a window narrower than the stride. Config: $CONFIG"
    exit 2
  fi
}
assert_port_scheme

# --- services parity: the three-class partition -------------------------------
#
# `WT_SERVICES` was a static "db backend", with the profile's instruction to
# override it per project left in prose. Two of the three field projects with an
# always-on worker never did, and the symptom was silent: a worktree whose queue
# never drained, for five hours, with every port check passing. A comment can
# assert anything about the compose file; nothing compared the two.
#
# Every compose service lands in exactly one class:
#   start-at-create  no `profiles:` key       -> MUST be in WT_SERVICES (or EXCLUDE)
#   start-by-hook    profile-gated, but a project workflow legitimately starts it
#                    here                     -> declared in WT_SERVICES_BY_HOOK
#   on-demand        profile-gated, nobody starts it -> in neither
#
# The derivation needs NO parser and no second source of truth: `docker compose
# config --services` WITHOUT a --profile flag returns exactly the profile-less
# set — compose's own definition of what a bare `up -d` starts. Verified
# 2026-08-21 against an independent YAML parse of all five field projects: same
# set, five for five. It is a client-side parse, so it works with Docker closed;
# do not gate it behind a daemon check.
#
# Both declaration lists are "<names...> # <reason>": names before the '#', one
# reason covering them. The reason is what keeps an escape from becoming the
# default, so a list without one is itself a refusal.
decl_names() { printf '%s\n' "${1%%#*}" | tr -s ' \t' '\n' | sed '/^$/d' | tr '\n' ' '; }

assert_services_declared() {
  local dir="$1" svc at_create declared missing="" list
  # The reason gate is checked FIRST, and unconditionally: it reads only the
  # config, so an unreadable compose file must not disable it. Ordering these the
  # other way round silently restored the free escape hatch on exactly the
  # projects whose compose the derivation could not read.
  for list in WT_SERVICES_EXCLUDE WT_SERVICES_BY_HOOK; do
    [[ -z "${!list}" ]] && continue
    case "${!list}" in
      *"#"*) [[ -n "$(printf '%s' "${!list#*#}" | tr -d ' \t')" ]] && continue ;;
    esac
    err "$list carries no '# reason': ${!list}"
    err "Write it as: $list=\"<service> # <why>\". Config: $CONFIG"
    return 1
  done

  at_create="$( cd "$dir" && docker compose config --services 2>/dev/null )"
  # Fails OPEN, deliberately and narrowly: an unreadable compose file is the
  # `docker compose up` below failing anyway, with a better message than this
  # check could produce. It must never be the reason a reason-less escape passes,
  # which is why the loop above already ran.
  [[ -n "$at_create" ]] || return 0

  declared=" $(decl_names "$WT_SERVICES")$(decl_names "$WT_SERVICES_EXCLUDE")"
  for svc in $at_create; do
    case "$declared" in *" $svc "*) ;; *) missing="$missing $svc" ;; esac
  done
  [[ -z "$missing" ]] && return 0

  err "services parity: dev starts$missing here, and this worktree would not."
  err "They carry no 'profiles:' key, so a bare 'docker compose up -d' starts"
  err "them; WT_SERVICES does not list them. The result is a worktree that looks"
  err "healthy and diverges silently — no port check can see it."
  err ""
  err "Start them too:"
  err "  WT_SERVICES=\"$(decl_names "$WT_SERVICES" | sed 's/ $//')$missing\""
  err "or, if one is deliberately not wanted here, say why:"
  for svc in $missing; do
    err "  WT_SERVICES_EXCLUDE=\"$svc # <reason it is not needed in a worktree>\""
  done
  err ""
  err "Config: $CONFIG"
  return 1
}

# The running check compares the config against REALITY, which is the half that
# catches the compose file changing under a config that did not.
#
# Two directions, and they are different assertions:
#   running MUST cover WT_SERVICES ................ a declared service that never
#     came up is the original symptom itself (a crash loop looks like this)
#   running MUST NOT exceed WT_SERVICES u BY_HOOK . something profile-gated is up
#     that nobody declared — e.g. a `worker` service whose `ai` profile makes
#     paid API calls
#
# BY_HOOK is an ALLOWLIST, never a requirement. The plan that specified it
# assumed `WT_POST_CMD` starts `backend-test`; it does not — the profile's
# `./test-e2e.sh --setup-template` uses `docker compose run --rm backend`
# throwaways, and `backend-test` is started later by the full E2E run (by
# a project's test-e2e.sh in some projects, by Playwright's globalSetup in
# others). Requiring BY_HOOK members to be running would fail every fresh create.
# Field-checked 2026-08-21 on two live worktrees: `ps --services`
# lists `backend-test` with no --profile flag, so the allowlist has real work.
assert_services_running() {
  local dir="$1" svc running allowed down="" extra=""
  running="$( cd "$dir" && env "${envs[@]}" docker compose ps --services 2>/dev/null | tr '\n' ' ' )"
  # An EMPTY set is not "nothing to check" -- it is every declared service being
  # down at once, which is the loudest form of the very defect this function is
  # for (a stack that crash-looped out, or a daemon that went away). Returning 0
  # here made the check blind precisely where it mattered most, and `up` has no
  # readiness failure path, so it would have printed "stack up" and exited 0.
  if [[ -z "$running" ]]; then
    [[ -z "$(decl_names "$WT_SERVICES")" ]] && return 0
    err "services parity: NOTHING is running in $dir, but WT_SERVICES declares $(decl_names "$WT_SERVICES")."
    err "The stack is down or every container exited. Read 'docker compose logs' there."
    return 1
  fi

  for svc in $(decl_names "$WT_SERVICES"); do
    case " $running " in *" $svc "*) ;; *) down="$down $svc" ;; esac
  done
  # EXCLUDE members belong here too: they are profile-LESS, so `depends_on`
  # can pull one in implicitly even though nobody named it on the command
  # line. Without them the check would report an excluded service as
  # "profile-gated, declared nowhere" and print the wrong line to add.
  allowed=" $(decl_names "$WT_SERVICES")$(decl_names "$WT_SERVICES_BY_HOOK")$(decl_names "$WT_SERVICES_EXCLUDE")"
  for svc in $running; do
    case "$allowed" in *" $svc "*) ;; *) extra="$extra $svc" ;; esac
  done

  if [[ -n "$down" ]]; then
    err "services parity: WT_SERVICES declares$down, but they are not running."
    err "Running: $running"
    err "Read 'docker compose logs' in $dir — a crash loop looks exactly like this."
    # `return 1`, not `exit 2`. This is a predicate with two callers: `up` writes
    # `|| exit 2` and still exits 2, so nothing changes there; `new` writes
    # `|| parity_rc=3` precisely so the failure is reported AFTER the worktree
    # handle is printed. Exiting here bypassed that and stranded a created
    # worktree with its slot still claimed -- the failure the comment at the
    # `new` call site claims to have fixed.
    return 1
  fi
  [[ -z "$extra" ]] && return 0

  err "services parity: profile-gated service(s)$extra are running here but are"
  err "declared nowhere. Running what dev does not is as much a divergence as"
  err "missing what dev does, and an undeclared profile can carry live credentials."
  err ""
  err "If a project workflow legitimately starts it here, name what starts it:"
  for svc in $extra; do
    err "  WT_SERVICES_BY_HOOK=\"$svc # started by <command>\""
  done
  err "Otherwise stop it:  docker compose --profile '*' stop$extra"
  err ""
  err "Config: $CONFIG"
  return 1
}

# --- the slot's environment, as a file the worktree carries -------------------
#
# Everything this script runs, it runs through `env "${envs[@]}"`. Anything run
# LATER — by a person, by an agent, by a gate in a plan — does not inherit that,
# and a bare `docker compose` in the worktree then resolves the project from the
# directory name (correct) but every container_name and port from the compose
# defaults (DEV's). Field-observed twice: a `docker compose up -d db` inside a
# worktree recreated the db container on dev's port, and a project's own
# `test-e2e.sh` invoked there drove dev's database while believing it was
# isolated. `new` succeeding proves nothing about this — it never takes the path.
#
# Compose auto-loads `.env` from the project directory, which IS the worktree
# root, so one file fixes every later compose call. Project scripts source the
# same file, for the same reason.
. "$SELF_DIR/wt-env-marker.sh"   # WT_ENV_MARKER, shared with worktree-multi.sh
#
# A project that links its own root .env into the worktree would have it
# clobbered. Refuse at config-load time, before anything is created, rather than
# win silently: the mechanism cannot know which of the two the project meant.
# WT_COPIES too, not only WT_LINKS. Copying .env is a legitimate need -- a Docker
# build context cannot follow a symlink out of itself, which is why WT_COPIES
# exists -- but it collides with the slot env file just as a symlink does, and it
# collides LATER: `create` materialises the copy, then write_wt_env finds a .env
# without its marker and dies AFTER CREATED_DIR=true, bypassing rollback and
# leaving a registered worktree holding its slot. Refused here, before anything
# is created, which is the only place this can be cheap.
case " $WT_LINKS " in
  *" .env "*) err "WT_LINKS contains .env, which collides with the slot env file worktree.sh writes into the worktree root."
              err "Remove it from WT_LINKS, or have the project read those values from a differently-named file. Config: $CONFIG"
              exit 2 ;;
esac
case " $WT_COPIES " in
  *" .env "*) err "WT_COPIES contains .env, which collides with the slot env file worktree.sh writes into the worktree root."
              err "The copy would be made first and the slot env file would then refuse to overwrite it, AFTER the worktree exists."
              err "Remove it from WT_COPIES, or have the project read those values from a differently-named file. Config: $CONFIG"
              exit 2 ;;
esac
# Polls WT_READY_CMD in <dir> under the global `envs`, up to 60 tries one second
# apart. Returns 0 as soon as it passes, 1 when it never does; what a failure
# means is the caller's (`new` rolls back, `up` keeps the containers).
wait_ready() {  # wait_ready <dir>
  local i
  for i in $(seq 1 60); do
    ( cd "$1" && env "${envs[@]}" bash -c "$WT_READY_CMD" ) >/dev/null 2>&1 && { ok "ready after ${i}s"; return 0; }
    sleep 1
  done
  return 1
}

# What Compose needs to resolve THIS slot, as VAR=VALUE lines: the project name,
# the container-name suffix and the slot's ports. One source for the root `.env`
# (write_wt_env), the `envs` array every command runs through (build_envs) and the
# template variables (slot_env_pairs), which add WT_SLUG and WT_SLOT on top. With no
# slot the ports are omitted, never computed: port_env "" would be slot 0, the main
# tree's ports. Only `down` reaches that case with ports configured (a --no-infra
# tree has an empty .wt-slot); `new` exits at its --no-infra split before
# write_wt_env, and without WT_PORT_VARS there are no ports to omit.
compose_env_lines() {  # compose_env_lines <slot|"">
  printf 'COMPOSE_PROJECT_NAME=%s\n' "$CPROJ"
  printf '%s=-%s\n' "$WT_SUFFIX_VAR" "$SLUG"
  [[ -z "${1:-}" ]] || port_env "$1"
}
# Sets the global `envs` that `env "${envs[@]}"` and assert_services_running read.
build_envs() {  # build_envs <slot|"">
  local line; envs=()
  while IFS= read -r line; do [[ -n "$line" ]] && envs+=("$line"); done < <(compose_env_lines "${1:-}")
}
# Volumes `compose down -v` must not remove (BL-862). down -v removes every
# NON-external volume the compose file declares, by its resolved name, whoever
# created it (docker/compose pkg/compose/down.go ensureVolumesDown, Force: true);
# the engine refuses only while a container still references it (moby
# daemon/volume/service/store.go Remove: hasRef), and a container drops that
# reference when it is REMOVED, not stopped (daemon/delete.go -> mounts.go
# removeMountPoints). So the main stack's `name:`-pinned volume, after a plain
# `compose down` of the main tree, went with the worktree's teardown.
# The label says who CREATED a volume, not who shares it: a literal `name:`
# resolves to one volume under the main project and under every worktree, and
# whichever stack came up first labels it (the other only gets a compose
# warning). So the file is also rendered as the main project, as
# check-compose-isolation does, and a name that comes out the same is the main's.
# Prints "<volume>: <why>" per declared volume that exists and was either created
# by another project (its compose label is not exactly $CPROJ), resolves to the
# same name under the main project, or is referenced by a container of another
# project, in any state, and "own <volume>" per other declared volume that exists.
# Returns 1 when that cannot be judged; the caller then keeps every volume. Runs
# in the compose dir; the arguments are the prefix each docker call runs under
# (env, timeout).
kept_volumes() {  # kept_volumes <runner...>
  local names main mains existing v label refs
  main="$(compose_project_name "$PROJECT")"
  names="$("$@" docker compose -p "$CPROJ" --profile '*' config --format json 2>/dev/null | volume_names)" || return 1
  mains="$("$@" env "$WT_SUFFIX_VAR=" docker compose -p "$main" --profile '*' config --format json 2>/dev/null \
    | volume_names)" || return 1
  existing="$("$@" docker volume ls -q 2>/dev/null)" || return 1
  while IFS= read -r v; do
    [[ -n "$v" ]] && grep -qxF -- "$v" <<<"$existing" || continue
    label="$("$@" docker volume inspect -f '{{index .Labels "com.docker.compose.project"}}' "$v" 2>/dev/null)" || return 1
    if [[ "$label" != "$CPROJ" ]]; then
      echo "$v: created by ${label:+project '$label'}${label:-no compose project}"; continue
    fi
    if grep -qxF -- "$v" <<<"$mains"; then
      echo "$v: same name under the main project '$main'"; continue
    fi
    refs="$("$@" docker ps -a --filter "volume=$v" --format '{{.Names}} {{.Label "com.docker.compose.project"}}' 2>/dev/null)" || return 1
    refs="$(awk -v p="$CPROJ" 'NF && $2 != p { print $1 }' <<<"$refs" | tr '\n' ' ')"
    if [[ -n "$refs" ]]; then echo "$v: mounted by ${refs% } (another project)"; else echo "own $v"; fi
  done <<<"$names"
}
# The non-external volume names in `compose config --format json` on stdin.
volume_names() {
  python3 -I -c 'import json, sys
for v in (json.load(sys.stdin).get("volumes") or {}).values():
    if not v.get("external"): print(v["name"])'
}
# Sets `vflag` to -v, or to nothing when kept_volumes names a volume or cannot judge.
# Without -v the own volumes would outlive the teardown (the sweep then withholds
# the slot on every re-run), so a judged keep also lists them in `own_volumes`
# for remove_own_volumes, after compose down has removed their containers.
judge_volumes() {  # judge_volumes <compose dir> <runner...>
  local dir="$1" kept line; shift
  vflag="-v" own_volumes=""
  if ! kept="$(cd "$dir" && kept_volumes "$@")"; then
    vflag=""; warn "could not judge which volumes compose down -v would remove — tearing down without -v, every volume kept"
  elif grep -qv -e '^own ' -e '^$' <<<"$kept"; then
    vflag=""
    while IFS= read -r line; do
      if [[ "$line" == "own "* ]]; then own_volumes+="${line#own }"$'\n'
      else warn "keeping volume $line — tearing down without -v"; fi
    done <<<"$kept"
  fi
}
remove_own_volumes() {  # remove_own_volumes <runner...>
  local v
  while IFS= read -r v; do
    [[ -n "$v" ]] || continue
    "$@" docker volume rm "$v" >/dev/null 2>&1   # after `down` the sweep lists what stays; rollback is silent
  done <<<"$own_volumes"
}
write_wt_env() {
  local dest="$1" slot="$2" f="$1/.env"
  if [[ -e "$f" || -L "$f" ]] && ! head -1 "$f" 2>/dev/null | grep >/dev/null -F -- "$WT_ENV_MARKER"; then
    # A return, not `die`: in `new` this runs after the worktree exists, and an
    # exit from here skipped rollback (worktree-c12).
    err "error: $f exists and was not written by worktree.sh — refusing to overwrite it"
    return 1
  fi
  { echo "$WT_ENV_MARKER"; compose_env_lines "$slot"; } > "$f"
}

# --- slot-dependent host env files: rendered, never linked or copied ----------
#
# `write_wt_env` above generates the worktree root `.env` -- everything Compose
# needs, and nothing else. The HOST half of the stack reads its own env file
# (`frontend/.env.local`), and no mechanism produced it. Neither list can supply
# one: WT_LINKS gives a symlink to the main tree's file and WT_COPIES a copy of
# it, and both carry the MAIN TREE's ports. The values are slot-dependent, which
# is exactly why they ended up hand-written.
#
# The cost of hand-writing, field-observed 2026-08-21: two live
# worktrees held two DIFFERENT files. One documented that VITE_API_URL must be
# absolute and name this slot's backend port -- a relative URL makes the Vite dev
# server answer `/auth/login/` with index.html, so login silently never happens
# -- and that Vite does not load .env.local into process.env. The other carried
# the same values with none of the warnings. A future worktree inherits whichever
# its author happens to copy.
#
# So: one template per destination, rendered with the slot environment. The
# knowledge lives in the template, where every worktree gets it.
#
# Templates use `${VAR}` and ONLY `${VAR}`. The bare `$VAR` form is deliberately
# unsupported: it cannot be substituted safely without word-boundary handling,
# and `$FRONTEND_PORT` is a prefix of nothing today but would be tomorrow.

# The COMPLETE set of variables a template may reference. Declared explicitly
# rather than inherited from the ambient environment on purpose: a template that
# silently picked up a variable from the invoking shell would render differently
# for two people on the same slot, which is the class of bug this replaces.
slot_env_pairs() {  # slot_env_pairs <slot> -> VAR=VALUE per line
  compose_env_lines "$1"
  printf 'WT_SLUG=%s\n' "$SLUG"
  printf 'WT_SLOT=%s\n' "$1"
}

render_env_files() {  # render_env_files <worktree-dir> <slot>
  [[ -n "${WT_ENV_RENDER:-}" ]] || return 0
  local dir="$1" slot="$2" rel tmpl dest part inner pairs names refs missing v val script _p _repo

  pairs="$(slot_env_pairs "$slot")"
  names=" $(printf '%s\n' "$pairs" | cut -d= -f1 | tr '\n' ' ')"

  for rel in $WT_ENV_RENDER; do
    tmpl="$ROOT/.context/worktrees/env-templates/$rel.tmpl"
    dest="$dir/$rel"

    [[ -f "$tmpl" ]] || { err "WT_ENV_RENDER lists '$rel' but its template is missing: $tmpl"; return 1; }

    # A destination that is ALSO linked or copied gets two writers, and the last
    # one wins silently. Refuse rather than pick one.
    case " $WT_LINKS $WT_COPIES " in
      *" $rel "*) err "WT_ENV_RENDER and WT_LINKS/WT_COPIES both claim '$rel' -- remove it from one. Config: $CONFIG"; return 1 ;;
    esac
    # ...and every DIRECTORY above it, not just the exact path. WT_LINKS=".docker"
    # symlinks the main tree's directory into the worktree, so rendering to
    # ".docker/env.local" writes THROUGH the symlink into the main tree -- a
    # per-slot file landing in shared state, which is the one thing this
    # mechanism exists to prevent.
    _p="$rel"
    while [[ "$_p" == */* ]]; do
      _p="${_p%/*}"
      case " $WT_LINKS $WT_COPIES " in
        *" $_p "*) err "WT_ENV_RENDER '$rel' renders inside '$_p', which WT_LINKS/WT_COPIES already claims."
                   err "That path is a symlink into the MAIN tree, so the render would leave the worktree."
                   err "Render somewhere the worktree owns. Config: $CONFIG"; return 1 ;;
      esac
    done

    # A rendered file MUST be gitignored. `git worktree remove` refuses a tree
    # holding untracked non-ignored files, so rendering into a tracked path
    # builds a worktree that can be created and then never torn down -- a failure
    # that surfaces at teardown, long after its cause.
    # Resolve the first path component back to its participant: for a nested
    # participant the repo is at $ROOT/apps/backend while the render path names
    # only `backend`, and probing $ROOT/backend found no .git -- so the gate was
    # silently SKIPPED for exactly the layout it most needed to cover.
    part="${rel%%/*}"; inner="${rel#*/}"
    _repo="$(PARTICIPANT_PATH "$part" || true)"; _repo="${_repo:-$part}"
    if [[ "$part" != "$rel" && -e "$ROOT/$_repo/.git" ]]; then
      if ! git -C "$ROOT/$_repo" check-ignore -q "$inner" 2>/dev/null; then
        err "WT_ENV_RENDER destination '$rel' is NOT gitignored in the '$part' repo."
        err "git worktree remove refuses a tree with untracked non-ignored files, so"
        err "this worktree could be created and then never torn down. Add it to"
        err "$part/.gitignore, or render somewhere already ignored. Config: $CONFIG"
        return 1
      fi
    fi

    # Every ${VAR} the template names must exist in the slot environment. A hole
    # rendered as an empty string is worse than a failed create: the file looks
    # right and the app fails somewhere else entirely.
    refs="$(grep -oE '\$\{[A-Za-z_][A-Za-z0-9_]*\}' "$tmpl" 2>/dev/null | tr -d '${}' | sort -u)"
    missing=""
    for v in $refs; do
      case "$names" in *" $v "*) ;; *) missing="$missing $v" ;; esac
    done
    if [[ -n "$missing" ]]; then
      err "template $rel.tmpl references variable(s)$missing that the slot environment does not define."
      err "Available: $(printf '%s' "$names" | sed 's/^ //;s/ $//')"
      err "An undefined variable renders as an empty string and fails somewhere else."
      return 1
    fi

    mkdir -p "$(dirname "$dest")"
    if [[ -e "$dest" || -L "$dest" ]] && ! head -1 "$dest" 2>/dev/null | grep >/dev/null -F -- "$WT_ENV_MARKER"; then
      { err "$dest exists and was not written by worktree.sh -- refusing to overwrite it"; return 1; }
    fi

    script=""
    while IFS='=' read -r v val; do
      [[ -z "$v" ]] && continue
      script="${script}s|\\\${${v}}|${val}|g;"
    done <<< "$pairs"

    { echo "$WT_ENV_MARKER"; sed "$script" "$tmpl"; } > "$dest"
    ok "rendered $rel (slot $slot)"
  done
}

# ---------------------------------------------------------------- up
#
# A worktree whose stack is down used to have no way back: `new` refuses an
# existing destination, so the directory was stranded. That is precisely the
# state a failed teardown leaves (git refuses to remove a dirty worktree AFTER
# the stack is already down), and it is the state an agent most needs to be able
# to resolve without discarding anything.
if [[ "$cmd" == "up" ]]; then
  [[ -d "$DEST" ]] || die "no worktree directory at $DEST — use: worktree.sh new $SLUG --branch <b>"
  # Before the slot claim: a refusal must leave no state behind. The compose
  # file lives in the worktree (linked), so the derivation reads the same one
  # the `up` below will.
  assert_services_declared "$DEST" || exit 2
  # Read the way `down` reads it: `cat` on an EMPTY .wt-slot (what --no-infra
  # writes) succeeds, which stopped the fall-back to the claim. And checked the
  # way --slot is: the value reaches `$(( ))` in port_env, where 0 is the main
  # tree's ports and an array subscript executes (worktree-c08). A .wt-slot
  # that is not a slot falls back to a claim that is, as `list` reads it
  # (BL-776); with no valid claim the refusal still names the file.
  if [[ -z "$SLOT" ]]; then
    SLOT_FROM="$DEST/.wt-slot"; SLOT="$(cat "$DEST/.wt-slot" 2>/dev/null || true)"
    if ! VALID_SLOT "$SLOT"; then
      _claim="$(CLAIMED_SLOT "$SLUG" || true)"
      if [[ -z "$SLOT" ]] || VALID_SLOT "$_claim"; then SLOT_FROM="the slot claim"; SLOT="$_claim"; fi
    fi
    [[ -n "$SLOT" ]] || die "no slot recorded for $SLUG (missing .wt-slot and no claim) — pass --slot N"
    VALID_SLOT "$SLOT" \
      || die "invalid slot '$SLOT' in $SLOT_FROM: must be an integer in 1..$WT_MAX_SLOTS (slot 0 is the main tree)"
  fi

  # Re-assert the claim: the slot is ours again while the stack is up.
  #
  # Under the SAME lock `new` uses. This read-check-write used to run unlocked,
  # so it raced `new`'s allocator: `new` reads slot N as free, `up` writes its
  # claim to N, `new` writes over it, and two worktrees hold one slot with only
  # one of them named. The lock is held only around the three lines that decide,
  # never across the stack start.
  # `|| exit 2`: ensure_slotdir's `die` ends only the `$( )` subshell, and the
  # empty SLOTDIR then sent the lock to `/.lock` for a 30 s wait (worktree-c37).
  SLOTDIR="$(ensure_slotdir)" || exit 2
  acquire_slot_lock "$SLOTDIR"
  # `up` resumes a worktree on the slot it holds; it does not move one. A claim
  # for this slug on another slot made `--slot M` write a second claim and never
  # release the first, a slot lost until `down` (worktree-c35).
  for f in "$SLOTDIR"/slot-*; do
    [[ -e "$f" && "$f" != "$SLOTDIR/slot-$SLOT" && "$(awk '{print $2}' "$f" 2>/dev/null)" == "$SLUG" ]] || continue
    release_slot_lock "$SLOTDIR"
    die "'$SLUG' already holds slot ${f##*/slot-} — up resumes a worktree on the slot it holds, not slot $SLOT"
  done
  other="$(awk '{print $2}' "$SLOTDIR/slot-$SLOT" 2>/dev/null)"
  [[ -n "$other" && "$other" != "$SLUG" ]] && { release_slot_lock "$SLOTDIR"; die "slot $SLOT is held by '$other' — free it first"; }
  # Moving onto a slot another tree records (BL-929); resuming the one this tree
  # records or claims is not a move, even when a sibling records it too.
  if [[ "$other" != "$SLUG" && "$(cat "$DEST/.wt-slot" 2>/dev/null)" != "$SLOT" ]] && sib="$(SLOT_SIBLING "$SLOT")"; then
    die "slot $SLOT is recorded by worktree '$sib' in its .wt-slot — pick another --slot"   # exit drops the lock
  fi
  fresh_claim=true; [[ "$other" == "$SLUG" ]] && fresh_claim=false
  write_claim "$SLOTDIR" "$SLOT" "$SLUG"
  release_slot_lock "$SLOTDIR"
  # A refusal below leaves no claim THIS run made; one it found held is a resume
  # of a worktree whose directory exists, and stays.
  undo_claim() {
    $fresh_claim || return 0
    acquire_slot_lock "$SLOTDIR"
    [[ "$(awk '{print $1}' "$SLOTDIR/slot-$SLOT" 2>/dev/null)" == "$$" ]] && rm -f "$SLOTDIR/slot-$SLOT"
    release_slot_lock "$SLOTDIR"
  }
  echo "$SLOT" > "$DEST/.wt-slot"
  write_wt_env "$DEST" "$SLOT" || { undo_claim; exit 2; }
  render_env_files "$DEST" "$SLOT" || { undo_claim; exit 2; }

  build_envs "$SLOT"
  ( cd "$DEST" && env "${envs[@]}" docker compose up -d ${WT_SERVICES:-} ) || die "stack failed to start"
  if [[ -n "$WT_READY_CMD" ]]; then
    # Not a rollback, unlike `new`: `up` is the recovery verb, and the containers
    # it started are what the reader needs to inspect.
    wait_ready "$DEST" || die "WT_READY_CMD never succeeded in 60s ($WT_READY_CMD) — the containers are up but not ready; read 'docker compose logs' in $DEST"
  fi
  assert_services_running "$DEST" || exit 2
  ok "stack up: $CPROJ (slot $SLOT)"
  port_env "$SLOT" | sed 's/^/  port     /'
  exit 0
fi

# ---------------------------------------------------------------- new
if [[ "$cmd" == "new" ]]; then
  [[ -n "$BRANCH" ]] || die "new requires --branch"
  [[ -e "$DEST" ]] && die "destination already exists: $DEST"
  # Before the worktree exists, so the derivation reads the MAIN tree's compose
  # file — the same one WT_LINKS is about to link in. A refusal here creates
  # nothing, which is why it comes before the branch resolution below.
  # Fast-fail courtesy check against the MAIN tree, so the common case refuses
  # before anything is created. It is not authoritative: the worktree checks out
  # $BRANCH, whose docker-compose.yml may declare a different service set. The
  # authoritative check runs against $DEST after checkout, below.
  # Skipped under --no-infra, which starts no stack at all -- refusing there
  # complains about services it would never have started.
  $NO_INFRA || assert_services_declared "$ROOT" || exit 2
  [[ "${#REPOS[@]}" -gt 0 ]] || read -r -a REPOS <<< "$WT_PARTICIPANTS"
  [[ "${#REPOS[@]}" -gt 0 ]] || die "no participants: pass --repo or set WT_PARTICIPANTS in $CONFIG"

  # --- base branch, stated not inherited ---
  first="${REPOS[0]}"
  # The same function as worktree-multi.sh's start point (wt-common.sh): this line
  # only REPORTS the base, and a narrower list named the ambient branch while multi
  # forked from origin/main (worktree-c22).
  # A fork from the ambient checkout is refused, in EVERY participant, by
  # worktree-multi.sh's rule: a wrong base is expensive to undo (owner,
  # 2026-10-12). Here, before any slot or directory exists: checking only the
  # first let multi refuse a later one after a slot was reserved. An existing
  # branch is used at its own tip and needs no base.
  if [[ -z "$BASE" ]]; then
    for _r in "${REPOS[@]}"; do
      git -C "$ROOT/$_r" show-ref --verify --quiet "refs/heads/$BRANCH" || wt_default_start "$ROOT" "$_r" >/dev/null \
        || die "$_r: no default branch found (no origin/HEAD, main or master) to fork $BRANCH from — pass --base <commit-ish>, or create $BRANCH in $_r first (git -C $_r branch $BRANCH <commit>); nothing created"
    done
  fi
  default_branch="$(wt_default_start "$ROOT" "$first")" _ambient=""
  if [[ -z "$default_branch" ]]; then
    default_branch="$(git -C "$ROOT/$first" branch --show-current 2>/dev/null)"
    _ambient=" (current checkout: no origin/HEAD, main or master)"
  fi
  if [[ -n "$BASE" ]]; then
    for _r in "${REPOS[@]}"; do
      ! git -C "$ROOT/$_r" show-ref --verify --quiet "refs/heads/$BRANCH" \
        || die "--base given but branch $BRANCH already exists in $_r (it would be used at its own tip, ignoring the base)"
    done
  fi
  # The base actually used: --base, else the branch's own tip when it already exists, else the default.
  base_label="${BASE:-$default_branch}"
  if [[ -z "$BASE" ]] && git -C "$ROOT/$first" show-ref --verify --quiet "refs/heads/$BRANCH"; then base_label="$BRANCH"; fi
  _ahead="$(git -C "$ROOT/$first" rev-list --count "$default_branch..$base_label" 2>/dev/null || echo 0)"
  [[ "$base_label" != "$default_branch" && "$_ahead" -gt 0 ]] && base_label="$base_label (+$_ahead over $default_branch)"
  [[ -z "$BASE" && "$base_label" == "$default_branch" ]] && base_label="$base_label$_ambient"
  info "base $base_label -> worktree $CPROJ · branch $BRANCH · participants: ${REPOS[*]}"

  # A slot another tree records is refused with or without a stack (BL-929):
  # --no-infra writes --slot into .wt-slot unreserved, and `up` resumes it.
  if [[ -n "$SLOT" ]] && sib="$(SLOT_SIBLING "$SLOT")"; then
    die "slot $SLOT is recorded by worktree '$sib' in its .wt-slot — pick another --slot"
  fi

  # --- slot RESERVATION -----------------------------------------------------
  #
  # A port probe alone cannot allocate. Five concurrent creations all probed,
  # all saw the same free ports, and four picked slot 2 — three of them died on
  # `Bind for 0.0.0.0:4420 failed: port is already allocated`. The previous lock
  # made it worse in two ways: it was held for the WHOLE run (~25s), so
  # contenders exhausted their 10s wait, and it then let them continue WITHOUT
  # the lock instead of failing. A silent degradation under exactly the load it
  # existed for.
  #
  # So: hold the lock only around the reservation, and reserve by writing a
  # claim file — the claim is what makes the choice visible to the next process
  # before this one has bound anything.
  if ! $NO_INFRA && [[ -n "$WT_PORT_VARS" ]]; then
    SLOTDIR="$(ensure_slotdir)" || exit 2   # worktree-c37, as in `up`
    acquire_slot_lock "$SLOTDIR"

    # Reap claims whose owner is gone. A claim carries the PID of the process
    # that made it, and that is load-bearing: an in-flight creation has claimed
    # its slot but has NOT yet created its directory or containers, so a reaper
    # that only checks those two reads a live reservation as dead garbage. That
    # is exactly what happened — two of five concurrent runs were handed slot 2,
    # because the second reaped the first's seconds-old claim. A live PID means
    # hands off; a dead one with nothing on disk means genuinely abandoned.
    for claim in "$SLOTDIR"/slot-*; do
      [[ -e "$claim" ]] || continue
      read -r cpid cs cstart < "$claim" 2>/dev/null
      [[ -z "${cs:-}" ]] && { rm -f "$claim"; continue; }
      claim_live "${cpid:-0}" "${cstart:-}" && continue     # owner still running
      # Only a listing that SUCCEEDED proves no container is left. The empty
      # output of a failed `docker ps` (daemon down) reaped the claim `down`
      # had just withheld for exactly that reason, one `new` later. A wedged
      # daemon makes it hang under the lock: bounded by AIDEX_DOCKER_TIMEOUT
      # seconds, and a timeout is a failure.
      if [[ ! -d "$(WT_DIR_FOR "$cs")" ]] \
         && cids="$(exec 9>&-; with_timeout "${AIDEX_DOCKER_TIMEOUT:-30}" \
                      docker ps -aq --filter "label=com.docker.compose.project=$(PROJ_FOR "$cs")" 2>/dev/null)" \
         && [[ -z "$cids" ]]; then
        rm -f "$claim"
      fi
    done

    if [[ -n "$SLOT" ]]; then
      if slot_taken "$SLOTDIR" "$SLOT"; then
        release_slot_lock "$SLOTDIR"
        # A symlink here is not a claim by another slug -- it is a planted path,
        # and saying "claimed by ''" would send the reader looking for a worktree
        # that does not exist.
        [[ -L "$SLOTDIR/slot-$SLOT" ]] \
          && die "refusing claim $SLOTDIR/slot-$SLOT: it is a symlink, not a claim file"
        die "slot $SLOT is claimed by '$(awk '{print $2}' "$SLOTDIR/slot-$SLOT" 2>/dev/null)'"
      fi
    else
      for cand in $(seq 1 "$WT_MAX_SLOTS"); do
        slot_taken "$SLOTDIR" "$cand" && continue
        SLOT_SIBLING "$cand" >/dev/null && continue
        busy=0
        while IFS= read -r line; do
          p="${line##*=}"
          # LISTEN only, like the PORT-HELD row in `list`: a client socket whose local port happens to be
          # the slot's does not hold it. A UDP-only holder is therefore free (owner Q9).
          lsof -nP -ti :"$p" -sTCP:LISTEN >/dev/null 2>&1 9>&- && { busy=1; break; }
        done < <(port_env "$cand")
        [[ "$busy" -eq 0 ]] && { SLOT="$cand"; break; }
      done
      [[ -n "$SLOT" ]] || { release_slot_lock "$SLOTDIR"; die "no free slot in 1..$WT_MAX_SLOTS — tear an existing worktree down"; }
    fi

    write_claim "$SLOTDIR" "$SLOT" "$SLUG"
    release_slot_lock "$SLOTDIR"
    CLAIM="$SLOTDIR/slot-$SLOT"
    info "slot $SLOT -> $(port_env "$SLOT" | tr '\n' ' ')"
  fi

  # --- rollback: creation is all-or-nothing -----------------------------------
  #
  # A failed `new` used to leave its image, network, volume and half-started
  # containers behind. They were attributable, so a later sweep could find them,
  # but "recoverable mess" is not the same as "no mess": the next run inherits a
  # half-built stack and the failure compounds.
  # WHY THIS TEARDOWN IS NOT `down`'s (worktree-s39, owner decision Q10, 2026-10-15:
  # keep both paths). The compose-down + dangling-image sequence below and the one in
  # `down` (the "tearing down $CPROJ" section) differ on seven points. Reasons come from
  # code comments and `git log -S`; where none is recorded it says so, and a reason is
  # never guessed.
  #   1. compose down timeout: rollback has none; `down` bounds it by AIDEX_DOWN_TIMEOUT
  #      (default 300 s). Reason for `down`: a wedged daemon hung it for good
  #      (60f767cf, worktree-c05). Rollback: no recorded reason; that commit left it unbounded.
  #      The per-volume rm after it (remove_own_volumes) follows the same split.
  #   2. slot ports in the environment: rollback passes only COMPOSE_PROJECT_NAME and the
  #      suffix variable; `down` runs through "${envs[@]}" from build_envs (slot ports
  #      included). Reason: no recorded reason. Code observation only: the first three
  #      rollback calls below fire before build_envs runs, so `envs` is not built yet there.
  #   3. compose-down failure handling: rollback discards it (>/dev/null 2>&1) and carries
  #      on; when a claim is held (claim_held), `down` records "compose down failed" in
  #      `unreclaimed` and withholds the slot claim and the exit 0 (a tree with no claim
  #      has nothing to withhold: `claim_held || unreclaimed=""`). Reason for `down`: a claim released over unreclaimed
  #      resources left resources no claim tracks (19306bd0 worktree-c02, 60f767cf).
  #      Rollback: no recorded reason.
  #   4. images info line: `down` prints "reclaiming untagged layers built by ..."; rollback
  #      is silent. No recorded reason (git log -S finds only the 76706d93 folder rename).
  #   5. when it runs: rollback runs inside `new`, before the worktree is handed over, and
  #      only if $DEST exists or this run created it (it falls back to cd "$ROOT");
  #      `down` runs later on request, even against an already-removed $DEST (the
  #      failed-teardown recovery path), falling back to COMPOSE_DIR=$ROOT; the "Guarded on
  #      the directory" comment in `down` records that reason for `down`'s side. Rollback's
  #      side: no recorded reason. Observation (inference, not recorded): a failed `new`
  #      may not have created anything to tear down.
  #   6. unclaimed resources: `down` asks orphan-sweep.sh whether any resource remains and
  #      releases the claim only if the claim is unchanged and nothing is unreclaimed;
  #      rollback releases its own claim unconditionally (rm -f "$CLAIM") after
  #      compose down, without asking, and even when compose down never ran ($DEST absent
  #      and CREATED_DIR=false, so the `if` above is skipped). Reason for `down`: 19306bd0 (worktree-c02, c38).
  #      Rollback: no recorded reason.
  #   7. image-removal timeout: `down` bounds the dangling-image listing (docker images) by
  #      AIDEX_DOCKER_TIMEOUT (60f767cf, worktree-c05) but not the docker rmi; rollback
  #      bounds neither. Reason for `down`: same wedged-daemon case as point 1. Rollback: no
  #      recorded reason.
  CREATED_DIR=false
  rollback() {
    warn "rolling back $CPROJ"
    if $CREATED_DIR || [[ -d "$DEST" ]]; then
      local rbdir="$ROOT"; [[ -d "$DEST" ]] && rbdir="$DEST"
      # Unbounded, like the down below (point 1 above); BL-862 for why it is asked.
      judge_volumes "$rbdir" env COMPOSE_PROJECT_NAME="$CPROJ" "$WT_SUFFIX_VAR=-$SLUG"
      ( cd "$rbdir"
        env COMPOSE_PROJECT_NAME="$CPROJ" "$WT_SUFFIX_VAR=-$SLUG" \
          docker compose -p "$CPROJ" --profile '*' down ${vflag:+"$vflag"} --rmi local --remove-orphans ) >/dev/null 2>&1
      remove_own_volumes
      local dang
      dang="$(docker images -f dangling=true -f "label=com.docker.compose.project=$CPROJ" -q | tr '\n' ' ')"
      [[ -n "${dang// /}" ]] && docker rmi $dang >/dev/null 2>&1
      # The same arguments `down` passes (remove_args). Without --copy, a root-level
      # WT_COPIES entry survived the removal, $DEST stayed non-empty, and worktree-multi
      # failed with "still exists after removal" -- behind >/dev/null, so the
      # user saw only rollback's own error and the retry that "creation is
      # all-or-nothing" invites died on "destination already exists".
      # --force: `new` refuses an existing $DEST, so all it holds is this run's.
      # Without it remove's dirt check refused on this run's own leftovers, unseen.
      remove_args; REMOVE_ARGS+=(--force)
      [[ -d "$DEST" ]] && ( cd "$ROOT" && AIDEX_WT_INTERNAL=1 bash "$MULTI" "${REMOVE_ARGS[@]}" ) >/dev/null 2>&1
    fi
    # Last, after compose down freed the ports: released first, a concurrent
    # `new` could be handed this slot while its ports were still bound (worktree-c38).
    if [[ -n "${CLAIM:-}" ]]; then rm -f "$CLAIM"; fi
    err "$1"
    exit 1
  }

  # --- git worktrees + wrapper links ---
  args=(create --slug "$SLUG" --branch "$BRANCH" --dest "$DEST")
  [[ -n "$BASE" ]] && args+=(--base "$BASE")
  for r in "${REPOS[@]}"; do args+=(--repo "$r"); done
  for l in $WT_LINKS; do args+=(--link "$l"); done
  for c in $WT_COPIES; do args+=(--copy "$c"); done
  ( cd "$ROOT" && AIDEX_WT_INTERNAL=1 bash "$MULTI" "${args[@]}" ) >/dev/null || rollback "worktree creation failed"
  CREATED_DIR=true
  ok "worktrees created: $DEST"

  # Record the branch this worktree was CREATED with. `down --delete-branch`
  # cannot ask git for it later: `branch --show-current` answers with whatever is
  # checked out at teardown, and a worktree switched to another branch would hand
  # the deletion an unrelated ref from the main repo. Nothing else stores it --
  # the slot claim holds only "<pid> <slug>" and .wt-slot only the number.
  #
  # Written HERE, before the --no-infra split below, because this is the one
  # unconditional point after creation succeeds. (.wt-slot is written twice, once
  # per branch of that split; do not copy that shape.)
  printf '%s\n' "$BRANCH" > "$DEST/.wt-branch" 2>/dev/null || true

  if $NO_INFRA; then
    echo "${SLOT:-}" > "$DEST/.wt-slot" 2>/dev/null
    ok "--no-infra: code only, no stack started"
    echo "$DEST"; exit 0
  fi

  echo "$SLOT" > "$DEST/.wt-slot"
  write_wt_env "$DEST" "$SLOT" || rollback "the slot env file $DEST/.env could not be written"
  render_env_files "$DEST" "$SLOT" || rollback "WT_ENV_RENDER failed"

  # --- the isolated stack ---
  build_envs "$SLOT"

  # Authoritative parity check: this reads the BRANCH's compose file, which is
  # the one the `up` below actually uses. A branch that adds a profile-less
  # service passes the $ROOT check and would otherwise surface later as
  # "profile-gated, declared nowhere" -- the wrong class, with a
  # WT_SERVICES_BY_HOOK line that would permanently hide a real parity gap.
  assert_services_declared "$DEST" || rollback "services parity (branch compose)"

  ( cd "$DEST" && env "${envs[@]}" docker compose up -d ${WT_SERVICES:-} ) || rollback "stack failed to start"
  ok "stack up: project $CPROJ"

  if [[ -n "$WT_READY_CMD" ]]; then
    wait_ready "$DEST" || rollback "WT_READY_CMD never succeeded in 60s"
  fi
  if [[ -n "$WT_SEED_CMD" ]]; then
    ( cd "$DEST" && env "${envs[@]}" bash -c "$WT_SEED_CMD" ) || rollback "WT_SEED_CMD failed"
    ok "seeded"
  fi

  # Anything the project needs on top of a migrated database — provisioning an
  # isolated E2E template, loading fixtures. It runs with the same environment
  # as the stack, so a project script that respects COMPOSE_PROJECT_NAME and its
  # port variables needs no per-worktree copy of itself. Generating such copies
  # by `sed` is what produced bare-slug compose projects that no sweep could
  # attribute to a worktree.
  if [[ -n "$WT_POST_CMD" ]]; then
    ( cd "$DEST" && env "${envs[@]}" bash -c "$WT_POST_CMD" ) || rollback "WT_POST_CMD failed"
    ok "post-create done"
  fi

  # Deliberately NOT a rollback: the stack is up and the worktree is usable —
  # what is wrong is the declaration, and discarding a freshly built tree to
  # punish a config line would cost more than the finding. Held until AFTER the
  # handle is printed, and reported with its own exit code — see below.
  parity_rc=0
  assert_services_running "$DEST" || parity_rc=3

  # --- every resource we just made must be attributable, or the teardown we
  #     ship cannot reclaim it. Assert it now, while the author is watching. ---
  #
  # BL-195: this counted and reported, and the comment above it promised an
  # assertion. Zero is not a legitimate outcome here -- `--no-infra` exited
  # above and a failed `up` rolled back, so reaching this line means a stack
  # came up. Zero therefore means the project label did not take, and `down`,
  # which searches by exactly that label, has nothing to reclaim by.
  #
  # The name is `attributable`, not `unattributed`: the pipeline counts names
  # that MATCH $CPROJ. The old identifier said the opposite of its own value,
  # so the `info` line below had to re-label it to stay honest.
  attributable="$(
    { docker ps -a  --filter "label=com.docker.compose.project=$CPROJ" --format '{{.Names}}'
      # <project>_<name> exactly, the boundary orphan-sweep uses: a substring
      # match counted the resources of a sibling slug, foo-bar for foo (worktree-c04).
      { docker volume ls --format '{{.Name}}'; docker network ls --format '{{.Name}}'; } \
        | while IFS= read -r n; do [[ "$n" == "$CPROJ" || "$n" == "$CPROJ"_* ]] && printf '%s\n' "$n"; done
      # No `|| echo 0` here: `grep -c` already prints 0 on empty input, so the
      # fallback could only ever append a SECOND line and make the count
      # malformed.
    } | grep -cv "^$" 2>/dev/null
  )"
  info "attributable resources for $CPROJ: $attributable"
  # Joins parity's deferred path rather than dying here, for parity's own
  # reason: the worktree EXISTS and its stack is up. Killing the run before the
  # handle is printed would leave a running stack whose directory the caller was
  # never shown -- strictly harder to clean up than the defect being reported.
  if [[ "$attributable" -eq 0 ]]; then
    err "no Docker resource carries the project label $CPROJ — 'worktree.sh down $SLUG' has nothing to reclaim by"
    parity_rc=3
  fi

  cat <<EOF

worktree ready
  dir      $DEST
  project  $CPROJ   (slot $SLOT)
$(port_env "$SLOT" | sed 's/^/  port     /')
  teardown worktree.sh down $SLUG
EOF
  # Exit 3, NOT 2, and only after the handle above is printed. The worktree
  # EXISTS and its stack is up; what failed is the declaration. Exiting 2 here —
  # the code the "created nothing" refusals use — told a caller to retry `new`,
  # which then died on "destination already exists", stranding a running stack
  # and a claimed slot whose directory the caller had never been shown.
  #   2 = refused, nothing was created
  #   3 = created and running, but the config does not describe it
  exit $parity_rc
fi

# ---------------------------------------------------------------- down
if [[ "$cmd" == "down" ]]; then
  # Read the slot from the claim when the directory is already gone — assuming
  # slot 1 pointed the teardown at another worktree's ports.
  # `cat` on an EMPTY .wt-slot succeeds, so the `||` fallbacks never fired and
  # SLOT became "" -- which bash arithmetic reads as 0, i.e. the MAIN tree. The
  # teardown then exported dev's own ports into WT_PRE_DOWN_CMD. `new --no-infra`
  # writes exactly that empty file, so this was reachable by design, not by
  # corruption. Each source is now tried on its own and the result must be a
  # slot number, never 0 (the main tree), before it is allowed anywhere near
  # port_env. The digit form of VALID_SLOT WITHOUT its range, unlike `up`: `up`
  # starts a stack, so a slot beyond WT_MAX_SLOTS is refused there; `down` tears
  # one down, and a worktree created before WT_MAX_SLOTS was lowered still owns
  # its slot -- refusing it would leave its ports unexported and its claim held.
  SLOT="$(cat "$DEST/.wt-slot" 2>/dev/null || true)"
  [[ "$SLOT" =~ ^[1-9][0-9]{0,3}$ ]] || SLOT="$(CLAIMED_SLOT "$SLUG" || true)"
  [[ "$SLOT" =~ ^[1-9][0-9]{0,3}$ ]] || SLOT=""
  # The claim this teardown is for, as it reads NOW. It is released only if slot
  # $SLOT still holds exactly this: a `new` of the same slug that starts once
  # $DEST is gone reaps it and reserves afresh, and deleting every claim naming
  # the slug took that live reservation with it (worktree-c36).
  # The checks `new` and `up` make, before anything is torn down: a symlinked or
  # foreign slot dir is refused, never followed to take a lock or delete a claim
  # in its target. Only when one exists: a --no-infra tree has none to create.
  # With no slot recorded there is no claim to read or delete, so whatever sits at
  # the slot path is not this teardown's business.
  if [[ -n "$SLOT" ]] && [[ -e "$(SLOTDIR_FOR)" || -L "$(SLOTDIR_FOR)" ]]; then ensure_slotdir >/dev/null || exit 2; fi
  CLAIM_SEEN=""
  if [[ -n "$SLOT" && "$(awk '{print $2}' "$(SLOTDIR_FOR)/slot-$SLOT" 2>/dev/null)" == "$SLUG" ]]; then
    CLAIM_SEEN="$(cat "$(SLOTDIR_FOR)/slot-$SLOT" 2>/dev/null)"
  fi

  # docker that cannot be run is not a daemon down on purpose (BL-890). Going on
  # left the stack running and then removed the directory, and with it the
  # compose file a later teardown needs. Refused before anything is touched, for
  # a tree that has a stack: a claim held for it, or the generated root .env.
  # Not the slot: a config with no WT_PORT_VARS gets a stack and no slot, and
  # `new --no-infra --slot N` a slot and no stack. The .env is a sound signal
  # because write_wt_env runs only after `new`'s --no-infra exit (and in `up`),
  # and refuses a root .env without the marker, so every tree that ever had a
  # stack carries it and no --no-infra tree does.
  if { [[ -n "$CLAIM_SEEN" ]] || head -1 "$DEST/.env" 2>/dev/null | grep >/dev/null -F -- "$WT_ENV_MARKER_TEXT"; } \
     && ! command -v docker >/dev/null 2>&1; then
    err "docker is not on PATH (Docker Desktop installs it in /usr/local/bin); nothing was torn down or removed"
    exit 2
  fi

  build_envs "$SLOT"
  if [[ -z "$SLOT" ]]; then
    # No ports rather than the wrong ports. A worktree with no slot recorded --
    # a --no-infra tree, or one whose claim is already gone -- has no ports of
    # its own, and guessing hands the teardown someone else's.
    warn "no slot recorded for $SLUG — tearing down without slot ports"
  fi

  COMPOSE_DIR="$DEST"; [[ -d "$DEST" ]] || COMPOSE_DIR="$ROOT"
  info "tearing down $CPROJ"

  # The project's own stop recipe, before Docker's. `down` reclaims only what
  # Docker owns, so in a hybrid stack the half that runs as a host process
  # survives a teardown that reports success. This is the hook that lets a
  # project say how to stop that half.
  #
  # Deliberately NOT like the three create-path hooks: they call `rollback` on
  # failure because a half-created worktree is worse than none. Here the Docker
  # teardown is the part that must happen, and a hook that fails must not take
  # it down with it — report and continue.
  #
  # Guarded on the directory: `down` runs against an already-removed worktree on
  # the failed-teardown recovery path, where the subshell `cd` cannot succeed.
  if [[ -n "$WT_PRE_DOWN_CMD" && -d "$DEST" ]]; then
    info "running WT_PRE_DOWN_CMD"
    ( cd "$DEST" && env "${envs[@]}" bash -c "$WT_PRE_DOWN_CMD" ) \
      || warn "WT_PRE_DOWN_CMD failed (exit $?) — continuing with the Docker teardown"
  fi

  # What could not be verified reclaimed. Any entry withholds the claim and the
  # exit 0 below (worktree-c02): releasing over it left resources no claim tracks.
  unreclaimed=""
  # Bounded: a wedged daemon hung both calls here for good. A legitimate `down -v`
  # can take minutes, hence its own, longer deadline.
  judge_volumes "$COMPOSE_DIR" with_timeout "${AIDEX_DOCKER_TIMEOUT:-30}" env "${envs[@]}"
  ( cd "$COMPOSE_DIR" && with_timeout "${AIDEX_DOWN_TIMEOUT:-300}" \
      env "${envs[@]}" docker compose -p "$CPROJ" --profile '*' down ${vflag:+"$vflag"} --rmi local --remove-orphans ) \
    || unreclaimed="compose down failed (exit $?)"
  remove_own_volumes with_timeout "${AIDEX_DOCKER_TIMEOUT:-30}"

  # `--rmi local` cannot reach untagged layers this project built; nothing else
  # ever revisits them. Label-scoped, so only this project can be touched.
  # This is the backstop, not the reclaim: neither `up -d` above rebuilds, so the
  # layers found here were orphaned by rebuilds *during* the worktree's life
  # (Playwright's global-setup `up -d --build`), and the generated test-e2e.sh
  # reclaims each one at the end of the run that orphaned it (BL-372/BL-377).
  dangling="$(with_timeout "${AIDEX_DOCKER_TIMEOUT:-30}" docker images -f dangling=true -f "label=com.docker.compose.project=$CPROJ" -q | tr '\n' ' ')"
  if [[ -n "${dangling// /}" ]]; then
    info "reclaiming untagged layers built by $CPROJ: $dangling"
    docker rmi $dangling >/dev/null 2>&1
  fi

  claim_held() {  # does slot $SLOT still hold the claim this teardown read?
    [[ -n "$CLAIM_SEEN" && "$(cat "$(SLOTDIR_FOR)/slot-$SLOT" 2>/dev/null)" == "$CLAIM_SEEN" ]]
  }
  release_claim() {  # compare-and-delete, under the lock `new` allocates under
    local sd
    [[ -n "$CLAIM_SEEN" ]] || return 0
    # Checked again at the release: the preamble's check is minutes old by now.
    sd="$(ensure_slotdir)" || exit 2
    acquire_slot_lock "$sd"
    claim_held && { rm -f "$sd/slot-$SLOT"; info "released slot $SLOT"; }
    release_slot_lock "$sd"
  }

  # A zero exit from compose is not proof; ask.
  # The sweep exits 0 when the daemon is unreachable, by design -- it cannot
  # enumerate, so it reports nothing. Printing that as "no resource remains" made
  # an unreachable daemon read as positive proof of a clean teardown, and the
  # slot claim was released on the strength of it. Refusing the teardown would be
  # wrong (a --no-infra worktree has no stack to reach), so what is withheld is
  # the CLAIM, not the teardown.
  # A wedged Docker Desktop accepts the socket and never answers; 30 s covers a cold start.
  dt="${AIDEX_DOCKER_TIMEOUT:-30}" drc=0
  with_timeout "$dt" docker info >/dev/null 2>&1 || drc=$?
  if [[ $drc -ne 0 ]]; then
    [[ $drc -eq 142 ]] && warn "Docker did not answer within ${dt} s."
    warn "Docker daemon unreachable — teardown completed, but nothing could be verified reclaimed."
    warn "Re-run 'orphan-sweep.sh --slug $SLUG' once the daemon is back."
    unreclaimed="${unreclaimed:+$unreclaimed; }the Docker daemon is unreachable"
  elif bash "$SWEEP" --slug "$SLUG" >/dev/null 2>&1; then
    ok "no Docker resource remains attributable to $CPROJ"
  else
    warn "residue remains:"; bash "$SWEEP" --slug "$SLUG" 2>&1 | sed 's/^/  /'
    unreclaimed="${unreclaimed:+$unreclaimed; }residue remains (listed above)"
  fi
  # What is withheld is the CLAIM, so with no claim held (a --no-infra tree, a
  # slug whose claim is already gone) there is nothing to withhold: the warnings
  # above are the whole report and the teardown exits as it always did.
  claim_held || unreclaimed=""

  # --- what Docker never owned ------------------------------------------------
  #
  # The sweep above answers "is any Docker resource left?" and that is the wrong
  # question for a hybrid stack. In this family half the stack runs as a host
  # process, so `down` could report a clean teardown while a vite kept holding
  # the slot's port and the worktree directory — and the next `new` collided on
  # a port whose owner nothing on screen named.
  #
  # ONE lsof pass, not one per candidate: ~980 processes in ~0.5s, measured.
  # `-a` is mandatory and load-bearing — lsof ORs its selection options, so
  # without it `-u UID -d cwd` returned 106,740 lines in 10.5s instead of 1,959
  # in 0.5s: wrong answers and a 20x slowdown, silently.
  #
  # Matched by PATH PREFIX, never by a `(deleted)` marker: Linux appends one to a
  # removed cwd, macOS does not (measured — it still reports the full path after
  # `rm -rf`), so a parser that requires the marker finds nothing here.
  # Matched against $DEST as assigned, which is already resolved through its
  # PARENT rather than through itself. That is load-bearing twice over: lsof
  # reports resolved paths (/tmp is a symlink to /private/tmp on macOS, so a raw
  # string compare matches nothing), and the directory may be gone — which is
  # precisely the case this scan exists for.
  #
  # `$$` and `$PPID` are excluded because they are not survivors of the teardown,
  # they are what ran it — `worktree.sh down` invoked from inside the worktree is
  # ordinary. It also keeps --reap from ever signalling the caller's own shell.
  #
  # The `cd /` is the other half of that, and it is not optional: run from inside
  # the worktree, this scan's OWN children — the substitution subshell, lsof,
  # awk, grep, `id` — all inherit that cwd and report themselves as survivors.
  # Verified in isolation: without it the scan named seven phantom PIDs beside
  # the one real holder. `holders` is only ever called as `$(holders)`, so the
  # cd applies to the whole pipeline and never touches the caller's own cwd.
  holders() {
    cd / 2>/dev/null || return 1
    lsof -a -u "$(id -u)" -d cwd -Fpn 2>/dev/null | awk -v dir="$DEST" '
      /^p/ { pid = substr($0, 2); next }
      /^n/ { path = substr($0, 2)
             if (path == dir || index(path, dir "/") == 1) print pid }
    ' | grep -vx -e "$$" -e "$PPID"
  }

  # Age and port are what make the report actionable: age separates "started
  # before this worktree existed" from "started by it", and the port is the
  # answer to why the next `new` will collide. The listener lookup is verified to
  # surface IPv6-only listeners (`TCP [::1]:5173 (LISTEN)`), which is the case
  # that has bitten this codebase before.
  describe_holders() {
    local p age port cmd
    for p in $1; do
      age="$(ps -o etime= -p "$p" 2>/dev/null | tr -d ' ')"
      port="$(lsof -nP -a -p "$p" -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1 && !d {n=split($9,a,":"); print a[n]; d=1}')"
      cmd="$(ps -o comm= -p "$p" 2>/dev/null)"
      printf '  pid %s  age %s  port %s  %s\n' "$p" "${age:-?}" "${port:--}" "${cmd##*/}"
    done
  }

  survivors="$(holders)"
  if [[ -n "$survivors" ]]; then
    warn "the Docker teardown is complete, but these host processes still hold $DEST:"
    describe_holders "$survivors" >&2
    if $REAP; then
      # By PID, one signal each, and only PIDs this scan just reported. Never a
      # name or a pattern: `pkill vite` reaches the main tree and every sibling
      # project. No escalation to -9 either — a process that ignores TERM is
      # reported, because killing something harder than it asked for is how a
      # teardown starts destroying work.
      for p in $survivors; do
        kill "$p" 2>/dev/null && info "reaped pid $p" || warn "could not signal pid $p"
      done
      sleep 1
      still="$(holders)"
      if [[ -n "$still" ]]; then
        warn "still holding $DEST after --reap (not escalating to -9):"
        describe_holders "$still" >&2
      else
        ok "--reap: every reported process is gone"
      fi
    else
      warn "they keep the port and the directory; re-run with --reap to kill them by PID"
    fi
  fi

  # The claim is released only when the worktree is REALLY gone. Releasing it on
  # the way out left a directory with no stack and no slot — a limbo `up` could
  # not resume deterministically and `new` refused to recreate.
  if $KEEP_DIR; then
    ok "--keep-dir: $DEST left in place ($(claim_held && echo "slot $SLOT still claimed" || echo "no slot claimed"); resume with: worktree.sh up $SLUG)"
    [[ -z "$unreclaimed" ]] || { err "the Docker teardown is not verified: $unreclaimed"; exit 1; }
    exit 0
  fi

  # Read the branch names BEFORE the removal. `list` reads them out of the
  # worktree's own checkout, and after `git worktree remove` there is no checkout
  # to read — so a name captured afterwards is empty and the deletion silently
  # does nothing. Captured unconditionally: the cost is one git call per repo and
  # it keeps the ordering trap from reappearing if the flag is ever moved.
  declare -a WT_BRANCHES=()
  BRANCH_UNRESOLVED=0
  if [[ -d "$DEST" ]]; then
    want="$(cat "$DEST/.wt-branch" 2>/dev/null || true)"
    for pp in $WT_PARTICIPANTS; do
      b="$(basename "$pp")"
      [[ -d "$DEST/$b" ]] || continue
      brname="$(git -C "$DEST/$b" branch --show-current 2>/dev/null || true)"
      # Only the branch this worktree was CREATED with is ever a candidate. If
      # the checkout has moved on -- switched to another branch, or detached --
      # the current name belongs to something else and deleting it would remove
      # a ref nobody asked about while leaving the intended one behind.
      #
      # A missing or empty .wt-branch cannot name the branch. It must never fall
      # back to the current one: that fallback is precisely the wrong-target
      # deletion, and a worktree created before this file existed is exactly the
      # case that would take it.
      #
      # BL-193 proposed `git worktree list --porcelain` as a second, authoritative
      # source. It is not one. Measured 2026-08-22: after a checkout switches
      # branches that command reports the NEW branch, so it is `branch
      # --show-current` under another name and using it would be the same
      # wrong-target deletion. $brname below already holds that value; it is
      # REPORTED as information and never acted on.
      #
      # So the branch cannot be deleted here -- but the command must not report
      # success over it either, which is what it did. It sets a flag and the exit
      # code is held until after the teardown, which succeeded and must not read
      # as failed.
      if [[ -z "$want" ]]; then
        if $DELETE_BRANCH; then
          if [[ -e "$DEST/.wt-branch" ]]; then
            err "--delete-branch: $b has an EMPTY .wt-branch — the branch it was created with was never recorded"
          else
            err "--delete-branch: $b has no .wt-branch — this worktree pre-dates the file"
          fi
          err "  its checkout is on '${brname:-detached HEAD}', which is NOT proof of what it was created with"
          err "  delete it yourself once you know:  git -C $(printf '%q' "$ROOT/$pp") branch -d <branch>"
          BRANCH_UNRESOLVED=1
        fi
      elif [[ "$want" != "$brname" ]]; then
        $DELETE_BRANCH && warn "--delete-branch: $b is on '${brname:-detached HEAD}', not the created '$want' — skipped"
      else
        # The PATH, not the basename: the deletion below resolves "$ROOT/$repo",
        # and for a nested participant $ROOT/<basename> does not exist, so the
        # branch was reported "not in the workspace" and silently never deleted.
        WT_BRANCHES+=("$pp|$want")
      fi
    done
  fi

  # Named for what happened: with no directory only the Docker teardown ran (the
  # recovery path), and "removed <path>" over it was a false report (BL-947).
  done_line="no worktree directory at $DEST — only the Docker teardown ran"
  if [[ -d "$DEST" ]]; then
    done_line="removed $DEST"
    remove_args
    $FORCE && REMOVE_ARGS+=(--force)
    if ! ( cd "$ROOT" && AIDEX_WT_INTERNAL=1 bash "$MULTI" "${REMOVE_ARGS[@]}" ); then
      err "the stack is down but $DEST could not be removed."
      if IS_DIRTY "$DEST"; then
        err "it holds uncommitted work:"
        DIRTY_LINES "$DEST" >&2
        err "commit or stash it, then re-run — or pass --force to DISCARD it."
      fi
      err "slot $SLOT stays claimed so nothing else takes it; resume with: worktree.sh up $SLUG"
      exit 1
    fi
  fi
  # Second pass, now that the directory is gone. The first ran with the removal
  # still pending, so anything only this one sees is what the removal surfaced.
  # Only the difference is printed: repeating the first list in full would train
  # a reader to skip both.
  # `$(holders)` first, then sort — never `<(holders | sort -u)`. In a pipeline
  # inside a process substitution the `sort` is forked with the CALLER's cwd, so
  # it becomes a phantom survivor of exactly the kind the `cd /` above removes.
  late_now="$(holders)"
  late="$( comm -13 <(printf '%s\n' $survivors | sort -u) <(printf '%s\n' $late_now | sort -u) )"
  if [[ -n "${late// /}" ]]; then
    warn "these turned up only after $DEST was removed, and hold a path that no longer exists:"
    describe_holders "$late" >&2
  fi

  if [[ -z "$unreclaimed" ]]; then
    release_claim
    # Only the resolved slot is released (c36); a claim this slug holds on any
    # other slot may be a concurrent run's, so it is reported, not removed.
    for f in "$(SLOTDIR_FOR)"/slot-*; do
      [[ -e "$f" && "$f" != "$(SLOTDIR_FOR)/slot-$SLOT" && "$(awk '{print $2}' "$f" 2>/dev/null)" == "$SLUG" ]] || continue
      warn "'$SLUG' also holds slot ${f##*/slot-}, not the slot this teardown resolved (${SLOT:-none}); it stays claimed. If no worktree.sh run for '$SLUG' is in flight, free it with: rm $f"
    done
  else
    err "the Docker teardown is not verified: $unreclaimed."
    err "slot ${SLOT:-(none recorded)} stays claimed so nothing else takes it; re-run 'worktree.sh down $SLUG' once that is resolved."
  fi
  ok "$done_line"

  # The branch is the last thing a torn-down worktree leaves behind, and nothing
  # in the suite ever removed it — so every finished worktree left a branch in
  # each participant repo, indistinguishable from live work.
  #
  # `git branch -d` is the first gate: it refuses a branch not merged into its
  # upstream or HEAD. A PR merged by SQUASH (or rebase) lands as new commits, so
  # its branch is never an ancestor and `-d` refuses it forever; a team that
  # squash-merges every PR kept every branch. So a not-fully-merged refusal (only
  # that one; any other is printed in git's words) gets one second gate, and only
  # one: the branch tip must EQUAL the head of a MERGED PR for that branch (gh pr
  # list --head <br> --state merged). Then the exact commit is what was merged
  # and `-D` deletes it. Anything else keeps the branch and the warning
  # names why: no merged PR; a tip behind the merged head (nothing unmerged, but
  # not the merged commit either, so a human deletes it), past it (unmerged work)
  # or unlike a head this clone lacks; gh missing or failing; or `-D` itself
  # failing, in git's words. There is still no
  # --force sibling: the point of refusing is that the work is not in the trunk.
  # The empty case is an ELSE, not a warning followed by the loop anyway. On
  # bash 3.2 (the macOS system shell) expanding an empty array under `set -u` is
  # fatal, so the loop aborted the script with a raw "unbound variable" and exit
  # 1 over a teardown that had already fully succeeded. Two reachable paths hit
  # it: the stranded-directory recovery `list` itself prescribes, and an ordinary
  # detached HEAD.
  if $DELETE_BRANCH; then
    if [[ ${#WT_BRANCHES[@]} -eq 0 ]]; then
      warn "--delete-branch: no branch was eligible for deletion; nothing deleted"
    else
    for entry in "${WT_BRANCHES[@]}"; do
      repo="${entry%%|*}"; br="${entry#*|}"
      [[ -d "$ROOT/$repo" ]] || { warn "--delete-branch: $repo is not in $ROOT — skipped"; continue; }
      # LC_ALL=C: the refusal text is matched below, and a translated git
      # would otherwise skip the merged-PR gate.
      if out="$(LC_ALL=C git -C "$ROOT/$repo" branch -d "$br" 2>&1)"; then
        ok "deleted branch $br in $repo"
      elif ! grep -qi 'not fully merged' <<<"$out"; then
        # Refused for another reason (checked out elsewhere, ...): git's own
        # words, and no PR lookup -- a merged PR would not make -D succeed.
        warn "kept branch $br in $repo — $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-160)"
      elif ! command -v gh >/dev/null 2>&1; then
        warn "kept branch $br in $repo — not merged into HEAD, and gh is not installed to look for a merged PR"
      elif ! heads="$(cd "$ROOT/$repo" && gh pr list --head "$br" --state merged --json headRefOid --jq '.[].headRefOid')"; then
        warn "kept branch $br in $repo — not merged into HEAD, and gh failed looking for a merged PR (its error is above)"
      elif [[ -z "$heads" ]]; then
        warn "kept branch $br in $repo — not merged into HEAD, and no merged PR found for it"
      elif tip="$(git -C "$ROOT/$repo" rev-parse "refs/heads/$br")"; ! grep -qxF "$tip" <<<"$heads"; then
        # Kept either way; only the reason differs, by precedence. behind: a
        # tip contained in a merged head (the PR was updated on the forge, then
        # squashed) holds nothing unmerged. differs: a head this clone lacks may
        # still contain the tip, so "moved past" would be a guess. moved past:
        # every head is local and none contains the tip.
        why=""
        for h in $heads; do
          if ! git -C "$ROOT/$repo" cat-file -e "$h^{commit}" 2>/dev/null; then
            why="its tip differs from the merged PR head, which this clone does not have"
          elif git -C "$ROOT/$repo" merge-base --is-ancestor "$tip" "$h"; then
            why="its tip is behind the merged PR head, so nothing here is unmerged; if sure, delete it by hand: git -C $(printf '%q' "$ROOT/$repo") branch -D $(printf '%q' "$br")"
            break
          elif [[ -z "$why" ]]; then
            why="its tip moved past the merged PR head: it holds commits the PR did not merge"
          fi
        done
        # gh output holding no oid at all leaves the loop without a reason.
        warn "kept branch $br in $repo — ${why:-gh printed no usable merged PR head}"
      elif out="$(git -C "$ROOT/$repo" branch -D "$br" 2>&1)"; then
        ok "deleted branch $br in $repo — its tip is the head of a merged PR (squash or rebase merge)"
      else
        warn "kept branch $br in $repo — git branch -D failed: $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-160)"
      fi
    done
    fi
  fi
  # Held until here, and 3 rather than 1, for the reason `new` holds its parity
  # failure: 1 is what a FAILED teardown returns (the directory is still there,
  # the slot still claimed, "resume with: worktree.sh up"), and this teardown
  # fully succeeded. What is unfinished is one branch nobody can name.
  #   1 = the teardown itself failed: the worktree is still there, or its Docker
  #       resources could not be verified reclaimed; the slot stays claimed
  #   3 = torn down, but --delete-branch could not identify a branch to delete
  [[ -n "$unreclaimed" ]] && exit 1   # reported where the claim was withheld
  if [[ "${BRANCH_UNRESOLVED:-0}" -ne 0 ]]; then
    err "--delete-branch could not identify the branch; the teardown itself succeeded."
    exit 3
  fi
  exit 0
fi
