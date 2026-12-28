# Plan Conventions

Standards for implementation plans with checkbox tracking for multi-session work.

> **Read [`00-global.md`](00-global.md) first.** Filename dates, archive, language, cross-references, and minimum front-matter live there. This file only declares plan-specific structure.

---

## Contents

- [Philosophy: plans are specs, not scripts](#philosophy-plans-are-specs-not-scripts)
- [Plan mode: triage before structure](#plan-mode-triage-before-structure)
- [Structure pattern](#structure-pattern)
- [`00-index.md` template](#00-indexmd-template)
- [Open decisions (optional)](#open-decisions-optional)
- [Phase file template](#phase-file-template)
- [Phase organization](#phase-organization)
- [Execution log (canonical journaling home)](#execution-log-canonical-journaling-home)
- [Session checkpoint](#session-checkpoint)
- [Validation checklist](#validation-checklist)
- [Related](#related)

## Philosophy: plans are specs, not scripts

A plan records **what to build, how to know it's built, and what was discovered
while scoping it** — not the implementation itself. The executor (a frontier
model reading the live repo) derives the *how* at execution time; the plan's job
is to make that derivation unambiguous and verifiable.

ADR `decision/2026-07-19-plan-spec-first` carries the reasoning. In short:
pre-written implementation code is transcribed verbatim with its latent bugs
wherever it is followed, and every KB of plan is re-read several times over the
plan's life (Orient, handoffs, batch agents).

The operative rules:

- **Contract-first code inclusion.** Include literal code **only where the exact
  text IS the specification**: API/type signatures other phases rely on, data
  shapes, migration DDL, a regex or config block, a security invariant, a
  genuinely non-derivable algorithm. Everything else is *spec + pointer*: intent,
  exact file paths, a pattern anchor ("mirror `speed_override` in
  `segment_serializers.py`"), and acceptance criteria. Never write code the
  executor can derive from the repo — it goes stale, it anchors the executor to
  an unverified design, and it converts a frontier model into a transcriber.
- **Investigation evidence is mandatory; its code is not.** The real value of
  detailed planning is what scoping *forces you to discover* — existing
  patterns, landmines, constraints ("the params hash must gain the new keys or
  cached audio silently collides"). Record those discoveries explicitly in each
  task's Spec. Anchor them with **stable references** (symbol names, "after the
  `speed_override` field") — never bare line numbers, which go stale on the
  first intervening commit. `file:line` is acceptable only as a supplement to a
  symbol anchor.
- **The task is the atomic unit.** A task is one nameable outcome, small enough
  that its completion is independently verifiable and a fresh session can resume
  after it. There is no minute-based step granularity: the executor plans its
  own micro-steps. Numbered steps inside a task are optional ordering guidance,
  reserved for `tier: mechanical` phases or genuinely order-sensitive sequences
  (migrations). Task-sizing test:

  | Good (one nameable outcome) | Bad (a project, not a task) |
  |---|---|
  | Create the serializer + its test | Implement authentication |
  | Add the reset-password endpoint | Add user management |
  | Wire the new field through the UI form | Set up the backend |

- **Proportionality (the removal test).** Every line of plan content must pass:
  *"would the executor get this wrong without it?"* Small plans collapse to
  Goal + acceptance criteria + phase list + gates. Reserve full task elaboration
  for multi-file plans and mechanical-tier batch phases. Soft size budgets
  (validator-warned, Execution log excluded): **single-file plan ≤ 8 KB, phase
  file ≤ 6 KB**. A plan over budget is usually carrying derivable code or
  narration.
- **Detail depth is tier-conditional.** `tier: mechanical` batch phases run on
  weaker models with no conversation history — they may carry prescriptive
  steps and fuller code. `standard`/`hard` phases run on frontier models that
  outrank the plan text — give them contracts, anchors, and gates, not
  implementations.

**Invariant (do not despecify these):** per-phase machine gates, the
`depends_on`/`tier`/`gate`/`phase-type` metadata, exact file paths, vertical-slice
decomposition, Step-0 HITL ratification, autonomy/isolation front-loading, and
the plan/executor session split all stay. The spec-first rule changes *what
fills the phases*, not the execution machinery.

---

## Plan mode: triage before structure

Two modes, chosen by a triage step that runs at the top of **every** `plan`
invocation (skipped in one line when the user names the mode outright).

**The discriminator is not size.** A two-file change that alters a contract another
module consumes deserves the full adversarial pass; an eight-file change repeating an
established pattern does not. What discriminates is: **is there more than one viable
design, and is choosing wrong expensive?** When the *how* is settled and only the
*where* needs pinning down, there is nothing to be adversarial about.

### The five signals

| Observable | If yes |
|---|---|
| An existing repo pattern this change repeats | scoped |
| Touches a shared contract, or an API another module consumes | full |
| Requires a migration or schema change | full |
| Reverts with a single `git revert` | scoped |
| Two or more viable designs where choosing wrong costs a rewrite | full |

### The four outcomes

- **direct** — one file, trivial. Do not plan; do the work.
- **scoped** — one phase, declared file contract. Below.
- **full** — everything else in this document.
- **research** — the *how* is unknown; planning now is invention. Route to `research`.

**Run the triage as a subagent.** It may read as much of the repo as it needs, but its
output contract is fixed: the five signals with their evidence, plus one recommended
outcome — no design sketches, no architectural alternatives. If it cannot decide from
what it read, the correct outcome is already `research`. The unbounded read stays inside
the subagent; the planning session receives five booleans.

The user ratifies the **evidence**, not the label. A recommendation presented as a bare
verdict becomes a rubber stamp.

### Scoped plans

`mode: scoped` in the front-matter (omitted or `mode: full` = everything below this
section). A scoped plan delivers the **complete** solution to what was asked; it is not
a stopgap, and the necessity recheck is what proves it.

Structural rules, enforced by `validate.py` as **violations, not warnings** — a soft
budget is advisory, and this mode's guarantee is mechanical or it is nothing:

- Exactly **one phase**. A scoped plan is therefore never batch-eligible, and
  `plan` does not offer `plan-exec` for it — the existing ≥2-phase rule
  already covers that.
- **`**Files:**` enumerated and non-empty** — the file contract, written before the
  tasks. This is the blast radius, declared.
- **`**Out of scope:**` non-empty.** Optional in the phase template above; required
  here. Its job is to stop *re-litigation*, not scope creep — acceptance says the search
  filters the scripts panel, a reader asks "and the timeline?", and this field answers
  without reopening the design. One line. It does **not** spawn backlog items: a scoped
  plan's premise is that what it contains is what the request needs.
- **At least one machine-checkable acceptance criterion.**
- Size stays informational. A byte cap is a proxy, and a tight proxy gets met by
  compressing prose or by dropping the discovered constraints that make a plan worth
  reading.

**Alignment collapses to one round** — no four-question Step 0. The scope *is* the file
list plus the acceptance criteria; confirm those and write.

**No adversarial design pass.** It already ran, once, at triage, against the question
"is this scoped?" — the same rigor, applied where it changes a decision.

#### The necessity recheck

Run it in **both** directions before saving. "Is this what's necessary?", answered by
the agent that just wrote the plan, is self-grading and always returns yes; the paired
form is falsifiable:

- For each file in the contract → which acceptance criterion requires it? No answer:
  **surplus**.
- For each acceptance criterion → which file delivers it? No answer: **missing**.

This also replaces RED-first. A scoped plan reproduces no bug, so writing the test first
has nothing to bite on — but a test written after the code, by the same agent, can pass
vacuously by asserting whatever the code happens to do. The acceptance criteria are
written *before* implementation and paired to files here, so the test validates a
criterion that predates it. Tests ship in the same commit; their order is not mandated.

#### Deviation from the file contract

Execution will sometimes need a file the contract does not list — the contract is
written with deliberately incomplete investigation. The contract makes deviation
**visible, not impossible**:

1. Log the file in the Execution log, one line.
2. Re-apply the five triage signals **to that file**. If any flips to `full`, stop and
   re-triage the whole plan.
3. Independently: if the file list has **doubled**, stop and re-triage. Six extra
   trivial files trip no signal but mean the contract misread the change — a different
   failure, invisible to rule 2.

#### Accumulation — the unbuilt tripwire

The standing risk of a cheap mode is that everything becomes scoped and the codebase
accretes point solutions that never receive an architectural pass. The observable:
**the same file appearing in the contracts of three consecutive scoped plans** — that
module needed a design pass and got three patches instead. Nothing counts this today;
each plan lists its files, so the data exists once there are enough scoped plans
(~10) to measure. Do not build the counter before then.

---

## Structure pattern

Threshold (ADR `decision/2026-07-02-plan-modular-threshold`): **single-file is the
default up to 4 phases and <20 tasks**; go multi-file at 5+ phases, 20+ tasks,
multi-layer scope (backend + frontend + infra), when phases are executed by
different sessions/teammates — or when a single file would blow the size budget
above even in spec form.

### Single-file plan (default: up to 4 phases, <20 tasks)

```
.context/plans/YYYY-MM-DD-<feature>.md
```

### Multi-file plan (5+ phases, 20+ tasks, or multi-layer)

```
.context/plans/YYYY-MM-DD-<feature>/
├── 00-index.md           # Master index
├── 01-<phase>.md         # Phase 1
├── 02-<phase>.md         # Phase 2
└── …
```

Folder/filename date: `YYYY-MM-DD` (D-01). Slug: kebab-case, describes the feature.

### Archive

Per D-05 as amended by D-10, completed plans move to `.context/plans/_archive/` on `status: done`. Inbound references resolve via the two-folder lookup in [`00-global.md` §3](00-global.md#3-cross-references-d-03), so no inbound edits are required.

### Plans roll-up index (`plans/00-index.md`)

`.context/plans/00-index.md` is the **auto-generated roll-up of state across all plans** (active grouped by `## Doing` / `## Open`, closed rolled up from `_archive/`) — the plans analogue of `backlog/00-index.md`. Do **not** hand-edit it; the `plan` skill regenerates it (`scripts/reindex-plans.sh`) on plan creation and on `close-plan.sh`.

> **Two different `00-index.md` files, no collision.** The top-level `plans/00-index.md` (this roll-up) is distinct from a *modular plan's* internal `plans/<slug>/00-index.md` (the master index of one plan's phases, below). They live at different paths; consumers that glob plans skip the top-level one by basename.

---

## `00-index.md` template

> This template is the **modular plan's internal** master index (`plans/<slug>/00-index.md`), not the top-level roll-up described above. A single-file plan carries the same sections (minus the phase-file table) at its top.

```markdown
---
title: "Feature name"
status: open | doing | done | dropped
mode: scoped | full          # optional; omitted = full
current-phase: 0
created: YYYY-MM-DD
updated: YYYY-MM-DD
---

# [Feature Name] Implementation Plan

**Goal:** [One sentence — what this builds]

**Design concept:** [The Step-0 ratified paragraph, verbatim — scope, success
criteria, constraints as the user confirmed them. This is the plan's durable
core: when implementation detail drifts, this is what the executor re-derives
from.]

**Non-goals:**
- [What this plan deliberately does not do]

**Architecture:**
- [Key decision 1 — and the discovered constraint that forced it]

**Autonomy:** [gates resolved up front — pre-authorized publishes, flagged
destructive migrations; see autonomy-conventions.md]

**Isolation:** [worktree recommendation if parallel to other work — omit otherwise]

## Open decisions   <!-- optional; omit the whole section when the design is settled -->

- [Decision still open] — unblocker: research | prototype | owner conversation

---

## Phases Overview

| Phase | File | Description | Tasks |
|---|---|---|---|
| 1 | [01-phase-name.md](01-phase-name.md) | Brief description | N |
| 2 | [02-phase-name.md](02-phase-name.md) | Brief description | N |

---

## Session Checkpoint

**Status:** [open/doing/done/dropped — matches front-matter]
**Phase:** [current phase + short state]
**Next:** [first unchecked task]
```

The `status` field uses the base lifecycle from [`00-global.md` §6](00-global.md#6-status-vocabulary): `open` (not started), `doing` (in progress), `done` (complete), `dropped` (abandoned). `blocked_by`, `escalated_to`, `superseded_by` are layered modifiers per §6.

> **Checkbox state has one carrier.** Task/phase checkboxes live in the phase
> checkpoints (below). The Session Checkpoint is a pointer (status / phase /
> next), not a second checkbox list — duplicated checkboxes drift.

---

## Open decisions (optional)

A plan written while part of the design is still open has one place to say so: a
short section under the header layer, **one line per open decision, each naming its
unblocker as exactly one of `research`, `prototype`, `owner conversation`**. Those
three are the whole vocabulary — a decision no one of them closes is not an open
decision, it is a task.

```markdown
## Open decisions

- Cache key for the rendered segment — unblocker: prototype
- Whether the export stays synchronous over 50 MB — unblocker: owner conversation
- Which diffing library survives the licence check — unblocker: research
```

The unblocker is the content, not the question. "We have not decided the cache key"
is a note; "the cache key needs a prototype" is the next action, and it is what lets a
reader (or the executor at Orient) see whether the plan is waiting on work, on a
reader, or on nothing.

**Optional, and never a requirement.** Omit the section when the design is settled —
a plan without it validates exactly as before, `validate.py` neither demands it nor
parses it, and it creates no backlog item, ticket or store of its own. It is **not
required for `direct` work or for `scoped` plans**: `direct` does not produce a plan,
and a scoped plan's premise is that the *how* is already settled — an open design
decision inside one is the signal to re-triage as `full`, not to add a section. A line
is deleted when its decision closes; the decision itself then lands in
**Architecture** or in an ADR, never here.

---

## Phase file template

```markdown
---
depends_on: [1]
tier: standard
gate: "pytest tests/test_phase2.py"
phase-type: afk-impl
tests: api
---

# Phase N: [Phase Name]

[← Back to Index](00-index.md)

**Goal:** [One sentence — the behavior this phase delivers.]

**Acceptance:**
- [2–4 observable behaviors — at least one machine-checkable, and the gate
  command must prove a subset of these]
- [e.g. "a user with an expired token sees the resend screen, not a 500"]

**Out of scope:** [per-phase non-goals — omit if nothing surprising]

---

## Task N.1: [Task Name]

**Files:**
- Create: `exact/path/to/new-file.py`
- Modify: `exact/path/to/existing.py` (`ClassName.method` — after the `speed_override` field)

**Spec:** [2–6 lines: the behavior to build, the pattern to mirror ("mirror
`test_user_invitation.py`"), and the constraints scoping discovered ("the send
helper raises on failure — no bool return; a pre-existing test expects bool and
must be reconciled").]

**Contract:** *(only when other phases/tasks rely on the exact shape)*

\`\`\`python
def send_reset_email(user: User) -> None:  # raises on failure
\`\`\`

**Verify:**

\`\`\`bash
command-to-verify
\`\`\`

Expected: `OK`

> If a phase's Verify step is a machine gate the work should *iterate against*
> (e.g. "make the module's tests pass", "typecheck clean", "remove every call to X"),
> consider spawning a loop-spec via `loop` and handing off execution rather
> than hand-running the loop.

---

## Task N.2: …

---

## Phase N Checkpoint

**Completed:**
- [ ] Task N.1: [brief]
- [ ] Task N.2: [brief]

**Next:** [Phase N+1](0N+1-phase-name.md)
```

**The gate is first-class in single-file plans too.** In a single-file plan,
either declare `gate:` in the phase-heading annotation or make the **first line
of the Verify block a fenced command**. A prose-only Verify ("manual
confirmation of Task 3.1") silently drops the phase out of batch eligibility —
if that is intended, mark the phase `phase-type: hitl-align` explicitly.

---

## Phase organization

**Lead with vertical slices.** A vertical slice is one thin, end-to-end piece of behavior cut *across* all layers (one model field → its API field → its UI control → its test), shippable on its own. Prefer slicing the work this way: each slice is a phase that delivers working behavior, and **two slices that touch different features have no edge between them, so an executor can run them in parallel** (see `depends_on` below and the `fan-out-with-gate` execution form). Example phase names: `01-slice-create-todo.md`, `02-slice-mark-done.md`, `03-slice-filter-list.md`.

**Layer-ordering is the secondary pattern.** Grouping by layer (models → serializers → views → URLs → tests) is sometimes the honest shape — e.g. a schema migration that genuinely must land before anything reads it. But layer phases are inherently sequential (each layer waits on the one below), so they forfeit any parallelism and tend to defer working behavior to the last phase. **Pushback note:** if your first phase is a layer with no user-visible behavior (a "build all the models" phase), stop and ask whether a vertical slice would deliver something testable sooner — only keep the layer split when a real ordering constraint forces it. Feature-area and dependency-order groupings are fine variants of the slice pattern.

### Optional phase metadata (and how it is carried)

A phase may declare the optional fields below that the executor (`plan-exec`) reads to drive batch execution. **All of them share one carrier rule:**

- **Single-file plan** → inline on the phase heading, as `(key: value)` annotations:
  `# Phase N: [Phase Name]  (depends_on: [1, 2], tier: standard, phase-type: afk-impl, tests: api)`
- **Multi-file plan** → in the phase file's **front-matter**, one key per line:
  ```yaml
  ---
  depends_on: [1, 2]
  tier: standard
  gate: "pytest tests/test_phase2.py"
  phase-type: afk-impl
  tests: unit  # unit | api | component | e2e | none
  ---
  ```

Use one carrier per plan consistently; the derivation reads whichever the plan uses, and there is no third place to look. The fields:

- **`depends_on: []`** — earlier phases this one needs (it reads their output). Omitted/`[]` = **independently grabbable**, eligible to run concurrently with any other edge-free phase. List only real data dependencies — a spurious edge is a serialization you didn't need, and it kills parallelism. Drives sequential (`pipeline-with-gate`) vs parallel (`fan-out-with-gate`) execution. **At batch time these entries become scheduler ids** — `plan-exec` rewrites each entry to the exact phase `id` it assigns, so keep them unambiguous (phase numbers or slugs, used consistently). A phase other phases depend on should expose what they may rely on in a **Contract** block — dependents read shapes from the contract (or off disk), never from prose.
- **`tier: mechanical | standard | hard`** — how hard the phase's work is. The executor maps it to a model and an effort level. Omitted = `standard`. Tier also sets detail depth (see Philosophy): mechanical phases may carry prescriptive steps/code; hard phases get contracts + gates only.

  **This table is the mapping's only home.** `plan-exec`, its references and its
  workflow scripts read it; `test_tier_mapping_lockstep.sh` fails any file that restates it.

  | tier | model | effort | status |
  |---|---|---|---|
  | `mechanical` | `sonnet` | `medium` | measured 2026-11-10 (BL-917), sonnet/medium 3/3 at USD 0.29 against fable/low 3/3 at 1.40; `tools:` restricted, measured 2026-09-13 on fable/low |
  | `standard` (also the default when a phase names no tier) | `sonnet` | `medium` | owner decision 2026-11-10, aligned with the delegation rule (impl-sonnet is the default implementer; 2026-10-25 ADR, 477 vs 122 diffs) |
  | `hard` | `opus` | `high` | default; the only tier that implements on opus |
  | `gate` — the verifier and arbiter of every batch shape | `sonnet` | `low` | default |

  **These are defaults, and they do not transfer across model generations.** Effort level
  names do not correspond to the same amount of thinking from one model to the next, so both
  current model guides say to re-run an effort sweep on your own evals rather than carry a
  prior model's levels over. Treat a row as measured only for the generation it was measured on.

  A run may **override a phase's cell at Orient** — for cost, remaining quota, or model
  availability — and records the reason in the Execution log. That is the division of labour
  the tier exists for: the plan states how hard the work is, the run decides what to spend on
  it. Overriding is not a plan edit.

  **One rule for who implements a phase (owner decision 2026-11-10).** `mechanical` moved
  from `fable/low` to `sonnet/medium` and `standard` from `opus/low` to `sonnet/medium`; `hard`
  stays `opus/high`. `mechanical`: BL-917 replayed the BL-335 phase on today's models, three runs
  per cell, and `sonnet/medium` held the gate 3/3 at USD 0.29 against `fable/low` 3/3 at 1.40
  (`opus/low` 2/3). `standard`: the 2026-10-25 ADR `impl-sonnet-default-implementer` (477 vs 122
  diffs) makes sonnet the default implementer. The 2026-10-04 `opus/low` replay below is
  superseded by this owner decision, not by a new replay. The history notes that follow
  describe earlier cells and are kept as history. The `exec:` default in the workflow scripts
  and `04-model-tiering.md` follow this table.

  **`standard` moved from `fable/low` to `opus/low` on 2026-10-04 (BL-470).** Re-measured
  with N=3 per arm: `opus/low` held the gate 3/3 at 0.19x the USD cost of `fable/low`.
  Note: `aidex_ws/.context/research/2026-10-04-plan-standard-tier-opus-5-5-remeasure.md`.
  (Superseded 2026-11-10, see above.) The BL-321 measurement below is the
  history of the previous cell.

  **`standard` was measured on this suite's own phases (BL-321, 2026-09-07).** An archived
  `tier: standard` phase was replayed nine times from its base commit — three runs each at
  `sonnet/medium` (the prior cell), `fable/low` and `opus/medium` — and graded with the gate
  script as it actually shipped, never with the test the run wrote for itself. `fable/low`
  held the gate 3/3 for 20% fewer tokens; the prior `sonnet/medium` cell held it 1/3, both
  failures being the same defect (a `YYYYMMDD` run folder where D-01 requires ISO). Model and
  effort were read back out of each run's transcript rather than trusted from the agent
  definition. Two caveats travel with the row: N=3 is p≈0.4 on the count alone, and the
  winning cells each consulted the advisor twice where the control consulted it zero times —
  a behavioural difference between the models under identical tooling, not an asymmetry in
  the setup. Evidence: `.context/proofs/bl-321/` in the aidex workspace.

  **`mechanical` was measured the same way (BL-335, 2026-09-07).** An archived
  `tier: mechanical` phase was replayed nine times from its base commit — three runs each at
  `sonnet/low` (the prior cell), `fable/low` and `haiku` — and graded with the gate script as
  it actually shipped. `fable/low` held the gate 3/3 for the fewest tokens; `sonnet/low` held
  it 2/3 and `haiku` 0/3, every failure being the same defect (a `test_hint` rendered relative
  to the workspace where the phase's own sample output shows it relative to its repo). Three
  caveats travel with this row and it is weaker than `standard`'s: 2/3 vs 3/3 is Fisher
  p = 1.0, so the gate count carries nothing; the 7.7% token gap is mostly each model's own
  system-prompt floor, worth ~3% on the work itself (that explains the gap *between* models;
  the *level* of the floor is mostly tool and skill-catalog schema the agent definition
  controls — 14k with `tools: [Bash]` against 49k unrestricted on sonnet, measured
  2026-09-13, `references/claude-code-runtime/04-subagent-gotchas.md` in the aidex
  workspace); what is clean is that all three
  `fable/low` runs cost less than all three `sonnet/low` runs, complete separation at n=3,3
  (p = 0.05). Under Haiku 4.5 `haiku` carried no effort dimension (the loader dropped `effort:`,
  `.context/proofs/bl-335/` in the aidex workspace); Haiku 5.5 honours it on the subagent
  path (2026-10-07, `.context/research/2026-10-07-haiku-5-5-agent-eval/`), so a row may now
  be written as `haiku/<effort>`.

  **The `gate` row is half-measured and stays put.** Its verifier half was measured over the
  same nine graded worktrees used as a labelled set (BL-335): all three cells returned every
  verdict correctly and the work costs the same in each net of its floor, but `sonnet/low` was
  the only cell to emit a proof carrying a false exit code. Its arbiter half has no ground
  truth — it fires only on `K+1` gate exhaustion and its output is a STOP-vs-ASK judgment — so
  the row is not moved on evidence that reaches only one of its two roles.

  **`mechanical` runs with a restricted toolset (BL-406 E2, 2026-09-13).** The cell BL-335
  never ran — the same phase and gate with `tools: [Bash, Read, Edit, Write, Grep, Glob]`
  and no `Skill` catalog — was replayed twelve times: three each at `fable/low` unrestricted
  (control), `fable/low` restricted, `sonnet/low` restricted and `haiku` restricted. Restricted
  `fable/low` held the gate 3/3, same as the control, and every one of its runs cost less than
  every control run (147k-342k raw against 418k-667k; 80k-109k weighted against 134k-153k),
  because the prefix is paid on every call and the restricted prefix is a third of the size.
  The row therefore carries a toolset, and the toolset travels the only way the runtime
  allows: a registered agent definition with `tools:` (`workflow`'s
  `01-workflow-spec-conventions.md` §Tools column). The cheaper models did not get cheaper by
  restriction: `sonnet/low` (2/3) and `haiku` (1/3) took 3-6x the calls of `fable` for the
  same phase and re-read their prefix each time, ending above the unrestricted control in
  raw and weighted tokens; priced per model they are cheaper per run ($0.32-0.37 and
  $0.30-0.40 against $0.98-1.26 for the control and $0.69-0.87 for restricted `fable/low`),
  so the gate, not the cost, is what disqualifies them. Evidence: `.context/proofs/e2/` in
  the aidex workspace.
  **Cost is compared on the transcript, weighted,** never on the `<subagent_tokens>` figure
  of a task notification: that figure sums cache reads at face value, and both 2026-09-07
  sweeps compared it. Weighted cost per call is
  `input + 1.25·create_5m + 2·create_1h + 0.1·cache_read + 5·output`, and it ranks runs
  of the **same model only**: base prices differ 10x across models and Fable 5.1 bills cache
  reads at 0.025x, so a cross-model comparison is made in dollars from the per-model price
  table (2026-09-13). `proofs/subagent-floor/all-calls-usage.py` emits tokens, dollars
  and duration for a whole run, `first-call-usage.py` the floor.
- **`gate:`** — the phase's machine-checkable verification command (the test/type-check/build it must pass). A phase with no gate is not batch-eligible. In single-file plans the gate is the first fenced command of the phase's **Verify** block if not declared inline.
- **`phase-type: hitl-align | afk-impl`** — the execution mode:
  - **`afk-impl`** (default if omitted) — an implementation phase that can run unattended/batched: it has a machine gate and needs no human judgment mid-phase. **Only `afk-impl` phases are batch-eligible** as a `Workflow`.
  - **`hitl-align`** — a phase that requires human-in-the-loop alignment (defining scope, success criteria, or a design concept; see `plan` Step 0). It is **never** promoted into a Workflow — the executor runs it interactively. Defining a phase's own spec/gate is the judgment an agent grading its own questions gets wrong, so it stays human-gated.
- **`tests: unit | api | component | e2e | none`** — `afk-impl`-only: which test layer's acceptance test closes this phase (API or E2E, whichever describes what the phase promises; unit tests still run in parallel regardless). Write that one acceptance test up front and leave it red — see `plan` Step 3 and `plan-exec`'s batch gate. A list is allowed when more than one layer genuinely closes the phase. `none` requires a written reason: `tests: none  # reason: <why no acceptance test applies>`. `hitl-align` phases are exempt, same as the gate rule.

---

## Execution log (canonical journaling home)

Execution evidence — per-phase proofs, bifurcations taken under the do+document
autonomy policy, gate outputs, follow-up commits — lands in **one** append-only
section at the bottom of the plan (single-file) or of `00-index.md` (modular):

```markdown
## Execution log

- 2026-07-19 · Phase 1 green (`pytest …` 14 passed) · commit `abc1234`
- 2026-07-19 · Bifurcation: send helper raises instead of returning bool —
  pre-existing test reconciled (do+document) · cost if wrong: one caller to revert
```

Every `Bifurcation:` line carries `cost if wrong`; a review verdict overruled or
abandoned is logged as one. Close-out copies them all into the final summary
(`plan-exec/references/02-close-out.md` step 8b).

Do **not** scatter execution notes into header blockquotes, front-matter prose,
or per-task appendices: one carrier, because three drift apart.
Larger captures go to `.context/proofs/<slug>/` with a link. **Orient-time reads
may skip Execution log entries for completed phases**, except the newest one, which holds
the resume state (`checkpoint-conventions.md` § 4); the log is excluded from
the size budgets above.

---

## Session checkpoint

At end of each work session, update the Session Checkpoint pointer:

```markdown
## Session Checkpoint

**Status:** doing
**Phase:** 2 (Task 2.3 in progress)
**Updated:** 2026-05-14
**Blockers:** None
**Next:** finish Task 2.3, then Task 2.4
```

Also bump the front-matter `updated:` date and `current-phase:` integer. Task
checkboxes live in the phase checkpoints only.

---

## Validation checklist

### Index file (`00-index.md`)
- [ ] Front-matter has `title`, `status`, `created`, `updated`, `current-phase`
- [ ] Title, Goal, Design concept, Non-goals, Architecture sections
- [ ] Phases Overview table with links
- [ ] Session Checkpoint pointer (status/phase/next — no duplicate checkbox list)

### Phase files
- [ ] Phase title with number; link back to index
- [ ] **Goal** (one sentence) and **Acceptance** (≥1 machine-checkable behavior)
- [ ] Machine gate present (`gate:` or fenced command in Verify) for every `afk-impl` phase
- [ ] Tasks numbered `N.1`, `N.2`, … — each with Files + Spec
- [ ] Phase Checkpoint with task checkboxes at end

### Scoped plans (`mode: scoped`)
- [ ] Exactly one phase
- [ ] **Files:** enumerated and non-empty (the file contract)
- [ ] **Out of scope:** non-empty (one line — required in this mode)
- [ ] ≥1 machine-checkable acceptance criterion
- [ ] Necessity recheck run in both directions (file→criterion, criterion→file)

### Spec-shape checks
- [ ] Anchors are stable (symbol names / "after field X"), not bare line numbers
- [ ] Literal code appears only in Contract blocks or where the exact text is the spec
- [ ] Content passes the removal test; file within soft size budget (Execution log excluded)
- [ ] Discovered constraints/landmines recorded in the relevant task's Spec

---

## Related

- [`00-global.md`](00-global.md) — shared rules.
- [`audit-conventions.md`](audit-conventions.md) — when work begins as an audit finding.
- [`request-decision-conventions.md`](request-decision-conventions.md) — when a plan supersedes a request.
