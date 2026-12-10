#!/usr/bin/env bash
# test-sweep-cache.sh — the wrap's neighbour sweep does not re-judge a page nobody touched.
# Layer: unit of sweep_directory (the decision is the cache key), driven through the real
# checker with check_file counted. Before the cache, every wrap re-judged every .html
# beside the page (248 pages: 48 s), so builds ran minutes.
set -uo pipefail
SKILL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp -R "$SKILL/scripts" "$TMP/scripts"
exec python3 -I - "$TMP/scripts/dash" "$SKILL/scripts/wrap-report.sh" "$TMP" <<'PY'
import os, subprocess, sys, time, shutil, json
dash, wrap, tmp = sys.argv[1:4]
sys.path.insert(0, dash)
import check_artifact as ca

failures = 0
def ok(m): print(f"ok   — {m}")
def bad(m):
    global failures
    failures += 1
    print(f"FAIL: {m}")

# a kit page (passes) and a drifted one (bare html: fails doctype, charset, ...)
body = os.path.join(tmp, "body.html")
open(body, "w").write('<div class="page"><main class="main"><h1>P</h1><section id="s"><h2>A</h2><p>x</p></section></main></div>\n')
d = os.path.join(tmp, "reports"); os.makedirs(d)
subprocess.run(["bash", wrap, "--title", "P", "--lang", "en", "--in", body, "--out", os.path.join(d, "good.html")],
               capture_output=True, check=True)
good = open(os.path.join(d, "good.html")).read()
for n in ("a", "b", "c"):
    open(os.path.join(d, f"{n}.html"), "w").write(good)
open(os.path.join(d, "bad.html"), "w").write("<html><body>hi</body></html>\n")
excl = {os.path.join(d, "good.html")}
cache = os.path.join(d, ".aidex-artifact-prev", ca.SWEEP_CACHE_NAME)
ctx = os.path.join(tmp, "ctx"); os.makedirs(ctx)
calls = []
real_check = ca.check_file
def counting(p):
    calls.append(os.path.basename(p)); return real_check(p)
ca.check_file = counting
def sweep():
    del calls[:]
    return ca.sweep_directory(d, exclude=excl, context_dir=ctx, project_root=tmp)

first = sweep()
first_calls = sorted(calls)
if first_calls == ["a.html", "b.html", "bad.html", "c.html"] and os.path.isfile(cache): ok("first sweep judges every neighbour and writes the cache")
else: bad(f"first sweep calls={first_calls} cache={os.path.isfile(cache)}")
if any("bad.html" in r for _, r, _ in first[0]) and not any("a.html" in r for _, r, _ in first[0]): ok("the drifted neighbour is reported, a kit page is not")
else: bad(f"unexpected failures {first[0]}")
if "good.html" not in json.dumps(json.load(open(cache))["pages"]): ok("the excluded page is not cached")
else: bad("the excluded page entered the cache")

second = sweep()
if second == first and calls == []: ok("second sweep: same failures, no page re-judged")
else: bad(f"second sweep calls={calls} same={second == first}")

time.sleep(0.01)
open(os.path.join(d, "b.html"), "w").write(good + "\n<!-- touched -->\n")
sweep()
if calls == ["b.html"]: ok("touching one neighbour re-judges only it")
else: bad(f"touch re-judged {calls}")

sweep()
if calls == []: ok("and it is cached again afterwards")
else: bad(f"not re-cached: {calls}")

# a waivers file appearing, then changing, invalidates everything
open(os.path.join(ctx, ".aidex-waivers"), "w").write("artifact-doctype | reports/bad.html | - | x\n")
res = sweep()
if len(calls) == 4: ok("a new waivers file invalidates all")
else: bad(f"waivers add re-judged {calls}")
if not any(c == "doctype" for c, _, _ in res[0]) and res[1] >= 1: ok("waivers still apply on a cached run")
else: bad(f"waiver not applied {res}")
sweep()
os.utime(os.path.join(ctx, ".aidex-waivers"), ns=(1, 1))
sweep()
if len(calls) == 4: ok("a changed waivers stat invalidates all")
else: bad(f"waivers change re-judged {calls}")

# a checker-source change invalidates all (a copy of scripts/ is imported, never the shipped one)
for rel in ("dash/check_artifact.py", "spec_parser.py"):
    sweep()
    src = os.path.join(os.path.dirname(dash), rel)
    st = os.stat(src)
    os.utime(src, ns=(st.st_atime_ns, st.st_mtime_ns + 5_000_000_000))
    sweep()
    if len(calls) == 4: ok(f"a changed {rel} invalidates all")
    else: bad(f"{rel} change re-judged {calls}")

