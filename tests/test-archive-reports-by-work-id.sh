#!/usr/bin/env bash
# Closing a backlog item moves the consultation pages of its work, and everything that
# belongs to them, from .context/reports/ to reports/_archive/ (BL-993).
#
# A page under reports/ usually names its work only by id (file name slug + <meta
# name="work-id">), with no artifact-anchor, so archive_companions could not find it: one project reached
# 191 closed-work entries and 2.1 GB of shots. Layer: script boundary (close-item.sh on a
# fixture project; save-reply.sh on a fixture page). Read side: save-reply.sh given the old
# path of an archived page uses the archived copy.
#
# Run with: bash tests/test-archive-reports-by-work-id.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SKILLS="$SCRIPT_DIR/../skills"
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }
pass() { printf '  ok: %s\n' "$*"; }

# macOS runs `#!/usr/bin/env bash` scripts under /bin/bash 3.2 when Homebrew's bash is
# not first on PATH; 3.2 misparses a heredoc inside $(...) and every script that
# sources _lib.sh failed (the suite passed under bash 5).
if [[ -x /bin/bash ]]; then
  /bin/bash -n "$SKILLS/conventions/scripts/_lib.sh" 2>/dev/null \
    && pass "_lib.sh parses under /bin/bash" || fail "_lib.sh does not parse under /bin/bash"
fi

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
PROJ="$TMP/proj"; CTX="$PROJ/.context"; R="$CTX/reports"
mkdir -p "$CTX/backlog" "$R/.aidex-artifact-prev"

item() {  # $1 = file, $2 = id, $3 = extra front matter, $4 = status (default open)
  { printf -- '---\ntitle: "T %s"\nid: %s\nstatus: '"${4:-open}"'\npriority: P2\ntype: task\ncreated: 2026-01-01\nupdated: 2026-01-01\n' "$2" "$2"
    [[ -n "$3" ]] && printf '%s\n' "$3"
    printf -- '---\n\nBody.\n'; } > "$CTX/backlog/$1"
}
page() {  # $1 = file name in reports/, $2 = work-id meta ("" = none)
  { printf '<!doctype html><meta charset="utf-8"><title>P</title>\n'
    [[ -n "$2" ]] && printf '<meta name="work-id" content="%s">\n' "$2"
    printf '<h1>P</h1>\n'; } > "$R/$1"
}
exists() { [[ -e "$1" ]]; }

