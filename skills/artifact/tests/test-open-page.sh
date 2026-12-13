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
echo "$@" >> "$TMP_LOG/osa.calls"; s="$(cat)"; printf '%s\n' "$s" >> "$TMP_LOG/osa.script"
[ "${STUB_OSA_FAIL:-}" = 1 ] && exit 1
n=$(wc -l < "$TMP_LOG/osa.calls"); [ $n -le "${STUB_OSA_FAIL_N:-0}" ] && exit 1   # the first N calls fail
v=opened; [ "$2" = reload ] && v=reloaded
# STUB_RAISE_THROWS: the tab is made, then raising it throws. Only an `on error` that returns
# `<verb> unraised` still answers; uncaught, osascript prints nothing and exits 1.
if [ "$2" != list ] && [ "${STUB_RAISE_THROWS:-}" = 1 ]; then
  printf '%s\n' "$s" | grep -qF "return \"$v unraised\"" && { echo "$v unraised"; exit 0; }
  exit 1
fi
case "$2" in
  list) printf '%s' "${STUB_ROWS:-}" ;;
  *) echo "${STUB_ACT_OUT:-$v}" ;;
esac
S
cat > "$STUBS/pgrep" <<'S'
#!/bin/sh
[ "${STUB_RUNNING:-1}" = 1 ]
S
cat > "$STUBS/sleep" <<'S'
#!/bin/sh
echo "$@" >> "$TMP_LOG/sleep.args"
S
cat > "$STUBS/uname" <<'S'
#!/bin/sh
echo Darwin
S
cat > "$STUBS/opener" <<'S'
#!/bin/sh
echo "$@" >> "$TMP_LOG/opener.args"; [ "${STUB_OPEN_FAIL:-}" = 1 ] && exit 1; exit 0
S
cat > "$STUBS/open" <<'S'
#!/bin/sh
echo "$@" >> "$TMP_LOG/open.args"; [ "${STUB_OPEN_NA_FAIL:-}" = 1 ] && exit 1; exit 0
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
  OUT="$(env HOME="$TMP/home" TMP_LOG="$TMP/log" PATH="$STUBS:$PATH" AIDEX_OPEN="$STUBS/opener" AIDEX_OSA_RETRY_DELAY=0 "$@" 2>&1)"; RC=$?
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
[ "$RC" = 0 ] && [ "$OUT" = "opened $REAL" ] && opener_ran && [ "$(cat "$TMP/log/osa.calls")" = "- list" ] \
  && ok "osascript fails, no profile: fallback after one list call" || bad "osa fail: rc=$RC out=$OUT calls=$(cat "$TMP/log/osa.calls")"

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

