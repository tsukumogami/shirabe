#!/usr/bin/env bash
# held-release.sh -- hand a unit back: close the pull request this fleet
# holds for it, unmerged, and mark it released in the record.
#
# The assignment work's release step calls it with the setting on, after its
# unassign. Only a pull request the record lists as held (or pending) by this
# fleet is closed; anything else is refused before any GitHub call. A re-run
# on an entry already released prints state=released again and closes
# nothing.
#
# Usage:
#   held-release.sh --pr <owner/repo#n> (--fleet <id> | --session <name>)
#
# Output and exit codes:
#   0   state=released
#   2   a bad value, a failed close, or a failed record write: one next= line
#   3   the record doesn't hold the pull request: one next= line, no write
#   64  usage (one next= line)
#
# Exact gh invocation: gh pr close <n> --repo <owner/repo>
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
    *) fail "the record can't be read" 2 "check that koto can read the fleet's record session, then run held-release.sh --pr $PR again" ;;
esac
STATE=$(printf '%s' "$ENTRY" | jq -r '.state')
case "$STATE" in
    held|pending) ;;
    released) printf 'state=released\n'; exit 0 ;;
    *) fail "the record lists $PR as $STATE, not held" 3 "$PR is not held by this fleet; nothing to release" ;;
esac

gh pr close "$N" --repo "$SLUG" </dev/null >&2 \
    || fail "closing $PR failed" 2 "check gh auth status and the network, then run held-release.sh --pr $PR again"
hl_set_state "$FLEET" "$SLUG" "$N" released \
    || fail "$PR is closed but the record still reads $STATE" 2 "run held-release.sh --pr $PR again once koto can write the fleet's record session"
printf 'state=released\n'
exit 0
