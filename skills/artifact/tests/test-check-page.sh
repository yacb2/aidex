#!/usr/bin/env bash
# test-check-page.sh — scripts/check_page.py: open and current / open but old / not open.
#
# Layer: CLI, the lowest one where the three answers and their exit codes exist. osascript and
# pgrep are stubbed through PATH; the History database is a real SQLite file with the tables the
# script reads. No real browser is touched.
#
# Run with: bash skills/artifact/tests/test-check-page.sh

set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPT="$HERE/../scripts/check_page.py"
PASS=0 FAIL=0
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
STUBS="$TMP/stubs"; DATA="$TMP/edge"; mkdir -p "$STUBS" "$DATA/Default" "$DATA/Profile 2"
PAGE="$TMP/my page.html"; echo '<p>x</p>' > "$PAGE"
URL="file://${PAGE// /%20}"
touch -t 202601011200.00 "$PAGE"      # an old mtime, as a `mv` of an earlier build leaves: ctime decides

cat > "$STUBS/osascript" <<'S'
#!/bin/sh
cat >/dev/null
[ $# -gt 1 ] && { echo "$2" >> "$LOG"; echo "${STUB_SHOW:-selected}"; exit 0; }
[ "${STUB_OSA_FAIL:-}" = 1 ] && exit 1
printf '%s' "${STUB_ROWS:-}"
S
cat > "$STUBS/pgrep" <<'S'
#!/bin/sh
[ "$2" = "${STUB_RUNNING:-Microsoft Edge}" ]
S
chmod +x "$STUBS"/*

browser() { # bundle id of the default browser
  mkdir -p "$TMP/Library/Preferences/com.apple.LaunchServices"
  python3 - "$1" "$TMP/Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist" <<'PY'
import plistlib, sys
plistlib.dump({"LSHandlers": [{"LSHandlerURLScheme": "https", "LSHandlerRoleAll": sys.argv[1]}]}, open(sys.argv[2], "wb"))
PY
}
# db <profile> <visit>... : visit = `seconds since the page last changed|transition|tab id|url`
db() {
  python3 - "$DATA/$1/History" "$PAGE" "${@:2}" <<'PY'
import os, sqlite3, sys
f = sys.argv[1]
st = os.stat(sys.argv[2])
if os.path.exists(f): os.remove(f)
c = sqlite3.connect(f)
c.executescript("create table urls(id integer primary key, url); create table visits(id integer primary key, url, visit_time, transition);"
                "create table context_annotations(visit_id, tab_id);")
for i, v in enumerate(sys.argv[3:], 1):
    t, tr, tab, url = v.split("|")
    when = max(st.st_mtime, st.st_ctime) + float(t)
    c.execute("insert into urls values(?,?)", (i, url))
    c.execute("insert into visits values(?,?,?,?)", (i, i, int((when + 11644473600) * 1e6), int(tr, 0)))
    c.execute("insert into context_annotations values(?,?)", (i, int(tab)))
c.commit()
PY
}
# row <window> <active tab> <index> <tab id> <url> [minimized]
row() { printf '%s\t%s\t%s\t9\t%s\t%s\t%s\tInbox | mail\n' "$1" "${6:-false}" "$2" "$3" "$4" "$5"; }
t() { # label want-rc want-substring want-selected-tab-id env/command...
  local label="$1" want="$2" sub="$3" sel="$4" out rc; shift 4
  : > "$TMP/log"
  out="$(env PATH="$STUBS:$PATH" HOME="$TMP" LOG="$TMP/log" AIDEX_EDGE_USER_DATA="$DATA" AIDEX_CHECK_WAIT=0 "$@" 2>&1)"; rc=$?
  if [ "$rc" = "$want" ] && [[ "$out" == *"$sub"* ]] && [ "$(cat "$TMP/log")" = "$sel" ]; then
    printf '  ok: %s\n' "$label"; PASS=$((PASS + 1))
  else printf '  FAIL: %s: rc=%s selected=%s out=%s\n' "$label" "$rc" "$(cat "$TMP/log")" "$out" >&2; FAIL=$((FAIL + 1)); fi
}
chk() { t "$1" "$2" "$3" "" STUB_ROWS="$ROWS"$'\n' python3 "$SCRIPT" "$PAGE"; }
browser com.microsoft.edgemac

ROWS="$(row 2 1 4 77 "$URL")"
db Default "1|1|77|$URL"
chk "loaded after the build: current" 0 "open and current: $PAGE | Microsoft Edge, window 2 from the front, tab 4 of 9; the window shows \"Inbox | mail\""
db Default "0.001|1|77|$URL"
chk "loaded in the instant of the build: current" 0 "open and current"
db Default "-1|1|77|$URL"
chk "rebuilt since the load: old" 4 "open but old: $PAGE"
db Default "-1|1|77|$URL" "300|8|77|$URL"
chk "reloaded after the rebuild: current" 0 "open and current"
db Default "300|8|77|$URL#sec"
chk "a reload while on a #fragment: current" 0 "open and current"
db Default "-1|1|77|$URL" "300|0|77|$URL#sec"
chk "a click on a #link loads nothing: old" 4 "open but old"
db Default "-1|1|77|$URL" "300|0x01000000|77|$URL"
chk "a back step loads nothing: old" 4 "open but old"
db Default "-1|8|77|$URL" "300|0x01000008|77|$URL"
chk "a back step to a reloaded entry loads nothing: old" 4 "open but old"
db Default "-1|8|77|$URL" "300|0x01000008|77|$URL#sec"
chk "the same on a #fragment: old" 4 "open but old"
db Default "-1|1|77|$URL" "300|1|78|$URL"
chk "another, closed tab loaded the new build: old" 4 "open but old"
db Default "300|1|77|${URL}2"
chk "a load of page.html2 in that tab: no load recorded" 4 "no load recorded"
db Default; db "Profile 2" "300|1|77|$URL"
chk "the load is found in any profile" 0 "open and current"
echo garbage > "$DATA/Profile 2/History"
chk "unreadable history: old, never current" 4 "no load recorded"
rm "$DATA/Profile 2/History"

# The case of 2026-12-27: opened and loaded earlier, the tab is gone since.
db Default "300|1|77|$URL"
ROWS="$(row 1 1 1 5 "file:///other.html")"
chk "opened earlier and gone since: not open" 5 "not open: $PAGE"
ROWS="$(row 1 1 1 77 "${URL}2")"
chk "page.html2 is another page: not open" 5 "not open"
ROWS=""
chk "no tabs at all: not open" 5 "not open"
ROWS="$(row 1 1 1 77 "$URL#sec" true)"
chk "a tab on #sec shows the page; minimized is said" 0 "front window, minimized, tab 1 of 9; the tab is selected"
ROWS="$(row 1 1 2 76 "$URL")"$'\n'"$(row 2 1 3 77 "$URL")"
chk "two tabs: names the current one and mentions the other" 0 "window 2 from the front, tab 3 of 9; the window shows \"Inbox | mail\"; 1 more tab(s)"

PLAIN="$PAGE"; PAGE="$TMP/a (b), c.html"; echo x > "$PAGE"
LIT="file://${PAGE// /%20}"; ROWS="$(row 1 1 1 77 "$LIT")"; db Default "1|1|77|$LIT"
chk "a tab URL with literal ( ) , is the page" 0 "open and current"
PAGE="$PLAIN"

ROWS="$(row 2 1 4 77 "$URL")"$'\n'
db Default "-1|1|77|$URL"
( sleep 1; db Default "1|1|77|$URL" ) &
t "a load the browser records late is waited for: current" 0 "open and current" "" STUB_ROWS="$ROWS" AIDEX_CHECK_WAIT=8 python3 "$SCRIPT" "$PAGE"
wait
t "--show selects the tab by its id" 0 "tab 4 of 9; the tab is selected" 77 STUB_ROWS="$ROWS" python3 "$SCRIPT" --show "$PAGE"
t "--show says when the window is in use" 0 "is in use, so the tab was not selected" 77 STUB_ROWS="$ROWS" STUB_SHOW="in use" python3 "$SCRIPT" --show "$PAGE"
db Default "-1|1|77|$URL"
t "--show selects nothing when old" 4 "open but old" "" STUB_ROWS="$ROWS" python3 "$SCRIPT" --show "$PAGE"

t "browser not running: not open" 5 "not open" "" STUB_RUNNING=none python3 "$SCRIPT" "$PAGE"
t "browser does not answer: cannot tell" 3 "cannot tell" "" STUB_OSA_FAIL=1 python3 "$SCRIPT" "$PAGE"
t "no such file" 2 "no such file" "" python3 "$SCRIPT" "$TMP/gone.html"
t "usage" 2 "usage" "" python3 "$SCRIPT"
browser com.apple.safari
t "another default browser: cannot tell" 3 "not Edge or Chrome" "" STUB_ROWS="$ROWS" python3 "$SCRIPT" "$PAGE"

echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
