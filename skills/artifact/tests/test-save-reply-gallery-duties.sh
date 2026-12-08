#!/usr/bin/env bash
# BL-632: save-reply.sh must list gallery rows that carry a "Necesita cambios" /
# "Needs changes" verdict or region marks (even on an approved row) as DUTIES,
# and never print "nothing owed" when such rows exist. An approved row with no
# mark is not a duty. Layer: script boundary (stdout of save-reply.sh), the
# only place the owner-visible line is decided.
set -uo pipefail

SKILL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SAVE_REPLY="$SKILL/scripts/save-reply.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }
ok()   { printf '  ok: %s\n' "$*"; }

# save <dir> <reply text>: a fresh page, the reply piped on stdin; stdout in $out.
save() {
  mkdir -p "$1"
  printf '<!doctype html><html><body><p>gallery page</p></body></html>\n' > "$1/page.html"
  out="$(printf '%s' "$2" | bash "$SAVE_REPLY" "$1/page.html" - 2>&1)"
}

ES='## E · La matriz

### x-empty-light-desktop · x · empty · light-desktop

- Aprobada

[mark after 1.7,0.2 33.0x5.6] nota

### x-full-light-desktop · x · full · light-desktop

- Necesita cambios

nota larga

### x-ok-light-desktop · x · ok · light-desktop

- Aprobada
'
save "$TMP/es" "$ES"
[[ "$out" != *"nothing owed"* ]] && ok "es: no 'nothing owed' line" || fail "es: printed 'nothing owed': $out"
[[ "$out" == *"DUTIES the next round owes:"* ]] && ok "es: DUTIES header" || fail "es: no DUTIES header: $out"
[[ "$out" == *"x-empty-light-desktop ["*"region"* ]] && ok "es: marked approved row listed" || fail "es: marked row missing: $out"
[[ "$out" == *"x-full-light-desktop ["*"needs"* ]] && ok "es: needs-changes row listed" || fail "es: needs-changes row missing: $out"
[[ "$out" != *"x-ok-light-desktop"* ]] && ok "es: approved row without marks not listed" || fail "es: approved unmarked row listed: $out"

EN='### y-a-light-desktop · y · a · light-desktop

- Needs changes

say which

### y-b-light-desktop · y · b · light-desktop

- Approved
'
save "$TMP/en" "$EN"
[[ "$out" != *"nothing owed"* && "$out" == *"y-a-light-desktop ["* && "$out" != *"y-b-light-desktop"* ]] \
  && ok "en: Needs changes listed, Approved not" || fail "en: $out"

# A second paste from the same page is appended behind a separator line; the
# gallery parser must not choke on it or lose the first paste's rows.
out="$(printf '%s' "$ES" | bash "$SAVE_REPLY" "$TMP/es/page.html" - 2>&1)"
[[ "$out" == *"APPENDED"* && "$out" == *"x-full-light-desktop ["* && "$out" != *"nothing owed"* ]] \
  && ok "appended save still lists the rows" || fail "appended: $out"

# Control: a reply with nothing owed still says so.
save "$TMP/none" '### z-a-light-desktop · z · a · light-desktop

- Aprobada
'
[[ "$out" == *"nothing owed"* ]] && ok "approved-only reply: nothing owed" || fail "none: $out"

# --- review round 2 (coordinator) -------------------------------------------
# 1. one refused / alternatives row must not drop the other rows' duties.
ALT="$ES
### x-alt-light-desktop-alternatives · x · alt · light-desktop

- Opción B
"
save "$TMP/alt" "$ALT"
[[ "$out" != *"nothing owed"* && "$out" == *"x-full-light-desktop ["* && "$out" != *"unreadable"* ]] \
  && ok "alternatives row (no --rows) parses; other rows still listed" || fail "alt: $out"

# D-c01: with no --rows the labels are unknown, so a first paragraph of two
# bullets on an unpicked alternatives row is notes; it must not crash the save
# (a TypeError escaped gallery_duties_for) or read as unreadable.
ALT2="$ES
### x-alt-light-desktop-alternatives · x · alt · light-desktop

- point one
- point two
"
save "$TMP/alt2" "$ALT2"
[[ "$out" != *"Traceback"* && "$out" != *"[unreadable]"* && "$out" == *"x-full-light-desktop ["* ]] \
  && ok "two note bullets on an unpicked alternatives row (no --rows): no crash, other rows still listed" \
  || fail "alt2: $out"

