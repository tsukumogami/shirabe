# shellcheck shell=bash
# closing-testlib.sh -- sourced by the /execute and /work-on suites that drive a
# run to an ending past the closing step (scripts/run-close.sh).
#
#   closed_run <session>
#       Run from the session's checkout. Leaves the session as a run whose
#       worktree is closed and whose run-end brief is written: the baseline
#       the opener records, and the head and brief the run records later. A
#       fixture branch is pushed nowhere and has no pull request to name, so
#       those two are put in place here. run-close_test.sh covers the real
#       ones.
#
#   before_closing <execute template> > <copy>
#       The template as it was before it had closing_check and run_brief, with
#       each edge into closing_check back on the ending it led to. koto pins a
#       run to the template it was opened with, so a run opened then still
#       calls today's scripts from these states.
#
# bash 3.2, POSIX awk.

CLOSING_LIB_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

closed_run() {
    local head
    head=$(git rev-parse HEAD) || return 1
    bash "$CLOSING_LIB_DIR/../run-close.sh" baseline "$1" || return 1
    printf '%s\n' "$head" | koto context add "$1" closing_head >/dev/null || return 1
    printf 'event: end\n' | koto context add "$1" brief/brief.md >/dev/null || return 1
    printf '%s\n' "$head" | koto context add "$1" closing_brief_head >/dev/null
}

before_closing() {
    awk '
        function outcome() {
            if (!owed) return
            print "        context_assignments:"
            print "          outcome: ready-awaiting-merge"
            owed = 0
        }
        /^---$/ { fences++; outcome(); drop = 0; print; next }
        fences == 1 && /^  [a-z_]+:$/ {
            outcome()
            state = $1
            drop = (state == "closing_check:" || state == "run_brief:")
        }
        fences >= 2 && /^## / { drop = ($2 == "closing_check" || $2 == "run_brief") }
        drop { next }
        owed && /^      [-#]/ { outcome() }
        fences == 1 && /^      - target: closing_check$/ {
            # merge_route leads here twice: to merge, then to wait.
            if (state == "merge_route:" && !merging++) {
                print "      - target: merge_attempt"
            } else {
                print "      - target: ready_awaiting_merge"
                owed = 1
            }
            next
        }
        { print }
    ' "$1"
}
