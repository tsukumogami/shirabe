#!/usr/bin/env bash
# issue-type-route.sh -- for /work-on: is this run's type already decided as
# code, from facts the run holds?
#
# The `code_route` gate on `issue_type_routing` runs this. The state asks the
# agent for the issue's type after implementation, and on almost every run the
# answer is `code`. When the facts already say so, the run takes the code route
# on entry with no agent turn: the type hint is `code` (ISSUE_TYPE, from the
# plan entry's Type field or the default) and the changed paths the run
# recorded (`changed_paths.txt`, written at `changed_paths_record`) name at
# least one path that isn't plain documentation. A path is plain
# documentation when review-level.sh classifies it as `docs` and nothing else;
# a SKILL.md, a reference an agent loads, a script, a template, or a path in
# no class at all is not. Code is the route that reviews the most, so taking
# it from the facts can only add review, never skip it.
#
# An edited test that waits for a review panel makes it code too, whatever the
# hint and the paths, in a run a panel has recorded in: such a run came back to
# have the test judged, and the docs and task routes skip the panels. That is
# asked first, of `test-change.sh status --before-verification`, whose exits 3, 4
# and 5 mean a test is due; the `route:` line names the first one. A run with no
# panel on record isn't asked. When the verdict record can't be read, or status
# exits otherwise or takes longer than STATUS_LIMIT seconds, the type is decided
# as it is without this, and the `route:` line says what happened.
#
# Everything else asks the agent: a `docs` or `task` hint, a diff of
# documentation only, no changed paths, or a changed_paths.txt that can't be
# read. Those are the cases where the answer can differ from `code`.
#
# Usage: issue-type-route.sh <koto-session-name> <issue-type-hint>
#
# Exit codes:
#   0  -- code, decided from the facts or because an edited test is due
#   1  -- not decided: the state asks the agent. Bad arguments land here
#         too: the gate's edges name only 0 and 1, and asking is the safe
#         answer, where any other code would hold the state with no route
#
# Nothing on stdout but one `route:` line saying which and why. Bash 3.2.
set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
RL="$SCRIPT_DIR/review-level.sh"

# How long status may take. The gate has 60 seconds, and record-changed-paths.sh
# --check runs before this. ISSUE_TYPE_ROUTE_LIMIT is for the tests.
STATUS_LIMIT=${ISSUE_TYPE_ROUTE_LIMIT:-25}
# Set when it isn't known whether a test is due; every later line carries it.
UNKNOWN=""

ask() { echo "route: ask ($1${UNKNOWN:+; $UNKNOWN})"; exit 1; }
code() { echo "route: code ($1${UNKNOWN:+; $UNKNOWN})"; exit 0; }

# panel_recorded: 0 when a panel has recorded a seat in this run, 1 when none has,
# 2 when the verdict record can't be read.
panel_recorded() {
    local rc=0 seats
    koto context exists "$SESSION" verdict_ledger.json > "$WORK/exists" 2>&1 || rc=$?
    # koto exits 1 and says nothing for a key that isn't there.
    if [ "$rc" -eq 1 ] && [ ! -s "$WORK/exists" ]; then return 1; fi
    [ "$rc" -eq 0 ] || return 2
    koto context get "$SESSION" verdict_ledger.json > "$WORK/ledger" || return 2
    seats=$(jq -r '(.seats // {}) | length' "$WORK/ledger") || return 2
    case "$seats" in ""|*[!0-9]*) return 2 ;; esac
    [ "$seats" -gt 0 ]
}

# ask_status: the exit of test-change.sh status, its output in $WORK/status, or
# `slow` when it was stopped at STATUS_LIMIT. A sleep loop rather than GNU
# timeout, which macOS lacks. Job control gives status a process group of its own,
# so what it started stops with it.
ask_status() {
    local pid ticks=0 rc=0
    set -m
    "$SCRIPT_DIR/test-change.sh" status "$SESSION" --before-verification > "$WORK/status" 2>/dev/null < /dev/null &
    pid=$!
    set +m
    while kill -0 "$pid" 2>/dev/null; do
        if [ "$ticks" -ge $((STATUS_LIMIT * 5)) ]; then
            kill -TERM -- "-$pid" 2>/dev/null
            # A moment to remove its lock and temporary files.
            sleep 1
            kill -KILL -- "-$pid" 2>/dev/null
            wait "$pid" 2>/dev/null
            echo slow
            return 0
        fi
        sleep 0.2
        ticks=$((ticks + 1))
    done
    wait "$pid" 2>/dev/null || rc=$?
    echo "$rc"
}

# due_test: takes the code route when an edited test waits for a panel; sets
# UNKNOWN when that can't be told.
due_test() {
    local rc=0 said path
    local unknown="whether an edited test is due is not known"
    panel_recorded || rc=$?
    case "$rc" in
        0) ;;
        1) return 0 ;;
        *) UNKNOWN="$unknown: the verdict record could not be read"; return 0 ;;
    esac
    said=$(ask_status)
    case "$said" in
        0) ;;
        3|4|5)
            path=$(sed -n -e 's/^held: \(.*\) due for [a-z]*$/\1/p' -e 's/^held: \(.*\) due: no panel has judged it$/\1/p' "$WORK/status" | sed -n 1p)
            code "${path:-an edited test} waits for a panel's judgment, and only the code route reaches the panels" ;;
        slow) UNKNOWN="$unknown: test-change.sh status took longer than ${STATUS_LIMIT}s" ;;
        *) UNKNOWN="$unknown: test-change.sh status exited $said" ;;
    esac
}

[ $# -eq 2 ] || { echo "usage: issue-type-route.sh <session> <issue-type-hint>" >&2; ask "bad arguments"; }
SESSION=$1
HINT=$2
case "$SESSION" in ""|-*|*[!A-Za-z0-9._-]*) ask "bad session name [$SESSION]" ;; esac

WORK=$(mktemp -d) || ask "no temporary directory"
trap 'rm -rf "$WORK"' EXIT

due_test
[ "$HINT" = code ] || ask "the type hint is ${HINT:-empty}, not code"

koto context exists "$SESSION" changed_paths.txt || ask "no changed_paths.txt recorded"
koto context get "$SESSION" changed_paths.txt > "$WORK/cp" || ask "changed_paths.txt could not be read"

# The path lines are `<status>\t<path>[\t<path>]`, after the `base:` and
# `commits:` header lines; a rename names both sides and both count.
awk -F '\t' 'NF >= 2 { for (i = 2; i <= NF; i++) if ($i != "") print $i }' "$WORK/cp" > "$WORK/paths"
[ -s "$WORK/paths" ] || ask "no changed paths"

# One classify call for every path: `<path>\t<classes>`, `-` for none.
tr '\n' '\0' < "$WORK/paths" | xargs -0 "$RL" classify > "$WORK/classes" \
    || ask "review-level.sh classify failed"
first=$(awk -F '\t' '$2 != "docs" { print $1; exit }' "$WORK/classes")
[ -n "$first" ] || ask "every changed path is documentation"
code "$first is not documentation"
