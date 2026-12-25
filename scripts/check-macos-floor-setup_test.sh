#!/usr/bin/env bash
# check-macos-floor-setup_test.sh -- test harness for
# scripts/check-macos-floor-setup.sh.
#
# Usage: bash scripts/check-macos-floor-setup_test.sh
#
# Every case starts from the workflows under
# scripts/check-macos-floor-setup/fixtures/clean/, which match, copies them to
# a scratch directory, changes one thing and runs the check over it. In the
# clean fixtures demo and other run in macos-floor.yml's floor matrix, demo
# with jq through .github/actions/setup-suites, and short is folded; the
# check reads the repository's own setup-suites action for its inputs and
# pins. Requires mikefarah yq v4 and python3, like the check itself.
#
# Exit codes:
#   0 -- all cases pass
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/lib/koto-test-guard.sh" || exit 1

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
CHECK="$SCRIPT_DIR/check-macos-floor-setup.sh"
CLEAN="$SCRIPT_DIR/check-macos-floor-setup/fixtures/clean"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

T=$(mktemp -d "${TMPDIR:-/tmp}/check-macos-floor-setup-test.XXXXXX") || exit 1
cleanup() { [ -n "${T:-}" ] && rm -rf "$T"; return 0; }
ktg_on_exit cleanup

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
# macos-floor.yml's own suites, likewise none unless a case sets them. A case
# that does names a suite with a list in the repository (hooks), since the
# check looks for one.
NET_SUITES=""
# The lists macos-floor.yml leaves out, as `<list><TAB><reason>` lines, and the
# directory of lists; none, and the repository's, unless a case sets them.
NOT_DAILY=""
LISTS=""
# The tree the lists' scripts and the floor runner are read from; the
# repository unless a case sets it.
ROOT=""
check() { # check [--suites|--all-suites|--workflows]
    RC=0
    OUT=$(CHECK_MACOS_FLOOR_SETUP_DIR="$CASE" CHECK_MACOS_FLOOR_SETUP_FLOOR_ONLY="$FLOOR_ONLY" \
        CHECK_MACOS_FLOOR_SETUP_NET_SUITES="$NET_SUITES" CHECK_MACOS_FLOOR_SETUP_NOT_DAILY="$NOT_DAILY" \
        CHECK_MACOS_FLOOR_SETUP_LISTS="$LISTS" CHECK_MACOS_FLOOR_SETUP_ROOT="$ROOT" \
        "$CHECK" "$@" 2>&1) || RC=$?
}
# The floor-only shapes, as check-macos-floor-legs.sh spells them.
FLOOR_ONLY_MATRIX="\${{ fromJSON((github.event_name == 'pull_request' || github.event_name == 'push') && '[\"ubuntu-latest\"]' || '[\"ubuntu-latest\", \"macos-latest\"]') }}"
FLOOR_ONLY_IF="github.event_name != 'pull_request' && github.event_name != 'push'"
has() { grep -qF -- "$1" <<<"$OUT"; }

# set_input <job> <input> <value>: give the job's setup-suites step that input.
set_input() {
    V=$3 yq -i "(.jobs.$1.steps[] | select(.uses == \"./.github/actions/setup-suites\")).with.$2 = strenv(V)" \
        "$CASE/macos-floor.yml"
}

fresh
check
if [ "$RC" -eq 0 ] && has "gives all 3 floor suites their own setup, 2 in a job each and 1 in the folded job"; then
    pass "matching setups pass: Linux-only steps, checkouts and steps after the floor call are not setup"
else
    fail "clean (rc=$RC): $OUT"
fi

fresh
check --suites
if [ "$RC" -eq 0 ] && [ "$OUT" = '["demo", "other", "short"]' ]; then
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
set_input floor jq "\${{ matrix.suite == 'demo' || matrix.suite == 'other' }}"
check
if [ "$RC" -eq 1 ] && has "suite other: setup differs from floor-b.yml job test" && ! has "suite demo"; then
    pass "a tool given to a suite whose own workflow lacks it fails"
else
    fail "extra tool (rc=$RC): $OUT"
fi

fresh
set_input floor jq false
check
if [ "$RC" -eq 1 ] && has "suite demo: setup differs from floor-a.yml job test" \
    && has 'own:         tools ["jq"], steps []' && has 'macos-floor: tools [], steps []'; then
    pass "a tool the suite's own job installs and macos-floor.yml doesn't give it fails, naming both setups"
else
    fail "missing tool (rc=$RC): $OUT"
fi

fresh
set_input floor jq "\${{ matrix.suite == 'demo' || matrix.suite == 'gone' }}"
check
if [ "$RC" -eq 1 ] && has "suite gone: setup-suites input jq names a suite no workflow runs"; then
    pass "an input naming a suite no workflow runs fails"
else
    fail "stale suite (rc=$RC): $OUT"
fi

fresh
set_input floor jq "\${{ matrix.suite == 'demo' || matrix.suite == 'short' }}"
check
if [ "$RC" -eq 1 ] && has "suite short: setup-suites input jq names a suite job floor doesn't run"; then
    pass "an input naming a folded suite in the matrix job fails"
else
    fail "folded suite named in the matrix job (rc=$RC): $OUT"