# --- Edge profile routing: config + a fake Edge user-data dir with synthetic SNSS files ---
# Rows are `window id|tab|URL`; window 101 is in profile P1, 202 and 404 in P2.
CFG="$TMP/cfg"; EDGEDATA="$TMP/edge"; PDIR="$(dirname "$REAL")"
# snss <file> <spec>...: spec `14:<id>` = window bounds command, `0:<id>` = tab->window command,
# `trunc` = a command cut off mid-payload (claims 17 bytes, 10 present; its id is 303).
snss() {
  python3 - "$@" <<'PY'
import struct, sys
f, specs = sys.argv[1], sys.argv[2:]
b = b"SNSS" + struct.pack("<i", 3)
for sp in specs:
    if sp == "trunc":
        b += struct.pack("<HB", 17, 14) + struct.pack("<i", 303) + b"\0" * 5
        continue
    c, w = sp.split(":")
    if c == "14": b += struct.pack("<HB", 17, 14) + struct.pack("<i", int(w)) + b"\0" * 12
    else:         b += struct.pack("<HB", 9, 0) + struct.pack("<ii", int(w), 5)
open(f, "wb").write(b)
PY
}
mkprofiles() { # $1 = nop2win: P2 has no session file; else P2 gets the specs in "$@"
  local nop2=${1:-}; shift
  rm -rf "$EDGEDATA"; mkdir -p "$EDGEDATA/P1/Sessions" "$EDGEDATA/P2/Sessions"
  snss "$EDGEDATA/P1/Sessions/Session_1" 14:101 0:101
  [ "$nop2" = nop2win ] && return
  [ $# -eq 0 ] && set -- 14:202 0:202 14:404
  snss "$EDGEDATA/P2/Sessions/Session_1" "$@"
}
mkcfg() { rm -rf "$CFG"; mkdir -p "$CFG/aidex"; printf '%b' "$1" > "$CFG/aidex/open-page-profiles.tsv"; }
prun() { run $EDGE CLAUDE_CONFIG_DIR="$CFG" AIDEX_EDGE_USER_DATA="$EDGEDATA" "$@"; }
osa_calls() { tr '\n' ';' < "$TMP/log/osa.calls"; }
open_na() { cat "$TMP/log/open.args" 2>/dev/null; }
NA_P2="-na Microsoft Edge --args --profile-directory=P2 $URL"
ROWS_P1="101|1|$URL"$'\n'
ROWS_P2="202|1|$URL"$'\n'
LIST_ONLY="- list;"
# not_opened: exit 3, the profile-protecting message, no plain opener (a chosen profile is never dropped).
not_opened() {
  [ "$RC" = 3 ] && [[ "$OUT" == "open-page.sh: "*"; $REAL was not opened, so it cannot land in another profile (P2). Try again in a moment." ]] && ! opener_ran
}

mkprofiles; mkcfg ""
prun STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
[ "$OUT" = "reloaded $REAL" ] && [ "$(osa_calls)" = "$LIST_ONLY- reload 101 1;" ] && ok "profiles: empty config is today's behaviour" || bad "empty cfg: $OUT $(osa_calls)"
rm -rf "$CFG"
prun STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
[ "$OUT" = "reloaded $REAL" ] && [ "$(osa_calls)" = "$LIST_ONLY- reload 101 1;" ] && ok "profiles: no config file is today's behaviour" || bad "no cfg: $OUT"

mkcfg "# comment\n$PDIR\tP2\n/elsewhere\tP1\n"
prun STUB_ROWS="$ROWS_P1"$'202|1|x\n' bash "$SCRIPT" "$PAGE"
[ "$OUT" = "opened $REAL" ] && [ "$(osa_calls)" = "$LIST_ONLY- addto 202 $URL;" ] && ok "profiles: a P1 tab showing the page is not reloaded; new tab goes to the P2 window (one list call, no winids)" || bad "P1 tab: $OUT $(osa_calls)"
prun STUB_ROWS="$ROWS_P2" bash "$SCRIPT" "$PAGE"
[ "$OUT" = "reloaded $REAL" ] && [ "$(osa_calls)" = "$LIST_ONLY- reload 202 1;" ] && ok "profiles: a P2 tab showing the page is reloaded by window id" || bad "P2 tab: $OUT $(osa_calls)"
prun STUB_ROWS="999|1|$URL"$'\n' bash "$SCRIPT" "$PAGE"
[ "$OUT" = "opened $REAL (new window, profile P2)" ] && [ "$(open_na)" = "$NA_P2" ] && ok "profiles: a window that maps to nothing is never a match nor a target" || bad "unmapped: $OUT $(osa_calls)"
prun STUB_ROWS=$'101|1|x\n999|1|x\n404|1|x\n202|1|x\n' bash "$SCRIPT" "$PAGE"
[ "$(osa_calls)" = "$LIST_ONLY- addto 404 $URL;" ] && ok "profiles: the front-most mapped window gets the tab" || bad "front: $(osa_calls)"

mkprofiles nop2win
prun STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "opened $REAL (new window, profile P2)" ] && ! grep -q addto "$TMP/log/osa.calls" && ! opener_ran && [ "$(open_na)" = "$NA_P2" ] \
  && ok "profiles: no P2 window: open -na with --profile-directory" || bad "no window: $OUT / $(open_na)"
prun STUB_OPEN_NA_FAIL=1 STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
not_opened && [[ "$OUT" == "open-page.sh: Edge did not open a new window;"* ]] && [ "$(open_na)" = "$NA_P2" ] && ok "profiles: open -na fails with Edge running: exit 3, no plain opener" || bad "na fail: rc=$RC $OUT"

mkprofiles
prun STUB_RUNNING=0 bash "$SCRIPT" "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "opened $REAL (new window, profile P2)" ] && [ "$(open_na)" = "$NA_P2" ] && ! opener_ran \
  && ok "profiles: Edge not running with a mapped page: open -na with the profile, plain opener not run" || bad "not running: rc=$RC $OUT / $(open_na)"
