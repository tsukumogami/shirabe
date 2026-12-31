#!/usr/bin/env bash
# late-test-rounds-routes_test.sh -- a run with no panel retry left goes back to
# the review panels for a late test edit at most twice, and starts no suite
# while an edited test is due, routed through work-on.md by a real koto
# (references/red-first.md, A late edit with no retry left)
# Part of the work-on skill
#
# late-test-rounds_test.sh and late-test-rounds-merge_test.sh pin what
# test-change.sh answers, against a koto stand-in. This suite asks where the
# run goes on those answers, and whether the count read from koto's own log
# holds over a whole run.
#
#   before the suite  verification_ready's tests_due on each of its answers: a
#                     go starts nothing unless it exits 0 (tests/run.sh leaves a
#                     line for each start). 4 goes back with panels_due, with
#                     and without a retry left; 5 takes one judgment in place;
#                     3 and 2 leave `blocked`, and a go given at 2 starts
#                     the suite once the record reads again
#   pass_counting     two late rounds reach the panels and leave panel_retries
#                     as it was; the third is refused, and one reader then
#                     lets the run go on or ends it
#   a finding         a blocking finding in a late round ends the run
#   no panel yet      a run no panel has judged gets no late round
#   the type question a `task` or `docs` run comes back to the panels with no
#                     question, and is asked again once nothing is due
#   ci_pass_counting  the same two rounds after CI, in a fixture of the shipped
#                     blocks
#   an older template a run opened under the template before late rounds gets
#                     both rounds, one further lap while a reader could still
#                     settle the test, and then ends; laps made before
#                     test-change.sh printed the line aren't counted
#
# Nothing here calls GitHub: the gh stand-in serves the fixture's issues and
# its pull request.
#
# Usage: late-test-rounds-routes_test.sh
#
# Exit codes:
#   0 -- all cases pass, or koto is absent and the engine cases skipped
#   1 -- one or more cases failed

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
. "$(dirname "$0")/../../../scripts/lib/unit-ended-fixture.sh" || exit 1
# verification's launcher is a koto background action; koto next settles it
# before it answers, so one tick shows where the run went.
ktg_settle_background

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SKILL_DIR=$(cd "$SCRIPT_DIR/.." && pwd)
TEMPLATE="$SKILL_DIR/koto-templates/work-on.md"
PLUGIN_ROOT=$(cd "$SKILL_DIR/../.." && pwd)
# The last commit whose work-on.md has no late rounds.
OLD_COMMIT=1009e4bb9

PASS_COUNT=0
FAIL_COUNT=0
pass() { echo "PASS: $*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { echo "FAIL: $*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }

command -v jq  >/dev/null 2>&1 || suite_skip "jq not on PATH -- no case ran"
command -v git >/dev/null 2>&1 || suite_skip "git not on PATH -- no case ran"
command -v koto >/dev/null 2>&1 || suite_skip "koto not on PATH -- engine cases did not run"
[ -f "$TEMPLATE" ] || { echo "FAIL: template not found at $TEMPLATE" >&2; exit 1; }

WORKDIR=$(mktemp -d) || exit 1
cleanup() { [ -n "${WORKDIR:-}" ] && rm -rf "$WORKDIR"; return 0; }
ktg_on_exit cleanup

# The older template, read before HOME moves. A shallow clone may not have the
# commit; CI is meant to run these cases, so there that is a failure.
OLD="$WORKDIR/old/work-on.md"
mkdir -p "$WORKDIR/old"
git -C "$PLUGIN_ROOT" show "$OLD_COMMIT:skills/work-on/koto-templates/work-on.md" > "$OLD" 2>/dev/null || {
    rm -f "$OLD"
    if [ -n "${CI:-}" ]; then
        fail "the older template: commit $OLD_COMMIT is not in this clone, and CI is meant to run its cases"
    else
        echo "NOTE: commit $OLD_COMMIT is not in this clone; the older template's cases did not run"
    fi
}

. "$SCRIPT_DIR/testdata/test-change-routes-testlib.sh" || exit 1
test_change_repo || exit 1

# The templates the cases drive, each as it is but for light_review's audit
# pick, which sends about one light run in five to the full panels by a hash no
# case can choose.
stub_gate "$TEMPLATE" "$WORKDIR/shipped/work-on.md" light_review audited 1
TEMPLATE="$WORKDIR/shipped/work-on.md"
# QUIET: the check in front of the suite passes too, so a due test meets
# pass_counting, as one does that is edited while the suite runs.
QUIET="$WORKDIR/quiet/work-on.md"
stub_gate "$TEMPLATE" "$QUIET" verification_ready tests_due 0
if [ -f "$OLD" ]; then
    stub_gate "$OLD" "$WORKDIR/older/work-on.md" light_review audited 1
    OLD="$WORKDIR/older/work-on.md"
fi

# ------------------------------------------------------------- helpers --------

COMPLETE='{"implementation_status":"complete","local_suites":"left_to_verification"}'
SPENT='scrutiny 3
scrutiny 2
scrutiny 1'
spend() { printf '%s\n' "$SPENT" | koto context add "$1" panel_retries >/dev/null 2>&1; }
retries_kept() {
    [ "$(koto context get "$S" panel_retries 2>/dev/null)" = "$SPENT" ] \
        && pass "$1: panel_retries is as it was" || fail "$1: panel_retries is [$(koto context get "$S" panel_retries 2>/dev/null)]"
}
suites() { grep -c . "$WORKDIR/suite-runs" 2>/dev/null || true; }

