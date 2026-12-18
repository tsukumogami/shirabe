#!/usr/bin/env bash
# held-withdraw.sh -- yield a unit to a lower-numbered pull request: mark this
# fleet's own pull request withdrawn in the record, then close it unmerged.
#
# The record is written first, so the fleet doesn't work the unit whether or
# not the close lands. Only a pull request the record lists as this fleet's,
# held or pending (or already withdrawn, a re-run after a failed close), is
# touched: anything else is refused before any GitHub call.
#
# Usage:
#   held-withdraw.sh --pr <owner/repo#n> --to <owner/repo#m>
#                    (--fleet <id> | --session <name>)
#
# Output and exit codes:
#   4   withdrew: state=withdrawn, yielded_to=<owner/repo#m> and one next=
#       line naming the pull request that holds the unit
#   2   a bad value, a record write that failed, or a close that failed (the
#       record already reads withdrawn): one next= line, naming the pull
#       request for a person to close when the close failed
#   3   the record doesn't list the pull request as this fleet's: one next=
#       line, and nothing is written
#   64  usage (one next= line)
#
# Exact gh invocation: gh pr close <n> --repo <owner/repo>
#
# Requires: bash 3.2+, gh, jq, koto.
set -uo pipefail

PROG=held-withdraw
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh"

say() { printf '%s: %s\n' "$PROG" "$1" >&2; }
usage() {
    say "$1"
    echo "usage: held-withdraw.sh --pr <owner/repo#n> --to <owner/repo#m> (--fleet <id> | --session <name>)" >&2
    printf 'next=run held-withdraw.sh --pr <owner/repo#n> --to <owner/repo#m> --fleet <id>\n'
    exit 64
}
fail() { say "$1"; printf 'next=%s\n' "$3"; exit "$2"; }

PR="" TO="" FLEET="" SESSION="" SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --pr|--to|--fleet|--session)
            [ $# -ge 2 ] || usage "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --pr) PR="$2" ;;
                --to) TO="$2" ;;
                --fleet) FLEET="$2" ;;
                --session) SESSION="$2" ;;
            esac
            shift 2
            ;;
        *) usage "unexpected argument" ;;
    esac
done
[ -n "$PR" ] && [ -n "$TO" ] || usage "--pr and --to are required"
[ -z "$FLEET" ] || [ -z "$SESSION" ] || usage "--fleet and --session name the fleet two ways; give one"
hl_valid_ref "$PR" || fail "--pr is not owner/repo#n" 2 "pass --pr as owner/repo#n"
hl_valid_ref "$TO" || fail "--to is not owner/repo#n" 2 "pass --to as owner/repo#n"

RC=0
FLEET=$(hl_resolve_fleet "$FLEET" "$SESSION") || RC=$?
[ "$RC" -eq 0 ] || fail "the fleet can't be read" 2 "pass --fleet <id> or a --session with a fleet_id"
[ -n "$FLEET" ] || fail "no fleet is named, so no record lists $PR" 3 "a person closes $PR by hand if it should yield to $TO"

SLUG=${PR%%#*} N=${PR##*#}
KEY=$(hl_key_held "${SLUG%%/*}" "${SLUG#*/}" "$N") || fail "--pr is not a key the record can hold" 2 "pass --pr as owner/repo#n"
RC=0
ENTRY=$(hl_read "$FLEET" "$KEY") || RC=$?
case "$RC" in
    0) ;;
    1) fail "the record doesn't list $PR" 3 "$PR is not this fleet's to close; a person decides whether it yields to $TO" ;;
    *) fail "the record can't be read" 2 "check that the session store can read the fleet's record session, then run held-withdraw.sh --pr $PR --to $TO again" ;;
esac
STATE=$(printf '%s' "$ENTRY" | jq -r '.state')
case "$STATE" in
    held|pending|withdrawn) ;;
    *) fail "the record lists $PR as $STATE, not held" 3 "$PR is not held by this fleet; nothing to withdraw" ;;
esac

if [ "$STATE" != withdrawn ]; then
    hl_set_state "$FLEET" "$SLUG" "$N" withdrawn \
        || fail "could not mark $PR withdrawn in the record" 2 "check that the session store can write the fleet's record session, then run held-withdraw.sh --pr $PR --to $TO again"
fi

if ! gh pr close "$N" --repo "$SLUG" </dev/null >&2; then
    fail "closing $PR failed; the record reads withdrawn" 2 "a person closes $PR unmerged; it yields to $TO"
fi
printf 'state=withdrawn\nyielded_to=%s\n' "$TO"
printf 'next=%s holds the unit; take another unit\n' "$TO"
exit 4
