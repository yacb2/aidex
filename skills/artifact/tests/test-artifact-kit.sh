#!/usr/bin/env bash
# The kit builds a page that passes the artifact contract.
#
# Phase 3's acceptance is "a page built from the skeleton alone passes
# check-artifact.sh". `tests/run-all.sh` cannot see that on its own — it knows
# nothing about the kit — so without this test the phase is verified by a suite
# that never looked at it, which is the lie-by-omission the whole plan is about.
#
# It also pins the four places where the kit and check-artifact.sh are in
# lockstep. Each one looks like decoration and is not:
#   1. `blank` is the identifier the composer scan greps for (comments stripped).
#   2. `:root[data-theme="dark"] .consult-bar` must stay ONE selector — the check
#      is `grep -qE 'data-theme="dark"[^{]*consult-bar'`, so no `{` may fall
#      between the two tokens.
#   3. `id="consult-copy"` / `id="consult-status"` are literal greps including
#      the closing quote; the `-end` variants do not satisfy them.
#   4. reply boxes, `data-id` and `data-title` are counted against each other, so
#      the skeleton must not name `data-id` in a comment either — the grep cannot
#      tell markup from prose.
set -uo pipefail

SKILL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KIT="$SKILL/assets/artifact-kit"
WRAP="$SKILL/scripts/wrap-report.sh"
CHECK="$SKILL/scripts/check-artifact.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }

for f in tokens.css components.css composer.js skeleton.html VERSION; do
  [[ -s "$KIT/$f" ]] || fail "kit is missing $f (or it is empty)"
done
[[ "$failures" -eq 0 ]] || { echo "$failures failure(s)"; exit 1; }

# ---------- lockstep with check-artifact.sh --------------------------------
grep -q 'blank' "$KIT/composer.js" \
  || fail "composer.js never says 'blank' — the contract's composer scan reads the identifier, not the display text"
tr -d '\n' < "$KIT/components.css" | grep >/dev/null -E 'data-theme="dark"[^{]*consult-bar' \
  || fail "components.css lost the :root[data-theme=\"dark\"] .consult-bar rule, or split it across selectors"
# ...and it is satisfied by the RULE, not by prose about the rule. The kit is
# injected into every page, so a comment that spells a check's tokens answers
# that check for pages that do not carry the rule at all. It happened twice
# during this file's own construction: once with the copy-button id, which made
# every read page fail as a consultation, and once here.
sed '/^:root\[data-theme="dark"\] \.consult-bar/d' "$KIT/components.css" | tr -d '\n' \
  | grep >/dev/null -E 'data-theme="dark"[^{]*consult-bar' \
  && fail "components.css satisfies the dark-bar check from a COMMENT — delete the rule and the grep still passes"
for trigger in 'data-id=' 'data-title=' '<textarea' 'contenteditable=' 'class="consult-item'; do
  grep -qF "$trigger" "$KIT/tokens.css" "$KIT/components.css" "$KIT/composer.js" \
    && fail "an injected kit file spells the contract trigger '$trigger' — every page would match it"
done
# Every COLOUR token the kit ships exists in all four blocks — :root, the media
# query, and both explicit toggles — or a page carrying that token writes its own
# three theme blocks by hand, which is what every charted artifact on disk did.
#
# The list is DERIVED from tokens.css, never spelled here: a hand-written list of
# twelve is a check that cannot see the thirteenth token, which is this repo own
# systemic failure (a checker that lies by omission). The type stacks are the
# documented exception — a font does not change with the theme.
missing="$(python3 - "$KIT/tokens.css" <<'PYTOK'
import re, sys
css = open(sys.argv[1], encoding="utf-8").read()
css = re.sub(r"/\*.*?\*/", " ", css, flags=re.S)
counts = {}
for name in re.findall(r"--([\w-]+)\s*:", css):
    counts[name] = counts.get(name, 0) + 1
skip = {"serif", "sans", "mono"}          # type stacks: one theme, by design
print(" ".join(sorted(f"{k}={v}" for k, v in counts.items()
                      if k not in skip and v != 4)))
PYTOK
)"
[[ -z "$missing" ]] \
  || fail "tokens.css declares these in a number of blocks other than 4 (:root, the media query, [data-theme=dark], [data-theme=light]): $missing — a page would have to re-declare them per theme"
# Every token the kit paints TEXT with clears 4.5:1 against both surfaces it is
# drawn on, in both themes (BL-334). Measured in DevTools on a wrapped page:
# `--muted` was 3.11:1 in light and 4.34:1 in dark, so every option hint, every
# `.fieldlabel`, the Clear control and both injected choices were below the floor
# — 18 `color: var(--muted)` rules, on every artifact the kit has ever produced.
# tokens.css's own header claimed "all five checks pass, contrast included"; no
# check existed, which is this repo's own systemic failure written into a comment.
#
# The set is spelled, unlike the block-count check above, and that is the honest
# trade: which tokens are TEXT is not derivable from tokens.css. Borders and
# chart series are excluded by name and by reason — `--accent-dim` is only ever a
# border (grep it in components.css) and `--s0..s8` are fills a legend labels.
contrast="$(python3 - "$KIT/tokens.css" <<'PYCON'
import re, sys
css = re.sub(r"/\*.*?\*/", " ", open(sys.argv[1], encoding="utf-8").read(), flags=re.S)
blocks = re.findall(r"\{([^}]*)\}", css)
def parse(b): return dict(re.findall(r"--([\w-]+)\s*:\s*(#[0-9A-Fa-f]{6})", b))
def lum(h):
    h = h.lstrip("#"); r, g, b = (int(h[i:i+2], 16) / 255 for i in (0, 2, 4))
    f = lambda c: c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
def ratio(a, b):
    A, B = lum(a), lum(b); hi, lo = max(A, B), min(A, B)
    return (hi + 0.05) / (lo + 0.05)
TEXT = ("ink", "ink-soft", "muted", "accent", "flag")
bad = []
for i, b in enumerate(blocks):
    t = parse(b)
    if "paper" not in t or "paper-sunk" not in t:
        continue
    for k in TEXT:
        if k not in t:
            continue
        for surface in ("paper", "paper-sunk"):
            r = ratio(t[k], t[surface])
            if r < 4.5:
                bad.append(f"block{i}:--{k} on --{surface} = {r:.2f}")
print(" ".join(bad))
PYCON
)"
[[ -z "$contrast" ]] \
  || fail "a kit token used for TEXT is below 4.5:1 against a surface it is drawn on: $contrast — every page the kit produces carries it"

n_root="$(grep -cE -- '^[[:space:]]*--s[0-9]:' "$KIT/tokens.css")"
[[ "$n_root" -ge 4 ]] \
  || fail "the chart series slots are gone from tokens.css — a charted page would invent its own palette again"

# Typed answers persist across reloads (usage-retro run 6, R6-02). These two
# greps are structural, not functional — the functional proof is a live browser
# probe (type → reload → restored), recorded in the run's proofs. What they pin
# is the two halves a refactor could silently drop: the path-scoped storage key
# (local artifacts share the file:// origin, so a key without the path restores
# one page's answers onto another), and the recovered-answers banner the reader
# discards from.
grep -qF "'aidex-kit-answers:' + location.pathname" "$KIT/composer.js" \
  || fail "composer.js lost the path-scoped answer store — answers stop surviving reloads, or bleed between artifacts"
