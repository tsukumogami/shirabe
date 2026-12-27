#!/usr/bin/env bash
# eval-workflows_test.sh -- the workflows that run eval cases keep the
# properties Security Considerations in
# docs/designs/current/DESIGN-skill-regression-detection.md gives them.
#
# The two gates that run a pull request's eval checks, ci-static.yml (whose
# static-checks job runs the entries of scripts/ci/static-checks.list) and
# check-skill-gate.yml, must:
#   - trigger on pull_request and never on pull_request_target, so a fork's
#     pull request runs with the fork's read-only token;
#   - declare `permissions: contents: read` at the workflow level, to which
#     they may add only `statuses: read` and `checks: read` (read to find the
#     local sign-offs on a pull request's head commit) and `issues: read`
#     (read for the state of the issue a disabled case names), and no job may carry
#     permissions outside that set: no write scope and no other scope;
#   - name no repository secret (`secrets` on a line outside a comment);
#   - run every job on GitHub-hosted runners: `runs-on` is ubuntu-latest,
#     macos-latest or `${{ matrix.os }}`, and every label in a matrix.os is
#     ubuntu-latest or macos-latest.
# ci-static.yml must run the list, and the list's check-evals entry must
# still run scripts/check-evals-exist.sh on pull requests that touch
# skills/**. check-skill-gate.yml's skill-gate-suites, skill-gate-checks and
# skill-gate jobs must each take their base
# from a step before their run steps that writes SKILL_GATE_BASE to
# $GITHUB_ENV, from `git rev-parse HEAD^1` on pull_request; no run step
# may set SKILL_GATE_BASE, and no step may read pull_request.base.sha.
# run-evals.yml must trigger on workflow_dispatch and nothing else but
# workflow_call, which only another workflow starts (build-and-test.yml
# calls it on a dispatch that injects a download failure). The list must
# run this test, in an entry that starts on a change to
# any of the files it reads, and ci-static.yml must install the pinned yq
# through .github/actions/setup-suites before it runs the list, so the runner
# image moving to another yq can't change what the test reads.
#
# The real workflows and the real list are checked first, one PASS line per
# property. Then each way a gate could lose a property is applied to a copy
# in a temporary directory, and the check must fail on the copy naming the
# file and the property. Last, run-evals.yml's "Run evals" step is run as the
# job runs it on a fixture skill whose cases are all descriptions: the step
# passes and its log says no case ran, naming the skill.
#
# Usage: bash scripts/eval-workflows_test.sh
#
# Requires mikefarah yq v4 on PATH; without it the test fails rather than
# skips. bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
WF_DIR="$ROOT/.github/workflows"
LIST="$ROOT/scripts/ci/static-checks.list"
LIST_PATH=scripts/ci/static-checks.list
SETUP_ACTION="$ROOT/.github/actions/setup-suites/action.yml"

if ! command -v yq >/dev/null 2>&1; then
    echo "eval-workflows_test: yq (mikefarah v4) is required on PATH" >&2
    exit 1
fi
case "$(yq --version 2>&1)" in
    *mikefarah/yq*" version v4."*) ;;
    *) echo "eval-workflows_test: yq on PATH is not mikefarah yq v4: $(yq --version 2>&1)" >&2; exit 1 ;;
esac

T=$(mktemp -d "${TMPDIR:-/tmp}/eval-workflows-test.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT

PASSED=0
FAILED=0
pass() { PASSED=$((PASSED + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAILED=$((FAILED + 1)); printf 'FAIL: %s\n      %s\n' "$1" "${2-}"; }

# -- the properties -----------------------------------------------------------
#
# Each prop_* takes a workflow file, prints one `<file>: <problem>` line per
# problem it finds, and returns 1 when it found any.

# triggers <file>: the workflow's triggers, one per line, whether `on` is a
# map, a list or a single name.
triggers() {
    case "$(yq -r '.on | tag' "$1")" in
        '!!map') yq -r '.on | keys | .[]' "$1" ;;
        '!!seq') yq -r '.on[]' "$1" ;;
        '!!str') yq -r '.on' "$1" ;;
    esac
}

prop_pull_request() {
    local f=$1 name t found=0 bad=0
    name=$(basename "$f")
    for t in $(triggers "$f"); do
        case "$t" in
            pull_request) found=1 ;;
            pull_request_target) echo "$name: triggers on pull_request_target"; bad=1 ;;
        esac
    done
    if [ "$found" -ne 1 ]; then
        echo "$name: does not trigger on pull_request"
        bad=1
    fi
    return "$bad"
}

