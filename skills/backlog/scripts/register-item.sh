#!/usr/bin/env bash
# register-item.sh — create a backlog entry in .context/backlog/.
#
# Usage (non-interactive):
#   register-item.sh --origin <manual|audit|issue|request|communication|plan|sweep> [options]
#
# Options:
#   --title "<title>"              title for the entry (required for non-interactive)
#   --finding <id>                 (when --origin audit) finding ID
#   --audit-run <slug>             (when --origin audit) run folder name
#   --issue <id>                   (when --origin issue) issue ID
#   --request <file>               (when --origin request) request file path
#   --communication <folder>       (when --origin communication) the communication folder
#                                  (received|sent|meetings)/<YYYY-MM-DD>-<slug>
#   --plan <slug|path>             (when --origin plan) the plan this was deferred from,
#                                  mid-run by plan-exec: a single-file plan's
#                                  filename or a modular plan's folder
#   --worklist <slug|path>         (when --origin sweep) the sweep's work-list: work found
#                                  mid-sweep is registered, judged against the kickoff
#                                  criteria and appended to the queue — never asked (Q11)
#   --priority <P0|P1|P2|P3>       default: P2 (code only — see references/01-backlog-conventions.md)
#   --type <bug|improvement|task|idea>  work kind (default: task) — a facet, one queue
#   --blocked-by "<who/what>"      optional Blocked modifier; priority is kept, item listed under Blocked
#                                  (with an active profile, an item with a lane stays in it)
#   --estimate <XS|S|M|L|XL>       default: M
#   --surface <internal|behaviour|ui|ops>  what the change is visible as (default: internal;
#                                  ops = no test surface: config, infrastructure, canon, other-repo state);
#                                  sets the minimum proof close-item.sh --sweep requires
#   --verify "<how this will be proven>"  the registration hypothesis, one line; confirmed
#                                  or corrected at triage, made concrete in ## Verification
#   --touches "<path, path, …>"    files or modules the item will change (define-item.sh's
#                                  validation, delegated); a registrar who has the paths in
#                                  hand writes them now, not at the next kickoff (BL-273)
#   --depends "<BL-NNN[, …]>"      ids that must close first (`merge:BL-NNN` = same change)
#   --raise <to-raise|raised>      an unconfirmed team finding, written by define-item.sh
#                                  (`--raise none` is define-item.sh's, never a registration's)
#   --ticket <KEY>                 `ticket: "issue/<KEY>"` (define-item.sh validates the key);
#                                  the title starts with the key, so the filename slug carries it
#   --parent <KEY>                 `parent: "issue/<KEY>"`; the title is left alone
#   --review <repo>#<n>            a teammate's PR to review: `review: "pr/<repo>#<n>@requested"`,
#                                  title `Review <repo>#<n> (<KEY>)` (the key from --ticket) unless
#                                  --title is given
#                                  With an ACTIVE backlog profile (.context/profiles/backlog.md
#                                  with tracker_paths or ticket_pattern set): a --touches token
#                                  whose first path segment is a tracker_paths word routes the
#                                  item to `raise: to-raise` (one stderr line says so), unless
#                                  --raise, --ticket or --review is given; and --origin issue
#                                  writes the --issue key as `ticket`. Routing refuses
#                                  nothing; the one refusal is an --issue, --ticket or --parent key
#                                  outside ticket_pattern (R1, exit 2).
#   --context "<prose>"            the ## Context body, replacing the template prompt
#   --acceptance "<criterion>"     one ## Acceptance bullet; repeat the flag for more
#                                  Every registration ends by printing define-check.py's
#                                  verdict for the new id and, when underdefined, the exact
#                                  command that completes it. None of these is mandatory.
#   --status <open|doing|done|dropped>  default: open
#   --slug <kebab-case>            override auto-generated slug
#   --escalate-to <target-repo>    register a linked counterpart in another repo's backlog
#                                  (source gets escalated_to, target gets origin — see
#                                  --source-id to stamp an existing item instead of a new stub)
#   --source-id <BL-id>            (with --escalate-to) stamp this existing item as the source
#   --list                         list open entries grouped by priority (P0 → P3 + Blocked)
#   --reindex                      regenerate 00-index.md from front-matter, then exit
#                                  exit 0 clean; exit 4 = index WRITTEN but the id guard failed (an id is
#                                  duplicated or not a BL-NNN shape); exit 1 = index not written (stale)
#   --check-ids                    run only that id guard, read-only (no index write); exit 1 on any problem
#   --no-index                     skip auto-regen of 00-index.md after writing entry
#
# Interactive mode (no args): prompts for title, origin, priority.
#
# On success, prints the created file path to stdout.

set -euo pipefail

# Shared resolver. This file used to carry its own copy, three fixes behind:
# no $HOME boundary, no project-marker fallback, and no linked-worktree hop --
# so from inside a worktree it wrote into a directory that vanishes on teardown
# while _lib.sh consumers wrote to the main tree. Pinned by
# conventions/scripts/test-find-project-root.sh (no private copies).
. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../conventions/scripts" && pwd -P)/_lib.sh"
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/_backlog-lib.sh"

# Convert a title to a kebab-case slug (3–6 meaningful words). The newline strip is
# load-bearing: sed is line-oriented, so without it a multi-line title produced a
# filename containing literal newlines.
title_to_slug() {
  printf '%s' "$1" \
    | tr '\n\r' '  ' \
    | tr '[:upper:]' '[:lower:]' \
    | sed -E 's/[^a-z0-9]+/-/g; s/^-+|-+$//g' \
    | cut -c1-60 \
    | sed -E 's/-+$//'
}

# The ONE enumeration of the backlog's three directories, and the ONE id reader.
# There were three hand-rolled copies of this glob + awk pair, already drifted in
# both the directory order and the awk match. Found 2026-08-10 by review.
#
# Order is not cosmetic. Active, then _deferred, then _archive — it decides which file
# wins when the same id exists in two of them, and a deferred item is live where an
# archived one is closed, so resolving to the archived copy would stamp the wrong item.
# (The aggregating callers do not care; the resolver does, so its order is the one kept.)
# Active + _deferred + _archive are all scanned because an id is never reused — they
# stay stable for commit-trailer refs (D-09).
backlog_files() {
  local dir="$1" f
  shopt -s nullglob
  for f in "$dir"/*.md "$dir"/_deferred/*.md "$dir"/_archive/*.md; do
    [[ -f "$f" ]] && printf '%s\n' "$f"
  done
  shopt -u nullglob
}

# The raw `id:` value from a file's front-matter, or empty.
read_entry_id() {
  awk '/^---[[:space:]]*$/{c++; if(c==2) exit} c==1 && $1 ~ /^id:/ {print $2; exit}' "$1"
}

# read_entry_id for MANY files in one awk process (BL-686): "<path><TAB><id>" per
# file read from stdin, id empty when absent. Same match rule as read_entry_id.
read_entry_ids_batch() {
  awk '
    BEGIN {
      while ((getline f) > 0) {
        c = 0; id = ""
        while ((getline s < f) > 0) {
          if (s ~ /^---[[:space:]]*$/) { c++; if (c == 2) break }
          if (c == 1) { split(s, a); if (a[1] ~ /^id:/) { id = a[2]; break } }
        }
        close(f)
        print f "\t" id
      }
      exit
    }'
}

# Emit every assigned id as "<number><TAB><path>", one per line.
scan_backlog_ids() {
  # Digit-strip and formatting happen inside awk, and nothing is written from a bash
  # loop fed live by a pipe: on bash 3.2 that printf hit "Interrupted system call"
  # when the batch children exited, and set -e then lost the rest of the stream.
  backlog_files "$1" | read_entry_ids_batch | awk -F'\t' '
    { v = $2; gsub(/[^0-9]/, "", v); if (v != "") { sub(/^0+/, "", v); if (v == "") v = "0"; print v "\t" $1 } }'
}

# Compute the next sequential backlog id (BL-NNN) — one above the highest assigned
# inside this clone's range (backlog_id_range; the whole window when none is set).
# Only ids already in the sequence's own shape count toward the max: a hand-authored
# `BL-20260610` would otherwise push the sequence into the millions, and every id
# minted after it would be nonconforming too. Legacy ids sit in a different
# namespace, so skipping them can never reuse one.
#
# The window is 3-to-5 digits, not exactly 3. `printf 'BL-%03d'` is a MINIMUM width, so
# at max=999 it mints BL-1000 — which an exactly-three-digit filter then rejects, leaving
# max pinned at 999 and BL-1000 re-minted for every later item, forever. Five digits keeps
# the runway to BL-99999 while still skipping a date-shaped legacy id (BL-20260610, eight
# digits), which is the case this filter exists for. Found 2026-08-10 by review.
next_backlog_id() {
  local dir="$1" range lo hi max rawid n
  range="$(backlog_id_range "$dir")" || exit 2
  read -r lo hi <<<"$range"
  max=$((lo-1))
  while IFS=$'\t' read -r rawid _; do
    [[ "$rawid" =~ ^BL-([0-9]{3,5})$ ]] || continue
    n="$((10#${BASH_REMATCH[1]}))"
    (( n > max && n <= hi )) && max=$n
  done < <(scan_backlog_raw_ids "$dir")
  # Claims count too, or the whole claim mechanism is decorative: an id taken by a
  # session still writing its entry is exactly the state this must not re-mint.
  while IFS= read -r rawid; do
    [[ "$rawid" =~ ^BL-([0-9]{3,5})$ ]] || continue
    n="$((10#${BASH_REMATCH[1]}))"
    (( n > max && n <= hi )) && max=$n
  done < <(scan_claimed_ids "$dir")
  (( max < hi )) || die "the backlog id range $lo-$hi is full (git config aidex.backlogIdRange)"
  printf 'BL-%03d' $((max+1))
}

# --- id claiming (BL-235) -----------------------------------------------------
#
# `next_backlog_id` is a read-max-then-add-one, and the scan is separated from the
# eventual file write by the whole body of the run. Two sessions in one `.context/`
# therefore both see max=N and both mint N+1 — a TOCTOU race wide enough that a
# human-paced session loses it routinely. `report_duplicate_ids` catches it only
# AFTER both files exist, which is what the user observes.
#
# The claim is an empty marker named for the id, taken with `set -o noclobber` —
# an atomic create. It has to be keyed on the ID and not on the entry filename:
# two sessions registering different titles produce different filenames, so a
# no-clobber on the entry would let both through with the same number.
#
# `_claims/` is invisible to everything that reads this tree: the markers carry no
# `.md` extension, and validate.py's backlog walker is `glob("*.md")` over the
# folder plus `_archive/` and `_deferred/`. Git never records the directory once
# it is empty again, so a marker showing up in `git status` means a leak, which is
# the right way for one to surface.
CLAIMS_SUBDIR="_claims"

# Where the ledger lives, for a given backlog dir (BL-239).
#
# The id sequence has to be global to the REPOSITORY, not to the checkout. When a project
# TRACKS `.context/` — 13 of 17 projects here do, measured 2026-08-25 — each linked
# worktree carries its own committed copy, `find_project_root` resolves to the WORKTREE,
# and two trees scan two different backlogs and legitimately mint the same N+1. The
# collision only surfaces when the branches merge. (With `.context/` gitignored the
# worktree has no copy at all and the resolver already hops to the main tree, which is
# why this was never visible in aidex itself.)
#
# So the LEDGER is anchored in the main working tree while the entry file stays where the
# session is: only the sequence is shared, and the item still belongs to its branch and
# merges normally. Resolved from $dir, never from the cwd — `--escalate-to` mints in
# ANOTHER repo, and asking git about the wrong tree would anchor that repo's ledger here.
backlog_claims_dir() {
  local dir="$1" common gitdir main
  if common="$(git -C "$dir" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" \
     && gitdir="$(git -C "$dir" rev-parse --absolute-git-dir 2>/dev/null)" \
     && [[ -n "$common" && "$common" != "$gitdir" ]] \
     && main="$(cd "$(dirname "$common")" 2>/dev/null && pwd -P)" \
     && [[ -n "$main" && -d "$main/.context" ]]; then
    printf '%s' "$main/.context/backlog/$CLAIMS_SUBDIR"
  else
    printf '%s' "$dir/$CLAIMS_SUBDIR"
  fi
}

# Emit every claimed id, one per line.
scan_claimed_ids() {
  local d f
  d="$(backlog_claims_dir "$1")"
  [[ -d "$d" ]] || return 0
  shopt -s nullglob
  for f in "$d"/BL-*; do
    [[ -f "$f" ]] && printf '%s\n' "${f##*/}"
  done
  shopt -u nullglob
}

