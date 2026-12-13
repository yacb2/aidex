#!/usr/bin/env bash
# render-probe.sh — the rendered-geometry gate that runs AFTER check-artifact.sh.
# check-artifact reads source; this loads the page headless (Playwright Chromium,
# 1280 and 390 px) and fails on what the reader sees: text over text, svg text
# outside its svg, content spilling out of or cut by its box, a table of one to three
# columns wider than the box it scrolls in, a table that scrolls sideways with no visible
# notice under it (table-scroll-no-cue), svg text under the 11 px floor at 390 px,
# an unfilled stroked rect whose edge crosses an svg text, a graph node's label past its
# node's shape (graph-label-outside-its-node), a fixed control over
# body text, horizontal page scroll, a screenshot-sized raster (>= 800 px) drawn under
# half its width at 390 px (raster-shrunk); and the three render contract classes
# (text-style-drift, figure-text-contrast in both schemes, svg-label-outside-its-box).
# text-style-drift's svg font-family half runs only under --contract text-style-drift:
# it stays out of the default run until the owner answers whether author font
# overrides in figures are allowed (no canon forbids them yet).
# The checks live in render-probe.mjs.
#
# Playwright is resolved from $AIDEX_PLAYWRIGHT_DIR (a directory holding
# node_modules/playwright), then from the global npm root. Neither having it is a
# failure with the install command, never a skip: a gate that passes because it
# could not look is the defect it exists to catch.
#
# Usage: render-probe.sh [--shots <dir>] [--contract <slug>] [--invariants] <page.html>...
#   --shots <dir>      also write <name>-1280.png and <name>-390.png (full page) and viewport-height
#                      tiles <name>-<width>-t01.png ... into a run subdirectory
#                      <dir>/<name>.run-<stamp>/ (when the probe creates <dir>, or <dir> is named *-shots, it also writes <dir>/.gitignore holding `*`, so no
#                      project versions the tiles), then <name>-shots.json LAST and atomically
#                      (temp file + rename): tiles in order, the data-id items each holds, ids
#                      in page order, `run`, `dir`, and files written this run, every path
#                      relative to <dir>. The previous run's directory is kept, older ones
#                      for the page whose probe is no longer running are pruned; stdout gets
#                      `SHOTS run=<stamp> files=<n>` and one
#                      `SHOT <path>` per file
#   --contract <slug>  run only that contract class; the last stdout line is
#                      `CONTRACT <slug> findings=<n>` (absent on a crash)
#   --invariants       a different mode: evaluate the rendered-DOM invariants of
#                      tests/invariants/catalog.md at 1280 px (no geometry checks). Prints one
#                      `INV <id> <page> <detail>` per violation and a last line
#                      `INVARIANTS pages=<n> violations=<m>`; exit 1 when m > 0.
# Exit 0 = clean. Exit 1 = at least one defect (each printed). Exit 2 = usage error.
# Exit 3 = Playwright or its Chromium missing (the install command is printed).
# Exit 4 = the probe crashed (any other launch error, a page that failed to load, an
# exception while measuring, no verdict within AIDEX_PROBE_DEADLINE seconds per page,
# default 60); the cause is on stderr. Never read as clean or as defects.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

command -v node >/dev/null 2>&1 || {
  echo "render-probe: node not found. Install Node.js, then: npm i -g playwright" >&2
  exit 3
}

# Arguments are validated before Playwright is looked up: a misuse is exit 2 with the
# usage line whatever the machine has installed. -h is answered by the probe itself.
for a in "$@"; do
  [[ "$a" == -h || "$a" == --help ]] && exec node "$SCRIPT_DIR/render-probe.mjs" "$@"
done
AIDEX_PROBE_ARGS_ONLY=1 node "$SCRIPT_DIR/render-probe.mjs" "$@" || exit $?

module=""
if [[ -n "${AIDEX_PLAYWRIGHT_DIR:-}" && -f "$AIDEX_PLAYWRIGHT_DIR/node_modules/playwright/package.json" ]]; then
  module="$AIDEX_PLAYWRIGHT_DIR/node_modules/playwright"
else
  # The global root is <prefix>/lib/node_modules, and the prefix is npm_config_prefix or the
  # directory above node's bin. Trying that first skips `npm root -g`, a node process that
  # took ~6 s of wall per page at load 50 (2026-12-13); npm answers only when it misses
  # (a prefix set in .npmrc, a version-manager shim).
  if [[ -n "${npm_config_prefix:-}" ]]; then
    global="$npm_config_prefix/lib/node_modules"
  else
    global="$(dirname "$(dirname "$(command -v node)")")/lib/node_modules"
  fi
  [[ -f "$global/playwright/package.json" ]] || global="$(npm root -g 2>/dev/null || true)"
  [[ -n "$global" && -f "$global/playwright/package.json" ]] && module="$global/playwright"
fi
if [[ -z "$module" ]]; then
  echo "render-probe: Playwright not found (AIDEX_PLAYWRIGHT_DIR, then the global npm root). Install it with: npm i -g playwright" >&2
  exit 3
fi

AIDEX_PROBE_ARGS_ONLY= AIDEX_PLAYWRIGHT_MODULE="$(dirname "$module")" exec node "$SCRIPT_DIR/render-probe.mjs" "$@"