# read_only <permissions as JSON>: `contents: read`, plus at most
# `statuses: read` and `checks: read`, which a job reads to find the local
# sign-offs on a pull request's head commit, and `issues: read`, which
# scripts/check-disabled-cases.sh reads issue states with. No write scope, no
# other scope.
read_only() {
    printf '%s' "$1" | jq -e 'type == "object" and .contents == "read"
        and (to_entries | all(.key == "contents"
            or ((.key == "statuses" or .key == "checks" or .key == "issues") and .value == "read")))' >/dev/null
}

prop_permissions() {
    local f=$1 name got
    name=$(basename "$f")
    got=$(yq -o=json -I=0 '.permissions' "$f")
    if ! read_only "$got"; then
        echo "$name: workflow permissions are $got, not contents: read (with at most statuses: read, checks: read and issues: read)"
        return 1
    fi
}

prop_job_permissions() {
    local f=$1 name j got bad=0
    name=$(basename "$f")
    for j in $(yq -r '.jobs | keys | .[]' "$f"); do
        [ "$(J=$j yq -r '.jobs[strenv(J)] | has("permissions")' "$f")" = true ] || continue
        got=$(J=$j yq -o=json -I=0 '.jobs[strenv(J)].permissions' "$f")
        if ! read_only "$got"; then
            echo "$name: job $j permissions are $got, not contents: read (with at most statuses: read, checks: read and issues: read)"
            bad=1
        fi
    done
    return "$bad"
}

prop_no_secrets() {
    local f=$1 name hits
    name=$(basename "$f")
    hits=$(grep -n 'secrets' "$f" | grep -v '^[0-9]*:[[:space:]]*#')
    if [ -n "$hits" ]; then
        echo "$name: reads a repository secret: $(printf '%s' "$hits" | tr '\n' ' ')"
        return 1
    fi
}

hosted() {
    case "$1" in
        ubuntu-latest|macos-latest) return 0 ;;
    esac
    return 1
}

prop_hosted_runners() {
    local f=$1 name j tag runs labels l bad=0
    name=$(basename "$f")
    for j in $(yq -r '.jobs | keys | .[]' "$f"); do
        tag=$(J=$j yq -r '.jobs[strenv(J)]."runs-on" | tag' "$f")
        runs=$(J=$j yq -o=json -I=0 '.jobs[strenv(J)]."runs-on"' "$f")
        if [ "$tag" != '!!str' ]; then
            echo "$name: job $j runs-on $runs is not a GitHub-hosted runner"
            bad=1
            continue
        fi
        runs=$(J=$j yq -r '.jobs[strenv(J)]."runs-on"' "$f")
        if hosted "$runs"; then
            continue
        fi
        if [ "$runs" != '${{ matrix.os }}' ]; then
            echo "$name: job $j runs-on $runs is not a GitHub-hosted runner"
            bad=1
            continue
        fi
        tag=$(J=$j yq -r '.jobs[strenv(J)].strategy.matrix.os | tag' "$f")
        case "$tag" in
            '!!seq') labels=$(J=$j yq -r '.jobs[strenv(J)].strategy.matrix.os[]' "$f") ;;
            # An expression: the runner labels are its double-quoted words.
            '!!str') labels=$(J=$j yq -r '.jobs[strenv(J)].strategy.matrix.os' "$f" | grep -o '"[^"]*"' | tr -d '"') ;;
            *) labels="" ;;
        esac
        if [ -z "$labels" ]; then
            echo "$name: job $j runs on matrix.os, which names no runner label"
            bad=1
            continue
        fi
        for l in $labels; do
            if ! hosted "$l"; then
                echo "$name: job $j matrix.os label $l is not a GitHub-hosted runner"
                bad=1
            fi
        done
    done
    return "$bad"
}

# list_field <list> <entry name> <n>: field n of the entry (2 events, 3
# paths, 5 the command, which may hold ` | ` itself); nothing when the list
# has no such entry.
list_field() {
    awk -v name="$2" -v n="$3" -F ' [|] ' '
        $1 == name {
            if (n < 5) { print $n; exit }
            s = $5
            for (i = 6; i <= NF; i++) s = s " | " $i
            print s
            exit
        }' "$1"
}

# in_list <comma list> <item>
in_list() {
    case ",$1," in *",$2,"*) return 0 ;; esac
    return 1
}

