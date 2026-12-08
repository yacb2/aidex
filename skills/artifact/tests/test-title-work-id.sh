#!/usr/bin/env bash
# test-title-work-id.sh — the page names the work it belongs to: the masthead's
# `work-id=` and contract_defects' `title-work-id` class.
#
# The owner matches browser tabs to sessions by the work identifier (a session
# name, BL-nnn, a ticket, a review). A page titled and named by paraphrase
# ("pensamiento crítico con agentes" for the session "aidex_ws: critical thinking
# article analysis") cannot be matched, and nothing carried the id from the
# brief to the page.
#
# Layer: CLI. The builder decides the composed title and the meta; check-artifact
# decides the verdict from the page, its `<title>`, its `<h1>` and the path it
# sits at, so the real spec_build.py -o and check-artifact.sh are the lowest
# layer that sees all four. No browser.
#
# Run with: bash skills/artifact/tests/test-title-work-id.sh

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

# flagged PAGE -> 0 when check-artifact prints a title-work-id FAIL for it
# (captured first: under pipefail the checker's exit 1 would sink grep's 0)
flagged() { local o; o="$(bash "$CHECK" "$1" 2>&1)"; grep -q 'FAIL \[title-work-id\]' <<<"$o"; }

spec() {   # spec FILE MASTHEAD_ATTRS TITLE
  printf '::: masthead {eyebrow="Prueba" lang=es %s}\n# %s\n\nUna página de prueba con un párrafo corto.\n:::\n\n## Hallazgos\n\nNada que decidir aquí.\n' \
    "$2" "$3" > "$1"
}

echo "== the builder composes the title from work-id =="
spec "$TMP/a.spec.md" 'work-id="BL-950"' "Una página"
A="$R/2026-12-05-bl-950-pagina.html"
python3 "$BUILD" "$TMP/a.spec.md" -o "$A" >"$TMP/a.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && ok "a spec with work-id builds and passes the contract under .context/reports/" \
  || bad "the work-id spec did not build (rc=$rc): $(cat "$TMP/a.out")"
grep -q '<title>BL-950 · Una página</title>' "$A" 2>/dev/null \
  && ok "<title> is '<id> · <title>'" || bad "<title> was: $(grep -o '<title>[^<]*' "$A" 2>/dev/null)"
grep -q '<h1>BL-950 · Una página</h1>' "$A" 2>/dev/null \
  && ok "<h1> is '<id> · <title>'" || bad "<h1> was: $(grep -o '<h1>[^<]*' "$A" 2>/dev/null)"
grep -q '<meta name="work-id" content="BL-950">' "$A" 2>/dev/null \
  && ok "the page carries <meta name=\"work-id\">" || bad "no work-id meta on the built page"

spec "$TMP/b.spec.md" 'work-id="BL-950"' "BL-950: Una página"
B="$R/2026-12-05-bl-950.html"
python3 "$BUILD" "$TMP/b.spec.md" -o "$B" >"$TMP/b.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q '<title>BL-950: Una página</title>' "$B" && grep -q '<h1>BL-950: Una página</h1>' "$B" \
  && ok "a title that already starts with the id is not prefixed twice" \
  || bad "double prefix or refusal (rc=$rc): $(grep -o '<title>[^<]*\|<h1>[^<]*' "$B" 2>/dev/null) $(cat "$TMP/b.out")"

spec "$TMP/c.spec.md" 'work-id="review demo-app#1562"' "Revisión"
C="$R/2026-12-05-review-demo-app-1562.html"
python3 "$BUILD" "$TMP/c.spec.md" -o "$C" >"$TMP/c.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q '<title>review demo-app#1562 · Revisión</title>' "$C" \
  && ok "an id with a space and a # builds, its slug in the file name passes" \
  || bad "the review id (rc=$rc): $(grep -o '<title>[^<]*' "$C" 2>/dev/null) $(cat "$TMP/c.out")"