# late_edit <n>: the run's own edit number <n> of the judged test, tests only.
late_edit() {
    printf '[ "$(./greet.sh Name%s)" = "Hello, Name%s" ] || { echo "expected Hello, Name%s"; exit 1; }\n' "$1" "$1" "$1" >> tests/greet_test.sh
    git commit -q -am "test: check one more name ($1)"
}

# judged <session> [<init vars>...]: a light, local run whose panel judged the
# edited test `corrects`, at verification_ready with nothing due.
judged() {
    S=$1
    shift
    walk "$S" 2 light --var VERIFICATION=local "$@" || return 1
    drop_mark
    git commit -q -am "feat: drop the exclamation mark"
    tick "$S" "$COMPLETE"
    [ "$STATE" = issue_type_routing ] && tick "$S" '{"issue_type":"code"}'
    [ "$STATE" = light_review ] || { fail "$S: at [$STATE], expected light_review"; return 1; }
    record_round "$S" light "[{\"seat\":\"reviewer\",\"findings\":[],$JUDGED}]"
    tick "$S"
    [ "$STATE" = verification_ready ] || { fail "$S: at [$STATE], expected verification_ready"; return 1; }
}

REVERIFIED='[{"seat":"reverifier","findings":[],"answers":[],"test_edits":[{"path":"tests/greet_test.sh","judgment":"corrects"}]}]'
WEAKENED='[{"seat":"reverifier","findings":[],"answers":[],"test_edits":[{"path":"tests/greet_test.sh","judgment":"weakens"}]}]'

# to_panel <label>: from implementation with no new commit to the panel the test
# is due for, with no question about the issue's type.
to_panel() {
    expect_state "$1: the run goes back" implementation
    tick "$S" "$COMPLETE"
    expect_state "$1: the panel is reached with no type question" light_review
}
# through_panel <label>: the same, and the re-verifier's `corrects`.
through_panel() {
    to_panel "$1"
    record_round "$S" light "$REVERIFIED"
    tick "$S"
    expect_state "$1: judged corrects" verification_ready
}

# due_now <n>: a late edit committed at verification_ready, and the go.
due_now() {
    late_edit "$1"
    settle_verification "$S"
}

# first_line <label> <gate> <text>: the gate's output starts with <text>.
first_line() {
    case "$(gate_stdout "$2" | head -n 1)" in
        "$3"*) pass "$1: the first line is [$3]" ;;
        *) fail "$1: $2 printed [$(gate_stdout "$2" | head -c 600)], expected first [$3]" ;;
    esac
}
# says <label> <gate> <text>
says() {
    case "$(gate_stdout "$2")" in
        *"$3"*) pass "$1: the hold says [$3]" ;;
        *) fail "$1: $2 printed [$(gate_stdout "$2" | head -c 900)], expected [$3]" ;;
    esac
}
gate_exit() {
    printf '%s' "$RESP" | jq -r --arg g "$1" '[.blocking_conditions[]? | select(.name == $g) | .output.exit_code] | first // 0'
}
exits() {
    [ "$(gate_exit "$2")" = "$3" ] && pass "$1: $2 exits $3" || fail "$1: $2 exits [$(gate_exit "$2")], expected $3"
}
# reason_has <label> <text>: the run's failure_reason has it.
reason_has() {
    case "$(koto context get "$S" failure_reason 2>/dev/null)" in
        *"$2"*) pass "$1: the run's reason says [$2]" ;;
        *) fail "$1: failure_reason is [$(koto context get "$S" failure_reason 2>/dev/null)], expected [$2]" ;;
    esac
}
# record_has <label> <text>: test-change.sh record prints it.
record_has() {
    "$TC" record "$S" > "$WORKDIR/r.out" 2>&1
    grep -qF -- "$2" "$WORKDIR/r.out" && pass "$1: record says [$2]" || fail "$1: record printed [$(cat "$WORKDIR/r.out")], expected [$2]"
}

# reader <answer>: one fresh reader's judgment of what is due, in place.
reader() {
    "$PS" --late-plan "$S" "$WORKDIR/late.md" >/dev/null 2>"$WORKDIR/plan.err" || { fail "$S: --late-plan failed: $(cat "$WORKDIR/plan.err")"; return; }
    koto context get "$S" late_edit_scope.json 2>/dev/null \
        | jq --arg j "$1" '{run, judgments: [.items[] | {path: .item, judgment: $j, reason: "one more name is checked"}]}' > "$WORKDIR/late.json"
    "$PS" --late-record "$S" "$WORKDIR/late.json" --reader helper-1 >/dev/null 2>"$WORKDIR/plan.err" || fail "$S: --late-record failed: $(cat "$WORKDIR/plan.err")"
}

# ==============================================================================
echo "--- before the suite: a go starts nothing while an edited test is due"

# go_starts_nothing <label>: the go leaves the run where it is, with no suite.
go_starts_nothing() {
    local before
    before=$(suites)
    tick "$S" '{"verification_go":"go"}'
    expect_state "$1: a go" verification_ready
    [ "$(suites)" = "$before" ] && [ "$(visits "$S" verification)" = "$VERIFIED" ] \
        && pass "$1: no suite was started" || fail "$1: suites went from $before to $(suites), verification was entered $(visits "$S" verification) times"
}
# go_starts <label>: the go runs the suite once.
go_starts() {
    local before
    before=$(suites)
    settle_verification "$S"
    [ "$(suites)" = $((before + 1)) ] && pass "$1: the suite ran once" || fail "$1: suites went from $before to $(suites)"
    expect_state "$1: counted after it" finalization
}