# prop_runs_list <workflow>: its static-checks job runs the suite list.
RUN_LIST="bash scripts/run-suites.sh --list $LIST_PATH"
prop_runs_list() {
    local f=$1 name
    name=$(basename "$f")
    if [ "$(R=$RUN_LIST yq -r '[.jobs."static-checks".steps[]?.run // ""] | any_c(. == strenv(R))' "$f")" != true ]; then
        echo "$name: job static-checks has no step running '$RUN_LIST'"
        return 1
    fi
}

# prop_evals_exist <list>: the check-evals entry runs
# scripts/check-evals-exist.sh on pull requests that touch skills/**.
prop_evals_exist() {
    local f=$1 name events paths cmd bad=0
    name=$(basename "$f")
    events=$(list_field "$f" check-evals 2)
    paths=$(list_field "$f" check-evals 3)
    cmd=$(list_field "$f" check-evals 5)
    if [ -z "$cmd" ]; then
        echo "$name: has no check-evals entry"
        return 1
    fi
    if ! in_list "$events" pr; then
        echo "$name: entry check-evals is not listed for pr"
        bad=1
    fi
    if ! in_list "$paths" 'skills/**' && [ "$paths" != '*' ]; then
        echo "$name: entry check-evals paths do not include skills/**"
        bad=1
    fi
    case " $cmd " in
        *" scripts/check-evals-exist.sh "*) ;;
        *) echo "$name: entry check-evals does not run scripts/check-evals-exist.sh"; bad=1 ;;
    esac
    return "$bad"
}

prop_dispatch_only() {
    local f=$1 name t found=0 bad=0
    name=$(basename "$f")
    for t in $(triggers "$f"); do
        if [ "$t" = workflow_call ]; then
            continue
        elif [ "$t" = workflow_dispatch ]; then
            found=1
        else
            echo "$name: triggers on $t, not only workflow_dispatch (and workflow_call)"
            bad=1
        fi
    done
    if [ "$found" -ne 1 ]; then
        echo "$name: does not trigger on workflow_dispatch"
        bad=1
    fi
    return "$bad"
}

# prop_runs_this_test <list>: an entry runs this test on pull requests, and
# starts on a change to any of the files the test reads.
THIS_TEST='bash scripts/eval-workflows_test.sh'
prop_runs_this_test() {
    local f=$1 name events paths cmd p bad=0
    name=$(basename "$f")
    cmd=$(list_field "$f" test-eval-workflows 5)
    if [ "$cmd" != "$THIS_TEST" ]; then
        echo "$name: no test-eval-workflows entry runs $THIS_TEST"
        return 1
    fi
    events=$(list_field "$f" test-eval-workflows 2)
    paths=$(list_field "$f" test-eval-workflows 3)
    if ! in_list "$events" pr; then
        echo "$name: entry test-eval-workflows is not listed for pr"
        bad=1
    fi
    [ "$paths" = '*' ] && return "$bad"
    for p in .github/workflows/run-evals.yml .github/workflows/ci-static.yml \
        .github/workflows/check-skill-gate.yml .github/actions/setup-suites/action.yml \
        "$LIST_PATH" scripts/eval-workflows_test.sh scripts/run-evals.sh scripts/lib/script-cases.py; do
        if ! in_list "$paths" "$p"; then
            echo "$name: entry test-eval-workflows paths do not include $p"
            bad=1
        fi
    done
    return "$bad"
}

# prop_pinned_yq <workflow>: the static-checks job asks
# .github/actions/setup-suites for the pinned yq in a step before the one
# that runs the list.
prop_pinned_yq() {
    local f=$1 name n i run uses want at="" setup_at=""
    name=$(basename "$f")
    n=$(yq -r '.jobs."static-checks".steps // [] | length' "$f")
    i=0
    while [ "$i" -lt "$n" ]; do
        run=$(I=$i yq -r '.jobs."static-checks".steps[env(I)].run // ""' "$f")
        uses=$(I=$i yq -r '.jobs."static-checks".steps[env(I)].uses // ""' "$f")
        want=$(I=$i yq -r '.jobs."static-checks".steps[env(I)].with.yq // ""' "$f")
        if [ -z "$at" ] && [ "$run" = "$RUN_LIST" ]; then
            at=$i
        fi
        if [ -z "$setup_at" ] && [ "$uses" = ./.github/actions/setup-suites ] && [ "$want" = true ]; then
            setup_at=$i
        fi
        i=$((i + 1))
    done
    if [ -z "$at" ]; then
        echo "$name: job static-checks has no step running '$RUN_LIST'"
        return 1
    fi
    if [ -z "$setup_at" ] || [ "$setup_at" -ge "$at" ]; then
        echo "$name: job static-checks does not install the pinned yq through .github/actions/setup-suites before it runs the list"
        return 1
    fi
}

