#!/usr/bin/env bash
#
# diff-base.sh - print the commit a pull-request check compares the tested
# tree with
#
# The checks that read only what a pull request changes each chose a base in
# workflow YAML, from the event's `pull_request.base.sha`. This is that choice
# as one script, so a hosted step and a local run make it the same way.
#
# Usage:
#   scripts/ci/diff-base.sh
#
# The base is, in order:
#   - $BASE_SHA when it is set and not empty: the base the caller names
#   - the first parent of HEAD when HEAD is a merge commit. A hosted
#     pull-request checkout is the merge of the pull request into its base
#     branch, and scripts/local-ci.sh builds the same merge, so in both the
#     first parent is the base branch's head and `<base>...HEAD` is what the
#     pull request changes.
#
# Exit codes:
#   0 - the base's commit id is on standard output
#   2 - there is no base: BASE_SHA is not set and HEAD is not a merge commit,
#       or the base names no commit
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

BASE=${BASE_SHA:-}
if [ -z "$BASE" ]; then
    if ! git rev-parse --verify --quiet 'HEAD^2^{commit}' >/dev/null; then
        echo "diff-base: no base to compare with: BASE_SHA is not set and HEAD is not a merge commit" >&2
        exit 2
    fi
    BASE='HEAD^1'
fi
if ! git rev-parse --verify --quiet "$BASE^{commit}"; then
    echo "diff-base: the base $BASE names no commit in this repository" >&2
    exit 2
fi
