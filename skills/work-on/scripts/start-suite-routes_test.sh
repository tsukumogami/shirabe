#!/usr/bin/env bash
# start-suite-routes_test.sh -- what /work-on's implementation state takes for
# a test result, driven by a real koto
# Part of the work-on skill
#
# The state is the shipped one, cut out of work-on.md; the states around it
# are stubs. The results are written by the real start-suite.sh, with the load
# from suite-load-testlib.sh.
#
#   goes on   a pass at HEAD; nothing recorded with left_to_verification, or
#             with none_needed and a reason; a stopped suite, one not started,
#             or a pass on older content with left_to_verification; a failed
#             suite that fails on the base commit too, with left_to_verification
#             and a reason
#   holds     nothing recorded, stopped, not started or older content with no
#             value; none_needed without a reason or beside a started suite; a
#             failed suite, whatever is submitted with it, unless it fails on
#             the base commit too; a result that can't be read; a pass at HEAD
#             on the default branch
#
# Usage: start-suite-routes_test.sh
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed
#   87 -- koto isn't there, so nothing ran

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-fixture.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
PLUGIN_ROOT=$(cd "$SCRIPT_DIR/../../.." && pwd)
TEMPLATE="$PLUGIN_ROOT/skills/work-on/koto-templates/work-on.md"
SUITE="$SCRIPT_DIR/start-suite.sh"
# shellcheck source=suite-load-testlib.sh
. "$SCRIPT_DIR/suite-load-testlib.sh" || exit 1
command -v koto >/dev/null 2>&1 || suite_skip "koto not on PATH"

PASS_COUNT=0
FAIL_COUNT=0
pass() { PASS_COUNT=$((PASS_COUNT + 1)); echo "PASS: $1"; }
fail() { FAIL_COUNT=$((FAIL_COUNT + 1)); echo "FAIL: $1"; }

W=$(mktemp -d) || { echo "FAIL: could not create a temporary directory"; exit 1; }
W=$(cd "$W" && pwd -P)
ktg_on_exit 'rm -rf "$W"'
export HOME="$W/home" XDG_STATE_HOME="$W/state" CLAUDE_CODE_SESSION_ID=routes GIT_CONFIG_NOSYSTEM=1
unset SHIRABE_SUITE_LOAD_LIMIT
mkdir -p "$HOME"
# koto accepts no space or `+` in a variable, and a checkout's path may hold one.
ln -s "$PLUGIN_ROOT" "$W/plugin"
suite_load_stand_in "$W/bin"
export PATH="$W/bin:$PATH"

mkdir -p "$W/repo" && cd "$W/repo" || exit 1
git init -q -b main .
git config user.email t@example.com
git config user.name t
printf '#!/bin/sh\nexit 0\n' > good_test.sh
printf '#!/bin/sh\nexit 1\n' > bad_test.sh
git add . && git commit -q -m one
git checkout -q -b work

FIX="$W/implementation.md"
{
    printf '%s\n' '---' 'name: start-suite-fixture' 'version: "1.0"' \
        'description: The shipped implementation state between stubs.' 'initial_state: implementation' \
        'variables:' '  PLUGIN_ROOT:' '    description: plugin root' '    required: false' \
        '  PROBE_FAR_RULE:' '    description: unused here' '    required: false' '    rebind: true' \
        '    default: ""' 'states:'
    awk '
        $0 == "  implementation:" { found = 1; print; next }
        found && /^  [a-zA-Z_][a-zA-Z0-9_]*:$/ { exit }
        found && /^    (directive_rules|default_action):$/ { skip = 1; next }
        skip && /^    [a-z#]/ { skip = 0 }
        found && !skip { print }' "$TEMPLATE"
    for s in changed_paths_record analysis decide_first "done"; do printf '%s\n' "  $s:" '    terminal: true'; done
    printf '%s\n' '---'
    for s in implementation changed_paths_record analysis decide_first "done"; do printf '%s\n' '' "## $s" '' 'Stub.'; done
} > "$FIX"
unit_ended_fixture "$TEMPLATE" "$FIX"
if ! koto template compile "$FIX" >/dev/null 2>"$W/compile.err"; then
    fail "the fixture compiles: $(tail -n 5 "$W/compile.err")"
    exit 1
fi

N=0
# open: a new session at implementation, its name in S.
open() {
    N=$((N + 1))
    S="routes-$N"
    koto init "$S" --template "$FIX" --var PLUGIN_ROOT="$W/plugin" >/dev/null 2>"$W/init.err" \
        || { fail "koto init $S: $(cat "$W/init.err")"; return 1; }
}
suite() { "$SUITE" run --run "$S" "$@" >/dev/null 2>&1; }
# lands <case> <state> <evidence>: where the run is after the submission.
lands() {
    local at
    printf '%s\n' "$3" > "$W/evidence.json"
    RESP=$(koto next "$S" --with-data "@$W/evidence.json" --no-cleanup 2>"$W/next.err")
    at=$(koto status "$S" 2>/dev/null | jq -r '.current_state // empty')
    if [ "$at" = "$2" ]; then pass "$1: $2"; else fail "$1: at [$at], not $2; $(head -c 400 "$W/next.err")${RESP:0:400}"; fi
}
says() { case "$RESP" in *"$2"*) pass "$1" ;; *) fail "$1: no [$2] in ${RESP:0:600}" ;; esac; }

