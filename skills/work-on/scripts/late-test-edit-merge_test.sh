#!/usr/bin/env bash
# late-test-edit-merge_test.sh -- a test the review panels judged, held after a
# merge of the default branch: which of these holds one reader may settle,
# which go back to the panels, and which aren't holds at all
# (references/red-first.md, A late edit, judged once in place).
#
# In every case the panel retry budget is spent, so a hold exits 1 with a late
# round to use: with the reason when only the panels can settle it, and with the
# commands when a reader may. Where the way back is closed too it exits 3. The comparison of the branch's own change before and after the merge
# has its own cases in scripts/lib/default-merge_test.sh. A late edit with no
# merge in between is late-test-edit_test.sh's.
#
# Usage: bash skills/work-on/scripts/late-test-edit-merge_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# shellcheck source=testdata/late-edit-testlib.sh
. "$(dirname "$0")/testdata/late-edit-testlib.sh" || exit 1

# ------------------------------------------------------------- helpers --------

# line_after <n> <text> <path>: the text as a new line after the file's line <n>.
line_after() {
    LINE=$2 awk -v n="$1" '{ print } NR == n { print ENVIRON["LINE"] }' "$3" > "$W/t" && cat "$W/t" > "$3"
}
# theirs / ours: onto the default branch, and back with what it holds committed.
theirs() { git checkout -q main; }
ours() {
    git add -A && git commit -q -m "main: $1" || fixture_bad "main commits" "$1"
    git checkout -q "b-$S"
}
# merged: the default branch merged into the case's branch, without a conflict.
merged() { git merge -q --no-edit main >"$W/out" 2>&1 || fixture_bad "the merge is clean" "$(cat "$W/out")"; }
# conflicted <path>: the same merge, which conflicts in that path alone.
conflicted() {
    git merge -q --no-edit main >"$W/out" 2>&1
    fixture_eq "the merge conflicts in one file" "$1" "$(git diff --name-only --diff-filter=U)"
}
# main_line [<text>]: a line of main's own near the top of the test the branch
# edited, merged into the branch. By default it skips the test when greet.sh is
# missing, which a late edit of the branch's own may not do.
main_line() {
    theirs
    line_after 1 "${1-[ -x ./greet.sh ] || exit 0}" "$T"
    ours "a line in the test"
    merged
}
# case_done: the default branch back where the fixture has it.
case_done() { git branch -q -f main "$BASE"; }
# not_held <name> <path>: status names no hold on the path.
not_held() {
    status "$S"
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [[ $OUT != *"held: $2"* ]] && [ "$RC" = 0 ]; then ok "$1"; else bad "$1" "exit $RC: [$OUT] $(cat "$W/err")"; fi
}
# says <name> <words> <file>: the file holds the words.
says() {
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if grep -qF -- "$2" "$3"; then ok "$1"; else bad "$1" "no [$2] in: $(cat "$3")"; fi
}
# judged_here: the panels' record as if every seat had judged HEAD, with what
# it already says about each test moved along.
judged_here() {
    jq --arg c "$(git rev-parse HEAD)" '.seats |= map_values(.judged_at = $c) | .judgments |= map_values(map(.judged_at = $c))' \
        "$STORE/$S/verdict_ledger.json" > "$W/l" && cp "$W/l" "$STORE/$S/verdict_ledger.json"
}
# finding_on <path> <open|closed>: a blocking finding of the review panel there.
finding_on() {
    jq --arg p "$1" --arg is "$2" --arg c "$JUDGED" '
        .findings["0123456789abcdef"] = {id: "0123456789abcdef", panel: "review", severity: "blocking", round: 1,
            raiser: {kind: "reviewer", name: "architect"}, summary: "too narrow", location: {kind: "file", path: $p},
            records: ([{kind: "raised", commit: $c}] + (if $is == "open" then [] else
                [{kind: "reverified", commit: $c, writer: {kind: "reviewer", name: "architect",
                  run: (.judgments.review[0].run)}}] end))}' "$STORE/$S/verdict_ledger.json" > "$W/l" \
        && cp "$W/l" "$STORE/$S/verdict_ledger.json"
}

# ------------------------------------------------ one reader for the file --------