grep -qF 'consult-restored' "$KIT/composer.js" \
  || fail "composer.js lost the recovered-answers banner — restored state would be invisible and undiscardable"

# A textarea defaults to `resize: both`, and dragging one wider than its column
# overlaps the rail and the content beside it. Only the vertical axis has room.
grep -qE 'textarea[^}]*resize:[[:space:]]*vertical' "$KIT/components.css" \
  || fail "components.css does not pin the notes boxes to resize: vertical — the default lets the reader drag one over the content"

# ONE width (BL-383). The column IS the measure: `.page` is sized so the content
# lands in reading measure, and nothing inside `.main` carries a max-width of its
# own. BL-248 widened `.page` to 78rem and capped prose separately at 46rem, and
# what every artifact then showed was text stopping at two thirds of the column
# next to tables, item boxes and rules that filled it — measured on a real
# consultation at 1440px: 42 of 55 text elements capped, 13.5rem (23%) empty.
# The kit's own header comment had already rejected that shape; this pins it.
# `.page` (the column) and `figure svg` / media queries are the only max-widths
# that belong in the file.
two_widths="$(python3 - "$KIT/components.css" <<'PYWID'
import re, sys
css = re.sub(r"/\*.*?\*/", " ", open(sys.argv[1], encoding="utf-8").read(), flags=re.S)
bad = []
for sel, decl in re.findall(r"([^{}]+)\{([^{}]*)\}", css):
    sel = " ".join(sel.split())
    if sel.startswith("@") or sel in (".page",) or re.search(r"\bsvg\b|\bimg\b", sel):
        continue
    m = re.search(r"max-width\s*:\s*([^;]+)", decl)
    if m and m.group(1).strip() not in ("none", "100%"):
        bad.append(f"{sel} {{ max-width: {m.group(1).strip()} }}")
print(" | ".join(bad))
PYWID
)"
[[ -z "$two_widths" ]] \
  || fail "components.css caps text inside the column — two widths on one page, text hangs left of the tables that fill it: $two_widths"

grep -q 'id="consult-copy"' "$KIT/skeleton.html" \
  || fail "skeleton.html has no id=\"consult-copy\" (the -end variant does not satisfy the contract)"
grep -q 'id="consult-status"' "$KIT/skeleton.html" \
  || fail "skeleton.html has no id=\"consult-status\""
n_area="$(grep -oiE '<textarea|contenteditable=' "$KIT/skeleton.html" | wc -l | tr -d ' ')"
# A block's own notes box (`group-notes`, BL-701) is a reply box with no item of its own.
n_area=$(( n_area - $(grep -oiE 'class="group-notes"' "$KIT/skeleton.html" | wc -l) ))
# A block (`consult-group`) carries data-id/data-title for --prev but is not an item.
n_id="$(grep -viE 'consult-group' "$KIT/skeleton.html" | grep -oiE 'data-id=' | wc -l | tr -d ' ')"
n_title="$(grep -viE 'consult-group' "$KIT/skeleton.html" | grep -oiE 'data-title=' | wc -l | tr -d ' ')"
[[ "$n_area" == "$n_id" && "$n_id" == "$n_title" ]] \
  || fail "skeleton counts disagree: $n_area reply box(es), $n_id data-id, $n_title data-title"

# ---------- a page built from the skeleton passes the contract -------------
# Assembled by INLINING. Copying the .css/.js next to the output would trip the
# contract's own `siblings` rule, which scans the report's directory at depth 1.
# The composer is NOT inlined here: the wrapper injects it from this same $KIT at
# the end of <body>, so inlining it too built a page with two composers appending
# to one #raillist — the rail drawn twice, which `double-wrap` now fails (BL-414).
OUT="$TMP/reports/kit-smoke.html"
mkdir -p "$TMP/reports"
{
  printf '<style>\n'; cat "$KIT/tokens.css"; printf '</style>\n'
  printf '<style>\n'; cat "$KIT/components.css"; printf '</style>\n'
  cat "$KIT/skeleton.html"
} > "$TMP/body.html"

out="$(bash "$WRAP" --title "Kit smoke" --in "$TMP/body.html" --out "$OUT" 2>&1)"; rc=$?
[[ "$rc" -eq 0 ]] || fail "wrapping the skeleton failed (exit $rc): $out"
grep -q 'artifact contract OK' <<<"$out" \
  || fail "the wrapped skeleton does not pass the artifact contract: $out"
# scn-bare-questions: consult-lead-missing is the BUILD's warning. A hand-written
# page from this skeleton carries the consult-id badge too, a question h3 and a
# <p> lead with no `.consult-lead` class; check-artifact must not call it leadless.
sed 's#The question, asked as a question<#Do we ship it?<#' "$TMP/body.html" > "$TMP/body-q.html"
grep -q 'consult-id">Q1</span>Do we ship it?<' "$TMP/body-q.html" \
  || fail "(setup) the skeleton's Q1 heading was not turned into a question"
out="$(bash "$WRAP" --title "Kit question" --in "$TMP/body-q.html" --out "$TMP/reports/kit-q.html" 2>&1)" \
  || fail "wrapping the question-headed skeleton failed: $out"
grep -q 'consult-lead-missing' <<<"$out$(bash "$CHECK" "$TMP/reports/kit-q.html" 2>&1)" \
  && fail "a hand-written skeleton item (badge, question h3, <p> lead) was reported leadless: $out"
# The same skeleton under lang="es": every English kit label it ships (buttons,
# field labels, placeholders) is written in the page's language by the wrap, or
# the blocking ui-string-language class refuses the page (LOOP-006). Wrapped to
# stdout and judged by that one class: the skeleton's prose is English, which the
# `lang` gate would rightly refuse under es.
bash "$WRAP" --title "Kit es" --lang es --in "$TMP/body.html" > "$TMP/kit-es-chrome.html" 2>/dev/null \
  || fail "the skeleton did not wrap --lang es to stdout"
# Non-vacuous: the page is there and carries the Spanish kit strings the class
# would otherwise pass for want of any chrome at all.
for s in 'id="consult-copy">Copiar mis respuestas<' '>Notas sobre esta</p>' \
         'placeholder="Cualquier cosa que las opciones no cubran…"' '<p class="railhead">Contenido</p>'; do
  grep -qF "$s" "$TMP/kit-es-chrome.html" || fail "the skeleton wrapped --lang es lacks $s"
done
# BL-706: the notes textarea is named by ITS OWN label, whatever the id the wrap chose.
# Asserted on the wrapped page itself, not through the linker's own helper.
cat > "$TMP/named.py" <<'PY'
import re, sys
# Every .fieldlabel (any tag, spaced class=) whose text is `want` must name the
# next `tag` control after it: its id is in that control's aria-labelledby.
html = open(sys.argv[1], encoding="utf-8").read()
want, tag = sys.argv[2], sys.argv[3]   # label text; textarea | select | input
labels = [m for m in re.finditer(
    r'<([a-z][\w:-]*)\b[^>]*\bclass\s*=\s*["\']?[^"\'>]*\bfieldlabel\b[^>]*>(.*?)</\1>', html, re.S | re.I)
    if re.sub(r'<[^>]+>', '', m.group(2)).strip() == want]
