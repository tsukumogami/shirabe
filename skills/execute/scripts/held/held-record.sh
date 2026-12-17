#!/usr/bin/env bash
# held-record.sh -- write a pull request a script just created into the
# fleet's record, so held-own.sh finds it as the fleet's own.
#
# Every script that creates a pull request calls this right after
# `gh pr create` succeeds, with the setting on or off and with or without an
# issue: adopt-or-create-pr.sh, node-push.sh and /scope's
# publish-scoping-pr.sh. It writes held/<owner>/<repo>/<number>.json with
# state `held` through held-lib.sh.
#
# Usage:
#   held-record.sh --repo <owner/repo> --pr <url|number> --branch <branch>
#                  (--session <name> | --fleet <id>) [--issue <owner/repo#n>]
#
# --pr takes the URL `gh pr create` printed (it must name --repo) or the
# number. The fleet is --fleet, or --session's fleet_id (scripts/fleet-id.sh
# get); a session with none is refused, since nothing could find the pull
# request later.
#
# Output and exit codes:
#   0   recorded=held/<owner>/<repo>/<number>.json
#   2   the fleet can't be read, or the write failed: one next= line
#   64  usage error
#
# Requires: bash 3.2+, jq, koto.
set -uo pipefail

PROG=held-record
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
ROOT_DIR="$SELF_DIR/../../../.."
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh" || exit 64

RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: held-record.sh --repo <owner/repo> --pr <url|number> --branch <branch> (--session <name> | --fleet <id>) [--issue <owner/repo#n>]" >&2
    exit 64
}

REPO=""; PR=""; BRANCH=""; SESSION=""; FLEET=""; ISSUE=""
SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --repo|--pr|--branch|--session|--fleet|--issue)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage_error "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --repo) REPO="$2" ;;
                --pr) PR="$2" ;;
                --branch) BRANCH="$2" ;;
                --session) SESSION="$2" ;;
                --fleet) FLEET="$2" ;;
                --issue) ISSUE="$2" ;;
            esac
            shift 2
            ;;
        *) usage_error "unexpected argument [$1]" ;;
    esac
done
hl_valid_slug "$REPO" || usage_error "--repo is not owner/repo"
hl_valid_branch "$BRANCH" || usage_error "--branch is not a branch name"
[ -z "$ISSUE" ] || hl_valid_ref "$ISSUE" || usage_error "--issue is not <owner/repo#n>"
case "$PR" in
    https://*/pull/*)
        PR_REPO=$(sed -n -E 's#^https://[A-Za-z0-9.-]+/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/[1-9][0-9]*$#\1#p' <<<"$PR")
        [ "$(tr 'A-Z' 'a-z' <<<"$PR_REPO")" = "$(tr 'A-Z' 'a-z' <<<"$REPO")" ] || usage_error "--pr does not name a pull request in --repo"
        NUM="${PR##*/}"
        ;;
    *) NUM="$PR" ;;
esac
hl_valid_number "$NUM" || usage_error "--pr is not a pull request URL or number"
if [ -n "$SESSION" ]; then
    [ -z "$FLEET" ] || usage_error "--fleet and --session name the fleet two ways; give one"
    [[ $SESSION =~ $RE_SESSION ]] || usage_error "--session is not a koto session name"
else
    hl_valid_id "$FLEET" || usage_error "--session or --fleet is required"
fi

failed() {
    echo "$PROG: $1" >&2
    printf 'next=%s\n' "$2"
    exit 2
}

if [ -n "$SESSION" ]; then
    OUT=$(bash "$ROOT_DIR/scripts/fleet-id.sh" get "$SESSION" </dev/null 2>/dev/null) \
        || failed "session $SESSION has no fleet id to record the pull request under" \
            "run fleet-id.sh ensure $SESSION, then held-record.sh --repo $REPO --pr $NUM --branch $BRANCH --session $SESSION"
    FLEET="${OUT#fleet_id=}"
    hl_valid_id "$FLEET" || failed "session $SESSION holds an unusable fleet id" "run fleet-id.sh get $SESSION and check it"
fi

KEY=$(hl_key_held "${REPO%%/*}" "${REPO#*/}" "$NUM") || usage_error "the pull request can't be keyed"
JSON=$(hl_held_json "$REPO" "$NUM" "$ISSUE" "$BRANCH" held) || usage_error "the entry can't be built"
printf '%s' "$JSON" | hl_write "$FLEET" "$KEY" 2>/dev/null \
    || failed "could not write $KEY to the fleet record" \
        "check that koto can write the fleet's record session, then run held-record.sh --repo $REPO --pr $NUM --branch $BRANCH again"
printf 'recorded=%s\n' "$KEY"
