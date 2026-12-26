#!/usr/bin/env bash
# cancel-reason_test.sh -- does cancel_reason tell a job stopped at its time
# limit from one that was called off, and say so when it can't?
#
# cancel-reason.sh is sourced by ci-cancel-after-merge.sh and ci-relevant.sh,
# whose suites run it through each script. This one sources it against a
# stand-in for gh and checks its answer: each text GitHub writes, a re-run's
# copy of a job, each way a read can fail, the retries, and that its rule is
# head-ci.sh's word for word.
#
# Usage: cancel-reason_test.sh
# Exit codes: 0 all pass, 1 any failed.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
HEAD_CI="$SCRIPT_DIR/../../release/scripts/head-ci.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT+1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT+1)); }
eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1: want [$2], got [$3]"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/cancel-reason-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/dir"

# gh: `api <endpoint>` only. Annotations are $T/notes-<job>.json, a run's jobs
# $T/jobs-<run>.json; <file>.err is an error to answer instead, on every call,
# and <file>.502 how many calls answer 502 first. Calls are logged to $T/log.
{
    printf '#!/usr/bin/env bash\nT="%s"\n' "$T"
    cat <<'EOF'
echo "$*" >> "$T/log"
case "$2" in
    repos/acme/widgets/check-runs/*/annotations\?per_page=100) f=${2#*/check-runs/}; f="$T/notes-${f%%/*}.json" ;;
    repos/acme/widgets/actions/runs/*/jobs\?filter=all\&per_page=100) f=${2#*/runs/}; f="$T/jobs-${f%%/*}.json" ;;
    *) echo "gh stub: unexpected call: $*" >&2; exit 9 ;;
esac
if [ -f "$f.err" ]; then cat "$f.err" >&2; exit 1; fi
if [ -f "$f.502" ]; then
    n=$(cat "$f.502")
    if [ "$n" -gt 0 ]; then echo $((n - 1)) > "$f.502"; echo "gh: Server Error (HTTP 502)" >&2; exit 1; fi
fi
if [ ! -f "$f" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
cat "$f"
EOF
} > "$T/bin/gh"
chmod +x "$T/bin/gh"
PATH="$T/bin:$PATH"
export GH_RETRY_DELAYS="0 0 0"

OPTS_BEFORE="$-:$(set -o | tr -s ' \t' ' ' | tr '\n' ',')"
SOURCED=$(. "$SCRIPT_DIR/cancel-reason.sh" 2>&1)
eq "sourcing prints nothing" "" "$SOURCED"
# shellcheck source=cancel-reason.sh
. "$SCRIPT_DIR/cancel-reason.sh" || { echo "cancel-reason_test: could not source cancel-reason.sh" >&2; exit 1; }
eq "sourcing changes no shell option" "$OPTS_BEFORE" "$-:$(set -o | tr -s ' \t' ' ' | tr '\n' ',')"

LINK=https://github.com/acme/widgets/actions/runs/20/job/500
AT_LIMIT="The job has exceeded the maximum execution time of 45m0s"
GENERIC="The operation was canceled."

fresh() { rm -f "$T"/notes-* "$T"/jobs-* "$T/log"; : > "$T/log"; CANCEL_READS_FAILING=0; }
# notes <job> [<level> <message>]...
notes() {
    local f="$T/notes-$1.json"
    shift
    while [ $# -gt 0 ]; do
        jq -cn --arg l "$1" --arg m "$2" '{annotation_level: $l, message: $m}'
        shift 2
    done | jq -s . > "$f"
}
# job <id> <attempt> <name> <completed>: one job of a run's list.
job() {
    jq -cn --argjson id "$1" --argjson n "$2" --arg name "$3" --arg c "$4" \
        '{id: $id, run_attempt: $n, name: $name, conclusion: "cancelled", started_at: "2026-12-24T10:00:00Z", completed_at: $c}'
}
run_jobs() { jq -s '{total_count: length, jobs: .}' > "$T/jobs-20.json"; }
calls() { grep -c -- "$1" "$T/log"; }
# is <label> <reason> [<text CANCEL_WHY holds>]
is() {
    CANCEL_WHY=stale
    local printed="$T/printed"
    cancel_reason "$T/dir" github.com acme/widgets "${ASK:-$LINK}" > "$printed" 2>&1
    eq "$1: returns 0" 0 "$?"
    eq "$1: prints nothing" "" "$(cat "$printed")"
    eq "$1: $2" "$2" "$CANCEL_REASON"
    if [ "$2" != unknown ]; then
        eq "$1: no why" "" "$CANCEL_WHY"
    else
        case "$CANCEL_WHY" in
            *$'\n'*) fail "$1: the why is more than one line: $CANCEL_WHY" ;;
            *"$3"*) pass "$1: the why says [$3]" ;;
            *) fail "$1: the why lacks [$3]: $CANCEL_WHY" ;;
        esac
    fi
}

