#!/usr/bin/env bash
# open-page.sh [--activate] <page.html | http(s)://url> — open a page or a web link once, then
# reload that same tab on every later call. A URL is taken as given (no file check, no realpath, no archive
# fallback) and is printed where a page prints its path; any other scheme is a usage error.
#
# macOS, default browser Microsoft Edge or Google Chrome, and running: one AppleScript call
# lists every tab (window id|tab index|URL), open_page_match.py picks the tab showing this page, and a
# second call reloads it (nothing else moves: no raised window, no tab switch). No such tab:
# a new tab goes at the end of the front window and that window's active tab is set back, so
# the tab the owner is reading stays in front. Anything else (other browser, not running,
# osascript refused or failed) and no profile chosen (below): plain `${AIDEX_OPEN:-open} <path>`.
#
# Optional Edge profile routing: ${CLAUDE_CONFIG_DIR:-$HOME/.claude}/aidex/open-page-profiles.tsv,
# lines `<path prefix><TAB><profile directory name>` (`~` expanded, `#` comments), e.g.
#   ~/work/<TAB>Profile 2
# The longest prefix of the page's path picks the profile. A line `/<TAB><dir>` is a catch-all:
# every page no longer prefix matches goes there, and it is the ONLY line a URL matches. Each
# account keeps one catch-all in its own config dir (personal ~/.claude, work CLAUDE_CONFIG_DIR),
# so the account decides the profile. With Edge, tab match, reload and the new tab then use only
# windows of that profile (read from Edge's session files, open_page_profiles.py); none open, or
# the session files unreadable: `open -na "Microsoft Edge" --args --profile-directory=<dir>` and
# `opened <path> (new window, profile <dir>)`. No file, no matching line, another browser:
# the behaviour above, unchanged. A chosen profile is never dropped: no plain opener, no front
# window of another profile. Edge not running: `open -na` with that profile. Edge running but not
# answering AppleScript (busy): the list is tried 3 times (${AIDEX_OSA_RETRY_DELAY:-1} s apart),
# then exit 3, never `open -n`: a second instance on the same user-data dir got the running Edge
# SIGKILLed (BL-998). A reload/new tab that does not confirm, or a failed `open -na`: exit 3 too.
# A profile name must be an exact directory of the user-data dir, else it is ignored.
# Test override: AIDEX_EDGE_USER_DATA.
#
# Link mode, --activate: for a link a person clicked in an app (the app is the caller). Same
# routing, but the tab it reloads or adds is selected, its window raised and Edge (or Chrome)
# activated, and a not-answering Edge names the calling app's Automation permission. Without
# the flag nothing moves (artifact reloads keep the owner where they are reading). A tab made
# or reloaded whose selecting/raising then fails is still a success: `opened <path> (opened but
# not raised)` (or `reloaded ...`), exit 0, so a caller never opens it a second time (BL-1008).
#
# Prints `reloaded <path>` or `opened <path>` on stdout. Exit 0 ok (the tab exists, raised or
# not), 1 no such file or the fallback failed, 2 usage, 3 no tab was made, so it cannot land in
# another profile than the chosen one (stderr says why).
# Test override: AIDEX_OPEN (the fallback opener). The default browser comes from LaunchServices.
set -u