case_of main_skip_line
main_line
at_pass_counting
is_open "only lines main brought in through the merge: one reader is asked"
plan_read
says "the packet marks the test as merged" "- \`$T\`, due for qa, review, scrutiny, merged" "$W/packet"
says "the packet shows main's line" "+[ -x ./greet.sh ] || exit 0" "$W/packet"
says "the packet shows the change's own line" '+[ "$out" = "Hello, World" ]' "$W/packet"
says "the packet asks what the merge does to the change's own lines" "Judge what they do" "$W/packet"
answer corrects
record_read
fixture_eq "the reader's answer is recorded" 0 "$REC"
counts "a corrects counts the test, with no panel round"
"$TC" record "$S" >"$W/record" 2>"$W/err" || fixture_bad "test-change.sh record" "$(cat "$W/err")"
says "the run's record names the merge" "after the default branch was merged" "$W/record"
# The answer is about this content, so the next merge that touches it asks again.
theirs
line_after 2 "# main says more" "$T"
ours "another line in the test"
merged
at_pass_counting
is_open "second_merge_after_reader: the next merge into the test asks one reader again"
judged_as corrects
counts "second_merge_after_reader: and that answer counts it"
case_done

# A late edit one reader has judged since the panels is judged as well, so main's
# lines on top of it are one read, and another edit on top of them isn't.
case_of merge_after_late_edit
late_edit
at_pass_counting
judged_as corrects
counts "merge_after_late_edit: a reader settled the late edit"
main_line "# main says so"
at_pass_counting
is_open "merge_after_late_edit: main's lines on top of it are one read"
judged_as corrects
counts "merge_after_late_edit: and its corrects counts the test"
"$TC" record "$S" >"$W/record" 2>"$W/err" || fixture_bad "test-change.sh record" "$(cat "$W/err")"
says "the run's record says a reader had judged it" "for which a reader judged" "$W/record"
printf '[ -n "$out" ] || exit 1\n' >> "$T"
git commit -q -am "test: one more check"
at_pass_counting
sent_back "merge_after_late_edit: an edit nobody judged is the panels'" "one reader can't stand in for the panels: the branch's own change to it is another one now"
case_done

# A finding on the test is later than the reader, whom it would have stopped.
case_of finding_after_reader
late_edit
at_pass_counting
judged_as corrects
main_line "# main says so"
at_pass_counting
is_open "finding_after_reader: without a finding, one read"
finding_on "$T" closed
sent_back "finding_after_reader: a finding raised since, though closed" "$T has a blocking finding, open or closed"
case_done

# What the panels judged after a reader replaces its judgment, so the text it
# read doesn't come back on its word.
case_of panels_after_reader
late_edit
at_pass_counting
judged_as corrects
cp "$T" "$W/read"
git checkout -q "$JUDGED" -- "$T"
printf '[ "$(./greet.sh Eve)" = "Hello, Eve" ] || exit 1\n' >> "$T"
git commit -q -am "test: another name instead"
rejudged "$T"
status "$S"
fixture_eq "the panels' newer judgment counts" 0 "$RC"
cat "$W/read" > "$T"
git commit -q -am "test: back to the text the reader saw"
main_line "# main says so"
at_pass_counting
sent_back "panels_after_reader: the text only the reader saw" "one reader can't stand in for the panels: the branch's own change to it is another one now"
at_ci
sent_back "panels_after_reader: the same at ci_pass_counting" "one reader can't stand in for the panels: the branch's own change to it is another one now"
case_done

# An attribute that calls the tests binary hides no line from the reader.
case_of shown_whole
echo 'tests/*.sh -diff' > .gitattributes
git add .gitattributes && git commit -q -m "chore: attributes"
judged_here
main_line
at_pass_counting
is_open "shown_whole: tests marked -diff"
plan_read
says "shown_whole: main's line is in the packet" "+[ -x ./greet.sh ] || exit 0" "$W/packet"
says "shown_whole: and the change's own line" '+[ "$out" = "Hello, World" ]' "$W/packet"
case_done

case_of beside_code_change
echo 'echo extra' > extra.sh
git add extra.sh && git commit -q -m "feat: a script"
main_line
at_pass_counting
is_open "beside_code_change: a code change since the panels judged doesn't take the reader away"
case_done

case_of two_merges
main_line
theirs
line_after 2 "# main says more" "$T"
ours "another line in the test"
merged
at_pass_counting
is_open "two_merges: two merges into the test are one read"
case_done

case_of conflict_elsewhere
theirs
printf '#!/bin/sh\necho "Hi, $1!"\n' > greet.sh
line_after 1 "[ -x ./greet.sh ] || exit 0" "$T"
ours "hi, and a line in the test"
conflicted greet.sh
printf '#!/bin/sh\necho "Hello, $1"\n' > greet.sh
git add greet.sh && git commit -q -m "merge main"
at_pass_counting
is_open "conflict_elsewhere: a conflict in another file doesn't count against the test"
case_done