# U3-1: with no --rows an alternatives row whose first bullet is the kit's
# "Other" label and whose second is the reader's reason keeps its other-verdict
# duty (the reason bullet stays in the notes); it must not demote to plain notes.
for lbl in "Other — see my notes" "Otra — lo explico en las notas"; do
  save "$TMP/alt3-${lbl%% *}" "### x-alt-light-desktop-alternatives · x · alt · light-desktop

- $lbl
- the reason I could not pick
"
  [[ "$out" != *"nothing owed"* && "$out" == *"x-alt-light-desktop-alternatives ["*"other"* ]] \
    && ok "alternatives row '$lbl' + reason bullet (no --rows) keeps the other-verdict duty" \
    || fail "alt3 ($lbl): $out"
done

# N1: the same demotion hit a REVIEW row: an owing first bullet followed by the
# reader's reason bullet must stay the verdict (lenient parse, no --rows).
for lbl in "Needs changes" "Other — see my notes" "Necesita cambios" "Cannot judge"; do
  save "$TMP/n1-${lbl%% *}-${lbl##* }" "### y-a-light-desktop · y · a · light-desktop

- $lbl
- say which
"
  case "$lbl" in "Needs changes"|"Necesita cambios") tag="y-a-light-desktop [needs-changes";; *) tag="y-a-light-desktop [other-verdict";; esac
  [[ "$out" != *"nothing owed"* && "$out" == *"$tag"* ]] \
    && ok "review row '$lbl' + reason bullet keeps its duty (${tag#* })" || fail "n1 ($lbl): $out"
done

# N2: rejecting every alternative owes a rewrite, with or without a reason bullet.
i=0
for body in "- None of them" "- None of them
- what is missing" "- Ninguna"; do
  i=$((i + 1)); save "$TMP/n2-$i" "### x-alt-light-desktop-alternatives · x · alt · light-desktop

$body
"
  [[ "$out" != *"nothing owed"* && "$out" == *"x-alt-light-desktop-alternatives [other-verdict"* \
     && "$out" == *"rejected every alternative"* ]] \
    && ok "alternatives row '${body%%$'\n'*}' owes, in its own wording" || fail "n2 ($body): $out"
done

BAD='### x-full-light-desktop · x · full · light-desktop

- Necesita cambios

nota

### x-empty-light-desktop · x · empty · light-desktop

- Aprobada

[mark after 1.7,0.2 33.0x5.6] nota
dictated sentence after the marks'
save "$TMP/bad" "$BAD"
[[ "$out" != *"nothing owed"* && "$out" == *"[unreadable]"* && "$out" == *"by hand"* ]] \
  && ok "a refused paste prints an unreadable duty, never nothing owed" || fail "bad: $out"

# 2. any answered verdict other than Approved is a duty.
save "$TMP/otra" '### w-a-light-desktop · w · a · light-desktop

- Otra — lo explico en las notas

creo que ya teniamos un filtro
'
[[ "$out" != *"nothing owed"* && "$out" == *"w-a-light-desktop ["* ]] \
  && ok "Otra verdict is a duty" || fail "otra: $out"
save "$TMP/cj" '### w-b-light-desktop · w · b · light-desktop

- Cannot judge
'
[[ "$out" == *"w-b-light-desktop ["* ]] && ok "Cannot judge verdict is a duty" || fail "cj: $out"

# the real echo_lab reply (s1-review): 1 approved+mark, 2 Otra, 3 approved
REAL='## G1 · Estados

### users-list-with-data-light-desktop · users-list · with-data · light-desktop

- Aprobada

cambios menores

[mark after 65.2,27.1 7.9x4.0] otro color

### users-list-filters-access-open-light-desktop · users-list · filters-access-open · light-desktop

- Otra — lo explico en las notas

un filtro custom?

### users-list-filters-status-open-light-desktop · users-list · filters-status-open · light-desktop

- Otra — lo explico en las notas

un filtro custom?

### users-list-actions-menu-active-light-desktop · users-list · actions-menu-active · light-desktop

- Aprobada
'
save "$TMP/real" "$REAL"
n=$(printf '%s\n' "$out" | grep -c '^users-list-')
[[ "$n" == 3 && "$out" != *"nothing owed"* && "$out" != *"actions-menu-active"* ]] \
  && ok "real s1-review shape: three rows listed" || fail "real($n): $out"

