#!/usr/bin/env bash
# session-name_test.sh -- tests for scripts/lib/session-name.sh, which decides
# whether a string can be the name of a koto session (tsukumogami/shirabe#2953).
#
#   valid names, one character to 255 bytes, with `.`, `_`, `-`, and `~` after
#   a leading letter; refused: the empty name, 256 bytes, a bad first
#   character, `~` after a leading digit, a space, slash, newline, glob
#   character or letter outside ASCII
#
# Every case runs in each of C, C.UTF-8 and en_US.UTF-8 the host has, since
# `[a-z]` also matches other letters under some of them. A host with none but C
# still runs every case there and says so. The caller's locale is left as it was.
#
# Usage: bash scripts/lib/session-name_test.sh
# Exit codes: 0 all pass; 1 a failure. Needs only bash; 3.2 floor.
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=session-name.sh
. "$HERE/session-name.sh"

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

NL='
'
E_ACUTE=$(printf '\303\251')
ARABIC_ONE=$(printf '\331\241')
A255=$(printf '%0255d' 0)
A255=${A255//0/a}

# check <accepts|refuses> <label> <name>
check() {
    local got=refuses
    session_name_ok "$3" && got=accepts
    if [ "$got" = "$1" ]; then ok "$LOC: $1 $2"; else bad "$LOC: $1 $2" "it $got it"; fi
}

cases() {
    check accepts "one letter" a
    check accepts "one digit" 7
    check accepts "a slug" execute-my-topic
    check accepts "upper case, dot and underscore" Scope.my_Topic-1
    check accepts "a leading digit" 1a.b_c-d
    check accepts "a tilde after a leading letter" "scope-t~1"
    check accepts "255 bytes" "$A255"
    check refuses "256 bytes" "a$A255"
    check refuses "the empty name" ""
    check refuses "a tilde after a leading digit" "1a~1"
    check refuses "a leading tilde" "~a"
    check refuses "a leading dash" -a
    check refuses "a leading dot" .a
    check refuses "a leading underscore" _a
    check refuses "a space" "a b"
    check refuses "a slash" a/b
    check refuses "a glob character" 'a*'
    check refuses "a trailing newline" "a$NL"
    check refuses "a newline between two names" "a${NL}b"
    check refuses "a leading newline" "${NL}a"
    check refuses "a letter outside ASCII" "caf$E_ACUTE"
    check refuses "a leading letter outside ASCII" "${E_ACUTE}a"
    check refuses "a digit outside ASCII" "a$ARABIC_ONE"
}

HAVE=$(locale -a 2>/dev/null | tr '[:upper:]' '[:lower:]' | tr -d '-')
RAN=0
for LOC in C C.UTF-8 en_US.UTF-8; do
    if [ "$LOC" != C ]; then
        want=$(printf '%s' "$LOC" | tr '[:upper:]' '[:lower:]' | tr -d '-')
        grep -qxF "$want" <<<"$HAVE" || { echo "note: no $LOC on this host"; continue; }
        RAN=$((RAN + 1))
    fi
    export LC_ALL="$LOC"
    cases
    if [ "$LC_ALL" = "$LOC" ]; then ok "$LOC: the caller's LC_ALL is unchanged"; else bad "$LOC: the caller's LC_ALL is unchanged" "[$LC_ALL]"; fi
done
[ "$RAN" -gt 0 ] || echo "note: no UTF-8 locale here, so every case ran under C only"

echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
