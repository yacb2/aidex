#!/usr/bin/env bash
# test-render-probe.sh — render-probe.sh fails each defect fixture with the right
# class and names the element, passes the clean one, writes both screenshots, keeps
# its two exemptions honest in both directions (consult-bar), runs each render contract
# class (--contract) on a failing and a passing fixture, exits 3 with the install
# command when Playwright or its Chromium cannot be found, and exits 4 (not 1, not 0)
# when the probe itself crashes.
#
# The .html fixtures under fixtures/render-probe/ are page BODIES; each is wrapped
# here with the real wrap-report.sh, so every run probes a page carrying the current
# kit rather than a frozen copy of an old one. The .spec.md ones are built with
# spec_build.py, which wraps them itself.
#
# The exit-3 case runs always. The rest needs Playwright (AIDEX_PLAYWRIGHT_DIR or a
# global install); without it the test prints SKIP and exits 2, which run-all.sh
# reports as a skip, never as a pass.
#
# Run with: bash skills/artifact/tests/test-render-probe.sh

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPTS="$(cd "$HERE/../scripts" && pwd -P)"
PROBE="$SCRIPTS/render-probe.sh"
FIX="$HERE/fixtures/render-probe"
# The probe's hang watchdog (AIDEX_PROBE_DEADLINE s per page, default 60) is a guard,
# not an assertion: 300 s here, pinned so an inherited value cannot shrink it. A correct
# probe on a loaded machine (run-all.sh's parallel pool) overran 60 s on the gallery page;
# a real hang still ends, at 300 s, as a failure. The hang case below pins its own 5 s.
export AIDEX_PROBE_DEADLINE=300