VERIFIED=0
if judged lr_retry_left; then
    late_edit 1
    tick "$S"
    exits "a retry left" tests_due 4
    says "a retry left" tests_due "tests/greet_test.sh due for light"
    case "$(gate_stdout tests_due)" in
        *"late round:"*) fail "a retry left: the hold speaks of a late round: [$(gate_stdout tests_due)]" ;;
        *) pass "a retry left: no late round is named" ;;
    esac
    go_starts_nothing "a retry left"
    tick "$S" '{"verification_go":"panels_due"}'
    through_panel "a retry left"
    go_starts "a retry left, judged"
fi

# A reader's `weakens` closes the late rounds, not the way a retry pays for.
if judged lr_retry_weakens; then
    late_edit 1
    tick "$S"
    reader weakens
    tick "$S"
    exits "a retry left, a reader's weakens" tests_due 4
    go_starts_nothing "a retry left, a reader's weakens"
    tick "$S" '{"verification_go":"panels_due"}'
    to_panel "a retry left, a reader's weakens"
fi

if judged lr_before; then
    spend "$S"
    for n in 1 2; do
        late_edit "$n"
        tick "$S"
        exits "round $n" tests_due 4
        first_line "round $n" tests_due "late round: counts, $((n - 1)) of 2 used"
        go_starts_nothing "round $n"
        tick "$S" '{"verification_go":"panels_due"}'
        through_panel "round $n"
    done
    retries_kept "two rounds from verification_ready"
    late_edit 3
    tick "$S"
    exits "both used" tests_due 5
    says "both used" tests_due "late rounds: 2 of 2 used"
    says "both used" tests_due "one judgment here can clear this"
    go_starts_nothing "both used"
    tick "$S" '{"verification_go":"panels_due"}'
    expect_state "both used: panels_due leads nowhere" verification_ready
    reader corrects
    tick "$S"
    go_starts "both used, judged corrects in place"
fi

if judged lr_before_ends; then
    spend "$S"
    for n in 1 2; do
        late_edit "$n"
        tick "$S" '{"verification_go":"panels_due"}'
        through_panel "round $n"
    done
    late_edit 3
    tick "$S"
    reader weakens
    tick "$S"
    expect_state "a reader's weakens before the suite" verification_ready
    exits "a reader's weakens before the suite" tests_due 3
    go_starts_nothing "a reader's weakens before the suite"
    tick "$S" '{"verification_go":"panels_due"}'
    expect_state "a reader's weakens: panels_due leads nowhere" verification_ready
    says "a reader's weakens before the suite" tests_due "late rounds: 2 of 2 used"
    jq -n --arg d "$(gate_stdout tests_due | head -c 2000)" '{verification_go: "blocked", detail: $d}' > "$WORKDIR/ev.json"
    tick "$S" "@$WORKDIR/ev.json"
    expect_state "blocked before the suite" done_blocked
    reason_has "blocked before the suite" "late rounds: 2 of 2 used"
    reason_has "blocked before the suite" "tests/greet_test.sh"
fi

if judged lr_unread; then
    late_edit 1
    printf 'not json' | koto context add "$S" verdict_ledger.json >/dev/null 2>&1
    tick "$S"
    exits "a record that can't be read" tests_due 2
    said=$(printf '%s' "$RESP" | jq -r '.blocking_conditions[]? | select(.name == "tests_due") | .failure.captured.stderr // ""')
    case "$said" in
        *"test-change: could not classify the unit's test files: test-classify: could not compare the tests with what the panels last judged"*)
            pass "a record that can't be read: the gate says what it couldn't compare" ;;
        *) fail "a record that can't be read: the gate's stderr is [$said]" ;;
    esac
    go_starts_nothing "a record that can't be read"
    tick "$S" '{"verification_go":"blocked","detail":"the verdict record can'"'"'t be read"}'
    expect_state "a record that can't be read: blocked still ends the run" done_blocked
fi

# The go given at exit 2 stays in force: no other go follows it here.
if judged lr_unread_repaired; then
    koto context get "$S" verdict_ledger.json > "$WORKDIR/ledger.kept" 2>/dev/null
    printf 'not json' | koto context add "$S" verdict_ledger.json >/dev/null 2>&1
    go_starts_nothing "a record repaired after the go"
    exits "a record repaired after the go" tests_due 2
    before=$(suites)
    koto context add "$S" verdict_ledger.json < "$WORKDIR/ledger.kept" >/dev/null 2>&1
    tick "$S"
    # settle_verification gives a go of its own at verification_ready.
    [ "$STATE" = verification_ready ] || settle_verification "$S"
    [ "$(suites)" = $((before + 1)) ] && pass "a record repaired after the go: a tick without data started the suite" \
        || fail "a record repaired after the go: suites went from $before to $(suites), at [$STATE]"
    expect_state "a record repaired after the go: counted after it" finalization
fi

# ==============================================================================
echo "--- pass_counting: two late rounds, and no third"

# two_rounds <session> <first answer> <second answer>: both rounds, from
# pass_counting, and then a third late edit there. JUDGE names the walk before
# them, judged unless a case sets it.
two_rounds() {
    local n=0 a
    "${JUDGE:-judged}" "$1" || return 1
    spend "$S"
    for a in "$2" "$3"; do
        n=$((n + 1))
        due_now "$n"
        expect_state "$S, round $n: held after the suite" pass_counting
        first_line "$S, round $n" tests_counted "late round: counts, $((n - 1)) of 2 used"
        tick "$S" "{\"counting_status\":\"$a\",\"detail\":\"round $n\"}"
        through_panel "$S, round $n ($a)"
    done
    retries_kept "$S, after both rounds"
    due_now 3
    expect_state "$S: a third late edit" pass_counting
}