# prop_action_pins_yq <action>: the action's yq step names one v4 release and
# its SHA-256 for Linux and for macOS, names the tool each system checks with,
# and checks the download with it.
prop_action_pins_yq() {
    local f=$1 name version system key sha tool run bad=0
    name=$(basename "$f")
    version=$(yq -r '.runs.steps[] | select(.name == "Install pinned mikefarah yq") | .env.YQ_VERSION // ""' "$f")
    run=$(yq -r '.runs.steps[] | select(.name == "Install pinned mikefarah yq") | .run // ""' "$f")
    case "$version" in
        v4.[0-9]*.[0-9]*) ;;
        *) echo "$name: the yq step pins no v4 release (YQ_VERSION is '$version')"; bad=1 ;;
    esac
    for system in Linux macOS; do
        case "$system" in
            Linux) key=YQ_SHA256 tool='sha256sum' ;;
            macOS) key=YQ_SHA256_DARWIN_ARM64 tool='shasum -a 256' ;;
        esac
        sha=$(K=$key yq -r '.runs.steps[] | select(.name == "Install pinned mikefarah yq") | .env[strenv(K)] // ""' "$f")
        if [ "${#sha}" -ne 64 ] || [ -n "$(printf '%s' "$sha" | tr -d '0-9a-f')" ]; then
            echo "$name: the yq step's $key, for $system, is not a SHA-256"
            bad=1
        fi
        case "$run" in
            *"sha=\$$key; sha_tool=($tool)"*) ;;
            *) echo "$name: the yq step does not check the $system download's $key with $tool"; bad=1 ;;
        esac
    done
    # The line in fetch_yq, not the one that looks at a cached binary.
    case "$run" in
        *'| "${sha_tool[@]}" -c - || return 1'*) ;;
        *) echo "$name: the yq step does not check the download with its checksum tool"; bad=1 ;;
    esac
    return "$bad"
}

# job_gate_base <file> <job>: the base of one of the skill gate's jobs, its two
# parts and the job that closes them: a step before its run steps writes
# SKILL_GATE_BASE to $GITHUB_ENV, from `git rev-parse HEAD^1` (the merge
# commit's first parent) on pull_request; neither run step sets its own
# SKILL_GATE_BASE, which would override it; and no step reads
# pull_request.base.sha, which can be older than the commit the pull request
# merges into.
GATE_JOBS='skill-gate-suites skill-gate-checks skill-gate'
GATE_LINUX_RUN='bash scripts/skill-gate.sh'
GATE_MACOS_RUN='scripts/check-bash-floor.sh --backend system skill-gate'

job_gate_base() {
    local f=$1 J=$2 name n i run first="" base_at="" bad=0
    export J
    name=$(basename "$f")
    if [ "$(yq -r '.jobs | has(strenv(J))' "$f")" != true ]; then
        echo "$name: has no $J job"
        return 1
    fi
    n=$(yq -r '.jobs[strenv(J)].steps | length' "$f")
    i=0
    while [ "$i" -lt "$n" ]; do
        run=$(I=$i yq -r '.jobs[strenv(J)].steps[env(I)].run // ""' "$f")
        case "$run" in
            "$GATE_LINUX_RUN"|"$GATE_MACOS_RUN")
                [ -n "$first" ] || first=$i
                if [ "$(I=$i yq -r '.jobs[strenv(J)].steps[env(I)].env // {} | has("SKILL_GATE_BASE")' "$f")" = true ]; then
                    echo "$name: job $J run step '$run' sets SKILL_GATE_BASE in its env, overriding the base step"
                    bad=1
                fi
                ;;
            *)
                if [ -z "$first" ] && [ -z "$base_at" ]; then
                    case "$run" in
                        *'git rev-parse HEAD^1'*)
                            case "$run" in
                                *pull_request*SKILL_GATE_BASE=*GITHUB_ENV*) base_at=$i ;;
                            esac
                            ;;
                    esac
                fi
                ;;
        esac
        case "$(I=$i yq -o=json -I=0 '.jobs[strenv(J)].steps[env(I)]' "$f")" in
            *pull_request.base.sha*)
                echo "$name: job $J step $i reads pull_request.base.sha"
                bad=1
                ;;
        esac
        i=$((i + 1))
    done
    if [ -z "$first" ]; then
        echo "$name: job $J has no step running '$GATE_LINUX_RUN' or '$GATE_MACOS_RUN'"
        return 1
    fi
    if [ -z "$base_at" ]; then
        echo "$name: job $J has no step before the run steps that writes SKILL_GATE_BASE to \$GITHUB_ENV from git rev-parse HEAD^1 on pull_request"
        bad=1
    elif [ "$(I=$base_at yq -r '.jobs[strenv(J)].steps[env(I)] | has("if")' "$f")" = true ]; then
        echo "$name: job $J's base step runs only under an if, not on both legs"
        bad=1
    fi
    return "$bad"
}

