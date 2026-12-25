#!/usr/bin/env bash
# merge-new-base.sh -- the step of ci-static.yml's job that follows the
# checkout: when a new base branch started the run, build the merge the checks
# are to test.
#
# Usage: merge-new-base.sh
#
# A pull_request run checks out the merge commit GitHub keeps for the pull
# request. GitHub makes a new one on a push, but after a base change that
# commit can still be the merge with the old base (seen on #3357): the checks
# would then pass without the files the new base brings into the diff. So this
# replaces the checkout with the merge of the pull request's head into the tip
# of the new base branch.
#
# It reads three variables, all from the event:
#   BASE_CHANGED  `true` when the event set a new base, else empty. Empty, the
#                 script leaves the checkout as it is.
#   BASE_REF      the new base branch. Its tip is read once, from the
#                 branches the checkout fetched.
#   HEAD_SHA      the pull request's head
#
# The log names the tree the script found, the two commits it merges and the
# tree it leaves. It never goes on with the merge it found: a branch or commit
# the clone doesn't have, a conflict, and a merge without exactly those two
# parents each fail the job.
#
# The steps before the list are declared in the verification map
# (`list_setup`); no local run starts this one.
#
# Exit codes:
#   0 -- no new base, or the merge is built and checked out
#   1 -- the merge could not be built

set -euo pipefail

refuse() {
    echo "::error::No static check ran on the new base: $*"
    exit 1
}

# A function, so bash has read all of it before git replaces this file.
main() {
    local found base head conflicts
    found=$(git rev-parse --verify 'HEAD^{tree}')
    echo "tree found: $found"
    if [ -z "${BASE_CHANGED:-}" ]; then
        echo "tree left:  $(git rev-parse --verify 'HEAD^{tree}') (no new base, so the checkout stays as it is)"
        return 0
    fi

    [ -n "${BASE_REF:-}" ] && [ -n "${HEAD_SHA:-}" ] || refuse "the event names no base branch or no head."

    base=$(git rev-parse -q --verify "refs/remotes/origin/$BASE_REF^{commit}") \
        || refuse "the branch $BASE_REF was not fetched. If it still exists, push to the pull request to start them again."
    head=$(git rev-parse -q --verify "$HEAD_SHA^{commit}") \
        || refuse "the pull request's head $HEAD_SHA was not fetched. Push to the pull request to start them again."
    echo "merging the head $head"
    echo "into $BASE_REF at  $base"

    git checkout -q --detach "$base" || refuse "$BASE_REF at $base could not be checked out."
    if ! git -c user.name=ci -c user.email=ci@example.com -c commit.gpgsign=false \
        merge -q --no-ff -m "Merge $head into $base" "$head"; then
        conflicts=$(git diff --name-only --diff-filter=U | tr '\n' ' ')
        # The job's last steps still read the suite list and its runner, so
        # they get the new base's files and none with conflict markers.
        git merge --abort || true
        [ -n "$conflicts" ] || refuse "git could not merge the head into $BASE_REF; its message is above."
        refuse "the pull request conflicts with $BASE_REF in: ${conflicts% }. Merge $BASE_REF into the pull request's branch, resolve the conflict and push."
    fi

    # --no-ff makes no commit when the base already holds the head.
    if [ "$(git rev-parse --verify 'HEAD^1')" != "$base" ] \
        || [ "$(git rev-parse -q --verify 'HEAD^2' || true)" != "$head" ]; then
        refuse "$BASE_REF already holds the pull request's head, so there is nothing to merge. Move the pull request back to its old base, or push a commit that $BASE_REF doesn't have."
    fi
    echo "tree left:  $(git rev-parse --verify 'HEAD^{tree}')"
}
main
