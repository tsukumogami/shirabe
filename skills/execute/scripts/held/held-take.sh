#!/usr/bin/env bash
# held-take.sh -- take a unit by its held pull request at a skill's first
# step: /scope's setup and an issue-backed /work-on's setup run it once the
# branch exists. It stores what it found in the session, where the step's
# gate reads it, and prints the same lines for the agent to relay.
#
# The issue is --issue, where a bare #<n> is an issue in this checkout's
# repository, else the session's held_issue (scripts/held-issue.sh get).
# With the setting off, or no issue, nothing runs: held=off, and the
# session's work/held_take reads off. With the setting on:
#
#   - The issue is a fault report nobody accepted (scripts/lib/fault-marking.sh):
#     bail, or failed when that can't be told, with next= saying who to pass
#     it to. Nothing is read further, opened or assigned.
#   - The issue is in this checkout's repository (--repo, else `gh repo
#     view`): held-open.sh takes it. A free unit gets its draft pull request
#     on the work-named branch (a session/ branch maps to docs/<topic> with
#     --topic); a unit this fleet already holds is reused and nothing is
#     opened. On exit 0 work/held_pr holds the pull request (owner/repo#n)
#     and work/held_take reads ready. When that pull request's branch isn't
#     the one this run works on (a coordinator opened it, then dispatched
#     this run on a branch of its own), the checkout moves onto it and
#     branch= names it, so the run's pushes land there; a branch holding
#     commits the pull request lacks moves nowhere: bail, with next= naming
#     the steps, no work/held_pr (the pull request isn't this run's to
#     release) and work/held_keep set (the assignment stays with it). When held-open refuses (exit 3: another
#     holder, a contested branch) or yields (exit 4: a lower-numbered claim),
#     work/held_take reads bail: held-read.sh's holder= and pr= lines name
#     who holds it, then held-open's own lines (contested=, yielded_to=,
#     next=) follow unchanged.
#   - The issue is in another repository: there is no pull request to open
#     here. held-read.sh reads it; this fleet's own claim (a pr= line of class
#     mine, not through the roadmap) is ready with no work/held_pr; anything
#     else is bail, printing the read's holder= and pr= lines and a next=
#     line naming the take in the issue's own repository.
#
# A bail also records work/held_keep when the login goes on holding the issue
# through another session's pull request (held-open's login=keep, or in the
# other repository a claim of class cant-tell). /work-on's release_issue then
# leaves the assignment on the issue. A ready take clears it.
#
# A claim of class cant-tell (the fleet's login, a pull request the record
# doesn't list) is never taken: it reads as another holder, and next= says the
# fleet can't tell that pull request is its own.
#
# Usage:
#   held-take.sh --session <name> [--issue <[owner/repo]#n>]
#                [--branch <branch>] [--topic <topic>] [--repo <owner/repo>]
#
#   --branch  the branch the work is on; defaults to the current branch.
#   --topic   maps a session/ branch to docs/<topic> (held-lib.sh
#             held_branch_name), as /scope publishes it.
#
# Output (stdout): held=off, or held=ready with pr= and url= when a pull
# request is held here, or held=bail with the lines that say why; held=failed
# with one next= line when a read or write failed.
#
# Exit codes:
#   0   off or ready
#   3   bail: the unit isn't this fleet's to take, or nobody accepted the
#       fault report it is
#   2   a read or a write failed (work/held_take reads failed when it could
#       be written)
#   64  usage
#
# Test hooks: HELD_OPEN_BIN and HELD_READ_BIN name held-open.sh and
# held-read.sh.
#
# Requires: bash 3.2+, git, gh, jq, koto.
set -uo pipefail

PROG=held-take
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
TOP="$SELF_DIR/../../../.."
OPEN_BIN=${HELD_OPEN_BIN:-"$SELF_DIR/held-open.sh"}
READ_BIN=${HELD_READ_BIN:-"$SELF_DIR/held-read.sh"}
KOTO_CMD="${KOTO_BIN:-koto}"

say() { printf '%s: %s\n' "$PROG" "$1" >&2; }
usage() {
    say "$1"
    echo "usage: held-take.sh --session <name> [--issue <[owner/repo]#n>] [--branch <branch>] [--topic <topic>] [--repo <owner/repo>]" >&2
    printf 'next=run held-take.sh --session <name> --issue <owner/repo#n>, from the branch the work is on\n'
    exit 64
}

SESSION="" ISSUE="" BRANCH="" TOPIC="" REPO="" SHORT=0
while [ $# -gt 0 ]; do
    case "$1" in
        --session|--issue|--branch|--topic|--repo)
            [ $# -ge 2 ] || usage "$1 needs a value"
            case "$1" in
                --session) SESSION="$2" ;;
                --issue) ISSUE="$2" ;;
                --branch) BRANCH="$2" ;;
                --topic) TOPIC="$2" ;;
                --repo) REPO="$2" ;;
            esac
            shift 2 ;;
        *) usage "unexpected argument: $1" ;;
    esac
