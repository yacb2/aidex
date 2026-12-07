#!/usr/bin/env bash
# test-email-draft.sh - email-draft.py output must survive Outlook (BL-669).
# Layer: script contract (one spec in, two files out); no browser decides these properties.
# Protects: inline-style-only HTML, page max-width but no width in #body or clipboard HTML, per-field copy buttons, tables kept as <table>, table rows kept in the .txt.
set -uo pipefail
SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../scripts" && pwd -P)/email-draft.py"
FAILURES=0
fail() { printf 'FAIL: %s\n' "$*"; FAILURES=$((FAILURES + 1)); }
pass() { printf 'ok: %s\n' "$*"; }

D="$(mktemp -d)"; trap 'rm -rf "$D"' EXIT
cat > "$D/reply.md" <<'SPEC'
---
subject: "Re: Presupuesto"
to: ana@example.com
cc: luis@example.com
language: es
---

Hola Ana, esto es **importante** y esto *enfatizado*, mira [el enlace](https://example.com/x).

## Pasos

- primero
- segundo

| Concepto | Importe |
|---|---|
| Licencia | 100 |
| Soporte | 50 |

```
linea uno
linea dos
```
SPEC

python3 "$SCRIPT" "$D/reply.md" >/dev/null || { fail "converter exited non-zero"; exit 1; }
H="$D/reply.html"; T="$D/reply.txt"
[[ -f "$H" && -f "$T" ]] || { fail "html or txt missing"; exit 1; }

no() { grep -qiE "$2" "$H" && fail "$1: found /$2/ in html" || pass "$1"; }
no "no script tag" '<script'
no "no link tag" '<link'
no "no style tag" '<style'
no "no class attribute" 'class='

# page width vs copied width: the cap lives on a wrapper outside #body, never inside it or in the clipboard HTML
BODY="$(python3 -c 'import sys;t=open(sys.argv[1]).read();i=t.index("id=\"body\"");print(t[i:t.index("</div>",i)])' "$H")"
grep -q 'max-width:720px' "$H" && pass "page has a max-width column" || fail "page max-width missing"
grep -qi 'width' <<<"$BODY" && fail "width inside #body" || pass "no width inside #body"
CLIP="$(grep -o 'onclick="[^"]*execCommand[^"]*"' "$H")"
[[ -n "$CLIP" ]] && ! grep -qi 'width' <<<"$CLIP" && pass "copy-body clipboard html has no width" || fail "copy-body handler missing or carries width"

# every element that carries presentation has an inline style
bare="$(grep -oE '<(p|h[1-6]|ul|ol|li|table|th|td|pre|strong|em|a)[ >][^>]*>' "$H" | grep -v 'style=' || true)"
[[ -z "$bare" ]] && pass "every styled tag is inline" || fail "tags without inline style: $bare"

grep -q '<table style=' "$H" && grep -q '<td style=[^>]*>Licencia</td>' "$H" && pass "table is a <table>" || fail "table not rendered as <table>"
grep -q '<strong style=[^>]*>importante</strong>' "$H" && pass "bold" || fail "bold missing"
grep -q '<a href="https://example.com/x" style=' "$H" && pass "link" || fail "link missing"
grep -q '<li style=[^>]*>primero</li>' "$H" && pass "list" || fail "list missing"
grep -q '<pre style=' "$H" && grep -q 'linea dos' "$H" && pass "fenced block" || fail "pre missing"
grep -q 'id="subject">Re: Presupuesto<' "$H" && grep -q 'id="to">ana@example.com<' "$H" && pass "subject and recipients on top" || fail "header missing"

# header: one Copiar button per present field, one Copiar correo button, labels by language
[[ "$(grep -o 'writeText' "$H" | wc -l | tr -d ' ')" == 3 ]] && pass "es: copy buttons for subject, to, cc" || fail "es: expected 3 field copy buttons"
[[ "$(grep -o 'execCommand' "$H" | wc -l | tr -d ' ')" == 1 ]] && pass "one copy-body button" || fail "copy-body button count"
grep -q '>Copiar correo</button>' "$H" && grep -q '>Copiar</button>' "$H" && grep -q 'Asunto:' "$H" && grep -q '>CC:' "$H" && grep -q 'Para:' "$H" && pass "es labels" || fail "es labels"
grep -qF 'textContent=&#x27;Copiado&#x27;' "$H" && pass "es confirmation" || fail "es confirmation"

grep -qF 'Licencia | 100' "$T" && grep -qF 'Soporte | 50' "$T" && pass "txt carries table rows" || fail "txt lacks table rows"
grep -q '^Subject: Re: Presupuesto' "$T" && pass "txt subject" || fail "txt subject missing"

