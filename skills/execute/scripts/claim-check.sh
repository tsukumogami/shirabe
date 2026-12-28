#!/usr/bin/env bash
# claim-check.sh -- /execute reads each plan issue its spawn would start, and
# leaves out an issue held elsewhere (docs/designs/DESIGN-assignment-take-release.md).
#
# The reading is scripts/unit-claim.sh's, one `read --issue <owner/repo#n>`
# per issue, with no --parent: /execute has only the issues' numbers. This
# script assigns nothing and makes no GitHub write, and neither does a spawned
# /work-on child, which is plan-backed and never reaches take_issue.
#
# Usage:
#   claim-check.sh read  --session S (--plan PLAN | --tasks FILE)
#       claim_check's gate. Reads every task whose vars.ISSUE_SOURCE is
#       github (its vars.ISSUE_NUMBER, in the repository the `repos` key
#       names) and writes the session key exec/claims.json: a JSON array, one
#       entry per issue, {task, issue, claim, holders, next}. claim is free,
#       own, held, contested, done, needs-assignment (free, in a repository
#       where the login can't assign issues: unit-claim.sh's exit 14),
#       not-accepted (free or own, but a fault report nobody accepted:
#       scripts/lib/fault-marking.sh) or unreadable (a failed read, that one's
#       included); holders is an array of
#       logins; next is the way forward unit-claim.sh printed, "" for free and
#       own. --plan runs skills/plan/scripts/plan-to-tasks.sh on the PLAN;
#       --tasks takes its output. A task with no GitHub issue (a plan outline
#       or a plan/v2 step) is not read, so a plan-outline run writes [].
#       Prints one `issue= claim= holders=` line per issue, and on stderr the
#       reason and next= of each failed read.
#
#   claim-check.sh spawn --session S --tasks FILE
#       spawn_and_await's filter. Prints the tasks of FILE (plan-to-tasks.sh's
#       array) that may be spawned, as a JSON array on stdout: a task whose
#       issue exec/claims.json reads as anything but free or own is left out,
#       so is a GitHub issue's task exec/claims.json doesn't name
#       (claim=unread: nobody asked whether it may start), and so is every
#       task that waits on a left-out task other than a done one,
#       transitively. A done issue's name is dropped from the waits_on of the
#       tasks after it: its work is finished. One line per left-out task goes
#       to stderr, for the run's report; an unread issue has its number alone:
#         left-out issue=<owner/repo#n> claim=<c> holders=<h,...> next=<the way forward>
#         left-out task=<name> waits-on=<task>
#       With no exec/claims.json (claim_check never ran) it refuses (exit 3).
#
# Exit codes:
#   0   read: every read decided; spawn: the kept tasks were printed
#   2   read: at least one read failed (its entry reads unreadable, and its
#       next= is on stderr); exec/claims.json was written all the same
#   3   exec/claims.json could not be written or read, the tasks could not be
#       computed or parsed, or unit-claim.sh is missing
#   64  usage
#
# Test hooks: UNIT_CLAIM_BIN names the claim reader (scripts/unit-claim.sh),
# KOTO the koto binary.
#
# Requires: bash 3.2+, koto, jq; gh through unit-claim.sh.
set -uo pipefail

PROG=claim-check
HERE=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
ROOT="$HERE/../../.."
UC=${UNIT_CLAIM_BIN:-"$ROOT/scripts/unit-claim.sh"}
# shellcheck source=../../../scripts/lib/fault-marking.sh
. "$ROOT/scripts/lib/fault-marking.sh"
KOTO=${KOTO:-koto}
P2T="$ROOT/skills/plan/scripts/plan-to-tasks.sh"
KEY=exec/claims.json
RE_REPO='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
RE_NUM='^[1-9][0-9]*$'

usage() { echo "$PROG: $*" >&2; sed -n '/^# Usage:/,/^# Exit codes:/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 64; }
die3() { echo "$PROG: $*" >&2; exit 3; }

MODE=${1-}
[ $# -gt 0 ] && shift
SESSION= PLAN= TASKS=
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage "--session needs a value"; SESSION=$2; shift 2 ;;
        --plan) [ $# -ge 2 ] || usage "--plan needs a value"; PLAN=$2; shift 2 ;;
        --tasks) [ $# -ge 2 ] || usage "--tasks needs a value"; TASKS=$2; shift 2 ;;
        *) usage "unknown argument: $1" ;;
    esac
done
[ -n "$SESSION" ] || usage "--session is required"
case "$MODE" in
    read) [ -n "$PLAN$TASKS" ] && [ -z "$PLAN" -o -z "$TASKS" ] || usage "read takes one of --plan and --tasks" ;;
    spawn) [ -n "$TASKS" ] && [ -z "$PLAN" ] || usage "spawn takes --tasks" ;;
    *) usage "a mode is required: read or spawn" ;;
esac
command -v jq > /dev/null || die3 "jq is not on PATH"

T=$(mktemp -d "${TMPDIR:-/tmp}/claim-check.XXXXXX") || die3 "could not make a scratch directory"
trap 'rm -rf "$T"' EXIT

# The tasks, as plan-to-tasks.sh prints them.
if [ -n "$PLAN" ]; then
    bash "$P2T" "$PLAN" > "$T/tasks.json" 2> "$T/p2t.err" \
        || die3 "plan-to-tasks.sh could not read $PLAN: $(tail -3 "$T/p2t.err" | tr '\n' ' ')"
    TASKS="$T/tasks.json"
fi
[ -f "$TASKS" ] || die3 "no tasks file at $TASKS"
jq -e 'type == "array"' "$TASKS" > /dev/null || die3 "$TASKS is not a JSON array of tasks"

