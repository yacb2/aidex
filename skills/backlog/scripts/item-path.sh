#!/usr/bin/env bash
# item-path.sh — print the file path of each backlog item id, wherever it lives.
#
# Usage:
#   item-path.sh <id>...        BL-974, bl-974 or 974
#
# Searches the open backlog dir, _archive/ and _deferred/ for an exact `id:` match (never
# fuzzy). File names are lower case (<date>-bl-974-<slug>.md), so a `*BL-974*` glob finds
# nothing: use this. Exit 1 naming every id not found.

set -euo pipefail

. "$(cd "$(dirname "${BASH_SOURCE[0]}")/../../conventions/scripts" && pwd -P)/_lib.sh"
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)/_backlog-lib.sh"

case "${1:-}" in -h|--help|"") usage_from_header "$0"; [[ -n "${1:-}" ]] && exit 0; exit 2 ;; esac

BACKLOG_DIR="$(find_project_root)/.context/backlog"
[[ -d "$BACKLOG_DIR" ]] || die "no backlog at $BACKLOG_DIR"

# Ids compare by number with leading zeros stripped (BL-005 is 5), still exact.
norm_num() { local n="${1#"${1%%[!0]*}"}"; printf '%s' "${n:-0}"; }
norm_id_of() { local v; v="$(read_id "$1")"; v="${v//[\"\']/}"; [[ "$v" =~ ^[Bb][Ll]-([0-9]+)$ ]] && printf 'BL-%s\n' "$(norm_num "${BASH_REMATCH[1]}")"; return 0; }

bad=() missing=()
for arg in "$@"; do
  n="${arg#[Bb][Ll]-}"
  if ! [[ "$n" =~ ^[0-9]+$ ]]; then bad+=("$arg"); continue; fi
  n="$(norm_num "$n")"
  found=""
  for dir in "$BACKLOG_DIR" "$BACKLOG_DIR/_archive" "$BACKLOG_DIR/_deferred"; do
    [[ -d "$dir" ]] || continue
    found="$(resolve_backlog_target "$dir" "BL-$n" norm_id_of)"
    [[ -z "$found" ]] || break
  done
  if [[ -n "$found" ]]; then printf '%s\n' "$found"; else missing+=("BL-$n"); fi
done
[[ ${#bad[@]} -eq 0 ]] || echo "item-path: not a backlog id: ${bad[*]}" >&2
[[ ${#missing[@]} -eq 0 ]] || echo "item-path: not found: ${missing[*]}" >&2
[[ ${#bad[@]} -eq 0 && ${#missing[@]} -eq 0 ]] || exit 1
