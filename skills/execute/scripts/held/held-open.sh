#!/usr/bin/env bash
# held-open.sh -- take a free unit by opening its pull request early: a draft
# in the issue's own repository whose only commit is an empty start commit and
# whose body closes the issue, recorded in the fleet's record before anything
# else is pushed.
#
# Order of work:
#
#   1. Check every value before any git or gh call: owner and repository
#      against GitHub's name grammar, the number as digits, the branch with
#      `git check-ref-format --branch`. With --topic, the branch is mapped
#      first (held-lib.sh held_branch_name: a session/ branch becomes
#      docs/<topic>); the result must pass held_branch_check, so no session,
#      run or fleet id reaches GitHub in a branch name.
#   2. A pending/ entry for the repository and branch (a session that died
#      between creating the pull request and recording it): the open pull
#      requests on that head, authored by the fleet's login and created after
#      the entry, decide. Exactly one is recorded as held and nothing new is
#      created; none means the create never happened and the open goes on;
#      more than one exits 3 with one pr= line each and no contested= line.
#   3. held-read.sh on the issue. holder=mine on the issue's own pull request
#      (a resumed session) prints that pull request and opens nothing. A
#      holder other than free (or mine through the roadmap) exits 3.
#   4. The branch and its start commit `chore: start work on #N`, added only
#      when the branch has nothing beyond the default branch:
#        - in a checkout of the issue's repository (gh repo view names it),
#          locally: HEAD when the current branch is the target or a session/
#          branch (which stays as niwa made it: HEAD is pushed to the
#          work-named branch), else refs/heads/<branch>, made at the default
#          branch tip when it doesn't exist. The commit is built with
#          `git commit-tree`, so the index and work tree are not touched;
#        - from any other checkout, through GitHub's git data API: one empty
#          commit on the default tip's tree and one ref at it, created
#          without force. The commit request sets no author or committer.
#   5. The pending/ entry, then the push (held-lib.sh held_push_from, never
#      forcing) or the ref creation.
#   6. gh pr create --draft in the issue's repository, the issue's title as
#      one argument and the body exactly
#        Closes #N.
#
#        The description is written when there is work to show.
#   7. The held/ entry (state held), the pending/ entry removed, and
#      held-check.sh: a lower-numbered closing pull request, or one in another
#      repository of the owner, makes it withdraw (exit 4, yielded_to=).
#
# A contested branch: origin already has it and the record doesn't hold it,
# a push refused because it exists, held_push's behind (the branch moved
# under a fresh take), or GitHub's 422 `Reference already exists` on the ref
# creation. Nothing is forced. The issue is re-read: an open closing pull
# request of class other or cant-tell now holds it, so the open yields to it
# (exit 4, yielded_to=, with no pull request of its own to close); otherwise
# it exits 3 with contested=<branch> and a next= line for a person.
#
# Usage:
#   held-open.sh --issue <owner/repo#n> --branch <branch> [--topic <topic>]
#                (--fleet <id> | --session <name>)
#
# Output and exit codes:
#   0   pr=<owner/repo#n>, url=<url>, state=held
#   2   a bad value, or a read or write that failed: one next= line
#   3   the holder isn't free, the branch is contested (contested=<branch>),
#       or several pending matches (pr= lines, no contested=): one next= line
#   4   withdrew or yielded: yielded_to=<owner/repo#m> (state=withdrawn when
#       its own pull request was closed) and one next= line
#   64  usage (one next= line)
#
# Every next= line carries only checked values: repositories, numbers and
# branch names. No title or body is printed.
#
# Test hooks: HELD_READ_BIN and HELD_CHECK_BIN name held-read.sh and
# held-check.sh.
#
# Requires: bash 3.2+, git, gh, jq, koto.
set -uo pipefail

