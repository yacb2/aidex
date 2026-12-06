#!/usr/bin/env bash
# test-open-page.sh — scripts/open-page.sh and open_page_match.py: first call opens a tab,
# later calls reload that same tab without moving the owner.
#
# Layer: CLI. The script's decisions (browser gate from the LaunchServices plist, tab match,
# osascript vs plain open, what it prints, exit codes) are visible at its process boundary
# with osascript, pgrep, uname and the opener stubbed through PATH and HOME pointed at a
# fixture; no real browser is touched. The tab matcher is a pure function, tested as a table.
#
# Run with: bash skills/artifact/tests/test-open-page.sh

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPT="$HERE/../scripts/open-page.sh"
MATCH="$HERE/../scripts/open_page_match.py"
PASS=0 FAIL=0
ok()  { printf '  ok: %s\n' "$1"; PASS=$((PASS + 1)); }
bad() { printf '  FAIL: %s\n' "$1" >&2; FAIL=$((FAIL + 1)); }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
STUBS="$TMP/stubs"; mkdir -p "$STUBS"
PAGE="$TMP/my page.html"; echo '<p>x</p>' > "$PAGE"
REAL="$(cd "$TMP" && pwd -P)/my page.html"
URL="file://${REAL// /%20}"

# --- the matcher, as a table: rows are `window|tab|URL` ---
m() { printf '%s\n' "$2" | python3 "$MATCH" "$1"; }
match_row() { # label want target rows
  local got; got="$(m "$3" "$4")"
  [ "$got" = "$2" ] && ok "match: $1" || bad "match: $1: got '$got' want '$2'"
}
U=file:///p/page.html
match_row "exact URL"                      "1 2" "$U" $'1|1|file:///other.html\n1|2|'"$U"
match_row "URL plus #fragment"             "1 1" "$U" "1|1|$U#sec-3"
match_row "bare trailing #"                "2 3" "$U" "2|3|$U#"
match_row "page.html2 is another page"     ""    "$U" "1|1|${U}2"
match_row "page.html?x is another page"    ""    "$U" "1|1|$U?x=1"
match_row "a different file"               ""    "$U" "1|1|file:///p/page2.html"
match_row "a longer path sharing the prefix" ""  "$U" "1|1|file:///p/page.html/x"
match_row "different case is another file" ""  "$U" "1|1|file:///p/Page.html"
match_row "no rows"                        ""    "$U" ""
match_row "malformed row"                  ""    "$U" "garbage"
match_row "first of two matches wins"      "1 1" "$U" $'1|1|'"$U"$'\n2|1|'"$U"
match_row "URL containing a pipe"          "1 1" "$U|x" "1|1|$U|x"

cat > "$STUBS/osascript" <<'S'
#!/bin/sh
echo "$@" >> "$TMP_LOG/osa.calls"; cat >> "$TMP_LOG/osa.script"
[ "${STUB_OSA_FAIL:-}" = 1 ] && exit 1
case "$2" in
  list) printf '%s' "${STUB_ROWS:-}" ;;
  *) echo "${STUB_ACT_OUT:-$([ "$2" = reload ] && echo reloaded || echo opened)}" ;;
