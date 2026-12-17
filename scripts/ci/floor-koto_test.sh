#!/usr/bin/env bash
# floor-koto_test.sh -- scripts/ci/floor-koto.sh against stand-in koto
# binaries: a hosted run goes on only when the koto on PATH is exactly the
# floor, a local run goes on either way and says which it was, and the
# command's own exit status is the script's.
#
# Usage: bash scripts/ci/floor-koto_test.sh
set -uo pipefail
. "$(dirname "$0")/../lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
WRAP="$HERE/floor-koto.sh"

T=$(mktemp -d "${TMPDIR:-/tmp}/floor-koto-test.XXXXXX") || exit 1
cleanup() { rm -rf "$T"; }
ktg_on_exit cleanup

PASSED=0
FAILED=0
pass() { PASSED=$((PASSED + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAILED=$((FAILED + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

# stand_in <name> <version line>: a directory holding a `koto` whose
# `version` prints the line (nothing, and exit 1, when the line is empty).
stand_in() {
    mkdir -p "$T/$1" || exit 1
    if [ -n "$2" ]; then
        printf '#!/bin/sh\n[ "$1" = version ] && { echo "%s"; exit 0; }\nexit 97\n' "$2" > "$T/$1/koto"
    else
        printf '#!/bin/sh\nexit 1\n' > "$T/$1/koto"
    fi
    chmod +x "$T/$1/koto"
}

# run <stand-in> <hosted: true or empty> <floor or empty> <command>...: sets
# OUT and RC. The command leaves a marker file when it runs.
run() {
    local dir=$1 hosted=$2 floor=$3
    shift 3
    rm -f "$T/ran"
    OUT=$(
        if [ -n "$floor" ]; then export KOTO_FLOOR_RELEASE=$floor; else unset KOTO_FLOOR_RELEASE; fi
        if [ -n "$hosted" ]; then export GITHUB_ACTIONS=$hosted; else unset GITHUB_ACTIONS; fi
        PATH="$T/$dir:$PATH" bash "$WRAP" "$@" 2>&1
    )
    RC=$?
}

stand_in floor "koto 0.1.2 (abc1234 2026-01-01T00:00:00Z)"
stand_in vfloor "koto v0.1.2"
stand_in newer "koto 0.9.0 (abc1234 2026-01-01T00:00:00Z)"
stand_in silent ""

name="a hosted run on the floor runs the command and prints both versions"
run floor true 0.1.2 touch "$T/ran"
case "$RC:$OUT" in
    0:"koto floor: 0.1.2; koto on PATH: 0.1.2 ("*)
        if [ -e "$T/ran" ]; then pass "$name"; else fail "$name" "the command did not run"; fi ;;
    *) fail "$name" "exit $RC: $OUT" ;;
esac

name="a version line with a v prefix reads as the same release"
run vfloor true 0.1.2 touch "$T/ran"
if [ "$RC" = 0 ] && [ -e "$T/ran" ]; then pass "$name"; else fail "$name" "exit $RC: $OUT"; fi

name="a hosted run on a newer koto fails and runs nothing"
run newer true 0.1.2 touch "$T/ran"
case "$RC:$OUT" in
    1:*"koto on PATH is 0.9.0, expected exactly the floor, 0.1.2; nothing ran"*)
        if [ -e "$T/ran" ]; then fail "$name" "the command ran"; else pass "$name"; fi ;;
    *) fail "$name" "exit $RC: $OUT" ;;
esac

name="a hosted run whose koto prints no version fails and runs nothing"
run silent true 0.1.2 touch "$T/ran"
case "$RC:$OUT" in
    1:*"koto on PATH is absent, expected exactly the floor, 0.1.2"*)
        if [ -e "$T/ran" ]; then fail "$name" "the command ran"; else pass "$name"; fi ;;
    *) fail "$name" "exit $RC: $OUT" ;;
esac

