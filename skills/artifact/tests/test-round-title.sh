#!/usr/bin/env bash
# test-round-title.sh — BL-974: on a consultation page the round sits beside the
# title in one fixed shape: `<title>` and the masthead `<h1>` start with
# `<id> · ronda N · ` (`round N` off Spanish; no id: `ronda N · `), and the
# masthead eyebrow names the round (the wrap writes it `<id> · ronda N`; an
# author's own eyebrow only has to name a round). check-artifact's
# `consult-round-eyebrow` FAILs a consultation page that lacks any of them.
#
# Layers, two. CLI: the wrap composes title/h1/eyebrow and check-artifact judges
# the page, so the real spec_build.py -o, wrap-report.sh and check-artifact.sh are
# the lowest layer that sees both. Unit tables (python, imported from
# wrap_report): the pure text rules (`with_round_clause`, `visible_text`,
# `put_round_in_masthead`), where one table row per input is cheaper than a page
# per input. No browser.
#
# Run with: bash skills/artifact/tests/test-round-title.sh

set -uo pipefail
# The owner's reply-url config must not leak into the pages this test builds.
export XDG_CONFIG_HOME=/nonexistent-aidex-test-config; unset AIDEX_REPLY_URL

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
BUILD="$HERE/../scripts/spec_build.py"
CHECK="$HERE/../scripts/check-artifact.sh"

