#!/usr/bin/env python3
"""open_page_match.py <file-url> — stdin: `window|tab|URL` rows; stdout: `window tab` of the
first tab showing that page, nothing when none does.

The same page is the URL itself or the URL plus `#fragment` (the kit's rail links add `#id`).
`page.html2`, `page.html?x` and another file are different pages.
"""
import sys

target = sys.argv[1]
for row in sys.stdin:
    parts = row.rstrip("\n").split("|", 2)
    if len(parts) == 3 and (parts[2] == target or parts[2].startswith(target + "#")):
        print(parts[0], parts[1])
        break
