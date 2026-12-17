#!/usr/bin/env bash
# held-plan.sh -- the record's entry for a plan held across repositories.
#
# A coordinated plan holds one pull request for its life: its coordination
# pull request, held in the fleet's record like any other. Its `plan` entry,
# plan/<owner>/<repo>/<number>.json, names that pull request and lists the
# plan's node pull requests by repository, number and head branch, in the
# order they were added. It carries what the coordination body's PR index and
# merge order used to: record-coord-setup.sh checks the coordination pull
# request against it, node-push.sh adds each node pull request to it, and
# coord-merge.sh merges the held pull request only once every listed node has
# merged.
#
# Usage:
#   held-plan.sh add --pr <owner/repo#n> --node <owner/repo#m> [--head <branch>]
#                    [--fleet <id> | --session <name>]
#   held-plan.sh ensure --pr <owner/repo#n> [--fleet <id> | --session <name>]
#   held-plan.sh list --pr <owner/repo#n> [--fleet <id> | --session <name>]
#   held-plan.sh merge-ready --pr <owner/repo#n> [--fleet <id> | --session <name>]
#
# --pr is the held pull request, --node a node pull request. The fleet is
# --fleet, or --session's fleet_id (scripts/fleet-id.sh get).
#
#   add          writes the entry with the node appended (the entry is created
#                when absent), and prints nodes=<count>. A node already listed
#                leaves the entry and the count as they were. The node's head
#                branch is --head, or read live with `gh pr view`.
#   ensure       writes an entry with no nodes when there is none, and prints
#                nodes=<count> either way.
#   list         prints one `node=<owner/repo#m> head=<branch>` line per node,
#                in the order they were added; nothing when there is no entry.
#   merge-ready  reads each listed node's state live and prints ready=yes when
#                every one is MERGED, else ready=no and one
#                waiting=<owner/repo#m> line per node that isn't. An entry with
#                no nodes, or none at all, prints ready=no and a next= line:
#                no node pull request is recorded yet.
#
# Output and exit codes:
#   0   as above
#   2   a value fails its grammar (held-lib.sh), the fleet can't be read, or
#       a read or write failed: one next= line on stdout. A next= line names
#       which part failed its check and never echoes a title or body.
#   64  usage error: an unknown subcommand or flag, or a missing --pr
#
# GitHub calls (reads only): gh pr view <m> --repo <owner/repo>
#   --json headRefName (add without --head) or --json state (merge-ready).
#
# Requires: bash 3.2+, jq, koto, gh.
set -uo pipefail

PROG=held-plan
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh" || exit 64

RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'

usage_error() {
    echo "$PROG: $*" >&2
    echo "usage: held-plan.sh <add|ensure|list|merge-ready> --pr <owner/repo#n> [--node <owner/repo#m> [--head <branch>]] [--fleet <id> | --session <name>]" >&2
    exit 64
}
fail() { # fail <why> <next>
    echo "$PROG: $1" >&2
    printf 'next=%s\n' "$2"
    exit 2
}

CMD="${1-}"
case "$CMD" in
    add|ensure|list|merge-ready) shift ;;
    *) usage_error "the first argument must be add, ensure, list or merge-ready" ;;
esac
PR=""; NODE=""; HEAD=""; FLEET=""; SESSION=""
SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --pr|--node|--head|--fleet|--session)
            [ $# -ge 2 ] || usage_error "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage_error "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --pr) PR="$2" ;;
                --node) NODE="$2" ;;
                --head) HEAD="$2" ;;
                --fleet) FLEET="$2" ;;
                --session) SESSION="$2" ;;
            esac
            shift 2
            ;;
        *) usage_error "unexpected argument" ;;
    esac
done
case "$SEEN" in *" --pr "*) ;; *) usage_error "--pr is required" ;; esac
if [ "$CMD" = add ]; then
    case "$SEEN" in *" --node "*) ;; *) usage_error "add needs --node" ;; esac
else
    case "$SEEN" in *" --node "*|*" --head "*) usage_error "$CMD takes no --node or --head" ;; esac
fi
case "$SEEN" in *" --fleet "*) case "$SEEN" in *" --session "*) usage_error "--fleet and --session name the fleet two ways; give one" ;; esac ;; esac

# check_ref <flag> <value> -- the value is owner/repo#n; a refusal names the
# part that failed, never the value.
check_ref() {
    local v="$2" slug
    case "$v" in *'#'*) ;; *) fail "$1 is not owner/repo#n" "pass $1 as owner/repo#n" ;; esac
    slug="${v%%#*}"
    case "$slug" in */*/*|*/) fail "$1's repository is not owner/repo" "pass $1 as owner/repo#n" ;; */*) ;; *) fail "$1's repository is not owner/repo" "pass $1 as owner/repo#n" ;; esac
    hl_valid_owner "${slug%%/*}" || fail "$1's owner fails the owner grammar" "pass $1 with a GitHub owner name (letters, digits and -)"
    hl_valid_repo "${slug#*/}" || fail "$1's repository fails the repository grammar" "pass $1 with a GitHub repository name (letters, digits, ., _ and -)"
    hl_valid_number "${v#*#}" || fail "$1's number fails the number grammar" "pass $1 with a pull request number (1 to 10 digits, no leading zero)"
}
check_ref --pr "$PR"
[ "$CMD" != add ] || check_ref --node "$NODE"
[ -z "$HEAD" ] || hl_valid_branch "$HEAD" || fail "--head fails the branch grammar" "pass --head as the node pull request's head branch"
[ -z "$FLEET" ] || hl_valid_id "$FLEET" || fail "--fleet fails the fleet id grammar" "pass --fleet as 32 lowercase hexadecimal characters"
[ -z "$SESSION" ] || [[ $SESSION =~ $RE_SESSION ]] || fail "--session fails the session name grammar" "pass --session as a koto session name"

