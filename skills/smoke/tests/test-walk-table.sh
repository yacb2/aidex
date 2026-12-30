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

echo "test-walk-table: $fails failed"
[[ $fails -eq 0 ]]