fi

fresh
set_input floor jq "\${{ runner.os == 'macOS' }}"
check
if [ "$RC" -eq 1 ] && has "input jq is" && has "not true, false or"; then
    pass "an input value that can't be mapped to suites fails"
else
    fail "unreadable input (rc=$RC): $OUT"
fi

# setup-suites' tools input installs tsuku and each listed target. A step
# that gives it in a suite's own job (insert_tools <file> <job> <index>) and
# one limited to the suite in macos-floor.yml's matrix job match.
insert_tools() { # insert_tools <file> <job> <step index> <value> [<condition>]
    V=$4 C=${5:-} yq -i ".jobs.$2.steps |= (.[:$3] + [{\"name\": \"Install the listed tools\", \"uses\": \"./.github/actions/setup-suites\", \"with\": {\"tools\": strenv(V)}} + (select(strenv(C) != \"\") | {\"if\": strenv(C)})] + .[$3:])" \
        "$CASE/$1"
}
fresh
insert_tools floor-a.yml test 3 "tsukumogami/niwa" "runner.os == 'macOS'"
insert_tools macos-floor.yml floor 1 "tsukumogami/niwa" "matrix.suite == 'demo'"
check
if [ "$RC" -eq 0 ]; then
    pass "a tools input listing the same targets in both setups passes"
else
    fail "matching tools (rc=$RC): $OUT"
fi

fresh
insert_tools floor-a.yml test 3 "tsukumogami/niwa" "runner.os == 'macOS'"
check
if [ "$RC" -eq 1 ] && has "suite demo: setup differs from floor-a.yml job test" \
    && has '"install:tsukumogami/niwa"' && ! has "suite other"; then
    pass "a target the suite's own job installs and macos-floor.yml doesn't fails, naming it"
else
    fail "missing target (rc=$RC): $OUT"
fi

fresh
insert_tools floor-a.yml test 3 "tsukumogami/niwa" "runner.os == 'macOS'"
insert_tools macos-floor.yml floor 1 "tsukumogami/koto" "matrix.suite == 'demo'"
check
if [ "$RC" -eq 1 ] && has "suite demo: setup differs from floor-a.yml job test" \
    && has '"install:tsukumogami/koto"'; then
    pass "a different target in macos-floor.yml fails"
else
    fail "different target (rc=$RC): $OUT"
fi

fresh
set_input floor tools "\${{ matrix.suite == 'demo' && 'tsukumogami/niwa' || '' }}"
check
if [ "$RC" -eq 1 ] && has "input tools is" && has "list the targets literally"; then
    pass "a tools input given as an expression fails"
else
    fail "expression tools (rc=$RC): $OUT"
fi

fresh
set_input floor ruby true
check
if [ "$RC" -eq 1 ] && has "gives setup-suites the input 'ruby', which it doesn't declare"; then
    pass "an input setup-suites doesn't declare fails"
else
    fail "unknown input (rc=$RC): $OUT"
fi

# A copied step, for what setup-suites has no input for, and its condition.
fresh
yq -i '.jobs.floor.steps |= (.[:2] + [{"name": "Extra", "if": "matrix.suite == '"'"'other'"'"'", "run": "echo extra"}] + .[2:])' \
    "$CASE/macos-floor.yml"
yq -i '.jobs.test.steps |= (.[:1] + [{"name": "Extra (own)", "run": "echo extra"}] + .[1:])' "$CASE/floor-b.yml"
check
if [ "$RC" -eq 0 ]; then
    pass "a step setup-suites has no input for, copied with an if naming its suite, passes"
else
    fail "copied step (rc=$RC): $OUT"
fi
cp "$CASE/macos-floor.yml" "$CASE/copied-step.yml.keep"
edit macos-floor.yml "s/if: matrix.suite == 'other'/if: matrix.suite == 'other' || matrix.suite == 'gone'/"
check
if [ "$RC" -eq 1 ] && has "suite gone: step \"Extra\" names a suite no workflow runs"; then
    pass "  ... and a copied step's condition naming a suite no workflow runs fails"
else
    fail "copied step, stale suite (rc=$RC): $OUT"
fi
cp "$CASE/copied-step.yml.keep" "$CASE/macos-floor.yml"
edit macos-floor.yml "s/if: matrix.suite == 'other'/if: runner.os == 'macOS'/"
check
if [ "$RC" -eq 1 ] && has "is not matrix.suite == '<suite>' clauses joined by ||"; then
    pass "  ... and a copied step's condition that can't be mapped to suites fails"
else
    fail "unreadable condition (rc=$RC): $OUT"
fi

# The must-deliver for a pull-request floor job on the composite: a suite's own
# job that sets up through setup-suites is compared input for tool.
fresh
yq -i '.jobs.test.steps[2] = {"name": "Set up", "if": "runner.os == '"'"'macOS'"'"'", "uses": "./.github/actions/setup-suites", "with": {"jq": true}}' \
    "$CASE/floor-a.yml"
check
if [ "$RC" -eq 0 ]; then
    pass "a suite's own job on setup-suites matches macos-floor.yml's setup-suites input"
else
    fail "own job on the composite (rc=$RC): $OUT"