prun STUB_RUNNING=0 STUB_OPEN_NA_FAIL=1 bash "$SCRIPT" "$PAGE"
not_opened && [ "$(open_na)" = "$NA_P2" ] && ok "profiles: Edge not running and open -na fails: exit 3, no plain opener" || bad "not running na fail: rc=$RC $OUT"

# BL-998: Edge running but not answering AppleScript (busy). A second instance started with
# `open -n` on the same user-data dir got the running Edge SIGKILLed (2026-12-12, twice).
# With a chosen profile the plain opener is never the way out either (it lands in the
# last-active profile): the list is tried three times, then exit 3 with nothing opened.
no_second_edge() { # $1 label, $2 the reason the message must start with
  not_opened && [[ "$OUT" == "open-page.sh: $2"* ]] && ! [ -s "$TMP/log/open.args" ] \
    && ok "profiles: Edge running, $1: exit 3, no plain opener, no second Edge instance" || bad "BL-998 $1: rc=$RC out=$OUT open: $(open_na)"
}
prun STUB_OSA_FAIL=1 bash "$SCRIPT" "$PAGE";                                      no_second_edge "list fails" "Edge is not answering AppleScript (busy, or Automation permission missing for this terminal);"
[ "$OUT" = "open-page.sh: Edge is not answering AppleScript (busy, or Automation permission missing for this terminal); $REAL was not opened, so it cannot land in another profile (P2). Try again in a moment." ] \
  && [ "$(osa_calls)" = "$LIST_ONLY$LIST_ONLY$LIST_ONLY" ] && [ "$(tr '\n' ' ' < "$TMP/log/sleep.args")" = "0 0 " ] \
  && ok "profiles: list fails: three tries AIDEX_OSA_RETRY_DELAY apart, then the not-answering message" || bad "list x3: $OUT / $(osa_calls) / sleeps: $(cat "$TMP/log/sleep.args" 2>/dev/null)"
prun STUB_OSA_FAIL_N=2 STUB_ROWS="$ROWS_P2" bash "$SCRIPT" "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "reloaded $REAL" ] && [ "$(osa_calls)" = "$LIST_ONLY$LIST_ONLY$LIST_ONLY- reload 202 1;" ] \
  && ok "profiles: list fails twice, the third try answers: reloaded in P2" || bad "retry: rc=$RC $OUT / $(osa_calls)"
prun STUB_ROWS="$ROWS_P2" STUB_ACT_OUT=" " bash "$SCRIPT" "$PAGE";                no_second_edge "reload returns nothing" "Edge did not confirm the tab"
prun STUB_ROWS=$'101|1|x\n202|1|x\n' STUB_ACT_OUT=garbage bash "$SCRIPT" "$PAGE"; no_second_edge "addto returns garbage" "Edge did not confirm the tab"

# The window mapping fails (Edge rotates Session_* files: one vanishes between glob and
# getmtime): the profile has no known window, so a new P2 window; never a P1 tab, never the front one.
ln -s "$EDGEDATA/P2/Sessions/gone" "$EDGEDATA/P2/Sessions/Session_2"
prun STUB_ROWS="$ROWS_P1"$'202|1|x\n' bash "$SCRIPT" "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "opened $REAL (new window, profile P2)" ] && [ "$(osa_calls)" = "$LIST_ONLY" ] && [ "$(open_na)" = "$NA_P2" ] && ! opener_ran \
  && ok "profiles: the window mapping fails: a new P2 window, never a P1 tab nor the front window" || bad "mapping fails: rc=$RC $OUT / $(osa_calls) / $(open_na)"
rm "$EDGEDATA/P2/Sessions/Session_2"

mkprofiles 14:202 14:101
prun STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
[ "$OUT" = "opened $REAL (new window, profile P2)" ] && ok "profiles: a window id claimed by two profiles is unmapped" || bad "ambiguous: $OUT"