bad = 0
for m in labels:
    lid = re.search(r'(?<![\w-])id\s*=\s*["\']([^"\']+)["\']', m.group(0).split('>')[0], re.I)
    c = re.compile(r'<%s\b[^>]*>' % tag, re.I).search(html, m.end())
    ref = re.search(r'aria-labelledby\s*=\s*"([^"]*)"', c.group(0)) if c else None
    if not (lid and ref and lid.group(1) in ref.group(1).split()):
        bad += 1
sys.exit(0 if labels and not bad else 1)
PY
grep -qF 'aria-labelledby' "$TMP/kit-es-chrome.html" \
  && python3 "$TMP/named.py" "$TMP/kit-es-chrome.html" "Notas sobre esta" textarea \
  || fail "BL-706: the wrapped es skeleton's notes textarea is not named by its 'Notas sobre esta' label"
# The shipped template's item c3 (label, select, label, textarea) and c4 (label,
# input, label, textarea): each control is named by the label right before it,
# never by the label of the control above it.
for c in c3 c4; do
  python3 - "$SKILL/assets/templates/consultation-block.html.template" "$c" > "$TMP/tpl-$c.html" <<'PY'
import re, sys
t = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r'<section class="consult-item" data-id="%s".*?</section>' % sys.argv[2], t, re.S)
print('<div class="page"><main class="main">' + m.group(0) + '</main></div>')
PY
  bash "$WRAP" --title "Tpl $c" --lang en --in "$TMP/tpl-$c.html" > "$TMP/tpl-$c.wrapped.html" 2>/dev/null
done
python3 "$TMP/named.py" "$TMP/tpl-c3.wrapped.html" "Notes on this one" textarea \
  || fail "BL-706: template c3's notes textarea is not named by 'Notes on this one'"
python3 "$TMP/named.py" "$TMP/tpl-c3.wrapped.html" "The choice" select \
  || fail "BL-706: template c3's select is not named by 'The choice'"
python3 "$TMP/named.py" "$TMP/tpl-c4.wrapped.html" "The value" input \
  || fail "BL-706: template c4's input is not named by 'The value'"
python3 "$TMP/named.py" "$TMP/tpl-c4.wrapped.html" "Notes on this one" textarea \
  || fail "BL-706: template c4's notes textarea is not named by 'Notes on this one'"
# BL-706 review 2: comments between a label and its control, and the label shapes the
# check counts (any tag, spaced class=), not only <p class=>.
wrapfrag() {  # wrapfrag <name> <html fragment> -> $TMP/<name>.wrapped.html
  printf '<div class="page"><main class="main">%s</main></div>\n' "$2" > "$TMP/$1.in.html"
  bash "$WRAP" --title "Frag" --lang en --in "$TMP/$1.in.html" > "$TMP/$1.wrapped.html" 2>/dev/null
}
radios='<div class="opts one"><label><input type="radio" name="Q" data-label="A"><span>A</span></label><label><input type="radio" name="Q" data-label="B"><span>B</span></label></div>'
wrapfrag cm '<p class="fieldlabel">Options</p><!-- the options -->'"$radios"'<p class="fieldlabel">Notes on this one</p><!-- free text --><textarea></textarea>'
python3 "$TMP/named.py" "$TMP/cm.wrapped.html" "Notes on this one" textarea \
  || fail "BL-706: with HTML comments between label and control, the textarea is not named by 'Notes on this one'"
python3 - "$SKILL/scripts/dash" <<'PY' || fail "BL-706: 30 adjacent comments after a label took 1 s or more to link (backtracking)"
import signal, sys, time
signal.alarm(5)   # exponential backtracking must fail the test, not hang it
sys.path.insert(0, sys.argv[1])
from wrap_report import link_field_labels
t = time.time()
link_field_labels('<p class="fieldlabel">Notes</p>' + '<!-- c -->' * 30 + '<p>x</p>')
sys.exit(0 if time.time() - t < 1 else 1)
PY
shape_i=0
while IFS= read -r shape; do
  shape_i=$((shape_i + 1))
  wrapfrag "shape$shape_i" "$(printf "$shape" 'Shape label')<textarea></textarea>"
  python3 "$TMP/named.py" "$TMP/shape$shape_i.wrapped.html" "Shape label" textarea \
    || fail "BL-706: label shape not linked by the wrap: $shape"
done <<'SHAPES'
<div class="fieldlabel">%s</div>
<p class = "fieldlabel">%s</p>
<p class="x fieldlabel y">%s</p>
<span class='fieldlabel'>%s</span>
SHAPES
out="$(python3 "$SKILL/scripts/dash/contract_defects.py" --class ui-string-language \
       "$TMP/kit-es-chrome.html" 2>&1)" \
  || fail "the skeleton wrapped --lang es keeps English kit strings: $out"
# Only the English defaults are translated, as composer.js does: a Spanish kit
# label on an en page is the author's own and is left as written.
printf '<div class="page"><main class="main"><p class="fieldlabel">Notas sobre esta</p><textarea placeholder="Lo que sea…"></textarea></main></div>\n' \
  | bash "$WRAP" --title "Kit en" --lang en > "$TMP/kit-en-own.html" 2>/dev/null
grep -qF '>Notas sobre esta</p>' "$TMP/kit-en-own.html" \
  && grep -qF 'placeholder="Lo que sea…"' "$TMP/kit-en-own.html" \
  || fail "the wrap translated a non-English label on an en page: $(grep -o 'fieldlabel">[^<]*' "$TMP/kit-en-own.html")"

# The skeleton's rail heading is the kit's, and the wrap writes it in the page's
# language: a copied skeleton wrapped --lang es read "Contents" to a reader with
# no JS (LOOP-006 ui-string-language).
# A Spanish read page carrying the skeleton's own rail, verbatim.
{
  printf '<div class="page">\n<main class="main">\n<h1>Informe de la semana</h1>\n'
  printf '<p>Este es el informe de la semana, con las decisiones que se tomaron y por qué se tomaron, para que todo quede escrito.</p>\n</main>\n'
  sed -n '/^<aside class="rail">/,/^<\/aside>/p' "$KIT/skeleton.html" | sed '/consult-bar/,/<\/div>/d'
  printf '</div>\n'
} > "$TMP/es-body.html"
grep -q 'class="railhead"' "$TMP/es-body.html" || fail "could not lift the rail out of skeleton.html"
bash "$WRAP" --title "Kit es" --lang es --in "$TMP/es-body.html" \
     --out "$TMP/reports/kit-es.html" >/dev/null 2>&1
grep -q '<p class="railhead">Contenido</p>' "$TMP/reports/kit-es.html" \
  || fail "the skeleton wrapped --lang es keeps an English rail heading: $(grep -o '<p class="railhead">[^<]*' "$TMP/reports/kit-es.html")"
grep -q '<p class="railhead">Contents</p>' "$OUT" \
  || fail "the skeleton wrapped with no language lost its English rail heading"

# The kit is injected, never linked: the page must stand alone offline.
[[ -f "$OUT" ]] && {
  grep -qiE '<link[^>]+stylesheet|<script[^>]+src=' "$OUT" \
    && fail "the built page links an external asset instead of inlining it"
  grep -q 'prefers-color-scheme' "$OUT" \
    || fail "the built page has no prefers-color-scheme — tokens.css did not make it in"
}

