#!/usr/bin/env bash
# check-macos-floor-legs_test.sh -- test harness for
# scripts/check-macos-floor-legs.sh.
#
# Usage: bash scripts/check-macos-floor-legs_test.sh
#
# Each case runs the lint over one fixture workflow under
# scripts/check-macos-floor-legs/fixtures/ and checks the exit status and the
# violation it names. The fixtures' headers say what each one pins. Requires
# mikefarah yq v4 and python3, like the lint itself.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/../scripts/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
LINT="$SCRIPT_DIR/check-macos-floor-legs.sh"
FIXTURES="$SCRIPT_DIR/check-macos-floor-legs/fixtures"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-macos-floor-legs-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
ktg_on_exit cleanup

RC=0
OUT=""
# The fixtures call `demo` and `other` suites, which a stand-in runner defines
# through the same --suites and --scripts queries the real one answers.
lint() { # lint <workflow>...
    RC=0
    OUT=$(CHECK_MACOS_FLOOR_RUNNER="$FIXTURES/bin/check-bash-floor.sh" "$LINT" "$@" 2>&1) || RC=$?
}

has() { grep -qF -- "$1" <<<"$OUT"; }
count() { printf '%s\n' "$OUT" | grep -c -- "$1"; }

lint "$FIXTURES/clean.yml"
if [ "$RC" -eq 0 ]; then
    pass "Linux-only bash, the floor runner, an installer pipe and bash -c pass"
else
    fail "clean fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/plain-bash.yml"
if [ "$RC" -eq 1 ] && has 'step "Run tests on both legs": bash skills/demo/scripts/one_test.sh' \
    && has "Homebrew's bash 5"; then
    pass "a suite run with plain bash on the macOS leg fails, naming the step and command"
else
    fail "plain-bash fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/system-bash.yml"
if [ "$RC" -eq 1 ] && has "/bin/bash skills/demo/scripts/one_test.sh" \
    && has "nested bash"; then
    pass "/bin/bash on a harness fails: a nested bash inside it is not on the floor"
else
    fail "system-bash fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/by-path.yml"