if TEMPLATE="$QUIET" two_rounds lr_count panels_due declined; then
    exits "both used" tests_counted 5
    says "both used" tests_counted "late rounds: 2 of 2 used"
    for a in panels_due declined test_gap; do
        tick "$S" "{\"counting_status\":\"$a\",\"detail\":\"a third round\"}"
        expect_state "both used: $a is refused" pass_counting
    done
    [ "$(visits "$S" implementation)" = 3 ] && pass "both used: no third round was made" || fail "implementation was entered $(visits "$S" implementation) times"
    record_has "both used" "late rounds: 2 of 2 used"
    reader corrects
    tick "$S"
    expect_state "both used: a reader's corrects lets the run go on" finalization
fi

# judged_fix <session>: judged for a fix whose own check, which the suite doesn't
# run, still fails after the change.
judged_fix() {
    S=$1
    shift
    walk "$S" 1 light --var VERIFICATION=local "$@" || return 1
    [ "$STATE" = reproduce ] || { fail "$S: at [$STATE], expected reproduce"; return 1; }
    printf '%s\n' '#!/bin/sh' "out=\$(./greet.sh '' 2>&1)" \
        '[ "$out" = "error: name required" ] || { echo "expected error: name required, got $out"; exit 1; }' > tests/empty_name.sh
    git add tests/empty_name.sh
    git commit -q -m "test: reproduce the empty name"
    printf '%s' "Running \`./greet.sh ''\` prints \`Hello, !\` instead of \`error: name required\`" > "$WORKDIR/passage"
    "$RF" red "$S" --marker "error: name required" --passage-file "$WORKDIR/passage" -- sh tests/empty_name.sh >/dev/null 2>"$WORKDIR/red.err" \
        || { fail "$S: the red was not recorded: $(cat "$WORKDIR/red.err")"; return 1; }
    tick "$S"
    drop_mark
    git commit -q -am "fix: drop the exclamation mark"
    tick "$S" "$COMPLETE"
    [ "$STATE" = issue_type_routing ] && tick "$S" '{"issue_type":"code"}'
    [ "$STATE" = light_review ] || { fail "$S: at [$STATE], expected light_review"; return 1; }
    record_round "$S" light "[{\"seat\":\"reviewer\",\"findings\":[],$JUDGED}]"
    tick "$S"
    [ "$STATE" = verification_ready ] || { fail "$S: at [$STATE], expected verification_ready"; return 1; }
}

# With both rounds used a failed green can't take the run past the panels again.
# The test is cleared in place first; then the green's own edge is open.
if JUDGE=judged_fix TEMPLATE="$QUIET" two_rounds lr_green panels_due panels_due; then
    "$RF" green "$S" > "$WORKDIR/g.out" 2>&1
    grep -q '^failed:' "$WORKDIR/g.out" && pass "both used, a failing green: the green is recorded as failed" || fail "red-first.sh green printed [$(cat "$WORKDIR/g.out")]"
    tick "$S"
    exits "both used, a failing green" tests_counted 5
    exits "both used, a failing green" fix_green 1
    tick "$S" '{"counting_status":"green_failed"}'
    expect_state "both used, a failing green: green_failed is refused" pass_counting
    [ "$(visits "$S" implementation)" = 3 ] && pass "both used, a failing green: no third lap was made" || fail "implementation was entered $(visits "$S" implementation) times"
    reader corrects
    # koto keeps the answer it refused, so it counts once the test is cleared.
    tick "$S"
    expect_state "both used, a failing green, judged corrects: green_failed is taken" implementation
    record_has "both used, a failing green, judged corrects" "late rounds: 2 of 2 used"
fi

if TEMPLATE="$QUIET" two_rounds lr_count_ends test_gap panels_due; then
    reader cant_tell
    tick "$S"
    expect_state "both used: a reader's cant_tell ends the run" done_blocked
    reason_has "both used" "retry budget is spent"
    reason_has "both used" "test-change.sh record"
    record_has "both used, ended" "late rounds: 2 of 2 used"
    record_has "both used, ended" "tests/greet_test.sh"
fi

# Uncommitted changes hold a run that has both rounds used, and give it no third.
if TEMPLATE="$QUIET" two_rounds lr_count_dirty panels_due panels_due; then
    echo '# dirty' >> greet.sh
    tick "$S"
    expect_state "both used, uncommitted changes: the run stays" pass_counting
    exits "both used, uncommitted changes" tests_counted 2
    says "both used, uncommitted changes" tests_counted "once they are committed the run ends"
    for a in panels_due declined test_gap; do
        tick "$S" "{\"counting_status\":\"$a\",\"detail\":\"a third round\"}"
        expect_state "both used, uncommitted changes: $a is refused" pass_counting
    done
    git commit -q -am "fix: committed"
    tick "$S"
    expect_state "both used, the changes committed: the run ends as it said" done_blocked
fi

if TEMPLATE="$QUIET" two_rounds lr_count_blocked panels_due panels_due; then
    jq -n --arg d "$(gate_stdout tests_counted | head -c 2000)" '{counting_status: "blocked", detail: $d}' > "$WORKDIR/ev.json"
    tick "$S" "@$WORKDIR/ev.json"
    expect_state "both used: blocked ends the run" done_blocked
    reason_has "both used, blocked" "late rounds: 2 of 2 used"
