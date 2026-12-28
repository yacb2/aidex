#!/bin/sh
# UserPromptSubmit hook — surface context depth once per band. Never blocks.
#
# WHAT IT DOES NOT DO, deliberately: it does not decide whether to hand off, and
# it does not fire one. The retired durability Stop hook (2ca548a, 2026-08-03)
# ran a `claude -p` judge over exactly that class of call — "is this a legitimate
# place to stop?" — and measured 4 real blocks, 0 justified, 4 misfires, every one
# of them on a terminal the policy was supposed to allow. Counting tokens is
# arithmetic and cannot misfire; judging whether a thread is mid-hypothesis is the
# thing that did. So this hook counts, states the number, and stops there.
#
# It did not, until 2026-08-17. Bands 2 and 3 shipped telling the assistant who
# decides a handoff ("the decision is theirs", "do not hand off on your own").
# That is `skills/conventions/references/autonomy-conventions.md`'s question, and inside an unattended run the canon
# answers it the other way: the handoff is a mandated step, not the user's call.
# Measured over the armed population, band 3's wording came back as a near-verbatim
# translation in six real sessions; one of them declined to launch a remaining
# review gate in order to ask. Restating a rule this file does not own is what
# turned a counter into a stop, so the prescription is gone and the pointer stays.
#
# UserPromptSubmit rather than Stop for two reasons: it fires at the boundary
# where a handoff is cheapest (a new instruction is starting, not a thread being
# cut), and it can inform without blocking — Stop can only act by blocking, which
# is the retired hook's failure mode.
#
# Bands and their justification: .context/research/2026-11-12-depth-nudge-bands-raise.md
#   300k  warn    — information only, nothing to do yet
#   350k  advise  — the next natural boundary is the cheap place to hand off
#   400k  urgent  — deepest band
# Raised from 200k / 250k / 300k on 2026-11-12 (owner decision). The old bands came from
# .context/research/2026-08-13-session-token-threshold-handoff.md, an Opus 5 measurement:
# a 1.41x slowdown at 150-200k and half of input spend above 300k. Both bases are gone on
# Opus 5.5 and Fable 5.x (1.03x and 1.02x at 150-200k; 5.2% and 7.5% of input at 300k or
# deeper; BL-920, 2026-11-10), and cost does not push toward 200k either. Two checks ran
# for the raise: the observational readout shows no rise in failure signals from 100-200k
# to 200-300k on Opus 5.5 and Fable 5.1, and early-fact recall stays at 100% to about 600k
# on Opus 5.5 and Fable 5.2. WHAT THAT EVIDENCE DOES NOT SHOW: reasoning quality above
# 300k is unmeasured (the recall probe is saturated and the observational data above 300k
# is thin; Fable 5.2 has none there). 2026-11-10 (BL-920): band 3's message no longer says
# that over half of input spend sits above 300k or that the speed loss has plateaued; it
# states the depth and points to who makes the call.
#
# Fails open on every path: no jq, no transcript, malformed JSON -> silent exit 0.

INPUT=$(cat)

# A session that compacts instead of handing off turns this notice off in its launch settings.
[ "${AIDEX_DEPTH_NUDGE:-}" = off ] && exit 0

command -v jq >/dev/null 2>&1 || exit 0

TRANSCRIPT=$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null)
SESSION=$(printf '%s' "$INPUT" | jq -r '.session_id // .sessionId // empty' 2>/dev/null)
[ -n "$TRANSCRIPT" ] || exit 0
[ -f "$TRANSCRIPT" ] || exit 0

