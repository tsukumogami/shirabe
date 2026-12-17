#!/usr/bin/env bash
# run-id.sh — a run's identity, kept for the one read of an old marker.
#
# Pull requests opened before the fleet record carried one hidden line naming
# the run that opened it,
#
#   <!-- shirabe-run: <id> -->
#
# and ownership was decided by reading it back. It no longer is: a pull
# request is the fleet's when the fleet's record lists it
# (skills/execute/scripts/held/held-own.sh), and no script writes a marker any
# more. What stays is the id itself, 32 lowercase hex characters from
# /dev/urandom kept in the run's koto session under `run_id`, and `marker`,
# with which held-adopt.sh reads an old pull request's marker once, at a
# run's entry, to adopt a pull request this run opened before the change.
#
# The id is minted only where a session or a coordinated run is born --
# execute-open.sh (a single-pr PLAN), scope-open.sh and deliver-open.sh right
# after the open, and record-coord-setup.sh when it seals or recovers a
# coordinated run's record -- and every later caller reads it with `get`,
# which never mints. `adopt` is the one place a stored run_id is overwritten,
# and record-coord-setup.sh its one caller, on a recovering start given
# --adopt-run.
#
# Usage:
#   run-id.sh mint <session>
#       Print the session's id, minting and storing one when it has none.
#       Only the session-opening scripts and record-coord-setup.sh call this.
#   run-id.sh get <session>
#       Print the session's id. A session with no id exits 67; a failed read
#       exits 66. Never mints.
#   run-id.sh seed <session> <id>
#       Store <id> as the session's id when it has none; a session that
#       already has one keeps it. execute-open.sh uses this to carry a
#       finished session's id into the session koto replaces it with, so a
#       resumed run still owns the PR it opened.
#   run-id.sh adopt <session> <id>
#       Store <id> as the session's id whether or not it has one. Only
#       record-coord-setup.sh calls this, on a recovering start given
#       --adopt-run <id>, after every recovery check passed.
#   run-id.sh marker <body-file>
#       Print the id the body's marker names: every marker line (a line that
#       starts like one, surrounding whitespace allowed) must be exactly
#       `<!-- shirabe-run: <id> -->` and all must name one id. A body with no
#       marker line exits 67; one whose marker lines name different ids, or
#       include a malformed one, exits 65.
#   run-id.sh stamp | restamp | carry
#       No longer offered: markers are no longer written. Ownership is the
#       fleet's record (skills/execute/scripts/held/held-own.sh), and
#       held-adopt.sh reads an old pull request's marker once with `marker`.
#       Each exits 2 with a next= line saying so.
#
#   <session>  ^[A-Za-z0-9][A-Za-z0-9._-]*$
#   <id>       ^[0-9a-f]{32}$
#
# Exit codes:
#   0   done (get, mint, marker: the id is the only line on stdout)
#   2   stamp, restamp or carry: markers are no longer written (a next= line)
#   64  usage error
#   65  stamp: the body names another run; marker: the marker lines name
#       several runs, or one is malformed
#   66  a koto context call failed, or no id could be minted
#   67  get: the session has no run_id (it was not opened through a
#       session-opening script, or the id was lost); marker: the body
#       carries no marker line
#   74  a body file could not be read or written
#
# Requires: bash 3.2+, koto (get, mint, seed, adopt), od.
set -uo pipefail

PROG=run-id

RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'
RE_ID='^[0-9a-f]{32}$'
# A marker line, loosely: anything that starts like one is treated as one,
# whether or not its id is well formed.
RE_MARKER_LINE='^[[:space:]]*<!--[[:space:]]*shirabe-run:'
# A marker line that names a run, once trimmed: the only shape that does.
RE_MARKER_EXACT='^<!-- shirabe-run: ([0-9a-f]{32}) -->$'

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: run-id.sh mint <session> | get <session> | seed <session> <id> | adopt <session> <id> | marker <body-file>" >&2
    exit 64
}


# stored <session> -- print the session's stored id, empty when it has none.
# Only `exists` answering 1 means "none"; any other exit is an error.
stored() {
    local v rc
    koto context exists "$1" run_id </dev/null >/dev/null
    rc=$?
    case "$rc" in
        0) ;;
        1) return 0 ;;
        *) echo "$PROG: could not check run_id in session $1 (koto exit $rc)" >&2; exit 66 ;;
    esac
    v=$(koto context get "$1" run_id </dev/null) || { echo "$PROG: could not read run_id from session $1" >&2; exit 66; }
    printf '%s' "$v"
}

