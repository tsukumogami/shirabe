#!/usr/bin/env bash
# held-read.sh -- who holds an issue, read from GitHub's closing links and the
# fleet's record. Read-only on GitHub: it never assigns, comments, closes or
# edits anything there.
#
# One `gh api graphql` call, with the owner, name and number passed as
# variables, reads the issue's assignees, the pull requests that close it
# (closedByPullRequestsReferences, closed ones included so the record can be
# reconciled), the token's login (viewer), and the issue's sub-issue parent
# with the parent's closing pull requests. Each open closing pull request
# whose base is its repository's default branch is classed:
#
#   fork           its head repository is not its base repository; holds
#                  nothing, so an outsider can't block a unit
#   foreign-owner  its repository's owner is not the issue's; holds nothing
#   mine           the fleet's record lists it, held or pending
#   cant-tell      the fleet's login authored it and the record doesn't list
#                  it: another session of this login, or a session with no
#                  record
#   other          anyone else's
#
# A pull request on another base branch is not printed: GitHub doesn't link
# it as closing, and it holds nothing.
#
# holder= is
#
#   mine                any open closing pull request of class mine
#   other               else any of class other or cant-tell
#   assigned-elsewhere  else an account other than the fleet's login is
#                       assigned
#   free                otherwise: no claim, or the fleet's login assigned
#                       alone (a hand-assigned unit is taken)
#
# A milestone inherits its roadmap's claim. When the issue has no assignee and
# no open closing pull request of class mine, other or cant-tell, and its
# parent issue is in the same repository, the parent's open closing pull
# requests are classed the same way and decide holder= by the same order
# (fork and foreign-owner hold nothing); their lines end ` via=roadmap`. An
# issue with no parent, a parent in another repository, an assignee, or its
# own claiming pull request prints no via=roadmap line.
#
# silent=yes marks an open pull request untouched (updatedAt) for at least
# the silence period scripts/lib/claim-state.sh holds (CS_SILENT_HOURS). A
# caller reports a silent claim to a person and never takes it.
#
# Every read reconciles the record: an entry, held or pending, whose pull
# request the read shows MERGED becomes merged, and one shown CLOSED becomes
# released.
#
# Usage:
#   held-read.sh --issue <owner/repo#n> [--fleet <id> | --session <name>]
#
# The fleet is named by --fleet, or read from --session's fleet_id
# (scripts/fleet-id.sh get). With neither, or a session with no fleet_id,
# there is no record: every closing pull request the login authored is
# cant-tell.
#
# Output (stdout), on exit 0:
#   holder=<mine|other|free|assigned-elsewhere>
#   pr=<owner/repo#n> class=<class> silent=<yes|no>[ via=roadmap]   (one each)
# No title or body text is printed.
#
# Exit codes: 0 read; 2 a bad value or a failed read (one next= line on
# stdout); 64 usage (one next= line). Diagnostics go to stderr.
#
# Test hook: HELD_NOW (epoch seconds) stands in for the clock.
#
# Requires: bash 3.2+, gh, jq, koto (with a fleet).
set -uo pipefail

PROG=held-read
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh"
# shellcheck source=../../../../scripts/lib/claim-state.sh
. "$SELF_DIR/../../../../scripts/lib/claim-state.sh" || exit 64

say() { printf '%s: %s\n' "$PROG" "$1" >&2; }
usage() {
    say "$1"
    echo "usage: held-read.sh --issue <owner/repo#n> [--fleet <id> | --session <name>]" >&2
    printf 'next=run held-read.sh --issue <owner/repo#n> [--fleet <id> | --session <name>]\n'
    exit 64
}
fail() {
    say "$1"
    printf 'next=%s\n' "$2"
    exit 2
}

ISSUE="" FLEET="" SESSION="" SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --issue|--fleet|--session)
            [ $# -ge 2 ] || usage "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --issue) ISSUE="$2" ;;
                --fleet) FLEET="$2" ;;
                --session) SESSION="$2" ;;
            esac
            shift 2
            ;;
        *) usage "unexpected argument" ;;
    esac
done
[ -n "$ISSUE" ] || usage "--issue is required"
[ -z "$FLEET" ] || [ -z "$SESSION" ] || usage "--fleet and --session name the fleet two ways; give one"
hl_valid_ref "$ISSUE" || fail "the issue is not owner/repo#n" "pass the issue as owner/repo#n"
OWNER=${ISSUE%%/*}
REST=${ISSUE#*/}
NAME=${REST%%#*}
NUMBER=${ISSUE##*#}
SLUG="$OWNER/$NAME"

RC=0
FLEET=$(hl_resolve_fleet "$FLEET" "$SESSION") || RC=$?
case "$RC" in
    0) ;;
    1) fail "the fleet id or session name is not usable" "pass --fleet <32 lowercase hexadecimal characters> or --session <koto session name>" ;;
    *) fail "the session's fleet id can't be read" "check that the session store can read the session, then run held-read.sh --issue $ISSUE again" ;;
