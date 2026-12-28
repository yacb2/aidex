# Shipped hooks

The wired hooks are listed in `hooks.json`. The retired router and durability hooks (and their README) live in `docs/retired/hooks/`.

**Config dir.** Every hook keeps its state under the session's config dir, `${CLAUDE_CONFIG_DIR:-~/.claude}`:
surrounding ASCII whitespace (space, tab, newline, CR, VT, FF) is trimmed, a leading `~` or `~/` is the home directory, and a relative value falls
back to `~/.claude` (never a tree under the cwd). `~user` is not supported and falls back to `~/.claude`
too, in the Python hooks as in the shell ones. Only an absolute (or `~`) value is supported: Claude Code resolves a relative one against
several folders, so with a relative value the gate below guards only `~/.claude`. `memory-save-gate.sh` guards the memory of both that dir and `~/.claude`, under any spelling that
resolves to them through a symlink (`/tmp/x` and `/private/tmp/x` alike), and logs to the config
dir's `aidex/memory-gate.jsonl`; its sunset review counts every config dir's `aidex/memory-gate.jsonl`
(`~/.claude` and `~/.claude-work` alike).

The skill scripts resolve the same way (BL-893): `doctor.sh`, `check-skill-overrides.py`, the
testing census, the audit miners and usage-retro default to the config dir, and the backlog id
scripts scan the project memory under both it and `~/.claude`. The post-commit harvester's
fallback globs `~/.claude*/plugins/cache`, since a git hook has no config dir to read; a repo
wired before that picks the glob up when `install-commit-hook.sh` is run again, which replaces
the aidex block in place (through a symlink, into its target); a block with no end marker or a
CRLF hook is refused and left as it is.
Three sites keep `~/.claude` on purpose, because an env value must not move a trust anchor:
`ready-when-allow.txt` (`skills/backlog/scripts/sweep-eligible.py`, `approve-ready-when.sh`) and
`census-trust` (`skills/reference/scripts/docs-census.py`, which takes `AIDEX_CENSUS_TRUST`).

## context-depth-nudge.sh — context-depth band notice (UserPromptSubmit)

> **Live for every plugin user.** `hooks.json` wires this script under
> `UserPromptSubmit` (`${CLAUDE_PLUGIN_ROOT}/hooks/context-depth-nudge.sh`), so installing
> the plugin activates it with nothing to register. The pre-plugin
> opt-in path (a copy into `~/.claude/hooks/` plus a hand-written settings.json entry)
> is retired (see `docs/retired/`). The thresholds below were tuned on one person's
> corpus; they report a number and decide nothing.

Surfaces how deep the session's context has grown, once per band, as one line of
`hookSpecificOutput.additionalContext`. Bands: **300k** warn, **350k** advise,
**400k** urgent. Silent below 300k and silent on every later prompt in a band it
already announced. Never blocks; any failure (no jq, missing/malformed transcript,
malformed payload) exits 0 with no output.

**Turn it off for one session** with `AIDEX_DEPTH_NUDGE=off` in the `env` of the settings file
that session starts with (`claude --settings <file>`): for sessions that let Claude Code
compact them instead of handing off. Any other value leaves it on. A `claude` process started
from inside that session inherits the switch, unless its own environment overrides it.

**Where the numbers come from (2026-11-12 decision).** The owner raised the bands from
200k / 250k / 300k to 300k / 350k / 400k. Evidence
(`.context/research/2026-11-12-depth-nudge-bands-raise.md`, from the claude-session-handoff
research 2026-11-12-handoff-context-quality): the 200k bases (cost, the 1.41x slowdown) are gone on
Opus 5.5 and Fable 5.x; failure signals do not rise from 100-200k to 200-300k; early-fact recall
is 100% to about 600k on Opus 5.5 and Fable 5.2. Not shown: reasoning quality above 300k is
unmeasured. The paragraphs below are the history of the earlier 200k / 250k / 300k bands.

