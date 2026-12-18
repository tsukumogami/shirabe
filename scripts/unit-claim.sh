#!/usr/bin/env bash
# unit-claim.sh -- read one issue's claim against the session's login.
# Read-only: it never assigns, comments or labels.
#
#   unit-claim.sh read           --issue <owner/repo#n | n>
#                                [--parent <owner/repo#n> | --issue-parent]
#                                [--login L] [--allow-repos R1,R2]
#   unit-claim.sh verify-take    --issue <owner/repo#n | n> [--login L] [--allow-repos R1,R2]
#   unit-claim.sh verify-release --issue <owner/repo#n | n> [--login L] [--allow-repos R1,R2]
#
# The verify modes read an issue back after its caller ran the one write it
# owns, `gh issue edit <n> --repo <owner/repo> --add-assignee <login>` or
# `--remove-assignee <login>`, and say whether GitHub shows it. They ask only
# whether the login is in the issue's own assignee list, so they take no
# --parent: a dropped milestone write reads as login missing even under a
# roadmap the login holds. They absorb GitHub's read-after-write lag: up to
# three reads, UNIT_CLAIM_RETRY_DELAY seconds apart (2 by default; a test
# hook), deciding only on a read that shows the write or on the third read.
# verify-take reports another account on the first read that shows one. Their
# lines are issue= login= claim= holders= reads= verdict=, and reason= and
# next= on anything but a confirmed write.
#
# One `gh api graphql` call reads the issue's state, assignees, closing pull
# requests (with their authors' association) and the open pull requests that
# mention it, and, with --parent, the parent issue's state and assignees under a
# second alias, and, without --login, the token's own login (`viewer`). The
# facts go through scripts/lib/claim-state.sh's classify, the one reading every
# skill shares.
#
# --issue takes `owner/repo#n`, or a bare `n` (or `#n`) for an issue in the
# repository of the current directory, which gh resolves through its
# {owner}/{repo} placeholders inside the same call. --parent names a
# milestone's roadmap issue; the manager reads it from the roadmap's file.
# --issue-parent takes the parent from GitHub instead, for a caller that has
# only the issue (the /work-on open): the same call reads the issue's own
# parent issue, and when that parent is in the issue's repository (a
# milestone's issue is a sub-issue of its roadmap's issue there) it is read
# as --parent would read it, printed on the parent= line. An issue with no
# parent, or one whose parent is in another repository, reads by its own
# issue alone, with parent= empty. The two flags don't combine.
# --login defaults to the token's account; a login that doesn't match the login
# pattern is a failed read and never reaches an output line. --allow-repos is a
# comma-separated list of owner/repo: an issue or parent outside it is a
# failed read, refused before any call when the issue names its repository.
#
# Output: key=value lines on stdout.
#   issue= login= claim= holders= (comma-separated) via= pr_open=
#   last_activity= age_hours= silent= parent= assignable= verdict=
# silent= is judged at claim-state.sh's default threshold (168 hours): a
# manager's Run silent-hours row is read by pick-facts.sh alone, and a session
# opening one issue has no run to read it from.
# and next= (the way forward) on held, contested and done. A failed read
# prints issue= (and login= once known), claim=unreadable, reason= and next=;
# `unreadable` is not a claim, and a failed read never prints claim=free.
#
# verdict= is the word the coordinate manager's verdict table routes on:
# take-free for free, and for own only through the roadmap (the milestone's own
# assignment still has to be written); take-own when the login is in the
# issue's own assignee list; take-held for held and contested; take-done for
# done; take-needs-assignment for a take-free issue in a repository where
# the login can't assign issues (assignable=no: its viewerPermission, read in
# the same call, is READ), where the take would write an assignment GitHub
# drops. Getting assigned there is the person's job, done the repository's
# way; an issue already assigned to the login is take-own whatever the
# permission, and a permission GitHub doesn't return reads assignable=yes.
#
# Exit codes:
#   0   read: free or own; verify-take: the login is assigned and no other
#       account is (verdict=take-confirmed); verify-release: the login is not
#       assigned (verdict=released)
#   10  read: held; verify-take: another account is assigned, beside the login
#       or instead of it (verdict=take-crowded)
#   11  contested (read)
#   12  done (read)
#   13  verify-take: the login is still missing on the third read
#       (verdict=take-dropped); verify-release: the login is still assigned on
#       the third read (verdict=release-pending)
#   14  read: take-needs-assignment, with next= naming the repository and login
#   2   the read failed: network, rate limit, permission, an unreadable login,
#       a truncated assignee or pull-request list, an issue or parent outside
#       --allow-repos, or an issue GitHub doesn't return
#   64  usage
#
# Test hooks: UNIT_CLAIM_NOW (epoch seconds) stands in for the clock, and
# UNIT_CLAIM_RETRY_DELAY (seconds) for the verify modes' pause between reads.
# The test setting SHIRABE_TEST_LOGIN, when no --login is given, is the login
# a read compares against in place of the token's (claim-state.sh
# cs_test_login): a walkthrough's stand-in for a second account, never a
# feature. It applies to `read` only: verify-take and verify-release check a
# write, which GitHub made under the token's account, so they always compare
# against that. A value outside the login pattern is a failed read.
#
# Requires: bash 3.2+, gh, jq.

