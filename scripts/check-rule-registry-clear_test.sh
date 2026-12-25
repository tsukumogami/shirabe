#!/usr/bin/env bash
# check-rule-registry-clear_test.sh -- clear_plain in check-rule-registry.sh
# against rule-registry.sh, whose lookup it stands in for.
#
# check-rule-registry.sh asks rule-registry.sh only about the entries
# clear_plain leaves over, so an entry cleared wrongly is a broken rule nobody
# reports. Here both answer for every entry, of this repository's registry and
# of a scratch one full of broken entries, and an entry that is cleared while
# rule-registry.sh refuses it, or while its text isn't clean, fails.
#
# Usage: bash scripts/check-rule-registry-clear_test.sh
set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
REPO_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/.." && pwd -P)
CHECK="$SCRIPT_DIR/check-rule-registry.sh"
HELPER="$SCRIPT_DIR/rule-registry.sh"
PASS=0 FAIL=0
pass() { PASS=$((PASS + 1)); echo "ok: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; [ $# -lt 2 ] || printf '  %s\n' "$2"; }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-rule-registry-clear.XXXXXX") || exit 1
T=$(CDPATH='' cd -P -- "$T" && pwd -P)
trap 'rm -rf "$T"' EXIT

CTL=$(printf '[\001-\010\013-\037\177]')
# sound <root> <id>: rule-registry.sh resolves the entry, and its text holds no
# marker line and no control character but tab: what check 4 asks of it.
sound() {
    "$HELPER" --root "$1" text "$2" > "$T/text" 2>/dev/null || return 1
    ! LC_ALL=C grep -qE '^::shirabe-rule(-end)?::' "$T/text" && ! LC_ALL=C grep -q "$CTL" "$T/text"
}
# cleared <root>: the ids clear_plain clears, into $T/cleared.
cleared() { "$CHECK" --root "$1" --cleared > "$T/cleared" || echo "exit $?" > "$T/cleared"; }

# ---------------------------------------------------------------- this repository

cleared "$REPO_ROOT"
jq -r '.rules[] | select(.status == "active") | .id' "$REPO_ROOT/references/rule-registry.json" > "$T/active"
wrong=""
while IFS= read -r id; do
    sound "$REPO_ROOT" "$id" || wrong="$wrong $id"
done < "$T/cleared"
stray=$(LC_ALL=C sort "$T/cleared" | LC_ALL=C comm -23 - <(LC_ALL=C sort "$T/active"))
n=$(wc -l < "$T/cleared" | tr -d ' ') all=$(wc -l < "$T/active" | tr -d ' ')
if [ "$n" -gt 0 ] && [ -z "$wrong$stray" ]; then
    pass "every cleared rule of this repository is active and sound ($n of $all cleared)"
else
    fail "every cleared rule of this repository is active and sound" "$n cleared; refused:$wrong; not active: $stray"
fi
# An entry left over costs eight processes, so a registry that mostly falls
# through has lost what clear_plain is for: teach it the new field or form.
if [ $((n * 2)) -gt "$all" ]; then
    pass "most active rules of this repository are cleared"
else
    fail "most active rules of this repository are cleared" "$n of $all"
fi

# ---------------------------------------------------------------- broken entries

R="$T/repo"
mkdir -p "$R/references" "$R/docs/dir" "$T/outside"
printf '%s\n' 'alpha one' 'middle' 'omega one' 'twice' 'twice' 'both ends here' 'back\slash \d "q"' \
    'mark open' '::shirabe-rule::x/y' 'mark close' 'ctl open' > "$R/docs/a.md"
printf 'bell \007 here\n' >> "$R/docs/a.md"
printf '%s\n' 'ctl close' 'tab	inside' 'again' 'x' 'again' 'close' 'caf\303\251' >> "$R/docs/a.md"
printf 'no newline at the end' > "$R/docs/b.md"
# Clean to its last line, so a range that runs on is refused for that alone.
printf "%s\n" "clean start" "clean middle" "clean end" > "$R/docs/c.md"
: > "$R/docs/empty.md"
echo 'outside text' > "$T/outside/o.md"
ln -s a.md "$R/docs/link.md"
ln -s "$T/outside" "$R/docs/out"
ln -s dir "$R/docs/in"
echo 'linked dir text' > "$R/docs/dir/d.md"
REG="$R/references/rule-registry.json"

