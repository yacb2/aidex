#!/usr/bin/env bash
# test-log-review.sh — skills/delegation-detail/scripts/log-review.py appends one legal
# six-field row to the review ledger and refuses everything else without touching it.
# Regression: 45 of 605 rows written by hand (`printf >>`) since 2026-11-10 broke the
# contract: author `main-session`, verdict `caught`, type `missing-test`, a two-sha column.
# Layer: script contract, the process boundary is the only one the writer has.
# Run with: bash tests/test-log-review.sh

set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
S="$ROOT/skills/delegation-detail/scripts/log-review.py"
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
L="$TMP/ledger.tsv"
HDR=$'date\tid\tverdict\tnote\ttype\tsha'
AG=a0123456789abcdef
reset() { printf '%s\n' "$HDR" > "$L"; }

# refuse NAME FIELD args... : exit 2, stderr names FIELD, ledger byte-identical
refuse() {
  local name="$1" field="$2"; shift 2
  reset; local before; before="$(cksum < "$L")"
  local err; err="$(python3 "$S" --ledger "$L" "$@" 2>&1 >/dev/null)"; local rc=$?
  [ "$rc" -eq 2 ] || fail "$name: exit $rc, want 2"
  case "$err" in "$field "*) ;; *) fail "$name: stderr does not start with '$field': $err" ;; esac
  [ "$(printf '%s\n' "$err" | wc -l)" -eq 1 ] || fail "$name: refusal is not one line"
  [ "$(cksum < "$L")" = "$before" ] || fail "$name: ledger changed"
}

# accept NAME ARGS... : exit 0, exactly one new line with 6 fields
accept() {
  local name="$1"; shift
  reset
  python3 "$S" --ledger "$L" "$@" >/dev/null 2>&1 || fail "$name: refused"
  [ "$(wc -l < "$L" | tr -d ' ')" -eq 2 ] || fail "$name: not exactly one line appended"
  [ "$(tail -n 1 "$L" | awk -F'\t' '{print NF}')" -eq 6 ] || fail "$name: row lacks 6 fields"
}

