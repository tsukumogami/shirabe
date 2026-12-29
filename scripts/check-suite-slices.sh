#!/usr/bin/env bash
#
# check-suite-slices.sh - fail a sliced CI job whose slices don't all run
#
# A long suite list runs as a matrix of slices: the job sets SUITE_SLICE from
# its matrix, and the list's runner keeps only that slice through
# scripts/lib/suite-slice.sh. The selector partitions any list exactly, so
# every suite runs as long as every slice runs. This check holds the workflow
# side of that. For every job that sets SUITE_SLICE, in any workflow:
#
#   - SUITE_SLICE is set in the job's own `env:`, to exactly
#     `${{ matrix.slice }}/<n>` with 1 <= n <= 16, and in no step's `env:`;
#   - the job's `strategy.matrix.slice` is exactly the integers [1, ..., n],
#     so no slice is missing, repeated or out of range, and its matrix has no
#     `exclude:` and no `include:` entry naming `slice`, either of which can
#     drop or add a slice the list doesn't show;
#   - its `strategy.fail-fast` is the boolean false, so one failing slice
#     doesn't cancel the others before they report;
#   - the job has no job-level `if:` and no `continue-on-error`, so no slice
#     is skipped or passes having failed. One `if:` is allowed: a job that
#     runs on macOS alone (`runs-on: macos-latest`, no `os` in its matrix),
#     its suites' Linux run being elsewhere, may carry one of the conditions
#     scripts/check-macos-floor-legs.sh gives such a job: the one that skips
#     it on draft pull requests, or the one that skips it on every pull
#     request run. Each holds for every slice alike, so the slices all run
#     or all skip, and a skipped job is never read as a passed one: these are not
#     the skill gate's jobs, which take no `if:` at all (below);
#   - no `run:` body in the job holds `${{ matrix`: matrix values reach a
#     step through `env:` only.
#
# And every job in REQUIRED below exists and is sliced, so deleting a sliced
# job, or dropping its SUITE_SLICE, fails here rather than quietly shrinking
# what CI runs.
#
# The skill gate splits into two parts that run beside each other, the script
# suites in slices (skill-gate-suites) and everything else (skill-gate-checks),
# and skill-gate, the verification map's job of record, which closes them and
# checks nothing itself. skill-gate's success has to mean every slice and every
# checks leg passed, so in any workflow with a job named skill-gate:
#
#   - the workflow has both parts, and skill-gate lists both in its `needs:`,
#     so GitHub leaves it skipped when either failed, was cancelled or didn't
#     run, which the verification route reads as not passed;
#   - none of the three, nor a skill-changes job they need, has a job-level
#     `if:` or `continue-on-error`, either of which could run skill-gate after
#     a failed part, or count a failed one as passed;
#   - each job runs exactly its own part: its job `env:` sets SKILL_GATE_PART
#     to suites, checks or result, and nothing else in the job names that
#     variable, so no step can run another part, or none;
#   - each job runs the gate, in one step per platform: `bash
#     scripts/skill-gate.sh` on Linux and, in the two parts, the floor call on
#     macOS, each under that platform's `runner.os` condition alone and with
#     no key beside name, if, run and timeout-minutes, so none can be skipped
#     on its platform, carry `continue-on-error`, or run something else. Every
#     leg of the two parts runs on its own `matrix.os`;
#   - the three take their `matrix.os` from the same line, and the checks
#     part's and skill-gate's matrix has no other key, so no leg is dropped
#     from a part while skill-gate still reports under its platform's name;
#   - the workflow and those jobs set no `defaults:`, whose shell could swallow
#     the gate step's failure, and no step of theirs has `continue-on-error`;
#   - their checkouts take `fetch-depth`, `fetch-tags` and `persist-credentials`
#     and no other key: at another `ref`, HEAD^1 isn't the base, and the parts
#     would look at part of the change;
#   - in the three, at most one step names SKILL_GATE_BASE, and only the job's
#     `env:` names SUITE_SLICE, so no step can swap the base or the slice;
#   - no job goes by a `name:` that says skill-gate, and none of the three has
#     a `name:`, so only skill-gate reports under skill-gate's name.
#
# check-skill-gate.yml has a job skill-gate at all: without it, none of the
# above would be asked. These rules are for edits made by mistake. They don't
# look at what the jobs' other steps do to the shell, PATH or the working tree,
# or at what skill-changes' script does with a failed git diff. That each part
# writes the right base is scripts/eval-workflows_test.sh's to hold.
#
# Every workflow is read with its YAML aliases expanded, and one with a `<<`
# merge key fails, so neither can hide a key from these rules.
#
# Usage:
#   scripts/check-suite-slices.sh              every workflow, plus REQUIRED
#   scripts/check-suite-slices.sh FILE...      these workflows only
#
# CHECK_SUITE_SLICES_ROOT points the default run at another tree; it is for
# tests.
#
# Requires mikefarah yq v4.
#
# Exit codes:
#   0  every sliced job is well formed and every required job is there
#   1  a violation, each printed with its workflow and job
#   2  a workflow could not be read, or yq is missing
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

