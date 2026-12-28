#!/usr/bin/env bash
# late-test-edit-undone_test.sh -- what a merge of the default branch can take out
# of a test the review panels judged (references/red-first.md, A late edit, judged
# once in place): a change of the default branch's that the merge dropped, which
# makes the judged text due again, and a change of the branch's own that is
# gone, which holds nothing and is named by panel-scope.sh --late-gone.
#
# The lines a merge brings into a judged test are late-test-edit-merge_test.sh's.
# In every case the panel retry budget is spent, so a due test exits 3.
#
# Usage: bash skills/work-on/scripts/late-test-edit-undone_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# shellcheck source=testdata/late-edit-testlib.sh
. "$(dirname "$0")/testdata/late-edit-testlib.sh" || exit 1

# ------------------------------------------------------------- helpers --------

# The test as the panels judged it.
git show "$JUDGED:$T" > "$W/judged_text"
# shellcheck disable=SC2016  # the fixture script's own expansion
CHECK='[ -n "$out" ] || { echo "expected a greeting"; exit 1; }'

# on_main <message> <command>...: the command run on the default branch and
# committed there, then back onto the case's branch.
on_main() {
    local msg="$1"
    shift
    git checkout -q main
    "$@"
    git add -A && git commit -q -m "main: $msg" || fixture_bad "main commits" "$msg"
    git checkout -q "b-$S"
}
add_check() { printf '%s\n' "$CHECK" >> "$1"; }
reword() { sed -i.bak 's/expected a greeting/no greeting/' "$1" && rm -f "$1.bak"; }
comment() { LC_ALL=C awk '{ print } NR == 1 { print "# main says so" }' "$1" > "$W/t" && cat "$W/t" > "$1"; }
merged() { git merge -q --no-edit "$@" main >"$W/out" 2>&1 || fixture_bad "the merge is clean" "$(cat "$W/out")"; }
# settled <ours|theirs>: a merge that conflicts in the judged test, settled for one
# side's text alone.
settled() {
    git merge -q --no-edit main >"$W/out" 2>&1
    fixture_eq "the merge conflicts in the test" "$T" "$(git diff --name-only --diff-filter=U)"
    git checkout -q "--$1" -- "$T" && git add -- "$T" && git commit -q -m "merge main" || fixture_bad "the conflict is settled" "$1"
}
same_text() { fixture_eq "the test has the text the panels judged" "$(git rev-parse "$JUDGED:$T")" "$(git rev-parse "HEAD:$T")"; }
main_at() { git branch -q -f main "$1"; }

# at_both <function> <arg>...: the check at pass_counting and at ci_pass_counting,
# the state named after the first argument.
at_both() {
    local f="$1" name="$2" at
    shift 2
    for at in at_pass_counting at_ci; do
        "$at"
        "$f" "$name (${at#at_})" "$@"
    done
}
# gone <name> <path or nothing>: --late-gone names that test, or none.
gone() {
    local want="" rc=0
    [ -z "$2" ] || want="this branch has no change of its own in $2 after the merge; the panels had judged one"
    "$PS" --late-gone "$S" >"$W/out" 2>"$W/err" || rc=$?
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$rc" = 0 ] && [ "$(cat "$W/out")" = "$want" ]; then ok "$1"; else bad "$1" "exit $rc: [$(cat "$W/out")] $(cat "$W/err")"; fi
}

BY_CONFLICT="and one reader can't stand in for the panels: merging the default branch conflicts in it"
BY_DIFFERENCE="and one reader can't stand in for the panels: the branch's own change to it is another one now"

# ------------------------------------------- the default branch's change dropped

case_of kept_ours
on_main "a check" add_check "$T"
settled ours
same_text
at_both sent_back "kept_ours: a conflict settled with --ours drops main's check" "the default branch was merged since qa judged $T, $BY_CONFLICT"
gone "kept_ours: the branch's own change is still there" ""
rejudged "$T"
at_both counts "kept_ours: a panel's judgment of the same text after the merge settles it"
unrelated later
at_both counts "kept_ours: and it still does after a commit that leaves the test alone"
main_at "$BASE"

case_of strategy_ours
on_main "a line" comment "$T"
merged -s ours
same_text
at_both sent_back "strategy_ours: merge -s ours drops main's line" "the default branch was merged since qa judged $T, $BY_DIFFERENCE"
main_at "$BASE"

# A reader's judgment is undone the same way.
case_of reader_undone
on_main "a line" comment "$T"
merged
at_pass_counting
judged_as corrects
counts "reader_undone: a reader has judged main's line"
on_main "a check" add_check "$T"
settled ours
at_both sent_back "reader_undone: the next merge drops main's check" "$BY_CONFLICT"
main_at "$BASE"

# The first of two merges dropped it, and the second left the test alone.
case_of two_merges
on_main "a check" add_check "$T"
settled ours
on_main "elsewhere" comment "$P"
merged
at_both sent_back "two_merges: the earlier one dropped main's check" "$BY_CONFLICT"
main_at "$BASE"

# ------------------------------------------------------------- still counted ---

case_of left_alone
on_main "elsewhere" comment "$P"
merged
at_both counts "left_alone: main changed another test only"
gone "left_alone: and nothing is gone" ""
main_at "$BASE"