esac

NEXT_RETRY="check gh auth status and the network, then run held-read.sh --issue $ISSUE again"

QUERY='query($owner: String!, $name: String!, $number: Int!) {
  viewer { login }
  repository(owner: $owner, name: $name) {
    issue(number: $number) {
      assignees(first: 50) { totalCount nodes { login } }
      closedByPullRequestsReferences(first: 50, includeClosedPrs: true) { totalCount nodes { ...P } }
      parent {
        repository { nameWithOwner }
        closedByPullRequestsReferences(first: 50, includeClosedPrs: true) { totalCount nodes { ...P } }
      }
    }
  }
}
fragment P on PullRequest {
  number state updatedAt baseRefName
  author { login }
  repository { nameWithOwner owner { login } defaultBranchRef { name } }
  headRepository { nameWithOwner }
}'

OUT=""
for attempt in 1 2; do
    if OUT=$(gh api graphql -f query="$QUERY" -f owner="$OWNER" -f name="$NAME" -F number="$NUMBER" </dev/null); then
        break
    fi
    OUT=""
    [ "$attempt" -eq 1 ] && sleep "${HELD_RETRY_DELAY:-1}"
done
[ -n "$OUT" ] || fail "the closing pull request read of $ISSUE failed" "$NEXT_RETRY"