fi
yq -i '.jobs.test.steps[2].with.koto = true' "$CASE/floor-a.yml"
check
if [ "$RC" -eq 1 ] && has "suite demo: setup differs from floor-a.yml job test" \
    && has 'own:         tools ["jq", "koto", "koto-floor", "tsuku"]'; then
    pass "  ... and fails once the own job's inputs differ"
else
    fail "own job on the composite, koto added (rc=$RC): $OUT"
fi

# A pinned action at another commit is not the composite's tool.
fresh
yq -i '.jobs.test.steps[2] = {"name": "Rust", "uses": "dtolnay/rust-toolchain@0000000000000000000000000000000000000000"}' \
    "$CASE/floor-a.yml"
set_input floor rust "\${{ matrix.suite == 'demo' }}"
check
if [ "$RC" -eq 1 ] && has "suite demo: setup differs from floor-a.yml job test" \
    && has 'dtolnay/rust-toolchain@0000000000000000000000000000000000000000'; then
    pass "an action at a pin other than setup-suites' is a step of its own, and doesn't match the input"
else
    fail "other pin (rc=$RC): $OUT"
fi

# -- the folded job --------------------------------------------------------------

fresh
yq -i 'del(.jobs.folded)' "$CASE/macos-floor.yml"
check
if [ "$RC" -eq 1 ] && has "suite short: runs in no job of macos-floor.yml: FLOOR_FOLDED_SUITES folds it, and macos-floor.yml has no folded job"; then
    pass "a folded suite with no folded job runs in no job, and fails"
else
    fail "no folded job (rc=$RC): $OUT"
fi

fresh
yq -i 'del(.jobs.floor)' "$CASE/macos-floor.yml"
check
if [ "$RC" -eq 1 ] && has "suite demo: runs in no job of macos-floor.yml" \
    && has "suite other: runs in no job of macos-floor.yml" && ! has "suite short"; then
    pass "suites that aren't folded, with no matrix job, run in no job, and fail"
else
    fail "no matrix job (rc=$RC): $OUT"
fi

fresh
yq -i '.env.FLOOR_FOLDED_SUITES = "short gone"' "$CASE/macos-floor.yml"
check
if [ "$RC" -eq 1 ] && has "suite gone: is in FLOOR_FOLDED_SUITES, but no workflow runs it"; then
    pass "a folded suite no workflow runs fails"
else
    fail "stale folded suite (rc=$RC): $OUT"
fi

# Folding demo means the folded job has to give jq, which demo's own job
# installs.
fresh
yq -i '.env.FLOOR_FOLDED_SUITES = "demo short"' "$CASE/macos-floor.yml"
set_input floor jq false
check
if [ "$RC" -eq 1 ] && has "job folded's setup differs from its suites' own" \
    && has 'own (all folded suites): tools ["jq"], steps []'; then
    pass "a folded job without a tool a folded suite's own job installs fails"
else
    fail "folded job lacks a tool (rc=$RC): $OUT"
fi
set_input folded jq true
check
if [ "$RC" -eq 0 ] && has "1 in a job each and 2 in the folded job"; then
    pass "  ... and passes once the folded job gives it"
else
    fail "folded job with the tool (rc=$RC): $OUT"
fi

fresh
set_input folded jq true
check
if [ "$RC" -eq 1 ] && has "job folded's setup differs from its suites' own"; then
    pass "a folded job giving a tool no folded suite's own job installs fails"
else
    fail "folded job extra tool (rc=$RC): $OUT"
fi

fresh
set_input folded jq "\${{ matrix.suite == 'short' }}"
check
if [ "$RC" -eq 1 ] && has "the folded job's inputs are true or false"; then
    pass "a per-suite input in the folded job fails"
else
    fail "folded per-suite input (rc=$RC): $OUT"
fi

# A folded suite whose own job has a step setup-suites can't give.
fresh
yq -i '.jobs.short.steps |= (.[:1] + [{"name": "Extra", "run": "echo extra"}] + .[1:])' "$CASE/floor-b.yml"
check
if [ "$RC" -eq 1 ] && has "suite short: is folded, but floor-b.yml job short has setup steps setup-suites has no input for"; then
    pass "a folded suite whose own job has a step that isn't a tool fails"
else
    fail "folded suite with a step (rc=$RC): $OUT"
fi

fresh
yq -i '.jobs.short.env.SHORT_ONLY = "1"' "$CASE/floor-b.yml"
check
if [ "$RC" -eq 1 ] && has "suite short: floor-b.yml job short sets env SHORT_ONLY='1'; macos-floor.yml job folded does not"; then
    pass "a variable a folded suite's own job sets and the folded job doesn't fails"
else
    fail "folded env (rc=$RC): $OUT"
fi

fresh
yq -i '.env.FLOOR_FOLDED_SUITES = "short other"' "$CASE/macos-floor.yml"
check
if [ "$RC" -eq 0 ] && has "1 in a job each and 2 in the folded job"; then
    pass "folding a second suite with no setup of its own passes"
else
    fail "two folded (rc=$RC): $OUT"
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
if [ "$RC" -eq 0 ] && [ "$OUT" = '["demo", "other", "short"]' ]; then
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
if [ "$SUITES_OUT" = '["other", "short"]' ] && [ "$RC" -eq 1 ] \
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