# prop_gate_base <file>: the same for each of the skill gate's three jobs.
prop_gate_base() {
    local job bad=0
    for job in $GATE_JOBS; do
        job_gate_base "$1" "$job" || bad=1
    done
    return "$bad"
}

GATE_PROPS="prop_pull_request prop_permissions prop_job_permissions prop_no_secrets prop_hosted_runners"

# check_gate <file>: every gate property, plus the list run and the pinned yq
# for ci-static.yml and the base selection for check-skill-gate.yml; prints
# each problem and returns 1 when there is any.
check_gate() {
    local f=$1 p bad=0
    for p in $GATE_PROPS; do
        "$p" "$f" || bad=1
    done
    case "$(basename "$f")" in
        ci-static.yml)
            prop_runs_list "$f" || bad=1
            prop_pinned_yq "$f" || bad=1
            ;;
        check-skill-gate.yml) prop_gate_base "$f" || bad=1 ;;
    esac
    return "$bad"
}

# check_list <list>: the two properties the suite list holds.
check_list() {
    local bad=0
    prop_evals_exist "$1" || bad=1
    prop_runs_this_test "$1" || bad=1
    return "$bad"
}

# -- the real workflows -------------------------------------------------------

# real <label> <prop> <file>
real() {
    local out
    if out=$("$2" "$WF_DIR/$3" 2>&1); then
        pass "$3: $1"
    else
        fail "$3: $1" "$out"
    fi
}

for wf in ci-static.yml check-skill-gate.yml; do
    if [ ! -f "$WF_DIR/$wf" ]; then
        fail "$wf exists" "no $WF_DIR/$wf"
        continue
    fi
    real "triggers on pull_request, not pull_request_target" prop_pull_request "$wf"
    real "workflow permissions are contents: read, plus at most statuses, checks and issues at read" prop_permissions "$wf"
    real "no job permissions go beyond those" prop_job_permissions "$wf"
    real "no secrets outside a comment" prop_no_secrets "$wf"
    real "every job runs on a GitHub-hosted runner" prop_hosted_runners "$wf"
done
real "static-checks runs the suite list" prop_runs_list ci-static.yml
real "static-checks installs the pinned yq before it runs the list" prop_pinned_yq ci-static.yml
real "each skill gate job's base is the merge commit's first parent, set before the run steps" \
    prop_gate_base check-skill-gate.yml
real "triggers on workflow_dispatch only" prop_dispatch_only run-evals.yml

# real_file <label> <prop> <file>: the same, for a file outside the workflows.
real_file() {
    local out
    if out=$("$2" "$3" 2>&1); then
        pass "$(basename "$3"): $1"
    else
        fail "$(basename "$3"): $1" "$out"
    fi
}
real_file "check-evals runs scripts/check-evals-exist.sh on pull requests touching skills/**" \
    prop_evals_exist "$LIST"
real_file "an entry runs this test, on changes to the files it reads" prop_runs_this_test "$LIST"
real_file "the yq step pins one v4 release by SHA-256 on Linux and macOS" prop_action_pins_yq "$SETUP_ACTION"

# -- mutations ----------------------------------------------------------------

