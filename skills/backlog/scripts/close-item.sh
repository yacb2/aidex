#!/usr/bin/env bash
# close-item.sh — atomically close a backlog item (D-10): set status, record
# resolving commit(s), stamp `updated`, move to _archive/, rebuild the index.
# Never edit `status` by hand — this is the one supported close path.
#
# Usage:
#   close-item.sh <BL-id | filename | path> [options]
#   close-item.sh --reopen <BL-id | filename | path> [--reason "<text>"] [--no-index]
#
# Options:
#   --status <done|dropped>     default: done
#   --commit <sha>              resolving commit (repeatable). Use when the item
#                               was fixed directly, with no plan (D-09 provenance).
#   --superseded-by <type/ref>  mark superseded (still closes: status is set and the item archived;
#                               the index shows "superseded →")
#   --escalated-to <type/ref>   mark handed off (e.g. plan/<slug>); added to the links the item
#                               already has, never replacing them (drop a stale one first
#                               with define-item.sh --escalated-to)
#   --reason "<text>"           appended under ## Notes
#   --no-index                  skip index regeneration
#   --sweep                     sweep mode: closing `done` REQUIRES a ## Verification
#                               section whose non-owner rows all carry a proof (a cell
#                               that is empty or a placeholder — "not run", "pending",
#                               placeholder-proofs.txt — is no proof) and whose rows
#                               meet the item's `surface` minimum; otherwise exit 2,
#                               nothing mutated, nothing archived. An owner row that is
#                               empty or a placeholder PARKS the item (--commit and
#                               --escalated-to are written, --reason lands as a
#                               `- Parked <date>` note). Outside sweep
#                               mode the type: bug warning below is all there is.
#   --reopen                    the reverse move for an item in _archive/ only: back to the
#                               active root, `status: open`, `updated` stamped, a line
#                               `- Reopened <date> (was <status>): <reason>` appended, index
#                               rebuilt. Every other field (commits, superseded_by,
#                               escalated_to) is kept as the record of the earlier close;
#                               correct one with define-item.sh. Takes only --reason/--no-index.
#
# Exit: 0 closed; 2 refused (nothing mutated); 4 archived and index written, but the id guard
# found a duplicate or nonconforming id (the path is still printed); any other non-zero:
# archived, index stale (the reindex's own exit code).
# --reopen exits the same way, reading "reopened" for "archived".
#
# Resolves <BL-id> against active backlog items' front-matter `id:` field.

set -euo pipefail

# Shared resolver. This file used to carry its own copy, three fixes behind:
# no $HOME boundary, no project-marker fallback, and no linked-worktree hop --
# so from inside a worktree it wrote into a directory that vanishes on teardown
# while _lib.sh consumers wrote to the main tree. Pinned by
# conventions/scripts/test-find-project-root.sh (no private copies).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../conventions/scripts" && pwd -P)/_lib.sh"
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/_backlog-lib.sh"

TARGET="" STATUS="done" SUPERSEDED="" ESCALATED="" REASON="" NO_INDEX=0 SWEEP=0
COMMITS=() REOPEN=0 STATUS_SET=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --status)        STATUS="$2"; STATUS_SET=1; shift 2 ;;
    --reopen)        REOPEN=1; shift ;;
    --commit)        COMMITS+=("$2"); shift 2 ;;
    --superseded-by) SUPERSEDED="$2"; shift 2 ;;
    --escalated-to)  ESCALATED="$2"; shift 2 ;;
    --reason)        REASON="$2"; shift 2 ;;
    --no-index)      NO_INDEX=1; shift ;;
    --sweep)         SWEEP=1; shift ;;
    -h|--help)       usage_from_header "$0"; exit 0 ;;
    -*)              die "unknown option: $1" ;;
    *)               TARGET="$1"; shift ;;
  esac
done

[[ -n "$TARGET" ]] || die "target required: <BL-id | filename | path>"
case "$STATUS" in done|dropped) ;; *) die "invalid --status: $STATUS (done|dropped)";; esac
# a line break would land in the front matter as more refs, or more keys (BL-930)
[[ "$ESCALATED" != *[$'\n\r']* ]] || die "--escalated-to takes one line: a line break is no ref"

