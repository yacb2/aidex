#!/usr/bin/env bash
# test-reply-key.sh — BL-986 (b): a page that opts into "send to the session"
# (`<meta name="reply-url">`) also carries `<meta name="reply-key">`, a random
# per-round secret. The wrap keeps it across rebuilds of the same round of the
# same work and draws a new one for anything else, so the handler can accept a
# reply from a tab opened before a same-round rebuild.
#
# Layer: CLI. The wrap decides the key from the page already on disk, the round
# and the work id; the real wrap-report.sh over a spec_build.py body is the lowest
# layer that sees all of them. The composer line is test-composer-functional.sh.
#
# Run with: bash skills/artifact/tests/test-reply-key.sh

set -uo pipefail
export XDG_CONFIG_HOME=/nonexistent-aidex-test-config

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
BUILD="$HERE/../scripts/spec_build.py"
WRAP="$HERE/../scripts/wrap-report.sh"

PASS=0 FAIL=0
ok()  { printf '  ok: %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf '  FAIL: %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
R="$TMP/proj/.context/reports"; mkdir -p "$R"

spec() {   # spec FILE MASTHEAD_ATTRS
  printf '::: masthead {lang=es visual="none: test" %s}\n# Una página\n\nUna página de prueba con un párrafo corto.\n:::\n\n::: group {#G1 title="Uno"}\n::: item {#Q1 title="Elige"}\nAna abre el proyecto y no ve el botón de borrar en la lista de la pantalla. ¿Se lo permitimos a ella?\n\n- Permitirlo {recommended}\n- Mantenerlo\n:::\n:::\n' \
    "$2" > "$1"
}
spec "$TMP/a.spec.md" 'work-id="BL-986"'

# wrap PAGE SPEC URL [extra build args] -> rc; the real builder writes PAGE
wrap() {
  local page="$1" sp="$2" url="$3"; shift 3
  if [[ -n "$url" ]]; then AIDEX_REPLY_URL="$url" python3 "$BUILD" "$sp" -o "$page" "$@" >"$TMP/wrap.log" 2>&1
  else env -u AIDEX_REPLY_URL python3 "$BUILD" "$sp" -o "$page" "$@" >"$TMP/wrap.log" 2>&1; fi
}
key() { grep -o '<meta name="reply-key" content="[^"]*"' "$1" 2>/dev/null | sed 's/.*content="//; s/"$//'; }
nkeys() { grep -c '<meta name="reply-key"' "$1" 2>/dev/null; }
URL='hammerspoon://aidexreply'
P="$R/2026-12-10-bl-986-a.html"

echo "== a fresh page =="
wrap "$P" "$TMP/a.spec.md" "$URL" || bad "the first wrap failed: $(tail -3 "$TMP/wrap.log")"
K1="$(key "$P")"
[[ "$K1" =~ ^[0-9a-f]{32}$ ]] && ok "reply-url page -> one reply-key meta of 32 lowercase hex chars" || bad "key was '$K1'"
[[ "$(nkeys "$P")" == 1 ]] || bad "want exactly one reply-key meta, got $(nkeys "$P")"
grep -q '<meta name="reply-url" content="hammerspoon://aidexreply">[[:space:]]*<meta name="reply-key"' <(tr '\n' ' ' < "$P") \
  && ok "the key sits right after the reply-url meta" || bad "reply-key is not beside reply-url"

echo "== same round, same work: the key is kept =="
wrap "$P" "$TMP/a.spec.md" "$URL" || bad "the rebuild failed: $(tail -3 "$TMP/wrap.log")"
[[ -n "$K1" && "$(key "$P")" == "$K1" && "$(nkeys "$P")" == 1 ]] && ok "rebuild of the same round keeps the key, one meta" || bad "key changed on a same-round rebuild: $(key "$P")"

echo "== next round: a new key =="
wrap "$P" "$TMP/a.spec.md" "$URL" --new-round --no-reply || bad "the new round failed: $(tail -3 "$TMP/wrap.log")"
K2="$(key "$P")"
grep -q 'name="consult-round" content="2"' "$P" || bad "setup: the page is not round 2"
[[ "$K2" =~ ^[0-9a-f]{32}$ && "$K2" != "$K1" && "$(nkeys "$P")" == 1 ]] && ok "round 2 draws a new key, one meta" || bad "round 2 key was '$K2' (round 1: $K1)"

echo "== another work id: a new key =="
sed -i.bak 's/<meta name="work-id" content="BL-986">/<meta name="work-id" content="BL-987">/' "$P" && rm -f "$P.bak"
grep -q 'name="work-id" content="BL-987"' "$P" || bad "setup: the work id on disk was not changed"
wrap "$P" "$TMP/a.spec.md" "$URL" --discard-hand-edit || bad "the other-work wrap failed: $(tail -3 "$TMP/wrap.log")"
K3="$(key "$P")"
[[ "$K3" =~ ^[0-9a-f]{32}$ && "$K3" != "$K2" ]] && ok "the page on disk is of another work id: a new key" || bad "other-work key was '$K3' (before: $K2)"

echo "== a failed wrap leaves the page and its key =="
KB="$(key "$P")"; SUM="$(cksum < "$P")"
AIDEX_REPLY_URL="$URL" python3 "$BUILD" "$TMP/a.spec.md" > "$TMP/body.html"
{ cat "$TMP/body.html"; printf '<script src="https://example.com/x.js"></script>\n'; } > "$TMP/bad.html"
if bash "$WRAP" --title "Una página" --lang es --out "$P" < "$TMP/bad.html" >"$TMP/wrap.log" 2>&1; then bad "setup: the bad body passed the contract"
elif ! grep -qi 'script' "$TMP/wrap.log"; then bad "setup: the wrap failed for another reason: $(tail -3 "$TMP/wrap.log")"
else
  [[ -n "$KB" && "$(key "$P")" == "$KB" && "$(cksum < "$P")" == "$SUM" ]] && ok "contract FAIL: old page and key untouched" || bad "the failed wrap changed the page on disk"
  wrap "$P" "$TMP/a.spec.md" "$URL"
  [[ -n "$KB" && "$(key "$P")" == "$KB" ]] && ok "the next good rebuild still keeps the old key" || bad "key lost after a failed wrap"
fi

echo "== a key the body brings is not trusted =="
FIX='0123456789abcdef0123456789abcdef'
F="$R/2026-12-10-bl-986-f.html"
AIDEX_REPLY_URL="$URL" python3 "$BUILD" "$TMP/a.spec.md" | sed "s|\(<meta name=\"reply-url\" content=\"[^\"]*\">\)|\1<meta name=\"reply-key\" content=\"$FIX\">|" > "$TMP/fixed.html"
grep -q "reply-key\" content=\"$FIX" "$TMP/fixed.html" || bad "setup: the body carries no fixed key"
bash "$WRAP" --title "Una página" --lang es --out "$F" < "$TMP/fixed.html" >"$TMP/wrap.log" 2>&1 || bad "setup: wrapping the keyed body failed: $(tail -3 "$TMP/wrap.log")"
KF1="$(key "$F")"
[[ "$KF1" =~ ^[0-9a-f]{32}$ && "$(nkeys "$F")" == 1 ]] && ok "a body with its own key: still exactly one reply-key meta" || bad "keyed body gave $(nkeys "$F") key metas ($KF1)"
bash "$WRAP" --title "Una página" --lang es --out "$F" --new-round --no-reply < "$TMP/fixed.html" >"$TMP/wrap.log" 2>&1 || bad "setup: round 2 of the keyed body failed: $(tail -3 "$TMP/wrap.log")"
KF2="$(key "$F")"
[[ "$KF2" =~ ^[0-9a-f]{32}$ && "$KF2" != "$FIX" && "$KF2" != "$KF1" && "$(nkeys "$F")" == 1 ]] \
  && ok "round 2 of a body with a fixed key: a new key, one meta" || bad "round 2 kept or doubled the body's key: '$KF2' ($(nkeys "$F") metas)"

echo "== no reply-url, no key =="
Q="$R/2026-12-10-bl-986-q.html"
wrap "$Q" "$TMP/a.spec.md" "" || bad "the no-url wrap failed: $(tail -3 "$TMP/wrap.log")"
[[ "$(nkeys "$Q")" == 0 ]] && ok "no reply-url meta -> no reply-key meta" || bad "a page without reply-url got a key"
grep -q '<meta name="reply-url" content=' "$Q" && bad "setup: the page has a reply-url"

echo "== an unusable key on disk is replaced =="
sed -i.bak 's/name="reply-key" content="[0-9a-f]*"/name="reply-key" content="short"/' "$P" && rm -f "$P.bak"
wrap "$P" "$TMP/a.spec.md" "$URL" --discard-hand-edit
[[ "$(key "$P")" =~ ^[0-9a-f]{32}$ ]] && ok "a malformed key on disk is not reused" || bad "malformed key reused: $(key "$P")"
sed -i.bak 's/<meta name="reply-key" content="[0-9a-f]*">//' "$P" && rm -f "$P.bak"
wrap "$P" "$TMP/a.spec.md" "$URL" --discard-hand-edit
[[ "$(key "$P")" =~ ^[0-9a-f]{32}$ ]] && ok "a page on disk with no key gets one" || bad "no key after a rebuild of a keyless page"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[[ $FAIL -eq 0 ]]