N=0
# mutate <label> <file> <checker> <want text> <kind> <arg>: copies the real
# <file> into a fresh directory, applies the mutation (kind `yq`: a yq -i
# expression; kind `sed`: a sed expression) and expects <checker> to fail on
# the copy with a line naming the file and holding <want text>.
mutate() {
    local label=$1 file=$2 checker=$3 want=$4 kind=$5 arg=$6 dir copy out
    N=$((N + 1))
    dir="$T/m$N"
    mkdir -p "$dir" || { fail "$label" "mkdir $dir"; return; }
    copy="$dir/$file"
    cp "$WF_DIR/$file" "$copy" || { fail "$label" "cp $file"; return; }
    case "$kind" in
        yq) yq -i "$arg" "$copy" 2>"$dir/err" || { fail "$label" "yq: $(cat "$dir/err")"; return; } ;;
        sed)
            sed "$arg" "$WF_DIR/$file" >"$copy" 2>"$dir/err" || { fail "$label" "sed: $(cat "$dir/err")"; return; }
            ;;
    esac
    if cmp -s "$WF_DIR/$file" "$copy"; then
        fail "$label" "the mutation left $file unchanged"
        return
    fi
    if out=$("$checker" "$copy" 2>&1); then
        fail "$label" "the check passed on the mutated copy"
        return
    fi
    case "$out" in
        *"$file: "*"$want"*) pass "$file: $label" ;;
        *) fail "$file: $label" "the check failed without naming [$file] and [$want]: $out" ;;
    esac
}

# An unchanged copy passes, so the mutations below fail for their own reason.
for wf in ci-static.yml check-skill-gate.yml run-evals.yml; do
    mkdir -p "$T/same" || exit 1
    cp "$WF_DIR/$wf" "$T/same/$wf" || exit 1
done
for wf in ci-static.yml check-skill-gate.yml; do
    if out=$(check_gate "$T/same/$wf" 2>&1); then
        pass "$wf: an unchanged copy passes"
    else
        fail "$wf: an unchanged copy passes" "$out"
    fi
done
if out=$(prop_dispatch_only "$T/same/run-evals.yml" 2>&1); then
    pass "run-evals.yml: an unchanged copy passes"
else
    fail "run-evals.yml: an unchanged copy passes" "$out"
fi

for wf in ci-static.yml check-skill-gate.yml; do
    # The job a job-level mutation lands on: skill-gate where there is one.
    if [ "$(yq -r '.jobs | has("skill-gate")' "$WF_DIR/$wf")" = true ]; then
        job=skill-gate
    else
        job=$(yq -r '.jobs | keys | .[0]' "$WF_DIR/$wf")
    fi
    mutate "pull_request renamed to pull_request_target" "$wf" check_gate "triggers on pull_request_target" \
        yq '.on |= with_entries(.key |= sub("^pull_request$", "pull_request_target"))'
    mutate "pull_request_target added beside pull_request" "$wf" check_gate "triggers on pull_request_target" \
        yq '.on.pull_request_target = {}'
    mutate "permissions set to contents: write" "$wf" check_gate "workflow permissions" \
        yq '.permissions.contents = "write"'
    mutate "permissions set to write-all" "$wf" check_gate "workflow permissions" \
        yq '.permissions = "write-all"'
    mutate "id-token: write added to permissions" "$wf" check_gate "workflow permissions" \
        yq '.permissions."id-token" = "write"'
    mutate "permissions removed" "$wf" check_gate "workflow permissions" \
        yq 'del(.permissions)'
    mutate "statuses: write added to permissions" "$wf" check_gate "workflow permissions" \
        yq '.permissions.statuses = "write"'
    mutate "actions: read added to permissions" "$wf" check_gate "workflow permissions" \
        yq '.permissions.actions = "read"'
    mutate "issues: write added to permissions" "$wf" check_gate "workflow permissions" \
        yq '.permissions.issues = "write"'
    mutate "job $job given permissions contents: write" "$wf" check_gate "job $job permissions" \
        yq ".jobs.\"$job\".permissions = {\"contents\": \"write\"}"
    mutate "job $job runs-on self-hosted" "$wf" check_gate "job $job runs-on" \
        yq ".jobs.\"$job\".\"runs-on\" = \"self-hosted\""
    mutate "ANTHROPIC_API_KEY from secrets added to a step's env" "$wf" check_gate "reads a repository secret" \
        yq ".jobs.\"$job\".steps[-1].env.ANTHROPIC_API_KEY = \"\${{ secrets.ANTHROPIC_API_KEY }}\""
done
mutate "a self-hosted label in the matrix.os expression" check-skill-gate.yml check_gate \
    "matrix.os label self-hosted" sed 's/"macos-latest"\]/"macos-latest", "self-hosted"]/'