PROG=held-open
SELF_DIR=$(CDPATH='' cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 64
# shellcheck source=held-lib.sh
. "$SELF_DIR/held-lib.sh"
READ_BIN=${HELD_READ_BIN:-"$SELF_DIR/held-read.sh"}
CHECK_BIN=${HELD_CHECK_BIN:-"$SELF_DIR/held-check.sh"}

say() { printf '%s: %s\n' "$PROG" "$1" >&2; }
usage() {
    say "$1"
    echo "usage: held-open.sh --issue <owner/repo#n> --branch <branch> [--topic <topic>] (--fleet <id> | --session <name>)" >&2
    printf 'next=run held-open.sh --issue <owner/repo#n> --branch <branch> --fleet <id>\n'
    exit 64
}
fail() { say "$1"; printf 'next=%s\n' "$3"; exit "$2"; }

ISSUE="" BRANCH="" TOPIC="" FLEET="" SESSION="" SEEN=" "
while [ $# -gt 0 ]; do
    case "$1" in
        --issue|--branch|--topic|--fleet|--session)
            [ $# -ge 2 ] || usage "$1 needs a value"
            case "$SEEN" in *" $1 "*) usage "$1 given more than once" ;; esac
            SEEN="$SEEN$1 "
            case "$1" in
                --issue) ISSUE="$2" ;;
                --branch) BRANCH="$2" ;;
                --topic) TOPIC="$2" ;;
                --fleet) FLEET="$2" ;;
                --session) SESSION="$2" ;;
            esac
            shift 2
            ;;
        *) usage "unexpected argument" ;;
    esac
done
[ -n "$ISSUE" ] && [ -n "$BRANCH" ] || usage "--issue and --branch are required"
[ -z "$FLEET" ] || [ -z "$SESSION" ] || usage "--fleet and --session name the fleet two ways; give one"

# --- 1. the values ----------------------------------------------------------