# ---------- the project delta lands on top of the kit ----------------------
# This project's own delta is EMPTY by design — the kit is aidex's palette — so
# without a fixture "the delta injects" would be a claim no test makes, and the
# phase-7 regeneration cannot catch it either.
PROJ="$TMP/proj"
mkdir -p "$PROJ/.context/reports"
mkdir -p "$PROJ/.context/profiles"; cat > "$PROJ/.context/profiles/artifact.md" <<'MD'
# Artifact style profile — fixture

## Identity

- Favicon emoji: `🧪`

## Palette

A fence OUTSIDE the Delta section is an example and must not be injected. This is
how a profile documents the feature without becoming it.

```css
:root { --accent: #00FF00; }
```

## Delta

```css
:root { --accent: #B4005A; }
```

## Language

- language: en
MD
printf '<div class="page"><main class="main"><h1>Delta</h1></main></div>\n' > "$TMP/delta-body.html"
bash "$WRAP" --title "Delta" --in "$TMP/delta-body.html" \
     --out "$PROJ/.context/reports/d.html" >/dev/null 2>&1 \
  || fail "wrapping into a project with a style delta failed"
if [[ -f "$PROJ/.context/reports/d.html" ]]; then
  page="$PROJ/.context/reports/d.html"
  grep -q '#B4005A' "$page" || fail "the project's CSS delta was not injected"
  # A fence outside the Delta section is documentation. Injecting it is how the
  # first real profile written against this feature turned a report's accents
  # magenta — the example it used to explain the rule became the rule.
  grep -q '#00FF00' "$page" \
    && fail "a css fence outside the ## Delta section was injected — an example is not the delta"
  # After the kit, or it does not override anything.
  [[ "$(grep -n '#B4005A' "$page" | sed -n 1p | cut -d: -f1)" -gt \
     "$(grep -n 'artifact-kit — components' "$page" | sed -n 1p | cut -d: -f1)" ]] \
    || fail "the project delta is injected BEFORE the kit, so it cannot override it"
  # The emoji is percent-encoded into an inline SVG data URI, so grep for the
  # encoding rather than the character.
  enc() { python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$1"; }
  grep -q "$(enc '🧪')" "$page" || fail "the profile's favicon emoji was not used"
fi
# A delta that closes the <style> element is markup, not CSS. The profile is a
# file in the repo, so a cloned or edited project could otherwise inject script
# into EVERY artifact generated in it — the kit's whole value is that it runs
# across every project, which is also the blast radius.
mkdir -p "$TMP/evil/.context/reports"
mkdir -p "$TMP/evil/.context/profiles"; cat > "$TMP/evil/.context/profiles/artifact.md" <<'MD'
# Artifact style profile — hostile fixture

## Delta

```css
:root { --accent: #123456; }
</style><script>window.__pwned = 1;</script><style>
```

## Language

- language: en
MD
bash "$WRAP" --title "Evil" --in "$TMP/delta-body.html" \
     --out "$TMP/evil/.context/reports/e.html" >/dev/null 2>&1
if [[ -f "$TMP/evil/.context/reports/e.html" ]]; then
  grep -q '__pwned' "$TMP/evil/.context/reports/e.html" \
    && fail "a style-closing sequence in the profile delta reached the page as markup"
  grep -q '#123456' "$TMP/evil/.context/reports/e.html" \
    && fail "the hostile delta was injected at all — it must be refused whole, not partly"
fi

# An explicit flag still wins, the same precedence `language:` already has.
bash "$WRAP" --title "Delta" --favicon "🔬" --in "$TMP/delta-body.html" \
     --out "$PROJ/.context/reports/e.html" >/dev/null 2>&1
[[ -f "$PROJ/.context/reports/e.html" ]] && {
  grep -q "$(enc '🔬')" "$PROJ/.context/reports/e.html" \
    || fail "--favicon did not win over the profile's favicon"
  grep -q "$(enc '🧪')" "$PROJ/.context/reports/e.html" \
    && fail "--favicon did not replace the profile's favicon, it added to it"
}

# The FIRST report of a project lands in a `.context/reports/` that does not exist
# yet (the wrap creates that one level). The profile lookup used to start from that
# missing directory, find nothing, and ship the page without the delta and the
# favicon — silently, and only on that first page.
FIRST="$TMP/first"
mkdir -p "$FIRST/.context/profiles"
cp "$PROJ/.context/profiles/artifact.md" "$FIRST/.context/profiles/artifact.md"
bash "$WRAP" --title "Delta" --in "$TMP/delta-body.html" \
     --out "$FIRST/.context/reports/first.html" >/dev/null 2>&1 \
  || fail "the first wrap into a not-yet-created .context/reports/ failed"
if [[ -f "$FIRST/.context/reports/first.html" ]]; then
  grep -q '#B4005A' "$FIRST/.context/reports/first.html" \
    || fail "the first report into a not-yet-created .context/reports/ shipped without the project's CSS delta"
  grep -q "$(enc '🧪')" "$FIRST/.context/reports/first.html" \
    || fail "the first report into a not-yet-created .context/reports/ shipped without the profile's favicon"
fi

# ---------- the account profile fills what the project leaves out (BL-1000) --
# ${CLAUDE_CONFIG_DIR}/aidex/artifact-profile.md is the per-account fallback: one
# file gives every project of the account its accent and favicon, new projects
# included. It fills a field only where the project declares none; a project
# Delta, a project favicon and --favicon still win. A comment-only Delta fence
# (the template's "No delta yet") declares nothing, so the account one applies.
ACC="$TMP/account"
mkdir -p "$ACC/aidex"
cat > "$ACC/aidex/artifact-profile.md" <<'MD'
# Artifact profile — account fixture

## Identity

- Favicon: AC

## Delta

```css
:root { --accent: #0A0B0C; }
```
MD
NOPROF="$TMP/noprof"; mkdir -p "$NOPROF/.context/reports"
CLAUDE_CONFIG_DIR="$ACC" bash "$WRAP" --title "Account" --in "$TMP/delta-body.html" \
     --out "$NOPROF/.context/reports/a.html" >/dev/null 2>&1 \
  || fail "wrapping with an account profile and no project profile failed"
if [[ -f "$NOPROF/.context/reports/a.html" ]]; then
  grep -q '#0A0B0C' "$NOPROF/.context/reports/a.html" \
    || fail "a project with no profile did not inherit the account profile's Delta"
  grep -q '%3EAC%3C/text%3E' "$NOPROF/.context/reports/a.html" \
    || fail "a project with no profile did not inherit the account profile's favicon"
fi
# A project profile with a comment-only Delta and no favicon: both come from the account.
TPLP="$TMP/tplacc"; mkdir -p "$TPLP/.context/profiles"
cp "$SKILL/assets/templates/artifact.md.template" "$TPLP/.context/profiles/artifact.md"
CLAUDE_CONFIG_DIR="$ACC" bash "$WRAP" --title "Account" --in "$TMP/delta-body.html" \
     --out "$TPLP/.context/reports/a.html" >/dev/null 2>&1
grep -q '#0A0B0C' "$TPLP/.context/reports/a.html" 2>/dev/null \
  || fail "a comment-only project Delta blocked the account profile's Delta"
grep -q '%3EAC%3C/text%3E' "$TPLP/.context/reports/a.html" 2>/dev/null \
  || fail "the template's favicon placeholder blocked the account profile's favicon"
# The project's own Delta and favicon win over the account's.
CLAUDE_CONFIG_DIR="$ACC" bash "$WRAP" --title "Account" --in "$TMP/delta-body.html" \
     --out "$PROJ/.context/reports/acc.html" >/dev/null 2>&1
if [[ -f "$PROJ/.context/reports/acc.html" ]]; then
  grep -q '#B4005A' "$PROJ/.context/reports/acc.html" \
    || fail "the project Delta was lost when an account profile exists"
  grep -q '#0A0B0C' "$PROJ/.context/reports/acc.html" \
    && fail "the account Delta was injected over a project that declares its own"
  grep -q "$(enc '🧪')" "$PROJ/.context/reports/acc.html" \
    || fail "the project favicon lost to the account favicon"
fi
# --favicon still wins over the account favicon.
CLAUDE_CONFIG_DIR="$ACC" bash "$WRAP" --title "Account" --favicon "ZZ" --in "$TMP/delta-body.html" \
     --out "$NOPROF/.context/reports/f.html" >/dev/null 2>&1
grep -q '%3EZZ%3C/text%3E' "$NOPROF/.context/reports/f.html" 2>/dev/null \
  || fail "--favicon did not win over the account profile's favicon"

# ---------- `Favicon file:` inlines a designed SVG (BL-1001) ---------------
# A text favicon is drawn by aidex (black, clipped past one wide letter); a file
# icon is drawn by whoever designs it. The path is relative to the profile file's
# own directory, and the SVG goes INTO the page as a data URI: pages are archived
# and opened from other paths, so an href to the file would break. Precedence is
# BL-1000's, layer by layer: --favicon > project profile > account profile, and
# inside one profile the file beats the `Favicon:` text. A file that cannot be
# used (missing, not an SVG) warns once and falls back to that profile's text.
icon_of() { # page -> the decoded SVG/text its <link rel=icon> carries, or nothing
  python3 - "$1" <<'PY'
import base64, re, sys, urllib.parse
m = re.search(r'<link rel="icon" href="data:image/svg\+xml(;base64)?,([^"]+)"',
              open(sys.argv[1], encoding="utf-8").read())
if m:
    sys.stdout.write(base64.b64decode(m.group(2)).decode() if m.group(1)
                     else urllib.parse.unquote(m.group(2)))
PY
}
# Generic coloured squares; the comments make each one recognisable when decoded.
svg() { printf '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><!-- %s --><rect width="32" height="32" rx="6" fill="%s"/></svg>\n' "$1" "$2"; }
FACC="$TMP/ficon-account"; mkdir -p "$FACC/aidex/icons"
svg account-square '#1F6F3F' > "$FACC/aidex/icons/acc.svg"
printf '# Account fixture\n\n## Identity\n\n- Favicon: AC\n- Favicon file: icons/acc.svg\n' \
  > "$FACC/aidex/artifact-profile.md"
FP="$TMP/ficon-proj"; mkdir -p "$FP/.context/profiles" "$FP/.context/icons"
svg project-square '#2A4FA0' > "$FP/.context/icons/proj.svg"
# Wrong case on purpose: the field reads like every other profile field.
printf '# Project fixture\n\n## Identity\n\n- Favicon: XY\n- favicon FILE: `../icons/proj.svg`\n' \
  > "$FP/.context/profiles/artifact.md"
CLAUDE_CONFIG_DIR="$FACC" bash "$WRAP" --title "Icon" --in "$TMP/delta-body.html" \
     --out "$FP/.context/reports/p.html" >/dev/null 2>"$TMP/fp.err" \
  || fail "BL-1001: wrapping with a project Favicon file failed: $(tail -3 "$TMP/fp.err")"
[[ "$(icon_of "$FP/.context/reports/p.html" 2>/dev/null)" == "$(cat "$FP/.context/icons/proj.svg")" ]] \
  || fail "BL-1001: the project's Favicon file is not the page icon (file over text, project over account): $(icon_of "$FP/.context/reports/p.html" 2>/dev/null | head -c 120)"
grep -q 'proj\.svg' "$FP/.context/reports/p.html" 2>/dev/null \
  && fail "BL-1001: the page names the icon file instead of carrying it inline"
grep -q 'WARNING' "$TMP/fp.err" && fail "BL-1001: a usable icon file printed a warning: $(cat "$TMP/fp.err")"
# No project profile: the account's file, resolved against the account profile's directory.
FN="$TMP/ficon-none"; mkdir -p "$FN/.context/reports"
CLAUDE_CONFIG_DIR="$FACC" bash "$WRAP" --title "Icon" --in "$TMP/delta-body.html" \
     --out "$FN/.context/reports/a.html" >/dev/null 2>&1
[[ "$(icon_of "$FN/.context/reports/a.html" 2>/dev/null)" == "$(cat "$FACC/aidex/icons/acc.svg")" ]] \
  || fail "BL-1001: a project with no profile did not take the account's Favicon file"
# A project `Favicon:` text still beats the account's file: the project layer comes first.
FT="$TMP/ficon-text"; mkdir -p "$FT/.context/profiles"
printf -- '- Favicon: XY\n' > "$FT/.context/profiles/artifact.md"
CLAUDE_CONFIG_DIR="$FACC" bash "$WRAP" --title "Icon" --in "$TMP/delta-body.html" \
     --out "$FT/.context/reports/t.html" >/dev/null 2>&1
icon_of "$FT/.context/reports/t.html" 2>/dev/null | grep -q '>XY</text>' \
  || fail "BL-1001: the account's Favicon file beat the project's Favicon text"
# --favicon beats every file.
CLAUDE_CONFIG_DIR="$FACC" bash "$WRAP" --title "Icon" --favicon "ZZ" --in "$TMP/delta-body.html" \
     --out "$FP/.context/reports/z.html" >/dev/null 2>&1
icon_of "$FP/.context/reports/z.html" 2>/dev/null | grep -q '>ZZ</text>' \
  || fail "BL-1001: --favicon did not win over the profile's Favicon file"
# Missing file, then a file that is not an SVG: one warning naming it, the text icon.
for bad in missing notsvg; do
  FB="$TMP/ficon-$bad"; mkdir -p "$FB/.context/profiles"
  [[ $bad == notsvg ]] && printf 'GIF89a not an svg\n' > "$FB/.context/profiles/icon.svg"
  printf -- '- Favicon: XY\n- Favicon file: icon.svg\n' > "$FB/.context/profiles/artifact.md"
  CLAUDE_CONFIG_DIR="$FACC" bash "$WRAP" --title "Icon" --in "$TMP/delta-body.html" \
       --out "$FB/.context/reports/b.html" >/dev/null 2>"$TMP/fb.err" \
    || fail "BL-1001: a $bad icon file aborted the wrap: $(tail -3 "$TMP/fb.err")"
  icon_of "$FB/.context/reports/b.html" 2>/dev/null | grep -q '>XY</text>' \
    || fail "BL-1001: a $bad icon file did not fall back to the profile's Favicon text"
  [[ "$(grep -c 'WARNING.*icon\.svg' "$TMP/fb.err")" == 1 && "$(grep -c 'WARNING' "$TMP/fb.err")" == 1 ]] \
    || fail "BL-1001: a $bad icon file did not print exactly one warning naming it: $(cat "$TMP/fb.err")"
done

# ---------- the shipped template documents the delta without BECOMING it ---
# The delta is the only mechanism a project has to restyle anything, and the two
# files a new project actually starts from are this template and the reference.
# It was documented in neither: the only prose explaining it lived in aidex's own
# .context/, which is gitignored and never travels. A project seeded from the
# template filled in its palette table in good faith and nothing happened.
TPL="$SKILL/assets/templates/artifact.md.template"
grep -qE '^#{2,6}[ \t]*Delta\b' "$TPL" \
  || fail "artifact.md.template has no ## Delta section — the one section the wrapper reads as CSS is missing from the file every new project copies"

# ...and that section must not carry a worked example. Scoping the rule to a
# section stops an example placed ELSEWHERE from being injected; it does nothing
# about one placed here, which every seeded project would inherit as its palette.
python3 - "$TPL" <<'TPLCHK' || fail "the template's ## Delta section ships a CSS declaration — every project seeded from it would inject that as its own palette"
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
sec = re.search(r"^(#{2,6})[ \t]*Delta\b[^\n]*\n(.*?)(?=^\1[ \t]|\Z)", text, re.M | re.S | re.I)
if sec is None:
    sys.exit(0)                    # the grep above already reported the missing section
fence = re.search(r"^```css[ \t]*\n(.*?)^```", sec.group(2), re.M | re.S)
if fence is None:
    sys.exit(0)                    # no fence at all also injects nothing
body = re.sub(r"/\*.*?\*/", "", fence.group(1), flags=re.S)
sys.exit(1 if re.search(r"[\w-]+\s*:\s*\S", body) else 0)
TPLCHK

# End to end: a project seeded from the unedited template inherits the kit and
# adds nothing of its own.
mkdir -p "$TMP/tpl/.context/reports"
mkdir -p "$TMP/tpl/.context/profiles"; cp "$TPL" "$TMP/tpl/.context/profiles/artifact.md"
bash "$WRAP" --title "From the template" --in "$TMP/delta-body.html" \
     --out "$TMP/tpl/.context/reports/t.html" >/dev/null 2>&1 \
  || fail "wrapping in a project seeded from the unedited template failed"
if [[ -f "$TMP/tpl/.context/reports/t.html" ]]; then
  grep -q '#116B5F' "$TMP/tpl/.context/reports/t.html" \
    && fail "the template's worked EXAMPLE reached the page — an example is not the delta"
  grep -q 'artifact-kit — components' "$TMP/tpl/.context/reports/t.html" \
    || fail "a page built in a template-seeded project lost the kit"
fi

# ---------- the composer speaks the page's language, not one hard-coded ----
# The kit ships to every project; only the project carries a language. Spanish
# display strings baked into the suite would ship Spanish to all of them.
grep -q "document.documentElement.lang" "$KIT/composer.js" \
  || fail "composer.js does not read <html lang> — its display strings are hard-coded to one language"
for key in en es; do
  grep -qE "^\s*$key: \{" "$KIT/composer.js" \
    || fail "composer.js has no '$key' entry in its strings table"
done

# ...and the chrome too, not only the status messages. The composer replaces a
# button or rail-head label only when it is EXACTLY the skeleton's English
# default — so the two must stay in lockstep, or retitling the skeleton
# silently turns the localisation off and every non-English page ships English
# buttons again (field pages were translating them by hand).
en_copy="$(sed -nE "s/^[[:space:]]*copy: '([^']*)'.*/\1/p" "$KIT/composer.js" | sed -n 1p)"
en_contents="$(sed -nE "s/^[[:space:]]*contents: '([^']*)'.*/\1/p" "$KIT/composer.js" | sed -n 1p)"
[[ -n "$en_copy" && -n "$en_contents" ]] \
  || fail "composer.js lost its chrome labels (copy/contents) — the buttons stop being localised"