for job in $GATE_JOBS; do
    mutate "the event's base.sha back as the $job Linux run step's SKILL_GATE_BASE" check-skill-gate.yml check_gate \
        "job $job run step '$GATE_LINUX_RUN' sets SKILL_GATE_BASE in its env" \
        yq "(.jobs.\"$job\".steps[] | select(.run == \"$GATE_LINUX_RUN\")).env.SKILL_GATE_BASE = \"\${{ github.event.pull_request.base.sha || github.event.before }}\""
    mutate "the base step of $job dropped" check-skill-gate.yml check_gate \
        "job $job has no step before the run steps that writes SKILL_GATE_BASE" \
        yq "del(.jobs.\"$job\".steps[] | select(.run // \"\" | test(\"SKILL_GATE_BASE=.*GITHUB_ENV\")))"
done

mutate "the step that runs the list dropped" ci-static.yml check_gate "has no step running" \
    yq "del(.jobs.\"static-checks\".steps[] | select(.run // \"\" | test(\"--list $LIST_PATH\$\")))"
mutate "the pinned yq no longer asked for" ci-static.yml check_gate "does not install the pinned yq" \
    yq '(.jobs."static-checks".steps[] | select(.uses == "./.github/actions/setup-suites")).with.yq = "false"'
mutate "the setup step moved after the list run" ci-static.yml check_gate "does not install the pinned yq" \
    yq '.jobs."static-checks".steps |= ([.[] | select(.uses != "./.github/actions/setup-suites")] + [.[] | select(.uses == "./.github/actions/setup-suites")])'

# mutate_file <label> <file> <checker> <want text> <sed expression>: the same
# for a file outside the workflows, changed with sed.
mutate_file() {
    local label=$1 file=$2 checker=$3 want=$4 arg=$5 dir copy out base
    N=$((N + 1))
    dir="$T/m$N"
    base=$(basename "$file")
    mkdir -p "$dir" || { fail "$label" "mkdir $dir"; return; }
    copy="$dir/$base"
    sed "$arg" "$file" >"$copy" 2>"$dir/err" || { fail "$label" "sed: $(cat "$dir/err")"; return; }
    if cmp -s "$file" "$copy"; then
        fail "$label" "the mutation left $base unchanged"
        return
    fi
    if out=$("$checker" "$copy" 2>&1); then
        fail "$label" "the check passed on the mutated copy"
        return
    fi
    case "$out" in
        *"$base: "*"$want"*) pass "$base: $label" ;;
        *) fail "$base: $label" "the check failed without naming [$base] and [$want]: $out" ;;
    esac
}

mkdir -p "$T/same-list" || exit 1
cp "$LIST" "$T/same-list/static-checks.list" || exit 1
if out=$(check_list "$T/same-list/static-checks.list" 2>&1); then
    pass "static-checks.list: an unchanged copy passes"
else
    fail "static-checks.list: an unchanged copy passes" "$out"
fi
mutate_file "the check-evals entry removed" "$LIST" check_list "has no check-evals entry" \
    '/^check-evals | /d'
mutate_file "check-evals narrowed to one skill" "$LIST" check_list "paths do not include skills/**" \
    's#^\(check-evals | pr | \)skills/\*\*#\1skills/plan/**#'
mutate_file "check-evals moved off pull requests" "$LIST" check_list "entry check-evals is not listed for pr" \
    's#^check-evals | pr |#check-evals | push |#'
mutate_file "check-evals running another script" "$LIST" check_list "does not run scripts/check-evals-exist.sh" \
    's#^\(check-evals | .*| \)scripts/check-evals-exist\.sh$#\1true#'
mutate_file "the entry that runs this test removed" "$LIST" check_list "no test-eval-workflows entry runs" \
    '/^test-eval-workflows | /d'
mutate_file "this test's entry no longer starting on the list" "$LIST" check_list \
    "paths do not include $LIST_PATH" \
    "/^test-eval-workflows | /s#,$LIST_PATH,#,#"
mutate_file "this test's entry no longer starting on ci-static.yml" "$LIST" check_list \
    "paths do not include .github/workflows/ci-static.yml" \
    '/^test-eval-workflows | /s#,\.github/workflows/ci-static\.yml,#,#'
mutate_file "the yq step's checksum check dropped" "$SETUP_ACTION" prop_action_pins_yq \
    "does not check the download" 's/ | "${sha_tool\[@\]}" -c - || return 1//'
mutate_file "the yq step's Linux checksum dropped" "$SETUP_ACTION" prop_action_pins_yq \
    "YQ_SHA256, for Linux, is not a SHA-256" '/YQ_SHA256: /d'