# The sliced jobs that must exist: one `<workflow file name> <job>` pair per
# line, one line per job.
REQUIRED='
check-coordinate-scripts.yml test-coordinate-scripts
check-koto-entry-floor.yml entry-floor
check-rule-registry.yml test-rule-registry
check-skill-gate.yml skill-gate-suites
check-work-on-scripts.yml test-work-on-scripts
macos-floor.yml coordinate
macos-floor.yml work-on
'

ROOT=${CHECK_SUITE_SLICES_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}

command -v yq >/dev/null 2>&1 || { echo "check-suite-slices: yq (mikefarah v4) is required" >&2; exit 2; }

DEFAULT=0
if [ "$#" -eq 0 ]; then
    DEFAULT=1
    for f in "$ROOT"/.github/workflows/*.yml "$ROOT"/.github/workflows/*.yaml; do
        [ -e "$f" ] && set -- "$@" "$f"
    done
fi

rc=0
violation() {
    echo "check-suite-slices: $1: job $2: $3"
    rc=1
}

# The job-level conditions a sliced job may carry, and only when it runs on
# macOS alone (see the header). They are scripts/check-macos-floor-legs.sh's
# READY_PR_IF and PUSH_ONLY_IF, and scripts/check-macos-floor-setup.sh holds
# them too; a change to either belongs in all three files.
READY_PR_IF="github.event_name != 'pull_request' || github.event.pull_request.draft == false"
PUSH_ONLY_IF="github.event_name != 'pull_request'"

# macos_only_if <file> <job>: the job's `if:` is one of those conditions, its
# runner is macos-latest, and its matrix names no `os`.
macos_only_if() {
    local f=$1 j=$2 cond
    cond=$(J=$j yq -r '.jobs[strenv(J)].if' "$f")
    [ "$cond" = "$READY_PR_IF" ] || [ "$cond" = "$PUSH_ONLY_IF" ] || return 1
    [ "$(J=$j yq -r '.jobs[strenv(J)]."runs-on"' "$f")" = macos-latest ] || return 1
    [ "$(J=$j yq -r '.jobs[strenv(J)].strategy.matrix // {} | has("os")' "$f")" = false ] || return 1
    return 0
}

# check_job <file> <name> <job>
check_job() {
    local f=$1 name=$2 j=$3 val n want got tag runs
    val=$(J=$j yq -r '.jobs[strenv(J)].env.SUITE_SLICE // ""' "$f")
    case "$val" in
        '${{ matrix.slice }}/'[1-9]|'${{ matrix.slice }}/'1[0-6]) n=${val##*/} ;;
        *) violation "$name" "$j" "SUITE_SLICE is '$val', not \${{ matrix.slice }}/<n> with 1 <= n <= 16"; return ;;
    esac
    want=$(awk -v n="$n" 'BEGIN { s = "["; for (i = 1; i <= n; i++) s = s (i > 1 ? "," : "") i; print s "]" }')
    got=$(J=$j yq -o=json -I=0 '.jobs[strenv(J)].strategy.matrix.slice // null' "$f")
    if [ "$got" != "$want" ]; then
        violation "$name" "$j" "matrix.slice is $got, not $want for SUITE_SLICE .../$n"
    fi
    if [ "$(J=$j yq -r '.jobs[strenv(J)].strategy.matrix | has("exclude")' "$f")" = true ]; then
        violation "$name" "$j" "the matrix has an exclude:, which can drop a slice"
    fi
    if [ "$(J=$j yq -r '[.jobs[strenv(J)].strategy.matrix.include[]? | select(has("slice"))] | length' "$f")" != 0 ]; then
        violation "$name" "$j" "a matrix include: entry names slice"
    fi
    for key in if continue-on-error; do
        if [ "$(J=$j K=$key yq -r '.jobs[strenv(J)] | has(strenv(K))' "$f")" = true ]; then
            [ "$key" = if ] && macos_only_if "$f" "$j" && continue
            violation "$name" "$j" "the job has a job-level $key:, which can skip a slice or pass a failed one"
        fi
    done
    tag=$(J=$j yq -r '.jobs[strenv(J)].strategy."fail-fast" | tag' "$f")
    got=$(J=$j yq -r '.jobs[strenv(J)].strategy."fail-fast"' "$f")
    if [ "$tag" != '!!bool' ] || [ "$got" != false ]; then
        violation "$name" "$j" "strategy.fail-fast is $got, not false"
    fi
    if [ "$(J=$j yq -r '[.jobs[strenv(J)].steps[]? | select((.env // {}) | has("SUITE_SLICE"))] | length' "$f")" != 0 ]; then
        violation "$name" "$j" "a step sets SUITE_SLICE; set it in the job's env only"
    fi
    runs=$(J=$j yq -r '.jobs[strenv(J)].steps[]?.run // ""' "$f")
    if grep -q '\${{ *matrix' <<< "$runs"; then
        violation "$name" "$j" "a run: body holds \${{ matrix ...}}; pass matrix values through env:"
    fi
}