usage() { echo "usage: open-page.sh [--activate] <page.html | http(s)://url>" >&2; exit 2; }
activate=0; [ $# -ge 1 ] && [ "$1" = --activate ] && { activate=1; shift; }
list_only=0; [ "$activate" = 0 ] && [ $# -eq 1 ] && [ "$1" = --list ] && list_only=1   # hidden: the tab list, for the live test
[ $# -eq 1 ] && [ -n "$1" ] || usage
case "$1" in -*) [ "$list_only" = 1 ] || usage ;; esac

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
fallback() { "${AIDEX_OPEN:-open}" "$path" && echo "opened $path"; }

is_url=0
case "$1" in [Hh][Tt][Tt][Pp]://*|[Hh][Tt][Tt][Pp][Ss]://*) is_url=1 ;; esac

# A page archived with its work (reports/ -> reports/_archive/) is still opened by its old path.
if [ "$list_only" = 0 ] && [ "$is_url" = 0 ] && [ ! -e "$1" ]; then
  pdir="$(cd "$(dirname "$1")" 2>/dev/null && pwd)" || pdir=""
  if [ "$(basename "$pdir")" = reports ] && [ -f "$pdir/_archive/$(basename "$1")" ]; then
    echo "archived page: using $pdir/_archive/$(basename "$1")" >&2
    set -- "$pdir/_archive/$(basename "$1")"
  fi
fi

if [ "$is_url" = 1 ]; then
  path="$1" url="$1"
else
  [ "$list_only" = 1 ] || [ -f "$1" ] || {
    [[ "$1" =~ ^[A-Za-z][A-Za-z0-9+.-]*: ]] && usage   # another scheme: not ours
    echo "open-page.sh: no such file: $1" >&2; exit 1; }
  path="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$1" 2>/dev/null)"
  url="file://$(python3 -c 'import sys,urllib.parse as u; print(u.quote(sys.argv[1]))' "$path" 2>/dev/null)"
fi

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
# Default: the window's previous active tab is set back and nothing is raised. --activate:
# the tab is selected, its window put in front of the app's others, then the app activated.
keep="set active tab index of w to prev" pick_new="" pick_hit="" raise=""
if [ "$activate" = 1 ]; then
  keep="" pick_new="set active tab index of w to (count of tabs of w)"
  pick_hit="set active tab index of w to (item 3 of argv as integer)"
  raise="set index of w to 1
      activate"
fi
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
      set w to window id (item 2 of argv as integer)
      tell tab (item 3 of argv as integer) of w to reload
      try
        $pick_hit
        $raise
      on error
        return "reloaded unraised"
      end try
      return "reloaded"
    else if theAction is "addto" then
      set w to window id (item 2 of argv as integer)
      set prev to active tab index of w
      tell w to make new tab at end of tabs with properties {URL:(item 3 of argv)}
      try
        $keep
        $pick_new
        $raise
      on error
        return "opened unraised"
      end try
      return "opened"
    else
      if (count of windows) is 0 then
        make new window
        set w to front window
        set URL of active tab of w to (item 2 of argv)
        try
          $raise
        on error
          return "opened unraised"
        end try
        return "opened"
      end if
      set w to front window
      set prev to active tab index of w
      tell w to make new tab at end of tabs with properties {URL:(item 2 of argv)}
      try
        $keep
        $pick_new
        $raise
      on error
        return "opened unraised"
      end try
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
# A chosen profile is never dropped: rather than the plain opener (last-active profile) or the
# front window of another profile, nothing opens and the session is told why.
not_opened() {
  echo "open-page.sh: $1; $path was not opened, so it cannot land in another profile ($profile). Try again in a moment." >&2
  exit 3
}

running=0; pgrep -x "$app" >/dev/null 2>&1 && running=1
listed=0 tries=1; [ -n "$profile" ] && tries=3
while [ "$running" = 1 ] && [ "$tries" -gt 0 ]; do
  rows="$(osa list)" && { listed=1; break; }
  tries=$((tries - 1))
  [ "$tries" -gt 0 ] && sleep "${AIDEX_OSA_RETRY_DELAY:-1}"
done
if [ "$listed" = 1 ]; then
  mapped="" restricted=0
  if [ -n "$profile" ]; then
    # Unreadable session files (Edge rotates them) map no window: the new-window branch below.
    mapped="$(printf '%s\n' "$rows" | python3 "$HERE/open_page_profiles.py" windows "$profile" 2>/dev/null)"
    mapped="$(printf '%s ' $mapped)"
    restricted=1
    rows="$(printf '%s\n' "$rows" | awk -F'|' -v m=" $mapped" 'index(m, " " $1 " ")')"
  fi
  hit="$(printf '%s\n' "$rows" | python3 "$HERE/open_page_match.py" "$url" 2>/dev/null)"
  result=""
  if [ -n "$hit" ]; then
    # shellcheck disable=SC2086
    result="$(osa reload $hit)"
  elif [ "$restricted" = 0 ]; then
    result="$(osa add "$url")"
  elif [ -n "${mapped// /}" ]; then
    result="$(osa addto "${mapped%% *}" "$url")"
  else
    new_window && exit 0
    not_opened "Edge did not open a new window"
  fi
  case "$result" in
    reloaded|opened) echo "$result $path"; exit 0 ;;
    "reloaded unraised"|"opened unraised") echo "${result% *} $path (opened but not raised)"; exit 0 ;;
  esac
  [ -n "$profile" ] && not_opened "Edge did not confirm the tab (answered '$result')"
fi
if [ -n "$profile" ]; then
  # Never `open -n` beside a running Edge that did not answer: it kills the busy one (BL-998).
  caller="this terminal"; [ "$activate" = 1 ] && caller="the calling app"
  [ "$running" = 1 ] && not_opened "Edge is not answering AppleScript (busy, or Automation permission missing for $caller)"
  new_window && exit 0
  not_opened "Edge did not open a new window"
fi
fallback || exit 1