RC=0
ID=$(hl_resolve_fleet "$FLEET" "$SESSION") || RC=$?
[ "$RC" -eq 0 ] || fail "the session's fleet id can't be read" "check that the session store can read the session, then run held-plan.sh $CMD again"
[ -n "$ID" ] || fail "no fleet is named, so there is no record to hold the plan" "pass --fleet <id>, or --session naming a session that has a fleet id"

SLUG="${PR%%#*}"; NUM="${PR#*#}"
KEY=$(hl_key_plan "${SLUG%%/*}" "${SLUG#*/}" "$NUM") || fail "--pr can't be keyed" "pass --pr as owner/repo#n"
RETRY="check that the fleet's record session is readable and writable, then run held-plan.sh $CMD --pr $PR again"

# read_entry -- ENTRY, the plan entry, or empty when the record holds none.
read_entry() {
    local rc=0
    ENTRY=$(hl_read "$ID" "$KEY") || rc=$?
    case "$rc" in
        0) ;;
        1) ENTRY="" ;;
        *) fail "the plan entry can't be read" "$RETRY" ;;
    esac
}
# write_entry <json>
write_entry() {
    local rc=0
    printf '%s' "$1" | hl_write "$ID" "$KEY" || rc=$?
    [ "$rc" -eq 0 ] || fail "the plan entry could not be written" "$RETRY"
}
empty_entry() {
    jq -nc --arg r "$SLUG" --argjson n "$NUM" '{repo: $r, number: $n, nodes: []}'
}

read_entry
case "$CMD" in
    ensure)
        if [ -z "$ENTRY" ]; then
            ENTRY=$(empty_entry)
            write_entry "$ENTRY"
        fi
        printf 'nodes=%s\n' "$(printf '%s' "$ENTRY" | jq '.nodes | length')"
        ;;
    add)
        N_SLUG="${NODE%%#*}"; N_NUM="${NODE#*#}"
        [ -n "$ENTRY" ] || ENTRY=$(empty_entry)
        if printf '%s' "$ENTRY" | jq -e --arg r "$N_SLUG" --argjson n "$N_NUM" \
            'any(.nodes[]; (.repo | ascii_downcase) == ($r | ascii_downcase) and .number == $n)' >/dev/null; then
            printf 'nodes=%s\n' "$(printf '%s' "$ENTRY" | jq '.nodes | length')"
            exit 0
        fi
        if [ -z "$HEAD" ]; then
            HEAD=$(gh pr view "$N_NUM" --repo "$N_SLUG" --json headRefName --jq .headRefName </dev/null) \
                || fail "the node pull request's head can't be read" "check gh auth status and the network, then run held-plan.sh add again"
            hl_valid_branch "$HEAD" || fail "the node pull request's head fails the branch grammar" "pass --head with the node's branch"
        fi
        ENTRY=$(printf '%s' "$ENTRY" | jq -c --arg r "$N_SLUG" --argjson n "$N_NUM" --arg h "$HEAD" \
            '.nodes += [{repo: $r, number: $n, head: $h}]') || fail "the plan entry can't be built" "$RETRY"
        write_entry "$ENTRY"
        printf 'nodes=%s\n' "$(printf '%s' "$ENTRY" | jq '.nodes | length')"
        ;;
    list)
        [ -z "$ENTRY" ] || printf '%s' "$ENTRY" | jq -r '.nodes[] | "node=\(.repo)#\(.number) head=\(.head)"'
        ;;
    merge-ready)
        COUNT=0
        [ -z "$ENTRY" ] || COUNT=$(printf '%s' "$ENTRY" | jq '.nodes | length')
        if [ "$COUNT" -eq 0 ]; then
            printf 'ready=no\n'
            printf 'next=no node pull request is recorded for %s yet; node-push.sh adds each one as it opens it\n' "$PR"
            exit 0
        fi
        WAITING=""
        while IFS=$'\t' read -r r n; do
            [ -n "$r" ] || continue
            st=$(gh pr view "$n" --repo "$r" --json state --jq .state </dev/null) \
                || fail "the state of a node pull request can't be read" "check gh auth status and the network, then run held-plan.sh merge-ready --pr $PR again"
            case "$st" in
                MERGED) ;;
                OPEN|CLOSED) WAITING="$WAITING$r#$n"$'\n' ;;
                *) fail "a node pull request's state read as no state" "run held-plan.sh merge-ready --pr $PR again" ;;
            esac
        done <<EOF
$(printf '%s' "$ENTRY" | jq -r '.nodes[] | "\(.repo)\t\(.number)"')
EOF
        if [ -z "$WAITING" ]; then
            printf 'ready=yes\n'
        else
            printf 'ready=no\n'
            printf '%s' "$WAITING" | sed 's/^/waiting=/'
        fi
        ;;
esac
exit 0
