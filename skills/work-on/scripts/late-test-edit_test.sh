#!/usr/bin/env bash
# late-test-edit_test.sh -- a test edited after the review
# panels judged it, cleared by one judgment made in place at the counting
# gates (references/red-first.md, A late edit, judged once in place).
#
# Covers:
#   open       one recorded judgment clears a due edit, with the retry budget
#              spent and with some left, for each thing the head can rest on:
#              verification run here, hosted CI, the pull request's checks.
#              The record names the seats it stood in for, and a later change
#              to the test makes it due again
#   cleared    a test an earlier read cleared, when another one is edited
#   refused    answers, and reader ids, --late-record stores nothing of
# late-test-edit-sent-back_test.sh, late-test-edit-head_test.sh,
# late-test-edit-git-fails_test.sh, late-test-edit-doubts_test.sh and
# late-test-edit-forms_test.sh cover the edits it isn't open for;
# late-test-edit-merge_test.sh and late-test-edit-undone_test.sh cover a test a
# merge changed, where it can be either.
#
# Usage: bash skills/work-on/scripts/late-test-edit_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# shellcheck source=testdata/late-edit-testlib.sh
. "$(dirname "$0")/testdata/late-edit-testlib.sh" || exit 1

# ---------------------------------------------------------------- open --------

case_of spent_due
LEFT=$(bash "$BUDGET" --remaining "$S" 2>"$W/err")
fixture_has "three retries are spent" "remaining=0 used=3 " "$LEFT"
late_edit
at_pass_counting
fixture_eq "the late edit is committed" "" "$(git status --porcelain)"
fixture_eq "the late edit changes the test alone" "$T" "$(git diff --name-only HEAD~1 HEAD)"
is_open "spent budget + due edit"
plan_read
[[ $OUT == *'-answer.json" --reader "<the id of the helper that answered>"'* ]] \
    && ok "the command to record the answer asks for its reader" || bad "the command to record the answer asks for its reader" "$OUT"
fixture_has "the packet shows the difference" '+[ "$(./greet.sh Ada)" = "Hello, Ada" ]' "$(cat "$W/packet")"
fixture_has "the packet shows the code the test covers" '-echo "Hello, $1!"' "$(cat "$W/packet")"
answer corrects
cp "$W/answer.json" "$W/first.json"
# shellcheck disable=SC2034  # record_read, in the testlib, reads it
READER="agent 7f/3a: reader"
record_read
READER=helper-1
fixture_eq "the reader's corrects is recorded" 0 "$REC"
KEPT=$(jq -r '.late_edits[0].reader' "$STORE/$S/verdict_ledger.json")
[ "$KEPT" = "agent 7f/3a: reader" ] && cmp -s "$W/answer.json" "$W/first.json" \
    && ok "the entry names the reader, and the answer file is as it was" \
    || bad "the entry names the reader, and the answer file is as it was" "$KEPT"
counts "spent budget + a recorded corrects: status passes"
SHOWN=$(bash "$TC" record "$S" 2>&1)
if [[ $SHOWN == *"late-r1 at $(git rev-parse HEAD) (pass_counting, resting on verification), judged by agent 7f/3a: reader"* ]] \
    && [[ $SHOWN == *"in place of scrutiny (completeness, intent, justification), which judged"*"at $JUDGED"* ]] \
    && [[ $SHOWN == *"in place of qa (tester)"* ]]; then
    ok "record names the read and the seats it stood in for"
else
    bad "record names the read and the seats it stood in for" "$SHOWN"
fi
bash "$TC" covered "$S" "$T" >"$W/out" 2>&1 && ok "covered answers from the read too" || bad "covered answers from the read too" "$(cat "$W/out")"
fixture_eq "no case at pass_counting calls gh" "" "$(cat "$GH_ANSWERS/calls" 2>/dev/null)"
record_read
[ "$REC" = 65 ] && ok "a run already recorded is refused" || bad "a run already recorded is refused" "exit $REC: $(cat "$W/err")"
unrelated notes
stands_at "$S" finalization pr_precheck
counts "at pr_precheck the judgment still counts after an unrelated commit"
stands_at "$S" pr_precheck pass_counting
due_again "at pass_counting a commit past the verified head undoes the judgment"
printf '[ "$(./greet.sh Eve)" = "Hello, Eve" ] || { echo "expected Hello, Eve"; exit 1; }\n' >> "$T"
commit_all "test: a third name"
stands_at "$S" finalization pr_precheck
due_again "a later change to the test makes it due again"