# entry <want> <id> <text json> [jq edit]: one entry. <want> says what must
# happen to it: `clear` is sound and cleared, `refuse` is unsound and left,
# `leave` is sound to rule-registry.sh but a form clear_plain leaves over.
: > "$T/entries"
: > "$T/want"
entry() {
    jq -cn --arg id "$2" --argjson text "$3" "{id: \$id, status: \"active\", text: \$text} | ${4:-.}" >> "$T/entries" \
        || fail "fixture $2"
    printf '%s %s\n' "$1" "$2" >> "$T/want"
}
A='"path": "docs/a.md"'
entry clear  t/one-line        "{$A, \"first\": \"alpha one\"}"
entry clear  t/range           "{$A, \"first\": \"alpha one\", \"last\": \"omega one\"}"
entry clear  t/empty-last      "{$A, \"first\": \"alpha one\", \"last\": \"\"}"
entry clear  t/same-line       "{$A, \"first\": \"both ends\", \"last\": \"here\"}"
entry clear  t/backslash       "{$A, \"first\": \"back\\\\slash \\\\d \\\"q\\\"\"}"
entry clear  t/tab-in-text     "{$A, \"first\": \"inside\"}"
entry clear  t/no-newline      '{"path": "docs/b.md", "first": "no newline"}'
entry clear  t/after-marker    "{$A, \"first\": \"mark close\", \"last\": \"ctl open\"}"
entry refuse t/no-first        "{$A, \"first\": \"not there\"}"
entry refuse t/first-twice     "{$A, \"first\": \"twice\"}"
entry refuse t/twice-in-range  "{$A, \"first\": \"again\", \"last\": \"close\"}"
entry refuse t/twice-later     "{$A, \"first\": \"again\", \"last\": \"x\"}"
entry refuse t/no-last         '{"path": "docs/c.md", "first": "clean start", "last": "not there"}'
entry refuse t/last-before     '{"path": "docs/c.md", "first": "clean end", "last": "clean start"}'
entry refuse t/regexp-anchor   "{$A, \"first\": \"al.ha one\"}"
entry refuse t/empty-first     "{$A, \"first\": \"\"}"
entry refuse t/first-missing   "{$A}"
entry refuse t/empty-file      '{"path": "docs/empty.md", "first": "x"}'
entry refuse t/no-file         '{"path": "docs/gone.md", "first": "x"}'
entry refuse t/a-directory     '{"path": "docs/dir", "first": "x"}'
entry refuse t/dot-dot         '{"path": "docs/../../outside/o.md", "first": "outside text"}'
entry refuse t/dot-dot-inside  '{"path": "docs/../docs/a.md", "first": "alpha one"}'
entry refuse t/dot             '{"path": "docs/./a.md", "first": "alpha one"}'
entry refuse t/absolute        "{\"path\": \"$T/outside/o.md\", \"first\": \"outside text\"}"
entry refuse t/link-file       '{"path": "docs/link.md", "first": "alpha one"}'
entry refuse t/link-outside    '{"path": "docs/out/o.md", "first": "outside text"}'
entry refuse t/empty-path      '{"path": "", "first": "x"}'
# Each field missing, empty and of another type. Where a field is empty, the
# ones after it would pass in its place.
entry refuse t/empty-path-file '{"path": "", "first": "docs/a.md", "last": "alpha one"}'
entry refuse t/path-missing    '{"first": "docs/a.md", "last": "alpha one"}'
entry refuse t/path-null       '{"path": null, "first": "docs/a.md", "last": "alpha one"}'
entry refuse t/path-number     '{"path": 7, "first": "docs/a.md", "last": "alpha one"}'
entry refuse t/path-list       '{"path": ["docs/a.md"], "first": "alpha one"}'
entry refuse t/empty-first-last "{$A, \"first\": \"\", \"last\": \"alpha one\"}"
entry refuse t/first-null      "{$A, \"first\": null, \"last\": \"alpha one\"}"
entry refuse t/first-number    "{$A, \"first\": 7}"
entry refuse t/first-list      "{$A, \"first\": [\"alpha one\"]}"
entry refuse t/last-number     "{$A, \"first\": \"alpha one\", \"last\": 7}"
entry refuse t/last-list       "{$A, \"first\": \"alpha one\", \"last\": [\"omega one\"]}"
entry leave  t/last-false      "{$A, \"first\": \"alpha one\", \"last\": false}"
entry refuse t/text-missing    null 'del(.text)'
entry refuse t/text-empty      '{}'
entry refuse t/text-number     7
entry refuse t/text-list       '["docs/a.md", "alpha one"]'
entry refuse t/status-empty    "{$A, \"first\": \"alpha one\"}" '.status = ""'
entry refuse t/status-null     "{$A, \"first\": \"alpha one\"}" '.status = null'
entry refuse t/status-true     "{$A, \"first\": \"alpha one\"}" '.status = true'
entry refuse t/status-list     "{$A, \"first\": \"alpha one\"}" '.status = ["active"]'
entry refuse t/no-text         null
entry refuse t/text-string     '"docs/a.md"'
entry refuse t/marker-in-range "{$A, \"first\": \"mark open\", \"last\": \"mark close\"}"
entry refuse t/control-char    "{$A, \"first\": \"ctl open\", \"last\": \"ctl close\"}"
entry refuse t/retired         "{$A, \"first\": \"alpha one\"}" '.status = "retired"'
entry refuse t/no-status       "{$A, \"first\": \"alpha one\"}" 'del(.status)'
entry refuse t/Bad-Id          "{$A, \"first\": \"alpha one\"}"
entry leave  t/unknown-field   "{$A, \"first\": \"alpha one\"}" '.scope = "x"'
entry leave  t/unknown-in-text "{$A, \"first\": \"alpha one\", \"nth\": 2}"
entry leave  t/tab-in-anchor   "{$A, \"first\": \"tab\\tinside\"}"
entry leave  t/null-last       "{$A, \"first\": \"alpha one\", \"last\": null}"
entry leave  t/link-dir-inside '{"path": "docs/in/d.md", "first": "linked dir text"}'
entry leave  t/double-slash    '{"path": "docs//a.md", "first": "alpha one"}'
# Entries with no usable id: rule-registry.sh can't be asked for one, so the
# comparison of the whole cleared list below is what covers them.
for edit in 'del(.id)' '.id = ""' '.id = null' '.id = 7' '.id = ["t/one-line"]'; do
    jq -cn "{id: \"t/x\", status: \"active\", text: {$A, first: \"alpha one\"}} | $edit" >> "$T/entries" \
        || fail "fixture $edit"