# BL-001: page + spec + body sidecar + shots + prev copies, matched by file name
item 2026-01-01-bl-001-a.md BL-001 ""
page 2026-02-01-bl-001-topic.html ""
echo s > "$R/2026-02-01-bl-001-topic.spec.md"; echo b > "$R/2026-02-01-bl-001-topic.html.body"
mkdir "$R/2026-02-01-bl-001-topic-shots"; echo t > "$R/2026-02-01-bl-001-topic-shots/t.png"
echo r > "$R/.aidex-artifact-prev/2026-02-01-bl-001-topic.reply.md"
echo r > "$R/.aidex-artifact-prev/2026-02-01-bl-001-topic.html"
echo r > "$R/.aidex-artifact-prev/2026-02-01-bl-001-topic-extra.html"
# a prev copy of an unrelated page must stay
echo r > "$R/.aidex-artifact-prev/2026-02-01-bl-0010-other.reply.md"
# BL-002: unrelated file name, matched by the work-id meta (with spaces around it)
item 2026-01-02-bl-002-b.md BL-002 ""
page 2026-02-02-weekly-notes.html "  BL-002 "
# BL-003: matched by ticket key and by review ref; both pages carry no meta
item 2026-01-03-bl-003-c.md BL-003 $'ticket: "issue/ACME-77"\nreview: "pr/backend#12@requested"'
page 2026-02-03-acme-77-plan.html ""
page 2026-02-03-backend-12.html ""
# BL-010 vs BL-0100 boundary: the close of BL-010 must not take bl-0100 (name) nor a meta BL-0100
item 2026-01-04-bl-010-d.md BL-010 ""
page 2026-02-04-bl-0100.html ""
page 2026-02-04-notes.html "BL-0100"
page 2026-02-04-bl-010.html ""
echo s > "$R/2026-02-04-bl-010.spec.md"
echo s > "$R/2026-02-04-bl-0100.spec.md"
# a page of an open item, and one already archived (must be left alone)
page 2026-02-05-bl-500.html ""
mkdir -p "$R/_archive"; page "_archive/keep.html" ""
# BL-011: a page whose stem is a prefix of another work's page (X vs X-notes)
item 2026-01-11-bl-011-h.md BL-011 ""
page 2026-12-01-release.html BL-011
page 2026-12-01-release-notes.html BL-021
echo s > "$R/2026-12-01-release-notes.spec.md"; mkdir "$R/2026-12-01-release-notes-shots"; echo t > "$R/2026-12-01-release-notes-shots/t.png"
echo r > "$R/.aidex-artifact-prev/2026-12-01-release-notes.reply.md"
# BL-007: a page joined by its artifact-anchor (and work id), with spec, shots and prev copy
item 2026-01-07-bl-007-g.md BL-007 ""
{ printf '<!doctype html><meta charset="utf-8"><title>P</title>\n<meta name="artifact-anchor" content="backlog/2026-01-07-bl-007-g.md">\n<meta name="work-id" content="BL-007">\n<h1>P</h1>\n'; } > "$R/2026-02-07-weekly.html"
echo s > "$R/2026-02-07-weekly.spec.md"; mkdir "$R/2026-02-07-weekly-shots"; echo t > "$R/2026-02-07-weekly-shots/t.png"
echo r > "$R/.aidex-artifact-prev/2026-02-07-weekly.reply.md"
# BL-008: anchor only (no work-id meta, unrelated name)
item 2026-01-08-bl-008-i.md BL-008 ""
{ printf '<!doctype html><meta charset="utf-8"><title>P</title>\n<meta name="artifact-anchor" content="backlog/2026-01-08-bl-008-i">\n<h1>P</h1>\n'; } > "$R/2026-02-08-anchor-only.html"
# BL-012 / 013 / 014: several reviews, ticket without a space, empty ticket
item 2026-01-12-bl-012-j.md BL-012 'review: "pr/a#1@requested, pr/b#2@approved"'
page 2026-02-12-a-1.html ""; page 2026-02-12-b-2.html ""
item 2026-01-13-bl-013-k.md BL-013 'ticket:"issue/ABC-5"'
page 2026-02-13-abc-5.html ""
item 2026-01-14-bl-014-l.md BL-014 'ticket: ""'
page 2026-02-14-notes.html ""
# BL-015: done item archived by sweep.sh --apply, not by close-item
item 2026-01-15-bl-015-m.md BL-015 "" done
page 2026-02-15-bl-015.html ""; echo s > "$R/2026-02-15-bl-015.spec.md"
# BL-016: anchored page whose name is taken in reports/_archive: html and spec stay together
item 2026-01-16-bl-016-n.md BL-016 ""
{ printf '<!doctype html><meta charset="utf-8"><title>P</title>\n<meta name="artifact-anchor" content="backlog/2026-01-16-bl-016-n.md">\n<h1>P</h1>\n'; } > "$R/2026-03-01-weekly2.html"
echo s > "$R/2026-03-01-weekly2.spec.md"; echo old > "$R/_archive/2026-03-01-weekly2.html"
# BL-017: meta in the wrong case does not select
item 2026-01-17-bl-017-o.md BL-017 ""
page 2026-03-02-notes2.html "bl-017"
# BL-004: name taken in the archive
item 2026-01-05-bl-004-e.md BL-004 ""
page 2026-02-06-bl-004.html ""; echo s > "$R/2026-02-06-bl-004.spec.md"
echo old > "$R/_archive/2026-02-06-bl-004.html"

cd "$PROJ" || exit 1
close() { bash "$SKILLS/backlog/scripts/close-item.sh" "$@" 2>&1; }
OUT1="$(close BL-001 --status done)"; RC1=$?
A="$R/_archive"
for f in 2026-02-01-bl-001-topic.html 2026-02-01-bl-001-topic.spec.md 2026-02-01-bl-001-topic.html.body \
         2026-02-01-bl-001-topic-shots/t.png .aidex-artifact-prev/2026-02-01-bl-001-topic.reply.md \
         .aidex-artifact-prev/2026-02-01-bl-001-topic.html .aidex-artifact-prev/2026-02-01-bl-001-topic-extra.html; do
  if exists "$A/$f" && ! exists "$R/$f"; then pass "BL-001 close moved $f"; else fail "BL-001 close did not move $f"; fi
done
exists "$R/.aidex-artifact-prev/2026-02-01-bl-0010-other.reply.md" \
  && pass "a prev copy of a longer stem stays" || fail "bl-0010 prev copy was taken by BL-001"
[[ $RC1 -eq 0 && "$OUT1" == *"archived report 2026-02-01-bl-001-topic.html"* ]] \
  && pass "one ok line per moved file, close exits 0" || fail "report line / exit: rc=$RC1 $OUT1"

close BL-002 --status dropped >/dev/null
exists "$A/2026-02-02-weekly-notes.html" && ! exists "$R/2026-02-02-weekly-notes.html" \
  && pass "matched by meta work-id (trimmed) with an unrelated file name" || fail "meta work-id page not moved"