# the siblings check reads css/js beside the page: adding or removing one must show
def uncached():
    os.environ["AIDEX_SWEEP_CACHE"] = "0"
    try: return ca.sweep_directory(d, exclude=excl, context_dir=ctx, project_root=tmp)
    finally: del os.environ["AIDEX_SWEEP_CACHE"]
sweep()
css = os.path.join(d, "style.css")
open(css, "w").write("a{}")
cached = sweep()
if cached == uncached() and any(c == "siblings" for c, _, _ in cached[0]): ok("adding style.css: cached run equals an uncached run")
else: bad(f"stale after adding style.css: {cached[0]}")
os.unlink(css)
cached = sweep()
if cached == uncached() and not any(c == "siblings" for c, _, _ in cached[0]): ok("removing style.css: cached run equals an uncached run")
else: bad(f"stale after removing style.css: {cached[0]}")

# the consult checks read the sibling <stem>.spec.md: its appearance re-judges that page only
sweep()
spec = os.path.join(d, "a.spec.md")
open(spec, "w").write("x")
sweep()
if calls == ["a.html"]: ok("a sibling .spec.md re-judges only its page")
else: bad(f"spec re-judged {calls}")
os.unlink(spec)
sweep()
if calls == ["a.html"]: ok("removing the .spec.md re-judges only its page")
else: bad(f"spec removal re-judged {calls}")

# corrupt / wrong-shape caches are ignored and rewritten
sweep_ref = sweep()
good_cache = json.load(open(cache))
def with_fails(v):
    c = json.loads(json.dumps(good_cache))
    for page in c["pages"].values(): page["fails"] = v
    return json.dumps(c)
for junk in ("{not json", "[]", json.dumps({"env": good_cache["env"], "pages": 3}), "",
             with_fails("xy"), with_fails([["a", "b", "c"]]), with_fails([["a", 1]])):
    sweep()
    open(cache, "w").write(junk)
    res = sweep()
    if len(calls) == 4 and json.load(open(cache))["pages"] and res == sweep_ref: ok(f"unusable cache {junk[:12]!r} is recomputed and rewritten")
    else: bad(f"cache {junk!r}: calls={calls}")

# opt-out: recompute, write nothing
os.unlink(cache)
os.environ["AIDEX_SWEEP_CACHE"] = "0"
sweep(); sweep()
if len(calls) == 4 and not os.path.exists(cache): ok("AIDEX_SWEEP_CACHE=0 recomputes and writes nothing")
else: bad(f"opt-out calls={calls} cache={os.path.exists(cache)}")
del os.environ["AIDEX_SWEEP_CACHE"]

# the cache file is not baseline residue
sweep()
if not [n for n in ca.baseline_hygiene(d) if ca.SWEEP_CACHE_NAME in n]: ok("baseline_hygiene does not call the cache an orphan")
else: bad("baseline_hygiene flags the cache file")

# ... but a prev folder holding ONLY the cache, with no page left, is residue again
gone = os.path.join(tmp, "gone"); os.makedirs(os.path.join(gone, ".aidex-artifact-prev"))
gcache = os.path.join(gone, ".aidex-artifact-prev", ca.SWEEP_CACHE_NAME)
open(gcache, "w").write("{}")
notes = ca.baseline_hygiene(gone)
if any(f"rm '{gcache}'" in n for n in notes): ok("a lone cache with no page is reported for rm")
else: bad(f"lone cache not reported: {notes}")
os.unlink(gcache)
if any("empty baseline directory" in n for n in ca.baseline_hygiene(gone)): ok("then the empty folder is reported")
else: bad("empty folder not reported after the cache is removed")

# timing: ~200 copies, cold vs cached
big = os.path.join(tmp, "big"); os.makedirs(big)
for i in range(200):
    shutil.copyfile(os.path.join(d, "a.html"), os.path.join(big, f"p{i}.html"))
ca.check_file = real_check
t = time.time(); r1 = ca.sweep_directory(big, context_dir=ctx, project_root=tmp); t1 = time.time() - t
t = time.time(); r2 = ca.sweep_directory(big, context_dir=ctx, project_root=tmp); t2 = time.time() - t
print(f"timing: 200 pages, first sweep {t1:.2f}s, cached sweep {t2:.2f}s")
if r1 == r2 and t2 < t1: ok("cached sweep returns the same result, faster")
else: bad(f"timing/equality: {t1} {t2} {r1 == r2}")

print(f"\n{failures} failure(s)")
sys.exit(1 if failures else 0)
PY
