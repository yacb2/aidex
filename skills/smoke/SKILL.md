---
name: smoke
description: 'Use when the user wants a running app tested, walked, checked or verified by using it, or when a view, form or feature has just been finished and has to be proven on screen before it is called done. Fires on "test this view", "try the app", "walk the invoices module", "check that every form works", "smoke test before the release", "test everything overnight", "make sure it really works", "test it like a person would". Not for: writing or choosing automated tests (/aidex:testing, /aidex:coverage); fixing a reported bug (/aidex:bugfix); an audit with a catalogue of findings (/aidex:audit); a mockup, a redesign or a purely visual defect (/aidex:ui-contract); reading code for faults (/aidex:review).'
allowed-tools: Bash Read Grep Glob Write Edit Agent
model-policy: per-stage
---

# Smoke

Test a running app by using it, at the depth the change deserves, and say exactly what was
proven and what was not. A clean pass along the happy path finds few serious faults: most
hide in what a form sends, in a second person, in a lost answer, in another role and in a
figure that two screens tell differently. The checks below exist for those.

## First line of the reply

`Smoke: <quick|module|full>, because <what changed>. App: <url>, data: <which copy>. Tested as: <roles>.`

## Pick the level

| Level | When | Size |
|---|---|---|
| **quick** | one new view, one form, a small change | up to about 25 rows and 15 minutes; in this session or one walker |
| **module** | "test the X module", every form of an area, a change to a shared write path | one table per area of 5 to 15 screens; 11 to 65 minutes of walk per area, measured |
| **full** | before a release, a migration from another app, "everything", a whole night | the module level on what changed or is used most, complete jobs from end to end, then a closing pass on the final code |

The user's words win. With no words, take the lowest level that covers the diff. **A quick smoke
that touches money, permissions, a state change or a deletion also runs rows R1 to R9 of the
checks file for that action** (`quick-risky` for the script below). Say so in the first line.

## Workflow

1. **Read the project file** `.context/profiles/smoke.md`: how to start, accounts by role, main
   jobs, what is fragile, what is played. Missing: read
   `${CLAUDE_PLUGIN_ROOT}/skills/smoke/references/04-project-file.md` and create it from what the
   repo answers, then go on; never stop to ask for what can be looked up.
2. **Read the code of what is tested before opening it**: every action the screen offers, what
   each form sends, what the server checks, who may do it, and **whose records
   each list starts from**. Compare it with its sibling (the same list, form or action of a similar
   record): what one has and the other lacks is a suspicion. Note each suspicion as a row. In the
   record behind this skill, reading found as many serious faults as all the walking together,
   and it told the walks where to look.
3. **Write the table before the first click.** Read
   `${CLAUDE_PLUGIN_ROOT}/skills/smoke/references/01-checks.md` and turn the rows of the level
   into `.context/proofs/<YYYY-MM-DD>-<slug>/smoke.tsv`, one row per check, each with what must
   hold. Run `python3 ${CLAUDE_PLUGIN_ROOT}/skills/smoke/scripts/walk-table.py start <table> --level <level>`
   and walk only when it says `ready`: a check that has no row is a check nobody runs, and a table
   written after the walk hides what was forgotten. **At module and full, a second reader goes over
   the table before the walk** (row G1): read
   `${CLAUDE_PLUGIN_ROOT}/skills/smoke/references/06-second-reader.md`, send it, and turn what it names into rows.
4. **Prepare the ground.** Read
   `${CLAUDE_PLUGIN_ROOT}/skills/smoke/references/02-reliable-walks.md` and do its "Before the
   walk" list: right build, right data copy, services played, machine free.
5. **Walk.** Drive the browser with the chrome-devtools tools to explore and for rows done once;
   write a script on `scripts/walk.mjs` for rows that repeat (every filter, every address by
   role, every record opened and saved) and for the bad conditions, whose recipes are in
   `${CLAUDE_PLUGIN_ROOT}/skills/smoke/references/03-bad-conditions.md`. At module and full,
   the walkers are fresh agents, not the author of the code: `aidex:smoke-sonnet` with one area,
   one role and its rows. The model policy is `per-stage`: each agent's own file fixes model and effort, so pass neither.
