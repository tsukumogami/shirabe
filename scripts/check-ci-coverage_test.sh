#!/usr/bin/env bash
# check-ci-coverage_test.sh -- test harness for scripts/check-ci-coverage.sh
# and the reader it is written on, scripts/ci-coverage-lib.sh.
#
# Each fixture under scripts/check-ci-coverage/fixtures/ is one case: a
# map.json and the workflows of a small repository. A case is run in a scratch
# root the harness builds for it: the workflows go to .github/workflows/, the
# map to .claude/shirabe-extensions/verification-map.json, and empty files
# stand in for the repository's scripts (scripts/lint.sh, test.sh, install.sh
# and extra.sh; never scripts/orphan.sh, which one case needs absent from
# every job, not from the tree).
#
# Passing cases (exit 0):
#   agree                  one job, one unit, and before it the unit's one
#                          setup command
#   setup-ordered          a unit's two setup commands, in the map's order
#   renamed-job            agree's map, the job's id and name changed
#   hosted-only-inline     a hosted_only job holding inline steps on macOS
#   no-class               a unit with no class, on a Linux job
#   paths-equal            the unit's paths are the workflow's path filter
#   per-platform           a per-platform unit on a Linux and a macOS leg
# Not-covered cases (exit 0, a `not covered:` line names the job): what is
# found in a job that runs no unit is listed and fails nothing
#   uncovered-script       a job runs a script no unit names
#   uses-only-job          a job of `uses:` steps alone, no hosted_only entry
#   no-unit-job            a job whose only command is a setup entry
#   trigger-pull-request-target, trigger-merge-group
#                          a second workflow with that trigger and such a job
# Failing cases (exit 1, the finding names the job, unit or script):
#   unit-not-run           a unit names a script no job runs
#   neutral-macos          a neutral unit on a job with a macOS leg
#   no-class-macos         a unit with no class on a job with a macOS leg
#   per-platform-no-macos, per-platform-no-linux
#   neutral-no-reason, neutral-empty-reason
#   hosted-only-bad-reason a hosted_only reason off the fixed list
#   inline-multiline       a multi-line run block
#   inline-not-script      a command whose first word is no repository script
#   paths-differ           the unit's paths differ from the path filter
#   args-changed           agree's job, the command's arguments changed
#   env-workflow, env-job, env-step
#                          a variable set for a matched step that its unit
#                          does not declare, at each of the three levels
#   env-value-differs      the unit declares the variable with another value
#   shell-override         a matched step names its own shell
#   matrix-extra-dimension a matrix with a dimension other than the runner
#   matrix-windows         a runner the classes do not know
#   setup-unpinned         a setup action for a tool the map does not pin
#   setup-version-differs  a setup action at another version than the pin
#   setup-version-prefix   a setup action in a unit's job that asks for a
#                          leading part of the pin (3.12 for 3.12.3), which
#                          installs whichever release of it is newest
#   env-unit-only, env-local-ci-only
#                          a variable the unit's env, or local_ci.env, declares
#                          and the matched step never sets
#   shell-job-default, shell-workflow-default
#                          a matched step that gets its shell from
#                          defaults.run.shell, one level up or two
#   shell-step-over-default
#                          the step's own shell is the one reported
#   container-job          a job container on a unit that declares none
#   container-differs      a job container that is not the unit's image
#   container-unit-only    a unit that declares a container, on a job with none
#   services-job           a job with services beside a matched step
#   local-action           a `uses: ./...` step in a job that is not hosted-only
#   setup-no-version       a setup action with no `-version` key
#   setup-version-file     a setup action that reads its version from a file
#   matrix-expression      a matrix written as one expression
#   setup-before-unit      a command before the unit's step that the unit does
#                          not declare as setup
#   setup-missing          a setup command the unit declares and the job omits
#   setup-out-of-order     the unit's setup commands in another order
#   setup-after-unit       a unit's setup command after another unit
#   two-units-job          one job that runs two units
#   uses-unlisted-installer, uses-codegen
#                          an action off the list before the unit's step
#   checkout-ref, checkout-submodules, checkout-lfs
#                          a checkout given a `with` key off the list
#   uses-after-unit        an action off the list after the unit's step
# More passing cases:
#   uses-listed            the listed actions and keys
#   env-declared           the unit and local_ci.env declare what the step sees
#   setup-pinned           a setup action whose tool the map pins
#   container-declared     the unit declares the job's container image, written
#                          as a string in one job and as `image:` in another
#   runner-exempt-labels   self-hosted and an architecture beside a Linux label
# A list-entry unit (`scripts/run-suites.sh --list <file> --only <entry>`):
#   list-agree             one job runs a suite list whose entries three units
#                          name; the variations of it are built in place below
# Unreadable cases (exit 2, a message on stderr, nothing on stdout):
#   malformed-map, malformed-workflow
#
# Usage: bash scripts/check-ci-coverage_test.sh
#
# Exit codes:
#   0 -- all cases pass, or yq (mikefarah v4) is absent and the run skipped
#   1 -- one or more cases failed, or yq is absent and
#        CHECK_CI_COVERAGE_REQUIRE_YQ=1 says it must not be
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(CDPATH='' cd "$(dirname "$0")" && pwd)
CHECK="$SCRIPT_DIR/check-ci-coverage.sh"
LIB="$SCRIPT_DIR/ci-coverage-lib.sh"
FIXTURES="$SCRIPT_DIR/check-ci-coverage/fixtures"
BASH_BIN=$(command -v "${BASH:-bash}")

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq >/dev/null 2>&1 || { echo "FAIL: jq is required to run this suite"; exit 1; }

# The check refuses to run without mikefarah yq v4, and so does this test.
case "$(yq --version 2>&1)" in
    *mikefarah/yq*' version v4.'* | *mikefarah/yq*' version 4.'*) ;;
    *)
        if [ "${CHECK_CI_COVERAGE_REQUIRE_YQ-}" = 1 ]; then
            echo "FAIL: mikefarah yq v4 not on PATH, and CHECK_CI_COVERAGE_REQUIRE_YQ=1 requires it"
            exit 1
        fi
        suite_skip "mikefarah yq v4 not on PATH -- check-ci-coverage.sh cannot run"
        ;;
esac

T=$(mktemp -d "${TMPDIR:-/tmp}/check-ci-coverage-test.XXXXXX") || exit 1
ktg_on_exit 'rm -rf "$T"'

