#!/usr/bin/env bash
# pr-head-tests.sh -- run ci-fix-tests.sh on the head of the run's own pull
# request, and record the answer.
# Part of the execute skill
#
# Usage:
#   pr-head-tests.sh judge --session <s> --repo <owner/repo> --head-branch <b>
#   pr-head-tests.sh name  --session <s> --repo <owner/repo> --head-branch <b>
#
# The pull request is the one held/held-own.sh finds (--state
# open-else-merged), and its head is what GitHub answers, never the checkout's
# HEAD: the two differ when something was pushed from elsewhere or a commit
# here wasn't pushed. A commit this checkout doesn't have is fetched from
# origin, together with the pull request's base branch.
#
# judge  ci_monitor's ci_fix_tests_judged gate. Clears `judged_head`, runs
#        ci-fix-tests.sh on the pull request's head and, only when that exits
#        0, writes the head to `judged_head`. merge_readiness hands the key to
#        merge-verdict.sh, so the run goes on at that head and no other. A
#        merged pull request is not judged: 0, with nothing recorded.
#          0 judged, or merged   1 a test isn't judged   2 could not decide
#        Every failure is a 2, a missing or invalid argument included, since a
#        code no edge names would leave the run with no way on.
#
# name   for the final report of a merged pull request: run_brief's directive
#        runs it on a `merged` verdict, and SKILL.md's Exit Paths when only
#        merge_confirm saw the merge (merged_head_unjudged). When
#        the pull request's head isn't `judged_head`, prints one
#        `untested: <path>` line per test file nobody judged, or one `could not
#        decide:` line saying why. The branch's commits are the ones the
#        default branch didn't have just before the merge (the merge commit's
#        first parent). It holds nothing: always 0.
#
# It writes `judged_head` and git's fetched objects, and nothing to GitHub.
#
# Requires: bash 3.2+, jq, koto, git, gh. Written without `set -e`.

set -u

HERE=$(cd "$(dirname "$0")" && pwd)
PROG=pr-head-tests
JUDGED_KEY=judged_head
RE_SHA='^[0-9a-f]{40}$'
RE_REPO='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
RE_BRANCH='^[A-Za-z0-9._/-]+$'
RE_SESSION='^[A-Za-z0-9][A-Za-z0-9._-]*$'

MODE=${1:-}
[ $# -eq 0 ] || shift
SESSION="" REPO="" BRANCH=""

# undecided <why>: a 2 for judge; for name, the line it prints and a 0.
undecided() {
    echo "$PROG: $1" >&2
    [ "$MODE" = name ] || exit 2
    printf 'could not decide: %s\n' "$1"
    exit 0
}

case "$MODE" in
    judge|name) ;;
    *) echo "usage: $PROG.sh judge|name --session <s> --repo <owner/repo> --head-branch <b>" >&2; exit 2 ;;
esac
while [ $# -gt 0 ]; do
    [ $# -ge 2 ] || undecided "$1 needs a value"
    case "$1" in
        --session) SESSION=$2 ;;
        --repo) REPO=$2 ;;
        --head-branch) BRANCH=$2 ;;
        *) undecided "unexpected argument [$1]" ;;
    esac
    shift 2
done
[[ $SESSION =~ $RE_SESSION ]] || undecided "--session [$SESSION] is not a koto session name"

# Cleared before anything is read, so a run that fails or is stopped part-way
# leaves no earlier answer to be read as this one's.
if [ "$MODE" = judge ]; then
    koto context remove "$SESSION" "$JUDGED_KEY" >/dev/null || undecided "could not clear context key $JUDGED_KEY"
fi

[[ $REPO =~ $RE_REPO ]] || undecided "--repo [$REPO] is not a single owner/repo"
[[ $BRANCH =~ $RE_BRANCH ]] || undecided "--head-branch [$BRANCH] is not an allowed branch name"

URL=$("$BASH" "$HERE/held/held-own.sh" --repo "$REPO" --head "$BRANCH" --state open-else-merged --session "$SESSION" </dev/null) \
    || undecided "the run's pull request on $REPO head $BRANCH could not be looked up"
[ -n "$URL" ] || undecided "no pull request of this run on $REPO head $BRANCH"
NUMBER=${URL##*/}
SNAP=$(gh pr view "$URL" --json state,headRefOid,baseRefName,mergeCommit </dev/null) || undecided "$URL could not be read"
IFS=' ' read -r STATE HEAD BASE MERGE <<EOF
$(jq -r '[.state // "-", .headRefOid // "-", .baseRefName // "-", .mergeCommit.oid // "-"] | join(" ")' <<<"$SNAP")
EOF
[[ $HEAD =~ $RE_SHA ]] || undecided "$URL reported no head commit"
[[ $BASE =~ $RE_BRANCH ]] || undecided "$URL reported no base branch"

# have <sha> <ref>...: the commit is here, fetching the refs from origin once
# when it isn't.
have() {
    local sha=$1
    shift
    git cat-file -e "$sha^{commit}" 2>/dev/null && return 0
    GIT_TERMINAL_PROMPT=0 git fetch -q --no-tags origin "$@" </dev/null
    git cat-file -e "$sha^{commit}" 2>/dev/null
}

if [ "$MODE" = judge ]; then
    if [ "$STATE" = MERGED ]; then
        echo "merged: $URL is merged, so its tests are named at the end of the run"
        exit 0
    fi
    have "$HEAD" "refs/pull/$NUMBER/head" "$BASE" || undecided "the head of $URL, $HEAD, could not be fetched"
    # Without the base branch here, ci-fix-tests.sh takes the default branch.
    set -- --head "$HEAD"
    if git rev-parse -q --verify "refs/remotes/origin/$BASE^{commit}" >/dev/null; then
        set -- "$@" --default "refs/remotes/origin/$BASE"
    fi
    "$BASH" "$HERE/ci-fix-tests.sh" "$SESSION" "$@"
    rc=$?
    case "$rc" in
        0) ;;
        1) exit 1 ;;
        *) exit 2 ;;
    esac
    printf '%s' "$HEAD" | koto context add "$SESSION" "$JUDGED_KEY" >/dev/null \
        || undecided "could not write context key $JUDGED_KEY"
    exit 0
fi

[ "$STATE" = MERGED ] || exit 0
# A missing key is the ordinary "no record" case, not a failure.
JUDGED=$(koto context get "$SESSION" "$JUDGED_KEY") || JUDGED=""
[ "$JUDGED" != "$HEAD" ] || exit 0
[[ $MERGE =~ $RE_SHA ]] || undecided "$URL is merged but reported no merge commit"
have "$HEAD" "refs/pull/$NUMBER/head" || undecided "the head of $URL, $HEAD, could not be fetched"
have "$MERGE" "$BASE" || undecided "the merge commit of $URL, $MERGE, could not be fetched"
git rev-parse -q --verify "$MERGE^1^{commit}" >/dev/null || undecided "the merge commit of $URL, $MERGE, has no parent here"
ERR=$(mktemp "${TMPDIR:-/tmp}/pr-head-tests.XXXXXX") || undecided "could not create a temporary file"
trap 'rm -f "$ERR"' EXIT
OUT=$("$BASH" "$HERE/ci-fix-tests.sh" "$SESSION" --head "$HEAD" --default "$MERGE^1" 2>"$ERR")
rc=$?
cat "$ERR" >&2
case "$rc" in
    0) exit 0 ;;
    1) printf '%s\n' "$OUT"; exit 0 ;;
    *) undecided "$(tail -n 1 "$ERR")" ;;
esac
