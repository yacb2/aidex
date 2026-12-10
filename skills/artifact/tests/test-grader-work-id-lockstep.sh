#!/usr/bin/env bash
# test-grader-work-id-lockstep.sh — BL-967: the title-work-id contract (contract_defects.py
# check 16, BL-955) puts the work id at the head of the H1 (`<id> · <title>`), and the build
# composes it so. Rubric line 1 must say that prefix is not a defect, or the grader deducts it
# as a stray slug and orders a fix round the builder cannot carry out (dropping the id fails
# the contract). Layer: a lockstep of two texts (the grader is a model; its behaviour was
# measured by a paired re-grade, BL-967 Notes). Checked on the row of line 1 itself.
#
# Run with: bash skills/artifact/tests/test-grader-work-id-lockstep.sh

set -uo pipefail
# The owner's reply-url config must not leak into the pages this test builds.
export XDG_CONFIG_HOME=/nonexistent-aidex-test-config; unset AIDEX_REPLY_URL
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SKILL="$HERE/.."
failures=0
row="$(grep -E '^\| 1 \|' "$SKILL/references/05-visual-review.md")"
need() { # needle label
  grep -qF -- "$1" <<<"$row" || { printf 'FAIL: rubric line 1 lacks %s ("%s")\n' "$2" "$1"; failures=$((failures + 1)); }
}
need 'title-work-id' "the contract that mandates the prefix"
need 'never a defect' "the exemption"
need 'never a FIX' "the ban on ordering its removal"
need 'ronda N · ' "the round clause after the id (BL-974)"
grep -qF 'title-work-id' "$SKILL/scripts/dash/contract_defects.py" \
  || { echo "FAIL: contract_defects.py no longer defines title-work-id: update this test and the rubric"; failures=$((failures + 1)); }

[ "$failures" -eq 0 ] && echo "PASS: grader work-id lockstep" || { echo "FAILED: $failures"; exit 1; }