ROOT="$(find_project_root)"
BACKLOG_DIR="$ROOT/.context/backlog"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# --- reopen: _archive/ -> active root, the one way back from a close ---
if [[ $REOPEN -eq 1 ]]; then
  [[ $STATUS_SET -eq 0 && ${#COMMITS[@]} -eq 0 && -z "$SUPERSEDED$ESCALATED" && $SWEEP -eq 0 ]] \
    || die "--reopen takes only --reason and --no-index"
  ARCH_DIR="$BACKLOG_DIR/_archive"
  FILE=""; [[ -d "$ARCH_DIR" ]] && FILE="$(resolve_backlog_target "$ARCH_DIR" "$TARGET")"
  [[ -n "$FILE" ]] || die "no archived backlog item $TARGET in $ARCH_DIR"
  # a relative or symlinked path names the same file: compare physical directories
  [[ "$(cd "$(dirname "$FILE")" && pwd -P)" == "$(cd "$ARCH_DIR" && pwd -P)" ]] \
    || die "not an archived backlog item (not in $ARCH_DIR): $FILE"
  FILE="$ARCH_DIR/$(basename "$FILE")"
  DEST="$BACKLOG_DIR/$(basename "$FILE")"
  [[ ! -e "$DEST" ]] || die "active collision: $DEST already exists"
  TODAY="$(date +%Y-%m-%d)"
  OLD_STATUS="$(awk '/^---[[:space:]]*$/{c++; if(c==2)exit} c==1 && $1=="status:"{gsub(/"/,"",$2); print $2; exit}' "$FILE")"
  TMPF="$(mktemp "$ARCH_DIR/.$(basename "$FILE").XXXXXX")" && cp -p "$FILE" "$TMPF" \
    && awk -v today="$TODAY" '/^---[[:space:]]*$/{d++} d==1 && /^status:/{print "status: open"; next}
         d==1 && /^updated:/{print "updated: " today; next} {print}' "$FILE" > "$TMPF" \
    && printf -- '\n- Reopened %s (was %s)%s\n' "$TODAY" "${OLD_STATUS:-?}" "${REASON:+: $REASON}" >> "$TMPF" \
    && mv -f "$TMPF" "$DEST" && rm -f "$FILE" || { rm -f "$TMPF"; die "could not reopen $FILE"; }
  ok "Reopened $(basename "$DEST") → open · active (was ${OLD_STATUS:-?})"
  RC=0
  [[ $NO_INDEX -eq 1 ]] || bash "$SCRIPT_DIR/register-item.sh" --reindex >/dev/null || RC=$?
  [[ $RC -eq 0 || $RC -eq 4 ]] || echo "close-item: $(basename "$DEST") was reopened but the index is stale; rebuild it with: bash $SCRIPT_DIR/register-item.sh --reindex" >&2
  printf '%s\n' "$DEST"
  exit "$RC"
fi

# --- resolve target to an active backlog file ---
FILE="$(resolve_backlog_target "$BACKLOG_DIR" "$TARGET")"
if [[ -z "$FILE" ]]; then
  [[ "$TARGET" =~ ^[Bb][Ll]-[0-9]+$ ]] && die "no active backlog item with id $(echo "$TARGET" | tr '[:lower:]' '[:upper:]') (already closed?)"
  die "cannot resolve target: $TARGET"
fi

# a relative or symlinked path names the same file: compare physical directories
[[ "$(cd "$(dirname "$FILE")" && pwd -P)" == "$(cd "$BACKLOG_DIR" && pwd -P)" ]] \
  || die "target is not an active backlog item: $FILE"

TODAY="$(date +%Y-%m-%d)"

# --- every cited commit must be ON A TREE THIS RUN IS ACTUALLY IN ---
# 2026-08-28: BL-635/636 cited a worktree branch's commits for hours while main carried
# different fixes for the same items. A hash that resolves but is not an ancestor of any
# HEAD here is a citation of work that is not here. Multi-repo workspaces (backend/.git,
# frontend/.git beside the root) are searched one level down; the first repo that has
# the commit on its current branch wins.
#
# BL-333: the caller's OWN tree is searched first, and it is usually not $ROOT. A sweep
# is mandated to run in a linked worktree (sweep-execution-policy.md stage 2) whose
# branch stays unmerged until close-out, while find_project_root deliberately hops OUT of
# that worktree so the queue and the item live in the main tree. Both hops are right;
# together they refused every hash a sweep produced, for a whole run, item 1 to item 10.
#
# The discriminant is "the tree this run is EXECUTING in", never "reachable from some
# ref": a branch in a worktree the caller is not in stays refused, which is BL-635/636
# unweakened, and so does a hash on no branch at all.
caller_tree() {  # prints the caller's worktree root when it is another checkout of $ROOT's repo
  local top common root_common
  top="$(git rev-parse --show-toplevel 2>/dev/null)" || return 1
  [[ -n "$top" && "$top" != "$ROOT" ]] || return 1
  # The same REPOSITORY, not merely some git checkout: run from an unrelated repo that
  # happens to contain the object, this would otherwise wave the hash through. The common
  # dir is what a linked worktree shares with its main tree, so it is the identity.
  common="$(cd "$top" && cd "$(git rev-parse --git-common-dir 2>/dev/null)" && pwd -P)" || return 1
  root_common="$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir 2>/dev/null)" && pwd -P)" || return 1
  [[ "$common" == "$root_common" ]] || return 1
  printf '%s' "$top"
}
CALLER_TREE="$(caller_tree || true)"

