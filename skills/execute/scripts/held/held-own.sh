#!/usr/bin/env bash
# held-own.sh -- find the one pull request this fleet owns on a head branch.
#
# Every head-branch lookup in the tactical chain goes through this script:
# /execute's home pull request and merge reads, /scope's publish and executed
# report, /deliver's re-checks, and work-on's output gates. It replaces
# owned-pr.sh, which stays one release as a wrapper that forwards here. It
# never picks among several candidates, and it never writes to GitHub.
#
# Ownership comes from the fleet's record (held-lib.sh), never from a pull
# request's body: the body is not read at all. The record lists, per
# repository, the pull requests the fleet's sessions opened or adopted, each
# with its head branch. A lookup lists the record's held/ entries for --repo,
# keeps the ones whose branch is --head, and checks each one live:
#
#   isCrossRepository == false        its head lives in <repo>, not a fork
#   headRefName == --head
#   baseRefName == --base, or the repository's default branch
#   state is OPEN (--state open), or OPEN or MERGED (--state all and
#   --state open-else-merged)
#
# A record entry whose live pull request fails any check is not printed, and
# with no other survivor the answer is "none" (exit 0). An entry the record
# marks withdrawn or released is the fleet's no longer and is skipped.
#
# A pull request on the head that the record doesn't list:
#
#   setting off (scripts/held-setting.sh prints held=off), and the record
#     holds no entry for the branch: today's login-and-branch match decides,
#     the four checks above plus author.login == the login `gh api user`
#     reports. No marker is consulted.
#   setting on: it is never printed. When the fleet's login authored it, the
#     fleet can't tell whether it is its own: exit 5 with one
#     `class=cant-tell pr=<owner/repo#n>` line per such pull request and one
#     `next=` line. A person closes it or adopts it by hand.
#
# `--state all` drops CLOSED-unmerged pull requests, so a pull request closed
# beside the open one that replaced it can't turn one answer into "several".
# `--state open-else-merged` keeps only the OPEN survivors when there is one
# and the MERGED ones otherwise: /execute's ci_monitor gates follow one pull
# request from open to merged (#958).
#
# The fleet is named by --fleet <id>, or read from --session <name>'s
# fleet_id (scripts/fleet-id.sh get). With neither, or a session with no
# fleet_id, there is no record to read: the setting decides as above.
#
# Usage:
#   held-own.sh --repo <owner/repo> --head <branch>
#               [--state open|all|open-else-merged] [--base <branch>]
#               [--fleet <id> | --session <name>]
#
# Flags may come in any order, each at most once, as `--flag value`. --state
# defaults to open. Closed patterns, checked before any gh call:
#   --repo     ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$, neither half `.` or `..`
#   --head     ^[A-Za-z0-9._/-]+$, no `..`, no leading `-` or `/`
#   --base     the same pattern as --head. Omitted: the repository's default
#              branch, read from `gh api repos/<repo>`.
#   --fleet    ^[0-9a-f]{32}$
#   --session  ^[A-Za-z0-9][A-Za-z0-9._-]*$
#
# Output and exit codes. The contract names no caller step: each caller maps
# them to its own.
#
#   0  exactly one survivor: its URL is the only line on stdout
#   0  none: stdout is empty
#   3  several survivors: stdout holds one next= line
#   5  can't tell (setting on): one class=cant-tell line per pull request and
#      one next= line on stdout, naming only checked repositories, numbers
#      and the branch. Nothing is written to the pull request.
#   2  a read failed (gh after one retry, the record, the setting): stdout
#      holds one next= line
#   64 usage error: no gh call was made
#
# Diagnostics go to stderr. Every gh and koto call reads stdin from
# /dev/null.
#
# Exact gh invocations:
#   gh api user                     (only when a login match can decide)
#   gh api repos/<repo>             (only without --base)
#   gh pr list --repo <repo> --head <branch> --state <open|all>
#       --json number,url,state,isCrossRepository,author,baseRefName,headRefName
#       --limit 100
#
# Requires: bash 3.2+, jq, koto (with a fleet).
set -uo pipefail