# SNSS parser: boundary and command-0 branch
mkprofiles x 14:202 0:303
prun STUB_ROWS=$'101|1|x\n303|1|x\n' bash "$SCRIPT" "$PAGE"
[ "$(osa_calls)" = "$LIST_ONLY- addto 303 $URL;" ] && ok "profiles: a window known only from the last command (cmd 0) is mapped" || bad "cmd0 last: $(osa_calls)"
mkprofiles x 14:202 trunc
prun STUB_ROWS=$'303|1|x\n202|1|x\n' bash "$SCRIPT" "$PAGE"
[ "$(osa_calls)" = "$LIST_ONLY- addto 202 $URL;" ] && ok "profiles: a command cut off mid-payload is ignored, earlier ids still map" || bad "truncated: $(osa_calls)"
mkprofiles x
: > "$EDGEDATA/P2/Sessions/Session_1"
prun STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
[ "$OUT" = "opened $REAL (new window, profile P2)" ] && ok "profiles: empty session file: no windows" || bad "empty file: $OUT"
printf 'SNSS\003\0\0\0' > "$EDGEDATA/P2/Sessions/Session_1"
prun STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
[ "$OUT" = "opened $REAL (new window, profile P2)" ] && ok "profiles: header-only session file: no windows" || bad "header only: $OUT"
printf 'garbage' > "$EDGEDATA/P2/Sessions/Session_1"
prun STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
[ "$OUT" = "opened $REAL (new window, profile P2)" ] && ok "profiles: corrupt session file: no windows" || bad "corrupt: $OUT"

# profile spelling: only an exact directory entry counts (a trailing slash is stripped)
mkprofiles
mkcfg "$PDIR\tP2/\n"
prun STUB_ROWS="$ROWS_P1"$'202|1|x\n' bash "$SCRIPT" "$PAGE"
[ "$(osa_calls)" = "$LIST_ONLY- addto 202 $URL;" ] && ok "profiles: 'P2/' is read as P2" || bad "P2/: $(osa_calls)"
for spelling in p2 ./P2 'P1/../P2' NoSuchProfile; do
  mkcfg "$PDIR\t$spelling\n"
  prun STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
  [ "$OUT" = "reloaded $REAL" ] && [ "$(osa_calls)" = "$LIST_ONLY- reload 101 1;" ] && ! [ -s "$TMP/log/open.args" ] \
    && ok "profiles: invalid profile '$spelling' is ignored: today's behaviour" || bad "spelling $spelling: $OUT $(osa_calls)"
done
mkcfg "$PDIR\tP2\n"
prun AIDEX_EDGE_USER_DATA="$TMP/nowhere" STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "reloaded $REAL" ] && [ "$(osa_calls)" = "$LIST_ONLY- reload 101 1;" ] \
  && ok "profiles: user-data dir missing: today's behaviour" || bad "no user-data: $OUT $(osa_calls)"

mkcfg "$(dirname "$PDIR")\tP1\n$PDIR\tP2\n"
prun STUB_ROWS="" bash "$SCRIPT" "$PAGE"
[ "$(osa_calls)" = "$LIST_ONLY" ] && [ "$(open_na)" = "$NA_P2" ] && ok "profiles: longest prefix wins" || bad "longest: $(osa_calls) $(open_na)"
mkcfg "$PDIR\tP2\n$(dirname "$PDIR")\tP1\n"
prun STUB_ROWS="" bash "$SCRIPT" "$PAGE"
[ "$(open_na)" = "$NA_P2" ] && ok "profiles: longest prefix wins in either line order" || bad "longest rev: $(open_na)"
mkcfg "${PDIR%?}\tP2\n"
prun STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
[ "$OUT" = "reloaded $REAL" ] && ok "profiles: a prefix cuts at path components" || bad "component: $OUT"
mkcfg "/\tP1\n"
prun STUB_ROWS="$ROWS_P2"$'101|1|x\n' bash "$SCRIPT" "$PAGE"
[ "$(osa_calls)" = "$LIST_ONLY- addto 101 $URL;" ] && ok "profiles: a '/' catch-all line sends every page to its profile" || bad "catch-all: $(osa_calls)"
mkcfg "$PDIR\tP2\n"
run com.google.chrome CLAUDE_CONFIG_DIR="$CFG" AIDEX_EDGE_USER_DATA="$EDGEDATA" STUB_ROWS="$ROWS_P1" bash "$SCRIPT" "$PAGE"
[ "$OUT" = "reloaded $REAL" ] && [ "$(osa_calls)" = "$LIST_ONLY- reload 101 1;" ] && ! [ -s "$TMP/log/open.args" ] && ok "profiles: Chrome ignores the mapping, silently" || bad "chrome map: $OUT $(osa_calls)"

