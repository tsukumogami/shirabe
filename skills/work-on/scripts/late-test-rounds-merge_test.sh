#!/usr/bin/env bash
# late-test-rounds-merge_test.sh -- a test the review panels judged, and then a
# merge of the default branch, in a run with no panel retry left: is the test
# due, and does going back to the panels for it use one of the run's two late
# rounds (references/red-first.md, A late edit with no retry left)?
#
# status says it on its first line:
#   late round: counts ...            going back uses one of the two
#   late round: merge <commit> ...    every due test is due only for what this
#                                     state of the default branch brought in,
#                                     so going back uses none
# and prints no such line when nothing is due. Which holds one reader may
# settle in place is late-test-edit-merge_test.sh's question.
#
# Usage: bash skills/work-on/scripts/late-test-rounds-merge_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# shellcheck source=testdata/late-edit-testlib.sh
. "$(dirname "$0")/testdata/late-edit-testlib.sh" || exit 1

# ------------------------------------------------------------- helpers --------

# line_after <n> <text> <path>: the text as a new line after the file's line <n>.
line_after() {
    LINE=$2 awk -v n="$1" '{ print } NR == n { print ENVIRON["LINE"] }' "$3" > "$W/t" && cat "$W/t" > "$3"
}
# on_main <message>: what the work tree holds, committed on the default branch,
# whose new head is MAIN; then back to the case's branch.
on_main() {
    git add -A && git commit -q -m "main: $1" || fixture_bad "main commits" "$1"
    MAIN=$(git rev-parse HEAD)
    git checkout -q "b-$S"
}
# merged: the default branch merged into the case's branch, without a conflict.
merged() { git merge -q --no-edit main >"$W/out" 2>&1 || fixture_bad "the merge is clean" "$(cat "$W/out")"; }
# settled_by_hand <expected-line>: the same merge, which conflicts in the test
# alone and is settled with that line in place of the conflict.
settled_by_hand() {
    git merge -q --no-edit main >"$W/out" 2>&1
    fixture_eq "the merge conflicts in the test alone" "$T" "$(git diff --name-only --diff-filter=U)"
    LINE=$1 awk '/^<<<<<<< / { print ENVIRON["LINE"]; skip = 1 } !skip { print } /^>>>>>>> / { skip = 0 }' "$T" \
        > "$W/t" && cat "$W/t" > "$T"
    git add -- "$T" && git commit -q -m "merge main" || fixture_bad "the merge is committed"
}
# main_rewrites <line>: the default branch changes the line the unit changed.
main_rewrites() {
    git checkout -q main
    LINE=$1 awk 'NR == 4 { print ENVIRON["LINE"]; next } { print }' "$T" > "$W/t" && cat "$W/t" > "$T"
    on_main "the expected greeting"
}
# case_done: the default branch back where the fixture has it.
case_done() { git branch -q -f main "$BASE"; }

# not_due <name>: status passes and speaks of no round.
not_due() {
    status "$S"
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$RC" = 0 ] && [[ $OUT != *"late round:"* ]]; then
        ok "$1: not due, no round"
    else
        bad "$1: not due, no round" "exit $RC: [$OUT] $(cat "$W/err")"
    fi
}
# due_round <name> <words>: status holds the test with a way on (exit 1), and
# its first line starts with the words.
due_round() {
    status "$S"
    due_everywhere
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$RC" = 1 ] && [[ $OUT == "late round: $2"* ]]; then
        ok "$1: due, late round: $2"
    else
        bad "$1: due, late round: $2" "exit $RC: [$OUT] $(cat "$W/err")"
    fi
}

# ends <name>: status holds the test with no way on (exit 3) and offers no round.
ends() {
    status "$S"
    fixture_has "the test is due" "held: $T due for scrutiny" "$OUT"
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$RC" = 3 ] && [[ $OUT != *"late round:"* ]]; then
        ok "$1: no way back"
    else
        bad "$1: no way back" "exit $RC: [$OUT] $(cat "$W/err")"
    fi
}
# after_rounds <line>...: verification passed at HEAD and the run stands at
# pass_counting, after one lap for each line: the check there printed the line
# first, and the run went back to implementation.
after_rounds() {
    verified "$S"
    printf '%s\n' "$@" | jq -Rnc '
        [inputs] as $lines
        | {type: "workflow_initialized", payload: {variables: {}}},
          ($lines[]
           | {type: "transitioned", payload: {from: "verification", to: "pass_counting"}},
             {type: "gate_evaluated", payload: {state: "pass_counting", gate: "tests_counted",
                output: {error: "", exit_code: 1}, outcome: "failed", stdout: (. + "\nheld: a test\n")}},
             {type: "transitioned", payload: {from: "pass_counting", to: "implementation"}}),
          {type: "transitioned", payload: {from: "verification", to: "pass_counting"}}' \
        > "$STORE/$S/koto-$S.state.jsonl"
}

# ----------------------------------------------------- the four merge cases ---

# 1. Changed only on the default branch.
case_of only_main
git checkout -q main
line_after 1 "# main says so" "$U"
on_main "a line in another test"
merged
at_pass_counting
not_due "only_main"
case_done