fi

# A reader who couldn't tell leaves the test to the panels, in rounds that count, and
# isn't asked again, not even about another edit. After the second the run ends.
if TEMPLATE="$QUIET" judged lr_cant_tell; then
    spend "$S"
    due_now 1
    reader cant_tell
    for n in 1 2; do
        tick "$S"
        expect_state "a reader couldn't tell, round $n" pass_counting
        exits "a reader couldn't tell, round $n" tests_counted 4
        first_line "a reader couldn't tell, round $n" tests_counted "late round: counts, $((n - 1)) of 2 used"
        "$PS" --late-plan "$S" "$WORKDIR/late.md" > "$WORKDIR/plan.out" 2>&1 \
            && fail "a reader couldn't tell, round $n: a second reader was planned" \
            || pass "a reader couldn't tell, round $n: no second reader"
        tick "$S" '{"counting_status":"panels_due"}'
        through_panel "a reader couldn't tell, round $n"
        due_now $((n + 1))
    done
    expect_state "a reader couldn't tell, both rounds used: the run ends" done_blocked
    [ "$(visits "$S" implementation)" = 3 ] && pass "a reader couldn't tell: two rounds were made" || fail "implementation was entered $(visits "$S" implementation) times"
    # What the gate printed as it ended the run: asked now, status only says that the
    # run has left pass_counting.
    jq -rs '[.[] | select(.type == "gate_evaluated" and .payload.gate == "tests_counted")] | last | .payload.stdout // ""' "$(slog "$S")" > "$WORKDIR/s.out" 2>&1
    grep -q "tests/greet_test.sh was already read in this run as cant_tell: the reader couldn't tell" "$WORKDIR/s.out" \
        && pass "a reader couldn't tell: the end names the test and the answer" || fail "the gate ended the run with: [$(cat "$WORKDIR/s.out")]"
fi

echo "--- a late round for product code and a test edit in one commit"
if TEMPLATE="$QUIET" judged lr_code; then
    spend "$S"
    echo '# one more line' >> greet.sh
    late_edit 1
    [ "$(git show --name-only --format= HEAD | tr '\n' ' ')" = "greet.sh tests/greet_test.sh " ] \
        && pass "one commit has the code and the test" || fail "the commit has [$(git show --name-only --format= HEAD)]"
    settle_verification "$S"
    expect_state "code and test: held after the suite" pass_counting
    exits "code and test" tests_counted 4
    first_line "code and test" tests_counted "late round: counts, 0 of 2 used"
    says "code and test: one reader can't settle it" tests_counted "greet.sh changed since light judged, and it is not a test"
    tick "$S" '{"counting_status":"panels_due"}'
    to_panel "code and test"
    # The re-verifier reviews the code's difference as well as the test.
    koto context get "$S" light_scope.json 2>/dev/null \
        | jq -e '.decisions[] | select(.seat == "reverifier") | .fix_review == true and (.due_items | length) == 1' >/dev/null \
        && pass "code and test: one re-verifier reads both" || fail "code and test: the plan is [$(koto context get "$S" light_scope.json 2>/dev/null)]"
    record_round "$S" light "$REVERIFIED"
    tick "$S"
    expect_state "code and test: judged" verification_ready
    settle_verification "$S"
    expect_state "code and test: counted" finalization
    retries_kept "code and test"
    record_has "code and test" "late rounds: 1 of 2 used"
fi

echo "--- a merge round: koto's log keeps its line, and the same merged commit counts the next time"
if judged lr_merge; then
    spend "$S"
    git checkout -q main
    BEFORE_MERGE=$(git rev-parse HEAD)
    awk '{ print } NR == 1 { print "# main says so" }' tests/greet_test.sh > "$WORKDIR/t" && cat "$WORKDIR/t" > tests/greet_test.sh
    git commit -q -am "test: main has a line of its own"
    MERGED=$(git rev-parse HEAD)
    git checkout -q "case-$S"
    git merge -q --no-edit main >/dev/null 2>&1 || fail "the merge conflicts"
    tick "$S"
    exits "a merge" tests_due 4
    first_line "a merge" tests_due "late round: merge $MERGED, 0 of 2 used, at $(git rev-parse HEAD)"
    tick "$S" '{"verification_go":"panels_due"}'
    expect_state "a merge: the run goes back" implementation
    jq -r 'select(.type == "gate_evaluated" and .payload.gate == "tests_due") | .payload.stdout | split("\n")[0]' "$(slog "$S")" 2>/dev/null \
        | grep "^late round: merge $MERGED, " >/dev/null && pass "a merge: koto's log has the line" || fail "a merge: koto's log has no such line"
    record_has "a merge" "late rounds: 0 of 2 used"
    record_has "a merge" "not counted, after the merge of $MERGED, from verification_ready"
    # Back at the check with no panel having judged it in between.
    koto rewind "$S" >/dev/null 2>&1
    tick "$S"
    expect_state "a merge: rewound to the check" verification_ready
    first_line "the same merged commit again" tests_due "late round: counts, 0 of 2 used"
    # A directed move to implementation is a round like any other.
    koto next "$S" --to implementation --by check:late-rounds --no-cleanup >"$WORKDIR/to.out" 2>&1 || fail "--to implementation: $(cat "$WORKDIR/to.out")"
    [ "$(jq -rs '[.[] | select(.type == "directed_transition")] | length' "$(slog "$S")")" = 1 ] \
        && pass "a directed move is in koto's log" || fail "koto's log has no directed move"
    record_has "a directed move" "late rounds: 1 of 2 used"
    git branch -q -f main "$BEFORE_MERGE"