# --- a web link (http/https): the browser URL is the argument as given; only the `/` catch-all
# line picks its profile, so each account's catch-all sends its links to its own Edge profile ---
WEB="https://example.com/a?b=1"
mkprofiles; mkcfg "$PDIR\tP2\n/\tP1\n"
prun STUB_ROWS="202|1|$WEB"$'\n'"101|1|$WEB#top"$'\n' bash "$SCRIPT" "$WEB"
[ "$RC" = 0 ] && [ "$OUT" = "reloaded $WEB" ] && [ "$(osa_calls)" = "$LIST_ONLY- reload 101 1;" ] \
  && ok "url: the catch-all profile's tab showing the link is reloaded; a path-prefix line never matches a URL" || bad "url reload: rc=$RC $OUT / $(osa_calls)"
prun STUB_ROWS=$'202|1|x\n101|1|y\n' bash "$SCRIPT" "$WEB"
[ "$RC" = 0 ] && [ "$OUT" = "opened $WEB" ] && [ "$(osa_calls)" = "$LIST_ONLY- addto 101 $WEB;" ] \
  && ok "url: no tab shows it: a new tab in the catch-all profile's window" || bad "url addto: rc=$RC $OUT / $(osa_calls)"
prun STUB_OSA_FAIL=1 bash "$SCRIPT" "$WEB"
[ "$RC" = 3 ] && [ "$OUT" = "open-page.sh: Edge is not answering AppleScript (busy, or Automation permission missing for this terminal); $WEB was not opened, so it cannot land in another profile (P1). Try again in a moment." ] && ! opener_ran \
  && ok "url: Edge not answering: exit 3 naming the link" || bad "url not answering: rc=$RC $OUT"
mkcfg "$PDIR\tP2\n"
prun STUB_ROWS=$'202|1|x\n' bash "$SCRIPT" "$WEB"
[ "$RC" = 0 ] && [ "$OUT" = "opened $WEB" ] && [ "$(osa_calls)" = "$LIST_ONLY- add $WEB;" ] \
  && ok "url: no catch-all line: no profile, the front-window tab as before" || bad "url no catch-all: rc=$RC $OUT / $(osa_calls)"
mkcfg "/\tP2\n"
prun STUB_RUNNING=0 bash "$SCRIPT" "$WEB"
[ "$RC" = 0 ] && [ "$OUT" = "opened $WEB (new window, profile P2)" ] && [ "$(open_na)" = "-na Microsoft Edge --args --profile-directory=P2 $WEB" ] && ! opener_ran \
  && ok "url: Edge not running: open -na with the catch-all profile" || bad "url not running: rc=$RC $OUT / $(open_na)"
prun STUB_RUNNING=0 bash "$SCRIPT" HTTPS://EXAMPLE.COM/x
[ "$(open_na)" = "-na Microsoft Edge --args --profile-directory=P2 HTTPS://EXAMPLE.COM/x" ] && ok "url: an upper-case scheme is a URL for the catch-all too" || bad "url upper: $OUT / $(open_na)"
for u in http://example.com/ HTTPS://EXAMPLE.COM/x; do
  run com.apple.safari bash "$SCRIPT" "$u"
  [ "$RC" = 0 ] && [ "$OUT" = "opened $u" ] && [ "$(cat "$TMP/log/opener.args")" = "$u" ] \
    && ok "url: '$u' goes to the plain opener as given (other browser)" || bad "url $u: rc=$RC $OUT"
done
for u in linear://issue/1 mailto:a@b.c httpx://example.com https:/x; do
  run $EDGE bash "$SCRIPT" "$u"
  [ "$RC" = 2 ] && ! osa_ran && ! opener_ran && ok "url: '$u' is a usage error" || bad "scheme $u: rc=$RC $OUT"
done

# A URL never takes the archive fallback, even when a relative `https:/<host>/reports/_archive/`
# copy exists under the cwd: the link is opened as given.
mkdir -p "$TMP/cwd/https:/example.com/reports/_archive" && echo '<p>a</p>' > "$TMP/cwd/https:/example.com/reports/_archive/r.html"
run com.apple.safari bash -c 'cd "$1" && bash "$2" https://example.com/reports/r.html' _ "$TMP/cwd" "$SCRIPT"
[ "$RC" = 0 ] && [ "$OUT" = "opened https://example.com/reports/r.html" ] && [ "$(cat "$TMP/log/opener.args")" = "https://example.com/reports/r.html" ] \
  && ok "url: no archive fallback for a link" || bad "url archive: rc=$RC $OUT"