if [ "$RC" -eq 1 ] && has ": skills/demo/scripts/one_test.sh" \
    && has "bash scripts/two_test.sh" \
    && has 'step "Run the scan by path": scripts/demo-scan.sh' \
    && has 'step "Run the scan with sudo": scripts/demo-scan.sh' \
    && [ "$(count 'step "')" -eq 4 ]; then
    pass "a suite by path, one chained after cd, and a registered non-test script by path or behind sudo all fail"
else
    fail "by-path fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/linux-limited-floor.yml"
if [ "$RC" -eq 1 ] && has "no floor step" && [ "$(count 'step "')" -eq 1 ]; then
    pass "a floor step limited to Linux by mistake fails as a macOS leg with no floor step"
else
    fail "linux-limited-floor fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/drift.yml"
if [ "$RC" -eq 1 ] && has "skills/demo/scripts/three_test.sh" \
    && has ": scripts/other-scan.sh" \
    && has "in none of its floor suites (demo)" && ! has "assert-koto-floor.sh" \
    && [ "$(count 'step "')" -eq 2 ]; then
    pass "a harness or another suite's script run on Linux but missing from the floor suite fails; a non-floor script passes"
else
    fail "drift fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/weak-floor.yml"
if [ "$RC" -eq 1 ] \
    && has 'job allowed-to-fail: step "(whole job)": no floor step' \
    && has 'job compound-if: step "Run tests with a flag": bash -e skills/demo/scripts/one_test.sh' \
    && has 'job compound-if: step "(whole job)": floor suite nosuch' \
    && has 'job compound-if: step "Run tests on the floor (macOS)": bash skills/demo/scripts/two_test.sh' \
    && ! has "job chained-after-floor" \
    && [ "$(count 'step "')" -eq 4 ]; then
    pass "a floor step allowed to fail, a compound if, bash -e, an unknown suite and a suite chained after a floor call fail; all and a comment pass"
else
    fail "weak-floor fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/not-macos.yml"
if [ "$RC" -eq 0 ]; then
    pass "a Linux-only job, and a macOS job on a push that runs no suite (only names one in a comment), pass"
else
    fail "not-macos fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/runtime-suite.yml"
if [ "$RC" -eq 0 ]; then
    pass "a floor call naming its suite at run time (env var or matrix expression) passes"
else
    fail "runtime-suite fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/no-concurrency.yml"
if [ "$RC" -eq 1 ] && has "no-concurrency.yml: concurrency: the workflow runs shell suites on macOS (job test)" \
    && has "cancel-in-progress: \${{ github.event_name == 'pull_request' }}" \
    && [ "$(count 'step "')" -eq 0 ]; then
    pass "a workflow that runs suites on macOS without the concurrency block fails, naming the block"
else
    fail "no-concurrency fixture (rc=$RC): $OUT"
fi

# A block that differs from #941's, here one that never cancels, fails too.
sed "s/cancel-in-progress: .*/cancel-in-progress: false/" "$FIXTURES/clean.yml" >"$T/weak-concurrency.yml"
lint "$T/weak-concurrency.yml"
if [ "$RC" -eq 1 ] && has "weak-concurrency.yml: concurrency:"; then
    pass "a concurrency block that never cancels a superseded run fails"
else
    fail "weak-concurrency workflow (rc=$RC): $OUT"
fi

# So does the block as it read before the run ID replaced the commit as the
# fallback: on the commit, a push run and a scheduled or dispatched run of one
# workflow share a group, and a third arrival displaces the pending one.
sed "s/|| github\.run_id }}/|| github.sha }}/" "$FIXTURES/clean.yml" >"$T/sha-concurrency.yml"
lint "$T/sha-concurrency.yml"
if grep -qF 'github.sha }}' "$T/sha-concurrency.yml" && [ "$RC" -eq 1 ] \
    && has "sha-concurrency.yml: concurrency:" && has "|| github.run_id }}"; then
    pass "a concurrency block that falls back to the commit SHA fails, naming the run-ID block"
else
    fail "sha-concurrency workflow (rc=$RC): $OUT"
fi

# A workflow with a workflow_call trigger reads github.workflow as its
# caller's, so its block writes its own name out instead.
awk '/^  pull_request:$/ { print "  workflow_call:" } { print }' "$FIXTURES/clean.yml" >"$T/called-plain.yml"
lint "$T/called-plain.yml"
if grep -qx '  workflow_call:' "$T/called-plain.yml" && [ "$RC" -eq 1 ] \
    && has "called-plain.yml: concurrency: the workflow runs shell suites on macOS (job test)" \
    && has 'group: clean-${{ github.event.pull_request.number || github.run_id }}'; then
    pass "a called suite workflow with the github.workflow block fails, naming the block with its name"
else
    fail "called-plain workflow (rc=$RC): $OUT"
fi

sed 's/\${{ github\.workflow }}-/clean-/' "$T/called-plain.yml" >"$T/called-named.yml"
lint "$T/called-named.yml"
if grep -qF 'group: clean-${{' "$T/called-named.yml" && [ "$RC" -eq 0 ]; then
    pass "a called suite workflow whose block writes its own name out passes"
else
    fail "called-named workflow (rc=$RC): $OUT"
fi

# Without the trigger the name written out is not the block.
sed 's/\${{ github\.workflow }}-/clean-/' "$FIXTURES/clean.yml" >"$T/named-uncalled.yml"
lint "$T/named-uncalled.yml"
if [ "$RC" -eq 1 ] && has "named-uncalled.yml: concurrency:"; then
    pass "a workflow with no workflow_call trigger whose block writes its name out fails"
else
    fail "named-uncalled workflow (rc=$RC): $OUT"
fi

lint "$FIXTURES/pr-macos.yml"
if [ "$RC" -eq 1 ] \
    && has "pr-macos.yml: pull request: job test can run shell suites on macOS for a pull request" \
    && has "os: \${{ fromJSON(github.event_name == 'pull_request' && '[\"ubuntu-latest\"]' || '[\"ubuntu-latest\", \"macos-latest\"]') }}" \
    && ! has "the pull_request trigger lacks" \
    && [ "$(count 'step "')" -eq 0 ]; then
    pass "a suite workflow on pull_request with a fixed macOS matrix fails, naming the push-only line"
else
    fail "pr-macos fixture (rc=$RC): $OUT"
fi

# The same workflow with no pull_request trigger starts no pull request leg.
sed "s/^on: .*/on: [push]/" "$FIXTURES/pr-macos.yml" >"$T/push-trigger.yml"
lint "$T/push-trigger.yml"
if [ "$RC" -eq 0 ]; then
    pass "a suite workflow with no pull_request trigger keeps its fixed macOS matrix"
else
    fail "push-trigger workflow (rc=$RC): $OUT"
fi

# The rule: macOS on a ready pull request and on the push to main, never on a
# draft.
lint "$FIXTURES/ready-pr.yml"
if [ "$RC" -eq 0 ]; then
    pass "a matrix that drops macOS on a draft pull request only passes, with ready_for_review listed"
else
    fail "ready-pr fixture (rc=$RC): $OUT"
fi

# It keeps a macOS leg on a ready pull request, so ready_for_review has to
# start it when a draft is marked ready.
sed "s/, ready_for_review//" "$FIXTURES/ready-pr.yml" >"$T/ready-pr-no-ready.yml"
lint "$T/ready-pr-no-ready.yml"
if grep -qF "types: [opened, synchronize, reopened]" "$T/ready-pr-no-ready.yml" && [ "$RC" -eq 1 ] \
    && has "ready-pr-no-ready.yml: pull request: the pull_request trigger lacks ready_for_review;"; then
    pass "the ready-pull-request matrix without ready_for_review in its trigger fails"
else
    fail "ready-pr-no-ready workflow (rc=$RC): $OUT"
fi

# With no types at all, GitHub's default three leave ready_for_review out too.
sed "/^    types: /d" "$FIXTURES/ready-pr.yml" >"$T/ready-pr-no-types.yml"
lint "$T/ready-pr-no-types.yml"
if ! grep -qF "types:" "$T/ready-pr-no-types.yml" && [ "$RC" -eq 1 ] \
    && has "ready-pr-no-types.yml: pull request: the pull_request trigger lacks opened, synchronize, reopened, ready_for_review;"; then
    pass "the ready-pull-request matrix with no types in its trigger fails"
else
    fail "ready-pr-no-types workflow (rc=$RC): $OUT"
fi

# A draft test that keeps macOS on a draft instead is in no shape.
sed "s/github.event.pull_request.draft \&\& '\[/!github.event.pull_request.draft \&\& '[/" \
    "$FIXTURES/ready-pr.yml" >"$T/ready-pr-inverted.yml"
if ! grep -qF "!github.event.pull_request.draft &&" "$T/ready-pr-inverted.yml"; then
    fail "ready-pr-inverted workflow: the sed did not invert the draft test"
else
    lint "$T/ready-pr-inverted.yml"
    if [ "$RC" -eq 1 ] \
        && has "ready-pr-inverted.yml: pull request: job test can run shell suites on macOS for a pull request"; then
        pass "a matrix that keeps macOS on a draft pull request fails"
    else
        fail "ready-pr-inverted workflow (rc=$RC): $OUT"
    fi
fi

# A push-only job lists no types: it has no macOS leg for ready_for_review.
sed "s/, ready_for_review//" "$FIXTURES/clean.yml" >"$T/no-ready.yml"
lint "$T/no-ready.yml"
if grep -qF "types: [opened, synchronize, reopened]" "$T/no-ready.yml" && [ "$RC" -eq 0 ]; then
    pass "a push-only workflow whose trigger lacks ready_for_review passes"
else
    fail "no-ready workflow (rc=$RC): $OUT"
fi

# The push-only matrix with a runner that names macOS outright still runs it.
sed 's/runs-on: \${{ matrix.os }}/runs-on: macos-latest/' "$FIXTURES/clean.yml" >"$T/fixed-runner.yml"
lint "$T/fixed-runner.yml"
if [ "$RC" -eq 1 ] && has "fixed-runner.yml: pull request: job test can run shell suites on macOS"; then
    pass "a job whose runs-on names macOS instead of the matrix fails"
else
    fail "fixed-runner workflow (rc=$RC): $OUT"
fi

lint "$FIXTURES/push-only.yml"
if [ "$RC" -eq 0 ]; then
    pass "a matrix that drops macOS on every pull_request run passes, with no types listed"
else
    fail "push-only fixture (rc=$RC): $OUT"
fi

# Flipped, the event test keeps macOS on every pull request: neither shape.
sed "s/github.event_name == 'pull_request' && '\[/github.event_name != 'pull_request' \&\& '[/" \
    "$FIXTURES/push-only.yml" >"$T/push-only-flipped.yml"
if ! grep -qF "github.event_name != 'pull_request' &&" "$T/push-only-flipped.yml"; then
    fail "push-only-flipped workflow: the sed did not flip the matrix's event test"
else
    lint "$T/push-only-flipped.yml"
    if [ "$RC" -eq 1 ] \
        && has "push-only-flipped.yml: pull request: job test can run shell suites on macOS" \
        && has "never on a pull request" \
        && has "needs.skill-changes.outputs.macos" \
        && ! has "the pull_request trigger lacks"; then
        pass "a matrix in neither shape fails, naming both lines"
    else
        fail "push-only-flipped workflow (rc=$RC): $OUT"
    fi
fi

# The push-only matrix with a runner that names macOS outright still runs it.
sed 's/runs-on: \${{ matrix.os }}/runs-on: macos-latest/' "$FIXTURES/push-only.yml" >"$T/push-only-fixed-runner.yml"
lint "$T/push-only-fixed-runner.yml"
if [ "$RC" -eq 1 ] && has "push-only-fixed-runner.yml: pull request: job test can run shell suites on macOS"; then
    pass "a push-only job whose runs-on names macOS instead of the matrix fails"
else
    fail "push-only-fixed-runner workflow (rc=$RC): $OUT"
fi

# The floor-only matrix drops macOS on pull requests and pushes alike, so
# macos-floor.yml alone runs the leg; it needs no types either.
FLOOR_ONLY_MATRIX="\${{ fromJSON((github.event_name == 'pull_request' || github.event_name == 'push') \&\& '[\"ubuntu-latest\"]' || '[\"ubuntu-latest\", \"macos-latest\"]') }}"
sed "s/^        os: .*/        os: $FLOOR_ONLY_MATRIX/" "$FIXTURES/push-only.yml" >"$T/floor-only.yml"
lint "$T/floor-only.yml"
if grep -qF "github.event_name == 'push')" "$T/floor-only.yml" && [ "$RC" -eq 0 ]; then
    pass "a matrix that drops macOS on every pull_request and push run passes, with no types listed"
else
    fail "floor-only workflow (rc=$RC): $OUT"
fi

# -- a job that runs on macOS alone ------------------------------------------------
# Its only suite line is the floor call, and it takes its runner outright, so
# what the matrix rule held is held by the job-level condition instead.
MO="$FIXTURES/macos-only.yml"
lint "$MO"
if [ "$RC" -eq 0 ]; then
    pass "a macOS-only job skipped on every pull request run passes"
else
    fail "macos-only fixture (rc=$RC): $OUT"
fi

# The old defect, in the new shape: no condition, so a pull request holds a
# macOS runner.
grep -v '^    if: ' "$MO" >"$T/macos-only-no-if.yml"
lint "$T/macos-only-no-if.yml"
if ! grep -q '^    if: ' "$T/macos-only-no-if.yml" && [ "$RC" -eq 1 ] \
    && has "macos-only-no-if.yml: pull request: job test can run shell suites on macOS for a pull request" \
    && has "if: github.event_name != 'pull_request'"; then
    pass "a macOS-only job with no job-level condition fails, naming the condition to give it"
else
    fail "macos-only-no-if workflow (rc=$RC): $OUT"
fi

# A condition that is none of the accepted ones: here one a draft passes.
sed "s/^    if: .*/    if: github.event_name != 'pull_request' || github.event.pull_request.draft/" "$MO" >"$T/macos-only-weak-if.yml"
lint "$T/macos-only-weak-if.yml"
if grep -qF "|| github.event.pull_request.draft" "$T/macos-only-weak-if.yml" && [ "$RC" -eq 1 ] \
    && has "macos-only-weak-if.yml: pull request: job test can run shell suites on macOS for a pull request"; then
    pass "a macOS-only job whose condition a draft passes fails"
else
    fail "macos-only-weak-if workflow (rc=$RC): $OUT"
fi

# The ready condition holds only as written: the same test spelled another way
# is not the shape, and the message names the one that is.
sed "s/^    if: .*/    if: github.event_name != 'pull_request' || !github.event.pull_request.draft/" "$MO" >"$T/macos-only-draft-if.yml"
lint "$T/macos-only-draft-if.yml"
if grep -qF "|| !github.event.pull_request.draft" "$T/macos-only-draft-if.yml" && [ "$RC" -eq 1 ] \
    && has "macos-only-draft-if.yml: pull request: job test can run shell suites on macOS for a pull request" \
    && has "if: github.event_name != 'pull_request' || github.event.pull_request.draft == false"; then
    pass "a macOS-only job whose draft test is spelled another way fails, naming the ready condition"
else
    fail "draft-if workflow (rc=$RC): $OUT"
fi

# The ready condition: skipped on a draft, run on a ready pull request.
MOR="$FIXTURES/macos-only-ready-pr.yml"
lint "$MOR"
if [ "$RC" -eq 0 ]; then
    pass "a macOS-only job skipped only on a draft pull request passes, with ready_for_review listed"
else
    fail "macos-only-ready-pr fixture (rc=$RC): $OUT"
fi

# It has a macOS leg for ready_for_review to start, so the types are checked.
sed "s/, ready_for_review//" "$MOR" >"$T/macos-only-ready-no-ready.yml"
lint "$T/macos-only-ready-no-ready.yml"
if grep -qF "types: [opened, synchronize, reopened]" "$T/macos-only-ready-no-ready.yml" && [ "$RC" -eq 1 ] \
    && has "macos-only-ready-no-ready.yml: pull request: the pull_request trigger lacks ready_for_review;"; then
    pass "a macOS-only job on the ready condition without ready_for_review in its trigger fails"
else
    fail "macos-only-ready-no-ready workflow (rc=$RC): $OUT"
fi

# On pull_request_target no event test holds, the ready condition included.
sed 's/^  pull_request:$/  pull_request_target:/' "$MOR" >"$T/target-macos-only-ready.yml"
if ! grep -qx '  pull_request_target:' "$T/target-macos-only-ready.yml"; then
    fail "target-macos-only-ready workflow: the sed did not change the trigger"
else
    lint "$T/target-macos-only-ready.yml"
    if [ "$RC" -eq 1 ] && has "target-macos-only-ready.yml: pull request: job test can run shell suites on macOS"; then
        pass "the ready condition on a pull_request_target workflow fails"
    else
        fail "target-macos-only-ready workflow (rc=$RC): $OUT"
    fi
fi

# The push-only condition has no leg for ready_for_review to restart.
sed -e "s/^    if: .*/    if: github.event_name != 'pull_request'/" -e "s/, ready_for_review//" "$MO" >"$T/macos-only-push.yml"
lint "$T/macos-only-push.yml"
if grep -qxF "    if: github.event_name != 'pull_request'" "$T/macos-only-push.yml" && [ "$RC" -eq 0 ]; then
    pass "a macOS-only job skipped on every pull request run passes, whatever the types"
else
    fail "macos-only-push workflow (rc=$RC): $OUT"
fi

# The floor-only condition skips it on pull requests and pushes alike.
sed -e "s/^    if: .*/    if: github.event_name != 'pull_request' \&\& github.event_name != 'push'/" -e "s/, ready_for_review//" "$MO" >"$T/macos-only-floor.yml"
lint "$T/macos-only-floor.yml"
if grep -qxF "    if: github.event_name != 'pull_request' && github.event_name != 'push'" "$T/macos-only-floor.yml" \
    && [ "$RC" -eq 0 ]; then
    pass "a macOS-only job skipped on every pull request and push run passes, whatever the types"
else
    fail "macos-only-floor workflow (rc=$RC): $OUT"
fi

# The condition on a job that still has an `os` matrix is not the shape: the
# matrix decides the runner, and a fixed runner beside it is the old defect.
awk '{ print } /^    if: / { print "    strategy:"; print "      matrix:"; print "        os: [macos-latest]" }' "$MO" >"$T/macos-only-os-matrix.yml"
lint "$T/macos-only-os-matrix.yml"
if grep -q '^        os: ' "$T/macos-only-os-matrix.yml" && [ "$RC" -eq 1 ] \
    && has "macos-only-os-matrix.yml: pull request: job test can run shell suites on macOS"; then
    pass "a job with the condition and an os matrix of its own fails"
else
    fail "macos-only-os-matrix workflow (rc=$RC): $OUT"
fi

# A runner other than macos-latest named outright is not the shape either.
sed 's/^    runs-on: macos-latest/    runs-on: macos-15-xlarge/' "$MO" >"$T/macos-only-other-runner.yml"
lint "$T/macos-only-other-runner.yml"
if [ "$RC" -eq 1 ] && has "macos-only-other-runner.yml: pull request: job test can run shell suites on macOS"; then
    pass "a macOS-only job on a runner other than macos-latest fails"
else
    fail "macos-only-other-runner workflow (rc=$RC): $OUT"
fi

# With its floor call alone, the job is still a suite job: no concurrency
# block fails, as it does for a job with Linux steps.
awk '/^concurrency:/ { skip = 2; next } skip > 0 { skip--; next } { print }' "$MO" >"$T/macos-only-no-concurrency.yml"
lint "$T/macos-only-no-concurrency.yml"
if ! grep -q '^concurrency:' "$T/macos-only-no-concurrency.yml" && [ "$RC" -eq 1 ] \
    && has "macos-only-no-concurrency.yml: concurrency: the workflow runs shell suites on macOS (job test)"; then
    pass "a macOS-only job in a workflow without the concurrency block fails"
else
    fail "macos-only-no-concurrency workflow (rc=$RC): $OUT"
fi

# A floor script outside the floor runner is caught in this shape too.
awk '{ print } /check-bash-floor.sh --backend system demo/ { print "      - name: Run one more"; print "        run: bash skills/demo/scripts/one_test.sh" }' "$MO" >"$T/macos-only-plain-bash.yml"
lint "$T/macos-only-plain-bash.yml"
if [ "$RC" -eq 1 ] && has "macos-only-plain-bash.yml: job test: step \"Run one more\": bash skills/demo/scripts/one_test.sh"; then
    pass "a macOS-only job that runs a suite with plain bash fails"
else
    fail "macos-only-plain-bash workflow (rc=$RC): $OUT"
fi

# The skill-gate exception: check-skill-gate.yml, the skill-gate-suites or
# skill-gate-checks job, needing skill-changes, whose `macos` output is a step's.
SKILL_GATE="$FIXTURES/skill-gate/check-skill-gate.yml"
lint "$SKILL_GATE"
if [ "$RC" -eq 0 ]; then
    pass "check-skill-gate.yml's skill-gate matrix, needing skill-changes, passes"
else
    fail "skill-gate fixture (rc=$RC): $OUT"
fi

# The same workflow under any other name gets no exception.
cp "$SKILL_GATE" "$T/check-other.yml"
lint "$T/check-other.yml"
if [ "$RC" -eq 1 ] && has "check-other.yml: pull request: job skill-gate-suites can run shell suites on macOS"; then
    pass "the skill-gate matrix in another workflow fails"
else
    fail "skill-gate matrix elsewhere (rc=$RC): $OUT"
fi

# A job that does not need skill-changes reads an output it never gets.
mkdir -p "$T/no-needs"
sed '/^    needs: skill-changes$/d' "$SKILL_GATE" >"$T/no-needs/check-skill-gate.yml"
if grep -qF "needs: skill-changes" "$T/no-needs/check-skill-gate.yml"; then
    fail "no-needs workflow: the sed did not drop needs"
else
    lint "$T/no-needs/check-skill-gate.yml"
    if [ "$RC" -eq 1 ] && has "pull request: job skill-gate-suites can run shell suites on macOS"; then
        pass "the skill-gate matrix on a job that does not need skill-changes fails"
    else
        fail "no-needs workflow (rc=$RC): $OUT"
    fi
fi

# A skill-changes job that reports no `macos` output gives the matrix nothing.
mkdir -p "$T/no-output"
sed 's/^      macos: /      mac: /' "$SKILL_GATE" >"$T/no-output/check-skill-gate.yml"
if ! grep -qF "      mac: " "$T/no-output/check-skill-gate.yml"; then
    fail "no-output workflow: the sed did not rename the output"
else
    lint "$T/no-output/check-skill-gate.yml"
    if [ "$RC" -eq 1 ] && has "pull request: job skill-gate-suites can run shell suites on macOS"; then
        pass "the skill-gate matrix with no macos output on skill-changes fails"
    else
        fail "no-output workflow (rc=$RC): $OUT"
    fi
fi

# The exception keeps a macOS leg on a ready pull request, so ready_for_review
# has to start it when a draft is marked ready.
mkdir -p "$T/no-ready-gate"
sed "s/, ready_for_review//" "$SKILL_GATE" >"$T/no-ready-gate/check-skill-gate.yml"
lint "$T/no-ready-gate/check-skill-gate.yml"
if [ "$RC" -eq 1 ] && has "pull request: the pull_request trigger lacks ready_for_review;" \
    && ! has "pull request: job"; then
    pass "the skill-gate exception without ready_for_review in its trigger fails"
else
    fail "no-ready-gate workflow (rc=$RC): $OUT"
fi

# The exception covers two jobs by name. A third job in the same workflow,
# with the same needs and matrix, gets none of it.
mkdir -p "$T/third-job"
{ cat "$SKILL_GATE"; sed -n '/^  skill-gate-suites:$/,$p' "$SKILL_GATE" | sed 's/^  skill-gate-suites:$/  extra:/'; } \
    >"$T/third-job/check-skill-gate.yml"
if ! grep -qx '  extra:' "$T/third-job/check-skill-gate.yml"; then
    fail "third-job workflow: the copy did not add the extra job"
else
    lint "$T/third-job/check-skill-gate.yml"
    if [ "$RC" -eq 1 ] && has "pull request: job extra can run shell suites on macOS" \
        && ! has "job skill-gate-suites"; then
        pass "the skill-gate matrix on a third job in check-skill-gate.yml fails"
    else
        fail "third-job workflow (rc=$RC): $OUT"
    fi
fi

# skill-gate-checks is the other of the two. skill-gate itself runs on Linux,
# so with a runner from the matrix it gets none of the exception.
for job in skill-gate-checks skill-gate; do
    mkdir -p "$T/name-$job"
    sed "s/^  skill-gate-suites:\$/  $job:/" "$SKILL_GATE" >"$T/name-$job/check-skill-gate.yml"
    if ! grep -qx "  $job:" "$T/name-$job/check-skill-gate.yml"; then
        fail "the skill-gate matrix on $job: the sed did not rename the job"
        continue
    fi
    lint "$T/name-$job/check-skill-gate.yml"
    case "$job:$RC" in
        skill-gate-checks:0) pass "the skill-gate matrix on skill-gate-checks passes" ;;
        skill-gate:1)
            if has "pull request: job skill-gate can run shell suites on macOS"; then
                pass "the skill-gate matrix as skill-gate's runner fails"
            else
                fail "the skill-gate matrix as skill-gate's runner (rc=$RC): $OUT"
            fi
            ;;
        *) fail "the skill-gate matrix on $job (rc=$RC): $OUT" ;;
    esac
done

# skill-gate as check-skill-gate.yml has it: the matrix names macOS, the runner
# is one ubuntu label and there is no floor step. With any other runner the
# same job fails for want of one: macOS, one that can't be read, and also a
# list, a group or an expression that comes out as Linux.
mkdir -p "$T/closing"
for runner in ubuntu-latest macos-latest '${{ matrix.os }}' '${{ inputs.runner }}' \
    '[ubuntu-latest]' '[self-hosted, linux]' '${{ matrix.linux }}' "\${{ 'ubuntu-latest' }}" \
    '{group: ubuntu-runners}' linux; do
    { cat "$SKILL_GATE"; printf '  skill-gate:\n    needs: [skill-changes, skill-gate-suites]\n    strategy:\n      matrix:\n        os: [ubuntu-latest, macos-latest]\n        linux: [ubuntu-latest]\n    runs-on: %s\n    steps:\n      - if: runner.os == '"'Linux'"'\n        run: bash skills/demo/scripts/one_test.sh\n' "$runner"; } \
        >"$T/closing/check-skill-gate.yml"
    lint "$T/closing/check-skill-gate.yml"
    case "$runner:$RC" in
        ubuntu-latest:0) pass "a job on Linux alone whose matrix names macOS needs no floor step" ;;
        ubuntu-latest:*) fail "a job on Linux alone whose matrix names macOS (rc=$RC): $OUT" ;;
        *:1)
            if has "job skill-gate: step \"(whole job)\": no floor step"; then
                pass "  ... and on [$runner] it does"
            else
                fail "  ... and on [$runner] it does (rc=$RC): $OUT"
            fi
            ;;
        *) fail "  ... and on [$runner] it does (rc=$RC): $OUT" ;;
    esac
