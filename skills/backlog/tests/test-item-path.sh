#!/usr/bin/env bash
# test-item-path.sh — item-path.sh prints the file of a backlog id from the open dir, _archive/
# and _deferred/, for BL-n / bl-n / n, by exact id; exit 1 naming each id not found.
# Layer: script, temp fixture only.
set -uo pipefail
SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd -P)"
PASS=0 FAIL=0
ok()  { printf '  ok: %s\n' "$1"; PASS=$((PASS+1)); }
bad() { printf '  FAIL: %s\n' "$1" >&2; FAIL=$((FAIL+1)); }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
W="$TMP/ws"; B="$W/.context/backlog"
mkdir -p "$B/_archive" "$B/_deferred"
git -C "$W" init -q
item() { printf -- '---\ntitle: "x"\nid: %s\nstatus: open\n---\n\n# x\n' "$2" > "$1"; }
item "$B/2026-12-01-bl-974-open-one.md" BL-974
item "$B/_archive/2026-11-01-bl-12-old.md" BL-12
item "$B/_deferred/2026-11-05-bl-007-wait.md" BL-007
item "$B/2026-12-02-bl-9740-near.md" BL-9740
item "$B/_archive/2026-05-14-old-style.md" BL-005
item "$B/2026-12-03-bl-060-sixty.md" BL-060

run() { (cd "$W" && bash "$SCRIPTS/item-path.sh" "$@" 2>"$TMP/err"); }
chk() { # chk <label> <expected-basename> <args...>
  local label="$1" want="$2"; shift 2
  local got; got="$(run "$@")"
  [[ "$(basename "${got:-none}")" == "$want" ]] && ok "$label" || bad "$label: got '$got' want $want"
}
chk "open, BL-974"        2026-12-01-bl-974-open-one.md BL-974
chk "open, lower bl-974"  2026-12-01-bl-974-open-one.md bl-974
chk "open, bare 974"      2026-12-01-bl-974-open-one.md 974
chk "archived"            2026-11-01-bl-12-old.md BL-12
chk "deferred, bare 7"    2026-11-05-bl-007-wait.md 7
chk "padded id, bare 5"   2026-05-14-old-style.md 5
chk "padded id, BL-5"     2026-05-14-old-style.md BL-5
chk "padded id, BL-005"   2026-05-14-old-style.md BL-005
chk "padded arg BL-0974"  2026-12-01-bl-974-open-one.md BL-0974
chk "padded file, bare 60" 2026-12-03-bl-060-sixty.md 60
chk "exact, not prefix"   2026-12-02-bl-9740-near.md 9740

out="$(run 974 12 7)"; [[ "$(printf '%s\n' "$out" | wc -l | tr -d ' ')" == 3 ]] && ok "several ids, one line each" || bad "several: $out"

run 500 >/dev/null; [[ $? -eq 1 ]] && ok "500 matches nothing" || bad "500 matched"
run 50 >/dev/null 2>&1; [[ $? -eq 1 ]] && ok "50 is not 5 (BL-005) nor 60" || bad "50 matched"
out="$(run 974 abc 777)"; rc=$?
[[ $rc -ne 0 ]] && grep -q "abc" "$TMP/err" && grep -q "BL-777" "$TMP/err" && ok "bad id does not hide a later missing id" || bad "974 abc 777: rc=$rc $(cat "$TMP/err")"
[[ "$out" == *bl-974-open-one.md ]] && ok "id before a bad one still printed" || bad "stdout: $out"
mkdir -p "$TMP/empty" && git -C "$TMP/empty" init -q
(cd "$TMP/empty" && bash "$SCRIPTS/item-path.sh" 5 2>"$TMP/err" >/dev/null); rc=$?
[[ $rc -ne 0 ]] && grep -q "no backlog at" "$TMP/err" && ! grep -q "not found" "$TMP/err" && ok "missing backlog dir dies with no backlog at" || bad "no backlog dir: rc=$rc $(cat "$TMP/err")"
out="$(run 974 777 888)"; rc=$?
[[ $rc -eq 1 ]] && ok "missing id: exit 1" || bad "missing id exit $rc"
grep -q "BL-777 BL-888" "$TMP/err" && ok "missing ids named" || bad "stderr: $(cat "$TMP/err")"
[[ "$out" == *bl-974-open-one.md ]] && ok "found ids still printed" || bad "stdout: $out"
run 97 >/dev/null; [[ $? -eq 1 ]] && ok "974 is not a match for 97" || bad "fuzzy match on 97"
run abc >/dev/null 2>&1; [[ $? -ne 0 ]] && ok "non-id refused" || bad "abc accepted"

echo "item-path: $PASS passed, $FAIL failed"; [[ $FAIL -eq 0 ]]