# ---- table of edge cases: each spec is converted under a 5 s alarm (a hang is a failure) ----
conv() { # conv <name> <subject-line> <body>; sets CH/CT/RC
  printf -- '---\nsubject: %s\nlanguage: es\n---\n%s\n' "$2" "$3" > "$D/$1.md"
  perl -e 'alarm 5; exec @ARGV' python3 "$SCRIPT" "$D/$1.md" >/dev/null 2>"$D/$1.err"; RC=$?
  CH="$D/$1.html"; CT="$D/$1.txt"
}
P='<p style="margin:0 0 12px 0;">'
expect() { # expect <name> <file> <fixed string>
  grep -qF -- "$3" "$2" 2>/dev/null && pass "$1" || fail "$1: missing [$3]"
}
for body in $'Ticket\n#123 is fixed' '#hashtag' '####### x' '#'; do
  conv hash 'S' "$body"; [[ $RC -eq 0 ]] && pass "hash-line terminates: $body" || fail "hash-line exit $RC (hang or crash): $body"
done
conv hashp 'S' $'Ticket\n#123 is fixed'
expect "hash line joins with br (B1+M4)" "$CH" "${P}Ticket<br>#123 is fixed</p>"
expect "single newline kept in txt (M4)" "$CT" $'Ticket\n#123 is fixed'
conv subj 'Re: "Proyecto X"' 'x'
expect "inner quotes kept in html subject (B2)" "$CH" 'id="subject">Re: &quot;Proyecto X&quot;<'
grep -qx 'Subject: Re: "Proyecto X"' "$CT" && pass "inner quotes kept in txt subject (B2)" || fail "txt subject quotes (B2)"
conv subjq '"Quoted"' 'x'
expect "one wrapping pair stripped (B2)" "$CH" 'id="subject">Quoted<'
conv tbl 'S' $'Here is the table:\n| A | B |\n|---|---|\n| 1 | 2 |'
expect "table after paragraph (M1) table" "$CH" '<table style='
expect "paragraph ends at the table (M1)" "$CH" "${P}Here is the table:</p>"
conv font 'S' 'x'
expect "copy script carries FONT (M2)" "$CH" "font-family:Aptos,\&#x27;Aptos Display\&#x27;,Calibri"
conv li 'S' $'- item that\n  wraps here\n- next'
expect "wrapped list item (M3)" "$CH" '>item that wraps here</li>'
[[ "$(grep -o '<li ' "$CH" | wc -l | tr -d ' ')" == 2 ]] && pass "two li (M3)" || fail "li count (M3)"
# BL-943: indented sub-items nest inside their parent <li>; the parent list keeps its numbering
conv nest 'S' $'1. uno\n2. dos\n   - sub a\n   - sub b\n     sigue b\n3. tres'
expect "nested ul inside item 2 (BL-943)" "$CH" '>dos<ul style="margin:4px 0 0 0;padding-left:24px;"><li style="margin:0 0 4px 0;">sub a</li><li style="margin:0 0 4px 0;">sub b sigue b</li></ul></li>'
[[ "$(grep -o '<ol ' "$CH" | wc -l | tr -d ' ')" == 1 && "$(grep -o '<ul ' "$CH" | wc -l | tr -d ' ')" == 1 ]] \
  && pass "one ol holding one nested ul (BL-943)" || fail "list tags (BL-943): $(grep -o '<[ou]l ' "$CH" | tr '\n' ' ')"
has() { # has <name> <file> <exact multi-line substring>
  python3 -c 'import sys; sys.exit(sys.argv[1] not in open(sys.argv[2]).read())' "$3" "$2" && pass "$1" || fail "$1: missing [$3]"
}
has "txt: sub-items indented under item 2, item 3 keeps its number (BL-943)" "$CT" $'2. dos\n   - sub a\n   - sub b sigue b\n3. tres'
conv nestol 'S' $'- a\n  1. a one\n  2. a two\n- b'
expect "nested ol inside an ul item (BL-943)" "$CH" '>a<ol style="margin:4px 0 0 0;padding-left:24px;">'
expect "nested ol closes before sibling b (BL-943)" "$CH" '</ol></li><li style="margin:0 0 4px 0;">b</li></ul>'
conv jitter 'S' $'1. a\n 2. b\n3. c'
has "1-space jitter stays a sibling (BL-943 review)" "$CT" $'1. a\n2. b\n3. c'
[[ "$(grep -o '<[ou]l ' "$CH" | wc -l | tr -d ' ')" == 1 ]] && pass "jitter: one list, no nesting" || fail "jitter nests: $(grep -o '<[ou]l ' "$CH" | tr '\n' ' ')"
conv tabs 'S' $'1. a\n\t- x\n    - y\n2. b'
has "tab and 4 spaces are the same level (BL-943 review)" "$CT" $'1. a\n   - x\n   - y\n2. b'
conv kinds 'S' $'1. a\n    - x\n  1. y\n2. b'
[[ "$(grep -o '<ol ' "$CH" | wc -l | tr -d ' ')" == 2 && "$(grep -o '<ul ' "$CH" | wc -l | tr -d ' ')" == 1 ]] \
  && pass "a sub-list that switches marker starts its own list (BL-943 review)" || fail "marker switch: $(grep -o '<[ou]l ' "$CH" | tr '\n' ' ')"