# 3. appended pastes: each id once, latest paste wins for a row.
out="$(printf '%s' "$ES" | bash "$SAVE_REPLY" "$TMP/es/page.html" - 2>&1)"
[[ "$(printf '%s\n' "$out" | grep -c '^x-full-light-desktop \[')" == 1 ]] \
  && ok "appended: each id listed once" || fail "dedupe: $out"
LATER='### x-full-light-desktop · x · full · light-desktop

- Aprobada
'
out="$(printf '%s' "$LATER" | bash "$SAVE_REPLY" "$TMP/es/page.html" - 2>&1)"
[[ "$out" != *"x-full-light-desktop ["* && "$out" == *"x-empty-light-desktop ["* ]] \
  && ok "latest paste wins: row turned Aprobada leaves the duties" || fail "latest: $out"

# 4. mixed paste: an ordinary [show-me] item plus a gallery row.
save "$TMP/mixed" '### Q1 · Q1

- [show-me]
- Yes

no entiendo

### x-full-light-desktop · x · full · light-desktop

- Necesita cambios

nota
'
[[ "$out" == *"Q1 [show-me]"* && "$out" == *"x-full-light-desktop ["* ]] \
  && ok "mixed paste: show-me and gallery duties both print" || fail "mixed: $out"

# BL-719 D-c05: a '## ' line inside an ORDINARY item's notes is a note, so it
# neither ends that item's block nor loses the gallery row's duties.
if python3 - "$SKILL/scripts/dash" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import save_reply
text = """### x-full-light-desktop · x · full · light-desktop

- Necesita cambios

nota

[mark after 1.0,1.0 5.0x5.0] aqui

### q1 · Pregunta

- Si

## titulo en nota
mas
"""
d = save_reply.gallery_duties_for(text, ordinary={"q1"})
assert d and all("unreadable" not in str(x) for x in d), d
assert {x[1] for x in d} == {"needs-changes", "region-marks"}, d
PY
then ok "a '## ' note line in an ordinary item keeps the gallery row's duties"
else fail "an ordinary item's '## ' note line lost or broke the gallery duties"; fi

# BL-718 left-alone: the ordinary-item duty readers end a block on the shared
# heading rule (reply_defect.is_block_head), like the gallery readers: a '## '
# line with no ' ·' separator is the reader's note, so a mark under it is
# still the item's, while a real '## G2 · ...' heading ends the block.
if PYTHONPATH="$SKILL/scripts/dash" python3 - <<'PY'
import check_artifact as ca
note = "### q1 \u00b7 Pregunta\n\n- Si\n\n## titulo en nota\n\n- [show-me]\n"
assert ca.marker_duties_of(note) == [("q1", ["show-me"])], ca.marker_duties_of(note)
head = "### q1 \u00b7 Pregunta\n\n- Si\n\n## G2 \u00b7 Otro\n\n- [show-me]\n"
assert ca.marker_duties_of(head) == [], ca.marker_duties_of(head)
assert ca.defect_reports_of("### q1 \u00b7 P\n\n## nota\n\n#### Page problem\n\nroto\n") == {"q1": "roto"}
# the composer's empty-title head (`### q2 ·`, trailing space trimmed) opens its own block
empty = "### q1 \u00b7 Uno\n\n- Si\n\n### q2 \u00b7\n\n- [show-me]\n"
assert ca.marker_duties_of(empty) == [("q2", ["show-me"])], ca.marker_duties_of(empty)
# a reader's own `### two words · x` line is no item head and no block end: a mark under
# it stays the enclosing item's (an extra duty is safer than a dropped one)
own = "### q1 \u00b7 Uno\n\n### Tema largo \u00b7 detalle\n\n- [show-me]\n"
assert ca.marker_duties_of(own) == [("q1", ["show-me"])], ca.marker_duties_of(own)
# reply_blocks (the answer reader) agrees: the mark under a plain '## ' line is q1's,
# so q1 is provisional, not answered
plain = "### q1 \u00b7 Uno\n\n- Si\n\n## mi nota\n\n- [show-me]\n"
assert ca._reply_has_answer(plain, "q1") is False
real = "### q1 \u00b7 Uno\n\n- Si\n\n## G2 \u00b7 Otro\n\n- [show-me]\n"
assert ca._reply_has_answer(real, "q1") is True
# a hashed chat-form head (`## Q2:` / `### Q2:`) still ends the previous item's block
ids = ("Q1", "Q2")
for h in ("##", "###"):
    blank = "### Q1:\n\n%s Q2:\n- A\n" % h
    assert ca._reply_has_answer(blank, "Q1", ids) is False, h
    assert ca._reply_has_answer("### Q1:\n- A\n\n%s Q2:\n- [show-me]\n" % h, "Q1", ids) is True, h
