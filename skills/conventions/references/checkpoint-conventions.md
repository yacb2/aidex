# The between-unit checkpoint

Shared canon. Consumers: `plan-exec` (§2, between phases) and `backlog`'s
sweep run mode (between clusters, every ~5 items). Neither restates it — a restated
protocol is a second place to drift. Guarded by
`scripts/test_checkpoint_lockstep.sh`: the canon must carry the load-bearing parts named
below, and each consumer must point here instead of carrying its own numbered copy.

## Contents

- [The unit](#the-unit)
- [The four moves, in order](#the-four-moves-in-order)
  - [1. Code-review the diff — scope first, verdict with its anchor](#1-code-review-the-diff--scope-first-verdict-with-its-anchor)
  - [2. Commit](#2-commit)
  - [3. Defer what the unit uncovered — register it, never discuss it](#3-defer-what-the-unit-uncovered--register-it-never-discuss-it)
  - [4. Resume state on disk, then keep going](#4-resume-state-on-disk-then-keep-going)

## The unit

The checkpoint fires **between units of work**. The unit is the consumer's:

| Consumer | Unit | Execution-log home |
|---|---|---|
| `plan-exec` | a phase | the plan's `00-index.md` |
| `backlog sweep` | ~5 items, or any cluster boundary | the work-list (`## Checkpoints`) and the sweep report |

Everything below is identical for both. It runs after the unit passes its verification
and before the next unit starts.

## The four moves, in order

### 1. Code-review the diff — scope first, verdict with its anchor

**Resolve the scope first.** Run
`${CLAUDE_PLUGIN_ROOT}/skills/conventions/scripts/resolve-review-scope.sh --files working-diff`
so what is being reviewed is a recorded fact, not an assumption. **When the unit spans
commits, resolve from the merge base** — `--base <merge-base> branch-vs-main` — never
from a phrase like "since the last review": a review over the wrong diff reads as a
passing review over the right one.

**Exit 3 means the scope is empty: say so, and never report it as a passing review.**

Then run the **correctness** angles over that scope, and the cleanup and security angles
only where the scope routing sends them — **read
`${CLAUDE_PLUGIN_ROOT}/skills/conventions/references/review-scope-conventions.md` before picking
the reviewer**; it owns which instrument covers which scope, and why `/security-review`
must not be delegated to for a non-PR scope. For a high-risk or
ambiguous unit, route the diff through more than one reviewer (the project's review
command plus an independent second model) and treat any disagreement between them as a
high-priority finding to resolve before committing.

**Address findings by their remedy.** A remedy that corrects what the unit already does
is fixed now — by the smallest edit, which for an unrequired branch is deleting it. A remedy that
extends the unit — a migration, a new runtime artifact (table, queue, job) — is
registered (move 3) with the text naming the **remedy** as what needs authorization, and
goes to the chain ledger as `OPEN OWED` where one exists. In a sweep the absorb-once rule
gates first. Two things are never deferred: a confirmed security or data-loss defect is
fixed or the unit stays uncommitted as a hard blocker; and a unit whose acceptance cannot
be met without the extension is a hard blocker — apply the arbiter policy (ARBITER block of `workflow-core.md`) before
stopping. When a re-review finds its defects in what a prior fix round added beyond its
finding, do not repair on top: reset the fix-round diff to the review line's recorded
`anchor=` and re-apply only the smallest corrections, at most once per finding.

Measured 2026-09-06 (`scripts/eval-checkpoint-remedy.sh`, Sonnet 5, 4 fixtures × 3):
the model already takes each of these moves without the text (12/12), and a longer draft
coaching "remove, never guard" made it hedge (10/12, twice). What this paragraph adds is the process — where a deferred remedy is owed,
the security exemption, the anchor the revert is defined against — not the judgment.

**Record the review evidence before the commit step**, one Execution-log line in the
consumer's log home:

```
review: <verdict> · <n> findings · scope=<scope> anchor=<anchor>
```

e.g. `review: PASS · 0 findings · scope=working-diff anchor=head`. **A verdict without an
anchor is not auditable.** This is what makes a skipped review structurally visible
instead of a silent gap.

### 2. Commit

Use the project's own commit command if one exists (a `/commit`-style helper); otherwise a
conventional message in the project's style. Stage only the files of the completed unit.
One commit per unit is the default; in a sweep, one commit per item with its `Backlog:`
trailer, and a `MERGE` cluster closes in one commit carrying several trailers.

### 3. Defer what the unit uncovered — register it, never discuss it

Emergent work (autonomy class b) is registered and the run continues:
`register-item.sh --origin plan --plan <slug>` from a plan, `register-item.sh --origin
sweep` from a sweep. `origin_ref` survives the run's archival, which is why the marker is
never a path. **No pause**, and the deferral is its own commit, kept out of the unit's
diff (`plan-exec/references/03-deferring-emergent-work.md`). A deferral must outlive
the run that made it: it also goes in the run's final record (the plan's Execution log; the
sweep report), not only in the conversation, which a compaction summarizes.

### 4. Resume state on disk, then keep going

**The run never hands off to a new session because of context depth or a pause.** Claude
Code compacts the session by itself and the run goes on in it: never stop, ask or open a
new session for that. Hand off only when the user asks for it.

A compaction is safe when what the next unit needs is on disk, not only in the
conversation. Before the next unit starts, the run's own record (the plan's Execution log;
the work-list's `## Checkpoints`, added above `## Deferred / emergent` when absent) holds: the current position (first unchecked box; the item
just closed), what was just completed, what is next, the **autonomy surface / mode** in
effect, the **language rule**, baseline-failure notes, and, for a sweep, **what ran and with
which exit codes, and what is ungated**. **Name the record's path in the
conversation at every checkpoint**, so that the summary carries it, and after a compaction
re-read the record before acting on the summary.
**Environment and data claims carry their standing: VERIFIED (re-checked now, check
named) or ASSUMED, never bare fact.** A later context repeats the record as truth, and
such records have asserted a DB state that was false and a UI control that did not exist.

**Where a chain ledger exists, a decision the run deferred rather than took** (a class-1
skip, a class-2 publication left unpublished) goes to it as an `OPEN OWED` delta line. A
deferral carried only in a summary is gone one compaction later, with no record that it was
owed.
