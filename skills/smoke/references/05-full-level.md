# The full level

A release, a migration, or a whole night. Everything of the module level, plus complete jobs, an order
that survives being cut, and a last pass on the code that ships.

## Contents

- [Plan it backwards from the end time](#plan-it-backwards-from-the-end-time)
- [Order](#order)
- [Complete jobs](#complete-jobs)
- [Two apps side by side](#two-apps-side-by-side)
- [The closing pass](#the-closing-pass)

## Plan it backwards from the end time

1. Write the end time, and the time of the last heavy job. No end time given: ask once, or take the
   working hours in the project file.
2. Time each part on its first run and write the minutes in the project file.
3. Reserve the closing pass first: the sum of its parts plus half. **Code freezes when it starts.** What
   is not fixed by then is reported, not fixed.
4. What is left is for finding and fixing. Every hour, compare the clock with the plan and say in one
   line what will not fit.

## Order

By serious faults found per hour in earlier runs, best first, so that a cut costs the least:

1. Reading the write paths (what is sent, what is locked, who may) and an independent review of any
   money, state or permission change. It feeds all the rest.
2. Bad conditions and two people on the actions of money, state and access.
3. Complete jobs of the main work, ranked by real use.
4. Roles: what each limited person can read and write; across companies.
5. Every record opened and saved untouched.
6. Create, edit and delete of each catalogue.
7. Phone, dark and looks.
8. Filters, reports, exports and files: slow, and they seldom find something serious. Run them once
   early, alone, and once at the close.

## Complete jobs

A job goes from its first input to its last figure through the screens, as the person who does it:
create, find it in the list, continue it in the next module, correct it, undo it, see it in the summary,
the report and the export. After each step read the record on the server. Cover each way in and each way
back. Real data of old shape (migrated, half-filled, closed years) is walked at least once per job.

After a fix, the whole job is walked again from its first step, not from the step that failed.

## Two apps side by side

Only when a new app or version replaces one in use.

- The same job, the same data and the same clock in both; reset between one and the other. Compare what
  is sent, what is stored, the notices, the figures to the cent and the exports cell by cell. Remove what
  differs by nature (ids, dates of the run) before comparing.
- **Equal is not right.** Faults that both have pass every comparison: the checks of `01-checks.md`
  apply to the new app by themselves, and what the old one has too is listed apart for the user.
- Intended differences are written down once and left out of the next comparison.

## The closing pass

Runs on the frozen commit, on a machine that does nothing else, one part after another, from one script
that leaves one file per part with its start time. Order: jobs, bad conditions, roles, untouched, then
lists, reports, exports, files, phone and dark. Parts that no change since their last pass can reach
may go last, never out of the list.

Cut before the end: say which parts ran, and for each one that did not, when it last ran, on which
commit and what changed since. That is a partial close, and the verdict says so in its first sentence.
