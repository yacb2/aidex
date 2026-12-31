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
# What had to be there and what was read, side by side, on the checks that save or move a value.
# p <name> <want exit> <text> <check> <result> <evidence>
p() { t "$1" "$2" "$3" "$(printf '1\ta\tform\tadmin\t%s\tsaved\t%s\t%s\t%s' "$4" "$5" "$6" "$now")"; }
p "equal pairs pass" 0 "1 pass" C1 pass "201; phone [600 1] => [600 1]; street [Mayor 3] => [Mayor 3]"
p "one pair that differs is no pass" 1 "1: pass, but due [Mayor 3], read []" C1 pass "phone [600] => [600]; street [Mayor 3] => []"
p "a longer value read is no pass" 1 "due [12], read [12,50]" C2 pass "[12] => [12,50]"
p "upper and lower case differ" 1 "pass, but due" C2 pass "[ana] => [Ana]"
p "a pair that differs is no pass on any check" 1 "pass, but due" R3 pass "[paid] => [pending]"
p "a pair that differs is what a fail shows" 0 "1 fail" C1 fail "street [Mayor 3] => []"
p "a cleared field is a pair" 0 "1 pass" C2 pass "note [] => []"
p "blanks around a value do not count" 0 "1 pass" C2 pass "note [ a ] => [a]"
for k in C1 C2 L8; do p "$k passes only with a pair" 1 "1: $k passes with [due] => [read]" "$k: words" pass "201, read again"; done
p "C10 is not C1" 0 "1 pass" C10 pass "201"
p "a pair that cannot be read is no pass" 1 "1: brackets and arrows" C1 pass "[a] => [a]; tag [x[1]] => [x]"
p "an open pair is no pass" 1 "1: brackets and arrows" C1 pass "[a] => [a]; tag [x => y]"
for half in 'street [Mayor 3] -> []' 'street [Mayor 3] → []' 'street [Mayor 3] = > []' 'street Mayor 3 => empty' 'street [Mayor 3], read []'; do
  p "a good pair does not cover for: $half" 1 "1: brackets and arrows" C1 pass "phone [1] => [1]; $half"
done
p "a chain hides nothing" 1 "due [paid], read [pending]" R3 pass "[paid] => [paid] => [pending]"
p "a chain hides nothing on a paired check" 1 "due [4], read [5]" L8 pass "[4] => [4] => [5]"
p "a figure that moved as it had to" 0 "1 pass" L8 pass "free before 5, after assigning 1: [4] => [4]"
p "elsewhere arrows and brackets are text" 0 "1 pass" R1 pass "POST => 201; roles [1, 2] -> kept"

# The same pairs from a script. m <name> <want exit> <typed> <read>
m() {
  local made; made="$(node --input-type=module -e 'const { pairs } = await import(process.argv[1]);
console.log(pairs(eval(`(${process.argv[2]})`), eval(`(${process.argv[3]})`)));' "$HERE/../scripts/walk.mjs" "$3" "$4")"
  p "pairs(): $1" "$2" "$([[ $2 -eq 0 ]] && echo "1 pass" || echo "1: pass, but due")" C1 pass "$made"
}
m "every field came back" 0 '{phone: 600, tags: ["a"], note: "x\ty [1]\n2", off: false}' '{phone: "600", tags: ["a"], note: "x\ty [1]\n2", off: false, more: 1}'
for name in 'lines[0]' 'tags[]' 'a -> b' 'a => b' 'a → b' 'a\nb\tc'; do
  m "a field called $name" 0 "{\"$name\": \"a\"}" "{\"$name\": \"a\"}"
  m "a field called $name, lost" 1 "{\"$name\": \"a\"}" "{}"
done
m "a field the server dropped" 1 '{phone: 600, street: "Mayor 3"}' '{phone: 600}'
m "a field cleared" 0 '{note: ""}' '{note: null}'
m "a cleared field that nobody read" 1 '{note: ""}' '{nota: "old"}'
m "a line break lost" 1 '{note: "a\nb"}' '{note: "a b"}'
m "a line break is not the two signs" 1 '{note: "a\nb"}' '{note: "a\\nb"}'
m "a double blank lost" 1 '{note: "a  b"}' '{note: "a b"}'
m "brackets turned round" 1 '{note: "x [1]"}' '{note: "x (1)"}'
m "the order of keys is no difference" 0 '{a: {x: 1, y: {c: 1, d: 2}}}' '{a: {y: {d: 2, c: 1}, x: 1}}'
m "the order of a list is" 1 '{a: [1, 2]}' '{a: [2, 1]}'
m "a date against its text" 0 '{d: new Date(0)}' '{d: "1970-01-01T00:00:00.000Z"}'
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
  [[ -n "$res" ]] && e="[1] => [1]" && code="$now"
  { echo "$H"; for k in "$@"; do n=$((n + 1)); printf '%s\ta\tform\tadmin\t%s\tsaved\t%s\t%s\t%s\n' "$n" "$k" "$res" "$e" "$code"; done; } > "$D/t.tsv"
  if [[ $cmd == start ]]; then out="$(python3 "$WT" start "$D/t.tsv" --level "$level" 2>&1)"; rc=$?
  else out="$(python3 "$WT" check "$D/t.tsv" --repo "$D/r" --level "$level" 2>&1)"; rc=$?; fi
  if [[ $rc -eq $want && "$out" == *"$text"* ]]; then echo "ok   $name"
  else echo "FAIL $name: exit $rc (want $want): $out"; fails=$((fails + 1)); fi
}
now="$(python3 "$WT" stamp --repo "$D/r")"
Q=(C1 C2 C3 C4 L1 P1 P3 S1 S2 S3)
M=("${Q[@]}" C5 C6 C7 C8 C9 R1 R2 R3 R4 R5 R6 R7 R8 R9 R10 R11 L2 L3 L4 L5 L7 L8 P2 P4 P5 S4 S5 S6 G1)
c "quick covered may start" 0 "ready" start quick "" "${Q[@]}"
c "quick rows do not start a module" 1 "R8" start module "" "${Q[@]}"
c "module covered may start" 0 "ready" start module "" "${M[@]}"
c "a module needs its second reader" 1 "without a row: G1 " start module "" "${M[@]/%G1/C1}"
c "a module follows a figure through each action" 1 "without a row: L8 " start module "" "${M[@]/%L8/L4}"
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