PASS=0 FAIL=0
ok()  { printf '  ok: %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf '  FAIL: %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
R="$TMP/proj/.context/reports"; mkdir -p "$R"

# spec FILE LANG MASTHEAD_ATTRS TITLE [consult|read]; the body follows LANG (a
# mixed-language page is refused by the builder)
spec() {
  local stand="A short standfirst for the page under test." q="Ana opens the project and sees no Delete button. Allow it?" yes="Allow it" no="Keep it" read="Nothing to decide here."
  if [[ "$2" == es ]]; then
    stand="Una página de prueba con un párrafo corto para la portada de la consulta."
    q="Ana abre el proyecto y no ve el botón de borrar en la lista de la pantalla. ¿Se lo permitimos a ella?"
    yes="Permitirlo"; no="Mantenerlo"; read="No hay nada que decidir aquí, es un informe de lectura."
  fi
  {
    printf '::: masthead {lang=%s visual="none: test" %s}\n# %s\n\n%s\n:::\n\n' "$2" "$3" "$4" "$stand"
    if [[ "${5:-consult}" == consult ]]; then
      printf '::: group {#G1 title="One"}\n::: item {#Q1 title="Pick"}\n%s\n\n- %s {recommended}\n- %s\n:::\n:::\n\n::: notes {title="More"}\n:::\n' "$q" "$yes" "$no"
    else
      printf '## Findings\n\n%s\n' "$read"
    fi
  } > "$1"
}
tags() { grep -o '<title>[^<]*\|<h1>[^<]*\|class="eyebrow"[^>]*>[^<]*' "$1" 2>/dev/null | tr '\n' '|'; }
has() { grep -qF -- "$2" "$1" 2>/dev/null; }
# fails FILE -> 0 when check-artifact prints a consult-round-eyebrow FAIL for it
# fails FILE REASON -> 0 when check-artifact prints a consult-round-eyebrow FAIL naming REASON
fails() { local o; o="$(bash "$CHECK" "$1" 2>&1)"; grep 'FAIL \[consult-round-eyebrow\]' <<<"$o" | grep -F -- "$2" >/dev/null; }
# passes FILE -> 0 only on a clean run: rc 0 and the "contract OK" line (a crashed checker prints neither)
passes() { local o; o="$(bash "$CHECK" "$1" 2>&1)"; local rc=$?; [[ $rc -eq 0 ]] && grep -q 'artifact contract OK' <<<"$o"; }

echo "== the builder puts the round beside the title =="
spec "$TMP/a.spec.md" es 'work-id="BL-950"' "Una página"
A="$R/2026-12-08-bl-950-a.html"
python3 "$BUILD" "$TMP/a.spec.md" -o "$A" >"$TMP/a.out" 2>&1 || bad "es+id did not build: $(cat "$TMP/a.out")"
has "$A" '<title>BL-950 · ronda 1 · Una página</title>' && has "$A" '<h1>BL-950 · ronda 1 · Una página</h1>' \
  && ok "es with work-id: <title> and <h1> are '<id> · ronda 1 · <title>'" || bad "es+id was: $(tags "$A")"
has "$A" 'class="eyebrow" data-wrap-eyebrow>BL-950 · ronda 1<' \
  && ok "es: a masthead with no eyebrow= gets '<id> · ronda 1'" || bad "es eyebrow was: $(tags "$A")"

spec "$TMP/e.spec.md" en 'work-id="BL-951"' "A page"
E="$R/2026-12-08-bl-951-e.html"
python3 "$BUILD" "$TMP/e.spec.md" -o "$E" >"$TMP/e.out" 2>&1 || bad "en+id did not build: $(cat "$TMP/e.out")"
has "$E" '<title>BL-951 · round 1 · A page</title>' && has "$E" '<h1>BL-951 · round 1 · A page</h1>' && has "$E" 'class="eyebrow" data-wrap-eyebrow>BL-951 · round 1<' \
  && ok "en with work-id: the word is 'round'" || bad "en+id was: $(tags "$E")"

spec "$TMP/n.spec.md" es '' "Sin id"
N="$TMP/noid.html"
python3 "$BUILD" "$TMP/n.spec.md" -o "$N" >"$TMP/n.out" 2>&1 || bad "es no id did not build: $(cat "$TMP/n.out")"
has "$N" '<title>ronda 1 · Sin id</title>' && has "$N" '<h1>ronda 1 · Sin id</h1>' && has "$N" 'class="eyebrow" data-wrap-eyebrow>ronda 1<' \
  && ok "no work-id: 'ronda 1 · <title>' and eyebrow 'ronda 1'" || bad "no id was: $(tags "$N")"

spec "$TMP/m.spec.md" en '' "Plain"
M="$TMP/noid-en.html"
python3 "$BUILD" "$TMP/m.spec.md" -o "$M" >"$TMP/m.out" 2>&1 || bad "en no id did not build"
has "$M" '<title>round 1 · Plain</title>' && ok "en, no work-id: 'round 1 · <title>'" || bad "en no id was: $(tags "$M")"

echo "== an author eyebrow is never rewritten; a round word in the title is content =="
spec "$TMP/x.spec.md" es 'work-id="BL-952" eyebrow="Ronda 1 · BL-952 a mano"' "Todo lo de la ronda 12"
X="$R/2026-12-08-bl-952-x.html"
python3 "$BUILD" "$TMP/x.spec.md" -o "$X" >"$TMP/x.out" 2>&1 || bad "author eyebrow did not build: $(cat "$TMP/x.out")"
[[ "$(grep -o 'class="eyebrow"' "$X" | wc -l | tr -d ' ')" == 1 ]] && has "$X" 'class="eyebrow">Ronda 1 · BL-952 a mano<' && ok "the author's eyebrow is kept as written" || bad "eyebrow was: $(tags "$X")"
has "$X" '<h1>BL-952 · ronda 1 · Todo lo de la ronda 12</h1>' \
  && ok "'ronda 12' inside the author's title is left alone" || bad "title content was: $(tags "$X")"

spec "$TMP/k.spec.md" es 'work-id="BL-954"' "BL-954: Con dos puntos"
K="$R/2026-12-08-bl-954-k.html"
python3 "$BUILD" "$TMP/k.spec.md" -o "$K" >"$TMP/k.out" 2>&1 || bad "id-led title did not build: $(cat "$TMP/k.out")"
has "$K" '<title>BL-954 · ronda 1 · Con dos puntos</title>' && has "$K" '<h1>BL-954 · ronda 1 · Con dos puntos</h1>' \
  && ok "a title that already starts with the id keeps it once, then the clause" || bad "id-led title was: $(tags "$K")"

echo "== a rebuild keeps one clause; round 2 replaces it =="
python3 "$BUILD" "$TMP/a.spec.md" -o "$A" >"$TMP/a2.out" 2>&1 || bad "rebuild failed: $(cat "$TMP/a2.out")"
has "$A" '<title>BL-950 · ronda 1 · Una página</title>' && ! has "$A" 'ronda 1 · ronda' \
  && ok "an unanswered rebuild stays round 1, one clause" || bad "rebuild was: $(tags "$A")"
# the reply that closes round 1, then round 2 (same path the reader-round test uses)
echo "reply" > "$TMP/reply.md"
bash "$HERE/../scripts/save-reply.sh" "$A" "$TMP/reply.md" >"$TMP/sr.out" 2>&1 || bad "save-reply failed: $(cat "$TMP/sr.out")"
python3 "$BUILD" "$TMP/a.spec.md" -o "$A" --new-round >"$TMP/a3.out" 2>&1 || bad "round 2 build failed: $(cat "$TMP/a3.out")"
has "$A" '<title>BL-950 · ronda 2 · Una página</title>' && has "$A" '<h1>BL-950 · ronda 2 · Una página</h1>' && ! has "$A" 'ronda 1 ·' \
  && ok "round 2: the clause says 2, once, in <title> and <h1>" || bad "round 2 was: $(tags "$A")"

echo "== the HTML route: a clause for another round is replaced, never stacked =="
spec "$TMP/h.spec.md" es 'work-id="BL-955"' "Una página"
python3 "$BUILD" "$TMP/h.spec.md" > "$TMP/h.body" 2>"$TMP/h.err" || bad "body-only build failed: $(cat "$TMP/h.err")"
perl -pi -e 's|<h1>BL-955 · Una página</h1>|<h1>BL-955 · ronda 9 · Una página</h1>|' "$TMP/h.body"
H="$R/2026-12-08-bl-955-h.html"
bash "$HERE/../scripts/wrap-report.sh" --title 'BL-955 · ronda 9 · Una página' --lang es --in "$TMP/h.body" --out "$H" >"$TMP/h.out" 2>&1 || bad "html wrap failed: $(cat "$TMP/h.out")"
has "$H" '<title>BL-955 · ronda 1 · Una página</title>' && has "$H" '<h1>BL-955 · ronda 1 · Una página</h1>' && ! has "$H" 'ronda 9' \
  && ok "a stale 'ronda 9' in title and h1 becomes the page's round, once" || bad "html route was: $(tags "$H")"

echo "== a page that is not a consultation is untouched =="
spec "$TMP/r.spec.md" es 'work-id="BL-953"' "Un informe" read
Rd="$R/2026-12-08-bl-953-r.html"
python3 "$BUILD" "$TMP/r.spec.md" -o "$Rd" >"$TMP/r.out" 2>&1 || bad "read did not build: $(cat "$TMP/r.out")"
has "$Rd" '<title>BL-953 · Un informe</title>' && has "$Rd" '<h1>BL-953 · Un informe</h1>' && ! has "$Rd" "· ronda" \
  && ok "a read page keeps '<id> · <title>' with no round" || bad "read was: $(tags "$Rd")"

echo "== check-artifact: consult-round-eyebrow =="
passes "$A" && ok "the built page passes (rc 0, contract OK)" || bad "the built round-2 page did not pass: $(bash "$CHECK" "$A" 2>&1 | tail -3)"
hand() {   # hand NAME SED_EXPR -> a hand-edited copy of round-1 page E under reports/
  sed "$2" "$E" > "$R/2026-12-08-bl-951-$1.html"; echo "$R/2026-12-08-bl-951-$1.html"
}
f="$(hand noeyebrow 's|<p class="eyebrow"[^>]*>[^<]*</p>||')"
fails "$f" "names no round" && ok "(a) a masthead with no eyebrow fails" || bad "(a) no eyebrow passed"
f="$(hand noround 's|class="eyebrow" data-wrap-eyebrow>BL-951 · round 1<|class="eyebrow" data-wrap-eyebrow>BL-951 · Prueba<|')"
fails "$f" "names no round" && ok "(a) an eyebrow naming no round fails" || bad "(a) an eyebrow with no round passed"
f="$(hand noid 's|class="eyebrow" data-wrap-eyebrow>BL-951 · round 1<|class="eyebrow" data-wrap-eyebrow>round 1<|')"
passes "$f" && ok "(b) an eyebrow that names the round but not the work id passes" || bad "(b) an id-less eyebrow was refused: $(bash "$CHECK" "$f" 2>&1 | tail -2)"
f="$(hand notitle 's|<title>BL-951 · round 1 · A page</title>|<title>BL-951 · A page</title>|')"
fails "$f" "<title> does not start with" && ok "(c) a <title> without the clause fails" || bad "(c) a <title> without the clause passed"
f="$(hand noh1 's|<h1>BL-951 · round 1 · A page</h1>|<h1>BL-951 · A page</h1>|')"
fails "$f" "the masthead <h1> does not start with" && ok "(c) an <h1> without the clause fails" || bad "(c) an <h1> without the clause passed"
f="$(hand lateclause 's|<h1>BL-951 · round 1 · A page</h1>|<h1>A page · BL-951 · round 1</h1>|')"
fails "$f" "the masthead <h1> does not start with" && ok "(c) a clause not right after the id fails" || bad "(c) a late clause passed"
f="$(hand longer 's|<h1>BL-951 · round 1 · A page</h1>|<h1>BL-951 · round 10 · A page</h1>|')"
fails "$f" "does not start with" && ok "(c) 'round 10' is not the clause for round 1" || bad "(c) a longer round number passed as round 1"
f="$(hand wrongword 's|<h1>BL-951 · round 1 · A page</h1>|<h1>BL-951 · ronda 1 · A page</h1>|')"
fails "$f" "does not start with" && ok "(c) the wrong language's round word fails" || bad "(c) 'ronda' on an English page passed"
f="$(hand other 's|class="eyebrow" data-wrap-eyebrow>BL-951 · round 1<|class="eyebrow" data-wrap-eyebrow>BL-951 · round 3<|')"
o="$(bash "$CHECK" "$f" 2>&1)"
grep -q 'eyebrow says round 3 but the page is consult-round 1' <<<"$o" \
  && ok "an eyebrow naming another round still fails with the BL-824 message" || bad "differing round: $o"
AIDEX_TRIAL_BUILD=1 passes "$R/2026-12-08-bl-951-noeyebrow.html" \
  && ok "AIDEX_TRIAL_BUILD exempts the check (rc 0, contract OK)" || bad "AIDEX_TRIAL_BUILD did not exempt"

echo "== the id is read from the meta as HTML; wrapped content is kept =="
f="$(hand revmeta "s|<meta name=\"work-id\" content=\"BL-951\">|<meta content='BL-951' name='work-id'>|; s|<h1>BL-951 · round 1 · A page</h1>|<h1>A page</h1>|")"
grep -q "content='BL-951' name='work-id'" "$f" || bad "the reversed meta was not written"
fails "$f" 'does not start with `BL-951 · round 1 · `' \
  && ok "(b) the id is read from a meta with reversed, single-quoted attributes" || bad "(b) a reversed meta hid the work id"
