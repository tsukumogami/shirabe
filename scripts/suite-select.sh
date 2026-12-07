#!/usr/bin/env bash
# suite-select.sh -- the first step of a job that runs a suite list: does
# path skipping leave any entry of the list to run?
#
# Usage: suite-select.sh <list path from the root>
#
# Run from the root of the hosted checkout. It:
#   1. picks the base for path skipping as the job's "Choose the base for path
#      skipping" step does: on a pull request (EVENT_NAME=pull_request) the
#      merge commit's first parent, `git rev-parse HEAD^1`; on a push the
#      commit the push replaced, PUSH_BEFORE;
#   2. selects the list's entries as scripts/run-suites.sh would, through
#      scripts/lib/suite-run.sh: SUITE_EVENT and SUITE_READY as the job sets
#      them, and path skipping against that base. The library decides what
#      skips nothing (a change to the list, the runner, the library, a
#      composite action or a workflow file; a base the clone doesn't have);
#   3. writes any_selected=true|false to the file GITHUB_OUTPUT names, or
#      prints it when that is unset. false means the selection worked and
#      left no entry to run, so the job's setup and runner steps can be
#      skipped; then a line saying so, and the table of skipped entries, go
#      to the file GITHUB_STEP_SUMMARY names.
#
# It never fails the job and never skips by mistake: anything it can't decide
# (no first parent, no PUSH_BEFORE, an event other than a pull request or a
# push, a list it can't read, a selection the library refuses) writes
# any_selected=true, so the job runs as it would without this step. Each
# decision is one line of the log. A missing argument is a usage error, exit
# 2, with any_selected=true written all the same.
#
# Bash 3.2: no associative arrays, no mapfile.

set -uo pipefail

HERE=$(CDPATH='' cd "$(dirname "$0")" && pwd)
LIST=${1:-}

ANY=true
finish() {
    if [ -n "${GITHUB_OUTPUT:-}" ]; then
        echo "any_selected=$ANY" >>"$GITHUB_OUTPUT"
    else
        echo "any_selected=$ANY"
    fi
    exit "${1:-0}"
}
say() { echo "suite-select: $*"; }

if [ -z "$LIST" ]; then
    echo "usage: suite-select.sh <list path from the root>" >&2
    finish 2
fi

# The base, as the job's base step picks it. Only a pull request and a push
# are decided here: a scheduled or dispatched run, or any other event, runs.
case "${EVENT_NAME:-}" in
    pull_request)
        if ! base=$(git rev-parse -q --verify 'HEAD^1^{commit}' 2>/dev/null); then
            say "the checkout has no merge commit to read the base from; the job runs"
            finish
        fi
        ;;
    push)
        base=${PUSH_BEFORE:-}
        if [ -z "$base" ]; then
            say "PUSH_BEFORE is not set; the job runs"
            finish
        fi
        ;;
    *)
        say "path skipping decides nothing on a ${EVENT_NAME:-unnamed} event; the job runs"
        finish
        ;;
esac
case "${SUITE_EVENT:-}" in
    pr|push) ;;
    *)
        say "SUITE_EVENT is ${SUITE_EVENT:-not set}, not pr or push; the job runs"
        finish
        ;;
esac
say "path skipping compares with $base"

# shellcheck source=scripts/lib/suite-run.sh
. "$HERE/lib/suite-run.sh" || finish
SUITE_RUN_LABEL=suite-select

# The list's path from the root, as a diff names it, the way run-suites.sh
# finds it: a change to the list itself has to select every entry, and a list
# outside the repository can't be held to that.
ROOT=$(cd "$HERE/.." && pwd -P) || finish
if ! LIST_DIR=$(cd "$(dirname "$LIST")" 2>/dev/null && pwd -P); then
    say "$LIST is not a readable suite list; the job runs"
    finish
fi
LIST_REL=""
case "$LIST_DIR/" in
    "$ROOT"/*) LIST_REL="${LIST_DIR#"$ROOT"}/$(basename "$LIST")"; LIST_REL=${LIST_REL#/} ;;
esac
if [ -z "$LIST_REL" ]; then
    say "$LIST is outside the repository; the job runs"
    finish
fi
cd "$ROOT" || finish

if ! suite_run_load_list "$LIST_REL"; then
    say "the list can't be loaded; the job runs"
    finish
fi
unset SUITE_SLICE
SUITE_BASE=$base
if ! suite_run_select "$ROOT" "$LIST_REL"; then
    say "the selection was refused; the job runs"
    finish
fi

left=0
i=0
while [ "$i" -lt "$SR_COUNT" ]; do
    if [ "${SR_STATE[$i]}" = pending ]; then
        say "selected ${SR_NAME[$i]}"
        left=$((left + 1))
    fi
    i=$((i + 1))
done
if [ "$left" -gt 0 ]; then
    say "$left of the list's entries are selected; the job runs"
    finish
fi

ANY=false
say "no entry of $LIST_REL is selected; the job skips its setup and suites"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    printf '%s\n' "No changed path reaches an entry of \`$LIST_REL\`, so this job skipped its setup and ran no suite." \
        >>"$GITHUB_STEP_SUMMARY" 2>/dev/null || true
    suite_run_summary
fi
finish