# -- macos-floor.yml's own suites ----------------------------------------------
# A suite with no macOS job but macos-floor.yml's: it joins the matrix, and
# whatever setup the matrix gives it is its own.
fresh
NET_SUITES="hooks"
set_input floor koto "\${{ matrix.suite == 'hooks' }}"
check --suites
SUITES_OUT=$OUT
check
if [ "$SUITES_OUT" = '["demo", "hooks", "other", "short"]' ] && [ "$RC" -eq 0 ] \
    && has "gives all 4 floor suites their own setup, 3 in a job each and 1 in the folded job"; then
    pass "a suite of macos-floor.yml's own joins --suites and its setup there passes"
else
    fail "own suite (suites=$SUITES_OUT, rc=$RC): $OUT"
fi

# Folding it fails: the folded job's setup is its suites' own jobs'.
yq -i '.env.FLOOR_FOLDED_SUITES = "short hooks"' "$CASE/macos-floor.yml"
check
if [ "$RC" -eq 1 ] && has "suite hooks: is macos-floor.yml's own suite, with no job of its own"; then
    pass "  ... and folding it fails"
else
    fail "own suite folded (rc=$RC): $OUT"
fi

# Recorded as macos-floor.yml's own while another workflow's macOS job runs it.
fresh
NET_SUITES="demo"
check
if [ "$RC" -eq 1 ] && has "suite demo: is recorded as macos-floor.yml's own suite, but floor-a.yml job test runs it on macOS too"; then
    pass "a suite recorded as macos-floor.yml's own that another workflow runs on macOS fails"
else
    fail "own suite run elsewhere (rc=$RC): $OUT"
fi

# Recorded with no list, so the floor runner has no such suite.
fresh
NET_SUITES="no-such-suite"
check --suites
SUITES_OUT=$OUT
check
if [ "$SUITES_OUT" = '["demo", "other", "short"]' ] && [ "$RC" -eq 1 ] \
    && has "suite no-such-suite: is recorded as macos-floor.yml's own suite, but scripts/bash-floor/no-such-suite.list is missing"; then
    pass "a suite recorded as macos-floor.yml's own with no list fails and stays out of --suites"
else
    fail "own suite with no list (suites=$SUITES_OUT, rc=$RC): $OUT"
fi
NET_SUITES=""

# -- the lists macos-floor.yml leaves out -------------------------------------

# left_tree: a clean tree with one more list, left, that floor-left.yml runs on
# a ready pull request and on main, and a list no job runs, idle.
LEFT_LISTS="$T/lists"
mkdir "$LEFT_LISTS"
printf 'workflow: .github/workflows/floor-left.yml\n# a comment\nscripts/left_test.sh\n' >"$LEFT_LISTS/left.list"
printf 'scripts/idle_test.sh\n' >"$LEFT_LISTS/idle.list"
READY_IF="github.event_name != 'pull_request' || github.event.pull_request.draft == false"
left_tree() {
    fresh
    LISTS="$LEFT_LISTS"
    cat >"$CASE/floor-left.yml" <<EOF
name: floor-left
on:
  pull_request:
    types: [opened, synchronize, reopened, ready_for_review]
  push:
    branches: [main]
    paths:
      - 'scripts/left*'
      - 'scripts/bash-floor/left.list'
      - '.github/workflows/floor-left.yml'
jobs:
  left:
    if: $READY_IF
    runs-on: macos-latest
    steps:
      - uses: actions/checkout@v4
      - run: scripts/check-bash-floor.sh --backend system left
EOF
}
ROW=$(printf 'left\ttoo slow for every day')
DAILY='["demo", "other", "short"]'
WITH_LEFT='["demo", "left", "other", "short"]'

# suites_are <label> <mode> <want>
suites_are() {
    check "$2"
    if [ "$RC" -eq 0 ] && [ "$OUT" = "$3" ]; then pass "$1"; else fail "$1 (rc=$RC): $OUT"; fi
}
# row_fails <label> <text>: the check goes red with that text, and the list is
# back in --suites, so the broken row costs time and not the list's macOS run.
row_fails() {
    check
    if [ "$RC" -eq 1 ] && has "$2"; then
        pass "$1 fails the check"
    else
        fail "$1 (rc=$RC, want 1 and [$2]): $OUT"
        return
    fi
    suites_are "  ... and the list is back in --suites" --suites "$WITH_LEFT"
}

left_tree
suites_are "a new list with a macOS job and no row lands in --suites" --suites "$WITH_LEFT"

left_tree
NOT_DAILY=$ROW
check
if [ "$RC" -eq 0 ] && has "left out, each run by its own job: left"; then
    pass "a list with a row and a job that runs it passes, and the check names it"
else
    fail "row honoured (rc=$RC): $OUT"
fi
suites_are "  ... --suites leaves it out" --suites "$DAILY"
suites_are "  ... --all-suites has it" --all-suites "$WITH_LEFT"
suites_are "  ... and --workflows has its workflow" --workflows '["floor-a.yml", "floor-b.yml", "floor-left.yml"]'