fi

echo "--- a late round grants no retry: a blocking finding in it ends the run"
if TEMPLATE="$QUIET" judged lr_finding; then
    spend "$S"
    due_now 1
    tick "$S" '{"counting_status":"panels_due"}'
    to_panel "a late round"
    record_round "$S" light "$WEAKENED"
    tick "$S"
    expect_state "a weakens in the late round holds the panel" light_review
    "$SCRIPT_DIR/panel-retry-budget.sh" "$S" light_review > "$WORKDIR/b.out" 2>&1; RC=$?
    [ "$RC" != 0 ] && pass "the budget grants no retry" || fail "panel-retry-budget.sh granted one: [$(cat "$WORKDIR/b.out")]"
    retries_kept "a refused retry"
    jq -n --arg r "$(sed -n 's/^verdict=escalate reason=//p' "$WORKDIR/b.out")" '{light_outcome: "blocking_escalate", failure_reason: $r}' > "$WORKDIR/ev.json"
    tick "$S" "@$WORKDIR/ev.json"
    expect_state "the run ends" done_blocked
    [ "$(visits "$S" pass_counting)" = 1 ] && pass "the weakened test was never counted" || fail "pass_counting was entered $(visits "$S" pass_counting) times"
fi

# ==============================================================================
echo "--- no panel has judged the run: no late round"

# unjudged <session>: a run routed as a task, with an edited test no panel saw.
unjudged() {
    S=$1
    walk "$S" 2 light --var VERIFICATION=local --var ISSUE_TYPE=task || return 1
    drop_mark
    git commit -q -am "feat: drop the exclamation mark"
    tick "$S" "$COMPLETE"
    expect_state "$S: no panel yet, so the type is asked" issue_type_routing
    [ "${2:-}" = spent ] && spend "$S"
    tick "$S" '{"issue_type":"task"}'
}

VERIFIED=0
if unjudged lr_none_before spent; then
    expect_state "no panel, budget spent" verification_ready
    exits "no panel, budget spent" tests_due 3
    says "no panel, budget spent" tests_due "no panel has judged"
    go_starts_nothing "no panel, budget spent"
    tick "$S" '{"verification_go":"panels_due"}'
    expect_state "no panel, budget spent: panels_due leads nowhere" verification_ready
fi
if unjudged lr_none_before_lap; then
    exits "no panel, a retry left" tests_due 4
    go_starts_nothing "no panel, a retry left"
    tick "$S" '{"verification_go":"panels_due"}'
    expect_state "no panel, a retry left: one lap back" implementation
    tick "$S" "$COMPLETE"
    expect_state "no panel, a retry left: the type is asked again" issue_type_routing
    tick "$S" '{"issue_type":"task"}'
    expect_state "still no panel" verification_ready
    exits "still no panel" tests_due 3
    says "still no panel" tests_due "no panel has judged"
    tick "$S" '{"verification_go":"blocked","detail":"no panel has judged the test"}'
    expect_state "still no panel: the run ends" done_blocked
fi
if TEMPLATE="$QUIET" unjudged lr_none_count spent; then
    settle_verification "$S"
    expect_state "no panel, budget spent, at pass_counting: ends at once" done_blocked
    reason_has "no panel, budget spent" "no panel has judged the test"
    [ "$(visits "$S" implementation)" = 1 ] && pass "no panel, budget spent: no lap back" || fail "implementation was entered $(visits "$S" implementation) times"
fi
if TEMPLATE="$QUIET" unjudged lr_none_count_lap; then
    settle_verification "$S"
    exits "no panel, a retry left, at pass_counting" tests_counted 4
    tick "$S" '{"counting_status":"panels_due"}'
    expect_state "no panel, a retry left, at pass_counting: one lap back" implementation
    tick "$S" "$COMPLETE"
    tick "$S" '{"issue_type":"task"}'
    settle_verification "$S"
    expect_state "still no panel at pass_counting: ends" done_blocked
    reason_has "still no panel at pass_counting" "no panel has judged the test"
fi

# ==============================================================================
echo "--- the type question: skipped while a judged run has a test due, asked otherwise"

# hinted <session> <hint> <answer>: comes back with a due test, then with none.
hinted() {
    judged "$1" --var "ISSUE_TYPE=$2" || return
    [ "$(visits "$S" issue_type_routing)" = 1 ] || fail "$S: issue_type_routing was entered $(visits "$S" issue_type_routing) times"
    spend "$S"
    due_now 1
    expect_state "$S: a due test" pass_counting
    tick "$S" "{\"counting_status\":\"$3\",\"detail\":\"judge the edit\"}"
    through_panel "$S: a $2 hint with a due test"
    settle_verification "$S"
    expect_state "$S: judged and counted" finalization
    tick "$S" '{"finalization_status":"issues_found"}'
    expect_state "$S: back for another reason" implementation
    tick "$S" "$COMPLETE"
    expect_state "$S: with nothing due the type is asked, as before" issue_type_routing
}
for h in task docs; do
    TEMPLATE="$QUIET" hinted "lr_hint_$h" "$h" panels_due
    [ -f "$OLD" ] && TEMPLATE="$OLD" hinted "lr_old_hint_$h" "$h" declined
done

