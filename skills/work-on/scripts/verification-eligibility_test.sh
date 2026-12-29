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
# It also says which checks a fix round may not carry
# (verification_carry_history): the cases go through every outcome an attempt
# can hold, attempts with no result, and a history that can't be read.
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

# --- a fix round's carry reads the attempts at this head ------------------------------------
#
# verification_carry_history on hand-made head directories: a check whose newest
# attempt at the pair didn't pass runs again, and so does one whose history
# can't be read; a check no attempt ran keeps its carry.

# head_of <name>: an empty head directory and ledger; sets HD and HL.
head_of() {
    HD="$WORKDIR/hist-$1"
    HL="$HD/ledger"
    mkdir -p "$HD/attempts"
    : > "$HL"
}
# ran_as <n> <merge-base> <invocation>...: attempts/<n>/run.json, as --start
# copies it there.
ran_as() {
    local n=$1 mb=$2
    shift 2
    mkdir -p "$HD/attempts/$n"
    printf '%s\n' "$@" | jq -s --arg h "$HEAD_SHA" --arg mb "$mb" --argjson n "$n" \
        '{head: $h, merge_base: $mb, attempt: $n, invocations: .}' > "$HD/attempts/$n/run.json"
}
# archived <n> <record>...: attempt <n>'s result, with its ledger line.
archived() {
    local n=$1
    shift
    mkdir -p "$HD/attempts/$n"
    printf '%s\n' "$@" | jq -s --arg h "$HEAD_SHA" --arg mb "$MB" \
        '{head: $h, merge_base: $mb, status: "done", commands: .}' > "$HD/attempts/$n/result.json"
    jq -c --argjson n "$n" '{attempt: $n, folder: $n, head, merge_base,
        commands: [.commands[] | {id, exit_status, timed_out}]}' "$HD/attempts/$n/result.json" >> "$HL"
}
# noted <n> <state> [<merge-base>]: the note a supervisor leaves.
noted() {
    mkdir -p "$HD/attempts/$1"
    jq -cn --arg h "$HEAD_SHA" --arg mb "${3:-$MB}" --arg s "$2" \
        '{head: $h, merge_base: $mb, state: $s, commands: []}' > "$HD/attempts/$1/units.json"
}
INV_C='{"id": "c", "check": "c"}'
INV_C_CARRIED='{"id": "c", "check": "c", "carried": {"outcome": "carried"}}'
OPEN_C='[{"check": "c", "id": "c", "base": null}]'
# again <label> <want> [<open>]: the checks that run again, each as
# `<check>: <why>`, joined by `; `; empty for none.
again() {
    local got
    if verification_carry_history "$HD" "$HL" "$HEAD_SHA" "$MB" "${3:-$OPEN_C}"; then
        got=$(jq -r 'map("\(.check): \(.why)") | join("; ")' <<<"$VE_RERUN")
    else
        got="returned non-zero"
    fi
    if [ "$got" = "$2" ]; then pass "$1: ${2:-carried}"
    else fail "$1: [$got], want [$2]"; fi
}

echo "--- the carry: what each outcome of the newest attempt does"
head_of none
again "no attempt at this commit" ""
# outcome <label> <record> <want>
outcome() {
    head_of "$1"
    archived 1 "$2" "$FAILED"
    again "$1" "$3"
}
outcome passed "$(rec c passed 0)" ""
outcome carried "$(rec c carried 0)" ""
outcome failed "$(rec c failed 3)" "c: it failed in attempt 1 at this commit"
outcome timed-out-limit "$(rec c timed-out-limit 143 timed_out)" "c: it timed out in attempt 1 at this commit"
outcome timed-out-inside "$(rec c timed-out-inside 1)" "c: it timed out in attempt 1 at this commit"
outcome skipped "$(rec c skipped-no-signoff null)" "c: attempt 1 at this commit skipped it for want of a sign-off"
outcome definition-changed "$(rec c definition-changed null)" \
    "c: attempt 1 at this commit did not count it, since the commit changes its definition or nothing shows that it doesn't"
outcome runaway "$(rec c failed 137 runaway)" "c: it failed in attempt 1 at this commit"
outcome not-started "$(rec c failed null not_started)" "c: it could not start in attempt 1 at this commit"
outcome unknown "$(rec c no-such-outcome 0)" "c: attempt 1 at this commit gives it an outcome this script does not know"
outcome no-record "$PASSED" "c: attempt 1 at this commit has no record of it"
ran_as 1 "$MB" '{"id": "ok", "check": "ok"}'
again "no record, and run.json shows the attempt never had it" ""