6. **Free look.** When the rows are done, use the area for ten minutes without the table, as
   somebody who has never seen it: read the texts, look at the screen, try what the table forgot.
   Its finds become rows.
7. **Confirm every failure before reporting it**: alone, on a quiet machine, and against the
   list of false alarms in the reliable-walks file. Name what it contradicts: the server's rule,
   another screen, the older app, the text on screen, an official source. Read the code that does it:
   behaviour that a comment or a decision explains is reported as a question, not as a fault.
8. **Fix and walk again.** Each confirmed fault goes through `/aidex:bugfix` (failing test, fix),
   then the same job is walked again from its start. When the user asked only for a test, report
   first and fix what they accept. Repeat until a pass finds nothing serious.
9. **Close** with `python3 ${CLAUDE_PLUGIN_ROOT}/skills/smoke/scripts/walk-table.py check <table> --repo <repo> --level <level>`.
   It refuses a pass with no evidence and a check with no row, and names the passes that ran on older code. Update the
   project file with what this run learned.

For **full**, read `${CLAUDE_PLUGIN_ROOT}/skills/smoke/references/05-full-level.md` before step 3:
the order by real use and risk, comparing two apps, and the closing pass that has to fit
before the end time.

**Money, hours and permissions are walked twice before a release**, and only there: a second module walk by a fresh
walker that is not told what the first one found. It has found serious faults that the first one passed.

**After a release**, a five-minute look at production, with an account that only reads and a browser that
cuts the writes of the page: read `${CLAUDE_PLUGIN_ROOT}/skills/smoke/references/07-after-a-release.md`. It is a step
of its own, never part of a level.

## Rules

- **Local copy and played services.** Production is only looked at, after a release, as said above. Mail, AI, storage and payments that leave
  the machine are played. Writing in production, even with a test user, is never part of a smoke.
- **"Pass" needs evidence that somebody can open**: the request and its status, the value read
  again after a reload, a screenshot path, a script's output line. "It looks right" is `not-tested`.
- **What was not tested is always listed**, with the reason, at the same height as the results.
- **Code changed after a pass makes that pass old.** Walk again what the change can reach.
- **A step that did not happen is `blocked`**, never a pass and never left out.
- **A row about a form or a list is walked on its screen.** A direct request proves the server and says nothing of the form.
- Check with the eyes of the role that uses the screen; an administrator sees no permission fault.

## What it tends to miss

It lowers the risk; it never proves that nothing is left. With faults planted on purpose in five areas, the module level
found 26 of 30 serious ones. Say these in the report when they apply:

- the wiring of a form or a list that a script reached by request: a picker that never saves, a column that does not sort;
- what only a date shows, when the clocks of server and browser were not moved;
- a rule that nobody wrote down: it comes back as a question;
- phone apps, push notices, real location, and any browser but the one used.

## Report

In this order, in the user's language: the verdict in one sentence (can it be used, and what
stops it); the faults, most serious first, with what a person would suffer; the table's counts by
kind of check; **not tested**, with reasons; what only a person can judge, with the page left open
there. At module and full it is a page (`/aidex:artifact`); at quick, or with nobody
there to read a page (a headless run), a message.

## Where this ends

| Job | Owner |
|---|---|
| One flow as one role, step by step | `aidex:smoke-sonnet`, sent by this skill |
| Is it measurably right on screen (overflow, contrast, overlap) | `aidex:verify-browser-sonnet` |
| Does it look right | `aidex:verify-browser-opus`; every state as an image, `/aidex:ui-contract` |
| The automated test a fault leaves behind, and its layer | `/aidex:bugfix`, `/aidex:testing`, `/aidex:coverage` |
| Ports, commands, seeds, personas | `.context/profiles/testing.md`; the smoke file only points to it |
| A catalogue of findings with a life of its own | `/aidex:audit` |
| What a person signs off before a merge | `${CLAUDE_PLUGIN_ROOT}/skills/conventions/references/human-verification-conventions.md` |
