#!/usr/bin/env bash
# check-macos-floor-setup_test.sh -- test harness for
# scripts/check-macos-floor-setup.sh.
#
# Usage: bash scripts/check-macos-floor-setup_test.sh
#
# Every case starts from the workflows under
# scripts/check-macos-floor-setup/fixtures/clean/, which match, copies them to
# a scratch directory, changes one thing and runs the check over it. Requires
# mikefarah yq v4 and python3, like the check itself.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CHECK="$SCRIPT_DIR/check-macos-floor-setup.sh"
CLEAN="$SCRIPT_DIR/check-macos-floor-setup/fixtures/clean"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-macos-floor-setup-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
trap cleanup EXIT

RC=0
OUT=""
CASE=""
N=0
fresh() { # a new copy of the clean workflows in $CASE
    N=$((N + 1))
    CASE="$T/case$N"
    mkdir "$CASE" && cp "$CLEAN"/*.yml "$CASE"/
}
# edit <file> <sed expression>: rewrite one workflow in the current case.
edit() {
    sed -e "$2" "$CASE/$1" >"$CASE/$1.new" && mv "$CASE/$1.new" "$CASE/$1"
}
# The floor-only suites the check holds; none unless a case sets them, since
# the recorded ones name the repository's suites, not the fixtures'.
FLOOR_ONLY=""
check() { # check [--suites|--workflows]
    RC=0
    OUT=$(CHECK_MACOS_FLOOR_SETUP_DIR="$CASE" CHECK_MACOS_FLOOR_SETUP_FLOOR_ONLY="$FLOOR_ONLY" \
        "$CHECK" "$@" 2>&1) || RC=$?
}
# The floor-only shapes, as check-macos-floor-legs.sh spells them.
FLOOR_ONLY_MATRIX="\${{ fromJSON((github.event_name == 'pull_request' || github.event_name == 'push') && '[\"ubuntu-latest\"]' || '[\"ubuntu-latest\", \"macos-latest\"]') }}"
FLOOR_ONLY_IF="github.event_name != 'pull_request' && github.event_name != 'push'"
has() { grep -qF -- "$1" <<<"$OUT"; }

fresh
check
if [ "$RC" -eq 0 ] && has "gives all 2 floor suites their own setup"; then
    pass "matching setups pass: Linux-only steps, checkouts and steps after the floor call are not setup"
else
    fail "clean (rc=$RC): $OUT"
fi

fresh
check --suites
if [ "$RC" -eq 0 ] && [ "$OUT" = '["demo", "other"]' ]; then
    pass "--suites lists the macOS floor suites, not a docker-only one or macos-floor.yml's own"
else
    fail "--suites (rc=$RC): $OUT"
fi

fresh
check --workflows
if [ "$RC" -eq 0 ] && [ "$OUT" = '["floor-a.yml", "floor-b.yml"]' ]; then
    pass "--workflows lists the workflows that run the floor suites, not macos-floor.yml"
else
    fail "--workflows (rc=$RC): $OUT"
fi

fresh
edit floor-a.yml 's/run: brew install jq/run: brew install jq yq/'
check
if [ "$RC" -eq 1 ] && has "suite demo: setup differs from floor-a.yml job test" && ! has "suite other"; then
    pass "a setup step changed in its own workflow fails, naming the suite"
else
    fail "changed step (rc=$RC): $OUT"
fi

fresh
edit macos-floor.yml "s/if: matrix.suite == 'demo'/if: matrix.suite == 'demo' || matrix.suite == 'other'/"
check
if [ "$RC" -eq 1 ] && has "suite other: setup differs from floor-b.yml job test" && ! has "suite demo"; then
    pass "a step given to a suite whose own workflow lacks it fails"
else
    fail "extra step (rc=$RC): $OUT"
fi

fresh
edit macos-floor.yml "s/if: matrix.suite == 'demo'/if: matrix.suite == 'demo' || matrix.suite == 'gone'/"
check
if [ "$RC" -eq 1 ] && has "suite gone: step \"Install jq\" names a suite no workflow runs"; then
    pass "a step naming a suite no workflow runs fails"
else
    fail "stale suite (rc=$RC): $OUT"
fi

fresh
edit macos-floor.yml "s/if: matrix.suite == 'demo'/if: runner.os == 'macOS'/"
check
if [ "$RC" -eq 1 ] && has "is not matrix.suite == '<suite>' clauses joined by ||"; then
    pass "a condition that can't be mapped to suites fails"
else
    fail "unreadable condition (rc=$RC): $OUT"
fi

fresh
edit macos-floor.yml '/^env:/,/^jobs:/{/GITHUB_TOKEN/d;}'
check
if [ "$RC" -eq 1 ] && has "suite demo: floor-a.yml job test sets env GITHUB_TOKEN"; then
    pass "a variable the suite's own job sees and macos-floor.yml's doesn't fails"
else
    fail "missing env (rc=$RC): $OUT"
fi

fresh
edit floor-a.yml 's/^    runs-on: \${{ matrix.os }}$/&\
    env:\
      SUITE_SLICE: ${{ matrix.slice }}\/4\
      SUITE_SLICE_COSTS: skills\/demo\/check-skill.tsv/'
check
if [ "$RC" -eq 0 ] && grep -q 'SUITE_SLICE: ' "$CASE/floor-a.yml"; then
    pass "a slice the suite's own job sets is not required of macos-floor.yml, which runs the suite whole"
else
    fail "slice env (rc=$RC): $OUT"
fi

# The skill gate runs its floor suite in two jobs, the suites in slices and the
# rest once; their setups match but for the variables that split the run.
fresh
yq -i '.jobs.test2 = .jobs.test
    | .jobs.test.env.SKILL_GATE_PART = "checks"
    | .jobs.test2.env.SKILL_GATE_PART = "suites"
    | .jobs.test2.env.SUITE_SLICE = "${{ matrix.slice }}/4"' "$CASE/floor-a.yml"
check
if [ "$RC" -eq 0 ]; then
    pass "a suite run in two jobs whose setups differ only in SKILL_GATE_PART and the slice passes"
else
    fail "two jobs, split env (rc=$RC): $OUT"
fi
yq -i '.jobs.test2.env.OTHER = "x"' "$CASE/floor-a.yml"
check
if [ "$RC" -eq 1 ] && has "suite demo: runs in floor-a.yml job test and in floor-a.yml job test2 with different setups"; then
    pass "  ... and fails once the two jobs' env differs in any other variable"
else
    fail "two jobs, other env (rc=$RC): $OUT"
fi

fresh
# Add a timeout under the floor step's name.
awk '{ print } /name: Run the suite on the floor \(macOS\)/ { print "        timeout-minutes: 20" }' \
    "$CASE/floor-a.yml" >"$CASE/floor-a.yml.new" && mv "$CASE/floor-a.yml.new" "$CASE/floor-a.yml"
check
if [ "$RC" -eq 1 ] && has 'suite demo: the floor step in floor-a.yml job test sets {"timeout-minutes": 20}'; then
    pass "a timeout on a suite's own floor step that macos-floor.yml's lacks fails"
else
    fail "floor step timeout (rc=$RC): $OUT"
fi

fresh
edit floor-a.yml 's/fetch-depth: 0/submodules: true/'
check
if [ "$RC" -eq 1 ] && has 'suite demo: the checkout in floor-a.yml job test has {"submodules": true}' \
    && ! has "suite other"; then
    pass "a checkout input other than ref or fetch-depth that macos-floor.yml lacks fails"
else
    fail "checkout input (rc=$RC): $OUT"
fi

fresh
edit floor-b.yml 's/--backend system other/--backend system "$SUITE"/'
check
if [ "$RC" -eq 1 ] && has "floor-b.yml job test names its floor suite at run time; only macos-floor.yml may"; then
    pass "a run-time suite in any workflow but macos-floor.yml fails"
else
    fail "run-time suite elsewhere (rc=$RC): $OUT"
fi

# -- floor-only suites ---------------------------------------------------------
# A suite recorded as floor-only keeps its macOS job, started by no pull
# request and no push, so macos-floor.yml's matrix still has it.
fresh
M=$FLOOR_ONLY_MATRIX yq -i '.jobs.test.strategy.matrix.os = strenv(M)' "$CASE/floor-a.yml"
I=$FLOOR_ONLY_IF yq -i '.jobs.test.if = strenv(I)' "$CASE/floor-b.yml"
FLOOR_ONLY="demo other"
check
if [ "$RC" -eq 0 ]; then
    pass "floor-only suites, one with the floor-only matrix and one macOS-only with the floor-only if, pass"
else
    fail "floor-only clean (rc=$RC): $OUT"
fi
check --suites
if [ "$RC" -eq 0 ] && [ "$OUT" = '["demo", "other"]' ]; then
    pass "  ... and both stay in macos-floor.yml's matrix"
else
    fail "floor-only --suites (rc=$RC): $OUT"
fi

# The defect the record guards: the macOS leg dropped outright, which takes the
# suite out of macos-floor.yml's matrix too.
yq -i '.jobs.test.strategy.matrix.os = ["ubuntu-latest"]' "$CASE/floor-a.yml"
check --suites
SUITES_OUT=$OUT
check
if [ "$SUITES_OUT" = '["other"]' ] && [ "$RC" -eq 1 ] \
    && has "suite demo: is recorded as floor-only on macOS, but no workflow's macOS job runs it" \
    && has "matrix (--suites) lost it" && ! has "suite other"; then
    pass "a floor-only suite whose macOS leg is dropped, leaving macos-floor.yml's matrix, fails"
else
    fail "floor-only suite left the matrix (suites=$SUITES_OUT, rc=$RC): $OUT"
fi

# So does a macOS-only floor-only job deleted outright.
fresh
I=$FLOOR_ONLY_IF yq -i '.jobs.test.if = strenv(I)' "$CASE/floor-b.yml"
yq -i 'del(.jobs.test)' "$CASE/floor-b.yml"
FLOOR_ONLY="other"
check
if [ "$RC" -eq 1 ] && has "suite other: is recorded as floor-only on macOS, but no workflow's macOS job runs it"; then
    pass "a floor-only suite whose macOS-only job is deleted fails"
else
    fail "floor-only job deleted (rc=$RC): $OUT"
fi

# A floor-only suite whose leg runs on pull requests again fails, in either
# shape.
fresh
FLOOR_ONLY="demo other"
check
if [ "$RC" -eq 1 ] \
    && has "suite demo: is recorded as floor-only on macOS, but floor-a.yml job test can start its macOS leg" \
    && has "suite other: is recorded as floor-only on macOS, but floor-b.yml job test can start its macOS leg" \
    && has "if: $FLOOR_ONLY_IF"; then
    pass "a floor-only suite whose job can start its macOS leg on a pull request or push fails"
else
    fail "floor-only leg back on pull requests (rc=$RC): $OUT"
fi
FLOOR_ONLY=""

fresh
rm "$CASE/macos-floor.yml"
check
if [ "$RC" -eq 1 ] && has "macos-floor.yml is missing"; then
    pass "no macos-floor.yml fails"
else
    fail "no safety net (rc=$RC): $OUT"
fi

fresh
rm "$CASE/floor-a.yml" "$CASE/floor-b.yml"
check --suites
if [ "$RC" -eq 2 ] && has "no workflow runs a macOS floor suite"; then
    pass "no floor suite at all exits 2, not an empty list"
else
    fail "no suites (rc=$RC): $OUT"
fi

fresh
printf 'jobs: [unclosed\n' >"$CASE/broken.yml"
check
if [ "$RC" -eq 2 ] && has "could not read"; then
    pass "a workflow that is not YAML exits 2"
else
    fail "broken workflow (rc=$RC): $OUT"
fi

echo ""
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
