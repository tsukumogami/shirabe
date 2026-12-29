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

# --- the skill gate: skill-gate waits on both parts ------------------------------

# A well-formed gate: the two parts, each with its part, its matrix and one gate
# step per platform, and the closing job. Each case below is this file with one
# thing changed, so a refusal can only come from that change.
GATE="$T/gate-good.yml"
cat > "$GATE" <<'YML'
name: fixture
on: pull_request
jobs:
  skill-changes:
    runs-on: ubuntu-latest
    steps:
      - run: echo changes
  skill-gate-suites:
    needs: skill-changes
    strategy:
      fail-fast: false
      matrix:
        os: [ubuntu-latest, macos-latest]
        slice: [1, 2, 3, 4]
    env:
      SUITE_SLICE: ${{ matrix.slice }}/4
      SKILL_GATE_PART: suites
    runs-on: ${{ matrix.os }}
    steps: &parts
      - name: Run the gate (Linux)
        if: runner.os == 'Linux'
        run: bash scripts/skill-gate.sh
      - name: Run the gate (macOS)
        if: runner.os == 'macOS'
        run: scripts/check-bash-floor.sh --backend system skill-gate
  skill-gate-checks:
    needs: skill-changes
    strategy:
      matrix:
        os: [ubuntu-latest, macos-latest]
    env:
      SKILL_GATE_PART: checks
    runs-on: ${{ matrix.os }}
    steps: *parts
  skill-gate:
    needs: [skill-changes, skill-gate-suites, skill-gate-checks]
    strategy:
      matrix:
        os: [ubuntu-latest, macos-latest]
    env:
      SKILL_GATE_PART: result
    runs-on: ubuntu-latest
    steps:
      - name: Say what passed
        if: runner.os == 'Linux'
        run: bash scripts/skill-gate.sh
YML
yq -i 'explode(.)' "$GATE" || fail "the well-formed gate could not be written"
expect "skill-gate closing both parts passes" 0 "$GATE"

# gate_case <label> <yq expression> <text the output must name>: the well-formed
# gate with the expression applied fails, naming the text.
gate_case() {
    cp "$GATE" "$T/gate-case.yml"
    if ! yq -i "$2" "$T/gate-case.yml" || cmp -s "$GATE" "$T/gate-case.yml"; then
        fail "$1: the expression changed nothing"
        return
    fi
    expect "$1" 1 "$T/gate-case.yml" "$3"
}

gate_case "skill-gate without needs: fails" 'del(.jobs."skill-gate".needs)' \
    "job skill-gate: needs: does not list skill-gate-suites"
gate_case "skill-gate that needs only the suites fails" '.jobs."skill-gate".needs = "skill-gate-suites"' \
    "job skill-gate: needs: does not list skill-gate-checks"
gate_case "skill-gate that needs only the checks fails" '.jobs."skill-gate".needs = ["skill-changes", "skill-gate-checks"]' \
    "job skill-gate: needs: does not list skill-gate-suites"
for part in skill-gate-suites skill-gate-checks; do
    gate_case "a workflow without $part fails" "del(.jobs.\"$part\")" "job $part: missing"
done

for job in skill-changes skill-gate-suites skill-gate-checks skill-gate; do
    gate_case "$job with a job-level if: fails" ".jobs.\"$job\".if = \"always()\"" \
        "job $job: the job has a job-level if:"
    gate_case "$job with a job-level continue-on-error: fails" ".jobs.\"$job\".\"continue-on-error\" = true" \
        "job $job: the job has a job-level continue-on-error:"
done

# The condition a macOS-only sliced job may carry is not the skill gate's to
# take: skill-gate reads a skipped slice job as not passed only because
# nothing skips one.
gate_case "skill-gate-suites on macOS with the push-only condition still fails" \
    ".jobs.\"skill-gate-suites\" |= (.if = \"$PUSH_ONLY_IF\" | .\"runs-on\" = \"macos-latest\" | del(.strategy.matrix.os))" \
    "job skill-gate-suites: the job has a job-level if:"

# Each job runs its own part and no other.
for case in skill-gate-suites:checks skill-gate-checks:result skill-gate-checks:suites skill-gate:checks; do
    job=${case%%:*}
    gate_case "$job running the ${case##*:} part fails" ".jobs.\"$job\".env.SKILL_GATE_PART = \"${case##*:}\"" \
        "job $job: SKILL_GATE_PART is '${case##*:}'"
