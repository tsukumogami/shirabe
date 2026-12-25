#!/usr/bin/env bash
# check-suite-slices_test.sh -- tests for scripts/check-suite-slices.sh, the
# check that every sliced CI job runs all of its slices.
#
# Each case writes a throwaway workflow and expects the check to pass it or to
# fail it naming the job; the last cases run the check over this repository's
# own workflows and over a tree missing a required sliced job.
#
# Usage: bash scripts/check-suite-slices_test.sh
# Needs mikefarah yq v4.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
CHECK="$HERE/check-suite-slices.sh"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v yq >/dev/null 2>&1 || { echo "check-suite-slices_test: yq (mikefarah v4) is required" >&2; exit 1; }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-suite-slices-test.XXXXXX") || { echo "check-suite-slices_test: no temporary directory" >&2; exit 1; }
trap 'rm -rf "$T"' EXIT

# workflow <file> <strategy lines> <env lines> <run line>: a one-job workflow
# whose job `sliced` has the given strategy, job env and step run.
workflow() {
    {
        printf 'name: fixture\non: pull_request\njobs:\n  plain:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo plain\n'
        printf '  sliced:\n'
        [ -z "$2" ] || printf '    strategy:\n%s\n' "$2"
        printf '    runs-on: ubuntu-latest\n'
        [ -z "$3" ] || printf '    env:\n%s\n' "$3"
        printf '    steps:\n      - run: %s\n' "$4"
    } > "$1"
}

GOOD_STRATEGY='      fail-fast: false
      matrix:
        slice: [1, 2, 3, 4]'
GOOD_ENV='      SUITE_SLICE: ${{ matrix.slice }}/4'

# expect <label> <want exit> <file> [<text the output must name>]
expect() {
    local label=$1 want=$2 file=$3 text=${4-} out st
    out=$(bash "$CHECK" "$file" 2>&1)
    st=$?
    if [ "$st" -ne "$want" ]; then
        fail "$label: exit $st, want $want; output: $out"
    elif [ -n "$text" ] && ! grep -qF -- "$text" <<< "$out"; then
        fail "$label: output does not name '$text': $out"
    else
        pass "$label"
    fi
}

workflow "$T/good.yml" "$GOOD_STRATEGY" "$GOOD_ENV" 'bash run-tests.sh'
expect "a well-formed sliced job passes" 0 "$T/good.yml"

workflow "$T/gap.yml" '      fail-fast: false
      matrix:
        slice: [1, 2, 4]' "$GOOD_ENV" 'bash run-tests.sh'
expect "matrix.slice [1, 2, 4] under /4 fails and names the job" 1 "$T/gap.yml" "job sliced: matrix.slice is [1,2,4]"

workflow "$T/extra.yml" '      fail-fast: false
      matrix:
        slice: [1, 2, 3, 4, 5]' "$GOOD_ENV" 'bash run-tests.sh'
expect "matrix.slice [1..5] under /4 fails" 1 "$T/extra.yml" "job sliced: matrix.slice"

workflow "$T/strings.yml" '      fail-fast: false
      matrix:
        slice: ["1", "2", "3", "4"]' "$GOOD_ENV" 'bash run-tests.sh'
expect "string slice values fail" 1 "$T/strings.yml" "job sliced: matrix.slice"

workflow "$T/noslice.yml" '      fail-fast: false
      matrix:
        os: [ubuntu-latest]' "$GOOD_ENV" 'bash run-tests.sh'
expect "a job with SUITE_SLICE and no matrix.slice fails" 1 "$T/noslice.yml" "job sliced: matrix.slice is null"

workflow "$T/ff-missing.yml" '      matrix:
        slice: [1, 2, 3, 4]' "$GOOD_ENV" 'bash run-tests.sh'
expect "fail-fast left at its default fails" 1 "$T/ff-missing.yml" "job sliced: strategy.fail-fast"

workflow "$T/ff-true.yml" '      fail-fast: true
      matrix:
        slice: [1, 2, 3, 4]' "$GOOD_ENV" 'bash run-tests.sh'
expect "fail-fast true fails" 1 "$T/ff-true.yml" "job sliced: strategy.fail-fast is true"