# the answer reader keeps the text under a reader's own `### two words · x` line in q1
assert ca._reply_has_answer("### q1 \u00b7 Uno\n\n### Tema largo \u00b7 detalle\n\n- [show-me]\n", "q1") is False
assert ca._reply_has_answer("### q1 \u00b7 Uno\n\n### Tema largo \u00b7 detalle\n\n- Si\n", "q1") is True
PY
then ok "an ordinary item's block ends at a '## ... · ' heading, not at a plain '## ' note line"
else fail "the ordinary-item duty readers still end a block at every '## ' line"; fi

# BL-752: the gallery readers end a row's block on the same heading rule as the
# gate (reply_defect.is_block_head): a reader's own `### Tema largo · detalle`
# line inside a row's notes is a note, so the marks after it stay the row's.
if python3 - "$SKILL/scripts/dash" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import save_reply
text = """### x-full-light-desktop · x · full · light-desktop

- Necesita cambios

### Tema largo · detalle

nota

[mark after 1.0,1.0 5.0x5.0] aqui
"""
d = save_reply.gallery_duties_for(text)
assert {x[1] for x in d} == {"needs-changes", "region-marks"}, d
# after the marks the same line ends the row: its text is no note after the marks (case D)
after = """### x-full-light-desktop \u00b7 x \u00b7 full \u00b7 light-desktop

- Aprobada

nota

[mark after 1.0,1.0 5.0x5.0] aqui

### Tema largo \u00b7 detalle

texto
"""
d = save_reply.gallery_duties_for(after)
assert [x[1] for x in d] == ["region-marks"], d
PY
then ok "BL-752: a '### two words · x' line in a gallery row's notes ends no block"
else fail "BL-752: a reader's own '### Tema largo · detalle' line cut the gallery row"; fi

# BL-753: the answer reader keeps the text after the colon of a hashed chat head.
if PYTHONPATH="$SKILL/scripts/dash" python3 - "$SKILL/scripts" <<'PY'
import check_artifact as ca
assert ca._reply_has_answer("### Q2: mejor B\n", "Q2", ("Q2",)) is True
# both follow chat_any (an optional `##`/`###` prefix), not a stricter head
assert ca._reply_has_answer("## Q2: si\n", "Q2", ("Q2",)) is True
assert ca._reply_has_answer("### Q2 · Titulo\n", "Q2", ("Q2",)) is False   # a title is no answer
# a hashed colon head is a chat-form answer like bare `Q2:` (chat_any), in every
# reader: not a bare pick, and its first line is the answer, not a note
assert ca._picked_only("### Q2: - Opcion A\n", "Q2", ("Q2",)) is None
assert ca._picked_only("Q2: - Opcion A\n", "Q2", ("Q2",)) is None
import sys; sys.path.insert(0, sys.argv[1]); import spec_verbs as sv
assert sv._reply_answer("### Q2: Opcion A\n", "Q2", ("Q2",), ["Opcion A", "Opcion B"]) \
    == sv._reply_answer("Q2: Opcion A\n", "Q2", ("Q2",), ["Opcion A", "Opcion B"]), \
    sv._reply_answer("### Q2: Opcion A\n", "Q2", ("Q2",), ["Opcion A", "Opcion B"])
# the answer text reaches proposal expiry too: a reply under a group heading
assert ca.reply_blocks("## G \u00b7 g\n\n### Q2: keep A\n", "Q2", ("Q2",))[-1][0][0].strip() == "keep A"
PY
then ok "BL-753: '### Q2: mejor B' counts as Q2's answer"
else fail "BL-753: the text after a hashed chat head's colon was dropped"; fi