close BL-003 >/dev/null
exists "$A/2026-02-03-acme-77-plan.html" && pass "matched by ticket key" || fail "ticket key page not moved"
exists "$A/2026-02-03-backend-12.html" && pass "matched by review ref repo#n" || fail "review ref page not moved"

close BL-010 >/dev/null
exists "$A/2026-02-04-bl-010.html" && exists "$A/2026-02-04-bl-010.spec.md" \
  && pass "BL-010 moves its own page and spec" || fail "BL-010 page/spec not moved"
if exists "$R/2026-02-04-bl-0100.html" && exists "$R/2026-02-04-bl-0100.spec.md" && exists "$R/2026-02-04-notes.html"; then
  pass "BL-010 does not take bl-0100 (name, spec, meta)"; else fail "BL-010 closed a BL-0100 page"; fi
exists "$R/2026-02-05-bl-500.html" && exists "$A/keep.html" \
  && pass "pages of other work and already archived pages stay" || fail "unrelated page moved"

OUT4="$(close BL-004)"; RC4=$?
if [[ $RC4 -eq 0 && "$(cat "$A/2026-02-06-bl-004.html")" == old ]] && exists "$R/2026-02-06-bl-004.html" \
   && exists "$R/2026-02-06-bl-004.spec.md" && ! exists "$A/2026-02-06-bl-004.spec.md" \
   && [[ "$(grep -c "left behind" <<<"$OUT4")" == 1 && "$OUT4" == *"left behind"*"2026-02-06-bl-004.html"* ]]; then
  pass "a taken head name leaves the WHOLE group in place, one warning; close exits 0"
else fail "collision handling: rc=$RC4 $OUT4"; fi

close BL-011 >/dev/null
if exists "$A/2026-12-01-release.html" && exists "$R/2026-12-01-release-notes.html" && exists "$R/2026-12-01-release-notes.spec.md" \
   && exists "$R/2026-12-01-release-notes-shots/t.png" && exists "$R/.aidex-artifact-prev/2026-12-01-release-notes.reply.md" \
   && ! exists "$A/2026-12-01-release-notes.html"; then
  pass "X closes without taking X-notes (page, spec, shots, prev) of another work"; else fail "X took X-notes' group"; fi

OUT7="$(close BL-007)"
if exists "$A/2026-02-07-weekly.html" && exists "$A/2026-02-07-weekly.spec.md" && exists "$A/2026-02-07-weekly-shots/t.png" \
   && exists "$A/.aidex-artifact-prev/2026-02-07-weekly.reply.md" && ! exists "$CTX/backlog/_archive/2026-02-07-weekly.html" \
   && ! exists "$R/2026-02-07-weekly.html" && ! exists "$R/2026-02-07-weekly.spec.md" && ! exists "$R/2026-02-07-weekly-shots" \
   && ! exists "$R/.aidex-artifact-prev/2026-02-07-weekly.reply.md"; then
  pass "an anchored page with work-id: whole group ends in reports/_archive, none left behind"; else fail "anchored group: $OUT7"; fi
OPEN="$(HOME="$TMP/nohome" AIDEX_OPEN=/usr/bin/true bash "$SKILLS/artifact/scripts/open-page.sh" "$R/2026-02-07-weekly.html" 2>&1)"
[[ "$OPEN" == *"archived page: using $R/_archive/2026-02-07-weekly.html"* ]] \
  && pass "open-page.sh resolves the old path of the archived page" || fail "open-page on old path: $OPEN"
close BL-008 >/dev/null
exists "$A/2026-02-08-anchor-only.html" && ! exists "$CTX/backlog/_archive/2026-02-08-anchor-only.html" \
  && pass "an anchor-only page goes to reports/_archive, not backlog/_archive" || fail "anchor-only page misplaced"

close BL-012 >/dev/null
exists "$A/2026-02-12-a-1.html" && exists "$A/2026-02-12-b-2.html" \
  && pass "a comma list of reviews yields every review ref" || fail "multi-review pages not both moved"
close BL-013 >/dev/null
exists "$A/2026-02-13-abc-5.html" && pass 'ticket:"issue/X" without a space still yields the key' || fail "no-space ticket"
close BL-014 >/dev/null
exists "$R/2026-02-14-notes.html" && pass "an empty ticket adds no id" || fail "empty ticket moved a page"
(. "$SKILLS/conventions/scripts/_lib.sh"
 got="$(item_work_ids "$CTX/backlog/_archive/2026-01-12-bl-012-j.md" | tr '\n' ' ')"; [[ "$got" == "BL-012 a#1 b#2 " ]] || { echo "FAIL: ids $got"; exit 1; }
 got="$(item_work_ids "$CTX/backlog/_archive/2026-01-14-bl-014-l.md" | tr '\n' ' ')"; [[ "$got" == "BL-014 " ]] || { echo "FAIL: empty ids $got"; exit 1; }) \
  && pass "item_work_ids prints exactly the id, ticket key and each review ref" || fail "item_work_ids output"

