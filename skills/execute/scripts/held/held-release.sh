#!/usr/bin/env bash
# held-release.sh -- hand a unit back: close the pull request this fleet
# holds for it, unmerged, and mark it released in the record.
#
# The pull request's state is read first, so a release reconciles the record
# the way held-read.sh does: one that has already merged is marked merged
# (state=merged, exit 0), one someone already closed is marked released, and
# neither is closed again.
#
# Why it reads first: with held pull requests taken at a skill's first step,
# /work-on records the pull request its setup opened (work/held_pr) and its
# release_issue hand-back closes it when the run stops before its own pull
# request. Between the take and the hand-back a person may have closed that
# draft, or merged it. `gh pr close` fails on a merged one, and a release
# that closed without reading would exit 2 on every retry and hold the
# hand-back's gate for good.
#
# The assignment work's release step calls it with the setting on, after its
# unassign. Only a pull request the record lists as held (or pending) by this
# fleet is closed; anything else is refused before any GitHub call. A re-run
# on an entry already released (or merged) prints its state again and
# closes nothing.
#
# Usage:
#   held-release.sh --pr <owner/repo#n> (--fleet <id> | --session <name>)
#
# Output and exit codes:
#   0   state=released, or state=merged for a pull request that merged
#   2   a bad value, a failed read or close, or a failed record write: one
#       next= line
#   3   the record doesn't hold the pull request: one next= line, no write
#   64  usage (one next= line)
#
# Exact gh invocations: gh pr view <n> --repo <owner/repo> --json state
# --jq .state, then gh pr close <n> --repo <owner/repo> when it is OPEN
#
# Requires: bash 3.2+, gh, jq, koto.
set -uo pipefail

PROG=held-release
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh"

say() { printf '%s: %s\n' "$PROG" "$1" >&2; }
usage() {
    say "$1"
    echo "usage: held-release.sh --pr <owner/repo#n> (--fleet <id> | --session <name>)" >&2
    printf 'next=run held-release.sh --pr <owner/repo#n> --fleet <id>\n'
    exit 64
}
fail() { say "$1"; printf 'next=%s\n' "$3"; exit "$2"; }

PR="" FLEET="" SESSION="" SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --pr|--fleet|--session)
            [ $# -ge 2 ] || usage "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --pr) PR="$2" ;;
                --fleet) FLEET="$2" ;;
                --session) SESSION="$2" ;;
            esac
            shift 2
            ;;
        *) usage "unexpected argument" ;;
    esac
done
[ -n "$PR" ] || usage "--pr is required"
[ -z "$FLEET" ] || [ -z "$SESSION" ] || usage "--fleet and --session name the fleet two ways; give one"
hl_valid_ref "$PR" || fail "--pr is not owner/repo#n" 2 "pass --pr as owner/repo#n"

RC=0
FLEET=$(hl_resolve_fleet "$FLEET" "$SESSION") || RC=$?
[ "$RC" -eq 0 ] || fail "the fleet can't be read" 2 "pass --fleet <id> or a --session with a fleet_id"
[ -n "$FLEET" ] || fail "no fleet is named, so no record holds $PR" 3 "$PR is not this fleet's to close; a person decides what happens to it"

SLUG=${PR%%#*} N=${PR##*#}
KEY=$(hl_key_held "${SLUG%%/*}" "${SLUG#*/}" "$N") || fail "--pr is not a key the record can hold" 2 "pass --pr as owner/repo#n"
RC=0
ENTRY=$(hl_read "$FLEET" "$KEY") || RC=$?
case "$RC" in
    0) ;;
    1) fail "the record doesn't hold $PR" 3 "$PR is not this fleet's to close; a person decides what happens to it" ;;
    *) fail "the record can't be read" 2 "check that the session store can read the fleet's record session, then run held-release.sh --pr $PR again" ;;
esac
STATE=$(printf '%s' "$ENTRY" | jq -r '.state')
case "$STATE" in
    held|pending) ;;
    released|merged) printf 'state=%s\n' "$STATE"; exit 0 ;;
    *) fail "the record lists $PR as $STATE, not held" 3 "$PR is not held by this fleet; nothing to release" ;;
esac

# Reconcile before closing: a merged pull request can't be closed, and a
# close on one fails on every retry.
GH_STATE=$(gh pr view "$N" --repo "$SLUG" --json state --jq .state </dev/null) \
    || fail "reading $PR's state failed" 2 "check gh auth status and the network, then run held-release.sh --pr $PR again"
case "$GH_STATE" in
    MERGED|CLOSED)
        NEW=released
        [ "$GH_STATE" = MERGED ] && NEW=merged
        hl_set_state "$FLEET" "$SLUG" "$N" "$NEW" \
            || fail "$PR is already $NEW but the record still reads $STATE" 2 "run held-release.sh --pr $PR again once koto can write the fleet's record session"
        printf 'state=%s\n' "$NEW"
        exit 0
        ;;
    OPEN) ;;
    *) fail "$PR's state read back as something other than OPEN, MERGED or CLOSED" 2 "check gh auth status and the network, then run held-release.sh --pr $PR again" ;;
esac

gh pr close "$N" --repo "$SLUG" </dev/null >&2 \
    || fail "closing $PR failed" 2 "check gh auth status and the network, then run held-release.sh --pr $PR again"
hl_set_state "$FLEET" "$SLUG" "$N" released \
    || fail "$PR is closed but the record still reads $STATE" 2 "run held-release.sh --pr $PR again once koto can write the fleet's record session"
printf 'state=released\n'
exit 0
