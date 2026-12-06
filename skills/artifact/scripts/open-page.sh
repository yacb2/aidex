#!/usr/bin/env bash
# open-page.sh <page.html> — open a page once, then reload that same tab on every later call.
#
# macOS, default browser Microsoft Edge or Google Chrome, and running: one AppleScript call
# lists every tab (window|tab|URL), open_page_match.py picks the tab showing this page, and a
# second call reloads it (nothing else moves: no raised window, no tab switch). No such tab:
# a new tab goes at the end of the front window and that window's active tab is set back, so
# the tab the owner is reading stays in front. Anything else (other browser, not running,
# osascript refused or failed): plain `${AIDEX_OPEN:-open} <path>`.
# Prints `reloaded <path>` or `opened <path>`. Exit 0 ok, 2 usage, 1 the fallback failed.
# Test override: AIDEX_OPEN (the fallback opener). The default browser comes from LaunchServices.
set -u

list_only=0; [ $# -eq 1 ] && [ "$1" = --list ] && list_only=1   # hidden: the tab list, for the live test
[ $# -eq 1 ] && [ -n "$1" ] || { echo "usage: open-page.sh <page.html>" >&2; exit 2; }

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
fallback() { "${AIDEX_OPEN:-open}" "$path" && echo "opened $path"; }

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

# One script, three modes (argv: mode, then window/tab indexes or the URL). The app name is
# written literally so the browser's own dictionary is the one that resolves URL and reload.
osa() {
  osascript - "$@" 2>/dev/null <<APPLESCRIPT
on run argv
  set theAction to item 1 of argv
  tell application "$app"
    if theAction is "list" then
      set out to ""
      set wi to 0
      repeat with w in windows
        set wi to wi + 1
        set ti to 0
        repeat with t in tabs of w
          set ti to ti + 1
          set out to out & wi & "|" & ti & "|" & (URL of t) & linefeed
        end repeat
      end repeat
      return out
    else if theAction is "reload" then
      tell tab (item 3 of argv as integer) of window (item 2 of argv as integer) to reload
      return "reloaded"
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

if pgrep -x "$app" >/dev/null 2>&1 && rows="$(osa list)"; then
  hit="$(printf '%s\n' "$rows" | python3 "$HERE/open_page_match.py" "$url")"
  if [ -n "$hit" ]; then
    # shellcheck disable=SC2086
    result="$(osa reload $hit)"
  else
    result="$(osa add "$url")"
  fi
  case "$result" in
    reloaded|opened) echo "$result $path"; exit 0 ;;
  esac
fi
fallback || exit 1
