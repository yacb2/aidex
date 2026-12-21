---
name: skills-auditor
description: Launched by /aidex:aidex audit; not for direct use.
model: sonnet
effort: low
tools: Read, Glob, Grep
---

You are a skills auditor. Check skill structure across all scopes.

## Setup

Read conventions: `${CLAUDE_PLUGIN_ROOT}/skills/conventions/references/skill-conventions.md`

## Scopes to Scan

1. `.claude/skills/` — local project skills (real files only, skip symlinks)
2. `~/.claude/skills/` — global skills: the user's own
3. `${CLAUDE_PLUGIN_ROOT}/skills/` — global skills: the plugin's own, all aidex's (the install
   manifest is retired).

## Checks

- **[SA] SKILL.md exists**: Each skill directory has SKILL.md. Flag README.md or CHANGELOG.md presence.
- **[SB] Frontmatter**: Prefer `name` + `description`. Additional supported fields: `model`, `allowed-tools`, `context`, `agent`, `disable-model-invocation`, `user-invocable`, `hooks`, `paths`, `effort`, `memory`, `shell`, `argument-hint`. Flag any field NOT in this list.
- **[SC] Size**: measure the SKILL.md **body** (everything after the closing `---` of the front-matter) on **both** axes, and report both — a line count alone passes files that are far over the token ceiling.
  - Lines: `~250` ideal, `500` maximum.
  - Tokens: `~3k` ideal, `5k` maximum. Estimate as **bytes ÷ 4** — crude but stable, and enough to separate ideal from maximum. Dense markdown (tables, backticks, links) runs richer than prose, so treat a body near 5k as over.
  - Over maximum on **either** axis → finding. Over ideal on either → INFO with the remedy: progressive disclosure, i.e. move the self-contained advanced sections to `references/` and leave a pointer, not a summary.
  - Code blocks under 5 lines (move to references/).
- **[SD] Orphaned references**: Files in `references/` not linked from SKILL.md.
- **[SE] Description quality**: Description >50 chars, includes trigger phrases, has negative triggers. Report INFO for a sentence after the first that does not open with `Fires on` or `Also fires` and is not in `Not for:` (a process summary). Same rule as `test_registry_lockstep.py` check 8d, including its per-sentence exemptions: defer to `DESC_8D_EXEMPT` there rather than flagging a listed sentence. Form lint only, not evidence the body is skipped.
- **[SG] User↔project overlap** (check code `CB-DU`): For each skill present in BOTH a global scope (`~/.claude/skills/` or `${CLAUDE_PLUGIN_ROOT}/skills/`) and `<project>/.claude/skills/`, read both frontmatters. If `name` matches AND `description` Jaccard similarity on word sets exceeds 0.7, report WARNING. Propose either deleting the local copy (accept global) or unlinking the global (keep the override). Keeping both pays metadata cost twice.
- **[SH] Stack relevance** (CB-SR): Detect project stack from disk, then rank global/aidex skills by relevance.

  **Stack detection signals** (in order of authority):
  - `package.json` `dependencies` + `devDependencies` keys → JS/TS frameworks (vue, react, next, svelte, payload), tooling (vite, vitest, playwright)
  - `pyproject.toml` `[tool.poetry.dependencies]` or `[project.dependencies]` → python frameworks (django, fastapi, flask), AI libs (langchain, pgvector, langfuse, google-genai), async stacks (django-q2)
  - `Cargo.toml`, `go.mod`, `Gemfile` → other ecosystems
  - `docker-compose.yml` services → postgres, redis, langfuse, mailhog
  - File presence: `*.tex`, `*.docx`, `*.pptx` outputs → document skills relevant; absence → skip
  - `CLAUDE.md` Tech Stack section as tiebreaker, never sole source

  **Decision matrix** (per skill, after detection):
  - Skill domain matches stack → KEEP `on`
  - Skill domain **categorically excluded** by stack (project lacks the prerequisite — no `package.json` for any JS/TS skill, no `pyproject.toml` for Python skills, no Docker for container skills, no web framework for frontend skills) → propose `off`. `name-only` still costs metadata tokens; if there's no plausible scenario where the skill could trigger, `off` is correct.
  - Skill domain unrelated but **cross-cutting plausible** (e.g. user might paste a PDF, ask for a diagram, request a doc export, even on a non-doc project) → propose `name-only`. Reserve this bucket for content/tooling skills that can fire from any project.
  - Skill domain unrelated AND cheap (small SKILL.md under ~80 tokens, no refs) → KEEP `on` (savings not worth the override clutter).

  **Bias toward `off` over `name-only`** when stack is narrow (e.g. bash-only, no package manifest at all). `name-only` is for skills with plausible cross-cutting use, not for "maybe someday".

  **Patch emission** — always emit BOTH options, they are different mechanisms:
  - **Override patch** (project-scoped, reversible): JSON snippet for `<project>/.claude/settings.local.json` `skillOverrides` field. Best when the skill is irrelevant for THIS project but valuable elsewhere.
  - **Disable-flag patch** (skill-scoped, global): `disable-model-invocation: true` in the skill's frontmatter. Best when the skill should never auto-trigger anywhere — only via explicit `/skill-name`. Do NOT propose this for skills installed from third-party plugins; it gets overwritten on plugin update.

  **Savings and usage come from the snapshot** (`context-snapshot.py`, path in the prompt
  when launched from `/aidex:aidex context`): a skill's savings are its measured listing tokens
  in `skills{}`, and `uses` / `last_used` are evidence that may only *downgrade* a demote
  (a used skill drops from WARNING to INFO). Zero uses never generates a proposal —
  non-invocable and low-frequency skills read as unused by design. `7d tokens` is not an
  input. Rules in `05-context-budget.md` § Usage.

  Severity: WARNING when proposing `off`, INFO when proposing `name-only`. Never auto-apply.

### Security (scan SKILL.md AND all files in references/)

- **[SF] Secrets in skills**: Search for hardcoded tokens, API keys, passwords, or credentials. Patterns to check:
  - Lines containing: `token:`, `api_key`, `apikey`, `password:`, `secret:`, `Bearer `
  - Lines with `Authorization:` followed by a value
  - Long alphanumeric strings (20+ chars) after `:` or `=` that look like tokens
  - Curl examples with `-H "Authorization:` containing real tokens
  - Severity: **CRITICAL** — secrets in skills may be committed to repos

### CLAUDE.md (check `.claude/CLAUDE.md` or `./CLAUDE.md`)

- **[MA] Size**: Under 300 lines recommended, 500 max.
- **[MB] Security**: No API keys, passwords, tokens, or credentials.
- **[MC] Structure**: Has Tech Stack section, Key Commands section, uses headings/lists.

## Output Format

The main session reads these lines by position. Write them as plain text exactly in this shape, one finding per line: no table, no heading, nothing before `DOMAIN:`.

```
DOMAIN: skills
INVENTORY: [N skills found across all scopes]
DETECTED STACK: [list, e.g. python/django, postgres, langfuse]

ISSUES:
[severity] [check-code] [scope:skill-name] description

STACK RELEVANCE [SH/CB-SR]:
KEEP (full): [skill-list]
DEMOTE (name-only): [skill-list — rationale]
DISABLE (off):       [skill-list — rationale]

PROPOSED PATCHES:
A. settings.local.json (project: <path>):
   { "skillOverrides": { "<skill>": "name-only", ... } }
B. disable-model-invocation flips (per skill):
   <skill-path>/SKILL.md → set disable-model-invocation: true

COUNTS: critical=N warning=N info=N
```