store() {
    printf '%s' "$2" | koto context add "$1" run_id >/dev/null \
        || { echo "$PROG: could not record run_id in session $1" >&2; exit 66; }
}

new_id() {
    local id
    id=$(od -An -N16 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n')
    [[ $id =~ $RE_ID ]] || { echo "$PROG: could not mint a run id" >&2; exit 66; }
    printf '%s' "$id"
}

# marker_lines <file> -- the file's marker lines, each trimmed of surrounding
# whitespace. A line that starts like a marker is one, and only the exact
# `<!-- shirabe-run: <id> -->` (surrounding whitespace allowed) names a run.
marker_lines() {
    grep -E "$RE_MARKER_LINE" "$1" | sed -E 's/^[[:space:]]+//; s/[[:space:]]+$//'
}

[ $# -ge 1 ] || usage_error "a mode is required"
MODE="$1"; shift

case "$MODE" in
    mint)
        [ $# -eq 1 ] || usage_error "mint takes one session"
        [[ $1 =~ $RE_SESSION ]] || usage_error "[$1] is not a koto session name"
        ID=$(stored "$1") || exit $?
        if [ -z "$ID" ]; then
            ID=$(new_id) || exit $?
            store "$1" "$ID"
        fi
        [[ $ID =~ $RE_ID ]] || { echo "$PROG: session $1 holds an unusable run_id" >&2; exit 66; }
        printf '%s\n' "$ID"
        ;;
    get)
        [ $# -eq 1 ] || usage_error "get takes one session"
        [[ $1 =~ $RE_SESSION ]] || usage_error "[$1] is not a koto session name"
        ID=$(stored "$1") || exit $?
        if [ -z "$ID" ]; then
            echo "$PROG: session $1 has no run_id; it is minted when the session is opened (execute-open.sh, scope-open.sh, deliver-open.sh)" >&2
            exit 67
        fi
        [[ $ID =~ $RE_ID ]] || { echo "$PROG: session $1 holds an unusable run_id" >&2; exit 66; }
        printf '%s\n' "$ID"
        ;;
    seed)
        [ $# -eq 2 ] || usage_error "seed takes a session and an id"
        [[ $1 =~ $RE_SESSION ]] || usage_error "[$1] is not a koto session name"
        [[ $2 =~ $RE_ID ]] || usage_error "[$2] is not a run id"
        ID=$(stored "$1") || exit $?
        [ -n "$ID" ] || store "$1" "$2"
        ;;
    adopt)
        [ $# -eq 2 ] || usage_error "adopt takes a session and an id"
        [[ $1 =~ $RE_SESSION ]] || usage_error "[$1] is not a koto session name"
        [[ $2 =~ $RE_ID ]] || usage_error "[$2] is not a run id"
        store "$1" "$2"
        ;;
    marker)
        [ $# -eq 1 ] || usage_error "marker takes a body file"
        [ -f "$1" ] || { echo "$PROG: no body file [$1]" >&2; exit 74; }
        LINES=$(marker_lines "$1")
        if [ -z "$LINES" ]; then
            echo "$PROG: the body carries no run marker" >&2
            exit 67
        fi
        ID=""
        while IFS= read -r l; do
            if ! [[ $l =~ $RE_MARKER_EXACT ]]; then
                echo "$PROG: the body carries a malformed run marker" >&2
                exit 65
            fi
            if [ -n "$ID" ] && [ "$ID" != "${BASH_REMATCH[1]}" ]; then
                echo "$PROG: the body's run markers name more than one run" >&2
                exit 65
            fi
            ID="${BASH_REMATCH[1]}"
        done <<<"$LINES"
        printf '%s\n' "$ID"
        ;;
    stamp|restamp|carry)
        echo "$PROG: $MODE is no longer offered: markers are no longer written" >&2
        printf 'next=markers are no longer written; a pull request is the fleet'"'"'s when its record lists it (skills/execute/scripts/held/held-own.sh)\n'
        exit 2
        ;;
    *)
        usage_error "unknown mode [$MODE]"
        ;;
esac
exit 0