grep -qF ">$en_copy<" "$KIT/skeleton.html" \
  || fail "skeleton.html's copy-button label is not the composer's en.copy ('$en_copy') — the exact-match replacement no-ops and non-English pages keep English buttons"
grep -qF ">$en_contents<" "$KIT/skeleton.html" \
  || fail "skeleton.html's rail head is not the composer's en.contents ('$en_contents') — same silent no-op"

# The v4 storage schema (one flat free-text list) must keep restoring: a
# reader's browser may hold an answer set saved before the typed keying, and
# dropping the branch would lose it on the very reload that should recover it.
grep -q "Array.isArray(s.f)" "$KIT/composer.js" \
  || fail "composer.js lost the v4 flat-schema restore branch — pre-v5 saved answers stop restoring"

# ---------- the round marker counts from the BASELINE, not from disk -------
#
# The composer drops a SENT answer when the round advances, so what counts as a
# new round is load-bearing. A failing wrap does NOT advance the baseline, so
# counting from the file would increment across a round the reader never saw and
# blank answers on it.
RND="$TMP/rounds"
mkdir -p "$RND/.context/reports"
PG="$RND/.context/reports/r.html"
round_of() { sed -nE 's/.*<meta name="consult-round" content="([0-9]+)">.*/\1/p' "$1" | sed -n 1p; }

