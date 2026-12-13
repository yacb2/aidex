#!/usr/bin/env python3
"""open_page_profiles.py — Edge profile routing for open-page.sh (stdlib only, read-only).

  choose <abs-path|url>  stdout: the profile directory the config maps this page to, else nothing.
                         Config: ${CLAUDE_CONFIG_DIR:-~/.claude}/aidex/open-page-profiles.tsv, lines
                         `<path prefix><TAB><profile dir>`, `~` expanded, `#` comments; the longest
                         prefix (whole path components) wins. A `/` line is the catch-all, and the
                         only line an http(s) URL matches: each account keeps one in its own config
                         dir, so the account picks the profile of every link and unmapped page.
  windows <profile>      stdin: `window id|tab|URL` rows; stdout: the ids of the windows that belong
                         to that profile, one line per tab row, front to back. A window id found in
                         the newest two Sessions/Session_* files of two profiles is ambiguous: unmapped.
A profile is valid only as an exact entry of the user-data dir (a trailing `/` is stripped).
                         Exit 1 when the sessions cannot be read (the caller: no window of it).
Edge user-data dir: ${AIDEX_EDGE_USER_DATA:-~/Library/Application Support/Microsoft Edge}.
"""
import glob, os, struct, sys


def user_data():
    return os.environ.get("AIDEX_EDGE_USER_DATA") or os.path.expanduser("~/Library/Application Support/Microsoft Edge")


def valid(profile):
    """The stripped profile when it is an exact directory entry of the user-data dir, else ''."""
    profile = profile.rstrip("/")
    root = user_data()
    return profile if profile and profile in os.listdir(root) and os.path.isdir(os.path.join(root, profile)) else ""


def choose(page):
    cfg = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
    best, best_len = "", -1
    try:
        lines = open(os.path.join(cfg, "aidex", "open-page-profiles.tsv"), encoding="utf-8").read().splitlines()
    except OSError:
        return ""
    for line in lines:
        if not line.strip() or line.lstrip().startswith("#") or "\t" not in line:
            continue
        prefix, profile = (s.strip() for s in line.split("\t", 1))
        if not prefix or not profile:
            continue
        prefix = os.path.realpath(os.path.expanduser(prefix)).rstrip("/")
        if page.lower().startswith(("http://", "https://")):
            hit = prefix == ""   # a URL has no path prefix: only the catch-all
        else:
            hit = page == prefix or page.startswith(prefix + "/")
        if hit and len(prefix) > best_len:
            best, best_len = profile, len(prefix)
    return valid(best) if best else ""


def commands(path):
    data = open(path, "rb").read()
    if data[:4] != b"SNSS":
        return
    i = 8
    while i + 3 <= len(data):
        n, = struct.unpack("<H", data[i:i + 2])
        if n < 1 or i + 2 + n > len(data):
            break
        yield data[i + 2], data[i + 3:i + 2 + n]
        i += 2 + n


def window_ids(root, profile):
    """Session window ids: command 14 (SetWindowBounds3) and the window half of command 0 (SetTabWindow)."""
    ids = set()
    files = sorted(glob.glob(os.path.join(root, profile, "Sessions", "Session_*")), key=os.path.getmtime)[-2:]
    for f in files:
        for cmd, pl in commands(f):
            if cmd == 14 and len(pl) >= 4:
                ids.add(struct.unpack("<i", pl[:4])[0])
            elif cmd == 0 and len(pl) >= 8:
                ids.add(struct.unpack("<ii", pl[:8])[0])
    return ids


def windows(profile):
    root = user_data()
    if valid(profile) != profile:
        raise OSError("no such profile")
    others = [os.path.basename(os.path.dirname(p)) for p in glob.glob(os.path.join(root, "*", "Sessions"))]
    others = [o for o in others if o != profile]
    mine = window_ids(root, profile)
    foreign = set().union(*(window_ids(root, o) for o in others)) if others else set()
    for row in sys.stdin:
        wid = row.partition("|")[0].strip()
        if wid.lstrip("-").isdigit() and int(wid) in mine and int(wid) not in foreign:
            print(wid)


if __name__ == "__main__":
    try:
        if sys.argv[1] == "choose":
            print(choose(sys.argv[2]))
        else:
            windows(sys.argv[2])
    except Exception:
        sys.exit(1)