# The two run strings of the skill gate, one per platform.
GATE_LINUX_RUN='bash scripts/skill-gate.sh'
GATE_MACOS_RUN='scripts/check-bash-floor.sh --backend system skill-gate'

# gate_step <file> <name> <job> <Linux|macOS> <run string>: the job has one step
# with that run string, under that platform's condition and with no other key
# that could change what it runs or how its failure counts.
gate_step() {
    local f=$1 name=$2 j=$3 os=$4 run=$5 n keys cond
    n=$(J=$j R=$run yq -r '[.jobs[strenv(J)].steps[]? | select(.run == strenv(R))] | length' "$f")
    if [ "$n" != 1 ]; then
        violation "$name" "$j" "$n steps run exactly '$run', not one"
        return
    fi
    cond=$(J=$j R=$run yq -r '.jobs[strenv(J)].steps[] | select(.run == strenv(R)) | .if // ""' "$f")
    if [ "$cond" != "runner.os == '$os'" ]; then
        violation "$name" "$j" "the step running '$run' has if: '$cond', not runner.os == '$os'"
    fi
    keys=$(J=$j R=$run yq -r '.jobs[strenv(J)].steps[] | select(.run == strenv(R)) | keys | .[]' "$f" \
        | grep -vxE 'name|if|run|timeout-minutes' | tr '\n' ' ')
    if [ -n "$keys" ]; then
        violation "$name" "$j" "the step running '$run' has ${keys% }:, which can change what it runs or pass a failure"
    fi
}