name="a local run on a newer koto runs the command and says it is no floor run"
run newer "" 0.1.2 touch "$T/ran"
case "$RC:$OUT" in
    0:*"koto on PATH is 0.9.0, not the floor, 0.1.2; this is a local run"*)
        if [ -e "$T/ran" ]; then pass "$name"; else fail "$name" "the command did not run"; fi ;;
    *) fail "$name" "exit $RC: $OUT" ;;
esac

# The stand-in floor is spelled through a variable in the expected line:
# scripts/koto-minimum-consistency_test.sh reads this file too, and takes the
# wrapper's skip line with a version written into it as a statement of
# shirabe's koto minimum.
STAND_IN_FLOOR=0.1.2
name="a local run of a --floor-only command on a newer koto skips it and exits 87"
run newer "" "$STAND_IN_FLOOR" --floor-only touch "$T/ran"
case "$RC:$OUT" in
    87:"SUITE-SKIPPED: this needs koto $STAND_IN_FLOOR exactly and the koto on PATH is 0.9.0; nothing ran")
        if [ -e "$T/ran" ]; then fail "$name" "the command ran"; else pass "$name"; fi ;;
    *) fail "$name" "exit $RC: $OUT" ;;
esac

name="a hosted run of a --floor-only command on a newer koto still fails"
run newer true 0.1.2 --floor-only touch "$T/ran"
if [ "$RC" = 1 ] && [ ! -e "$T/ran" ]; then pass "$name"; else fail "$name" "exit $RC: $OUT"; fi

name="a --floor-only command runs on the floor, hosted or not"
run floor "" 0.1.2 --floor-only touch "$T/ran"
if [ "$RC" = 0 ] && [ -e "$T/ran" ]; then pass "$name"; else fail "$name" "exit $RC: $OUT"; fi

name="the command's exit status is the script's"
run floor true 0.1.2 sh -c 'exit 7'
if [ "$RC" = 7 ]; then pass "$name"; else fail "$name" "exit $RC: $OUT"; fi

name="a command that skips itself passes its 87 and its SUITE-SKIPPED: line up"
run floor true 0.1.2 sh -c 'echo "SUITE-SKIPPED: no docker here"; exit 87'
if [ "$RC" = 87 ] && [ "$(printf '%s\n' "$OUT" | tail -n 1)" = "SUITE-SKIPPED: no docker here" ]; then pass "$name"; else fail "$name" "exit $RC: $OUT"; fi

# With no KOTO_FLOOR_RELEASE the floor is the repository's own, read through
# assert-koto-floor.sh --print-floor.
REAL=$(bash "$REPO/scripts/assert-koto-floor.sh" --print-floor 2>/dev/null)
stand_in real "koto $REAL (abc1234 2026-01-01T00:00:00Z)"
name="without KOTO_FLOOR_RELEASE the floor is the one assert-koto-floor.sh prints"
run real true "" touch "$T/ran"
case "$RC:$OUT" in
    0:"koto floor: $REAL; koto on PATH: $REAL ("*)
        if [ -n "$REAL" ] && [ -e "$T/ran" ]; then pass "$name"; else fail "$name" "floor [$REAL], or the command did not run"; fi ;;
    *) fail "$name" "exit $RC: $OUT" ;;
esac
name="without KOTO_FLOOR_RELEASE a hosted run on another koto still fails"
run newer true "" touch "$T/ran"
if [ "$RC" = 1 ] && [ ! -e "$T/ran" ]; then pass "$name"; else fail "$name" "exit $RC: $OUT"; fi

name="a floor that is not a release number is refused"
run floor true "0.1.2; rm" touch "$T/ran"
case "$RC:$OUT" in
    1:*"cannot read the koto floor"*)
        if [ -e "$T/ran" ]; then fail "$name" "the command ran"; else pass "$name"; fi ;;
    *) fail "$name" "exit $RC: $OUT" ;;
esac

name="no command is a usage error"
run floor true 0.1.2
case "$RC:$OUT" in
    2:*"usage: floor-koto.sh"*) pass "$name" ;;
    *) fail "$name" "exit $RC: $OUT" ;;
esac

printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" = 0 ]
