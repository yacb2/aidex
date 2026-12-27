#!/usr/bin/env python3
"""check_page.py [--show] <page.html> — is this page open now, and is the tab up to date?

Run it before telling the owner that a page is open (BL-1032). It asks the default browser
(Microsoft Edge or Google Chrome, the choice open-page.sh makes) for its tabs, and never opens,
reloads or closes one. Another browser is not asked: a Chrome that an agent drives may hold the
page where the owner never looks.

  exit 0  open and current: <path> | <where>     the tab loaded the page after its last build
  exit 4  open but old: <path> | <where>         it did not, or the browser recorded no load
  exit 5  not open: <path>
  exit 3  cannot tell: <path>                    the browser did not answer AppleScript, or the
                                                 default one is not Edge or Chrome
  exit 2  usage, or no such file

How "current" is read without permission to run JavaScript in the page: the browser's own
History database (opened read-only) records every load with its time and the id of its tab,
which is the id AppleScript gives. A load at or after the file last changed is current (mtime
or ctime, the later: a `mv` of an older build keeps its old mtime). A click on
a #link and a back/forward step are recorded too but load nothing, so they do not count. The
browser writes the database up to 10 s late, so "old" is only answered after
${AIDEX_CHECK_WAIT:-12} s without a newer load. No recorded load (a tab restored after a
browser restart, a private window) is "old": a reload is harmless, a false "current" is not.

--show also selects the tab inside its window when it is current. It raises no window and
activates no application, and it does nothing when that window is the one the owner is using
(the browser is in front and so is the window): his keys would land in another page.
"""
import datetime, glob, os, plistlib, sqlite3, subprocess, sys, time, urllib.parse

SUPPORT = os.path.expanduser("~/Library/Application Support")
BROWSERS = {   # bundle id -> application name, user-data dir
    "com.microsoft.edgemac": ("Microsoft Edge", os.environ.get("AIDEX_EDGE_USER_DATA")
                              or os.path.join(SUPPORT, "Microsoft Edge")),
    "com.google.chrome": ("Google Chrome", os.path.join(SUPPORT, "Google/Chrome")),
}
RELOAD, FORWARD_BACK = 8, 0x01000000   # Chromium page transitions: core type, qualifier

# One line per tab, tab-separated; the window's title goes last because it is free text. Every
# property is asked once per window: under load each question to the browser can take 0.5 s.
LIST = '''tell application "%s"
  set out to ""
  set wi to 0
  repeat with w in windows
    set wi to wi + 1
    set ids to id of tabs of w
    set urls to URL of tabs of w
    set ttl to title of active tab of w
    set head to (wi as text) & tab & (minimized of w) & tab & (active tab index of w) & tab & (count of ids)
    repeat with i from 1 to count of ids
      set out to out & head & tab & i & tab & (item i of ids) & tab & (item i of urls) & tab & ttl & linefeed
    end repeat
  end repeat
  return out
end tell'''.replace("& tab &", "& (character id 9) &")

SHOW = '''on run argv
  tell application "%s"
    set wi to 0
    repeat with w in windows
      set wi to wi + 1
      set ids to id of tabs of w
      repeat with i from 1 to count of ids
        if ((item i of ids) as text) is (item 1 of argv) then
          if (active tab index of w) is i then return "selected"
          if frontmost and wi is 1 then return "in use"
          set active tab index of w to i
          return "selected"
        end if
      end repeat
    end repeat
  end tell
end run'''


def osa(script, *args):
    """The script's output, or None when the browser did not answer."""
    try:
        r = subprocess.run(["osascript", "-", *args], input=script, capture_output=True, text=True, timeout=20)
    except subprocess.TimeoutExpired:
        return None
    return r.stdout.rstrip("\n") if r.returncode == 0 else None


def default_browser():
    """(application name, user-data dir) of the default browser, None when it is another one."""
    try:
        with open(os.path.expanduser("~/Library/Preferences/com.apple.LaunchServices/"
                                     "com.apple.launchservices.secure.plist"), "rb") as fh:
            handlers = plistlib.load(fh).get("LSHandlers", [])
    except (OSError, plistlib.InvalidFileException):
        return None
    for h in handlers:
        if h.get("LSHandlerURLScheme") in ("http", "https"):
            return BROWSERS.get(h.get("LSHandlerRoleAll", "").lower())
    return None