case "$ISSUE" in */*'#'*) ;; *) fail "the issue is not owner/repo#n" 2 "pass --issue as owner/repo#n" ;; esac
OWNER=${ISSUE%%/*}
REST=${ISSUE#*/}
NAME=${REST%%#*}
NUMBER=${ISSUE##*#}
hl_valid_owner "$OWNER" || fail "the issue's owner is not a GitHub owner name" 2 "pass --issue as owner/repo#n"
hl_valid_repo "$NAME" || fail "the issue's repository is not a GitHub repository name" 2 "pass --issue as owner/repo#n"
hl_valid_number "$NUMBER" || fail "the issue's number is not digits" 2 "pass --issue as owner/repo#n"
SLUG="$OWNER/$NAME"
ISSUE="$SLUG#$NUMBER"
git check-ref-format --branch "$BRANCH" >/dev/null 2>&1 \
    || fail "--branch is not a branch name git accepts" 2 "pass a work-named branch, such as feature/$NUMBER-<desc>"
[ -z "$TOPIC" ] || [[ $TOPIC =~ ^[a-z0-9][a-z0-9-]*$ ]] || fail "--topic is not a topic slug" 2 "pass --topic as a lowercase slug"

TARGET="$BRANCH"
if [ -n "$TOPIC" ]; then
    TARGET=$(held_branch_name "$TOPIC" "$BRANCH") || fail "the branch can't be mapped" 2 "pass --topic as a lowercase slug"
    TARGET=${TARGET#branch=}
fi
CHECK_OUT=$(held_branch_check "$TARGET" "$TOPIC") || {
    say "the branch name carries a session, run or fleet id"
    printf '%s\n' "$CHECK_OUT"
    exit 2
}
hl_valid_branch "$TARGET" || fail "the branch is not one the record can hold" 2 "pass a work-named branch, such as feature/$NUMBER-<desc>"

RC=0
FLEET=$(hl_resolve_fleet "$FLEET" "$SESSION") || RC=$?
[ "$RC" -eq 0 ] || fail "the fleet can't be read" 2 "pass --fleet <id> or a --session with a fleet_id"
[ -n "$FLEET" ] || fail "no fleet is named, so nothing can record the pull request" 2 "run fleet-id.sh ensure <session>, then pass --session <session>"

NEXT_RETRY="check gh auth status and the network, then run held-open.sh --issue $ISSUE --branch $TARGET again"
NEXT_RECORD="check that the session store can write the fleet's record session, then run held-open.sh --issue $ISSUE --branch $TARGET again"

T=$(mktemp -d "${TMPDIR:-/tmp}/held-open.XXXXXX") || fail "no scratch directory" 2 "check TMPDIR, then run held-open.sh again"
trap 'rm -rf "$T"' EXIT

# pr_url <n>: the pull request's URL.
pr_url() {
    gh pr view "$1" --repo "$SLUG" --json url --jq .url </dev/null
}
# finish_held <n>: record, drop the pending entry, re-check, and report.
finish_held() {
    local n="$1" url rc=0 out
    hl_held_json "$SLUG" "$n" "$ISSUE" "$TARGET" held | hl_write "$FLEET" "$(hl_key_held "$OWNER" "$NAME" "$n")" \
        || fail "could not record $SLUG#$n in the fleet record" 2 "$NEXT_RECORD"
    hl_remove "$FLEET" "$(hl_key_pending "$OWNER" "$NAME" "$TARGET")" \
        || fail "could not remove the pending entry for $TARGET" 2 "$NEXT_RECORD"
    out=$(bash "$CHECK_BIN" --pr "$SLUG#$n" --fleet "$FLEET") || rc=$?
    case "$rc" in
        0)
            url=$(pr_url "$n") || fail "gh pr view $n failed" 2 "$NEXT_RETRY"
            printf 'pr=%s#%s\nurl=%s\nstate=held\n' "$SLUG" "$n" "$url"
            exit 0
            ;;
        *) printf '%s\n' "$out"; exit "$rc" ;;
    esac
}

# --- 2. a pending entry -----------------------------------------------------

PKEY=$(hl_key_pending "$OWNER" "$NAME" "$TARGET") || fail "the branch is not one the record can hold" 2 "pass a work-named branch"
RECOVER=""
RC=0
PENDING=$(hl_read "$FLEET" "$PKEY") || RC=$?
case "$RC" in
    0)
        AT=$(printf '%s' "$PENDING" | jq -r '.created_at')
        LOGIN=$(gh api user --jq .login </dev/null) || fail "gh api user failed" 2 "$NEXT_RETRY"
        [[ $LOGIN =~ ^[A-Za-z0-9][A-Za-z0-9-]*(\[bot\])?$ ]] || fail "gh api user returned an unusable login" 2 "$NEXT_RETRY"
        LIST=$(gh pr list --repo "$SLUG" --head "$TARGET" --state open \
            --json number,author,createdAt,isCrossRepository,headRefName --limit 100 </dev/null) \
            || fail "gh pr list failed for $SLUG head $TARGET" 2 "$NEXT_RETRY"
        MATCH=$(printf '%s' "$LIST" | jq -r --arg l "$LOGIN" --arg at "$AT" --arg h "$TARGET" '
            if type != "array" then error("not an array") else . end
            | .[] | select(.isCrossRepository == false and .headRefName == $h
                and (.author.login // "") == $l and (.createdAt // "") >= $at and (.number | type) == "number")
            | .number' 2>/dev/null) || fail "gh pr list returned something that is not a list of pull requests" 2 "$NEXT_RETRY"
        COUNT=$(grep -c . <<<"$MATCH")
        case "$COUNT" in
            0) RECOVER=recover ;;
            1) finish_held "$MATCH" ;;
            *)
                say "several open pull requests on $SLUG head $TARGET match the pending entry"
                while IFS= read -r m; do printf 'pr=%s#%s\n' "$SLUG" "$m"; done <<<"$MATCH"
                printf 'next=close all but one of the pull requests on %s head %s, then run held-open.sh again\n' "$SLUG" "$TARGET"
                exit 3
                ;;
        esac
        ;;
    1) ;;
    *) fail "the fleet record can't be read" 2 "$NEXT_RECORD" ;;
esac

# --- 3. the holder ----------------------------------------------------------

# read_issue: held-read.sh into READ, or exit 2.
read_issue() {
    local rc=0
    READ=$(bash "$READ_BIN" --issue "$ISSUE" --fleet "$FLEET") || rc=$?
    [ "$rc" -eq 0 ] || fail "the read of $ISSUE failed" 2 "$NEXT_RETRY"
}
# claimants: the issue's own open closing pull requests of class other or
# cant-tell, the lowest-numbered one in the issue's repository first.
claimants() {
    awk -v slug="$SLUG" '/^pr=/ && !/ via=roadmap/ && / class=(other|cant-tell) / {
        ref = $1; sub(/^pr=/, "", ref); r = ref; sub(/#.*/, "", r); m = ref; sub(/.*#/, "", m)
        printf "%d %d %s\n", (tolower(r) == tolower(slug)) ? 0 : 1, m, ref }' <<<"$READ" \
        | sort -n -k1,1 -k2,2 | awk '{ print $3 }'
}