done
jq -s '{rules: .}' "$T/entries" > "$REG"

# The registry as a whole is judged once: rule-registry.sh's answer to every
# entry, and the cleared list beside it.
cleared "$R"
while read -r want id; do
    s=no c=no
    ! sound "$R" "$id" || s=yes
    ! grep -qxF -- "$id" "$T/cleared" || c=yes
    case "$want" in clear) exp="yes yes" ;; refuse) exp="no no" ;; *) exp="yes no" ;; esac
    if [ "$s $c" = "$exp" ]; then
        pass "$id: $want"
    else
        fail "$id: $want" "sound: $s, cleared: $c"
    fi
done < "$T/want"
sed -n 's/^clear //p' "$T/want" | LC_ALL=C sort > "$T/expected"
if LC_ALL=C sort "$T/cleared" | cmp -s - "$T/expected"; then
    pass "nothing else is cleared, an entry with no usable id included"
else
    fail "nothing else is cleared, an entry with no usable id included" "$(LC_ALL=C sort "$T/cleared" | diff - "$T/expected")"
fi

# ---------------------------------------------------------------- broken registries

# whole <label> <id>: a registry in which rule-registry.sh refuses <id>, which
# is otherwise plain, and nothing may clear it.
whole() {
    cleared "$R"
    if sound "$R" "$2"; then
        fail "$1" "rule-registry.sh accepts $2, so the case shows nothing"
    elif grep -qxF -- "$2" "$T/cleared"; then
        fail "$1" "$2 is cleared"
    else
        pass "$1"
    fi
}
good=$(jq -c '.rules[0]' "$REG")
jq -n --argjson g "$good" '{rules: [$g, $g]}' > "$REG"
whole "an id used twice is not cleared" t/one-line
jq -n --argjson g "$good" '{rules: [$g, ($g | .status = "retired")]}' > "$REG"
whole "an id a retired entry also uses is not cleared" t/one-line
jq -n --argjson g "$good" '{rules: [$g]}, {rules: []}' > "$REG"
whole "a registry of two JSON documents clears nothing" t/one-line
jq -n --argjson g "$good" '{rules: [$g, "text"]}' > "$REG"
whole "a registry with an entry that is no object clears nothing" t/one-line
jq -n --argjson g "$good" '{rules: {a: $g}}' > "$REG"
whole "a registry whose rules are no list clears nothing" t/one-line
jq -n --argjson g "$good" '{rule: [$g]}' > "$REG"
whole "a registry with no rules field clears nothing" t/one-line
jq -n --argjson g "$good" '[$g]' > "$REG"
whole "a registry that is a bare list clears nothing" t/one-line
printf '{"rules": [%s' "$good" > "$REG"
whole "a registry that does not parse clears nothing" t/one-line
rm -f "$REG"
whole "a registry that is missing clears nothing" t/one-line

echo "check-rule-registry-clear_test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