Measured over 674 Opus 5 sessions / 86,800 turns
(`.context/research/2026-08-13-session-token-threshold-handoff.md`): 87.9% of all
input tokens are spent at depth >=150k; a within-session paired test puts turns at
150-200k at 1.41x the seconds-per-output-token of the same session below 100k,
rising to 1.73x at 400-600k; and a counterfactual replay puts the marginal knee
(tokens saved per additional handoff) between 200k and 250k depending on how
expensive re-entry is assumed to be. 150k was rejected — worst marginal return of
the candidates.

These are Opus 5 measurements (2026-08-13). The re-derivation of 2026-11-10 did not
find them on Opus 5.5 or Fable 5.1: 1.03x and 1.02x at 150-200k, and 5.2% and 7.5% of
input tokens at 300k or deeper. The bands were kept unchanged on 2026-11-10 pending a re-derivation
that includes Fable 5.2 (raised on 2026-11-12, above), and the message no longer states a slowdown figure. 2026-11-10 (BL-920): band 3 no
longer says that over half of input spend sits above 300k or that the speed loss has
plateaued; it states the depth and points to who makes the call.

**Why it counts but does not decide.** It does not judge whether to hand off and
does not fire one. The retired durability Stop hook (`2ca548a`) ran a `claude -p`
judge over exactly that call and measured 4 real blocks, 0 justified, 4 misfires,
all on terminals the policy was supposed to allow. Counting tokens is arithmetic
and cannot misfire; judging whether a thread is mid-hypothesis is what did.
`UserPromptSubmit` rather than `Stop` for the same reason — `Stop` can only act by
blocking, the retired failure mode — and because a prompt boundary is where a
handoff is cheapest anyway.

**Depth is `max` over `usage.iterations`, not the top-level sum.** Top-level
`usage` *adds* the iterations of a multi-iteration turn: one observed turn reported
`cache_read_input_tokens: 1,170,043` against a 1M window because its three
iterations (584k/588k/585k) were summed. That figure is what was billed, not what
occupied the window; using it would fire the 300k band at ~100k of real depth on
any turn that iterated three times. Reads the last 400 lines only, so cost does not
grow with transcript size.

**Registration:** none to do; `hooks.json` carries it. It pairs well with a statusline
that colours on absolute depth rather than percent-of-window — on a 1M model, 400k
reads as 40% and colours green under a percentage scheme.

> **If you build that statusline, do not use `context_window.total_input_tokens`.**
> It carries the same iteration-summing inflation as the transcript's top-level
> `usage`. Observed 2026-08-13: Claude Code reported 394,807 while the window held
> 198,928 — a 1.98x overstatement that read as red on a green session. The visible
> symptom is a number that *drops*: across 96 consecutive turns in that session,
> real occupancy never fell once, while the reported figure fell 5 times, each time
> a multi-iteration turn was followed by a single-pass one. Compute depth from
> `transcript_path` with the same `max`-over-iterations rule this hook uses, and
> fall back to `context_window` only when no transcript is available.

**Tests:** `python3 test-context-depth-nudge.py` — 87 checks, self-contained
(synthetic transcripts, no dependency on real ones). Covers exact band boundaries,
the max-over-iterations rule, post-compaction depth drops, once-per-band gating
with escalation, six fail-open paths, and the non-blocking output shape.

### Sunset criterion (falsifiable — retire if it fails)