# --- link mode (--activate): a link a person clicked in an app. The tab it reloads or adds is
# selected, its window raised and Edge activated; the default (artifact reloads) moves nothing.
# The AppleScript text is the only place a stub can see the difference, so the rows read it.
script_has()  { grep -qF -- "$1" "$TMP/log/osa.script"; }
RAISE="set index of w to 1"
mkprofiles; mkcfg "/\tP1\n"
prun STUB_ROWS=$'202|1|x\n101|1|y\n' bash "$SCRIPT" "$WEB"
script_has "set active tab index of w to prev" && ! script_has "activate" && ! script_has "$RAISE" \
  && ok "link mode: the default add restores the previous tab, raises nothing" || bad "default addto: $(cat "$TMP/log/osa.script")"
prun STUB_ROWS=$'202|1|x\n101|1|y\n' bash "$SCRIPT" --activate "$WEB"
[ "$RC" = 0 ] && [ "$OUT" = "opened $WEB" ] && [ "$(osa_calls)" = "$LIST_ONLY- addto 101 $WEB;" ] \
  && ok "link mode: a new tab in the routed profile's window" || bad "activate addto: rc=$RC $OUT / $(osa_calls)"
script_has "set active tab index of w to (count of tabs of w)" && ! script_has "set active tab index of w to prev" \
  && script_has "$RAISE" && script_has "  activate" \
  && ok "link mode: the added tab is selected, its window raised, Edge activated" || bad "activate addto script: $(cat "$TMP/log/osa.script")"
prun STUB_ROWS="202|1|$WEB"$'\n'"101|3|$WEB"$'\n' bash "$SCRIPT" --activate "$WEB"
[ "$RC" = 0 ] && [ "$OUT" = "reloaded $WEB" ] && [ "$(osa_calls)" = "$LIST_ONLY- reload 101 3;" ] \
  && script_has "set active tab index of w to (item 3 of argv as integer)" && script_has "$RAISE" && script_has "  activate" \
  && ok "link mode: the reloaded tab of the routed profile is selected and raised" || bad "activate reload: rc=$RC $OUT / $(osa_calls)"
run $EDGE STUB_ROWS="" bash "$SCRIPT" --activate "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "opened $REAL" ] && [ "$(osa_calls)" = "$LIST_ONLY- add $URL;" ] && script_has "$RAISE" && script_has "  activate" \
  && ok "link mode, no profile: the front-window tab is selected and raised" || bad "activate add: rc=$RC $OUT / $(osa_calls)"
run com.apple.safari bash "$SCRIPT" --activate "$WEB"
[ "$RC" = 0 ] && [ "$(cat "$TMP/log/opener.args")" = "$WEB" ] && ok "link mode, other browser: the opener gets the link, not the flag" || bad "activate safari: $(cat "$TMP/log/opener.args" 2>/dev/null)"
prun STUB_OSA_FAIL=1 bash "$SCRIPT" --activate "$WEB"
[ "$RC" = 3 ] && [ "$OUT" = "open-page.sh: Edge is not answering AppleScript (busy, or Automation permission missing for the calling app); $WEB was not opened, so it cannot land in another profile (P1). Try again in a moment." ] \
  && ok "link mode: Edge not answering names the calling app, not the terminal" || bad "activate not answering: rc=$RC $OUT"
# BL-1008: the tab is made, then selecting or raising it throws. Exit 3 told the caller nothing
# opened and it opened the link again (a duplicate tab); without a profile the plain opener did.
# Made but not raised is exit 0 with its own line; exit 3 keeps meaning no tab was made.
mkcfg "/\tP1\n"
prun STUB_RAISE_THROWS=1 STUB_ROWS=$'202|1|x\n101|1|y\n' bash "$SCRIPT" --activate "$WEB"
[ "$RC" = 0 ] && [ "$OUT" = "opened $WEB (opened but not raised)" ] && [ "$(osa_calls)" = "$LIST_ONLY- addto 101 $WEB;" ] && ! opener_ran && ! [ -s "$TMP/log/open.args" ] \
  && ok "link mode: new tab made, raise throws: exit 0, opened but not raised, nothing opened twice" || bad "unraised addto: rc=$RC $OUT / $(osa_calls)"
