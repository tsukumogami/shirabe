#!/usr/bin/env bash
# check-macos-floor-limit_test.sh -- tests for
# scripts/check-macos-floor-limit.sh, the check that one macOS floor run stays
# within the number of macOS jobs it may have running at once.
#
# Each case starts from a small workflow that fits its limit exactly, changes
# one thing and runs the check over it. The last cases run it over this
# repository's own macos-floor.yml, as it is and with each limit taken out.
#
# Usage: bash scripts/check-macos-floor-limit_test.sh
# Needs mikefarah yq v4.
#
# Exit codes: 0 all pass, 1 any failed or a prerequisite is missing.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
CHECK="$HERE/check-macos-floor-limit.sh"
REAL="$HERE/../.github/workflows/macos-floor.yml"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v yq >/dev/null 2>&1 || { echo "check-macos-floor-limit_test: yq (mikefarah v4) is required" >&2; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-macos-floor-limit-test.XXXXXX") || { echo "check-macos-floor-limit_test: no temporary directory" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

# Two matrix jobs of 3 and 2, one job without a matrix, and a Linux matrix
# that isn't counted: 6 in all, the limit.
cat >"$T/good.yml" <<'EOF'
name: fixture
on: workflow_dispatch
env:
  FLOOR_MAX_MACOS_JOBS: 6
jobs:
  suites:
    runs-on: ubuntu-latest
    steps:
      - run: echo suites
  floor:
    needs: suites
    strategy:
      max-parallel: 3
      matrix:
        suite: ${{ fromJSON(needs.suites.outputs.alone) }}
    runs-on: macos-latest
    steps:
      - run: echo floor
  sliced:
    strategy:
      max-parallel: 2
      matrix:
        slice: [1, 2, 3, 4]
    runs-on: macos-latest
    steps:
      - run: echo sliced
  folded:
    runs-on: macos-latest
    steps:
      - run: echo folded
  linux:
    strategy:
      matrix:
        part: [1, 2, 3]
    runs-on: ubuntu-latest
    steps:
      - run: echo linux
EOF

# expect <label> <want exit> <file> <text the output must hold>
expect() {
    local label=$1 want=$2 file=$3 text=$4 out st
    out=$(bash "$CHECK" "$file" 2>&1)
    st=$?
    if [ "$st" -ne "$want" ]; then
        fail "$label: exit $st, want $want; output: $out"
    elif ! grep -qF -- "$text" <<<"$out"; then
        fail "$label: the output doesn't hold '$text': $out"
    else
        pass "$label"
    fi
}

# changed <label> <want exit> <yq edit> <text>: the same over an edited copy.
changed() {
    if ! yq "$3" "$T/good.yml" >"$T/case.yml" || cmp -s "$T/good.yml" "$T/case.yml"; then
        fail "$1: the edit changed nothing"
        return
    fi
    expect "$1" "$2" "$T/case.yml" "$4"
}

expect "limits that come to the number exactly pass, a Linux matrix uncounted" 0 "$T/good.yml" \
    "at most 6 macOS jobs of one good.yml run at once (floor 3, sliced 2, folded 1); the limit is 6"
changed "a total under the number passes" 0 '.env.FLOOR_MAX_MACOS_JOBS = 7' "at most 6 macOS jobs"

changed "a raised max-parallel fails" 1 '.jobs.floor.strategy."max-parallel" = 4' \
    "could have 7 macOS jobs running at once (floor 4, sliced 2, folded 1), over FLOOR_MAX_MACOS_JOBS, 6"
changed "one more macOS job without a matrix fails" 1 '.jobs.extra = .jobs.folded' "could have 7 macOS jobs"
changed "a lowered number fails" 1 '.env.FLOOR_MAX_MACOS_JOBS = 5' "over FLOOR_MAX_MACOS_JOBS, 5"

changed "a matrix job with no max-parallel fails" 1 'del(.jobs.floor.strategy."max-parallel")' \
    "job floor runs a matrix on macOS with max-parallel ''"
changed "the other matrix job with no max-parallel fails" 1 'del(.jobs.sliced.strategy."max-parallel")' \
    "job sliced runs a matrix on macOS with max-parallel ''"
changed "a max-parallel of 0 fails" 1 '.jobs.floor.strategy."max-parallel" = 0' "max-parallel '0'"
changed "a max-parallel that is an expression fails" 1 \
    '.jobs.floor.strategy."max-parallel" = "${{ inputs.n }}"' "max-parallel '\${{ inputs.n }}'"

changed "a missing number fails" 1 'del(.env.FLOOR_MAX_MACOS_JOBS)' "FLOOR_MAX_MACOS_JOBS is ''"
changed "a number that is no number fails" 1 '.env.FLOOR_MAX_MACOS_JOBS = "all"' "FLOOR_MAX_MACOS_JOBS is 'all'"

changed "a macOS runner named only in the matrix is counted" 1 \
    '.jobs.linux.strategy.matrix.os = ["ubuntu-latest", "macos-latest"] | .jobs.linux."runs-on" = "${{ matrix.os }}"' \
    "job linux runs a matrix on macOS with max-parallel ''"
changed "a runner given by an expression is counted as macOS" 1 \
    '.jobs.suites."runs-on" = "${{ inputs.runner }}"' "could have 7 macOS jobs"
changed "macOS runner labels are read whatever their case" 1 \
    '.jobs.suites."runs-on" = ["self-hosted", "macOS"]' "could have 7 macOS jobs"
changed "a job that calls another workflow fails" 1 \
    '.jobs.called = {"uses": "./.github/workflows/other.yml"}' "job called calls another workflow"
changed "a workflow with no macOS job fails" 1 \
    'del(.jobs.floor) | del(.jobs.sliced) | del(.jobs.folded)' "no job runs on macOS"

printf 'jobs: [unclosed\n' >"$T/broken.yml"
expect "a workflow that is not YAML exits 2" 2 "$T/broken.yml" "cannot read any job"
expect "a workflow that isn't there exits 2" 2 "$T/none.yml" "cannot read any job"

# This repository's own workflow, with no argument, as the pull-request check
# runs it. The jobs' shares aren't repeated here, so they can change within the
# limit. Taking out either one has to fail, so neither rests on the other.
if out=$(bash "$CHECK" 2>&1) && grep -qF "; the limit is 8" <<<"$out"; then
    pass "this repository's macos-floor.yml keeps to its limit of 8 macOS jobs"
else
    fail "this repository's macos-floor.yml: $out"
fi
for job in floor coordinate; do
    J=$job yq 'del(.jobs[strenv(J)].strategy."max-parallel")' "$REAL" >"$T/case.yml"
    expect "macos-floor.yml without the $job job's limit fails" 1 "$T/case.yml" "job $job runs a matrix on macOS"
done

echo ""
echo "check-macos-floor-limit_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
