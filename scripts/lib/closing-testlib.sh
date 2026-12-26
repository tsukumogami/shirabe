# shellcheck shell=bash
# closing-testlib.sh -- sourced by the /execute and /work-on suites that drive a
# run to an ending past the closing step (scripts/run-close.sh).
#
#   closed_run <session>
#       Run from the session's checkout. Leaves the session as a run whose
#       worktree is closed and whose run-end brief is written: the baseline
#       the opener records, and the head and brief the run records later. A
#       fixture branch usually is pushed nowhere and has no pull request to
#       name, so those two are put in place here. run-close_test.sh covers the
#       real ones.
#
#   brief_asked <session>
#       Run from the session's checkout, after a tick. Entering closing_check
#       drops any earlier brief, so an /execute run stops at run_brief for its
#       own. True when it stopped there, with the fixture's brief now written:
#       tick again.
#
#   before_closing <execute template> > <copy>
#       The template without closing_check and run_brief, each edge into
#       closing_check back on the ending it led to before. koto pins a run to
#       the template it was opened with, so a run opened then still calls
#       today's scripts from these states. It isn't the old template byte for
#       byte: the result keys `left` and `no_brief` stay in the copy and, in
#       the coordinated one, coord_merge_confirm's added gates and its edges
#       to done_blocked. Only the dropped states and edges write closing_left,
#       no_brief and merge_seen, so without them that state ends a run as the
#       old one did.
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

brief_asked() {
    [ "$(koto status "$1" 2>/dev/null | jq -r '.current_state')" = run_brief ] || return 1
    printf 'event: end\n' | koto context add "$1" brief/brief.md >/dev/null || return 1
    # A commit made at the closing step moved the head since closed_run.
    git rev-parse HEAD | koto context add "$1" closing_brief_head >/dev/null
}

before_closing() {
    awk '
        # An edge into closing_check is held until its verdict is read.
        function release(    i, to) {
            if (!held) return
            to = verdict == "merged" ? (coord ? "coord_merge_confirm" : "merge_confirm") \
                : verdict == "mergeable" ? "merge_attempt" : "ready_awaiting_merge"
            print "      - target: " to
            for (i = 1; i < held; i++) print edge[i]
            if (to == "ready_awaiting_merge") {
                print "        context_assignments:"
                print "          outcome: ready-awaiting-merge"
            }
            held = 0
            verdict = ""
        }
        /^---$/ { release(); fences++; drop = 0; print; next }
        fences == 1 && /^  [a-z_]+:$/ {
            release()
            coord = ($1 == "coord_verdict:")
            drop = ($1 == "closing_check:" || $1 == "run_brief:")
        }
        fences >= 2 && /^## / { drop = ($2 == "closing_check" || $2 == "run_brief") }
        drop { next }
        # The coordinated confirm read had no edge back to run_brief.
        /^      - target: / { back = ($3 == "run_brief") }
        back && /^ ? ? ? ? ? ?[^ ]/ && !/^      - target: / { back = 0 }
        back { next }
        held && /^ ? ? ? ? ? ?[^ ]/ { release() }
        fences == 1 && /^      - target: closing_check$/ { held = 1; next }
        held {
            if ($0 ~ /verdict_[a-z]+\.matches: true$/) {
                verdict = $1
                sub(/^gates\.verdict_/, "", verdict)
                sub(/\.matches:$/, "", verdict)
            }
            edge[held++] = $0
            next
        }
        { print }
    ' "$1"
}