f="$(hand noh1tag 's|<h1>BL-951 · round 1 · A page</h1>||')"
o="$(bash "$CHECK" "$f" 2>&1)"; grep -q '<h1> is missing: add one' <<<"$o" && ok "(c) a masthead with no <h1> says to add one" || bad "(c) no-h1 fix text does not say what to add"

# the HTML route: a body-only build, then edited by hand and wrapped
body() {   # body NAME ATTRS TITLE -> $TMP/NAME.body
  spec "$TMP/$1.spec.md" es "$2" "$3"; python3 "$BUILD" "$TMP/$1.spec.md" > "$TMP/$1.body" 2>"$TMP/$1.err" || bad "$1 body build failed: $(cat "$TMP/$1.err")"
}
body rv 'work-id="BL-9"' "Una página"
perl -pi -e "s|<meta name=\"work-id\" content=\"BL-9\">|<meta content='BL-9' name='work-id'>|" "$TMP/rv.body"
grep -q "content='BL-9' name='work-id'" "$TMP/rv.body" || bad "rv.body kept the plain meta"
V="$R/2026-12-09-bl-9-rv.html"
bash "$HERE/../scripts/wrap-report.sh" --title 'BL-9 · Una página' --lang es --in "$TMP/rv.body" --out "$V" >"$TMP/rv.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && has "$V" '<title>BL-9 · ronda 1 · Una página</title>' && has "$V" '<h1>BL-9 · ronda 1 · Una página</h1>' \
  && ok "reversed, single-quoted work-id meta: the wrap reads it, rc=0" || bad "reversed meta: rc=$rc $(tags "$V") $(tail -2 "$TMP/rv.out")"