ALONE='{"implementation_status":"complete"}'
LEFT='{"implementation_status":"complete","local_suites":"left_to_verification"}'
NONE='{"implementation_status":"complete","local_suites":"none_needed"}'
WHY='{"implementation_status":"complete","local_suites":"none_needed","rationale":"only a guide changed"}'
ON=changed_paths_record
HELD=implementation
RERUN='{"implementation_status":"verification_rerun","rationale":"a flake"}'

open && suite -- sh good_test.sh
lands "passed at HEAD" "$ON" "$ALONE"
open && suite -- sh good_test.sh
lands "passed at HEAD, a re-run" "$ON" "$RERUN"

open
lands "nothing recorded" "$HELD" "$ALONE"
says "nothing recorded: the message names the script" "start-suite.sh run --run $S"
says "nothing recorded: the message names left_to_verification" left_to_verification
says "nothing recorded: the message names none_needed" none_needed
lands "nothing recorded, none_needed without a reason" "$HELD" "$NONE"
lands "nothing recorded, none_needed with a reason" "$ON" "$WHY"
open
lands "nothing recorded, left_to_verification" "$ON" "$LEFT"
open
lands "nothing recorded, a re-run" "$ON" "$RERUN"
if [ "$(koto context get "$S" verification_rerun_request)" = "a flake" ]; then
    pass "nothing recorded, a re-run: the reason is kept for verification"
else
    fail "nothing recorded, a re-run: the reason is kept for verification"
fi

open && suite --timeout 1 -- sleep 30
lands "stopped" "$HELD" "$ALONE"
says "stopped: the message says so" "[sleep 30] was stopped"
lands "stopped, none_needed" "$HELD" "$WHY"
lands "stopped, left_to_verification" "$ON" "$LEFT"
open && suite --timeout 1 -- sleep 30
lands "stopped, a re-run" "$ON" "$RERUN"

open
suite_load_set 9.00
suite -- sh good_test.sh
suite_load_set 1.00
lands "not started" "$HELD" "$ALONE"
says "not started: the message says so" "[sh good_test.sh] was not started"
lands "not started, none_needed" "$HELD" "$WHY"
lands "not started, left_to_verification" "$ON" "$LEFT"

open && suite -- sh bad_test.sh
lands "failed" "$HELD" "$ALONE"
lands "failed, left_to_verification" "$HELD" "$LEFT"
lands "failed, none_needed" "$HELD" "$WHY"
lands "failed, a re-run" "$HELD" "$RERUN"
suite -- sh good_test.sh
lands "one failed and one passed" "$HELD" "$LEFT"
lands "failed, and the run asks to stop" decide_first '{"implementation_status":"blocked","rationale":"x"}'

open && suite -- sh good_test.sh
echo more > file && git add file && git commit -q -m two
lands "passed before the last commit" "$HELD" "$ALONE"
suite -- sh good_test.sh
lands "passed again at HEAD" "$ON" "$ALONE"

SAME='{"implementation_status":"complete","local_suites":"left_to_verification","rationale":"bad_test fails without the change too"}'
open && suite -- sh bad_test.sh
lands "failed, with a reason and no base run" "$HELD" "$SAME"
# koto keeps the fields of a submission it held, so this is a new session.
open && git rev-parse main | koto context add "$S" impl_base >/dev/null 2>&1
suite -- sh bad_test.sh
git worktree add -q --detach "$W/base" main
(cd "$W/base" && "$SUITE" run --run "$S" --base -- sh bad_test.sh) >/dev/null 2>&1
lands "failed on the base commit too, submitted alone" "$HELD" "$ALONE"
lands "failed on the base commit too, without a reason" "$HELD" "$LEFT"
lands "failed on the base commit too, none_needed" "$HELD" "$WHY"
lands "failed on the base commit too, with a reason" "$ON" "$SAME"
open && git rev-parse main | koto context add "$S" impl_base >/dev/null 2>&1
suite -- sh bad_test.sh
(cd "$W/base" && "$SUITE" run --run "$S" --base -- sh bad_test.sh) >/dev/null 2>&1
lands "failed on the base commit too, a re-run" "$ON" "$RERUN"

open && suite -- sh good_test.sh
printf '{' > "$XDG_STATE_HOME/shirabe/suites/results/$S/000001/result.json"
lands "a result that can't be read, a re-run" "$HELD" "$RERUN"
lands "a result that can't be read" "$HELD" "$LEFT"
says "a result that can't be read: the message says what to do" "Run that suite again"

git checkout -q main
open && suite -- sh good_test.sh
if "$SUITE" check "$S" >/dev/null 2>&1; then pass "on main, the suites alone would do"; else fail "on main, the suites alone would do"; fi
lands "passed, but on main" "$HELD" "$ALONE"

echo
echo "$PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