case_of closed_finding
main_line
finding_on "$T" closed
at_pass_counting
is_open "closed_finding: a settled finding on the test doesn't take the reader away"
finding_on "$T" open
ends_here "closed_finding: an open one does" "$T has a blocking finding"
case_done

# A red's reproducing test is held once its content isn't the red's, whoever
# changed it.
case_of red_test
jq -n --arg p "$U" --arg b "$(git rev-parse "HEAD:$U")" '{red: {tests: [{path: $p, blob: $b}]}}' > "$STORE/$S/red_first.json"
status "$S"
fixture_eq "the red's test is as it was recorded" 0 "$RC"
theirs
line_after 1 "# main says so" "$U"
ours "a line in the red's test"
merged
at_pass_counting
is_open "red_test: main's line in the red's own test is one read" "$U"
case_done

# The branch only added a line to the test, which no panel judges by name, and
# main then took one of its own out.
case_of main_drops_line_in_added
printf '# the end\n' >> "$P"
git commit -q -am "test: a remark"
judged_here
status "$S"
fixture_eq "added lines alone are held for nobody" 0 "$RC"
theirs
awk 'NR != 3' "$P" > "$W/t" && cat "$W/t" > "$P"
ours "one name less"
merged
at_pass_counting
is_open "main_drops_line_in_added: a line main took out of it is one read" "$P"
case_done

# ----------------------------------------------------- nothing to judge --------

case_of untouched
theirs
line_after 1 "[ -x ./greet.sh ] || exit 0" "$U"
awk 'NR != 3' "$P" > "$W/t" && cat "$W/t" > "$P"
ours "two other tests"
merged
at_pass_counting
not_held "untouched: tests only main changed are nobody's to judge" ""
at_ci
not_held "untouched: nor at ci_pass_counting" ""
case_done

case_of deleted_by_main
theirs
git rm -q "$U"
git mv "$P" tests/people_test.sh
ours "one test gone, one renamed"
merged
at_pass_counting
not_held "deleted_by_main: a test main deleted is nobody's to judge" "$U"
not_held "deleted_by_main: nor one main renamed" "$P"
at_ci
not_held "deleted_by_main: nor either at ci_pass_counting" ""
case_done

case_of deleted_by_branch
N=tests/added_test.sh
printf '#!/bin/sh\n[ -n "$(./greet.sh Bob)" ] || exit 1\n' > "$N"
git add -- "$N" && git commit -q -m "test: greet Bob"
judged_here
theirs
git rm -q "$U"
ours "one test gone"
merged
git rm -q "$N" && git commit -q -m "test: Bob goes"
at_pass_counting
sent_back "deleted_by_branch: a test the branch added and deleted is still held" "$N"
case_done

# ----------------------------------------------------------- the panels --------

case_of moved_after_merge
main_line "# main says so"
awk 'NR == 4 { kept = $0; next } { print } NR == 5 { print kept }' "$T" > "$W/t" && cat "$W/t" > "$T"
git commit -q -am "test: swap two lines"
at_pass_counting
sent_back "moved_after_merge: the branch's line at another place" "one reader can't stand in for the panels: the branch's own lines are the same, but they moved"
case_done

case_of moved_in_merge
theirs
line_after 1 "# main says so" "$T"
ours "a line in the test"
git merge -q --no-commit main >"$W/out" 2>&1 || fixture_bad "the merge is clean" "$(cat "$W/out")"
awk 'NR == 4 { kept = $0; next } { print } NR == 5 { print kept }' "$T" > "$W/t" && cat "$W/t" > "$T"
git commit -q -am "merge main"
at_pass_counting
sent_back "moved_in_merge: the merge itself moved it" "one reader can't stand in for the panels: the branch's own lines are the same, but they moved"
case_done