# Every selecting/raising statement of every branch sits inside a try (before its `on error`).
unprotected="$(awk '/^ *try$/ {t=1} /^ *on error/ || /^ *end try/ {t=0}
  !t && (/set index of w to 1/ || /^ *activate$/ || /set active tab index of w to \(/)' "$TMP/log/osa.script")"
[ -z "$unprotected" ] && ok "link mode: every raise step is inside a try" || bad "raise outside a try: $unprotected"
prun STUB_RAISE_THROWS=1 STUB_ROWS="101|3|$WEB"$'\n' bash "$SCRIPT" --activate "$WEB"
[ "$RC" = 0 ] && [ "$OUT" = "reloaded $WEB (opened but not raised)" ] && [ "$(osa_calls)" = "$LIST_ONLY- reload 101 3;" ] \
  && ok "link mode: tab reloaded, raise throws: exit 0, opened but not raised" || bad "unraised reload: rc=$RC $OUT"
run $EDGE STUB_RAISE_THROWS=1 STUB_ROWS="" bash "$SCRIPT" --activate "$PAGE"
[ "$RC" = 0 ] && [ "$OUT" = "opened $REAL (opened but not raised)" ] && ! opener_ran \
  && ok "link mode, no profile: raise throws: no second open by the plain opener" || bad "unraised no profile: rc=$RC $OUT"
# A Python warning on stderr never precedes the line callers parse (every python3 call warns here).
mkdir -p "$TMP/pywarn"; echo 'import warnings; warnings.warn("fixture warning")' > "$TMP/pywarn/sitecustomize.py"
[ -n "$(PYTHONPATH="$TMP/pywarn" python3 -c pass 2>&1)" ] || bad "fixture: sitecustomize emits no warning"
mkcfg "$PDIR\tP2\n"
prun PYTHONPATH="$TMP/pywarn" STUB_ROWS="$ROWS_P2" STUB_ACT_OUT=garbage bash "$SCRIPT" "$PAGE"
[ "$RC" = 3 ] && [ "$OUT" = "open-page.sh: Edge did not confirm the tab (answered 'garbage'); $REAL was not opened, so it cannot land in another profile (P2). Try again in a moment." ] \
  && ok "a Python warning never precedes the not-opened line" || bad "python warning leaks: rc=$RC out=$OUT"
for args in "--activate" "--activate $WEB extra" "$WEB --activate" "--focus $WEB"; do
  # shellcheck disable=SC2086
  run $EDGE bash "$SCRIPT" $args
  [ "$RC" = 2 ] && ! osa_ran && ! opener_ran && ok "link mode: '$args' is a usage error" || bad "activate usage '$args': rc=$RC $OUT"
done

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

# --- a page archived with its work (BL-993): the old reports/ path falls back to reports/_archive/ ---
mkdir -p "$TMP/p/reports/_archive" "$TMP/p/other/_archive"
echo '<p>a</p>' > "$TMP/p/reports/_archive/gone.html"; echo '<p>b</p>' > "$TMP/p/other/_archive/gone.html"
echo '<p>c</p>' > "$TMP/p/reports/here.html"; echo '<p>d</p>' > "$TMP/p/reports/_archive/here.html"
ARCH="$(cd "$TMP/p/reports/_archive" && pwd -P)"
run nokey bash "$SCRIPT" "$TMP/p/reports/gone.html"
[ "$RC" = 0 ] && [ "$OUT" = "archived page: using $TMP/p/reports/_archive/gone.html"$'\n'"opened $ARCH/gone.html" ] \
  && ok "missing reports/ page: opens the _archive copy and says so" || bad "archive fallback: rc=$RC out=$OUT"
run nokey bash "$SCRIPT" "$TMP/p/other/gone.html"
[ "$RC" = 1 ] && ok "a missing page outside reports/ stays an error" || bad "non-reports fallback: rc=$RC out=$OUT"
run nokey bash "$SCRIPT" "$TMP/p/reports/here.html"
case "$OUT" in *"archived page"*) bad "existing page was redirected: $OUT";; *) ok "an existing reports/ page is not redirected";; esac
run nokey bash "$SCRIPT" "$TMP/p/reports/nowhere.html"
[ "$RC" = 1 ] && ok "missing in both places stays an error" || bad "missing both: rc=$RC out=$OUT"

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
