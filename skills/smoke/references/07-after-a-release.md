# After a release: a look at production

The only step of this skill that opens production, and it only looks. It answers one question in five
minutes: does what was just published work for a person who signs in now. It finds what no local copy
shows: a missing variable, a file that was not published, an old build, a migration that did not run.
It does not repeat the smoke, which was done before the release on a local copy.

## Contents

- [What keeps it from writing](#what-keeps-it-from-writing)
- [Set it up once per project](#set-it-up-once-per-project)
- [The look](#the-look)
- [When something is wrong](#when-something-is-wrong)

## What keeps it from writing

1. **The account can only read. This is the guard that counts**: the server enforces it, whatever the browser
   does. A user of its own for this step; never the account of a person, never an administrator. Do not trust
   the name of its role: count its permissions to add, change and delete, and look again at every release.
   It must not show either: an account inside a customer's company appears in their lists of people, counts as
   one more user, and gets their mail. Mark it as internal, or give it a company of its own.
2. **The browser cuts the writes of the page.** `look()` of `scripts/look.mjs` lets out reads and, while it
   signs in, the POST to the sign-in address. The rest is stopped, and listed in `page.cut` unless the page
   was being left. Three things still get out:
   - a socket that a web worker opens;
   - a sign-in address that redirects its POST, which sends the password on: give the final one;
   - a write in flight at the instant of closing: go to `about:blank` before closing the page or the browser,
     and never close with `runBeforeUnload`.

   Do not add `page.route` with `continue` or `fetch` to this page, nor use `page.request`: both go past the
   guard. An app that renews its session with a POST will sign the account out: that is the guard, not a fault.
3. **Nothing is pressed** but links, tabs, filters and "next page".

A few reads write by themselves: a clock that closes yesterday's shift when it is asked, a "mark as seen"
on opening, an address like `?action=delete`. Find them in the code, name them in the project file and do not
open them.

## Set it up once per project

**The project may already have its own script for this** (look for `smoke_prod` or a "probe" account in its
scripts and deployment notes). Then run that one, name it in the project file, and add only what the list
below has and it lacks. What follows is for a project without one.

An account in production is made only with the user's go, and a password is never asked for in the chat. Give
them the exact steps, then write in the project file, under "After a release", the address,
the account, the command that reads the password, the exact address of the sign-in request, the screens,
and the reads that write.

| Where the password lives | Command in the project file |
|---|---|
| Keychain of the Mac | `["security", "find-generic-password", "-s", "<service>", "-a", "<account>", "-w"]` |
| 1Password | `["op", "read", "op://<vault>/<item>/password"]` |

To save it in the Keychain without it reaching the chat or the history, the user runs in their own terminal
`security add-generic-password -s <service> -a <account> -w` and types it when asked.

The script reads it and hands it to the form. Never run that command by itself, print its result, or put it
in a file, a table or a brief. Storage state, traces and HAR files hold the session, and `DEBUG=pw:api` prints
what is typed: use none of them.

**Not set up yet:** look at what needs no account (the sign-in screen, its version, the public pages), and
list the rest as `not-tested: no account to look with`.

## The look

Only after a release that the user asked for, and once the published version answers.

```js
import { start, go } from "<skill>/scripts/walk.mjs";
import { look } from "<skill>/scripts/look.mjs";
const b = await start("<folder with playwright>");
const p = await look(b, { origin, signInAt: ["/api/login/"], password: ["security", "..."], signIn });
// ... the look ...
await p.goto("about:blank"); await b.close();
```

1. The version on screen, or its build number, is the one just published.
2. The account signs in through the real form.
3. The main screens, five to eight, the most used first and whatever this release changed: each shows its
   data, not an empty list or an error. Open one record and one file.
4. One figure is the same on two screens.
5. One of those screens at phone width.
6. `page.errs` is empty, but for the errors that the guard causes. In `page.cut`, a write to the app that a
   screen tries by itself on opening is a finding; reports to an error monitor or to analytics are not.
7. The project's error monitor, when it has one: list what last happened **after** the release.

**It must not look like a person in trouble.** Its requests carry `smoke-look` in the user agent, so the access
log tells them apart. Never send what is known to fail: it opens a real alert and mails somebody. If the look
did cause an error on the server, say so in the report, with the time and the address.

Same rules as any row: evidence for a pass, and what was not looked at is listed. The data are real: no name,
email or figure of a person leaves the machine, and the screenshots stay in a folder that git ignores.

## When something is wrong

Look at it a second time, alone. Then say it at once, before finishing the rest: what a person sees, on which
screen, since when. Going back to the last version or publishing a fix is the decision of the user. Never
repair anything from here, and never try a write "to see if it works".