# Depth = max over iterations, NOT the top-level usage sum.
#
# Top-level usage SUMS the iterations of a multi-iteration turn: one observed turn
# reported cache_read 1,170,043 against a 1M window because its three iterations
# (584k / 588k / 585k) were added together. That figure is what was billed; it is
# not what occupied the window. Using it here would fire the 300k band at ~100k of
# real depth on any turn that iterated three times.
#
# Bounded to the last 400 lines so the cost does not grow with transcript size —
# these files reach hundreds of MB, and this runs on every prompt.
# Last REAL response, not last assistant entry. Claude Code appends an assistant
# entry on every API error (isApiErrorMessage true, model "<synthetic>", usage all
# zeros); while the user is throttled that is the last entry, and taking it read the
# depth as 0 during the minutes a handoff nudge matters most (BL-295). Lines are
# parsed one by one (fromjson?) so a last line still being written cannot discard
# the window. claude-statusline applies the same two filters; its CLAUDE.md requires
# both readers to agree on the depth.
DEPTH=$(tail -n 400 "$TRANSCRIPT" 2>/dev/null | jq -Rs -r '
  [ split("\n")[] | fromjson?
    | select(.type == "assistant")
    | .message.usage
    | select(. != null)
    | if ((.iterations // []) | length) > 0 then
        [ .iterations[]
          | (.cache_read_input_tokens // 0)
            + (.cache_creation_input_tokens // 0)
            + (.input_tokens // 0)
        ] | max
      else
        (.cache_read_input_tokens // 0)
          + (.cache_creation_input_tokens // 0)
          + (.input_tokens // 0)
      end
    | select(. > 0)
  ] | last // 0
' 2>/dev/null)

case "$DEPTH" in ''|*[!0-9]*) exit 0 ;; esac

if   [ "$DEPTH" -ge 400000 ]; then BAND=3
elif [ "$DEPTH" -ge 350000 ]; then BAND=2
elif [ "$DEPTH" -ge 300000 ]; then BAND=1
else exit 0
fi

# One notice per band per session. Without this it speaks on every prompt for the
# rest of the session, which is how a useful signal becomes noise that gets muted.
CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
# Trimmed of surrounding ASCII whitespace (never [:space:], which in a UTF-8 locale also
# matches U+00A0, unlike the Python hooks); a leading ~ or ~/ is the home directory (never
# ~user); anything still relative means the default, never a tree under the cwd.
WS=$(printf ' \t\n\r\v\f.'); WS=${WS%.}
CFG="${CFG#"${CFG%%[!$WS]*}"}"; CFG="${CFG%"${CFG##*[!$WS]}"}"
case "$CFG" in "~"|"~/"*) CFG="$HOME${CFG#\~}" ;; esac
case "$CFG" in /*) ;; *) CFG="$HOME/.claude" ;; esac
STATE_DIR="$CFG/tmp"
mkdir -p "$STATE_DIR" 2>/dev/null
# One marker per session would otherwise accumulate forever. Only runs on the
# turns that actually cross a band, so at most three times per session.
find "$STATE_DIR" -maxdepth 1 -name 'ctx-band-*' -mtime +7 -delete 2>/dev/null
STATE_FILE="$STATE_DIR/ctx-band-${SESSION:-unknown}"
LAST=0
[ -f "$STATE_FILE" ] && LAST=$(cat "$STATE_FILE" 2>/dev/null)
case "$LAST" in ''|*[!0-9]*) LAST=0 ;; esac
[ "$BAND" -le "$LAST" ] && exit 0
printf '%s' "$BAND" > "$STATE_FILE"

DEPTH_K=$((DEPTH / 1000))

case "$BAND" in
  1) MSG="Context depth is now ~${DEPTH_K}k tokens. Nothing to do yet — but if the current thread is close to a natural boundary, that is the cheap moment to hand off." ;;
  2) MSG="Context depth is now ~${DEPTH_K}k tokens. The next natural boundary (end of a phase, after a commit) is the cheap place to hand off. Who makes that call is already governed by skills/conventions/references/autonomy-conventions.md and the session-handoff skill; this hook reports the number and nothing else." ;;
  3) MSG="Context depth is now ~${DEPTH_K}k tokens, the deepest band this hook reports. Who makes that call is already governed by skills/conventions/references/autonomy-conventions.md and the session-handoff skill; this hook reports the number and nothing else." ;;
esac

jq -n --arg m "$MSG" '{
  hookSpecificOutput: {
    hookEventName: "UserPromptSubmit",
    additionalContext: $m
  }
}'
exit 0