# --- the texts ------------------------------------------------------------------
fresh; notes 500 failure "$AT_LIMIT" failure "$GENERIC"
is "at the time limit" limit
eq "a reason found in the annotations takes one read" 1 "$(calls api)"
eq "the read names the host" 1 "$(calls "--hostname github.com")"
fresh; notes 500 failure "The run was canceled by @someone." failure "$AT_LIMIT"
is "at the time limit and called off" limit
for text in "Canceling since a higher priority waiting request for Slow-7 exists" \
    "The run was canceled by @someone." \
    "The run was canceled by @github-actions[bot]." \
    "The run was canceled forcefully by @someone." \
    'The strategy configuration was canceled because "slow.x" failed'; do
    fresh; notes 500 failure "$text" failure "$GENERIC"
    is "[$text]" called-off
done
fresh; notes 500 failure "$GENERIC"
is "the general text alone" unknown "$GENERIC"
fresh; notes 500 failure "$(printf 'The job ran\nlonger than its limit')"
is "a text not known" unknown "The job ran longer than its limit"
# Two pages, the second holding the text.
fresh; notes 500 warning "old"; notes 1 failure "$AT_LIMIT"; cat "$T/notes-1.json" >> "$T/notes-500.json"
is "the text on the second page" limit

# --- no failure annotation, and a re-run's copy --------------------------------
fresh; notes 500 notice "slow runners today"; job 500 1 a e1 | run_jobs
is "no failure annotation" no-reason
fresh; notes 500; notes 400 failure "$AT_LIMIT"
{ job 400 1 a e1; job 450 2 a e1; job 500 3 a e1; job 399 1 b e1; } | run_jobs
is "a copy of a job at its limit" limit
eq "a copy takes three reads" 3 "$(calls api)"
fresh; notes 500; notes 400 failure "The run was canceled by @someone."; { job 400 1 a e1; job 500 2 a e1; } | run_jobs
is "a copy of a job called off" called-off
fresh; notes 500; notes 400 failure "$AT_LIMIT"; { job 400 1 a e0; job 500 2 a e1; } | run_jobs
is "an earlier attempt that ran at another time isn't the job's" no-reason
fresh; notes 500; job 400 1 a e1 | run_jobs
is "a job its run doesn't list" unknown "don't list it"
fresh; notes 500
is "jobs that can't be read" unknown "HTTP 404"
fresh; notes 500; echo "not json" > "$T/jobs-20.json"
is "jobs that don't parse" unknown "don't list it"
fresh; notes 500; { job 400 1 a e1; job 500 2 a e1; } | run_jobs
is "a copy whose first job's annotations can't be read" unknown "check-runs/400/annotations"

# --- reads that fail -------------------------------------------------------------
fresh; echo "gh: Resource not accessible by personal access token (HTTP 403)" > "$T/notes-500.json.err"
is "a refused read" unknown "HTTP 403"
eq "a 403 is read once" 1 "$(calls api)"
fresh; notes 500 failure "$AT_LIMIT"; echo 3 > "$T/notes-500.json.502"
is "a 502 three times, then an answer" limit
fresh; echo 99 > "$T/notes-500.json.502"
is "a 502 on every try" unknown "HTTP 502"
eq "a 502 is tried four times" 4 "$(calls api)"
is "a 502 again in the same script" unknown "HTTP 502"
eq "the next read is tried once" 5 "$(calls api)"
for answer in '' 'not json' '{"message": "odd"}'; do
    fresh; printf '%s' "$answer" > "$T/notes-500.json"
    is "annotations that answer [$answer]" unknown "not a list"
done

# --- links that name no job of the repository ------------------------------------
for ASK in "" "https://github.com/acme/widgets/actions/runs/20" \
    "https://github.com/acme/widgets/actions/runs/20/job/" \
    "https://github.com/acme/widgets/actions/runs/x/job/500" \
    "https://github.com/acme/widgets/actions/runs/20/attempts/2/job/500" \
    "https://github.com/acme/other/actions/runs/20/job/500" \
    "https://ghe.example.com/acme/widgets/actions/runs/20/job/500" \
    "https://ci.example.com/build/500"; do
    fresh
    # An empty ASK stands for the default link, so ask for that one directly.
    if [ -z "$ASK" ]; then
        cancel_reason "$T/dir" github.com acme/widgets ""
        eq "an empty link: unknown" unknown "$CANCEL_REASON"
    else
        is "the link [$ASK]" unknown "names no job"
    fi
    eq "the link [$ASK]: nothing is read" 0 "$(calls api)"
done
ASK=""
cancel_reason "$T/dir" "" "/" "$LINK"
eq "no pull request URL to go by: unknown" unknown "$CANCEL_REASON"
for ASK in "$LINK#step:3:1" "$LINK?pr=7"; do
    fresh; notes 500 failure "$AT_LIMIT"
    is "the link [$ASK]" limit
done
ASK=""

# --- one rule, two copies ----------------------------------------------------------
# rule <file>: the jq lines from the list check to the closing end, unindented.
rule() { sed -n '/if length == 0 or any(/,/^ *end'"'"'/p' "$1" | sed "s/^ *//; s/^end'.*/end/"; }
rule "$SCRIPT_DIR/cancel-reason.sh" > "$T/here"
rule "$HEAD_CI" > "$T/there"
eq "the rule was found in cancel-reason.sh" 7 "$(($(wc -l < "$T/here")))"
if diff "$T/here" "$T/there"; then pass "cancel-reason.sh and head-ci.sh hold the same rule"
else fail "cancel-reason.sh and head-ci.sh hold different rules"; fi

echo "cancel-reason_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