echo "--- the carry: the newest result of each check decides, not the newest attempt"
head_of newer-pass
archived 1 "$(rec c failed 3)"
archived 2 "$(rec c passed 0)" "$FAILED"
again "failed, then passed" ""
head_of newer-fail
archived 1 "$(rec c passed 0)" "$FAILED"
archived 2 "$(rec c failed 3)"
again "passed, then failed" "c: it failed in attempt 2 at this commit"
head_of past-carried
archived 1 "$(rec c failed 3)"
archived 2 "$(rec c carried 0)" "$FAILED"
again "failed, then carried" "c: it failed in attempt 1 at this commit"
head_of ten
archived 9 "$(rec c failed 3)"
archived 10 "$(rec c passed 0)" "$FAILED"
again "attempt 10 is newer than attempt 9" ""
# Attempt 2 was cut off before anything ran, or had only carried the check:
# attempt 1's failure still counts.
head_of cut-waiting
archived 1 "$(rec c failed 3)"
noted 2 waiting
again "failed, then cut off before anything ran" "c: it failed in attempt 1 at this commit"
head_of cut-carried
archived 1 "$(rec c failed 3)"
ran_as 2 "$MB" "$INV_C_CARRIED"
noted 2 answered
again "failed, then cut off in an attempt that carried it" "c: it failed in attempt 1 at this commit"
head_of cut-before
archived 1 "$(rec c failed 3)"
ran_as 2 "$MB" '{"id": "ok", "check": "ok"}' "$INV_C"
noted 2 answered
again "failed, then cut off before reaching it" \
    "c: attempt 2 at this commit was to run it and has no result: it was stopped, or its result is gone"
head_of two-checks
archived 1 "$(rec c failed 3)" "$(rec d failed 3)"
archived 2 "$(rec c passed 0)" "$(rec d carried 0)" "$FAILED"
again "each check has its own newest result" "d: it failed in attempt 1 at this commit" \
    '[{"check": "c", "id": "c", "base": null}, {"check": "d", "id": "d", "base": null}]'

echo "--- the carry: an attempt with no result"
head_of moved
ran_as 1 "$MB" "$INV_C"
noted 1 answered
again "a result moved aside" \
    "c: attempt 1 at this commit was to run it and has no result: it was stopped, or its result is gone"
head_of moved-carried
ran_as 1 "$MB" "$INV_C_CARRIED"
noted 1 running
again "a result moved aside, the check only carried in it" ""
head_of waiting
ran_as 1 "$MB" "$INV_C"
noted 1 waiting
again "an attempt stopped before anything ran" ""
head_of other-pair
noted 1 answered 3333333333333333333333333333333333333333
again "an attempt for another merge-base" ""
head_of other-pair-run
ran_as 1 3333333333333333333333333333333333333333 "$INV_C"
again "an attempt for another merge-base, by its run.json" ""
# Attempts made before run.json was copied into each folder.
head_of old
noted 1 answered
again "an older attempt with no run.json of its own" \
    "c: attempt 1 at this commit has no result, and nothing left of it says which checks it ran"
ran_as 1 "$MB" "$INV_C_CARRIED"
mv "$HD/attempts/1/run.json" "$HD/run.json"
again "an older attempt whose run.json is still in the head directory" ""
rm -rf "$HD/attempts/1"
jq -c '.invocations = [{id: "c", check: "c"}]' "$HD/run.json" > "$HD/run.new"
mv "$HD/run.new" "$HD/run.json"
again "the whole attempt folder moved away" \
    "c: attempt 1 at this commit was to run it and has no result: it was stopped, or its result is gone"
printf '{"attempt": ' > "$HD/run.json"
again "a damaged run.json" \
    "c: the newest attempt at this commit has no result, and nothing left of it says which checks it ran"