D=(--date 2026-12-06 --note n)
# author
refuse author-main-session author --author main-session --verdict clean --sha abc1234 "${D[@]}"
refuse author-label        author --author review-diff-opus --verdict clean --sha abc1234 "${D[@]}"
refuse author-short-hex    author --author a0123456789abcde --verdict clean --sha abc1234 "${D[@]}"
refuse author-upper-hex    author --author A0123456789abcdef --verdict clean --sha abc1234 "${D[@]}"
refuse author-long-hex     author --author a0123456789abcdef0 --verdict clean --sha abc1234 "${D[@]}"
refuse author-runid-bare   author --author wf_00a4328b-eac --verdict clean --sha abc1234 "${D[@]}"
refuse author-runid-nolabel author --author wf_00a4328b-eac/ --verdict clean --sha abc1234 "${D[@]}"
refuse author-no-wf        author --author agent/review:nav --verdict clean --sha abc1234 "${D[@]}"
# verdict
refuse verdict-caught  verdict --author $AG --verdict caught --type other --sha abc1234 "${D[@]}"
refuse verdict-notes   verdict --author $AG --verdict notes --type other --sha abc1234 "${D[@]}"
refuse verdict-upper   verdict --author $AG --verdict Defect --type other --sha abc1234 "${D[@]}"
# type
refuse type-missing    type --author $AG --verdict defect --sha abc1234 "${D[@]}"
refuse type-missing-test type --author $AG --verdict defect --type missing-test --sha abc1234 "${D[@]}"
refuse type-combined   type --author $AG --verdict defect --type missed-edge-case,vacuous-test --sha abc1234 "${D[@]}"
refuse type-on-clean   type --author $AG --verdict clean --type other --sha abc1234 "${D[@]}"
# sha
refuse sha-two         sha --author $AG --verdict clean --sha 093e4ad,4f28840 "${D[@]}"
refuse sha-short       sha --author $AG --verdict clean --sha abc123 "${D[@]}"
refuse sha-13          sha --author $AG --verdict clean --sha abc1234abc123 "${D[@]}"
refuse sha-upper       sha --author $AG --verdict clean --sha ABC1234 "${D[@]}"
refuse sha-nonhex      sha --author $AG --verdict clean --sha abc123g "${D[@]}"
refuse sha-empty       sha --author $AG --verdict clean --sha "" "${D[@]}"
# note and date
refuse note-empty      note --author $AG --verdict clean --sha abc1234 --date 2026-12-06 --note ""
refuse note-blank      note --author $AG --verdict clean --sha abc1234 --date 2026-12-06 --note $' \t\n'
refuse date-bad        date --author $AG --verdict clean --sha abc1234 --date 2026-13-01 --note n
refuse date-format     date --author $AG --verdict clean --sha abc1234 --date 06-12-2026 --note n
refuse date-unpadded   date --author $AG --verdict clean --sha abc1234 --date 2026-12-6 --note n
refuse date-space      date --author $AG --verdict clean --sha abc1234 --date "2026-12- 6" --note n
refuse date-month-unpadded date --author $AG --verdict clean --sha abc1234 --date 2026-1-05 --note n
# F1 label with a tab
refuse author-label-tab author --author $'wf_00a4328b-eac/fix\t1' --verdict clean --sha abc1234 "${D[@]}"
refuse author-label-lf  author --author $'wf_00a4328b-eac/fix\n1' --verdict clean --sha abc1234 "${D[@]}"
refuse author-label-u2028 author --author $'wf_00a4328b-eac/fix\u20281' --verdict clean --sha abc1234 "${D[@]}"
refuse author-label-trailing-lf author --author $'wf_00a4328b-eac/fix\n' --verdict clean --sha abc1234 "${D[@]}"
refuse author-label-trailing-u2028 author --author $'wf_00a4328b-eac/fix\u2028' --verdict clean --sha abc1234 "${D[@]}"
refuse author-label-blank author --author 'wf_00a4328b-eac/ ' --verdict clean --sha abc1234 "${D[@]}"
# ledger must exist
rm -f "$L"
err="$(python3 "$S" --ledger "$L" --author $AG --verdict clean --sha abc1234 "${D[@]}" 2>&1)"; rc=$?
[ "$rc" -eq 2 ] || fail "missing ledger: exit $rc, want 2"
[ ! -e "$L" ] || fail "missing ledger: file was created"
case "$err" in "ledger "*) ;; *) fail "missing ledger: stderr not naming ledger: $err" ;; esac

# accepted rows
accept defect       --author $AG --verdict defect --type vacuous-test --sha abc1234 "${D[@]}"
accept defect-12    --author $AG --verdict defect --type wrong-reading --sha abc1234abc12 "${D[@]}"
accept clean        --author $AG --verdict clean --sha - "${D[@]}"
accept main         --author main --verdict clean --sha abc1234 "${D[@]}"
accept workflow     --author wf_00a4328b-eac/fix1:page-p9a --verdict defect --type other --sha abc1234 "${D[@]}"

reset; python3 "$S" --ledger "$L" --author $AG --verdict clean --sha abc1234 --date 2026-12-06 --note ok >/dev/null
[ "$(tail -n 1 "$L")" = $'2026-12-06\t'"$AG"$'\tclean\tok\t\tabc1234' ] || fail "clean row: type column not empty-with-tab: $(tail -n 1 "$L")"

reset; python3 "$S" --ledger "$L" --author $AG --verdict defect --type other --sha abc1234 --note $'a\tb\nc' >/dev/null
[ "$(tail -n 1 "$L" | awk -F'\t' '{print NF}')" -eq 6 ] || fail "tab in note: row not 6 fields"
[ "$(tail -n 1 "$L" | cut -f4)" = "a b c" ] || fail "tab/newline in note not flattened"

reset; today="$(date +%Y-%m-%d)"; python3 "$S" --ledger "$L" --author $AG --verdict clean --sha abc1234 --note n >/dev/null
[ "$(tail -n 1 "$L" | cut -f1)" = "$today" ] || fail "date does not default to today"

for lab in 'wf_00a4328b-eac/fix 8.1-8.2' 'wf_10c305b2-ac3/build:BL-494/495'; do
  reset; python3 "$S" --ledger "$L" --author "$lab" --verdict clean --sha abc1234 "${D[@]}" >/dev/null || fail "label '$lab' refused"
  [ "$(tail -n 1 "$L" | cut -f2)" = "$lab" ] || fail "label '$lab' not written verbatim"