read_issue
HOLDER=$(sed -n 's/^holder=//p' <<<"$READ" | sed -n 1p)
MINE=$(awk '/^pr=/ && !/ via=roadmap/ && / class=mine / { sub(/^pr=/, "", $1); print $1; exit }' <<<"$READ")
case "$HOLDER" in
    mine)
        if [ -n "$MINE" ]; then
            hl_valid_ref "$MINE" || fail "the read named an unusable pull request" 2 "$NEXT_RETRY"
            URL=$(gh pr view "${MINE##*#}" --repo "${MINE%%#*}" --json url --jq .url </dev/null) \
                || fail "gh pr view ${MINE##*#} failed" 2 "$NEXT_RETRY"
            printf 'pr=%s\nurl=%s\nstate=held\n' "$MINE" "$URL"
            exit 0
        fi
        ;;
    free) ;;
    other|assigned-elsewhere)
        HELD_BY=$(awk '/^pr=/ && / class=(other|cant-tell) / { sub(/^pr=/, "", $1); print $1 }' <<<"$READ" | sed -n 1p)
        say "$ISSUE is not free ($HOLDER)"
        if [ -n "$HELD_BY" ]; then
            printf 'next=%s holds %s; take another unit\n' "$HELD_BY" "$ISSUE"
        else
            printf 'next=another account is assigned to %s; take another unit\n' "$ISSUE"
        fi
        exit 3
        ;;
    *) fail "the read of $ISSUE printed no holder" 2 "$NEXT_RETRY" ;;
esac

# --- 4 and 5. the branch, the start commit, the push ------------------------

REPO_JSON=$(gh api "repos/$SLUG" </dev/null) || fail "gh api repos/$SLUG failed" 2 "$NEXT_RETRY"
DEF=$(printf '%s' "$REPO_JSON" | jq -r 'if type == "object" then (.default_branch // "") else "" end' 2>/dev/null)
hl_valid_branch "$DEF" || fail "the default branch of $SLUG is unusable" 2 "$NEXT_RETRY"
[ "$TARGET" != "$DEF" ] || fail "--branch names the default branch" 2 "pass a work-named branch, such as feature/$NUMBER-<desc>"
TITLE=$(gh issue view "$NUMBER" --repo "$SLUG" --json title --jq .title </dev/null) || fail "gh issue view $NUMBER failed" 2 "$NEXT_RETRY"
[ -n "$TITLE" ] || fail "$ISSUE has an empty title" 2 "give $ISSUE a title, then run held-open.sh again"
MSG="chore: start work on #$NUMBER"

# contested: the branch is someone else's. Yield to a claimant the re-read
# shows, else report the branch.
contested() {
    local win
    hl_remove "$FLEET" "$PKEY" || fail "could not remove the pending entry for $TARGET" 2 "$NEXT_RECORD"
    read_issue
    win=$(claimants | sed -n 1p)
    if [ -n "$win" ]; then
        say "$TARGET is contested and $win holds $ISSUE"
        printf 'yielded_to=%s\n' "$win"
        printf 'next=%s holds %s; take another unit\n' "$win" "$ISSUE"
        exit 4
    fi
    say "origin's $TARGET is a branch this fleet doesn't hold"
    printf 'contested=%s\n' "$TARGET"
    printf "next=origin's %s is a branch this fleet can't tell is its own; a person checks who holds it, and the take moves to another unit\n" "$TARGET"
    exit 3
}

write_pending() {
    hl_pending_json "$SLUG" "$TARGET" "$ISSUE" | hl_write "$FLEET" "$PKEY" \
        || fail "could not write the pending entry for $TARGET" 2 "$NEXT_RECORD"
}

LOCAL=0
HERE_SLUG=$(gh repo view --json nameWithOwner --jq .nameWithOwner </dev/null 2>"$T/repo-view.err") || HERE_SLUG=""
if [ -n "$HERE_SLUG" ] && [ "$(printf '%s' "$HERE_SLUG" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$SLUG" | tr 'A-Z' 'a-z')" ]; then
    LOCAL=1
fi