done
for job in skill-gate-suites skill-gate-checks skill-gate; do
    gate_case "$job with no part fails" "del(.jobs.\"$job\".env.SKILL_GATE_PART)" \
        "job $job: SKILL_GATE_PART is ''"
    gate_case "$job whose gate step sets another part fails" ".jobs.\"$job\".steps[0].env.SKILL_GATE_PART = \"result\"" \
        "job $job: something beside the job's env names SKILL_GATE_PART"
    gate_case "$job with a step that writes the part to the environment fails" \
        ".jobs.\"$job\".steps |= [{\"run\": \"echo SKILL_GATE_PART=result >> \\\"\$GITHUB_ENV\\\"\"}] + ." \
        "job $job: something beside the job's env names SKILL_GATE_PART"
    gate_case "$job without its gate step fails" "del(.jobs.\"$job\".steps[0])" \
        "job $job: 0 steps run exactly 'bash scripts/skill-gate.sh'"
    gate_case "$job whose gate step swallows a failure fails" ".jobs.\"$job\".steps[0].run += \" || true\"" \
        "job $job: 0 steps run exactly 'bash scripts/skill-gate.sh'"
    gate_case "$job whose gate step is off fails" ".jobs.\"$job\".steps[0].if = \"false\"" \
        "job $job: the step running 'bash scripts/skill-gate.sh' has if: 'false'"
    gate_case "$job whose gate step has continue-on-error: fails" ".jobs.\"$job\".steps[0].\"continue-on-error\" = true" \
        "job $job: the step running 'bash scripts/skill-gate.sh' has continue-on-error:"
done
for job in skill-gate-suites skill-gate-checks; do
    gate_case "$job without its macOS gate step fails" "del(.jobs.\"$job\".steps[1])" \
        "job $job: 0 steps run exactly 'scripts/check-bash-floor.sh --backend system skill-gate'"
    gate_case "$job whose macOS gate step has continue-on-error: fails" ".jobs.\"$job\".steps[1].\"continue-on-error\" = true" \
        "job $job: the step running 'scripts/check-bash-floor.sh --backend system skill-gate' has continue-on-error:"
    gate_case "$job with every leg on Linux fails" ".jobs.\"$job\".\"runs-on\" = \"ubuntu-latest\"" \
        "job $job: runs-on is 'ubuntu-latest'"
    gate_case "$job on fewer platforms than skill-gate fails" ".jobs.\"$job\".strategy.matrix.os = [\"ubuntu-latest\"]" \
        "job $job: matrix.os differs from skill-gate's"
done
gate_case "skill-gate-checks with an exclude: in its matrix fails" \
    '.jobs."skill-gate-checks".strategy.matrix.exclude = [{"os": "macos-latest"}]' \
    "job skill-gate-checks: the matrix has exclude: beside os"

# Around the gate step: nothing changes what it looks at or passes its failure.
gate_case "a workflow-level defaults: fails" '.defaults.run.shell = "bash {0} || true"' \
    "job skill-gate: the workflow sets defaults:"
gate_case "another job named like skill-gate fails" \
    '.jobs.other = {"name": "skill-gate (ubuntu-latest)", "runs-on": "ubuntu-latest", "steps": [{"run": "true"}]}' \
    "job other: its name: says skill-gate"
for job in skill-changes skill-gate-suites skill-gate-checks skill-gate; do
    gate_case "$job with defaults: fails" ".jobs.\"$job\".defaults.run.shell = \"bash {0} || true\"" \
        "job $job: the job sets defaults:"
    gate_case "$job with a step that has continue-on-error: fails" \
        ".jobs.\"$job\".steps += [{\"run\": \"true\", \"continue-on-error\": true}]" \
        "job $job: a step has continue-on-error:"
    gate_case "$job that checks out another ref fails" \
        ".jobs.\"$job\".steps += [{\"uses\": \"actions/checkout@v4\", \"with\": {\"fetch-depth\": 0, \"ref\": \"\${{ github.event.pull_request.head.sha }}\"}}]" \
        "job $job: the checkout sets ref:"
