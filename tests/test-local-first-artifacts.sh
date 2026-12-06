#!/usr/bin/env bash
# test-local-first-artifacts.sh — verifies the local-first artifact flow
# contract: the on-demand canon carries all 4 numbered behaviors and the routing
# gates, and dash-conventions carries the sibling-report GENERATED clause.
#
# Run with: bash tests/test-local-first-artifacts.sh

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }

# Plugin migration 2026-09-12: the always-on `artifacts-local-first` rule retired (a
# plugin ships no rules). Every assertion below that was about the CONTRACT now reads the
# canon; the ones that only checked the summary mirrored the canon are deleted, since
# there is no summary left to mirror. RULE_FILE and CANON_FILE are the same file now,
# so the gate assertions below run twice; that is harmless and kept for readability.
RULE_FILE="$REPO_ROOT/skills/artifact/references/02-local-first-artifacts.md"

# Drift repair 2026-07-24: two assertions here grepped for prose wording that
# abc28cd removed from the rule while keeping both behaviors, so the guards went
# dead one day after they were written. Assertions that must survive a rewrite of
# the rule's prose now anchor on a MECHANISM (a script path, a skill name) rather
# than a sentence, and prose checks run against a whitespace-flattened copy so a
# re-wrap cannot split a phrase across lines and silently fail the match.
RULE_FLAT=""
[ -f "$RULE_FILE" ] && RULE_FLAT="$(tr '\n' ' ' < "$RULE_FILE" | tr -s ' ')"

# Relocation 2026-08-05 (RA-ART-1): a rule-ablation audit measured this rule at 3.3%
# of field sessions for 655 always-on words — the highest waste in the set. The
# procedure moved to an on-demand canon and the always-on rule kept only what cannot
# be recovered later: the request-shape ROUTING and the two GATES.
#
# So the contract is now a PAIR, and this test asserts the split rather than the old
# monolith: gates stay resident, procedure lives in the canon, and — the failure mode
# relocation introduces — the rule's pointer must resolve to a file that exists.
# A dangling pointer is silent: the stub still says "read this", and nothing errors.
CANON_FILE="$REPO_ROOT/skills/artifact/references/02-local-first-artifacts.md"
# Same for the canon. Any assertion on a MULTI-WORD phrase must read the flattened
# copy: markdown rewraps, and a line-based grep then reports a missing rule that is
# right there. That false negative fired twice on 2026-08-06 (here and in
# test_publish_policy_lockstep.sh). Single-token greps cannot straddle a newline and
# are left alone.
[ -f "$CANON_FILE" ] && CANON_FLAT="$(tr '\n' ' ' < "$CANON_FILE" | tr -s ' ')"
# The hand-written-HTML procedure moved out of 02 into route-b.md when 02 was split under the
# size ceiling; the assertions about that procedure read it there.
ROUTE_B_FILE="$REPO_ROOT/skills/artifact/references/route-b.md"
ROUTE_B_FLAT="$(tr '\n' ' ' < "$ROUTE_B_FILE" | tr -s ' ')"

# BL-955: the per-turn guard refuses a second open-page.sh in one turn, so the quality loop
# must keep telling the owner to reload after round 1's open, and say who re-runs the script.
SKILL_FLAT="$(tr '\n' ' ' < "$REPO_ROOT/skills/artifact/SKILL.md" | tr -s ' ')"
if ! grep -qF "open-page.sh" <<<"$SKILL_FLAT" || ! grep -qF "fixes continue and they should reload" <<<"$SKILL_FLAT"; then
  fail "artifact SKILL.md step 3 lost the open-page.sh call or the 'fixes continue and they should reload' instruction"
fi
# ...and no doc promises an in-turn reload: each one that names open-page.sh says the
# second call in the same turn is refused.
for doc in "$REPO_ROOT/skills/artifact/SKILL.md" "$ROUTE_B_FILE" "$REPO_ROOT/skills/artifact/references/02-local-first-artifacts.md"; do
  flat="$(tr '\n' ' ' < "$doc" | tr -s ' ')"
  if ! grep -qF "a second call in the same turn is refused" <<<"$flat"; then
    fail "$(basename "$doc") names open-page.sh without saying a second call in the same turn is refused"
  fi
done