left_tree
NOT_DAILY=$(printf '%s\ngone\tnever there' "$ROW")
check
if [ "$RC" -eq 1 ] && has "suite gone: is recorded as left out of macos-floor.yml (NOT_DAILY), but scripts/bash-floor/gone.list doesn't exist"; then
    pass "a row naming a list that doesn't exist fails the check"
else
    fail "missing list (rc=$RC): $OUT"
fi

left_tree
NOT_DAILY=$(printf 'left\t ')
row_fails "a row with a blank reason" "suite left: is recorded as left out of macos-floor.yml (NOT_DAILY) with no reason"
left_tree
NOT_DAILY=left
row_fails "a row with no reason field" "(NOT_DAILY) with no reason"

left_tree
NOT_DAILY=$(printf '%s\nidle\tno job' "$ROW")
check
if [ "$RC" -eq 1 ] && has "suite idle: is recorded as left out of macos-floor.yml (NOT_DAILY), but no other workflow's macOS job runs it"; then
    pass "a row whose list no macOS job runs fails the check"
else
    fail "no job (rc=$RC): $OUT"
fi
check --all-suites
if [ "$RC" -eq 0 ] && ! has idle; then
    pass "  ... and --all-suites doesn't count the list"
else
    fail "  ... and --all-suites doesn't count the list (rc=$RC): $OUT"
fi

left_tree
NOT_DAILY=$ROW
yq -i '.env.FLOOR_FOLDED_SUITES = "short left"' "$CASE/macos-floor.yml"
row_fails "a row whose list macos-floor.yml folds" "but macos-floor.yml runs it"
left_tree
NOT_DAILY=$(printf '%s\n%s' "$ROW" "$ROW")
row_fails "a row given twice" "(NOT_DAILY) twice"

# A job that names the list but may not run it after a change lands on main.
# broken_job <label> <yq edit> <text>
broken_job() {
    left_tree
    NOT_DAILY=$ROW
    yq -i "$2" "$CASE/floor-left.yml"
    row_fails "a row whose one job $1" "$3"
}
broken_job "has a condition of its own" '.jobs.left.if = "github.actor == '"'someone'"'"' "can keep it from starting"
broken_job "needs another job" '.jobs.left.needs = "first" | .jobs.first = {"runs-on": "ubuntu-latest", "steps": [{"run": "true"}]}' \
    "the job needs another"
broken_job "continues on error" '.jobs.left["continue-on-error"] = true' "the job continues on error"
broken_job "has a matrix" '.jobs.left.strategy.matrix.os = ["macos-latest"] | .jobs.left["runs-on"] = "${{ matrix.os }}"' \
    "with no matrix"
broken_job "guards the floor step" '.jobs.left.steps[1].if = "runner.os == '"'macOS'"'"' "the floor step has a condition"
broken_job "never starts on a push" 'del(.on.push)' "its workflow names no push to main"
broken_job "starts on another branch's push" '.on.push.branches = ["next"]' "its workflow names no push to main"
broken_job "has paths-ignore" 'del(.on.push.paths) | .on.push["paths-ignore"] = ["docs/**"]' "paths-ignore"
broken_job "has a negated path" '.on.push.paths += ["!scripts/left_test.sh"]' "which this check doesn't read"
broken_job "doesn't start on the list's change" 'del(.on.push.paths[1])' "don't cover scripts/bash-floor/left.list"
broken_job "doesn't start on its suite's change" '.on.push.paths[0] = "scripts/other*"' "don't cover scripts/left_test.sh"
broken_job "doesn't start on its own change" 'del(.on.push.paths[2])' "don't cover .github/workflows/floor-left.yml"
for var in SUITE_SLICE SUITE_SLICE_COSTS SKILL_GATE_PART; do
    broken_job "runs a part of the list" ".jobs.left.env.$var = \"1/2\"" "$var is set"
done

# -- yq comes from setup-suites ------------------------------------------------

# yq_tree: a clean tree whose demo suite runs yq. Its own job and
# macos-floor.yml's matrix job both get yq from setup-suites. other only names
# yq, in comments, messages and a heredoc, and gets none.
yq_tree() {
    fresh
    NOT_DAILY=""
    LISTS="$CASE/lists"
    ROOT="$CASE/root"
    mkdir -p "$LISTS" "$ROOT/scripts" || exit 1
    cp "$SCRIPT_DIR/check-bash-floor.sh" "$ROOT/scripts/" || exit 1
    printf 'scripts/demo_test.sh\n' >"$LISTS/demo.list"
    printf 'scripts/other_test.sh\n' >"$LISTS/other.list"
    printf 'scripts/short_test.sh\n' >"$LISTS/short.list"
    printf 'got=$(yq -r .a x.yml)\n' >"$ROOT/scripts/demo_test.sh"
    cat >"$ROOT/scripts/other_test.sh" <<'EOF'
# yq reads the file here
  # yq again; yq
echo "other: yq is required" # not yq either
echo "install the tools; yq is one ($x)"
xargs -0 grep -l yq <"$x"
printf '%s\n' 'needs jq (yq is optional)'
true # it reads x; yq is what it reads it with
echo "run $(date) first; yq is needed
yq is needed here too"
cat <<TEXT
yq isn't run here
TEXT
cat <<\END-OF
yq . isn't run here either
END-OF
echo "the end"
EOF
    printf 'true\n' >"$ROOT/scripts/short_test.sh"
    yq -i '.jobs.test.steps |= [.[0], {"uses": "./.github/actions/setup-suites", "with": {"yq": "true"}}] + .[1:]' \
        "$CASE/floor-a.yml"
    set_input floor yq "\${{ matrix.suite == 'demo' }}"
}
# yq_fails <label> <text>: the check goes red with that text.
yq_fails() {
    check
    if [ "$RC" -eq 1 ] && has "$2"; then pass "$1"; else fail "$1 (rc=$RC, want 1 and [$2]): $OUT"; fi
}

