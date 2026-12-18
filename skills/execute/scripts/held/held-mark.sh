#!/usr/bin/env bash
# held-mark.sh -- mark a pull request the fleet holds as merged in its record.
#
# Whichever step merges a held pull request calls this once the merge
# landed: coord-merge.sh, /execute's merge, /work-on after a merge. It
# rewrites the record's held/<owner>/<repo>/<number>.json entry with state
# `merged`, keeping its other fields. A pull request the record holds no
# entry for is not the fleet's: nothing is written. It never calls gh.
#
# Usage:
#   held-mark.sh --pr <owner/repo#n> --state merged [--fleet <id> | --session <name>]
#
# The fleet is --fleet, or the fleet_id of --session (scripts/fleet-id.sh).
#
# Output and exit codes:
#   0   state=merged
#   2   a read or the write failed: one next= line
#   3   the record holds no entry for the pull request (or the session has no
#       fleet): not ours, nothing written; one next= line
#   64  usage error
#
# Requires: bash 3.2+, jq, koto.
set -uo pipefail

PROG=held-mark
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
ROOT_DIR="$SELF_DIR/../../../.."
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh" || exit 64

RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: held-mark.sh --pr <owner/repo#n> --state merged [--fleet <id> | --session <name>]" >&2
    exit 64
}

PR=""; STATE=""; FLEET=""; SESSION=""
SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --pr|--state|--fleet|--session)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage_error "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --pr) PR="$2" ;;
                --state) STATE="$2" ;;
                --fleet) FLEET="$2" ;;
                --session) SESSION="$2" ;;
            esac
            shift 2
            ;;
        *) usage_error "unexpected argument [$1]" ;;
    esac
done
hl_valid_ref "$PR" || usage_error "--pr is not <owner/repo#n>"
[ "$STATE" = merged ] || usage_error "--state must be merged"
case "$SEEN" in *" --fleet "*) case "$SEEN" in *" --session "*) usage_error "--fleet and --session name the fleet two ways; give one" ;; esac ;; esac
case "$SEEN" in *" --fleet "*) hl_valid_id "$FLEET" || usage_error "--fleet is not a fleet id" ;; esac
case "$SEEN" in *" --session "*) [[ $SESSION =~ $RE_SESSION ]] || usage_error "--session is not a valid session name" ;; esac

SLUG="${PR%%#*}"; NUM="${PR#*#}"
OWNER="${SLUG%%/*}"; REPO="${SLUG#*/}"

not_ours() {
    echo "$PROG: $PR is not in the fleet's record; nothing written" >&2
    printf 'next=%s is not a pull request this fleet holds; mark it by hand if it is\n' "$PR"
    exit 3
}
failed() {
    echo "$PROG: $1" >&2
    printf 'next=check that the fleet'"'"'s record session is readable and writable, then run held-mark.sh --pr %s --state merged again\n' "$PR"
    exit 2
}

if [ -n "$SESSION" ]; then
    OUT=$(bash "$ROOT_DIR/scripts/fleet-id.sh" get "$SESSION" </dev/null 2>/dev/null)
    case "$?" in
        0) FLEET="${OUT#fleet_id=}" ;;
        3) not_ours ;;
        *) failed "could not read the fleet id of session $SESSION" ;;
    esac
fi
[ -n "$FLEET" ] || not_ours

KEY=$(hl_key_held "$OWNER" "$REPO" "$NUM") || usage_error "--pr names a repository the record can't key"
ENTRY=$(hl_read "$FLEET" "$KEY" 2>/dev/null)
case "$?" in
    0) ;;
    1) not_ours ;;
    *) failed "could not read $KEY from the fleet record" ;;
esac
NEW=$(jq -c '.state = "merged"' <<<"$ENTRY") || failed "could not rewrite the record entry"
printf '%s' "$NEW" | hl_write "$FLEET" "$KEY" 2>/dev/null || failed "could not write $KEY to the fleet record"
printf 'state=merged\n'
