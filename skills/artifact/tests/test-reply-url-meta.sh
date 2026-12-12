#!/usr/bin/env bash
# test-reply-url-meta.sh — the builder opts a page into "send to the session":
# `<meta name="reply-url">` only with a work id AND a valid configured URL.
#
# Layer: CLI. The builder decides the head from the spec, the environment and
# the config file; the real spec_build.py -o is the lowest layer that sees all
# three. The button and the paste handling are test-composer-functional.sh.
#
# Run with: bash skills/artifact/tests/test-reply-url-meta.sh

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
BUILD="$HERE/../scripts/spec_build.py"
CHECK="$HERE/../scripts/check-artifact.sh"

PASS=0 FAIL=0
ok()  { printf '  ok: %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf '  FAIL: %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
R="$TMP/proj/.context/reports"; mkdir -p "$R"
XDG="$TMP/xdg"; mkdir -p "$XDG/aidex"

spec() {   # spec FILE MASTHEAD_ATTRS
  printf '::: masthead {eyebrow="Prueba" lang=es %s}\n# Una página\n\nUna página de prueba con un párrafo corto.\n:::\n\n## Hallazgos\n\nNada que decidir aquí.\n' \
    "$2" > "$1"
}
spec "$TMP/w.spec.md" 'work-id="BL-956"'
spec "$TMP/n.spec.md" ''

# build NAME SPEC ENVVAL(empty = unset) -> prints the page path; stderr to $TMP/NAME.err
build() {
  local out="$R/2026-12-07-bl-956-$1.html"
  [[ "$2" == *n.spec.md ]] && out="$TMP/$1.html"   # no work id: outside the reports folder, where the contract wants one
  if [[ -n "$3" ]]; then
    AIDEX_REPLY_URL="$3" XDG_CONFIG_HOME="$XDG" python3 "$BUILD" "$2" -o "$out" >"$TMP/$1.out" 2>"$TMP/$1.err"
  else
    env -u AIDEX_REPLY_URL XDG_CONFIG_HOME="$XDG" python3 "$BUILD" "$2" -o "$out" >"$TMP/$1.out" 2>"$TMP/$1.err"
  fi
  echo "$out"
}
has() { grep -q '<meta name="reply-url" content="'"$2"'">' "$1" 2>/dev/null; }
anymeta() { grep -q '<meta name="reply-url" content="' "$1" 2>/dev/null; }

echo "== env =="
P="$(build env "$TMP/w.spec.md" 'hammerspoon://aidexreply')"
has "$P" 'hammerspoon://aidexreply' && ok "env value + work id -> the meta" || bad "no meta from the env: $(cat "$TMP/env.err")"
out="$(bash "$CHECK" "$P" 2>&1)"; grep -q 'FAIL' <<<"$out" && bad "the contract refuses the page with the meta: $out" || ok "the page with the meta passes the contract"

echo "== config file =="
printf 'hammerspoon://fromfile\nsecond line ignored\n' > "$XDG/aidex/reply-url"
P="$(build file "$TMP/w.spec.md" '')"
has "$P" 'hammerspoon://fromfile' && ok "no env, config file first line -> the meta" || bad "no meta from the file"
P="$(build envwins "$TMP/w.spec.md" 'hammerspoon://fromenv')"
has "$P" 'hammerspoon://fromenv' && ok "env wins over the file" || bad "env did not win"

echo "== no work id =="
P="$(build nowid "$TMP/n.spec.md" 'hammerspoon://aidexreply')"
anymeta "$P" && bad "a page with no work id got the meta" || ok "no work id -> no meta"

echo "== bad values =="
rm -f "$XDG/aidex/reply-url"
for v in 'no-scheme' 'http://x?a=1' 'hammerspoon://a"b' 'hammerspoon://a b' '1x://a' 'hammerspoon://é' '://a' 'hammerspoon:/x' 'hammerspoon:x' 'hammerspoon:' 'Hammerspoon://x' $'hammerspoon://x\n' ' hammerspoon://x'; do
  bi=$((${bi:-0} + 1)); P="$(build bad$bi "$TMP/w.spec.md" "$v")"
  if anymeta "$P"; then bad "bad value '$v' produced a meta"
  elif [[ "$(grep -c 'reply-url' "$TMP/bad$bi.err")" == 1 ]]; then ok "bad value '$v': no meta, one warning line"
  else bad "bad value '$v': no meta but stderr was: $(cat "$TMP/bad$bi.err")"; fi
done
P="$(build edge "$TMP/w.spec.md" 'a+b.c-d://Host_1.x/p~a/th-')"
has "$P" 'a+b.c-d://Host_1.x/p~a/th-' && ok "every allowed character passes" || bad "an allowed value was refused"

echo "== unreadable config file =="
printf 'hammerspoon://\377\376\n' > "$XDG/aidex/reply-url"
P="$(build binfile "$TMP/w.spec.md" '')"
anymeta "$P" && bad "a non-UTF-8 config file produced a meta" \
  || { [[ "$(grep -c 'reply-url' "$TMP/binfile.err")" == 1 && -s "$P" ]] && ok "non-UTF-8 config file: the page still builds, no meta, one warning line" || bad "non-UTF-8 config file: stderr was: $(cat "$TMP/binfile.err")"; }
rm -f "$XDG/aidex/reply-url"

echo "== unconfigured =="
P="$(build none "$TMP/w.spec.md" '')"
anymeta "$P" && bad "no configuration yet a meta" || ok "nothing configured -> no meta"
[[ "$(grep -c 'reply-url' "$TMP/none.err")" == 0 ]] && ok "nothing configured -> no warning" || bad "unexpected stderr: $(cat "$TMP/none.err")"

echo "== reply-session: the session that built the page (BL-996) =="
# A personal session is named "<project>: <topic>" while its page's work id is a BL id, so
# the handler needs the builder's own name: ${CLAUDE_CONFIG_DIR}/sessions/<CLAUDE_PID>.json.
CFG="$TMP/cfg"; mkdir -p "$CFG/sessions"
printf '{"pid": 4242, "name": "demo_ws: a & \\"b\\" topic", "status": "busy"}\n' > "$CFG/sessions/4242.json"
sess() { CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PID="$1" AIDEX_REPLY_URL="$2" python3 "$BUILD" "$3" -o "$4" >"$4.out" 2>"$4.err"; }
P="$R/2026-12-07-bl-956-sess.html"; sess 4242 'hammerspoon://aidexreply' "$TMP/w.spec.md" "$P"
grep -q '<meta name="reply-session" content="demo_ws: a &amp; &quot;b&quot; topic">' "$P" \
  && ok "a named session -> reply-session meta with its name, escaped" || bad "no reply-session meta: $(grep -o '<meta name="reply[^>]*>' "$P")"
out="$(bash "$CHECK" "$P" 2>&1)"; grep -q 'FAIL' <<<"$out" && bad "the contract refuses the page with reply-session: $out" || ok "the page with reply-session passes the contract"
P="$R/2026-12-07-bl-956-sess-nourl.html"; env -u AIDEX_REPLY_URL XDG_CONFIG_HOME="$XDG" CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PID=4242 python3 "$BUILD" "$TMP/w.spec.md" -o "$P" >/dev/null 2>&1
grep -q 'name="reply-session"' "$P" && bad "reply-session without reply-url" || ok "no reply-url -> no reply-session"
for pid in 999 '' '../sessions/4242'; do
  P="$R/2026-12-07-bl-956-sess-x.html"; rm -f "$P"; sess "$pid" 'hammerspoon://aidexreply' "$TMP/w.spec.md" "$P"
  { has "$P" 'hammerspoon://aidexreply' && ! grep -q 'name="reply-session"' "$P"; } \
    && ok "CLAUDE_PID '$pid' with no session file -> reply-url but no reply-session" || bad "CLAUDE_PID '$pid': $(grep -o '<meta name="reply[^>]*>' "$P")"
done
printf '{"pid": 4343}\n' > "$CFG/sessions/4343.json"; printf 'not json' > "$CFG/sessions/4444.json"
for pid in 4343 4444; do
  P="$R/2026-12-07-bl-956-sess-x.html"; rm -f "$P"; sess "$pid" 'hammerspoon://aidexreply' "$TMP/w.spec.md" "$P"
  { has "$P" 'hammerspoon://aidexreply' && ! grep -q 'name="reply-session"' "$P"; } \
    && ok "session file $pid with no name -> the page builds without reply-session" || bad "session file $pid: $(cat "$P.err")"
done

echo "$PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