spec "$TMP/k.spec.md" 'work-id="BL-950"' "BL-9500 sigue abierto"
K="$R/2026-12-05-bl-950-otro.html"
python3 "$BUILD" "$TMP/k.spec.md" -o "$K" >"$TMP/k.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q '<title>BL-950 · BL-9500 sigue abierto</title>' "$K" && grep -q '<h1>BL-950 · BL-9500 sigue abierto</h1>' "$K" \
  && ok "a title starting with a longer id (BL-9500) is still prefixed: the id is a whole token" \
  || bad "BL-9500 taken for BL-950 (rc=$rc): $(grep -o '<title>[^<]*\|<h1>[^<]*' "$K" 2>/dev/null) $(cat "$TMP/k.out")"

printf '::: masthead {eyebrow="Prueba" lang=es work-id="BL-950" title="Por atributo"}\nUna página de prueba con un párrafo corto.\n:::\n\n## Hallazgos\n\nNada que decidir aquí.\n' > "$TMP/t.spec.md"
python3 "$BUILD" "$TMP/t.spec.md" -o "$R/2026-12-05-bl-950-atributo.html" >"$TMP/t.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q '<title>BL-950 · Por atributo</title>' "$R/2026-12-05-bl-950-atributo.html" \
  && ok "a title= attr is composed the same as a # line" \
  || bad "title= attr (rc=$rc): $(grep -o '<title>[^<]*' "$R/2026-12-05-bl-950-atributo.html" 2>/dev/null) $(cat "$TMP/t.out")"

spec "$TMP/m.spec.md" 'work-id="aidex_ws: *wip* run"' "Marcas"
M="$R/2026-12-05-aidex-ws-wip-run.html"
python3 "$BUILD" "$TMP/m.spec.md" -o "$M" >"$TMP/m.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q '<h1>aidex_ws: \*wip\* run · Marcas</h1>' "$M" \
  && ok "the id reaches the <h1> literally, never read as markdown" \
  || bad "an id with *…* (rc=$rc): $(grep -o '<h1>[^<]*' "$M" 2>/dev/null) $(cat "$TMP/m.out")"

echo "== check-artifact: title-work-id on a page that carries the meta =="
# The checker's cells do not go through the builder: a page built with no
# work-id, outside reports/, then given the meta, title and h1 by hand.
spec "$TMP/n.spec.md" '' "Una página"
mkdir -p "$TMP/elsewhere"
python3 "$BUILD" "$TMP/n.spec.md" -o "$TMP/elsewhere/base.html" >"$TMP/base.out" 2>&1 \
  || bad "the base page did not build: $(cat "$TMP/base.out")"
G="$R/2026-12-05-bl-950-pagina.html"
sed -e 's|<meta name="spec-built" content="1">|&<meta name="work-id" content="BL-950">|' \
    -e 's|<title>Una página</title>|<title>BL-950 · Una página</title>|' \
    -e 's|<h1>Una página</h1>|<h1>BL-950 · Una página</h1>|' "$TMP/elsewhere/base.html" > "$G"
grep -q '<meta name="work-id" content="BL-950">' "$G" && grep -q '<h1>BL-950 · ' "$G" \
  || bad "the hand-made page did not take the edits"
bash "$CHECK" "$G" >"$TMP/g.out" 2>&1 \
  && ok "a page with the id first in <title>, in <h1> and slug(id) in its file name passes" \
  || bad "the correct page failed: $(cat "$TMP/g.out")"
variant() {   # variant NAME SED_EXPR -> $R/NAME.html from $G
  sed "$2" "$G" > "$R/$1.html"
}
variant 2026-12-05-bl-950-notitle 's|<title>BL-950 · Una página</title>|<title>Una página</title>|'
flagged "$R/2026-12-05-bl-950-notitle.html" \
  && ok "a <title> hand-edited to drop the id fails" || bad "a <title> without the id passed"
variant 2026-12-05-bl-950-late 's|<title>BL-950 · Una página</title>|<title>Una página BL-950</title>|'
flagged "$R/2026-12-05-bl-950-late.html" \
  && ok "a <title> with the id NOT first fails" || bad "a <title> with the id late passed"
variant 2026-12-05-bl-950-case 's|<title>BL-950 · Una página</title>|<title>bl-950 · Una página</title>|'
flagged "$R/2026-12-05-bl-950-case.html" \
  && ok "a <title> starting with the id in the wrong case fails" || bad "a wrong-case <title> passed"
variant 2026-12-05-bl-950-noh1 's|<h1>BL-950 · Una página</h1>|<h1>Una página</h1>|'
flagged "$R/2026-12-05-bl-950-noh1.html" \
  && ok "an <h1> without the id fails" || bad "an <h1> without the id passed"
