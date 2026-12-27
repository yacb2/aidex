---
name: artifact
description: 'Use when the user wants an HTML artifact — a report, a consultation page, a dashboard, any interactive page, or a quick throwaway page — built from the discussion or from `.context/` content: "create an artifact for X", "make me an HTML report", "let''s discuss this in an artifact", "render X as HTML", "a simple artifact, just to test"; or a change to an existing artifact page, even a visual one: "add a section to this page", "its table overflows on mobile". Sub-action: the `.context/` boards — backlog, plans progress, audit inventory, coverage matrix — render from a script at ~0 tokens. Always this skill, never the built-in Artifact publish tool: /aidex:artifact opens the page locally and never publishes unless asked. Not for: authoring markdown content (/aidex:plan, /aidex:backlog, /aidex:audit); screen mockups or state galleries (/aidex:ui-contract).'
argument-hint: "[backlog | plans [slug] | audit <methodology> | coverage]"
disable-model-invocation: false
allowed-tools: Bash Read Glob Grep Write Skill Agent
model-policy: per-stage
---

# artifact — local-first HTML artifacts and `.context/` board renders

Turn a `.context/` index or board into a self-contained, interactive HTML page
via a deterministic script — **one render per index/board, never per document**.
The markdown/JSON stays canon; the HTML is a regenerable sibling render carrying
a `GENERATED` contract header. The model writes the *generator* once (already
shipped here); every regeneration is a script run at **~0 tokens** — never
hand-write a page.

## Targets

Dispatch by first argument (via the wrapper, from anywhere inside the project):

```bash
bash "${CLAUDE_SKILL_DIR}/scripts/render.sh" <target> [arg]
```

| Target | Source (canon) | Render (sibling output) |
|---|---|---|
| `backlog` | `.context/backlog/*.md` front-matter | `.context/backlog/00-index.html` |
| `plans` | `.context/plans/*.md` + `*/00-index.md` | `.context/plans/00-index.html` |
| `plans <slug>` | that plan's Phases Overview + phase checkboxes | `plans/<slug>/00-index.html` (or `plans/<slug>.html`) |
| `audit <methodology>` | `.context/audits/<methodology>/00-inventory.md` table | `.context/audits/<methodology>/00-inventory.html` |
| `coverage` | existing `audits/test-coverage/coverage-matrix.json` | `.context/audits/test-coverage/coverage-matrix.html` |

The script prints the output path on success, and always prints the resolved
workspace root on stderr (`root: …`) — the wrong-root tripwire. On a missing or
malformed source it prints a plain-text `ERROR: ...` and exits 2 — never a
traceback. An **empty-but-present** source is neither: all items archived, a
zero-row findings table, a sentinel-only scaffold all render an empty board
(the legitimate D-10 end-state). The one exception is `coverage` — its matrix
is machine-produced, so `modules: []` means producer drift and still errors.
Re-running is idempotent (the render is replaced atomically, never appended,
and a failed write keeps the previous good render).

Ad-hoc reports — anything that is not one of the boards above — are the other
half of this skill, not an out-of-scope request: they follow the same
sibling-path and publish-gated conventions: read
`references/02-local-first-artifacts.md` before writing any page markup. Read
`references/route-b.md` before hand-writing HTML or updating a page in place, and
`references/consultation.md` before building a consultation.
**When a request is an ad-hoc analysis rather than a board, never decline and
never hand-roll an unstyled page: load the `artifact-design` skill, then write a
page SPEC and build it (§ Spec-first below). For a page that already exists as
HTML with no spec beside it, start from `assets/artifact-kit/skeleton.html` and
write the sibling HTML instead. Either way, run the quality loop (§ Spec-first),
then open it locally.**

A consultation about screenshots (a UI proposal, a state gallery) carries them as
gallery rows: `scripts/gallery-items.sh` turns the project's rows JSON into items
before the wrap, `scripts/gallery-reply.sh` parses the pasted reply back (`--rows <rows.json>` when a row is an alternatives or a states row)
(read `references/gallery-rows.md` before building or editing a gallery row).

