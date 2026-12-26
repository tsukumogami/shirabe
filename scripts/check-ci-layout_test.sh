#!/usr/bin/env bash
# check-ci-layout_test.sh -- test harness for scripts/check-ci-layout.sh.
#
# Usage: bash scripts/check-ci-layout_test.sh
#
# Each case writes a small workflow directory, or a small tree with suite
# lists, suites and a record of former jobs, under a scratch directory and
# runs the guard over it, checking the exit status and that the violation
# names the file and the rule. The last case runs the guard over this
# repository. Requires mikefarah yq v4 and python3, like the guard itself.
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

# pull_request_target alone is left out of the rule: the block's
# cancel-in-progress is false for that event, so it would queue runs, not
# cancel them. With pull_request beside it no block is right, and the
# workflow fails with the block as without it.
good "$T/target-only"
workflow "$T/target-only" target.yaml "Target checks" 'on: [pull_request_target]'
guard "$T/target-only"
if [ "$RC" -eq 0 ]; then
    pass "a workflow triggered only by pull_request_target is not asked for the block"
else
    fail "pull_request_target without the block (rc=$RC): $OUT"
fi

good "$T/target-and-pr"
workflow "$T/target-and-pr" target.yaml "Target checks" 'on: [pull_request_target, pull_request]'
guard "$T/target-and-pr"
if [ "$RC" -eq 1 ] && has "target.yaml: concurrency-block: the workflow runs on both pull_request and pull_request_target" \
    && [ "$(count ': concurrency-block: ')" -eq 1 ]; then
    pass "a workflow triggered by pull_request_target and pull_request missing the block fails"
else
    fail "pull_request_target with pull_request, no block (rc=$RC): $OUT"
fi

good "$T/target-and-pr-block"
workflow "$T/target-and-pr-block" target.yaml "Target checks" 'on: [pull_request_target, pull_request]' "$GROUP"
guard "$T/target-and-pr-block"
if grep -qF "group: $GROUP" "$T/target-and-pr-block/target.yaml" && [ "$RC" -eq 1 ] \
    && has "target.yaml: concurrency-block: the workflow runs on both pull_request and pull_request_target" \
    && has "Give each event its own workflow file" && [ "$(count ': concurrency-block: ')" -eq 1 ]; then
    pass "a workflow triggered by pull_request_target and pull_request fails with the standard block too: its target runs would queue"
else
    fail "the layout guard takes the standard block on a workflow of both pull_request and pull_request_target (rc=$RC): $OUT"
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
if [ "$RC" -eq 1 ] && has "macos-floor-watchdog.yml: concurrency-block: " && has "this file is a named exception" \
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

# The two files behind the static checks of a new base: each passes with its
# own block, fails with any other, and is the only file its block is right for.
BASE_GROUP='${{ github.workflow }}-${{ github.event.changes.base && github.event.pull_request.number || github.run_id }}'
STATIC_GROUP='Static checks-${{ !github.event.changes.base && github.event.pull_request.number || github.run_id }}'
ON_EDITED='on:
  pull_request:
    types: [edited]'
ON_STATIC='on:
  workflow_call:
  pull_request:
    types: [opened, reopened, synchronize]'
new_base() { # new_base <dir> <ci-static-base-change.yml's group> <ci-static.yml's group>
    good "$1"
    workflow "$1" ci-static-base-change.yml "Static checks on a new base" "$ON_EDITED" "$2"
    workflow "$1" ci-static.yml "Static checks" "$ON_STATIC" "$3"
}
new_base "$T/new-base" "$BASE_GROUP" "$STATIC_GROUP"
guard "$T/new-base"
if [ "$RC" -eq 0 ] && has "8 workflows, layout rules hold"; then
    pass "ci-static-base-change.yml and ci-static.yml pass, each with its own block"
else
    fail "the two new-base files with their blocks (rc=$RC): $OUT"
fi

new_base "$T/new-base-standard" "$GROUP" 'Static checks-${{ github.event.pull_request.number || github.run_id }}'
guard "$T/new-base-standard"
if [ "$RC" -eq 1 ] && [ "$(count ': concurrency-block: .*this file is a named exception')" -eq 2 ] \
    && has "ci-static-base-change.yml: concurrency-block: " && has "      group: $BASE_GROUP" \
    && has "ci-static.yml: concurrency-block: " && has "      group: $STATIC_GROUP"; then
    pass "the two new-base files with the standard blocks fail: an edit or a push would cancel the new base's run"
else
    fail "the two new-base files with the standard blocks (rc=$RC): $OUT"
fi

new_base "$T/new-base-swapped" "$STATIC_GROUP" "$BASE_GROUP"
guard "$T/new-base-swapped"
if [ "$RC" -eq 1 ] && [ "$(count ': concurrency-block: ')" -eq 2 ]; then
    pass "each new-base file carrying the other's block fails"
else
    fail "the two new-base blocks swapped (rc=$RC): $OUT"
fi

new_base "$T/new-base-elsewhere" "$BASE_GROUP" "$STATIC_GROUP"
workflow "$T/new-base-elsewhere" pr.yml "PR checks" "$ON_PR" "$BASE_GROUP"
workflow "$T/new-base-elsewhere" reusable.yml "Static checks copy" "$ON_STATIC" \
    "${STATIC_GROUP/Static checks/Static checks copy}"
guard "$T/new-base-elsewhere"
if [ "$RC" -eq 1 ] && has "pr.yml: concurrency-block: " && has "reusable.yml: concurrency-block: " \
    && [ "$(count ': concurrency-block: ')" -eq 2 ]; then
    pass "any other workflow carrying one of the two blocks fails, called or not"
else
    fail "the new-base blocks on other files (rc=$RC): $OUT"
fi

good "$T/reusable"
workflow "$T/reusable" reusable.yml "Reusable" "$ON_CALL" "$GROUP"
guard "$T/reusable"
if [ "$RC" -eq 1 ] && has "reusable.yml: reusable-concurrency: the workflow has a workflow_call trigger and the concurrency group of the workflow names github.workflow" \
    && [ "$(count ': reusable-concurrency: ')" -eq 1 ]; then
    pass "a workflow_call workflow whose concurrency group names github.workflow fails, naming the file"
else
    fail "reusable with a github.workflow group (rc=$RC): $OUT"
fi

# Its own name written out is a group of its own, never the caller's.
good "$T/reusable-named"
workflow "$T/reusable-named" reusable.yml "Reusable" "$ON_CALL" 'Reusable-${{ github.run_id }}' false
guard "$T/reusable-named"
if [ "$RC" -eq 0 ]; then
    pass "a workflow_call workflow whose group writes its own name out passes"
else
    fail "reusable with a named group (rc=$RC): $OUT"
fi

# A reusable workflow that a pull request also triggers carries the
# pull-request block with its name written out.
ON_CALL_PR='on:
  workflow_call:
  pull_request:'
NAMED_GROUP='Reusable-${{ github.event.pull_request.number || github.run_id }}'
good "$T/reusable-pr"
workflow "$T/reusable-pr" reusable.yml "Reusable" "$ON_CALL_PR"
guard "$T/reusable-pr"
if [ "$RC" -eq 1 ] && has "reusable.yml: concurrency-block: the workflow runs on a pull request and has no workflow-level concurrency block; it has a workflow_call trigger" \
    && has "      group: $NAMED_GROUP" && [ "$(count ': concurrency-block: ')" -eq 1 ]; then
    pass "a workflow with both workflow_call and pull_request and no block fails, naming the block with its name"
else
    fail "reusable that also runs on pull_request, no block (rc=$RC): $OUT"
fi

good "$T/reusable-pr-plain"
workflow "$T/reusable-pr-plain" reusable.yml "Reusable" "$ON_CALL_PR" "$GROUP"
guard "$T/reusable-pr-plain"
if [ "$RC" -eq 1 ] && has "reusable.yml: concurrency-block: the workflow-level concurrency block is not the expected one" \
    && has "reusable.yml: reusable-concurrency: "; then
    pass "a workflow with both workflow_call and pull_request and the plain block fails both rules"
else
    fail "reusable that also runs on pull_request, plain block (rc=$RC): $OUT"
fi

good "$T/reusable-pr-named"
workflow "$T/reusable-pr-named" reusable.yml "Reusable" "$ON_CALL_PR" "$NAMED_GROUP"
guard "$T/reusable-pr-named"
if [ "$RC" -eq 0 ]; then
    pass "a workflow with both workflow_call and pull_request and the block with its name passes"
else
    fail "reusable that also runs on pull_request, named block (rc=$RC): $OUT"
fi

# A job that calls a workflow of the tree: exactly the callee's scopes, its
# workflow's and its jobs' together, and no secrets: inherit.
# caller <dir> <the caller job's extra lines>
caller() {
    {
        printf 'name: Caller\non: workflow_dispatch\njobs:\n  call:\n    uses: ./.github/workflows/callee.yml\n'
        printf '%s\n' "$2"
    } >"$1/caller.yml"
}
callee() {
    printf 'name: Callee\non:\n  workflow_call:\npermissions:\n  contents: read\njobs:\n  a:\n    runs-on: ubuntu-latest\n    permissions:\n      issues: write\n    steps:\n      - run: "true"\n  b:\n    runs-on: ubuntu-latest\n    permissions:\n      issues: read\n      checks: read\n    steps:\n      - run: "true"\n' >"$1/callee.yml"
}
good "$T/calls-exact"
callee "$T/calls-exact"
caller "$T/calls-exact" '    permissions:
      checks: read
      contents: read
      issues: write'
guard "$T/calls-exact"
if [ "$RC" -eq 0 ]; then
    pass "a job calling a workflow with exactly its scopes (the higher level of two) passes"
else
    fail "caller with the callee's scopes (rc=$RC): $OUT"
fi

good "$T/calls-undeclared"
callee "$T/calls-undeclared"
caller "$T/calls-undeclared" ''
guard "$T/calls-undeclared"
if [ "$RC" -eq 0 ]; then
    pass "a job calling a workflow with no permissions of its own is not reusable-calls'"
else
    fail "caller with no permissions (rc=$RC): $OUT"
fi

good "$T/calls-wider"
callee "$T/calls-wider"
caller "$T/calls-wider" '    permissions:
      checks: read
      contents: write
      issues: write'
guard "$T/calls-wider"
if [ "$RC" -eq 1 ] && has 'caller.yml: reusable-calls: job call calls ./.github/workflows/callee.yml and declares `permissions: {"checks": "read", "contents": "write", "issues": "write"}`; the called workflow declares {"checks": "read", "contents": "read", "issues": "write"}'; then
    pass "a job calling a workflow with other scopes than its own fails, naming both"
else
    fail "caller with other scopes (rc=$RC): $OUT"
fi

good "$T/calls-inherit"
callee "$T/calls-inherit"
caller "$T/calls-inherit" '    secrets: inherit'
guard "$T/calls-inherit"
if [ "$RC" -eq 1 ] && has 'caller.yml: reusable-calls: job call passes `secrets: inherit` to ./.github/workflows/callee.yml'; then
    pass "a job passing secrets: inherit to a workflow of the tree fails"
else
    fail "caller with secrets: inherit (rc=$RC): $OUT"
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

# A job-level block on the workflow's own group waits on the run that holds
# it. job_block <dir> <file> <job group> writes a pull-request workflow with
# the standard block and that group on its job.
job_block() {
    mkdir -p "$1"
    {
        printf 'name: Job block\n%s\n' "$ON_PR"
        printf 'concurrency:\n  group: %s\n  cancel-in-progress: %s\n' "$GROUP" "$CANCEL"
        printf 'jobs:\n  check:\n    runs-on: ubuntu-latest\n'
        printf '    concurrency:\n      group: %s\n' "$3"
        printf '    steps:\n      - run: "true"\n'
    } >"$1/$2"
}

good "$T/job-deadlock"
job_block "$T/job-deadlock" job-block.yml "$GROUP"
guard "$T/job-deadlock"
if [ "$RC" -eq 1 ] && has "job-block.yml: job-concurrency: job check has a concurrency block whose group is the workflow-level group" \
    && [ "$(count ': job-concurrency: ')" -eq 1 ]; then
    pass "a job-level block on the workflow-level group fails, naming the job"
else
    fail "job-level block on the workflow's group (rc=$RC): $OUT"
fi

# The same group spaced another way is the same group to GitHub.
good "$T/job-deadlock-spaced"
job_block "$T/job-deadlock-spaced" job-block.yml '${{github.workflow}}-${{ github.event.pull_request.number||github.run_id }}'
guard "$T/job-deadlock-spaced"
if grep -qF 'number||github.run_id' "$T/job-deadlock-spaced/job-block.yml" && [ "$RC" -eq 1 ] \
    && has "job-block.yml: job-concurrency: job check has a concurrency block whose group is the workflow-level group" \
    && [ "$(count ': job-concurrency: ')" -eq 1 ]; then
    pass "a job-level block on the workflow-level group fails when only its white space differs"
else
    fail "the layout guard misses a job-level block on the workflow's group spaced another way (rc=$RC): $OUT"
fi

# The good directory's watchdog carries its own workflow-level block; a job
# with a group of its own is no deadlock either.
good "$T/job-own-group"
job_block "$T/job-own-group" job-block.yml 'deploy-${{ github.ref }}'
guard "$T/job-own-group"
if [ "$RC" -eq 0 ]; then
    pass "the watchdog's own block and a job-level block on another group pass"
else
    fail "job-level block on its own group (rc=$RC): $OUT"
fi

# A job that can run on macOS needs a limit of its own. runner_job <dir>
# <runs-on> [<limit>] [<matrix line>] writes runner.yml with one job.
runner_job() {
    good "$1"
    {
        printf 'name: Runner\n%s\n' "$ON_PR"
        printf 'concurrency:\n  group: %s\n  cancel-in-progress: %s\n' "$GROUP" "$CANCEL"
        printf 'jobs:\n  suite:\n'
        [ -z "${4:-}" ] || printf '    strategy:\n      matrix:\n        %s\n' "$4"
        printf '    runs-on: %s\n' "$2"
        [ -z "${3:-}" ] || printf '    timeout-minutes: %s\n' "$3"
        printf '    steps:\n      - run: "true"\n'
    } >"$1/runner.yml"
}
# limit_case <fails|passes> <what> <runs-on> [<limit>] [<matrix line>]
LIMIT_CASE=0
limit_case() {
    local dir
    LIMIT_CASE=$((LIMIT_CASE + 1))
    dir="$T/limit-$LIMIT_CASE"
    runner_job "$dir" "$3" "${4:-}" "${5:-}"
    guard "$dir"
    if [ "$1" = fails ] && [ "$RC" -eq 1 ] && has "runner.yml: macos-time-limit: job suite " \
        && [ "$(count ': macos-time-limit: ')" -eq 1 ]; then
        pass "time limit: $2 fails, naming the job"
    elif [ "$1" = passes ] && [ "$RC" -eq 0 ]; then
        pass "time limit: $2 passes"
    else
        fail "time limit: $2 should be: $1 (rc=$RC): $OUT"
    fi
}

