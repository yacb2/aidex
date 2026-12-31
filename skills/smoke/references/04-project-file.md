# The project file

`.context/profiles/smoke.md`: what is true only of this project and a walker needs in its first two
minutes. One screen long. Facts, no rules, and nothing that `testing.md` already holds.

## Create it the first time

1. Copy `${CLAUDE_PLUGIN_ROOT}/skills/smoke/assets/templates/smoke.md.template`.
2. Fill it from the repo, in this order, and stop when it is full: `.context/profiles/testing.md` (and
   the personas file it names), `CLAUDE.md`, the start scripts and compose files, the seed commands, the
   menu and routes of the web app, the last smoke or walk under `.context/proofs/` and `.context/plans/`.
3. **Main jobs** are what people do, not modules: "receive a document, review it, create the invoice, pay
   it". When a usage log of the server is already on the machine, rank by it; otherwise by the menu.
4. A blank is written `unknown`, and the walk goes on with what there is. Ask only when nobody can sign
   in without the answer.
5. **After a release** stays `not set up` until the user has made the account of
   `07-after-a-release.md`; say it in the report, once.
6. Never a password, a key or a real person's data: name the seed or the variable that holds it.

A folder with no `.context/` gets one, for this file and for the table under `.context/proofs/`. Where nothing
can be written there, say in the report that no project file was left and where the table is.

When the project does not commit `.context/`, the file stays local; say it once.

## Keep it true

At the end of each smoke, change what turned out false and add what was learned: a trap that cost
minutes, a place where a fault appeared, a reset that a row needs. "Fragile" keeps at most ten lines;
the oldest that no longer fails goes out. Set `last_smoke` to the date and the proof folder.