case_of no_merge
unrelated later
at_both counts "no_merge: commits of the branch's own leave the judgment standing"

# --------------------- this clone's default branch can't tell what was merged ---

case_of behind
on_main "a check" add_check "$T"
settled ours
main_at "$BASE"
same_text
at_both sent_back "behind: main's check is dropped and this clone's main is behind" "$BY_CONFLICT"

case_of behind_two_merges
on_main "a check" add_check "$T"
settled ours
on_main "a page" cp greet.sh page.md
merged
main_at "$BASE"
at_both sent_back "behind_two_merges: the earlier of two merges dropped it" "$BY_CONFLICT"

case_of behind_left_alone
on_main "a page" cp greet.sh page.md
merged
main_at "$BASE"
at_both counts "behind_left_alone: what was merged leaves the judged test alone"

case_of has_head
on_main "a check" add_check "$T"
settled ours
main_at HEAD
same_text
at_both sent_back "has_head: main's check is dropped and main has the head already" "$BY_CONFLICT"
main_at "$BASE"

case_of has_head_left_alone
on_main "a page" cp greet.sh page.md
merged
main_at HEAD
at_both counts "has_head_left_alone: what was merged leaves the judged test alone"
main_at "$BASE"

# As it is today, not as a goal: a test only main changed is still due when this
# clone's main can't say so, and one reader settles it.
NOT_THEIRS="The default branch as this clone has it doesn't hold that commit"
# one_reader <name>: status names the commands, and a reader's corrects counts.
one_reader() {
    is_open "$1" "$U"
    judged_as corrects
    counts "$1: and one reader settles it"
    cp "$W/ledger.kept" "$STORE/$S/verdict_ledger.json"
}
# in_packet <name> <words>: the packet last written has the words.
in_packet() {
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if grep -qF -- "$2" "$W/packet"; then ok "$1"; else bad "$1" "no [$2] in: $(cat "$W/packet")"; fi
}

case_of behind_never_own
on_main "another wording" reword "$U"
merged
CAME=$(git rev-parse main)
main_at "$BASE"
cp "$STORE/$S/verdict_ledger.json" "$W/ledger.kept"
at_both one_reader "behind_never_own: today a test only main changed is due while this clone's main is behind"
in_packet "behind_never_own: the packet names the merged commit" "These lines came in with a merge of $CAME"
in_packet "behind_never_own: and says it may be another branch's" "$NOT_THEIRS"
in_packet "behind_never_own: and asks for a judgment of the lines" "Judge them as a change nobody has read."

case_of has_head_never_own
on_main "another wording" reword "$U"
merged
main_at HEAD
cp "$STORE/$S/verdict_ledger.json" "$W/ledger.kept"
at_both one_reader "has_head_never_own: today a test only main changed is due once main has the head"
if grep -qF -- "$NOT_THEIRS" "$W/packet"; then
    bad "has_head_never_own: the packet doesn't call it another branch's" "$(cat "$W/packet")"
else
    ok "has_head_never_own: the packet doesn't call it another branch's"
fi
gone "has_head_never_own: and nothing is named" ""
main_at "$BASE"

# own_difference doesn't say `same` for the older of two such merges.
case_of behind_twice_never_own
on_main "another wording" reword "$U"
merged
on_main "another line" comment "$U"
merged
main_at "$BASE"
at_both sent_back "behind_twice_never_own: today two merges that each changed a test send it to the panels while this clone's main is behind" "it has the text the merge brought in, which no panel has judged"
at_both sent_back "behind_twice_never_own: and the way out is named" "if this clone's default branch is behind what was merged, run git fetch, then this step again"

# What the reader may settle there is only text that came in: not a dropped line of
# main's, and not a change of the branch's own that the merge took out.
case_of behind_strategy_ours
on_main "a line" comment "$T"
merged -s ours
main_at "$BASE"
same_text
at_both sent_back "behind_strategy_ours: merge -s ours drops main's line and this clone's main is behind" "$BY_DIFFERENCE"
at_both sent_back "behind_strategy_ours: and the way out is named" "if this clone's default branch is behind what was merged, run git fetch, then this step again"

case_of behind_mains_side
on_main "a check" add_check "$T"
settled theirs
main_at "$BASE"
at_both sent_back "behind_mains_side: the branch's own change was taken out and this clone's main is behind" "it has the text the merge brought in, which no panel has judged"

# ----------------------------------------------- the branch's own change gone ---

case_of mains_side
on_main "a check" add_check "$T"
settled theirs
at_both counts "mains_side: main's side of the test holds nothing"
gone "mains_side: and the branch's change is named as gone" "$T"
main_at "$BASE"

case_of same_lines
on_main "the same change" cp "$W/judged_text" "$T"
merged
same_text
at_both counts "same_lines: main has the very same lines, and nothing is held"
gone "same_lines: and the branch's change is named" "$T"
main_at "$BASE"

case_of never_own
on_main "another wording" reword "$U"
merged
at_both counts "never_own: a test only main changed holds nothing"
gone "never_own: and nothing is named" ""
main_at "$BASE"

echo
echo "late-test-edit-undone: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
