#!/usr/bin/env bash
# check-bash32-quotes_test.sh -- scripts/check-bash32-quotes.sh.
#
# Each case (check-bash32-quotes.cases) is checked, and also run by the bash at
# hand. On bash 3.2 a refused case must go wrong and a fine one must not, so
# the 3.2 floor (scripts/bash-floor/bash32-quotes.list) proves the check's
# rule; on a later bash both print what the case says. The cases hold the lines
# behind shirabe#2981, shirabe#3048 and shirabe#2940 as they were before their
# fixes. Then the paths, --added over a scratch repository, and the exit codes.
#
# Usage: bash scripts/check-bash32-quotes_test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
CHECK="$HERE/check-bash32-quotes.sh"
CASES="$HERE/check-bash32-quotes.cases"
T=$(mktemp -d "${TMPDIR:-/tmp}/check-bash32-quotes-test.XXXXXX") || exit 1
trap 'case "$T" in */check-bash32-quotes-test.*) rm -rf "$T" ;; esac' EXIT
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
NL=$'\n'

echo "== the cases, checked and run by bash $BASH_VERSION =="
PRELUDE=$(awk -F'\t' '$1 == "prelude" { print $2 }' "$CASES")
n=0
while IFS=$'\t' read -r kind label text want; do
    case "$kind" in refused|fine) n=$((n + 1)) ;; *) continue ;; esac
    text=${text//<NL>/$NL} want=${want//<NL>/$NL}
    printf '%s\n%s\n' "$PRELUDE" "$text" > "$T/f.sh"
    OUT=$("$BASH" "$CHECK" "$T/f.sh" 2>&1); rc=$?
    case "$kind:$rc:$OUT" in
        refused:1:"$T/f.sh:"[0-9]*|fine:0:) ok "$kind: $label" ;;
        *) bad "$kind: $label" "rc=$rc out=$OUT" ;;
    esac
    got=$("$BASH" "$T/f.sh" 2>&1 < /dev/null)
    if [ "$kind" = refused ] && [ "${BASH_VERSINFO[0]}" -lt 4 ]; then
        [ "$got" != "$want" ] && ok "  bash 3.2 breaks it" || bad "  bash 3.2 breaks it: $label" "got the right output"
    else
        [ "$got" = "$want" ] && ok "  this bash reads it whole" || bad "  this bash reads it whole: $label" "want $want, got $got"
    fi
done < "$CASES"
[ "$n" -ge 70 ] && ok "every case was read ($n)" || bad "every case was read" "only $n"

echo "== paths =="
FORM='show "$(pick "{\"a\":1,\"b\":2}")"'
SAFE='facts="{\"a\":1,\"b\":2}"; show "$(pick "$facts")"'
printf '%s\n' '#!/bin/sh' "$SAFE" "$FORM" > "$T/one.sh"
printf '%s\n' "$FORM" > "$T/two.sh"
OUT=$("$BASH" "$CHECK" "$T/one.sh" "$T/two.sh" 2>/dev/null); rc=$?
[ "$rc:$OUT" = "1:$T/one.sh:3: $FORM$NL$T/two.sh:1: $FORM" ] && ok "each site is named by file and line" || bad "each site is named by file and line" "rc=$rc out=$OUT"
OUT=$("$BASH" "$CHECK" "$T/one.sh" 2>&1 >/dev/null)
case "$OUT" in *"build the string in a variable"*) ok "the fix is named" ;; *) bad "the fix is named" "$OUT" ;; esac

echo "== --added =="
R="$T/repo"
g() { git -C "$R" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
added() { OUT=$(cd "$R" && "$BASH" "$CHECK" --added "$@" 2>/dev/null); rc=$?; }
expect() { [ "$rc:$OUT" = "$2" ] && ok "$1" || bad "$1" "rc=$rc out=$OUT"; }
git init -q "$R" || exit 1
printf '%s\n' "$FORM" 'echo a' > "$R/old.sh"
printf '%s\n' 'show "$(pick "{\"a\":1,' '\"b\":2}")"' > "$R/span.sh"
g add -A && g commit -qm base && g branch base
added base HEAD; expect "no change: nothing" "0:"
printf '%s\n' 'echo b' >> "$R/old.sh"
g mv span.sh moved.sh
g add -A && g commit -qm two
added base HEAD; expect "a form already there, in an edited or a moved file, passes" "0:"
printf '%s\n' "$FORM" >> "$R/old.sh"
printf '%s\n' '#!/usr/bin/env bash' "$FORM" > "$R/tool"
printf '%s\n' "$FORM" > "$R/notes.md"
printf '%s\n' "$FORM" > "$R/a name.sh"
g add -A && g commit -qm three
added base HEAD
expect "an added form is named, in a script without .sh too, and not in other files" \
    "1:a name.sh:1: $FORM${NL}old.sh:4: $FORM${NL}tool:2: $FORM"
g rm -q old.sh tool "a name.sh" && g commit -qm four
added base HEAD; expect "a deleted script is not read" "0:"
printf '%s\n' 'show "$(pick "{\"a\":1,' '\"b\":3}")"' > "$R/moved.sh"
g add -A && g commit -qm five
added base HEAD; expect "an edit to the second line of a form names its first" '1:moved.sh:1: show "$(pick "{\"a\":1,'
printf '%s\n' 'A="$(' 'pick "{\"a\":1,\"b\":4}"' ')"' > "$R/wrap.sh"
g add -A && g commit -qm six && g branch six
printf '%s\n' 'show "$(' 'pick "{\"a\":1,\"b\":4}"' ')"' > "$R/wrap.sh"
g add -A && g commit -qm seven
added six HEAD; expect "an added line that puts an old list in a substitution counts" '1:wrap.sh:2: pick "{\"a\":1,\"b\":4}"'
g checkout -q -b later base && printf '%s\n' "$FORM" > "$R/main.sh" && g add -A && g commit -qm main
g checkout -q -b side base && printf 'echo\n' > "$R/s.sh" && g add -A && g commit -qm side
added later side; expect "what the base gained since is not the branch's" "0:"

echo "== errors =="
printf '%s\n' "$FORM" > "$R/a\"b.sh"
g add -A && g commit -qm quoted
added later HEAD; expect "a file name git quotes is an error, not a miss" "2:"
added nowhere HEAD; expect "an unknown base is an error" "2:"
OUT=
"$BASH" "$CHECK" "$T/none.sh" >/dev/null 2>&1; rc=$?; expect "a missing path is an error" "2:"
"$BASH" "$CHECK" >/dev/null 2>&1; rc=$?; expect "no argument is an error" "2:"
mkdir "$T/broken"
cp "$CHECK" "$T/broken/" && echo 'def' > "$T/broken/check-bash32-quotes.py"
"$BASH" "$T/broken/check-bash32-quotes.sh" "$T/one.sh" >/dev/null 2>&1; rc=$?; expect "a reader that can't run is an error, not a site" "2:"
"$BASH" "$CHECK" --what >/dev/null 2>&1; rc=$?; expect "an unknown flag is an error" "2:"

echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