# --- Task 6.1a: the always-on rule keeps routing + both gates + the pointer ---
if [ ! -f "$RULE_FILE" ]; then
  fail "rule file not found ($RULE_FILE)"
else
  if ! grep -qi "publish.*only\|never publish" <<<"$RULE_FLAT"; then
    fail "canon missing gate 2 (publish gated on an explicit ask)"
  fi
  if ! grep -qi "D-04" "$RULE_FILE"; then
    fail "rule missing English-content (D-04) clause"
  fi
  # (deleted 2026-09-12) the "the always-on rule points at the on-demand canon, and the
  # pointer resolves" pair only checked the summary->canon link. The summary is gone.
fi

# --- Task 6.1b: the on-demand canon carries the procedure ---
if [ ! -f "$CANON_FILE" ]; then
  fail "on-demand canon not found ($CANON_FILE)"
else
  # behavior 1 — the artifact stands alone offline. Anchored on the script that
  # deterministically enforces it plus the prohibition it checks, not on a phrase.
  if ! grep -q "check-artifact.sh" "$ROUTE_B_FILE"; then
    fail "canon missing behavior 1 (self-containment enforced via check-artifact.sh)"
  fi
  if ! grep -qF "no external CSS/JS/fonts/images" <<<"$ROUTE_B_FLAT"; then
    fail "canon missing behavior 1 (external-asset prohibition)"
  fi
  if ! grep -q "sibling" "$CANON_FILE"; then
    fail "canon missing behavior 2 (sibling placement)"
  fi
  if ! grep -q "open-page.sh" <<<"$ROUTE_B_FLAT"; then
    fail "canon missing behavior 3 (open locally)"
  fi
  if ! grep -q "<slug>-report.html" "$ROUTE_B_FILE"; then
    fail "canon missing sibling naming convention (<slug>-report.html)"
  fi
  if ! grep -q "wrap-report.sh" "$CANON_FILE"; then
    fail "canon missing the document-envelope step (wrap-report.sh)"
  fi
fi

if [ -f "$RULE_FILE" ]; then
  # Regression (field, 2026-07-23): an ad-hoc "HTML offline" ask was hand-rolled
  # without design guidance after artifact declined — loading artifact-design
  # must be an explicit numbered step, and dash must route instead of just decline.
  # The design-guidance step must be named AND ordered before markup is written.
  # Two anchors: the skill name (a mechanism) and the ordering constraint, matched
  # against the flattened copy so the rule's line wrapping is irrelevant.
  if ! grep -q "artifact-design" "$RULE_FILE"; then
    fail "rule does not name the artifact-design skill"
  fi
  if ! printf '%s' "$RULE_FLAT" | grep >/dev/null -iE 'before writing any page markup|load design guidance first'; then
    fail "rule missing mandatory load-design-guidance-BEFORE-markup ordering"
  fi
  if ! grep -qi "hand-roll" "$ROUTE_B_FILE"; then
    fail "rule missing no-hand-rolled-page clause"
  fi
  # Single-artifact-interface doctrine (ADR 2026-07-23): routing board-shaped asks
  # to dash's renderer is the ROUTE decision, so it stays in the always-on rule.
  if ! grep -q "render.sh" "$RULE_FILE"; then
    fail "rule missing board routing to dash render.sh"
  fi
fi

# The anchor-less fallback and the per-project style profile are procedure, so they
# moved with it (RA-ART-1). They are still mandatory — only their home changed.
if [ -f "$CANON_FILE" ]; then
  if ! grep -q ".context/reports/" "$ROUTE_B_FILE"; then
    fail "canon missing anchor-less fallback (.context/reports/)"
  fi
  if ! grep -q "profiles/artifact.md" "$CANON_FILE"; then
    fail "canon missing project style-profile step"
  fi
fi

if [ ! -f "$REPO_ROOT/skills/artifact/assets/templates/artifact.md.template" ]; then
  fail "artifact.md.template missing in artifact assets"
fi
# Plugin migration 2026-09-12: the skill is no longer deployed user-invocable-only —
# its own `description:` is the natural-language entry for every artifact ask, so the
# scope note was removed. What must survive is that the description still carries the
# ad-hoc artifact shapes, not only the board render.
if ! grep -qE "^description:.*artifact" "$REPO_ROOT/skills/artifact/SKILL.md"; then
  fail "artifact SKILL.md description no longer names the artifact shape"
