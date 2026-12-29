#!/usr/bin/env bash
# ci-gate.sh -- are the pull request's checks green, for koto's CI gates?
# Part of the work-on skill
#
# Run by koto, never by the agent, as work-on.md's ci_passing and execute.md's
# owned_ci_passing. Both gates ask the same question of a different pull
# request, so the order of the reads and the filter have one copy here.
#
# Usage:
#   ci-gate.sh <session> --ci-wait <all|>
#       /work-on: the pull request of the branch checked out here. The relevant
#       checks decide (ci-relevant.sh); when that filter is off or its set
#       can't be read, every check does.
#   ci-gate.sh <session> --owned --repo <owner/repo> --head <branch>
#              --state <state> --session <session>
#       /execute: the pull request held-own.sh answers for these arguments.
#       Every check decides.
#
# When the checks aren't green, two fallbacks may still say so:
# ci-cancel-after-merge.sh, then ci-none-declared.sh.
#
# Exit codes:
#   0 -- green, by the answer of one of the scripts above
#   4 -- waiting can't settle a check (UNSETTLED, checks-newest.sh), and no
#        check failed that a fix could change
#   1 -- anything else: not green yet, an unknown, missing or empty argument, a
#        script that is missing or ends in a code it doesn't document. The
#        gates' edges match 0, 1 and 4 only, so this script never exits
#        otherwise.
#
# Nothing on stdout. The scripts' own diagnostics pass through on stderr.
#
# Bash 3.2: no associative arrays, no mapfile.
set -uo pipefail

PROG=ci-gate
no() {
    echo "$PROG: $*" >&2
    exit 1
}

# What a list of checks says: true (green), stuck (exit 4) or false. No checks
# at all is not green (#1018). Not green means any bucket but these two, so one
# gh adds later gates too.
GATE_JQ='
    if any(.[]; .state == "UNSETTLED") and all(.[]; .bucket != "fail" and .bucket != "cancel") then "stuck"
    else length > 0 and ([.[] | select(.bucket != "pass" and .bucket != "skipping")] | length == 0) end'

# ---- arguments ----------------------------------------------------------------
SESSION="${1:-}"
case "$SESSION" in ''|-*) no "the first argument is the koto session" ;; esac
shift

MODE="" CI_WAIT_V="" REPO="" HEAD="" STATE="" OWNER=""
while [ $# -gt 0 ]; do
    case "$1" in
        --ci-wait)
            [ -z "$MODE" ] || no "--ci-wait is given once, and not with --owned"
            [ $# -ge 2 ] || no "--ci-wait needs a value"
            MODE=branch CI_WAIT_V=$2
            shift 2 ;;
        --owned)
            [ -z "$MODE" ] || no "--owned is given once, and not with --ci-wait"
            MODE=owned
            shift ;;
        --repo|--head|--state|--session)
            [ "$MODE" = owned ] || no "$1 comes after --owned"
            [ $# -ge 2 ] && [ -n "$2" ] || no "$1 needs a value"
            case "$1" in
                --repo) [ -z "$REPO" ] || no "$1 is given twice"; REPO=$2 ;;
                --head) [ -z "$HEAD" ] || no "$1 is given twice"; HEAD=$2 ;;
                --state) [ -z "$STATE" ] || no "$1 is given twice"; STATE=$2 ;;
                --session) [ -z "$OWNER" ] || no "$1 is given twice"; OWNER=$2 ;;
            esac
            shift 2 ;;
        *) no "unknown argument [$1]" ;;
    esac
done
case "$MODE" in
    branch) ;;
    owned) [ -n "$REPO" ] && [ -n "$HEAD" ] && [ -n "$STATE" ] && [ -n "$OWNER" ] \
        || no "--owned needs --repo, --head, --state and --session" ;;
    *) no "one of --ci-wait and --owned is required" ;;
esac

HERE=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || no "its own directory can't be read"
HELD_OWN="$HERE/../../execute/scripts/held/held-own.sh"
for script in "$HERE/pr-checks.sh" "$HERE/ci-cancel-after-merge.sh" "$HERE/ci-none-declared.sh"; do
    [ -x "$script" ] || no "$script is missing"
done

# ---- the reads ----------------------------------------------------------------
R=1

# every_check [<pull request>]: exit 0 when every check is green, R=4 when
# waiting can't settle one. Without an argument pr-checks.sh reads the current
# branch's pull request.
every_check() {
    local said
    said=$("$HERE/pr-checks.sh" "$@" --json bucket,state --jq "$GATE_JQ" </dev/null) || return 0
    case "$said" in
        true) exit 0 ;;
        stuck) R=4 ;;
    esac
}

# fallback <script> [<argument>...]: exit 0 when it says the checks count as
# green, and go on when it says they don't.
fallback() {
    local script=$1 rc
    shift
    "$HERE/$script" "$SESSION" "$@" </dev/null
    rc=$?
    case "$rc" in
        0) exit 0 ;;
        1) ;;
        *) no "$script ended with exit $rc" ;;
    esac
}

if [ "$MODE" = branch ]; then
    [ -x "$HERE/ci-relevant.sh" ] || no "$HERE/ci-relevant.sh is missing"
    # Empty when no open pull request has this branch as its head. The readers
    # then look the branch up themselves, which finds a merged one too.
    BRANCH=$(git rev-parse --abbrev-ref HEAD) || BRANCH=""
    PR=""
    [ -z "$BRANCH" ] || PR=$(gh pr list --head "$BRANCH" --json number --jq '.[0].number // empty' </dev/null) || PR=""
    OUT=$("$HERE/ci-relevant.sh" --session "$SESSION" --ci-wait "$CI_WAIT_V" ${PR:+"$PR"} </dev/null)
    RC=$?
    case "$RC" in
        0) exit 0 ;;
        1) [ "$OUT" != "ci-relevant: stuck" ] || R=4 ;;
        2|3) every_check ${PR:+"$PR"} ;;
        *) no "ci-relevant.sh ended with exit $RC" ;;
    esac
    set --
else
    [ -x "$HELD_OWN" ] || no "$HELD_OWN is missing"
    set -- --repo "$REPO" --head "$HEAD" --state "$STATE" --session "$OWNER"
    # One pull request's URL, or nothing. A failed lookup, or a pull request
    # the fleet can't tell is its own, isn't green; the fallbacks look it up
    # again and pass its next= line on.
    PR=$("$HELD_OWN" "$@" </dev/null) || PR=""
    [ -z "$PR" ] || every_check "$PR"
    set -- --owned "$@"
fi

fallback ci-cancel-after-merge.sh ${1+"$@"}
fallback ci-none-declared.sh ${1+"$@"}
exit "$R"
