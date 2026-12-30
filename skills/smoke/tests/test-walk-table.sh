#!/usr/bin/env bash
# test-walk-table.sh: walk-table.py refuses what a smoke may not claim. No browser, no app.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
WT="$HERE/../scripts/walk-table.py"
D="$(mktemp -d "${TMPDIR:-/tmp}/walk-table.XXXXXX")"
trap 'rm -rf "$D"' EXIT
fails=0
git -C "$D" init -q r
g() { git -C "$D/r" -c user.name=t -c user.email=t@t "$@"; }
echo a > "$D/r/a"; g add a; g commit -qm one
now="$(python3 "$WT" stamp --repo "$D/r")"
H=$'id\tarea\telement\trole\tcheck\texpect\tresult\tevidence\tcode'

# t <name> <want exit> <text the output must hold> <row...>
t() {
  local name="$1" want="$2" text="$3" out rc; shift 3
  { echo "$H"; for r in "$@"; do printf '%s\n' "$r"; done; } > "$D/t.tsv"
  out="$(python3 "$WT" check "$D/t.tsv" --repo "$D/r" 2>&1)"; rc=$?
  if [[ $rc -eq $want && "$out" == *"$text"* ]]; then echo "ok   $name"
  else echo "FAIL $name: exit $rc (want $want): $out"; fails=$((fails + 1)); fi
}
row() { printf '%s\ta\tform\tadmin\tcreate\tsaved\t%s\t%s\t%s' "$@"; }

t "pass with evidence on this code closes" 0 "1 pass" "$(row 1 pass '201, read again' "$now")"
t "fail and reasons close too" 0 "Not tested (2)" "$(row 1 fail '500' "$now")" "$(row 2 blocked 'no account' '')" "$(row 3 not-tested 'no key' '')"
t "pass without evidence" 1 "1: pass without evidence" "$(row 1 pass '' "$now")"
t "blanks are not evidence" 1 "1: pass without evidence" "$(row 1 pass '  ' "$now")"
t "fail without evidence" 1 "1: fail without evidence" "$(row 1 fail '' "$now")"
t "not tested without a reason" 1 "1: not-tested without a reason" "$(row 1 not-tested '' '')"
t "pending row" 1 "1: pending" "$(row 1 '' '' '')"
t "unknown result" 1 "unknown result 'PASS'" "$(row 1 PASS ok "$now")"
t "pass without its code" 1 "pass without the code" "$(row 1 pass ok '')"
t "repeated id" 1 "empty or repeated" "$(row 1 pass ok "$now")" "$(row 1 pass ok "$now")"
t "a quote in a cell does not eat the next rows" 1 "2 rows" "$(row 1 pass '"Creado' "$now")" "$(row 2 '' '' '')"
echo b > "$D/r/a"
t "uncommitted code never closes" 1 "Passes on other code" "$(row 1 pass ok "$now*")"
g commit -qam two
t "code changed after the pass" 1 "ran on $now" "$(row 1 pass ok "$now")"
t "no rows" 2 "at least one row"
for bad in "$D/wrong.tsv" "$D/none.tsv"; do
  [[ "$bad" == *wrong* ]] && printf 'id\tresult\n1\tpass\n' > "$bad"
  python3 "$WT" check "$bad" --repo "$D/r" >/dev/null 2>&1; rc=$?
  if [[ $rc -eq 2 ]]; then echo "ok   $(basename "$bad") refused"; else echo "FAIL $(basename "$bad"): exit $rc"; fails=$((fails + 1)); fi
done

# Every check of the level has a row, before the walk (start) and at the close (check --level).
# c <name> <want exit> <text> <command> <level> <result> <checks...>: one row per check
c() {
  local name="$1" want="$2" text="$3" cmd="$4" level="$5" res="$6" out rc n=0 e="" code=""; shift 6
  [[ -n "$res" ]] && e=ok && code="$now"
  { echo "$H"; for k in "$@"; do n=$((n + 1)); printf '%s\ta\tform\tadmin\t%s\tsaved\t%s\t%s\t%s\n' "$n" "$k" "$res" "$e" "$code"; done; } > "$D/t.tsv"
  if [[ $cmd == start ]]; then out="$(python3 "$WT" start "$D/t.tsv" --level "$level" 2>&1)"; rc=$?
  else out="$(python3 "$WT" check "$D/t.tsv" --repo "$D/r" --level "$level" 2>&1)"; rc=$?; fi
  if [[ $rc -eq $want && "$out" == *"$text"* ]]; then echo "ok   $name"
  else echo "FAIL $name: exit $rc (want $want): $out"; fails=$((fails + 1)); fi
}
now="$(python3 "$WT" stamp --repo "$D/r")"
Q=(C1 C2 C3 C4 L1 P1 P3 S1 S2 S3)
M=("${Q[@]}" C5 C6 C7 C8 C9 R1 R2 R3 R4 R5 R6 R7 R8 R9 R10 R11 L2 L3 L4 L5 L7 P2 P4 P5 S4 S5 S6 G1)
c "quick covered may start" 0 "ready" start quick "" "${Q[@]}"
c "quick rows do not start a module" 1 "R8" start module "" "${Q[@]}"
c "module covered may start" 0 "ready" start module "" "${M[@]}"
c "a module needs its second reader" 1 "without a row: G1 " start module "" "${M[@]/%G1/C1}"
c "module rows do not start a full" 1 "L6" start full "" "${M[@]}"
c "one row, one check" 1 "without a row: C2 " start quick "" "C1 C2 on one record" C3 C4 L1 P1 P3 S1 S2 S3
c "a code inside the text is not a row" 1 "without a row: S3 " start quick "" "${Q[@]:0:9}" "C9 upload lands in the S3 bucket"
c "the code may be followed by words" 0 "ready" start quick "" "${Q[@]/%/: what it looks at}"
c "a risky quick needs R1 to R9" 1 "without a row: R1 R2 R3 R4 R5 R6 R7 R8 R9 " start quick-risky "" "${Q[@]}"
c "a risky quick with them may start" 0 "ready" start quick-risky "" "${Q[@]}" R1 R2 R3 R4 R5 R6 R7 R8 R9
c "R10 is not R1" 1 "without a row: R1 " start module "" "${M[@]/%R1/R10}"
c "a table filled after the walk does not start" 1 "already has results" start quick pass "${Q[@]}"
c "a check that applies to nothing may start as not tested" 0 "ready" start quick not-tested "${Q[@]}"
c "covered closes" 0 "10 pass" check quick pass "${Q[@]}"
c "a hole does not close" 1 "without a row: S3" check quick pass "${Q[@]:0:9}"
c "unknown level" 2 "usage" start medium "" "${Q[@]}"

echo "test-walk-table: $fails failed"
[[ $fails -eq 0 ]]