echo "--- the carry: a history that can't be read, or disagrees with the ledger"
head_of damaged
archived 1 "$(rec c passed 0)" "$FAILED"
printf '{"commands": [' > "$HD/attempts/1/result.json"
again "a damaged result" "c: the result of attempt 1 at this commit can not be read"
: > "$HD/attempts/1/result.json"
again "an empty result" "c: the result of attempt 1 at this commit can not be read"
rm "$HD/attempts/1/result.json"
ln -s "$HD/no-such-file" "$HD/attempts/1/result.json"
again "a result that is a dead link" "c: the result of attempt 1 at this commit can not be read"
head_of differs
archived 1 "$(rec c passed 0)" "$FAILED"
sed 's/"exit_status":0/"exit_status":3/' "$HL" > "$HD/ledger.new"
again_ledger=$HL
HL="$HD/ledger.new"
again "a result with other facts than its line" "c: the ledger and the result of attempt 1 at this commit disagree"
HL="$WORKDIR/empty-ledger"
: > "$HL"
again "a result the ledger does not name" "c: the ledger and the result of attempt 1 at this commit disagree"
HL=$again_ledger
rm -rf "$HD/attempts/1"
again "a ledger line whose folder is gone" \
    "c: attempt 1 at this commit has no result, and nothing left of it says which checks it ran"
echo 'not json' >> "$HL"
again "a ledger that does not parse" "c: the ledger of the attempts at this commit can not be read"
HL="$WORKDIR/no-ledger"
again "no ledger file" "c: the ledger of the attempts at this commit can not be read"
again "nothing to carry reads no history" "" "[]"

echo "--- the carry: a result still in the head directory, as a plan finds it"
head_of current
result hist-current "done" "$(rec c failed 3)"
printf '%s\n' "$INV_C" | jq -s --arg h "$HEAD_SHA" --arg mb "$MB" \
    '{head: $h, merge_base: $mb, attempt: 1, invocations: .}' > "$HD/run.json"
noted 1 answered
again "a failure not archived yet" "c: it failed in attempt 1 at this commit"
result hist-current "done" "$(rec c passed 0)"
again "a pass not archived yet" ""
result hist-current dirty-tree
again "a dirty-tree result is of no attempt" \
    "c: attempt 1 at this commit was to run it and has no result: it was stopped, or its result is gone"

result hist-current removal-running
noted 1 waiting
again "a removal-running result is of no attempt, and nothing ran in it" ""

echo "--- the carry: an attempt stopped by a signal while it waited to start"
# The supervisor leaves a result with no commands, and the note still says
# waiting. The attempt counts only while that result is in place.
head_of stopped-waiting
ran_as 1 "$MB" "$INV_C"
noted 1 waiting
cp "$HD/attempts/1/run.json" "$HD/run.json"
result hist-stopped-waiting supervisor-error
again "stopped while it waited, its result in place" "c: attempt 1 at this commit has no record of it"
rm "$RESULT"
again "stopped while it waited, its result moved aside" ""
head_of stopped-later
archived 1 "$(rec c failed 3)"
ran_as 2 "$MB" "$INV_C"
noted 2 waiting
cp "$HD/attempts/2/run.json" "$HD/run.json"
result hist-stopped-later supervisor-error
again "failed, then stopped while it waited, the result in place" "c: attempt 2 at this commit has no record of it"
rm "$RESULT"
again "failed, then stopped while it waited, the result moved aside" "c: it failed in attempt 1 at this commit"

echo "--- the carry: when jq itself fails"
head_of broken
archived 1 "$(rec c passed 0)" "$FAILED"
carry_text_was=$(declare -f carry_text)
carry_text() { echo '{'; }
again "an attempt whose texts don't reach jq" "c: attempt 1 at this commit can not be read" 2>/dev/null
eval "$carry_text_was"
again "the same attempt, read as it is" ""
again "a list of open checks that isn't JSON" "returned non-zero" "not json" 2>/dev/null

echo "--- the carry: the round's base is kept only when the failed attempt had it"
OPEN_BASE='[{"check": "c", "id": "c", "base": "b1"}]'
# base_kept <label> <want>
base_kept() {
    verification_carry_history "$HD" "$HL" "$HEAD_SHA" "$MB" "$OPEN_BASE"
    if [ "$(jq -c 'map(.keep_base)' <<<"$VE_RERUN")" = "$2" ]; then pass "$1: keep_base $2"
    else fail "$1: [$VE_RERUN], want keep_base $2"; fi
}
head_of base
archived 1 "$(rec c failed 3)"
ran_as 1 "$MB" '{"id": "c", "check": "c", "verify_base": "b1"}'
base_kept "failed on the round's base" "[true]"
ran_as 1 "$MB" "$INV_C"
base_kept "failed in a full run" "[false]"
rm "$HD/attempts/1/run.json"
base_kept "failed, and nothing says on what base" "[false]"

echo
echo "verification-eligibility_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