PROG=held-own
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
ROOT_DIR="$SELF_DIR/../../../.."

RE_REPO='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
RE_BRANCH='^[A-Za-z0-9._/-]+$'
RE_LOGIN='^[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?$'
RE_URL='^https://[A-Za-z0-9.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[1-9][0-9]*$'
RE_ID='^[0-9a-f]{32}$'
RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: held-own.sh --repo <owner/repo> --head <branch> [--state open|all|open-else-merged] [--base <branch>] [--fleet <id> | --session <name>]" >&2
    exit 64
}

# read_error <message> <next> -- a read failed: one next= line, exit 2.
read_error() {
    echo "$PROG: $1" >&2
    printf 'next=%s\n' "$2"
    exit 2
}

valid_branch() {
    [[ $1 =~ $RE_BRANCH ]] || return 1
    case "$1" in -*|/*|*..*|*/) return 1 ;; esac
    return 0
}

REPO=""; HEAD=""; BASE=""; STATE=open; FLEET=""; SESSION=""
SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --repo|--head|--base|--state|--fleet|--session)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage_error "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --repo) REPO="$2" ;;
                --head) HEAD="$2" ;;
                --base) BASE="$2" ;;
                --state) STATE="$2" ;;
                --fleet) FLEET="$2" ;;
                --session) SESSION="$2" ;;
            esac
            shift 2
            ;;
        *) usage_error "unexpected argument [$1]" ;;
    esac
done

[ -n "$REPO" ] || usage_error "--repo is required"
[ -n "$HEAD" ] || usage_error "--head is required"
[[ $REPO =~ $RE_REPO ]] || usage_error "[$REPO] is not a single owner/repo"
case "/$REPO/" in */./*|*/../*) usage_error "[$REPO] names a dot path segment" ;; esac
valid_branch "$HEAD" || usage_error "[$HEAD] is not an allowed branch name"
case "$SEEN" in
    *" --base "*) valid_branch "$BASE" || usage_error "[$BASE] is not an allowed base branch name" ;;
esac
case "$STATE" in
    open|all|open-else-merged) ;;
    *) usage_error "--state must be open, all or open-else-merged, got [$STATE]" ;;
esac
case "$SEEN" in *" --fleet "*) case "$SEEN" in *" --session "*) usage_error "--fleet and --session name the fleet two ways; give one" ;; esac ;; esac
case "$SEEN" in *" --fleet "*) [[ $FLEET =~ $RE_ID ]] || usage_error "--fleet is not a fleet id" ;; esac
case "$SEEN" in *" --session "*) [[ $SESSION =~ $RE_SESSION ]] || usage_error "--session is not a koto session name" ;; esac

command -v jq >/dev/null || read_error "jq is not on PATH" "install jq, then run held-own.sh again"

NEXT_RETRY="check gh auth status and the network, then run held-own.sh --repo $REPO --head $HEAD again"

# --- the setting and the fleet ------------------------------------------------

SETTING=$(bash "$ROOT_DIR/scripts/held-setting.sh" </dev/null 2>/dev/null) \
    || read_error "the held pull request setting can't be read" "set SHIRABE_HELD_PR to on or off in the environment the session starts with (docs/guides/held-pull-request.md)"
case "$SETTING" in
    held=on) HELD=on ;;
    held=off*) HELD=off ;;
    *) read_error "the held pull request setting printed something unexpected" "run scripts/held-setting.sh and check its output" ;;
esac

if [ -n "$SESSION" ]; then
    OUT=$(bash "$ROOT_DIR/scripts/fleet-id.sh" get "$SESSION" </dev/null 2>/dev/null)
    case "$?" in
        0) FLEET="${OUT#fleet_id=}"
           [[ $FLEET =~ $RE_ID ]] || read_error "the fleet id of session $SESSION is unusable" "run fleet-id.sh get $SESSION and check it" ;;
        3) FLEET="" ;;
        *) read_error "could not read the fleet id of session $SESSION" "check that the session store can read session $SESSION, then run held-own.sh again" ;;
    esac
fi

# The record's entries on this repository and branch: `<number> <state>`
# lines. Empty without a fleet.
RECORD=""
if [ -n "$FLEET" ]; then
    # shellcheck source=held-lib.sh
    . "$SELF_DIR/held-lib.sh"
    LIST=$(hl_list_held "$FLEET" "${REPO%%/*}" "${REPO#*/}" 2>/dev/null)
    LRC=$?
    case "$LRC" in
        0) ;;
        1) usage_error "[$REPO] is not a repository the fleet record can name" ;;
        *) read_error "could not read the fleet record" "check that the session store can read the fleet's record session, then run held-own.sh again" ;;
    esac
    if [ -n "$LIST" ]; then
        RECORD=$(printf '%s\n' "$LIST" | jq -r --arg head "$HEAD" \
            'select(.branch == $head) | "\(.number) \(.state)"') \
            || read_error "the fleet record's entries can't be read" "check the fleet's record session, then run held-own.sh again"
    fi
