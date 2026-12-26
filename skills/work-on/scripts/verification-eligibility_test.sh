#!/usr/bin/env bash
# verification-eligibility_test.sh -- does a skipped command leave the
# re-run question to the commands that ran?
#
# verification-eligibility.sh decides whether a verification result may be run
# again at the same head. A `skipped-no-signoff` record is neither a pass nor
# a failure, as check-verification.sh reads it, so:
#
#   - beside a failed or timed-out command it doesn't stop a re-run, and the
#     cap on attempts applies as it does without it;
#   - a result where nothing but skips kept it from passing is not eligible,
#     and the reason names the skip, never `passed` and never `unreadable`;
#   - it hides nothing: a runaway, a command that never started and a record
#     nobody can read are still refused with a skip beside them.
#
# run-verification_test.sh holds the cases with no skipped command, the
# ledger's integrity, and the archive and re-run through the supervisor.
#
# Usage: verification-eligibility_test.sh
# Exit codes: 0 all pass, 1 any failed, 2 a missing tool.
#
# Needs only bash and jq: no koto and no repository. Bash 3.2.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
LIB="$SCRIPT_DIR/verification-eligibility.sh"

command -v jq >/dev/null 2>&1 || { echo "verification-eligibility_test: jq is not on PATH" >&2; exit 2; }

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }

WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/verification-eligibility-test.XXXXXX") || exit 2
trap 'rm -rf "$WORKDIR"' EXIT

# shellcheck source=verification-eligibility.sh
. "$LIB" || { echo "verification-eligibility_test: could not source verification-eligibility.sh" >&2; exit 1; }

HEAD_SHA=1111111111111111111111111111111111111111
MB=2222222222222222222222222222222222222222

# One record of each kind, in the shape run-verification.sh writes.
# rec <id> <outcome> <exit_status> [<flag set true>]
rec() {
    jq -cn --arg id "$1" --arg o "$2" --argjson x "$3" --arg f "${4:-}" '
        {id: $id, exit_status: $x, timed_out: false, runaway: false, not_started: false, outcome: $o}
        | if $f == "" then . else .[$f] = true end'
}
PASSED=$(rec ok passed 0)
FAILED=$(rec bad failed 3)
LIMIT=$(rec slow timed-out-limit 143 timed_out)
INSIDE=$(rec form timed-out-inside 1)
SKIP1=$(rec sig-a skipped-no-signoff null)
SKIP2=$(rec sig-b skipped-no-signoff null)

# result <dir> <status> <record>...: a result.json in $WORKDIR/<dir>; sets RESULT.
result() {
    local dir="$WORKDIR/$1" status=$2
    shift 2
    mkdir -p "$dir"
    RESULT="$dir/result.json"
    printf '%s\n' "$@" | jq -s --arg h "$HEAD_SHA" --arg mb "$MB" --arg st "$status" \
        '{schema: "shirabe-verification-result/v1", head: $h, merge_base: $mb, status: $st, detail: "", commands: .}' \
        > "$RESULT"
}

# ledger <lines>: a ledger with that many attempts at the pair; sets LEDGER.
ledger() {
    local i=0
    LEDGER="$WORKDIR/ledger.$1"
    : > "$LEDGER"
    while [ "$i" -lt "$1" ]; do
        i=$((i + 1))
        jq -cn --arg h "$HEAD_SHA" --arg mb "$MB" --argjson n "$i" \
            '{attempt: $n, folder: $n, head: $h, merge_base: $mb, commands: []}' >> "$LEDGER"
    done
}
ledger 0; NONE_SPENT=$LEDGER
ledger 1; ONE_SPENT=$LEDGER
ledger 2; CAP_SPENT=$LEDGER

# expect <label> <ledger> <want>: verification_eligibility's line for RESULT.
expect() {
    local got
    got=$(verification_eligibility "$RESULT" "$2")
    if [ "$got" = "$3" ]; then pass "$1: $3"
    else fail "$1: [$got], want [$3]"; fi
}
# expect_exit <label> <want>: verification_gate_exit's line for RESULT.
expect_exit() {
    local got
    got=$(verification_gate_exit "$RESULT")
    if [ "$got" = "$2" ]; then pass "$1: gate exit $2"
    else fail "$1: gate exit [$got], want [$2]"; fi
}

echo "--- a failed or timed-out command beside skipped ones"
result failed "done" "$PASSED" "$FAILED" "$SKIP1" "$SKIP2"
expect "a failure, a pass and two skips" "$NONE_SPENT" eligible
expect "a failure, a pass and two skips, one attempt archived" "$ONE_SPENT" eligible
expect "a failure, a pass and two skips, the cap spent" "$CAP_SPENT" over-cap
expect "a failure and skips with no ledger file" "$WORKDIR/no-ledger" "ineligible unreadable"
expect_exit "a failure, a pass and two skips" 1
result limit "done" "$SKIP1" "$LIMIT" "$PASSED"
expect "a stop at the timeout and a skip" "$NONE_SPENT" eligible
expect "a stop at the timeout and a skip, the cap spent" "$CAP_SPENT" over-cap
expect_exit "a stop at the timeout and a skip" 5
result inside "done" "$INSIDE" "$SKIP1"
expect "a timeout inside the command and a skip" "$NONE_SPENT" eligible
expect_exit "a timeout inside the command and a skip" 5
result both "done" "$LIMIT" "$FAILED" "$SKIP1"
expect "a failure, a timeout and a skip" "$NONE_SPENT" eligible
expect_exit "a failure, a timeout and a skip" 1