if [ "$MODE" = spawn ]; then
    "$KOTO" context exists "$SESSION" "$KEY" > /dev/null \
        || die3 "$KEY is not set in $SESSION: claim_check has not run"
    "$KOTO" context get "$SESSION" "$KEY" > "$T/claims.json" || die3 "koto context get $KEY failed"
    jq -e 'type == "array"' "$T/claims.json" > /dev/null || die3 "$KEY is not a JSON array"
    # out: the left-out task names with why; kept: the rest. A task waiting on
    # a left-out task is left out in turn, until nothing changes.
    jq -c --slurpfile c "$T/claims.json" --arg s "$SESSION" '
        . as $tasks
        | [$tasks[] | select(.vars.ISSUE_SOURCE == "github") | . as $t
            | select(any($c[0][]; .task == $t.name) | not)
            | {task: .name, issue: "\(.vars.ISSUE_NUMBER)", claim: "unread", holders: [],
               next: "read the claims again: claim-check.sh read --session \($s) --plan <the PLAN>, then spawn again"}] as $unread
        | ($unread + [$c[0][] | select(.claim | IN("free", "own") | not)]) as $bad
        | [$bad[] | select(.claim == "done") | .task] as $done
        | def blocker($o): [.waits_on[]? | select(. as $w | ($done | index($w) | not) and ($o | index($w)))][0];
          def grow: [.[].task] as $o
              | [$tasks[] | select(.name as $n | $o | index($n) | not) | {task: .name, waits: blocker($o)} | select(.waits != null)] as $more
              | if ($more | length) == 0 then . else . + $more | grow end;
          [$bad[] | {task, claim: .}] | grow
        | [.[].task] as $o
        | {kept: [$tasks[] | select(.name as $n | $o | index($n) | not)
                  | .waits_on = [(.waits_on // [])[] | select(. as $w | $done | index($w) | not)]],
           out: .}' "$TASKS" > "$T/split.json" 2> "$T/jq.err" \
        || die3 "the tasks could not be filtered: $(tr '\n' ' ' < "$T/jq.err")"
    jq -r '.out[] | if .claim then
            "left-out issue=\(.claim.issue) claim=\(.claim.claim) holders=\(.claim.holders | join(",")) next=\(.claim.next)"
        else "left-out task=\(.task) waits-on=\(.waits)" end' "$T/split.json" >&2
    jq '.kept' "$T/split.json"
    exit 0
fi

# read: the repository the run writes to, for owner/repo#n.
REPO=
if "$KOTO" context exists "$SESSION" repos > /dev/null; then
    REPO=$("$KOTO" context get "$SESSION" repos) || die3 "koto context get repos failed"
    REPO=$(printf '%s' "$REPO" | tr -d '\n\r')
    [[ $REPO =~ $RE_REPO ]] || die3 "the repos key [$REPO] is not owner/repo"
fi

jq -r '.[] | select(.vars.ISSUE_SOURCE == "github") | "\(.name) \(.vars.ISSUE_NUMBER // "")"' "$TASKS" > "$T/issues" \
    || die3 "the tasks could not be read"
echo '[]' > "$T/claims.json"
RC=0
if [ -s "$T/issues" ]; then
    [ -f "$UC" ] || die3 "unit-claim.sh not found at $UC"
fi
line() { sed -n "s/^$1=//p" "$2" | sed -n 1p; }
while read -r NAME NUM; do
    [[ $NUM =~ $RE_NUM ]] || die3 "task $NAME carries no issue number [$NUM]"
    if [ -n "$REPO" ]; then ISSUE="$REPO#$NUM"; else ISSUE="$NUM"; fi
    bash "$UC" read --issue "$ISSUE" > "$T/read" 2> "$T/read.err" < /dev/null
    rc=$?
    REF=$(line issue "$T/read"); [ -n "$REF" ] || REF=$ISSUE
    CLAIM=$(line claim "$T/read"); HOLDERS=$(line holders "$T/read"); NEXT=$(line next "$T/read")
    case "$rc:$CLAIM" in
        0:free|0:own|10:held|10:contested|11:contested|12:done) ;;
        14:free|14:own) CLAIM=needs-assignment ;;
        *)
            RC=2
            echo "$PROG: the claim read of $ISSUE failed: $(line reason "$T/read") $(tr '\n' ' ' < "$T/read.err")" >&2
            [ -n "$NEXT" ] || NEXT="re-run: unit-claim.sh read --issue $ISSUE"
            echo "next=$NEXT" >&2
            CLAIM=unreadable
            ;;
    esac
    case "$CLAIM" in
        free|own)
            NEXT=
            may=0
            fault_may_start "$REF" || may=$?
            case "$may" in
                0) ;;
                1) CLAIM=not-accepted; NEXT=$(fault_refusal 1 "$REF") ;;
                *)
                    RC=2
                    CLAIM=unreadable
                    NEXT=$(fault_refusal "$may" "$REF")
                    echo "$PROG: whether $REF may start work can't be told" >&2
                    echo "next=$NEXT" >&2
                    ;;
            esac
            ;;
    esac
    jq -c --arg t "$NAME" --arg i "$REF" --arg c "$CLAIM" --arg h "$HOLDERS" --arg n "$NEXT" \
        '. + [{task: $t, issue: $i, claim: $c, holders: ($h | split(",") | map(select(. != ""))), next: $n}]' \
        "$T/claims.json" > "$T/claims.new" || die3 "jq failed"
    mv "$T/claims.new" "$T/claims.json"
    printf 'issue=%s claim=%s holders=%s\n' "$REF" "$CLAIM" "$HOLDERS"
done < "$T/issues"

"$KOTO" context add "$SESSION" "$KEY" --from-file "$T/claims.json" > /dev/null || die3 "koto context add $KEY failed"
exit "$RC"