set -uo pipefail

PROG=unit-claim
HERE=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
. "$HERE/lib/claim-state.sh" || exit 64

RE_REPO_C='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
RE_REF='^([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)#([1-9][0-9]*)$'
RE_BARE='^#?([1-9][0-9]*)$'
RE_PR_URL='^https://[A-Za-z0-9.-]+/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+$'

usage() {
    echo "$PROG: $*" >&2
    echo "usage: unit-claim.sh read --issue <owner/repo#n | n> [--parent <owner/repo#n>] [--login L] [--allow-repos R1,R2]" >&2
    echo "       unit-claim.sh verify-take|verify-release --issue <owner/repo#n | n> [--login L] [--allow-repos R1,R2]" >&2
    exit 64
}

[ "$#" -gt 0 ] || usage "a mode is required"
MODE="$1"
shift
case "$MODE" in
    read|verify-take|verify-release) ;;
    *) usage "unknown mode: $MODE" ;;
esac

ISSUE=""
PARENT=""
ISSUE_PARENT=0
LOGIN=""
HAVE_LOGIN=0
ALLOW=""
HAVE_ALLOW=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --issue) [ "$#" -ge 2 ] || usage "--issue needs a value"; ISSUE="$2"; shift ;;
        --parent) [ "$#" -ge 2 ] || usage "--parent needs a value"; PARENT="$2"; shift ;;
        --issue-parent) ISSUE_PARENT=1 ;;
        --login) [ "$#" -ge 2 ] || usage "--login needs a value"; LOGIN="$2"; HAVE_LOGIN=1; shift ;;
        --allow-repos) [ "$#" -ge 2 ] || usage "--allow-repos needs a value"; ALLOW="$2"; HAVE_ALLOW=1; shift ;;
        *) usage "unknown argument: $1" ;;
    esac
    shift
done
[ -n "$ISSUE" ] || usage "--issue is required"

REPO=""
NUM=""
if [[ "$ISSUE" =~ $RE_REF ]]; then
    REPO="${BASH_REMATCH[1]}"; NUM="${BASH_REMATCH[2]}"
elif [[ "$ISSUE" =~ $RE_BARE ]]; then
    NUM="${BASH_REMATCH[1]}"
else
    usage "--issue must be owner/repo#n or n"
fi
PREPO=""
PNUM=""
if [ -n "$PARENT" ]; then
    [ "$MODE" = read ] || usage "$MODE takes no --parent: it reads only the issue's own assignees"
    [[ "$PARENT" =~ $RE_REF ]] || usage "--parent must be owner/repo#n"
    PREPO="${BASH_REMATCH[1]}"; PNUM="${BASH_REMATCH[2]}"
fi
if [ "$ISSUE_PARENT" -eq 1 ]; then
    [ "$MODE" = read ] || usage "$MODE takes no --issue-parent: it reads only the issue's own assignees"
    [ -z "$PARENT" ] || usage "--parent and --issue-parent don't combine"
fi

# The issue as printed: owner/repo#n once the repository is known.
issue_ref() { if [ -n "$REPO" ]; then printf '%s#%s' "$REPO" "$NUM"; else printf '#%s' "$NUM"; fi; }
COMMAND="unit-claim.sh $MODE --issue $ISSUE${PARENT:+ --parent $PARENT}"
[ "$ISSUE_PARENT" -eq 0 ] || COMMAND="$COMMAND --issue-parent"

# unreadable <reason> <next>: the one failure exit. The login line appears only
# for a login that matched the pattern.
unreadable() {
    printf 'issue=%s\n' "$(issue_ref)"
    if [ -n "$LOGIN" ] && [[ "$LOGIN" =~ $RE_LOGIN ]]; then printf 'login=%s\n' "$LOGIN"; fi
    printf 'claim=unreadable\nreason=%s\nnext=%s\n' "$1" "$2"
    exit 2
}