# build <case>: the scratch root of a fixture, printed.
build() {
    local root="$T/$1" f
    rm -rf "$root"
    mkdir -p "$root/.github/workflows" "$root/.claude/shirabe-extensions" "$root/scripts" || return 1
    for f in lint.sh test.sh install.sh extra.sh; do
        : > "$root/scripts/$f" || return 1
    done
    cp "$FIXTURES/$1/map.json" "$root/.claude/shirabe-extensions/verification-map.json" || return 1
    cp "$FIXTURES/$1"/*.yml "$root/.github/workflows/" || return 1
    # A case's suite lists go where its workflow runs them from.
    for f in "$FIXTURES/$1"/*.list; do
        [ -f "$f" ] || continue
        mkdir -p "$root/scripts/ci" && cp "$f" "$root/scripts/ci/" || return 1
    done
    printf '%s\n' "$root"
}

# run_case <case>: runs the check on the fixture; leaves RC, OUT (stdout) and
# ERR (stderr).
run_case() {
    local root
    RC=0
    OUT=""
    ERR=""
    root=$(build "$1") || { RC=99; ERR="could not build the fixture $1"; return 0; }
    OUT=$("$BASH_BIN" "$CHECK" --root "$root" 2>"$T/stderr") || RC=$?
    ERR=$(cat "$T/stderr")
    return 0
}

# expect_pass <case>
expect_pass() {
    run_case "$1"
    if [ "$RC" -eq 0 ]; then
        pass "$1: the check exits 0"
    else
        fail "$1: the check exits $RC, want 0: $OUT $ERR"
    fi
}

# expect_finding <case> <text>...: exit 1, and one finding line holds every
# <text>.
expect_finding() {
    local name=$1 line want ok found=0
    shift
    run_case "$name"
    if [ "$RC" -ne 1 ]; then
        fail "$name: the check exits $RC, want 1: $OUT $ERR"
        return 0
    fi
    while IFS= read -r line; do
        ok=1
        for want in "$@"; do
            case "$line" in
                *"$want"*) ;;
                *) ok=0 ;;
            esac
        done
        [ "$ok" -eq 1 ] && found=1
    done <<EOF
$OUT
EOF
    if [ "$found" -eq 1 ]; then
        pass "$name: exits 1 with a finding naming: $*"
    else
        fail "$name: no finding line holds all of ($*): $OUT"
    fi
}

# expect_not_covered <case> <text>...: exit 0, and one `not covered:` line
# holds every <text>.
expect_not_covered() {
    local name=$1 line want ok found=0
    shift
    run_case "$name"
    if [ "$RC" -ne 0 ]; then
        fail "$name: a hosted step with no unit fails the check: it exits $RC, want 0: $OUT $ERR"
        return 0
    fi
    while IFS= read -r line; do
        case "$line" in
            "check-ci-coverage: not covered: rule "*) ok=1 ;;
            *) ok=0 ;;
        esac
        for want in "$@"; do
            case "$line" in
                *"$want"*) ;;
                *) ok=0 ;;
            esac
        done
        [ "$ok" -eq 1 ] && found=1
    done <<EOF
$OUT
EOF
    if [ "$found" -eq 1 ]; then
        pass "$name: exits 0 with a not-covered line naming: $*"
    else
        fail "$name: no not-covered line holds all of ($*): $OUT"
    fi
}

# expect_unreadable <case> <text>: exit 2, <text> on stderr, nothing on stdout.
expect_unreadable() {
    run_case "$1"
    if [ "$RC" -ne 2 ]; then
        fail "$1: the check exits $RC, want 2: $OUT $ERR"
        return 0
    fi
    case "$ERR" in
        *"$2"*) ;;
        *) fail "$1: stderr does not say '$2': $ERR"; return 0 ;;
    esac
    if [ -n "$OUT" ]; then
        fail "$1: a refused read printed to stdout: $OUT"
    else
        pass "$1: exits 2, says '$2', prints nothing to stdout"
    fi
}

# --- the check: passing fixtures -------------------------------------------

expect_pass agree
expect_pass renamed-job
expect_pass hosted-only-inline
expect_pass no-class
expect_pass paths-equal
expect_pass per-platform

# The renamed-job case is only a rename while its map is agree's, byte for
# byte, and its command line is agree's too.
if cmp -s "$FIXTURES/agree/map.json" "$FIXTURES/renamed-job/map.json" \
    && grep -q 'run: scripts/lint.sh --all$' "$FIXTURES/agree/ci.yml" \
    && grep -q 'run: scripts/lint.sh --all$' "$FIXTURES/renamed-job/ci.yml" \
    && ! grep -q '^  lint:' "$FIXTURES/renamed-job/ci.yml"; then
    pass "renamed-job: same map and command as agree, another job id"
else
    fail "renamed-job: the fixture no longer differs from agree by the job's id and name alone"
fi
# The args-changed case keeps agree's map and job, and changes the arguments.
if cmp -s "$FIXTURES/agree/map.json" "$FIXTURES/args-changed/map.json" \
    && grep -q '^  lint:' "$FIXTURES/args-changed/ci.yml" \
    && grep -q '^    name: Lint$' "$FIXTURES/args-changed/ci.yml"; then
    pass "args-changed: same map, job id and job name as agree"
else
    fail "args-changed: the fixture no longer keeps agree's map and job name"
fi

# --- the check: failing fixtures -------------------------------------------

expect_finding unit-not-run "rule 3" "unit orphan" "scripts/orphan.sh"
expect_finding neutral-macos "rule 4" "job lint" "macOS leg" "unit lint" "neutral"
expect_finding no-class-macos "rule 4" "job lint" "macOS leg" "unit lint" "linux-bound"
expect_finding per-platform-no-macos "rule 4" "unit suite" "no macOS leg" "job suite"
expect_finding per-platform-no-linux "rule 4" "unit suite" "no Linux leg" "job suite"
expect_finding neutral-no-reason "rule 5" "neutral unit lint" "no reason"
expect_finding neutral-empty-reason "rule 5" "neutral unit lint" "no reason"
expect_finding hosted-only-bad-reason "rule 5" "hosted_only entry 0" "scripts/extra.sh" "flaky"
expect_finding inline-multiline "rule 2" "job lint" "Count files" "multi-line run block"
expect_finding inline-not-script "rule 2" "job lint" "Unit tests" "cargo" "not a repository script"
expect_finding paths-differ "rule 6" "unit lint" "src/**" "docs/**"
expect_finding args-changed "rule 2" "job lint" "scripts/lint.sh --fast" "unit lint" "arguments are not"

# --- the check: a job that runs no unit is not covered, and fails nothing ----

# Only a declared unit's disagreement fails. What the check finds in a job
# that runs no unit is listed as not covered, and the check exits 0.
expect_not_covered uncovered-script "rule 2" "job extra" "scripts/extra.sh" "no unit names"
expect_not_covered uses-only-job "rule 2" "job scan" "runs no unit" "hosted_only"
expect_not_covered no-unit-job "rule 2" "job prepare" "runs no unit" "hosted_only"
# A workflow that gates a pull request through another trigger is read too.
expect_not_covered trigger-pull-request-target "rule 2" "target.yml" "job gate" "inline step"
expect_not_covered trigger-merge-group "rule 2" "queue.yml" "job gate" "scripts/extra.sh --queue" "no unit names"
# The count of what is not covered is printed after the lines.
run_case uncovered-script
case "$OUT" in
    *"check-ci-coverage: 1 not covered"*) pass "uncovered-script: the not-covered lines are counted" ;;
    *) fail "uncovered-script: no count of the not-covered lines: $OUT" ;;
esac
# The gap the rule keeps closed: beside a job that is not covered, a step of
# a declared unit given another argument, with the map left alone, still
# fails, and the finding names the unit.
ROOT=$(build uncovered-script)
sed 's|run: scripts/lint.sh.*|run: scripts/lint.sh --edited|' "$FIXTURES/uncovered-script/ci.yml" > "$ROOT/.github/workflows/ci.yml"
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>/dev/null) || RC=$?
EDITED=$(printf '%s\n' "$OUT" | grep '^check-ci-coverage: rule 2: .*scripts/lint.sh --edited.*unit lint')
case "$RC:$OUT" in
    1:*"check-ci-coverage: not covered: rule 2: "*"job extra"*)
        if [ -n "$EDITED" ]; then
            pass "a step of a declared unit given another argument exits 1 naming the unit, beside a job that is not covered"
        else
            fail "an edited step of a declared unit is not a finding naming the unit: $OUT"
        fi ;;
    *) fail "an edited step of a declared unit beside a job that is not covered: exit $RC, want 1: $OUT" ;;
esac

# --- the check: a matched step that runs under other conditions than its unit

# A variable the workflow, the job or the step sets reaches the hosted
# command, so the unit has to declare it with the same value.
expect_finding env-workflow "rule 2" "job lint" "STRICT=1" "workflow env" "unit lint"
expect_finding env-job "rule 2" "job lint" "STRICT=1" "job env" "unit lint"
expect_finding env-step "rule 2" "job lint" "STRICT=1" "step env" "unit lint"
expect_finding env-value-differs "rule 2" "job lint" "STRICT=1" "step env" "unit lint declares STRICT=0"
expect_pass env-declared
expect_finding shell-override "rule 2" "job lint" "shell: sh" "scripts/lint.sh --all"
expect_finding matrix-extra-dimension "rule 4" "job lint" "unit lint" "matrix" "node"
expect_finding matrix-windows "rule 4" "job suite" "unit suite" "windows-latest"
expect_finding setup-unpinned "rule 2" "job lint" "actions/setup-python@v5" "python" "pins no"
expect_finding setup-version-differs "rule 2" "job lint" "actions/setup-python@v5" "3.11" "python3" "3.12.3"
expect_finding setup-version-prefix "rule 2" "job lint" "actions/setup-python@v5" "3.12," "python3 at 3.12.3" "exactly the pin"
expect_pass setup-pinned
# The other direction: what the unit declares, the hosted step has to set.
expect_finding env-unit-only "rule 2" "job lint" "unit lint" "STRICT=1" "its env" "sets STRICT"
expect_finding env-local-ci-only "rule 2" "job lint" "unit lint" "MODE=ci" "local_ci.env" "sets MODE"
# A default shell reaches the step from the job or the workflow, the nearer
# one winning, and the finding says where it came from.
expect_finding shell-job-default "rule 2" "job lint" "shell: sh" "defaults.run.shell of the job" "scripts/lint.sh --all"
expect_finding shell-workflow-default "rule 2" "job lint" "shell: bash" "defaults.run.shell of the workflow" "scripts/lint.sh --all"
expect_finding shell-step-over-default "rule 2" "job lint" "shell: pwsh" "the step" "scripts/lint.sh --all"
# A job's container is the unit's, and a unit has no service beside it.
expect_finding container-job "rule 2" "job lint" "unit lint" "ghcr.io/example/build:latest" "no container"
expect_finding container-differs "rule 2" "job lint" "unit lint" "sha256:2222" "sha256:1111"
expect_finding container-unit-only "rule 2" "job lint" "unit lint" "no container" "declares the container" "sha256:1111"
expect_pass container-declared
expect_finding services-job "rule 2" "job lint" "unit lint" "services" "db"
expect_finding local-action "rule 2" "job lint" "step 2" "./.github/actions/prepare" "local action"
expect_finding setup-no-version "rule 2" "job lint" "actions/setup-python@v5" "no -version key" "python3"
expect_finding setup-version-file "rule 2" "job lint" "actions/setup-python@v5" "python-version-file" "does not read"
expect_finding matrix-expression "rule 4" "job lint" "unit lint" "matrix" "one expression"
expect_pass runner-exempt-labels

# --- the check: what a job does around its unit ------------------------------

# The runner starts a unit from a fresh checkout and runs the setup the unit
# declares before it, so a command a hosted job runs before its unit that is
# not that setup is a finding, and so is a job that runs two units: the second
# starts from what the first left.
expect_finding setup-before-unit "rule 2" "job lint" "step 2" "scripts/install.sh" "before unit lint" "declares no setup command at that place"
expect_finding two-units-job "rule 2" "job checks" "more than one unit" "lint" "test"

# --- the check: a unit's setup -----------------------------------------------

# The steps before a unit are exactly the unit's setup, in the map's order.
expect_pass setup-ordered
expect_finding setup-missing "rule 2" "job lint" "unit lint declares the setup command scripts/install.sh" "does not run it before the unit"
expect_finding setup-out-of-order "rule 2" "job lint" 'step "Build"' "scripts/extra.sh before unit lint" "declares the setup command scripts/install.sh --tools there"
expect_finding setup-out-of-order "rule 2" "job lint" 'step "Install the tools"' "scripts/install.sh --tools before unit lint" "declares the setup command scripts/extra.sh there"
# A setup command is the setup of the unit that declares it: after a unit, or
# before another one, it is a finding.
expect_finding setup-after-unit "rule 2" "job lint" 'step "Install"' "a setup command of a unit" "not before that unit"
# A hosted job with a step before its unit that the unit does not declare: one
# more command than the setup holds.
ROOT=$(build setup-ordered)
cat > "$ROOT/.github/workflows/ci.yml" <<'EOF'
name: CI
on:
  pull_request:
jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: scripts/install.sh --tools
      - run: scripts/extra.sh
      - name: Warm the cache
        run: scripts/test.sh --warm
      - name: Lint
        run: scripts/lint.sh --all
EOF
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>/dev/null) || RC=$?
case "$RC:$OUT" in
    1:*'step "Warm the cache" runs scripts/test.sh --warm before unit lint'*"declares no setup command at that place"*)
        pass "a hosted job with an undeclared step after the unit's setup and before the unit is reported" ;;
    *) fail "an undeclared earlier step: exit $RC: $OUT" ;;
esac
# The map's own setup list is gone: a unit declares its setup.
ROOT=$(build agree)
jq '.local_ci.setup = [["scripts/install.sh"]]' "$FIXTURES/agree/map.json" > "$ROOT/.claude/shirabe-extensions/verification-map.json"
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
case "$RC:$OUT" in
    2:*"local_ci.setup is not read: a unit declares its own setup"*) pass "local_ci.setup is refused, naming a unit's setup" ;;
    *) fail "local_ci.setup: exit $RC: $OUT" ;;
esac

# A job that runs a unit uses only the listed actions before it, and gives
# them only the listed `with` keys.
expect_finding uses-unlisted-installer "rule 2" "job lint" "step 2" "example/install-tool@v1" "before unit lint" "not one of the actions"
expect_finding uses-codegen "rule 2" "job lint" "step 2" "example/generate-code@v2" "before unit lint" "not one of the actions"
expect_finding checkout-ref "rule 2" "job lint" "step 1" "actions/checkout@v4" "with ref" "before unit lint"
expect_finding checkout-submodules "rule 2" "job lint" "step 1" "actions/checkout@v4" "with submodules" "before unit lint"
expect_finding checkout-lfs "rule 2" "job lint" "step 1" "actions/checkout@v4" "with lfs" "before unit lint"
# The listed actions with the listed keys.
expect_pass uses-listed
# An action after the unit is held to the same list: it runs in the unit's
# job, and one that fails there fails the hosted job where the local run
# passes.
expect_finding uses-after-unit "rule 2" "job lint" "step 3" "example/upload-report@v1" "after unit lint" "not one of the actions"
# A tool's probe is a program on the search path or an absolute path, never a
# script of the tree the check reads.
ROOT=$(build setup-pinned)
jq '.tools.python3.probe = ["scripts/probe.sh", "--version"]' "$FIXTURES/setup-pinned/map.json" \
    > "$ROOT/.claude/shirabe-extensions/verification-map.json"
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
case "$RC:$OUT" in
    2:*"tool python3: probe"*"scripts/probe.sh"*"path inside the tested tree"*) pass "a tool whose probe is a tree-relative path is refused" ;;
    *) fail "a tree-relative probe: exit $RC: $OUT" ;;
esac

# A hosted_only entry accounts for a job that runs no unit.
ROOT=$(build no-unit-job)
jq '.hosted_only = [{"match": {"workflow": ".github/workflows/ci.yml", "job": "prepare"}, "reason": "clean-install"}]' \
    "$FIXTURES/no-unit-job/map.json" > "$ROOT/.claude/shirabe-extensions/verification-map.json"
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
if [ "$RC" -eq 0 ]; then
    pass "no-unit-job: a hosted_only entry accounts for the job"
else
    fail "no-unit-job with a hosted_only entry: the drift check exits $RC: $OUT"
fi

# A failing fixture reports its own finding and no other: one finding each
# for the cases built to break one rule once.
for name in uncovered-script unit-not-run neutral-macos per-platform-no-macos \
    per-platform-no-linux neutral-no-reason hosted-only-bad-reason inline-multiline \
    inline-not-script paths-differ env-workflow env-job env-step env-value-differs \
    shell-override matrix-extra-dimension matrix-windows setup-unpinned \
    setup-version-differs setup-version-prefix uses-only-job no-unit-job trigger-pull-request-target \
    trigger-merge-group env-unit-only env-local-ci-only shell-job-default \
    shell-workflow-default shell-step-over-default container-job container-differs \
    container-unit-only services-job local-action setup-no-version setup-version-file \
    matrix-expression setup-before-unit two-units-job uses-unlisted-installer \
    uses-codegen checkout-ref checkout-submodules checkout-lfs uses-after-unit \
    setup-missing setup-after-unit; do
    run_case "$name"
    count=$(printf '%s\n' "$OUT" | grep -c -E '^check-ci-coverage: (not covered: )?rule ')
    if [ "$count" -eq 1 ]; then
        pass "$name: one finding, not several"
    else
        fail "$name: $count findings, want 1: $OUT"
    fi
done

# --- the check: a unit is bound to its job -----------------------------------

# A step that names a unit's script is that unit's step, however it starts
# the script: through a shell, or with other arguments. The original job's
# step is edited so that it no longer reads as the unit's `run`, and another
# job runs the unit unchanged; the edited step is still a finding naming the
# unit.
# other_job <root> <workflow file name> <trigger>: a second workflow whose
# one job runs agree's unit as the map declares it.
other_job() {
    cat > "$1/.github/workflows/$2" <<EOF
name: Other
on: [$3]
jobs:
  elsewhere:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: scripts/install.sh
      - run: scripts/lint.sh --all
EOF
}
# edited_job <root> <the step's run line>: agree's workflow with the unit's
# step replaced.
edited_job() {
    cat > "$1/.github/workflows/ci.yml" <<EOF
name: CI
on:
  pull_request:
jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Lint
        run: $2
EOF
}
# bound <what> <text>...: the check on $ROOT exits 1 with one finding line
# that holds every <text>.
bound() {
    local what=$1 want ok found=0 line
    shift
    RC=0
    OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>/dev/null) || RC=$?
    while IFS= read -r line; do
        ok=1
        case "$line" in "check-ci-coverage: rule "*) ;; *) ok=0 ;; esac
        for want in "$@"; do
            case "$line" in *"$want"*) ;; *) ok=0 ;; esac
        done
        [ "$ok" -eq 1 ] && found=1
    done <<EOF
$OUT
EOF
    if [ "$RC" -eq 1 ] && [ "$found" -eq 1 ]; then pass "$what"
    else fail "$what: exit $RC, want 1 with a finding holding ($*): $OUT"; fi
}
ROOT=$(build agree)
edited_job "$ROOT" "bash scripts/lint.sh --strict"
other_job "$ROOT" other.yml pull_request
bound "a unit's script run through bash in its own job is a finding naming the unit, though another pull-request job runs the unit" \
    "rule 2" "ci.yml: job lint" "unit lint" "scripts/lint.sh"
ROOT=$(build agree)
edited_job "$ROOT" "sh ./scripts/lint.sh --all"
other_job "$ROOT" other.yml pull_request
bound "a unit's script run through sh with a leading ./ is a finding naming the unit" \
    "rule 2" "ci.yml: job lint" "unit lint" "scripts/lint.sh"
ROOT=$(build agree)
edited_job "$ROOT" "bash scripts/lint.sh --strict"
other_job "$ROOT" queue.yml merge_group
bound "the same edit is a finding when the unchanged unit is in a workflow only merge_group starts" \
    "rule 2" "ci.yml: job lint" "unit lint" "scripts/lint.sh"
# A workflow no pull request starts does not count as running the unit: the
# merge queue's run comes after the pull request's checks.
ROOT=$(build agree)
rm -f "$ROOT/.github/workflows/ci.yml"
other_job "$ROOT" queue.yml merge_group
bound "a unit only a merge_group workflow runs is run by no pull-request job" \
    "rule 3" "unit lint" "no pull-request job runs"
ROOT=$(build agree)
rm -f "$ROOT/.github/workflows/ci.yml"
other_job "$ROOT" target.yml pull_request_target
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
if [ "$RC" -eq 0 ]; then pass "a unit a pull_request_target workflow runs is run by a pull-request job"
else fail "a unit in a pull_request_target workflow: exit $RC: $OUT"; fi

# --- the check: a unit of a suite-list entry ----------------------------------

# A unit whose run is `scripts/run-suites.sh --list <file> --only <entry>` is
# run by the job whose step runs that list. The runner variables and a value
# the event gives (an expression) are not the entry's to declare, an inline
# step that prepares the runner is only listed, and so is an entry on pull
# requests that no unit names. The report step runs nothing.
expect_not_covered list-agree "rule 2" "job checks" "entry spare" "scripts/ci/checks.list" "no unit names it"
run_case list-agree
case "$OUT" in
    *"nightly"*) fail "list-agree: an entry that runs on no pull request is listed: $OUT" ;;
    *) pass "list-agree: an entry that runs on no pull request is not listed" ;;
esac
case "$OUT" in
    *"Give git an identity"*)
        fail "list-agree: the step its units declare in list_setup is still reported: $OUT" ;;
    *) pass "list-agree: an inline step before the list that the units declare in list_setup is no finding" ;;
esac
case "$OUT" in
    *"3 unit(s) agree with the 1 job(s) that run a unit"*) pass "list-agree: the closing line counts the list's job as one that runs a unit" ;;
    *) fail "list-agree: the closing line: $OUT" ;;
esac
OUT=$("$BASH_BIN" "$CHECK" --root "$(build list-agree)" --table 2>&1)
LT=$(printf '\t')
if grep -qF "${LT}Run the checks${LT}-${LT}bash scripts/run-suites.sh --list scripts/ci/checks.list${LT}list${LT}" <<<"$OUT"; then
    pass "--table marks the step that runs a list"
else
    fail "--table does not mark the list's step: $OUT"
fi

# list_ci <root> <job lines> <steps before the list's> <list step lines>
#         <runs-on> <pull_request lines>: list-agree's workflow, with lines
# added to the job, steps added before the list's step, keys added to that
# step, another runner, and keys under the pull_request trigger.
list_ci() {
    cat > "$1/.github/workflows/ci.yml" <<EOF
name: Checks
on:
  pull_request:
$6
jobs:
  checks:
    runs-on: ${5:-ubuntu-latest}
$2
    steps:
      - uses: actions/checkout@v4
      - name: Give git an identity
        run: |
          git config --global user.email ci@example.com
          git config --global user.name ci
$3
      - name: Run the checks
        run: bash scripts/run-suites.sh --list scripts/ci/checks.list
$4
EOF
}
# list_map <jq program>: list-agree's map through the program, into $ROOT.
list_map() {
    jq "$1" "$FIXTURES/list-agree/map.json" > "$ROOT/.claude/shirabe-extensions/verification-map.json"
}

ROOT=$(build list-agree)
list_ci "$ROOT" "" "" "" "" ""
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
if [ "$RC" -eq 0 ]; then pass "list_ci with nothing added agrees, as list-agree does"
else fail "list_ci with nothing added: exit $RC: $OUT"; fi

ROOT=$(build list-agree)
list_map '.coverage[0].run[4] = "gone"'
bound "a unit naming an entry the list does not hold is a finding" "rule 3" "unit lint" "gone" "scripts/ci/checks.list does not hold"
ROOT=$(build list-agree)
list_map '.coverage[0].run[4] = "nightly"'
bound "a unit naming an entry that does not run on pull requests is a finding" "rule 3" "unit lint" "nightly" "leave out pr"
ROOT=$(build list-agree)
sed 's|ci/checks.list|ci/other.list|' "$FIXTURES/list-agree/ci.yml" > "$ROOT/.github/workflows/ci.yml"
bound "a unit whose list no pull-request job runs is a finding" "rule 3" "unit lint" "no pull-request job runs" "scripts/ci/checks.list"
ROOT=$(build list-agree)
printf 'broken line\n' >> "$ROOT/scripts/ci/checks.list"
bound "a unit whose list the runner refuses is a finding" "rule 3" "unit lint" "refuses" "not 'name | events | paths | flags | command'"
ROOT=$(build list-agree)
list_map '.coverage[0].run = ["bash"] + .coverage[0].run | del(.coverage[0].list_setup)'
bound "a list-entry unit written behind bash is a finding" "rule 3" "unit lint" "without bash"
ROOT=$(build list-agree)
list_map '.coverage[1].paths = ["docs/*.md", "scripts/test.sh"]'
bound "a unit whose paths are not its entry's is a finding" "rule 6" "unit docs" "docs/**.md" "scripts/ci/checks.list" ".github/workflows/**"
ROOT=$(build list-agree)
list_map '.coverage[0].paths = ["src/**"]'
bound "a unit with paths, for an entry whose paths are *, is a finding" "rule 6" "unit lint" "src/**" "none"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "" "" "" "    paths: ['docs/**']"
bound "a list run by a workflow with a path filter of its own is a finding" "rule 6" "unit lint" "path filter" "docs/**"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "" '        env:
          STRICT: "1"' "" ""
bound "a variable the list step is given with a value in the file is held to the unit's env" "rule 2" "job checks" "unit lint" "STRICT=1"
ROOT=$(build list-agree)
list_map '.coverage[0].env = {"CI_BASE_SHA": "origin/main"}'
cp "$FIXTURES/list-agree/ci.yml" "$ROOT/.github/workflows/ci.yml"
bound "a variable the unit declares and the list step gives as an expression is a finding" "rule 2" "job checks" "unit lint" "CI_BASE_SHA" "declares CI_BASE_SHA=origin/main"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "" "        shell: bash" "" ""
bound "a shell on the list's step is a finding naming the unit" "rule 2" "job checks" "shell: bash" "unit lint"
ROOT=$(build list-agree)
list_ci "$ROOT" "    container: ghcr.io/example/build:latest" "" "" "" ""
bound "a container on the list's job is a finding naming the unit" "rule 2" "job checks" "unit lint" "no container"
ROOT=$(build list-agree)
list_ci "$ROOT" "    services:
      db:
        image: postgres" "" "" "" ""
bound "services beside the list's job are a finding" "rule 2" "job checks" "services" "db"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "      - uses: example/install-tool@v1" "" "" ""
bound "an action off the list in the list's job is a finding" "rule 2" "job checks" "example/install-tool@v1" "not one of the actions"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "      - uses: actions/checkout@v4
        with:
          ref: other" "" "" ""
bound "a listed action given a key off the list in the list's job is a finding" "rule 2" "job checks" "with ref"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "      - uses: ./.github/actions/prepare" "" "" ""
bound "a local action in the list's job is a finding" "rule 2" "job checks" "local action"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "      - uses: actions/setup-python@v5
        with:
          python-version: '3.12'" "" "" ""
bound "a setup action for a tool the map does not pin, in the list's job, is a finding" "rule 2" "job checks" "actions/setup-python@v5" "pins no"
# A cache under the runner's temporary directory holds tools, never tested
# content, so it may come before a unit; a cache anywhere else, or given
# another key, may not.
# agrees <what>: the check on $ROOT exits 0.
agrees() {
    RC=0
    OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
    if [ "$RC" -eq 0 ]; then pass "$1"; else fail "$1: exit $RC, want 0: $OUT"; fi
}
ROOT=$(build list-agree)
list_ci "$ROOT" "" "      - uses: actions/cache@v4
        with:
          path: \${{ runner.temp }}/yq-bin
          key: yq-\${{ hashFiles('x') }}
          restore-keys: yq-" "" "" ""
agrees "a cache of a directory under runner.temp before the list's step agrees"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "      - uses: actions/cache@v4
        with:
          path: |
            \${{ runner.temp }}/yq-bin
            target
          key: k" "" "" ""
bound "a cache of a path outside runner.temp is a finding" "rule 2" "job checks" "actions/cache@v4" "target" "runner.temp"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "      - uses: actions/cache@v4
        with:
          path: \${{ runner.temp }}/x
          key: k
          enableCrossOsArchive: true" "" "" ""
bound "a cache given a key off the list is a finding" "rule 2" "job checks" "actions/cache@v4" "with enableCrossOsArchive"
ROOT=$(build agree)
cat > "$ROOT/.github/workflows/ci.yml" <<'EOF'
name: CI
on:
  pull_request:
jobs:
  lint:
    name: Lint
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: scripts/install.sh
      - name: Lint
        run: scripts/lint.sh --all
      - uses: actions/cache@v4
        with:
          path: ${{ runner.temp }}/x
          key: k
EOF
bound "a cache after the unit is a finding: it is allowed before a unit only" "rule 2" "job lint" "actions/cache@v4" "after unit lint"

# The suites setup action, given jq and yq alone, may come before a unit;
# the yq it installs is the map's pin, read from the action in the tree.
# suites_action <root> <version line> [<checksum line>]: the action file,
# with that YQ_VERSION and that YQ_SHA256 (by default the checksum of the
# Linux x86-64 download the map's yq pin provisions from, $YQ_SHA).
YQ_SHA=0fb28c6680193c41b364193d0c0fc4a03177aecde51cfc04d506b1517158c2fb
suites_action() {
    mkdir -p "$1/.github/actions/setup-suites"
    printf 'name: Set up suites\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      env:\n%s\n%s\n      run: echo\n' "$2" \
        "${3-        YQ_SHA256: $YQ_SHA}" \
        > "$1/.github/actions/setup-suites/action.yml"
}
SUITES_STEP="      - uses: ./.github/actions/setup-suites
        with:
          jq: 'true'
          yq: 'true'"
# The yq pin, with the linux-x86_64 download the local run provisions it from:
# the same file the suites setup action checks with YQ_SHA256.
YQ_TOOL='{"version": "4.47.1", "probe": ["yq", "--version"], "provision": {"linux-x86_64": {"url": "https://github.com/mikefarah/yq/releases/download/v4.47.1/yq_linux_amd64", "sha256": "'"$YQ_SHA"'"}}}'
YQ_PIN='.tools = {"yq": '"$YQ_TOOL"'}'
ROOT=$(build list-agree)
list_map "$YQ_PIN"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
agrees "the suites setup action with jq and yq, and yq pinned at its version, agrees"
ROOT=$(build list-agree)
list_map '.tools = {"yq": {"version": "4.40.0", "probe": ["yq", "--version"]}}'
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
bound "the suites setup action's yq at another version than the pin is a finding" "rule 2" "job checks" "setup-suites" "4.47.1" "pins yq at 4.40.0"
# The action checks its download with YQ_SHA256, and the local run
# provisions yq from the pin's linux-x86_64 download: the two are one file.
ROOT=$(build list-agree)
list_map "$YQ_PIN"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1" "        YQ_SHA256: $(printf '%064d' 0)"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
bound "the suites setup action's YQ_SHA256 other than the pin's linux-x86_64 download sha256 is a finding" "rule 2" "job checks" "setup-suites" "$(printf '%064d' 0)" "$YQ_SHA"
ROOT=$(build list-agree)
list_map '.tools = {"yq": {"version": "4.47.1", "probe": ["yq", "--version"]}}'
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
bound "the suites setup action's yq, with no linux-x86_64 download in the pin's provision, is a finding" "rule 2" "job checks" "setup-suites" "no linux-x86_64 download"
ROOT=$(build list-agree)
list_map "$YQ_PIN"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1" ""
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
bound "the suites setup action with no YQ_SHA256 line is a finding" "rule 2" "job checks" "setup-suites" "no YQ_SHA256 line"
# The macOS arm64 download is one file in both places too: the action checks
# it with YQ_SHA256_DARWIN_ARM64, and the pin's darwin-arm64 download has the
# same sha256. Either side alone, or two digests, is a finding.
YQ_SHA_MAC=99aae3a7c9ddfe76bb339f0e7acd8224324b6527436fb6a5d890079bf5fcc590
YQ_PIN_MAC="$YQ_PIN"' | .tools.yq.provision["darwin-arm64"] = {"url": "https://github.com/mikefarah/yq/releases/download/v4.47.1/yq_darwin_arm64", "sha256": "'"$YQ_SHA_MAC"'"}'
YQ_SUMS="        YQ_SHA256: $YQ_SHA
        YQ_SHA256_DARWIN_ARM64: "
ROOT=$(build list-agree)
list_map "$YQ_PIN_MAC"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1" "$YQ_SUMS$YQ_SHA_MAC"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
agrees "the suites setup action's macOS yq digest, the same as the pin's darwin-arm64 download, agrees"
ROOT=$(build list-agree)
list_map "$YQ_PIN_MAC"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1" "$YQ_SUMS$(printf '%064d' 0)"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
bound "the suites setup action's macOS yq digest other than the pin's darwin-arm64 download sha256 is a finding" "rule 2" "job checks" "setup-suites" "darwin-arm64" "$(printf '%064d' 0)" "$YQ_SHA_MAC"
ROOT=$(build list-agree)
list_map "$YQ_PIN_MAC"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
bound "the suites setup action with no macOS yq digest, and a pin that has one, is a finding" "rule 2" "job checks" "setup-suites" "no YQ_SHA256_DARWIN_ARM64 line" "$YQ_SHA_MAC"
ROOT=$(build list-agree)
list_map "$YQ_PIN"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1" "$YQ_SUMS$YQ_SHA_MAC"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
bound "the suites setup action with a macOS yq digest, and a pin with no darwin-arm64 download, is a finding" "rule 2" "job checks" "setup-suites" "$YQ_SHA_MAC" "no download"
ROOT=$(build list-agree)
list_map "$YQ_PIN"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
agrees "the suites setup action with no macOS yq digest, and a pin with no darwin-arm64 download, agrees"
ROOT=$(build list-agree)
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
bound "the suites setup action's yq with no pin is a finding" "rule 2" "job checks" "setup-suites" "pins no yq"
ROOT=$(build list-agree)
list_map "$YQ_PIN"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
bound "the suites setup action's yq, with no action file to read, is a finding" "rule 2" "job checks" "setup-suites" "could not read"
ROOT=$(build list-agree)
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
list_ci "$ROOT" "" "      - uses: ./.github/actions/setup-suites
        with:
          jq: 'true'" "" "" ""
agrees "the suites setup action with jq alone needs no pin"
ROOT=$(build list-agree)
list_map "$YQ_PIN"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
list_ci "$ROOT" "" "      - uses: ./.github/actions/setup-suites
        with:
          yq: 'true'
          shirabe: 'true'" "" "" ""
bound "the suites setup action given another input is a finding" "rule 2" "job checks" "local action" "setup-suites"

# Three more inputs of the suites setup action may come before a unit, each
# only for a unit that declares it in its suites_inputs, so the allowance is
# the unit's own statement and never a blanket one:
#   rust         installs the stable toolchain, and rustup then switches to
#                the channel rust-toolchain.toml names the first time cargo
#                runs in the tree. The compiler a unit gets is that channel's,
#                so the map pins rustc at it: a pin at another version, no
#                pin, no rust-toolchain.toml and a channel that is no version
#                (stable moves) are findings.
#   cargo-cache  restores $HOME/.cargo and target before the unit. Cargo checks
#                every artifact against a fingerprint before it reuses it: a
#                registry crate by its version and checksum from Cargo.lock,
#                a workspace crate by the times of its sources, which a fresh
#                checkout writes after any cached build, so cargo rebuilds
#                them. The cache changes how long a build takes, not what it
#                builds.
#   koto         installs the newest koto at or above the floor, which no pin
#                can stand for, and the local run has whatever koto the
#                unit's search path holds, often none. So the unit declares
#                the input only when its reason says its result does not
#                depend on koto.
# `shirabe` and `tsuku` stay off the list: each puts a program on PATH that a
# unit could run in place of the tree's own.
RUST_PIN='.tools = {"yq": '"$YQ_TOOL"', "rustc": {"version": "1.95.0", "probe": ["rustc", "+1.95.0", "--version"]}}
  | .coverage |= map(.suites_inputs = ["rust", "cargo-cache", "koto"] | .tools = ["rustc"])'
RUST_STEP="      - uses: ./.github/actions/setup-suites
        with:
          jq: 'true'
          yq: 'true'
          rust: 'true'
          cargo-cache: 'true'
          koto: 'true'"
# rust_toolchain <root> <channel line>: the tree's rust-toolchain.toml.
rust_toolchain() {
    printf '[toolchain]\n%s\nprofile = "minimal"\n' "$2" > "$1/rust-toolchain.toml"
}
ROOT=$(build list-agree)
list_map "$RUST_PIN"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
rust_toolchain "$ROOT" 'channel = "1.95.0"'
list_ci "$ROOT" "" "$RUST_STEP" "" "" ""
agrees "the suites setup action with rust, cargo-cache and koto, each declared by every unit and rustc pinned at the toolchain file's channel, agrees"
ROOT=$(build list-agree)
list_map "$RUST_PIN"' | .coverage[1].suites_inputs = ["rust", "koto"]'
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
rust_toolchain "$ROOT" 'channel = "1.95.0"'
list_ci "$ROOT" "" "$RUST_STEP" "" "" ""
bound "a suites setup input a unit does not declare in suites_inputs is a finding naming the unit" "rule 2" "job checks" "unit docs" "cargo-cache" "suites_inputs"
ROOT=$(build list-agree)
list_map "$RUST_PIN"' | .tools.rustc.version = "1.94.0"'
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
rust_toolchain "$ROOT" 'channel = "1.95.0"'
list_ci "$ROOT" "" "$RUST_STEP" "" "" ""
bound "rust with rustc pinned at another version than the toolchain file's channel is a finding" "rule 2" "job checks" "rust-toolchain.toml" "1.95.0" "pins rustc at 1.94.0"
ROOT=$(build list-agree)
list_map "$RUST_PIN"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
list_ci "$ROOT" "" "$RUST_STEP" "" "" ""
bound "rust with no rust-toolchain.toml in the tree is a finding" "rule 2" "job checks" "rust-toolchain.toml" "stable"
ROOT=$(build list-agree)
list_map "$RUST_PIN"
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
rust_toolchain "$ROOT" 'channel = "stable"'
list_ci "$ROOT" "" "$RUST_STEP" "" "" ""
bound "rust with a toolchain channel that is no version is a finding" "rule 2" "job checks" "rust-toolchain.toml" "stable"
ROOT=$(build list-agree)
list_map "$RUST_PIN"' | del(.tools.rustc) | .coverage |= map(.tools = [])'
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
rust_toolchain "$ROOT" 'channel = "1.95.0"'
list_ci "$ROOT" "" "$RUST_STEP" "" "" ""
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
case "$RC:$OUT" in
    2:*"suites_inputs"*"rustc"*) pass "a unit that declares rust in suites_inputs and names no rustc tool is refused" ;;
    *) fail "rust in suites_inputs with no rustc tool: exit $RC: $OUT" ;;
esac
ROOT=$(build list-agree)
list_map "$RUST_PIN"' | .coverage[0].suites_inputs = ["rust", "shirabe"]'
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
case "$RC:$OUT" in
    2:*"unit lint: suites_inputs"*) pass "suites_inputs naming an input off the list is refused" ;;
    *) fail "suites_inputs with shirabe: exit $RC: $OUT" ;;
esac
ROOT=$(build agree)
jq '.coverage[0].suites_inputs = ["koto"]' "$FIXTURES/agree/map.json" > "$ROOT/.claude/shirabe-extensions/verification-map.json"
cat > "$ROOT/.github/workflows/ci.yml" <<'EOF'
name: CI
on:
  pull_request:
jobs:
  lint:
    name: Lint
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: ./.github/actions/setup-suites
        with:
          koto: 'true'
      - run: scripts/install.sh
      - name: Lint
        run: scripts/lint.sh --all
EOF
agrees "a plain unit that declares koto, in a job whose suites setup installs koto before it, agrees"

ROOT=$(build list-agree)
list_ci "$ROOT" "" "" "" "macos-latest" ""
bound "a list's job on macOS runs only per-platform units" "rule 4" "job checks" "macOS leg" "unit lint"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "" "        working-directory: sub" "" ""
bound "a list's step that sets a working directory is a finding" "rule 2" "job checks" "working directory"

# The run: steps before the list's step are held as the steps before a
# unit's are: each is a setup command of the unit or a step its list_setup
# declares, in order, and nothing the unit declares is left out.
ROOT=$(build list-agree)
list_ci "$ROOT" "" '      - name: Point git elsewhere
        run: |
          echo "SUITE_EVENT=push" >> "$GITHUB_ENV"
          git config --global core.hooksPath /tmp' "" "" ""
bound "an undeclared inline step before the list's step is a finding naming the unit" "rule 2" "job checks" 'step "Point git elsewhere"' "before the list" "unit lint"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "      - run: scripts/extra.sh" "" "" ""
bound "an undeclared command before the list's step is a finding naming the unit" "rule 2" "job checks" "scripts/extra.sh" "before the list" "unit docs"
ROOT=$(build list-agree)
list_map '.coverage |= map(.setup = [["scripts/extra.sh"]])'
list_ci "$ROOT" "" "      - run: scripts/extra.sh" "" "" ""
agrees "a command before the list's step that each unit declares as setup agrees"
ROOT=$(build list-agree)
sed 's|user.name ci|user.name someone|' "$FIXTURES/list-agree/ci.yml" > "$ROOT/.github/workflows/ci.yml"
bound "a declared list_setup step whose text changed is a finding" "rule 2" "job checks" 'step "Give git an identity"' "unit lint"
ROOT=$(build list-agree)
list_map '.coverage |= map(.list_setup += [{"run": "echo more"}])'
bound "a list_setup step the job does not run is a finding" "rule 2" "job checks" "unit lint" "list_setup" "echo more" "does not run it"
ROOT=$(build list-agree)
list_map '.coverage |= map(.list_setup = [{"run": (.list_setup[0].run), "env": {"X": "1"}}])'
bound "a list_setup step declared with an env the step does not have is a finding" "rule 2" "job checks" "unit lint" "list_setup"
ROOT=$(build list-agree)
list_map '.coverage[0].list_setup = "git config"'
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
case "$RC:$OUT" in
    2:*"unit lint: list_setup"*) pass "a list_setup that is not a list of steps is refused" ;;
    *) fail "a malformed list_setup: exit $RC: $OUT" ;;
esac
ROOT=$(build agree)
jq '.coverage[0].list_setup = [{"run": "true"}]' "$FIXTURES/agree/map.json" > "$ROOT/.claude/shirabe-extensions/verification-map.json"
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
case "$RC:$OUT" in
    2:*"unit lint: list_setup"*) pass "list_setup on a unit that is no list entry is refused" ;;
    *) fail "list_setup on a plain unit: exit $RC: $OUT" ;;
esac

# The runner's own variables reach no entry, but three of them decide
# whether the entry runs at all on a pull request.
ROOT=$(build list-agree)
list_ci "$ROOT" "" "" '        env:
          SUITE_EVENT: push' "" ""
bound "a literal SUITE_EVENT other than pr on the list step is a finding" "rule 2" "job checks" "unit lint" "SUITE_EVENT=push"
ROOT=$(build list-agree)
list_ci "$ROOT" "    env:
      SUITE_EVENT: push" "" "" "" ""
bound "a literal SUITE_EVENT other than pr on the list's job is a finding" "rule 2" "job checks" "unit lint" "SUITE_EVENT=push" "job env"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "" '        env:
          SUITE_EVENT: pr
          SUITE_READY: "1"' "" ""
agrees "SUITE_EVENT=pr and SUITE_READY=1 on the list step agree"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "" '        env:
          SUITE_READY: "0"' "" ""
bound "a literal SUITE_READY other than 1 is a finding" "rule 2" "job checks" "unit late" "SUITE_READY=0"
ROOT=$(build list-agree)
list_ci "$ROOT" "" "" '        env:
          SUITE_SLICE: 1/2' "" ""
bound "a SUITE_SLICE on the list step is a finding" "rule 2" "job checks" "unit lint" "SUITE_SLICE=1/2"

# A list-entry unit that names yq gets it from the suites setup action with
# yq on.
ROOT=$(build list-agree)
list_map "$YQ_PIN"' | .coverage[0].tools = ["yq"]'
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
list_ci "$ROOT" "" "      - uses: ./.github/actions/setup-suites
        with:
          jq: 'true'" "" "" ""
bound "a list-entry unit naming yq, in a job whose suites setup installs no yq, is a finding" "rule 2" "job checks" "unit lint" "yq"
ROOT=$(build list-agree)
list_map "$YQ_PIN"' | .coverage[0].tools = ["yq"]'
suites_action "$ROOT" "        YQ_VERSION: v4.47.1"
list_ci "$ROOT" "" "$SUITES_STEP" "" "" ""
agrees "a list-entry unit naming yq, in a job whose suites setup installs yq, agrees"

# --- the check: a unit the default branch declares ---------------------------

# The runner hands the check the default branch's map. A unit that map
# declares and the map under test does not is a finding: the commit under
# test can't take a unit out of what is declared.
ROOT=$(build agree)
jq '.coverage = []' "$FIXTURES/agree/map.json" > "$ROOT/.claude/shirabe-extensions/verification-map.json"
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" --default-map "$FIXTURES/agree/map.json" 2>&1) || RC=$?
case "$RC:$OUT" in
    1:*"check-ci-coverage: rule 7: unit lint is declared by the default branch"*)
        pass "a unit the default branch declares and the map under test removes is a finding naming the unit" ;;
    *) fail "a removed unit with --default-map: exit $RC, want 1 naming rule 7 and unit lint: $OUT" ;;
esac
ROOT=$(build agree)
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" --default-map "$FIXTURES/agree/map.json" 2>&1) || RC=$?
if [ "$RC" -eq 0 ]; then pass "a map that keeps the default branch's units agrees with --default-map"
else fail "--default-map with the same units: exit $RC: $OUT"; fi
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" --default-map "$FIXTURES/malformed-map/map.json" 2>&1) || RC=$?
if [ "$RC" -eq 2 ]; then pass "a default-branch map that can't be read exits 2"
else fail "--default-map with a malformed map: exit $RC, want 2: $OUT"; fi

# --- the check: a read that prints nothing is not agreement -------------------

# The findings are read behind a closing line. A jq that prints nothing for
# that one read and exits 0 (killed, or out of disk) leaves no closing line,
# which is a failed read and never "no finding".
REAL_JQ=$(command -v jq)
mkdir -p "$T/quiet-jq"
cat > "$T/quiet-jq/jq" <<EOF
#!/bin/sh
for a in "\$@"; do
    case "\$a" in *'no pull-request job runs'*) exit 0 ;; esac
done
exec "$REAL_JQ" "\$@"
EOF
chmod +x "$T/quiet-jq/jq"
ROOT=$(build args-changed)
RC=0
OUT=$(PATH="$T/quiet-jq:$PATH" "$BASH_BIN" "$CHECK" --root "$ROOT" 2>"$T/stderr") || RC=$?
if [ "$RC" -eq 2 ] && grep -q 'could not compare the workflows with the map' "$T/stderr"; then
    pass "a findings read that prints nothing exits 2, not 0"
else
    fail "a findings read that prints nothing: exit $RC, want 2: $OUT $(cat "$T/stderr")"
fi

# --- the check: what it can't read -----------------------------------------

expect_unreadable malformed-map "coverage is not an array"
expect_unreadable malformed-workflow "steps that are not a list"

ROOT=$(build agree)
printf 'on: [\n' > "$ROOT/.github/workflows/broken.yml"
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>"$T/stderr") || RC=$?
if [ "$RC" -eq 2 ] && [ -z "$OUT" ] && grep -q 'could not read .github/workflows/broken.yml' "$T/stderr"; then
    pass "a workflow that is not YAML: exits 2 naming the file"
else
    fail "a workflow that is not YAML: exit $RC, stdout '$OUT', stderr $(cat "$T/stderr")"
fi

ROOT=$(build agree)
printf '{"schema": "another/v9"}\n' > "$ROOT/.claude/shirabe-extensions/verification-map.json"
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>"$T/stderr") || RC=$?
if [ "$RC" -eq 2 ] && [ -z "$OUT" ] && grep -q 'no usable map' "$T/stderr"; then
    pass "a map the supervisor's loader refuses: exits 2"
else
    fail "a map the supervisor's loader refuses: exit $RC, stdout '$OUT', stderr $(cat "$T/stderr")"
fi

ROOT=$(build agree)
rm -f "$ROOT/.claude/shirabe-extensions/verification-map.json"
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>"$T/stderr") || RC=$?
if [ "$RC" -eq 2 ] && [ -z "$OUT" ]; then
    pass "no map: exits 2"
else
    fail "no map: exit $RC, stdout '$OUT'"
fi

# A workflow no pull request starts is not read: its inline step is no finding.
ROOT=$(build agree)
cat > "$ROOT/.github/workflows/nightly.yml" <<'EOF'
name: Nightly
on:
  schedule:
    - cron: '0 3 * * *'
jobs:
  sweep:
    runs-on: ubuntu-latest
    steps:
      - run: |
          echo one
          echo two
EOF
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
if [ "$RC" -eq 0 ]; then
    pass "a workflow with no pull_request trigger is not read"
else
    fail "a workflow with no pull_request trigger was read: exit $RC: $OUT"
fi

RC=0
OUT=$("$BASH_BIN" "$CHECK" --no-such-option 2>&1) || RC=$?
if [ "$RC" -eq 2 ]; then
    pass "an unknown option: exits 2"
else
    fail "an unknown option: exit $RC, want 2"
fi

# --- the reader ------------------------------------------------------------

# Sourcing it runs nothing and prints nothing.
OUT=$("$BASH_BIN" -c '. "$1"; echo "sourced:$?"' _ "$LIB" 2>&1)
if [ "$OUT" = "sourced:0" ]; then
    pass "the reader sources clean and prints nothing"
else
    fail "sourcing the reader printed: $OUT"
fi

# table <case>: the reader's table for a fixture, through ccov_read.
table() {
    local root
    root=$(build "$1") || return 1
    "$BASH_BIN" -c '. "$1"; shift; ccov_read "$@"' _ "$LIB" "$root" \
        "$root/.claude/shirabe-extensions/verification-map.json" "$root"/.github/workflows/*.yml
}
TAB=$(printf '\t')

OUT=$(table agree 2>&1)
HEADER="workflow${TAB}job${TAB}platforms${TAB}job_if${TAB}step${TAB}step_if${TAB}command${TAB}matched${TAB}class"
if [ "$(printf '%s\n' "$OUT" | sed -n 1p)" = "$HEADER" ]; then
    pass "the table's header names job, step, platforms, conditions and matched unit"
else
    fail "the table's header is: $(printf '%s\n' "$OUT" | sed -n 1p)"
fi
WANT=".github/workflows/ci.yml${TAB}lint${TAB}linux${TAB}-${TAB}Lint${TAB}-${TAB}scripts/lint.sh --all${TAB}lint${TAB}neutral"
if grep -qxF "$WANT" <<<"$OUT"; then
    pass "the table has the covered step with its unit and class"
else
    fail "the table lacks the covered step: $OUT"
fi
WANT=".github/workflows/ci.yml${TAB}lint${TAB}linux${TAB}-${TAB}#2${TAB}-${TAB}./scripts/install.sh${TAB}setup${TAB}-"
if grep -qxF "$WANT" <<<"$OUT"; then
    pass "the table marks a setup command"
else
    fail "the table lacks the setup step: $OUT"
fi

# A unit with no class reads as linux-bound.
OUT=$(table no-class 2>&1)
if grep -q "${TAB}lint${TAB}linux-bound\$" <<<"$OUT"; then
    pass "a unit with no class is read as linux-bound"
else
    fail "a unit with no class is not shown as linux-bound: $OUT"
fi

# Both platforms of a matrix, and a hosted-only job with its reason.
OUT=$(table per-platform 2>&1)
if grep -q "${TAB}suite${TAB}linux,macos${TAB}.*${TAB}suite${TAB}per-platform\$" <<<"$OUT"; then
    pass "a matrix job shows both platforms"
else
    fail "a matrix job's platforms are not both shown: $OUT"
fi
OUT=$(table hosted-only-inline 2>&1)
if grep -q "${TAB}label${TAB}macos${TAB}.*${TAB}hosted-only:write-token${TAB}" <<<"$OUT"; then
    pass "a hosted-only job shows its reason"
else
    fail "a hosted-only job's reason is not shown: $OUT"
fi

# The reader, not the check, says which runner labels are known: the model
# carries the unknown ones for each job.
# unknown_labels <case>: the labels the reader could not place, one line.
unknown_labels() {
    local root
    root=$(build "$1") || return 1
    "$BASH_BIN" -c '. "$1"; root=$2
        ccov_map_load "$root/.claude/shirabe-extensions/verification-map.json" > "$root/map.out" \
            && ccov_workflows_load "$root" "$root/wfs.out" "$root"/.github/workflows/*.yml \
            && ccov_model "$root" "$root/map.out" "$root/wfs.out"' _ "$LIB" "$root" \
        | jq -c '[.jobs[].runners.unknown[]]'
}
OUT=$(unknown_labels matrix-windows 2>&1)
if [ "$OUT" = '["windows-latest"]' ]; then
    pass "the model names the runner label the reader does not know"
else
    fail "the model's unknown labels for matrix-windows are: $OUT"
fi
OUT=$(unknown_labels runner-exempt-labels 2>&1)
if [ "$OUT" = '[]' ]; then
    pass "self-hosted and an architecture label are not unknown runners"
else
    fail "the model's unknown labels for runner-exempt-labels are: $OUT"
fi

# Conditions: a job's `if` and a step's `if` reach the table.
ROOT=$(build agree)
cat > "$ROOT/.github/workflows/ci.yml" <<'EOF'
name: CI
on: [pull_request]
jobs:
  lint:
    if: github.event.pull_request.draft == false
    runs-on: ubuntu-latest
    steps:
      - run: scripts/install.sh
      - name: Lint
        if: always()
        run: scripts/lint.sh --all
EOF
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" --table 2>&1)
if grep -q "${TAB}github.event.pull_request.draft == false${TAB}Lint${TAB}always()${TAB}" <<<"$OUT"; then
    pass "--table prints a job's and a step's condition"
else
    fail "--table lacks the conditions: $OUT"
fi

# The reader fails closed: non-zero, a message on stderr, no table.
for name in malformed-map malformed-workflow; do
    RC=0
    OUT=$(table "$name" 2>"$T/stderr") || RC=$?
    if [ "$RC" -ne 0 ] && [ -z "$OUT" ] && [ -s "$T/stderr" ]; then
        pass "the reader refuses $name with a message and no table"
    else
        fail "the reader on $name: exit $RC, stdout '$OUT', stderr $(cat "$T/stderr")"
    fi
done

# The reader holds the map to the runner's field rules, in the runner's words.
ROOT=$(build agree)
jq '.coverage[0].timeout_secs = 99999' "$FIXTURES/agree/map.json" > "$ROOT/.claude/shirabe-extensions/verification-map.json"
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
case "$RC:$OUT" in
    2:*"unit lint: timeout_secs is not an integer from 1 to 3600"*) pass "a unit field the runner refuses is refused in the same words" ;;
    *) fail "a unit field the runner refuses: exit $RC: $OUT" ;;
esac
jq '.local_ci.env = {"PATH": "/x"}' "$FIXTURES/agree/map.json" > "$ROOT/.claude/shirabe-extensions/verification-map.json"
RC=0
OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
case "$RC:$OUT" in
    2:*"local_ci.env sets PATH"*) pass "a reserved name in local_ci.env is refused" ;;
    *) fail "a reserved name in local_ci.env: exit $RC: $OUT" ;;
esac

# The fixed reasons are the six the schema reference lists.
OUT=$("$BASH_BIN" -c '. "$1"; printf "%s" "$CCOV_HOSTED_ONLY_REASONS"' _ "$LIB")
if [ "$OUT" = "pr-state secret write-token runner-timing clean-install required-check" ]; then
    pass "the fixed hosted_only reasons are the six"
else
    fail "the fixed hosted_only reasons are: $OUT"
fi

# Each fixed reason is accepted.
ROOT=$(build hosted-only-bad-reason)
for reason in pr-state secret write-token runner-timing clean-install required-check; do
    jq --arg r "$reason" '.hosted_only[0].reason = $r' "$FIXTURES/hosted-only-bad-reason/map.json" \
        > "$ROOT/.claude/shirabe-extensions/verification-map.json"
    RC=0
    OUT=$("$BASH_BIN" "$CHECK" --root "$ROOT" 2>&1) || RC=$?
    if [ "$RC" -eq 0 ]; then
        pass "the hosted_only reason $reason is accepted"
    else
        fail "the hosted_only reason $reason: exit $RC: $OUT"
    fi
done

# --- the repository's own map ------------------------------------------------

# The two cargo rows of the verification run are coverage units: a unit with
# a row's id is what run-verification.sh runs through local-ci.sh, and the
# list entry that unit names has to run the row's own command, or a pass of
# one would stand for another check. cargo-test runs the tests not named
# host_shell_ and cargo-test-host-shell runs those that are; libtest's filter
# and --skip both match substrings, so together they run every test once.
REPO_MAP="$SCRIPT_DIR/../.claude/shirabe-extensions/verification-map.json"
REPO_LIST="$SCRIPT_DIR/ci/build-and-test.list"
for row in cargo-test cargo-test-host-shell; do
    ROW_CMD=$(jq -r --arg id "$row" '.commands[$id].run // [] | join(" ")' "$REPO_MAP")
    UNIT_ENTRY=$(jq -r --arg id "$row" '.coverage[] | select(.id == $id) | .run
        | select(.[0:4] == ["scripts/run-suites.sh", "--list", "scripts/ci/build-and-test.list", "--only"]) | .[4]' "$REPO_MAP")
    ENTRY_CMD=$(awk -F ' [|] ' -v n="$UNIT_ENTRY" 'n != "" && $1 == n { print $5 }' "$REPO_LIST")
    if [ -n "$ROW_CMD" ] && [ -n "$UNIT_ENTRY" ] && [ "$ENTRY_CMD" = "$ROW_CMD" ]; then
        pass "the map's $row row has a unit of its id, whose entry $UNIT_ENTRY runs the row's command"
    else
        fail "the map's $row row: unit entry '$UNIT_ENTRY' runs '$ENTRY_CMD', the row runs '$ROW_CMD'"
    fi
done
ROWS_IN_DEFAULT=$(jq -r '[.default[] | select(. == "cargo-test" or . == "cargo-test-host-shell")] | join(" ")' "$REPO_MAP")
if [ "$ROWS_IN_DEFAULT" = "cargo-test cargo-test-host-shell" ]; then
    pass "the map's default runs both cargo rows"
else
    fail "the map's default runs '$ROWS_IN_DEFAULT' of the two cargo rows"
fi

# These entries exit 0 without koto and leave out their koto cases, and a
# local unit's PATH has no koto unless the host happens to provide one. A unit
# for one of them would let a local run sign the entry off, and the hosted job
# would skip cases nobody ran. .claude/shirabe-extensions/README.md, "Suite-list
# entries whose koto cases need the hosted job", has the reasons.
for entry in test-skill-session test-hop-complete test-koto-open@open test-work-on-scripts@step-detail-check test-held-record; do
    ENTRY_CMD=$(awk -F ' [|] ' -v n="$entry" '$1 == n { print $5 }' "$REPO_LIST")
    NAMED_BY=$(jq -r --arg e "$entry" '[.coverage[]
        | select(.run == ["scripts/run-suites.sh", "--list", "scripts/ci/build-and-test.list", "--only", $e]) | .id]
        | join(" ")' "$REPO_MAP")
    if [ -z "$ENTRY_CMD" ]; then
        fail "build-and-test.list has no entry $entry, which this case names"
    elif [ -n "$NAMED_BY" ]; then
        fail "the unit $NAMED_BY can sign off $entry, whose suite passes without koto and leaves out its koto cases"
    else
        pass "no unit names $entry, so no sign-off can make the hosted job skip its koto cases"
    fi
done

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ] || exit 1
exit 0