yq_tree
check
if [ "$RC" -eq 0 ]; then
    pass "a suite that runs yq, given it by setup-suites in both its jobs, passes, and one that only names yq needs none"
else
    fail "yq clean (rc=$RC): $OUT"
fi

yq_tree
yq -i 'del(.jobs.test.steps[1])' "$CASE/floor-a.yml"
yq_fails "a macOS job that drops its suite's yq fails, naming the job" \
    "suite demo: scripts/demo_test.sh runs yq, but floor-a.yml job test doesn't get it from setup-suites"

# Both jobs without it match each other, so only the yq rule can catch them.
yq_tree
yq -i '.jobs.test.steps[1].with.yq = "false"' "$CASE/floor-a.yml"
set_input floor yq false
yq_fails "both jobs with yq off fail, though their setups match" \
    "scripts/demo_test.sh runs yq, but floor-a.yml job test doesn't"
if has "but macos-floor.yml job floor doesn't get it" && ! has "setup differs"; then
    pass "  ... macos-floor.yml's job is named too"
else
    fail "both jobs off: $OUT"
fi

yq_tree
yq -i '.jobs.test.steps[1] = {"run": "brew install yq"}' "$CASE/floor-a.yml"
yq_fails "a macOS job that installs its own yq fails" "floor-a.yml job test doesn't get it from setup-suites"

yq_tree
yq -i '.jobs.test.steps[1].if = "runner.os == '"'Linux'"'"' "$CASE/floor-a.yml"
yq_fails "a setup-suites step that runs on Linux only gives a macOS job no yq" "floor-a.yml job test doesn't get it"

yq_tree
yq -i '.jobs.test.steps |= [.[0]] + .[2:] + [.[1]]' "$CASE/floor-a.yml"
yq_fails "a setup-suites step after the floor call gives it no yq" "floor-a.yml job test doesn't get it"

# The folded suite: short's own job and the folded job.
yq_tree
printf 'command -v yq >/dev/null || exit 1\n' >"$ROOT/scripts/short_test.sh"
yq_fails "a folded suite that runs yq needs it from both its jobs" "but floor-b.yml job short doesn't get it"
if has "but macos-floor.yml job folded doesn't get it"; then
    pass "  ... the folded job is named"
else
    fail "folded yq: $OUT"
fi

# uses <label> <script> <line>: other's suite, whose jobs have no yq, needs it
# once that script holds that line.
uses() {
    yq_tree
    mkdir -p "$ROOT/skills/some/scripts"
    printf '%s\n' "$3" >"$ROOT/$2"
    yq_fails "$1" "$2 runs yq, but floor-b.yml job test doesn't get it"
}
uses "the script a suite tests counts" scripts/other.sh 'if ! yq . x.yml; then exit 1; fi'
uses "a yq in a pipe counts" scripts/other_test.sh 'cat x.yml | A=1 yq .'
uses "a yq in a string's command substitution counts" scripts/other_test.sh 'echo "is $(yq .a x.yml)"'
uses "a list of the tools a suite checks for counts" scripts/other_test.sh 'for tool in git python3 yq; do'
uses "a yq after a string that runs a command counts" scripts/other_test.sh '[ "$(uname)" = "Darwin" ] && yq . "$f"'
uses "a yq in a case arm counts" scripts/other_test.sh '  a|b) yq . x.yml ;;'
uses "a yq behind wrappers counts" scripts/other_test.sh 'timeout 5 env A=1 yq . x.yml'
uses "a yq behind a wrapper's own options counts" scripts/other_test.sh 'xargs -0 -n 1 yq . <x'
uses "a yq looked for beside other tools counts" scripts/other_test.sh 'command -v jq yq >/dev/null || exit 1'
uses "a yq after an assignment that runs a command counts" scripts/other_test.sh 'AT="$(date +%s)" yq -n .'
uses "a yq in a later case arm counts" scripts/other_test.sh 'case $x in a) f ;; b) yq . ;; esac'
uses "a yq after a heredoc with a quote in it counts" scripts/other_test.sh "$(printf "cat <<%sEOF\nit isn't\nEOF\nyq . x.yml" "\\")"
uses "a yq after a string that names a heredoc counts" scripts/other_test.sh \
    "$(printf "grep '<<EOF' f\nyq . x.yml\ncat <<EOF\nEOF")"
