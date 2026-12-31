# Walks that can be believed

Most alarms of an automatic walk are faults of the walk. This file is what makes a "fail" worth
reading and a "pass" worth trusting.

## Contents

- [Before the walk](#before-the-walk)
- [While walking](#while-walking)
- [Load of the machine](#load-of-the-machine)
- [Before a failure is reported](#before-a-failure-is-reported)
- [False alarms already paid for](#false-alarms-already-paid-for)
- [The brief of a walker](#the-brief-of-a-walker)

## Before the walk

1. **The build is the code.** Compare what is served with the commit under test (a version text, the
   process start time against the last commit). Restart a server that does not reload.
2. **The data is a copy** that can be broken, and its name says so. Prefer a local copy with the shape
   of real data (old rows, migrated rows, missing optional values) over a clean seed: a clean seed
   hides what only old data breaks. Never the development database others use.
3. **What leaves the machine is played**: mail, AI, storage, payments, external services. Check one
   of each before starting. An empty key means the row is `not-tested`, not that it passed.
4. **Each role signs in** and lands on a screen with data. Close what opens over the app (news,
   welcome, cookies) and say so.
5. **Use the built app, not the development server**, for speed, double clicks and concurrency.
6. **Names are new on every run** (a short suffix with the time). Deleted rows often keep their name.
7. **Known state**: reset or create the record a row needs; never lean on what an earlier row left.

## While walking

- Wait for **what the person waits for**: the row, the heading, the field with its value. Not a fixed
  time, and not "network idle": polling never lets it end, and a fast idle comes before the data.
- After a save, wait for **its request** and read the status, then reload and read the value again.
  Compare them one by one, every field that was typed: a log that shows the difference is worth nothing if nobody reads it.
- Record from the start everything that is gone before it is read: notices, console errors, answers of
  400 and above, and every write with its body. `scripts/walk.mjs` does it.
- After every click, check that something happened. A click that did nothing is a finding or a fault
  of the walk, never a pass.
- Use real clicks and real keys. A value put into a field from a script may never reach the form. A step
  done by direct request because the screen could not be driven is `not-tested` on screen.
- Find elements by role and visible name. When one is missing, take a screenshot before saying so.
- Take a screenshot for each fail and each doubt, and **look at it**.

## Load of the machine

- One heavy job at a time: a walk is heavy, and so are a suite, a build and a type check. A walk beside
  one of them proves nothing. Look at the load average first; above the number of cores, wait.
- Two walkers at most, each with its own browser context, account and records, and only when the rows
  of one cannot change what the other reads. Concurrency rows and figures run alone.
  A row that writes what another walker needs (a role withdrawn, a record closed) goes to one walker, or
  each walker gets its own database and ports. Find a mail by its recipient, never as "the latest one".
- Headless always, unless the user is watching.
- Stop what was started, by PID, at the end.
- A slow machine also finds real faults (a form that goes stale when answers are late). So a failure
  under load is repeated alone **and** once with a slowed answer before it is called noise.

## Before a failure is reported

1. Repeat the row alone, with a fresh record.
2. Read the server's answer and its log: a refusal with a reason may be right.
3. Look at the screenshot: is the walk on the screen it believes?
4. Ask what the walk used that this person cannot have: an address read from the database, an id, a request.
   With only what they know and see, does it still happen?
5. Go through the list below.
6. Name what it contradicts. With nothing to name, it is a doubt and goes to the doubts list.

## False alarms already paid for

| It looked like | It was |
|---|---|
| nothing saved, wrong screen, steps failing in chains | clicked before a slow screen was ready |
| timeouts and 500 answers in many places | another heavy job on the machine |
| the old fault is back | an older build still served |
| "already exists", "cannot be created" | the name of a record deleted by an earlier run, or used by another flow |
| a button that does nothing | a news or welcome window on top |
| a field or option missing | hidden column, another label or accent, options not loaded yet, a second click that closed the list |
| a deleted person gets back in | the walk took their address from the database, where the deletion had changed it |
| 403 on every write | a port or host that the server does not trust |
| a person cannot do something | seed data: no contract, no company, a date in another year |
| a rule broken | the expectation was wrong: read the decision or the rule before the row |
| a person who can do more, or less, than the role | a technical or special account: test with ordinary people |
| two apps differ | one started from what the other left; reset before each |
| a blank PDF or viewer | the test browser has no viewer: repeat in a real browser |
| a notice that never came | it went before the walk read it |
| a wrong value accepted without complaint | filled from a script, so the form never saw it |
| nothing can be clicked, lists look absent | a news or welcome dialog opened after the first sign-in: close it before the walk |
| errors arriving at the monitor | the walk's own requests |

## The brief of a walker

One area, one role, its rows (path of the table and the ids), the URL, the account, the data copy, the
screenshot folder, and this file as the first to read. It fills `result`, `evidence` and `code` of its
own rows only, adds the finds of its free look as new rows, changes no code, and returns the fails,
the blocked rows and what it left alone. Do not tell it what is expected to break.