workflow "$T/ff-string.yml" '      fail-fast: "false"
      matrix:
        slice: [1, 2, 3, 4]' "$GOOD_ENV" 'bash run-tests.sh'
expect "fail-fast as the string \"false\" fails" 1 "$T/ff-string.yml" "job sliced: strategy.fail-fast"

workflow "$T/run-matrix.yml" "$GOOD_STRATEGY" "$GOOD_ENV" 'SUITE_SLICE=${{ matrix.slice }}/4 bash run-tests.sh'
expect "a run: body holding \${{ matrix fails" 1 "$T/run-matrix.yml" "job sliced: a run: body holds"

workflow "$T/literal.yml" "$GOOD_STRATEGY" '      SUITE_SLICE: 2/4' 'bash run-tests.sh'
expect "a literal SUITE_SLICE fails" 1 "$T/literal.yml" "job sliced: SUITE_SLICE is '2/4'"

workflow "$T/n17.yml" "$GOOD_STRATEGY" '      SUITE_SLICE: ${{ matrix.slice }}/17' 'bash run-tests.sh'
expect "n over 16 fails" 1 "$T/n17.yml" "job sliced: SUITE_SLICE is"

workflow "$T/exclude.yml" '      fail-fast: false
      matrix:
        slice: [1, 2, 3, 4]
        exclude:
          - slice: 3' "$GOOD_ENV" 'bash run-tests.sh'
expect "a matrix exclude: on a sliced job fails" 1 "$T/exclude.yml" "job sliced: the matrix has an exclude:"

workflow "$T/include.yml" '      fail-fast: false
      matrix:
        slice: [1, 2, 3, 4]
        include:
          - slice: 5' "$GOOD_ENV" 'bash run-tests.sh'
expect "a matrix include: naming slice fails" 1 "$T/include.yml" "job sliced: a matrix include: entry names slice"

for key in "if: false" "continue-on-error: true"; do
    {
        printf 'name: fixture\non: pull_request\njobs:\n  sliced:\n    %s\n    strategy:\n%s\n    runs-on: ubuntu-latest\n' "$key" "$GOOD_STRATEGY"
        printf '    env:\n%s\n    steps:\n      - run: bash run-tests.sh\n' "$GOOD_ENV"
    } > "$T/joblevel.yml"
    expect "a job-level ${key%%:*}: on a sliced job fails" 1 "$T/joblevel.yml" "job sliced: the job has a job-level ${key%%:*}:"
done

# --- a job that runs on macOS alone may carry the push-only condition -----------

# macos_only <file> <if line, or empty> <runner> [<extra matrix line>]: a
# sliced job with that job-level condition and runner.
macos_only() {
    {
        printf 'name: fixture\non: pull_request\njobs:\n  sliced:\n'
        [ -z "$2" ] || printf '    if: %s\n' "$2"
        printf '    strategy:\n%s\n' "$GOOD_STRATEGY"
        [ -z "${4-}" ] || printf '%s\n' "$4"
        printf '    runs-on: %s\n    env:\n%s\n    steps:\n      - run: scripts/check-bash-floor.sh --backend system demo\n' "$3" "$GOOD_ENV"
    } > "$1"
}
PUSH_ONLY_IF="github.event_name != 'pull_request'"
READY_PR_IF="github.event_name != 'pull_request' || github.event.pull_request.draft == false"

macos_only "$T/mo-push.yml" "$PUSH_ONLY_IF" macos-latest
expect "a macOS-only sliced job skipped on every pull request run passes" 0 "$T/mo-push.yml"
macos_only "$T/mo-ready.yml" "$READY_PR_IF" macos-latest
expect "a macOS-only sliced job skipped only on a draft pull request passes" 0 "$T/mo-ready.yml"
macos_only "$T/mo-ready-linux.yml" "$READY_PR_IF" ubuntu-latest
expect "the ready condition on a Linux job fails: it would skip slices nothing else runs" 1 "$T/mo-ready-linux.yml" \
    "job sliced: the job has a job-level if:"