mutate_file "the yq step's Linux checksum tool replaced" "$SETUP_ACTION" prop_action_pins_yq \
    "does not check the Linux download" 's/sha_tool=(sha256sum)/sha_tool=(true)/'
mutate_file "the yq step's macOS checksum dropped" "$SETUP_ACTION" prop_action_pins_yq \
    "YQ_SHA256_DARWIN_ARM64, for macOS, is not a SHA-256" '/YQ_SHA256_DARWIN_ARM64: /d'
mutate_file "the yq step's macOS checksum tool replaced" "$SETUP_ACTION" prop_action_pins_yq \
    "does not check the macOS download" 's/sha_tool=(shasum -a 256)/sha_tool=(true)/'
mutate_file "the yq step's version unpinned" "$SETUP_ACTION" prop_action_pins_yq \
    "pins no v4 release" 's/YQ_VERSION: v4\.[0-9.]*$/YQ_VERSION: latest/'

for t in schedule push pull_request pull_request_target workflow_run repository_dispatch; do
    case "$t" in
        schedule) value='[{"cron": "0 0 * * *"}]' ;;
        workflow_run) value='{"workflows": ["Check skill gate"]}' ;;
        *) value='{}' ;;
    esac
    mutate "a $t trigger added beside workflow_dispatch" run-evals.yml prop_dispatch_only "triggers on $t" \
        yq ".on.$t = $value"
done
mutate "on: [workflow_dispatch, push]" run-evals.yml prop_dispatch_only "triggers on push" \
    yq '.on = ["workflow_dispatch", "push"]'
mutate "workflow_call alone, with no workflow_dispatch" run-evals.yml prop_dispatch_only \
    "does not trigger on workflow_dispatch" yq 'del(.on.workflow_dispatch)'

# -- the Run evals step on a skill with only description cases ----------------
#
# run-evals.yml's "Run evals" step, read from the real workflow, runs as the
# job runs it (bash -eo pipefail, from the checkout's root, SKILL from the
# input) in a fixture tree holding copies of scripts/run-evals.sh and
# scripts/lib and one skill whose cases are all descriptions. The job fails,
# its log naming the skill as uncovered; with an exemption it passes, its log
# giving the reason.
EVAL_STEP=$(yq -r '.jobs[].steps[] | select(.name == "Run evals") | .run' "$WF_DIR/run-evals.yml")
DESC_TREE="$T/desc-tree"
mkdir -p "$DESC_TREE/scripts" "$DESC_TREE/skills/desc/evals" || exit 1
cp "$ROOT/scripts/run-evals.sh" "$DESC_TREE/scripts/" || exit 1
cp -R "$ROOT/scripts/lib" "$DESC_TREE/scripts/lib" || exit 1
echo "# desc" >"$DESC_TREE/skills/desc/SKILL.md"
printf '%s\n' '{"skill_name": "desc", "evals": [{"grader": "description", "id": 1, "name": "described-one", "prompt": "p", "expectations": ["e"]}]}' \
    >"$DESC_TREE/skills/desc/evals/evals.json"
# The runner reads the tracked files, as the job's checkout has them.
git -C "$DESC_TREE" init -q && git -C "$DESC_TREE" add -A || exit 1
printf '%s\n' "$EVAL_STEP" >"$T/run-evals-step.sh"
# eval_step <label> <want: pass|fail> <text its log must hold>
eval_step() {
    local label="run-evals.yml: the Run evals step $1" want=$2 text=$3 got=pass out
    if [ -z "$EVAL_STEP" ]; then
        fail "$label" "no step named Run evals"
        return
    fi
    out=$(cd "$DESC_TREE" && SKILL=desc bash --noprofile --norc -eo pipefail "$T/run-evals-step.sh" 2>&1) || got=fail
    case "$got:$out" in
        "$want:"*"$text"*) pass "$label" ;;
        *) fail "$label" "it should $want with '$text' in its log; it did $got: $out" ;;
    esac
}
eval_step "fails a skill with only description cases, naming it" fail "UNCOVERED desc: no script case and no exemption"
printf '%s\n' '{"skill_name": "desc", "script_case_exemption": "It hands work to nothing.", "evals": [{"grader": "description", "id": 1, "name": "described-one", "prompt": "p", "expectations": ["e"]}]}' \
    >"$DESC_TREE/skills/desc/evals/evals.json"
eval_step "passes an exempt skill, printing the reason" pass "exempt: desc: It hands work to nothing."

echo ""
echo "Results: $PASSED passed, $FAILED failed"
[ "$FAILED" -eq 0 ]