commit_on_trunk() {  # commit_on_trunk <sha> → exit 0 if a searched tree carries it, 1 if none, 3 if no repo at all
  local sha="$1" repo any=0
  for repo in ${CALLER_TREE:+"$CALLER_TREE"} "$ROOT" "$ROOT"/*/; do
    [[ -d "$repo/.git" || -f "$repo/.git" ]] || continue
    any=1
    if git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null \
       && git -C "$repo" merge-base --is-ancestor "$sha" HEAD 2>/dev/null; then
      return 0
    fi
  done
  [[ $any -eq 1 ]] && return 1 || return 3
}
# Named in the refusal, because "not here" is unactionable without "here is where I
# looked" — the two cases a caller has to tell apart are a hash from the wrong tree and
# a hash that exists nowhere.
SEARCHED="$(basename "$ROOT") (and any sub-repo)"
[[ -n "$CALLER_TREE" ]] && SEARCHED="the worktree $(basename "$CALLER_TREE"), then $SEARCHED"
# BL-646: in a split workspace (items in $ROOT's repo, code in a sub-repo) the item lives
# in a tree with no worktree of the code branch, so "run from the worktree" cannot work
# there: closures are post-merge, citing the merge sha. Say that, and name the branch
# when the sub-repo has the sha only off its current branch.
split_hint() {  # split_hint <sha> → prints the refusal tail; exit 1 when $ROOT has no sub-repo
  local sha="$1" repo name branches split=0
  for repo in "$ROOT"/*/; do
    [[ -d "$repo/.git" || -f "$repo/.git" ]] || continue
    split=1; name="$(basename "${repo%/}")"
    if git -C "$repo" cat-file -e "$sha^{commit}" 2>/dev/null; then
      branches="$(git -C "$repo" branch --contains "$sha" --format='%(refname:short)' 2>/dev/null | paste -sd, - | sed 's/,/, /g')"
      [[ -n "$branches" ]] && { printf 'sha found on branch %s of %s, not yet merged into its current branch. In a split workspace close after the merge, citing the merge sha.' "$branches" "$name"; return 0; }
    fi
  done
  [[ $split -eq 1 ]] || return 1
  printf 'In a split workspace close after the merge, citing the merge sha (or the item commit, now reachable from the sub-repo main).'
}
for i in "${!COMMITS[@]}"; do
  sha="${COMMITS[$i]}" typed="${COMMITS[$i]}"  # messages name what the caller typed (BL-930)
  [[ -n "$sha" ]] || continue
  # A ref name (HEAD, a branch, a tag) moves; the record is the commit it names now (D-09),
  # and it names it in the repo the caller is IN. Resolving it in the first searched repo
  # that has a ref of that name stored the workspace's HEAD for a close run from a sub-repo.
  if [[ ! "$sha" =~ ^[0-9a-fA-F]{4,40}$ ]]; then
    # The trunk check takes the FULL sha: an abbreviation is unique only in this repo, and
    # the searched trees start at $ROOT, where it can name another commit (BL-926).
    sha="$(git rev-parse --verify --quiet "$sha^{commit}")" \
      || die "--commit ${COMMITS[$i]} is a ref name and the repo you are in has no such commit: run from inside the repo it names, or cite the sha"
    COMMITS[$i]="$(git rev-parse --short "$sha")"
  else
    # A typed hex too, when the caller's repo has it (stored as typed); else searched as typed,
    # unless something there that peels to a commit starts with it: the prefix did not resolve,
    # so it is ambiguous (two commits, a commit and a tag), and the root may accept another (BL-930).
    if ! sha="$(git rev-parse --verify --quiet "$sha^{commit}" 2>/dev/null)"; then
      sha="$typed"
      [[ "$(git rev-parse --disambiguate="$sha" 2>/dev/null | while read -r o; do git rev-parse -q --verify "$o^{commit}" >/dev/null 2>&1 && echo; done | wc -l)" -eq 0 ]] \
        || die "--commit $typed is ambiguous in the repo you are in (more than one object starts with it): cite more of the sha"
    fi
  fi
  rc=0; commit_on_trunk "$sha" >/dev/null || rc=$?
  case $rc in
    0) ;;
    3) warn "--commit $typed not verified: no git repository under $ROOT" ;;
    *) if HINT="$(split_hint "$sha")"; then
         die "--commit $typed is not on the current branch of $SEARCHED. $HINT"
       fi
       die "--commit $typed is not on the current branch of $SEARCHED — cite a commit that is here. In a single repo, run from inside the worktree that carries it; in a split workspace (code in a sub-repo) close after the merge, citing the merge sha." ;;
  esac