esac
S
cat > "$STUBS/pgrep" <<'S'
#!/bin/sh
[ "${STUB_RUNNING:-1}" = 1 ]
S
cat > "$STUBS/uname" <<'S'
#!/bin/sh
echo Darwin
S
cat > "$STUBS/opener" <<'S'
#!/bin/sh
echo "$@" >> "$TMP_LOG/opener.args"; [ "${STUB_OPEN_FAIL:-}" = 1 ] && exit 1; exit 0
S
chmod +x "$STUBS"/*

# plist <bundle-id|none|nokey|nofile>: a HOME whose LaunchServices plist names that default browser.
mkhome() {
  rm -rf "$TMP/home"; mkdir -p "$TMP/home/Library/Preferences/com.apple.LaunchServices"
  [ "$1" = nofile ] && return
  python3 - "$1" "$TMP/home/Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist" <<'PY'
import plistlib, sys
b, p = sys.argv[1:]
h = [{"LSHandlerURLScheme": "mailto", "LSHandlerRoleAll": "com.apple.mail"}]
if b != "nokey":
    h.append({"LSHandlerURLScheme": "https", "LSHandlerRoleAll": b})
plistlib.dump({"LSHandlers": h}, open(p, "wb"))
PY
}
# run <browser-fixture> <env...> -- args ; sets OUT, RC
run() {
  mkhome "$1"; shift
  rm -rf "$TMP/log"; mkdir "$TMP/log"
  OUT="$(env HOME="$TMP/home" TMP_LOG="$TMP/log" PATH="$STUBS:$PATH" AIDEX_OPEN="$STUBS/opener" "$@" 2>&1)"; RC=$?
}
osa_ran()    { [ -s "$TMP/log/osa.calls" ]; }
opener_ran() { [ -s "$TMP/log/opener.args" ]; }
EDGE=com.microsoft.edgemac

run $EDGE STUB_ROWS="1|1|file:///x.html"$'\n'"1|2|$URL"$'\n' bash "$SCRIPT" "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "reloaded $REAL" ] && ! opener_ran && ok "Edge running, tab present: reloaded, no opener" || bad "reload: rc=$RC out=$OUT"
[ "$(sed -n 2p "$TMP/log/osa.calls")" = "- reload 1 2" ] && ok "reload targets the matched window and tab" || bad "calls: $(cat "$TMP/log/osa.calls")"
run $EDGE STUB_ROWS="3|4|$URL#sec"$'\n' bash "$SCRIPT" "$PAGE"
[ "$OUT" = "reloaded $REAL" ] && [ "$(sed -n 2p "$TMP/log/osa.calls")" = "- reload 3 4" ] && ok "a tab sitting on #fragment is reloaded, not duplicated" || bad "fragment: $OUT"
S="$(cat "$TMP/log/osa.script")"
case "$S" in *activate*) bad "script contains activate";; *) ok "script has no activate";; esac
case "$S" in *"set index"*) bad "script contains set index";; *) ok "script has no set index";; esac
case "$S" in *'tell application "Microsoft Edge"'*) ok "Edge dictionary named literally";; *) bad "no Edge tell";; esac

run $EDGE STUB_ROWS="1|1|${URL}2"$'\n' bash "$SCRIPT" "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "opened $REAL" ] && ! opener_ran && ok "tab absent: opened via AppleScript" || bad "absent: rc=$RC out=$OUT"
[ "$(sed -n 2p "$TMP/log/osa.calls")" = "- add $URL" ] && ok "add call carries the encoded file URL" || bad "add: $(cat "$TMP/log/osa.calls")"

run com.google.chrome STUB_ROWS="" bash "$SCRIPT" "$PAGE"
[ "$OUT" = "opened $REAL" ] && grep -q 'tell application "Google Chrome"' "$TMP/log/osa.script" && ! grep -q Edge "$TMP/log/osa.script" \
  && ok "Chrome path never names Edge" || bad "chrome: $OUT"

run com.apple.safari bash "$SCRIPT" "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "opened $REAL" ] && opener_ran && ! osa_ran && ok "other browser: fallback opener, no osascript" || bad "safari: rc=$RC out=$OUT"
grep -qx "$REAL" "$TMP/log/opener.args" && ok "fallback opener gets the real path" || bad "opener arg: $(cat "$TMP/log/opener.args")"
for fx in nokey nofile; do
  run $fx bash "$SCRIPT" "$PAGE"
  [ "$RC" = 0 ] && opener_ran && ! osa_ran && ok "plist $fx: fallback" || bad "plist $fx: rc=$RC"
done

run $EDGE STUB_RUNNING=0 bash "$SCRIPT" "$PAGE"
[ "$RC" = 0 ] && opener_ran && ! osa_ran && ok "Edge not running: fallback" || bad "not running: rc=$RC"

run $EDGE STUB_OSA_FAIL=1 bash "$SCRIPT" "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "opened $REAL" ] && opener_ran && ok "osascript fails: fallback" || bad "osa fail: rc=$RC out=$OUT"

run $EDGE STUB_ROWS="" STUB_ACT_OUT=garbage bash "$SCRIPT" "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "opened $REAL" ] && opener_ran && ok "unexpected osascript output: fallback" || bad "garbage: rc=$RC out=$OUT"

run com.apple.safari STUB_OPEN_FAIL=1 bash "$SCRIPT" "$PAGE"
[ "$RC" = 1 ] && ok "fallback opener fails: exit 1" || bad "opener fail rc=$RC"

run $EDGE bash "$SCRIPT" "$TMP/gone.html"
[ "$RC" = 1 ] && ! osa_ran && ! opener_ran && [[ "$OUT" == *gone.html* ]] && ok "missing file: exit 1 with a message, no osascript, no opener" || bad "missing file rc=$RC out=$OUT"

run $EDGE bash "$SCRIPT"
[ "$RC" = 2 ] && ! osa_ran && ! opener_ran && ok "no argument: exit 2" || bad "usage rc=$RC"
run $EDGE bash "$SCRIPT" a b
[ "$RC" = 2 ] && ok "two arguments: exit 2" || bad "two args rc=$RC"

run com.apple.safari bash -c 'cd "$1" && bash "$2" "my page.html"' _ "$TMP" "$SCRIPT"
[ "$OUT" = "opened $REAL" ] && ok "relative path resolved to the absolute path" || bad "relative: $OUT"

# Live cell, opt-in: the real `list` against a running Edge. A stub cannot see a name clash
# with the browser's own dictionary (`mode` once resolved to an Edge property and the list
# came back empty); only the real osascript can.
if [ "${AIDEX_LIVE_BROWSER:-}" = 1 ]; then
  dflt="$(python3 -c 'import os,plistlib
p=os.path.expanduser("~/Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist")
try:
    print(next((h.get("LSHandlerRoleAll","") for h in plistlib.load(open(p,"rb")).get("LSHandlers",[]) if h.get("LSHandlerURLScheme")=="https"),""))
except Exception:
    print("")' 2>/dev/null)"
  if [ "$dflt" != "com.microsoft.edgemac" ]; then
    echo "  SKIP: live cell needs Edge as the default browser (default: ${dflt:-unknown})"
  elif pgrep -x "Microsoft Edge" >/dev/null; then
    rows="$(bash "$SCRIPT" --list 2>&1)"
    grep -qE '^[0-9]+\|[0-9]+\|.' <<<"$rows" && ok "live: Edge list returns window|tab|URL rows" || bad "live list: '$rows'"
  else
    echo "  SKIP: live cell needs Edge running"
  fi
else
  echo "  SKIP: live cell (set AIDEX_LIVE_BROWSER=1)"
fi

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