OUT15="$(bash "$SKILLS/backlog/scripts/sweep.sh" --apply 2>&1)"
exists "$A/2026-02-15-bl-015.html" && exists "$A/2026-02-15-bl-015.spec.md" && ! exists "$R/2026-02-15-bl-015.html" \
  && pass "sweep.sh --apply archives the reports of a done item" || fail "sweep.sh --apply left the page: $OUT15"

close BL-016 >/dev/null
if exists "$R/2026-03-01-weekly2.html" && exists "$R/2026-03-01-weekly2.spec.md" \
   && ! exists "$CTX/backlog/_archive/2026-03-01-weekly2.html" && [[ "$(cat "$A/2026-03-01-weekly2.html")" == old ]]; then
  pass "an anchored page with a taken archive name stays with its spec; backlog close does not move it"; else fail "anchored collision split the group"; fi
close BL-017 >/dev/null
exists "$R/2026-03-02-notes2.html" && pass "meta bl-017 (wrong case) does not select BL-017" || fail "wrong-case meta selected a page"

# a spec with no built page defines a head: its files do not fall to a shorter selected page
mkdir -p "$TMP/b/.context/reports/.aidex-artifact-prev"; BR="$TMP/b/.context/reports"
page_b() { printf '<!doctype html><meta charset="utf-8"><meta name="work-id" content="BL-010"><h1>P</h1>\n' > "$BR/2026-12-01-release.html"; }
page_b; echo s > "$BR/2026-12-01-release-notes.spec.md"; echo r > "$BR/.aidex-artifact-prev/2026-12-01-release-notes.reply.md"
(. "$SKILLS/conventions/scripts/_lib.sh"; archive_reports_by_work_id "$TMP/b/.context" "" BL-010) >/dev/null 2>&1
if exists "$BR/_archive/2026-12-01-release.html" && exists "$BR/2026-12-01-release-notes.spec.md" \
   && exists "$BR/.aidex-artifact-prev/2026-12-01-release-notes.reply.md"; then
  pass "html-less X-notes (spec + prev) stays when X closes"; else fail "X took html-less X-notes files"; fi

# --- save-reply.sh given the old path of an archived page ---
mkdir -p "$TMP/sr/reports/_archive" "$TMP/sr/other/_archive"
printf '<!doctype html><html><body><p>page</p></body></html>\n' > "$TMP/sr/reports/_archive/gone.html"
cp "$TMP/sr/reports/_archive/gone.html" "$TMP/sr/other/_archive/gone.html"
SOUT="$(printf 'hola' | bash "$SKILLS/artifact/scripts/save-reply.sh" "$TMP/sr/reports/gone.html" - 2>&1)"; SRC=$?
if [[ $SRC -eq 0 && "$SOUT" == *"archived page: using $TMP/sr/reports/_archive/gone.html"* \
      && -f "$TMP/sr/reports/_archive/.aidex-artifact-prev/gone.reply.md" && ! -e "$TMP/sr/reports/.aidex-artifact-prev" ]]; then
  pass "save-reply: missing reports/ page falls back to _archive and writes the prev copies beside it"
else fail "save-reply fallback: rc=$SRC $SOUT"; fi
SOUT="$(printf 'hola' | bash "$SKILLS/artifact/scripts/save-reply.sh" "$TMP/sr/other/gone.html" - 2>&1)"
[[ "$SOUT" != *"archived page"* ]] && pass "save-reply: no fallback outside reports/" || fail "fell back outside reports/: $SOUT"
printf '<!doctype html><html><body><p>live</p></body></html>\n' > "$TMP/sr/reports/live.html"
cp "$TMP/sr/reports/live.html" "$TMP/sr/reports/_archive/live.html"
SOUT="$(printf 'hola' | bash "$SKILLS/artifact/scripts/save-reply.sh" "$TMP/sr/reports/live.html" - 2>&1)"
[[ "$SOUT" != *"archived page"* && -f "$TMP/sr/reports/.aidex-artifact-prev/live.reply.md" ]] \
  && pass "save-reply: an existing page is used as given" || fail "existing page redirected: $SOUT"

[[ $failures -eq 0 ]] && { echo "ALL PASS"; exit 0; } || { echo "$failures FAILED"; exit 1; }