uses "a yq after a shift counts" scripts/other_test.sh "$(printf 'a=$((1<<n))\nyq . x.yml\nn')"
uses "a yq looked for with type counts" scripts/other_test.sh 'type "yq" >/dev/null 2>&1 || exit 1'
yq_tree
mkdir -p "$ROOT/skills/some/scripts"
printf 'scripts/skill-gate.sh\n' >"$LISTS/other.list"
printf 'yq . x.yml\n' >"$ROOT/skills/some/scripts/some_test.sh"
yq_fails "the skill gate's list stands for the skills' script suites" \
    "skills/some/scripts/some_test.sh runs yq, but floor-b.yml job test doesn't get it"

# macos-floor.yml's own suite, whose setup is compared with nothing.
yq_tree
printf 'scripts/hooks_test.sh\n' >"$LISTS/hooks.list"
printf 'yq . x.yml\n' >"$ROOT/scripts/hooks_test.sh"
NET_SUITES="hooks"
yq_fails "a suite of macos-floor.yml's own that runs yq and gets none fails" \
    "scripts/hooks_test.sh runs yq, but macos-floor.yml job floor doesn't get it"
set_input floor yq "\${{ matrix.suite == 'demo' || matrix.suite == 'hooks' }}"
check
if [ "$RC" -eq 0 ]; then pass "  ... and passes once the job gives it yq"; else fail "own suite with yq (rc=$RC): $OUT"; fi
NET_SUITES=""

# A list left out of macos-floor.yml that runs yq starts on a change to the
# action, which holds yq's version.
left_yq_tree() {
    left_tree
    NOT_DAILY=$ROW
    ROOT="$CASE/root"
    mkdir -p "$ROOT/scripts" && cp "$SCRIPT_DIR/check-bash-floor.sh" "$ROOT/scripts/" || exit 1
    printf 'yq . x.yml\n' >"$ROOT/scripts/left_test.sh"
    yq -i '.jobs.left.steps |= [.[0], {"uses": "./.github/actions/setup-suites", "with": {"yq": "true"}}] + .[1:]' \
        "$CASE/floor-left.yml"
}
left_yq_tree
row_fails "a row whose list runs yq and whose workflow doesn't start on the setup action" \
    "don't cover .github/actions/setup-suites/action.yml"
left_yq_tree
yq -i '.on.push.paths += [".github/actions/setup-suites/action.yml"]' "$CASE/floor-left.yml"
check
if [ "$RC" -eq 0 ]; then pass "  ... and passes once it does"; else fail "left yq (rc=$RC): $OUT"; fi

# The floor runner's yq is the action's.
# runner_yq <label> <variable> <value or nothing>: that line of the runner
# changed, or taken out.
runner_yq() {
    yq_tree
    awk -v name="$2" -v value="$3" 'index($0, name "=") == 1 { if (value != "") print name "=\"" value "\""; next } { print }' \
        "$SCRIPT_DIR/check-bash-floor.sh" >"$ROOT/scripts/check-bash-floor.sh"
    yq_fails "$1" "scripts/check-bash-floor.sh has $2 ${3:-nowhere}, and setup-suites' action.yml has"
}
ZEROS=$(printf '%064d' 0)
runner_yq "the floor runner at another yq version than the action fails" FLOOR_YQ_VERSION v4.40.0
runner_yq "the floor runner with another amd64 yq checksum than the action fails" FLOOR_YQ_SHA256_AMD64 "$ZEROS"
runner_yq "the floor runner with no yq version line fails" FLOOR_YQ_VERSION ""
NOT_DAILY=""
LISTS=""
ROOT=""