Handoffs already fire at a median depth of 337k on Opus 5, but that depth is not a
choice: trigger depth tracks session *peak* depth at ~1.0x, so no depth-based
trigger is operating today at all. There is therefore no evidence a depth cue will
change timing. Review was due **2026-09-03** and was read out on **2026-09-07**: verdict KEEP (trigger p50 fell from 365k to 293k), the ratio clause retired as invalid, the control replaced by the unconditioned all-session depth distribution frozen that day; the next read is BL-834. The hook stayed wired (`hooks.json`, since the plugin manifest of 2026-09-12). **Outcome of the 2026-11-10 re-derivation (BL-920):** the slowdown at 150-200k is 1.03x on Opus 5.5 (4,460 sessions) and 1.02x on Fable 5.1 (402), against 1.43x on Opus 5; input at 300k or deeper is 5.2% and 7.5% of spend, against 50%. Both latency and spend claims were removed from the messages (v1.40.6, v1.40.7). The bands themselves were kept unchanged on 2026-11-10 (Fable 5.2 had 7 sessions) and raised to 300k / 350k / 400k on 2026-11-12, after the 2026-09-07 baseline. The original criterion, superseded as above:

> Re-run the predecessor->successor trigger query over Opus 5 sessions started
> after 2026-08-13. **Keep** if the median trigger depth falls below 300k *and*
> below that window's median session peak — the second clause is the real test,
> since merely dropping alongside peak would prove nothing. **Retire** if the
> median trigger still tracks peak within +/-10%, or if the nudge fires more than
> 3x in a median session (noise, not signal).

## references-root-gate.sh — no dated file at `.context/references/` root (PreToolUse/Write)

Denies a `Write` of a dated file (`YYYY-MM-DD-*`) directly under a project's
`.context/references/`. That folder is evergreen by name; a dated write-up there is
research's spike shape in the wrong folder, and until 2026-09-21 nothing refused it — the
ISO name passed `validate.py` and no skill runs when a session writes a finding by hand
(17 such files in one workspace in six days). The deny reason carries the routing of
`00-global.md` §8.1, so the block names the right home. `validate.py` rule
`reference-dated-file` is the same check after the fact, for files that arrive by `mv`.

Write only (an Edit never creates a file), path match only, fail-open on any error.
Sunset review 2026-12-21, criterion in the script header.

**Tests:** `python3 test-references-root-gate.py` — 12 checks.

## generated-html-edit-gate.sh — a spec-built page is edited through its spec (PreToolUse/Write, Edit, MultiEdit)