case_of budget_left
rm "$STORE/$S/panel_retries"
late_edit
at_pass_counting
is_open "budget left + due edit"
judged_as corrects
counts "budget left + a recorded corrects: status passes"

case_of unedited_then
printf '#!/bin/sh\nout=$(./greet.sh Bob)\n[ "$out" = "Hello, Bob" ] || { echo "expected Hello, Bob"; exit 1; }\n' > "$U"
commit_all "test: compare the whole greeting"
at_pass_counting
is_open "a test the panels saw unedited" "$U"
plan_read
ITEMS=$(jq -r '[.items[].item] | join(" ")' "$W/scope.json")
if [ "$ITEMS" = "$U" ]; then ok "the plan leaves out $T, already judged as it is"; else bad "the plan leaves out $T, already judged as it is" "$ITEMS"; fi

case_of hosted
late_edit
rm -f "$STORE/$S/verification_results.json"
deferred
is_open "verification left to hosted CI"
judged_as corrects
counts "hosted CI + a recorded corrects: status passes"
unrelated notes
counts "hosted CI: it goes on counting while the test is unchanged"
printf '[ "$(./greet.sh Eve)" = "Hello, Eve" ] || { echo "expected Hello, Eve"; exit 1; }\n' >> "$T"
commit_all "test: a third name"
due_again "hosted CI: a later change to the test makes it due again"

case_of ci
late_edit
at_ci
is_open "at ci_pass_counting"
judged_as corrects
counts "at ci_pass_counting + a recorded corrects: status passes"

case_of merge_clean
git checkout -q main && echo guide > guide.md && git add guide.md && git commit -q -m "docs: main moves"
git checkout -q "b-$S" && git merge -q --no-edit main
late_edit
at_pass_counting
fixture_eq "main's file came in with the merge" guide "$(cat guide.md)"
is_open "a clean merge of main is set aside"
git branch -q -f main "$BASE"

# ------------------------------------------------------------- cleared --------

# edit_other: the other test, which the panels saw unedited, compares the
# whole greeting.
edit_other() {
    sed -i.bak 's/^\[ -n "$out" \]/[ "$out" = "Hello, Bob" ]/' "$U" && rm -f "$U.bak"
    commit_all "test: compare the whole greeting"
}
# planned_for: the tests of the read just planned, sorted.
planned_for() { jq -r '[.items[].item] | sort | join(" ")' "$W/scope.json"; }

case_of cleared_hosted
late_edit
deferred
judged_as corrects
counts "hosted CI: the first test is cleared"
edit_other
deferred
is_open "hosted CI: another test edited beside a cleared one" "$U"
fixture_eq "the cleared test is not due" "" "$(printf '%s\n' "$OUT" | grep "^held: $T due")"
plan_read
[ "$(planned_for)" = "$U" ] && ok "the reader is asked only about the other" || bad "the reader is asked only about the other" "$(planned_for)"
answer corrects
record_read
fixture_eq "the second read is recorded" 0 "$REC"
counts "hosted CI: both reads together clear the run"

case_of cleared_then_changed
late_edit
deferred
judged_as corrects
edit_other
printf '[ "$(./greet.sh Eve)" = "Hello, Eve" ] || { echo "expected Hello, Eve"; exit 1; }\n' >> "$T"
commit_all "test: a third name"
deferred
is_open "a cleared test changed again beside another" "$T"
due_everywhere "$U"
plan_read
[ "$(planned_for)" = "$T $U" ] && ok "the reader is asked about both" || bad "the reader is asked about both" "$(planned_for)"
answer corrects
record_read
fixture_eq "the read of both is recorded" 0 "$REC"
counts "the read of both clears the run"

# Its content is no longer the one that was cleared, and it isn't due, since it
# is back at what the unit started from.
case_of cleared_then_restored
late_edit
deferred
judged_as corrects
edit_other
git checkout -q "$BASE" -- "$T"
commit_all "test: restore the first test"
deferred
sent_back "a cleared test put back beside another" "$T changed since qa judged, isn't due for it, and no counted late judgment covers it"

