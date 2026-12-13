#!/usr/bin/env bash
# test-register-touches-overlap.sh — registering with --touches prints ONE stderr line
# naming the other items (active, _deferred, dropped in _archive) that list the same
# token; it refuses nothing and the exit code is unchanged.
# Layer: shell integration in a temp project; stderr and the written file are the boundary.
set -uo pipefail
SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd -P)"
REG="$SCRIPTS/register-item.sh"
PASS=0 FAIL=0
ok()  { printf '  ok: %s\n' "$1"; PASS=$((PASS+1)); }
bad() { printf '  FAIL: %s\n' "$1" >&2; FAIL=$((FAIL+1)); }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
B="$TMP/p/.context/backlog"; mkdir -p "$B/_deferred" "$B/_archive"; cd "$TMP/p"
# mk <dir> <file> <id> <status> <touches>
mk() {
  printf -- '---\ntitle: "t"\nid: %s\nstatus: %s\npriority: P2\ntouches: "%s"\n---\n\n# x\n' "$3" "$4" "$5" > "$1/$2.md"
}
mk "$B"          2026-01-01-a-active   BL-901 open    "src/a.sh, lib/shared.sh"
mk "$B/_deferred" 2026-01-02-b-deferred BL-902 open    "lib/shared.sh"
mk "$B/_archive"  2026-01-03-c-dropped  BL-903 dropped "docs/x.md,  lib/shared.sh "
mk "$B/_archive"  2026-01-04-d-done     BL-904 done    "lib/shared.sh"
mk "$B"          2026-01-05-e-other    BL-905 open    "src/other.sh"
mk "$B"          2026-01-06-f-nearmiss BL-906 open    "lib/shared.sh.bak, lib"
# hand-edited shapes: single quotes, and spaces after the closing quote
printf -- '---\ntitle: "t"\nid: BL-907\nstatus: open\npriority: P2\ntouches: '"'"'lib/x.sh'"'"'\n---\n' > "$B/2026-01-07-g-single.md"
printf -- '---\ntitle: "t"\nid: BL-908\nstatus: open\npriority: P2\ntouches: "lib/y.sh"   \n---\n' > "$B/2026-01-08-h-trail.md"

F="$(bash "$REG" --no-index --origin manual --title "dup" --touches "nowhere.sh, lib/shared.sh" 2>"$TMP/err")"; rc=$?
[[ $rc -eq 0 && -f "$F" ]] && ok "registers and exits 0 despite the overlap" || bad "rc=$rc file=$F"
n="$(grep -c 'touches overlap' "$TMP/err")"
[[ "$n" == "1" ]] && ok "exactly one overlap line" || bad "overlap lines: $n"
line="$(grep 'touches overlap' "$TMP/err")"
[[ "$line" == *BL-901* && "$line" == *BL-902* && "$line" == *BL-903* ]] && ok "names active, deferred and dropped matches (trimmed tokens)" || bad "line: $line"
[[ "$line" != *BL-904* && "$line" != *BL-905* && "$line" != *BL-906* ]] && ok "a done item, a non-matching item and a near-miss (suffix, prefix) are not named" || bad "line names extras: $line"
[[ "$line" == *"BL-901 (lib/shared.sh)"* && "$line" != *nowhere* ]] && ok "prints the matched token only, not the whole --touches" || bad "tokens: $line"
self="$(awk '/^id:/{print $2; exit}' "$F")"
[[ "$line" != *"$self"* ]] && ok "the item just registered is not named" || bad "names itself ($self): $line"

bash "$REG" --no-index --origin manual --title "unique" --touches "nowhere/new.sh" >/dev/null 2>"$TMP/err2"
grep -q 'touches overlap' "$TMP/err2" && bad "warned without a match" || ok "no line without a match"
bash "$REG" --no-index --origin manual --title "no touches" >/dev/null 2>"$TMP/err3"
grep -q 'touches overlap' "$TMP/err3" && bad "warned without --touches" || ok "no line without --touches"
# backslash and quote survive the round trip (stored escaped, compared unescaped)
bash "$REG" --no-index --origin manual --title "bs" --touches 'tools/a\b.sh, docs/"q".md' >/dev/null 2>&1
bs_id="$(grep -l 'a\\\\b.sh' "$B"/*.md | sed -n 1p | xargs awk '/^id:/{print $2; exit}')"
bash "$REG" --no-index --origin manual --title "bs2" --touches 'tools/a\b.sh' >/dev/null 2>"$TMP/err4"
[[ -n "$bs_id" ]] && grep 'touches overlap' "$TMP/err4" | grep "$bs_id" >/dev/null && ok "a backslash token matches its stored (escaped) copy" || bad "backslash: id=$bs_id $(cat "$TMP/err4")"
bash "$REG" --no-index --origin manual --title "q2" --touches 'docs/"q".md' >/dev/null 2>"$TMP/err5"
grep 'touches overlap' "$TMP/err5" | grep "$bs_id" >/dev/null && ok "a double-quote token matches its stored copy" || bad "quote: $(cat "$TMP/err5")"
bash "$REG" --no-index --origin manual --title "sq" --touches 'lib/x.sh' >/dev/null 2>"$TMP/err6"
grep 'touches overlap' "$TMP/err6" | grep BL-907 >/dev/null && ok "single-quoted stored value matches" || bad "single: $(cat "$TMP/err6")"
bash "$REG" --no-index --origin manual --title "tr" --touches 'lib/y.sh' >/dev/null 2>"$TMP/err7"
grep 'touches overlap' "$TMP/err7" | grep BL-908 >/dev/null && ok "stored value with spaces after the closing quote matches" || bad "trail: $(cat "$TMP/err7")"
printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"; [[ $FAIL -eq 0 ]]