printf '<div class="page"><main class="main"><h1>Round probe</h1></main></div>\n' > "$TMP/rbody.html"
bash "$WRAP" --title "Round probe" --in "$TMP/rbody.html" --out "$PG" >/dev/null 2>&1 \
  || fail "the round probe failed to wrap"
[[ "$(round_of "$PG")" == "1" ]] \
  || fail "a first page is not round 1 (got '$(round_of "$PG")')"

bash "$WRAP" --title "Round probe" --in "$TMP/rbody.html" --out "$PG" >/dev/null 2>&1
[[ "$(round_of "$PG")" == "2" ]] \
  || fail "a regeneration did not advance the round (got '$(round_of "$PG")')"

# A wrap that FAILS the contract: an external script is the cheapest violation.
printf '<div class="page"><main class="main"><h1>Bad</h1><script src="https://x/y.js"></script></main></div>\n' > "$TMP/rbad.html"
bash "$WRAP" --title "Round probe" --in "$TMP/rbad.html" --out "$PG" >/dev/null 2>&1
rc=$?
[[ "$rc" -ne 0 ]] || fail "the deliberately-violating page passed the contract — the round test proves nothing"
# CHANGED 2026-09-20. This used to read the round off $PG, because a failing wrap
# was left there. The failing render moved out of the reader's path — $PG is rolled
# back to the last version that passed — so the round-3 stamp is read off the kept
# render instead, and $PG must still be the round the reader last saw. Both halves
# matter: the failing wrap really did stamp 3 (it is not reusing the round), and a
# reader reloading $PG in the meantime does not see a round advance.
FAILED_PG="$RND/.context/reports/.aidex-artifact-prev/r.html.failed"
[[ -f "$FAILED_PG" && "$(round_of "$FAILED_PG")" == "3" ]] \
  || fail "the failing wrap did not stamp its own round (got '$(round_of "$FAILED_PG")')"
[[ "$(round_of "$PG")" == "2" ]] \
  || fail "the rolled-back page is not the round the reader last saw (got '$(round_of "$PG")')"