done

# Under any other job name, the one exception job gets none of it either.
mkdir -p "$T/other-name"
sed 's/^  skill-gate-suites:$/  test:/' "$SKILL_GATE" >"$T/other-name/check-skill-gate.yml"
if ! grep -qx '  test:' "$T/other-name/check-skill-gate.yml"; then
    fail "other-name workflow: the sed did not rename the job"
else
    lint "$T/other-name/check-skill-gate.yml"
    if [ "$RC" -eq 1 ] && has "pull request: job test can run shell suites on macOS"; then
        pass "the skill-gate matrix on a job not named skill-gate-suites or skill-gate-checks fails"
    else
        fail "other-name workflow (rc=$RC): $OUT"
    fi
fi

# A `macos` output that is a literal, not a step's output, turns the macOS
# leg on for every pull request.
mkdir -p "$T/literal-output"
sed "s/^      macos: .*/      macos: 'true'/" "$SKILL_GATE" >"$T/literal-output/check-skill-gate.yml"
if ! grep -qxF "      macos: 'true'" "$T/literal-output/check-skill-gate.yml"; then
    fail "literal-output workflow: the sed did not set the output"
else
    lint "$T/literal-output/check-skill-gate.yml"
    if [ "$RC" -eq 1 ] && has "pull request: job skill-gate-suites can run shell suites on macOS"; then
        pass "the skill-gate matrix with a literal macos output on skill-changes fails"
    else
        fail "literal-output workflow (rc=$RC): $OUT"
    fi
