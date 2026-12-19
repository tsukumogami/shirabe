#!/usr/bin/env bash
# held-branch.sh -- put /execute on the branch of the pull request /scope held.
#
# /scope publishes from a niwa worktree's local session/<hex> branch to
# docs/<topic> on origin (held-lib.sh held_branch_name), and with held pull
# requests on, that branch carries the unit's one pull request. /execute's
# setup looks its home pull request up on the checked-out branch, so on the
# session/ branch it would find none and open a second one on
# impl/<slug>. This script runs first, at orchestrator_setup's step 0, and
# moves the checkout onto the held branch when there is one, so the lookup
# finds the held pull request and adopts it.
#
# Order of work, each step stopping with nothing changed when it doesn't apply:
#
#   1. The setting (scripts/held-setting.sh) is on and the checked-out branch
#      is a session/ branch; otherwise adopted=none.
#   2. The held branch is docs/<plan-slug> (held_branch_name), the name /scope
#      published the PLAN's topic under.
#   3. held-own.sh looks up this fleet's open pull request on it in --repo,
#      with --session's fleet. None is adopted=none: /execute goes on as it
#      would without a held pull request. Several (3) and can't-tell (5) stop
#      with exit 3, a read that failed with exit 2, each with nothing changed.
#   4. origin's branch is fetched, and a local branch of the held name is
#      made at HEAD (`git switch -C`) and caught up with it: left as it is
#      when origin's tip is already in HEAD, moved to origin's tip when HEAD
#      is in it, else rebased onto it. A rebase that conflicts is undone, the
#      checkout is put back on its session/ branch, and the script exits 4.
#      The session/ branch itself is never moved or deleted.
#   5. The session records held_branch and held_repo; push-and-record.sh
#      reads them and pushes to that branch through held_push.
#
# Usage:
#   held-branch.sh adopt --session <name> --plan-slug <slug> --repo <owner/repo>
#
# Output (stdout):
#   adopted=none                          nothing to adopt; nothing changed
#   adopted=<branch> pr=<url>             now on <branch>
#   next=<what to do>                     on every non-zero exit
#
# Exit codes: 0 adopted or none; 2 a read or a git step failed; 3 several or
# can't-tell pull requests on the held branch; 4 a rebase conflict; 64 usage.
#
# Requires: bash 3.2+, git, gh, jq, koto.
set -uo pipefail

PROG=held-branch
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh"
OWN_BIN=${HELD_OWN_BIN:-"$SELF_DIR/held-own.sh"}

say() { printf '%s: %s\n' "$PROG" "$1" >&2; }
usage() {
    say "$1"
    echo "usage: held-branch.sh adopt --session <name> --plan-slug <slug> --repo <owner/repo>" >&2
    printf 'next=run held-branch.sh adopt --session <name> --plan-slug <slug> --repo <owner/repo>\n'
    exit 64
}
fail() { say "$1"; printf 'next=%s\n' "$3"; exit "$2"; }

[ "${1-}" = adopt ] || usage "the only mode is adopt"
shift
SESSION="" SLUG="" REPO=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session|--plan-slug|--repo)
            [ $# -ge 2 ] || usage "$1 needs a value"
            case "$1" in
                --session) SESSION="$2" ;;
                --plan-slug) SLUG="$2" ;;
                --repo) REPO="$2" ;;
            esac
            shift 2 ;;
        *) usage "unexpected argument: $1" ;;
    esac
done
[[ $SESSION =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || usage "--session must name a koto session"
[[ $SLUG =~ ^[a-z0-9][a-z0-9-]*$ ]] || usage "--plan-slug must match ^[a-z0-9][a-z0-9-]*$"
[[ $REPO =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] || usage "--repo must be <owner>/<repo>"

none() { printf 'adopted=none\n'; exit 0; }

SETTING=$(bash "$SELF_DIR/../../../../scripts/held-setting.sh" </dev/null) \
    || fail "the held pull request setting can't be read" 2 "set SHIRABE_HELD_PR to on or off in the environment the session starts with"
[ "$SETTING" = held=on ] || none
LOCAL=$(git symbolic-ref --quiet --short HEAD) || none
case "$LOCAL" in session/*) ;; *) none ;; esac

HELD=$(held_branch_name "$SLUG" "$LOCAL") || fail "the held branch can't be named" 2 "run held-branch.sh again"
HELD=${HELD#branch=}

RC=0
URL=$(bash "$OWN_BIN" --repo "$REPO" --head "$HELD" --state open --session "$SESSION" </dev/null) || RC=$?
case "$RC" in
    0) [ -n "$URL" ] || none ;;
    3|5) grep '^next=' <<<"$URL" || printf 'next=a person closes all but one of the pull requests on %s, then /execute runs again\n' "$HELD"
         say "$HELD has several pull requests, or one this fleet can't tell is its own; nothing was changed"
         exit 3 ;;
    *) fail "the lookup on $HELD failed (held-own.sh exit $RC)" 2 "check gh auth status and the network, then run /execute again" ;;
esac

git fetch -q origin "refs/heads/$HELD" </dev/null \
    || fail "origin's $HELD could not be fetched" 2 "check the network and that origin has $HELD, then run /execute again"
TIP=$(git rev-parse FETCH_HEAD) || fail "origin's $HELD tip can't be read" 2 "run /execute again"

if git merge-base --is-ancestor "$TIP" HEAD; then
    git switch -q -C "$HELD" HEAD </dev/null || fail "could not switch to $HELD" 2 "commit or stash the work tree's changes, then run /execute again"
elif git merge-base --is-ancestor HEAD "$TIP"; then
    git switch -q -C "$HELD" "$TIP" </dev/null || fail "could not switch to $HELD" 2 "commit or stash the work tree's changes, then run /execute again"
else
    git switch -q -C "$HELD" HEAD </dev/null || fail "could not switch to $HELD" 2 "commit or stash the work tree's changes, then run /execute again"
    if ! git rebase -q "$TIP" </dev/null >&2; then
        git rebase --abort </dev/null >&2 || say "git rebase --abort failed; check the work tree"
        git switch -q "$LOCAL" </dev/null >&2 || say "could not switch back to $LOCAL"
        fail "this branch conflicts with origin's $HELD; nothing was pushed" 4 "rebase $LOCAL onto origin's $HELD by hand, resolve the conflict, then run /execute again"
    fi
fi
# 5. the session remembers the held branch, so push-and-record.sh pushes to
# it through held_push.
printf '%s' "$HELD" | hl_koto context add "$SESSION" held_branch >/dev/null \
    && printf '%s' "$REPO" | hl_koto context add "$SESSION" held_repo >/dev/null \
    || fail "could not record the held branch in session $SESSION" 2 "check that the session store can write session $SESSION, then run /execute again"
printf 'adopted=%s pr=%s\n' "$HELD" "$URL"
exit 0
