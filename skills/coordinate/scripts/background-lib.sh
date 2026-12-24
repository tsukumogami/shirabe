# shellcheck shell=bash
# background-lib.sh -- sourced by the scripts koto runs in the background as a
# state's default action (report-questions.sh, pick-facts.sh): the wait for
# the run koto started, and the count of the runs that ended badly.
#
# koto stops a foreground action at 30 seconds; a background one gets the
# template's `timeout_secs`. The tick that starts it answers an `__action__`
# condition `running`, nothing wakes a coordinator when it ends (koto's
# `retry_after_secs` is only a number), and the tick after a run that ended
# badly starts it again, for ever. So each script has a --hold that waits in
# one call, and gives up by itself after MAX_TRIES bad runs in one visit.
#
# Expects PROG, HERE and SESSION, and state-common.sh sourced.
#
# coordinate.md's directives and references/loop.md say this number in words.
MAX_TRIES=3

# bg_hold <state> <at-most> <process pattern>: wait for the run koto started in
# the background for this visit to <state>, say in one line how the wait ended,
# and exit 0. It returns when that run has ended, at once when it already has
# or when none was started, and after <at-most> seconds at the latest. When
# koto's runner is gone but the work it started lives on (koto says
# `orphaned`), it waits for that too, found in the process list by <process
# pattern> (an awk regular expression) and the session's name, since koto
# records only the runner's pid. It reads the run's files and changes nothing,
# so it can be run again.
bg_hold() {
    local state=$1 at_most=$2 pattern=$3 runs run pid end n
    runs=$(bash "$HERE/coord-log.sh" action-runs --session "$SESSION" --state "$state") \
        || { echo "this visit's runs can't be read, so there is nothing to wait on: tick"; exit 0; }
    run=$(printf '%s' "$runs" | jq -r '.run')
    [ -n "$run" ] || { echo "no background run in this visit: tick"; exit 0; }
    run="$(printf '%s' "$runs" | jq -r '.dir')/runs/$run"
    pid=$(jq -r '.runner_pid // empty' "$run/run.json" 2>/dev/null)
    end=$((SECONDS + at_most))
    while [ ! -f "$run/result.json" ]; do
        # A runner that is gone with no result is a lost run, and the tick says
        # so, but only once nothing it started is left.
        { [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; } || bg_alive "$pattern" \
            || { [ -f "$run/result.json" ] && break; echo "the run's runner is gone: tick"; exit 0; }
        [ "$SECONDS" -lt "$end" ] || { echo "still running after $at_most seconds: tick"; exit 0; }
        sleep 1
    done
    # The runner writes the result just before it exits, and koto calls the
    # run running until then.
    n=0
    while [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && [ "$n" -lt 20 ]; do sleep 0.1; n=$((n + 1)); done
    echo "the run has ended: tick"
    exit 0
}

# bg_alive <process pattern>: whether a process of this session's background
# run still runs. A --hold is not one, and passing over every line that says
# --hold passes over this awk too.
bg_alive() {
    ps -A -ww -o args= 2>/dev/null | awk -v s="$SESSION" -v p="$1" '
        /--hold/ { next }
        { i = index($0, s); if (!i || substr($0, i + length(s), 1) ~ /[A-Za-z0-9._-]/) next }
        $0 ~ p { found = 1 }
        END { exit !found }'
}

# bg_tries <state>: this visit's bad runs, however they ended (coord-log.sh
# action-runs; an earlier visit's don't count). Sets TRIES, their number
# (empty when they can't be counted); SPENT, 1 once there are MAX_TRIES of them
# and when they can't be counted, so an unreadable count can't start the tries
# over for ever; ENTRY and ENTERED, the visit; and STOPPED, the part the last
# bad run named before it ended (reading, below), empty when that run named
# none, whatever an earlier one said.
bg_tries() {
    local runs
    # shellcheck disable=SC2034 # read by the script that sources this
    SPENT=0 TRIES= ENTRY= ENTERED= STOPPED=
    if runs=$(bash "$HERE/coord-log.sh" action-runs --session "$SESSION" --state "$1") \
            && TRIES=$(printf '%s' "$runs" | jq -er '.failed | numbers') \
            && ENTRY=$(printf '%s' "$runs" | jq -er '.entry') && ENTERED=$(printf '%s' "$runs" | jq -er '.entered'); then
        [ "$TRIES" -lt "$MAX_TRIES" ] || SPENT=1
        STOPPED=$(printf '%s' "$runs" | jq -r '.stderr' | sed -n "s/^$PROG: reading //p" | tail -1)
    else
        echo "$PROG: this visit's failed runs can't be counted, so they are taken as spent" >&2
        # shellcheck disable=SC2034
        SPENT=1 TRIES=
    fi
}

# reading <part>: names, on stderr, the part a run is about to take, so a run
# that is stopped or fails there has said where.
reading() { echo "$PROG: reading $1" >&2; }