done
for job in skill-gate-suites skill-gate-checks skill-gate; do
    gate_case "$job with a name: fails" ".jobs.\"$job\".name = \"the gate\"" "job $job: the job has a name:"
    gate_case "$job with a second step that sets the base fails" \
        ".jobs.\"$job\".steps += [{\"run\": \"echo SKILL_GATE_BASE=a >> \\\"\$GITHUB_ENV\\\"\"}, {\"run\": \"echo SKILL_GATE_BASE=b >> \\\"\$GITHUB_ENV\\\"\"}]" \
        "job $job: more than one step, or the job's env, names SKILL_GATE_BASE"
    gate_case "$job with a base in its env fails" ".jobs.\"$job\".env.SKILL_GATE_BASE = \"HEAD\"" \
        "job $job: more than one step, or the job's env, names SKILL_GATE_BASE"
    gate_case "$job with a step that sets the slice fails" \
        ".jobs.\"$job\".steps += [{\"run\": \"echo SUITE_SLICE=1/8 >> \\\"\$GITHUB_ENV\\\"\"}]" \
        "job $job: something beside the job's env names SUITE_SLICE"
done

# A key behind a YAML alias is found as one written out.
{
    printf 'name: fixture\non: pull_request\njobs:\n  plain:\n    strategy:\n      matrix: &m\n        slice: [1, 2, 3, 4]\n        exclude:\n          - slice: 3\n'
    printf '    runs-on: ubuntu-latest\n    steps:\n      - run: echo plain\n  sliced:\n    strategy:\n      fail-fast: false\n      matrix: *m\n'
    printf '    runs-on: ubuntu-latest\n    env:\n%s\n    steps:\n      - run: bash run-tests.sh\n' "$GOOD_ENV"
} > "$T/alias.yml"
expect "an exclude: behind an alias fails" 1 "$T/alias.yml" "job sliced: the matrix has an exclude:"

awk '{ print } /^  skill-gate:$/ { print "    <<: {if: always()}" }' "$GATE" > "$T/merge.yml"
expect "a merge key fails" 1 "$T/merge.yml" "the workflow has a << merge key"
awk '{ print } END { print "  inline: {<<: {if: always()}, runs-on: ubuntu-latest}" }' "$GATE" > "$T/merge-inline.yml"
expect "an inline merge key fails" 1 "$T/merge-inline.yml" "the workflow has a << merge key"

# Not every checkout key moves the tree.
yq '.jobs."skill-gate-checks".steps += [{"uses": "actions/checkout@v4", "with": {"fetch-depth": 0, "persist-credentials": false}}]' \
    "$GATE" > "$T/credentials.yml"
expect "a checkout that keeps no credentials passes" 0 "$T/credentials.yml"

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

if grep -qF "check-skill-gate.yml: job skill-gate: missing" <<< "$out"; then
    pass "a tree with no skill-gate job fails and names it"
else
    fail "a tree with no skill-gate job: $out"
fi

# The macOS floor's coordinate and work-on slices, as this repository's own
# workflow has them: a slice taken out of a matrix fails, and so does a job
# unsliced.
FLOOR_YML="$HERE/../.github/workflows/macos-floor.yml"
sed 's/slice: \[1, 2, 3, 4\]/slice: [1, 2, 4]/' "$FLOOR_YML" > "$T/macos-floor.yml"
expect "macos-floor.yml with a coordinate slice missing fails" 1 "$T/macos-floor.yml" \
    "macos-floor.yml: job coordinate: matrix.slice is [1,2,4]"
sed 's/slice: \[1, 2, 3, 4, 5\]/slice: [1, 2, 4, 5]/' "$FLOOR_YML" > "$T/macos-floor.yml"
expect "macos-floor.yml with a work-on slice missing fails" 1 "$T/macos-floor.yml" \
    "macos-floor.yml: job work-on: matrix.slice is [1,2,4,5]"
sed '/^      SUITE_SLICE/d' "$FLOOR_YML" > "$T/tree/.github/workflows/macos-floor.yml"
out=$(CHECK_SUITE_SLICES_ROOT="$T/tree" bash "$CHECK" 2>&1)
if grep -qF "macos-floor.yml: job coordinate: missing or not sliced" <<< "$out"; then
    pass "macos-floor.yml's coordinate job with no SUITE_SLICE fails and is named"
else
    fail "macos-floor.yml unsliced: $out"
fi
if grep -qF "macos-floor.yml: job work-on: missing or not sliced" <<< "$out"; then
    pass "macos-floor.yml's work-on job with no SUITE_SLICE fails and is named"
else
    fail "macos-floor.yml's work-on job unsliced: $out"
fi

echo
echo "check-suite-slices_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
