#!/usr/bin/env bash
# case-disabled_test.sh -- scripts/lib/case-disabled.sh.
#
# case_disabled prints exactly `DISABLED <id>: <ref> <reason>` and returns 0
# for both ref forms (`#<n>` and `<owner>/<repo>#<n>`), joins a reason given
# as several words and turns a newline in it into a space. It ends the suite
# with exit 1 and a message naming the bad argument for: a missing argument,
# an empty case id, a case id with a blank or a colon, an empty reason, and a
# ref that breaks the grammar (no number, a leading zero, an option-looking
# part such as --repo or -x, an owner without a repo, a second line). The
# message goes to stderr and nothing reaches stdout. Sourcing it under
# `set -euo pipefail` works, and running it directly is refused.
#
# Usage: bash scripts/lib/case-disabled_test.sh
set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
LIB="$HERE/case-disabled.sh"
PASS=0 FAIL=0
ok() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }

# call <args...>: runs case_disabled in a fresh shell; OUT, ERR and RC.
call() {
    local errf
    errf=$(mktemp "${TMPDIR:-/tmp}/case-disabled-test.XXXXXX") || exit 1
    OUT=$(bash -c 'set -euo pipefail; . "$1"; shift; case_disabled "$@"; echo after' _ "$LIB" "$@" 2>"$errf")
    RC=$?
    ERR=$(cat "$errf")
    rm -f "$errf"
}

accepted() { # accepted <name> <expected stdout> <args...>
    local name=$1 want=$2
    shift 2
    call "$@"
    if [ "$RC" -eq 0 ] && [ "$OUT" = "$want"$'\n'"after" ] && [ -z "$ERR" ]; then ok "$name"
    else bad "$name" "rc=$RC out=[$OUT] err=[$ERR]"; fi
}

refused() { # refused <name> <needle in stderr> <args...>
    local name=$1 needle=$2
    shift 2
    call "$@"
    case "$RC:$OUT:$ERR" in
        1::*"$needle"*) ok "$name" ;;
        *) bad "$name" "rc=$RC out=[$OUT] err=[$ERR], wanted 1, no stdout and \"$needle\"" ;;
    esac
}

echo "== the marker =="
accepted "a #<n> ref prints the marker and returns 0" \
    "DISABLED 15: #2546 races on loaded runners" 15 '#2546' "races on loaded runners"
accepted "an <owner>/<repo>#<n> ref" \
    "DISABLED case-a: tsukumogami/shirabe#7 waits on a fix" case-a tsukumogami/shirabe#7 "waits on a fix"
accepted "owner and repo may hold dots, underscores and dashes" \
    "DISABLED x: a.b_c-d/e.f_g-h#10 r" x a.b_c-d/e.f_g-h#10 r
accepted "a reason given as several words is joined" \
    "DISABLED 3: #1 two words" 3 '#1' two words
accepted "a newline in the reason becomes a space" \
    "DISABLED 3: #1 one two" 3 '#1' "one
two"

echo "== what it refuses =="
refused "two arguments" "needs <case-id> <issue-ref> <reason>" 15 '#2546'
refused "no arguments" "got 0 argument(s)"
refused "an empty case id" "bad case id ''" "" '#1' reason
refused "a case id with a blank" "bad case id 'a b'" "a b" '#1' reason
refused "a case id with a colon" "bad case id 'a:b'" "a:b" '#1' reason
refused "an empty reason" "case 15 needs a reason" 15 '#1' ""
refused "a blank reason" "case 15 needs a reason" 15 '#1' "   "
refused "a ref with no number" "bad issue ref 'shirabe'" 15 shirabe reason
refused "a bare number" "bad issue ref '2546'" 15 2546 reason
refused "a leading zero" "bad issue ref '#0123'" 15 '#0123' reason
refused "a zero" "bad issue ref '#0'" 15 '#0' reason
refused "an option-looking owner" "bad issue ref '--repo/x#1'" 15 --repo/x#1 reason
refused "an option-looking repo" "bad issue ref 'a/-x#1'" 15 a/-x#1 reason
refused "an owner with no repo" "bad issue ref 'tsukumogami#1'" 15 tsukumogami#1 reason
refused "three path parts" "bad issue ref 'a/b/c#1'" 15 a/b/c#1 reason
refused "a ref with a second line" "bad issue ref" 15 "#1
#2" reason
refused "a ref with a trailing blank" "bad issue ref '#1 '" 15 '#1 ' reason

echo "== the library =="
out=$(bash "$LIB" 2>&1); rc=$?
if [ "$rc" -eq 2 ] && case "$out" in *"is a library"*) true ;; *) false ;; esac; then
    ok "running it directly is refused"
else bad "running it directly is refused" "rc=$rc: $out"; fi

echo
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