# Atomically claim the next id. Sets CLAIMED_ID and CLAIMED_FILE.
# Retries because losing the race is the EXPECTED outcome for one of two sessions:
# the loser recomputes the max — which now includes the winner's claim — and takes
# the next number instead.
claim_backlog_id() {
  local dir="$1" claims id attempt=0
  claims="$(backlog_claims_dir "$dir")"
  while (( attempt < 100 )); do
    id="$(next_backlog_id "$dir")" || exit 2
    mkdir -p "$claims"
    # Self-ignoring: 13 of 17 projects TRACK `.context/`, and without this every
    # registration would add an empty marker to their diff. The ledger is machine-local
    # coordination state, not repo content. `scan_claimed_ids` globs `BL-*`, so this file
    # is invisible to it.
    [[ -f "$claims/.gitignore" ]] || printf '*\n' > "$claims/.gitignore"
    if ( set -o noclobber; : > "$claims/$id" ) 2>/dev/null; then
      CLAIMED_ID="$id"
      CLAIMED_FILE="$claims/$id"
      return 0
    fi
    attempt=$((attempt+1))
  done
  die "could not claim a backlog id after 100 attempts in $claims"
}

# Give a claimed id back. Called ONLY when no entry was written — a failed
# `--escalate-to` handshake, which would otherwise cost the other repo a number.
#
# A successful registration deliberately KEEPS its marker. The entry it wrote may live on
# a branch the main tree cannot read, so the ledger is the only shared record that the
# number is spent; releasing on success would hand the same id to a sibling worktree,
# which is the exact bug the ledger exists to close (BL-239).
release_backlog_claim() {
  [[ -n "${1:-}" ]] && rm -f "$1"
  return 0
}

# Serialise this script's read-modify-writes of one backlog: the escalated_to stamp
# (parallel --escalate-to runs against one --source-id lost links and truncated the
# source through a shared fixed temp path) and the index rebuild (a scan taken before
# a concurrent registration wrote over the index that already listed it). The lock file
# lives in the ledger directory: machine-local, self-ignoring, shared by every worktree
# of the repo. Prints its path; take it with lock_take (_lib.sh), never by its age.
backlog_lock_file() {
  local claims
  claims="$(backlog_claims_dir "$1")"
  mkdir -p "$claims" || return 2
  [[ -f "$claims/.gitignore" ]] || printf '*\n' > "$claims/.gitignore"
  printf '%s' "$claims/.flock"
}

# Emit every assigned id VERBATIM as "<raw-id><TAB><path>", one per line. Unlike
# scan_backlog_ids (which strips to the numeric part for max/next), this keeps the
# id exactly as written so the shape can be checked.
scan_backlog_raw_ids() {
  backlog_files "$1" | read_entry_ids_batch | awk -F'\t' '$2 != "" { print $2 "\t" $1 }'
}

# Report id integrity problems. Two failure modes, both from hand-authored entries
# (this script never produces either — next_backlog_id always mints BL-NNN above
# the highest it can see):
#   1. Duplicate id — two pairs sat undetected in one project for weeks (BL-186 and
#      BL-193, found 2026-07-22).
#   2. Nonconforming id — an id not matching ^BL-[0-9]{3,5}$ (a project's
#      hand-authored `BL-20260610` makes next_backlog_id mint `BL-20260611`,
#      inflating the sequence). The digit-strip in scan_backlog_ids hides this
#      from the duplicate check, so it needs its own raw-shape pass.
# Returns 1 when any problem exists, so --reindex can fail the run.
report_duplicate_ids() {
  local dir="$1" ids dup=0 n files rawid f
  ids="$(scan_backlog_ids "$dir")"
  while IFS= read -r n; do
    [[ -n "$n" ]] || continue
    files="$(printf '%s\n' "$ids" | awk -F'\t' -v i="$n" '$1==i { printf "%s ", $2 }')"
    warn "$(printf 'duplicate id BL-%03d → %s' "$n" "${files% }")"
    dup=1
  done < <(printf '%s\n' "$ids" | cut -f1 | sort -n | uniq -d)
  while IFS=$'\t' read -r rawid f; do
    [[ -n "$rawid" ]] || continue
    # Same 3-to-5 window as next_backlog_id. Kept in lockstep deliberately: with an
    # exactly-three-digit test here, the BL-1000 that next_backlog_id legitimately mints
    # past BL-999 would be minted correctly and then reported as nonconforming.
    if [[ ! "$rawid" =~ ^BL-[0-9]{3,5}$ ]]; then
      warn "$(printf 'nonconforming id %s → %s (expected BL-NNN)' "$rawid" "$f")"
      dup=1
    fi
  done < <(scan_backlog_raw_ids "$dir")
  return $dup
}

# --- cross-project routing helpers (BL-035 handshake) ---

# Find the active/deferred/archived entry carrying the given BL id; echo its path.
resolve_source_by_id() {
  local dir="$1" want="$2" f
  while IFS= read -r f; do
    if [[ "$(read_entry_id "$f")" == "$want" ]]; then printf '%s\n' "$f"; return 0; fi
  done < <(backlog_files "$dir")
  return 1
}

# Set an entry's escalated_to (and bump updated) in place, inserting the key when the
# entry does not carry it yet.
#
# The insert branch is the fix for a silent no-op: with only a rewrite branch, stamping a
# hand-authored item that never had an `escalated_to:` key wrote nothing at all while the
# caller still printed "Stamped source ... -> escalated_to: ...". The result was a one-way
# handshake — the counterpart pointed back, the source had no forward link. The sibling
# close-item.sh already used the insert-if-missing idiom. Found 2026-08-10 by review.
# escalated_to ACCUMULATES. It used to be rewritten, so ten --escalate-to runs against
# one --source-id left the source pointing only at the tenth: fanning BL-319 to the ten
# fleet repos silently lost nine forward links, and the ids had to be written into the
# body by hand (BL-360). It stays a comma-separated SCALAR, not a YAML list, because
# every reader of this field — read_field's awk here, validate.py's deliberately minimal
# front-matter parser — reads one line as one string; validate.py splits on the comma and
# judges each element.
stamp_escalated_to() {
  local f="$1" ref="$2" today tmp lock rc=0
  today="$(date +%Y-%m-%d)"
  # The read of the existing value (inside the awk below) and the rename at the end are one
  # critical section: a read outside the lock still loses a concurrent run's link.
  lock="$(backlog_lock_file "$BACKLOG_DIR")" && lock_take "$lock" 10 || die "could not stamp $f: the backlog is locked"
  # esc_line (_backlog-lib.sh) is close-item.sh's accumulation too. Its de-duplication never
  # fires here (every escalation mints a NEW counterpart id); its element trim is what keeps
  # a hand-edited `"a/BL-1"  ` from being read into the value (BL-926).
  # A private temp file beside the item (atomic rename) that takes its mode (cp -p).
  tmp="$(mktemp "$(dirname "$f")/.$(basename "$f").XXXXXX")" && cp -p "$f" "$tmp" && awk -v ref="$ref" -v today="$today" "$ESC_AWK"'
    BEGIN { d=0; seen=0 }
    /^---[[:space:]]*$/ {
      d++
      if (d==2 && !seen) print esc_line("", ref)
      print; next
    }
    d==1 && /^escalated_to:/ { print esc_line($0, ref); seen=1; next }
    d==1 && /^updated:/      { print "updated: " today; next }
    { print }
  ' "$f" > "$tmp" && [[ -s "$tmp" ]] && mv -f "$tmp" "$f" || rc=$?
  [[ $rc -eq 0 ]] || rm -f "${tmp:-}"
  lock_drop
  [[ $rc -eq 0 ]] || die "could not rewrite $f"
}