LOGIN_NEXT="run gh auth login, then re-run"
# The test setting SHIRABE_TEST_LOGIN (scripts/lib/claim-state.sh
# cs_test_login) stands in for the token's login when no --login is given, in
# read mode only: a verify mode checks a write made under the token's account.
if [ "$HAVE_LOGIN" -eq 0 ] && [ "$MODE" = read ]; then
    TL_RC=0
    TL=$(cs_test_login) || TL_RC=$?
    case "$TL_RC" in
        0) LOGIN="$TL"; HAVE_LOGIN=1 ;;
        1) ;;
        *) unreadable "the test setting SHIRABE_TEST_LOGIN does not match the login pattern" \
               "unset SHIRABE_TEST_LOGIN or set it to a GitHub login, then re-run" ;;
    esac
fi
if [ "$HAVE_LOGIN" -eq 1 ] && ! [[ "$LOGIN" =~ $RE_LOGIN ]]; then
    LOGIN=""
    unreadable "the login given does not match the login pattern" "$LOGIN_NEXT"
fi

# allowed <owner/repo>: true when no --allow-repos was given or the repository
# is in it (GitHub compares names case-insensitively).
allowed() {
    [ "$HAVE_ALLOW" -eq 1 ] || return 0
    local want r
    want=$(printf '%s' "$1" | tr 'A-Z' 'a-z')
    for r in $(printf '%s' "$ALLOW" | tr ',' ' '); do
        [ "$(printf '%s' "$r" | tr 'A-Z' 'a-z')" = "$want" ] && return 0
    done
    return 1
}
outside_next() { printf '%s is not in a repository the roadmap names; fix the roadmap'"'"'s reference, then re-run' "$1"; }
if [ -n "$REPO" ] && ! allowed "$REPO"; then
    unreadable "$(issue_ref) is outside the allowed repositories" "$(outside_next "$(issue_ref)")"
fi
if [ -n "$PREPO" ] && ! allowed "$PREPO"; then
    unreadable "the parent $PARENT is outside the allowed repositories" "$(outside_next "$PARENT")"
fi

command -v gh >/dev/null 2>&1 || unreadable "gh is not on PATH" "install gh and run gh auth login, then re-run"
command -v jq >/dev/null 2>&1 || unreadable "jq is not on PATH" "install jq, then re-run"

T=$(mktemp -d "${TMPDIR:-/tmp}/unit-claim.XXXXXX") || unreadable "could not make a scratch directory" "re-run: $COMMAND"
trap 'rm -rf "$T"' EXIT

VIEWER=""
[ "$HAVE_LOGIN" -eq 1 ] || VIEWER="viewer { login }"
PVARS=""
PBLOCK=""
IPBLOCK=""
[ "$ISSUE_PARENT" -eq 0 ] || IPBLOCK='parent { number state repository { nameWithOwner }
        assignees(first: 20) { pageInfo { hasNextPage } nodes { login } } }'
if [ -n "$PARENT" ]; then
    PVARS=', $powner: String!, $prepo: String!, $pnumber: Int!'
    PBLOCK='parent: repository(owner: $powner, name: $prepo) { nameWithOwner
      issue(number: $pnumber) { state assignees(first: 20) { pageInfo { hasNextPage } nodes { login } } } }'
fi
QUERY="query(\$owner: String!, \$repo: String!, \$number: Int!$PVARS) {
  $VIEWER
  repository(owner: \$owner, name: \$repo) { nameWithOwner viewerPermission
    issue(number: \$number) { state updatedAt
      assignees(first: 20) { pageInfo { hasNextPage } nodes { login } }
      closedByPullRequestsReferences(first: 20, includeClosedPrs: true) { pageInfo { hasNextPage }
        nodes { number url state merged updatedAt authorAssociation author { login } } }
      timelineItems(last: 100, itemTypes: [CROSS_REFERENCED_EVENT]) {
        nodes { ... on CrossReferencedEvent { source { ... on PullRequest { state updatedAt } } } } }
      $IPBLOCK } }
  $PBLOCK
}"

set -- api graphql -f query="$QUERY" -F number="$NUM"
if [ -n "$REPO" ]; then
    set -- "$@" -f owner="${REPO%%/*}" -f repo="${REPO#*/}"
