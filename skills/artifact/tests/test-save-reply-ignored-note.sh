#!/usr/bin/env bash
# save-reply.sh prints ONE "ignored by git" note after the saved paths when git ignores the
# .aidex-artifact-prev/ folder (sessions kept trying to `git add` it); nothing when the folder
# is tracked-able or the page is outside a repo. Layer: script boundary (stdout).
set -uo pipefail
SKILL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SAVE_REPLY="$SKILL/scripts/save-reply.sh"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }
ok()   { printf '  ok: %s\n' "$*"; }

# save <dir>: a fresh page, a plain reply on stdin; output in $out.
save() {
  mkdir -p "$1"
  printf '<!doctype html><html><body><p>page</p></body></html>\n' > "$1/page.html"
  out="$(printf 'hola' | bash "$SAVE_REPLY" "$1/page.html" - 2>&1)"
}
count() { printf '%s\n' "$out" | grep -c '^NOTE: .* is ignored by git' || true; }

mkdir -p "$TMP/ign" "$TMP/trk"
git -C "$TMP/ign" init -q; printf '.aidex-artifact-prev/\n' > "$TMP/ign/.gitignore"
git -C "$TMP/trk" init -q

save "$TMP/ign"
[[ "$(count)" == 1 ]] && ok "ignored folder: exactly one note" || fail "ignored: expected 1 note, got $(count): $out"
[[ "$out" == *"do not git add it"* ]] && ok "note says not to git add" || fail "note text: $out"
save "$TMP/ign"
[[ "$(count)" == 1 ]] && ok "second save (APPENDED variant): still one note" || fail "second save: $(count): $out"

save "$TMP/trk"
[[ "$(count)" == 0 ]] && ok "no ignore rule: no note" || fail "tracked folder got a note: $out"

# outside any repo (GIT_CEILING_DIRECTORIES keeps git from finding an enclosing repo)
mkdir -p "$TMP/plain"
GIT_CEILING_DIRECTORIES="$TMP" save "$TMP/plain"
[[ "$(count)" == 0 ]] && ok "outside a repo: no note" || fail "non-repo got a note: $out"
[[ "$out" == *"reply saved:"* ]] && ok "outside a repo: save still works" || fail "save failed: $out"

# no git on PATH (an ignored folder, but git cannot run): no note, save still works
mkdir -p "$TMP/nogit-bin" "$TMP/nogit"
ln -s "$(command -v python3)" "$TMP/nogit-bin/python3"; ln -s "$(command -v bash)" "$TMP/nogit-bin/bash"
ln -s "$(command -v dirname)" "$TMP/nogit-bin/dirname"
git -C "$TMP/nogit" init -q; printf '.aidex-artifact-prev/\n' > "$TMP/nogit/.gitignore"
printf '<!doctype html><html><body><p>page</p></body></html>\n' > "$TMP/nogit/page.html"
out="$(printf 'hola' | PATH="$TMP/nogit-bin" bash "$SAVE_REPLY" "$TMP/nogit/page.html" - 2>&1)"
[[ "$(count)" == 0 && "$out" == *"reply saved:"* ]] && ok "no git on PATH: no note, save works" || fail "no-git: $out"

[[ $failures -eq 0 ]] && { echo "ALL PASS"; exit 0; } || { echo "$failures FAILED"; exit 1; }
