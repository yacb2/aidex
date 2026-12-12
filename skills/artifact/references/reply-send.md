# The reply names its page, and can be sent to its session (BL-956)

Moved out of `consultation.md` (size cap). The copy and send paths of a consultation page's composer.

Every copy path (the copy button and the send button) puts `# <document.title>` and a blank
line before the reply, so a reply pasted into the wrong session is recognisable. The reply
readers (`save-reply`, `marker_duties_of`, `gallery-reply`) read `###` item heads and `##`
block heads, so the leading line changes nothing for them.

**Sending is opt-in at build time.** The builder emits `<meta name="reply-url" content="<url>">`
only when the page has a work id (`<meta name="work-id">`) and a reply URL is configured: the
environment variable `AIDEX_REPLY_URL` when set and non-empty, else the first line of
`${XDG_CONFIG_HOME:-$HOME/.config}/aidex/reply-url`. The value must match
`^[a-z][a-z0-9+.-]*://[A-Za-z0-9._~/-]*\Z` (no query, no quotes, no trailing newline); anything else gives no meta
and one warning line on stderr. Without the meta the page behaves exactly as before.

With both metas the composer adds a "Enviar a la sesión" / "Send to the session" button beside
each copy button. It runs the copy flow (compose, write to the clipboard, mark items sent), and
only after the clipboard write succeeds opens, through a programmatically clicked anchor,

`<reply-url>?to=<work id>&page=<absolute path of the page file>&bytes=<UTF-8 byte length of the copied text>[&files=<name>,<name>]`

(each value `encodeURIComponent`-encoded). The reply text itself is never in the URL: it
travels on the clipboard, because a URL past about 20 KB never reaches a URL handler. The
handler on the reader's machine (for example a Hammerspoon URL event) must check that the
clipboard holds exactly `bytes` bytes before it pastes, and may use `files` to move the
screenshots the reply references. If the clipboard write fails nothing is opened and the
usual copy-failure fallback shows.

**The building session (BL-996).** Beside the `reply-url` meta the builder also writes
`<meta name="reply-session" content="<name>">`, the name of the Claude Code session that ran
the build, read from `${CLAUDE_CONFIG_DIR:-~/.claude}/sessions/<CLAUDE_PID>.json` (no meta when
`CLAUDE_PID` is unset or not digits, or that file has no `name`). The work id stays what it is
(a BL id, a ticket, a topic); a handler sends to the work id's session and, only when the work
id reaches no session at all, to this one, its handoff `(n)` suffix stripped. Personal sessions
are named `<project>: <topic>`, so a page whose work id is `BL-153` reaches its session only
this way.

**The reply key (BL-986).** Beside every `reply-url` meta the wrap writes
`<meta name="reply-key" content="K">`, K 32 lowercase hex chars, and the composer then makes
`<!-- reply-key: K -->` the second line of every copied reply (after `# <title>`, before the
blank line; no meta, no line). K is kept across rebuilds of the same round of the same work id
(the page on disk has the same `work-id` and `consult-round` as the build) and changes with a
new round, another work id or a page with no valid key; a failing wrap leaves the page and its
key on disk. A handler compares keys only when BOTH the reply and the page file on disk carry a valid key
(a rebuild that only changed the title then does not break the send); otherwise the title line
decides. A key the wrap's input already carries is dropped: the wrap alone sets it.

**Screenshots in an answer box**, only with the `reply-url` meta. Pasting an image into, or
dropping an image file on, any reply textarea converts it to PNG, saves it as a download named
`<safe stem>-<item id or "notas">-<YYYYMMDD-HHMMSS>[-n].png` (safe stem: the page file name
without `.html`, characters outside `[A-Za-z0-9._-]` replaced by `-`, so the download name is
always a plain file name) and inserts, on its own line at the caret,
`![captura](<page dir>/<page stem>-assets/respuestas/<name>)` (`![screenshot](...)` in English).
The FOLDER uses the real page stem (the file name without `.html`, unchanged), the same one a
handler derives from `page=`: the browser puts the file in its download folder, and the URL
handler moves it into `<page dir>/<page stem>-assets/respuestas/`. `files=` lists exactly the
references under that folder, deduplicated. A paste that carries non-blank `text/plain` beside
the image (Word, Excel and Keynote put an image next to copied text) stays a text paste; a paste
with no image is untouched; an image that cannot be converted leaves the box as it was and says
so in the status line.