variant 2026-12-05-bl-950-empty 's|<meta name="work-id" content="BL-950">|<meta name="work-id" content="">|'
flagged "$R/2026-12-05-bl-950-empty.html" \
  && ok "an empty work-id fails" || bad "an empty work-id passed"
variant 2026-12-05-bl-950-longer 's|<title>BL-950 · Una página</title>|<title>BL-9500 · Una página</title>|'
flagged "$R/2026-12-05-bl-950-longer.html" \
  && ok "a <title> starting with a longer id (BL-9500) fails" || bad "a <title> starting BL-9500 passed for BL-950"
variant 2026-12-05-bl-950-h1longer 's|<h1>BL-950 · Una página</h1>|<h1>BL-9500 · Una página</h1>|'
flagged "$R/2026-12-05-bl-950-h1longer.html" \
  && ok "an <h1> holding only a longer id (BL-9500) fails" || bad "an <h1> with BL-9500 passed for BL-950"
variant 2026-12-05-bl-950-h1glued 's|<h1>BL-950 · Una página</h1>|<h1>xBL-950 · Una página</h1>|'
flagged "$R/2026-12-05-bl-950-h1glued.html" \
  && ok "an <h1> with the id glued to a letter before it fails" || bad "an <h1> with xBL-950 passed"
variant 2026-12-05-bl-950-h1mid 's|<h1>BL-950 · Una página</h1>|<h1>Una página (BL-950)</h1>|'
bash "$CHECK" "$R/2026-12-05-bl-950-h1mid.html" >/dev/null 2>&1 \
  && ok "an <h1> holding the id as a whole token mid-text passes" || bad "an <h1> with (BL-950) failed"
cp "$G" "$R/2026-12-05-pagina.html"
flagged "$R/2026-12-05-pagina.html" \
  && ok "a file name without slug(id) fails" || bad "a file name without the slug passed"
cp "$G" "$R/2026-12-05-bl-95.html"
flagged "$R/2026-12-05-bl-95.html" \
  && ok "a file name with a shorter id (bl-95) fails" || bad "bl-95 was taken for bl-950"
cp "$G" "$R/2026-12-05-bl-9500.html"
flagged "$R/2026-12-05-bl-9500.html" \
  && ok "a file name with a longer id (bl-9500) fails" || bad "bl-9500 was taken for bl-950"
cp "$G" "$R/2026-12-05-xbl-950.html"
flagged "$R/2026-12-05-xbl-950.html" \
  && ok "a file name with the slug glued to a letter (xbl-950) fails" || bad "xbl-950 was taken for bl-950"
cp "$G" "$R/bl-950.html"
bash "$CHECK" "$R/bl-950.html" >/dev/null 2>&1 \
  && ok "a file name that IS the slug passes (start and end bounds)" || bad "bl-950.html failed"
cp "$G" "$R/2026-12-05-BL-950.html"
bash "$CHECK" "$R/2026-12-05-BL-950.html" >/dev/null 2>&1 \
  && ok "an upper-case file name passes: slugs are compared lower-case" || bad "BL-950 in the file name failed"
cp "$G" "$TMP/elsewhere/pagina.html"
flagged "$TMP/elsewhere/pagina.html" \
  && ok "outside .context/reports/ a work-id page is still held to its id" || bad "a work-id page outside reports skipped the file-name rule"

echo "== check-artifact: a spec-built page under .context/reports/ needs a work-id =="
python3 "$BUILD" "$TMP/n.spec.md" -o "$R/2026-12-05-pagina-sin-id.html" >"$TMP/n.out" 2>&1; rc=$?
[[ $rc -ne 0 ]] && grep -q 'FAIL \[title-work-id\]' "$TMP/n.out" && grep -q 'work-id="' "$TMP/n.out" \
  && grep -q 'YYYY-MM-DD-<slug of the id>' "$TMP/n.out" \
  && ok "a spec without work-id is refused under .context/reports/, naming the fix" \
  || bad "a spec-built page with no work-id landed (rc=$rc): $(cat "$TMP/n.out")"
