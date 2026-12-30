# Bad conditions

Recipes for the risk rows of `01-checks.md`, on `scripts/walk.mjs`. They need the project's own
Playwright; without it, say which rows stay `not-tested`. After each one, count the records and read
the amounts from the server: the screen is not the proof.

## Contents

- [Start](#start)
- [Recipes](#recipes)
- [What is right](#what-is-right)

## Start

Write the walk in the project's `_tmp/`, import the helpers by absolute path and give them the folder
whose `node_modules` holds Playwright:

```js
import { start, open } from "<plugin>/skills/smoke/scripts/walk.mjs";
const browser = await start("<project>/frontend");
const p = await open(browser, { origin, signIn });   // signIn: async (page) => {}, from the project file
```

`open` returns the page with `p.seen` (notices), `p.writes` (every write and its body), `p.errs`
(console and answers of 400 and above) already recording.

## Recipes

| Row | Recipe |
|---|---|
| R1 three clicks | `await clicks(p, button, 3)`, then count `p.writes` and the records |
| R2 lost answer | `await loseAnswer(p, "**/payments/create/")`, press, wait for the message, press again; the server did receive the first one |
| R3 form left open | open the form in `p`; change the record from a second page of `open(...)`; save in `p`; read the record |
| R4 two people | two `open(...)` with two accounts on one record; save different fields; read both fields |
| R5 at once | `await atOnce(p, 8, { method, url, data, headers })`; read the statuses and count what was stored |
| R8 used, deleted, deactivated | do it from the second page while the first has the record open |
| R10 no network | `await p.context().setOffline(true)`, press, read the message, `setOffline(false)`, press again |
| R10 server error | `await failWith(p, "**/invoices/**", 500)` and open the list: it must say there was an error |
| R11 session gone | `await p.context().clearCookies()` with the form filled, save, sign in, look for what was typed |
| S5 slow load | `await slow(p, "**/api/**", 3000)` before opening; press save at once |
| C2 by hand | `await field.click(); await p.keyboard.type("17:30")` on a filled field, once per kind of field (text, time, date, amount): `fill()` empties it first and hides the fault |
| C6 untouched | `await untouched(p, url, ready, button)` returns what would be sent and sends nothing; compare it with the record |
| P3, P4 reading | as the limited person, request each address of the area and look in the **answers** for names of others |
| S2 phone | `await offSide(p)` after `open(browser, { ..., phone: true })` lists what sticks out |

Several flows of the same kind go in one script, one after another, each with its own fresh record.

## What is right

| Case | Right |
|---|---|
| Repeated or lost sending | one record, and the person is told what happened |
| Record changed by somebody else | a refusal or a question before saving over it; never silence |
| Several at once | as many as the rule allows; the rest refused with a reason, not with an error page |
| No network or server error | says so, keeps what was typed, works on the next try; never an empty list |
| Session gone | sign in and come back to the same place; losing what was typed is a fault to report |