fi
# Regression (LOOP-012 round 1, 2026-10-09): two prompts that asked to change an existing
# `.context/**.html` page never loaded the skill, so the spec route was bypassed (built
# HTML hand-edited) and the HTML route skipped the re-wrap. The description named only
# creating pages. Only the clause before `Not for:` counts: a Not-for mention is no trigger.
ART_DESC_POSITIVE="$(sed -n 's/^description:[[:space:]]*//p' "$REPO_ROOT/skills/artifact/SKILL.md" | sed 's/Not for:.*//')"
if ! grep -qiE '(chang|edit|updat)[a-z]* [a-z ]{0,20}existing [a-z ]{0,12}page' <<<"$ART_DESC_POSITIVE"; then
  fail "artifact SKILL.md description names no change/edit to an existing artifact page"
fi
# Regression (LOOP-012 campaign 2, F15, 2026-10-11): "the table of `.context/reports/X.html`
# overflows on mobile, fix it" loaded /aidex:ui-contract (whose description fires on "the
# form overflows on mobile"), so the kit's probe/check/wrap never ran and the fix went
# unverified. Artifact must claim a visual complaint about an existing page, and
# ui-contract's Not-for (only that tail: its positive clause says "overflows" too) must
# send a `.context/` page with a visual defect to /aidex:artifact.
if ! grep -qiE '(overflow|visual|looks wrong)' <<<"$ART_DESC_POSITIVE"; then
  fail "artifact SKILL.md description claims no visual complaint about an existing artifact page"
fi
UIC_NOT_FOR="$(sed -n 's/^description:[[:space:]]*//p' "$REPO_ROOT/skills/ui-contract/SKILL.md" | sed -n 's/.*Not for://p')"
if ! grep -qiE '\.context/[^;]*(overflow|visual|looks wrong)[^;]*/aidex:artifact' <<<"$UIC_NOT_FOR"; then
  fail "ui-contract SKILL.md Not-for does not send a visual defect on a .context/ page to /aidex:artifact"
fi

# Regression (LOOP-012 campaign 2, F16, 2026-10-11): "show me the flow" was answered with a
# table in 1 of 3 runs; the canon only said which block draws a flow, not that a flow
# request needs a figure. The block-choosing section of SKILL.md must carry that rule.
ART_SKILL_FLAT="$(tr '\n' ' ' < "$REPO_ROOT/skills/artifact/SKILL.md" | tr -s ' ')"
if ! grep -qiE 'asks to show a flow.{0,160}carries a diagram.{0,40}not only a table' <<<"$ART_SKILL_FLAT"; then
  fail "artifact SKILL.md does not require a diagram when the request asks to show a flow/sequence/structure"
fi

if ! grep -qi "artifact-design" "$REPO_ROOT/skills/artifact/SKILL.md"; then
  fail "artifact SKILL.md does not route declined ad-hoc asks to artifact-design"
fi

# (deleted 2026-09-12) the two install.sh rule-shipping assertions: a plugin ships no
# rules/ folder at all, so there is nothing for install.sh to glob or symlink.

# --- Task 6.2: dash-conventions carries the sibling-report GENERATED clause ---
DASH_CONV="$REPO_ROOT/skills/artifact/references/01-dash-conventions.md"
if [ ! -f "$DASH_CONV" ]; then
  fail "dash-conventions.md not found ($DASH_CONV)"
else
  if ! grep -q "sibling report" "$DASH_CONV"; then
    fail "dash-conventions.md missing sibling-report clause"
  fi
  if ! grep -q "02-local-first-artifacts.md" "$DASH_CONV"; then
    fail "dash-conventions.md does not reference 02-local-first-artifacts.md"
  fi
fi

DASH_SKILL="$REPO_ROOT/skills/artifact/SKILL.md"
if [ ! -f "$DASH_SKILL" ]; then
  fail "artifact SKILL.md not found ($DASH_SKILL)"
else
  if ! grep -q "02-local-first-artifacts.md" "$DASH_SKILL"; then
    fail "artifact SKILL.md does not mention 02-local-first-artifacts.md"
  fi
fi

if [ "$failures" -eq 0 ]; then
  echo "OK"
  exit 0
else
  echo "$failures failure(s)"
  exit 1
fi