# ==============================================================================
echo "--- ci_pass_counting: two late rounds after CI, and no third"

# ci_fixture <file>: ci_monitor (CI green while $WORKDIR/ci-green exists, so a
# case can commit in front of it), ci_pass_counting and scrutiny
# as $TEMPLATE has them. implementation and review stand in for the rest of the
# lap, as in test-change-routes_test.sh's fixture.
ci_fixture() {
    local stubs
    stubs=$(printf '%s\n' \
        '  implementation:' \
        '    clear_on_entry: [scrutiny_results.json, review_results.json, qa_results.json, light_results.json, summary.md, scrutiny_scope.json, review_scope.json, qa_scope.json, light_scope.json]' \
        '    accepts:' '      implementation_status:' '        type: enum' '        values: [complete]' \
        '    transitions:' '      - target: scrutiny' '        when:' '          implementation_status: complete' \
        '  review:' '    transitions:' '      - target: ci_monitor')
    fixture "$1" ci_monitor "$(stub_block "$(extract_state ci_monitor)" ci_passing=0 merge_state_clean=0 zero_checks_route=0)
$(extract_state ci_pass_counting)
$(extract_state scrutiny)
$stubs" hosted_record verification_ready verification_plan
    awk -v green="$WORKDIR/ci-green" '/^      [a-z_]+:$/ { gate = $1 }
        gate == "ci_passing:" && /^        command:/ { print "        command: \"test -e " green "\""; next }
        { print }' "$1" > "$1.t" && mv "$1.t" "$1"
}
# ci_green: the pull request's checks passed at HEAD, and it is open.
ci_green() {
    : > "$WORKDIR/ci-green"
    mkdir -p "$WORKDIR/pr"
    echo '[{"name":"test","bucket":"pass"}]' > "$WORKDIR/pr/checks"
    echo OPEN > "$WORKDIR/pr/state"
    git rev-parse HEAD > "$WORKDIR/pr/head"
}
# ci_lap <answer>: that answer at ci_pass_counting, and the re-verifier's
# corrects; then late edit <n>, pushed, with CI green.
ci_lap() {
    tick "$S" "{\"counting_status\":\"$1\",\"detail\":\"judge the edit\"}"
    expect_state "$S: $1 after CI" implementation
    tick "$S" '{"implementation_status":"complete"}'
    expect_state "$S: the lap reaches the panel" scrutiny
    record_round "$S" scrutiny "$REVERIFIED"
    rm -f "$WORKDIR/ci-green"
    tick "$S"
    expect_state "$S: judged, and CI runs again" ci_monitor
    late_edit "$2"
    ci_green
    tick "$S"
}
# ci_two_rounds <session> <fixture> <first answer> <second answer>
ci_two_rounds() {
    S=$1
    git checkout -q main
    git checkout -q -b "case-$S"
    fixture_session "$S" "$2" || return 1
    drop_mark
    git commit -q -am "feat: drop the exclamation mark"
    "$PS" --plan scrutiny "$S" >/dev/null 2>"$WORKDIR/plan.err" || fail "$S: --plan scrutiny failed: $(cat "$WORKDIR/plan.err")"
    record_round "$S" scrutiny "[{\"seat\":\"completeness\",\"findings\":[],$JUDGED},{\"seat\":\"justification\",\"findings\":[],$JUDGED},{\"seat\":\"intent\",\"findings\":[],$JUDGED}]"
    spend "$S"
    late_edit 1
    ci_green
    tick "$S"
    expect_state "$S: a late edit after CI" ci_pass_counting
    first_line "$S, round 1" tests_counted "late round: counts, 0 of 2 used"
    ci_lap "$3" 2
    expect_state "$S: a second late edit after CI" ci_pass_counting
    first_line "$S, round 2" tests_counted "late round: counts, 1 of 2 used"
    ci_lap "$4" 3
    expect_state "$S: a third late edit after CI" ci_pass_counting
    retries_kept "$S, after both rounds"
}

ci_fixture "$WORKDIR/ci-rounds.md"
if ci_two_rounds lr_ci "$WORKDIR/ci-rounds.md" panels_due test_gap; then
    exits "both used after CI" tests_counted 5
    says "both used after CI" tests_counted "late rounds: 2 of 2 used"
    for a in panels_due test_gap declined; do
        tick "$S" "{\"counting_status\":\"$a\",\"detail\":\"a third round\"}"
        expect_state "both used after CI: $a is refused" ci_pass_counting
    done
    reader corrects
    tick "$S"
    expect_state "both used after CI: a reader's corrects lets the run go on" done
fi
if ci_two_rounds lr_ci_ends "$WORKDIR/ci-rounds.md" panels_due panels_due; then
    reader weakens
    tick "$S"
    expect_state "both used after CI: a reader's weakens ends the run" done_blocked
fi

# ==============================================================================
echo "--- a run opened under the older template"