body cs 'work-id="BL-955"' "Una página"
perl -pi -e 's|<h1>BL-955 · Una página</h1>|<h1>BL-955 · Ronda 9 · Una página</h1>|' "$TMP/cs.body"
W="$R/2026-12-09-bl-955-cs.html"
bash "$HERE/../scripts/wrap-report.sh" --title 'BL-955 · Ronda 9 · Una página' --lang es --in "$TMP/cs.body" --out "$W" >"$TMP/cs.out" 2>&1 || bad "capitalised wrap failed: $(tail -2 "$TMP/cs.out")"
has "$W" '<title>BL-955 · ronda 1 · Una página</title>' && has "$W" '<h1>BL-955 · ronda 1 · Una página</h1>' \
  && ok "a capitalised 'Ronda 9' is replaced, not stacked" || bad "capitalised: $(tags "$W")"

spec "$TMP/q.spec.md" es 'work-id="BL-956"' '`BL-956` · plan de cola'
Q="$R/2026-12-09-bl-956-q.html"
python3 "$BUILD" "$TMP/q.spec.md" -o "$Q" >"$TMP/q.out" 2>&1 || bad "id-in-code build failed: $(tail -2 "$TMP/q.out")"
has "$Q" '<h1>BL-956 · ronda 1 · plan de cola</h1>' \
  && ok "an id inside <code> leads the h1 once, the clause right after it" || bad "id in code: $(tags "$Q")"

spec "$TMP/z.spec.md" es '' "-5% de errores"
python3 "$BUILD" "$TMP/z.spec.md" -o "$TMP/z.html" >"$TMP/z.out" 2>&1 || bad "dash-title build failed: $(tail -2 "$TMP/z.out")"
has "$TMP/z.html" '<h1>ronda 1 · -5% de errores</h1>' && has "$TMP/z.html" '<title>ronda 1 · -5% de errores</title>' \
  && ok "a title starting with '-' keeps it" || bad "dash title: $(tags "$TMP/z.html")"
python3 - "$HERE/../scripts/dash" <<'PY' && ok "with_round_clause keeps content and is idempotent" || bad "with_round_clause property failed"
import sys
sys.path.insert(0, sys.argv[1])
from wrap_report import with_round_clause as w
bad = []
for t in ["-5% de errores", "—¿Seguimos?", ":root", "· punto", "Todo lo de la ronda 12", "x"]:
    if w(t, "", "ronda", 1) != "ronda 1 · " + t:
        bad.append(("no id", t, w(t, "", "ronda", 1)))
    if w(w(t, "", "ronda", 1), "", "ronda", 2) != w(t, "", "ronda", 2):
        bad.append(("idem", t))
    if w(w(t, "BL-1", "ronda", 1), "BL-1", "ronda", 2) != w(t, "BL-1", "ronda", 2):
        bad.append(("idem id", t))
