# What is always tested

Each line becomes one or more rows of the table. **Q** = quick, **M** = module, **F** = full; a level
includes the ones before it. Skip a line only when the screen has nothing it could apply to, and
write that as a `not-tested` row with the reason.

## Contents

- [The table](#the-table)
- [The second reader](#the-second-reader)
- [Forms and records](#forms-and-records)
- [Risk rows](#risk-rows)
- [Lists and figures](#lists-and-figures)
- [Roles](#roles)
- [States and looks](#states-and-looks)

## The table

Tab-separated, with this header: `id area element role check expect result evidence code`.

- `check` starts with the code of the line below it comes from (`R8`); `walk-table.py start` and
  `check --level` refuse a level with a code that opens no row.
- One row, one element and one thing that must hold. "Every action works" in one cell hides the one
  that was not tried; a script may fill thirty rows in one go. When half of what a row names was
  compared, it is two rows, and one of them is still pending.
- `expect` is written before the walk and says what must hold, with the value when there is one.
- `result`: empty (pending), `pass`, `fail`, `blocked`, `not-tested`.
- `evidence`: for pass and fail, the request and status, the value read again, or a path; for
  blocked and not-tested, the reason. A value that was saved or moved is written as a pair,
  `street [Mayor 3] => [Mayor 3]`: first what had to be there (what was typed, or the figure that was due), then what
  was read; never before and after. Both in the same form: 12.50 and 12,50 are one value. `pairs()` of `walk.mjs`
  writes them. Give each value of C1, C2 and L8 its pair: `walk-table.py check` refuses their pass with none, or with
  other brackets or arrows beside them (write `POST 201`), and any pass whose pair differs.
- `code`: what `walk-table.py stamp --repo <repo> [--repo <repo>]` prints, taken when the row runs.

List the elements from the code (routes, menu entries, buttons, row menus, bulk actions, dialogs),
not from what is visible: actions behind a right click or a role are the ones nobody tries.

## The second reader

| # | Level | Check | What it catches |
|---|---|---|---|
| G1 | M | A fresh agent reads the code against this table, before the walk, and names the conditions no row would catch; they become rows. How: `06-second-reader.md`, in this folder | the check nobody thought of |

## Forms and records

| # | Level | Check | What it catches |
|---|---|---|---|
| C1 | Q | Create with only the required fields, then with every field; reload and compare **every** field with what was typed | a value dropped or changed in silence, an amount misread (12,50 saved as 13) |
| C2 | Q | Edit one field that is already filled, with a click and the keyboard as a person does, save, reload, read it again, **in each section that saves by itself**; then **clear** an optional field, save, reload | "Updated" on screen and nothing saved; a cleared value that comes back; new text added to the old one |
| C3 | Q | Wrong data: empty, too long, impossible date (31/02), end before start, zero, negative, comma and point, repeated name or number | a wrong value accepted, a valid one refused, a refusal that does not say why |
| C4 | Q | Every notice and question is read: it names the record, in the user's language, and is true | "undefined", internal numbers, English, a success that did not happen |
| C5 | M | Delete: cancel first, then accept, then look for it; delete something **in use**; create again with the same name | orphans, a refusal without reason, a deleted name that stays taken |
| C6 | M | Open each kind of record and save **without touching anything**, reading what is sent. One row per kind, on a record with every optional field and line field filled (unit, note, discount) | a form that changes data by itself |
| C7 | M | Leave with changes, Back, cancel, "save and continue", create from inside another form | typed work lost, the wrong button's rules |
| C8 | M | Each action by each way in: button, row menu, right click, bulk, keyboard, direct address | the way in that nobody wired |
| C9 | M | Files: upload, preview in a real browser, download, open the result; a wrong type and a big one | a viewer that is blank, an export that is not the screen |

## Risk rows

For anything that moves money, changes a state, gives access or deletes. The recipes are in
`03-bad-conditions.md`, in this folder.

| # | Level | Check | What it catches |
|---|---|---|---|
| R1 | Q if risky, M | Three clicks as fast as a hand gives them: one request, one record | double payment |
| R2 | Q if risky, M | The answer is lost and the person tries again: one record | a payment entered twice |
| R3 | Q if risky, M | A form left open while the same record changes elsewhere, then saved | a paid invoice sent back to pending |
| R4 | Q if risky, M | Two people edit the same record | one erases the other unsaid |
| R5 | Q if risky, M | The same request sent several times at once, straight to the server | limits that hold on screen only |
| R6 | Q if risky, M | The full round of states, back included, and the same action twice in a row | a state nobody can leave, a stale form after a second payment |
| R7 | Q if risky, M | Two records that are each right alone and wrong together (paid quote linked to a paid invoice) | the same money counted twice |
| R8 | Q if risky, M | The action on a record that another one uses, or that somebody just deleted or deactivated. **From both ends:** list what the area's records point at or keep a copy of (the client of an order, the machine of a repair, **a choice of a field, a type, a status**), from the model and not from memory; one row each: delete, deactivate, rename and move it from its own screen or by direct request | records pointing at nothing, an account that comes back to life |
| R9 | Q if risky, M | The action as a role that may not, on screen **and** by direct request | a hidden button over an open door |
| R10 | M | No network, then it returns; a server error on each list and form | "there is nothing" where there was an error, zeros as figures |
| R11 | M | Session ended or access withdrawn while a form is open | work lost, a session that outlives the account |

## Lists and figures

| # | Level | Check | What it catches |
|---|---|---|---|
| L1 | Q | The list opens, with rows, empty, and with a filter that finds nothing | the wrong empty message |
| L2 | M | **Every** column filter one by one, dates included, with a value taken from the rows; then clear | a filter that breaks the list or filters another column |
| L3 | M | Order, second page, search, page size; then what the list **remembers**: with a filter on, and again after clearing it, leave and come back by each road (a record, the menu, another view of the same list, a reload) | the filter that returns, the order across pages |
| L4 | M | One figure followed across list, record, summary, report and export; **every** figure column, with a record in each state it can be in (out, lost, retired, cancelled) | 4 on one screen, 6 on another |
| L5 | M | Totals added by hand from the rows, to the cent, for one real case and one with something missing (no price, no schedule, old records), **before and after editing one row** | a wrong sum, a total that only counts what was edited |
| L6 | F | Generated data against an outside source (holidays, rates, legal rules) | a calendar that is wrong everywhere the same way |
| L7 | M | Whatever has a start and an end, across an edge of time: midnight, month, year, clock change, with each part of it **open and already closed** at the edge; read both sides. Name the two dates below that matter most here and stand on them | hours or money on the wrong day, counted twice or lost |
| L8 | M | **Each figure that depends on others** (free units, balance, hours left, places taken, a count) read right before and right after **every action that moves it**: assign, remove, confirm, send out, take back, cancel, delete. One row per action, with the exact amount it must move by, zero included: `free before 5, after assigning 1: [4] => [4]` | a figure right at the start and at the end and wrong in between, the same unit taken twice |

**Dates to stand on (L7):** last and first day of a month, a week over two months, 31 December and 1 January,
a quarter end, 29 February, the change of the clock. Data dated there is not enough when a page or a rule reads
"today": move the clock of the server **and** of the browser to the same instant, as the project file says, and
check first what day each one gives. One clock alone makes false faults. No way to move both: the row is
`not-tested`, never `pass`.

## Roles

| # | Level | Check | What it catches |
|---|---|---|---|
| P1 | Q | The change as the role that uses it, not only as administrator | a 403 the author never sees |
| P2 | M | Every address of the area as each role: where it ends, which buttons it has | open addresses, redirect loops |
| P3 | Q | What the most limited role that opens the screen **can read**, in the server's answer: which **rows** (whose are they? count them against what that person should see) and which fields. At module, every role | another company's records in a list that looks normal, mail of others in a response |
| P4 | M | Two companies or workspaces, a person in both, a person in one: read and write across | data crossing between customers |
| P5 | M | Change a person's roles, save, reload, sign in as them; a new person signs in and **sees data** | access that says removed and is not |
| P6 | F | Sign in through the real form, with a password the browser fills, and with several companies | sign-in that only works in tests |

## States and looks

| # | Level | Check | What it catches |
|---|---|---|---|
| S1 | Q | Console and failed requests, on every screen, read after it settles | the error nobody reported |
| S2 | Q | Desktop and phone (390 wide, emulated, not a narrow window): nothing off the side, everything reachable | buttons outside the screen |
| S3 | Q | Light and dark, and a screenshot of each **looked at**, scrolled to the end, with a dialog open | black badges, unreadable text, a panel over a dialog |
| S4 | M | Loading: the first second of each screen, on a slow answer | a form that shows empty and then fills, required fields already red |
| S5 | M | Save pressed before the screen finished loading | a half-empty form sent |
| S6 | M | Keyboard: tab order, Enter and Escape inside dialogs, a key held down | one Escape that closes two things |

Measured looks go to `aidex:verify-browser-sonnet`; doubts of taste to `aidex:verify-browser-opus`.