# The facts, checked: a truncated list is a failed read, never a free unit.
FACTS=$(printf '%s' "$OUT" | jq -c --arg slug "$SLUG" '
    def prs: [.nodes[]? | select(type == "object" and (.number | type) == "number")];
    .data as $d
    | if ($d | type) != "object" or ($d.repository.issue | type) != "object" then error("no issue") else . end
    | $d.repository.issue as $i
    | if ($i.assignees.totalCount // 0) > 50 or ($i.closedByPullRequestsReferences.totalCount // 0) > 50
         or (($i.parent.closedByPullRequestsReferences.totalCount // 0) > 50) then error("truncated") else . end
    | {login: ($d.viewer.login // ""),
       assignees: [$i.assignees.nodes[]?.login | select(type == "string")],
       own: ($i.closedByPullRequestsReferences | prs),
       parent: (if ($i.parent | type) == "object"
                   and (($i.parent.repository.nameWithOwner // "") | ascii_downcase) == ($slug | ascii_downcase)
                then ($i.parent.closedByPullRequestsReferences | prs) else null end)}' 2>/dev/null) \
    || fail "the read of $ISSUE returned no usable issue (missing, truncated, or not JSON)" "$NEXT_RETRY"
LOGIN=$(printf '%s' "$FACTS" | jq -r '.login')
[[ $LOGIN =~ ^[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?$ ]] || fail "the read of $ISSUE returned an unusable login" "$NEXT_RETRY"

# The record's entries for the pull requests the read returned, as
# "<owner/repo>#<n> <state>" lines. Each repository's keys are listed once
# and only those pull requests' entries are read, so the cost follows the
# read, not the record: koto runs this under a time limit, and a record keeps
# an entry for every pull request the fleet ever held.
RECORD=""
if [ -n "$FLEET" ]; then
    READ_FAIL="check that the session store can read the fleet's record session, then run held-read.sh --issue $ISSUE again"
    REPOS=$(printf '%s' "$FACTS" | jq -r '[.own[], (.parent // [])[] | .repository.nameWithOwner] | unique | .[]')
    while IFS= read -r r; do
        [ -n "$r" ] || continue
        hl_valid_slug "$r" || continue
        KEYS=$(hl_list_keys "$FLEET" "held/${r%%/*}/${r#*/}/") || fail "could not read the fleet record" "$READ_FAIL"
        [ -n "$KEYS" ] || continue
        NUMS=$(printf '%s' "$FACTS" | jq -r --arg r "$r" \
            '[.own[], (.parent // [])[] | select(.repository.nameWithOwner == $r) | .number] | unique | .[]')
        for n in $NUMS; do
            KEY=$(hl_key_held "${r%%/*}" "${r#*/}" "$n") || continue
            grep -qxF -- "$KEY" <<<"$KEYS" || continue
            RC=0
            ENTRY=$(hl_read "$FLEET" "$KEY") || RC=$?
            case "$RC" in
                0) RECORD="$RECORD$(printf '%s' "$ENTRY" | jq -r '"\(.repo)#\(.number) \(.state)"')"$'\n' ;;
                1) ;;
                *) fail "could not read the fleet record" "$READ_FAIL" ;;
            esac
        done
    done <<EOF
$REPOS
EOF
fi
RECORD_JSON=$(printf '%s' "$RECORD" | jq -R -s -c '[split("\n")[] | select(length > 0) | split(" ") | {ref: .[0], state: .[1]}]')

# Reconcile: a held or pending entry whose pull request has merged or closed.
if [ -n "$FLEET" ] && [ -n "$RECORD" ]; then
    FIX=$(printf '%s' "$FACTS" | jq -r --argjson rec "$RECORD_JSON" '
        [.own[], (.parent // [])[]] | unique_by(.repository.nameWithOwner, .number)[]
        | (.repository.nameWithOwner + "#" + (.number | tostring)) as $ref
        | select(.state == "MERGED" or .state == "CLOSED")
        | select(any($rec[]; .ref == $ref and (.state == "held" or .state == "pending")))
        | "\(.repository.nameWithOwner) \(.number) \(if .state == "MERGED" then "merged" else "released" end)"')
    while IFS=' ' read -r r n st; do
        [ -n "${r-}" ] || continue
        hl_set_state "$FLEET" "$r" "$n" "$st" \
            || fail "could not reconcile $r#$n in the fleet record" "check that the session store can write the fleet's record session, then run held-read.sh --issue $ISSUE again"
    done <<EOF
$FIX
EOF
fi

NOW=${HELD_NOW:-$(date +%s)}
[[ $NOW =~ ^[0-9]+$ ]] || fail "HELD_NOW is not epoch seconds" "unset HELD_NOW"

# classify <list-name>: one {ref, class, silent} per open closing pull
# request on its repository's default branch.
classify() {
    printf '%s' "$FACTS" | jq -c --arg which "$1" --arg owner "$OWNER" --arg login "$LOGIN" \
        --argjson rec "$RECORD_JSON" --argjson now "$NOW" --argjson hours "$CS_SILENT_HOURS" '
        (if $which == "own" then .own else (.parent // []) end)
        | [.[] | select(.state == "OPEN")
           | select(.baseRefName == (.repository.defaultBranchRef.name // ""))
           | (.repository.nameWithOwner + "#" + (.number | tostring)) as $ref
           | {ref: $ref,
              class: (if ((.headRepository.nameWithOwner // "") | ascii_downcase) != (.repository.nameWithOwner | ascii_downcase) then "fork"
                      elif ((.repository.owner.login // "") | ascii_downcase) != ($owner | ascii_downcase) then "foreign-owner"
                      elif any($rec[]; .ref == $ref and (.state == "held" or .state == "pending")) then "mine"
                      elif (.author.login // "") == $login then "cant-tell"
                      else "other" end),
              silent: (((.updatedAt // "") | try fromdateiso8601 catch $now) as $u
                       | if ($now - $u) >= ($hours * 3600) then "yes" else "no" end)}]
        | sort_by(.ref)'
}
# holder_of <classed-json>: mine, other or "" by the classes alone.
holder_of() {
    printf '%s' "$1" | jq -r 'if any(.[]; .class == "mine") then "mine"
        elif any(.[]; .class == "other" or .class == "cant-tell") then "other" else "" end'
}

OWN=$(classify own) || fail "the closing pull requests of $ISSUE can't be classed" "$NEXT_RETRY"
HOLDER=$(holder_of "$OWN")
INHERITED='[]'
if [ -z "$HOLDER" ]; then
    ELSEWHERE=$(printf '%s' "$FACTS" | jq -r '[.assignees[] | select(. != $l)] | length' --arg l "$LOGIN")
    NASSIGNED=$(printf '%s' "$FACTS" | jq -r '.assignees | length')
    if [ "$ELSEWHERE" -gt 0 ]; then
        HOLDER=assigned-elsewhere
    elif [ "$NASSIGNED" -eq 0 ] && [ "$(printf '%s' "$FACTS" | jq -r '.parent != null')" = true ]; then
        INHERITED=$(classify parent) || fail "the roadmap's closing pull requests of $ISSUE can't be classed" "$NEXT_RETRY"
        HOLDER=$(holder_of "$INHERITED")
    fi
    [ -n "$HOLDER" ] || HOLDER=free
fi

printf 'holder=%s\n' "$HOLDER"
printf '%s' "$OWN" | jq -r '.[] | "pr=\(.ref) class=\(.class) silent=\(.silent)"'
printf '%s' "$INHERITED" | jq -r '.[] | "pr=\(.ref) class=\(.class) silent=\(.silent) via=roadmap"'
exit 0