for t, want in [("BL-1 -- dos guiones", "BL-1 · ronda 1 · -- dos guiones"), ("BL-1: x", "BL-1 · ronda 1 · x"),
                ("BL-1 · ronda 9 · x", "BL-1 · ronda 1 · x"), ("BL-1 · Round 9", "BL-1 · ronda 1"),
                ("BL-1", "BL-1 · ronda 1"), ("BL-10 x", "BL-1 · ronda 1 · BL-10 x"), ("BL-1 -5% x", "BL-1 · ronda 1 · -5% x")]:
    if w(t, "BL-1", "ronda", 1) != want:
        bad.append((t, w(t, "BL-1", "ronda", 1), want))
if bad:
    print(bad, file=sys.stderr); sys.exit(1)
PY

echo "== the id leads only before whitespace, a separator or the end =="
spec "$TMP/j.spec.md" es 'work-id="BL-974"' "BL-974/975 · plan conjunto"
J="$R/2026-12-09-bl-974-j.html"
python3 "$BUILD" "$TMP/j.spec.md" -o "$J" >"$TMP/j.out" 2>&1 || bad "joint-id build failed: $(tail -2 "$TMP/j.out")"
has "$J" '<h1>BL-974 · ronda 1 · BL-974/975 · plan conjunto</h1>' && has "$J" '<title>BL-974 · ronda 1 · BL-974/975 · plan conjunto</title>' \
  && ok "'BL-974/975' is not split after 'BL-974'" || bad "$(tags "$J")"
body ws 'work-id="BL-960"' "Plan de cola"
perl -0pi -e 's|<h1>BL-960 · Plan de cola</h1>|<h1>\n  BL-960 · Plan de cola\n</h1>|' "$TMP/ws.body"
grep -q '^  BL-960 · Plan de cola' "$TMP/ws.body" || bad "ws.body was not edited"
WS="$R/2026-12-09-bl-960-ws.html"
bash "$HERE/../scripts/wrap-report.sh" --title 'BL-960 · Plan de cola' --lang es --in "$TMP/ws.body" --out "$WS" >"$TMP/ws.out" 2>&1 || bad "padded-h1 wrap failed: $(tail -2 "$TMP/ws.out")"
[[ "$(python3 -c 'import re,sys;t=open(sys.argv[1]).read();print(re.sub(r"\s+"," ",re.search(r"<h1>(.*?)</h1>",t,re.S).group(1)).strip())' "$WS")" == "BL-960 · ronda 1 · Plan de cola" ]] \
  && ok "an h1 with whitespace around the id carries the id once" || bad "$(grep -A2 '<h1>' "$WS" | sed -n 1,3p)"
python3 - "$HERE/../scripts/dash" <<'PY' && ok "plain rule rows: tokens kept in order, leading whitespace, idempotency" || bad "plain rule rows failed"
import sys
sys.path.insert(0, sys.argv[1])
from wrap_report import with_round_clause as w
bad = []
# the output is `<id> · ronda 1 · ` + the title with ONLY the one separator after the id removed
for t, rest in [("BL-974/975 · plan conjunto", "BL-974/975 · plan conjunto"), ("BL-974.2 · seguimiento", "BL-974.2 · seguimiento"),
                ("BL-974, BL-975 y BL-976: limpieza", "BL-974, BL-975 y BL-976: limpieza"),
                ("BL-974:x", "BL-974:x"), ("BL-974·x", "BL-974·x"), ("BL-974—x", "BL-974—x"), ("BL-974-x y", "BL-974-x y"),
                ("BL-974: x y", "x y"), ("BL-974 · x y", "x y"), ("BL-974 — x", "x"), ("BL-974 -- x", "-- x"),
                ("BL-974 x · y", "x · y"), ("BL-9740 x", "BL-9740 x")]:
    out = w(t, "BL-974", "ronda", 1)
    want = "BL-974 · ronda 1 · " + rest
    if out != want:
        bad.append(("id rule", t, out, want))
    if out.split() != want.split():
        bad.append(("id rule tokens", t))
# leading whitespace
for t, wid, want in [("\n ronda 3 · x", "", "ronda 1 · x"), ("  ronda 3 · x", "", "ronda 1 · x"),
                     ("\n  BL-1 · x\n", "BL-1", "BL-1 · ronda 1 · x"), ("  BL-1 · x", "BL-1", "BL-1 · ronda 1 · x"),
                     ("BL-1 · Ronda 3 · x", "BL-1", "BL-1 · ronda 1 · x"), ("BL-1 · ronda 3 · x", "BL-1", "BL-1 · ronda 1 · x")]:
    if w(t, wid, "ronda", 1) != want:
        bad.append(("whitespace", t, w(t, wid, "ronda", 1), want))