mkdir -p "$TMP/proj/.context/reports-old"
python3 "$BUILD" "$TMP/n.spec.md" -o "$TMP/proj/.context/reports-old/x.html" >"$TMP/n2.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && ok "a .context/reports-old/ directory is not the reports segment" \
  || bad "reports-old was taken for reports (rc=$rc): $(cat "$TMP/n2.out")"
python3 "$BUILD" "$TMP/n.spec.md" -o "$TMP/elsewhere/fixture.html" >"$TMP/n3.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && ok "a spec-built page outside .context/reports/ needs no work-id" \
  || bad "a page outside reports was refused (rc=$rc): $(cat "$TMP/n3.out")"
printf '<div class="page"><main class="main"><section id="s1"><h2>Cuerpo</h2><p>Una lectura.</p></section></main></div>\n' \
  | bash "$HERE/../scripts/wrap-report.sh" --title "Informe" --lang es --out "$R/informe.html" >"$TMP/w.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && ok "an HTML-route page (no spec-built meta) under .context/reports/ is not affected" \
  || bad "the HTML route was refused (rc=$rc): $(cat "$TMP/w.out")"

echo "== the slug: aidex_ws: critical thinking article analysis =="
spec "$TMP/s.spec.md" 'work-id="aidex_ws: critical thinking article analysis"' "Pensamiento crítico"
S="$R/2026-12-05-aidex-ws-critical-thinking-article-analysis.html"
python3 "$BUILD" "$TMP/s.spec.md" -o "$S" >"$TMP/s.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && grep -q '<title>aidex_ws: critical thinking article analysis · Pensamiento crítico</title>' "$S" \
  && grep -q '<h1>aidex_ws: critical thinking article analysis · ' "$S" \
  && ok "a session name: punctuation and spaces fold to - in the slug, the id stays literal" \
  || bad "the session-name id (rc=$rc): $(grep -o '<title>[^<]*\|<h1>[^<]*' "$S" 2>/dev/null) $(cat "$TMP/s.out")"
python3 "$BUILD" "$TMP/s.spec.md" -o "$R/2026-12-05-pensamiento-critico-con-agentes.html" >"$TMP/s2.out" 2>&1; rc=$?
[[ $rc -ne 0 ]] && grep -q 'FAIL \[title-work-id\]' "$TMP/s2.out" \
  && ok "the paraphrased file name of the original report is refused" \
  || bad "the paraphrased name landed (rc=$rc): $(cat "$TMP/s2.out")"

echo "== review round: markdown ids, non-ASCII ids, dated stems, the reports segment =="
# (2) the no-prefix decision reads the RENDERED title, as the checker reads the h1
spec "$TMP/md.spec.md" 'work-id="aidex_ws: *wip* run"' "aidex_ws: *wip* run — Marcas"
MD="$R/2026-12-05-aidex-ws-wip-run-marcas.html"
python3 "$BUILD" "$TMP/md.spec.md" -o "$MD" >"$TMP/md.out" 2>&1; rc=$?
h1="$(python3 -c 'import re,sys,html; t=open(sys.argv[1]).read(); m=re.search(r"<h1>(.*?)</h1>",t,re.S); print(html.unescape(re.sub(r"<[^>]+>","",m.group(1))) if m else "")' "$MD" 2>/dev/null)"
[[ $rc -eq 0 && "$h1" == *"aidex_ws: *wip* run"* ]] \
  && ok "a title whose markdown renders the id away is prefixed: the h1 text holds the literal id" \
  || bad "markdown id (rc=$rc) h1='$h1': $(cat "$TMP/md.out")"
# (3) the slug folds to ASCII; an id with no ASCII letter or digit is named as such
spec "$TMP/ac.spec.md" 'work-id="revisión 12"' "Título"
python3 "$BUILD" "$TMP/ac.spec.md" -o "$R/2026-12-05-revision-12.html" >"$TMP/ac.out" 2>&1; rc=$?
[[ $rc -eq 0 ]] && ok "revisión 12 folds to revision-12 in the file name" || bad "accented id (rc=$rc): $(cat "$TMP/ac.out")"
for pair in "Łódź 3:lodz-3" "straße 1:strasse-1" "Ærø 2:aero-2" "œuvre 5:oeuvre-5"; do
  spec "$TMP/lt.spec.md" "work-id=\"${pair%%:*}\"" "Título"
  python3 "$BUILD" "$TMP/lt.spec.md" -o "$R/2026-12-05-${pair#*:}.html" >"$TMP/lt.out" 2>&1; rc=$?
  [[ $rc -eq 0 ]] && ok "${pair%%:*} folds to ${pair#*:} (a letter with no ASCII base is spelled out)" \
    || bad "${pair%%:*} -> ${pair#*:} refused (rc=$rc): $(tail -2 "$TMP/lt.out")"
