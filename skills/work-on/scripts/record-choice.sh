#!/usr/bin/env bash
# record-choice.sh -- for /work-on: record a choice the run made inside a
# state on both records, the state-choice log and the decision ladder.
#
# A choice the run settles inside `analysis` or `implementation` (or any
# state that isn't a covered exit) goes to koto's state-choice log, as it
# always has: `koto decisions record <session> --with-data @<file>`. The
# scrutiny decider's slice (decision-reasons.sh) reads that log. A choice with
# alternatives is also an attempt to decide, so the script then records it
# with `shirabe question attempt`, which puts it where the ladder's readers
# look: `koto decisions attempts`, and, when it is provisional,
# `shirabe question provisional`.
#
# Usage:
#   record-choice.sh <session> <decision.json>
#                    [--what "<a few words of your own on what the choice is about>"]
#                    [--provisional --undo-reason <what undoing would take>]
#
# <decision.json> is the object the run already writes:
# {"choice": ..., "rationale": ..., "alternatives_considered": [...]}.
# --what says what the choice is about, one line. Write a few words yourself;
# don't copy the question's text. --provisional records the attempt
# `provisional` with `--undo cheap`: the evidence didn't settle the choice and
# undoing it touches only the run's own unpublished work
# (references/question-procedure.md). Without it the attempt is `decided`.
#
# Order. The state-choice decision is written first; if koto refuses it, the
# script exits with koto's code and records nothing else, as a bare
# `koto decisions record` would. Only then is the attempt recorded, when
# `alternatives_considered` names at least one alternative.
#
# The attempt's state is `<state>.choice:<visit>`: the state koto reports for
# the decision, then the number of times the session has entered that state,
# counted from the `transitioned` events in its own log (`koto session dir`).
# decide-first-gate.sh matches an attempt to an arrival at decide_first by the
# exact name `<origin>:<count>`, and no origin carries `.choice`, so an
# in-state attempt never stands in for the attempt a covered exit needs.
#
# The text passed to `shirabe question attempt` is the decision's own:
# whitespace in --what, the choice and --undo-reason is collapsed to single
# spaces, and a `;` in the choice or the undo reason becomes `,`, since
# `attempt` refuses a `;` there.
#
# A missed attempt never blocks the run. When the attempt can't be recorded
# (shirabe missing, no --what, the visit unreadable, `attempt` refusing the
# record, or a koto call inside it running past shirabe's 10-second bound),
# the script prints `attempt=not-recorded reason=<why>`, the command to run
# again when there is one, and exits 0. `attempt` refuses `provisional` in a
# session that doesn't read as unattended (KOTO_RUN_MODE=unattended or
# CLAUDE_CODE_SESSION_ATTENDED=0; `--auto` sets neither), and that refusal is
# reported the same way.
#
# Output, one line each:
#   decision=recorded state=<state>
#   attempt=<session>:<id> result=<decided|provisional> state=<state>.choice:<visit>
#   | attempt=none reason=no alternatives considered
#   | attempt=not-recorded reason=<why>   (then, when there is one, retry: <command>)
#
# Exit codes:
#   0   -- the state-choice decision is recorded (whatever became of the attempt)
#   64  -- usage, before any koto call
#   66  -- <decision.json> is missing, unreadable or not a JSON object
#   127 -- jq or koto is missing
#   any other -- koto's own exit code when it refused the state-choice decision
#
# Bash 3.2: no associative arrays, no mapfile.
set -uo pipefail

usage() {
    echo "usage: record-choice.sh <session> <decision.json> [--what \"<a few words of your own on what the choice is about>\"] [--provisional --undo-reason <text>]" >&2
    exit 64
}

[ "$#" -ge 2 ] || usage
WF=$1
FILE=$2
shift 2
case "$WF" in ''|-*) usage ;; esac
WHAT=""
PROVISIONAL=0
UNDO=""
UNDO_SET=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --what) [ "$#" -ge 2 ] || usage; WHAT=$2; shift 2 ;;
        --what=*) WHAT=${1#--what=}; shift ;;
        --provisional) PROVISIONAL=1; shift ;;
        --undo-reason) [ "$#" -ge 2 ] || usage; UNDO=$2; UNDO_SET=1; shift 2 ;;
        --undo-reason=*) UNDO=${1#--undo-reason=}; UNDO_SET=1; shift ;;
        *) usage ;;
    esac
done
if [ "$PROVISIONAL" -eq 1 ] && [ -z "$UNDO" ]; then
    echo "record-choice: --provisional needs --undo-reason, saying what undoing the choice would take" >&2
    exit 64