**Stale session (BL-978):** a session keeps the plugin root it started with; `wrap-report.sh` prints one stderr `WARN` naming both versions and `/restart` when the profile's `installed_plugins.json` lists a newer aidex, and never refuses the build.

**On receiving a consultation reply — a paste, or the reader's own chat text,
saved the same way — run `scripts/save-reply.sh <page.html> [<reply-file>|-]`
FIRST, before briefing the rewrite.** It saves the reply and a snapshot of the
page as the reader answered it, then prints one DUTY line per marked item;
paste that list into the rewrite brief verbatim. Pass `--new-round` to the FIRST
build (`spec_build.py` or `wrap-report.sh`) of a round opened over a reply (only the first; later wraps of that
round, including a delegated `--building` build's, omit it): it fails, naming
`save-reply.sh`, if no reply was saved. A round the session opens without a reply takes
`--new-round --no-reply`, on its FIRST build only, like `--new-round`; check-artifact FAILS a masthead eyebrow whose round differs from the page's (BL-824). On a consultation page the wrap writes the round beside the title, `<id> · ronda N · <title>` (`round N` off Spanish) in `<title>` and the masthead `<h1>`, and an eyebrow `<id> · ronda N` when the spec gives none (an author eyebrow only has to name a round); check-artifact FAILS a page missing any of them (BL-974). On the spec route, edit the spec for every
duty FIRST, then run the verbs: any rebuild after `save-reply.sh` opens the round,
a verb's included, so when a verb (`decide`, `new-round`) is the first rebuild, no
`--new-round` follows it (it would refuse: the round is already open). A verb that opens the round
expires the proposals the reply accepted untouched and the `{provisional}` picks it withdrew; a `spec_build.py` rebuild that would open it
over either (with or without `--new-round`) refuses and names `spec_verbs.py new-round` (BL-840, BL-822). A `[show-me]` duty is
fulfilled by a `diagram` block (`tree`, `compare`) in the page brief, or, where the install has those agents (they are the owner's, not shipped in this plugin's `agents/`), by launching
`aidex:figure-sonnet` (wireframes only) or `aidex:verify-browser-opus` BEFORE the page brief, never by writing more prose. `check-artifact --prev` then FAILS a wrap
that does not carry out a printed duty — no bypass
(read `references/unreadable-question.md`, § "The reply is saved before the
next round is built (BL-475)", before answering a marked reply).

A consultation brief carries, per item, a situation lead written by the main session
(a named role, screen, action, what happens today; for a question about work, what the
thing is, why it exists and where it stands, with no term the page does not explain),
options stated as what that person sees or can do, ids only on a trailing `Fuente:` line, and a "decidido, corrígeme si
no" block for reversible decisions that carry a recommendation. `aidex:artifact-sonnet` (a plugin agent; without it the main session does this) lays
that out; read `references/consultation.md` § 8 (BL-503) before building it.

Per-project design tokens live in `.context/profiles/artifact.md` (template:
`assets/templates/artifact.md.template`), including a `language:` field
in its `## Language` section that `wrap-report.sh` reads as the artifact's
`<html lang>` — artifacts only; `.context/` stays English (D-04). Every page
follows it, close-outs included; only a `human-verification.*` page takes
`--lang en` (`lang-follows-profile` fails any other contradiction).

## The builder brief

When `aidex:artifact-sonnet` builds the page, its brief is this fixed form and nothing
more. The agent file already says what it reads, how it builds and probes and what it
returns; a longer brief repeats it and costs the main session its slowest turns (LOOP-014:
20-47 s of brief writing before the launch). The content is the only part you write: a
consultation's situation leads, options and decided items, or a report's sections, numbers
and pinned figures, go inline under the form, or name a file that already holds them.

```
Files to read first: your Step 1 references (and <a file that already holds the content>, if one does).
Request: <one sentence: what the page answers>. Content: inline below (or <that file>).
Skill directory: <absolute path of this skill>
Work id: <the exact identifier of the work, as given: the session name, BL id, ticket or review>
Output: <absolute path of the page's .spec.md, named YYYY-MM-DD-<slug of the work id>[-<topic>].spec.md>
Language: <the profile's language, if you already know it; else "profile">
Shots: <absolute shots directory>
Return also what you deliberately left alone, one line each.
<the content>
```

Launch the agent in ONE tool call with the form and the content inline in its prompt: no
brief file, no content file, no lookup of the profile first. Every main-session turn before
the launch re-reads the whole session (LOOP-016 real baseline: 4-6 turns, median 78 s, from
the skill load to the launch, for a language lookup, a content file and a brief file). The
form's first and last lines are the two sections a delegation rule asks every brief to carry.

## Spec-first

**A new page, and a revision of a page that already has one, are written as a
`.spec.md` — not as HTML.** The spec is a small markdown dialect of `:::` fences;
one command builds it into the kit's markup, wraps it and runs the contract check:

```bash
python3 "${CLAUDE_SKILL_DIR}/scripts/spec_build.py" <name>.spec.md -o <name>.html --check
```

Call every script by absolute path, `"${CLAUDE_SKILL_DIR}/scripts/<name>"`, from any cwd:
never a relative `skills/...` path (the scratch cwd does not have it), and never hold a
command in a shell variable (zsh does not word-split `$V`, so `$V args` runs one word
named `python3 /path/...`): write the command out, or use a function.

Edits to a page on this route go through the verbs
(`scripts/spec_verbs.py add-item | decide | new-round`), which rewrite the spec and
rebuild the page. The built HTML is an output; it is regenerated, never hand-edited:
a rebuild over a page that differs from the last build REFUSES, naming the edit; move the change
into the spec, or pass `--discard-hand-edit` to `spec_build.py` (or to a verb) to overwrite it on purpose.

Refusals a first spec usually meets (`references/02-local-first-artifacts.md`
§ Worked example):

- `decided=yes` on an item with options checks its `{recommended}` option; with none
  marked, or two on `select=one`, the build refuses. Write `decided="<chosen label>"`.
  The `decide` verb refuses `yes` on such an item outright.
- A paragraph dense with code (four or more `code` tokens or `;` clauses, a run of file
  paths in a sentence) is refused as `mixed-content-types`, naming its spec line: write
  it as a list or a table.
- An open item about a draft (message, email, WhatsApp, comment, reply) that offers to
  send it, or says its text is in the chat, is refused unless the item carries the full
  text in a fenced ``` block; put the verbatim draft in the brief (BL-992).
  `draft="none: <why>"` declares an item that names a message but owes no text.
- Screenshots the owner approves (how something looks) show legibly (BL-1017, owner
  2026-12-21): one `figure` per screen, never a contact sheet that pastes several screens
  into one image. The kit draws each figure of an item alone at full width and opens it
  full size on click; a png/jpg in an item without `title=` (its label) and `look=` (what
  to look at) is refused. `side=yes` sets two side by side, only for a pair that reads as
  one (before/after, light/dark). A thumbnail grid caps the grader at 8
  (`references/figures.md` § Screenshots for approval).
- The masthead's `lang=` must match the profile's language.
- A consultation masthead needs `visual=`: `visual="none: <why>"`, or add a figure block (`figure`, `chart`, `graph`, `diagram`, `video`, `gallery`); the
  build refuses it with the masthead line. The builder itself adds a missing `notes`
  block, strips an `item` title's own `Q1 · ` id prefix and reads `section title=` as
  `heading=`, each with a stderr note.

The boundary is exact:

| The page | What you write |
|---|---|
| New | a `.spec.md` |
| Already has a `.spec.md` | edit that `.spec.md` |
| Exists as HTML with no `.spec.md` | leave it on the HTML route; do **not** migrate it |

The HTML-body route is not removed and no existing page is converted as a side
effect of touching it. `check-artifact` is the net either way — a page that fails
it never lands, whichever route wrote it. Its sixteen page-contract classes
(`scripts/dash/contract_defects.py`), each with its authoring fix, are tabled in
`references/route-b.md` § 5 Read what the contract check said.

Figures are blocks too, chosen by one ladder — the highest rung that carries the
meaning: (1) `chart` / `diagram`, closed stdlib blocks; (2) `graph`, DOT through
Graphviz; (3) `figure`, a file — aidex:figure-sonnet's SVG or a screenshot. A consult figure
that shows a structure or compares options is a `diagram` (`tree`, `compare`); hand SVG
is for wireframes only. The table with one example per rung is
`references/figures.md` § The figure ladder (read it before adding a figure). No spec inlines SVG.

When the request asks to show a flow, a sequence or a structure ("muéstrame el flujo", "show me how X goes"), the page carries a diagram drawn by that ladder, not only a table or prose.

The how-to, with worked examples, is `references/02-local-first-artifacts.md`
§ Route S; the syntax is `references/03-spec-grammar.md` (block bodies:
`references/06-block-bodies.md`) and the closed set of block types is
`references/04-block-vocabulary.md`.

### The quality loop: no page is handed over before it

Both routes end here, after the build (`spec_build.py --check`, or `wrap-report.sh --out`
on the HTML route) has passed `check-artifact`:

1. `bash "${CLAUDE_SKILL_DIR}/scripts/render-probe.sh" --shots <dir> <page>.html` — fix
   every defect it prints and rebuild. Exit 3 means Playwright is missing: stop, print the
   install command it gave, and hand nothing over as checked. Never skip the probe.
   A delegate's probe counts as this step when its hand-back carries the manifest path and `render-probe: clean`, and the manifest is newer than the page (the probe writes it last; the `.html` mtime is the last build): read the manifest once and hand its `run` stamp and `written` list to step 2. A missing part, a defect line, or a manifest older than the `.html`: run the probe here.
   Requires `node` and Playwright with Chromium: `npm i -g playwright && npx playwright install chromium` (or point `AIDEX_PLAYWRIGHT_DIR` at an existing install).
   **Then open the page, before the grader:** as soon as the build passed `check-artifact` and the probe is clean (yours, or the delegate's under the rule above), run
   `bash "${CLAUDE_SKILL_DIR}/scripts/open-page.sh" <page>.html` (it opens the page once; with Edge, an optional `${CLAUDE_CONFIG_DIR:-~/.claude}/aidex/open-page-profiles.tsv` of `<path prefix><TAB><profile dir>` lines keeps pages under a prefix in that profile's windows, and a `/<TAB><profile dir>` catch-all per account sends every other page and every http(s) link the script is given to that account's profile; a bare `open` of a page or link is refused by the hook), and say in one line that the review
   continues; after each fix round's rebuild, re-run `open-page.sh` in its own command once the rebuild has finished: it reloads the open tab and the reader's marks stay. Every page is opened here, whatever its grade will be (BL-958, owner 2026-12-05: the grade and its fix
   rounds no longer sit between the build and the open). An exit 3 or 4 probe still opens it here, as unchecked.
2. The grader launches only after the builder's hand-back, never while a fix round is still building or re-probing: a re-probe writes a new run, and the grade would then describe a page that is no longer the latest build. Launch the `artifact-grader` agent (`subagent_type: aidex:artifact-grader`) with the request, the absolute path of the manifest
   (`<name>-shots.json`, which lists the viewport-height tiles and the item ids each
   holds) instead of the two full-page shots, the files written this run (the probe's
   `SHOT <path>` lines, or the manifest's `written` list when step 1 took a delegate's probe; one run stamp), the path of
   `references/05-visual-review.md`, the profile's `viewports: desktop` line when `.context/profiles/artifact.md` declares it, and — for a consultation round built over a reply —
   the DUTIES list `save-reply.sh` printed (it includes gallery rows with a non-approved verdict and region-mark rows): the grader maps each duty to its item by id and
   scores it met/not-met alongside the rubric. A delegate builds, probes and returns the
   shot paths and the manifest; the main session launches the grader (a subagent cannot
   launch agents). `INVALID: <kind> <file>` (unreadable, missing, stale) is no score: fix the
   cause (re-run the probe, pass the right regenerated-files list) and re-launch; it counts
   as a round. If the third round is INVALID, hand over saying no valid grade was obtained,
   and why.
3. Score 9 or more: hand over. Under 9: fix the defects its FIXES list names, then run
   the loop again — **at most 3 rounds**. The page is already open (step 1): the rounds run after the open, so after each fix round's rebuild re-run `open-page.sh`
   (the hook allows it once the page is newer than at the last open); it reloads the same tab instead of adding one and the reader's marks stay. A reply that arrives during the loop ends it: run `save-reply.sh`, then build the next round over the reply, and rebuild nothing more of the answered round (any rebuild after `save-reply.sh` opens the next round, and the reader's sent answers then show blank in the reloaded tab). Still under 9 after the third: hand over with
   the grader's remaining deductions stated in the reply, never silently.

`model-policy: per-stage`: the grader pins its own model (`agents/artifact-grader.md`,
opus); nothing is passed on the call.

Exit codes, where the shots go and what a subagent that cannot launch the grader does:
`references/02-local-first-artifacts.md` § The quality loop.

### Before you say a page is open: check it, in the same turn

An earlier `open-page.sh` proves nothing about now: the owner may have closed the tab, or the page was rebuilt since (BL-1032). In every turn that tells the owner a page is open, ready or waiting for an answer, run this first, alone in its command:

```bash
python3 "${CLAUDE_SKILL_DIR}/scripts/check_page.py" --show <page>.html
```

| It prints | Do |
|---|---|
| `open and current` (exit 0) | say it is open and where: browser, window and tab, from its line |
| `open but old` (exit 4) or `not open` (exit 5) | run `open-page.sh` on the page in its own command (the hook allows it after this check), then check again |
| `no such file` (exit 2) | the page was archived or moved: pass the path `open-page.sh` printed |
| `cannot tell` (exit 3), or the second check still fails | do not say it is open: give the page's path and what the check printed |

`--show` selects the tab in its window without taking the focus, and leaves it alone when the owner is using that window. It can take 12 s right after an open: the browser records a load late.

## Render-per-index rule

A multi-file plan gets ONE progress page; the backlog gets ONE board; an audit
methodology gets ONE inventory board. Phase files and individual backlog/finding
items never get their own HTML. If asked to "render this phase" or "render this
one item", render the parent index instead and point the user at the row.

## Publish policy

Rendering and report-writing are both **on demand** — the skill produces a page
when the user asks for one (a board sub-action, an artifact/report request, or
"show this as a page"). Publishing that page is a separate, explicit ask.

- **Call the `Artifact` tool only when the user asks to publish.** It puts the page
  at a URL, so publishing a render as a Claude Code Artifact is always an explicit
  user ask, never automatic: not on render, not "to be helpful".
- If the user **does** ask to publish: use the native `Artifact` tool when it is
  available (the page is self-contained and publishes unchanged); if it is not
  available, point the user at the local `file://` path instead.
- Users who want the native auto-Artifact behavior off entirely can set
  `disableArtifact` in settings or export `CLAUDE_CODE_DISABLE_ARTIFACT=1`.

## Boundaries

| The user wants to… | Route to |
|---|---|
| Author/edit the underlying content | the owning skill (backlog, plan, audit) |
| Register a backlog item | `backlog` |
| Run a project-state audit | `audit` |

## Related

- **references/01-dash-conventions.md** — the GENERATED contract, sibling-path
  rule, token-cost rationale, and the v2 lane (auto/suggest config).
- **audit** — owns `coverage-matrix.json`, the one JSON dash consumes.