else
    # gh fills these from the current directory's repository, in this call.
    set -- "$@" -F owner='{owner}' -F repo='{repo}'
fi
[ -z "$PARENT" ] || set -- "$@" -f powner="${PREPO%%/*}" -f prepo="${PREPO#*/}" -F pnumber="$PNUM"

# fetch: one read, through the gh call above, into $T/out.json and the
# classifier's facts in $T/facts.json; any failure exits through unreadable.
GH_ARGS=("$@")
fetch() {
    set -- "${GH_ARGS[@]}"
    if ! gh "$@" > "$T/out.json" 2> "$T/err"; then
        ERR=$(lib_scrub < "$T/err" | tr '\n' ' ')
        case "$ERR" in
            *[Rr]ate\ limit*|*RATE_LIMITED*)
                unreadable "GitHub's rate limit refused the read: $ERR" \
                    "re-run after the rate limit resets (gh api rate_limit shows when): $COMMAND" ;;
            *"Bad credentials"*|*"HTTP 401"*|*"HTTP 403"*|*"Resource not accessible"*|*"gh auth login"*)
                unreadable "GitHub refused the read: $ERR" "run gh auth status and grant repo scope, then re-run" ;;
            *"Could not resolve to"*)
                unreadable "GitHub has no readable $(issue_ref): $ERR" "check the issue reference and that the token can read it, then re-run" ;;
            *)
                unreadable "the read failed: $ERR" "re-run once GitHub is reachable: $COMMAND" ;;
        esac
    fi

    jq -e '.data.repository.issue != null' "$T/out.json" > /dev/null 2>&1 \
        || unreadable "GitHub returned no issue for $(issue_ref)" "check the issue reference and that the token can read it, then re-run"

    GOT_REPO=$(jq -r '.data.repository.nameWithOwner // ""' "$T/out.json")
    [[ "$GOT_REPO" =~ $RE_REPO_C ]] || unreadable "GitHub returned no readable repository name" "re-run: $COMMAND"
    REPO="$GOT_REPO"
    allowed "$REPO" || unreadable "$(issue_ref) is outside the allowed repositories" "$(outside_next "$(issue_ref)")"

    if [ "$HAVE_LOGIN" -eq 0 ]; then
        LOGIN=$(jq -r '.data.viewer.login // ""' "$T/out.json")
        if ! [[ "$LOGIN" =~ $RE_LOGIN ]]; then
            LOGIN=""
            unreadable "the token's login could not be read or does not match the login pattern" "$LOGIN_NEXT"
        fi
    fi

    TRUNC=$(jq -r '[
        (if .data.repository.issue.assignees.pageInfo.hasNextPage then "assignees" else empty end),
        (if .data.repository.issue.closedByPullRequestsReferences.pageInfo.hasNextPage then "closing pull requests" else empty end),
        (if (.data.parent.issue.assignees.pageInfo.hasNextPage // false) then "parent assignees" else empty end)
      ] | join(", ")' "$T/out.json")
    [ -z "$TRUNC" ] || unreadable "the $TRUNC list is longer than one read returns" \
        "$(issue_ref) has more assignees or pull requests than one read returns; resolve it on GitHub, then re-run"

    # --issue-parent: the issue's own parent, when it is in the issue's
    # repository, becomes the parent the read names; the classifier then reads
    # it from the same place as a --parent read's second alias. This sets the
    # global PARENT, which a --parent read takes from the command line; COMMAND
    # was built before, so a re-run line still names --issue-parent. GitHub
    # names repositories without regard to case, so the comparison ignores it.
    if [ "$ISSUE_PARENT" -eq 1 ]; then
        PARENT=$(jq -r --arg repo "$REPO" '.data.repository.issue.parent // empty
            | select((.repository.nameWithOwner | ascii_downcase) == ($repo | ascii_downcase))
            | "\(.repository.nameWithOwner)#\(.number)"' "$T/out.json")
        if [ -n "$PARENT" ]; then
            [[ "$PARENT" =~ $RE_REF ]] || unreadable "GitHub returned a parent issue that could not be read" "re-run: $COMMAND"
            jq -e '.data.repository.issue.parent.assignees.pageInfo.hasNextPage | not' "$T/out.json" > /dev/null 2>&1 \
                || unreadable "the parent assignees list is longer than one read returns" \
                    "$PARENT has more assignees than one read returns; resolve it on GitHub, then re-run"
            jq -c '.data.parent = {nameWithOwner: .data.repository.issue.parent.repository.nameWithOwner,
                issue: (.data.repository.issue.parent | {state, assignees})}' "$T/out.json" > "$T/out2.json" \
                && mv "$T/out2.json" "$T/out.json" \
                || unreadable "GitHub's answer could not be read" "re-run: $COMMAND"
        fi
    elif [ -n "$PARENT" ]; then
        jq -e '.data.parent.issue != null' "$T/out.json" > /dev/null 2>&1 \
            || unreadable "GitHub returned no issue for the parent $PARENT" "check the roadmap's issue reference, then re-run"
    fi

    # The facts the classifier reads, in its input shape.
    jq -c '.data as $d | $d.repository.issue as $i | {
        repo: $d.repository.nameWithOwner,
        permission: ($d.repository.viewerPermission // null),
        state: $i.state, updatedAt: $i.updatedAt,
        assignees: [$i.assignees.nodes[].login],
        closing: [$i.closedByPullRequestsReferences.nodes[] | {number, url, state, merged, updatedAt,
                  association: .authorAssociation, author: (.author.login // null)}],
        referencing: [($i.timelineItems.nodes // [])[] | .source? // empty | select(.state? == "OPEN") | {updatedAt}],
        parent: (if $d.parent == null then null
                 else {repo: ($d.parent.nameWithOwner // null), state: $d.parent.issue.state,
                       assignees: [$d.parent.issue.assignees.nodes[].login]} end)
      }' "$T/out.json" > "$T/facts.json" 2> "$T/err" \
        || unreadable "GitHub's answer could not be read: $(lib_scrub < "$T/err" | tr '\n' ' ')" "re-run: $COMMAND"

    # Every login GitHub returned is held to the pattern before any output line.
    BAD=$(jq -r --arg re "$RE_LOGIN" '[.assignees[], (.closing[] | .author // empty), ((.parent // {}).assignees // [])[]]
        | map(select(test($re) | not)) | length' "$T/facts.json")
    [ "$BAD" = 0 ] || unreadable "GitHub returned a login that does not match the login pattern" "re-run: $COMMAND"
}
fetch

if [ "$MODE" != read ]; then
    # verify-take and verify-release: the login against the issue's own
    # assignee list, read up to three times. Each asks one question of the
    # write it follows. A take is confirmed only by the login alone; any
    # other account beside it (contested) or in its place (held) is a
    # crowd, decided on the read that shows it, since waiting can't remove
    # someone else. A release asks only whether the login is gone, so an
    # issue someone else holds once it is (held) counts as released, and
    # one that still lists it beside another account (contested) is
    # pending like own.
    DELAY="${UNIT_CLAIM_RETRY_DELAY:-2}"
    READS=1
    while :; do
        OWN=$(jq -r --arg login "$LOGIN" "$CS_JQ_DEFS .assignees | own_of(\$login)" "$T/facts.json") \
            || unreadable "the assignee list could not be read" "re-run: $COMMAND"
        HOLDERS=$(jq -r --arg login "$LOGIN" "$CS_JQ_DEFS .assignees | cs_others(\$login) | join(\",\")" "$T/facts.json")
        case "$MODE:$OWN" in
            verify-take:own) VERDICT=take-confirmed; RC=0 ;;
            verify-take:contested|verify-take:held) VERDICT=take-crowded; RC=10 ;;
            verify-take:none) VERDICT=take-dropped; RC=13 ;;
            verify-release:none|verify-release:held) VERDICT=released; RC=0 ;;
            verify-release:own|verify-release:contested) VERDICT=release-pending; RC=13 ;;
            *) unreadable "the assignee list could not be classified" "re-run: $COMMAND" ;;
        esac
        # Exit 13 waits for the third read; everything else decides now.
        [ "$RC" -eq 13 ] && [ "$READS" -lt 3 ] || break
        sleep "$DELAY"
        READS=$((READS + 1))
        fetch
    done
    case "$OWN" in none) CLAIM=free ;; *) CLAIM="$OWN" ;; esac
    REF=$(issue_ref)
    ats() { printf '%s' "$1" | sed 's/^/@/; s/,/, @/g'; }
    REASON=""
    NEXT=""
    case "$VERDICT" in
        take-crowded)
            REASON="$REF is assigned to $(ats "$HOLDERS") as well as or instead of @$LOGIN"
            NEXT="remove only @$LOGIN from $REF (gh issue edit ${REF##*#} --repo ${REF%#*} --remove-assignee $LOGIN), leave $(ats "$HOLDERS") assigned, and pick other work or ask $(ats "$HOLDERS") about $REF" ;;
        take-dropped)
            REASON="$REF does not list @$LOGIN after $READS reads: GitHub dropped the assignment"
            NEXT="make @$LOGIN a collaborator with write access on ${REF%#*}, or grant the token Issues write permission on it, then re-run" ;;
        release-pending)
            REASON="$REF still lists @$LOGIN after $READS reads"
            NEXT="run gh issue edit ${REF##*#} --repo ${REF%#*} --remove-assignee $LOGIN, then re-run: $COMMAND" ;;
    esac
    printf 'issue=%s\nlogin=%s\nclaim=%s\nholders=%s\nreads=%s\nverdict=%s\n' \
        "$REF" "$LOGIN" "$CLAIM" "$HOLDERS" "$READS" "$VERDICT"
    [ -z "$REASON" ] || printf 'reason=%s\nnext=%s\n' "$REASON" "$NEXT"
    exit "$RC"
