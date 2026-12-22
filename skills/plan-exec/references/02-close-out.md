# Close-out steps (final phase)

> These run once, at the end of a plan. Paths are relative to the skill root (`../`).

Steps 1-4 of the final phase stay in `SKILL.md`; these are steps 5-10.

## Contents

- [Merging is not close-out](#merging-is-not-close-out)
- [Steps 5-10](#steps-5-10)

## Merging is not close-out

> **Close-out does not include merging.** Tearing the worktree down and integrating its
> branch happen at the same moment and are routinely confused; only the first is
> close-out. `git merge` into the trunk is **class 2** — pre-authorizable at Orient,
> never assumed mid-run — because it ends the review window this plan's work still
> needs. Finish, leave the branch **ready to merge**, and say so in the final summary.
> **The merge owns the cleanup the close-out cannot do**: step 9.
> Seen 2026-09-27: `feat/testing-canon` and its worktree survived the merge (df21cec).
> Rule and rationale: `../../conventions/references/autonomy-conventions.md` § Integrating a branch is not a commit.

## Steps 5-10

5. **Tear down isolation** if a worktree was entered at Orient: `ExitWorktree`
   (`keep` to resume later, `remove` for a clean exit — it refuses to drop uncommitted
   work unless `discard_changes`), and run the project's `worktree-down` to
   drop the isolated DB + compose project. **Then append one usage line to the
   project's `.context/worktrees/00-index.md` Usage log** (date · profile used ·
   participants · collisions/problems observed) — this ratchet is what lets the
   worktree procedure harden its case-by-case rules into codified ones over time.
   **Symmetrically prune the overview's Open questions**: delete any entry this run
   resolved (task-scoped ephemera does not live in the evergreen doc — see
   `../../worktree/references/02-worktree-overview-conventions.md`).
6. If the project has `.context/audits/test-coverage/module-map.json` and the plan
   touched mapped src paths, suggest running `/aidex:audit coverage-sweep` (advisory
   drift check — do not run it unprompted mid-plan; mention it in the close summary).
7. **Guided human verification — at the integration boundary, and it emits a proof.**
   This is the last thing before the work leaves the review window: the full suite of
   final-phase step 1 has run (as `full-suite <command>`, the machine's single turn), and what remains is what only a person can judge.
   **Read and follow**
   `${CLAUDE_PLUGIN_ROOT}/skills/conventions/references/human-verification-conventions.md`
   — it owns the four moves (suites → Claude smoke-tests mechanically → a visible
   browser window on the changed feature → a checklist of only what needs eyes), the
   proof artifact they write, and the recorded skip. Two things this step gets wrong if
   done from memory:
   - **It writes `.context/proofs/<slug>/human-verification.md`** and links it from the
     plan's `proof_links`. A verification that lives only in the chat vanishes with the
     session.
   - **Wrap it and open it once.** `human-verification.md` is markdown, and a checklist
     handed over as an `.md` is one the reader asks to be rebuilt as a page (BL-345).
     `${CLAUDE_PLUGIN_ROOT}/skills/artifact/scripts/wrap-report.sh --title "<plan> — human
     verification" --lang en --in .context/proofs/<slug>/human-verification.md --out
     .context/proofs/<slug>/human-verification.html`, then open that file with
     `bash "${CLAUDE_PLUGIN_ROOT}/skills/artifact/scripts/open-page.sh" .context/proofs/<slug>/human-verification.html` — once, last,
     after the rest of close-out, per `skills/artifact/references/02-local-first-artifacts.md` (open it once, last; enforced by `hooks/artifact-open-once.sh`). Never
     publish it (§ Publishing in that file). The `.md` stays the canon and the linked `proof_links` target.
   - **A plan with nothing human-visible skips it by RECORDING one line**
     (`human-verification: skipped — <reason>`), never by the step being absent. "Pure
     backend/tooling, nothing a person operates" is a fine reason and a bad silence:
     absent, it is indistinguishable from nobody having thought about it.

8. **Reconcile every deferral before the plan archives.** A deferral written as
   *prose* — "carry this to Phase 6-7", "Phase 8 should note it", "follow-up" — is not
   carried by anything, and it vanishes the moment the plan archives. The mechanism that
   makes one outlive the run is `register-item.sh --origin plan` (SKILL.md § Deferrals /
   `references/03-deferring-emergent-work.md`), whose `origin_ref: plan/<slug>` still
   resolves after the archive; this step is what connects the two.

   Grep the plan **and its execution log** for the phrasing — `defer`, `carry to`,
   `later phase`, `follow-up`, `should note` — and for each hit either a `BL-NNN` already
   exists on that line, or write an explicit `CLOSE: <reason>` on it saying why nothing
   is owed. Register what is genuinely outstanding *now*, while it is still visible:
   after the `mv` nobody will read the file again.

   **`close-plan.sh` enforces this**: an unreconciled line refuses the archive, the same
   way an unchecked checkbox does, and `--force` is the escape for a line that is prose
   *about* deferring rather than a deferral. Modular plans are scanned across every
   `NN-*.md`, not just `00-index.md`.

   **Give the chain ledger the same pass**, where one exists (`~/.claude/handoff-chains/`):
   every `OPEN OWED` row is a decision this run deferred rather than took, and it either
   gets a `BL-NNN` or a `CLOSE` line now. This half is a read, not a script — the ledger
   is a different mechanism with its own lifecycle, and turning every `OPEN OWED` row into
   a backlog item at creation was considered and rejected in the same review: it
   contradicts the ledger's design, and the observed losses were in-text deferrals, not
   `OPEN OWED` rows.

   **List the pages still waiting for the owner.** Run
   `${CLAUDE_PLUGIN_ROOT}/skills/plan-exec/scripts/check-ui-evidence.sh --pending <plan file>`
   and copy its `pending-owner: phase <N> · <path> · cells: <ids>` lines into the final
   summary, or write `no pending-owner pages`. A page queued by an unattended run is a review
   the owner still owes; a summary that omits it reads as a plan whose UI was all approved.
   A later verdict line naming the same path, under any phase number, closes a page (the
   script applies that rule); write it under the phase that queued the page, since a
   skipped phase refuses ui-* lines beside its skip. The final phase already fails while any page is open, so at
   close-out this listing is informational; its use is mid-run status for the owner. The
   script never checks whether a later phase touched the queued cells: the `cells:` list is
   the orchestrator's declaration, and the owner reads it here.

8b. **List every bifurcation.** Run `grep -n 'Bifurcation:' <plan files>` (modular: every
   `NN-*.md` and `00-index.md`) and copy each hit, with its `cost if wrong`, into the final
   summary; with no hit, write `no bifurcations`. A review verdict the run overruled or
   abandoned (shipped over DO NOT SHIP, a finding dropped unfixed, a round not run) is a
   bifurcation: log it as one before this grep, or the summary hides it.

9. **Bind the cleanup to the merge.** Read
   `../../conventions/references/autonomy-conventions.md` § Integrating a branch is not a
   commit. Close-out never merges, so write the post-merge sequence into the final summary,
   slug filled in: project gate on the merged trunk (when one is declared), then
   `worktree.sh down <slug> --delete-branch` (for an `EnterWorktree` checkout,
   `git worktree remove` plus `git branch -d`; when `-d` refuses a squash-merged branch, use
`-D` only if the branch tip equals the head `gh pr list --head <branch> --state merged --json
headRefOid` prints, the check `--delete-branch` runs). Whoever merges runs it right after the merge;
   when the merge was pre-authorized at Orient, that is this run, after step 10.

10. **Notify completion.** If `~/.claude/scripts/notify.sh` exists and is executable,
   run it with a short completion message (e.g.
   `bash "$HOME/.claude/scripts/notify.sh" "plan-exec: <plan slug> complete"`). This
   reuses the user's existing permission/idle notifier — do not assume it exists;
   guard on both existence and `-x`, and skip silently otherwise. The same guard
   applies when a run ends in a terminal batched-ASK (not just full completion).
