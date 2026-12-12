#!/usr/bin/env bash
# open-page.sh <page.html> — open a page once, then reload that same tab on every later call.
#
# macOS, default browser Microsoft Edge or Google Chrome, and running: one AppleScript call
# lists every tab (window id|tab index|URL), open_page_match.py picks the tab showing this page, and a
# second call reloads it (nothing else moves: no raised window, no tab switch). No such tab:
# a new tab goes at the end of the front window and that window's active tab is set back, so
# the tab the owner is reading stays in front. Anything else (other browser, not running,
# osascript refused or failed): plain `${AIDEX_OPEN:-open} <path>`.
#
# Optional Edge profile routing: ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/aidex/open-page-profiles.tsv,
# lines `<path prefix><TAB><profile directory name>` (`~` expanded, `#` comments), e.g.
#   ~/work/<TAB>Profile 2
# The longest prefix of the page's path picks the profile. With Edge, tab match, reload and the new
# tab then use only windows of that profile (read from Edge's session files, open_page_profiles.py);
# none open: `open -na "Microsoft Edge" --args --profile-directory=<dir>` and
# `opened <path> (new window, profile <dir>)`. No file, no matching line, another browser or any
# read failure: the behaviour above, unchanged. A chosen profile with Edge not running also goes
# to `open -na` with that profile, so it never lands in the last-active one. Edge running but not
# answering AppleScript (busy) gets the plain opener, never `open -n`: a second instance on the
# same user-data dir got the running Edge SIGKILLed (BL-998). A profile name must be an exact directory of the user-data dir, else it is ignored.
# A line `/<TAB>Default` is a catch-all: every page no longer prefix matches goes to Default. Test override: AIDEX_EDGE_USER_DATA.
#
# Prints `reloaded <path>` or `opened <path>`. Exit 0 ok, 2 usage, 1 the fallback failed.
# Test override: AIDEX_OPEN (the fallback opener). The default browser comes from LaunchServices.
set -u

list_only=0; [ $# -eq 1 ] && [ "$1" = --list ] && list_only=1   # hidden: the tab list, for the live test
[ $# -eq 1 ] && [ -n "$1" ] || { echo "usage: open-page.sh <page.html>" >&2; exit 2; }

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
fallback() { "${AIDEX_OPEN:-open}" "$path" && echo "opened $path"; }

# A page archived with its work (reports/ -> reports/_archive/) is still opened by its old path.
if [ "$list_only" = 0 ] && [ ! -e "$1" ]; then
  pdir="$(cd "$(dirname "$1")" 2>/dev/null && pwd)" || pdir=""
  if [ "$(basename "$pdir")" = reports ] && [ -f "$pdir/_archive/$(basename "$1")" ]; then
    echo "archived page: using $pdir/_archive/$(basename "$1")" >&2
    set -- "$pdir/_archive/$(basename "$1")"
  fi
fi

[ "$list_only" = 1 ] || [ -f "$1" ] || { echo "open-page.sh: no such file: $1" >&2; exit 1; }
path="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1")"
url="file://$(python3 -c 'import sys,urllib.parse as u; print(u.quote(sys.argv[1]))' "$path")"

[ "$(uname)" = Darwin ] || { fallback || exit 1; exit 0; }

default="$(python3 - <<'PY' 2>/dev/null
import os, plistlib
p = os.path.expanduser("~/Library/Preferences/com.apple.LaunchServices/com.apple.launchservices.secure.plist")
for h in plistlib.load(open(p, "rb")).get("LSHandlers", []):
    if h.get("LSHandlerURLScheme") in ("http", "https"):
        print(h.get("LSHandlerRoleAll", "")); break
PY
)"
case "$default" in
  com.microsoft.edgemac) app="Microsoft Edge" ;;
  com.google.chrome)     app="Google Chrome" ;;
  *) fallback || exit 1; exit 0 ;;
esac

# One script, four modes (argv: mode, then window id / tab index or the URL). Windows are
# addressed by id, so reordering them between calls cannot misdirect a reload or a new tab. The app name is
# written literally so the browser's own dictionary is the one that resolves URL and reload.
osa() {
  osascript - "$@" 2>/dev/null <<APPLESCRIPT
on run argv
  set theAction to item 1 of argv
  tell application "$app"
    if theAction is "list" then
      set out to ""
      repeat with w in windows
        set ti to 0
        repeat with t in tabs of w
          set ti to ti + 1
          set out to out & (id of w) & "|" & ti & "|" & (URL of t) & linefeed
        end repeat
      end repeat
      return out
    else if theAction is "reload" then
      tell tab (item 3 of argv as integer) of window id (item 2 of argv as integer) to reload
      return "reloaded"
    else if theAction is "addto" then
      set w to window id (item 2 of argv as integer)
      set prev to active tab index of w
      tell w to make new tab at end of tabs with properties {URL:(item 3 of argv)}
      set active tab index of w to prev
      return "opened"
    else
      if (count of windows) is 0 then
        make new window
        set URL of active tab of front window to (item 2 of argv)
        return "opened"
      end if
      set w to front window
      set prev to active tab index of w
      tell w to make new tab at end of tabs with properties {URL:(item 2 of argv)}
      set active tab index of w to prev
      return "opened"
    end if
  end tell
end run
APPLESCRIPT
}

if [ "$list_only" = 1 ]; then
  osa list; exit
fi

profile=""
[ "$app" = "Microsoft Edge" ] && profile="$(python3 "$HERE/open_page_profiles.py" choose "$path" 2>/dev/null)"
# A chosen profile gets its own new window (never the last-active profile's).
new_window() {
  open -na "$app" --args "--profile-directory=$profile" "$url" && echo "opened $path (new window, profile $profile)"
}

running=0; pgrep -x "$app" >/dev/null 2>&1 && running=1
if [ "$running" = 1 ] && rows="$(osa list)"; then
  mapped="" restricted=0
  if [ -n "$profile" ] \
     && mapped="$(printf '%s\n' "$rows" | python3 "$HERE/open_page_profiles.py" windows "$profile" 2>/dev/null)"; then
    mapped="$(printf '%s ' $mapped)"   # a pipe into tr would hide the python exit status
    restricted=1
    rows="$(printf '%s\n' "$rows" | awk -F'|' -v m=" $mapped" 'index(m, " " $1 " ")')"
  fi
  hit="$(printf '%s\n' "$rows" | python3 "$HERE/open_page_match.py" "$url")"
  result=""
  if [ -n "$hit" ]; then
    # shellcheck disable=SC2086
    result="$(osa reload $hit)"
  elif [ "$restricted" = 0 ]; then
    result="$(osa add "$url")"
  elif [ -n "${mapped// /}" ]; then
    result="$(osa addto "${mapped%% *}" "$url")"
  elif new_window; then
    exit 0
  fi
  case "$result" in
    reloaded|opened) echo "$result $path"; exit 0 ;;
  esac
fi
# Never `open -n` beside a running Edge that did not answer: it kills the busy one (BL-998).
[ "$running" = 0 ] && [ -n "$profile" ] && new_window && exit 0
fallback || exit 1