# The branch's change reads the same line by line, but the merge put one of its
# lines at another place, which only the replay tells.
case_of placed_elsewhere
awk 'NR == 3 { next } { print } NR == 5 { print "# mine" }' "$P" > "$W/t" && cat "$W/t" > "$P"
git commit -q -am "test: one name less, and a remark"
rejudged "$P"
theirs
line_after 1 "# main says so" "$P"
ours "a line in the test"
git merge -q --no-commit main >"$W/out" 2>&1 || fixture_bad "the merge is clean" "$(cat "$W/out")"
awk '$0 == "# mine" { next } { print } /Lea/ { print "# mine" }' "$P" > "$W/t" && cat "$W/t" > "$P"
git commit -q -am "merge main"
PLACED="one reader can't stand in for the panels: the branch's own lines are the same, but not where merging the default branch puts them"
at_pass_counting
sent_back "placed_elsewhere: the merge isn't the one git makes" "$PLACED"
at_ci
sent_back "placed_elsewhere: the same at ci_pass_counting" "$PLACED"
case_done

# A git that has no `merge-tree --write-tree` can't replay the merge.
case_of cant_tell
main_line "# main says so"
mkdir -p "$W/oldbin"
cat > "$W/oldbin/git" <<SHIM
#!/bin/sh
for a in "\$@"; do
    [ "\$a" != merge-tree ] || { echo "usage: git merge-tree <base-tree> <branch1> <branch2>" >&2; exit 129; }
done
exec "$(type -P git)" "\$@"
SHIM
chmod +x "$W/oldbin/git"
CANT="one reader can't stand in for the panels: git can't replay the merge of the default branch (it needs git 2.38 or later)"
NEWPATH=$PATH
at_pass_counting
PATH="$W/oldbin:$PATH"
sent_back "cant_tell: the comparison can't be made, and the hold says why" "$CANT"
PATH=$NEWPATH
at_ci
PATH="$W/oldbin:$PATH"
sent_back "cant_tell: the same at ci_pass_counting" "$CANT"
PATH=$NEWPATH
case_done

# Replaying the merge gives the very text at HEAD here, but less of it is the
# branch's than the panels judged: main made one of its two edits as well.
case_of main_takes_an_edit
awk 'NR == 3 || NR == 8 { $0 = $0 " # checked" } { print }' "$P" > "$W/t" && cat "$W/t" > "$P"
git commit -q -am "test: two remarks"
rejudged "$P"
theirs
awk 'NR == 3 { $0 = $0 " # checked" } { print } NR == 5 { print "# main says so" }' "$P" > "$W/t" && cat "$W/t" > "$P"
ours "one of the two, and a line"
merged
at_pass_counting
sent_back "main_takes_an_edit: main made one of the branch's edits too" "one reader can't stand in for the panels: the branch's own change to it is another one now"
case_done

case_of conflict_kept
theirs
line_after 3 "# main says so" "$T"
ours "a line beside the branch's"
conflicted "$T"
git checkout -q --ours -- "$T" 2>/dev/null
line_after 3 "# main says so" "$T"
git add -- "$T" && git commit -q -m "merge main"
at_pass_counting
sent_back "conflict_kept: a conflict in the test, put together by hand" \
    "one reader can't stand in for the panels: merging the default branch conflicts in it"
at_ci
sent_back "conflict_kept: the same at ci_pass_counting" \
    "one reader can't stand in for the panels: merging the default branch conflicts in it"
case_done

# One merge into two tests, each back to the panels for a reason of its own.
case_of two_reasons
printf '# mine\n' >> "$P"
awk 'NR != 9' "$P" > "$W/t" && cat "$W/t" > "$P"
git commit -q -am "test: one name less, and a remark"
rejudged "$P"
theirs
line_after 3 "# main says so" "$T"
line_after 1 "# main says so" "$P"
ours "a line in each test"
conflicted "$T"
git checkout -q --ours -- "$T" 2>/dev/null
line_after 3 "# main says so" "$T"
printf '# mine too\n' >> "$P"
git add -- "$T" "$P" && git commit -q -m "merge main"
WHY_T="held: can't be judged in place: the default branch was merged since qa judged $T, and one reader can't stand in for the panels: merging the default branch conflicts in it"
WHY_P="held: can't be judged in place: the default branch was merged since qa judged $P, and one reader can't stand in for the panels: the branch's own change to it is another one now"
at_pass_counting
sent_back "two_reasons: the hold names the first test's" "${WHY_T#*place: }"
says "two_reasons: as a line of its own" "$WHY_T" <(printf '%s\n' "$OUT")
says "two_reasons: and the other's" "$WHY_P" <(printf '%s\n' "$OUT")
fixture_eq "two_reasons: one line for each test" 2 "$(printf '%s\n' "$OUT" | grep -c "^held: can't be judged in place: ")"
at_ci
sent_back "two_reasons: the same at ci_pass_counting" "${WHY_T#*place: }"
says "two_reasons: for the other test too" "$WHY_P" <(printf '%s\n' "$OUT")
finding_on "$T" open
ends_here "two_reasons: a finding on one closes the way first" "$T has a blocking finding"
says "two_reasons: and the other's reason is still there" "$WHY_P" <(printf '%s\n' "$OUT")
case_done