fi

NOW="${UNIT_CLAIM_NOW:-$(date +%s)}"
cs_classify "$LOGIN" "$NOW" < "$T/facts.json" > "$T/claim.json" 2> "$T/err" \
    || unreadable "the claim could not be classified: $(lib_scrub < "$T/err" | tr '\n' ' ')" "re-run: $COMMAND"

field() { jq -r "$1" "$T/claim.json"; }
CLAIM=$(field .claim)
HOLDERS=$(field '.holders | join(",")')
VIA=$(field .claim_via)
PR=$(field .pr)
[[ "$PR" =~ $RE_PR_URL ]] || PR="a pull request"
REF=$(issue_ref)

ASSIGNABLE=yes
[ "$(field .assignable)" = true ] || ASSIGNABLE=no
case "$CLAIM:$VIA" in
    free:*|own:roadmap)
        # A take the login would have to write. Where it can't assign issues,
        # it writes nothing: getting assigned is the person's job there.
        if [ "$ASSIGNABLE" = yes ]; then VERDICT=take-free; RC=0
        else VERDICT=take-needs-assignment; RC=14; fi ;;
    own:*) VERDICT=take-own; RC=0 ;;
    held:*) VERDICT=take-held; RC=10 ;;
    contested:*) VERDICT=take-held; RC=11 ;;
    done:*) VERDICT=take-done; RC=12 ;;
    *) unreadable "the classifier returned no claim" "re-run: $COMMAND" ;;