done

# F4: every character splitlines splits on is flattened
reset; python3 "$S" --ledger "$L" --author $AG --verdict clean --sha abc1234 --date 2026-12-06 --note $'a\rb\fc\u2028d\x1ce\u0085f' >/dev/null
n="$(python3 -c 'import sys; print(len(open(sys.argv[1], encoding="utf-8", newline="").read().splitlines()))' "$L")"
[ "$n" -eq 2 ] || fail "note with CR/FF/U+2028 splits into $n lines under splitlines, want 2"

# F5: a ledger without a trailing newline keeps its last line intact
printf 'x' > "$L"; python3 "$S" --ledger "$L" --author $AG --verdict clean --sha abc1234 --date 2026-12-06 --note n >/dev/null
[ "$(wc -l < "$L" | tr -d ' ')" -eq 2 ] || fail "ledger without trailing newline: row glued to last line"
[ "$(sed -n 1p "$L")" = "x" ] || fail "no-newline ledger: line 1 changed"
[ "$(sed -n 2p "$L")" = $'2026-12-06\t'"$AG"$'\tclean\tn\t\tabc1234' ] || fail "no-newline ledger: line 2 wrong"

# F3: concurrent appends lose nothing
reset
for i in $(seq 1 40); do
  python3 "$S" --ledger "$L" --author $AG --verdict clean --sha abc1234 --date 2026-12-06 --note "concurrent-$i" >/dev/null 2>&1 &
done
wait
[ "$(wc -l < "$L" | tr -d ' ')" -eq 41 ] || fail "40 concurrent appends left $(wc -l < "$L" | tr -d ' ') lines, want 41"
for i in $(seq 1 40); do
  [ "$(cut -f4 "$L" | grep -cx "concurrent-$i")" -eq 1 ] || fail "note concurrent-$i not exactly once"
done

# F3: the append waits for the lock record_escape.py holds while it writes. Both sides report by
# file, never by elapsed time: on a loaded machine an interpreter took longer to start than the
# 2 s the holder used to keep the lock, and the writer was blamed for a lock already free.
reset; before="$(cksum < "$L")"
until_file() { local i; for ((i = 0; i < 600; i++)); do [ -e "$1" ] && return 0; sleep 0.1; done; return 1; }
python3 -c 'import fcntl,os,sys,time
f=open(sys.argv[1],"a"); fcntl.flock(f,fcntl.LOCK_EX); open(sys.argv[2],"w").close()
end=time.time()+300   # and it stops with the test: the EXIT trap removes "held"
while os.path.exists(sys.argv[2]) and not os.path.exists(sys.argv[3]) and time.time()<end: time.sleep(0.05)' "$TMP/.review-yield.lock" "$TMP/held" "$TMP/free" &
holder=$!
until_file "$TMP/held" || fail "holder never took the lock (setup)"
# The script runs unchanged; the wrapper only reports that it has reached its flock call.
python3 -c 'import fcntl,runpy,sys
real=fcntl.flock; mark=sys.argv[1]
def flock(*a): open(mark,"w").close(); return real(*a)
fcntl.flock=flock; sys.argv=sys.argv[2:]; runpy.run_path(sys.argv[0],run_name="__main__")' "$TMP/reached" \
  "$S" --ledger "$L" --author $AG --verdict clean --sha abc1234 --date 2026-12-06 --note locked >/dev/null 2>&1 &
writer=$!
for ((i = 0; i < 600; i++)); do [ -e "$TMP/reached" ] && break; kill -0 "$writer" 2>/dev/null || break; sleep 0.1; done
[ -e "$TMP/reached" ] || fail "the writer never asked for the ledger lock"
sleep 0.7
[ "$(cksum < "$L")" = "$before" ] || fail "append did not wait for the ledger lock"
kill -0 "$writer" 2>/dev/null || fail "writer finished while the lock was held"
touch "$TMP/free"
wait "$holder" "$writer"
[ "$(cut -f4 "$L" | grep -cx locked)" -eq 1 ] || fail "row not appended after the lock was released"

if [ "$failures" -gt 0 ]; then echo "$failures failure(s)"; exit 1; fi
echo "OK — log-review.py appends only legal six-field rows"