# BL-756: a hashed (or bare) chat head of an ordinary item after a gallery row
# with region marks must not make the gallery chunk unreadable.
if python3 - "$SKILL/scripts/dash" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import save_reply
row = """### x-full-light-desktop · x · full · light-desktop

- Necesita cambios

nota

[mark after 1.0,1.0 5.0x5.0] aqui

"""
for tail in ("### Q2: vale\n", "Q2: vale\n"):
    d = save_reply.gallery_duties_for(row + tail, ordinary={"Q2"})
    assert {x[1] for x in d} == {"needs-changes", "region-marks"}, (tail, d)
# BEFORE the marks a chat-form line of an ordinary id is the row's own note: the
# marks (and a later verdict) stay the row's (cases A, B, C, E)
H = "### x-full-light-desktop \u00b7 x \u00b7 full \u00b7 light-desktop\n\n"
M = "[mark after 1.0,1.0 5.0x5.0] aqui\n"
cases = [
    ("A", H + "- Aprobada\n\nQ2: ver arriba\n\n" + M, {"Q2"}, {"region-marks"}),
    ("B", H + "- Necesita cambios\n\nQ2: ver arriba\n\n" + M, {"Q2"}, {"needs-changes", "region-marks"}),
    ("C", H + "- Aprobada\n\nnotes: el borde\n\n" + M, {"notes"}, {"region-marks"}),
    # E: only the marks are pinned; the verdict after a note line is a
    # separate parser limit (a first-bullet-only verdict), not this contract
    ("E", H + "Q2: algo\n\n- Necesita cambios\n\n" + M, {"Q2"}, {"region-marks"}),
]
for name, text, ordn, want in cases:
    d = save_reply.gallery_duties_for(text, ordinary=ordn)
    tags = {x[1] for x in d}
    assert (want <= tags) if name == "E" else (tags == want), (name, d)
PY
then ok "BL-756: a chat head of an ordinary item after marked gallery rows keeps the duties"
else fail "BL-756: a chat head after a gallery row's marks made the chunk unreadable"; fi

# BL-757: a CRLF stdin paste with an empty-title head reads as the same item
# for save-reply and the gate.
save "$TMP/crlf" "$(printf '### q1 \xc2\xb7 Uno\r\n\r\n- Si\r\n\r\n### q2 \xc2\xb7\r\n\r\n- [show-me]\r\n')"
[[ "$out" == *"q2 [show-me]"* && "$out" != *"q1 [show-me]"* ]] \
  && ok "BL-757: a CRLF paste with an empty-title head names q2" || fail "BL-757: crlf: $out"

# BL-755: gallery_duties_for reads the same live reply as marker_duties_of: a
# later FULL paste of the same round supersedes the earlier ones, so a verdict
# the reader withdrew there is not owed; a paste that still holds the row keeps
# it, and a `duty` separator (a rebuilt page) withdraws nothing.
if PYTHONPATH="$SKILL/scripts/dash" python3 - <<'PY'
import save_reply, check_artifact as ca
ROW = ("## G1 \u00b7 Galeria\n\n### x-full-light-desktop \u00b7 x \u00b7 full \u00b7 light-desktop\n\n"
       "- Necesita cambios\n\nel borde\n\n")
WITHOUT = "## G1 \u00b7 Galeria\n\n### Q3 \u00b7 Tres\n\nvale\n"
def sep(mode): return "<!-- reply saved 2026-10-09 page:abc %s -->\n" % mode
tags = lambda t: [x[:2] for x in save_reply.gallery_duties_for(t)]
assert tags(ROW + sep("same-round") + WITHOUT) == [], tags(ROW + sep("same-round") + WITHOUT)
assert tags(ROW + sep("same-round") + ROW) == [("x-full-light-desktop", "needs-changes")]
BAD = ROW + "[mark garbage]\n"
assert ("x-full-light-desktop", "needs-changes") in tags(ROW + sep("same-round") + BAD)
assert ("(gallery)", "unreadable") in tags(ROW + sep("same-round") + BAD)
assert tags(BAD + sep("same-round") + WITHOUT) == [("(gallery)", "unreadable")], tags(BAD + sep("same-round") + WITHOUT)
assert tags(ROW + sep("duty") + WITHOUT) == [("x-full-light-desktop", "needs-changes")]
# with BL-756: a same-round paste readable only because the chat head after the
# marks is an ordinary item's still supersedes; without `ordinary` it is refused
# and the earlier verdict comes back (fail closed)
S2 = ("## G1 \u00b7 Galeria\n\n### x-full-light-desktop \u00b7 x \u00b7 full \u00b7 light-desktop\n\n"
      "- Aprobada\n\n[mark after 1.0,1.0 5.0x5.0] aqui\n\n### Q2: vale\n")
