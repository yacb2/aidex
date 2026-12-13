#!/usr/bin/env bash
# test-wrap-stale-plugin.sh — BL-978: a long-running session keeps the plugin root it
# started with. wrap-report.sh, run from a plugin-cache copy, warns on stderr (one
# line, both versions, /restart) when the profile's installed_plugins.json lists a
# newer aidex; it never refuses and is silent on equal/newer/missing/malformed/no
# aidex entry and when not run from a plugin cache. Layer: integration — the real
# wrap-report.sh on a copied plugin tree and a fake profile.
set -uo pipefail
SKILL="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
SKILLS="$(dirname "$SKILL")"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
failures=0
fail() { printf 'FAIL: %s\n' "$*"; failures=$((failures + 1)); }
ok()   { printf 'ok   — %s\n' "$*"; }

# One plugin tree under a plugins/cache path, one outside it (a checkout run).
make_tree() { # <root> <version>
  mkdir -p "$1/.claude-plugin" "$1/skills"
  cp -R "$SKILLS/artifact" "$SKILLS/conventions" "$1/skills/"
  printf '{"name":"aidex","version":"%s"}\n' "$2" > "$1/.claude-plugin/plugin.json"
}
CACHE="$TMP/home/plugins/cache/aidex/aidex/OWN"
make_tree "$CACHE" "1.9.0"
make_tree "$TMP/checkout" "1.9.0"
PROFILE="$TMP/home"

# row <name> <script root> <own version> <installed_plugins.json content or -> <expect: warn|silent> [needle]
row() {
  local name="$1" root="$2" own="$3" file="$4" expect="$5" err
  printf '{"name":"aidex","version":"%s"}\n' "$own" > "$root/.claude-plugin/plugin.json"
  rm -f "$PROFILE/plugins/installed_plugins.json"
  [[ "$file" == "-" ]] || printf '%s' "$file" > "$PROFILE/plugins/installed_plugins.json"
  err="$(echo '<p>x</p>' | CLAUDE_CONFIG_DIR="$PROFILE" bash "$root/skills/artifact/scripts/wrap-report.sh" \
         --title t --lang en 2>&1 >/dev/null)"
  local rc=$?
  [[ $rc -eq 0 ]] || fail "$name: build refused (rc=$rc)"
  local n; n="$(printf '%s\n' "$err" | grep -c '^WARN: this session builds with aidex')"
  if [[ "$expect" == warn ]]; then
    if [[ $n -eq 1 && "$err" == *"aidex $own;"* && "$err" == *"$6 is installed"* && "$err" == *"/restart"* ]]; then
      ok "$name"; else fail "$name: expected one WARN naming $own and $6, got: $err"; fi
  else
    [[ $n -eq 0 ]] && ok "$name" || fail "$name: expected silence, got: $err"
  fi
}
inst() { printf '{"version":2,"plugins":{"aidex@aidex":[{"scope":"user","version":"%s"}]}}' "$1"; }
mkdir -p "$PROFILE/plugins"

row "older warns naming both"      "$CACHE" 1.2.0 "$(inst 1.3.0)" warn 1.3.0
row "1.9.0 vs 1.10.0 is older"     "$CACHE" 1.9.0 "$(inst 1.10.0)" warn 1.10.0
row "two scopes, newest first: newest numerically wins" "$CACHE" 1.2.0 '{"plugins":{"aidex@aidex":[{"version":"1.10.0"},{"version":"1.9.0"}]}}' warn 1.10.0
row "two scopes, newest last: newest numerically wins" "$CACHE" 1.2.0 '{"plugins":{"aidex@aidex":[{"version":"1.9.0"},{"version":"1.10.0"}]}}' warn 1.10.0
row "unparseable entry skipped, other used" "$CACHE" 1.2.0 '{"plugins":{"aidex@aidex":[{"version":"2.0.0-rc1"},{"version":"1.3.0"}]}}' warn 1.3.0
row "own prerelease is silent" "$CACHE" 1.2.0-beta "$(inst 1.3.0)" silent
row "1.2 equals 1.2.0, silent" "$CACHE" 1.2 "$(inst 1.2.0)" silent
row "1.2 vs 1.2.1 warns" "$CACHE" 1.2 "$(inst 1.2.1)" warn 1.2.1
row "equal is silent"              "$CACHE" 1.3.0 "$(inst 1.3.0)" silent
row "newer is silent"              "$CACHE" 1.4.0 "$(inst 1.3.0)" silent
row "10 vs 9 is newer, silent"     "$CACHE" 1.10.0 "$(inst 1.9.0)" silent
row "missing file is silent"       "$CACHE" 1.2.0 - silent
row "malformed JSON is silent"     "$CACHE" 1.2.0 '{not json' silent
row "no aidex entry is silent"     "$CACHE" 1.2.0 '{"version":2,"plugins":{"other@x":[{"version":"9.0.0"}]}}' silent
row "non-cache run is silent"      "$TMP/checkout" 1.2.0 "$(inst 1.3.0)" silent

# Default profile: no CLAUDE_CONFIG_DIR, HOME/.claude is read.
printf '{"name":"aidex","version":"1.2.0"}\n' > "$CACHE/.claude-plugin/plugin.json"
mkdir -p "$TMP/h2/.claude/plugins"; inst 1.3.0 > "$TMP/h2/.claude/plugins/installed_plugins.json"
err="$(echo '<p>x</p>' | env -u CLAUDE_CONFIG_DIR HOME="$TMP/h2" bash "$CACHE/skills/artifact/scripts/wrap-report.sh" --title t --lang en 2>&1 >/dev/null)"
[[ "$(printf '%s\n' "$err" | grep -c '^WARN: this session builds with aidex 1.2.0; 1.3.0 is installed')" -eq 1 ]] \
  && ok "default profile via HOME/.claude" || fail "default profile: got: $err"

# Trial build and --done never warn (the real build warns once).
inst 1.3.0 > "$PROFILE/plugins/installed_plugins.json"
err="$(echo '<p>x</p>' | AIDEX_TRIAL_BUILD=1 CLAUDE_CONFIG_DIR="$PROFILE" bash "$CACHE/skills/artifact/scripts/wrap-report.sh" --title t --lang en 2>&1 >/dev/null)"
[[ "$err" != *"WARN: this session builds"* ]] && ok "AIDEX_TRIAL_BUILD is silent" || fail "trial build warned: $err"
err="$(CLAUDE_CONFIG_DIR="$PROFILE" bash "$CACHE/skills/artifact/scripts/wrap-report.sh" --done --out "$TMP/p.html" 2>&1)"
[[ "$err" != *"WARN: this session builds"* ]] && ok "--done is silent" || fail "--done warned: $err"

[[ $failures -eq 0 ]] && { echo "PASS"; exit 0; } || { echo "$failures failure(s)"; exit 1; }