done
COMMITS_STR="${COMMITS[*]:-}"

# --- sweep mode: proof is a precondition, not a warning (Q15/Q16) ---
# The warning further down is what we had, and it is the 2.2% number: measured adoption
# of a mandate that is merely written down. In a sweep the item cannot become `done`
# without a ## Verification row per criterion, each with a proof — and this check runs
# BEFORE the first mutation, so a refusal leaves the file exactly as it was.
#
# Rows: `| kind | what | proof |`, kind in test|e2e|smoke|owner. An OWNER row with an
# empty proof does not REFUSE here, but it does not let the item become `done` either:
# the item is PARKED — `awaiting: owner` written into its front-matter, status left as
# it was, nothing archived, exit 0 — so the run moves on and the item sits under
# `## Awaiting owner` in the index until the owner answers (fill the proof cell, close
# again). Owner's call 2026-08-27: an item that still needs a judgement must never read
# as closed, or it gets archived by mistake. worklist-close.sh refuses to end the run
# while any queued item is parked; the report aggregates every parked row.
# Every other empty proof cell refuses. A placeholder cell (proof_is_placeholder) counts as empty.
read_fm() { awk -v k="$2" '/^---[[:space:]]*$/{c++; if(c==2)exit} c==1 && $1==k":"{
  sub(/^[^:]*:[[:space:]]*/,""); gsub(/^"|"$/,""); print; exit}' "$1"; }