got = [x[:2] for x in save_reply.gallery_duties_for(ROW + sep("same-round") + S2, {"Q2"})]
assert got == [("x-full-light-desktop", "region-marks")], got
assert ("x-full-light-desktop", "needs-changes") in tags(ROW + sep("same-round") + S2)
PY
then ok "BL-755: gallery duties follow same-round supersession"
else fail "BL-755: gallery_duties_for ignored same-round supersession"; fi

# BL-761: the page-defect text the duty quotes comes from the same live reply
# as the marks: a later FULL paste of the same round supersedes the earlier
# one's report (a withdrawn text is never quoted); a `duty` separator (a
# rebuilt page) supersedes nothing, so the older text is still read.
if PYTHONPATH="$SKILL/scripts/dash" python3 - <<'PY'
import save_reply, check_artifact as ca
HEAD = "## G1 · Grupo\n\n### q1 · Uno\n\n- Si\n- [page-defect]\n"
def rep(t): return HEAD + "\n#### Page problem\n\n%s\n" % t
def sep(mode): return "<!-- reply saved 2026-10-12 page:abc %s -->\n" % mode
def duty(t):
    rows = [d[2] for d in save_reply.duties_for(t) if d[:2] == ("q1", "page-defect")]
    assert len(rows) == 1, (t, rows)
    return rows[0]
ab = rep("texto A") + sep("same-round") + rep("texto B")
assert ca.defect_reports_of(ab) == {"q1": "texto B"}, ca.defect_reports_of(ab)
assert "texto B" in duty(ab) and "texto A" not in duty(ab), duty(ab)
withdrawn = rep("texto A") + sep("same-round") + HEAD
assert ca.defect_reports_of(withdrawn) == {}, ca.defect_reports_of(withdrawn)
assert "texto A" not in duty(withdrawn) and ': "' not in duty(withdrawn), duty(withdrawn)
kept = rep("texto A") + sep("duty") + HEAD
assert ca.defect_reports_of(kept) == {"q1": "texto A"}, ca.defect_reports_of(kept)
assert "texto A" in duty(kept), duty(kept)
PY
then ok "BL-761: the page-defect quote follows same-round supersession"
else fail "BL-761: a superseded same-round paste's page-defect text was quoted"; fi

# A same-round withdrawal is announced, never silent: withdrawn_for names the
# gallery duty the later full paste dropped, and nothing when the row is kept,
# the separator is a round end, or the earlier paste was refused.
if PYTHONPATH="$SKILL/scripts/dash" python3 - <<'PY'
import save_reply
ROW = ("## G1 · Galeria\n\n### x-full-light-desktop · x · full · light-desktop\n\n"
       "- Necesita cambios\n\nel borde\n\n")
WITHOUT = "## G1 · Galeria\n\n### Q3 · Tres\n\nvale\n"
def sep(mode): return "<!-- reply saved 2026-10-09 page:abc %s -->\n" % mode
w = save_reply.withdrawn_for
assert w(ROW + sep("same-round") + WITHOUT) == [("x-full-light-desktop", "needs-changes")], w(ROW + sep("same-round") + WITHOUT)
assert w(ROW + sep("same-round") + ROW) == []
assert w(ROW + sep("duty") + WITHOUT) == []
assert w(ROW + "[mark garbage]\n" + sep("same-round") + WITHOUT) == []
PY
then ok "withdrawn_for: a gallery duty a same-round paste dropped is named"
else fail "withdrawn_for: gallery withdrawal not named, or named when it should not be"; fi

if PYTHONPATH="$SKILL/scripts/dash" python3 - <<'PY'
import check_artifact as ca
assert ca.marker_duties_of("### q1 \u00b7 Uno\n\n- [debug]\n") == []
assert ca.marker_duties_of("### q1 \u00b7 Uno\n\n- [debug]\n- [show-me]\n") == [("q1", ["show-me"])]
PY
then ok "BL-758: an unknown '- [word]' line is no mark duty"
else fail "BL-758: marker_duties_of counted an unknown '- [word]' as a mark"; fi