for t in ["  ronda 3 · x", "BL-1 · x", "-5% x", "x"]:
    for wid in ["", "BL-1"]:
        if w(w(t, wid, "ronda", 1), wid, "ronda", 2) != w(t, wid, "ronda", 2):
            bad.append(("idem", t, wid))
if bad:
    for b in bad: print(b, file=sys.stderr)
    sys.exit(1)
PY

echo "== the masthead h1 is rewritten as plain escaped text =="
python3 - "$HERE/../scripts/dash" <<'PY' && ok "h1 rows: exact plain escaped text, property and idempotency" || bad "h1 rows failed"
import html, sys
sys.path.insert(0, sys.argv[1])
from wrap_report import put_round_in_masthead, visible_text
def page(inner, attrs=""):
    return '<header class="masthead"><p class="eyebrow">e</p><h1%s>%s</h1></header>' % (attrs, inner)
def page_noeb(inner):
    return '<header class="masthead"><h1>%s</h1></header>' % inner
SEPS = {"·", ":", "—", "–", "-"}
def h1_of(doc):
    a = doc.index("<h1"); return doc[a:doc.index("</h1>") + 5]
rows = [
    ("span separator", 'BL-970 <span class="muted">·</span> Plan de cola', "BL-970", "<h1>BL-970 · ronda 1 · Plan de cola</h1>"),
    ("whole h1 in a link", '<a href="#top">BL-1 · Plan</a>', "BL-1", "<h1>BL-1 · ronda 1 · Plan</h1>"),
    ("strong id", "<strong>BL-1 ·</strong> Plan", "BL-1", "<h1>BL-1 · ronda 1 · Plan</h1>"),
    ("nbsp clause", "BL-1 · ronda 3&nbsp;· x", "BL-1", "<h1>BL-1 · ronda 1 · x</h1>", ("ronda", "3")),
    ("numeric entity", "BL-1 &#xB7; ronda 3 &#xB7; x", "BL-1", "<h1>BL-1 · ronda 1 · x</h1>", ("ronda", "3")),
    ("code id", "<code>BL-956</code> · plan", "BL-956", "<h1>BL-956 · ronda 1 · plan</h1>"),
    ("multi-line", "\n  BL-960 · Plan de cola\n", "BL-960", "<h1>BL-960 · ronda 1 · Plan de cola</h1>"),
    ("br inside", "BL-1<br>Plan", "BL-1", "<h1>BL-1 · ronda 1 · Plan</h1>"),
    ("no id, br", "Uno<br>dos", "", "<h1>ronda 1 · Uno dos</h1>"),
    ("id not leading", "BL-1/2 <i>y</i>", "BL-1", "<h1>BL-1 · ronda 1 · BL-1/2 y</h1>"),
    ("script dropped", "x<script>alert(1)</script> y", "", "<h1>ronda 1 · x y</h1>"),
    ("escaped content", "a &lt; b &amp; c", "", "<h1>ronda 1 · a &lt; b &amp; c</h1>"),
]
bad = []
for name, inner, wid, want, *stale in rows:
    got = h1_of(put_round_in_masthead(page(inner), wid, "ronda", 1))
    if got != want:
        bad.append((name, got, want))
    # invariant (not the production line): the h1's plain text starts with the clause and
    # holds every visible word of the input, in order (separators and a stale clause aside)
    once = put_round_in_masthead(page(inner), wid, "ronda", 1)
    plain = html.unescape(h1_of(once)[4:-5]).split()
    clause = ((wid + " · ") if wid else "") + "ronda 1 ·"
    if " ".join(plain)[:len(clause)] != clause:
        bad.append((name, "starts with the clause", plain))
    words = [x for x in visible_text(inner).split() if x not in SEPS]
    if stale:   # the replaced clause's words are not content
        words = [x for x in words if x not in stale[0] + ("3\u00a0·",)]
    it = iter(plain)
    if not all(x in it for x in words):
        bad.append((name, "words in order", words, plain))
    # idempotency: twice == once, with an eyebrow, with none, and across rounds
    for nm, mk in (("with eyebrow", page), ("no eyebrow", page_noeb)):
        base = mk(inner)
        a1 = put_round_in_masthead(base, wid, "ronda", 1)
        if put_round_in_masthead(a1, wid, "ronda", 1) != a1:
            bad.append((name, "twice != once", nm))
        a2 = put_round_in_masthead(base, wid, "ronda", 2)
        if put_round_in_masthead(a1, wid, "ronda", 2) != a2:
            bad.append((name, "round 1 then 2 != round 2", nm))