# 2. Changed only on our branch. The merge doesn't make it due; an edit of our
# own after the judgment is due with or without the merge, and counts.
case_of only_ours
git checkout -q main
echo "news" > news.md
on_main "a page"
merged
at_pass_counting
not_due "only_ours"
late_edit
at_pass_counting
due_round "only_ours, then an edit of our own" "counts"
case_done

# 3. Changed on both sides and merged cleanly, our own change the same.
case_of both_clean
git checkout -q main
line_after 1 "# main says so" "$T"
on_main "a line in the test"
merged
at_pass_counting
due_round "both_clean" "merge $MAIN"
fixture_has "one reader may settle it in place" "--late-plan $S" "$OUT"
judged_as corrects
not_due "both_clean, once a reader said corrects"
case_done

# 4. Changed on both sides, and the conflict in the test settled by hand.
case_of both_conflict
main_rewrites '[ "$out" = "Hello, World!" ] || { echo "main expected another greeting"; exit 1; }'
settled_by_hand '[ "$out" = "Hello, World" ] || { echo "main expected another greeting"; exit 1; }'
at_pass_counting
due_round "both_conflict" "merge $MAIN"
case_done

# ------------------------------------------ which merges use no round, and how often ---

CONFLICT='{ echo "main expected another greeting"; exit 1; }'

# One uncounted round for each state of the default branch that was merged in.
case_of same_state_again
main_rewrites "[ \"\$out\" = \"Hello, World!\" ] || $CONFLICT"
settled_by_hand "[ \"\$out\" = \"Hello, World\" ] || $CONFLICT"
after_rounds "late round: merge $MAIN"
due_round "same_state_again: the merged state already had its round" "counts"
case_done

# Two merges of different states, each a conflict, and no judgment in between.
case_of two_states
main_rewrites "[ \"\$out\" = \"Hello, World!\" ] || $CONFLICT"
settled_by_hand "[ \"\$out\" = \"Hello, World\" ] || $CONFLICT"
FIRST=$MAIN
main_rewrites '[ "$out" = "Hello, World!" ] || { echo "main has other words again"; exit 1; }'
settled_by_hand '[ "$out" = "Hello, World" ] || { echo "main has other words again"; exit 1; }'
at_pass_counting
due_round "two_states: the newest merged state is named" "merge $MAIN"
after_rounds "late round: merge $FIRST"
due_round "two_states: the first state's round doesn't use up the second's" "merge $MAIN"
case_done

# With both counted rounds used, a merge still has its own.
case_of merge_after_the_limit
main_rewrites "[ \"\$out\" = \"Hello, World!\" ] || $CONFLICT"
settled_by_hand "[ \"\$out\" = \"Hello, World\" ] || $CONFLICT"
after_rounds "late round: counts" "late round: counts"
due_round "merge_after_the_limit" "merge $MAIN"
case_done

# ------------------------------------------------ an edit of our own beside it ---

case_of edit_after_merge
main_rewrites "[ \"\$out\" = \"Hello, World!\" ] || $CONFLICT"
settled_by_hand "[ \"\$out\" = \"Hello, World\" ] || $CONFLICT"
late_edit
at_pass_counting
due_round "edit_after_merge: the same test, edited since" "counts"
after_rounds "late round: counts" "late round: counts"
ends "edit_after_merge: with both rounds used"
case_done

case_of edit_before_merge
late_edit
main_rewrites "[ \"\$out\" = \"Hello, World!\" ] || $CONFLICT"
settled_by_hand "[ \"\$out\" = \"Hello, World\" ] || $CONFLICT"
at_pass_counting
due_round "edit_before_merge: the same test, edited before the merge" "counts"
case_done

case_of edit_elsewhere
sed -i.bak 's/expected a greeting/expected a greeting for Bob/' "$U" && rm -f "$U.bak"
git commit -q -am "test: say who"
main_rewrites "[ \"\$out\" = \"Hello, World!\" ] || $CONFLICT"
settled_by_hand "[ \"\$out\" = \"Hello, World\" ] || $CONFLICT"
at_pass_counting
due_round "edit_elsewhere: another test of ours is due as well" "counts"
fixture_has "the other test is due" "held: $U due for scrutiny" "$OUT"
case_done

# -------------------------------------------- a reader who found it weakened ---

case_of reader_weakens
git checkout -q main
line_after 1 "# main says so" "$T"
on_main "a line in the test"
merged
at_pass_counting
judged_as weakens
ends "reader_weakens: the test as the reader saw it"
printf '[ -n "$out" ] || exit 1\n' >> "$T"
git commit -q -am "test: rework it"
at_pass_counting
ends "reader_weakens: and reworked"
case_done

# `cant_tell` is no verdict on the test, so the merge keeps its uncounted round,
# once for the merged commit as ever.
case_of reader_cant_tell
git checkout -q main
line_after 1 "# main says so" "$T"
on_main "a line in the test"
merged
at_pass_counting
judged_as cant_tell
due_round "reader_cant_tell: the merge's own round" "merge $MAIN"
after_rounds "late round: merge $MAIN"
due_round "reader_cant_tell: the merged state already had its round" "counts, 0 of 2 used"
after_rounds "late round: merge $MAIN" "late round: counts" "late round: counts"
ends "reader_cant_tell: every round used"
case_done

echo
echo "late-test-rounds-merge: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