fi

# --- GitHub reads ---------------------------------------------------------------

# gh_read <outvar> <args...> -- one gh read, retried once after 1 s.
gh_read() {
    local __out="$1" attempt out
    shift
    for attempt in 1 2; do
        if out=$(gh "$@" </dev/null); then
            printf -v "$__out" '%s' "$out"
            return 0
        fi
        [ "$attempt" -eq 1 ] && sleep 1
    done
    return 1
}

if [ -z "$BASE" ]; then
    REPO_JSON=""
    gh_read REPO_JSON api "repos/$REPO" || read_error "gh api repos/$REPO failed" "$NEXT_RETRY"
    BASE=$(printf '%s' "$REPO_JSON" | jq -r 'if type == "object" then (.default_branch // "") else "" end' 2>/dev/null) \
        || read_error "gh api repos/$REPO returned something that is not a JSON object" "$NEXT_RETRY"
    valid_branch "$BASE" || read_error "the default branch of $REPO is unusable" "$NEXT_RETRY"
fi

# The login is read only when it can decide something: the login-and-branch
# fallback (setting off, the branch not in the record) and the can't-tell
# class (setting on).
LOGIN=""
OWNED_IN_RECORD=$(printf '%s\n' "$RECORD" | grep -c .)
if [ "$HELD" = on ] || [ "$OWNED_IN_RECORD" -eq 0 ]; then
    USER_JSON=""
    gh_read USER_JSON api user || read_error "gh api user failed" "$NEXT_RETRY"
    LOGIN=$(printf '%s' "$USER_JSON" | jq -r 'if type == "object" then (.login // "") else "" end' 2>/dev/null) \
        || read_error "gh api user returned something that is not a JSON object" "$NEXT_RETRY"
    [[ $LOGIN =~ $RE_LOGIN ]] || read_error "gh api user returned an unusable login" "$NEXT_RETRY"
fi

GH_STATE="$STATE"
[ "$STATE" = open-else-merged ] && GH_STATE=all

LIST_JSON=""
gh_read LIST_JSON pr list --repo "$REPO" --head "$HEAD" --state "$GH_STATE" \
    --json number,url,state,isCrossRepository,author,baseRefName,headRefName --limit 100 \
    || read_error "gh pr list failed for $REPO head $HEAD" "$NEXT_RETRY"

# Each live pull request that passes the four checks, classed:
#   mine       the record lists it (pending, held or merged)
#   gone       the record lists it withdrawn or released
#   login      not in the record, authored by LOGIN
#   other      not in the record, someone else's
# as `<class> <number> <url> <state>` lines.
RECORD_JSON=$(printf '%s\n' "$RECORD" | jq -R -s -c \
    '[split("\n")[] | select(length > 0) | split(" ") | {n: (.[0] | tonumber), s: .[1]}]') \
    || read_error "the fleet record's entries can't be read" "check the fleet's record session, then run held-own.sh again"