# gate_steps_clean <file> <name> <job>: nothing around the gate step can change
# what it looks at or pass its failure (see the header).
gate_steps_clean() {
    local f=$1 name=$2 j=$3 got
    if [ "$(J=$j yq -r '(.jobs[strenv(J)] // {}) | has("defaults")' "$f")" = true ]; then
        violation "$name" "$j" "the job sets defaults:, whose shell can pass a failed step"
    fi
    if [ "$(J=$j yq -r '[.jobs[strenv(J)].steps[]? | select(has("continue-on-error"))] | length' "$f")" != 0 ]; then
        violation "$name" "$j" "a step has continue-on-error:, which can pass a failure the gate rests on"
    fi
    got=$(J=$j yq -r '.jobs[strenv(J)].steps[]? | select((.uses // "") | test("^actions/checkout@")) | .with // {} | keys | .[]' "$f" \
        | grep -vxE 'fetch-depth|fetch-tags|persist-credentials' | tr '\n' ' ')
    if [ -n "$got" ]; then
        violation "$name" "$j" "the checkout sets ${got% }:; it may set only fetch-depth:, fetch-tags: and persist-credentials:, so the job looks at the change against its base"
    fi
    [ "$j" != skill-changes ] || return 0
    if [ "$(J=$j yq -r '(.jobs[strenv(J)] // {}) | has("name")' "$f")" = true ]; then
        violation "$name" "$j" "the job has a name:, so it doesn't report under its own"
    fi
    if [ "$(J=$j yq -o=json -I=0 '.jobs[strenv(J)].steps[]?' "$f" | grep -c SKILL_GATE_BASE)" -gt 1 ] \
        || J=$j yq -o=json '.jobs[strenv(J)].env // {}' "$f" | grep -q SKILL_GATE_BASE; then
        violation "$name" "$j" "more than one step, or the job's env, names SKILL_GATE_BASE; one step picks the base"
    fi
    if J=$j yq -o=json '(.jobs[strenv(J)] // {}) | del(.env.SUITE_SLICE)' "$f" | grep -q SUITE_SLICE; then
        violation "$name" "$j" "something beside the job's env names SUITE_SLICE; set the slice there only"
    fi
}

# check_skill_gate <file> <name>: the skill gate's shape (see the header),
# when the workflow has a job named skill-gate.
check_skill_gate() {
    local f=$1 name=$2 j key part got os
    [ "$(yq -r '.jobs // {} | has("skill-gate")' "$f")" = true ] || return 0
    for j in skill-gate-suites skill-gate-checks; do
        if [ "$(J=$j yq -r '[.jobs."skill-gate".needs] | flatten | any_c(. == strenv(J))' "$f")" != true ]; then
            violation "$name" skill-gate "needs: does not list $j, so skill-gate can pass with that part failed or unrun"
        fi
        if [ "$(J=$j yq -r '.jobs | has(strenv(J))' "$f")" != true ]; then
            violation "$name" "$j" "missing, so skill-gate has no such part to wait for"
        fi
    done
    if [ "$(yq -r 'has("defaults")' "$f")" = true ]; then
        violation "$name" skill-gate "the workflow sets defaults:, whose shell can pass a failed step"
    fi
    for j in $(yq -r '.jobs | to_entries | .[] | select((.value.name // "") | test("skill-gate")) | .key' "$f"); do
        violation "$name" "$j" "its name: says skill-gate, so it can be read as that job"
    done
    for j in skill-changes skill-gate-suites skill-gate-checks skill-gate; do
        gate_steps_clean "$f" "$name" "$j"
        for key in if continue-on-error; do
            if [ "$(J=$j K=$key yq -r '(.jobs[strenv(J)] // {}) | has(strenv(K))' "$f")" = true ]; then
                violation "$name" "$j" "the job has a job-level $key:, which can run skill-gate after a failed part or pass a failed one"
            fi
        done
    done
    os=$(yq -r '.jobs."skill-gate".strategy.matrix.os // "none" | @json' "$f")
    for part in suites checks result; do
        case "$part" in
            result) j=skill-gate ;;
            *) j=skill-gate-$part ;;
        esac
        [ "$(J=$j yq -r '.jobs | has(strenv(J))' "$f")" = true ] || continue
        got=$(J=$j yq -r '.jobs[strenv(J)].env.SKILL_GATE_PART // ""' "$f")
        if [ "$got" != "$part" ]; then
            violation "$name" "$j" "SKILL_GATE_PART is '$got' in the job's env, not $part, so the job doesn't run its own part"
        fi
        if J=$j yq -o=json '.jobs[strenv(J)] | del(.env.SKILL_GATE_PART)' "$f" | grep -q SKILL_GATE_PART; then
            violation "$name" "$j" "something beside the job's env names SKILL_GATE_PART; set the part there only"
        fi
        gate_step "$f" "$name" "$j" Linux "$GATE_LINUX_RUN"
        if [ "$part" != result ]; then
            gate_step "$f" "$name" "$j" macOS "$GATE_MACOS_RUN"
            got=$(J=$j yq -r '.jobs[strenv(J)]."runs-on"' "$f")
            [ "$got" = '${{ matrix.os }}' ] \
                || violation "$name" "$j" "runs-on is '$got', not \${{ matrix.os }}, so a leg can miss its platform"
        fi
        got=$(J=$j yq -r '.jobs[strenv(J)].strategy.matrix.os // "none" | @json' "$f")
        [ "$got" = "$os" ] || violation "$name" "$j" "matrix.os differs from skill-gate's, so skill-gate can report a platform the part didn't run on"
        if [ "$part" != suites ]; then
            got=$(J=$j yq -r '.jobs[strenv(J)].strategy.matrix // {} | keys | .[]' "$f" | grep -vx os | tr '\n' ' ')
            [ -z "$got" ] || violation "$name" "$j" "the matrix has ${got% }: beside os, which can drop or add a leg"
        fi
    done
}