# The ONE entry template. Both writers render through this: they were hand-maintained
# copies that had already drifted in three flags, in empty-slug handling, and in the
# Acceptance comment. Found 2026-08-10 by review.
#
# The two differences between the call sites are real, so they are parameters, not
# branches: `context` is the unfilled template prompt on the normal path and a written
# note on the escalate path, and `notes` carries the audit provenance lines that only
# the normal path has.
#
# Args: out id title status origin origin_ref priority type estimate blocked_by
#       escalated_to context notes [surface verify acceptance]
#
# `surface` and `verify` are the 14th and 15th POSITIONAL arguments — the same hand-off
# that once dropped --estimate/--status/--blocked-by. Both call sites pass them, and
# tests/test-register-fields.sh reads them back off disk alongside estimate/blocked_by so
# the next positional slip is a red test, not a silent default.
emit_backlog_entry() {
  local out="$1" id="$2" title="$3" status="$4" origin="$5" origin_ref="$6" \
        priority="$7" type="$8" estimate="$9" blocked_by="${10}" escalated_to="${11}" \
        context="${12}" notes="${13}" surface="${14:-internal}" verify="${15:-}" \
        acceptance="${16:-}"
  local date_iso esc_title esc_blocked esc_verify body_title
  date_iso="$(date +%Y-%m-%d)"
  esc_title="$(yaml_escape "$title")"
  esc_blocked="$(yaml_escape "$blocked_by")"
  esc_verify="$(yaml_escape "$verify")"
  # origin, origin_ref and escalated_to are built from flags and basenames, so they are
  # input like title: a newline followed by --- would end the front-matter early.
  local esc_origin esc_origin_ref esc_escalated
  esc_origin="$(printf '%s' "$origin" | tr '\n\r' '  ')"
  esc_origin_ref="$(printf '%s' "${origin_ref:-}" | tr '\n\r' '  ')"
  esc_escalated="$(yaml_escape "$escalated_to")"
  # The H1 takes the flattened title, never the YAML-escaped one. Both copies used the
  # escaped form in both places, so `a "quoted" word` rendered as `a \"quoted\" word` in
  # the markdown body. Only newlines need flattening here; a quote is legal markdown.
  body_title="$(printf '%s' "$title" | tr '\n\r\t' '   ')"
  # The template's empty bullet is what define-check.py reads as "no criterion"; a
  # registrar who gives --acceptance replaces it with real bullets (BL-273).
  [[ -n "$acceptance" ]] || acceptance="- <!-- concrete, verifiable criterion -->"
  # Deliberately NO `mkdir -p "$(dirname "$out")"`: the backlog directory is the caller's
  # to create, and creating $out's parent here would silently accept a `--slug` containing
  # a slash, filing the item in a subdirectory where the index glob and the id scanner
  # cannot see it — so its id would later be re-minted. The failed write is the correct
  # outcome for that input.
  {
    cat <<EOF
---
title: "$esc_title"
id: $id
status: $status
created: $date_iso
updated: $date_iso
origin: $esc_origin
origin_ref: $esc_origin_ref
priority: $priority
type: $type
estimate: $estimate
surface: $surface
verify: "$esc_verify"
blocked_by: "$esc_blocked"
escalated_to: "$esc_escalated"
commits: ""
---

# $body_title

## Context

$context

## Acceptance

<!-- Optional at registration for a parked idea; required before open->doing. -->
Done means:

$acceptance

## Verification

<!-- One row per criterion; kind is test | e2e | smoke | owner. Minimum by surface:
     internal -> a test (type: bug -> the regression test first, plus the mutation); behaviour -> a test AND
     an e2e or seeded smoke; ui -> a browser smoke with a screenshot; ops -> one proven row
     (a smoke with the command output, a test, or an answered owner). In a sweep,
     close-item.sh --sweep refuses \`done\` while any non-owner row has an empty proof cell,
     and PARKS the item (awaiting: owner, never archived) while an owner row is unanswered.
     A cell that says no proof exists ("not run", "pending", "awaiting owner") counts as
     empty: for what the run cannot prove, write an owner row. -->
| kind | what | proof |
|---|---|---|

## Notes

EOF
    # `if`, never `[[ -n "$notes" ]] && printf`: as the last command of this group the
    # && form returns 1 on an empty value, the group inherits it, and the `|| die` below
    # then reports "could not write" on a file that was written correctly. That was a
    # live defect on the audit path — `--origin audit` with no `--audit-run` exited 2
    # having written the item, spending its id and returning no path.
    if [[ -n "$notes" ]]; then printf '%s\n' "$notes"; fi
  } > "$out" || die "could not write $out"
  # `set -e` does NOT abort on a redirect failure of a compound command, so this guard
  # is what stops a failed write from reporting success.
  [[ -s "$out" ]] || die "wrote nothing to $out"
}

# Write a compact backlog entry (used by --escalate-to for both the source stub
# and the cross-repo counterpart). Echoes the created path on stdout.
emit_backlog_stub() {
  local dir="$1" id="$2" title="$3" origin="$4" origin_ref="$5" priority="$6" type="$7" escalated_to="$8" note="$9"
  # Carried through rather than hardcoded: --estimate/--status/--blocked-by used to pass
  # their validation gates and then be silently overwritten here, so a declared-blocked
  # P0 item landed in the active queue as `open · M`. Found 2026-08-10 by review.
  local estimate="${10:-M}" status="${11:-open}" blocked_by="${12:-}"
  local surface="${13:-internal}" verify="${14:-}"
  local date_iso slug id_seg out
  date_iso="$(date +%Y-%m-%d)"
  slug="$(title_to_slug "$title")"; [[ -n "$slug" ]] || slug="item"
  id_seg="$(printf '%s' "$id" | tr 'A-Z' 'a-z')"
  mkdir -p "$dir" || die "could not create $dir"
  out="$dir/$date_iso-$id_seg-$slug.md"
  emit_backlog_entry "$out" "$id" "$title" "$status" "$origin" "${origin_ref:-}" \
    "$priority" "$type" "$estimate" "$blocked_by" "$escalated_to" "$note" "" "$surface" "$verify"
  printf '%s\n' "$out"
}

# Every registration ends with define-check.py's verdict for the new id (BL-273): an
# item registered with all its fields still read "underdefined: touches" at the NEXT
# kickoff because nothing said so at registration. Stderr only — stdout stays the path.
REG_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
print_define_verdict() {
  local id="$1" file="$2" json
  json="$(cd "$(dirname "$file")" && python3 "$REG_DIR/define-check.py" --json "$id" 2>/dev/null)" || true
  [[ -n "$json" ]] || return 0
  printf '%s' "$json" | python3 -c '
import importlib, json, sys
items = json.load(sys.stdin).get("items", [])
if not items:                      # a done/dropped registration is not checked
    sys.exit(0)
r, ident, path = items[0], sys.argv[1], sys.argv[2]
err = sys.stderr
# Tracked work is skipped by sweep-eligible.py before any definition check, so its
# missing list is noise: say what the sweep says, from the predicate the sweep itself uses.
sys.path.insert(0, sys.argv[3])
fm = importlib.import_module("define-check").parse(path)["fm"]
if importlib.import_module("sweep-eligible").tracked(fm):
    print(f"definition: {ident} is tracked externally — not sweep-eligible", file=err)
    sys.exit(0)
if r["defined"]:
    print(f"definition: {ident} is defined — sweep-eligible", file=err)
    sys.exit(0)
FM = ("type", "priority", "estimate", "surface", "verify", "touches")
fields = [m.split()[0] for m in r["missing"] if m.split()[0] in FM]
body = [m for m in r["missing"] if m.split()[0] not in FM]
print(f"definition: {ident} is UNDERDEFINED — missing: " + ", ".join(r["missing"]), file=err)
if fields:
    flags = []
    for f in fields:
        if f == "touches" and r.get("touches_candidates"):
            flags.append("--touches \"" + ", ".join(r["touches_candidates"][:6]) + "\"")
        else:
            flags.append(f"--{f} \"<{f}>\"")
    print(f"  define-item.sh {ident} " + " ".join(flags), file=err)
if body:
    print("  edit " + " and ".join("## " + b for b in body) + f" in {path}", file=err)
' "$id" "$file" "$REG_DIR" || true
}

# active_backlog_profile <ctx>: print the project's backlog profile when it is ACTIVE (it
# exists and tracker_paths or ticket_pattern is non-empty); rc 1 for none or an inert copy.
# A whitespace-only value is empty. Takes the .context/ dir, never $ROOT: an index
# regenerated through --escalate-to is another repo's.
active_backlog_profile() {
  local prof v
  prof="$(resolve_profile "$1" backlog)" || return 1
  v="$(profile_field "$prof" tracker_paths)$(profile_field "$prof" ticket_pattern)"
  [[ -n "${v//[[:space:]]/}" ]] || return 1
  printf '%s' "$prof"
}

# tracker_segment <touches> <tracker_paths>: print the first --touches token's first path
# segment that EQUALS a tracker_paths word (a segment, never a string prefix: `application/`
# is not `app`); rc 1 when none does. Tokens and words alike split on commas and
# whitespace, with leading `./` and trailing `/` stripped, so `./app/`, `app/` and a bare
# `app` all name `app`.
tracker_segment() {
  local tok seg w
  local -a toks=() words=()
  read -ra toks <<<"${1//,/ }"
  read -ra words <<<"${2//,/ }"
  for tok in ${toks[@]+"${toks[@]}"}; do
    while [[ "$tok" == ./* ]]; do tok="${tok#./}"; done
    while [[ "$tok" == */ ]]; do tok="${tok%/}"; done
    seg="${tok%%/*}"
    [[ -n "$seg" ]] || continue
    for w in ${words[@]+"${words[@]}"}; do
      while [[ "$w" == ./* ]]; do w="${w#./}"; done
      while [[ "$w" == */ ]]; do w="${w%/}"; done
      [[ "$seg" == "$w" ]] && { printf '%s' "$seg"; return 0; }
    done
  done
  return 1
}

# --- dispatcher: strip leading "backlog" if present ---
if [[ "${1:-}" == "backlog" ]]; then shift; fi

# --- parse args ---
ORIGIN=""
TITLE=""
FINDING=""
AUDIT_RUN=""
ISSUE=""
REQUEST=""
COMMUNICATION=""
PLAN=""
WORKLIST=""
PRIORITY=""
TYPE=""
BLOCKED_BY=""
ESTIMATE="M"
SURFACE="internal"
VERIFY=""
TOUCHES="" DEPENDS="" CONTEXT="" ACCEPTANCE=""
SET_TOUCHES=0 SET_DEPENDS=0
RAISE="" TICKET="" PARENT="" REVIEW="" SET_TICKET=0 SET_PARENT=0
STATUS="open"
SLUG_OVERRIDE=""
ESCALATE_TO=""
SOURCE_ID=""
LIST_ONLY=0
REINDEX_ONLY=0
CHECK_IDS_ONLY=0
NO_INDEX=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --origin)      ORIGIN="$2"; shift 2 ;;
    --title)       TITLE="$2"; shift 2 ;;
    --finding)     FINDING="$2"; shift 2 ;;
    --audit-run)   AUDIT_RUN="$2"; shift 2 ;;
    --issue)       ISSUE="$2"; shift 2 ;;
    --request)     REQUEST="$2"; shift 2 ;;
    --communication) COMMUNICATION="$2"; shift 2 ;;
    --plan)        PLAN="$2"; shift 2 ;;
    --worklist)    WORKLIST="$2"; shift 2 ;;
    --priority)    PRIORITY="$2"; shift 2 ;;
    --type)        TYPE="$2"; shift 2 ;;
    --blocked-by)  BLOCKED_BY="$2"; shift 2 ;;
    --estimate)    ESTIMATE="$2"; shift 2 ;;
    --surface)     SURFACE="$2"; shift 2 ;;
    --verify)      VERIFY="$2"; shift 2 ;;
    --touches)     TOUCHES="$2"; SET_TOUCHES=1; shift 2 ;;
    --depends)     DEPENDS="$2"; SET_DEPENDS=1; shift 2 ;;
    --raise)       RAISE="$2"; shift 2 ;;
    --ticket)      TICKET="$2"; SET_TICKET=1; shift 2 ;;
    --parent)      PARENT="$2"; SET_PARENT=1; shift 2 ;;
    --review)      REVIEW="$2"; shift 2 ;;
    --context)     CONTEXT="$2"; shift 2 ;;
    --acceptance)  ACCEPTANCE="${ACCEPTANCE:+$ACCEPTANCE
}- $2"; shift 2 ;;
    --status)      STATUS="$2"; shift 2 ;;
    --slug)        SLUG_OVERRIDE="$2"; shift 2 ;;
    --escalate-to) ESCALATE_TO="$2"; shift 2 ;;
    --source-id)   SOURCE_ID="$2"; shift 2 ;;
    --list)        LIST_ONLY=1; shift ;;
    --reindex)     REINDEX_ONLY=1; shift ;;
    --check-ids)   CHECK_IDS_ONLY=1; shift ;;
    --no-index)    NO_INDEX=1; shift ;;
    -h|--help)
      usage_from_header "$0" 3
      exit 0
      ;;
    *) die "unknown option: $1" ;;
  esac
done

ROOT="$(find_project_root)"
BACKLOG_DIR="$ROOT/.context/backlog"

# --- regen_index: rebuild 00-index.md from front-matter (canon §"00-index.md") ---
# The scan and the write are one critical section under the backlog lock. Without it
# a rebuild whose scan predates a concurrent registration wrote LAST and dropped that
# registration's row; a temp-and-rename alone would not help, the stale scan still wins.
regen_index() {
  local dir="$1" lock rc=0
  [[ -d "$dir" ]] || { warn "no backlog directory at $dir"; return 0; }
  lock="$(backlog_lock_file "$dir")" && lock_take "$lock" 10 || return 2
  write_index "$dir" || rc=$?
  lock_drop
  [[ $rc -eq 0 ]] || return $rc
  # 4 = the index is written but the id guard failed; 2 (lock) and write_index's rc mean it is not.
  report_duplicate_ids "$dir" || return 4
}

write_index() {
  local dir="$1"

  local index_file="$dir/00-index.md"
  local today; today="$(date +%Y-%m-%d)"

  # Rendered companions, scanned ONCE per regeneration (BL-234). Derived from $dir
  # rather than from $ROOT: --escalate-to regenerates the TARGET repo's index too,
  # and $ROOT is this repo's.
  local ctx_dir; ctx_dir="$(dirname "$dir")"
  local ANCHORS; ANCHORS="$(scan_artifact_anchors "$ctx_dir")"

  # Companion table, rendered ONCE (BL-686): "<anchor minus .md><TAB><rows>" per
  # backlog anchor, rows joined with \036 NOT a newline, and expanded only at print
  # time (emit_rows). The Closed and Deferred sections sort their rows through
  # `sort`, which is line-oriented: a row carrying a real newline is torn apart and
  # its companions surface as orphan bullets under an unrelated entry. Links are
  # relative to the index, which lives in the backlog dir.
  local COMP_TABLE; COMP_TABLE="$(mktemp "${TMPDIR:-/tmp}/aidex.XXXXXX")"
  local anc comp
  while IFS=$'\t' read -r anc comp; do
    [[ -n "$comp" && "${anc%.md}" == backlog/* ]] || continue
    printf '%s\t%s\n' "${anc%.md}" \
      $'\036'"  - companion: [$(basename "$comp")]($(relpath_from "$ctx_dir/$comp" "$index_file"))" >>"$COMP_TABLE"
  done <<<"$ANCHORS"

  # Print index rows, expanding the \036 companion separator back to newlines.
  emit_rows() { printf '%s\n' "$@" | tr '\036' '\n'; }

  # ONE awk process for a whole directory (BL-686). Reads file paths from stdin;
  # for each emits one line: path, then the requested front-matter values (in the
  # order of $1, a comma list), then the item's companion rows, all \037-separated.
  read_dir_fields() {
    awk -v keys="$1" -v comps="$COMP_TABLE" '
      BEGIN {
        nk = split(keys, klist, ",")
        for (i = 1; i <= nk; i++) want[klist[i]] = 1
        while ((getline line < comps) > 0) {
          t = index(line, "\t")
          k = substr(line, 1, t - 1)
          rows[k] = rows[k] substr(line, t + 1)
        }
        while ((getline f) > 0) {
          fm = 0
          delete vals
          while ((getline s < f) > 0) {
            if (s ~ /^---[[:space:]]*$/) { fm++; if (fm == 2) break; continue }
            if (fm != 1) continue
            split(s, a, ": ")
            key = a[1]
            if (!(key in want)) continue
            sub(/^[^:]*: */, "", s)
            gsub(/^"|"$/, "", s)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            vals[key] = s
          }
          close(f)
          out = f
          for (i = 1; i <= nk; i++) out = out "\037" vals[klist[i]]
          n = split(f, parts, "/")
          b = parts[n]; sub(/\.md$/, "", b)
          print out "\037" rows["backlog/" b]
        }
        exit
      }
    '
  }

  # Candidate files of one directory, in glob order, minus the index itself.
  list_items() {
    local g
    for g in "$1"/*.md; do
      [[ -f "$g" ]] || continue
      [[ "${g##*/}" == "00-index.md" ]] && continue
      printf '%s\n' "$g"
    done
  }

  # Tracker lanes. The profile is read from $ctx_dir, never $ROOT: --escalate-to regenerates
  # the TARGET repo's index with the target's links. Any resolved profile counts; its values
  # decide (an inert copy of the template has them all empty, so it changes nothing).
  local prof ticket_url="" pr_url="" live_views=""
  if prof="$(resolve_profile "$ctx_dir" backlog)"; then
    ticket_url="$(profile_field "$prof" ticket_url)"
    pr_url="$(profile_field "$prof" pr_url)"
    live_views="$(profile_field "$prof" live_views)"
  fi
  # key_ref <issue/KEY>: `[KEY](ticket_url)`, or the bare KEY with no ticket_url.
  key_ref() {
    local k="${1#issue/}"
    if [[ -n "$ticket_url" ]]; then printf '[%s](%s)' "$k" "${ticket_url//\{key\}/$k}"; else printf '%s' "$k"; fi
  }
  # pr_refs <comma list of pr/<repo>#<n>[@state]>: ` · [repo#n](pr_url) state` per entry.
  pr_refs() {
    local e r n st u
    local -a es=()
    IFS=',' read -ra es <<<"$1"
    for e in ${es[@]+"${es[@]}"}; do
      e="${e#"${e%%[![:space:]]*}"}"; e="${e%"${e##*[![:space:]]}"}"; e="${e#pr/}"
      [[ -n "$e" ]] || continue
      st=""; [[ "$e" == *@* ]] && { st=" ${e##*@}"; e="${e%@*}"; }
      r="${e%%#*}"; n="${e#*#}"
      if [[ -n "$pr_url" ]]; then
        u="${pr_url//\{repo\}/$r}"; printf ' · [%s#%s](%s)%s' "$r" "$n" "${u//\{n\}/$n}" "$st"
      else printf ' · %s#%s%s' "$r" "$n" "$st"; fi
    done
  }

  local -a SEC_P0=() SEC_P1=() SEC_P2=() SEC_P3=() SEC_BLOCKED=() SEC_AWAITING=()
  # Lane rows are "<group key><TAB><row>"; the group key is the parent's, else the ticket's.
  local -a SEC_REVIEWS=() SEC_TICKETS=() SEC_FINDINGS=()
  local active_count=0 doing_count=0 blocked_lane_count=0 lane_blocked=0
  active_backlog_profile "$ctx_dir" >/dev/null && lane_blocked=1

  local f base title status priority estimate blocked_by id awaiting idp line special comps bsuf
  local raise ticket parent pr review checked grp
  while IFS=$'\037' read -r f status title priority estimate blocked_by id awaiting \
      raise ticket parent pr review checked comps; do
    base="${f##*/}"
    [[ -z "$title" ]] && title="(untitled)"
    # The ID is the key every conversation uses; surface it, but degrade to the plain
    # title line when it is missing or malformed (BL-127).
    idp=""
    [[ -n "$id" ]] && idp="**${id}** · "

    case "$status" in
      open|doing) ;;
      *) continue ;;
    esac

    # Blocked and awaiting are INDEPENDENT states, so an item in both is emitted in
    # both — no `continue` between them. A third party blocks the work; the owner
    # still owes a judgement, and "## Awaiting owner" is the one list a sweep
    # close-out reads. Blocked-first-then-continue made the awaiting branch below
    # unreachable for such an item: setting blocked_by silently evicted it from the
    # parked list and decremented the tally with it (BL-340 hit this and was worked
    # around by writing "ALSO awaiting owner" into the blocked_by prose, 2026-09-08).
    # With an active profile, a blocked item that has a lane field (the same test as the lane
    # code below) stays in its lane with a blocked_by suffix: blocked is a state of the work,
    # not a lane. An item also awaiting the owner keeps the two lists below.
    special=0 bsuf=""
    if [[ -n "$blocked_by" ]]; then
      if [[ $lane_blocked -eq 1 && -z "$awaiting" ]] \
          && [[ -n "$review$ticket$pr" || ( -n "$raise" && "$raise" != none ) ]]; then
        bsuf=" · blocked_by: \"${blocked_by}\""
        blocked_lane_count=$((blocked_lane_count+1))
      else
        line="- ${idp}**[${title}](${base})** — ${status} · ${priority:-P?} · blocked_by: \"${blocked_by}\"${comps}"
        SEC_BLOCKED+=("$line")
        special=1
      fi
    fi

    # Parked by close-item.sh --sweep: mechanically proven, a judgement still owed.
    # Its own section so it never reads as active work, and never as closed (2026-08-27).
    if [[ -n "$awaiting" ]]; then
      line="- ${idp}**[${title}](${base})** — awaiting ${awaiting} · ${priority:-P?}${comps}"
      SEC_AWAITING+=("$line")
      special=1
    fi

    if [[ $special -eq 1 ]]; then continue; fi

    # A lane-kept blocked item is still blocked: out of Active and Doing, as before.
    if [[ -z "$bsuf" ]]; then
      [[ "$status" == "doing" ]] && doing_count=$((doing_count+1))
      [[ "$status" == "open" ]]  && active_count=$((active_count+1))
    fi

    # Lanes: the first field present decides, in the order review, ticket or pr, raise; an
    # item with none lists in the P lists as before (the Workspace lane).
    grp="${parent:-$ticket}"; grp="${grp#issue/}"
    line="- ${idp}**[${title}](${base})** — ${status}"
    if [[ -n "$review" ]]; then
      SEC_REVIEWS+=("${grp}"$'\t'"${line}$(pr_refs "$review")${ticket:+ · $(key_ref "$ticket")}${bsuf}${comps}")
      continue
    elif [[ -n "$ticket" || -n "$pr" ]]; then
      SEC_TICKETS+=("${grp}"$'\t'"${line}${ticket:+ · $(key_ref "$ticket")}$(pr_refs "$pr")${checked:+ · checked $checked}${bsuf}${comps}")
      continue
    elif [[ -n "$raise" && "$raise" != none ]]; then
      SEC_FINDINGS+=("${line} · ${raise} · ${priority:-P?}${bsuf}${comps}")
      continue
    fi

    line="- ${idp}**[${title}](${base})** — ${status} · ${estimate:-?}${comps}"
    case "$priority" in
      P0) SEC_P0+=("$line") ;;
      P1) SEC_P1+=("$line") ;;
      P2) SEC_P2+=("$line") ;;
      P3) SEC_P3+=("$line") ;;
      *)  SEC_P2+=("$line") ;;
    esac
  done < <(list_items "$dir" | read_dir_fields "status,title,priority,estimate,blocked_by,id,awaiting,raise,ticket,parent,pr,review,checked")

  # Closed section: one-liner per archived item, newest-closed first (D-10). Only the
  # CLOSED_WINDOW newest rows are printed (P6). awk renders every row as the full line
  # with the old sort key in front (`updated TAB line`), one `sort -r` orders them OUTSIDE
  # bash, and bash only strips the key off the window: bash `read` on a pipe is a syscall
  # per byte, and looping 800 archived rows through it was most of a reindex's CPU.
  local -a CLOSED_SORTED=()
  local CLOSED_TOTAL=0 CLOSED_WINDOW=20 closed_raw="" crow
  if [[ -d "$dir/_archive" ]]; then
    closed_raw="$(list_items "$dir/_archive" | read_dir_fields "status,title,id,updated,superseded_by,escalated_to" \
      | awk -F'\037' '{
          n = split($1, p, "/")
          if ($6 != "") lab = "superseded → " $6
          else if ($7 != "") lab = (($2 == "") ? "done" : $2) " → " $7
          else lab = ($2 == "") ? "done" : $2
          printf "%s\t- %s[%s](_archive/%s) — %s%s%s\n", ($5 == "") ? "0000-00-00" : $5, \
            ($4 == "") ? "" : "**" $4 "** · ", ($3 == "") ? "(untitled)" : $3, p[n], lab, ($5 == "") ? "" : " · " $5, $8
        }' | sort -r || true)"
    if [[ -n "$closed_raw" ]]; then
      CLOSED_TOTAL="$(printf '%s\n' "$closed_raw" | wc -l | tr -d ' ')"
      while IFS= read -r crow; do CLOSED_SORTED+=("${crow#*$'\t'}"); done \
        < <(printf '%s\n' "$closed_raw" | sed -n "1,${CLOSED_WINDOW}p")
    fi
  fi

  # Deferred section: open-but-blocked items parked in _deferred/, newest first. Same shape
  # as the closed section: awk renders each row as `updated TAB line` (0000-00-00 when there
  # is no date), one `sort -r` orders them, bash only strips the key (BL-828).
  local -a DEFERRED_SORTED=()
  local drow
  if [[ -d "$dir/_deferred" ]]; then
    while IFS= read -r drow; do DEFERRED_SORTED+=("${drow#*$'\t'}"); done < <(
      list_items "$dir/_deferred" | read_dir_fields "title,id,priority,updated,blocked_by,ready_when,raise" \
        | awk -F'\037' '{
            n = split($1, p, "/")
            printf "%s\t- %s[%s](_deferred/%s) — %s · blocked_by: \"%s\"%s%s%s\n", ($5 == "") ? "0000-00-00" : $5, \
              ($3 == "") ? "" : "**" $3 "** · ", ($2 == "") ? "(untitled)" : $2, p[n], \
              ($4 == "") ? "P?" : $4, $6, ($7 == "") ? "" : " · ready_when: \"" $7 "\"", \
              ($5 == "") ? "" : " · " $5, (($8 == "" || $8 == "none") ? "" : " · " $8) $9
          }' | sort -r || true)
  fi
  rm -f "$COMP_TABLE"

  {
    printf '# Backlog\n\n'
    # live_views: entries joined by " | ", each "label url" with the url as its last word.
    if [[ -n "$live_views" ]]; then
      local lv lvu
      local -a lvs=()
      IFS=$'\037' read -ra lvs <<<"${live_views// | /$'\037'}"
      for lv in ${lvs[@]+"${lvs[@]}"}; do
        lv="${lv#"${lv%%[![:space:]]*}"}"; lv="${lv%"${lv##*[![:space:]]}"}"
        [[ -n "$lv" ]] || continue
        lvu="${lv##* }"; lv="${lv% *}"
        printf -- '- [%s](%s)\n' "$lv" "$lvu"
      done
      printf '\n'
    fi
    printf '_Auto-generated by `backlog` from front-matter. Do not edit by hand._\n\n'
    printf '**Updated:** %s\n' "$today"
    printf '**Active:** %d · **Blocked:** %d · **Doing:** %d · **Awaiting owner:** %d\n' "$active_count" "$(( ${#SEC_BLOCKED[@]} + blocked_lane_count ))" "$doing_count" "${#SEC_AWAITING[@]}"
    if [[ $(( ${#SEC_REVIEWS[@]} + ${#SEC_TICKETS[@]} + ${#SEC_FINDINGS[@]} )) -gt 0 ]]; then
      printf '**Reviews:** %d · **Tickets:** %d · **Findings:** %d · **Workspace:** %d\n' "${#SEC_REVIEWS[@]}" \
        "${#SEC_TICKETS[@]}" "${#SEC_FINDINGS[@]}" "$(( ${#SEC_P0[@]} + ${#SEC_P1[@]} + ${#SEC_P2[@]} + ${#SEC_P3[@]} ))"
    fi
    printf '\n'

    emit_section() {
      local heading="$1"; shift
      printf '## %s\n\n' "$heading"
      emit_rows "$@"
      printf '\n'
    }

    # A lane of "<group key><TAB><row>" rows: one `- <KEY>` header per group in order of first
    # appearance, its rows nested under it (companions one level deeper), then the rows with
    # no key, unnested.
    emit_lane() {
      local heading="$1" r k g seen
      shift
      local -a keys=() out=()
      for r in "$@"; do
        k="${r%%$'\t'*}"
        [[ -n "$k" ]] || continue
        seen=0
        for g in ${keys[@]+"${keys[@]}"}; do [[ "$g" == "$k" ]] && { seen=1; break; }; done
        [[ $seen -eq 1 ]] || keys+=("$k")
      done
      for k in ${keys[@]+"${keys[@]}"}; do
        out+=("- $k")
        for r in "$@"; do
          [[ "${r%%$'\t'*}" == "$k" ]] || continue
          r="${r#*$'\t'}"; out+=("  ${r//$'\036'/$'\036'  }")
        done
      done
      for r in "$@"; do [[ -z "${r%%$'\t'*}" ]] && out+=("${r#*$'\t'}"); done
      emit_section "$heading" "${out[@]}"
    }

    [[ ${#SEC_REVIEWS[@]}  -gt 0 ]] && emit_lane "Reviews" "${SEC_REVIEWS[@]}"
    [[ ${#SEC_TICKETS[@]}  -gt 0 ]] && emit_lane "Tickets" "${SEC_TICKETS[@]}"
    [[ ${#SEC_FINDINGS[@]} -gt 0 ]] && emit_section "Findings" "${SEC_FINDINGS[@]}"
    [[ ${#SEC_P0[@]}      -gt 0 ]] && emit_section "P0 — Critical" "${SEC_P0[@]}"
    [[ ${#SEC_P1[@]}      -gt 0 ]] && emit_section "P1 — High"     "${SEC_P1[@]}"
    [[ ${#SEC_P2[@]}      -gt 0 ]] && emit_section "P2 — Medium"   "${SEC_P2[@]}"
    [[ ${#SEC_P3[@]}      -gt 0 ]] && emit_section "P3 — Low"      "${SEC_P3[@]}"
    [[ ${#SEC_BLOCKED[@]} -gt 0 ]] && emit_section "Blocked"       "${SEC_BLOCKED[@]}"
    [[ ${#SEC_AWAITING[@]} -gt 0 ]] && emit_section "Awaiting owner" "${SEC_AWAITING[@]}"

    if [[ ${#DEFERRED_SORTED[@]} -gt 0 ]]; then
      printf '## Deferred\n\n'
      printf '_Open but blocked — parked in [`_deferred/`](_deferred/), not in the active queue. Reactivate with `defer-item.sh reactivate`:_\n\n'
      emit_rows "${DEFERRED_SORTED[@]}"
      printf '\n'
    fi

    printf -- '---\n\n'
    if [[ $CLOSED_TOTAL -gt 0 ]]; then
      printf '## Closed\n\n'
      printf '_Closed items (full bodies in [`_archive/`](_archive/)):_\n\n'
      # Window to the most recent 20 closures; older ones live in _archive/, so the
      # index tracks the active queue instead of lifetime throughput (BL-058).
      emit_rows "${CLOSED_SORTED[@]}"
      if [[ $CLOSED_TOTAL -gt $CLOSED_WINDOW ]]; then
        printf '…and %d older closed items — see [`_archive/`](_archive/)\n' "$((CLOSED_TOTAL - CLOSED_WINDOW))"
      fi
      printf '\n'
    else
      printf '_Archived items: see [`_archive/`](_archive/)._\n'
    fi
  } > "$index_file" || { warn "could not write $index_file"; return 1; }

  ok "Regenerated $index_file"
}

# --- handle --check-ids (the reindex id guard, without writing the index) ---
# `triage` needs the duplicate/nonconforming verdict while staying read-only, and
# --reindex cannot give it that: it regenerates 00-index.md as a side effect.
if [[ $CHECK_IDS_ONLY -eq 1 ]]; then
  report_duplicate_ids "$BACKLOG_DIR" || exit 1
  exit 0
fi

# --- handle --reindex ---
if [[ $REINDEX_ONLY -eq 1 ]]; then
  rc=0; regen_index "$BACKLOG_DIR" || rc=$?
  [[ $rc -eq 0 || $rc -eq 4 ]] || rc=1
  exit "$rc"
fi

# --- handle --list (grouped by priority, with Blocked section) ---
if [[ $LIST_ONLY -eq 1 ]]; then
  if [[ ! -d "$BACKLOG_DIR" ]]; then
    warn "no backlog directory at $BACKLOG_DIR"
    exit 0
  fi

  read_field() {
    # trim inside awk — piping through xargs broke on unbalanced quotes (apostrophes)
    #
    # The front-matter boundary is load-bearing, and this was the one reader missing it
    # — read_dir_fields tracks it. Without
    # it `$1 == key` matches body prose too. A generated item is immune (it always carries
    # every key, and the first match wins), so only a hand-authored item with the key
    # absent from its header reaches the defect: a line in the body starting `blocked_by:`
    # then moved the item out of the active queue into Blocked, from prose alone.
    # Found 2026-08-10 by review.
    awk -F': ' -v key="$1" '
      /^---[[:space:]]*$/ { fm++; if (fm==2) exit; next }
      fm==1 && $1 == key {
        sub(/^[^:]*: */, ""); gsub(/^"|"$/, "")
        gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print; exit
      }
    ' "$2"
  }

  declare -a P0=() P1=() P2=() P3=() PUNK=() BLOCKED=() AWAITING=()
  for f in "$BACKLOG_DIR"/*.md; do
    [[ -f "$f" ]] || continue
    status="$(read_field status "$f")"
    # `doing` is read too, but ONLY to reach the Blocked / Awaiting owner sections
    # below. close-item.sh --sweep parks an item by writing `awaiting:` and leaving the
    # status alone (close-item.sh:153), which inside a sweep is `doing` — so filtering
    # to `open` made "Awaiting owner" unreachable for exactly the items it was built
    # for (BL-356). A plain `doing` item is still not queue work and is dropped after
    # the two special branches, so this widening does not change what --list means.
    [[ "$status" == "open" || "$status" == "doing" ]] || continue
    title="$(read_field title "$f")"
    priority="$(read_field priority "$f")"
    origin="$(read_field origin "$f")"
    blocked="$(read_field blocked_by "$f")"
    awaiting="$(read_field awaiting "$f")"
    line="$(printf '  - %s %s(%s)%s\n      %s%s%s' \
      "${title:-(untitled)}" "$C_DIM" "${origin:-?}" "$C_RESET" \
      "$C_DIM" "$f" "$C_RESET")"
    # Same independence as the index emitter above: an item both blocked and parked
    # is printed under both headings, never evicted from Awaiting owner by its blocker.
    special=0
    if [[ -n "$blocked" ]]; then
      BLOCKED+=("$(printf '  - [%s] %s — blocked by: %s\n      %s%s%s' \
        "${priority:-??}" "${title:-(untitled)}" "$blocked" "$C_DIM" "$f" "$C_RESET")")
      special=1
    fi
    if [[ -n "$awaiting" ]]; then
      AWAITING+=("$(printf '  - [%s] %s — awaiting %s\n      %s%s%s' \
        "${priority:-??}" "${title:-(untitled)}" "$awaiting" "$C_DIM" "$f" "$C_RESET")")
      special=1
    fi
    if [[ $special -eq 1 ]]; then continue; fi
    [[ "$status" == "open" ]] || continue
    case "$priority" in
      P0) P0+=("$line") ;;
      P1) P1+=("$line") ;;
      P2) P2+=("$line") ;;
      P3) P3+=("$line") ;;
      *)  PUNK+=("$(printf '  - [%s] %s\n      %s%s%s' \
            "${priority:-??}" "${title:-(untitled)}" "$C_DIM" "$f" "$C_RESET")") ;;
    esac
  done

  print_section() {
    local title="$1" color="$2"; shift 2
    local items=("$@")
    [[ ${#items[@]} -eq 0 ]] && return
    printf '\n%s%s%s\n' "$color$C_BOLD" "$title" "$C_RESET"
    printf '%s\n' "${items[@]}"
  }

  # `${arr[@]+"${arr[@]}"}` and NOT `"${arr[@]:-}"`: the latter expands an empty array
  # to one empty-string argument, so print_section saw ${#items[@]} == 1, its own
  # empty guard never fired, and a list with a single P2 item printed six headings —
  # five of them over nothing. This form expands to zero arguments while still being
  # safe under `set -u` on bash 3.2. Found 2026-08-10 by review.
  printf '%sOpen backlog entries (grouped by priority):%s\n' "$C_BOLD" "$C_RESET"
  print_section "P0 — Critical"   "$C_RED"    ${P0[@]+"${P0[@]}"}
  print_section "P1 — High"       "$C_YELLOW" ${P1[@]+"${P1[@]}"}
  print_section "P2 — Medium"     "$C_BLUE"   ${P2[@]+"${P2[@]}"}
  print_section "P3 — Low"        "$C_DIM"    ${P3[@]+"${P3[@]}"}
  print_section "Blocked (third-party)" "$C_DIM" ${BLOCKED[@]+"${BLOCKED[@]}"}
  print_section "Awaiting owner (parked by close-item --sweep)" "$C_DIM" ${AWAITING[@]+"${AWAITING[@]}"}
  print_section "Unclassified (legacy — preview: migrate-priorities.sh, write: --apply)" "$C_RED" ${PUNK[@]+"${PUNK[@]}"}

  total=$((${#P0[@]} + ${#P1[@]} + ${#P2[@]} + ${#P3[@]} + ${#PUNK[@]} + ${#BLOCKED[@]} + ${#AWAITING[@]}))
  [[ $total -eq 0 ]] && printf '\n  (no open entries)\n'
  exit 0
fi

# --- interactive prompts if missing required fields ---
if [[ -z "$ORIGIN" && -t 0 ]]; then
  printf 'Origin [manual/audit/issue/request/communication/plan/sweep] (default: manual): ' >&2
  read -r ORIGIN
  ORIGIN="${ORIGIN:-manual}"
fi
ORIGIN="${ORIGIN:-manual}"

case "$ORIGIN" in
  manual|audit|issue|request|communication|plan|sweep) ;;
  *) die "invalid --origin: $ORIGIN (must be manual, audit, issue, request, communication, plan, or sweep)" ;;
esac

# --- tracker flags (backlog profile) ---
# Shapes are checked before an id is claimed; the values are written by define-item.sh after
# the entry exists (the one writer and validator of those fields), so a key outside
# ticket_pattern rolls the entry back like a malformed --depends. The profile is the target
# backlog's project's (dirname of the backlog dir), which for this path is $ROOT's.
BACKLOG_PROFILE="$(active_backlog_profile "$(dirname "$BACKLOG_DIR")")" || BACKLOG_PROFILE=""
case "$RAISE" in ""|to-raise|raised) ;; *) die "invalid --raise: $RAISE (to-raise|raised at registration; \`--raise none\` is define-item.sh's)" ;; esac
[[ -z "$REVIEW" || "$REVIEW" =~ ^[A-Za-z0-9._-]+#[0-9]+$ ]] || die "invalid --review '$REVIEW' (<repo>#<n>; the state starts at requested)"
# R1: with an active profile, --origin issue records its key as the item's ticket. Without
# one nothing is forwarded, so the output stays byte-identical. An explicit --ticket wins.
ISSUE_TICKET=0
if [[ "$ORIGIN" == "issue" && -n "$ISSUE" && $SET_TICKET -eq 0 && -n "$BACKLOG_PROFILE" ]]; then
  TICKET="$ISSUE" SET_TICKET=1 ISSUE_TICKET=1
fi
# The key as define-item.sh stores it (an issue/ prefix dropped, upper-cased), for the title.
TICKET_KEY=""
[[ $SET_TICKET -eq 0 ]] || TICKET_KEY="$(printf '%s' "${TICKET#[Ii][Ss][Ss][Uu][Ee]/}" | tr '[:lower:]' '[:upper:]')"
if [[ -n "$REVIEW" && -z "$TITLE" ]]; then
  TITLE="Review $REVIEW${TICKET_KEY:+ ($TICKET_KEY)}"
fi

if [[ -z "$TITLE" && -t 0 ]]; then
  printf 'Title: ' >&2
  read -r TITLE
fi
[[ -z "$TITLE" ]] && die "--title is required (or run interactively)"

if [[ -z "$PRIORITY" && -t 0 ]]; then
  printf '\n%sPriority taxonomy:%s\n' "$C_BOLD" "$C_RESET" >&2
  printf '  %sP0%s — Critical   Production bug · security breach · CI blocked · data loss        (this week)\n' "$C_RED" "$C_RESET" >&2
  printf '  %sP1%s — High       Blocking flow · data quality · severe regression · external SLA  (2 weeks)\n' "$C_YELLOW" "$C_RESET" >&2
  printf '  %sP2%s — Medium     Important non-blocking · scoped tech debt · significant UX       (next release)\n' "$C_BLUE" "$C_RESET" >&2
  printf '  %sP3%s — Low        Nice-to-have · cosmetic refactor · pull-driven                   (no date)\n' "$C_DIM" "$C_RESET" >&2
  printf '\nPriority [P0/P1/P2/P3] (default: P2): ' >&2
  read -r PRIORITY
  PRIORITY="${PRIORITY:-P2}"
fi
PRIORITY="${PRIORITY:-P2}"

case "$PRIORITY" in
  P0|P1|P2|P3) ;;
  p0|p1|p2|p3) PRIORITY="$(echo "$PRIORITY" | tr '[:lower:]' '[:upper:]')" ;;
  *) die "invalid priority: '$PRIORITY' (must be P0, P1, P2, or P3 — see references/01-backlog-conventions.md)" ;;
esac

# --- type facet (one queue, a work-kind facet — ADR 2026-07-23) ---
if [[ -z "$TYPE" && -t 0 ]]; then
  printf '\n%sType facet%s (bug fix · improvement · task · idea):\n' "$C_BOLD" "$C_RESET" >&2
  printf 'Type [bug/improvement/task/idea] (default: task): ' >&2
  read -r TYPE
  TYPE="${TYPE:-task}"
fi
TYPE="${TYPE:-task}"
TYPE="$(echo "$TYPE" | tr '[:upper:]' '[:lower:]')"
case "$TYPE" in
  bug|improvement|task|idea) ;;
  *) die "invalid type: '$TYPE' (must be bug, improvement, task, or idea — see references/01-backlog-conventions.md)" ;;
esac

case "$ESTIMATE" in XS|S|M|L|XL) ;; *) die "invalid estimate: $ESTIMATE" ;; esac
# `behavior` is accepted and normalised: the enum is spelled one way on disk so the
# close-time minimum can switch on it.
[[ "$SURFACE" == "behavior" ]] && SURFACE="behaviour"
case "$SURFACE" in internal|behaviour|ui|ops) ;; *) die "invalid surface: $SURFACE (internal|behaviour|ui|ops)" ;; esac
case "$STATUS"   in open|doing|done|dropped) ;; *) die "invalid status: $STATUS" ;; esac

# --- derive origin_ref ---
# Skipped on the --source-id branch, which stamps an item that already exists and takes
# the counterpart's origin from the source id — ORIGIN_REF is never read there. Running
# the gates anyway meant escalating an audit-born item died on "--finding is required"
# for a value nothing would have used. The --origin enum check above still runs on every
# path; only the ref derivation is branch-specific. Found 2026-08-10 by review.
ORIGIN_REF=""
if [[ -n "$ESCALATE_TO" && -n "$SOURCE_ID" ]]; then
  ORIGIN_REF=""
else
case "$ORIGIN" in
  audit)
    [[ -n "$FINDING" ]] || die "--finding <id> is required when --origin audit"
    if [[ -n "$AUDIT_RUN" ]]; then
      # D-02 groups runs by methodology: audits/<methodology>/<run>/. Emitting
      # audit/<run>/<finding> produces a ref that can never resolve — validate.py
      # strips the finding id and looks for audits/<run>/, which does not exist
      # under the grouped layout. Resolve the methodology off disk; fall back to
      # the flat form only for genuinely ungrouped (pre-D-02) runs.
      AUDIT_REL="$AUDIT_RUN"
      if [[ -d "$ROOT/.context/audits" ]]; then
        for _m in "$ROOT"/.context/audits/*/"$AUDIT_RUN"; do
          [[ -d "$_m" ]] || continue
          AUDIT_REL="$(basename "$(dirname "$_m")")/$AUDIT_RUN"
          break
        done
      fi
      ORIGIN_REF="audit/$AUDIT_REL/$FINDING"
    else
      ORIGIN_REF="audit/$FINDING"
    fi
    ;;
  issue)
    [[ -n "$ISSUE" ]] || die "--issue <id> is required when --origin issue"
    ORIGIN_REF="issue/$ISSUE"
    ;;
  request)
    [[ -n "$REQUEST" ]] || die "--request <file> is required when --origin request"
    # --request takes a path for convenience, but a cross-ref is a `<type>/<filename>`
    # marker, never a filesystem path (D-03, BL-055): a stored path breaks the moment
    # the item is read from anywhere but the directory it was registered from.
    REQUEST_FILE="$(basename "$REQUEST")"
    ORIGIN_REF="request/$REQUEST_FILE"
    if [[ ! -e "$ROOT/.context/requests/$REQUEST_FILE" \
       && ! -e "$ROOT/.context/requests/_archive/$REQUEST_FILE" ]]; then
      warn "warning: origin_ref $ORIGIN_REF resolves to no file under .context/requests/"
    fi
    ;;
  communication)
    # A meeting produces action items; this is the hop that turns one into tracked work
    # without losing where it came from. Same marker discipline as request: the ref is
    # `communication/<YYYY-MM-DD>-<slug>`, the folder name, never a path (D-03).
    [[ -n "$COMMUNICATION" ]] || die "--communication <folder> is required when --origin communication"
    COMM_DIR="$(basename "${COMMUNICATION%/}")"
    [[ "$COMM_DIR" == "body.md" ]] && COMM_DIR="$(basename "$(dirname "${COMMUNICATION%/}")")"
    ORIGIN_REF="communication/$COMM_DIR"
    comm_found=0
    for _kind in received sent meetings; do
      [[ -e "$ROOT/.context/communications/$_kind/$COMM_DIR" ]] && comm_found=1
    done
    [[ $comm_found -eq 1 ]] \
      || warn "warning: origin_ref $ORIGIN_REF resolves to no folder under .context/communications/{received,sent,meetings}/"
    ;;
  plan)
    # plan-exec defers emergent work mid-run (BL-220): the run keeps going and the
    # finding is registered here instead of being discussed or lost. Same marker
    # discipline as request and communication — `plan/<filename-or-folder>`, never a
    # path (D-03). A plan is single-file (`<slug>.md`) or modular (`<slug>/`); the
    # basename covers both, and validate.py resolves either shape.
    [[ -n "$PLAN" ]] || die "--plan <slug|path> is required when --origin plan"
    PLAN_REF="$(basename "${PLAN%/}")"
    ORIGIN_REF="plan/$PLAN_REF"
    plan_found=0
    for _cand in "$PLAN_REF" "$PLAN_REF.md"; do
      [[ -e "$ROOT/.context/plans/$_cand" || -e "$ROOT/.context/plans/_archive/$_cand" ]] && plan_found=1
    done
    [[ $plan_found -eq 1 ]] \
      || warn "warning: origin_ref $ORIGIN_REF resolves to no plan under .context/plans/"
    ;;
  sweep)
    # Work discovered mid-sweep (Q11). The ref is the run's work-list — `worklist/<file>`,
    # the cross-ref type the 2026-08-27 ADR added so a run-queue is referenceable — and it
    # is optional: a sweep that has not created its list yet (or an absorb-at-kickoff
    # registration) still records the origin.
    if [[ -n "$WORKLIST" ]]; then
      WL_FILE="$(basename "${WORKLIST%/}")"; [[ "$WL_FILE" == *.md ]] || WL_FILE="$WL_FILE.md"
      ORIGIN_REF="worklist/$WL_FILE"
      [[ -e "$ROOT/.context/worklists/$WL_FILE" || -e "$ROOT/.context/worklists/_archive/$WL_FILE" ]] \
        || warn "warning: origin_ref $ORIGIN_REF resolves to no work-list under .context/worklists/"
    fi
    ;;
esac
fi

# --- handle --escalate-to (BL-035 cross-project routing handshake) ---
# Register a linked pair: the discovering repo carries escalated_to: <target>/BL-NNN,
# the target repo carries origin: <source>/BL-MMM. Both indexes are regenerated.
# A cross-repo escalated_to (target prefix is a repo, not an artifact type) is an
# EXTERNAL ref: validate.py accepts <repo>/BL-NNN on format and skips the existence
# check, since the target is not on this filesystem tree (BL-070, 00-global §3.1).
if [[ -n "$ESCALATE_TO" ]]; then
  # The tracker flags too: this path writes stubs and never calls define-item.sh, so they
  # would be dropped. A ticket derived from --origin issue is not a flag and is not refused.
  [[ $SET_TOUCHES -eq 0 && $SET_DEPENDS -eq 0 && -z "$CONTEXT$ACCEPTANCE$RAISE$REVIEW" && $SET_PARENT -eq 0 \
     && ( $SET_TICKET -eq 0 || $ISSUE_TICKET -eq 1 ) ]] \
    || die "--touches/--depends/--context/--acceptance/--raise/--ticket/--parent/--review apply to a plain registration, not --escalate-to"
  TARGET_ROOT="$ESCALATE_TO"
  [[ -d "$TARGET_ROOT" ]]           || die "--escalate-to: target repo not found: $TARGET_ROOT"
  [[ -d "$TARGET_ROOT/.context" ]]  || die "--escalate-to: target has no .context/: $TARGET_ROOT"
  # The SOURCE backlog is the caller's too (BL-342). BL-336 closed this on the plain
  # path and left the escalate branch carrying the same defect one branch over: nothing
  # below asks whether the source HAS a backlog/, so `claim_backlog_id "$BACKLOG_DIR"`
  # mkdir'd `_claims/` and `emit_backlog_stub` mkdir'd the rest. Escalating from the
  # wrong cwd built .context/backlog/, _claims/ and 00-index.md in the source, minted
  # BL-001 there and exited 0.
  #
  # It has to run BEFORE the target `mkdir -p` below: one line later and a call that
  # then refuses has already created backlog/ in the OTHER repo — and once a number is
  # claimed there the ledger never gives it back, which is a cost this run has no
  # business imposing on a repo it only meant to read.
  #
  # The target's own `mkdir -p` deliberately stays: `--escalate-to` is an explicit
  # argument, not a cwd accident, and cwd being the only selector is the whole reason
  # BL-336 refused. (B5 in test-register-regressions.sh also depends on the target
  # reaching a later failure, not this one.)
  [[ -d "$BACKLOG_DIR" ]] || die "--escalate-to: no backlog directory at $BACKLOG_DIR
  resolved source root: $ROOT
  if that is the right project, run \`/aidex init\` there first; otherwise cd to the project the item belongs to"
  TARGET_BACKLOG="$TARGET_ROOT/.context/backlog"
  mkdir -p "$TARGET_BACKLOG"
  SRC_NAME="$(basename "$ROOT")"
  TGT_NAME="$(basename "$(cd "$TARGET_ROOT" && pwd -P)")"
  [[ "$SRC_NAME" != "$TGT_NAME" ]] || die "--escalate-to: source and target are the same repo ($SRC_NAME)"
  # Resolve the source REFERENCE before anything is written — the counterpart needs it,
  # and both forms are knowable without writing: an existing id, or a freshly minted one.
  if [[ -n "$SOURCE_ID" ]]; then
    SRC_FILE="$(resolve_source_by_id "$BACKLOG_DIR" "$SOURCE_ID")" \
      || die "--source-id: no item with id $SOURCE_ID in $BACKLOG_DIR"
    SRC_REF="$SOURCE_ID"
  else
    claim_backlog_id "$BACKLOG_DIR"
    SRC_ID="$CLAIMED_ID"; SRC_CLAIM="$CLAIMED_FILE"
    SRC_REF="$SRC_ID"
  fi

  # TARGET side FIRST. The forward link on the source must not be written before the
  # thing it points at exists: with the source written first, a target write that failed
  # left the source carrying `escalated_to: <repo>/BL-NNN` for a counterpart that was
  # never created. This went unreproduced for a while because the obvious fixture — a
  # file where the target backlog dir belongs — fails at `mkdir -p` above, before the
  # source is ever touched. The window needs the directory to exist and the write to
  # fail later. Found 2026-08-10 by review, reproduced 2026-08-10.
  #
  # origin is not a validate.py cross-ref field, so the cross-repo value stays clean in
  # the target's validate run.
  # Claimed HERE, not at the top of the block: everything above can still `die`
  # (an unresolvable --source-id is the common one), and a claim held across a die
  # burns a number in the OTHER repo — a repo this run has no business costing.
  claim_backlog_id "$TARGET_BACKLOG"
  TARGET_ID="$CLAIMED_ID"; TGT_CLAIM="$CLAIMED_FILE"

  # `if !` so a failed write releases the claim instead of aborting under `set -e`
  # with it still held.
  # surface/verify travel to the counterpart too — the work happens THERE, and a UI
  # change that arrived as `surface: internal` would be asked for the wrong proof.
  if ! TGT_FILE="$(emit_backlog_stub "$TARGET_BACKLOG" "$TARGET_ID" "$TITLE" "$SRC_NAME/$SRC_REF" "" \
    "$PRIORITY" "$TYPE" "" \
    "Discovered in $SRC_NAME (origin: $SRC_NAME/$SRC_REF); routed here for execution." \
    "$ESTIMATE" "open" "" "$SURFACE" "$VERIFY")"; then
    release_backlog_claim "$TGT_CLAIM"
    release_backlog_claim "${SRC_CLAIM:-}"
    die "could not write the counterpart in $TGT_NAME"
  fi
  ok "Registered counterpart $TARGET_ID in $TGT_NAME (origin: $SRC_NAME/$SRC_REF)"
  printf '  %s\n' "$TGT_FILE" >&2

  # SOURCE side, with the counterpart rolled back if it fails — otherwise closing the
  # dangling-link direction just opens the other one (an orphan counterpart whose origin
  # names a source that was never written).
  #
  # The `if !` forms are load-bearing. `die` inside `$( )` exits the SUBSHELL, `set -e`
  # then aborts the parent AT the assignment, and a rollback written on the following
  # line would never run. `if !` both catches the failure and suspends `set -e`; the
  # stamp call needs its own `( )` because its `die` would otherwise exit this script.
  if [[ -n "$SOURCE_ID" ]]; then
    if ! ( stamp_escalated_to "$SRC_FILE" "$TGT_NAME/$TARGET_ID" ); then
      # Roll the counterpart back AND give its id back. Without the second half a
      # failed handshake costs the OTHER repo a number, every time.
      rm -f "$TGT_FILE"
      release_backlog_claim "$TGT_CLAIM"
      die "could not stamp source $SOURCE_ID — counterpart $TARGET_ID rolled back"
    fi
    ok "Stamped source $SOURCE_ID → escalated_to: $TGT_NAME/$TARGET_ID"
  else
    # A done or dropped source stub is closed on arrival: _archive/, like a plain one.
    SRC_DIR="$BACKLOG_DIR"
    case "$STATUS" in done|dropped) SRC_DIR="$BACKLOG_DIR/_archive" ;; esac
    if ! SRC_FILE="$(emit_backlog_stub "$SRC_DIR" "$SRC_ID" "$TITLE" "$ORIGIN" "$ORIGIN_REF" \
      "$PRIORITY" "$TYPE" "$TGT_NAME/$TARGET_ID" \
      "Escalated to $TGT_NAME — work is tracked at $TGT_NAME/$TARGET_ID." \
      "$ESTIMATE" "$STATUS" "$BLOCKED_BY" "$SURFACE" "$VERIFY")"; then
      rm -f "$TGT_FILE"
      release_backlog_claim "$TGT_CLAIM"
      release_backlog_claim "${SRC_CLAIM:-}"
      die "could not write the source item — counterpart $TARGET_ID rolled back"
    fi
    ok "Registered source stub $SRC_REF (escalated_to: $TGT_NAME/$TARGET_ID)"
  fi
  printf '  %s\n' "$SRC_FILE" >&2

  # Regenerate both indexes; a pre-existing dup/nonconforming id (rc 4: index written) must
  # not abort and stays quiet. Any other non-zero rc (1 not written, 2 lock) left an index stale: say so.
  for IDX_DIR in "$BACKLOG_DIR" "$TARGET_BACKLOG"; do
    IDX_RC=0; IDX_ERR="$(regen_index "$IDX_DIR" 2>&1 >/dev/null)" || IDX_RC=$?
    [[ $IDX_RC -eq 0 || $IDX_RC -eq 4 ]] || { printf '%s\n' "$IDX_ERR" >&2; warn "warning: $IDX_DIR/00-index.md was not rebuilt — run register-item.sh --reindex in that project"; }
  done

  printf '%s\n' "$SRC_FILE"
  printf '%s\n' "$TGT_FILE"
  exit 0
fi

# --ticket: the title starts with the key, so the filename slug carries it. Not doubled when
# the title already starts with it; not on a review, whose title names the key in parentheses.
if [[ $SET_TICKET -eq 1 && -z "$REVIEW" ]]; then
  _ut="$(printf '%s' "$TITLE" | tr '[:lower:]' '[:upper:]')"
  if [[ -z "$TICKET_KEY" || "${_ut:0:${#TICKET_KEY}}" != "$TICKET_KEY" || "${_ut:${#TICKET_KEY}:1}" =~ [A-Z0-9] ]]; then
    TITLE="$TICKET_KEY${TITLE:+ $TITLE}"
  fi
fi

# --- compute slug ---
if [[ -n "$SLUG_OVERRIDE" ]]; then
  [[ "$SLUG_OVERRIDE" =~ ^[a-z0-9-]+$ ]] || die "--slug must match [a-z0-9-]+ (got: $SLUG_OVERRIDE)"
  SLUG="$SLUG_OVERRIDE"
else
  SLUG="$(title_to_slug "$TITLE")"
fi
[[ -n "$SLUG" ]] || die "could not derive slug from title"

DATE_ISO="$(date +%Y-%m-%d)"

# The backlog directory is the caller's, never this script's to create (BL-336).
# `mkdir -p` stood here instead, and cwd is this path's only selector: run from the
# wrong project it built .context/backlog/, _claims/ and 00-index.md, minted BL-001
# and reported success — four files and three directories to undo by hand. The
# --escalate-to path in this same file already refuses exactly that shape ("target
# has no .context/", above); this makes the plain path symmetric. A project that has
# never had a backlog is far likelier to be the wrong cwd than a deliberate first
# item, and a deliberate one has `/aidex init`, which is what that sub-action is for.
[[ -d "$BACKLOG_DIR" ]] || die "no backlog directory at $BACKLOG_DIR
  resolved project root: $ROOT
  if that is the right project, run \`/aidex init\` there first; otherwise cd to the project the item belongs to"

# --- claim a stable short id (BL-NNN) for commit-trailer references (D-09) ---
# Minted before the filename because the name carries it, and CLAIMED rather than
# merely read: uniqueness "by construction" held only for one session at a time
# (BL-235). The claim is KEPT after the entry is written, never released on success:
# the entry may live on a branch the main tree cannot read, so the marker is the only
# shared record that the number is spent, and releasing it would let a sibling
# worktree mint the same id again (BL-239). Only a failed write gives it back.
claim_backlog_id "$BACKLOG_DIR"
ITEM_ID="$CLAIMED_ID"
# A done or dropped item is closed on arrival, and closed items live in _archive/
# (D-10): in the active root the index skips it and its Closed section never sees it.
ITEM_DIR="$BACKLOG_DIR"
case "$STATUS" in done|dropped) ITEM_DIR="$BACKLOG_DIR/_archive"; mkdir -p "$ITEM_DIR" ;; esac
OUT_FILE="$ITEM_DIR/$DATE_ISO-$(printf '%s' "$ITEM_ID" | tr 'A-Z' 'a-z')-$SLUG.md"

# --- audit provenance, appended under ## Notes ---
NOTES_BLOCK=""
if [[ "$ORIGIN" == "audit" ]]; then
  NOTES_BLOCK="- Origin: audit finding [$FINDING]"
  # $AUDIT_REL, not raw $AUDIT_RUN: the methodology was already resolved off disk when
  # origin_ref was derived, and re-deriving here dropped it — emitting
  # `.context/audits/<run>/`, a path that cannot exist under the D-02 grouped layout.
  # The ref was correct and the human-readable path beside it pointed nowhere. The
  # fallback keeps genuinely ungrouped pre-D-02 runs working.
  # Found 2026-08-10 by review.
  if [[ -n "$AUDIT_RUN" ]]; then
    NOTES_BLOCK="$NOTES_BLOCK
  - Audit run: \`.context/audits/${AUDIT_REL:-$AUDIT_RUN}/\` (path uses pre-D-02 layout if no methodology prefix)"
  fi
fi

# --- write entry (through the one template — see emit_backlog_entry) ---
emit_backlog_entry "$OUT_FILE" "$ITEM_ID" "$TITLE" "$STATUS" "$ORIGIN" "${ORIGIN_REF:-}" \
  "$PRIORITY" "$TYPE" "$ESTIMATE" "$BLOCKED_BY" "" \
  "${CONTEXT:-<!-- Write this item in ENGLISH (D-04), even when the conversation is not.
     Why is this worth doing? What problem does it solve? Keep to 2-5 sentences. -->}" \
  "$NOTES_BLOCK" "$SURFACE" "$VERIFY" "$ACCEPTANCE"

# R2 routing, decided once, here: with an active profile, a --touches token whose first
# segment is a tracker_paths word makes the item an unconfirmed team finding. An explicit
# --raise, a ticket or a review already says what the item is, so they are not routed.
ROUTED_SEG=""
if [[ -n "$BACKLOG_PROFILE" && $SET_TOUCHES -eq 1 && -z "$RAISE$REVIEW" && $SET_TICKET -eq 0 ]]; then
  ROUTED_SEG="$(tracker_segment "$TOUCHES" "$(profile_field "$BACKLOG_PROFILE" tracker_paths)")" || ROUTED_SEG=""
fi
[[ -z "$ROUTED_SEG" ]] || RAISE="to-raise"

# --touches / --depends and the tracker fields go through define-item.sh — the one writer
# and the one validator of those fields (BL-273). It runs on the written entry (by its path:
# a done/dropped entry is under _archive/, where an id lookup does not look), so a rejected
# value (a malformed --depends, a key outside ticket_pattern) removes the entry again: the
# number stays spent, the file does not survive.
if [[ $SET_TOUCHES -eq 1 || $SET_DEPENDS -eq 1 || -n "$RAISE$REVIEW" || $SET_TICKET -eq 1 || $SET_PARENT -eq 1 ]]; then
  _def=()
  [[ $SET_TOUCHES -eq 1 ]] && _def+=(--touches "$TOUCHES")
  [[ $SET_DEPENDS -eq 1 ]] && _def+=(--depends "$DEPENDS")
  [[ -n "$RAISE" ]] && _def+=(--raise "$RAISE")
  [[ $SET_TICKET -eq 1 ]] && _def+=(--ticket "$TICKET")
  [[ $SET_PARENT -eq 1 ]] && _def+=(--parent "$PARENT")
  [[ -n "$REVIEW" ]] && _def+=(--review "$REVIEW@requested" --keep-title)
  if ! _err="$(bash "$REG_DIR/define-item.sh" "$OUT_FILE" "${_def[@]}" --no-index 2>&1 >/dev/null)"; then
    rm -f "$OUT_FILE"
    die "registration rolled back — ${_err#error: }"
  fi
fi
[[ -z "$ROUTED_SEG" ]] || log "$ITEM_ID recorded as an unconfirmed team finding (see the profile's Raise section)"

# --touches overlap: one stderr line naming the other items (active, _deferred, dropped in
# _archive; a done item is finished work) that list one of the same tokens. Exact match after
# trimming; nothing is refused. Runs after define-item.sh so a rejected registration stays silent.
if [[ $SET_TOUCHES -eq 1 ]]; then
  # The new value goes through ENVIRON (awk -v re-reads backslash escapes); a stored value is
  # trimmed, stripped of one pair of double or single quotes and, when double-quoted, un-escaped
  # (yaml_escape wrote `\\` and `\"`), so both sides compare as the raw text the caller typed.
  _ov="$(backlog_files "$BACKLOG_DIR" | OV_MINE="$TOUCHES" awk -v self="$ITEM_ID" '
    function trim(x) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", x); return x }
    BEGIN {
      n = split(ENVIRON["OV_MINE"], m, ","); for (i = 1; i <= n; i++) { t = trim(m[i]); if (t != "") want[t] = 1 }
      while ((getline f) > 0) {
        fm = 0; id = ""; st = ""; tc = ""
        while ((getline s < f) > 0) {
          if (s ~ /^---[[:space:]]*$/) { fm++; if (fm == 2) break; continue }
          if (fm != 1) continue
          v = s; sub(/^[^:]*:/, "", v); v = trim(v)
          if (v ~ /^".*"$/) { v = substr(v, 2, length(v) - 2); gsub(/\\\\/, "\001", v); gsub(/\\"/, "\"", v); gsub(/\001/, "\\", v) }
          else if (v ~ /^\x27.*\x27$/) v = substr(v, 2, length(v) - 2)
          if (s ~ /^id:/) id = v; else if (s ~ /^status:/) st = v; else if (s ~ /^touches:/) tc = v
        }
        close(f)
        if (id == "" || id == self || (f ~ /\/_archive\// && st != "dropped")) continue
        k = split(tc, o, ",")
        for (i = 1; i <= k; i++) { t = trim(o[i]); if ((t in want) && !((id, t) in seen)) { seen[id, t] = 1; hit[id] = hit[id] (hit[id] == "" ? "" : ", ") t } }
      }
      for (id in hit) printf "%s (%s)\n", id, hit[id]
    }' | sort -t- -k2,2n | awk 'NR > 1 { printf ", " } { printf "%s", $0 }')" || _ov=""
  [[ -z "$_ov" ]] || warn "register-item: touches overlap with $_ov"
fi

# --origin sweep --worklist: append the item to the run's queue (class b, emergent). The
# report reads only the queue, so an item that was registered but never appended was
# invisible to it — counted as 0 emergent and missing from the closed list (BL-479).
# Only an ACTIVE work-list is appended to; stdout stays the entry path alone. The title
# is flattened like body_title: a raw newline split the queue line in two, and in sweep
# mode it broke the append's awk so the item never reached the queue.
# A routed or tracked item (raise, ticket, review) is NOT appended: this append is the one
# way a mid-sweep item reaches the queue without sweep-eligible.py, and a sweep must not fix
# and commit work an external tracker owns.
if [[ "$ORIGIN" == "sweep" && -n "$WORKLIST" ]]; then
  if [[ -n "$RAISE$REVIEW" || $SET_TICKET -eq 1 ]]; then
    warn "warning: $ITEM_ID was not appended to worklist/$WL_FILE — $([[ -n "$ROUTED_SEG" ]] && printf 'team repo: %s' "$ROUTED_SEG" || printf 'tracked externally')"
  elif [[ -f "$ROOT/.context/worklists/$WL_FILE" ]]; then
    bash "$REG_DIR/../../conventions/scripts/worklist-advance.sh" "$ROOT/.context/worklists/$WL_FILE" \
      --append "backlog:$ITEM_ID — $(printf '%s' "$TITLE" | tr '\n\r\t' '   ')" >/dev/null \
      || warn "warning: $ITEM_ID was registered but NOT appended to worklist/$WL_FILE — append it with worklist-advance.sh --append"
  else
    warn "warning: worklist/$WL_FILE is not an active work-list — $ITEM_ID was not appended to any queue"
  fi
fi

# The marker STAYS: it is the repo-global record that this number is spent. The entry
# carries the id too, but only on this checkout's branch (BL-239).
ok "Backlog entry created"
printf '  %s\n' "$OUT_FILE" >&2
print_define_verdict "$ITEM_ID" "$OUT_FILE"

if [[ $NO_INDEX -eq 0 ]]; then
  # A pre-existing duplicate must not fail a registration — the entry is already
  # written, and aborting here would only lose the caller's path on stdout.
  # rc 4 = written, id guard failed: quiet. Any other non-zero rc (1 not written, 2 lock) left the index stale: say so.
  IDX_RC=0; regen_index "$BACKLOG_DIR" || IDX_RC=$?
  [[ $IDX_RC -eq 0 || $IDX_RC -eq 4 ]] || warn "warning: $BACKLOG_DIR/00-index.md was not rebuilt — run register-item.sh --reindex"
fi

# Emit the path to stdout so callers (like /aidex:audit escalate) can capture it
printf '%s\n' "$OUT_FILE"