fi

# The output names a step skill-changes doesn't have, so nothing sets it.
mkdir -p "$T/no-step"
sed 's/steps\.pick\.outputs\.macos/steps.nope.outputs.macos/' "$SKILL_GATE" >"$T/no-step/check-skill-gate.yml"
if ! grep -qF "steps.nope.outputs.macos" "$T/no-step/check-skill-gate.yml"; then
    fail "no-step workflow: the sed did not rename the step"
else
    lint "$T/no-step/check-skill-gate.yml"
    if [ "$RC" -eq 1 ] && has "pull request: job skill-gate-suites can run shell suites on macOS"; then
        pass "the skill-gate matrix with a macos output from a step skill-changes lacks fails"
    else
        fail "no-step workflow (rc=$RC): $OUT"
    fi
fi

# -- every job on a pull request, suite or not -----------------------------------
lint "$FIXTURES/pr-macos-no-suite.yml"
if [ "$RC" -eq 1 ] && has "pr-macos-no-suite.yml: pull request: job build can run on macOS for a pull request"; then
    pass "a pull request job on macOS that runs no shell suite fails"
else
    fail "pr-macos-no-suite fixture (rc=$RC): $OUT"
fi

# pull_request_target runs on a pull request as much as pull_request does.
sed 's/^  pull_request:$/  pull_request_target:/' "$FIXTURES/pr-macos-no-suite.yml" >"$T/pr-target.yml"
if ! grep -qx '  pull_request_target:' "$T/pr-target.yml"; then
    fail "pr-target workflow: the sed did not change the trigger"