done
[[ $SESSION =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || usage "--session must name a koto session"
[ -z "$TOPIC" ] || [[ $TOPIC =~ ^[a-z0-9-]+$ ]] || usage "--topic must match ^[a-z0-9-]+$"

put() { printf '%s' "$2" | "$KOTO_CMD" context add "$SESSION" "$1" >/dev/null 2>&1; }
# store <word> -- record work/held_take; a failed write is a failed take.
store() {
    put work/held_take "$1" && return 0
    say "could not record work/held_take in session $SESSION"
    printf 'held=failed\nnext=check that the session store can write session %s, then run held-take.sh again\n' "$SESSION"
    exit 2
}
failed() {
    say "$1"
    put work/held_take failed || true
    printf 'held=failed\nnext=%s\n' "$2"
    exit 2
}

# keep <yes|"">: record or clear work/held_keep.
keep() {
    if [ -n "$1" ]; then
        put work/held_keep yes || failed "could not record work/held_keep in session $SESSION" "check that the session store can write session $SESSION, then run held-take.sh again"
    elif "$KOTO_CMD" context exists "$SESSION" work/held_keep >/dev/null 2>&1; then
        "$KOTO_CMD" context remove "$SESSION" work/held_keep >/dev/null 2>&1 \
            || failed "could not clear work/held_keep in session $SESSION" "check that the session store can write session $SESSION, then run held-take.sh again"
    fi
}

# onto_held_branch <owner/repo#n>: a pull request this fleet already holds can
# be on another branch than this run's, as when a coordinator took the unit on
# docs/milestone-<n> before it dispatched this worker. The run's work has to
# land on that pull request's branch, so the checkout moves onto it: the
# branch is fetched and checked out under its own name, and the run's branch
# is left as it was. The checkout moves only when the run's branch has no
# commits of its own; one with work of its own stops with the steps a person
# takes, and nothing is reset, deleted or forced. A commit counts as the
# run's own unless the pull request's branch or another origin branch has it
# (the default branch's newer commits are not the run's work); the run's own
# branch on origin is not excluded, so work it already pushed still counts.
# Runs before work/held_pr is written: a run that stops here holds no pull
# request of its own, so its release must find none to close. Sets MOVED to
# the branch moved onto, or leaves it empty when the run is on it already.
MOVED=""
onto_held_branch() {
    local pr="$1" held_branch mapped own
    held_branch=$(gh pr view "${pr##*#}" --repo "${pr%%#*}" --json headRefName --jq .headRefName </dev/null) \
        || failed "reading the head branch of $pr failed" "check gh auth status and the network, then run held-take.sh again"
    git check-ref-format --branch "$held_branch" >/dev/null \
        || failed "$pr names a head branch that isn't a branch name" "a person checks $pr"
    mapped="$BRANCH"
    case "$BRANCH" in session/*) [ -z "$TOPIC" ] || mapped="docs/$TOPIC" ;; esac
    [ "$held_branch" != "$mapped" ] || return 0
    git fetch -q origin "refs/heads/$held_branch" </dev/null >&2 \
        || failed "fetching origin's $held_branch failed" "check the network, then run held-take.sh again"
    own=$(git rev-list --count HEAD --not FETCH_HEAD --exclude="origin/$BRANCH" --remotes=origin) \
        || failed "the commits of $BRANCH can't be counted" "run held-take.sh again"
    if [ "$own" != 0 ]; then
        keep yes
        store bail
        printf 'held=bail\npr=%s\n' "$pr"
        printf "next=%s holds %s on %s, and this run's %s has %s commit(s) the pull request lacks; nothing was moved. In this checkout run \`git fetch origin %s\` and \`git switch -c %s FETCH_HEAD\`, merge %s into it, then start the run again\n" \
            "$pr" "$ISSUE" "$held_branch" "$BRANCH" "$own" "$held_branch" "$held_branch" "$BRANCH"
        exit 3
    fi
    if git show-ref --verify -q "refs/heads/$held_branch"; then
        git merge-base --is-ancestor "refs/heads/$held_branch" FETCH_HEAD \
            && git switch -q "$held_branch" </dev/null >&2 && git merge -q --ff-only FETCH_HEAD </dev/null >&2 \
            || failed "this checkout's $held_branch can't be moved to origin's" "make this checkout's $held_branch match origin's $held_branch, then run held-take.sh again"
    else
        git switch -q -c "$held_branch" FETCH_HEAD </dev/null >&2 \
            || failed "checking out $held_branch failed" "check that the working tree is clean and $held_branch isn't checked out elsewhere, then run held-take.sh again"
    fi
    MOVED="$held_branch"
}

SETTING=$(bash "$TOP/scripts/held-setting.sh" 2>/dev/null) \
    || failed "the held pull request setting can't be read" "set SHIRABE_HELD_PR to on or off in the environment the session starts with"
if [ -z "$ISSUE" ]; then
    OUT=$(bash "$TOP/scripts/held-issue.sh" get "$SESSION" 2>/dev/null)
    case "$?" in
        0) ISSUE=$(sed -n 's/^issue=//p' <<<"$OUT") ;;
        3) ISSUE="" ;;
        *) failed "could not read held_issue from session $SESSION" "check that the session store can read session $SESSION, then run held-take.sh again" ;;
    esac
elif [[ $ISSUE =~ ^#[1-9][0-9]{0,9}$ ]]; then
    SHORT=1 # completed below, once the setting says a read is needed
else
    bash "$TOP/scripts/held-issue.sh" check "$ISSUE" >/dev/null 2>&1 \
        || usage "--issue must be #<number> or <owner>/<repo>#<number>"
fi

if [ "$SETTING" != held=on ] || [ -z "$ISSUE" ]; then
    store off
    printf 'held=off\n'
    exit 0
fi

if [ -z "$REPO" ]; then
    REPO=$(gh repo view --json nameWithOwner --jq .nameWithOwner </dev/null 2>/dev/null) \
        || failed "reading this checkout's repository failed" "check gh auth status and the network, then run held-take.sh again"
fi
[[ $REPO =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] \
    || failed "this checkout's repository read back malformed" "run held-take.sh again with --repo <owner/repo>"
[ "$SHORT" -eq 0 ] || ISSUE="$REPO$ISSUE"
ISSUE_REPO=${ISSUE%%#*}

# shellcheck source=../../../../scripts/lib/fault-marking.sh
. "$TOP/scripts/lib/fault-marking.sh"
MAY=0
fault_may_start "$ISSUE" || MAY=$?
case "$MAY" in
    0) ;;
    1)
        store bail
        printf 'held=bail\nnext=%s\n' "$(fault_refusal 1 "$ISSUE")"
        exit 3
        ;;
    *) failed "whether $ISSUE may start can't be told" "$(fault_refusal "$MAY" "$ISSUE")" ;;
esac

if [ "$ISSUE_REPO" = "$REPO" ]; then
    if [ -z "$BRANCH" ]; then
        BRANCH=$(git rev-parse --abbrev-ref HEAD 2>/dev/null) && [ "$BRANCH" != HEAD ] \
            || failed "the current branch can't be read" "check out the work's branch, then run held-take.sh again"
    fi
    set -- --issue "$ISSUE" --branch "$BRANCH" --session "$SESSION"
    [ -z "$TOPIC" ] || set -- "$@" --topic "$TOPIC"
    RC=0
    OUT=$(bash "$OPEN_BIN" "$@") || RC=$?
    case "$RC" in
        0)
            PR=$(sed -n 's/^pr=//p' <<<"$OUT" | sed -n 1p)
            [ -n "$PR" ] || failed "held-open.sh named no pull request" "run held-take.sh again"
            onto_held_branch "$PR"
            put work/held_pr "$PR" \
                || failed "could not record work/held_pr in session $SESSION" "check that the session store can write session $SESSION, then run held-take.sh again"
            keep ""
            store ready
            printf 'held=ready\n%s\n' "$OUT"
            [ -z "$MOVED" ] || printf 'branch=%s\n' "$MOVED"
            exit 0 ;;
        3|4)
            keep "$(grep -x 'login=keep' <<<"$OUT")"
            store bail
            # held-open names the refusal; the read names who holds it. A
            # read that fails here adds nothing: the refusal stands.
            READ=$(bash "$READ_BIN" --issue "$ISSUE" --session "$SESSION" 2>/dev/null | grep -E '^(holder|pr)=') || READ=""
            CT=$(awk '/^pr=/ && / class=cant-tell / { sub(/^pr=/, "", $1); print $1; exit }' <<<"$READ")
            printf 'held=bail\n'
            [ -z "$READ" ] || printf '%s\n' "$READ"
            if [ -n "$CT" ]; then
                grep -v '^next=' <<<"$OUT"
                printf 'next=the fleet can'"'"'t tell %s is its own: a person checks whose it is before the unit is taken\n' "$CT"
            else
                printf '%s\n' "$OUT"
            fi
            exit 3 ;;
        *)
            put work/held_take failed || true
            printf 'held=failed\n%s\n' "$OUT"
            exit 2 ;;
    esac
fi

# The issue is in another repository: read it, open nothing.
RC=0
OUT=$(bash "$READ_BIN" --issue "$ISSUE" --session "$SESSION") || RC=$?
[ "$RC" -eq 0 ] || { put work/held_take failed || true; printf 'held=failed\n%s\n' "$OUT"; exit 2; }
if awk '/^pr=/ && / class=mine / && !/ via=roadmap/ { f = 1 } END { exit !f }' <<<"$OUT"; then
    keep ""
    store ready
    printf 'held=ready\n%s\n' "$OUT"
    exit 0
fi
keep "$(grep -E '^pr=[^ ]+ class=cant-tell ' <<<"$OUT" | grep -v ' via=roadmap$')"
store bail
printf 'held=bail\n%s\n' "$OUT"
CT=$(awk '/^pr=/ && / class=cant-tell / { sub(/^pr=/, "", $1); print $1; exit }' <<<"$OUT")
if [ -n "$CT" ]; then
    printf 'next=the fleet can'"'"'t tell %s is its own: a person checks whose it is before the unit is taken\n' "$CT"
else
    printf 'next=take %s in %s first, so this run works under the pull request that holds it\n' "$ISSUE" "$ISSUE_REPO"
fi
exit 3
