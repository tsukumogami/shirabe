#!/usr/bin/env bash
# resume-route.sh -- resume_read's route: the event wait took, as an exit code
# (docs/designs/current/DESIGN-coordinator-authority-on-resume.md, Decision 1).
#
# Every wait edge goes to resume_read, writing the event it matched as
# resume_event (and, on the failure edge, the event's unit as resume_unit).
# resume_read reads authority once and then routes on this script's exit code
# to the handler the event reached from wait before resume_read existed. One
# command gate carries the event because koto's compiler requires every pair
# of a state's transitions to share a field with disjoint values, which one
# context-matches gate per event can't give.
#
# The code for each event, fixed (coordinate.md's resume_read arms carry the
# word as a comment):
#   report 10  progress 11  leg 12  quiet 13  decision 14  deferral 15
#   merged 16  misbehavior 17  retire 18  off-path 19  answer 20
#   evidence 21  raise 22  landed 23  failure 24  failure-no-unit 25
#   resume 26  moved 27  redispatch 28  end 29  checks 30  director-hold 31
# A failure whose carried unit has no non-space character exits 25, which
# resume_read routes back to wait: koto counts an empty unit as present, and
# a failure that names no milestone has nothing to reopen.
#
# Usage: resume-route.sh --session S
# Exit codes: the event's code; 2 resume_event can't be read; 3 resume_event
# is missing or names no event (no arm, so resume_read stays gate-blocked);
# 64 usage.
set -uo pipefail

SESSION=
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || exit 64; SESSION=$2; shift 2 ;;
        *) exit 64 ;;
    esac
done
[[ $SESSION =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || exit 64
KOTO=${KOTO_BIN:-koto}

E=$(mktemp "${TMPDIR:-/tmp}/resume-route.XXXXXX") || exit 2
trap 'rm -f "$E"' EXIT

# read_key <key>: the key's text on stdout; 1 when the session holds no such
# key, 2 when the read failed.
read_key() {
    local out
    if out=$("$KOTO" context get "$SESSION" "$1" < /dev/null 2> "$E"); then
        printf '%s' "$out"; return 0
    fi
    "$KOTO" context exists "$SESSION" "$1" < /dev/null > /dev/null 2>&1 && return 2
    return 1
}

EVENT=$(read_key resume_event); rc=$?
case $rc in
    0) ;;
    1) echo "resume-route: the session holds no resume_event" >&2; exit 3 ;;
    *) echo "resume-route: resume_event couldn't be read: $(head -c 300 "$E")" >&2; exit 2 ;;
esac

case $EVENT in
    report) exit 10 ;;
    progress) exit 11 ;;
    leg) exit 12 ;;
    quiet) exit 13 ;;
    decision) exit 14 ;;
    deferral) exit 15 ;;
    merged) exit 16 ;;
    misbehavior) exit 17 ;;
    retire) exit 18 ;;
    off-path) exit 19 ;;
    answer) exit 20 ;;
    evidence) exit 21 ;;
    raise) exit 22 ;;
    landed) exit 23 ;;
    failure)
        UNIT=$(read_key resume_unit); rc=$?
        [ $rc -le 1 ] || { echo "resume-route: resume_unit couldn't be read: $(head -c 300 "$E")" >&2; exit 2; }
        [[ $UNIT =~ [^[:space:]] ]] && exit 24
        exit 25 ;;
    resume) exit 26 ;;
    moved) exit 27 ;;
    redispatch) exit 28 ;;
    end) exit 29 ;;
    checks) exit 30 ;;
    director-hold) exit 31 ;;
    *) echo "resume-route: resume_event names no event wait takes" >&2; exit 3 ;;
esac