# BL-957: [go-deep] and [investigate] print their own duty lines.
save "$TMP/gd" '### Q1 · Q1

- [go-deep]

### Q2 · Q2

- [investigate]
'
q1l="$(printf '%s\n' "$out" | grep '^Q1 ')"; q2l="$(printf '%s\n' "$out" | grep '^Q2 ')"
[[ "$q1l" == "Q1 [go-deep]: "*"sources"* && "$q1l" != *"command"* ]] \
  && ok "BL-957: the go-deep duty line is its own and promises no command" || fail "BL-957: go-deep line wrong: $q1l"
[[ "$q2l" == "Q2 [investigate]: "*"sources"* ]] \
  && ok "BL-957: the investigate duty line is its own" || fail "BL-957: investigate line wrong: $q2l"
# Stacked with 3+ asks: the stacked duty prints, and the source duty keeps its own line (the gate demands it still).
save "$TMP/gds" '### Q1 · Q1

- [go-deep]
- [explain-why]
- [explain-state]
'
[[ "$out" == *"Q1 [3+ asks"* && "$out" == *"Q1 [go-deep]: "*"sources"* ]] \
  && ok "BL-957: a stacked item still prints the go-deep source duty" || fail "BL-957: stacked go-deep source duty missing: $out"
save "$TMP/gds2" '### Q1 · Q1

- [investigate]
- [explain-why]
- [explain-state]
'
[[ "$out" == *"Q1 [investigate]: "*"sources"* ]] \
  && ok "BL-957: a stacked item still prints the investigate source duty" || fail "BL-957: stacked investigate source duty missing: $out"
# Not stacked: no duplicate line.
save "$TMP/gds3" '### Q1 · Q1

- [go-deep]
- [explain-why]
'
[[ "$(printf '%s\n' "$out" | grep -c 'Q1 \[go-deep\]')" == 1 ]] \
  && ok "BL-957: an unstacked go-deep prints once" || fail "BL-957: duplicate go-deep line: $out"

# BL-956: every copied reply starts with `# <page title>` and a blank line. Each reply
# reader must give the same duties and blocks with the line as without it.
norm() { sed "s#$TMP/[a-z0-9]*/#DIR/#g"; }
TITLED_BODIES=(
'### Q1 · Q1

- [go-deep]

### Q2 · Q2

- [investigate]
'
"$ES"
'## G · Bloque

### Q1 · Uno

- Opcion A

nota larga

## Aceptadas

- Q9 · Nueve: Opcion
')
n=0
for body in "${TITLED_BODIES[@]}"; do
  n=$((n + 1))
  save "$TMP/plain$n" "$body"; plain_out="$(printf '%s' "$out" | norm)"
  save "$TMP/titled$n" "$(printf '# BL-956 · A page title\n\n%s' "$body")"; titled_out="$(printf '%s' "$out" | norm)"
  [[ "$plain_out" == "$titled_out" && -n "$titled_out" ]] \
    && ok "BL-956: save-reply prints the same with the title line (reply $n)" \
    || fail "BL-956: the title line changed save-reply's output (reply $n): plain=[$plain_out] titled=[$titled_out]"
  if python3 - "$SKILL" "$body" <<'PY'
import sys
sys.path.insert(0, sys.argv[1] + "/scripts/dash")
import check_artifact as ca
body = sys.argv[2]
titled = "# BL-956 \u00b7 A page title\n\n" + body
assert ca.marker_duties_of(titled) == ca.marker_duties_of(body)
PY
  then ok "BL-956: marker_duties_of is unchanged by the title line (reply $n)"
  else fail "BL-956: marker_duties_of read the title line as part of a block (reply $n)"; fi
done
# The title line is no block: a title that looks like an item head still opens no item.
if python3 - "$SKILL" <<'PY'
import sys
sys.path.insert(0, sys.argv[1] + "/scripts/dash")
import check_artifact as ca
assert ca.marker_duties_of("# BL-956 \u00b7 Q1 [go-deep]\n\n- [show-me]\n") == []
PY
then ok "BL-956: a bare title line carries no duty"; else fail "BL-956: a title line was read as a duty"; fi

echo
[[ $failures -eq 0 ]] && { echo "test-save-reply-gallery-duties: PASS"; exit 0; }
echo "test-save-reply-gallery-duties: $failures FAIL"; exit 1