else
    lint "$T/pr-target.yml"
    if [ "$RC" -eq 1 ] && has "pr-target.yml: pull request: job build can run on macOS for a pull request"; then
        pass "a pull_request_target job on macOS fails like a pull_request one"
    else
        fail "pr-target workflow (rc=$RC): $OUT"
    fi
fi

# The push-only condition keeps it off every pull request, suite or not.
awk '{ print } /^  build:$/ { print "    if: github.event_name != '"'"'pull_request'"'"'" }' \
    "$FIXTURES/pr-macos-no-suite.yml" >"$T/pr-no-suite-push-only.yml"
lint "$T/pr-no-suite-push-only.yml"
if grep -qxF "    if: github.event_name != 'pull_request'" "$T/pr-no-suite-push-only.yml" && [ "$RC" -eq 0 ]; then
    pass "a macOS job that runs no shell suite, skipped on every pull request run, passes"
else
    fail "pr-no-suite-push-only workflow (rc=$RC): $OUT"
fi

# A job only an injected-failure dispatch starts runs on no pull request.
awk '{ print } /^  build:$/ { print "    if: github.event_name == '"'"'workflow_dispatch'"'"' && inputs.inject-download-failure" }' \
    "$FIXTURES/pr-macos-no-suite.yml" >"$T/pr-proof.yml"