got = h1_of(put_round_in_masthead(page("BL-1 · x", ' class="big" id="t"'), "BL-1", "ronda", 1))
if got != '<h1 class="big" id="t">BL-1 · ronda 1 · x</h1>':
    bad.append(("h1 attributes kept", got))
if bad:
    for b in bad: print(b, file=sys.stderr)
    sys.exit(1)
PY

echo "== one reading of the eyebrow; the wrap edits what the check judges =="
f="$(hand entround 's|class="eyebrow" data-wrap-eyebrow>BL-951 · round 1<|class="eyebrow" data-wrap-eyebrow>BL-951 · round\&nbsp;3<|')"
fails "$f" "says round 3" && ok "'round&nbsp;3' on a round-1 page fails as round 3" || bad "round&nbsp;3 was not read"
f="$(hand splitround 's|class="eyebrow" data-wrap-eyebrow>BL-951 · round 1<|class="eyebrow" data-wrap-eyebrow>BL-951 · ro<span></span>und 3<|')"
fails "$f" "says round 3" && ok "'ro<span></span>und 3' fails as round 3" || bad "a split round word was not read"
f="$(hand entok 's|class="eyebrow" data-wrap-eyebrow>BL-951 · round 1<|class="eyebrow" data-wrap-eyebrow>BL-951 · round\&nbsp;1<|')"
passes "$f" && ok "'round&nbsp;1' on a round-1 page passes" || bad "the correct entity form failed: $(bash "$CHECK" "$f" 2>&1 | tail -2)"

live() {   # live FILE -> "<n eyebrows> <h1 text>" over the markup the check reads (comments, scripts out)
  python3 - "$1" <<'PY'
import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
t = re.sub(r"<!--.*?-->|<(script|style)\b[^>]*>.*?</\1\s*>", " ", t, flags=re.S | re.I)
h = re.search(r'<header\b[^>]*masthead[^>]*>(.*?)</header\s*>', t, re.S | re.I).group(1)
eb = re.findall(r'<p\b[^>]*class="[^"]*\beyebrow\b[^>]*>(.*?)</p>', h, re.S)
print(len(eb), "|".join(e.strip() for e in eb), "|", re.search(r"<h1>(.*?)</h1>", h, re.S).group(1).strip())
PY
}
reroute() {   # reroute NAME PERL_EDIT -> wrap an edited body of BL-957, rc 0 and the checker clean
  body "$1" 'work-id="BL-957"' "Plan de cola"
  perl -0pi -e "$2" "$TMP/$1.body"
  local out="$R/2026-12-10-bl-957-$1.html"
  bash "$HERE/../scripts/wrap-report.sh" --title 'BL-957 · Plan de cola' --lang es --in "$TMP/$1.body" --out "$out" >"$TMP/$1.out" 2>&1; rc=$?
  echo "$out"; return $rc
}
o="$(reroute cmth1 's|(<header[^>]*masthead[^>]*>)|$1<!-- <h1>Viejo</h1> -->|')"; rc=$?
[[ $rc -eq 0 && "$(live "$o")" == "1 BL-957 · ronda 1 | BL-957 · ronda 1 · Plan de cola" ]] \
  && ok "a commented h1 before the real one is left alone; the live h1 gets the clause" || bad "comment h1: rc=$rc $(live "$o" 2>&1) $(tail -2 "$TMP/cmth1.out")"
o="$(reroute cmteb 's|(<header[^>]*masthead[^>]*>)|$1<!-- <p class="eyebrow">viejo</p> -->|')"; rc=$?
[[ $rc -eq 0 && "$(live "$o")" == "1 BL-957 · ronda 1 | BL-957 · ronda 1 · Plan de cola" ]] \
  && ok "a commented eyebrow does not count: one live eyebrow is inserted" || bad "comment eyebrow: rc=$rc $(live "$o" 2>&1)"
o="$(reroute upper 's|(<header[^>]*masthead.*?)</header>|$1</HEADER>|s')"; rc=$?
[[ $rc -eq 0 && "$(live "$o")" == "1 BL-957 · ronda 1 | BL-957 · ronda 1 · Plan de cola" ]] \
  && ok "'</HEADER>' ends the masthead: no kicker eyebrow is taken for it" || bad "</HEADER>: rc=$rc $(live "$o" 2>&1) $(tail -2 "$TMP/upper.out")"

python3 - "$HERE/../scripts/dash" <<'PY' && ok "a re-wrap rewrites the wrap's own eyebrow, never an author's" || bad "eyebrow rows failed"
import re, sys
sys.path.insert(0, sys.argv[1])
from wrap_report import put_round_in_masthead as put
def eyebrows(d): return re.findall(r'<p\b[^>]*eyebrow[^>]*>(.*?)</p>', d)
bad = []
base = '<header class="masthead"><h1>Plan</h1></header>'
r1 = put(base, "BL-9", "ronda", 1)
r2 = put(r1, "BL-9", "ronda", 2)
if eyebrows(r2) != ["BL-9 · ronda 2"] or "BL-9 · ronda 2 · Plan" not in r2:
    bad.append(("rewrap round 2", r2))