bash "$WRAP" --title "Round probe" --in "$TMP/rbody.html" --out "$PG" >/dev/null 2>&1 \
  || fail "the fixed page failed to wrap"
[[ "$(round_of "$PG")" == "3" ]] \
  || fail "the round was counted from the file on disk, not from the baseline: a failed wrap and its fix advanced it twice (got '$(round_of "$PG")', expected 3)"

# The composer must actually read it, or the wrapper stamps a marker nothing uses.
grep -q 'consult-round' "$KIT/composer.js" \
  || fail "composer.js never reads the consult-round marker the wrapper stamps"

# ---------- the round an item was DECIDED in is stamped on the item --------
#
# BL-421: the page stored its round once and the verdict text per item, so "how
# many rounds did this consultation take to decide everything" — what the
# artifacts facet promises its reader — was not derivable from the page. The
# author's sidecar carries no stamp and is re-wrapped every round, so the stamp
# has to come from the previous PASSING render: an item decided in round 2 must
# still read 2 in round 3, and only a CHANGED verdict takes the later round.
DEC="$TMP/decided"
mkdir -p "$DEC/.context/reports"
DPG="$DEC/.context/reports/d.html"
stamp_of() {  # file id
  sed -nE 's/.*data-id="'"$2"'"[^>]*data-decided-round="([0-9]+)".*/\1/p' "$1" | sed -n 1p
}
# BL-507: `consult-round` is the READER's round, so each round of this probe is
# opened by saving the reply to the one before it. The expected numbers below are
# unchanged: they were "wrap 2, wrap 3" and are now "reader round 2, 3" (one wrap
# each), which is what the decided-round stamp is meant to record.
answer() { printf 'Q1: ok\n' | bash "$SKILL/scripts/save-reply.sh" "$DPG" - >/dev/null 2>&1; }
decided_body() {  # verdict -> a skeleton page whose Q1 is decided
  sed 's|<section class="consult-item" data-id="Q1"|<section class="consult-item" data-decided="'"$1"'" data-id="Q1"|' \
    "$TMP/body.html" > "$TMP/dbody.html"
}

cp "$TMP/body.html" "$TMP/dbody.html"
bash "$WRAP" --title "Decided probe" --in "$TMP/dbody.html" --out "$DPG" >/dev/null 2>&1 \
  || fail "round 1 of the decided probe failed to wrap"
grep -q 'data-decided-round' "$DPG" \
  && fail "an item with no decision was stamped with a round"

decided_body "we keep it"
answer
out="$(bash "$WRAP" --title "Decided probe" --in "$TMP/dbody.html" --out "$DPG" 2>&1)" \
  || fail "round 2 of the decided probe failed to wrap: $out"
[[ "$(stamp_of "$DPG" Q1)" == "2" ]] \
  || fail "the wrapper did not stamp data-decided-round on the item decided this round (got '$(stamp_of "$DPG" Q1)')"
[[ -z "$(stamp_of "$DPG" Q2)" ]] \
  || fail "an undecided item was stamped with a round (got '$(stamp_of "$DPG" Q2)')"

answer
bash "$WRAP" --title "Decided probe" --in "$TMP/dbody.html" --out "$DPG" >/dev/null 2>&1 \
  || fail "round 3 of the decided probe failed to wrap"
[[ "$(round_of "$DPG")" == "3" && "$(stamp_of "$DPG" Q1)" == "2" ]] \
  || fail "the item decided in round 2 was re-stamped when the page moved on (round '$(round_of "$DPG")', stamp '$(stamp_of "$DPG" Q1)')"

# BL-545: the same verdict in another markdown spelling is the same decision, the
# plain form `decide` compares in. No reply here, so an unfixed wrapper stamps 3.
decided_body "**we keep it**"
bash "$WRAP" --title "Decided probe" --in "$TMP/dbody.html" --out "$DPG" >/dev/null 2>&1 \
  || fail "the re-spelled verdict failed to wrap"
[[ "$(stamp_of "$DPG" Q1)" == "2" ]] \
  || fail "BL-545: re-spelling a decided verdict in markdown (we keep it -> **we keep it**) reset its round (got '$(stamp_of "$DPG" Q1)', want 2)"
# ...and the spaces inside the markers fold away too: strip AFTER the markup goes.
decided_body "** we keep it **"
bash "$WRAP" --title "Decided probe" --in "$TMP/dbody.html" --out "$DPG" >/dev/null 2>&1 \
  || fail "the re-spelled verdict with inner spaces failed to wrap"
[[ "$(stamp_of "$DPG" Q1)" == "2" ]] \
  || fail "BL-545: re-spelling a decided verdict as '** we keep it **' reset its round (got '$(stamp_of "$DPG" Q1)', want 2)"

decided_body "no, the other one"
answer
bash "$WRAP" --title "Decided probe" --in "$TMP/dbody.html" --out "$DPG" >/dev/null 2>&1 \
  || fail "round 4 of the decided probe failed to wrap"
[[ "$(stamp_of "$DPG" Q1)" == "4" ]] \
  || fail "an item RE-decided with a different verdict kept its old round (got '$(stamp_of "$DPG" Q1)')"

# F2 — MIGRATION. Every page whose last passing render predates the stamp has
# decided items and no stamp on them. Stamping those with the current round is a
# confident wrong answer: the item was decided some earlier round nobody recorded.
# It stays unstamped, and the reader says `unknown`.
BASE="$DEC/.context/reports/.aidex-artifact-prev/d.html"
[[ -f "$BASE" ]] || fail "the decided probe left no baseline to age"
answer
sed -i.bak -E 's/ data-decided-round="[0-9]+"//g' "$BASE" && rm -f "$BASE.bak"
bash "$WRAP" --title "Decided probe" --in "$TMP/dbody.html" --out "$DPG" >/dev/null 2>&1 \
  || fail "round 5 of the decided probe failed to wrap"
[[ -z "$(stamp_of "$DPG" Q1)" ]] \
  || fail "an item already decided in a baseline that predates the stamp was dated with the CURRENT round (got '$(stamp_of "$DPG" Q1)')"
# ...and the migration case is only the unchanged one: the same page with a new
# verdict is decided NOW, and says so.
decided_body "a third answer"
answer
bash "$WRAP" --title "Decided probe" --in "$TMP/dbody.html" --out "$DPG" >/dev/null 2>&1 \
  || fail "round 6 of the decided probe failed to wrap"
[[ "$(stamp_of "$DPG" Q1)" == "6" ]] \
  || fail "re-deciding an unstamped legacy item did not stamp the round it was re-decided in (got '$(stamp_of "$DPG" Q1)')"

# F3 — a hand-written stamp whose value is not digits. The guard reads digits, so
# an invalid one used to be invisible and the wrapper appended a SECOND attribute.
sed 's|<section class="consult-item" data-id="Q1"|<section class="consult-item" data-decided="x" data-decided-round="two" data-id="Q1"|' \
  "$TMP/body.html" > "$TMP/dbody.html"
bash "$WRAP" --title "Decided probe" --in "$TMP/dbody.html" --out "$DPG" >/dev/null 2>&1 \
  || fail "the hand-stamped page failed to wrap"