PASS=0 FAIL=0
ok()  { printf '  ok: %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf '  FAIL: %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

TMP="$(mktemp -d)"
LIVE=""
trap 'rm -rf "$TMP"; [[ -n "$LIVE" ]] && kill "$LIVE" 2>/dev/null' EXIT

# has_shot <shots-dir> <name>: both full-page PNGs of the page exist in its run subdirectory.
has_shot() { local d f; for d in "$1/$2".run-*; do [[ -s "$d/$2-1280.png" && -s "$d/$2-390.png" ]] && return 0; done; return 1; }

echo "== Playwright missing =="
# Both lookups pointed at nothing: no AIDEX_PLAYWRIGHT_DIR hit and an npm prefix
# whose global root is empty.
out="$(AIDEX_PLAYWRIGHT_DIR="$TMP/none" npm_config_prefix="$TMP/none" bash "$PROBE" "$FIX/clean.html" 2>&1)"; rc=$?
[[ $rc -eq 3 ]] && ok "exits 3 without Playwright" || bad "exit $rc without Playwright, expected 3"
grep -q 'npm i -g playwright' <<<"$out" && ok "prints the install command" || bad "no install command in: $out"

# Is Playwright reachable the way the wrapper looks for it?
have=0
[[ -n "${AIDEX_PLAYWRIGHT_DIR:-}" && -f "$AIDEX_PLAYWRIGHT_DIR/node_modules/playwright/package.json" ]] && have=1
g="$(npm root -g 2>/dev/null || true)"
[[ -n "$g" && -f "$g/playwright/package.json" ]] && have=1
if [[ $have -eq 0 ]]; then
  echo "SKIP: Playwright not found (set AIDEX_PLAYWRIGHT_DIR or npm i -g playwright); only the exit-3 case ran ($PASS ok, $FAIL failed)"
  [[ $FAIL -eq 0 ]] && exit 2 || exit 1
fi

echo "== wrap the fixtures with the kit =="
# From an empty directory, so no project style profile is picked up.
for f in "$FIX"/*.html; do
  n="$(basename "$f" .html)"
  ( cd "$TMP" && bash "$SCRIPTS/wrap-report.sh" --title "$n" --lang es --in "$f" --out "$TMP/$n.html" ) >/dev/null 2>&1 \
    && ok "wrapped $n" || bad "wrap-report failed on $n"
done

echo "== clean page =="
out="$(bash "$PROBE" --shots "$TMP/shots" "$TMP/clean.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "clean fixture exits 0" || bad "clean fixture exit $rc: $out"
has_shot "$TMP/shots" clean \
  && ok "--shots writes clean-1280.png and clean-390.png" || bad "--shots did not write both screenshots"
[[ "$(grep -c '^{' <<<"$out")" -eq 2 ]] && ok "one JSON line per width" || bad "expected 2 JSON lines: $out"

# Playwright in the global root next to node: found without spawning npm (an npm on PATH
# that only records its calls). Only where this machine installs it there.
nroot="$(dirname "$(dirname "$(command -v node)")")/lib/node_modules"
if [[ -f "$nroot/playwright/package.json" ]]; then
  mkdir -p "$TMP/fakenpm"; printf '#!/bin/sh\necho called >> "%s/npm-calls"\nexit 1\n' "$TMP" > "$TMP/fakenpm/npm"
  chmod +x "$TMP/fakenpm/npm"; rm -f "$TMP/npm-calls"
  out="$(env -u AIDEX_PLAYWRIGHT_DIR -u npm_config_prefix PATH="$TMP/fakenpm:$PATH" bash "$PROBE" "$TMP/clean.html" 2>&1)"; rc=$?
  [[ $rc -eq 0 && ! -e "$TMP/npm-calls" ]] && ok "Playwright next to node is found without spawning npm" \
    || bad "next-to-node lookup: rc=$rc npm calls=$(wc -l < "$TMP/npm-calls" 2>/dev/null || echo 0): $out"
else
  echo "  note: Playwright is not in $nroot here; the no-npm lookup cell did not run"
fi

[[ "$(cat "$TMP/shots/.gitignore" 2>/dev/null)" == "*" ]] \
  && ok "--shots writes <dir>/.gitignore holding *" || bad "no self-ignoring .gitignore in the shots dir"
printf 'keep\n' > "$TMP/shots/.gitignore"
bash "$PROBE" --shots "$TMP/shots" "$TMP/clean.html" >/dev/null 2>&1
[[ "$(cat "$TMP/shots/.gitignore")" == keep ]] \
  && ok "an existing shots .gitignore is not rewritten" || bad "shots .gitignore overwritten"

mkdir -p "$TMP/pre/refs" "$TMP/pre/run-shots"
bash "$PROBE" --shots "$TMP/pre/refs" "$TMP/clean.html" >/dev/null 2>&1
[[ ! -e "$TMP/pre/refs/.gitignore" ]] \
  && ok "an existing non-shots directory the probe did not create gets no .gitignore" || bad "existing refs dir got a .gitignore"
bash "$PROBE" --shots "$TMP/pre/run-shots" "$TMP/clean.html" >/dev/null 2>&1
[[ "$(cat "$TMP/pre/run-shots/.gitignore" 2>/dev/null)" == "*" ]] \
  && ok "an existing directory named *-shots gets the .gitignore" || bad "-shots dir got no .gitignore"

echo "== a page archived with its work (reports/ -> reports/_archive/) =="
mkdir -p "$TMP/ar/reports/_archive" "$TMP/ar/other/_archive"
cp "$TMP/clean.html" "$TMP/ar/reports/_archive/gone.html"; cp "$TMP/clean.html" "$TMP/ar/other/_archive/gone.html"
out="$(bash "$PROBE" "$TMP/ar/reports/gone.html" 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"archived page: using $TMP/ar/reports/_archive/gone.html"* ]] \
  && ok "missing reports/ page: the _archive copy is probed and named" || bad "archive fallback: rc=$rc $out"
out="$(bash "$PROBE" "$TMP/ar/other/gone.html" 2>&1)"; rc=$?
[[ $rc -eq 2 && "$out" == *"no such file"* ]] && ok "outside reports/ a missing page stays a usage error" || bad "non-reports: rc=$rc $out"

echo "== a gallery consultation, built the normal route =="
# Rows JSON -> gallery-items.sh -> body -> wrap-report.sh, over real PNGs at the
# sizes a project captures (1600x900 desktop, 390x844 phone), written here so no
# binary is committed. What it guards is the kit's gallery layout itself: the
# before/after pair, the new-screen single capture, the phone cap on a mobile
# variant and the unrequested marker, none of which any other fixture draws.
GROOT="$TMP/gallery-root"
# before (shots/) a different grey from the after: the builder refuses identical live pairs,
# and every after a grey of its own: a repeated highlighted region is refused too.
gal_grey() {
  [[ $d == shots ]] && { echo 96; return; }
  case "$t:$cell" in
    light-desktop:with-data) echo 110;; light-desktop:empty) echo 120;; dark-desktop:with-data) echo 130;; dark-desktop:empty) echo 140;;
    light-mobile:with-data) echo 150;; light-mobile:empty) echo 160;; dark-mobile:with-data) echo 170;; *) echo 180;;
  esac
}
for d in shots actual; do for cell in with-data empty; do
  for t in light-desktop dark-desktop; do
    mkdir -p "$GROOT/$d/$t" && python3 "$HERE/png_fixture.py" "$GROOT/$d/$t/audit-$cell.png" 1600 900 $(gal_grey)
  done
  for t in light-mobile dark-mobile; do
    mkdir -p "$GROOT/$d/$t" && python3 "$HERE/png_fixture.py" "$GROOT/$d/$t/audit-$cell.png" 390 844 $(gal_grey)
  done
done; done
# BL-688: the new 1600x900 screen is a full-page overview, so its row names the region to look at.
echo '{"shown": {"x": 100, "y": 100, "w": 300, "h": 120}}' > "$GROOT/actual/light-desktop/audit-empty.regions.json"
# the other live rows differ from their before now (identical pairs are refused), so each names its region too
echo '{"shown": {"x": 100, "y": 100, "w": 300, "h": 120}}' > "$GROOT/actual/light-desktop/audit-with-data.regions.json"
echo '{"shown": {"x": 20, "y": 100, "w": 300, "h": 120}}' > "$GROOT/actual/light-mobile/audit-with-data.regions.json"
echo '{"shown": {"x": 20, "y": 100, "w": 300, "h": 120}}' > "$GROOT/actual/dark-mobile/audit-empty.regions.json"
if bash "$SCRIPTS/gallery-items.sh" "$FIX/gallery/rows.json" --root "$GROOT" --page "$TMP/gallery.html" \
     --group-id E --group-title "Galería audit" > "$TMP/gallery-group.html" 2>"$TMP/gallery-gen.err"; then
  ok "generated the gallery block from rows.json"
else
  bad "gallery-items.sh refused the fixture: $(cat "$TMP/gallery-gen.err")"
fi
python3 - "$FIX/gallery/frame.html" "$TMP/gallery-group.html" "$TMP/gallery-body.html" <<'PY'
import sys
frame, group = (open(p, encoding="utf-8").read() for p in sys.argv[1:3])
open(sys.argv[3], "w", encoding="utf-8").write(frame.replace("<!-- GALLERY -->", group))
PY
( cd "$TMP" && bash "$SCRIPTS/wrap-report.sh" --title "Galería" --lang es --in "$TMP/gallery-body.html" --out "$TMP/gallery.html" ) >/dev/null 2>&1 \
  && ok "wrapped the gallery consultation (contract OK)" || bad "wrap-report failed on the gallery consultation"
out="$(bash "$PROBE" --shots "$TMP/shots" "$TMP/gallery.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "the gallery consultation is clean at 1280 and 390 px" || bad "gallery exit $rc: $out"
has_shot "$TMP/shots" gallery \
  && ok "--shots writes gallery-1280.png and gallery-390.png" || bad "no gallery screenshots"

echo "== a chart built from a spec: the F-shape data =="
# Four bands x three series, -36.23 .. +272.87: the chart whose arm-B build cut
# its tick labels at the svg edge. Built by spec_build.py (a kit-wrapped page),
# never frozen, so the probe always sees what chart_svg.py draws today.
( cd "$TMP" && python3 "$SCRIPTS/spec_build.py" "$FIX/chart-f5.spec.md" -o "$TMP/chart-f5.html" ) >/dev/null 2>&1 \
  && ok "built chart-f5 from its spec" || bad "spec_build.py failed on chart-f5.spec.md"
out="$(bash "$PROBE" --shots "$TMP/shots" "$TMP/chart-f5.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "the F-shape chart is clean at 1280 and 390 px" || bad "chart-f5 exit $rc: $out"
has_shot "$TMP/shots" chart-f5 \
  && ok "--shots writes chart-f5-1280.png and chart-f5-390.png" || bad "no chart-f5 screenshots"

echo "== a chart whose names have no space to break at =="
# A 48-character model id as a series name, a URL as y-title, a long category
# label and twelve months: each ran past the 300-unit narrow svg or lost a label
# before the review round.
( cd "$TMP" && python3 "$SCRIPTS/spec_build.py" "$FIX/chart-long-word.spec.md" -o "$TMP/chart-long-word.html" ) >/dev/null 2>&1 \
  && ok "built chart-long-word from its spec" || bad "spec_build.py failed on chart-long-word.spec.md"
out="$(bash "$PROBE" "$TMP/chart-long-word.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "the long-word chart is clean at 1280 and 390 px" || bad "chart-long-word exit $rc: $out"

echo "== a path with no space to break at, in every kit box that carries prose =="
# A code path inside an item's h3 and inside the {recommended} option spilled at
# 390 px, and inside a verdict caption (small) at 1280 px: only p and li could
# break a word anywhere. The page h1 and the group/section h2 spilled the same way
# at 390 px (kit 30). The table cell, the callout and the bare-text div.note did
# not spill when this was written; their cells guard them. Built by spec_build.py,
# so the probe sees today's kit.
( cd "$TMP" && python3 "$SCRIPTS/spec_build.py" "$FIX/long-token.spec.md" -o "$TMP/long-token.html" ) >/dev/null 2>&1 \
  && ok "built long-token from its spec" || bad "spec_build.py failed on long-token.spec.md"
out="$(bash "$PROBE" "$TMP/long-token.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "the long-token page is clean at 1280 and 390 px" || bad "long-token exit $rc"
while read -r width elem; do
  hit="$(grep -E "^DEFECT long-token\.html @${width}px content-spills: $elem " <<<"$out" || true)"
  [[ -z "$hit" ]] && ok "no $elem spill at ${width}px" || bad "$hit"
done <<'EOF'
390 h3
390 div.opts
1280 small
390 h1
1280 h1
390 h2
1280 h2
390 td
1280 td
390 div.callout
1280 div.callout
390 div.note
1280 div.note
EOF

echo "== rail entries scrolled out of the index are not over the copy bar (BL-522.4) =="
# 24 items: at 1280x900 the rail's list scrolls inside its box, and the entries
# below its edge sit, unseen, under "Copiar mis respuestas" and the build line.
# The probe reported them as text-overlap (asset_lab BL-011: "Encontrado de paso"
# over the copy button at y=796); the screenshot shows the list clipped cleanly.
( cd "$TMP" && python3 "$SCRIPTS/spec_build.py" "$FIX/long-rail.spec.md" -o "$TMP/long-rail.html" ) >/dev/null 2>&1 \
  && ok "built long-rail from its spec" || bad "spec_build.py failed on long-rail.spec.md"
module="${AIDEX_PLAYWRIGHT_DIR:-}/node_modules/playwright"
[[ -f "$module/package.json" ]] || module="$g/playwright"
scrolls="$(PW="$module" node -e '
const { chromium } = require(process.env.PW);
(async () => {
  const b = await chromium.launch(); const p = await b.newPage({ viewport: { width: 1280, height: 900 } });
  await p.goto("file://" + process.argv[1]);
  console.log(await p.evaluate(() => { const l = document.querySelector(".rail .raillist"); return l.scrollHeight > l.clientHeight + 100; }));
  await b.close();
})();' "$TMP/long-rail.html" 2>&1)"
[[ "$scrolls" == true ]] && ok "the fixture's rail list scrolls at 1280x900 (precondition)" || bad "the rail list does not scroll: $scrolls"
out="$(bash "$PROBE" "$TMP/long-rail.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "long-rail is clean at 1280 and 390 px" || bad "long-rail exit $rc: $(grep '^DEFECT' <<<"$out")"

echo "== no rail entry is cut in half at the list's edge above the copy bar (BL-923) =="
# The list scrolls, but its window ended wherever the viewport put it: at 1280x900 an
# entry straddled the edge, cut through the middle at the rule above "Copiar mis
# respuestas" (rail-near-fit: the last one, "Notas generales", overflowing by half its
# height; long-rail: an item halfway down). Measured as loaded at the page top at three
# heights; at the page bottom, where the last entry must still be wholly in the window,
# and there again after answering the last item and after Copy (each grows the copy bar's
# status line and shrinks the list while it is scrolled); after a resize to 860 there;
# back at the top, where the spy has scrolled the list up again; loaded at #Q18 (the spy
# runs before the list is first fitted); and after a resize from 700 to 900. In every case
# the entry the reader is at (aria-current) is wholly in the window, a resize from 700 to
# 900 leaves the window the height a fresh load at 900 gets, and the page raises no error
# event (a ResizeObserver that resizes what it observes does). The probe's content-cut treats a
# scroller as a window by design (BL-522.4), so this is the rail's own measurement.
( cd "$TMP" && python3 "$SCRIPTS/spec_build.py" "$FIX/rail-near-fit.spec.md" -o "$TMP/rail-near-fit.html" ) >/dev/null 2>&1 \
  && ok "built rail-near-fit from its spec" || bad "spec_build.py failed on rail-near-fit.spec.md"
railcut="$(PW="$module" node -e '
const { chromium } = require(process.env.PW);
const measure = () => {
  const l = document.querySelector(".rail .raillist"), lt = l.getBoundingClientRect().top, edge = lt + l.clientHeight;
  const items = [...l.querySelectorAll(".railitem")], last = items[items.length - 1].getBoundingClientRect();
  const cut = items.filter(a => { const r = a.getBoundingClientRect(); return r.top < edge - 0.5 && r.bottom > edge + 0.5; })
    .map(a => JSON.stringify(a.textContent.trim().slice(0, 24)) + "@" + Math.round(a.getBoundingClientRect().top) + "-" + Math.round(a.getBoundingClientRect().bottom) + "/edge" + Math.round(edge));
  // what the window ends on: the lowest child wholly inside it (an entry, never a separator)
  const ends = [...l.children].filter(e => e.getBoundingClientRect().bottom <= edge + 0.5).pop().className.split(" ")[0];
  const cur = l.querySelector("[aria-current]"), cr = cur && cur.getBoundingClientRect();
  const curIn = !!cur && cr.top >= lt - 0.5 && cr.bottom <= edge + 0.5;
  return [l.scrollHeight > l.clientHeight, cut.length, last.bottom <= edge + 0.5, l.clientHeight, ends, curIn, window.__errs.length,
          (cut.join(",") || "-") + (window.__errs.length ? " errors:" + JSON.stringify(window.__errs) : "")].join(" ");
};
// two frames: the scroll event (the rail spy) and the observer that sizes the list both run in one
const settled = p => p.evaluate(() => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))));
const scroll = async (p, y) => { await p.evaluate(y => window.scrollTo(0, y), y); await settled(p); };
(async () => {
  const b = await chromium.launch();
  const open = async (h, url) => {
    const p = await b.newPage({ viewport: { width: 1280, height: h } });
    await p.addInitScript(() => { window.__errs = []; window.addEventListener("error", e => window.__errs.push(e.message)); });
    await p.goto(url); await settled(p); return p;
  };
  for (const page of process.argv.slice(1)) {
    const n = page.split("/").pop();
    for (const h of [900, 860, 800]) {
      const p = await open(h, "file://" + page);
      console.log(n, "top" + h, await p.evaluate(measure));
      if (h === 900) {
        await scroll(p, 1e6);
        console.log(n, "bottom900", await p.evaluate(measure));
        await p.evaluate(() => { const r = document.querySelectorAll(".consult-item input[type=radio]"); r[r.length - 1].click(); });
        await settled(p);
        console.log(n, "answered900", await p.evaluate(measure));
        await p.click("#consult-copy"); await settled(p);
        console.log(n, "copied900", await p.evaluate(measure));
        await p.setViewportSize({ width: 1280, height: 860 }); await settled(p);
        console.log(n, "scrolled-resized860", await p.evaluate(measure));
        await p.setViewportSize({ width: 1280, height: 900 }); await scroll(p, 1e6); await scroll(p, 0);
        console.log(n, "back900", await p.evaluate(measure));
      }
      await p.close();
    }
    let p = await open(900, "file://" + page + "#Q18");
    console.log(n, "hash900", await p.evaluate(measure));
    await p.close();
    p = await open(700, "file://" + page);
    await p.setViewportSize({ width: 1280, height: 900 }); await settled(p);
    console.log(n, "resized900", await p.evaluate(measure));
    await p.close();
  }
  await b.close();
})();' "$TMP/rail-near-fit.html" "$TMP/long-rail.html" 2>&1)"
# one line per page and case: <page> <case> <list scrolls> <entries cut> <last entry in the window>
# <list height> <ends on> <aria-current in the window> <error events> <which>
# the list height of one page and case (bash 3.2 has no associative array)
railh() { awk -v k="$1 $2" '$1 " " $2 == k { print $6 }' <<<"$railcut"; }
while read -r pg cs sc nc lastin ch ends curin nerr which; do
  [[ "$sc" == true ]] || bad "$pg $cs: the rail list does not scroll (precondition): $sc"
  [[ "$cs" =~ ^(bottom|answered|copied)900$ ]] && { [[ "$lastin" == true ]] && ok "$pg $cs: the last rail entry is wholly in the list's window" \
    || bad "$pg $cs: the last rail entry is not in the window"; }
  [[ "$cs" == top* ]] && { [[ "$ends" == railitem ]] && ok "$pg $cs: the window ends on an entry" \
    || bad "$pg $cs: the window ends on a $ends (a second rule over the copy bar's)"; }
  [[ "$nc" == 0 ]] && ok "$pg $cs: no rail entry cut at the list's edge" || bad "$pg $cs: $nc rail entry cut at the list's edge: $which"
  [[ "$curin" == true ]] && ok "$pg $cs: the current entry is in the window" || bad "$pg $cs: the aria-current entry is not wholly in the window"
  [[ "$nerr" == 0 ]] && ok "$pg $cs: no error event" || bad "$pg $cs: $nerr error event(s): $which"
done < <(grep -E '^(rail-near-fit|long-rail)\.html ' <<<"$railcut")
[[ "$(grep -cE '^(rail-near-fit|long-rail)\.html ' <<<"$railcut")" -eq 20 ]] \
  && ok "twenty rail measurements (two pages x ten cases)" || bad "rail measurement did not run: $railcut"
for pg in rail-near-fit.html long-rail.html; do
  got="$(railh "$pg" resized900)" want="$(railh "$pg" top900)"
  [[ -n "$got" && "$got" == "$want" ]] && ok "$pg resized900: the list window is the height a fresh load gets ($want px)" \
    || bad "$pg resized900: the list window is ${got:-?} px, a fresh load gets ${want:-?} px"
done
out="$(bash "$PROBE" "$TMP/rail-near-fit.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "rail-near-fit is clean at 1280 and 390 px" || bad "rail-near-fit exit $rc: $(grep '^DEFECT' <<<"$out")"

echo "== a code span breaks between its path segments, not inside a word (BL-924) =="
# At 390 px `overflow-wrap: anywhere` (p, li, a td.brk) cut filenames mid-word, e.g.
# `invoice_generator_v|2/build...` in prose and `test_b|uild...` in a 3-column file table:
# Chromium has no break opportunity after "_", "." or "/" (the `assets/illustrations/...`
# path has only slashes). Each line break inside an inline code span must come right
# after "_", ".", "/" or "-" (a "/" between two digits and a "-" before one do not count:
# a date stays whole, BL-585), or else, as the fallback, on a line of the span that has no
# such point to break at (the fixture's `averyvery...`); the page must not scroll sideways.
# Spans that must stay on one line: a date, a short cell of a table (td.nw, BL-248), a code
# block's line (it scrolls), and, after a resize from 390 to 844 px, every td.nw and th
# whose 3-column table had dropped its no-wrap at 390. Chromium breaks at a <wbr> even under
# nowrap and pre, so none may be left there.
( cd "$TMP" && python3 "$SCRIPTS/spec_build.py" "$FIX/code-break.spec.md" -o "$TMP/code-break.html" ) >/dev/null 2>&1 \
  && ok "built code-break from its spec" || bad "spec_build.py failed on code-break.spec.md"
breaks="$(PW="$module" node -e '
const { chromium } = require(process.env.PW);
// one line per code span: <case> <where> <text> <status: whole|ok|bad> <breaks> <fallback breaks> <bad breaks>
const spans = only => [...document.querySelectorAll(".main code")].map(c => {
  const box = c.closest("pre, th, td, p, li"), where = box.tagName.toLowerCase() + (box.matches("td.nw") ? ".nw" : "");
  if (only && !/^(td\.nw|th)$/.test(where)) return null;
  const chars = [], tw = document.createTreeWalker(c, NodeFilter.SHOW_TEXT);
  for (let n; (n = tw.nextNode());) for (let i = 0; i < n.nodeValue.length; i++) {
    const r = document.createRange(); r.setStart(n, i); r.setEnd(n, i + 1);
    const b = r.getClientRects()[0]; if (b) chars.push([n.nodeValue[i], b.top]);
  }
  const t = chars.map(x => x[0]).join("");
  // a break before t[j] is allowed after _ . / - (not "/" between digits, not "-" before a digit)
  const allowed = j => { const a = t[j - 1], d = /\d/.test(t[j]);
    return a === "_" || a === "." || (a === "/" && !(d && /\d/.test(t[j - 2]))) || (a === "-" && !d); };
  let start = 0, n = 0, fb = 0; const badAt = [];
  chars.forEach((ch, i) => {
    if (!i || ch[1] <= chars[i - 1][1] + 2) return;
    n++;
    if (!allowed(i)) {
      let reach = false; for (let j = start + 1; j < i; j++) if (allowed(j)) reach = true;
      if (reach) badAt.push(t.slice(Math.max(0, i - 6), i) + "|" + t.slice(i, i + 6)); else fb++;
    }
    start = i;
  });
  return [/^\d+(\/\d+)+$/.test(t) ? "date" : where, t.replace(/\s+/g, "~").slice(0, 24), !n ? "whole" : badAt.length ? "bad" : "ok", n, fb, badAt.join(",") || "-"].join(" ");
}).filter(Boolean);
(async () => {
  const b = await chromium.launch();
  let p = await b.newPage({ viewport: { width: 390, height: 844 } });
  await p.goto("file://" + process.argv[1]);
  for (const l of await p.evaluate(spans, false)) console.log("390", l);
  await p.setViewportSize({ width: 844, height: 844 });
  await p.evaluate(() => new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))));
  for (const l of await p.evaluate(spans, true)) console.log("390to844", l);
  await b.close();
})();' "$TMP/code-break.html" 2>&1)"
nbreaks=0 nfb=0 nwhole=0 nresized=0
while read -r cs where text status n fb badat; do
  if [[ "$cs" == 390to844 || "$where" =~ ^(td\.nw|pre|date)$ ]]; then
    [[ "$cs" == 390to844 ]] && nresized=$((nresized + 1)) || nwhole=$((nwhole + 1))
    [[ "$status" == whole ]] && ok "$cs $where \`$text\` stays on one line" || bad "$cs $where \`$text\` wraps where it must not ($n break(s))"
    continue
  fi
  nbreaks=$((nbreaks + n)) nfb=$((nfb + fb))
  [[ "$status" != bad ]] && ok "$where \`$text\` breaks only between segments ($n break(s), $fb fallback)" \
    || bad "$where \`$text\` breaks inside a word at 390 px where a segment break was on the line: $badat"
done < <(grep -E '^390(to844)? ' <<<"$breaks")
[[ $nwhole -ge 19 ]] && ok "the fixture has $nwhole code spans that must stay whole (precondition)" || bad "too few whole spans ($nwhole): $breaks"
[[ $nbreaks -ge 20 && $nfb -ge 1 ]] && ok "the fixture's code spans break $nbreaks times at 390 px, $nfb as the fallback (precondition)" \
  || bad "too few breaks to measure ($nbreaks, fallback $nfb): $breaks"
grep -q '^390 td invoice_generator_v2.py ' <<<"$breaks" && grep -q '^390to844 td.nw invoice_generator_v2.py ' <<<"$breaks" && [[ $nresized -ge 6 ]] \
  && ok "precondition: the 3-column table drops its no-wrap at 390 and takes it back at 844 ($nresized spans)" \
  || bad "the resize precondition does not hold: $breaks"
out="$(bash "$PROBE" "$TMP/code-break.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "code-break is clean at 1280 and 390 px (no page scroll, nothing spills)" \
  || bad "code-break exit $rc: $(grep '^DEFECT' <<<"$out")"

echo "== the kit's own rows pass clean (must-pass, Phase 5) =="
# kit-rows.html is B-R-2's key/value ledger, the same ledger at 390 px, long
# unbreakable paths in a list and in prose, and a page taller than the viewport.
# Each of the four kit rules it guards was verified load-bearing by mutation
# (2026-09-25): back to minmax(20rem, 1fr) -> div.ledger content-spills @390;
# no overflow-wrap on p/li -> li and p content-spills @390; the key/value rules
# back to theirs (key shrinks to 1.8rem and cannot wrap, value has no 60% floor)
# -> span.k text-overlap; the theme pill fixed bottom-left again
# -> fixed-over-text at both widths.
out="$(bash "$PROBE" --shots "$TMP/shots" "$TMP/kit-rows.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "kit-rows fixture exits 0" || bad "kit-rows fixture exit $rc: $(grep '^DEFECT' <<<"$out")"
has_shot "$TMP/shots" kit-rows \
  && ok "--shots writes kit-rows-1280.png and kit-rows-390.png" || bad "no kit-rows screenshots"

echo "== a five-row ledger leaves no shaded empty track (BL-614) =="
# Two columns at 1280 px, so five rows leave the sixth track empty. The ledger used
# to draw a 1px gap over a --rule background, which showed that track as a grey cell.
# Per-cell borders instead: the container itself paints nothing.
out="$(bash "$PROBE" "$TMP/ledger-five.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "ledger-five fixture exits 0" || bad "ledger-five exit $rc: $(grep '^DEFECT' <<<"$out")"
module="${AIDEX_PLAYWRIGHT_DIR:-}/node_modules/playwright"
[[ -f "$module/package.json" ]] || module="$g/playwright"
lg="$(PW="$module" node -e '
const { chromium } = require(process.env.PW);
(async () => {
  const b = await chromium.launch(); const p = await b.newPage({ viewport: { width: 1280, height: 900 } });
  await p.goto("file://" + process.argv[1]);
  console.log(await p.evaluate(() => {
    const l = document.querySelector(".ledger"), cs = getComputedStyle(l);
    const probe = document.createElement("i"); probe.style.color = "var(--rule)"; document.body.append(probe);
    const rule = getComputedStyle(probe).color;
    const cols = cs.gridTemplateColumns.split(" ").length;
    return [l.children.length, cols, cs.backgroundColor === rule ? "rule-bg" : "no-rule-bg", cs.rowGap, cs.columnGap, getComputedStyle(l.children[0]).borderRightWidth].join(" ");
  }));
  await b.close();
})();' "$TMP/ledger-five.html" 2>&1)"
read -r rows cols bg rgap cgap cellb <<<"$lg"
[[ "$rows" == 5 && "$cols" -ge 2 ]] && ok "precondition: 5 rows in $cols columns at 1280 (an empty track exists)" || bad "ledger-five layout: $lg"
[[ "$bg" == no-rule-bg && "$rgap" =~ ^(normal|0px)$ && "$cgap" =~ ^(normal|0px)$ ]] \
  && [[ "$cellb" == 1px ]] \
  && ok ".ledger paints no --rule background and no gap, and each cell draws its own 1px border"  || bad ".ledger shades its empty track: $lg"

echo "== a diagram built from a spec (must pass clean) =="
# The F-shape flow, built by the real spec_build.py so the page carries today's
# diagram renderer: lr at 1280, its tb twin at 390. Clean at both widths, and the
# drawn text measured in the browser: at least 11 px at 390, at most the 17 px body
# at 1280, in the kit's sans font, the narrow twin the one shown at 390.
( cd "$TMP" && python3 "$SCRIPTS/spec_build.py" "$FIX/diagram-flow.spec.md" -o "$TMP/diagram-flow.html" ) >/dev/null 2>&1 \
  && ok "built diagram-flow from its spec" || bad "spec_build failed on diagram-flow.spec.md"
out="$(bash "$PROBE" --shots "$TMP/shots" "$TMP/diagram-flow.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "diagram-flow exits 0 at 1280 and 390" || bad "diagram-flow exit $rc: $out"
has_shot "$TMP/shots" diagram-flow \
  && ok "--shots writes both diagram-flow screenshots" || bad "no diagram-flow screenshots"
module="${AIDEX_PLAYWRIGHT_DIR:-}/node_modules/playwright"
[[ -f "$module/package.json" ]] || module="$g/playwright"
sizes="$(PW="$module" node -e '
const { chromium } = require(process.env.PW);
(async () => {
  const b = await chromium.launch();
  for (const width of [1280, 390]) {
    const p = await b.newPage({ viewport: { width, height: 900 } });
    await p.goto("file://" + process.argv[1]);
    console.log(width, await p.evaluate(() => {
      const px = [], shown = [];
      let tall = 0;
      for (const s of document.querySelectorAll("figure svg")) {
        if (getComputedStyle(s).display === "none") continue;
        shown.push(s.getAttribute("class"));
        const k = s.getBoundingClientRect().width / s.viewBox.baseVal.width;
        tall = Math.max(tall, s.getBoundingClientRect().height);
        for (const t of s.querySelectorAll("text")) px.push(parseFloat(t.getAttribute("font-size")) * k);
      }
      const sans = [...document.querySelectorAll("figure svg text")].every(t => !/mono/i.test(getComputedStyle(t).fontFamily));
      return [Math.min(...px).toFixed(1), Math.max(...px).toFixed(1), shown.join(",") || "-", sans, tall.toFixed(0)].join(" ");
    }));
  }
  await b.close();
})();' "$TMP/diagram-flow.html" 2>&1)"
read -r _ min1280 max1280 shown1280 sans1280 tall1280 <<<"$(grep '^1280 ' <<<"$sizes")"
read -r _ min390 max390 shown390 sans390 tall390 <<<"$(grep '^390 ' <<<"$sizes")"
[[ "$shown1280" == dg-wide && "$shown390" == dg-narrow ]] \
  && ok "the wide drawing shows at 1280, the narrow twin at 390" || bad "drawings shown: 1280=$shown1280 390=$shown390 ($sizes)"
awk -v a="$min390" 'BEGIN { exit !(a >= 11) }' \
  && ok "no diagram text under 11 px at 390 (smallest $min390 px)" || bad "diagram text at 390: smallest $min390 px ($sizes)"
awk -v a="$max1280" 'BEGIN { exit !(a <= 17) }' \
  && ok "no diagram text over the 17 px body at 1280 (largest $max1280 px)" || bad "diagram text at 1280: largest $max1280 px ($sizes)"
# F5's hand-drawn diagram was 407 px tall at 1280; a runaway route (a control point
# thousands of units out) passes every other check here and draws a 45,000 px figure.
awk -v a="$tall1280" 'BEGIN { exit !(a <= 610) }' \
  && ok "the diagram is at most 1.5x F5's height at 1280 (${tall1280} px)" || bad "diagram ${tall1280} px tall at 1280 ($sizes)"
[[ "$sans1280" == true && "$sans390" == true ]] \
  && ok "every diagram label resolves to the kit's sans font" || bad "a diagram label is in a monospace font ($sizes)"

echo "== a hand figure built from a spec is never drawn wider than its viewBox (BL-511) =="
# A 360-wide hand SVG with no width= attribute, the shape figure-sonnet ships. The
# kit's `figure svg { width: 100% }` stretched it to the 888 px column at 1280, about
# 2.5x, so 13 px text read near 32 px. The drawing must render at its own 360 px at
# 1280 (not a collapsed sliver either) and still shrink into the column at 390.
( cd "$TMP" && python3 "$SCRIPTS/spec_build.py" "$FIX/hand-figure.spec.md" -o "$TMP/hand-figure.html" ) >/dev/null 2>&1 \
  && ok "built hand-figure from its spec" || bad "spec_build failed on hand-figure.spec.md"
out="$(bash "$PROBE" "$TMP/hand-figure.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "hand-figure exits 0 at 1280 and 390" || bad "hand-figure exit $rc: $out"
fig="$(PW="$module" node -e '
const { chromium } = require(process.env.PW);
(async () => {
  const b = await chromium.launch();
  for (const width of [1280, 390]) {
    const p = await b.newPage({ viewport: { width, height: 900 } });
    await p.goto("file://" + process.argv[1]);
    console.log(width, await p.evaluate(() => {
      const s = document.querySelector("figure#mano svg");
      return [s.getBoundingClientRect().width.toFixed(1), document.querySelector(".main").clientWidth].join(" ");
    }));
  }
  await b.close();
})();' "$TMP/hand-figure.html" 2>&1)"
read -r _ w1280 col1280 <<<"$(grep '^1280 ' <<<"$fig")"
read -r _ w390 col390 <<<"$(grep '^390 ' <<<"$fig")"
awk -v a="$w1280" 'BEGIN { exit !(a >= 359 && a <= 360.5) }' \
  && ok "the 360-wide figure renders at its own width at 1280 (${w1280} px in a ${col1280} px column)" \
  || bad "the 360-wide figure renders ${w1280} px wide at 1280 (column ${col1280} px): scaled, not drawn at its size ($fig)"
awk -v a="$w390" -v c="$col390" 'BEGIN { exit !(a > 0 && a <= c) }' \
  && ok "the figure fits the ${col390} px column at 390 (${w390} px)" || bad "the figure is ${w390} px wide in a ${col390} px column at 390 ($fig)"

echo "== a graph is drawn at most at 1.2x its viewBox width (BL-513) =="
# The kit's `figure svg { width: 100% }` stretched a Graphviz graph to the 888 px
# column at 1280: a 62x404 vertical chain rendered 888 px wide, 14.3x, some 5,800 px
# tall. #cadena must render between 1.0x and 1.2x its viewBox width at 1280; #fila,
# wider than the 390 column can hold at 1.2x, must still shrink to exactly the column.
if ! command -v dot >/dev/null 2>&1; then
  echo "  SKIP: no Graphviz \`dot\` on PATH, the graph cases need it"
else
( cd "$TMP" && python3 "$SCRIPTS/spec_build.py" "$FIX/graph-scale.spec.md" -o "$TMP/graph-scale.html" ) >/dev/null 2>&1 \
  && ok "built graph-scale from its spec" || bad "spec_build failed on graph-scale.spec.md"
out="$(bash "$PROBE" "$TMP/graph-scale.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "graph-scale exits 0 at 1280 and 390" || bad "graph-scale exit $rc: $out"
gr="$(PW="$module" node -e '
const { chromium } = require(process.env.PW);
(async () => {
  const b = await chromium.launch();
  for (const width of [1280, 390]) {
    const p = await b.newPage({ viewport: { width, height: 900 } });
    await p.goto("file://" + process.argv[1]);
    console.log(width, await p.evaluate(() => {
      const col = document.querySelector(".main").clientWidth;
      return [col].concat(["cadena", "fila"].map(id => {
        const s = document.querySelector("figure#" + id + " svg");
        const w = s.getBoundingClientRect().width;
        return w.toFixed(1) + ":" + (w / s.viewBox.baseVal.width).toFixed(2);
      })).join(" ");
    }));
  }
  await b.close();
})();' "$TMP/graph-scale.html" 2>&1)"
read -r _ gcol1280 chain1280 row1280 <<<"$(grep '^1280 ' <<<"$gr")"
read -r _ gcol390 chain390 row390 <<<"$(grep '^390 ' <<<"$gr")"
for g in "cadena:$chain1280" "fila:$row1280"; do
  IFS=: read -r id w k <<<"$g"
  awk -v k="$k" 'BEGIN { exit !(k >= 1 && k <= 1.21) }' \
    && ok "#$id renders at ${k}x its viewBox width at 1280 (${w} px in a ${gcol1280} px column)" \
    || bad "#$id renders at ${k}x its viewBox width at 1280 (${w} px in a ${gcol1280} px column): over diagram's 1.2x cap ($gr)"
done
wc390="${chain390%%:*}" wr390="${row390%%:*}"
awk -v a="$wc390" -v c="$gcol390" 'BEGIN { exit !(a > 0 && a <= c) }' \
  && ok "#cadena fits the ${gcol390} px column at 390 (${wc390} px)" || bad "#cadena is ${wc390} px wide in a ${gcol390} px column at 390 ($gr)"
awk -v a="$wr390" -v c="$gcol390" 'BEGIN { d = a - c; exit !(d >= -1 && d <= 1) }' \
  && ok "#fila shrinks to the ${gcol390} px column at 390 (${wr390} px)" || bad "#fila is ${wr390} px wide in a ${gcol390} px column at 390, not shrunk to it ($gr)"
fi

echo "== crash and missing browser =="
# A page that breaks the measuring code: getComputedStyle is gone, so evaluate throws.
printf '<!doctype html><title>x</title><p>x</p><script>window.getComputedStyle = null</script>' > "$TMP/crash.html"
out="$(bash "$PROBE" "$TMP/crash.html" 2>&1)"; rc=$?
[[ $rc -eq 4 ]] && ok "a crash while measuring exits 4" || bad "crash exit $rc, expected 4: $out"
grep -q 'CRASH' <<<"$out" && ok "a crash says CRASH" || bad "no CRASH message in: $out"
# The views of a page run concurrently, but a crash is reported as the sequential probe did:
# the first failing width in 1280-then-390 order, named by file and width only, never by scheme.
grep -q '^render-probe: CRASH on [^ ]*crash.html @1280px: ' <<<"$out" \
  && ok "a crash names the first width, 'crash.html @1280px', whatever the race" || bad "crash label: $out"
# Only the 390 view throws: the 1280 line the sequential probe printed first must still appear.
printf '<!doctype html><title>x</title><p>hello</p><script>if (innerWidth < 500) window.getComputedStyle = null</script>' > "$TMP/narrow-crash.html"
out="$(bash "$PROBE" "$TMP/narrow-crash.html" 2>&1)"; rc=$?
[[ $rc -eq 4 ]] && grep -q '^{"file":"narrow-crash.html","width":1280,' <<<"$out" \
  && grep -q '^render-probe: CRASH on [^ ]*narrow-crash.html @390px: ' <<<"$out" \
  && ok "a crash at 390 still prints the 1280 line first, then 'CRASH on narrow-crash.html @390px:'" || bad "narrow crash (rc $rc): $out"
# Both views of a width crash, light sooner: the dark view's error names the crash, as in the
# sequential probe (LOOP-016 review round 2: Promise.all reported whichever failed first).
cat > "$TMP/scheme3.html" <<'HTML'
<!doctype html><title>x</title><p>x</p><svg width="100" height="40"><rect width="100" height="40" fill="#fff"/><text x="10" y="20">a</text></svg>
<script>
if (matchMedia("(prefers-color-scheme: light)").matches) window.getComputedStyle = () => { throw new Error("light early") };
else window.getComputedStyle = function () { const t = Date.now(); while (Date.now() - t < 1500); throw new Error("dark late"); };
</script>
HTML
out="$(bash "$PROBE" "$TMP/scheme3.html" 2>&1)"; rc=$?
[[ $rc -eq 4 ]] && grep >/dev/null '^render-probe: CRASH on [^ ]*scheme3.html @1280px: page.evaluate: Error: dark late' <<<"$out" \
  && ok "both schemes crash: the dark view's error is the one reported" || bad "scheme crash order (rc $rc): $out"
# A page whose script never yields blocks page.evaluate forever. Without a deadline
# of its own the probe hung with a renderer at 100% CPU, and an orphaned probe (its
# caller killed) never ended. Polled here, never waited on unbounded.
printf '<!doctype html><title>x</title><p>x</p><script>addEventListener("load",()=>setTimeout(()=>{while(true){}},100))</script>' > "$TMP/hang.html"
AIDEX_PROBE_DEADLINE=5 bash "$PROBE" "$TMP/hang.html" > "$TMP/hang.out" 2>&1 & ppid=$!
kids=""
for ((i = 0; i < 120; i++)); do
  kids="$kids $(pgrep -P "$ppid" | tr '\n' ' ')"
  kill -0 "$ppid" 2>/dev/null || break
  sleep 0.25
done
if kill -0 "$ppid" 2>/dev/null; then
  kill -9 "$ppid"; bad "a page that never yields still hung the probe after 30 s (deadline 5 s)"
else
  wait "$ppid"; rc=$?
  [[ $rc -eq 4 ]] && ok "a page that never yields ends at the deadline with exit 4" || bad "hang exit $rc, expected 4: $(cat "$TMP/hang.out")"
  grep -q '^render-probe: CRASH on .*hang.html @1280px: no verdict before the 5 s deadline' "$TMP/hang.out" && ok "the deadline says CRASH and names one view, 'hang.html @1280px'" || bad "no deadline CRASH in: $(cat "$TMP/hang.out")"
  sleep 1; left=0; for k in $kids; do kill -0 "$k" 2>/dev/null && left=$((left + 1)); done
  [[ $left -eq 0 ]] && ok "no browser process outlives the deadline" || bad "$left browser process(es) outlived the probe"
fi
mkdir -p "$TMP/no-browsers"
out="$(PLAYWRIGHT_BROWSERS_PATH="$TMP/no-browsers" bash "$PROBE" "$TMP/clean.html" 2>&1)"; rc=$?
[[ $rc -eq 3 ]] && ok "Playwright without its Chromium exits 3" || bad "no-browser exit $rc, expected 3: $out"
grep -q 'npx playwright install chromium' <<<"$out" && ok "prints the browser install command" || bad "no browser install command in: $out"

echo "== one fixture per defect class =="
# <fixture> <class> <text that names the offending element> <width>
while read -r fx class elem width; do
  out="$(bash "$PROBE" "$TMP/$fx.html" 2>&1)"; rc=$?
  [[ $rc -eq 1 ]] && ok "$fx exits 1" || bad "$fx exit $rc, expected 1"
  if grep -E "^DEFECT $fx\.html @${width}px $class: " <<<"$out" | grep >/dev/null -F "$elem"; then
    ok "$fx: $class at ${width}px names $elem"
  else
    bad "$fx: no '$class' at ${width}px naming $elem in: $out"
  fi
done <<'EOF'
svg-clipped svg-text-clipped "272.87 1280
text-overlap text-overlap span.k 1280
spill content-spills div.boxfix 390
fixed-over fixed-over-text button.fixfix 1280
hscroll page-hscroll svg.hsfix 390
fixed-internal text-overlap span.tb1 390
fixed-hanging fixed-over-text span.lblfix 390
cut-and-spill content-cut div.cutfix 1280
cut-and-spill content-spills div.nwfix 1280
consult-bar text-overlap span.b1 390
consult-bar text-overlap p.railhead 1280
scroll-overlap text-overlap p.sovfix 1280
scroll-overlap text-overlap span.sohfix 390
clip-escape text-overlap span.escfix 1280
clip-escape text-overlap p.insfix 1280
clip-escape text-overlap p.contfix 1280
clip-escape fixed-over-text span.lblclipfix 1280
style-drift text-style-drift p.note 1280
style-drift text-style-drift "nestedfix 1280
style-drift text-style-drift "inheritfix 1280
figure-contrast figure-text-contrast "fallaclaro 1280
figure-contrast figure-text-contrast "fallaoscuro 390
label-box svg-label-outside-its-box "cajafix 1280
label-box svg-label-outside-its-box "anchorfix 1280
graph-label-box graph-label-outside-its-node "desbordafix 1280
graph-label-box graph-label-outside-its-node "desbordafix 390
graph-label-box graph-label-outside-its-node "altofix 1280
graph-label-box graph-label-outside-its-node "estrechofix 1280
graph-label-box graph-label-outside-its-node "estrechofix 390
figure-contrast figure-text-contrast "usefix 1280
EOF

echo "== a label past its box in a diagram's dg-wide twin (BL-971) =="
# A figure with dg-full shows dg-full at 1280 and dg-narrow at 390, so its dg-wide twin
# is displayed at neither width; the probe swaps it in at 1280 to measure its labels.
# #wfuera's label overflows in dg-wide only; #wdentro's fits in every twin.
out="$(bash "$PROBE" "$TMP/label-box-wide.html" 2>&1)"; rc=$?
[[ $rc -eq 1 ]] && ok "label-box-wide exits 1" || bad "label-box-wide exit $rc, expected 1"
grep -qE '^DEFECT label-box-wide\.html @1280px svg-label-outside-its-box: text "anchofix crear el pedido" .* in dg-wide' <<<"$out" \
  && ok "a label past its rect in the hidden dg-wide twin is reported, naming the twin" || bad "no svg-label-outside-its-box in dg-wide naming anchofix in: $out"
hit="$(grep -E '^DEFECT label-box-wide\.html ' <<<"$out" | grep -vE '^DEFECT label-box-wide\.html @1280px svg-label-outside-its-box: text "anchofix crear el pedido" .* in dg-wide' || true)"
[[ -z "$hit" ]] && ok "labels that fit their rect in dg-wide, and the dg-full and dg-narrow twins, are not reported" || bad "$hit"

echo "== a graph node's label past its shape (BL-905) =="
# Frozen Graphviz output of a fixedsize node (graph_svg now refuses the DOT): the defect
# names the figure; the box and the ellipse whose labels fit, a point's xlabel (outside its
# node on purpose) and a plaintext node (no shape to pair) are not reported.
out="$(bash "$PROBE" "$TMP/graph-label-box.html" 2>&1)"
grep -qE '^DEFECT graph-label-box\.html @1280px graph-label-outside-its-node: text "desbordafix crear" in figure #d-desborde' <<<"$out" \
  && ok "the defect names the figure id and the label" || bad "no graph-label-outside-its-node naming #d-desborde in: $out"
hit="$(grep -E '^DEFECT graph-label-box\.html .*(Cabe|Elipse|xlabelfix|planofix)' <<<"$out" || true)"
[[ -z "$hit" ]] && ok "labels that fit their box and their ellipse, an xlabel outside its point and a shapeless plaintext node are not reported" || bad "$hit"

echo "== a long single-line graph label grows its node (BL-905, measure wider) =="
# Built by spec_build.py from the real DOT route: an 83-character and a 60-character label and a
# 58-character cluster title, no fixedsize. Graphviz measures `monospace` narrower than the
# browser draws the kit stack, so before the layout size was raised the labels ran past their
# boxes from about 50 characters. The frozen graph-label-box page above is the must-refuse side.
( cd "$TMP" && python3 "$SCRIPTS/spec_build.py" "$FIX/graph-long-label.spec.md" -o "$TMP/graph-long-label.html" ) >/dev/null 2>&1 \
  && ok "built graph-long-label from its spec" || bad "spec_build failed on graph-long-label.spec.md"
out="$(bash "$PROBE" "$TMP/graph-long-label.html" 2>&1)"; rc=$?
hit="$(grep -E 'graph-label-outside-its-node' <<<"$out" || true)"
# Not exit 0: at 390 px a graph this wide is drawn under the 11 px floor (svg-text-small), a
# separate defect of one long line that this change does not claim to remove.
[[ -z "$hit" && "$(grep -c '^{' <<<"$out")" -eq 2 ]] && ok "long node labels stay inside their shapes at 1280 and 390" || bad "exit $rc: $hit $out"

echo "== a table of one to three columns cut by the box it scrolls in (BL-592) =="
out="$(bash "$PROBE" "$TMP/table-cut.html" 2>&1)"; rc=$?
[[ $rc -eq 1 ]] && ok "table-cut exits 1" || bad "table-cut exit $rc, expected 1"
grep -qE '^DEFECT table-cut\.html @390px table-cut: table\.threefix ' <<<"$out" \
  && ok "a three-column table wider than its .tw at 390 px is table-cut" || bad "no table-cut naming table.threefix at 390px in: $out"
# The four-column table overflows its .tw only through the kit's own 30rem floor on
# tables of four or more columns (components.css:531, BL-536): a scroll on purpose.
hit="$(grep -E '^DEFECT table-cut\.html @[0-9]+px table-cut: table\.fourfix ' <<<"$out" || true)"
[[ -z "$hit" ]] && ok "a four-column table scrolling in its .tw is not table-cut" || bad "$hit"
# The kit counts the outer table's columns only: a three-column table inside a cell of a
# four-column one scrolls with it.
hit="$(grep -E '^DEFECT table-cut\.html @[0-9]+px table-cut: table\.innerfix ' <<<"$out" || true)"
[[ -z "$hit" ]] && ok "a three-column table nested in a four-column one is not table-cut" || bad "$hit"

echo "== svg text under the legible floor and an outline over text (BL-648) =="
out="$(bash "$PROBE" "$TMP/svg-text-small.html" 2>&1)"; rc=$?
[[ $rc -eq 1 ]] && ok "svg-text-small exits 1" || bad "svg-text-small exit $rc, expected 1"
grep -qE '^DEFECT svg-text-small\.html @390px svg-text-small: text "diminutofix' <<<"$out" \
  && ok "svg text drawn at about 10.4 px at 390 is svg-text-small" || bad "no svg-text-small naming diminutofix at 390px in: $out"
hit="$(grep -E '^DEFECT svg-text-small\.html @1280px svg-text-small' <<<"$out" || true)"
[[ -z "$hit" ]] && ok "the floor is a phone-width rule: nothing at 1280" || bad "$hit"
hit="$(grep -E '^DEFECT svg-text-small\.html .*limitefix' <<<"$out" || true)"
[[ -z "$hit" ]] && ok "svg text drawn at about 11.2 px is not svg-text-small" || bad "$hit"
out="$(bash "$PROBE" "$TMP/outline-over-text.html" 2>&1)"; rc=$?
[[ $rc -eq 1 ]] && ok "outline-over-text exits 1" || bad "outline-over-text exit $rc, expected 1"
grep -qE '^DEFECT outline-over-text\.html @1280px outline-over-text: rect\.outcross "" over text "cruzafix' <<<"$out" \
  && ok "an unfilled stroked rect whose edge crosses a label is outline-over-text" || bad "no outline-over-text naming outcross in: $out"
hit="$(grep -E '^DEFECT outline-over-text\.html .*(outclear|card|librefix|cardfix)' <<<"$out" || true)"
[[ -z "$hit" ]] && ok "an outline around a label with clearance, and a filled card, are not outline-over-text" || bad "$hit"

# The diagram engine's tree badge straddles its box's top edge on purpose, over a page-ground
# fill (diagram_layout.py:181-184, 06-block-bodies.md, § The `tree` shape): an unfilled stroked rect with a
# text crossing it, but the text sits on a filled pill drawn after the box.
( cd "$TMP" && python3 "$SCRIPTS/spec_build.py" "$FIX/tree-badge.spec.md" -o "$TMP/tree-badge.html" ) >/dev/null 2>&1 \
  && ok "built tree-badge from its spec" || bad "spec_build.py failed on tree-badge.spec.md"
out="$(bash "$PROBE" "$TMP/tree-badge.html" 2>&1)"; rc=$?
hit="$(grep -E 'outline-over-text' <<<"$out" || true)"
[[ $rc -eq 0 && -z "$hit" ]] && ok "the canon tree example (a badge on its box's edge) is clean" || bad "tree-badge exit $rc: $hit"

echo "== the render contract classes (--contract) =="
# contract-pass holds the passing cell of each class: the kit's own .fieldlabel, .note
# and .ex inside a consult item (the kit's `.consult-item p` made all three 15.2 px
# until 2026-09-28), kit-stack svg families, an accent tint at fill-opacity 0.16, an
# oklch fill, a gradient and a label that fits its box.
out="$(bash "$PROBE" "$TMP/contract-pass.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "contract-pass is clean in the default run" || bad "contract-pass exit $rc: $(grep '^DEFECT' <<<"$out")"
grep -q '"unmeasured":' <<<"$out" && ok "text over a gradient is counted as unmeasured" || bad "no unmeasured count for the gradient label: $out"
# <fixture> <slug> <expected exit>: each failing fixture fails its own class only
while read -r fx slug want; do
  out="$(bash "$PROBE" --contract "$slug" "$TMP/$fx.html" 2>&1)"; rc=$?
  [[ $rc -eq $want ]] && ok "--contract $slug on $fx exits $want" || bad "--contract $slug on $fx exit $rc, expected $want: $(grep '^DEFECT' <<<"$out")"
  if [[ $want -eq 1 ]]; then
    others="$(grep '^DEFECT' <<<"$out" | grep -v " $slug: " || true)"
    [[ -z "$others" ]] && ok "--contract $slug reports only $slug" || bad "--contract $slug reported: $others"
  fi
  # the gate reads one last line, CONTRACT <slug> findings=<n>, n = the DEFECT lines
  n="$(grep -c '^DEFECT' <<<"$out")"
  [[ "$(grep -c '^CONTRACT ' <<<"$out")" -eq 1 && "$(tail -n 1 <<<"$out")" == "CONTRACT $slug findings=$n" ]] \
    && ok "--contract $slug on $fx ends with 'CONTRACT $slug findings=$n'" || bad "--contract $slug on $fx: no single final CONTRACT line for $n finding(s): $(tail -n 2 <<<"$out")"
done <<'EOF'
contract-pass text-style-drift 0
contract-pass figure-text-contrast 0
contract-pass svg-label-outside-its-box 0
style-drift text-style-drift 1
style-drift figure-text-contrast 0
figure-contrast figure-text-contrast 1
figure-contrast svg-label-outside-its-box 0
label-box svg-label-outside-its-box 1
label-box text-style-drift 0
drift-onpurpose text-style-drift 0
image-under figure-text-contrast 0
EOF
# sizes set on purpose (inline, a page rule restating the class, a scoped `.x .note`)
out="$(bash "$PROBE" "$TMP/drift-onpurpose.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && ok "drift-onpurpose is clean in the default run" || bad "drift-onpurpose exit $rc: $(grep '^DEFECT' <<<"$out")"
# a label over an <image> is unmeasured (both schemes), not measured against the page
out="$(bash "$PROBE" "$TMP/image-under.html" 2>&1)"; rc=$?
[[ $rc -eq 0 ]] && grep -q '"width":1280,.*"unmeasured":2' <<<"$out" \
  && ok "a label over an <image> is counted unmeasured in both schemes" || bad "image-under exit $rc: $(grep '"width":1280' <<<"$out")"
# svg families are judged under --contract text-style-drift only, until the owner rules
# on author font overrides; the default run leaves them out
out="$(bash "$PROBE" "$TMP/style-drift.html" 2>&1)"
grep -q 'svg text in' <<<"$out" && bad "the default run judged svg families: $(grep 'svg text in' <<<"$out")" || ok "the default run leaves svg families out"
out="$(bash "$PROBE" --contract text-style-drift "$TMP/style-drift.html" 2>&1)"
grep -qE '^DEFECT style-drift\.html @390px text-style-drift: .*svg text in "helvetica, sans-serif"' <<<"$out" \
  && ok "--contract text-style-drift names the Helvetica family" || bad "no Helvetica family line under --contract: $(grep '^DEFECT' <<<"$out")"
# a kit rule scoped with :where() (`.chip:where(:not(svg *))`, kit 27) still declares its class's size
grep -qE '^DEFECT style-drift\.html @1280px text-style-drift: p\.chip .*\.chip declares 0\.66rem' <<<"$out" \
  && ok "--contract text-style-drift holds .chip to its :where()-scoped kit size" || bad "no .chip line under --contract: $(grep '^DEFECT' <<<"$out")"
# each scheme is judged on its own: the light-only chip is never reported in dark
out="$(bash "$PROBE" --contract figure-text-contrast "$TMP/figure-contrast.html" 2>&1)"
[[ "$(grep -c '"fallaclaro chip" [0-9.]*:1 in the light scheme' <<<"$out")" -eq 2 && "$(grep -c '"fallaclaro chip" .* in the dark scheme' <<<"$out")" -eq 0 ]] \
  && ok "the light-only chip fails in the light scheme only" || bad "fallaclaro lines: $(grep fallaclaro <<<"$out")"
[[ "$(grep -c '"fallaoscuro chip" [0-9.]*:1 in the dark scheme' <<<"$out")" -eq 2 && "$(grep -c '"fallaoscuro chip" .* in the light scheme' <<<"$out")" -eq 0 ]] \
  && ok "the dark-only oklch chip fails in the dark scheme only" || bad "fallaoscuro lines: $(grep fallaoscuro <<<"$out")"
out="$(bash "$PROBE" --contract text-style-drift "$TMP/crash.html" 2>&1)"; rc=$?
[[ $rc -eq 4 ]] && ok "a crash under --contract exits 4" || bad "--contract crash exit $rc, expected 4: $out"
grep -q '^CONTRACT ' <<<"$out" && bad "a crash under --contract printed a CONTRACT line: $out" || ok "a crash under --contract prints no CONTRACT line"
bash "$PROBE" --contract no-such-class "$TMP/clean.html" >/dev/null 2>&1; rc=$?
[[ $rc -eq 2 ]] && ok "an unknown --contract slug exits 2" || bad "unknown slug exit $rc, expected 2"

echo "== tiles and manifest on a tall page =="
# 3 items x 30 rows x 150 px = 13,500 px of bare HTML (the probe needs a page that loads,
# not a passing consultation), items in the order q-b, q-a, q-c (page order, not
# alphabetical). Each row carries a unique label so every tile's pixels differ: a clip
# that ignored its y would hash every tile alike.
{
  printf '<!doctype html><html><body style="margin:0">\n'
  n=0
  for id in q-b q-a q-c; do
    printf '<section data-id="%s"><h2>%s</h2>' "$id" "$id"
    for _ in $(seq 30); do
      n=$((n + 1))
      printf '<div style="height:150px;font:32px monospace">row-%03d-unique</div>' "$n"
    done
    printf '</section>\n'
  done
  printf '</body></html>\n'
} > "$TMP/tall.html"
mkdir -p "$TMP/tall-shots"
out="$(bash "$PROBE" --shots "$TMP/tall-shots" "$TMP/tall.html" 2>&1)"
man="$TMP/tall-shots/tall-shots.json"
[[ -s "$man" ]] && ok "--shots writes tall-shots.json" || bad "no manifest: $out"
chk="$(python3 - "$man" "$TMP/tall-shots" <<'PY'
import json, struct, sys, os, hashlib
m = json.load(open(sys.argv[1])); d = sys.argv[2]
vh = m["viewport_height"]
for w in ("1280", "390"):
    W = m["widths"][w]
    if W["page_height"] < 13000: print(f"page_height {w} only {W['page_height']}"); sys.exit()
    hashes = set()
    for t in W["tiles"]:
        p = os.path.join(d, t["file"])
        with open(p, "rb") as f:
            f.seek(16); wd, ht = struct.unpack(">II", f.read(8))
        if ht != vh or ht != t["height"]:
            print(f"tile {t['file']} height {ht} (manifest {t['height']}, want {vh})"); sys.exit()
        hashes.add(hashlib.sha256(open(p, "rb").read()).hexdigest())
    ys = [t["y"] for t in W["tiles"]]
    if ys[0] != 0 or ys[-1] != W["page_height"] - vh: print(f"tiles do not span the page: {ys[0]}..{ys[-1]}"); sys.exit()
    if any(b - a > vh - 100 or b <= a for a, b in zip(ys, ys[1:])): print(f"gaps or no progress: {ys}"); sys.exit()
    if len(hashes) != len(W["tiles"]): print(f"{w}: {len(W['tiles'])} tiles but {len(hashes)} distinct images"); sys.exit()
    if not any("q-a" in t["ids"] for t in W["tiles"]): print("q-a in no tile"); sys.exit()
if m["ids"] != ["q-b", "q-a", "q-c"]: print("ids", m["ids"]); sys.exit()
print("ok")
PY
)"
[[ "$chk" == ok ]] && ok "tiles span a 13,500 px page, each a full viewport, overlapping, all distinct, ids in page order" || bad "tall page manifest: $chk"
grep -q '^SHOTS run=' <<<"$out" && grep -q "^SHOT .*tall-shots.json$" <<<"$out" \
  && ok "the probe prints the run stamp and the files it wrote" || bad "no SHOTS lines: $out"
# The four views of a page run concurrently; what is written and listed stays in the fixed order
# (1280 full page, its tiles, 390 full page, its tiles, then the manifest), in the SHOT lines
# and in the manifest's own `written` list alike.
chk="$(PROBE_OUT="$out" python3 - "$man" <<'PY'
import json, os, sys
m = json.load(open(sys.argv[1]))
base = os.path.dirname(sys.argv[1])
shot = [os.path.relpath(l[5:], base) for l in os.environ["PROBE_OUT"].splitlines() if l.startswith("SHOT ")]
want = []
for w in ("1280", "390"):
    want += [m["widths"][w]["fullpage"]] + [t["file"] for t in m["widths"][w]["tiles"]]
want.append(os.path.basename(sys.argv[1]))
print("ok" if shot == want and m["written"] == want and len(want) > 4 else f"shot={shot} written={m['written']} want={want}")
PY
)"
[[ "$chk" == ok ]] && ok "SHOT lines and the manifest's written list run 1280 full page, 1280 tiles, 390 full page, 390 tiles, manifest" || bad "shot order: $chk"
python3 -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))["ids"]==[] else 1)' "$TMP/shots/clean-shots.json" \
  && ok "a page with no items has an empty id list" || bad "clean manifest: $(cat "$TMP/shots/clean-shots.json" 2>&1)"

# Two items exactly one viewport each, and a 1801 px page (the sliver case: [900,900,1]
# with a naive stride). Stride is 800, the last tile pinned to H-900.
printf '<!doctype html><html><body style="margin:0"><div data-id="a" style="height:900px">a</div><div data-id="b" style="height:900px">b</div></body></html>\n' > "$TMP/two.html"
printf '<!doctype html><html><body style="margin:0"><div style="height:1801px">x</div></body></html>\n' > "$TMP/h1801.html"
bash "$PROBE" --shots "$TMP/two-shots" "$TMP/two.html" >/dev/null 2>&1
bash "$PROBE" --shots "$TMP/two-shots" "$TMP/h1801.html" >/dev/null 2>&1
cat > "$TMP/chk-two.py" <<'PY'
import json, sys, os
d = sys.argv[1]
m = json.load(open(os.path.join(d, "two-shots.json")))
# H=1800: tiles at y 0, 800, 900. [0,900) holds a; [800,1700) both; [900,1800) b only.
want = [(0, ["a"]), (800, ["a", "b"]), (900, ["b"])]
for w in ("1280", "390"):
    W = m["widths"][w]
    got = [(t["y"], t["ids"]) for t in W["tiles"]]
    if W["page_height"] != 1800 or got != want or any(t["height"] != 900 for t in W["tiles"]):
        print(f"{w}: height {W['page_height']} tiles {got}"); sys.exit()
h = json.load(open(os.path.join(d, "h1801-shots.json")))
for w in ("1280", "390"):
    W = h["widths"][w]
    hs = [t["height"] for t in W["tiles"]]
    if W["page_height"] != 1801 or [t["y"] for t in W["tiles"]] != [0, 800, 901] or min(hs) < 900:
        print(f"1801 @{w}: {[(t['y'], t['height']) for t in W['tiles']]}"); sys.exit()
print("ok")
PY
chk="$(python3 "$TMP/chk-two.py" "$TMP/two-shots")"
[[ "$chk" == ok ]] && ok "stride 800: tiles touching only a or only b carry one id, the middle one both; an 1801 px page has no sliver" || bad "two-item / 1801 tiles: $chk"

echo "== fixed and sticky elements sit where a reader scrolled to the tile sees them =="
# A 3,000 px page with a fixed magenta bar along the bottom of the viewport and a sticky cyan
# rail down the left edge. Tiles clipped out of one scroll-0 capture draw both only on t01;
# tiles taken by scrolling draw both on every tile, the bar in the bottom band and nowhere else.
{
  printf '<!doctype html><html><body style="margin:0">\n'
  printf '<div id="bar" style="position:fixed;left:0;right:0;bottom:0;height:60px;background:#ff00ff"></div>\n'
  printf '<div style="display:flex"><div id="rail" style="position:sticky;top:0;align-self:flex-start;flex:none;width:40px;height:300px;background:#00ffff"></div><div style="flex:1">'
  for n in $(seq 20); do
    printf '<div style="height:150px;font:32px monospace">fixrow-%03d-unique</div>' "$n"
  done
  printf '</div></div></body></html>\n'
} > "$TMP/fixed.html"
bash "$PROBE" --shots "$TMP/fixed-shots" "$TMP/fixed.html" >/dev/null 2>&1
cat > "$TMP/chk-fixed.py" <<'PY'
import json, os, sys, zlib, struct, hashlib
d = sys.argv[1]
m = json.load(open(os.path.join(d, "fixed-shots.json")))

def decode(path):
    b = open(path, "rb").read()
    pos, idat, w, h, ct = 8, b"", 0, 0, 0
    while pos < len(b):
        n, typ = struct.unpack(">I4s", b[pos:pos + 8]); body = b[pos + 8:pos + 8 + n]; pos += 12 + n
        if typ == b"IHDR": w, h, depth, ct = struct.unpack(">IIBB", body[:10])
        elif typ == b"IDAT": idat += body
    bpp = {2: 3, 6: 4}[ct]
    raw = zlib.decompress(idat); stride = w * bpp; rows = []; prev = bytearray(stride); i = 0
    for _ in range(h):
        f = raw[i]; line = bytearray(raw[i + 1:i + 1 + stride]); i += 1 + stride
        for x in range(stride):
            a = line[x - bpp] if x >= bpp else 0; c = prev[x - bpp] if x >= bpp else 0; u = prev[x]
            if f == 1: line[x] = (line[x] + a) & 255
            elif f == 2: line[x] = (line[x] + u) & 255
            elif f == 3: line[x] = (line[x] + (a + u) // 2) & 255
            elif f == 4:
                pa, pb, pc = abs(u - c), abs(a - c), abs(a + u - 2 * c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else u if pb <= pc else c)) & 255
        rows.append(line); prev = line
    return lambda x, y: tuple(rows[y][x * bpp:x * bpp + 3])

MAGENTA, CYAN = (255, 0, 255), (0, 255, 255)
for w in ("1280", "390"):
    W = m["widths"][w]; tiles = W["tiles"]; hashes = set()
    if len(tiles) < 3: print(f"{w}: only {len(tiles)} tiles"); sys.exit()
    for t in tiles:
        p = os.path.join(d, t["file"]); px = decode(p); h = t["height"]
        hashes.add(hashlib.sha256(open(p, "rb").read()).hexdigest())
        if px(int(w) // 2, h - 30) != MAGENTA: print(f"{t['file']}: no fixed bar in the bottom band"); sys.exit()
        if px(int(w) // 2, h // 2) == MAGENTA: print(f"{t['file']}: fixed bar drawn mid-tile"); sys.exit()
        if px(20, 150) != CYAN: print(f"{t['file']}: no sticky rail"); sys.exit()
    if len(hashes) != len(tiles): print(f"{w}: {len(tiles)} tiles but {len(hashes)} distinct images"); sys.exit()
print("ok")
PY
chk="$(python3 "$TMP/chk-fixed.py" "$TMP/fixed-shots" 2>&1 | tail -3)"
[[ "$chk" == ok ]] && ok "the fixed bar is in the bottom band and the sticky rail in every tile, at both widths, and the tiles still differ" || bad "fixed/sticky tiles: $chk"

echo "== reference-set.sh hands the grader the manifest and the run stamp =="
# The handoff is behaviour, so it is run: the set builds, the probe shoots it, and the last
# lines name a manifest that parses with tiles per width and a SHOTS run stamp (exit 1 = the
# probe found defects in the page, which is a score for a reference set, not a failure).
out="$(bash "$SCRIPTS/reference-set.sh" "$HERE/fixtures/reference-set" "$TMP/refset-out" 2>/dev/null)"; rc=$?
mf="$(sed -n 's/^manifest: //p' <<<"$out")"
[[ $rc -eq 0 && -n "$mf" && "$mf" == "$TMP/refset-out/reference-set-shots.json" ]] \
  && python3 -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1]))["widths"]["1280"]["tiles"] else 1)' "$mf" 2>/dev/null \
  && grep -q '^SHOTS run=' <<<"$out" \
  && ok "reference-set.sh prints a manifest with 1280 tiles and a SHOTS run stamp" \
  || bad "reference-set handoff (rc $rc): $(grep -v '^SHOT ' <<<"$out" | tail -5)"

echo "== the consultation bar exemption does not hide body text only =="
# At 390 the body runs under the bottom-pinned bar; the only 390 overlap allowed is the
# pair drawn inside the bar. Verified load-bearing: without the exemption, body
# paragraphs are reported against both bar labels here.
out="$(bash "$PROBE" "$TMP/consult-bar.html" 2>&1)"
n390="$(grep -c '^DEFECT consult-bar\.html @390px text-overlap: ' <<<"$out")"
nbar="$(grep '^DEFECT consult-bar\.html @390px text-overlap: ' <<<"$out" | grep -c 'span.b1 .* over span.b2 ')"
[[ $n390 -eq 1 && $nbar -eq 1 ]] && ok "at 390 px body under the bar is not flagged, the in-bar pair is" \
  || bad "at 390 px expected exactly the in-bar overlap, got: $(grep '@390px' <<<"$out")"

echo "== usage =="
bash "$PROBE" >/dev/null 2>&1; rc=$?
[[ $rc -eq 2 ]] && ok "no page exits 2" || bad "no page exit $rc, expected 2"
bash "$PROBE" "$TMP/missing.html" >/dev/null 2>&1; rc=$?
[[ $rc -eq 2 ]] && ok "missing page exits 2" || bad "missing page exit $rc, expected 2"

echo "== manifest ids of collapsed content =="
# Production shape (composer fold): 2400 px of filler, then a CLOSED
# <details class="decided-unit"> whose summary names Q11 and whose body is the data-id
# carrier, then an OPEN details holding QO and a plain section QP. A closed details shows
# only its summary row, so Q11 belongs on the tile(s) showing that row (y ~2400) and on no
# tile below it; QO (y ~2440-2740) and QP (~2740-3040) sit on the tiles that show them.
{
  printf '<!doctype html><html><body style="margin:0">\n'
  printf '<div style="height:2400px;font:32px monospace">filler</div>\n'
  printf '<details class="decided-unit"><summary>Q11 verdict</summary><section data-id="Q11" style="height:2500px">hidden-body</section></details>\n'
  printf '<details open><summary>open</summary><section data-id="QO" style="height:300px">shown-qo</section></details>\n'
  printf '<section data-id="QP" style="height:300px">shown-qp</section>\n'
  printf '<div style="height:1200px">tail</div></body></html>\n'
} > "$TMP/collapsed.html"
bash "$PROBE" --shots "$TMP/collapsed-shots" "$TMP/collapsed.html" >/dev/null 2>&1
chk="$(python3 - "$TMP/collapsed-shots/collapsed-shots.json" <<'PY'
import json, sys
m = json.load(open(sys.argv[1]))
# id -> (point a tile must contain, lowest y a tile may end at or before, y a tile may start at or after)
want = {"Q11": (2405, 2400, 2440), "QO": (2600, 2430, 2800), "QP": (2900, 2700, 3100)}
for w in ("1280", "390"):
    tiles = m["widths"][w]["tiles"]
    for i, (pt, below, above) in want.items():
        for t in tiles:
            has = i in t["ids"]
            if t["y"] <= pt < t["y"] + t["height"] and not has: print(f"{w}: {i} missing from {t['file']}"); sys.exit()
            if (t["y"] + t["height"] <= below or t["y"] >= above) and has: print(f"{w}: {i} wrongly on {t['file']}"); sys.exit()
print("ok")
PY
)"
[[ "$chk" == ok ]] && ok "a closed fold's id is on the tile showing its summary row and none below; visible ids on theirs" || bad "collapsed ids: $chk"

echo "== a screenshot-sized raster drawn at less than half its width (LOOP-012 P1a) =="
python3 "$HERE/png_fixture.py" "$TMP/shrunk.png" 1600 900 110
python3 "$HERE/png_fixture.py" "$TMP/small.png" 780 400 120
python3 "$HERE/png_fixture.py" "$TMP/zoomable.png" 1600 900 130
python3 "$HERE/png_fixture.py" "$TMP/viewer.png" 1600 900 140
out="$(bash "$PROBE" "$TMP/raster-shrunk.html" 2>&1)"; rc=$?
[[ $rc -eq 1 ]] && ok "raster-shrunk exits 1" || bad "raster-shrunk exit $rc, expected 1: $out"
line="$(grep -E '^DEFECT raster-shrunk\.html @390px raster-shrunk: ' <<<"$out" || true)"
grep -qF 'shrunk.png' <<<"$line" \
  && ok "a 1600 px raster drawn small at 390 px is raster-shrunk, naming the file" || bad "no raster-shrunk naming shrunk.png at 390px in: $out"
grep -qE '1600 px.*drawn [0-9]+ px' <<<"$line" \
  && ok "the finding reports natural and drawn widths" || bad "no widths in the raster-shrunk line: $out"
grep -qE '^DEFECT raster-shrunk\.html @390px raster-shrunk: img #[0-9]+ "Captura embebida de la lista" \(figure "Una captura embebida de 1600 px\.?"\)' <<<"$out" \
  && ok "a data-URI raster is raster-shrunk, named by ordinal, alt and caption" || bad "no named data-URI raster-shrunk at 390px in: $out"
hit="$(grep -E '^DEFECT raster-shrunk\.html @1280px raster-shrunk: ' <<<"$out" || true)"
[[ -z "$hit" ]] && ok "raster-shrunk is a 390 px finding only" || bad "$hit"
hit="$(grep -E '^DEFECT raster-shrunk\.html @[0-9]+px raster-shrunk: .*(small|zoomable|viewer)\.png|^DEFECT raster-shrunk\.html @[0-9]+px raster-shrunk: .*Dibujo' <<<"$out" || true)"
[[ -z "$hit" ]] && ok "a raster under 800 px, one with the zoom button, one in a data-viewer figure (BL-859) and an svg are not raster-shrunk" || bad "$hit"

echo "== a table that scrolls sideways carries a visible notice (LOOP-012 QA, table-scroll-cue) =="
out="$(bash "$PROBE" "$TMP/table-scroll-cue.html" 2>&1)"; rc=$?
[[ $rc -eq 1 ]] && ok "table-scroll-cue exits 1" || bad "table-scroll-cue exit $rc, expected 1: $out"
for cls in handfix gonefix hiddenfix clearfix awayfix awayright; do
  grep -qE "^DEFECT table-scroll-cue\.html @390px table-scroll-no-cue: table\.$cls " <<<"$out" \
    && ok "table.$cls scrolls at 390 px without a visible notice: table-scroll-no-cue" || bad "no table-scroll-no-cue naming table.$cls at 390px in: $out"
done
hit="$(grep -E '^DEFECT table-scroll-cue\.html @[0-9]+px table-scroll-no-cue: table\.(okfix|fitfix|foldfix|hidfix|opafix) ' <<<"$out" || true)"
[[ -z "$hit" ]] && ok "a kit table that scrolls with its notice shown, one that fits, one folded in a closed <details> and one inside a hidden or transparent wrapper are not table-scroll-no-cue" || bad "$hit"
hit="$(grep -E '^DEFECT table-scroll-cue\.html @1280px table-scroll-no-cue: ' <<<"$out" || true)"
[[ -z "$hit" ]] && ok "a table that fits at 1280 px needs no notice" || bad "$hit"

echo "== --shots refuses what it would silently get wrong (BL-724) =="
# B-c08: output files are named by basename, so two pages sharing one would overwrite each
# other's tiles and manifest. B-c12: shots are taken only in the geometry pass, which
# --contract skips, so the pair wrote nothing and still printed a success line.
mkdir -p "$TMP/dupa" "$TMP/dupb"
cp "$TMP/clean.html" "$TMP/dupa/page.html"; cp "$TMP/clean.html" "$TMP/dupb/page.html"
out="$(bash "$PROBE" --shots "$TMP/dup-shots" "$TMP/dupa/page.html" "$TMP/dupb/page.html" 2>&1)"; rc=$?
[[ $rc -eq 2 ]] && grep -q 'share the name' <<<"$out" && [[ ! -e "$TMP/dup-shots" ]] \
  && ok "--shots with two pages of one basename is a usage error (exit 2), nothing written" || bad "same-basename --shots: exit $rc: $out"
cp "$TMP/clean.html" "$TMP/dupb/Page.html"
out="$(bash "$PROBE" --shots "$TMP/dup-shots" "$TMP/dupa/page.html" "$TMP/dupb/Page.html" 2>&1)"; rc=$?
[[ $rc -eq 2 ]] && grep -q 'share the name' <<<"$out" \
  && ok "--shots with page and Page is a usage error too (case-insensitive volumes collide)" || bad "case-only basename --shots: exit $rc: $out"
out="$(bash "$PROBE" --shots "$TMP/c-shots" --contract figure-text-contrast "$TMP/clean.html" 2>&1)"; rc=$?
[[ $rc -eq 2 ]] && ! grep -q '^SHOTS ' <<<"$out" \
  && ok "--shots with --contract is a usage error (exit 2), no SHOTS line" || bad "--shots + --contract: exit $rc: $out"

echo "== a re-probe into one --shots dir never mixes two runs =="
# BL-823: a grader launched while the builder re-probed read tiles of two builds. Each run now
# writes into its own <name>.run-<stamp>/ and the manifest last, by rename; the previous run
# is kept (a grader may still read it), older finished ones are pruned. Three runs of one page with a
# different height each time, so the runs are told apart by what the tiles say.
printf '<!doctype html><html><body style="margin:0"><div data-id="a" style="height:1000px">a</div></body></html>\n' > "$TMP/rerun.html"
rr="$TMP/rerun-shots"; mf="$rr/rerun-shots.json"; inodes=()
for h in 1000 1500 2000; do
  if [[ $h -eq 2000 ]]; then
    # F1: a dir newer than any real stamp may be another probe's run in progress; one older than
    # the previous run whose writer is dead (pid 99999999 never exists) is an orphan. The run must
    # keep the first and sweep the second. Three overlapping probes: one that started before the
    # previous run and is still running sorts before it too; its writer is alive (this test's
    # sleep, or pid 1 owned by another user: EPERM), so its dir must stay.
    sleep 300 & LIVE=$!
    mkdir -p "$rr/rerun.run-29991231T235959999Z-p1" "$rr/rerun.run-20000101T000000000Z-p99999999" \
      "$rr/rerun.run-20000101T000000001Z-p$LIVE" "$rr/rerun.run-20000101T000000002Z-p1"
  fi
  printf '<!doctype html><html><body style="margin:0"><div data-id="a" style="height:%spx">a</div></body></html>\n' "$h" > "$TMP/rerun.html"
  out="$(bash "$PROBE" --shots "$rr" "$TMP/rerun.html" 2>&1)"
  inodes+=("$(ls -i "$mf" | awk '{print $1}')")
  stamp="$(sed -n 's/^SHOTS run=\([^ ]*\) .*/\1/p' <<<"$out")"
  [[ $h -eq 1500 ]] && prev_stamp="$stamp"
done
chk="$(python3 - "$mf" "$rr" "$stamp" "$prev_stamp" <<'PY'
import json, os, sys, glob
mf, d, stamp, prev = sys.argv[1:5]
m = json.load(open(mf))
runs = sorted(os.path.basename(x) for x in glob.glob(os.path.join(d, "rerun.run-*")) if "29991231" not in x and "20000101" not in x)
if len(runs) != 2: print(f"run dirs {runs}, want the latest and the previous only"); sys.exit()
if m["run"] != stamp or m["dir"] != f"rerun.run-{stamp}": print(f"manifest run/dir {m['run']} {m['dir']}, printed stamp {stamp}"); sys.exit()
if runs != sorted([f"rerun.run-{prev}", m["dir"]]): print(f"kept {runs}, want previous {prev} and latest"); sys.exit()
files = [t["file"] for w in ("1280", "390") for t in m["widths"][w]["tiles"]] + [m["widths"][w]["fullpage"] for w in ("1280", "390")]
files += [x for x in m["written"] if not x.endswith("-shots.json")]
for f in files:
    if not f.startswith(m["dir"] + "/") or not os.path.isfile(os.path.join(d, f)): print(f"listed file not in the latest run or missing: {f}"); sys.exit()
if m["widths"]["1280"]["page_height"] != 2000: print("manifest is not the latest build"); sys.exit()
if any(".tmp" in n for n in os.listdir(d)): print("temp file left behind"); sys.exit()
print("ok")
PY
)"
[[ "$chk" == ok ]] && ok "after 3 runs: latest + previous run dirs only, the manifest lists only files of the latest, all exist" || bad "re-probe runs: $chk"
[[ -d "$rr/rerun.run-29991231T235959999Z-p1" ]] && ok "a run dir newer than the previous run (another probe in progress) is not pruned" || bad "prune deleted a newer run dir"
[[ ! -e "$rr/rerun.run-20000101T000000000Z-p99999999" ]] && ok "an orphan older than the previous run, writer dead, is swept" || bad "old orphan kept"
[[ -d "$rr/rerun.run-20000101T000000001Z-p$LIVE" ]] && ok "a run dir older than the previous run whose probe is still running is not pruned" || bad "prune deleted the run dir of a live probe older than the previous run"
[[ -d "$rr/rerun.run-20000101T000000002Z-p1" ]] && ok "a live writer owned by another user (EPERM) counts as running" || bad "prune deleted a run dir whose writer answers EPERM"
# The inode check is a proxy for "a reader sees the old or the new manifest, never half of one":
# rename gives a new inode, an in-place rewrite keeps it.
[[ "${inodes[1]}" != "${inodes[2]}" ]] && ok "the manifest is replaced by rename (new inode), never rewritten in place" || bad "manifest inode unchanged across runs: ${inodes[*]}"