case_of own_edit_after
main_line "# main says so"
late_edit
at_pass_counting
sent_back "own_edit_after: an edit of the branch's own after the merge" "the default branch was merged since qa judged $T, and one reader can't stand in for the panels: the branch's own"
at_ci
sent_back "own_edit_after: the same at ci_pass_counting" "one reader can't stand in for the panels: the branch's own"
case_done

case_of skip_and_own_edit
main_line
late_edit
at_pass_counting
sent_back "skip_and_own_edit: a skip that came with the merge isn't called the branch's" "another one now (1 added or removed lines differ); since then $T gained a line that may skip a test"
case_done

# One merge that takes in the default branch and another branch at once is a merge of that
# other branch too, whose edit no panel saw. The default branch left the test alone, so
# taken for a merge of it alone, one reader could settle the edit.
# octopus <branch>: main, with a page of its own, and the branch merged in one commit.
octopus() {
    theirs
    echo "a page" > page.md
    ours "a page"
    git merge -q --no-edit main "$1" >"$W/out" 2>&1 || fixture_bad "the merge is clean" "$(cat "$W/out")"
    fixture_eq "the merge has three parents" 3 "$(git log -1 --format=%P | wc -w | tr -d ' ')"
    git branch -q -D "$1"
}
case_of main_and_another_branch
git checkout -q -b another "$BASE"
line_after 1 "# another branch says so" "$T"
ours "a line in the test"
octopus another
at_pass_counting
sent_back "main_and_another_branch: the other branch's edit is the panels'" "another branch, or a default branch this clone has only an older copy of, was merged since qa judged $T"
at_ci
sent_back "main_and_another_branch: the same at ci_pass_counting" "another branch, or a default branch this clone has only an older copy of, was merged since qa judged $T"
case_done

# With a side branch that started from the judged commit, the same merge is one of the
# default branch only, and the edit made there a late edit of the branch's own.
case_of main_and_a_side_branch
git checkout -q -b side
late_edit
git checkout -q "b-$S" && git commit -q --allow-empty -m "docs: nothing"
octopus side
at_ci
is_open "main_and_a_side_branch: the branch's own late edit is one read"
case_done

case_of renamed_by_main
theirs
git mv "$T" tests/welcome_test.sh
ours "the test renamed"
merged
at_pass_counting
sent_back "renamed_by_main: the branch's test under another name" "one reader can't stand in for the panels"
case_done

case_of binary
printf 'x\000y\n' >> "$T"
git commit -q -am "test: a binary tail"
rejudged "$T"
theirs
line_after 1 "# main says so" "$T"
ours "a line in the test"
conflicted "$T"
git show main:"$T" > "$T"
printf 'x\000z\n' >> "$T"
git add -- "$T" && git commit -q -m "merge main"
at_pass_counting
sent_back "binary: a binary test main changed too" "one reader can't stand in for the panels"
case_done

# This clone's copy of the default branch is behind what was merged, so main's
# lines can't be told from the branch's.
case_of stale_main_ref
main_line
case_done
at_pass_counting
sent_back "stale_main_ref: main's lines that can't be told from the branch's" "another branch, or a default branch this clone has only an older copy of, was merged since qa judged $T, and one reader can't stand in for the panels: the branch's own"

case_of rebased
theirs
line_after 1 "# main says so" "$T"
ours "a line in the test"
git rebase -q main >"$W/out" 2>&1 || fixture_bad "the rebase is clean" "$(cat "$W/out")"
at_pass_counting
sent_back "rebased: the judged commit is gone" "is no longer in HEAD's history"
case_done

# ---------------------------------------------------------- the answers --------

# Neither gets a second reader. `weakens` is a verdict on the test and ends the
# run; `cant_tell` is none, so the panels may still judge it.
case_of reader_says_weakens
main_line
at_pass_counting
judged_as weakens
ends_here "reader_says_no: weakens leaves no way back" "$T was already read in this run as weakens"
case_done

case_of reader_says_cant_tell
main_line
at_pass_counting
judged_as cant_tell
sent_back "reader_says_no: cant_tell leaves it to the panels" "$T was already read in this run as cant_tell"
fixture_has "reader_says_no: cant_tell, in the merge's uncounted round" "late round: merge $(git rev-parse main)" "$OUT"
case_done