# A command stopped at its limit after it had shown a failure is recorded
# `failed` with timed_out still true: a failure, never a skip or a timeout.
STOPPED=$(rec cut failed 143 timed_out)
result stopped "done" "$PASSED" "$STOPPED" "$SKIP1"
expect "a failure shown before a stop, and a skip" "$NONE_SPENT" eligible
expect "a failure shown before a stop, and a skip, the cap spent" "$CAP_SPENT" over-cap
expect_exit "a failure shown before a stop, and a skip" 1

echo "--- nothing but skips kept the result from passing"
result skips "done" "$PASSED" "$SKIP1" "$SKIP2"
expect "a pass and two skips" "$NONE_SPENT" "ineligible skipped-no-signoff"
expect "a pass and two skips, the cap spent" "$CAP_SPENT" "ineligible skipped-no-signoff"
result all-skips "done" "$SKIP1"
expect "a skip alone" "$NONE_SPENT" "ineligible skipped-no-signoff"
# The outcome decides, as it does for the verdict: a skip that somehow holds
# an exit status is still a skip.
result skip-zero "done" "$PASSED" "$(rec sig-a skipped-no-signoff 0)"
expect "a skip recorded with exit status 0 is no pass" "$NONE_SPENT" "ineligible skipped-no-signoff"
result skip-three "done" "$PASSED" "$(rec sig-a skipped-no-signoff 3)"
expect "a skip recorded with exit status 3 is no failure" "$NONE_SPENT" "ineligible skipped-no-signoff"
result skip-three-limit "done" "$LIMIT" "$(rec sig-a skipped-no-signoff 3)"
expect_exit "a skip recorded with exit status 3 beside a timeout is no failure" 5
result passes "done" "$PASSED"
expect "a pass alone" "$NONE_SPENT" "ineligible passed"

echo "--- a unit whose definition the commit changes: neither a pass nor a failure"
CHANGED=$(rec redefined definition-changed null)
result changed "done" "$PASSED" "$CHANGED"
expect "a pass and a changed unit" "$NONE_SPENT" "ineligible definition-changed"
result changed-skip "done" "$PASSED" "$SKIP1" "$CHANGED"
expect "a pass, a skip and a changed unit" "$NONE_SPENT" "ineligible definition-changed"
result changed-failed "done" "$FAILED" "$CHANGED"
expect "a failure beside a changed unit" "$NONE_SPENT" eligible
expect "a failure beside a changed unit, the cap spent" "$CAP_SPENT" over-cap
expect_exit "a failure beside a changed unit" 1
result changed-limit "done" "$LIMIT" "$CHANGED"
expect "a timeout beside a changed unit" "$NONE_SPENT" eligible
result changed-zero "done" "$PASSED" "$(rec redefined definition-changed 0)"
expect "a changed unit recorded with exit status 0 is no pass" "$NONE_SPENT" "ineligible definition-changed"
result changed-flagged "done" "$FAILED" "$(rec redefined definition-changed null not_started)"
expect "a changed unit flagged not_started" "$NONE_SPENT" "ineligible not-started"
GOT=$(jq -r "$VE_RECORD_JQ $VE_KIND_JQ kind" <<<"$CHANGED")
if [ "$GOT" = failed ]; then pass "an earlier attempt's changed unit holds a later skip of the check"
else fail "an earlier attempt's changed unit reads as [$GOT], so a later skip of the check may pass"; fi

echo "--- a stop at the total budget beside a skip"
result budget timed-out "$SKIP1" "$LIMIT"
jq -cn '{invocations: [{id: "sig-a"}, {id: "slow"}]}' > "$WORKDIR/budget/run.json"
expect "a budget stop with nothing unstarted" "$NONE_SPENT" eligible
result budget-short timed-out "$SKIP1" "$LIMIT"
jq -cn '{invocations: [{id: "sig-a"}, {id: "slow"}, {id: "later"}]}' > "$WORKDIR/budget-short/run.json"
expect "a budget stop that left a command unstarted" "$NONE_SPENT" "ineligible not-started"

echo "--- a skip hides nothing"
result runaway "done" "$FAILED" "$SKIP1" "$(rec storm failed 137 runaway)"
expect "a runaway beside a failure and a skip" "$NONE_SPENT" "ineligible runaway"
result not-started "done" "$FAILED" "$SKIP1" "$(rec gone failed null not_started)"
expect "a command that never started beside a failure and a skip" "$NONE_SPENT" "ineligible not-started"
result skip-flagged "done" "$FAILED" "$(rec sig-a skipped-no-signoff null not_started)"
expect "a skip flagged not_started" "$NONE_SPENT" "ineligible not-started"
UNKNOWN=$(rec odd no-such-outcome null)
result unknown "done" "$FAILED" "$SKIP1" "$UNKNOWN"
expect "an outcome nobody knows beside a failure and a skip" "$NONE_SPENT" "ineligible unreadable"
result unknown-skip "done" "$SKIP1" "$UNKNOWN"
expect "an outcome nobody knows beside a skip" "$NONE_SPENT" "ineligible unreadable"
result broken "done" "$FAILED" "$SKIP1"
printf '{"status": "done", "commands": [' > "$RESULT"
expect "a result cut off partway" "$NONE_SPENT" "ineligible unreadable"

echo
echo "verification-eligibility_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
