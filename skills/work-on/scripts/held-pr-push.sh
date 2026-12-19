#!/usr/bin/env bash
# held-pr-push.sh -- an issue-backed /work-on's push at pr_creation when its
# setup took the unit by a held pull request (held-take.sh recorded
# work/held_pr). The run publishes to that pull request: it never opens a
# second one.
#
# With no work/held_pr there is nothing held: it prints held=none and the
# agent goes on as it would without held pull requests. Otherwise:
#
#   1. held-check.sh re-reads the issue. A lower-numbered claim made the run
#      yield (exit 4): its state=, yielded_to= and next= lines are printed
#      and nothing is pushed.
#   2. held_push (held-lib.sh) pushes HEAD to the current branch, never
#      forcing.
#   3. It prints held=pushed and url=<the pull request's URL>. The agent then
#      rewrites the body with `gh pr edit <url> --body-file`, keeping the
#      closing reference, and marks the draft ready with `gh pr ready <url>`.
#
# Usage: held-pr-push.sh --session <name>
#
# Exit codes:
#   0   held=none, or held=pushed with url=
#   4   the run yielded the unit; nothing was pushed
#   3   the push was refused (contested, or origin has commits HEAD lacks);
#       held-check said the record doesn't hold the pull request
#   2   a read or the push failed
#   64  usage
#
# Test hook: HELD_CHECK_BIN names held-check.sh.
#
# Requires: bash 3.2+, git, gh, jq, koto.
set -uo pipefail

PROG=held-pr-push
HERE=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
HELD_DIR="$HERE/../../execute/scripts/held"
HELD_CHECK=${HELD_CHECK_BIN:-"$HELD_DIR/held-check.sh"}
FLEET_ID_SH="$HERE/../../../scripts/fleet-id.sh"
KOTO_CMD=${KOTO_BIN:-koto}
# held_push: the push that never forces.
. "$HELD_DIR/held-lib.sh"

usage() { echo "usage: held-pr-push.sh --session <name>" >&2; exit 64; }
say() { printf '%s: %s\n' "$PROG" "$1" >&2; }

SESSION=""
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage

"$KOTO_CMD" context exists "$SESSION" work/held_pr >/dev/null
case $? in
    0) ;;
    1) echo "held=none"; exit 0 ;;
    *) say "could not read session $SESSION"; echo "next=tick again once koto can be read"; exit 2 ;;
esac
PR=$("$KOTO_CMD" context get "$SESSION" work/held_pr) || { say "could not read work/held_pr"; echo "next=tick again once koto can be read"; exit 2; }
if ! [[ $PR =~ ^([A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._-]+)#([1-9][0-9]*)$ ]]; then
    say "work/held_pr is not owner/repo#n"
    echo "next=a person checks the session's work/held_pr"
    exit 2
fi
REPO=${BASH_REMATCH[1]} N=${BASH_REMATCH[2]}
URL="https://github.com/$REPO/pull/$N"

# 1. the unit is still this run's
CRC=0
COUT=$(bash "$HELD_CHECK" --pr "$PR" --session "$SESSION") || CRC=$?
case "$CRC" in
    0) ;;
    4) sed -n -E '/^(state|yielded_to|next)=/p' <<<"$COUT"; exit 4 ;;
    3) sed -n -E '/^next=/p' <<<"$COUT"; exit 3 ;;
    *) sed -n -E '/^next=/p' <<<"$COUT"; exit 2 ;;
esac

# 2. the push
BRANCH=$(git symbolic-ref --short -q HEAD) || { say "HEAD is not on a branch"; echo "next=check out this run's branch and run again"; exit 2; }
FLEET=$(bash "$FLEET_ID_SH" get "$SESSION" </dev/null | sed -n 's/^fleet_id=//p')
POUT=$(held_push "$BRANCH" "$REPO" "$FLEET")
case $? in
    0) ;;
    3|5) sed -n -E '/^(result|contested|next)=/p' <<<"$POUT"; exit 3 ;;
    *) sed -n -E '/^next=/p' <<<"$POUT"; say "the push of HEAD to origin's $BRANCH failed"; exit 2 ;;
esac

echo "held=pushed"
echo "url=$URL"
exit 0