verification_rows() {  # -> "kind<TAB>what<TAB>proof" per data row
  awk 'BEGIN{insec=0}
    /^## /{insec=($0 ~ /^## Verification[[:space:]]*$/)}
    insec && /^\|/ {
      # an escaped \| is cell text (GFM), not a separator: hide it from the split
      line=$0; gsub(/\\\|/,"\036",line); sub(/^\|/,"",line); sub(/\|[[:space:]]*$/,"",line)
      n=split(line, c, "|")
      for(i=1;i<=n;i++){gsub(/^[[:space:]]+|[[:space:]]+$/,"",c[i]); gsub(/\036/,"|",c[i])}
      if (c[1]=="kind" || c[1] ~ /^:?-+:?$/) next
      # \x1f, not a tab: tab is IFS whitespace, so an empty `what` cell collapsed and
      # the proof landed in the what slot — a proven row refused with a misleading message.
      printf "%s\037%s\037%s\n", c[1], c[2], c[3]
    }' "$1"
}
# A proof cell that SAYS no proof exists is an empty cell (BL-641: "not run: no data in
# dev" closed a behaviour item), and an owner cell that says the answer is still owed is
# an unanswered one (BL-656: "awaiting owner (chain ledger d10)" archived an item that
# should have parked). proof_is_placeholder (_lib.sh) reads the one phrase list,
# conventions/scripts/placeholder-proofs.txt, shared with worklist-close.sh and
# sweep-report.py so all three agree on what "unanswered" means.
if [[ $SWEEP -eq 1 && "$STATUS" == "done" ]]; then
  SURFACE="$(read_fm "$FILE" surface)"; SURFACE="${SURFACE:-internal}"
  ROWS="$(verification_rows "$FILE")"
  [[ -n "$ROWS" ]] || die "sweep close refused: $(basename "$FILE") has no ## Verification rows — one row per criterion (kind | what | proof), then close again"
  has_test=0 has_e2e=0 has_smoke=0 has_owner_proof=0 owner_open=0 missing=""
  while IFS=$'\037' read -r kind what proof; do
    case "$kind" in
      test|e2e|smoke|owner) ;;
      *) die "sweep close refused: ## Verification row has kind '$kind' (test|e2e|smoke|owner)" ;;
    esac
    if [[ -n "$proof" ]] && proof_is_placeholder "$proof"; then
      [[ "$kind" != "owner" ]] && { missing="$missing
    - $kind: $what (the proof says no proof exists: \"$proof\")"; continue; }
      proof=""
    fi
    if [[ -z "$proof" && "$kind" != "owner" ]]; then missing="$missing
    - $kind: $what"; continue; fi
    if [[ -z "$proof" ]]; then owner_open=$((owner_open+1)); continue; fi
    case "$kind" in test) has_test=1;; e2e) has_e2e=1;; smoke) has_smoke=1;; owner) has_owner_proof=1;; esac
  done <<<"$ROWS"
  [[ -z "$missing" ]] || die "sweep close refused: ## Verification rows with an empty proof cell, or one that says no proof exists (use an owner row for what the run cannot prove):$missing"
  case "$SURFACE" in
    internal)  [[ $has_test -eq 1 ]] || die "sweep close refused: surface internal needs a proven \`test\` row" ;;
    behaviour) [[ $has_test -eq 1 && ( $has_e2e -eq 1 || $has_smoke -eq 1 ) ]] \
                 || die "sweep close refused: surface behaviour needs a proven \`test\` row AND an \`e2e\` or \`smoke\` row" ;;
    ui)        [[ $has_smoke -eq 1 ]] || die "sweep close refused: surface ui needs a proven \`smoke\` row (a screenshot is the proof)" ;;
    ops)       [[ $has_smoke -eq 1 || $has_test -eq 1 || $has_owner_proof -eq 1 ]] \
                 || die "sweep close refused: surface ops needs one proven row (a \`smoke\` with the command output, a \`test\`, or an answered \`owner\`)" ;;
    *)         die "sweep close refused: unknown surface '$SURFACE' (internal|behaviour|ui|ops)" ;;
  esac
  if [[ $owner_open -gt 0 ]]; then
    # Park, do not close: everything mechanical is proven, a judgement is still owed.
    # The resolving commits are kept too: a parked item is proven work whose sha was
    # otherwise lost until the owner closed it by hand (BL-499, 2026-08-28). --escalated-to
    # and --reason are kept for the same reason (BL-926); the reason note says Parked, not Closed.
    CI_ESC="$ESCALATED" awk -v today="$TODAY" -v commits="$COMMITS_STR" "$MERGE_AWK$ESC_AWK"'BEGIN{d=0;seen=0;seen_c=0;seen_esc=0;esc=ENVIRON["CI_ESC"]}
      /^---[[:space:]]*$/ { d++
        if (d==2 && !seen) print "awaiting: owner"
        if (d==2 && commits!="" && !seen_c) print "commits: \"" merge("", commits) "\""
        if (d==2 && esc!="" && !seen_esc) print esc_line("", esc)
        print; next }
      d==1 && /^awaiting:/ { print "awaiting: owner"; seen=1; next }
      # escalated_to ACCUMULATES (esc_line, _backlog-lib.sh; BL-360)
      d==1 && esc!="" && /^escalated_to:/ { print esc_line($0, esc); seen_esc=1; next }
      d==1 && commits!="" && /^commits:/ { val=$0; sub(/^commits:[[:space:]]*/,"",val); gsub(/"/,"",val)
        if (val=="" || val=="[]") val=""
        print "commits: \"" merge(val, commits) "\""
        seen_c=1; next }
      d==1 && /^updated:/ { print "updated: " today; next }
      { print }' "$FILE" > "$FILE.tmp" && mv "$FILE.tmp" "$FILE" \
      || { rm -f "$FILE.tmp"; die "could not rewrite the front matter of $FILE (not parked)"; }
    [[ -z "$REASON" ]] || printf -- '\n- Parked %s (awaiting owner): %s\n' "$TODAY" "$REASON" >> "$FILE"
    [[ $NO_INDEX -eq 1 ]] || bash "$SCRIPT_DIR/register-item.sh" --reindex >/dev/null 2>&1 || true
    printf 'parked: %s awaits the owner (%d owner row(s) unanswered) — not closed, not archived; fill the proof cell(s) and close again\n' "$(basename "$FILE")" "$owner_open"
    exit 0
  fi
fi

# The destination is checked BEFORE the first mutation: a collision found after the rewrite
# left the item half-closed in the active dir, and each retry appended the reason again (c12).
DEST="$BACKLOG_DIR/_archive/$(basename "$FILE")"
[[ ! -e "$DEST" ]] || die "archive collision: $DEST already exists"

# --- mutate front-matter (status, updated, optional superseded_by/escalated_to/commits) ---
CI_ESC="$ESCALATED" awk -v status="$STATUS" -v today="$TODAY" -v sup="$SUPERSEDED" -v commits="$COMMITS_STR" "$MERGE_AWK$ESC_AWK"'
  BEGIN { d=0; infm=0; seen_sup=0; seen_esc=0; seen_commits=0; esc=ENVIRON["CI_ESC"] }
  /^---[[:space:]]*$/ {
    d++
    if (d==1) { infm=1; print; next }
    if (d==2) {
      if (sup!="" && !seen_sup) print "superseded_by: " sup
      if (esc!="" && !seen_esc) print esc_line("", esc)
      if (commits!="" && !seen_commits) print "commits: \"" merge("", commits) "\""
      infm=0; print; next
    }
  }
  infm==1 {
    if ($0 ~ /^awaiting:/) next
    if ($0 ~ /^status:/)  { print "status: " status; next }
    if ($0 ~ /^updated:/) { print "updated: " today; next }
    if (sup!="" && $0 ~ /^superseded_by:/) { print "superseded_by: " sup; seen_sup=1; next }
    # accumulates, as on park: the links a parked item gathered survive the close (BL-926)
    if (esc!="" && $0 ~ /^escalated_to:/)  { print esc_line($0, esc); seen_esc=1; next }
    if (commits!="" && $0 ~ /^commits:/) {
      val=$0; sub(/^commits:[[:space:]]*/,"",val); gsub(/"/,"",val)
      gsub(/^[[:space:]]+|[[:space:]]+$/,"",val)
      if (val=="[]") val=""
      print "commits: \"" merge(val, commits) "\""
      seen_commits=1; next
    }
    print; next
  }
  { print }
' "$FILE" > "$FILE.tmp" && mv "$FILE.tmp" "$FILE" \
  || { rm -f "$FILE.tmp"; die "could not rewrite the front matter of $FILE (not closed)"; }

# --- optional closing note ---
if [[ -n "$REASON" ]]; then
  printf -- '\n- Closed %s (%s): %s\n' "$TODAY" "$STATUS" "$REASON" >> "$FILE"
fi

# --- bug items close with proof of RED->GREEN, or say so (BL-134) ---
# The enforcement half of the start-item.sh route: a `type: bug` item that
# closes as done with no RED/GREEN evidence is the 2.2%-adoption failure showing
# up at the other end. Warn, never block — the visual/CSS exception is real, and
# items predating this carry no proof by construction.
if [[ "$STATUS" == "done" ]]; then
  ITEM_TYPE="$(awk '/^---[[:space:]]*$/{c++; if(c==2)exit} c==1 && $1=="type:"{gsub(/["\047]/,"",$2); print $2; exit}' "$FILE")"
  if [[ "$ITEM_TYPE" == "bug" ]]; then
    # Both YAML shapes: `proof_links: [a, b]` on one line, and the block list
    # the conventions document (`proof_links:` then indented `- ` entries).
    # Reading only the same-line value made a correctly-proven item warn.
    PROOF="$(awk '/^---[[:space:]]*$/{c++; if(c==2)exit}
      c==1 && $1=="proof_links:"{inline=$0; sub(/^[^:]*:[[:space:]]*/,"",inline); inlist=1; next}
      c==1 && inlist{
        if ($0 ~ /^[[:space:]]+-[[:space:]]*[^[:space:]]/) {found=1; exit}
        else if ($0 ~ /^[^[:space:]]/) {inlist=0}}
      END{print (found ? "LIST" : inline)}' "$FILE")"
    HAS_PROOF=1
    [[ -z "$PROOF" || "$PROOF" == "[]" || "$PROOF" == '""' ]] && HAS_PROOF=0
    # HTML comments are stripped first: a template comment must never read as proof.
    # python, not sed: BSD sed reads `:a; s/…` as one label name, emits the input
    # unchanged and exits 0 — a silent no-op (found by review 2026-08-27).
    # This step is warn-only and runs after the front matter is written: it must not abort
    # the close (BL-926). errors="replace" for a non-UTF-8 byte; an empty body (so: the
    # warning) when python3 itself fails.
    BODY_NO_COMMENTS="$(python3 -c 'import re,sys; print(re.sub(r"<!--.*?-->", "", open(sys.argv[1], errors="replace").read(), flags=re.S))' "$FILE")" \
      || BODY_NO_COMMENTS=""
    if [[ $HAS_PROOF -eq 0 ]] && ! { grep -qE '\bRED\b' <<<"$BODY_NO_COMMENTS" && grep -qE '\bGREEN\b' <<<"$BODY_NO_COMMENTS"; }; then
      warn "bug item closing with no RED->GREEN proof (no proof_links, no RED/GREEN line in the body)"
      warn "  the regression test is what proves this bug fixed — see bugfix, and the"
      warn "  bug-fix policy in CLAUDE.md. Purely visual/CSS bugs are the documented exception."
    fi
  fi