# The repository's own set: these six are out of macos-floor.yml and nothing
# else that a macOS job runs is.
all=$("$CHECK" --all-suites 2>&1)
daily=$("$CHECK" --suites 2>&1)
left=$(python3 -c 'import json, sys
print(" ".join(sorted(set(json.loads(sys.argv[1])) - set(json.loads(sys.argv[2])))))' "$all" "$daily" 2>&1)
if [ "$left" = "ci-guards handoff run-evals script-lints shipped-scripts slow-guards" ]; then
    pass "this repository leaves out the six lists named here and no other"
else
    fail "this repository's left-out lists: [$left]"
fi

# -- a suite in slices ---------------------------------------------------------

# sliced_tree: demo, which needs jq, runs in two slices in a job of its own.
sliced_tree() {
    fresh
    yq -i '.env.FLOOR_SLICED_SUITES = "demo"
        | .jobs.floor.strategy.matrix.suite = ["other"]
        | .jobs.demo = {
            "name": "macOS floor: demo (${{ matrix.slice }}/2)",
            "strategy": {"fail-fast": false, "matrix": {"slice": [1, 2]}},
            "runs-on": "macos-latest",
            "env": {"SUITE_SLICE": "${{ matrix.slice }}/2"},
            "steps": [
              {"uses": "actions/checkout@v4", "with": {"fetch-depth": 0}},
              {"uses": "./.github/actions/setup-suites", "with": {"jq": true}},
              {"env": {"SUITE": "demo"}, "run": "scripts/check-bash-floor.sh --backend system \"$SUITE\""}]}' \
        "$CASE/macos-floor.yml"
    set_input floor jq false
}
sliced_tree
check
if [ "$RC" -eq 0 ] && has "1 in a job each and 1 in the folded job; in slices: demo"; then
    pass "a suite run in slices by a job of its own, with its own setup, passes"
else
    fail "sliced suite (rc=$RC): $OUT"
fi
# sliced_fails <label> <yq edit> <text>
sliced_fails() {
    sliced_tree
    yq -i "$2" "$CASE/macos-floor.yml"
    check
    if [ "$RC" -eq 1 ] && has "$3"; then pass "$1 fails"; else fail "$1 (rc=$RC): $OUT"; fi
}
sliced_fails "a sliced suite with no job" 'del(.jobs.demo)' \
    "suite demo: is in FLOOR_SLICED_SUITES, but 0 jobs of macos-floor.yml with a slice matrix run it"
sliced_fails "a sliced suite with two jobs" '.jobs.demo2 = .jobs.demo' \
    "suite demo: is in FLOOR_SLICED_SUITES, but 2 jobs"
sliced_fails "a sliced job whose suite the list doesn't name" 'del(.env.FLOOR_SLICED_SUITES)' \
    "suite demo: runs in slices in macos-floor.yml job demo, but isn't a floor suite FLOOR_SLICED_SUITES names"
sliced_fails "a sliced suite no workflow runs" '.env.FLOOR_SLICED_SUITES = "demo gone"' \
    "suite gone: is in FLOOR_SLICED_SUITES, but no workflow runs it"
sliced_fails "a suite both sliced and folded" '.env.FLOOR_SLICED_SUITES = "demo short"' \
    "suite short: is in FLOOR_SLICED_SUITES and in FLOOR_FOLDED_SUITES"
sliced_fails "a sliced job whose name has another slice count" \
    '.jobs.demo.name = "macOS floor: demo (${{ matrix.slice }}/3)"' "suite demo: macos-floor.yml job demo is named"
sliced_fails "a sliced job that sets no SUITE_SLICE" 'del(.jobs.demo.env)' "sets SUITE_SLICE to ''"
sliced_fails "a condition on a sliced job's floor step" '.jobs.demo.steps[2].if = "matrix.slice != 2"' \
    "the floor step of macos-floor.yml job demo has a condition"
sliced_fails "a sliced job without a tool the suite's own job installs" '.jobs.demo.steps[1].with.jq = false' \
    "suite demo: setup differs from floor-a.yml job test"

# The suites job of this repository's macos-floor.yml, run here: the suites it
# gives the floor matrix, the folded job and the slices are every floor suite,
# each once, and the sliced ones are recorded in the notice.
FLOOR_YML="$SCRIPT_DIR/../.github/workflows/macos-floor.yml"
yq -r '.jobs.suites.steps[] | select(.id == "list") | .run' "$FLOOR_YML" >"$T/list-step.sh"
: >"$T/list-out"
list_log=$(cd "$SCRIPT_DIR/.." && GITHUB_OUTPUT="$T/list-out" \
    FLOOR_FOLDED_SUITES=$(yq -r '.env.FLOOR_FOLDED_SUITES' "$FLOOR_YML") \
    FLOOR_SLICED_SUITES=$(yq -r '.env.FLOOR_SLICED_SUITES' "$FLOOR_YML") bash "$T/list-step.sh" 2>&1)
placed=$({ sed -n 's/^alone=//p' "$T/list-out" | jq -r '.[]'
    sed -n 's/^folded=//p' "$T/list-out" | tr ' ' '\n'
    yq -r '.env.FLOOR_SLICED_SUITES' "$FLOOR_YML" | tr ' ' '\n'; } | LC_ALL=C sort)
want=$(sed -n 's/^suites=//p' "$T/list-out" | jq -r '.[]' | LC_ALL=C sort)
if [ -n "$want" ] && [ "$placed" = "$want" ] \
    && grep -qxF "::notice title=macOS floor: sliced::coordinate" <<<"$list_log"; then
    pass "this repository's suites job places every floor suite once, coordinate in the slices"
else
    fail "suites job: placed [$placed], want [$want], log: $list_log"
fi

fresh
rm "$CASE/macos-floor.yml"
check
if [ "$RC" -eq 1 ] && has "macos-floor.yml is missing, so the suites it runs lose their daily macOS run on main" \
    && has "the lists in NOT_DAILY run in their own workflows" && ! has "no suite runs after merge"; then
    pass "no macos-floor.yml fails, saying which macOS runs are lost and which aren't"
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
CHECK_MACOS_FLOOR_SETUP_ACTION="$CASE/no-such-action.yml"
export CHECK_MACOS_FLOOR_SETUP_ACTION
check
SETUP_RC=$RC
SETUP_OUT=$OUT
check --suites
unset CHECK_MACOS_FLOOR_SETUP_ACTION
if [ "$SETUP_RC" -eq 2 ] && grep -qF "could not read the setup-suites action" <<<"$SETUP_OUT" \
    && [ "$RC" -eq 0 ]; then
    pass "a setup-suites action that can't be read exits 2 when checking, and --suites doesn't need it"
else
    fail "no action (rc=$SETUP_RC, --suites rc=$RC): $SETUP_OUT"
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
