#!/usr/bin/env bash
# check-ci-layout_test.sh -- test harness for scripts/check-ci-layout.sh.
#
# Usage: bash scripts/check-ci-layout_test.sh
#
# Each case writes a small workflow directory under a scratch directory and
# runs the guard over it, checking the exit status and that the violation
# names the file and the rule. The last case runs the guard over this
# repository's own workflows. Requires mikefarah yq v4 and python3, like the
# guard itself.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
GUARD="$SCRIPT_DIR/check-ci-layout.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-ci-layout-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
ktg_on_exit cleanup

RC=0
OUT=""
guard() { # guard [<dir>]
    RC=0
    OUT=$("$GUARD" "$@" 2>&1) || RC=$?
}
has() { grep -qF -- "$1" <<<"$OUT"; }
count() { printf '%s\n' "$OUT" | grep -c -- "$1"; }

GROUP='${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}'
CANCEL='${{ github.event_name == '"'"'pull_request'"'"' }}'
WATCHDOG_GROUP='${{ github.workflow }}-${{ github.event_name == '"'"'pull_request'"'"' && github.ref || '"'"'main'"'"' }}'

JOBS='jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - run: "true"'

# workflow <dir> <file> <name> <on block> [<group> [<cancel-in-progress>]]
# writes one workflow; with no group it has no concurrency block.
workflow() {
    local dir=$1 file=$2 name=$3 on=$4
    mkdir -p "$dir"
    {
        printf 'name: %s\n%s\n' "$name" "$on"
        if [ $# -ge 5 ]; then
            printf 'concurrency:\n  group: %s\n  cancel-in-progress: %s\n' "$5" "${6:-$CANCEL}"
        fi
        printf '%s\n' "$JOBS"
    } >"$dir/$file"
}

ON_PR='on:
  pull_request:'
ON_PR_PUSH='on:
  pull_request:
  push:
    branches: [main]'
ON_CALL='on:
  workflow_call:'

# good <dir> writes a directory every rule holds for: a pull-request workflow,
# one that also runs on a push, a pull_request_target one, the watchdog with
# its own block, a reusable workflow and a dispatch-only one with no block.
good() {
    workflow "$1" pr.yml "PR checks" "$ON_PR" "$GROUP"
    workflow "$1" pr-push.yml "PR and push checks" "$ON_PR_PUSH" "$GROUP"
    workflow "$1" target.yaml "Target checks" 'on: pull_request_target' "$GROUP"
    workflow "$1" macos-floor-watchdog.yml "macOS floor watchdog" "$ON_PR_PUSH" "$WATCHDOG_GROUP"
    workflow "$1" reusable.yml "Reusable" "$ON_CALL"
    workflow "$1" dispatch.yml "Dispatch" 'on: workflow_dispatch'
}

good "$T/good"
guard "$T/good"
if [ "$RC" -eq 0 ] && has "6 workflows, layout rules hold"; then
    pass "pull-request workflows with the block, the watchdog with its own, and block-free reusable and dispatch workflows pass"
else
    fail "good directory (rc=$RC): $OUT"
fi

good "$T/missing"
workflow "$T/missing" bare.yml "Bare" "$ON_PR_PUSH"
guard "$T/missing"
if [ "$RC" -eq 1 ] && has "bare.yml: concurrency-block: the workflow runs on a pull request and has no workflow-level concurrency block" \
    && has "      group: $GROUP" && [ "$(count ': concurrency-block: ')" -eq 1 ]; then
    pass "a pull-request workflow missing the block fails, naming the file and the block"
else
    fail "missing block (rc=$RC): $OUT"
fi

good "$T/target-missing"
workflow "$T/target-missing" target.yaml "Target checks" 'on: [pull_request_target]'
guard "$T/target-missing"
if [ "$RC" -eq 1 ] && has "target.yaml: concurrency-block: "; then
    pass "a pull_request_target workflow missing the block fails"
else
    fail "pull_request_target without the block (rc=$RC): $OUT"
fi

# A changed expression, three ways: another group key, a block that never
# cancels, and an extra key beside the two.
good "$T/changed-group"
workflow "$T/changed-group" pr.yml "PR checks" "$ON_PR" '${{ github.workflow }}-${{ github.ref }}'
guard "$T/changed-group"
if [ "$RC" -eq 1 ] && has "pr.yml: concurrency-block: the workflow-level concurrency block is not the expected one" \
    && [ "$(count ': concurrency-block: ')" -eq 1 ]; then
    pass "a block with a changed group expression fails, naming the file"
else
    fail "changed group (rc=$RC): $OUT"
fi

good "$T/changed-cancel"
workflow "$T/changed-cancel" pr.yml "PR checks" "$ON_PR" "$GROUP" true
guard "$T/changed-cancel"
if [ "$RC" -eq 1 ] && has "pr.yml: concurrency-block: the workflow-level concurrency block is not the expected one"; then
    pass "a block with a changed cancel-in-progress fails"
else
    fail "changed cancel-in-progress (rc=$RC): $OUT"
fi

good "$T/quoted"
workflow "$T/quoted" pr.yml "PR checks" "$ON_PR" "\"$GROUP\""
guard "$T/quoted"
if grep -qF "group: \"$GROUP\"" "$T/quoted/pr.yml" && [ "$RC" -eq 1 ] && has "pr.yml: concurrency-block: "; then
    pass "a block that parses the same but is not the verbatim text fails"
else
    fail "quoted group (rc=$RC): $OUT"
fi

# The block has to be the workflow's own: a job-level copy doesn't cancel the
# run's other jobs.
good "$T/job-level"
{
    printf 'name: PR checks\n%s\njobs:\n  check:\n    runs-on: ubuntu-latest\n' "$ON_PR"
    printf '    concurrency:\n      group: %s\n      cancel-in-progress: %s\n' "$GROUP" "$CANCEL"
    printf '    steps:\n      - run: "true"\n'
} >"$T/job-level/pr.yml"
guard "$T/job-level"
if [ "$RC" -eq 1 ] && has "pr.yml: concurrency-block: the workflow runs on a pull request and has no workflow-level concurrency block"; then
    pass "a block on a job instead of the workflow fails"
else
    fail "job-level block (rc=$RC): $OUT"
fi

# The commit SHA as the fallback, as the block read before the run ID.
good "$T/sha"
sed 's/|| github\.run_id }}/|| github.sha }}/' "$T/good/pr-push.yml" >"$T/sha/pr-push.yml"
workflow "$T/sha" dispatch.yml "Dispatch" 'on: workflow_dispatch' 'dispatch-${{ github.sha }}' false
guard "$T/sha"
if grep -qF 'github.sha }}' "$T/sha/pr-push.yml" && [ "$RC" -eq 1 ] \
    && has "pr-push.yml: concurrency-sha: " && has "pr-push.yml: concurrency-block: " \
    && has "dispatch.yml: concurrency-sha: " && [ "$(count ': concurrency-sha: ')" -eq 2 ]; then
    pass "github.sha in a concurrency block fails, on a pull-request workflow and on any other"
else
    fail "sha fallback (rc=$RC): $OUT"
fi

# The watchdog is excused from the standard block, not from having one.
good "$T/watchdog-standard"
workflow "$T/watchdog-standard" macos-floor-watchdog.yml "macOS floor watchdog" "$ON_PR_PUSH" "$GROUP"
guard "$T/watchdog-standard"
if [ "$RC" -eq 1 ] && has "macos-floor-watchdog.yml: concurrency-block: " && has "this file is the named exception" \
    && has "      group: $WATCHDOG_GROUP"; then
    pass "the watchdog with the standard block fails: its runs on main must share one group"
else
    fail "watchdog with the standard block (rc=$RC): $OUT"
fi

good "$T/watchdog-weak"
workflow "$T/watchdog-weak" macos-floor-watchdog.yml "macOS floor watchdog" "$ON_PR_PUSH" "$WATCHDOG_GROUP" false
guard "$T/watchdog-weak"
if [ "$RC" -eq 1 ] && has "macos-floor-watchdog.yml: concurrency-block: "; then
    pass "the watchdog whose pull-request dry run is never cancelled fails"
else
    fail "watchdog that never cancels (rc=$RC): $OUT"
fi

# Only the file of that name is excused.
good "$T/other-exception"
workflow "$T/other-exception" pr.yml "PR checks" "$ON_PR" "$WATCHDOG_GROUP"
guard "$T/other-exception"
if [ "$RC" -eq 1 ] && has "pr.yml: concurrency-block: "; then
    pass "another workflow carrying the watchdog's block fails"
else
    fail "watchdog block on another file (rc=$RC): $OUT"
fi

good "$T/reusable"
workflow "$T/reusable" reusable.yml "Reusable" "$ON_CALL" "$GROUP"
guard "$T/reusable"
if [ "$RC" -eq 1 ] && has "reusable.yml: reusable-concurrency: the workflow has a workflow_call trigger and the workflow has a concurrency block" \
    && [ "$(count ': reusable-concurrency: ')" -eq 1 ]; then
    pass "a workflow_call workflow with a concurrency block fails, naming the file"
else
    fail "reusable with a block (rc=$RC): $OUT"
fi

# A reusable workflow that a pull request also triggers still gets no block.
good "$T/reusable-pr"
workflow "$T/reusable-pr" reusable.yml "Reusable" 'on:
  workflow_call:
  pull_request:'
guard "$T/reusable-pr"
if [ "$RC" -eq 0 ]; then
    pass "a workflow with both workflow_call and pull_request is not asked for the block"
else
    fail "reusable that also runs on pull_request (rc=$RC): $OUT"
fi

good "$T/duplicate"
workflow "$T/duplicate" twin.yml "PR checks" 'on: workflow_dispatch'
guard "$T/duplicate"
if [ "$RC" -eq 1 ] && has 'pr.yml: unique-names: the workflow is named "PR checks", and so is twin.yml' \
    && has 'twin.yml: unique-names: the workflow is named "PR checks", and so is pr.yml' \
    && [ "$(count ': unique-names: ')" -eq 2 ]; then
    pass "two workflow files with the same name fail, each naming the other"
else
    fail "duplicate names (rc=$RC): $OUT"
fi

guard "$T/no-such-dir"
if [ "$RC" -eq 2 ] && has "no such directory"; then
    pass "a directory that does not exist exits 2, not a silent pass"
else
    fail "missing directory (rc=$RC): $OUT"
fi

mkdir -p "$T/empty"
guard "$T/empty"
if [ "$RC" -eq 2 ] && has "no workflow in"; then
    pass "a directory with no workflow exits 2, not a silent pass"
else
    fail "empty directory (rc=$RC): $OUT"
fi

good "$T/broken"
printf 'name: [unclosed\n' >"$T/broken/broken.yml"
guard "$T/broken"
if [ "$RC" -eq 2 ] && has "could not read"; then
    pass "a workflow that is not YAML exits 2, not 0 or 1"
else
    fail "unparseable workflow (rc=$RC): $OUT"
fi

guard
if [ "$RC" -eq 0 ]; then
    pass "this repository's workflows hold every layout rule"
else
    fail "the repository's own workflows (rc=$RC): $OUT"
fi

printf '\nResults: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