macos_only "$T/mo-linux.yml" "$PUSH_ONLY_IF" ubuntu-latest
expect "the same condition on a Linux job fails: it would skip slices nothing else runs" 1 "$T/mo-linux.yml" \
    "job sliced: the job has a job-level if:"
macos_only "$T/mo-matrix-runner.yml" "$PUSH_ONLY_IF" '${{ matrix.os }}' '        os: [ubuntu-latest, macos-latest]'
expect "the same condition on a job that takes its runner from an os matrix fails" 1 "$T/mo-matrix-runner.yml" \
    "job sliced: the job has a job-level if:"
macos_only "$T/mo-os.yml" "$PUSH_ONLY_IF" macos-latest '        os: [macos-latest]'
expect "the same condition on a macOS job whose matrix names os fails" 1 "$T/mo-os.yml" \
    "job sliced: the job has a job-level if:"
for cond in "false" "always()" "github.event_name != 'pull_request' || github.event.pull_request.draft" \
    "github.event_name != 'pull_request' || !github.event.pull_request.draft" \
    "\${{ github.event_name != 'pull_request' }} && false"; do
    macos_only "$T/mo-other.yml" "$cond" macos-latest
    expect "any other condition on a macOS-only sliced job fails [$cond]" 1 "$T/mo-other.yml" \
        "job sliced: the job has a job-level if:"
done
# The old defects still fail in the new shape.
macos_only "$T/mo-gap.yml" "$PUSH_ONLY_IF" macos-latest
sed 's/slice: \[1, 2, 3, 4\]/slice: [1, 2, 4]/' "$T/mo-gap.yml" > "$T/mo-gap2.yml"
expect "a macOS-only sliced job with a slice missing fails" 1 "$T/mo-gap2.yml" "job sliced: matrix.slice is [1,2,4]"
sed 's/fail-fast: false/fail-fast: true/' "$T/mo-gap.yml" > "$T/mo-ff.yml"
expect "a macOS-only sliced job with fail-fast true fails" 1 "$T/mo-ff.yml" "job sliced: strategy.fail-fast is true"
{
    cat "$T/mo-gap.yml"
    printf '    continue-on-error: true\n'
} > "$T/mo-coe.yml"
expect "a macOS-only sliced job with continue-on-error fails" 1 "$T/mo-coe.yml" \
    "job sliced: the job has a job-level continue-on-error:"

{
    printf 'name: fixture\non: pull_request\njobs:\n  sliced:\n    strategy:\n%s\n    runs-on: ubuntu-latest\n' "$GOOD_STRATEGY"
    printf '    steps:\n      - run: bash run-tests.sh\n        env:\n          SUITE_SLICE: ${{ matrix.slice }}/4\n'
} > "$T/step-env.yml"
expect "SUITE_SLICE set in a step's env fails" 1 "$T/step-env.yml" "job sliced:"

workflow "$T/nslice-ok.yml" '      fail-fast: false
      matrix:
        slice: [1, 2]
        os: [ubuntu-latest, macos-latest]' '      SUITE_SLICE: ${{ matrix.slice }}/2' 'bash run-tests.sh'
expect "a slice matrix crossed with os passes" 0 "$T/nslice-ok.yml"

# --- the skill gate: skill-gate waits on every slice ---------------------------

# gate_workflow <file> <skill-gate's extra job lines> [<skill-gate-suites' extra job lines>]:
# a well-formed skill-gate-suites job and a skill-gate job carrying the lines.
gate_workflow() {
    {
        printf 'name: fixture\non: pull_request\njobs:\n  skill-gate-suites:\n'
        [ -z "${3-}" ] || printf '%s\n' "$3"
        printf '    strategy:\n%s\n    runs-on: ubuntu-latest\n    env:\n%s\n' "$GOOD_STRATEGY" "$GOOD_ENV"
        printf '    steps:\n      - run: bash scripts/skill-gate.sh\n'
        printf '  skill-gate:\n'
        [ -z "$2" ] || printf '%s\n' "$2"
        printf '    runs-on: ubuntu-latest\n    steps:\n      - run: bash scripts/skill-gate.sh\n'
    } > "$1"
}