# A probe that started earlier but finishes after another one sees prev = the later run's dir,
# a stamp newer than its own; it must not prune the dir its own manifest names.
ow="$TMP/own-shots"; mkdir -p "$ow/rerun.run-29991231T235959999Z-p1"
printf '{"page":"rerun","run":"29991231T235959999Z-p1","dir":"rerun.run-29991231T235959999Z-p1","written":[]}\n' > "$ow/rerun-shots.json"
bash "$PROBE" --shots "$ow" "$TMP/rerun.html" >/dev/null 2>&1
chk="$(python3 - "$ow" <<'PY'
import json, os, sys
d = sys.argv[1]; m = json.load(open(os.path.join(d, "rerun-shots.json")))
if not os.path.isdir(os.path.join(d, m["dir"])): print("manifest names a missing dir", m["dir"]); sys.exit()
miss = [f for f in m["written"] if not f.endswith("-shots.json") and not os.path.isfile(os.path.join(d, f))]
if miss or not m["written"]: print("missing", miss); sys.exit()
if not os.path.isdir(os.path.join(d, "rerun.run-29991231T235959999Z-p1")): print("later run dir pruned"); sys.exit()
print("ok")
PY
)"
[[ "$chk" == ok ]] && ok "a probe finishing after a later-stamped run keeps its own dir and the later one" || bad "own-dir prune: $chk"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