esac

ats() { printf '%s' "$1" | sed 's/^/@/; s/,/, @/g'; }
NEXT=""
case "$CLAIM:$VIA" in
    held:assignee) NEXT="ask $(ats "$HOLDERS") to unassign $REF, or reassign it on GitHub, then re-run" ;;
    held:pr) NEXT="$REF has open pull request $PR by $(ats "$HOLDERS"); close it or assign the issue, then re-run" ;;
    held:roadmap) NEXT="$REF is held through its roadmap issue $PARENT by $(ats "$HOLDERS"); ask them to unassign $PARENT, then re-run" ;;
    contested:assignee) NEXT="unassign one of $(ats "$LOGIN,$HOLDERS") on $REF, then re-run" ;;
    contested:pr) NEXT="$REF has open pull request $PR by $(ats "$HOLDERS"), not a collaborator; a person closes it or assigns the issue, then re-run" ;;
    contested:roadmap) NEXT="unassign one of $(ats "$LOGIN,$HOLDERS") on $PARENT, then re-run" ;;
    done:*) NEXT="$REF is closed or merged; pick another unit" ;;
esac
[ "$VERDICT" != take-needs-assignment ] \
    || NEXT="@$LOGIN can't assign issues in ${REF%#*}; get $REF assigned to @$LOGIN the way ${REF%#*} assigns issues, then re-run"

printf 'issue=%s\nlogin=%s\nclaim=%s\nholders=%s\nvia=%s\npr_open=%s\nlast_activity=%s\nage_hours=%s\nsilent=%s\nparent=%s\nassignable=%s\nverdict=%s\n' \
    "$REF" "$LOGIN" "$CLAIM" "$HOLDERS" "$VIA" "$(field .pr_open)" "$(field .last_activity)" \
    "$(field .age_hours)" "$(field .silent)" "$PARENT" "$ASSIGNABLE" "$VERDICT"
[ -z "$NEXT" ] || printf 'next=%s\n' "$NEXT"
exit "$RC"