lint "$T/pr-proof.yml"
if grep -qF "inputs.inject-download-failure" "$T/pr-proof.yml" && [ "$RC" -eq 0 ]; then
    pass "a macOS job run only by an injected-failure dispatch passes"
else
    fail "pr-proof workflow (rc=$RC): $OUT"
fi

# Any other condition on the input is still read.
awk '{ print } /^  build:$/ { print "    if: inputs.inject-download-failure" }' \
    "$FIXTURES/pr-macos-no-suite.yml" >"$T/pr-proof-loose.yml"
lint "$T/pr-proof-loose.yml"
if [ "$RC" -eq 1 ] && has "pr-proof-loose.yml: pull request: job build can run on macOS for a pull request"; then
    pass "a macOS job gated on the input alone still fails"
else
    fail "pr-proof-loose workflow (rc=$RC): $OUT"
fi

lint "$FIXTURES/pr-macos-include.yml"
if [ "$RC" -eq 1 ] && has "pr-macos-include.yml: pull request: job build can run on macOS for a pull request"; then
    pass "a pull request job whose matrix include adds a macOS runner fails"
else
    fail "pr-macos-include fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/pr-runner-expression.yml"
if [ "$RC" -eq 1 ] \
    && has "pr-runner-expression.yml: pull request: job build: can't tell whether its runner can be macOS" \
    && has 'vars.RUNNER'; then
    pass "a pull request job whose runner the check can't read fails"