def tabs(app, path):
    """The tabs showing the page, None when the browser did not answer."""
    if subprocess.run(["pgrep", "-x", app], capture_output=True).returncode:
        return []
    out = osa(LIST % app)
    if out is None:
        return None
    found = []
    for row in out.split("\n"):
        f = row.split("\t", 7)
        base = f[6].partition("#")[0] if len(f) == 8 else ""
        # Decoded, because a browser may leave `(` or `,` as typed where quote() escapes it.
        if base.startswith("file://") and urllib.parse.unquote(base) == "file://" + path:
            found.append({"url": base, "window": int(f[0]), "minimized": f[1] == "true", "active": f[2] == f[4],
                          "count": f[3], "index": f[4], "id": f[5], "title": f[7]})
    return found


def loaded(data, tab):
    """Unix time of the last real load of the page in this tab, 0 when none is recorded."""
    url = tab["url"]
    last = 0
    for db in glob.glob(os.path.join(glob.escape(data), "*", "History")):
        try:
            con = sqlite3.connect("file:%s?immutable=1" % urllib.parse.quote(db), uri=True)
            try:
                rows = con.execute(
                    "select v.visit_time, v.transition, u.url from urls u join visits v on v.url = u.id "
                    "join context_annotations c on c.visit_id = v.id "
                    "where (u.url = ? or (u.url >= ? and u.url < ?)) and c.tab_id = ?",
                    (url, url + "#", url + "$", int(tab["id"]))).fetchall()
            finally:
                con.close()
        except sqlite3.Error:   # read while the browser was writing it: the next try reads it again
            continue
        for when, transition, visited in rows:
            if not transition & FORWARD_BACK and (transition & 0xFF == RELOAD or visited == url):
                last = max(last, when / 1e6 - 11644473600)   # microseconds since 1601
    return last


def where(app, tab, shown):
    window = "front window" if tab["window"] == 1 else "window %d from the front" % tab["window"]
    if tab["minimized"]:
        window += ", minimized"
    if shown == "selected" or tab["active"]:
        state = "the tab is selected"
    else:
        title = tab["title"]
        state = 'the window shows "%s"' % (title if len(title) <= 80 else title[:79] + "…")
        if shown == "in use":
            state += " and is in use, so the tab was not selected"
    return "%s, %s, tab %s of %s; %s" % (app, window, tab["index"], tab["count"], state)


def clock(t):
    return datetime.datetime.fromtimestamp(t).strftime("%Y-%m-%d %H:%M:%S")


def main(argv):
    show = argv[:1] == ["--show"]
    argv = argv[1:] if show else argv
    if len(argv) != 1 or argv[0].startswith("-"):
        print("usage: check_page.py [--show] <page.html>", file=sys.stderr)
        return 2
    path = os.path.realpath(argv[0])
    if not os.path.isfile(path):
        print("check_page.py: no such file: %s" % argv[0], file=sys.stderr)
        return 2
    browser = default_browser()
    if browser is None:
        print("cannot tell: %s | the default browser is not Edge or Chrome" % path)
        return 3
    app, data = browser
    wait = float(os.environ.get("AIDEX_CHECK_WAIT", "12"))
    start = time.monotonic()
    while True:
        built = max(os.stat(path).st_mtime, os.stat(path).st_ctime)
        found = tabs(app, path)
        for tab in found or []:
            tab["loaded"] = loaded(data, tab)
        (found or []).sort(key=lambda t: -t["loaded"])
        if found and found[0]["loaded"] >= built:
            break
        # A tab just opened needs a moment to be listed; a load, up to 10 s to be recorded.
        if time.monotonic() - start >= (wait if found else min(wait, 2)):
            break
        time.sleep(1)

    if found is None:
        print("cannot tell: %s | %s did not answer; try again in a moment" % (path, app))
        return 3
    if not found:
        print("not open: %s | no tab of %s shows it. Open it with open-page.sh, then check again" % (path, app))
        return 5
    best = found[0]
    if best["loaded"] >= built:
        shown = osa(SHOW % app, best["id"]) if show else ""
        more = "; %d more tab(s) show this page, maybe an older build" % (len(found) - 1) if len(found) > 1 else ""
        print("open and current: %s | %s%s" % (path, where(app, best, shown), more))
        return 0
    when = "loaded %s" % clock(best["loaded"]) if best["loaded"] else "no load recorded"
    print("open but old: %s | %s; %s, built %s. Reload it with open-page.sh, then check again"
          % (path, where(app, best, ""), when, clock(built)))
    return 4


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
