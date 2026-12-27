# start-stub.sh -- sourced by scripts/doc-criteria_test.sh and
# scripts/doc-criteria-wiring_test.sh to start the stub decider
# (stub-decider.py), wait until it listens, and stop it. bash 3.2 floor.
#
#   start_stub <stub-decider.py> <dir>
#
# Starts the server with its output in <dir>/stub.log, sets STUB_PID, and
# returns 0 as soon as <dir>/port holds the port, which the server writes once
# it listens. A slow machine is given STUB_START_LIMIT seconds by the clock.
# Returns 1, with the reason and the server's output on stderr, when the server
#
#   ended first     at once, with its exit status; STUB_PID is then empty, since
#                   the process id may belong to another process by now;
#   never answered  at the limit; it still runs, and STUB_PID names it. Its
#                   output then holds its stack, which stub-decider.py writes
#                   after 25 seconds: keep the limit above that.
#
#   stop_stub <dir>
#
# For the suite's exit cleanup, before it removes <dir>: stops the server when
# one runs, and prints what it wrote after it had started, a traceback say.

STUB_START_LIMIT=30
STUB_PID=""
STUB_STARTED=""

stub_output() { # <dir>
    if [ -s "$1/stub.log" ]; then
        sed 's/^/    /' "$1/stub.log" >&2
    else
        echo "    (none)" >&2
    fi
}

start_stub() {
    local began=$SECONDS waited rc=0
    python3 -I "$1" "$2" >"$2/stub.log" 2>&1 &
    STUB_PID=$!
    while [ ! -s "$2/port" ]; do
        waited=$((SECONDS - began))
        if ! kill -0 "$STUB_PID" 2>/dev/null; then
            wait "$STUB_PID" || rc=$?
            STUB_PID=""
            echo "the stub decider did not start: it ended with exit status $rc after ${waited}s, before it answered. Its output:" >&2
            stub_output "$2"
            return 1
        fi
        if [ "$waited" -ge "$STUB_START_LIMIT" ]; then
            echo "the stub decider did not start: it never answered, and was still running after ${waited}s (limit ${STUB_START_LIMIT}s). Its output:" >&2
            stub_output "$2"
            return 1
        fi
        sleep 0.1
    done
    STUB_STARTED=1
    return 0
}

stop_stub() {
    [ -z "$STUB_PID" ] || kill "$STUB_PID" 2>/dev/null
    if [ -n "$STUB_STARTED" ] && [ -s "$1/stub.log" ]; then
        echo "the stub decider's output:" >&2
        stub_output "$1"
    fi
    return 0
}