READY_OS='os: ${{ fromJSON(github.event.pull_request.draft && '"'"'["ubuntu-latest"]'"'"' || '"'"'["ubuntu-latest", "macos-latest"]'"'"') }}'
limit_case fails "a macOS job with no limit" macos-latest
limit_case passes "a macOS job with a limit" macos-latest 20
limit_case passes "a Linux job with no limit" ubuntu-latest
limit_case fails "a matrix that names macOS" '${{ matrix.os }}' "" 'os: [ubuntu-latest, macos-latest]'
limit_case passes "a matrix that names macOS, with a limit," '${{ matrix.os }}' 90 'os: [ubuntu-latest, macos-latest]'
limit_case passes "a matrix of Linux runners" '${{ matrix.os }}' "" 'os: [ubuntu-latest, ubuntu-24.04]'
limit_case fails "a macOS runner in a matrix include" '${{ matrix.runner }}' "" 'include: [{arch: x64, runner: ubuntu-latest}, {arch: arm64, runner: macos-14}]'
limit_case fails "a macOS runner in a matrix written as fromJSON" '${{ matrix.os }}' "" "$READY_OS"
limit_case fails "a runner taken from another job's output" '${{ needs.plan.outputs.os }}'
limit_case fails "a matrix taken from another job's output" '${{ matrix.os }}' "" 'os: ${{ fromJSON(needs.plan.outputs.os) }}'
limit_case fails "a runner taken from a repository variable" '${{ vars.RUNNER }}'
limit_case fails "a runner taken from a variable in brackets" "\${{ vars['RUNNER'] }}"
limit_case fails "a runner group with no labels" '{group: big}'
limit_case fails "a runner group with no labels in a matrix" '${{ matrix.r }}' "" 'r: [{group: big}]'
# These name Linux too, so only the reading of the value itself can fail them:
# the fallback or the group's name says nothing about the runner a job gets.
limit_case fails "a job output with a Linux fallback" "\${{ needs.plan.outputs.os || 'ubuntu-latest' }}"
limit_case fails "a repository variable with a Linux fallback" "\${{ vars.RUNNER || 'ubuntu-latest' }}"
limit_case fails "a variable in brackets with a Linux fallback" "\${{ vars['RUNNER'] || 'ubuntu-latest' }}"
limit_case fails "a dispatch payload with a Linux fallback" "\${{ github.event.client_payload.os || 'ubuntu-latest' }}"
limit_case fails "an input in brackets with a Linux fallback" "\${{ inputs['os'] || 'ubuntu-latest' }}"
limit_case fails "a matrix from a job output with a Linux fallback" '${{ matrix.os }}' "" \
    "os: \${{ fromJSON(needs.plan.outputs.os || '[\"ubuntu-latest\"]') }}"
limit_case fails "a runner group with no labels whose name says Linux" '{group: linux-big}'
limit_case fails "a label list that names no system" '[self-hosted, arm64]'
limit_case passes "a label list that names Linux" '[self-hosted, linux, arm64]'
limit_case passes "a runner group with a Linux label" '{group: big, labels: ubuntu-latest}'
# Only the values `runs-on` takes count, each on its own. NEXT starts another
# matrix key under the first.
NEXT=$'\n        '
limit_case fails "a runner that names no system beside target: [linux-x64, darwin-arm64]" \
    '${{ matrix.host }}' "" "host: [self-hosted]${NEXT}target: [linux-x64, darwin-arm64]"
limit_case passes "a matrix whose runners all name Linux, beside a target that names macOS," \
    '${{ matrix.host }}' "" "host: [ubuntu-latest, [self-hosted, linux]]${NEXT}target: [linux-x64, macos-arm64]"
limit_case fails "a runner that names no system beside one that names Linux" \
    '${{ matrix.host }}' "" 'host: [ubuntu-latest, self-hosted]'
limit_case fails "a runner group with no labels in a matrix whose name says Linux" \
    '${{ matrix.r }}' "" 'r: [{group: linux-big}]'
limit_case passes "a runner group with a Linux label in a matrix" \
    '${{ matrix.r }}' "" 'r: [{group: big, labels: [self-hosted, linux]}]'
limit_case fails "a runner group whose name says Linux and whose label names no system" \
    '{group: linux-big, labels: self-hosted}'
limit_case fails "an include entry whose runner names no system and whose target names Linux" \
    '${{ matrix.host }}' "" "host: [ubuntu-latest]${NEXT}include: [{host: self-hosted, target: linux-x64}]"
limit_case passes "an include entry that adds no runner" \
    '${{ matrix.host }}' "" "host: [ubuntu-latest]${NEXT}include: [{host: ubuntu-24.04}, {target: arm64}]"
limit_case fails "an include given as an expression" \
    '${{ matrix.host }}' "" "host: [ubuntu-latest]${NEXT}include: \${{ fromJSON(inputs.more) }}"
limit_case fails "a runner key the matrix doesn't have" '${{ matrix.host }}' "" 'target: [linux-x64]'
limit_case fails "a matrix list written as an expression that names Linux" \
    '${{ matrix.host }}' "" "host: \${{ fromJSON('[\"ubuntu-latest\", \"self-hosted\"]') }}"
limit_case fails "a matrix value with a Linux fallback" "\${{ matrix.host || 'ubuntu-latest' }}" "" 'host: [self-hosted]'
limit_case fails "an expression that picks between a runner that names Linux and one that names no system" \
    "\${{ github.event_name == 'push' && 'ubuntu-latest' || 'self-hosted' }}"
limit_case passes "a field of a matrix value that names Linux" \
    '${{ matrix.box.runner }}' "" 'box: [{runner: ubuntu-latest, arch: x64}]'
limit_case fails "a field of a matrix value that names no system" \
    '${{ matrix.box.runner }}' "" 'box: [{runner: self-hosted, target: linux-x64}]'
limit_case passes "a label list that names Linux beside a matrix value" \
    '[self-hosted, linux, "${{ matrix.arch }}"]' "" 'arch: [x64, arm64]'
limit_case fails "a limit given as a boolean" macos-latest true
limit_case fails "a limit in quotes" macos-latest '"20"'
limit_case fails "GitHub's own default written out" macos-latest 360
limit_case fails "a limit of 0" macos-latest 0
limit_case fails "a limit given as an expression" macos-latest '${{ fromJSON(vars.LIMIT) }}'
limit_case fails "a limit picked by a matrix value" macos-latest "\${{ matrix.suite == 'big' && 120 || 90 }}" 'suite: [big, small]'

# The workflows as committed, macos-floor.yml's own limits among them.
guard "$SCRIPT_DIR/../.github/workflows"
if [ -f "$SCRIPT_DIR/../.github/workflows/macos-floor.yml" ] && [ "$RC" -eq 0 ]; then
    pass "time limit: the committed workflows pass, macos-floor.yml among them"
else
    fail "time limit: the committed workflows should pass (rc=$RC): $OUT"
fi

# input_runner <dir> <input default> [<value a caller passes>]: a reusable
# workflow whose job takes its runner from an input.
input_runner() {
    good "$1"
    {
        printf 'name: Reusable\non:\n  workflow_call:\n    inputs:\n      runs-on:\n'
        printf '        type: string\n        default: %s\n' "$2"
        printf 'jobs:\n  suite:\n    runs-on: ${{ inputs.runs-on }}\n    steps:\n      - run: "true"\n'
    } >"$1/reusable.yml"
    [ -z "${3:-}" ] || {
        printf 'name: Caller\non: workflow_dispatch\njobs:\n  call:\n'
        printf '    uses: ./.github/workflows/reusable.yml\n    with:\n      runs-on: %s\n' "$3"
    } >"$1/caller.yml"
}
input_runner "$T/input-linux" ubuntu-latest ubuntu-24.04
guard "$T/input-linux"
LINUX_RC=$RC LINUX_OUT=$OUT
input_runner "$T/input-default" macos-latest
guard "$T/input-default"
DEFAULT_RC=$RC DEFAULT_OUT=$OUT
input_runner "$T/input-caller" ubuntu-latest macos-latest
guard "$T/input-caller"
WANT="reusable.yml: macos-time-limit: job suite can run on macOS through the input runs-on and has no"
if [ "$LINUX_RC" -eq 0 ] && [ "$DEFAULT_RC" -eq 1 ] && [ "$RC" -eq 1 ] && has "$WANT" \
    && grep -qF -- "$WANT" <<<"$DEFAULT_OUT" && [ "$(count ': macos-time-limit: ')" -eq 1 ]; then
    pass "time limit: a runner input fails when its default or a caller here names macOS, and passes when neither does"
else
    fail "runner input: linux (rc=$LINUX_RC) $LINUX_OUT; default (rc=$DEFAULT_RC) $DEFAULT_OUT; caller (rc=$RC) $OUT"
fi

# input_case <what> <dir>: a runner input that can be macOS, one finding.
input_case() {
    guard "$2"
    if [ "$RC" -eq 1 ] && has "$WANT" && [ "$(count ': macos-time-limit: ')" -eq 1 ]; then
        pass "time limit: a runner input fails when $1"
    else
        fail "time limit: a runner input should fail when $1 (rc=$RC): $OUT"
    fi
}
input_runner "$T/input-options" ubuntu-latest
sed 's/^  workflow_call:/  workflow_dispatch:/; s/^        type: string/        type: choice\n        options: [ubuntu-latest, macos-latest]/' \
    "$T/input-options/reusable.yml" >"$T/options.yml" && mv "$T/options.yml" "$T/input-options/reusable.yml"
input_case "one of its options is macOS" "$T/input-options"
input_runner "$T/input-matrix" ubuntu-latest '${{ matrix.os }}'
{
    printf 'name: Caller\non: workflow_dispatch\njobs:\n  call:\n    strategy:\n      matrix:\n'
    printf '        os: [ubuntu-latest, macos-latest]\n    uses: ./.github/workflows/reusable.yml\n'
    printf '    with:\n      runs-on: ${{ matrix.os }}\n'
} >"$T/input-matrix/caller.yml"
input_case "a caller here passes macOS from its matrix" "$T/input-matrix"
input_runner "$T/input-fallback" self-hosted
sed "s/{{ inputs.runs-on }}/{{ inputs.runs-on || 'ubuntu-latest' }}/" \
    "$T/input-fallback/reusable.yml" >"$T/fallback.yml" && mv "$T/fallback.yml" "$T/input-fallback/reusable.yml"
guard "$T/input-fallback"
if grep -qF "|| 'ubuntu-latest'" "$T/input-fallback/reusable.yml" && [ "$RC" -eq 1 ] \
    && has "reusable.yml: macos-time-limit: job suite may run on macOS"; then
    pass "time limit: a runner input that names no system fails, whatever its fallback names"
else
    fail "time limit: a runner input with a Linux fallback should fail (rc=$RC): $OUT"
fi
# array_case <fails|passes> <default>: the input is read as one label or a JSON
# array of them, the way validate-docs.yml, pr-body.yml and lifecycle.yml do.
array_case() {
    local dir="$T/input-array-$1"
    input_runner "$dir" "$2"
    sed "s/{{ inputs.runs-on }}/{{ startsWith(inputs.runs-on, '[') \&\& fromJSON(inputs.runs-on) || inputs.runs-on }}/" \
        "$dir/reusable.yml" >"$T/array.yml" && mv "$T/array.yml" "$dir/reusable.yml"
    guard "$dir"
    if grep -qF "'[') && fromJSON(inputs.runs-on) || inputs.runs-on }}" "$dir/reusable.yml" \
        && { { [ "$1" = fails ] && [ "$RC" -eq 1 ] && has "reusable.yml: macos-time-limit: job suite may run on macOS"; } \
            || { [ "$1" = passes ] && [ "$RC" -eq 0 ]; }; }; then
        pass "time limit: a runner input read as a JSON array, given $2, $1"
    else
        fail "time limit: a runner input read as a JSON array, given $2, should be: $1 (rc=$RC): $OUT"
    fi
}
array_case fails "'[\"self-hosted\", \"arm64\"]'"
array_case passes "'[\"self-hosted\", \"linux\"]'"
# caller_case <fails|passes> <what> <matrix.host list>: a caller here passes
# matrix.host to the input, and its matrix has a target that names Linux.
caller_case() {
    local dir="$T/input-caller-matrix-$1"
    input_runner "$dir" ubuntu-latest
    {
        printf 'name: Caller\non: workflow_dispatch\njobs:\n  call:\n    strategy:\n      matrix:\n'
        printf '        host: %s\n        target: [linux-x64]\n' "$3"
        printf '    uses: ./.github/workflows/reusable.yml\n    with:\n      runs-on: ${{ matrix.host }}\n'
    } >"$dir/caller.yml"
    guard "$dir"
    if [ "$1" = fails ] && [ "$RC" -eq 1 ] && has "reusable.yml: macos-time-limit: job suite may run on macOS" \
        && [ "$(count ': macos-time-limit: ')" -eq 1 ]; then
        pass "time limit: a runner input fails when $2"
    elif [ "$1" = passes ] && [ "$RC" -eq 0 ]; then
        pass "time limit: a runner input passes when $2"
    else
        fail "time limit: a runner input should be: $1 when $2 (rc=$RC): $OUT"
    fi
}
caller_case fails "a caller's matrix has a runner that names no system" '[ubuntu-latest, self-hosted]'
caller_case passes "a caller's matrix has only Linux runners" '[ubuntu-latest, ubuntu-24.04]'
# The caller passes on an input of its own, whose default is the second
# argument; it also calls itself, which has to end.
forwarded() {
    input_runner "$1" ubuntu-latest
    {
        printf 'name: Forward\non:\n  workflow_call:\n    inputs:\n      os:\n'
        printf '        type: string\n        default: %s\njobs:\n' "$2"
        printf '  call:\n    uses: ./.github/workflows/reusable.yml\n    with:\n      runs-on: ${{ inputs.os }}\n'
        printf '  again:\n    uses: ./.github/workflows/forward.yml\n    with:\n      os: ${{ inputs.os }}\n'
    } >"$1/forward.yml"
}
forwarded "$T/input-forward" macos-latest
input_case "a caller here passes on an input that can be macOS" "$T/input-forward"
forwarded "$T/input-forward-linux" ubuntu-24.04
guard "$T/input-forward-linux"
if [ "$RC" -eq 0 ]; then
    pass "time limit: a runner input passed on from an input that is Linux passes"
else
    fail "time limit: a Linux runner input passed on should pass (rc=$RC): $OUT"
fi

