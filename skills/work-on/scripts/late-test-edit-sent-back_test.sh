#!/usr/bin/env bash
# late-test-edit-sent-back_test.sh -- the late test edits
# one judgment in place may not clear, one case per condition of
# references/red-first.md (A late edit, judged once in place). In each the
# panel retry budget is spent, so the run ends as it did before there was a
# short way: test-change.sh status exits 3, and a held line says why.
#
# This suite holds the conditions on the edit and on the panels' record;
# late-test-edit-head_test.sh holds those on where the run stands and what its
# head rests on, late-test-edit-git-fails_test.sh the reads that fail, and
# late-test-edit_test.sh the edits it is open for.
#
# Usage: bash skills/work-on/scripts/late-test-edit-sent-back_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# shellcheck source=testdata/late-edit-testlib.sh
. "$(dirname "$0")/testdata/late-edit-testlib.sh" || exit 1

# ----------------------------------------------------------- sent back --------

for j in weakens cant_tell; do
    case_of "said_$j"
    late_edit
    at_pass_counting
    judged_as "$j"
    sent_back "the reader says $j, with no second try" "already read at this content as $j"
done

case_of shipping
late_edit
echo '# a comment' >> greet.sh
commit_all "fix: a shipping file"
at_pass_counting
sent_back "a shipping file changed" "greet.sh changed since qa judged, and it is not a test"

case_of deleted
git rm -q "$T" && git commit -q -m "test: drop the greeting test"
at_pass_counting
sent_back "the test was deleted" "$T was deleted"

# changed <session> <reason> <text>: the late edit appends <text>.
changed() {
    case_of "$1"
    printf '%s\n' "$3" >> "$T"
    commit_all "test: $1"
    at_pass_counting
    sent_back "$1" "$2"
}
changed skipped "may skip a test" 'echo "SKIP: no greeting here"'
changed exits_early "may skip a test" 'exit 0'
changed hides_failure "may skip a test" './greet.sh Ada || true'

case_of commented_out
sed -i.bak 's/^\[ "$out"/# [ "$out"/' "$T" && rm -f "$T.bak"
commit_all "test: comment the check out"
fixture_has "the check is commented out" '# [ "$out" =' "$(cat "$T")"
at_pass_counting
sent_back "a check commented out" "commented out"

case_of too_large
{ echo ': "a table of names'; seq 1 201 | sed 's/^/name /'; echo '"'; } >> "$T"
commit_all "test: a long table"
at_pass_counting
sent_back "a change past the size a re-verifier may judge" "over the 200 a re-verifier may judge"

case_of mode_changed
chmod -x "$T" && late_edit
at_pass_counting
sent_back "the test's file mode changed" "changed its file mode"

# The panels judged a test that declares its cases as functions.
case_of case_removed
sed -i.bak 's/^out=/test_world() { :; }\nout=/' "$T" && rm -f "$T.bak"
grep -q '^test_world()' "$T" || printf 'test_world() { :; }\n' >> "$T"
commit_all "test: a named case"
C=$(git rev-parse HEAD) B=$(git rev-parse "HEAD:$T")
jq --arg c "$C" --arg b "$B" '.seats |= map_values(.judged_at = $c)
    | .judgments |= map_values(map(.content = $b | .judged_at = $c))' "$STORE/$S/verdict_ledger.json" > "$W/l" \
    && cp "$W/l" "$STORE/$S/verdict_ledger.json"
status "$S"
fixture_eq "the panels judged the test with its case" 0 "$RC"
sed -i.bak '/^test_world()/d' "$T" && rm -f "$T.bak"
commit_all "test: one case less"
at_pass_counting
sent_back "a removed test case" "declares a test case"

case_of merge_conflict
git checkout -q main && printf '#!/bin/sh\necho "Hi, $1!"\n' > greet.sh && git commit -q -am "feat: main says hi"
git checkout -q "b-$S" && git merge -q --no-edit main >/dev/null 2>&1
fixture_has "the merge conflicts" "greet.sh" "$(git diff --name-only --diff-filter=U)"
printf '#!/bin/sh\necho "Hello, $1"\n' > greet.sh
git add greet.sh && git commit -q -m "merge main"
late_edit
at_pass_counting
sent_back "a merge of main that can't be set aside" "can't be set aside cleanly"
git branch -q -f main "$BASE"

# The merge is set aside when what changed since the panels is listed, so only
# the test's own difference from the judged commit shows the skip.
case_of merge_skips
git checkout -q main
awk '{ print } NR == 1 { print "[ -x ./greet.sh ] || exit 0" }' "$T" > "$W/t" && cat "$W/t" > "$T"
git commit -q -am "test: main skips without greet.sh"
git checkout -q "b-$S" && git merge -q --no-edit main >"$W/out" 2>&1 || fixture_bad "the merge is clean" "$(cat "$W/out")"
late_edit
fixture_has "main's skip came in with the merge" "|| exit 0" "$(cat "$T")"
at_pass_counting
sent_back "a skip the default branch merged into the test" "$T gained a line that may skip a test"
git branch -q -f main "$BASE"

case_of dirty
late_edit
at_pass_counting
echo scratch > scratch.txt
sent_back "a dirty work tree" "uncommitted changes"
rm -f scratch.txt

case_of finding
late_edit
at_pass_counting
jq --arg t "$T" '.findings["0123456789abcdef"] = {id: "0123456789abcdef", panel: "review", severity: "blocking", round: 1,
        raiser: {kind: "reviewer", name: "architect"}, summary: "too narrow", location: {kind: "file", path: $t},
        records: [{kind: "raised", commit: "'"$JUDGED"'"},
                  {kind: "reverified", commit: "'"$JUDGED"'", writer: {kind: "reviewer", name: "architect", run: "review-r1-architect"}}]}' \
    "$STORE/$S/verdict_ledger.json" > "$W/l" && cp "$W/l" "$STORE/$S/verdict_ledger.json"
sent_back "a closed blocking finding on the test" "has a blocking finding, open or closed"

case_of never_judged
jq '.judgments.review = []' "$STORE/$S/verdict_ledger.json" > "$W/l" && cp "$W/l" "$STORE/$S/verdict_ledger.json"
late_edit
at_pass_counting
sent_back "a panel that never judged the test" "review never judged $T"

case_of observation
late_edit
at_pass_counting
printf '{"observations": {"before": {"digest": "aaaa1111", "text": "x"}, "after": {"digest": "bbbb2222", "text": "y"}}}' \
    > "$STORE/$S/red_first.json"
sent_back "an observation pair is due" "the observation pair is due"

case_of no_panel
rm "$STORE/$S/verdict_ledger.json"
late_edit
at_pass_counting
status "$S"
fixture_has "no panel has judged it" "due: no panel has judged it" "$OUT"
if [ "$RC" = 3 ] && ! "$PS" --late-plan "$S" "$W/packet" >"$W/out" 2>&1 && grep -q 'no panel has judged anything' "$W/out"; then
    ok "no panel recorded: status exits 3 as before"
else
    bad "no panel recorded: status exits 3 as before" "exit $RC: [$OUT] $(cat "$W/out")"
fi

echo
echo "late-test-edit-sent-back: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