gate_workflow "$T/gate-good.yml" '    needs: skill-gate-suites'
expect "skill-gate with needs: skill-gate-suites passes" 0 "$T/gate-good.yml"

gate_workflow "$T/gate-list.yml" '    needs: [other, skill-gate-suites]'
expect "skill-gate-suites in a needs: list passes" 0 "$T/gate-list.yml"

gate_workflow "$T/gate-noneeds.yml" ''
expect "skill-gate without needs: fails" 1 "$T/gate-noneeds.yml" "job skill-gate: needs: does not list skill-gate-suites"

gate_workflow "$T/gate-otherneeds.yml" '    needs: [other]'
expect "skill-gate whose needs: lacks skill-gate-suites fails" 1 "$T/gate-otherneeds.yml" \
    "job skill-gate: needs: does not list skill-gate-suites"

for key in "if: always()" "continue-on-error: true"; do
    gate_workflow "$T/gate-key.yml" "    needs: skill-gate-suites
    $key"
    expect "skill-gate with a job-level ${key%%:*}: fails" 1 "$T/gate-key.yml" \
        "job skill-gate: the job has a job-level ${key%%:*}:"
    gate_workflow "$T/gate-key.yml" '    needs: skill-gate-suites' "    $key"
    expect "skill-gate-suites with a job-level ${key%%:*}: fails" 1 "$T/gate-key.yml" \
        "job skill-gate-suites: the job has a job-level ${key%%:*}:"
done

# The condition a macOS-only sliced job may carry is not the skill gate's to
# take: skill-gate reads a skipped slice job as not passed only because
# nothing skips one.
gate_workflow "$T/gate-macos-if.yml" '    needs: skill-gate-suites' "    if: $PUSH_ONLY_IF"
sed 's/runs-on: ubuntu-latest/runs-on: macos-latest/' "$T/gate-macos-if.yml" > "$T/gate-macos-if2.yml"
expect "skill-gate-suites on macOS with the push-only condition still fails" 1 "$T/gate-macos-if2.yml" \
    "job skill-gate-suites: the job has a job-level if:"

printf 'not: [valid\n' > "$T/broken.yml"
expect "an unreadable workflow exits 2" 2 "$T/broken.yml"

# --- the default run: this repository, and a tree missing a required job ----

out=$(bash "$CHECK" 2>&1)
st=$?
if [ "$st" -eq 0 ]; then pass "this repository's workflows pass"; else fail "this repository's workflows: exit $st: $out"; fi

mkdir -p "$T/tree/.github/workflows"
workflow "$T/tree/.github/workflows/check-coordinate-scripts.yml" "" "" 'bash run-tests.sh --engine'
out=$(CHECK_SUITE_SLICES_ROOT="$T/tree" bash "$CHECK" 2>&1)
st=$?
if [ "$st" -eq 1 ] && grep -qF "check-coordinate-scripts.yml: job test-coordinate-scripts: missing or not sliced" <<< "$out"; then
    pass "a required sliced job that is gone fails and is named"
else
    fail "missing required job: exit $st: $out"
fi


# The macOS floor's coordinate slices, as this repository's own workflow has
# them: a slice taken out of the matrix fails, and so does the job unsliced.
FLOOR_YML="$HERE/../.github/workflows/macos-floor.yml"
sed 's/slice: \[1, 2, 3, 4\]/slice: [1, 2, 4]/' "$FLOOR_YML" > "$T/macos-floor.yml"
expect "macos-floor.yml with a coordinate slice missing fails" 1 "$T/macos-floor.yml" \
    "macos-floor.yml: job coordinate: matrix.slice is [1,2,4]"
sed '/^      SUITE_SLICE/d' "$FLOOR_YML" > "$T/tree/.github/workflows/macos-floor.yml"
out=$(CHECK_SUITE_SLICES_ROOT="$T/tree" bash "$CHECK" 2>&1)
if grep -qF "macos-floor.yml: job coordinate: missing or not sliced" <<< "$out"; then
    pass "macos-floor.yml's coordinate job with no SUITE_SLICE fails and is named"
else
    fail "macos-floor.yml unsliced: $out"
fi

echo
echo "check-suite-slices_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
