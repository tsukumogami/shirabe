#!/usr/bin/env bash
# check-undecided_test.sh -- does check-undecided.sh's own deadline (the
# watcher kt() forks on a host without timeout(1)) stay safe under its EXIT
# trap?
#
# kt() forks a watcher for each koto read and kills it as soon as koto
# answers. A subshell bash has just forked keeps the caller's traps until it
# runs its first command; a TERM in that window runs the caller's
# `rm -rf "$tmp"` while the caller still reads from "$tmp". A watcher killed
# before its own TERM trap is set also leaves its sleep running.
#
# Both checks run check-undecided.sh on the testdata/undecided fixture with a
# PATH that has no timeout(1), so kt() takes the watcher path, and with koto
# as an exported shell function, so each background read returns in
# microseconds and the watcher is killed right after its fork:
#
#   - 4 callers make 50 calls each at once; every call must print
#     `undecided: ok`. At the base code some calls lost their scratch
#     directory and printed a koto read error or a missing part instead.
#   - a `sleep` on PATH records each sleep's pid; once the calls end, none may
#     still be running. With the fix most watchers are stopped before they
#     reach their sleep, so a second phase makes koto take 0.05s, the
#     watchers do start their sleeps, and the check requires at least 10 of
#     them to have started before it counts the survivors.
#
# Usage: bash skills/decision/scripts/check-undecided_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 the harness could not run.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -u
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P)
CHECK="$SCRIPT_DIR/check-undecided.sh"
FIX="$SCRIPT_DIR/testdata/undecided"
BASH_BIN=$(command -v bash)
REAL_SLEEP=$(command -v sleep)
CALLERS=4
CALLS=50

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || suite_skip "jq is not on PATH"

T=$(mktemp -d "${TMPDIR:-/tmp}/check-undecided-test.XXXXXX") || exit 2
T=$(cd -P "$T" && pwd -P) || exit 2
cleanup() {
    if [ -s "$T/sleeps" ]; then
        while read -r p; do kill -KILL "$p" 2>/dev/null; done < "$T/sleeps"
    fi
    case "$T" in */check-undecided-test.*) rm -rf "$T" ;; esac
}
ktg_on_exit cleanup

# A PATH holding only what check-undecided.sh runs, and no timeout(1).
mkdir -p "$T/bin" "$T/out"
for tool in jq mktemp grep sed rm awk; do
    p=$(command -v "$tool") || suite_skip "$tool is not on PATH"
    ln -s "$p" "$T/bin/$tool"
done
cat > "$T/bin/sleep" <<EOF
#!$BASH_BIN
echo \$\$ >> "$T/sleeps"
exec "$REAL_SLEEP" "\$@"
EOF
chmod +x "$T/bin/sleep"
: > "$T/sleeps"

# koto: the fixture's files by key name, from builtins only.
export CU_FIX="$FIX"
koto() {
    local f="$CU_FIX/${4##*/}" l
    [ -z "${CU_DELAY:-}" ] || "$CU_SLEEP" "$CU_DELAY"
    case "$1 $2" in
        "context exists") [ -f "$f" ] ;;
        "context get") while IFS= read -r l || [ -n "$l" ]; do printf '%s\n' "$l"; done < "$f" ;;
        "context list") return 0 ;;
        *) return 1 ;;
    esac
}
export -f koto
export CU_SLEEP="$REAL_SLEEP"

PATH="$T/bin" "$BASH_BIN" -c 'command -v timeout' >/dev/null 2>&1 \
    && { echo "the test PATH still has timeout(1)" >&2; exit 2; }

# A name no koto session can have is refused before koto runs, so every koto
# gives the same answer (tsukumogami/shirabe#2953). The stand-in logs each call.
NK="$T/no-koto"
mkdir -p "$NK"
printf '#!/bin/sh\necho "$*" >> "%s/calls"\nexit 1\n' "$NK" > "$NK/koto"
chmod +x "$NK/koto"
for n in .x _x a/b "$(printf '%0256d' 0)"; do
    rm -f "$NK/calls"
    NK_OUT=$(unset -f koto; PATH="$NK:$PATH" "$BASH_BIN" "$CHECK" "$n" work/report.md 2>&1)
    NK_RC=$?
    if [ "$NK_RC" -eq 2 ] && [ ! -e "$NK/calls" ] && grep -qF -- "usage: $n is not a session name" <<<"$NK_OUT"; then
        pass "a check on the name [${n:0:8}] (${#n} bytes): exit 2, no koto call"
    else
        fail "a check on the name [${n:0:8}] (${#n} bytes): exit $NK_RC (want 2), koto calls [$(cat "$NK/calls" 2>/dev/null)]: ${NK_OUT:0:300}"
    fi
done

caller() {
    local i=0 out
    while [ "$i" -lt "$CALLS" ]; do
        out=$(PATH="$T/bin" "$BASH_BIN" "$CHECK" s work/report.md 2>&1)
        [ "$out" = "undecided: ok" ] || printf '%s\n' "${out%%$'\n'*}"
        i=$((i + 1))
    done
}

echo "--- the watcher under the caller's EXIT trap: $CALLERS callers, $CALLS calls each"
c=0
while [ "$c" -lt "$CALLERS" ]; do
    caller > "$T/out/$c" &
    c=$((c + 1))
done
wait
lost=$(cat "$T/out"/* | grep -c .)
if [ "$lost" -eq 0 ]; then
    pass "every one of $((CALLERS * CALLS)) concurrent calls kept its scratch directory and printed undecided: ok"
else
    fail "$lost of $((CALLERS * CALLS)) calls lost their scratch directory to a killed watcher running the caller's EXIT trap; first: $(sed -n 1p "$T"/out/*)"
fi

# The calls above stop most watchers before they fork their sleep. A koto that
# takes 0.05s lets each watcher reach its sleep first, so these calls show the
# sleep is stopped with the watcher.
c=0
while [ "$c" -lt 2 ]; do
    CALLS=10 CU_DELAY=0.05 caller > "$T/out/slow.$c" &
    c=$((c + 1))
done
wait

# A stray sleep is one still running once every call has returned; the
# watcher's sleep is $DEADLINE (10s) long, so a short pause tells a stray from
# one being reaped.
"$REAL_SLEEP" 1
started=$(grep -c . "$T/sleeps")
alive=0
while read -r p; do
    kill -0 "$p" 2>/dev/null && alive=$((alive + 1))
done < "$T/sleeps"
if [ "$started" -lt 10 ]; then
    fail "only $started watcher sleeps started, too few to tell whether a killed watcher stops its sleep"
elif [ "$alive" -eq 0 ]; then
    pass "no watcher's sleep outlived it ($started sleeps started)"
else
    fail "a killed watcher left $alive orphaned sleeps behind, of $started started"
fi

echo
echo "check-undecided_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
