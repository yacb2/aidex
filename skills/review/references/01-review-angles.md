# Review Angles — what to launch, and when it is worth launching

The angle catalog for `review`. Each angle is one finder agent with one job.
The skill body picks a subset from the measured target; this file is what it picks from.

> **These prompts are ours.** They deliberately do not vendor the built-in
> instruments' text — `review-scope-conventions.md` §3 forbids that, because those are
> undocumented internals pinned to a CLI version and would rot into a dead letter
> without anything noticing. What is reproduced here is the *shape* of the engine
> (independent finders, then one verifier per candidate), not its wording.

---

## Contents

- [The one thing that changes on a module scope](#the-one-thing-that-changes-on-a-module-scope)
- [Lenses and their angles](#lenses-and-their-angles)
- [The verify phase](#the-verify-phase)
- [Cost — the finder number is a floor, not an estimate of the run](#cost--the-finder-number-is-a-floor-not-an-estimate-of-the-run)
- [Angle accounting — three states, and only one of them is a broken promise](#angle-accounting--three-states-and-only-one-of-them-is-a-broken-promise)

## The one thing that changes on a module scope

The difference is about **what the boundary is**, not about age. The built-in
`/code-review` already treats pre-existing defects as in scope (*"bugs in unchanged lines
of a touched function are in scope"*); it is the optional `code-review` **plugin** and
`/security-review` that restrict to newly added lines.

A diff carries its own boundary: the hunks, plus — for the built-in — the enclosing
functions those hunks touch. A finder can be told "review the diff" and know when to
stop. **A module has no such boundary.** Nothing was touched, so nothing marks what is
in scope, and a finder with no instruction will either drift into the whole repository
or default to the diff habit and report nothing.

So this is not an inversion of the built-ins' rubric — it is the instruction that
replaces a boundary the built-ins get for free, and every finder here needs it:

> The target file set **is** the scope; there is no diff and nothing here was "just
> changed". Age is not evidence of correctness — a defect that has been there for two
> years counts. Do not follow calls outside the target file set except to establish
> whether something inside it is wrong. What is out of scope is anything a linter,
> type-checker, or compiler already catches, and anything whose only argument is style.

Getting this wrong in either direction fails: too narrow and the review reads the module
and reports nothing; too wide and it reviews the repository and never finishes.

---

## Lenses and their angles

Four lenses. A lens is what the user asks for; an angle is one finder.

### `correctness` — defects that produce wrong behavior

| Angle | Finder's job |
|---|---|
| `data-flow` | Trace values through the module: unvalidated inputs reaching a sink, values that can be `None`/`undefined` at a use site, type or unit confusion across a boundary |
| `edge-and-error` | Empty/boundary inputs, error paths that swallow or mask failure, partial-failure states (the batch that reports success having skipped rows) |
| `contract-across-callers` | A function's contract as written vs how every call site actually uses it — the mismatch is the bug, in whichever of the two is wrong |
| `state-and-concurrency` | Shared mutable state, ordering assumptions, re-entrancy, cache/hash keys that miss a field the value depends on |

Default: `data-flow`, `edge-and-error`, `contract-across-callers`. Add
`state-and-concurrency` when the target has shared state, background jobs, or caching.

### `simplify` — code that works but should not exist in this shape

| Angle | Finder's job |
|---|---|
| `dead-code` | Unreferenced functions, unreachable branches, flags that are never false, exports nobody imports. **Report, never delete** — the caller decides |
| `duplication-and-reuse` | The same logic in more than one place, and existing helpers the module reimplements |
| `altitude` | Abstractions built for one caller, indirection that adds no option, configurability nobody asked for |
| `convention-drift` | Where the module diverges from the pattern its own neighbors use |

Default: `dead-code`, `duplication-and-reuse`. Add `altitude` when the module has more
files than it has responsibilities; add `convention-drift` when it is new relative to
its siblings.

**What is *not* refactorable is a finding too.** A duplication kept because the two
copies drift on purpose, or an abstraction load-bearing for a caller outside the target,
must be reported as `keep` with the reason — otherwise the next review re-raises it, and
the third one refactors it wrongly.

### `security` — exploitable defects in the code

This lens reads code. It is **not** the `audit` security playbook, which is an
OWASP-categories × assets program audit needing a threat model, staging, and dependency
scan output. Different instrument, different question — see the Boundaries table.

| Angle | Finder's job |
|---|---|
| `injection-and-input` | SQL/command/template injection, unsafe deserialization, path traversal, XSS sinks |
| `authz-and-secrets` | Missing or wrong permission checks, IDOR, hardcoded credentials, secrets in logs, weak crypto usage. When a flag or field gates privilege, enumerate that model's write/serialization layer **independently** — every class or schema bound to the model — rather than by grepping the flag name — a serializer that never mentions the flag is exactly the one that exposes it. Check public signup first |

Every finding carries the path from input to sink and a `severity` — that path is the
evidence, and it is what the verify phase refutes against. Report what you find and let
the merge and verify phases rank it; do not suppress a candidate at the find stage for
being hard to argue. DoS and rate-limiting findings are reported like any other, with
the severity they warrant; the report's ranking is what keeps them below the
input-to-sink defects.

### `perf` — work the code does that it does not need to do

Also a code-reading lens, distinct from the `audit` perf playbook (Lighthouse,
RUM, APM, budgets against a running system). This one cannot measure; it can only read.

| Angle | Finder's job |
|---|---|
| `query-patterns` | N+1 access, queries inside loops, missing `select_related`/`prefetch_related`/joins, unbounded result sets |
| `hot-path-waste` | Repeated work that could be hoisted, re-render churn, allocation in loops, sync work on an async path |

**Every finding carries a magnitude estimate at this module's scale** — the loop bound,
the row count, the call frequency. That estimate is the evidence, and a finding that
cannot supply one ranks lowest rather than going unreported.

---

## The verify phase

**`02-find-merge-verify.md` §3 (item 3 there, "Step 3.3" in SKILL.md) owns the verifier's return shape** — the full field list, including
the severity that overrides the finder's and the reason a `PLAUSIBLE` must carry. Read it
there and author the prompt from it; this section holds only what the verdicts *mean* and
why the verifier is biased the way it is. Do not author a verifier prompt from this
section alone — the field list is not here.

One verifier per **merged** candidate — the merge runs first, in a barrier, because a
duplicate verified twice is paid for twice in the phase that dominates the run's cost.

What the three verdicts claim:

- `CONFIRMED` — it verified the failure path.
- `PLAUSIBLE` — real-looking, not verified. `02-find-merge-verify.md` §3 requires it to say which kind.
- `REFUTED` — it found the reason the code is actually fine. Dropped from the report.

Bias the verifier toward refuting: a module review has a far larger candidate surface
than a diff review, so the cost of a permissive verifier is a report nobody reads.

---

## Cost — the finder number is a floor, not an estimate of the run

> **This section owns the measurement.** SKILL.md Step 2 carries the ratio, because
> quoting it *is* the instruction there; the provenance, the n=1, and the caveat about
> which sizing rule it was taken under live here, and `resolve-review-target.sh` points
> here too. The 17x ratio has not been re-measured since 2026-08-10: the Q9 paragraph
> below re-measured the model/effort choice, not the ratio, so the ratio is unmeasured on
> current models. A re-measurement of it lands in this section, and the other two sites
> say so rather than carrying their own copy.

Finders: ~22k tokens per agent (measured in the plan-exec-as-workflow work, recorded in
`review-scope-conventions.md` §4, from 3 Sonnet finders and a Haiku verifier, before
Sonnet 5.5 and Opus 5.5). It is the fixed cost of starting an agent, not what a finder
spends: on the current models one finder run on one module created 61k to 77k new tokens,
about three times the floor, re-read roughly 280k cached and wrote roughly 15k (2026-11-10,
n=3 per cell; `fable/medium`, the pinned pair until 2026-12-22, cost 1.69 USD per run there and
0.97 USD per run in the seeded bench below; `opus/high`, the pair now, has no module figure). Knowable before the run, and the resolver prints it as
`finder_floor_ktokens_per_lens` so that the name itself says what it is. It follows
`finders_per_lens`, which comes from `source_loc` and can be raised with `--finders`.

**Verifiers dominate.** One per surviving candidate, count unknowable before the find
phase. Measured once — 2026-08-10, `register-item.sh`, 790 LOC, 3 lenses, 6 finders:
announced floor **132k**, actual spend **2.2M**, ~**17×**. n=1.

> **That floor was computed the old way** — on total LOC, before `source_loc` existed.
> The same target measures a different floor today, so reproduce the **ratio**, not the
> 132k. The ratio is the datum; the absolute number is an artifact of the sizing rule it
> was taken under.

**The model is the other half of the bill.** This skill is `model-policy: per-stage`:
each `Agent` call passes `effort` (finders `high`, verifiers `high`, never `xhigh` or
`max`); finders pass `model: opus` (measured below, 2026-12-22), verifiers pass
`model: sonnet` (measured below, 2026-10-18). Anthropic's guidance
for current models is that effort is the primary dial, and that at `xhigh`/`max` a model
starts its own review rounds and spawns reviewer subagents, which is why those two levels
are excluded. The measured 17x run (34 agents: 6 finders plus 28 verifiers, the 28 derived
by subtraction) predates this policy: it ran inherited at the session's tier, model not
recorded. The cost of a whole run on the current pair is unmeasured. On a module review model and
effort are the dominant term, which is why Step 2 has to name them beside the floor.

**Finder model and effort, measured 2026-12-22 (aidex_ws research
`2026-12-21-opus-sonnet-5-6-vs-suite-assumptions`, `03-eval-readout.md` § Review finders;
owner decision 2026-12-22).** The ten seeds of the 2026-11-10 bench below, three runs per
script, a seed counted only when the finding names its mechanism. Confirmed findings and total
cost are one run per script, every candidate checked by a `sonnet/high` verifier:

| Finder | Seeds found, of 30 | USD per run | Median s | Confirmed findings | Find and verify, USD |
|---|---|---|---|---|---|
| Opus 5.6 `high` | 28 | 0.68 | 99 | 20 | 3.92 |
| Fable 5.2 `medium` | 29 | 0.94 | 91 | 13 | 3.62 |
| Opus 5.6 `xhigh` | 29 | 1.11 | 186 | 21 | 5.01 |
| Opus 5.6 `medium` | 27 | 0.45 | 63 | 19 | 3.42 |
| Sonnet 5.6 `high` | 27 | 0.38 | 99 | 32 | 4.86 |

Finders moved from `fable/medium` to `opus/high`: one seed apart, more confirmed defects beyond
the seeds, 8% more in total. `xhigh` cost 28% more than `high` for one more seed. Limits: two
bash scripts, one finder per run against production's three angles, and the verifier confirmed
every candidate, so the extra findings may be minor ones.

**Finder model, measured 2026-11-10 — history, the 5.5 generation (aidex_ws research
`2026-11-10-fable-5-2-model-guide-vs-suite-assumptions`,
`09-review-finders-seeded-defect-bench.md`; owner decision 2026-11-11).** Ten defects seeded
one per test-proven line into two aidex bash scripts, three finder runs per model per script
at `medium`, scored blind against the answer key (30 seed-chances per model):

| Finder at `medium` | Seeds found, of 30 | USD per run |
|---|---|---|
| Fable 5.2 | 27 | 0.97 |
| Sonnet 5.5 | 23 | 0.15 |
| Opus 5.5 | 22 | 0.37 |

Finders were pinned to Fable then: Opus 5.5 found one seed fewer than Sonnet at more than
twice its price. A second,
independent measurement points the same way: as diff reviewer Fable caught 30 of 30 seeded
defects against Opus's 28 (2026-11-10). Limits: two scripts, one repository, bash only;
the Sonnet-Opus gap is one seed.

**Verifier model, measured 2026-10-18 (aidex_ws audit `2026-10-18-usage-retro-efficiency`,
`lever-C1-3-workflow-models.md`).** 20 verify prompts from five past find-merge-verify runs
(two repos, opus-5-5 by inheritance) were replayed tonight: opus twice, sonnet once, effort
`high`. Opus agreed with itself on 16/20. Sonnet agreed with the second opus run on 18/20,
and with the opus verdict on 14 of the 16 where both opus runs agreed; one of the two misses
refuted a low-severity dead-code finding, the other answered `unclear`. Sonnet's
disagreement sits inside opus's own run-to-run noise, at half the price per token. Inherited
opus verify was $483 of $1,861 Workflow spend in 2026-10-05..18. Limits: n=20; the code had
moved since some originals, so agreement is measured among tonight's replays, not against
the originals.

The cause is not waste, and the fix is not fewer verifiers. They did not opine: they stood
up sandboxes and reproduced the defects with real commands and exit codes, which is what
the refute-bias asks of them. The defect was in the *announcement* — a number that omits
the dominant term reads as a total. State the floor, call it a floor, and say what the one
measured run cost against it.

**Re-measured 2026-09-13 — historical, Sonnet 5 era: the `opus` and `fable` rows predate
Opus 5.5, Sonnet 5.5 and Fable 5.1, and no cell exists for them (Q9, aidex spike
`2026-09-13-supervised-cheap-subagents`,
`08-programme-design.md` § Q9, `proofs/prog/q9/`).** One correctness finder per run, three
default angles, on three real modules snapshotted before eleven labelled shipped defects
(nine tier-1), 45 runs blind-graded: every cell from `sonnet/low` to `opus/medium` found 1
of 135 label-chances. What every cell finds instead is the same cluster of real,
low-severity, unlabelled defects; opus is not more precise, only more voluminous. Per run:
`opus/medium` 4-7 findings at $1.0-3.5 and 4-13 min; `fable/low` 5-7 at $0.9-3.6 and 4-8
min; `sonnet/medium` restricted 3-5 at $0.5-1.3 and 6-11 min; `sonnet/low` 2-3 at $0.3-0.6
and 1.5-4 min. Restricting opus's tools changed nothing measurable. Two consequences the
policy above has to carry: reviewer money buys volume of minor findings, not recall of the
class that ships (fenced-code paths, selector chains, branch order), which usage finds and
the bugfix regression test closes; and a finder on `sonnet/medium` restricted returns the
same class at a third of the price. The skill's current policy (finders `opus/high`,
verifiers `sonnet/high`) is not one of the Q9 cells: Q9 is not
evidence for or against it. Limits: N=3 per cell, one
repository, one finder per run against production's 3 + verifier.

**The §4 figure does not transfer without this caveat.** That measurement is the *diff*
regime: hunks, a capped candidate count, Haiku verifiers. A module review has no such cap,
and the uncapped candidate surface is what moves the total.

## Angle accounting — three states, and only one of them is a broken promise

Where the finder count comes from is `resolve-review-target.sh`'s, and SKILL.md Step 1
narrates it — thresholds, the override and its clamp, and what an oversize target gets
instead of a wall. Do not restate any of that here; a second copy goes stale silently.
What the catalog owns is its own maximum of 4 angles, which is what the override clamps
against.

Angles beyond the finder count are cut in the order listed above. Report every angle
that produced no findings in exactly one of these:

| State | Means | Why it is reported this way |
|---|---|---|
| **not selected** | does not apply to this target | not a coverage gap — one clause |
| **dropped** | applies; the `finders_per_lens` cap cut it | a coverage gap, and recoverable by splitting the target — announced up front, so the user already knows |
| **fell** | launched, retried once, returned nothing | Step 2 announced it as covered. This is the only one that breaks a promise already made |

An unnamed drop is a review that claims coverage it did not have. A **fell** reported as a
drop is worse: it reads as a budget decision when it was a failure. The first live run lost
`data-flow` to a structured-output retry cap and the `correctness` lens finished with 1 of
2 angles — that is the case this table exists for.