else
    fail "pr-runner-expression fixture (rc=$RC): $OUT"
fi

# A reusable workflow in this repository is read, with the inputs its caller
# passes and the defaults for the rest.
lint "$FIXTURES/reusable/caller-default.yml"
if [ "$RC" -eq 0 ]; then
    pass "a pull request call to a local reusable workflow on its ubuntu default passes"
else
    fail "caller-default fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/reusable/caller-macos.yml"
if [ "$RC" -eq 1 ] && has "caller-macos.yml: pull request: job call can run on macOS for a pull request"; then
    pass "a pull request call that passes a local reusable workflow a macOS runner fails"
else
    fail "caller-macos fixture (rc=$RC): $OUT"
fi

# A reusable workflow in another repository can't be read here: only one in
# the checker's list, matched on the whole uses string, passes.
lint "$FIXTURES/remote-listed.yml"
if [ "$RC" -eq 0 ]; then
    pass "a pull request call to a listed remote reusable workflow passes"
else
    fail "remote-listed fixture (rc=$RC): $OUT"
fi

sed 's/check-template-freshness\.yml@main$/check-template-freshness.yml@v1/' "$FIXTURES/remote-listed.yml" >"$T/remote-other-ref.yml"
if ! grep -qF "check-template-freshness.yml@v1" "$T/remote-other-ref.yml"; then
    fail "remote-other-ref workflow: the sed did not change the ref"
else
    lint "$T/remote-other-ref.yml"
    if [ "$RC" -eq 1 ] \
        && has "remote-other-ref.yml: pull request: job call: can't tell whether its runner can be macOS" \
        && has "LINUX_ONLY_CALLS"; then
        pass "a pull request call to an unlisted remote reusable workflow fails, naming the list"
    else
        fail "remote-other-ref workflow (rc=$RC): $OUT"
    fi
fi

awk '{ print } /template-paths:/ { print "      runs-on: macos-latest" }' \
    "$FIXTURES/remote-listed.yml" >"$T/remote-listed-macos.yml"
if ! grep -qF "runs-on: macos-latest" "$T/remote-listed-macos.yml"; then
    fail "remote-listed-macos workflow: the awk did not add the input"
else
    lint "$T/remote-listed-macos.yml"
    if [ "$RC" -eq 1 ] && has "remote-listed-macos.yml: pull request: job call can run on macOS for a pull request"; then
        pass "a listed remote call passed an input that names macOS fails"
    else
        fail "remote-listed-macos workflow (rc=$RC): $OUT"
    fi
fi

# Every accepted shape tests the event against 'pull_request', so on a
# pull_request_target run none of them drops macOS.
sed 's/^  pull_request:$/  pull_request_target:/' "$MO" >"$T/target-macos-only.yml"
if ! grep -qx '  pull_request_target:' "$T/target-macos-only.yml"; then
    fail "target-macos-only workflow: the sed did not change the trigger"
else
    lint "$T/target-macos-only.yml"
    if [ "$RC" -eq 1 ] && has "target-macos-only.yml: pull request: job test can run shell suites on macOS"; then
        pass "the push-only condition on a pull_request_target workflow fails"
    else
        fail "target-macos-only workflow (rc=$RC): $OUT"
    fi
fi

sed 's/^  pull_request:$/  pull_request_target:/' "$FIXTURES/push-only.yml" >"$T/target-push-only.yml"
if ! grep -qx '  pull_request_target:' "$T/target-push-only.yml"; then
    fail "target-push-only workflow: the sed did not change the trigger"
else
    lint "$T/target-push-only.yml"
    if [ "$RC" -eq 1 ] && has "target-push-only.yml: pull request: job test can run shell suites on macOS"; then
        pass "the push-only matrix on a pull_request_target workflow fails"
    else
        fail "target-push-only workflow (rc=$RC): $OUT"
    fi
fi

# An include entry that sets os adds a macOS combination to an accepted
# matrix, on every pull request.
awk '{ print } /^        os: / { print "        include:"; print "          - os: macos-latest" }' \
    "$FIXTURES/push-only.yml" >"$T/push-only-include.yml"
