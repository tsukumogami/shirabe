#!/usr/bin/env bash
# late-test-edit-head_test.sh -- what the run's head has to rest on before one
# judgment in place may clear a late test edit (references/red-first.md, A late
# edit, judged once in place): verification run here at HEAD, a deferral to
# hosted CI off a shared branch, or a pull request at HEAD whose checks passed.
# Anything else sends the run back to the panels: with its panel retry budget
# spent, test-change.sh status exits 1 with a late round to use, and a held line
# says why. A read of the pull
# request that failed is no answer: status exits 2 and the run stays put.
#
# Usage: bash skills/work-on/scripts/late-test-edit-head_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# shellcheck source=testdata/late-edit-testlib.sh
. "$(dirname "$0")/testdata/late-edit-testlib.sh" || exit 1

case_of past_verified
late_edit
at_pass_counting
printf '# a remark\n' >> "$T"
commit_all "test: a remark"
sent_back "HEAD past the verified head" "verification did not pass here at HEAD"

case_of failed_here
late_edit
at_pass_counting
jq '.commands[0].outcome = "failed" | .commands[0].exit_status = 1' "$STORE/$S/verification_results.json" > "$W/l" \
    && cp "$W/l" "$STORE/$S/verification_results.json"
sent_back "verification failed at HEAD" "verification did not pass here at HEAD"

case_of shared_deferred
late_edit
rm -f "$STORE/$S/verification_results.json"
deferred '{"SHARED_BRANCH": "feat/x"}'
sent_back "a shared branch with verification left to hosted CI" "on a shared branch only verification run here counts"

case_of shared_verified
late_edit
at_pass_counting '{"SHARED_BRANCH": "feat/x"}'
is_open "a shared branch verified here at HEAD"
judged_as corrects
counts "a shared branch + a recorded corrects: status passes"
unrelated notes
stands_at "$S" finalization pr_precheck '{"SHARED_BRANCH": "feat/x"}'
due_again "a shared branch: a commit past the verified head undoes the judgment, at pr_precheck too"

case_of undecided_plan
late_edit
deferred
jq '.undecided = true' "$STORE/$S/verification_plan" > "$W/l" && cp "$W/l" "$STORE/$S/verification_plan"
sent_back "a plan that could not decide" "did not decide for hosted CI at HEAD"

case_of plan_none
late_edit
deferred
jq '.resolution = "none"' "$STORE/$S/verification_plan" > "$W/l" && cp "$W/l" "$STORE/$S/verification_plan"
sent_back "a plan that resolved none" "found nothing that verifies the change"

case_of plan_older
deferred
late_edit
sent_back "a hosted plan made for another head" "did not decide for hosted CI at HEAD"

case_of ci_other_head
late_edit
at_ci
echo "$JUDGED" > "$GH_ANSWERS/head"
sent_back "HEAD is not the pull request's head" "HEAD is not the pull request's head"

case_of ci_red
late_edit
at_ci
echo '[{"name":"test","bucket":"pass"},{"name":"lint","bucket":"pending"}]' > "$GH_ANSWERS/checks"
sent_back "a check still pending" "not every check of the pull request passed"

case_of ci_zero
late_edit
at_ci
: > "$GH_ANSWERS/checks"
rm -f "$STORE/$S/verification_results.json"
sent_back "no checks, and nothing verified here" "no check of the pull request passed"
verified "$S"
is_open "no checks, but verification passed here at HEAD"

# A read of the pull request that failed says nothing about it (#3397): the run
# holds, and the next status reads again and goes by the answer.
case_of ci_unread_yes
late_edit
at_ci
mv "$GH_ANSWERS/checks" "$W/checks.kept"
rm -f "$STORE/$S/counted_head"
held_unread "the checks can't be read" "the pull request's checks could not be read"
[ ! -f "$STORE/$S/counted_head" ] && ok "a failed read counts nothing" || bad "a failed read counts nothing" "counted_head is stored"
mv "$W/checks.kept" "$GH_ANSWERS/checks"
is_open "the checks read again, and passed"
judged_as corrects
counts "the checks read again + a recorded corrects: status passes"

case_of ci_unread_no
late_edit
at_ci
rm "$GH_ANSWERS/checks"
held_unread "the checks can't be read" "the pull request's checks could not be read"
echo '[{"name":"test","bucket":"fail"}]' > "$GH_ANSWERS/checks"
sent_back "the checks read again, and one failed" "not every check of the pull request passed"

case_of ci_garbled
late_edit
at_ci
echo '[{"name":"test","bu' > "$GH_ANSWERS/checks"
held_unread "the checks don't parse" "the pull request's checks don't parse"

case_of ci_head_unread
late_edit
at_ci
rm "$GH_ANSWERS/head"
held_unread "the head can't be read" "the pull request's head could not be read"
: > "$GH_ANSWERS/head"
held_unread "the head reads as nothing" "the pull request's head is not a commit id"
echo "$JUDGED" > "$GH_ANSWERS/head"
sent_back "the head read again, and it is another commit" "HEAD is not the pull request's head"

case_of ci_silent
late_edit
at_ci
: > "$GH_ANSWERS/silent"
held_unread "the checks read answers nothing" "the pull request's checks could not be counted"

case_of elsewhere
late_edit
at_pass_counting
jq -nc '{seq: 4, type: "rewound", payload: {from: "pass_counting", to: "implementation"}}' >> "$STORE/$S/koto-$S.state.jsonl"
sent_back "a run rewound to another state" "the run stands at [implementation]"

echo
echo "late-test-edit-head: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