done
idpage() {   # idpage ID FILE -> G with the meta, title and h1 carrying ID
  sed -e "s|<meta name=\"work-id\" content=\"BL-950\">|<meta name=\"work-id\" content=\"$1\">|" \
      -e "s|<title>BL-950 · |<title>$1 · |" -e "s|<h1>BL-950 · |<h1>$1 · |" "$G" > "$2"
}
idpage "日本語" "$R/2026-12-05-nihongo.html"
o="$(bash "$CHECK" "$R/2026-12-05-nihongo.html" 2>&1)"
grep -q 'FAIL \[title-work-id\].*no ASCII letter or digit' <<<"$o" && ! grep -q 'title-work-id.*empty' <<<"$o" \
  && ok "an id with no ASCII letter or digit fails saying so, not 'empty'" || bad "日本語: $o"
o="$(bash "$CHECK" "$R/2026-12-05-bl-950-empty.html" 2>&1)"
grep -q 'FAIL \[title-work-id\].*is empty' <<<"$o" && ok "a really empty id is reported empty" || bad "empty id: $o"
# (4) the date prefix of a stem is not part of the name
idpage "#12" "$R/2026-12-05-otra-cosa.html"
flagged "$R/2026-12-05-otra-cosa.html" \
  && ok "#12 does not match the month of 2026-12-05-otra-cosa" || bad "#12 matched the date"
idpage "#12" "$R/2026-12-05-12-otra.html"
bash "$CHECK" "$R/2026-12-05-12-otra.html" >/dev/null 2>&1 \
  && ok "#12 right after the date matches" || bad "2026-12-05-12-otra failed for #12"
# (5) the reports segment, case-insensitive, on the real path
mkdir -p "$TMP/p5/.context/Reports" "$TMP/p6/x.context/reports" "$R/sub" "$TMP/p7/.context/reports"
for f in "$TMP/p5/.context/Reports/a.html" "$TMP/p6/x.context/reports/a.html" "$R/sub/a.html" "$TMP/p7/.context/reports/a.html"; do
  cp "$TMP/elsewhere/base.html" "$f"
done
ln -s "$TMP/p7/.context/reports" "$TMP/p7link"
flagged "$TMP/p5/.context/Reports/a.html" && ok ".context/Reports/ is the reports segment" || bad ".context/Reports/ not judged"
flagged "$TMP/p6/x.context/reports/a.html" && bad "x.context/reports/ was judged" || ok "x.context/reports/ is not the segment"
flagged "$R/sub/a.html" && ok ".context/reports/sub/ is judged" || bad ".context/reports/sub/ not judged"
flagged "$TMP/p7link/a.html" && ok "a symlink into .context/reports/ is judged by its real path" || bad "the symlinked page was not judged"
variant 2026-12-05-bl-950-h1case 's|<h1>BL-950 · Una página</h1>|<h1>bl-950 · Una página</h1>|'
flagged "$R/2026-12-05-bl-950-h1case.html" && ok "an <h1> with the id in the wrong case fails" || bad "a wrong-case <h1> passed"

echo "== (1) eval setups that write a masthead under .context/reports/ name their work =="
miss="$(python3 - "$HERE/../evals/native" "$HERE/../scripts/dash" <<'PY'
import glob, os, re, sys
sys.path.insert(0, sys.argv[2])
import contract_defects as cd
n = 0
for setup in sorted(glob.glob(os.path.join(sys.argv[1], "*", "setup.sh"))):
    case = os.path.basename(os.path.dirname(setup))
    text = open(setup, encoding="utf-8").read()
    for m in re.finditer(r"cat > (\S+) <<'(\w+)'\n(.*?)\n\2\n", text, re.S):
        path, body = m.group(1), m.group(3)
        mast = re.search(r"^:::+\s*masthead\b.*$", body, re.M)
        if ".context/reports/" not in path or not mast:
            continue
        n += 1
        wid = re.search(r'work-id="([^"]*)"', mast.group(0))
        stem = os.path.basename(path)[:-len(".spec.md")]
        if not wid:
            print("%s: %s has no work-id=" % (case, path))
            continue
        i = wid.group(1)
        page = '<meta name="work-id" content="%s"><title>%s</title><h1>%s</h1>' % (i, i, i)
        if cd.check_title_work_id(stem + ".html", page):
            print("%s: %s does not carry the slug of %r" % (case, path, i))