if [ -f "$OLD" ]; then
    # used_up <label>: both rounds used, with the reader's way still open.
    used_up() {
        exits "$1" tests_counted 1
        first_line "$1" tests_counted "late rounds used up, 2 of 2 used"
    }
    # old_extra_lap: the one further lap the older template still allows.
    old_extra_lap() {
        used_up "$S"
        tick "$S" '{"counting_status":"declined"}'
        through_panel "$S: one further lap"
        retries_kept "$S, after the further lap"
    }
    if TEMPLATE="$OLD" two_rounds lr_old declined test_gap; then
        old_extra_lap
        due_now 4
        expect_state "the older template: due once more, the run ends" done_blocked
        reason_has "the older template: due once more" "retry budget is spent"
        [ "$(visits "$S" implementation)" = 4 ] && pass "the older template: two rounds and one further lap" || fail "implementation was entered $(visits "$S" implementation) times"
        record_has "the older template, ended" "late rounds: 2 of 2 used"
    fi
    if TEMPLATE="$OLD" two_rounds lr_old_reader declined test_gap; then
        used_up "$S"
        reader corrects
        tick "$S"
        expect_state "the older template: a reader's corrects in place of the further lap" finalization
    fi
    if TEMPLATE="$OLD" two_rounds lr_old_after declined declined; then
        old_extra_lap
        # The older template starts the suite on any go, so the reader is asked
        # at verification_ready, before it.
        late_edit 4
        reader corrects
        settle_verification "$S"
        expect_state "the older template: a reader's corrects after the further lap" finalization
    fi

    # `cant_tell` gives the older template no lap beyond that one.
    if TEMPLATE="$OLD" two_rounds lr_old_cant_tell declined declined; then
        old_extra_lap
        late_edit 4
        reader cant_tell
        settle_verification "$S"
        expect_state "the older template: a reader's cant_tell after the further lap ends the run" done_blocked
        [ "$(visits "$S" implementation)" = 4 ] && pass "the older template, cant_tell: two rounds and one further lap" || fail "implementation was entered $(visits "$S" implementation) times"
    fi
    # Nor do uncommitted changes: they hold the run, with no way out but `blocked`.
    if TEMPLATE="$OLD" two_rounds lr_old_dirty declined declined; then
        echo '# dirty' >> greet.sh
        tick "$S"
        exits "the older template, uncommitted changes" tests_counted 2
        tick "$S" '{"counting_status":"declined"}'
        expect_state "the older template, uncommitted changes: declined is refused" pass_counting
        git checkout -q -- greet.sh
        tick "$S" '{"counting_status":"declined"}'
        through_panel "the older template, undone: the one further lap"
        due_now 4
        expect_state "the older template, undone: due once more, the run ends" done_blocked
    fi

    TEMPLATE="$OLD" ci_fixture "$WORKDIR/ci-old.md"
    if ci_two_rounds lr_old_ci "$WORKDIR/ci-old.md" test_gap test_gap; then
        used_up "$S"
        ci_lap test_gap 4
        expect_state "the older template after CI: due once more, the run ends" done_blocked
        reason_has "the older template after CI: due once more" "retry budget is spent"
        [ "$(visits "$S" implementation)" = 3 ] && pass "the older template after CI: two rounds and one further lap" || fail "implementation was entered $(visits "$S" implementation) times"
    fi

    # Laps made while test-change.sh had no such line: a plugin root whose
    # test-change.sh drops it from status while $WORKDIR/before-late-rounds
    # exists.
    mkdir -p "$WORKDIR/earlier/skills/work-on/scripts"
    for f in "$PLUGIN_ROOT"/*; do
        [ "${f##*/}" = skills ] || ln -s "$f" "$WORKDIR/earlier/${f##*/}"
    done
    for f in "$PLUGIN_ROOT"/skills/*; do
        [ "${f##*/}" = work-on ] || ln -s "$f" "$WORKDIR/earlier/skills/${f##*/}"
    done
    for f in "$PLUGIN_ROOT"/skills/work-on/*; do
        [ "${f##*/}" = scripts ] || ln -s "$f" "$WORKDIR/earlier/skills/work-on/${f##*/}"
    done
    for f in "$PLUGIN_ROOT"/skills/work-on/scripts/*; do
        [ "${f##*/}" = test-change.sh ] || ln -s "$f" "$WORKDIR/earlier/skills/work-on/scripts/${f##*/}"
    done
    {
        echo '#!/usr/bin/env bash'
        printf 'real="%s"\nflag="%s"\n' "$TC" "$WORKDIR/before-late-rounds"
        cat <<'EARLIER'
[ "${1:-}" = status ] && [ -e "$flag" ] || exec "$real" "$@"
out=$("$real" "$@"); rc=$?
printf '%s\n' "$out" | grep -v '^late round'
exit "$rc"
EARLIER
    } > "$WORKDIR/earlier/skills/work-on/scripts/test-change.sh"
    chmod +x "$WORKDIR/earlier/skills/work-on/scripts/test-change.sh"
    : > "$WORKDIR/before-late-rounds"
    # review-level.sh binds the session's plugin root to the folder it runs from,
    # so it's called there too.
    if TEMPLATE="$OLD" PLUGIN_ROOT="$WORKDIR/earlier" \
        RL="$WORKDIR/earlier/skills/work-on/scripts/review-level.sh" judged lr_old_before; then
        spend "$S"
        for n in 1 2 3; do
            due_now "$n"
            expect_state "earlier lap $n: held" pass_counting
            case "$(gate_stdout tests_counted)" in
                "held: tests/greet_test.sh due for light"*) pass "earlier lap $n: no late round line, as before the change" ;;
                *) fail "earlier lap $n: tests_counted printed [$(gate_stdout tests_counted)]" ;;
            esac
            tick "$S" '{"counting_status":"declined"}'
            through_panel "earlier lap $n"
        done
        rm -f "$WORKDIR/before-late-rounds"
        due_now 4
        expect_state "after three earlier laps: held" pass_counting
        first_line "after three earlier laps" tests_counted "late round: counts, 0 of 2 used"
    fi
fi

echo
echo "Results: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