CLASSED=$(printf '%s' "$LIST_JSON" | jq -r \
    --arg login "$LOGIN" --arg base "$BASE" --arg head "$HEAD" --arg state "$STATE" \
    --argjson rec "$RECORD_JSON" '
    if type != "array" then error("not an array") else . end
    | map(select(
        type == "object"
        and (.isCrossRepository == false)
        and (.baseRefName == $base)
        and (.headRefName == $head)
        and ((.number | type) == "number")
        and (if $state == "open" then .state == "OPEN"
             else (.state == "OPEN" or .state == "MERGED") end)))
    | .[]
    | . as $pr
    | ([$rec[] | select(.n == $pr.number)][0]) as $entry
    | (if $entry != null then
           (if ($entry.s == "withdrawn" or $entry.s == "released") then "gone" else "mine" end)
       elif ((.author.login // "") == $login and $login != "") then "login"
       else "other" end) as $class
    | "\($class) \(.number) \(.url // "") \(.state)"' 2>/dev/null) \
    || read_error "gh pr list returned something that is not a JSON array of pull requests" "$NEXT_RETRY"

# survivors <classes-regex> -- the URLs of the classed lines whose class
# matches, narrowed to the OPEN ones under open-else-merged when any is open.
survivors() {
    local lines
    lines=$(printf '%s\n' "$CLASSED" | grep -E "^($1) " || true)
    if [ "$STATE" = open-else-merged ] && grep -q ' OPEN$' <<<"$lines"; then
        lines=$(grep ' OPEN$' <<<"$lines")
    fi
    printf '%s\n' "$lines" | awk 'NF { print $3 }'
}

if [ "$OWNED_IN_RECORD" -gt 0 ] || [ "$HELD" = on ]; then
    SURV=$(survivors mine)
else
    SURV=$(survivors 'mine|login')
fi
N_SURV=$(printf '%s' "$SURV" | grep -c .)

check_url() {
    [[ $1 =~ $RE_URL ]] || read_error "the owned pull request's URL is unusable" "$NEXT_RETRY"
    local url_repo
    url_repo=$(printf '%s' "$1" | sed -E 's#^https://[^/]+/([^/]+/[^/]+)/pull/[0-9]+$#\1#')
    [ "$(printf '%s' "$url_repo" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$REPO" | tr 'A-Z' 'a-z')" ] \
        || read_error "the owned pull request's URL names another repository" "$NEXT_RETRY"
}

if [ "$N_SURV" -gt 1 ]; then
    echo "$PROG: $N_SURV owned pull requests on $REPO head $HEAD; refusing to pick one" >&2
    printf 'next=close all but one of the pull requests on %s head %s, then run held-own.sh again\n' "$REPO" "$HEAD"
    exit 3
fi

if [ "$N_SURV" -eq 1 ]; then
    check_url "$SURV"
    printf '%s\n' "$SURV"
    exit 0
fi

# No survivor. With the setting on, a pull request on the head the fleet's
# login authored but the record doesn't list can't be told apart from
# another session's: say so, and touch nothing.
if [ "$HELD" = on ]; then
    CANT=$(printf '%s\n' "$CLASSED" | awk '$1 == "login" { print $2 }')
    if [ -n "$CANT" ]; then
        while IFS= read -r n; do
            [ -n "$n" ] || continue
            printf 'class=cant-tell pr=%s#%s\n' "$REPO" "$n"
        done <<EOF
$CANT
EOF
        echo "$PROG: a pull request on $REPO head $HEAD is by this login but not in the fleet's record" >&2
        printf 'next=this fleet can'"'"'t tell the pull request on %s head %s is its own; a person closes it or adopts it by hand\n' "$REPO" "$HEAD"
        exit 5
    fi
fi
exit 0