TMP=$(mktemp -d "${TMPDIR:-/tmp}/check-suite-slices.XXXXXX") || { echo "check-suite-slices: no temporary directory" >&2; exit 2; }
trap 'rm -rf "$TMP"' EXIT

SLICED=""
GATE_SEEN=0
for src in "$@"; do
    name=$(basename "$src")
    f="$TMP/workflow.yml"
    if ! yq 'explode(.)' "$src" >"$f" 2>/dev/null \
        || ! jobs=$(yq -r '.jobs // {} | keys | .[]' "$f" 2>/dev/null); then
        echo "check-suite-slices: cannot read $src" >&2
        exit 2
    fi
    if grep -qE '(^[[:space:]]*(- )*|[{,][[:space:]]*)["'"'"']?<<["'"'"']?[[:space:]]*:' "$src"; then
        violation "$name" "any" "the workflow has a << merge key, which can hide a key from this check"
    fi
    [ "$name" != check-skill-gate.yml ] || ! grep -qx skill-gate <<< "$jobs" || GATE_SEEN=1
    for j in $jobs; do
        sets=$(J=$j yq -r '(.jobs[strenv(J)].env // {} | has("SUITE_SLICE")) or ([.jobs[strenv(J)].steps[]? | select((.env // {}) | has("SUITE_SLICE"))] | length > 0)' "$f")
        [ "$sets" = true ] || continue
        SLICED="$SLICED$name $j
"
        check_job "$f" "$name" "$j"
    done
    check_skill_gate "$f" "$name"
done

if [ "$DEFAULT" = 1 ]; then
    [ "$GATE_SEEN" = 1 ] || violation check-skill-gate.yml skill-gate "missing, so no job stands for the whole gate"
    missing=$(printf '%s\n' "$REQUIRED" | while read -r wf job; do
        [ -n "$wf" ] || continue
        grep -qxF "$wf $job" <<< "$SLICED" \
            || echo "check-suite-slices: $wf: job $job: missing or not sliced (no SUITE_SLICE)"
    done)
    if [ -n "$missing" ]; then
        printf '%s\n' "$missing"
        rc=1
    fi
fi

exit "$rc"