if ! grep -qF -- "- os: macos-latest" "$T/push-only-include.yml"; then
    fail "push-only-include workflow: the awk did not add the include"
else
    lint "$T/push-only-include.yml"
    if [ "$RC" -eq 1 ] && has "push-only-include.yml: pull request: job test can run shell suites on macOS"; then
        pass "the push-only matrix with an include that sets os to macOS fails"
    else
        fail "push-only-include workflow (rc=$RC): $OUT"
    fi
fi

mkdir -p "$T/include-gate"
awk '{ print } /^        os: / { print "        include:"; print "          - os: macos-latest" }' \
    "$SKILL_GATE" >"$T/include-gate/check-skill-gate.yml"
if ! grep -qF -- "- os: macos-latest" "$T/include-gate/check-skill-gate.yml"; then
    fail "include-gate workflow: the awk did not add the include"
else
    lint "$T/include-gate/check-skill-gate.yml"
    if [ "$RC" -eq 1 ] && has "pull request: job skill-gate-suites can run shell suites on macOS"; then
        pass "the skill-gate exception with an include that sets os to macOS fails"
    else
        fail "include-gate workflow (rc=$RC): $OUT"
    fi
fi

# A label list that pins no OS can land on a macOS runner; one that pins
# Linux can't.
sed 's/^    runs-on: macos-latest$/    runs-on: [self-hosted, arm64]/' "$FIXTURES/pr-macos-no-suite.yml" >"$T/pr-no-os-label.yml"
if ! grep -qF "[self-hosted, arm64]" "$T/pr-no-os-label.yml"; then
    fail "pr-no-os-label workflow: the sed did not set the labels"
else
    lint "$T/pr-no-os-label.yml"
    if [ "$RC" -eq 1 ] \
        && has "pr-no-os-label.yml: pull request: job build: can't tell whether its runner can be macOS" \
        && has "pins no OS"; then
        pass "a pull request job on a label list that pins no OS fails"
    else
        fail "pr-no-os-label workflow (rc=$RC): $OUT"
    fi
fi

sed 's/^    runs-on: macos-latest$/    runs-on: [self-hosted, linux, x64]/' "$FIXTURES/pr-macos-no-suite.yml" >"$T/pr-linux-label.yml"
lint "$T/pr-linux-label.yml"
if grep -qF "[self-hosted, linux, x64]" "$T/pr-linux-label.yml" && [ "$RC" -eq 0 ]; then
    pass "a pull request job on a label list that pins Linux passes"
else
    fail "pr-linux-label workflow (rc=$RC): $OUT"
fi

lint "$FIXTURES/pr-strategy-expression.yml"
if [ "$RC" -eq 1 ] \
    && has "pr-strategy-expression.yml: pull request: job build: can't tell whether its runner can be macOS" \
    && ! has "Traceback"; then
    pass "a pull request job whose strategy is an expression fails with a message, not a crash"
else
    fail "pr-strategy-expression fixture (rc=$RC): $OUT"
fi

lint "$FIXTURES/clean.yml" "$FIXTURES/plain-bash.yml"
if [ "$RC" -eq 1 ] && has "plain-bash.yml" && ! has "clean.yml:"; then
    pass "several workflows at once: only the failing one is named"
else
    fail "two workflows (rc=$RC): $OUT"
fi

# A list with a -shared partner holds only what the skill gate runs. The
# stand-in answers with a demo and demo-shared pair whose demo list is $1.
paired() { # paired <demo's scripts, space-separated>
    cat >"$T/paired-runner.sh" <<EOF
#!/usr/bin/env bash
case "\$1 \${2:-}" in
    "--suites ") printf '%s\n' demo demo-shared ;;
    "--scripts demo") printf '%s\n' $1 ;;
    "--scripts demo-shared") echo scripts/demo-scan_test.sh ;;
    *) exit 2 ;;
esac
EOF
    chmod +x "$T/paired-runner.sh"
    RC=0
    OUT=$(CHECK_MACOS_FLOOR_RUNNER="$T/paired-runner.sh" "$LINT" "$FIXTURES/not-macos.yml" 2>&1) || RC=$?
}
paired "skills/demo/scripts/one_test.sh skills/demo/scripts/two_test.sh"
if [ "$RC" -eq 0 ]; then
    pass "a list with a -shared partner that holds only its skill's gate suites passes"
else
    fail "paired lists (rc=$RC): $OUT"
fi
paired "skills/demo/scripts/one_test.sh scripts/lib/a_test.sh skills/demo/scripts/deep/b_test.sh skills/other/scripts/c_test.sh skills/demo/scripts/scan.sh"
if [ "$RC" -eq 1 ] && [ "$(count 'move it to scripts/bash-floor/demo-shared.list')" -eq 4 ] \
    && has "scripts/bash-floor/demo.list: scripts/lib/a_test.sh:" \
    && has "demo.list: skills/demo/scripts/deep/b_test.sh:" \
    && has "demo.list: skills/other/scripts/c_test.sh:" \
    && has "demo.list: skills/demo/scripts/scan.sh:"; then
    pass "a script the skill gate doesn't run fails on a list with a -shared partner, naming the partner"
else
    fail "paired lists with strays (rc=$RC): $OUT"
fi

printf 'jobs: [unclosed\n' >"$T/broken.yml"
lint "$T/broken.yml"
if [ "$RC" -eq 2 ] && has "could not read"; then
    pass "a workflow that is not YAML exits 2, not 0 or 1"
else
    fail "broken workflow (rc=$RC): $OUT"
fi

lint "$T/absent.yml"
if [ "$RC" -eq 2 ] && has "no such workflow"; then
    pass "a named workflow that does not exist exits 2, not a silent pass"
else
    fail "absent workflow (rc=$RC): $OUT"
fi

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