if eyebrows(put(r1, "BL-9", "ronda", 1)) != ["BL-9 · ronda 1"]:
    bad.append(("twice at round 1", put(r1, "BL-9", "ronda", 1)))
auth = '<header class="masthead"><p class="eyebrow">Mío ronda 1</p><h1>Plan</h1></header>'
if eyebrows(put(auth, "BL-9", "ronda", 2)) != ["Mío ronda 1"]:
    bad.append(("author eyebrow rewritten", put(auth, "BL-9", "ronda", 2)))
if bad:
    print(bad, file=sys.stderr); sys.exit(1)
PY

echo "== a round clause in the lead is replaced whatever separator follows its number =="
python3 - "$HERE/../scripts/dash" <<'PY' && ok "lead clause rows: any separator is replaced, other text is kept" || bad "lead clause rows failed"
import sys
sys.path.insert(0, sys.argv[1])
from wrap_report import with_round_clause as w
rows = [
    ("X-1 · Ronda 7: x", "X-1", "ronda", 7, "X-1 · ronda 7 · x"),
    ("p c 25 — ronda 3: x", "p c 25", "ronda", 3, "p c 25 · ronda 3 · x"),
    ("ronda 2 — x", "", "ronda", 2, "ronda 2 · x"),
    ("ronda 2 - x", "", "ronda", 2, "ronda 2 · x"),
    ("X-1 · round 4 – x", "X-1", "round", 5, "X-1 · round 5 · x"),
    ("BL-1 · Ronda 2 de 3 · x", "BL-1", "ronda", 3, "BL-1 · ronda 3 · Ronda 2 de 3 · x"),
    ("ronda 2x", "", "ronda", 3, "ronda 3 · ronda 2x"),
    ("ronda 2:x", "", "ronda", 3, "ronda 3 · ronda 2:x"),
    ("ronda 2", "", "ronda", 3, "ronda 3"),
]
bad = [(t, w(t, i, wd, n), want) for t, i, wd, n, want in rows if w(t, i, wd, n) != want]
if bad:
    for b in bad: print(b, file=sys.stderr)
    sys.exit(1)
PY

echo "== the checker and the wrap pick the round word by the same two-letter rule =="
for lang in es es-ES es_MX ES esp en pt; do
  bl=en; [[ "${lang:0:2}" == [eE][sS] ]] && bl=es   # the body's language; --lang is what the wrap is told
  spec "$TMP/l-$lang.spec.md" "$bl" 'work-id="BL-958"' "Una página"
  python3 "$BUILD" "$TMP/l-$lang.spec.md" > "$TMP/l-$lang.body" 2>"$TMP/l-$lang.err" || { bad "lang $lang body build failed: $(tail -2 "$TMP/l-$lang.err")"; continue; }
  L="$R/2026-12-10-bl-958-l-$lang.html"
  bash "$HERE/../scripts/wrap-report.sh" --title 'BL-958 · Una página' --lang "$lang" --in "$TMP/l-$lang.body" --out "$L" >"$TMP/l-$lang.out" 2>&1; rc=$?
  [[ $rc -eq 0 ]] && ok "--lang $lang: the wrapped consultation page passes the check" || bad "--lang $lang: rc=$rc $(tail -3 "$TMP/l-$lang.out")"
done

echo "== visible_text: what a reader sees of an h1 =="
python3 - "$HERE/../scripts/dash" <<'PY' && ok "visible_text rows: hidden, template, noscript, svg title skipped; blocks separated" || bad "visible_text rows failed"
import sys
sys.path.insert(0, sys.argv[1])
from wrap_report import visible_text as v
rows = [
    ("a<span hidden>SECRET</span> b", "a b"),
    ("a<span hidden>x<span>y</span>z</span>w", "aw"),
    ("a<img hidden src=x>b", "ab"),
    ("a<template>T<b>t</b></template> b", "a b"),
    ("a<noscript>N</noscript> b", "a b"),
    ('a<svg><title>SvgTitle</title><text>kept</text></svg> b', "akept b"),
    ("a<title>Plain</title> b", "aPlain b"),
    ("<p>BL-1</p><p>Plan</p>", "BL-1 Plan"),
    ("<div>BL-1</div>Plan<ul><li>x</li><li>y</li></ul>", "BL-1 Plan x y"),
    ("BL-<b>1</b> Plan", "BL-1 Plan"),
    ("x<script>s()</script><style>.a{}</style>y", "xy"),
    ("a<br>b", "a b"),
    ("a &amp; b", "a & b"),
    ("", ""),
]
bad = [(m, v(m), want) for m, want in rows if v(m) != want]
if bad:
    for b in bad: print(b, file=sys.stderr)
    sys.exit(1)
PY

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