Denies a `Write`, `Edit` or `MultiEdit` of an existing `.html` file whose line 1 is the
`spec_build.py` marker (`<!-- GENERATED from <spec> by /aidex:artifact spec_build.py ... -->`).
The reason names the spec (resolved against the page's directory) and says to edit it and
rebuild with `spec_build.py`. LOOP-012 F10: a Read of a built page shows plain HTML and an
edit request hand-edited the build output, lost at the next rebuild. A new file, an HTML
without the marker, a board's `GENERATED <timestamp>` header, a non-HTML file and any error
pass silently, and so does a marker whose spec no longer exists (the rebuild is impossible). The
`.aidex-artifact-prev/` baseline copy names the same spec as its page. Edit tools only: `sed` or
`python` through Bash is not covered. Sunset review 2026-12-21: a deny is justified when the session
then edits the spec and rebuilds, not when it switches to a Bash rewrite.

**Tests:** `python3 test-generated-html-edit-gate.py` — 17 checks.

## first-test-write-gate.sh — the first new test file waits for the testing core (PreToolUse/Write, Bash)

Denies the first `Write` — or `Bash` command — that creates a test file that does not exist yet, once per
`(session_id, agent_id or "main")`; the retry, and every later new test in that context,
goes through. The reason points to `/aidex:testing` and asks for its questions to be
answered before writing again; it never restates them (`skills/testing/tests/test-single-source.sh`).
It starts with the literal `aidex:testing`, which is how a reader of a transcript
recognizes the gate. `skills/testing/scripts/census.py` does **not** count the deny as
"core in context": the reason is only a pointer, so counting it would measure "the hook
fired"; the Skill load or Read it leads to is what counts. Measured shape: the 2026-09-25 probe denied 6/6,
changed the first landed file 6/6, cost one extra Write each.

Test paths: `test_*.py`, `*_test.py`, `*.{spec,test}.{ts,tsx,js,jsx,mjs,cjs}`,
`test-*.sh`, any `*.sh` under a `tests/` dir — census.py's `TEST_RE`, imported. A Bash
command's written paths come from census.py's `bash_writes`: unquoted `>`/`>>` targets
(heredocs included; a quoted `'>'` or a `# comment` is not a redirect), `tee`, `touch`, and
`open(p, 'w'|'a'|'x')` / `Path(p).write_text(` inside `python -` heredocs and `python -c`
(a literal, or a name resolved against the assignment in effect). Relative paths follow
`cd`/`pushd`/`popd` and `( )` subshells from the event's `cwd` — subagents open nearly every
command with `cd /abs && ...` — and `$VAR`s assigned earlier in the command are substituted;
a path still holding a `$` is unknown and is never denied (the census still counts it).
`cp`/`mv` are not writes: they copy or move a test, they do not author one. The
2026-09-25 eval wrote its first test through Bash in 4 of 12 runs. `sed -i`, test runs,
reads and anything unparseable pass.
Edit/MultiEdit, a write over an existing file and non-test paths pass and write no state.
So does a throwaway probe outside a repo (BL-909): a path whose real path is under `/tmp` or
`/private/tmp`, or has a segment named `scratchpad`; the census still counts it.
Main is keyed by the ABSENT `agent_id` (what main sends); a present value, even `""`, is
keyed as itself. No `session_id`: allow, no state. State:
`${CLAUDE_CONFIG_DIR:-~/.claude}/aidex/first-test-write/<session>.tsv`, checked and appended under `flock`, so
parallel Writes from one context get exactly one deny. Fail-open on any error.

**Tests:** `python3 test-first-test-write-gate.py` — 146 checks, including the pattern
table and the Bash command table (with the eval's verbatim commands, in
`test-first-test-write-gate.eval-commands.json`) run through census.py too.

## artifact-open-once.sh — one open per page per user turn, the build lock, and the kit gate (PreToolUse/Bash)

Four rules, all deterministic. The hook's own header carries the full reasoning; this
is the map.

0. **Pages and links through open-page.sh** (2026-12-13, checked first). Bare `open`
   (any path spelling, any flag but `-R -t -e -f -h`) or `tatami open` of an http(s) URL
   or a local `.html`/`.htm` lands in whichever Edge profile was last active, so it is
   refused with the exact `open-page.sh` command (a local page by its absolute path), which
   picks this account's profile. Subagents too, `--args` included; images, PDFs, folders,
   other schemes, and `open` inside quotes or a heredoc body pass. A call that fails
   (PostToolUseFailure: `open-page.sh` exit 3 = not opened to protect the profile) drops what
   its PreToolUse recorded, so the retry is not a repeat and Stop does not count it.
   A failed `check_page.py <page>` (not open, or open but old; BL-1032) drops the page's
   records too, so the `open-page.sh` that repairs it is allowed in the same turn.

1. **Once per user turn** (BL-294, 2026-09-01). A path already `open`ed since the last
   thing the user said is refused. Per turn and never per session, because a
   consultation page is contractually re-wrapped and re-opened every time the reader
   answers; blocking that loop would train the override into a habit. One exception:
   `open-page.sh` of a page rebuilt since its last open this turn is a reload and is
   allowed (the page is opened before the grader, so fix rounds rebuild it afterwards);
   plain `open`, a reload with no rebuild and a rebuild chained in one command stay refused.
2. **Not while an agent is still building it** (2026-09-20). A page with a fresh
   `<dir>/.aidex-artifact-prev/<page>.building` beside it is refused, with the message
   that only the agent's hand-back ends a build. The lock is written by
   `wrap-report.sh --building` on every wrap of a delegated build and removed by
   `wrap-report.sh --done --out <page>`; a lock older than **20 minutes** is stale, so
   the open goes through and the hook says the build never ended.

3. **Not outside the kit** (2026-10-06, LOOP-008). An `open` of an existing `.html`
   under `/.context/reports/`, `/.context/artifacts/` or `/_tmp/ui-contract/` that lacks
   `<meta name="artifact-kit"` (same recognizer as `check_artifact.py` KIT_STAMP) is
   refused, naming the `/aidex:artifact` spec route and `::: gallery rows=`. Applies to
   subagents too; `open -R/-t/-e`, other folders (communications, proofs, skills), URLs
   and non-html pass. Since rule 0, rules 1-3 see a page only through `open-page.sh` or
   a non-view `open` flag.

The second rule exists because a delegated artifact agent writes its final `--out`
path two or three times mid-run (16 of 37 runs), and an intermediate wrap can PASS
`check-artifact.sh` — so neither "the file changed" nor "the gate is green" means the
agent finished. The incident is
`.context/research/2026-09-20-artifact-seen-before-the-agent-finishes.md`: the page
was opened 1 min 41 s before the hand-back, on a state the agent then changed.

**Why the lock is per page and not per pending agent.** The obvious guard — refuse
`open` while any async agent has not handed back — was replayed over every main session
since 2026-09-14 and blocked **18 of 26** real opens, nearly all of them pages no
pending agent was touching. That is the retired durability hook's failure shape. A file
beside the page has no opinion about the transcript.

**What a path has to look like to be seen.** Targets are resolved from the command
text, so three spellings of one page all count as that page: the bare path, a
`file://` URL (`localhost` host tolerated, tried both raw and percent-decoded) and
a `#fragment`. The literal spelling is always tried first, so a filename that really
contains a `#` or a `%20` is still tracked as itself. **Unguarded, on purpose:
a relative path after a `cd`** (`cd /dir && open page.html`) resolves against the
session's working directory, not the `cd` target, so it may miss the page entirely.
Tracking `cd` across command segments would mean interpreting the shell — variables,
`cd -`, subshells — and a friction guard that guesses wrong in that direction blocks
the wrong file. Pass an absolute path, which every documented flow already does
(`wrap-report.sh` prints one).

**One JSON object per invocation**, always. A stale-lock notice rides on whatever the
hook decides as `systemMessage`; it is never an answer of its own. Printing it
separately and falling through wrote two objects on stdout, which parse as neither —
and the verdict in the second one was lost.

**Tests:** `python3 test-artifact-open-once.py` — 404 checks, self-contained. The refusal
cells are the cheap half; the allow cells are the point (consultation loop, a different
page, a URL, a non-`open` command, a stale lock, and five fail-open paths). The
producing half of the lock is `skills/artifact/tests/test-build-lock.sh`.

## subagent-poll-guard.py — no sleep-polling loops inside subagents (PreToolUse/Bash)

Wired in `hooks.json` on the `Bash` matcher. When the payload carries `agent_id` (the call
comes from a subagent), the hook splits the command into words and separators with one linear
regex (quotes and comments kept apart) and walks the tokens, tracking command position and
loop depth. It answers `permissionDecision: deny` when `sleep` (also `/bin/sleep`, or behind
`timeout`, `nice`, `env` and similar wrappers) runs in command position inside a `for`, `while`
or `until` body or a `while`/`until` condition, including the script of `bash -c '...'`; shell
options before or after `-c` (`-o pipefail`, `+e`, `--rcfile f`) are skipped with their values.
It also denies a `while`/`until` loop whose body runs only `:`, `true` or `wait` (an empty body
included; BL-942): `until grep -q X f; do :; done` spins a CPU core. `for` loops, a `while` whose
condition starts with `read` (it ends at EOF) and any body with a real command, an assignment
included, are allowed. Only a `done` in command position closes a loop, so `out/done` or `echo done` does not.
It also denies `tail` in command position (wrappers and `bash -c` included) with a follow option
(`-f`, `-F`, `--follow[=...]`, a cluster such as `-fn5`, `-qf` or `-5f`) unless a `timeout` wrapper
runs that same tail (BL-942): in `tail -f X | grep -m1 P` grep exits on its match but tail gets no
SIGPIPE until it writes again, so the shell never ends; a `timeout` on grep alone does not help. The
reason says a bounded loop is refused too and never to poll, to run a long command once in the
foreground with the Bash timeout parameter raised and, if the result says it is running in the
background, to follow that result's own instruction; to wait for anything but a command the delegate
started it names the Monitor tool only "if your tool list has it" (impl-sonnet, task-general and artifact-sonnet list it since 2026-12-11; other roster agents do not), else check once and report
(BL-908). The guard itself lets Monitor through, but Claude Code hands this Bash-matched hook a
Bash-shaped payload for a Monitor call (`tool_name` "Bash", measured 2026-12-11), so a command it
would deny is let through only when the subagent's own transcript
(`<transcript_path minus .jsonl>/subagents/agent-<agent_id>.jsonl`, read line by line up to the
first match) records its `tool_use_id` as a Monitor call. That line is written 0.3-0.6 s after
PreToolUse starts (measured 2026-12-11), so on the deny path only the guard waits up to `WAIT` (3 s)
for it, re-reading new bytes every 0.05 s and keeping a line without its newline until it is
complete; a transcript or id that does not show up in time is judged as Bash (BL-907). The reason also says macOS has no `timeout`. The main session is never
touched; a loop without `sleep`, `sleep` as an argument, in a quoted string or a comment, `sleep.sh` and a
`sleep` after `done` are allowed, and so are `tail -n 40`, `grep -f` and `tail -f` as an argument or in a string. Heredoc bodies are read as shell, so prose in a heredoc that quotes
an empty loop (a backticked `until x; do :; done`) or names `tail -f` is denied too (pinned by test cells;
such prose goes through the Write tool), and a
command with an unbalanced quote is allowed. Why: a delegate polling on its own Bash call sits on the timeout
and reads as a hung run.

**Tests:** `python3 test-subagent-poll-guard.py` — one table: 169 cells on
`decide()` (deny cells per loop shape, `done` sentinel, wrapper, path, line continuation,
`bash -c` form with shell options per shell and a backgrounded poll; allow cells for poll shapes inside
arguments, quotes, comments and commit messages, `bash` with options but no `-c`, and a `done`
right after `}` or `fi`; empty-loop cells: `:`/`true`/`wait`/`/bin/true` bodies, brace-group,
subshell and `if` bodies, nesting, `bash -c`, and allowed assignment bodies, `while read` with a
no-op body, `for` and the main session; `tail` follow cells per option spelling, wrapper, `bash -c`,
`timeout` placement and separator, a follow after a heredoc or an arithmetic shift, and allowed `tail -n`, `grep -f` and quoted or argument
`tail -f`; Monitor-lookup cells on a temp transcript: Monitor, Bash, wrong-case name, id absent,
malformed line, missing transcript, no `tool_use_id`, another agent, two calls in one message and the
main session), 10 on the `REASON` text, 3 timing rows (each long input under 1 s) and 7 wait rows
(on the shipped 3 s: a Monitor line appended 1.0 s after the hook starts, a transcript created 0.3 s
after, and a line written in two parts, split before or after its id, are allowed; a Bash line landing
late is denied; on the suite's lowered 0.5 s: an id and a transcript that never land are denied within
the wait without spinning a core).
A main-parity row per cell (except the two whose transcript records a Monitor call) that `git show main:hooks/subagent-poll-guard.py` denies fails when
this checkout allows it, so a bypass main closed cannot come back with an edited expectation;
without a readable `main` the parity rows are skipped with a `SKIP main parity` line.

## full-suite-turn-guard.py — a full test suite takes the machine's turn (PreToolUse/Bash)

Wired in `hooks.json` on the `Bash` matcher, main session and subagents alike. It splits the command
into simple commands (heredoc bodies dropped, `bash -c '...'` walked) and answers
`permissionDecision: deny` when one is a test runner with no path or filter: `pytest`, `vitest run`,
`jest`, a package's `test` or `test:unit` script, or `test-e2e.sh`, also behind `docker compose exec`,
`uv run`, `npx` and similar. The reason carries the line to run, `full-suite <command>`
(`bin/full-suite`). A command already under `full-suite` or `lockf ... full-suite.lock`, one that
names tests (`pytest apps/users`, `-k`, `--changed`) or another `--config` or root, watch mode, package commands
(`uv add pytest`) and any command it cannot parse are allowed.

**Known limits:** a suite inside a script, a loop body or `ssh` is not seen; a `test` script that
is quick or not a suite is refused too, and `full-suite` runs it at once when the turn is free.

**Tests:** `python3 test-full-suite-turn-guard.py` — one table run through the script.

## decision-capture-nudge.py — record an ADR when a decision lands in an item or plan (PostToolUse/Write, Edit, MultiEdit)

Wired in `hooks.json` on its own `Write|Edit|MultiEdit` entry under `PostToolUse`. When the call
writes under `/.context/backlog/` or `/.context/plans/` (not `_archive/`, not `00-index.md`) and
the written text (`content`, `new_string`, or every `edits[].new_string`) holds a decision phrase
(`decided`, `decision:` also as `**Decision**:` or `Decisión:`, `owner decision`, `agreed`, `settled on`, `chose`, `decidió`, `decidio`,
`decidimos`, `acordamos`; case-insensitive, whole words, so `undecided` and `decisions` do not match),
and no write under `/.context/decisions/`
was seen this session, it adds one `additionalContext` message: record the choice before replying
with `/aidex:decision` (appending to an existing accepted ADR when one covers it) and cite it from
the item, skipping when the word records no choice (code or data vocabulary) or an ADR already holds it. It speaks once per session
(the `spoke` file is created with `O_EXCL`). A subagent payload (`agent_id`) never speaks and never uses
up the message, but its write under `decisions/` still counts for the session. There is no ADR-citation
exemption: the session flag is the signal. State is
`decision-capture-<session>-decided|spoke` under `${CLAUDE_CONFIG_DIR:-~/.claude}/tmp`, cleaned after 7
days when it speaks. Missing or malformed input, or a missing session id, exits 0 silent. Known
limits: writes through Bash (heredocs, `sed -i`) are not seen; Spanish wording beyond the list is
not matched; an item that quotes an old decision can false-positive once.
Why: BL-906, a decision that lands in a backlog item or plan and never reaches `decisions/`.

**Tests:** `python3 test-decision-capture-nudge.py` — one table of 75 rows run through the script
with a temp `CLAUDE_CONFIG_DIR`: path predicate (accept and refuse, `_archive/`, `00-index.md`,
`decisions-old/`), each phrase plus `undecided`, `decisions`, `DECIDED`, an ADR citation that does not exempt, session state
(suppression, once per session, another session, subagents, 7-day cleanup that survives a stale directory), the three tool shapes, malformed
input and the output shape.

## primary-branch-nudge.sh — a primary checkout left on a non-default branch (SessionStart, startup)

BL-1004: a primary checkout that sits on a branch other than its default takes every later
session's commits onto that branch (one frontend stayed on a sketch branch for five weeks).
From the stdin `cwd`, `skills/worktree/scripts/primary-branch-check.sh` resolves the project
(`find_project_root`) and names each primary checkout of it (the root repo and immediate
child repos; never a linked worktree) whose branch is not the default (origin/HEAD, else
`main`, else `master`) and that no live plan under `.context/plans/` names, with the date of
the newest reflog move to it. One line per checkout goes to both `additionalContext` (the
session that would commit) and `systemMessage` (the owner); nothing else prints. Every
startup, no daily stamp: the point is the session that is about to commit. Fails open and
silent. The same lines appear in `leftover-sweep.sh`. Test: `python3 hooks/test-primary-branch-nudge.py`
(the judgement: `bash skills/worktree/tests/test-primary-branch-check.sh`).

## docker-orphan-nudge.sh — compose projects whose working directory is gone (SessionStart, startup)

At most once a day per project and config dir, one `systemMessage` line when the last
complete `orphan-sweep.sh --all` scan found a candidate orphan (BL-810, BL-811): a compose
project with containers, every one labelled with `com.docker.compose.project.working_dir`,
none of those directories existing (under `$HOME`, parent listable without it). The scan
never parses names; the display does (BL-903): the stdin `cwd` resolves as the worktree
skill resolves it (`find_project_root`, `compose_project_name`) to `<project>`, and only a
candidate named `<project>` or `<project>-wt-*` is shown, so another project's orphan, or
an ad-hoc project such as `bpsync-check`, is never shown in a session (the `--all`
listing still prints it). The stamp is per project, so one project's session never
silences another's notice. The line names the count and projects, says nothing was deleted and to verify by
hand before removing anything, and points only to the read-only listing
`bash "<plugin>/skills/worktree/scripts/orphan-sweep.sh" --all`; neither carries a removal
command. It never points to `/aidex:worktree status`: that runs the default,
workspace-scoped sweep, which still prints `down` (no `-v`), `rmi` and `network rm` for a
`-wt-` project not at `$WS_PARENT/$WS_NAME-wt-*` whose containers' `working_dir` is gone and
none of them running, so a live worktree moved with a plain `mv` whose stack is stopped
would be handed a removal command (its volumes are listed with none).

**Zero docker calls on the start path.** It reads `${CLAUDE_CONFIG_DIR:-~/.claude}/tmp/docker-orphans/summary`
and, when that is missing or older than 20 h, launches the scan detached (own process
group, no inherited stdio, `mkdir` lock) with `/usr/local/bin:/opt/homebrew/bin` prefixed
to PATH, because a hook's PATH on macOS lacks docker. With no summary yet the session is
silent; a stale one is still read while the refresh runs. A failed or docker-less scan
writes nothing, so the last complete scan is what is reported; it never starts Docker
Desktop. Test: `python3 hooks/test-docker-orphan-nudge.py`.

Limits, by design of the one rule:

- A live worktree moved with a plain `mv` keeps its old `working_dir` on its containers
  until the stack is recreated, so it reads as a candidate. That is acceptable only
  because the directory named really no longer exists; it is why the message says to
  verify by hand.
- A project with no container left (only images, volumes or networks) is never judged
  nor mentioned, nor is a container without the label or a `working_dir` outside
  `$HOME` (an unmounted disk, a devcontainer path). Images are not listed; `docker images`
  shows them by hand.
- Absence needs a listable parent: when the parent directory is gone too (a whole
  folder of projects deleted), its projects are not judged and stay silent.

## delegation-rule-core.sh — delegation rule core (SessionStart, opt-in)

Prints `hooks/assets/delegation-rule-core.md` (the delegation routing rule without
personal paths, dates or ledgers) into the session context. **Default off.** Switch it on
with the plugin option `delegation_rule_core` (`userConfig` in `plugin.json`, boolean);
Claude Code hands the value to the hook as `CLAUDE_PLUGIN_OPTION_DELEGATION_RULE_CORE`, and
only the exact value `true` prints. Turn the option off to revert; nothing else changes.
The recommended vehicle is the rules file instead: `/aidex:aidex doctor` reports a missing
`<claude-dir>/rules/delegation.md` and, on consent, copies this asset there verbatim; this
hook is the fallback for whoever does not want a file in their config dir.
Test: `bash hooks/test-delegation-rule-core.sh`.