print("seen=%d" % n)
PY
)"
[[ "$miss" =~ ^seen=[1-9][0-9]*$ ]] && ok "every eval setup masthead under .context/reports/ carries a work-id its file name holds ($miss)" \
  || bad "eval setups: $miss"

echo "== (6) a verb whose rebuild the contract refuses says so =="
VP="$TMP/vproj/.context/reports"; mkdir -p "$VP"
printf '::: masthead {eyebrow="Prueba" lang=es visual="none: una pregunta"}\n# Una consulta\n\nUna página de prueba.\n:::\n\n::: group {#G1 title="Grupo"}\n::: item {#Q1 title="Primera"}\nLa situación de hoy.\n\n¿Seguimos?\n\n- Sí {recommended}\n- No\n:::\n:::\n\n::: notes {title="Notas generales"}\n:::\n' > "$VP/v.spec.md"
python3 "$HERE/../scripts/spec_verbs.py" add-item "$VP/v.spec.md" --out "$VP/v.html" --group G1 --id Q2 \
  --title "Segunda" --body "Otra situación." --option "Sí" --option "No" >"$TMP/v.out" 2>&1; rc=$?
tail -3 "$TMP/v.out" | grep >/dev/null 'contract.*title-work-id' && ! tail -3 "$TMP/v.out" | grep >/dev/null 'output folder' \
  && ok "the verb names the contract class that refused the rebuild" \
  || bad "verb message (rc=$rc): $(tail -2 "$TMP/v.out")"
# a rebuild refused by title-work-id AND a folder-bound class names both, each with its reason
VQ="$TMP/vq/.context/reports"; mkdir -p "$VQ"
sed 's/^::: masthead {/::: masthead {work-id="v" /' "$VP/v.spec.md" > "$VQ/v.spec.md"
python3 "$BUILD" "$VQ/v.spec.md" -o "$VQ/v.html" --check >/dev/null 2>&1 || bad "the mixed-case page did not build first"
sed -i.bak 's/work-id="v" //' "$VQ/v.spec.md"
python3 "$HERE/../scripts/spec_verbs.py" decide "$VQ/v.spec.md" --out "$VQ/v.html" --id Q1 --verdict "Sí" >"$TMP/vq.out" 2>&1; rc=$?
msg="$(grep 'exited' "$TMP/vq.out" | tail -1)"
[[ "$msg" == *title-work-id* && "$msg" == *consult-decided-trace* && "$msg" == *"output folder"* ]] \
  && ok "a mixed refusal names title-work-id and the folder-bound class, each with its reason" \
  || bad "mixed verb message (rc=$rc): $msg"

echo "== the slug the docs teach is the slug the checker computes =="
ex="$(python3 - "$HERE/../scripts/dash" "$HERE/../../../agents/artifact-sonnet.md" "$HERE/../references/route-b.md" <<'PY'
import re, sys
sys.path.insert(0, sys.argv[1])
import contract_defects as cd
for doc in sys.argv[2:]:
    pairs = re.findall(r"`([^`]+)` -> `([^`]+)`", open(doc, encoding="utf-8").read())
    if not pairs:
        print("%s: no `a` -> `b` slug example" % doc.rsplit("/", 1)[-1])
    for a, b in pairs:
        if cd.work_slug(a) != b:
            print("%s: `%s` -> `%s`, but work_slug gives %r" % (doc.rsplit("/", 1)[-1], a, b, cd.work_slug(a)))
PY
)"
[[ -z "$ex" ]] && ok "every slug example in artifact-sonnet.md and route-b.md is what work_slug computes" \
  || bad "slug examples: $ex"

echo
echo "passed: $PASS  failed: $FAIL"
[[ $FAIL -eq 0 ]]