# Malformed input is exit 2 with one line naming the file, never a traceback.
one_line_refusal() { # <file name>
    [ "$RC" -eq 2 ] && [ "$(printf '%s\n' "$OUT" | wc -l)" -eq 1 ] && has "$1" && ! has "Traceback"
}

good "$T/multi-doc"
printf 'name: One\non: pull_request\njobs: {}\n---\nname: Two\non: push\njobs: {}\n' >"$T/multi-doc/multi.yml"
guard "$T/multi-doc"
if one_line_refusal "multi.yml holds more than one YAML document"; then
    pass "a file of several YAML documents exits 2 with one line naming it"
else
    fail "multi-document workflow (rc=$RC): $OUT"
fi

good "$T/jobs-list"
printf 'name: Jobs list\non: pull_request\njobs:\n  - check\n  - build\n' >"$T/jobs-list/jobs-list.yml"
guard "$T/jobs-list"
if one_line_refusal 'jobs-list.yml: `jobs` is not a mapping'; then
    pass "a workflow whose jobs is a list exits 2 with one line naming it"
else
    fail "jobs given as a list (rc=$RC): $OUT"
fi

# --- The rules on the whole tree -------------------------------------------
#
# tree <root> writes a tree every rule holds for: the good workflows, each of
# their pull-request jobs in the record, two suites under scripts/ that a
# list entry runs, a skill suite the skill gate runs, a suite a bash-floor
# list of an existing workflow runs, and a recorded job of a workflow that is
# gone, carried by a list entry with the recorded paths.
TAB=$(printf '\t')
row() { printf '%s\n' "$1$TAB$2$TAB$3$TAB$4$TAB$5$TAB$6"; }
record() { # <root>: the record's rows for the good tree
    {
        printf '# commit: 0000000000000000000000000000000000000000\n'
        row pr.yml check pr '*' - -
        row pr-push.yml check pr,push '*' = -
        row target.yaml check pull_request_target '*' - -
        row macos-floor-watchdog.yml check pr,push '*' = -
        row old.yml lint pr 'scripts/**,docs/guides/*.md' - -
    } >"$1/scripts/ci/former-filters.tsv"
}
# runs_list <root> <on block>: the workflow that runs the tree's suite list.
runs_list() {
    {
        printf 'name: Static\n%s\npermissions:\n  contents: read\n' "$2"
        printf 'concurrency:\n  group: %s\n  cancel-in-progress: %s\n' "$GROUP" "$CANCEL"
        printf 'jobs:\n  static:\n    runs-on: ubuntu-latest\n    steps:\n'
        printf '      - run: bash scripts/run-suites.sh --list scripts/ci/static.list\n'
    } >"$1/.github/workflows/static.yml"
}
tree() {
    local root=$1
    good "$root/.github/workflows"
    runs_list "$root" "$ON_PR_PUSH"
    mkdir -p "$root/scripts/ci" "$root/scripts/bash-floor" "$root/skills/plan/scripts"
    for suite in scripts/a_test.sh scripts/b_test.sh scripts/floor_test.sh skills/plan/scripts/c_test.sh; do
        printf '#!/usr/bin/env bash\nexit 0\n' >"$root/$suite"
    done
    printf 'workflow: .github/workflows/pr.yml\n# a floor suite\nscripts/floor_test.sh\n' \
        >"$root/scripts/bash-floor/floor.list"
    record "$root"
    cat >"$root/scripts/ci/static.list" <<'LIST'
# name | events | paths | flags | command

lint | pr | scripts/**,docs/** | - | bash scripts/a_test.sh && bash ./scripts/b_test.sh | tail -n 5
skill-gate | pr,push | * | alone | bash scripts/skill-gate.sh
LIST
}
tree_guard() { guard --root "$1"; }

tree "$T/tree-good"
tree_guard "$T/tree-good"
if [ "$RC" -eq 0 ] && has "7 workflows, 2 list entries, 4 suites, 5 recorded jobs, layout rules hold"; then
    pass "a tree whose suites are all run, whose record is answered for and whose paths are no narrower passes"
else
    fail "good tree (rc=$RC): $OUT"
fi

# The runner and the guard read a list the same way: the good list is one
# run-suites.sh --list would take, and a line the runner refuses is a usage
# error here too.
tree "$T/tree-bad-list"
printf 'broken | pr | * | bash scripts/a_test.sh\n' >>"$T/tree-bad-list/scripts/ci/static.list"
tree_guard "$T/tree-bad-list"
RUNNER_RC=0
bash "$SCRIPT_DIR/run-suites.sh" --list "$T/tree-bad-list/scripts/ci/static.list" >/dev/null 2>&1 || RUNNER_RC=$?
if [ "$RC" -eq 2 ] && [ "$RUNNER_RC" -eq 2 ] && has "static.list:5: not 'name | events | paths | flags | command'" \
    && has "is not a suite list run-suites.sh --list accepts"; then
    pass "a list line the runner refuses is a usage error (exit 2) in the guard too"
else
    fail "malformed list line (rc=$RC, runner rc=$RUNNER_RC): $OUT"
fi

tree "$T/tree-duplicate"
printf 'lint | pr | * | - | bash scripts/a_test.sh\n' >>"$T/tree-duplicate/scripts/ci/static.list"
tree_guard "$T/tree-duplicate"
if [ "$RC" -eq 2 ] && has "the name lint is already on the list"; then
    pass "a list with a repeated name exits 2"
else
    fail "repeated list name (rc=$RC): $OUT"
fi

# A suite nothing runs: under scripts/, and a skill's with no skill gate.
tree "$T/tree-orphan"
printf '#!/usr/bin/env bash\nexit 0\n' >"$T/tree-orphan/scripts/orphan_test.sh"
mkdir -p "$T/tree-orphan/skills/plan/scripts/lib"
printf '#!/usr/bin/env bash\nexit 0\n' >"$T/tree-orphan/skills/plan/scripts/lib/deep_test.sh"
tree_guard "$T/tree-orphan"
if [ "$RC" -eq 1 ] && has "scripts/orphan_test.sh: suite-coverage: the suite is run by no suite list" \
    && has "skills/plan/scripts/lib/deep_test.sh: suite-coverage: " && [ "$(count ': suite-coverage: ')" -eq 2 ]; then
    pass "a scripts/ suite and a nested skill suite that nothing runs fail, each named"
else
    fail "orphan suites (rc=$RC): $OUT"
fi

# A suite anywhere in the tree has to be run by something: beside a hook, in
# a skill's directory outside scripts/, at the root. Directories whose names
# start with a dot, and build output, are not searched.
outside() { # <root>: suites outside scripts/ and skills/<skill>/scripts/
    mkdir -p "$1/hooks" "$1/skills/plan/legacy" "$1/.cache" "$1/target/debug" "$1/web/node_modules/pkg"
    for suite in hooks/guard_test.sh skills/plan/legacy/import_test.sh root_test.sh \
        .cache/copy_test.sh target/debug/built_test.sh web/node_modules/pkg/dep_test.sh; do
        printf '#!/usr/bin/env bash\nexit 0\n' >"$1/$suite"
    done
}
tree "$T/tree-outside"
outside "$T/tree-outside"
tree_guard "$T/tree-outside"
if [ "$RC" -eq 1 ] && has "hooks/guard_test.sh: suite-coverage: the suite is run by no suite list" \
    && has "skills/plan/legacy/import_test.sh: suite-coverage: " && has "root_test.sh: suite-coverage: " \
    && [ "$(count ': suite-coverage: ')" -eq 3 ]; then
    pass "a suite beside a hook, in a skill's directory outside scripts/ and at the root fails when nothing runs it; dot directories and build output are not searched"
else
    fail "the layout guard misses suites outside scripts/ and skills/*/scripts/ (rc=$RC): $OUT"
fi

tree "$T/tree-outside-run"
outside "$T/tree-outside-run"
printf 'hooks | pr | * | - | bash hooks/guard_test.sh && bash root_test.sh\n' >>"$T/tree-outside-run/scripts/ci/static.list"
printf 'workflow: .github/workflows/pr.yml\nskills/plan/legacy/import_test.sh\n' \
    >"$T/tree-outside-run/scripts/bash-floor/legacy.list"
tree_guard "$T/tree-outside-run"
if [ "$RC" -eq 0 ] && has "3 list entries, 7 suites,"; then
    pass "those suites pass once a list entry or a bash-floor list of an existing workflow runs them, and are counted"
else
    fail "suites outside scripts/ that a list runs (rc=$RC): $OUT"
fi

tree "$T/tree-no-gate"
sed '/^skill-gate /d' "$T/tree-good/scripts/ci/static.list" >"$T/tree-no-gate/scripts/ci/static.list"
tree_guard "$T/tree-no-gate"
if [ "$RC" -eq 1 ] && has "skills/plan/scripts/c_test.sh: suite-coverage: " && [ "$(count ': suite-coverage: ')" -eq 1 ]; then
    pass "a skill suite fails once nothing runs the skill gate"
else
    fail "skill suite without the skill gate (rc=$RC): $OUT"
fi

# A suite dropped from an entry's command, the entry itself still there.
tree "$T/tree-dropped"
sed 's/ && bash \.\/scripts\/b_test\.sh//' "$T/tree-good/scripts/ci/static.list" >"$T/tree-dropped/scripts/ci/static.list"
tree_guard "$T/tree-dropped"
if ! grep -q 'b_test' "$T/tree-dropped/scripts/ci/static.list" && [ "$RC" -eq 1 ] \
    && has "scripts/b_test.sh: suite-coverage: " && [ "$(count ': suite-coverage: ')" -eq 1 ]; then
    pass "a suite dropped from a list entry's command fails, naming the suite"
else
    fail "suite dropped from an entry (rc=$RC): $OUT"
fi

# A name that only contains the suite's path is not a run of it.
tree "$T/tree-lookalike"
sed 's/bash \.\/scripts\/b_test\.sh/bash other\/scripts\/b_test.sh scripts\/b_test.sh.bak/' \
    "$T/tree-good/scripts/ci/static.list" >"$T/tree-lookalike/scripts/ci/static.list"
tree_guard "$T/tree-lookalike"
if [ "$RC" -eq 1 ] && has "scripts/b_test.sh: suite-coverage: "; then
    pass "a command naming another file whose path contains the suite's does not cover it"
else
    fail "lookalike path (rc=$RC): $OUT"
fi

# A bash-floor list covers its suites only while its workflow exists.
tree "$T/tree-floor-gone"
printf 'workflow: .github/workflows/deleted.yml\nscripts/floor_test.sh\n' \
    >"$T/tree-floor-gone/scripts/bash-floor/floor.list"
tree_guard "$T/tree-floor-gone"
if [ "$RC" -eq 1 ] && has "scripts/floor_test.sh: suite-coverage: "; then
    pass "a bash-floor list whose workflow is gone no longer covers its suites"
else
    fail "bash-floor list of a deleted workflow (rc=$RC): $OUT"
fi

# Paths against the record: narrower fails, equal and wider pass.
tree "$T/tree-narrow"
sed 's/^lint | pr | [^|]* |/lint | pr | scripts\/** |/' "$T/tree-good/scripts/ci/static.list" >"$T/tree-narrow/scripts/ci/static.list"
tree_guard "$T/tree-narrow"
if [ "$RC" -eq 1 ] && has "scripts/ci/static.list: list-paths: entry lint has paths narrower than the recorded filter of old.yml job lint: no glob of the entry matches docs/guides/*.md" \
    && [ "$(count ': list-paths: ')" -eq 1 ]; then
    pass "a list entry with paths narrower than the recorded filter fails, naming the entry"
else
    fail "narrower paths (rc=$RC): $OUT"
fi

tree "$T/tree-equal"
sed 's/^lint | pr | [^|]* |/lint | pr | scripts\/**,docs\/guides\/*.md |/' "$T/tree-good/scripts/ci/static.list" >"$T/tree-equal/scripts/ci/static.list"
tree_guard "$T/tree-equal"
EQUAL_RC=$RC
tree "$T/tree-wide"
sed 's/^lint | pr | [^|]* |/old\/lint | pr | * |/' "$T/tree-good/scripts/ci/static.list" >"$T/tree-wide/scripts/ci/static.list"
tree_guard "$T/tree-wide"
if [ "$EQUAL_RC" -eq 0 ] && [ "$RC" -eq 0 ]; then
    pass "a list entry with the recorded paths, or wider ones under the <workflow>/<job> name, passes"
else
    fail "equal paths (rc=$EQUAL_RC) or wider paths (rc=$RC): $OUT"
fi

# A recorded `*` is matched only by `*`.
tree "$T/tree-star"
{
    printf '# commit: 0000000000000000000000000000000000000000\n'
    sed -n '2,5p' "$T/tree-good/scripts/ci/former-filters.tsv"
    row old.yml lint pr '*' - -
} >"$T/tree-star/scripts/ci/former-filters.tsv"
tree_guard "$T/tree-star"
if [ "$RC" -eq 1 ] && has "list-paths: entry lint has paths narrower" && has "matches *"; then
    pass "an entry with globs fails against a job recorded as running on every path"
else
    fail "recorded * against globs (rc=$RC): $OUT"
fi

# A recorded job renamed in its workflow, and one whose workflow is gone with
# no entry carrying its name.
tree "$T/tree-renamed"
sed 's/^  check:$/  verify:/' "$T/tree-good/.github/workflows/pr.yml" >"$T/tree-renamed/.github/workflows/pr.yml"
tree_guard "$T/tree-renamed"
if grep -q '^  verify:$' "$T/tree-renamed/.github/workflows/pr.yml" && [ "$RC" -eq 1 ] \
    && has "pr.yml: recorded-job: the record holds job check and the workflow has no such job" \
    && has "pr.yml: permissions: job verify"; then
    pass "a renamed recorded job fails, and the job under its new name is held to the permissions rule"
else
    fail "renamed recorded job (rc=$RC): $OUT"
fi

tree "$T/tree-unanswered"
sed 's/^lint | /linting | /' "$T/tree-good/scripts/ci/static.list" >"$T/tree-unanswered/scripts/ci/static.list"
tree_guard "$T/tree-unanswered"
if [ "$RC" -eq 1 ] && has "old.yml: recorded-job: the record holds job lint and the workflow is gone; no suite list entry is named old/lint or lint" \
    && [ "$(count ': recorded-job: ')" -eq 1 ]; then
    pass "a recorded job of a deleted workflow with no list entry of its name fails"
else
    fail "recorded job nothing answers for (rc=$RC): $OUT"
fi

# A job that became several entries: each `<name>@<part>` entry answers for the
# job and is held to its row.
tree "$T/tree-parts"
sed 's/^lint | pr | \([^|]*\) | - | \(.*\)$/lint@a | pr | \1 | - | \2\
lint@b | pr | scripts\/** | - | true/' "$T/tree-good/scripts/ci/static.list" >"$T/tree-parts/scripts/ci/static.list"
tree_guard "$T/tree-parts"
if grep -q '^lint@b ' "$T/tree-parts/scripts/ci/static.list" && [ "$RC" -eq 1 ] \
    && has "list-paths: entry lint@b has paths narrower than the recorded filter of old.yml job lint" \
    && [ "$(count ': list-paths: ')" -eq 1 ] && [ "$(count ': recorded-job: ')" -eq 0 ]; then
    pass "entries named <job>@<part> answer for the recorded job, and each is held to its paths"
else
    fail "entries named <job>@<part> (rc=$RC): $OUT"
fi

# with_row <root> <events> <paths> <push paths> <conditions>: the good record
# with old.yml's lint row rewritten.
with_row() {
    {
        printf '# commit: 0000000000000000000000000000000000000000\n'
        sed -n '2,5p' "$T/tree-good/scripts/ci/former-filters.tsv"
        row old.yml lint "$2" "$3" "$4" "$5"
    } >"$1/scripts/ci/former-filters.tsv"
}
RECORDED_PATHS='scripts/**,docs/guides/*.md'

# A recorded path with no glob characters that names no file in the tree is
# covered: the file it filtered on is gone. One that still exists, and a
# recorded glob that matches nothing, keep the rule.
tree "$T/tree-path-gone"
with_row "$T/tree-path-gone" pr "$RECORDED_PATHS,tools/gone.yml" - -
tree_guard "$T/tree-path-gone"
GONE_RC=$RC GONE_OUT=$OUT
tree "$T/tree-path-kept"
with_row "$T/tree-path-kept" pr "$RECORDED_PATHS,tools/kept.yml" - -
mkdir -p "$T/tree-path-kept/tools"
: >"$T/tree-path-kept/tools/kept.yml"
tree_guard "$T/tree-path-kept"
if [ "$GONE_RC" -eq 0 ] && [ "$RC" -eq 1 ] \
    && grep -qF "layout rules hold" <<<"$GONE_OUT" \
    && has "list-paths: entry lint has paths narrower than the recorded filter of old.yml job lint: no glob of the entry matches tools/kept.yml" \
    && [ "$(count ': list-paths: ')" -eq 1 ]; then
    pass "a recorded path naming no file is covered; one that still exists is held to the entry"
else
    fail "recorded path gone (rc=$GONE_RC): $GONE_OUT; recorded path kept (rc=$RC): $OUT"
fi
tree "$T/tree-glob-gone"
with_row "$T/tree-glob-gone" pr "$RECORDED_PATHS,tools/*.yml" - -
tree_guard "$T/tree-glob-gone"
if [ ! -e "$T/tree-glob-gone/tools" ] && [ "$RC" -eq 1 ] \
    && has "list-paths: entry lint has paths narrower than the recorded filter of old.yml job lint: no glob of the entry matches tools/*.yml" \
    && [ "$(count ': list-paths: ')" -eq 1 ]; then
    pass "a recorded glob that matches no file is still held to the entry"
else
    fail "recorded glob with no file (rc=$RC): $OUT"
fi

# Events against the record: an entry that drops one the job ran on fails.
tree "$T/tree-event-dropped"
with_row "$T/tree-event-dropped" pr,push "$RECORDED_PATHS" = -
tree_guard "$T/tree-event-dropped"
EVENT_RC=$RC EVENT_OUT=$OUT
tree "$T/tree-event-kept"
with_row "$T/tree-event-kept" pr,push "$RECORDED_PATHS" = -
sed 's/^lint | pr |/lint | pr,push |/' "$T/tree-good/scripts/ci/static.list" >"$T/tree-event-kept/scripts/ci/static.list"
tree_guard "$T/tree-event-kept"
if [ "$EVENT_RC" -eq 1 ] && [ "$RC" -eq 0 ] \
    && grep -qF "scripts/ci/static.list: list-events: entry lint is not listed for push, and old.yml job lint is recorded as running on it" <<<"$EVENT_OUT" \
    && [ "$(grep -c ': list-events: ' <<<"$EVENT_OUT")" -eq 1 ]; then
    pass "an entry that drops the push event of the recorded job fails, naming the entry, and passes with it"
else
    fail "dropped push event (rc=$EVENT_RC, with it rc=$RC): $EVENT_OUT $OUT"
fi

# A list's entries run somewhere: a workflow runs the list and triggers on
# each event an entry names.
tree "$T/tree-no-trigger"
runs_list "$T/tree-no-trigger" "$ON_PR"
tree_guard "$T/tree-no-trigger"
if [ "$RC" -eq 1 ] && has "scripts/ci/static.list: list-events: entry skill-gate is listed for push, and static.yml, which runs the list, has no push trigger" \
    && [ "$(count ': list-events: ')" -eq 1 ]; then
    pass "an entry listed for an event the list's workflow doesn't trigger on fails"
else
    fail "event with no trigger (rc=$RC): $OUT"
fi

tree "$T/tree-unrun-list"
rm "$T/tree-unrun-list/.github/workflows/static.yml"
tree_guard "$T/tree-unrun-list"
if [ "$RC" -eq 1 ] && has "scripts/ci/static.list: list-events: no workflow step runs this list" \
    && [ "$(count ': list-events: ')" -eq 1 ]; then
    pass "a list no workflow step runs fails"
else
    fail "list run by no workflow (rc=$RC): $OUT"
fi

# A push filter of its own is held like the pull_request one.
tree "$T/tree-push-paths"
with_row "$T/tree-push-paths" pr,push "$RECORDED_PATHS" 'scripts/**,hooks/**' -
sed 's/^lint | pr |/lint | pr,push |/' "$T/tree-good/scripts/ci/static.list" >"$T/tree-push-paths/scripts/ci/static.list"
tree_guard "$T/tree-push-paths"
PUSH_RC=$RC PUSH_OUT=$OUT
sed 's/^lint | pr | \([^|]*\) |/lint | pr,push | \1,hooks\/** |/' "$T/tree-good/scripts/ci/static.list" \
    >"$T/tree-push-paths/scripts/ci/static.list"
tree_guard "$T/tree-push-paths"
if [ "$PUSH_RC" -eq 1 ] && [ "$RC" -eq 0 ] \
    && grep -qF "list-paths: entry lint has paths narrower than the recorded push filter of old.yml job lint: no glob of the entry matches hooks/**" <<<"$PUSH_OUT" \
    && [ "$(grep -c ': list-paths: ' <<<"$PUSH_OUT")" -eq 1 ]; then
    pass "an entry narrower than the recorded push filter fails, and passes once it covers it"
else
    fail "push filter (rc=$PUSH_RC, covered rc=$RC): $PUSH_OUT $OUT"
fi

# Conditions against the record. A macOS leg or a koto pin stays only in the
# job's own workflow, so an entry for a job that is gone drops it.
for condition in macos-ready-only macos-off-pr koto-pin=floor; do
    tree "$T/tree-condition"
    with_row "$T/tree-condition" pr "$RECORDED_PATHS" - "$condition"
    tree_guard "$T/tree-condition"
    if [ "$RC" -eq 1 ] && has "scripts/ci/static.list: list-conditions: entry lint drops $condition: old.yml job lint is recorded with it, the workflow no longer has the job" \
        && [ "$(count ': list-conditions: ')" -eq 1 ]; then
        pass "an entry for a deleted job recorded with $condition fails, naming the entry"
    else
        fail "dropped $condition (rc=$RC): $OUT"
    fi
    rm -rf "$T/tree-condition"
done

# While the workflow keeps the job, and its macOS runner, the condition is
# kept there and the entry passes; without the macOS runner it fails.
macos_job() { # <root> <runs-on value>
    {
        printf 'name: Old\n%s\n' "$ON_PR"
        printf 'concurrency:\n  group: %s\n  cancel-in-progress: %s\n' "$GROUP" "$CANCEL"
        printf 'jobs:\n  lint:\n    strategy:\n      matrix:\n        os: %s\n' "$2"
        printf '    runs-on: ${{ matrix.os }}\n    timeout-minutes: 20\n    steps:\n      - run: "true"\n'
    } >"$1/.github/workflows/old.yml"
}
tree "$T/tree-macos-kept"
with_row "$T/tree-macos-kept" pr "$RECORDED_PATHS" - macos-ready-only
macos_job "$T/tree-macos-kept" '[ubuntu-latest, macos-latest]'
tree_guard "$T/tree-macos-kept"
KEPT_RC=$RC KEPT_OUT=$OUT
tree "$T/tree-macos-gone"
with_row "$T/tree-macos-gone" pr "$RECORDED_PATHS" - macos-ready-only
macos_job "$T/tree-macos-gone" '[ubuntu-latest]'
tree_guard "$T/tree-macos-gone"
if [ "$KEPT_RC" -eq 0 ] && [ "$RC" -eq 1 ] \
    && has "list-conditions: entry lint drops macos-ready-only: old.yml job lint is recorded with it, and the job no longer names a macOS runner" \
    && [ "$(count ': list-conditions: ')" -eq 1 ]; then
    pass "an entry beside a job that keeps its macOS leg passes, and fails once the job has no macOS runner"
else
    fail "macOS leg kept (rc=$KEPT_RC) or gone (rc=$RC): $KEPT_OUT $OUT"
fi

# A koto pin can move with its job: the entry of a job that is gone carries
# the pin when its command names the pin's variable and the job that runs the
# list sets the pin up. Dropping either half fails, naming the entry.
# pinned_tree <root> <condition> <entry command> <job env line or ''>: the
# good tree with old.yml's lint row recorded with the condition, the lint
# entry running that command, and the list's job carrying that env line.
pinned_tree() {
    tree "$1"
    with_row "$1" pr "$RECORDED_PATHS" - "$2"
    {
        printf 'lint | pr | scripts/**,docs/** | - | %s\n' "$3"
        printf 'skill-gate | pr,push | * | alone | bash scripts/skill-gate.sh\n'
    } >"$1/scripts/ci/static.list"
    {
        printf 'name: Static\n%s\npermissions:\n  contents: read\n' "$ON_PR_PUSH"
        printf 'concurrency:\n  group: %s\n  cancel-in-progress: %s\n' "$GROUP" "$CANCEL"
        printf 'jobs:\n  static:\n    runs-on: ubuntu-latest\n'
        [ -z "$4" ] || printf '    env:\n      %s\n' "$4"
        printf '    steps:\n      - run: bash scripts/run-suites.sh --list scripts/ci/static.list\n'
    } >"$1/.github/workflows/static.yml"
}
SUITES_CMD='bash scripts/a_test.sh && bash scripts/b_test.sh'
for pin in "koto-pin=floor KOTO_FLOOR_RELEASE" "koto-pin=releases KOTO_RELEASES"; do
    condition=${pin%% *}
    variable=${pin##* }
    dropped="scripts/ci/static.list: list-conditions: entry lint drops $condition: old.yml job lint is recorded with it, the workflow no longer has the job, and"

    pinned_tree "$T/tree-pin" "$condition" "$variable=\"\${$variable:-}\" $SUITES_CMD" "$variable: \"0.1.0\""
    tree_guard "$T/tree-pin"
    if [ "$RC" -eq 0 ]; then
        pass "an entry for a deleted job recorded with $condition passes when its command names $variable and the list's job sets it"
    else
        fail "$condition carried (rc=$RC): $OUT"
    fi
    rm -rf "$T/tree-pin"

    # A longer name that only contains the variable's is not the variable.
    for command in "$SUITES_CMD" "MY_${variable}_X=1 $SUITES_CMD"; do
        pinned_tree "$T/tree-pin" "$condition" "$command" "$variable: \"0.1.0\""
        tree_guard "$T/tree-pin"
        if [ "$RC" -eq 1 ] && has "$dropped the entry's command does not name $variable" \
            && [ "$(count ': list-conditions: ')" -eq 1 ]; then
            pass "an entry that drops $condition from its command fails, naming the entry ($command)"
        else
            fail "$condition dropped from the command [$command] (rc=$RC): $OUT"
        fi
        rm -rf "$T/tree-pin"
    done

    pinned_tree "$T/tree-pin" "$condition" "$variable=\"\${$variable:-}\" $SUITES_CMD" ""
    tree_guard "$T/tree-pin"
    if [ "$RC" -eq 1 ] && has "$dropped no job that runs scripts/ci/static.list sets the pin up ($variable in its steps or its \`env:\`)" \
        && [ "$(count ': list-conditions: ')" -eq 1 ]; then
        pass "an entry whose list's job no longer sets $condition up fails, naming the entry"
    else
        fail "$condition dropped from the job (rc=$RC): $OUT"
    fi
    rm -rf "$T/tree-pin"
done

# The floor pin is also set up by a step that reads the floor from its one
# definition, as the record's own test has it.
pinned_tree "$T/tree-pin-step" koto-pin=floor "KOTO_FLOOR_RELEASE=\"\${KOTO_FLOOR_RELEASE:-}\" $SUITES_CMD" ""
printf '      - run: echo "KOTO=$(scripts/assert-koto-floor.sh --print-floor)" >> "$GITHUB_ENV"\n' \
    >>"$T/tree-pin-step/.github/workflows/static.yml"
tree_guard "$T/tree-pin-step"
if [ "$RC" -eq 0 ]; then
    pass "a list's job that reads the floor with assert-koto-floor.sh --print-floor sets the floor pin up"
else
    fail "floor pin set up by a step (rc=$RC): $OUT"
fi

# `ready-only` skips draft pull requests, which only a job recorded as
# skipping them did.
tree "$T/tree-ready-only"
sed 's/^lint | pr | \([^|]*\) | - |/lint | pr | \1 | ready-only |/' "$T/tree-good/scripts/ci/static.list" >"$T/tree-ready-only/scripts/ci/static.list"
tree_guard "$T/tree-ready-only"
READY_RC=$RC READY_OUT=$OUT
with_row "$T/tree-ready-only" pr "$RECORDED_PATHS" - draft-skip
tree_guard "$T/tree-ready-only"
if grep -q '| ready-only |' "$T/tree-ready-only/scripts/ci/static.list" && [ "$READY_RC" -eq 1 ] && [ "$RC" -eq 0 ] \
    && grep -qF "list-conditions: entry lint is \`ready-only\`, and old.yml job lint is not recorded as skipping draft pull requests" <<<"$READY_OUT"; then
    pass "a ready-only entry fails for a job that ran on drafts, and passes for one recorded draft-skip"
else
    fail "ready-only (rc=$READY_RC, draft-skip rc=$RC): $READY_OUT $OUT"
fi

# Permissions: a job the record does not hold declares them. One that runs a
# suite list is a merged job and gets exactly contents: read; any other holds
# read scopes only, from the guard's list.
# merged <root> <file> <workflow-level permissions line or ''> <job-level block or ''> [<steps>]
# writes a pull-request workflow of one job outside the record; with no steps
# given the job runs no suite list.
merged() {
    {
        printf 'name: Merged %s\n%s\n' "$2" "$ON_PR"
        [ -z "$3" ] || printf '%s\n' "$3"
        printf 'concurrency:\n  group: %s\n  cancel-in-progress: %s\n' "$GROUP" "$CANCEL"
        printf 'jobs:\n  static-checks:\n    runs-on: ubuntu-latest\n'
        [ -z "$4" ] || printf '%s\n' "$4"
        printf '    steps:\n%s\n' "${5:-      - run: \"true\"}"
    } >"$1/.github/workflows/$2"
}
LIST_STEP='      - run: bash scripts/run-suites.sh --list scripts/ci/x.list'
LIST_AND_MORE='      - uses: actions/checkout@v4
      - run: echo unrelated
      - name: suites
        run: |
          # the suites of the former jobs
          bash scripts/run-suites.sh --event pr \
            --list scripts/ci/x.list'
READ_JOB='    permissions:
      contents: read'

tree "$T/tree-perm-none"
merged "$T/tree-perm-none" ci-static.yml '' ''
tree_guard "$T/tree-perm-none"
if [ "$RC" -eq 1 ] && has 'ci-static.yml: permissions: job static-checks runs on a pull request with no `permissions:`' \
    && has "it runs no suite list: declare" && [ "$(count ': permissions: ')" -eq 1 ]; then
    pass "a new pull-request job that runs no suite list and has no permissions fails, naming the job"
else
    fail "new job without permissions (rc=$RC): $OUT"
fi

tree "$T/tree-perm-wide"
merged "$T/tree-perm-wide" ci-static.yml '' '    permissions:
      contents: read
      pull-requests: write'
merged "$T/tree-perm-wide" ci-write.yml 'permissions:
  contents: write' ''
merged "$T/tree-perm-wide" ci-all.yml 'permissions: write-all' ''
tree_guard "$T/tree-perm-wide"
if [ "$RC" -eq 1 ] && has "ci-static.yml: permissions: job static-checks runs on a pull request and the job declares" \
    && has "ci-write.yml: permissions: job static-checks runs on a pull request and the workflow declares" \
    && has "ci-all.yml: permissions: " && [ "$(count ': permissions: ')" -eq 3 ]; then
    pass "a new job with a write scope fails, on the job or the workflow"
else
    fail "new job with a write scope, on the job or the workflow (rc=$RC): $OUT"
fi

tree "$T/tree-perm-read"
merged "$T/tree-perm-read" ci-static.yml '' "$READ_JOB"
merged "$T/tree-perm-read" ci-build.yml 'permissions:
  contents: read' ''
merged "$T/tree-perm-read" ci-narrowed.yml 'permissions: {}' "$READ_JOB"
tree_guard "$T/tree-perm-read"
if [ "$RC" -eq 0 ]; then
    pass "new jobs with contents: read, on the job or the workflow, pass"
else
    fail "new jobs with contents: read (rc=$RC): $OUT"
fi

# A new job that runs no suite list is no merged job: it may read more than
# the tree, as a workflow that watches other runs' statuses does.
WATCH='permissions:
  actions: read
  contents: read
  statuses: read'

tree "$T/tree-perm-new-read"
merged "$T/tree-perm-new-read" watch.yml "$WATCH" ''
merged "$T/tree-perm-new-read" watch-none.yml 'permissions:
  checks: read
  pull-requests: read
  issues: none' ''
tree_guard "$T/tree-perm-new-read"
if [ "$RC" -eq 0 ]; then
    pass "a new job that runs no suite list and declares actions, contents and statuses at read passes"
else
    fail "the layout guard holds a job that runs no suite list to contents: read alone (rc=$RC): $OUT"
fi

tree "$T/tree-perm-new-write"
merged "$T/tree-perm-new-write" watch.yml 'permissions:
  actions: read
  contents: read
  statuses: write' ''
tree_guard "$T/tree-perm-new-write"
if [ "$RC" -eq 1 ] && has "watch.yml: permissions: job static-checks runs on a pull request and the workflow declares" \
    && has "the job runs no suite list" && has '`statuses: write` is not `read` or `none`' \
    && [ "$(count ': permissions: ')" -eq 1 ]; then
    pass "the same job with statuses: write fails, naming the scope"
else
    fail "new job with a write scope (rc=$RC): $OUT"
fi

tree "$T/tree-perm-new-all"
merged "$T/tree-perm-new-all" watch.yml 'permissions: write-all' ''
merged "$T/tree-perm-new-all" watch-read.yml '' '    permissions: read-all'
tree_guard "$T/tree-perm-new-all"
if [ "$RC" -eq 1 ] && has 'watch.yml: permissions: ' && has '`permissions: write-all` names no scope' \
    && has 'watch-read.yml: permissions: ' && has '`permissions: read-all` names no scope' \
    && [ "$(count ': permissions: ')" -eq 2 ]; then
    pass "the same job with permissions: write-all, or read-all, fails"
else
    fail "new job with a bare permissions string (rc=$RC): $OUT"
fi

# Reading is allowed scope by scope: a scope the guard's list does not name
# fails at read too.
tree "$T/tree-perm-new-unlisted"
merged "$T/tree-perm-new-unlisted" watch.yml 'permissions:
  contents: read
  id-token: read' ''
tree_guard "$T/tree-perm-new-unlisted"
if [ "$RC" -eq 1 ] && has 'watch.yml: permissions: ' && has '`id-token: read` is a scope outside the ones such a job may read' \
    && has "READ_SCOPES in scripts/check-ci-layout.sh lists (contents, actions, statuses, checks, pull-requests)" \
    && [ "$(count ': permissions: ')" -eq 1 ]; then
    pass "a read scope the guard's list does not name fails, naming the scope and the list"
else
    fail "the layout guard takes any scope at read on a job that runs no suite list (rc=$RC): $OUT"
fi

# A job that runs a suite list is a merged job, whatever else it runs.
tree "$T/tree-perm-list-wide"
merged "$T/tree-perm-list-wide" ci-static.yml 'permissions:
  actions: read
  contents: read' '' "$LIST_STEP"
tree_guard "$T/tree-perm-list-wide"
if [ "$RC" -eq 1 ] && has "ci-static.yml: permissions: job static-checks runs on a pull request and the workflow declares" \
    && has 'a merged job gets exactly `contents: read`' && [ "$(count ': permissions: ')" -eq 1 ]; then
    pass "a job that runs a suite list and declares actions: read beside contents: read fails as a merged job"
else
    fail "the layout guard lets a list-running job hold more than contents: read (rc=$RC): $OUT"
fi

tree "$T/tree-perm-list-more"
merged "$T/tree-perm-list-more" ci-static.yml '' '    permissions:
      actions: read
      contents: read' "$LIST_AND_MORE"
tree_guard "$T/tree-perm-list-more"
if [ "$RC" -eq 1 ] && has "ci-static.yml: permissions: job static-checks runs on a pull request and the job declares" \
    && has 'a merged job gets exactly `contents: read`' && [ "$(count ': permissions: ')" -eq 1 ]; then
    pass "a job with other steps beside its suite-list run is still held to exactly contents: read"
else
    fail "the layout guard misses a list run among a job's other steps (rc=$RC): $OUT"
fi

tree "$T/tree-perm-list-read"
merged "$T/tree-perm-list-read" ci-static.yml '' "$READ_JOB" "$LIST_STEP"
merged "$T/tree-perm-list-read" ci-more.yml 'permissions:
  contents: read' '' "$LIST_AND_MORE"
tree_guard "$T/tree-perm-list-read"
if [ "$RC" -eq 0 ]; then
    pass "a job that runs a suite list with exactly contents: read passes"
else
    fail "list-running job with contents: read (rc=$RC): $OUT"
fi

# A merged job may also read commit statuses and check runs, to find the local
# sign-offs that let it skip entries; nothing else, and never write.
tree "$T/tree-perm-list-signoff"
merged "$T/tree-perm-list-signoff" ci-static.yml '' '    permissions:
      contents: read
      statuses: read
      checks: read' "$LIST_STEP"
merged "$T/tree-perm-list-signoff" ci-statuses.yml 'permissions:
  contents: read
  statuses: read' '' "$LIST_AND_MORE"
tree_guard "$T/tree-perm-list-signoff"
if [ "$RC" -eq 0 ]; then
    pass "a job that runs a suite list may add statuses: read and checks: read to contents: read"
else
    fail "the layout guard refuses statuses: read and checks: read on a list-running job (rc=$RC): $OUT"
fi

tree "$T/tree-perm-list-signoff-write"
merged "$T/tree-perm-list-signoff-write" ci-static.yml '' '    permissions:
      contents: read
      statuses: write' "$LIST_STEP"
merged "$T/tree-perm-list-signoff-write" ci-nocontents.yml '' '    permissions:
      statuses: read
      checks: read' "$LIST_STEP"
tree_guard "$T/tree-perm-list-signoff-write"
if [ "$RC" -eq 1 ] && has "ci-static.yml: permissions: job static-checks runs on a pull request and the job declares" \
    && has "ci-nocontents.yml: permissions: job static-checks runs on a pull request and the job declares" \
    && has 'a merged job gets exactly `contents: read`' && [ "$(count ': permissions: ')" -eq 2 ]; then
    pass "a list-running job with statuses: write, or without contents: read, fails as a merged job"
else
    fail "the layout guard lets a list-running job write statuses or drop contents: read (rc=$RC): $OUT"
fi

# It may read issues too, for the disabled-case check, and only read them.
tree "$T/tree-perm-list-issues"
merged "$T/tree-perm-list-issues" ci-static.yml 'permissions:
  contents: read
  statuses: read
  checks: read
  issues: read' '' "$LIST_STEP"
merged "$T/tree-perm-list-issues" ci-issues.yml '' '    permissions:
      contents: read
      issues: read' "$LIST_AND_MORE"
tree_guard "$T/tree-perm-list-issues"
if [ "$RC" -eq 0 ]; then
    pass "a job that runs a suite list may add issues: read to contents: read"
else
    fail "the layout guard refuses issues: read on a list-running job (rc=$RC): $OUT"
fi

tree "$T/tree-perm-list-issues-write"
merged "$T/tree-perm-list-issues-write" ci-static.yml '' '    permissions:
      contents: read
      issues: write' "$LIST_STEP"
tree_guard "$T/tree-perm-list-issues-write"
if [ "$RC" -eq 1 ] && has "ci-static.yml: permissions: job static-checks runs on a pull request and the job declares" \
    && has '"issues": "write"' && has '`statuses: read`, `checks: read` and `issues: read`' \
    && [ "$(count ': permissions: ')" -eq 1 ]; then
    pass "a list-running job with issues: write fails as a merged job"
else
    fail "the layout guard lets a list-running job write issues (rc=$RC): $OUT"
fi

tree "$T/tree-perm-list-none"
merged "$T/tree-perm-list-none" ci-static.yml '' '' "$LIST_STEP"
tree_guard "$T/tree-perm-list-none"
if [ "$RC" -eq 1 ] && has 'ci-static.yml: permissions: job static-checks runs on a pull request with no `permissions:`' \
    && has "it runs a suite list, so it is a merged job" && [ "$(count ': permissions: ')" -eq 1 ]; then
    pass "a job that runs a suite list with no permissions fails as a merged job"
else
    fail "list-running job without permissions (rc=$RC): $OUT"
fi

# The two workflows that need write scopes are left out, by file name only.
tree "$T/tree-perm-exempt"
merged "$T/tree-perm-exempt" cancel-closed-pr-macos-runs.yml 'permissions: {}' '    permissions:
      actions: write
      contents: read'
sed 's/^  check:$/  watchdog:\
    permissions:\
      actions: write\
      issues: write/' "$T/tree-good/.github/workflows/macos-floor-watchdog.yml" \
    >"$T/tree-perm-exempt/.github/workflows/macos-floor-watchdog.yml"
sed '/^macos-floor-watchdog/d' "$T/tree-good/scripts/ci/former-filters.tsv" >"$T/tree-perm-exempt/scripts/ci/former-filters.tsv"
tree_guard "$T/tree-perm-exempt"
if grep -q 'issues: write' "$T/tree-perm-exempt/.github/workflows/macos-floor-watchdog.yml" && [ "$RC" -eq 0 ]; then
    pass "the cancel and watchdog workflows keep their write scopes"
else
    fail "exempt workflows (rc=$RC): $OUT"
fi

# The workflow rules still run on a tree.
tree "$T/tree-no-block"
workflow "$T/tree-no-block/.github/workflows" pr.yml "PR checks" "$ON_PR"
workflow "$T/tree-no-block/.github/workflows" twin.yml "PR and push checks" 'on: workflow_dispatch'
tree_guard "$T/tree-no-block"
if [ "$RC" -eq 1 ] && has "pr.yml: concurrency-block: " && [ "$(count ': unique-names: ')" -eq 2 ]; then
    pass "the concurrency-block and unique-names rules still fail on a tree"
else
    fail "workflow rules on a tree (rc=$RC): $OUT"
fi

tree "$T/tree-no-record"
rm "$T/tree-no-record/scripts/ci/former-filters.tsv"
tree_guard "$T/tree-no-record"
if [ "$RC" -eq 2 ] && has "no record at"; then
    pass "a tree with no record exits 2, not a silent pass"
else
    fail "missing record (rc=$RC): $OUT"
fi

tree "$T/tree-bad-record"
printf 'pr.yml\tcheck\tpr\n' >>"$T/tree-bad-record/scripts/ci/former-filters.tsv"
tree_guard "$T/tree-bad-record"
if one_line_refusal "former-filters.tsv:7: not a record row"; then
    pass "a record row with missing fields exits 2 with one line"
else
    fail "malformed record row (rc=$RC): $OUT"
fi

# --- The skill gate's path table (rule skill-paths) --------------------------
#
# gated <root> [<row's globs>] [<row's jobs>] [<runner>] [<skill>]: the good
# tree with one more recorded job, of a workflow that is gone and whose
# suites the skill gate runs, and a table row that answers for it.
PLAN_GLOBS='skills/plan/**,scripts/lib/**'
gated() {
    local root=$1
    tree "$root"
    mkdir -p "$root/scripts/lib"
    touch "$root/scripts/lib/plan.sh"
    row check-plan-scripts.yml test-plan pr,push "$PLAN_GLOBS" = - >>"$root/scripts/ci/former-filters.tsv"
    printf '# skill\trunner\tjobs\tpaths\n%s\t%s\t%s\t%s\n' "${5:-plan}" "${4:--}" \
        "${3:-check-plan-scripts/test-plan}" "${2:-$PLAN_GLOBS}" >"$root/scripts/ci/skill-paths.tsv"
}
# gate_workflow <root> <on block>: a workflow that runs the gate in a step of
# its own, with the triggers and path filters given.
gate_workflow() {
    {
        printf 'name: Gate\n%s\npermissions:\n  contents: read\n' "$2"
        printf 'concurrency:\n  group: %s\n  cancel-in-progress: %s\n' "$GROUP" "$CANCEL"
        printf 'jobs:\n  gate:\n    runs-on: ubuntu-latest\n    steps:\n'
        printf '      - run: bash scripts/skill-gate.sh\n'
    } >"$1/.github/workflows/gate.yml"
}

gated "$T/gated-good"
tree_guard "$T/gated-good"
if [ "$RC" -eq 0 ] && has "6 recorded jobs, layout rules hold"; then
    pass "a job whose workflow is gone is answered for by the path table's row, with the gate run from a list"
else
    fail "gated tree (rc=$RC): $OUT"
fi

gated "$T/gated-no-table"
rm "$T/gated-no-table/scripts/ci/skill-paths.tsv"
tree_guard "$T/gated-no-table"
if [ "$RC" -eq 1 ] && has "check-plan-scripts.yml: recorded-job: the record holds job test-plan and the workflow is gone" \
    && has "no row of scripts/ci/skill-paths.tsv names check-plan-scripts/test-plan"; then
    pass "the same job with no row in the table fails recorded-job, naming the row that would answer"
else
    fail "gated tree with no table (rc=$RC): $OUT"
fi

gated "$T/gated-narrow" 'skills/plan/**'
tree_guard "$T/gated-narrow"
if [ "$RC" -eq 1 ] && has "scripts/ci/skill-paths.tsv: skill-paths: the row of plan is narrower than the recorded filter of job check-plan-scripts/test-plan: no glob of the row matches scripts/lib/**" \
    && [ "$(count ': skill-paths: ')" -eq 1 ]; then
    pass "a row narrower than the recorded filter fails, naming the glob it lost"
else
    fail "narrow row (rc=$RC): $OUT"
fi

gated "$T/gated-wide" 'skills/**,scripts/**,docs/x.md'
tree_guard "$T/gated-wide"
if [ "$RC" -eq 0 ]; then
    pass "a row wider than the recorded filter passes"
else
    fail "wide row (rc=$RC): $OUT"
fi

gated "$T/gated-unknown-job" "$PLAN_GLOBS" 'check-plan-scripts/test-plan,check-plan-scripts/renamed'
tree_guard "$T/gated-unknown-job"
if [ "$RC" -eq 1 ] && has "skill-paths: the row of plan names job check-plan-scripts/renamed, which the record does not hold"; then
    pass "a row naming a job the record does not hold fails"
else
    fail "unknown job in a row (rc=$RC): $OUT"
fi

gated "$T/gated-no-skill" "$PLAN_GLOBS" '' '' nope
tree_guard "$T/gated-no-skill"
if [ "$RC" -eq 1 ] && has "skill-paths: the row of nope names no directory under skills/"; then
    pass "a row for a skill the tree does not have fails"
else
    fail "row for a missing skill (rc=$RC): $OUT"
fi

gated "$T/gated-runner" "$PLAN_GLOBS" '' 'scripts/wrap.sh --suite'
tree_guard "$T/gated-runner"
MISSING_RC=$RC
MISSING_OUT=$OUT
printf '#!/usr/bin/env bash\nexec bash "$2"\n' >"$T/gated-runner/scripts/wrap.sh"
tree_guard "$T/gated-runner"
if [ "$MISSING_RC" -eq 1 ] && grep -qF "skill-paths: the runner of plan, scripts/wrap.sh, is not a file of this tree" <<<"$MISSING_OUT" \
    && [ "$RC" -eq 0 ]; then
    pass "a row's runner has to be a file of the tree"
else
    fail "row runner (missing rc=$MISSING_RC: $MISSING_OUT; present rc=$RC: $OUT)"
fi

# A row whose jobs field is `-` answers for no former job: it needs no record
# entry, the gate still has to start on its globs on a pull request, and
# nothing asks the gate to start on a push for it.
gated "$T/gated-no-job"
mkdir -p "$T/gated-no-job/skills/review"
printf 'review\t-\t-\tdocs/review.md\n' >>"$T/gated-no-job/scripts/ci/skill-paths.tsv"
tree_guard "$T/gated-no-job"
NO_JOB_RC=$RC
NO_JOB_OUT=$OUT
gated "$T/gated-no-job-filter"
mkdir -p "$T/gated-no-job-filter/skills/review"
printf 'review\t-\t-\tdocs/review.md\n' >>"$T/gated-no-job-filter/scripts/ci/skill-paths.tsv"
gate_workflow "$T/gated-no-job-filter" "on:
  pull_request:
    paths: ['skills/**', 'scripts/lib/**']
  push:
    paths: ['skills/**', 'scripts/lib/**']"
tree_guard "$T/gated-no-job-filter"
if [ "$NO_JOB_RC" -eq 0 ] && grep -qF "6 recorded jobs, layout rules hold" <<<"$NO_JOB_OUT" \
    && [ "$RC" -eq 1 ] && has "gate.yml: skill-paths: the pull_request path filter does not start the workflow on docs/review.md, a path of the row of review" \
    && [ "$(count ': skill-paths: ')" -eq 1 ]; then
    pass "a row with jobs - answers for no job and holds the gate to its globs on a pull request only"
else
    fail "row with jobs - (rc=$NO_JOB_RC: $NO_JOB_OUT; filter rc=$RC: $OUT)"
fi

gated "$T/gated-twice"
printf 'plan\t-\tcheck-plan-scripts/test-plan\t%s\n' "$PLAN_GLOBS" >>"$T/gated-twice/scripts/ci/skill-paths.tsv"
tree_guard "$T/gated-twice"
if [ "$RC" -eq 1 ] && has "skill-paths: skill plan has more than one row"; then
    pass "two rows for one skill fail"
else
    fail "two rows for one skill (rc=$RC): $OUT"
fi

# With nothing running the gate, the table selects nothing and answers for nothing.
gated "$T/gated-no-gate"
sed '/^skill-gate /d' "$T/tree-good/scripts/ci/static.list" >"$T/gated-no-gate/scripts/ci/static.list"
tree_guard "$T/gated-no-gate"
if [ "$RC" -eq 1 ] && has "scripts/ci/skill-paths.tsv: skill-paths: the table has rows and no workflow step runs scripts/skill-gate.sh" \
    && has "check-plan-scripts.yml: recorded-job: "; then
    pass "a table with no workflow running the gate fails, and its rows answer for no job"
else
    fail "table without the gate (rc=$RC): $OUT"
fi

# A workflow that runs the gate has to start on every path a row selects by.
gated "$T/gated-filter"
gate_workflow "$T/gated-filter" "on:
  pull_request:
    paths:
      - 'skills/**'
      - 'scripts/lib/**'
  push:
    branches: [main]
    paths:
      - 'skills/**'
      - 'scripts/**'"
# The two lists differ here, which rule filter-pairs wants a row for.
printf 'gate.yml\t%s\ta reason\n' 'scripts/lib/**' 'scripts/**' \
    >"$T/gated-filter/scripts/ci/path-pair-exemptions.tsv"
tree_guard "$T/gated-filter"
if [ "$RC" -eq 0 ]; then
    pass "a gate workflow whose pull_request and push filters cover the row's globs passes"
else
    fail "gate workflow with covering filters (rc=$RC): $OUT"
fi

gated "$T/gated-filter-narrow"
gate_workflow "$T/gated-filter-narrow" "on:
  pull_request:
    paths:
      - 'skills/**'
      - 'scripts/*'
  push:
    branches: [main]
    paths:
      - 'skills/**'"
tree_guard "$T/gated-filter-narrow"
if [ "$RC" -eq 1 ] && has "gate.yml: skill-paths: the pull_request path filter does not start the workflow on scripts/lib/**, a path of the row of plan" \
    && has "gate.yml: skill-paths: the push path filter does not start the workflow on scripts/lib/**" \
    && [ "$(count ': skill-paths: ')" -eq 2 ]; then
    pass "a gate workflow whose filter misses a row's glob fails for each trigger (a single * stops at /)"
else
    fail "gate workflow with a narrow filter (rc=$RC): $OUT"
fi

gated "$T/gated-no-push"
gate_workflow "$T/gated-no-push" "on:
  pull_request:"
tree_guard "$T/gated-no-push"
if [ "$RC" -eq 1 ] && has "gate.yml: skill-paths: the workflow runs scripts/skill-gate.sh and has no push trigger, and the row of plan answers for a job recorded as running on a push"; then
    pass "a gate workflow with no push trigger fails when a row's job ran on push"
else
    fail "gate workflow with no push trigger (rc=$RC): $OUT"
fi

gated "$T/gated-bad-row"
printf 'plan\t-\tskills/plan/**\n' >>"$T/gated-bad-row/scripts/ci/skill-paths.tsv"
tree_guard "$T/gated-bad-row"
if one_line_refusal "skill-paths.tsv:3: not a row of 4 tab-separated fields"; then
    pass "a table row with a missing field exits 2 with one line"
else
    fail "malformed table row (rc=$RC): $OUT"
fi

# --- Path filters (rules filter-matches and filter-directory) ----------------
#
# filtered <root> <trigger> <key> <filter>...: the good tree, a few more files
# and gate.yml with that one filter list. The files under tools/ are a script
# beside a directory whose name starts the same way.
filtered() {
    local root=$1 on="on:
  $2:
    $3:" glob
    shift 3
    for glob in "$@"; do
        on="$on
      - '$glob'"
    done
    tree "$root"
    mkdir -p "$root/tools/held" "$root/docs/guides"
    touch "$root/README.md" "$root/page.js" "$root/docs/README.md" "$root/docs/guides/a.md" \
        "$root/tools/held-plan.sh" "$root/tools/held/take.sh" "$root/tools/held/drop.sh"
    gate_workflow "$root" "$on"
    tree_guard "$root"
}
exemption() { # <root> <workflow> <filter>
    printf '%s\t%s\ta reason\n' "$2" "$3" >>"$1/scripts/ci/filter-exemptions.tsv"
}

filtered "$T/filter-dead" pull_request paths 'tools/**' 'scripts/session-role.sh'
if [ "$RC" -eq 1 ] && has 'gate.yml: filter-matches: the pull_request `paths` filter `scripts/session-role.sh` matches no tracked file' \
    && has "correct the path or remove the filter" && [ "$(count ': filter-')" -eq 1 ]; then
    pass "a filter naming a file that doesn't exist fails, naming the workflow, the filter and what to do"
else
    fail "dead filter (rc=$RC): $OUT"
fi

filtered "$T/filter-ignore" push paths-ignore 'gone/**' 'tools/held*' '!README.md'
if [ "$RC" -eq 1 ] && has 'gate.yml: filter-matches: the push `paths-ignore` filter `gone/**` matches no tracked file' \
    && has 'gate.yml: filter-directory: the push `paths-ignore` filter `tools/held*`' && has "filter \`!README.md\` can't be judged" \
    && has "name the files one by one if the directory isn't to be ignored" && [ "$(count ': filter-')" -eq 3 ]; then
    pass "both rules read paths-ignore, and any trigger; a ! there can't be judged"
else
    fail "paths-ignore (rc=$RC): $OUT"
fi

filtered "$T/filter-only-out" pull_request paths '!README.md'
if [ "$RC" -eq 1 ] && has 'the pull_request `paths` list has only `!` filters' && [ "$(count ': filter-')" -eq 1 ]; then
    pass "a paths list of ! filters alone starts nothing, and fails"
else
    fail "only ! filters (rc=$RC): $OUT"
fi

# GitHub's syntax: each of these matches a file only when it is read right.
filtered "$T/filter-syntax" pull_request paths '**/README.md' 'docs/**/*.md' '*.jsx?' 'pag+e.js' \
    'page.[a-j]s' '**.js'
if [ "$RC" -eq 0 ]; then
    pass "**/ matches no directory too, ? and + repeat the character before them, and [] is a set"
else
    fail "filter syntax (rc=$RC): $OUT"
fi

filtered "$T/filter-slash" pull_request paths 'docs/*/README.md' 'tools*.sh' 'page?js' 'page.j[a-c]'
if [ "$RC" -eq 1 ] && [ "$(count ': filter-matches: ')" -eq 4 ]; then
    pass "a * that would have to cross / and a ? read as any character match nothing"
else
    fail "filters that match nothing by GitHub's rules (rc=$RC): $OUT"
fi

filtered "$T/filter-unread" pull_request paths 'tools/**' '[!p]age.js' 'page***' '**?' 'page.[z-a]s' 'page.[js]+' 'README\.md'
exemption "$T/filter-unread" gate.yml '**?'
tree_guard "$T/filter-unread"
if [ "$RC" -eq 1 ] && has "filter \`[!p]age.js\` can't be judged" && [ "$(count "\` can't be judged: ")" -eq 6 ]; then
    pass "a filter written in a way GitHub doesn't document fails, with a row or without"
else
    fail "filters that can't be judged (rc=$RC): $OUT"
fi

filtered "$T/filter-negated" pull_request paths 'docs/guides/a.md' 'tools/**' '!docs/**' '!gone/**'
NEGATED_RC=$RC
NEGATED_OUT=$OUT
filtered "$T/filter-negated-back" pull_request paths 'docs/**' '!docs/guides/**' 'docs/guides/a.md'
if [ "$NEGATED_RC" -eq 1 ] && grep -qF 'filter `docs/guides/a.md` matches only files that a later `!` filter takes out again' <<<"$NEGATED_OUT" \
    && grep -qF 'filter `!gone/**` matches no tracked file, so it takes nothing out' <<<"$NEGATED_OUT" \
    && [ "$(grep -c ': filter-' <<<"$NEGATED_OUT")" -eq 2 ] && [ "$RC" -eq 0 ]; then
    pass "a filter whose files a later ! takes out fails, and so does a dead ! filter; one that takes a file in again passes"
else
    fail "negated filters (rc=$NEGATED_RC: $NEGATED_OUT; back rc=$RC: $OUT)"
fi

# The last filter that matches a file decides it, whatever overlaps before.
filtered "$T/filter-out-last" pull_request paths 'docs/guides/a.md' 'docs/**' '!docs/guides/**'
if [ "$RC" -eq 1 ] && has 'filter `docs/guides/a.md` matches only files that a later `!` filter takes out again' \
    && [ "$(count ': filter-')" -eq 1 ]; then
    pass "a wider filter before the ! doesn't save one whose files the ! takes out"
else
    fail "a ! after a wider filter (rc=$RC): $OUT"
fi
filtered "$T/filter-back-last" pull_request paths 'docs/guides/a.md' '!docs/guides/**' 'docs/guides/**'
if [ "$RC" -eq 0 ]; then
    pass "a filter whose files the last filter takes in again passes"
else
    fail "a filter taken in again (rc=$RC): $OUT"
fi

filtered "$T/filter-held" pull_request paths 'tools/held*'
if [ "$RC" -eq 1 ] && has 'gate.yml: filter-directory: the pull_request `paths` filter `tools/held*` also matches the directory tools/held/' \
    && has 'no filter of the list matches tools/held/drop.sh; add `tools/held/**`' && [ "$(count ': filter-')" -eq 1 ]; then
    pass "held* beside a directory held/ fails, naming the directory, a file it misses and what to add"
else
    fail "filter that stops at a directory (rc=$RC): $OUT"
fi

# One file of the directory named is not the directory covered.
filtered "$T/filter-held-part" pull_request paths 'tools/held*' 'tools/held/drop.sh'
PART_RC=$RC
PART_OUT=$OUT
filtered "$T/filter-held-covered" pull_request paths 'tools/held*' 'tools/held/**'
COVERED_RC=$RC
filtered "$T/filter-held-out-only" pull_request paths 'page.js' '!tools/held*'
OUT_ONLY_RC=$RC
filtered "$T/filter-held-left-out" pull_request paths 'tools/held*' '!tools/held/**'
if [ "$PART_RC" -eq 1 ] && grep -qF 'no filter of the list matches tools/held/take.sh' <<<"$PART_OUT" \
    && [ "$COVERED_RC" -eq 0 ] && [ "$OUT_ONLY_RC" -eq 0 ] && [ "$RC" -eq 0 ]; then
    pass "held* passes once a filter takes the directory in with ** or out with !, and not when one of its files is named"
else
    fail "covered directory (part rc=$PART_RC: $PART_OUT; ** rc=$COVERED_RC; ! alone rc=$OUT_ONLY_RC; ! rc=$RC: $OUT)"
fi

filtered "$T/filter-exempt" pull_request paths 'tools/**' 'gone/a.sh'
exemption "$T/filter-exempt" gate.yml 'gone/a.sh'
tree_guard "$T/filter-exempt"
EXEMPT_RC=$RC
exemption "$T/filter-exempt" gate.yml 'tools/**'
exemption "$T/filter-exempt" pr.yml 'gone/a.sh'
tree_guard "$T/filter-exempt"
if [ "$EXEMPT_RC" -eq 0 ] && [ "$RC" -eq 1 ] && [ "$(count ': filter-matches: ')" -eq 2 ] \
    && has 'scripts/ci/filter-exemptions.tsv: filter-matches: the row of gate.yml `tools/**` exempts nothing' \
    && has 'the row of pr.yml `gone/a.sh` exempts nothing'; then
    pass "a row exempts a filter that matches nothing, and a row no filter needs fails"
else
    fail "exemption rows (rc=$EXEMPT_RC, then rc=$RC): $OUT"
fi

printf 'gate.yml\tgone/b.sh\n' >>"$T/filter-exempt/scripts/ci/filter-exemptions.tsv"
tree_guard "$T/filter-exempt"
if one_line_refusal "filter-exemptions.tsv:4: not a row of 3 tab-separated fields"; then
    pass "an exemption row with no reason exits 2 with one line"
else
    fail "exemption row with no reason (rc=$RC): $OUT"
fi

# In a git repository a file counts once git tracks it.
filtered "$T/filter-tracked" pull_request paths 'tools/**' 'later/out.txt'
git init -q "$T/filter-tracked" && git -C "$T/filter-tracked" add -A
mkdir "$T/filter-tracked/later"
touch "$T/filter-tracked/later/out.txt"
tree_guard "$T/filter-tracked"
TRACKED_RC=$RC
TRACKED_OUT=$OUT
git -C "$T/filter-tracked" add later/out.txt
tree_guard "$T/filter-tracked"
if [ "$TRACKED_RC" -eq 1 ] && grep -qF 'filter `later/out.txt` matches no tracked file' <<<"$TRACKED_OUT" && [ "$RC" -eq 0 ]; then
    pass "a file on disk that git doesn't track keeps no filter alive"
else
    fail "untracked file (rc=$TRACKED_RC: $TRACKED_OUT; tracked rc=$RC: $OUT)"
fi

# --- A workflow's two path filters (rule filter-pairs) ------------------------
#
# paired <root> <pull request's lines> <push's lines>: the good tree, a few
# more files and gate.yml with those lines under its two triggers.
paired() {
    tree "$1"
    mkdir -p "$1/docs/guides"
    touch "$1/README.md" "$1/page.js" "$1/docs/README.md" "$1/docs/guides/a.md"
    gate_workflow "$1" "on:
  pull_request:$2
  push:$3"
    tree_guard "$1"
}
# paths <key> <filter>...: one filter list, for paired.
paths() {
    printf '\n    %s:' "$1"
    shift
    printf "\n      - '%s'" "$@"
}
pair_row() { # <root> <workflow> <path>
    printf '%s\t%s\ta reason\n' "$2" "$3" >>"$1/scripts/ci/path-pair-exemptions.tsv"
}
MAIN='
    branches: [main]'
PAIR_TABLE=scripts/ci/path-pair-exemptions.tsv

paired "$T/pair-pr-only" "$(paths paths README.md page.js)" "$MAIN$(paths paths README.md)"
if [ "$RC" -eq 1 ] && [ "$(count ': filter-pairs: ')" -eq 1 ] \
    && has 'gate.yml: filter-pairs: the push `paths` list lacks `page.js`, which the pull_request list has' \
    && has "add a row for \`page.js\` with the reason to $PAIR_TABLE"; then
    pass "a path only the pull request has fails, naming the workflow, the side, the path and the table"
else
    fail "path on the pull request only (rc=$RC): $OUT"
fi

paired "$T/pair-push-only" "$(paths paths README.md)" "$MAIN$(paths paths README.md page.js 'docs/**')"
if [ "$RC" -eq 1 ] && [ "$(count ': filter-pairs: ')" -eq 2 ] \
    && has 'the pull_request `paths` list lacks `page.js`, which the push list has' \
    && has 'the pull_request `paths` list lacks `docs/**`, which the push list has'; then
    pass "paths only the push has fail, each named"
else
    fail "paths on the push only (rc=$RC): $OUT"
fi

paired "$T/pair-same" "$(paths paths README.md page.js 'docs/**' '!docs/README.md')" \
    "$MAIN
    # why
    paths:
      - 'docs/**'
      # a comment
      - 'page.js'
      - 'README.md'
      - 'page.js'
      - '!docs/README.md'"
if [ "$RC" -eq 0 ]; then
    pass "the same filters in another order, with comments and a repeat, are a match"
else
    fail "same filters (rc=$RC): $OUT"
fi

# The same three filters; on the push the last one takes the file in again.
paired "$T/pair-negated" "$(paths paths page.js 'docs/**' '!docs/guides/**')" \
    "$MAIN$(paths paths page.js '!docs/guides/**' 'docs/**')"
NEGATED_RC=$RC
NEGATED_OUT=$OUT
pair_row "$T/pair-negated" gate.yml -
tree_guard "$T/pair-negated"
if [ "$NEGATED_RC" -eq 1 ] && [ "$(grep -c ': filter-pairs: ' <<<"$NEGATED_OUT")" -eq 1 ] \
    && grep -qF 'the pull_request and push `paths` lists have a `!` filter in a different place' <<<"$NEGATED_OUT" \
    && grep -qF "add a row for \`-\` with the reason to $PAIR_TABLE" <<<"$NEGATED_OUT" && [ "$RC" -eq 0 ]; then
    pass "a ! filter in another place fails, and passes with a - row"
else
    fail "order of a ! filter (rc=$NEGATED_RC: $NEGATED_OUT; with a row rc=$RC: $OUT)"
fi

paired "$T/pair-negated-missing" "$(paths paths 'docs/**' '!docs/guides/**')" "$MAIN$(paths paths 'docs/**')"
if [ "$RC" -eq 1 ] && [ "$(count ': filter-pairs: ')" -eq 1 ] && has 'the push `paths` list lacks `!docs/guides/**`'; then
    pass "a ! filter only one side has fails"
else
    fail "missing ! filter (rc=$RC): $OUT"
fi

# main-job-watch.yml and macos-floor-watchdog.yml are written this way.
paired "$T/pair-push-open" "$(paths paths README.md)" "$MAIN"
if [ "$RC" -eq 0 ]; then
    pass "a push with no filter passes, whatever the pull request filters"
else
    fail "unfiltered push (rc=$RC): $OUT"
fi

paired "$T/pair-pr-open" "" "$MAIN$(paths paths README.md)"
OPEN_RC=$RC
OPEN_OUT=$OUT
paired "$T/pair-kinds" "$(paths paths README.md)" "$MAIN$(paths paths-ignore 'docs/**')"
KINDS_RC=$RC
KINDS_OUT=$OUT
paired "$T/pair-ignore" "$(paths paths-ignore 'docs/**' page.js)" "$MAIN$(paths paths-ignore 'docs/**')"
if [ "$OPEN_RC" -eq 1 ] && grep -qF 'filter-pairs: the pull_request trigger has no path filter and the push trigger has `paths`' <<<"$OPEN_OUT" \
    && [ "$KINDS_RC" -eq 1 ] && grep -qF 'the pull_request trigger has `paths` and the push trigger has `paths-ignore`' <<<"$KINDS_OUT" \
    && [ "$RC" -eq 1 ] && has 'the push `paths-ignore` list lacks `page.js`, which the pull_request list has'; then
    pass "a filter on the push alone and paths against paths-ignore fail, and two paths-ignore lists are compared"
else
    fail "kinds of filter (open rc=$OPEN_RC: $OPEN_OUT; kinds rc=$KINDS_RC: $KINDS_OUT; ignore rc=$RC: $OUT)"
fi

# Which pushes reach main.
NOT_MAIN=""
for push in "
    tags: ['v*']" "
    branches: ['release/**']" "
    branches: ['**', '!main']" "
    branches-ignore: [main]"; do
    paired "$T/pair-elsewhere" "$(paths paths README.md)" "$push$(paths paths page.js)"
    [ "$RC" -eq 0 ] || NOT_MAIN="$NOT_MAIN$push: $OUT"
done
TO_MAIN=""
for push in "" "
    branches: ['m*']" "
    branches-ignore: [old]"; do
    paired "$T/pair-to-main" "$(paths paths README.md)" "$push$(paths paths page.js)"
    { [ "$RC" -eq 1 ] && [ "$(count ': filter-pairs: ')" -eq 2 ]; } || TO_MAIN="$TO_MAIN$push: $OUT"
done
if [ -z "$NOT_MAIN" ] && [ -z "$TO_MAIN" ]; then
    pass "a push of tags or of other branches makes no pair; one whose branches reach main any other way does"
else
    fail "pushes that reach main (no pair wanted: $NOT_MAIN; a pair wanted: $TO_MAIN)"
fi

paired "$T/pair-row" "$(paths paths README.md page.js)" "$MAIN$(paths paths README.md)"
pair_row "$T/pair-row" gate.yml page.js
tree_guard "$T/pair-row"
ROW_RC=$RC
pair_row "$T/pair-row" gate.yml README.md
pair_row "$T/pair-row" gate.yml -
pair_row "$T/pair-row" gone.yml page.js
tree_guard "$T/pair-row"
if [ "$ROW_RC" -eq 0 ] && [ "$RC" -eq 1 ] && [ "$(count ': filter-pairs: ')" -eq 3 ] \
    && has "$PAIR_TABLE: filter-pairs: the row of gate.yml \`README.md\` exempts nothing" \
    && has 'the row of gate.yml `-` exempts nothing' && has 'the row of gone.yml `page.js` exempts nothing'; then
    pass "a row with a reason exempts its path, and a row for no difference fails"
else
    fail "pair rows (rc=$ROW_RC, then rc=$RC): $OUT"
fi

printf 'gate.yml\tpage.js\n' >"$T/pair-row/$PAIR_TABLE"
tree_guard "$T/pair-row"
if one_line_refusal "path-pair-exemptions.tsv:1: not a row of 3 tab-separated fields"; then
    pass "a pair row with no reason exits 2 with one line"
else
    fail "pair row with no reason (rc=$RC): $OUT"
fi

# --- The floor lists the skill gate answers for on main ---------------------
#
# floors <root> writes the good tree with the coordinate and work-on skills,
# their floor lists, a job for each list that starts on its own setup, and a
# workflow that runs the skill gate on macOS on every push to main. The good
# tree's suite list runs the gate too, on Linux, which must not count.
SQUASH="scripts/lib/squash-message_test.sh"
floor_job() { # <root> <file> <name> <list> <path>...
    local root=$1 file=$2 name=$3 list=$4 path
    shift 4
    {
        printf 'name: %s\non:\n  push:\n    branches: [main]\n    paths:\n' "$name"
        for path in "$@"; do printf "      - '%s'\n" "$path"; done
        printf 'permissions:\n  contents: read\njobs:\n  suites:\n    runs-on: macos-latest\n'
        printf '    timeout-minutes: 60\n    steps:\n'
        printf '      - run: scripts/check-bash-floor.sh --backend system %s\n' "$list"
    } >"$root/.github/workflows/$file"
}
# base_yaml <BEFORE's value> <what the base is set to>: the step before the
# suites that gives them the push's base commit.
base_yaml() {
    printf '      - env:\n          BEFORE: %s\n        run: echo "SKILL_GATE_BASE=%s" >> "$GITHUB_ENV"' "$1" "$2"
}
PUSH_BEFORE='${{ github.event.before }}'
BASE_STEP=$(base_yaml "$PUSH_BEFORE" '$BEFORE')
gate_job() { # <root> <on block> [<group> [<a line for the job> [<runner> [<step if>]]]]
    {
        printf 'name: Gate\n%s\npermissions:\n  contents: read\n' "$2"
        printf 'concurrency:\n  group: %s\n  cancel-in-progress: %s\n' "${3:-$GROUP}" "$CANCEL"
        printf 'jobs:\n  gate:\n    runs-on: %s\n    timeout-minutes: 60\n' "${5:-macos-latest}"
        [ -z "${4:-}" ] || printf '    %s\n' "$4"
        printf '    steps:\n%s\n      - run: scripts/check-bash-floor.sh --backend system skill-gate\n' "$BASE_STEP"
        [ -z "${GATE_PART-suites}" ] || printf '        env: {SKILL_GATE_PART: %s}\n' "${GATE_PART-suites}"
        [ -z "${6:-}" ] || printf '        if: %s\n' "$6"
    } >"$1/.github/workflows/gate.yml"
}
FLOOR_SETUP="scripts/check-bash-floor.sh scripts/ci/declared-skips.tsv"
SQUASH_FILES="scripts/lib/squash-message.sh $SQUASH scripts/lib/suite-skip.sh"
COORD_PATHS="scripts/bash-floor/coordinate.list $FLOOR_SETUP $SQUASH_FILES .github/workflows/coord.yml"
RULES=.claude/shirabe-extensions/review-level-rules.tsv
COVERAGE="scripts/ci-coverage-lib.sh scripts/local-ci/env.sh scripts/local-ci/units.sh"
WORK_PATHS="scripts/bash-floor/work-on.list $FLOOR_SETUP $RULES $COVERAGE .github/workflows/work.yml"
floors() {
    local root=$1 file
    tree "$root"
    mkdir -p "$root/skills/coordinate/scripts" "$root/skills/coordinate/legacy-import" \
        "$root/skills/work-on/scripts" "$root/scripts/lib" "$root/scripts/local-ci" "$root/${RULES%/*}"
    printf 'class\tdocs\tdocs/**\n' >"$root/$RULES"
    for file in $FLOOR_SETUP $SQUASH_FILES $COVERAGE skills/coordinate/legacy-import/legacy-import_test.sh \
            skills/coordinate/scripts/d_test.sh skills/work-on/scripts/e_test.sh; do
        printf '#!/usr/bin/env bash\nexit 0\n' >"$root/$file"
    done
    printf '#!/usr/bin/env bash\nexec bash "$(dirname "$0")/../legacy-import/legacy-import_test.sh"\n' \
        >"$root/skills/coordinate/scripts/legacy-import_test.sh"
    printf 'workflow: .github/workflows/coord.yml\n# suites\n%s\n%s\n%s\n' \
        skills/coordinate/legacy-import/legacy-import_test.sh \
        skills/coordinate/scripts/d_test.sh "$SQUASH" >"$root/scripts/bash-floor/coordinate.list"
    printf 'workflow: .github/workflows/work.yml\ncost: skills/work-on/scripts/e_test.sh 9\n%s\n' \
        skills/work-on/scripts/e_test.sh >"$root/scripts/bash-floor/work-on.list"
    # Unquoted on purpose: each word is a path.
    # shellcheck disable=SC2086
    floor_job "$root" coord.yml "Coord floor" coordinate $COORD_PATHS
    # shellcheck disable=SC2086
    floor_job "$root" work.yml "Work floor" work-on $WORK_PATHS
    gate_job "$root" "$ON_PR_PUSH"
}
# floor_case <what> <root> <text>...: the tree fails with one gate-floors
# finding, which holds each text.
floor_case() {
    local what=$1 root=$2 text missing=""
    shift 2
    tree_guard "$root"
    for text in "$@"; do has "$text" || missing="$missing [$text]"; done
    if [ "$RC" -eq 1 ] && [ "$(count ': gate-floors: ')" -eq 1 ] && [ -z "$missing" ]; then
        pass "$what fails"
    else
        fail "$what (rc=$RC, missing:$missing): $OUT"
    fi
}

floors "$T/floors"
tree_guard "$T/floors"
if [ "$RC" -eq 0 ]; then
    pass "floor lists whose suites the gate runs, with one exception and one wrapped suite, pass"
else
    fail "good floors (rc=$RC): $OUT"
fi

# A suite that's only on a floor list: the gate runs none outside
# skills/<skill>/scripts/, and none of another skill for this one.
floors "$T/floors-only"
printf 'scripts/floor_test.sh\n' >>"$T/floors-only/scripts/bash-floor/work-on.list"
floor_case "a suite outside the skill on the work-on list" "$T/floors-only" \
    "work-on.list: gate-floors: the skill gate doesn't run scripts/floor_test.sh for work-on"
floors "$T/floors-other"
printf 'skills/plan/scripts/c_test.sh\n' >>"$T/floors-other/scripts/bash-floor/coordinate.list"
floor_case "another skill's suite on the coordinate list" "$T/floors-other" \
    "coordinate.list: gate-floors: the skill gate doesn't run skills/plan/scripts/c_test.sh for coordinate"

floors "$T/floors-wrap"
printf '#!/usr/bin/env bash\n# legacy-import/legacy-import_test.sh\nexit 0\n' \
    >"$T/floors-wrap/skills/coordinate/scripts/legacy-import_test.sh"
floor_case "a wrapper that names its suite only in a comment" "$T/floors-wrap" "which doesn't start it"

# Each file that has to start a list's job, taken out of its paths in turn.
# start_without <list> <file> <path>...: the list's job in <file>, one case for
# each path, with the others alone in its filter.
start_without() {
    local list=$1 file=$2 gone path root
    shift 2
    for gone in "$@"; do
        root="$T/floors-gone-$list-$(basename "$gone")"
        floors "$root"
        local keep=()
        for path in "$@"; do [ "$path" = "$gone" ] || keep+=("$path"); done
        floor_job "$root" "$file" "The floor" "$list" "${keep[@]}"
        floor_case "a $list job that doesn't start on $gone" "$root" \
            "$file: gate-floors: a push to main that changes $gone doesn't start the workflow"
    done
}
# shellcheck disable=SC2086
start_without coordinate coord.yml $COORD_PATHS
# shellcheck disable=SC2086
start_without work-on work.yml $WORK_PATHS

floors "$T/floors-out"
# shellcheck disable=SC2086
floor_job "$T/floors-out" work.yml "Work floor" work-on 'scripts/**' "$RULES" .github/workflows/work.yml \
    '!scripts/check-bash-floor.sh'
floor_case "a setup file that a later ! filter takes out" "$T/floors-out" \
    "changes scripts/check-bash-floor.sh doesn't start the workflow"

floors "$T/floors-nofile"
rm "$T/floors-nofile/.github/workflows/work.yml"
floor_case "a list whose workflow file is gone" "$T/floors-nofile" \
    "names .github/workflows/work.yml, which doesn't exist"

floors "$T/floors-unused"
printf 'workflow: .github/workflows/coord.yml\nskills/coordinate/scripts/d_test.sh\n' \
    >"$T/floors-unused/scripts/bash-floor/coordinate.list"
printf 'workflow: .github/workflows/pr.yml\n%s\nscripts/floor_test.sh\n%s\n' "$SQUASH" \
    skills/coordinate/legacy-import/legacy-import_test.sh >"$T/floors-unused/scripts/bash-floor/floor.list"
floor_case "an exception the list doesn't have" "$T/floors-unused" \
    "names $SQUASH as an exception and the list doesn't have it"

floors "$T/floors-nolist"
printf '# no workflow\n' >"$T/floors-nolist/scripts/bash-floor/work-on.list"
floor_case "a list that names no workflow" "$T/floors-nolist" \
    "work-on.list: gate-floors: the floor list of work-on is gone or names no"

# The gate's push runs: none, none on main, none on a skill's files, and runs
# that share a group.
floors "$T/floors-nopush"
gate_job "$T/floors-nopush" "$ON_PR"
floor_case "a gate with no push trigger" "$T/floors-nopush" \
    "gate.yml: gate-floors: no workflow runs the skill gate's suites on macOS on every push to main"
floors "$T/floors-checks"
GATE_PART=checks gate_job "$T/floors-checks" "$ON_PR_PUSH"
floor_case "a gate whose macOS job runs no suites" "$T/floors-checks" \
    "no workflow runs the skill gate's suites on macOS on every push to main"
# With no part named the gate runs both halves and doesn't read
# scripts/ci/skill-paths.tsv, so a helper's change would select no skill.
floors "$T/floors-nopart"
GATE_PART="" gate_job "$T/floors-nopart" "$ON_PR_PUSH"
floor_case "a gate whose macOS job names no part" "$T/floors-nopart" \
    "no workflow runs the skill gate's suites on macOS on every push to main"
# An action of this repository that a floor job uses is part of its setup.
ACTION=.github/actions/setup-x/action.yml
# use_action <root> <file>: the job of that workflow uses it before the suites.
use_action() {
    local at="$1/.github/workflows/$2"
    mkdir -p "$1/${ACTION%/*}"
    printf 'name: x\nruns: {using: composite, steps: []}\n' >"$1/$ACTION"
    awk '/- run: scripts\/check-bash-floor/ { print "      - uses: ./.github/actions/setup-x" } { print }' \
        "$at" >"$at.new" && mv "$at.new" "$at"
}
for pair in "coord.yml coordinate" "work.yml work-on"; do
    file=${pair% *} list=${pair#* }
    floors "$T/floors-action-$list"
    use_action "$T/floors-action-$list" "$file"
    floor_case "an action the $list job uses that doesn't start it" "$T/floors-action-$list" \
        "$file: gate-floors: a push to main that changes $ACTION doesn't start the workflow"
done
floors "$T/floors-action-named"
# shellcheck disable=SC2086
floor_job "$T/floors-action-named" work.yml "Work floor" work-on $WORK_PATHS "$ACTION"
use_action "$T/floors-action-named" work.yml
tree_guard "$T/floors-action-named"
if [ "$RC" -eq 0 ]; then
    pass "an action a floor job uses that starts it passes"
else
    fail "named action (rc=$RC): $OUT"
fi
# The trigger alone isn't the run: the gate starts on the push and its macOS
# leg, its job, a job it needs or its step leaves the push out.
MATRIX_OS='${{ matrix.os }}'
# os_for <event test> <the value when it's false>, as the workflows write it.
os_for() { printf "\${{ fromJSON(%s && '[\"ubuntu-latest\"]' || '%s') }}" "$1" "$2"; }
BOTH='["ubuntu-latest", "macos-latest"]'
ON_PULL="github.event_name == 'pull_request'"
NARROWED=$(os_for "$ON_PULL" "$BOTH")
matrix() { printf 'strategy: {matrix: {os: %s}}' "$1"; }
floors "$T/floors-narrowed"
gate_job "$T/floors-narrowed" "$ON_PR_PUSH" "$GROUP" "strategy:
      matrix:
        os: $NARROWED" "$MATRIX_OS" "runner.os == 'macOS'"
tree_guard "$T/floors-narrowed"
if [ "$RC" -eq 0 ]; then
    pass "a gate whose matrix only a pull request narrows, with a macOS step, passes"
else
    fail "narrowed matrix (rc=$RC): $OUT"
fi
# off_push <what> <name> <gate_job arguments after the group>...
off_push() {
    local what=$1 root="$T/floors-off-$2"
    shift 2
    floors "$root"
    gate_job "$root" "$ON_PR_PUSH" "$GROUP" "$@"
    floor_case "$what" "$root" \
        "gate.yml: gate-floors: no workflow runs the skill gate's suites on macOS on every push to main"
}
off_push "a gate job that skips a push" job "if: github.event_name == 'pull_request'"
off_push "a gate step that skips a push" step "" "" "runner.os == 'macOS' && github.event_name == 'pull_request'"
off_push "a gate matrix with no macOS" linux "$(matrix '[ubuntu-latest]')" "$MATRIX_OS"
off_push "a gate matrix that excludes macOS" exclude \
    'strategy: {matrix: {os: [ubuntu-latest, macos-latest], exclude: [{os: macos-latest}]}}' "$MATRIX_OS"
off_push "a gate matrix whose value on a push has no macOS" value "strategy:
      matrix:
        os: $(os_for "$ON_PULL" '["ubuntu-latest"]')" "$MATRIX_OS"
off_push "a gate matrix that a push narrows too" narrow "strategy:
      matrix:
        os: $(os_for "($ON_PULL || github.event_name == 'push')" "$BOTH")" "$MATRIX_OS"
# base_step <what> <name> <the step instead>: the suites without a base commit.
GOOD_BASE=$BASE_STEP
base_step() {
    BASE_STEP=$3
    off_push "$1" "base-$2"
    BASE_STEP=$GOOD_BASE
}
base_step "a gate with no base step" gone '      - run: "true"'
base_step "a gate whose base step skips a push" if "$GOOD_BASE
        if: github.event_name == 'pull_request'"
base_step "a gate whose base is empty on a push" empty "$(base_yaml '""' '$BEFORE')"
base_step "a gate whose base step doesn't use the commit" unused "$(base_yaml "$PUSH_BEFORE" '')"
off_push "a gate job whose own env sets the base" base-env 'env: {SKILL_GATE_BASE: ""}'
floors "$T/floors-off-needs"
gate_job "$T/floors-off-needs" "$ON_PR_PUSH" "$GROUP" 'needs: [first]'
printf "  first:\n    if: github.event_name == 'pull_request'\n    runs-on: ubuntu-latest\n    steps:\n      - run: \"true\"\n" \
    >>"$T/floors-off-needs/.github/workflows/gate.yml"
floor_case "a job the gate needs that skips a push" "$T/floors-off-needs" \
    "no workflow runs the skill gate's suites on macOS on every push to main"
floors "$T/floors-branch"
gate_job "$T/floors-branch" 'on:
  pull_request:
  push:
    branches: [release]'
floor_case "a gate that starts on pushes to another branch" "$T/floors-branch" \
    "on every push to main"
floors "$T/floors-paths"
gate_job "$T/floors-paths" "on:
  pull_request:
    paths: ['skills/coordinate/**']
  push:
    branches: [main]
    paths: ['skills/coordinate/**']"
floor_case "a gate that doesn't start on one skill's files" "$T/floors-paths" \
    "starts on a push to main that changes skills/work-on/scripts/e_test.sh"
floors "$T/floors-group"
gate_job "$T/floors-group" "$ON_PR_PUSH" '${{ github.workflow }}-${{ github.ref }}'
floor_case "a gate whose push runs share a group" "$T/floors-group" \
    "gate.yml: gate-floors: the concurrency block of the workflow can put two push runs"
floors "$T/floors-fallback"
gate_job "$T/floors-fallback" "$ON_PR_PUSH" \
    '${{ github.workflow }}-${{ github.event.pull_request.number || github.ref || github.run_id }}'
floor_case "a gate whose group reaches the run ID only after the branch" "$T/floors-fallback" \
    "the concurrency block of the workflow can put two push runs"
floors "$T/floors-jobgroup"
gate_job "$T/floors-jobgroup" "$ON_PR_PUSH" "$GROUP" 'concurrency: suites'
floor_case "a gate job with a group of its own" "$T/floors-jobgroup" \
    "the concurrency block of job gate can put two push runs"

guard --root
USAGE_RC=$RC
guard "$T/good" extra
if [ "$USAGE_RC" -eq 2 ] && [ "$RC" -eq 2 ] && has "usage:"; then
    pass "--root with no directory, and a second argument, are usage errors"
else
    fail "usage (rc=$USAGE_RC, $RC): $OUT"
fi

guard
if [ "$RC" -eq 0 ] && has "recorded jobs, layout rules hold"; then
    pass "this repository holds every layout rule"
else
    fail "the repository itself (rc=$RC): $OUT"
fi

printf '\nResults: %d passed, %d failed\n' "$PASS_COUNT" "$FAIL_COUNT"
[ "$FAIL_COUNT" -eq 0 ]