fi
if [ "$UNDO_SET" -eq 1 ] && [ "$PROVISIONAL" -eq 0 ]; then
    echo "record-choice: --undo-reason goes with --provisional" >&2
    exit 64
fi

command -v jq > /dev/null || { echo "record-choice: jq is not on PATH" >&2; exit 127; }
command -v koto > /dev/null || { echo "record-choice: koto is not on PATH" >&2; exit 127; }
[ -f "$FILE" ] && [ -r "$FILE" ] || { echo "record-choice: cannot read $FILE" >&2; exit 66; }
jq -e 'type == "object"' "$FILE" > /dev/null 2>&1 \
    || { echo "record-choice: $FILE is not a JSON object" >&2; exit 66; }

# one <text>: the text on one line, whitespace collapsed and trimmed.
one() {
    printf '%s' "$1" | tr '\n\r\t' '   ' | sed -e 's/  */ /g' -e 's/^ //' -e 's/ $//'
}

# 1. The state-choice decision, first and as before.
rec=$(koto decisions record "$WF" --with-data "@$FILE")
rc=$?
if [ "$rc" -ne 0 ]; then
    [ -n "$rec" ] && printf '%s\n' "$rec" >&2
    echo "record-choice: koto refused the state-choice decision (exit $rc); nothing was recorded" >&2
    exit "$rc"
fi
STATE=$(printf '%s\n' "$rec" | jq -r '.state // empty')
echo "decision=recorded state=${STATE:-unknown}"

# 2. The attempt, when the choice had alternatives.
n=$(jq '[.alternatives_considered // [] | if type == "array" then .[] else . end
         | select(. != null and . != "")] | length' "$FILE") || n=0
if [ "${n:-0}" -eq 0 ]; then
    echo "attempt=none reason=no alternatives considered"
    exit 0
fi

# not_recorded <why> [<retry command>]: say so, and carry on.
not_recorded() {
    echo "attempt=not-recorded reason=$1"
    [ -n "${2:-}" ] && echo "retry: $2"
    echo "record-choice: the attempt for this choice was not recorded ($1); the state-choice decision is, and the run carries on" >&2
    exit 0
}

[ -n "$STATE" ] || not_recorded "koto did not name the state the decision was recorded in"
command -v shirabe > /dev/null || not_recorded "shirabe is not on PATH"
WHAT=$(one "$WHAT")
[ -n "$WHAT" ] || not_recorded "no --what was given, so the attempt has no question"
CHOSEN=$(one "$(jq -r '.choice // empty | tostring' "$FILE")" | tr ';' ',')
[ -n "$CHOSEN" ] || not_recorded "the decision has no choice"
UNDO=$(one "$UNDO" | tr ';' ',')

DIR=$(koto session dir "$WF") || not_recorded "koto session dir $WF failed"
LOG="$DIR/koto-$WF.state.jsonl"
VISIT=$(jq -rn --arg s "$STATE" \
    '[inputs | select(type == "object" and .type == "transitioned" and .payload.to == $s)] | length' \
    < "$LOG") || VISIT=""
case "$VISIT" in ''|0|*[!0-9]*) not_recorded "could not count the visits to $STATE in $LOG" ;; esac
AT="$STATE.choice:$VISIT"

RESULT=decided
set -- --in "$WF" --what "$WHAT" --result "$RESULT" --state "$AT" --chosen "$CHOSEN"
if [ "$PROVISIONAL" -eq 1 ]; then
    RESULT=provisional
    set -- --in "$WF" --what "$WHAT" --result "$RESULT" --state "$AT" --chosen "$CHOSEN" \
        --undo cheap --undo-reason "$UNDO"
fi
RETRY="shirabe question attempt"
for a in "$@"; do
    RETRY="$RETRY $(printf '%q' "$a")"
done

ERR=$(mktemp "${TMPDIR:-/tmp}/record-choice.XXXXXX") || not_recorded "mktemp failed" "$RETRY"
out=$(shirabe question attempt "$@" 2>"$ERR")
arc=$?
msg=$(head -n 1 "$ERR")
rm -f "$ERR"
if [ "$arc" -ne 0 ]; then
    detail=$(printf '%s\n' "$out" | jq -r '.error | "\(.code // "error")\(if .field then " (" + .field + ")" else "" end): \(.message // "")"')
    [ -n "$detail" ] || detail=$msg
    not_recorded "shirabe question attempt exited $arc: $(one "$detail")" "$RETRY"
fi
id=$(printf '%s\n' "$out" | jq -r '.attempt // empty')
[ -n "$id" ] || not_recorded "shirabe question attempt printed no attempt id" "$RETRY"
echo "attempt=$id result=$RESULT state=$AT"
exit 0