# Verification run here vouches for one head, so before pr_precheck a read made
# at an earlier one no longer counts, and its test is due again.
case_of cleared_verified
late_edit
at_pass_counting
judged_as corrects
counts "verified here: the first test is cleared"
edit_other
at_pass_counting
is_open "verified here: another test edited beside a cleared one" "$T"
due_everywhere "$U"
plan_read
[ "$(planned_for)" = "$T $U" ] && ok "verified here: the reader is asked about both" || bad "verified here: the reader is asked about both" "$(planned_for)"
answer corrects
record_read
fixture_eq "verified here: the read of both is recorded" 0 "$REC"
counts "verified here: the read of both clears the run"

# After CI the earlier read counts again, at the pull request's head.
case_of cleared_ci
late_edit
at_pass_counting
judged_as corrects
edit_other
at_ci
is_open "after CI: another test edited beside a cleared one" "$U"
plan_read
[ "$(planned_for)" = "$U" ] && ok "after CI: the reader is asked only about the other" || bad "after CI: the reader is asked only about the other" "$(planned_for)"
answer corrects
record_read
fixture_eq "after CI: the second read is recorded" 0 "$REC"
counts "after CI: both reads together clear the run"

# ------------------------------------------------------------- refused --------

case_of refused
late_edit
at_pass_counting
plan_read
BEFORE=$(cat "$STORE/$S/verdict_ledger.json")
# refuses <name> <words>: $W/answer.json is refused whole.
refuses() {
    record_read
    if [ "$REC" = 65 ] && grep -q "$2" "$W/err" && [ "$(cat "$STORE/$S/verdict_ledger.json")" = "$BEFORE" ]; then
        ok "refused: $1"
    else
        bad "refused: $1" "exit $REC: $(cat "$W/err")"
    fi
}
answer corrects " "
refuses "an empty reason" "no reason"
answer fine
refuses "another judgment value" "not corrects, weakens or cant_tell"
answer corrects; jq '.run = "late-r9"' "$W/answer.json" > "$W/l" && cp "$W/l" "$W/answer.json"
refuses "a wrong run" "names run"
answer corrects; jq '.judgments = []' "$W/answer.json" > "$W/l" && cp "$W/l" "$W/answer.json"
refuses "a missing item" "each planned test once"
answer corrects; jq '.judgments += [.judgments[0]]' "$W/answer.json" > "$W/l" && cp "$W/l" "$W/answer.json"
refuses "a repeated item" "each planned test once"
answer corrects; jq '.judgments += [.judgments[0] | .path = "tests/x_test.sh"]' "$W/answer.json" > "$W/l" && cp "$W/l" "$W/answer.json"
refuses "an extra item" "each planned test once"
answer corrects
# no_reader <name> <argument>...: the arguments after the answer file are a
# usage error, and nothing is recorded.
no_reader() {
    local name=$1 rc=0
    shift
    "$PS" --late-record "$S" "$W/answer.json" ${1+"$@"} >"$W/out" 2>"$W/err" || rc=$?
    if [ "$rc" = 67 ] && grep -q -- '--reader' "$W/err" && [ "$(cat "$STORE/$S/verdict_ledger.json")" = "$BEFORE" ]; then
        ok "refused: $name"
    else
        bad "refused: $name" "exit $rc: $(cat "$W/err")"
    fi
}
no_reader "no reader"
no_reader "a reader flag with no id" --reader
no_reader "an empty reader" --reader ""
no_reader "a blank reader" --reader "   "
no_reader "a reader over one line" --reader "helper-1
helper-2"
no_reader "a reader ending in a newline" --reader "helper-1
"
no_reader "a reader of 201 bytes" --reader "$(head -c 201 /dev/zero | tr '\0' x)"
no_reader "a reader with a control character" --reader "$(printf 'helper\t1')"
no_reader "the placeholder of the printed command" --reader "<the id of the helper that answered>"
no_reader "a word after the reader" --reader helper-1 helper-2
cp "$W/answer.json" "$W/first.json"
printf '# a remark\n' >> "$T"
commit_all "test: a remark"
verified "$S"
plan_read
cp "$W/first.json" "$W/answer.json"
refuses "an answer to an earlier packet" "names run"
answer corrects
unrelated notes
refuses "HEAD moved" "HEAD moved"

echo
echo "late-test-edit: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