has "marker switch: nested ul then nested ol, item 2 keeps its number" "$CT" $'1. a\n   - x\n   1. y\n2. b'
conv tabtext 'S' $'1. a\tb\n   - x\n2. b\tc\n3. d'
has "a tab inside item text never changes nesting (BL-943 review r2)" "$CT" $'1. a\tb\n   - x\n2. b\tc\n3. d'
[[ "$(grep -o '<ol ' "$CH" | wc -l | tr -d ' ')" == 1 ]] && pass "tabtext: one ol" || fail "tabtext: $(grep -o '<[ou]l ' "$CH" | tr '\n' ' ')"
# BL-965: a blank line between items (a loose list) keeps one list
conv loose 'S' $'1. a\n\n2. b\n\n3. c'
has "loose ol numbered 1-3 (BL-965)" "$CT" $'1. a\n2. b\n3. c'
[[ "$(grep -o '<ol ' "$CH" | wc -l | tr -d ' ')" == 1 ]] && pass "loose: one ol (BL-965)" || fail "loose: $(grep -o '<[ou]l ' "$CH" | tr '\n' ' ')"
conv loosesub 'S' $'1. a\n\n   - x\n\n   - y\n\n2. b'
has "loose subs nest, b stays 2 (BL-965)" "$CT" $'1. a\n   - x\n   - y\n2. b'
[[ "$(grep -o '<ol ' "$CH" | wc -l | tr -d ' ')" == 1 && "$(grep -o '<ul ' "$CH" | wc -l | tr -d ' ')" == 1 ]] && pass "loosesub: one ol, one ul (BL-965)" || fail "loosesub: $(grep -o '<[ou]l ' "$CH" | tr '\n' ' ')"
conv twolists 'S' $'- a\n\n1. b\n\nPara\n\n- c'
[[ "$(grep -o '<ol ' "$CH" | wc -l | tr -d ' ')" == 1 && "$(grep -o '<ul ' "$CH" | wc -l | tr -d ' ')" == 2 ]] && expect "a paragraph still ends a list (BL-965)" "$CH" "${P}Para</p>" || fail "twolists: $(grep -o '<[ou]l ' "$CH" | tr '\n' ' ')"
conv br 'S' $'Saludos,\nAna Perez'
expect "sign-off hard break html (M4)" "$CH" "${P}Saludos,<br>Ana Perez</p>"
expect "sign-off newline txt (M4)" "$CT" $'Saludos,\nAna Perez'
conv href 'S' '[x](https://e.com/a"onmouseover="y)'
grep -q 'href="[^"]*"[^>]*onmouseover' "$CH" && fail "href attribute injection (L1)" || pass "href escaped (L1)"
conv both 'S' '***both***'
expect "triple star nests (L3)" "$CH" '<strong style="font-weight:bold;"><em style="font-style:italic;">both</em></strong>'
printf -- '---\nsubject: Hi\nto: bob@example.com\nlanguage: en\n---\nx\n' > "$D/en.md"
python3 "$SCRIPT" "$D/en.md" >/dev/null; EH="$D/en.html"
[[ "$(grep -o 'writeText' "$EH" | wc -l | tr -d ' ')" == 2 ]] && ! grep -q 'id="cc"' "$EH" && pass "en: no cc row when cc absent" || fail "en: cc row or button count"
grep -q '>Copy email</button>' "$EH" && grep -q '>Copy</button>' "$EH" && grep -q 'Subject:' "$EH" && grep -q 'To:' "$EH" && grep -qF 'textContent=&#x27;Copied&#x27;' "$EH" && pass "en labels" || fail "en labels"
python3 "$SCRIPT" "$D/hash.md" --out >/dev/null 2>"$D/out.err"; rc=$?
{ [[ $rc -ne 0 ]] && ! grep -q Traceback "$D/out.err"; } && pass "--out last arg: usage, no traceback (L10)" || fail "--out last arg (L10) rc=$rc"

[[ $FAILURES -eq 0 ]] && { echo "OK"; exit 0; }
echo "$FAILURES failure(s)"; exit 1