if [ "$LOCAL" -eq 1 ]; then
    git fetch -q origin "refs/heads/$DEF" </dev/null >&2 || fail "git fetch of $DEF failed" 2 "$NEXT_RETRY"
    TIP=$(git rev-parse --verify -q "FETCH_HEAD^{commit}") || fail "the default branch tip can't be read" 2 "$NEXT_RETRY"
    CUR=$(git symbolic-ref -q --short HEAD) || CUR=""
    case "$CUR" in
        "$TARGET"|session/*) SRC=HEAD ;;
        *)
            SRC="refs/heads/$TARGET"
            if ! git rev-parse --verify -q "$SRC" >/dev/null; then
                git update-ref "$SRC" "$TIP" "" || fail "could not create the local branch $TARGET" 2 "$NEXT_RETRY"
            fi
            ;;
    esac
    OLD=$(git rev-parse --verify -q "$SRC^{commit}") || fail "the branch $TARGET can't be read" 2 "$NEXT_RETRY"
    AHEAD=$(git rev-list --count "$TIP..$OLD") || fail "git rev-list failed" 2 "$NEXT_RETRY"
    if [ "$AHEAD" -eq 0 ]; then
        NEW=$(git commit-tree "$OLD^{tree}" -p "$OLD" -m "$MSG" </dev/null) || fail "git commit-tree failed" 2 "$NEXT_RETRY"
        git update-ref "$SRC" "$NEW" "$OLD" || fail "could not add the start commit to $TARGET" 2 "$NEXT_RETRY"
    fi
    write_pending
    RC=0
    held_push_from "$SRC" "$TARGET" "$SLUG" "$FLEET" $RECOVER >"$T/push" || RC=$?
    case "$RC" in
        0) ;;
        3|5) contested ;;
        *) fail "the push of $TARGET failed" 2 "$NEXT_RETRY" ;;
    esac
else
    TIP=$(gh api "repos/$SLUG/git/ref/heads/$DEF" --jq .object.sha </dev/null) || fail "the default branch tip of $SLUG can't be read" 2 "$NEXT_RETRY"
    [[ $TIP =~ ^[0-9a-f]{40}$ ]] || fail "the default branch tip of $SLUG is unusable" 2 "$NEXT_RETRY"
    TREE=$(gh api "repos/$SLUG/git/commits/$TIP" --jq .tree.sha </dev/null) || fail "the default branch tree of $SLUG can't be read" 2 "$NEXT_RETRY"
    [[ $TREE =~ ^[0-9a-f]{40}$ ]] || fail "the default branch tree of $SLUG is unusable" 2 "$NEXT_RETRY"
    write_pending
    NEW=$(gh api -X POST "repos/$SLUG/git/commits" -f message="$MSG" -f tree="$TREE" -f "parents[]=$TIP" --jq .sha </dev/null) \
        || fail "the start commit can't be created in $SLUG" 2 "$NEXT_RETRY"
    [[ $NEW =~ ^[0-9a-f]{40}$ ]] || fail "the start commit's id is unusable" 2 "$NEXT_RETRY"
    RC=0
    gh api -X POST "repos/$SLUG/git/refs" -f ref="refs/heads/$TARGET" -f sha="$NEW" </dev/null >"$T/ref" 2>"$T/ref.err" || RC=$?
    if [ "$RC" -ne 0 ]; then
        if grep -q 'Reference already exists' "$T/ref" "$T/ref.err"; then
            contested
        fi
        cat "$T/ref.err" >&2
        fail "the branch $TARGET can't be created in $SLUG" 2 "$NEXT_RETRY"
    fi
fi

# --- 6 and 7. the draft, the record, the re-check ---------------------------

printf 'Closes #%s.\n\nThe description is written when there is work to show.\n' "$NUMBER" >"$T/body"
URL=$(gh pr create --draft --repo "$SLUG" --base "$DEF" --head "$TARGET" --title "$TITLE" --body-file "$T/body" </dev/null) \
    || fail "gh pr create failed for $SLUG head $TARGET; the pending entry stays for the next run" 2 "$NEXT_RETRY"
URL=$(printf '%s\n' "$URL" | grep -E '^https://[^ ]+/pull/[1-9][0-9]*$' | tail -n 1)
[ -n "$URL" ] || fail "gh pr create printed no pull request URL" 2 "$NEXT_RETRY"
finish_held "${URL##*/}"