fi

# --- move to _archive/ ---
mkdir -p "$BACKLOG_DIR/_archive"
mv "$FILE" "$DEST"
ok "Closed $(basename "$FILE") → $STATUS · archived"
# A backlog item's companion is always a sibling, never inside it, so `mv` alone
# leaves every one of them behind.
# Consultation pages under reports/ move first, to reports/_archive/ (BL-993): by anchor,
# by the item's id, its ticket key or its review refs, each with its group of files.
REPORT_IDS=()
while IFS= read -r _rid; do REPORT_IDS+=("$_rid"); done < <(item_work_ids "$DEST")
archive_reports_by_work_id "$ROOT/.context" "backlog/$(basename "$FILE")" ${REPORT_IDS[@]+"${REPORT_IDS[@]}"}
archive_companions "$ROOT/.context" "backlog/$(basename "$FILE")" "$BACKLOG_DIR/_archive"
[[ -n "$COMMITS_STR" ]] && ok "  commits: $COMMITS_STR"

# --- rebuild index ---
if [[ $NO_INDEX -eq 0 ]]; then
  RC=0
  bash "$SCRIPT_DIR/register-item.sh" --reindex >/dev/null || RC=$?
  if [[ $RC -eq 0 ]]; then
    ok "  index rebuilt"
  else
    # --reindex exits 4 AFTER writing the index when the id guard finds a problem; any other
    # non-zero exit means the index is stale. The path is printed either way (the item is
    # archived) and the exit code is the reindex's.
    if [[ $RC -ne 4 ]]; then
      echo "close-item: $(basename "$DEST") was archived but the index is stale; rebuild it with: bash $SCRIPT_DIR/register-item.sh --reindex" >&2
    fi
    printf '%s\n' "$DEST"
    exit "$RC"
  fi
fi

printf '%s\n' "$DEST"