q1tag="$(grep -o '<section class="consult-item"[^>]*data-id="Q1"[^>]*>' "$DPG" | sed -n 1p)"
[[ "$(grep -o 'data-decided-round=' <<<"$q1tag" | wc -l | tr -d ' ')" == "1" ]] \
  || fail "the item carries more than one data-decided-round after an invalid hand stamp: $q1tag"
grep -q 'data-decided-round="[0-9]\+"' <<<"$q1tag" \
  || fail "the invalid hand stamp was left in place instead of being replaced by a round: $q1tag"

# F4 — a raw `>` inside a quoted attribute is valid HTML a hand-written body can
# carry. The item-tag match used to stop at it and splice the stamp INTO the
# verdict: `data-decided="A - data-decided-round="7"> keep"`, which the contract
# passed and every later round read back as the verdict. Last in the tag, as the
# field case had it: before `data-id` or `data-title`, the checker's own item
# regex loses those attributes first.
sed 's|data-id="Q1" data-title="Short name for this question"|& data-decided="A -> keep"|' \
  "$TMP/body.html" > "$TMP/dbody.html"
out="$(bash "$WRAP" --title "Decided probe" --in "$TMP/dbody.html" --out "$DPG" 2>&1)" \
  || fail "the page whose verdict holds a raw > failed to wrap: $out"
python3 - "$DPG" <<'PY' || fail "a raw > inside data-decided corrupted the item's tag when the round was stamped"
import re, sys
from html.parser import HTMLParser
class P(HTMLParser):
    q1 = None
    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if a.get("data-id") == "Q1" and self.q1 is None:
            self.q1 = a
p = P(); p.feed(open(sys.argv[1], encoding="utf-8").read())
a = p.q1 or {}
ok = (a.get("data-decided") == "A -> keep"
      and re.fullmatch(r"\d+", a.get("data-decided-round") or ""))
if not ok:
    print("  Q1 attrs:", a, file=sys.stderr)
sys.exit(0 if ok else 1)
PY

# ---------- the recommendation is ONE declaration, on both surfaces --------
# It travelled in `data-label` alone once, which is the composer's copy string:
# the marker reached the pasted reply and was invisible on the page.
grep -q 'data-recommended' "$KIT/composer.js" \
  || fail "composer.js does not read data-recommended — the badge and the copied suffix have no source"
grep -q 'data-recommended' "$KIT/components.css" \
  || fail "components.css has no data-recommended rule — the badge has no styles"
grep -q 'data-recommended' "$SKILL/assets/templates/consultation-block.html.template" \
  || fail "the consultation template does not show data-recommended — an author copying it has no affordance and will type the marker into data-label again"
# ...and the template names .opts as the wrapper, so the group is not re-invented.
grep -q 'class="opts one"' "$SKILL/assets/templates/consultation-block.html.template" \
  || fail "the consultation template no longer shows class=\"opts one\" for a radio group"

# ---------- per-item clear arrives by wrapping, not by authoring -----------
grep -q 'consult-clear' "$KIT/composer.js" \
  || fail "composer.js does not inject a per-item clear control"

# BL-268: the injected "other" choice, and it must stay OUT of the question
# fingerprint — it is text inside the item, so hashing it would mark every
# answer stored before the upgrade as "the question changed" and drop it.
grep -q 'kit-other' "$KIT/composer.js" \
  || fail "composer.js does not inject the 'other' choice into option groups"
grep -qE "querySelectorAll\('[^']*\.kit-other[^']*\.kit-notnow[^']*\.kit-ask[^']*\.kit-provisional[^']*'\)\.forEach\(function \(c\) \{ c\.remove\(\); \}\)" "$KIT/composer.js" \
  || fail "composer.js hashes an injected control ('other', 'not now' or the ask row) into the question fingerprint — every stored answer is dropped on the upgrade"
grep -q 'consult-clear' "$KIT/components.css" \
  || fail "components.css has no .consult-clear rule — the injected control is unstyled"
grep -q 'consult-clear' "$SKILL/assets/templates/consultation-block.html.template" \
  && fail "the consultation template hand-writes a clear control — it is injected, so a copied block would end up with two"

# BL-325 / BL-381: the ask row, injected per ITEM (v18) — five tagged asks as
# checkboxes outside the answer group, plus a "not now" radio inside it. The
# markers they paste are the strings here that are never translated: the
# session on the other side greps them, the same split the composer's header
# makes for `blank`.
grep -q 'kit-ask' "$KIT/composer.js" \
  || fail "composer.js does not inject the ask row"
for m in '[explain-state]' '[explain-options]' '[explain-why]' '[explain-simpler]' '[question]' '[reframe]' '[show-me]' '[go-deep]' '[investigate]' '[not-now]' '[provisional]'; do
  grep -qF "'$m'" "$KIT/composer.js" \
    || fail "composer.js lost the fixed $m marker — the request stops being machine-readable in the paste"
done
# The retired chip: 0 uses in 333 answered items (census 2026-09-20), replaced
# by [question] + the notes box. It must be gone from the row, not merely unused.
grep -qF "'[explain-term]'" "$KIT/composer.js" \
  && fail "composer.js still injects the retired [explain-term] chip"
grep -q 'kit-term' "$KIT/composer.js" \
  && fail "composer.js still carries the retired term box"
grep -q 'kit-provisional' "$KIT/composer.js" \
  || fail "composer.js never marks an option-plus-ask item provisional — the page gives the reader no signal that the option is not a decision"
grep -q 'kit-provisional' "$KIT/components.css" \
  || fail "components.css has no .kit-provisional rule — the injected line is unstyled"
grep -q 'kit-ask' "$KIT/components.css" \
  || fail "components.css has no .kit-ask rule — the injected row is unstyled"
grep -q 'kit-notnow' "$KIT/components.css" \
  || fail "components.css has no .kit-notnow rule — the injected choice is unstyled"
grep -Eq 'kit-ask|kit-notnow|kit-explain' "$SKILL/assets/templates/consultation-block.html.template" \
  && fail "the consultation template hand-writes an ask control — it is injected, so a copied block would end up with two"
# BL-327: tokens.css declares :root[data-theme=…] and nothing had ever set it.
grep -q 'kit-theme' "$KIT/composer.js" \
  || fail "composer.js does not inject the theme control — the explicit data-theme palette is dead code again"
grep -qF "'aidex-kit-theme:' + location.pathname" "$KIT/composer.js" \
  || fail "composer.js lost the path-scoped theme store — the choice stops surviving a reload"
grep -q 'kit-theme' "$KIT/components.css" \
  || fail "components.css has no .kit-theme rule — the injected control is unstyled"
grep -q 'data-theme' "$KIT/tokens.css" \
  || fail "tokens.css no longer declares the explicit-theme palette the control switches to"

for m in 'explain-state' 'explain-options' 'explain-why' 'explain-simpler' 'question' 'reframe' 'show-me' 'go-deep' 'investigate' 'not-now' 'provisional'; do
  grep -qF "[$m]" "$SKILL/references/unreadable-question.md" \
    || fail "the canon never documents the $m marker — a session reading a paste has nothing that says what it means"
done

[[ "$failures" -eq 0 ]] || { echo "$failures failure(s)"; exit 1; }
echo "OK — the kit builds a page that passes the artifact contract, and stays in lockstep with it"