# ----------------------------------------------------- ci_pass_counting --------

case_of at_ci_same
main_line
at_ci
is_open "at ci_pass_counting: main's lines alone are one read"
judged_as corrects
counts "at ci_pass_counting: and its corrects counts the test"
case_done

# ---------------------------------------------------- without a merge --------

# A late edit with no merge in between is judged as before, also when the head
# is on the default branch already.
case_of on_main_no_merge
late_edit
git branch -q -f main HEAD
at_pass_counting
is_open "on_main_no_merge: a late edit on a head the default branch has is one read"
judged_as corrects
counts "on_main_no_merge: and its corrects counts the test"
case_done

case_of on_main_no_merge_skip
printf '[ -n "$out" ] || exit 0\n' >> "$T"
git commit -q -am "test: a skip"
git branch -q -f main HEAD
at_pass_counting
sent_back "on_main_no_merge: one that may skip a test still isn't" "$T gained a line that may skip a test"
case_done

# -------------------------------------------------------- the two wordings --------

case_of never_judged_edited
jq '.judgments.review = []' "$STORE/$S/verdict_ledger.json" > "$W/l" && cp "$W/l" "$STORE/$S/verdict_ledger.json"
late_edit
at_pass_counting
sent_back "an edited test no judgment names is called edited" "review never judged $T, though it was edited when review judged"

case_of never_judged_added
N=tests/added_test.sh
printf '#!/bin/sh\nout=$(./greet.sh Bob)\n[ "$out" = "Hello, Bob" ] || exit 1\n' > "$N"
git add -- "$N" && git commit -q -m "test: greet Bob"
judged_here
printf '#!/bin/sh\nout=$(./greet.sh Bob)\n[ -n "$out" ] || exit 1\n' > "$N"
git commit -q -am "test: loosen the greeting for Bob"
at_pass_counting
sent_back "an added test no judgment names is called added" "never judged $N, which the change had only added"

# --------------------------------------------------------- git fails --------

# With the branch's own change another one, no git call that fails may open the
# reader's way.
case_of git_fails
main_line "# main says so"
late_edit
at_pass_counting
mkdir -p "$W/failbin"
export GIT_CALLS="$W/gitcalls"
cat > "$W/failbin/git" <<SHIM
#!/bin/sh
echo x >> "\$GIT_CALLS"
n=0
while read -r _; do n=\$((n + 1)); done < "\$GIT_CALLS"
[ "\$n" != "\$GIT_FAIL_AT" ] || exit 128
exec "$(type -P git)" "\$@"
SHIM
chmod +x "$W/failbin/git"
# open_failing <k>: --late-open with its k-th git call failing, exit in ORC.
open_failing() {
    : > "$GIT_CALLS"
    ORC=0
    GIT_FAIL_AT="$1" PATH="$W/failbin:$PATH" "$PS" --late-open "$S" >"$GIT_CALLS.out" 2>"$GIT_CALLS.err" || ORC=$?
}
open_failing 0
fixture_eq "with no failure the reader's way is closed" 1 "$ORC"
fixture_has "for the branch's own change" "one reader can't stand in" "$(cat "$GIT_CALLS.out")"
CALLS=$(wc -l < "$GIT_CALLS" | tr -d ' ')
[ "$CALLS" -gt 5 ] || fixture_bad "the calls were logged" "$CALLS"
# Four parts at once, each with a call log of its own.
part() {
    local k=$1
    GIT_CALLS="$W/gitcalls.$1"
    : > "$W/opened.$1"
    while [ "$k" -le "$CALLS" ]; do
        open_failing "$k"
        [ "$ORC" != 0 ] || echo "$k" >> "$W/opened.$1"
        k=$((k + 4))
    done
    echo ended > "$W/ended.$1"
}
for k in 1 2 3 4; do part "$k" & done
wait
fixture_eq "every part ran to its end" 4 "$(cat "$W"/ended.[1-4] | grep -c ended)"
OPENED=$(cat "$W"/opened.[1-4] | tr '\n' ' ')
if [ "$FIXTURE_BAD" -eq 0 ]; then
    if [ -z "$OPENED" ]; then ok "git_fails: none of its $CALLS git calls, failing, opens it"; else bad "git_fails: a failing git call opens it" "calls $OPENED"; fi
fi
case_done

echo
echo "late-test-edit-merge: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
