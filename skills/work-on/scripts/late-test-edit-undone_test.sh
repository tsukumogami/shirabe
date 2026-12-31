#!/usr/bin/env bash
# late-test-edit-undone_test.sh -- what a merge of the default branch can take out
# of a test the review panels judged (references/red-first.md, A late edit, judged
# once in place): a change of the default branch's that the merge dropped, which
# makes the judged text due again, and a change of the branch's own that is
# gone, which holds nothing and is named by panel-scope.sh --late-gone.
#
# The lines a merge brings into a judged test are late-test-edit-merge_test.sh's.
# In every case the panel retry budget is spent, so a due test exits 1 with a late
# round to use, and with the commands too when one reader may settle it.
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
    declare -F "$f" >/dev/null || { bad "$name" "no function $f here"; return; }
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
BY_BASES="more than one merge base"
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
# one_reader <name> [<test>]: status names the commands, and a reader's corrects counts.
one_reader() {
    is_open "$1" "${2:-$U}"
    judged_as corrects
    counts "$1: and one reader settles it"
    cp "$W/ledger.kept" "$STORE/$S/verdict_ledger.json"
}
# in_packet <name> <words>: the packet last written has the words.
in_packet() {
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if grep -qF -- "$2" "$W/packet"; then ok "$1"; else bad "$1" "no [$2] in: $(cat "$W/packet")"; fi
}

case_of edit_no_merge
comment "$T"
commit_all "test: a line of the branch's own"
cp "$STORE/$S/verdict_ledger.json" "$W/ledger.kept"
at_both one_reader "edit_no_merge: a late edit without a merge keeps its own way" "$T"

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

# This clone's main has the first merge and not the second. It answers for the first.
case_of behind_by_one
on_main "a line" comment "$T"
FIRST=$(git rev-parse main)
merged
on_main "a check" add_check "$T"
settled ours
main_at "$FIRST"
at_both sent_back "behind_by_one: the merge this clone's main doesn't have dropped main's check" "$BY_CONFLICT"

case_of behind_by_one_beside
on_main "a line" comment "$T"
FIRST=$(git rev-parse main)
merged
on_main "a page" cp greet.sh page.md
merged
main_at "$FIRST"
cp "$STORE/$S/verdict_ledger.json" "$W/ledger.kept"
at_both one_reader "behind_by_one_beside: the merge this clone's main doesn't have left the test alone" "$T"

case_of behind_by_one_reader
on_main "a line" comment "$T"
FIRST=$(git rev-parse main)
merged
at_pass_counting
judged_as corrects
counts "behind_by_one_reader: a reader has judged main's line"
on_main "a check" add_check "$T"
settled ours
main_at "$FIRST"
at_both sent_back "behind_by_one_reader: the next merge dropped main's check" "$BY_CONFLICT"

# The other order: the merge this clone's main knows of is the one that dropped it.
case_of behind_by_one_first
on_main "a check" add_check "$T"
FIRST=$(git rev-parse main)
settled ours
on_main "a page" cp greet.sh page.md
merged
main_at "$FIRST"
at_both sent_back "behind_by_one_first: the merge this clone's main has dropped main's check" "$BY_CONFLICT"

# --------------------------------------------- a side branch of the branch's own ---

# side_start: a side branch from the judged commit. side_end <args>: the case's branch
# gets a commit of its own, and the side is merged into it.
side_start() { git checkout -q -B "side-$S" "$JUDGED"; }
side_end() {
    git checkout -q "b-$S"
    unrelated beside
    git merge -q --no-ff --no-edit "$@" "side-$S" >"$W/out" 2>&1 || fixture_bad "the side merges" "$(cat "$W/out")"
}
side_commit() { git add -A && git commit -q -m "side: $1" || fixture_bad "the side commits" "$1"; }
# side_main <command>...: main changed, and merged on the side.
side_main() {
    git checkout -q main
    "$@"
    git add -A && git commit -q -m "main: for the side" || fixture_bad "main commits" "for the side"
    git checkout -q "side-$S"
}

case_of side_branch
side_start
cp greet.sh side.md
side_commit "a page"
side_end
at_both counts "side_branch: merging the branch's own side branch undoes no judgment"

case_of side_dropped
side_start
comment "$T"
side_commit "a line in the test"
side_end -s ours
same_text
at_both counts "side_dropped: nor does it when that side's own edit of the test was dropped"

case_of side_branch_on_main
side_start
cp greet.sh side.md
side_commit "a page"
side_end
main_at HEAD
at_both counts "side_branch_on_main: nor once main has the head"
main_at "$BASE"

# Main merged beside it is judged as it is without the side.
case_of side_beside_main
side_start
cp greet.sh side.md
side_commit "a page"
side_end
on_main "a line" comment "$T"
merged
cp "$STORE/$S/verdict_ledger.json" "$W/ledger.kept"
at_both one_reader "side_beside_main: main's line came in with a merge of its own" "$T"
main_at "$BASE"

# The branch had merged the side when the panels judged, and the side then merged a
# commit of the branch's from before that, so the two have two merge bases.
case_of side_crossed
side_start
cp greet.sh side.md
side_commit "a page"
git checkout -q "b-$S"
comment "$T"
commit_all "test: a line"
OWN=$(git rev-parse HEAD)
git merge -q --no-ff --no-edit "side-$S"
rejudged "$T"
AT=$(git rev-parse HEAD)
git checkout -q "side-$S"
git merge -q --no-ff --no-edit "$OWN"
side_end
fixture_eq "the two have two merge bases" 2 "$(git merge-base --all "$AT" "side-$S" | awk 'END { print NR }')"
at_both counts "side_crossed: merging a side that had merged the branch undoes no judgment"

# Two merge bases again, but main put a line back that it had taken out.
line_out() { LC_ALL=C awk 'NR != 2' "$1" > "$W/t" && cat "$W/t" > "$1"; }
case_of crossed_put_back
main_at "$JUDGED"
OWN=$(git rev-parse HEAD)
unrelated early
EARLY=$(git rev-parse HEAD)
on_main "a line out" line_out "$T"
merged --no-ff
rejudged "$T"
AT=$(git rev-parse HEAD)
git checkout -q main
git merge -q --no-ff --no-edit "$EARLY"
git checkout -q "b-$S"
on_main "it is back" git checkout -q "$OWN" -- "$T"
fixture_eq "main and the branch have two merge bases" 2 "$(git merge-base --all "$AT" main | awk 'END { print NR }')"
merged -s ours
at_both sent_back "crossed_put_back: main's change is dropped" "$BY_BASES"
main_at "$JUDGED"
at_both sent_back "crossed_put_back: and this clone's main is behind" "$BY_BASES"
main_at HEAD
at_both sent_back "crossed_put_back: and main has the head already" "$BY_BASES"
main_at "$BASE"

# A merge that put an older text in the place of the branch's own later edit: that
# is no change that came in, which one reader could settle.
case_of own_edit_taken_out
add_check "$T"
commit_all "test: a check nobody judged alone"
git checkout -q -B "side-$S"
cp greet.sh side.md
side_commit "a page"
git checkout -q "b-$S"
comment "$T"
commit_all "test: a line"
rejudged "$T"
git merge -q --no-commit --no-ff "side-$S" >"$W/out" 2>&1
git checkout -q "side-$S" -- "$T" && git commit -q -m "merge the side" || fixture_bad "the merge takes the side's test" "$S"
fixture_eq "the test has the side's text" "$(git rev-parse "side-$S:$T")" "$(git rev-parse "HEAD:$T")"
at_both sent_back "own_edit_taken_out: the merge took the branch's later edit out" "it has the text the merge brought in, which no panel has judged"

# With no default branch in this clone, what was merged is asked about by itself.
case_of side_no_default
side_start
cp greet.sh side.md
side_commit "a page"
side_end
git branch -q -m main elsewhere
at_both counts "side_no_default: the side undoes nothing in a clone without a default branch"
git branch -q -m elsewhere main

case_of dropped_no_default
on_main "a check" add_check "$T"
settled ours
git branch -q -m main elsewhere
at_both sent_back "dropped_no_default: a dropped check is still due in a clone without a default branch" "$BY_CONFLICT"
git branch -q -m elsewhere main
main_at "$BASE"

# Main merged on the side is a merge of main.
case_of side_took_main
side_start
side_main add_check "$T"
settled ours
side_end
CAME=$(git rev-parse main)
same_text
at_both sent_back "side_took_main: main merged on the side, its check dropped there" "the default branch was merged since qa judged $T, $BY_CONFLICT"
main_at "$BASE"
at_both sent_back "side_took_main: and this clone's main is behind" "$BY_CONFLICT"
main_at HEAD
at_both sent_back "side_took_main: and main has the head already" "$BY_CONFLICT"
main_at "$BASE"

case_of side_took_main_kept
side_start
side_main comment "$T"
merged
side_end
cp "$STORE/$S/verdict_ledger.json" "$W/ledger.kept"
at_both one_reader "side_took_main_kept: main's line came in through the side" "$T"
main_at "$BASE"

# The side has main's line, and the merge of the side dropped it.
case_of side_took_main_dropped
side_start
side_main comment "$T"
merged
side_end -s ours
same_text
at_both sent_back "side_took_main_dropped: the merge of the side dropped main's line" "$BY_DIFFERENCE"
main_at "$BASE"
at_both sent_back "side_took_main_dropped: and this clone's main is behind" "$BY_DIFFERENCE"

# A side branch from before the judged commit is no work of this branch that was judged.
case_of older_side_took_main
git checkout -q -B "side-$S" "$BASE"
cp greet.sh side.md
side_commit "a page"
side_main add_check "$T"
git merge -q -s ours --no-edit main
side_end
same_text
at_both sent_back "older_side_took_main: a side from before the judgment dropped main's check" "$BY_CONFLICT"
main_at "$BASE"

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

# --------------------------------------------------- a write that is lost ---
#
# On a full disk a row can be missing from a file the next step reads, and a missing
# row reads as nothing to hold. No answer may come of that.

# undecided <name>: status passes nothing and offers no reader.
undecided() {
    status "$S"
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$RC" != 0 ] && [[ $OUT != *--late-plan* ]]; then ok "$1"; else bad "$1" "exit $RC: [$OUT] $(cat "$W/err")"; fi
}
# lost_row <format> <pattern> <name>: undecided, with each printf of that format whose
# last argument matches failing.
lost_row() {
    export LOST_FORMAT="$1" LOST_LAST="$2"
    # shellcheck disable=SC2059,SC2329  # called by the script under test
    printf() {
        # shellcheck disable=SC2254  # a pattern
        [ "$1" != "$LOST_FORMAT" ] || case "${!#}" in $LOST_LAST) return 1 ;; esac
        builtin printf "$@"
    }
    export -f printf
    undecided "$3"
    unset -f printf
    unset LOST_FORMAT LOST_LAST
}

# An older branch with a page of its own is merged before main, so what is lost about
# main is never the last thing read, whose failure the reader would notice anyway.
case_of lost_rows
git checkout -q -b "older-$S" "$BASE"
cp greet.sh older.md
side_commit "a page"
git checkout -q "b-$S"
git merge -q --no-ff --no-edit "older-$S" >"$W/out" 2>&1 || fixture_bad "the older branch merges" "$(cat "$W/out")"
on_main "a check" add_check "$T"
settled ours
CAME_IN=$(git rev-parse main)
lost_row '%s\t%s\t%s\t%s\n' no "lost_rows: the answer that undoes a judgment"
main_at "$BASE"
lost_row '%s\n' "$CAME_IN" "lost_rows: a commit that was merged, and this clone's main is behind"
# The list of files that names the test can't be written; the others can.
REAL_AWK=$(command -v awk)
cat > "$BIN/awk" <<SH
#!/usr/bin/env bash
case "\$*" in
    *'print at "\\tfile\\t"'*)
        names=\$(cat)
        case "\$names" in *"$T"*) exit 2 ;; esac
        printf '%s\\n' "\$names" | "$REAL_AWK" "\$@"
        exit ;;
esac
exec "$REAL_AWK" "\$@"
SH
chmod +x "$BIN/awk"
undecided "lost_rows: the files that came in with a merge"
rm "$BIN/awk"

case_of lost_answer
on_main "a line" comment "$T"
merged
late_edit
at_ci
lost_row '%s\t%s\t%s\n' 'no*' "lost_answer: that the branch's own change is another one now"
main_at "$BASE"

# ------------------------------------------------- a list that can't be opened ---
#
# `while read ... done < list` goes on as if the list were empty when it can't be
# opened, and an empty list holds nothing. Each case takes lists out of the script's
# own folder just before one of its commands runs, and some put them back before a
# later one, so that only what reads them in between fails.

# at_command <command> <arg>...: what a command the script under test calls runs as.
# shellcheck disable=SC2329  # called by the script under test
at_command() {
    local f
    if [ -z "${WORK:-}" ]; then
        :
    elif [ "$1" = "$BACK_AT" ] && [[ "$*" == *"$BACK_WORDS"* ]]; then
        for f in "$WORK"/$AWAY_FILE.away; do
            [ ! -f "$f" ] || [ -e "${f%.away}" ] || mv "$f" "${f%.away}"
        done
    elif [ "$1" = "$AWAY_AT" ] && [[ "$*" == *"$AWAY_WORDS"* ]] && [ -e "$WORK/$AWAY_FROM" ] \
        && { [ -z "$AWAY_UNTIL" ] || [ ! -e "$WORK/$AWAY_UNTIL" ]; }; then
        for f in "$WORK"/$AWAY_FILE; do
            case "$f" in *.away) continue ;; esac
            [ ! -f "$f" ] || { mv "$f" "$f.away" && : > "$AWAY_LOG"; }
        done
    fi
    command "$@"
}
export -f at_command
# unopened <check> <name> <files> <from>[:<until>] <command> <words> [<command> <words>]:
# the check, with those files gone from the first command on, once the file <from> is
# there and <until> isn't yet, and back at the second.
unopened() {
    local check="$1" name="$2" cmd
    export AWAY_FILE="$3" AWAY_FROM="${4%%:*}" AWAY_UNTIL="" AWAY_AT="$5" AWAY_WORDS="$6"
    export BACK_AT="${7:-}" BACK_WORDS="${8:-}" AWAY_LOG="$W/away"
    case "$4" in *:*) AWAY_UNTIL=${4#*:} ;; esac
    rm -f "$AWAY_LOG"
    for cmd in "$AWAY_AT" $BACK_AT; do
        eval "$cmd() { at_command $cmd \"\$@\"; }"
        export -f "${cmd?}"
    done
    "$check" "$name"
    for cmd in "$AWAY_AT" $BACK_AT; do unset -f "$cmd"; done
    [ -e "$AWAY_LOG" ] || bad "$name" "fixture: no $AWAY_FILE was there to take away"
    unset AWAY_FILE AWAY_FROM AWAY_UNTIL AWAY_AT AWAY_WORDS BACK_AT BACK_WORDS AWAY_LOG
}
# no_packet <name>: --late-plan fails and leaves no packet.
no_packet() {
    local rc=0
    rm -f "$W/packet"
    "$PS" --late-plan "$S" "$W/packet" >"$W/out" 2>"$W/err" || rc=$?
    [ "$FIXTURE_BAD" -eq 0 ] || return
    if [ "$rc" != 0 ] && [ ! -e "$W/packet" ]; then
        ok "$1"
    else
        bad "$1" "exit $rc: $(cat "$W/out" "$W/err" "$W/packet")"
    fi
}
# failing <command> <words> <name>: undecided, with that command failing, its output lost.
failing() {
    export FAIL_WORDS="$2"
    eval "$1() { [[ \"\$*\" != *\"\$FAIL_WORDS\"* ]] || return 1; command $1 \"\$@\"; }"
    export -f "${1?}"
    undecided "$3"
    unset -f "$1"
    unset FAIL_WORDS
}
# finding_on <path>: a blocking finding of the review panel on it, closed since.
finding_on() {
    jq --arg p "$1" --arg c "$JUDGED" '
        .findings["0123456789abcdef"] = {id: "0123456789abcdef", panel: "review", severity: "blocking", round: 1,
            raiser: {kind: "reviewer", name: "architect"}, summary: "too narrow", location: {kind: "file", path: $p},
            records: [{kind: "raised", commit: $c}, {kind: "reverified", commit: $c,
                writer: {kind: "reviewer", name: "architect", run: (.judgments.review[0].run)}}]}' \
        "$STORE/$S/verdict_ledger.json" > "$W/l" && cp "$W/l" "$STORE/$S/verdict_ledger.json"
}

# What only these commands of the script say.
# shellcheck disable=SC2016  # words of the script's own
{
WORDS_MERGED='--rawfile merged '
WORDS_AT='mine($k)'
WORDS_GLOBS='$2 == "test"'
WORDS_JUDGED='(.late_edits // []) | length'
WORDS_COMMITS='{ known[$1]; next }'
WORDS_ASK='{ asked[$1 "\t" $2 "\t" $3]; next }'
}
WORDS_DIFFS='-u -k1,1 -k3,4'

case_of unopened_undone
on_main "a check" add_check "$T"
settled ours
at_pass_counting
unopened undecided "unopened_undone: the commits a panel judged at" late.commits late.matching awk "$WORDS_COMMITS"
unopened undecided "unopened_undone: the judgments to ask about" late.ask late.matching awk "$WORDS_ASK"
main_at "$BASE"

# The branch's own change is another one now, which only the panels can judge.
case_of unopened_merged
on_main "a line" comment "$T"
merged
late_edit
at_pass_counting
sent_back "unopened_merged: with every list there" "$BY_DIFFERENCE"
unopened undecided "unopened_merged: what a merge did to each test" late.merged late.merge_reads jq "$WORDS_MERGED"
unopened undecided "unopened_merged: what a merge did to a test, the first time it is read" late.merged late.merge_reads \
    jq "$WORDS_AT" awk "$WORDS_GLOBS"
unopened undecided "unopened_merged: the due tests, when a merge is asked about" 'late.due.*' late.all:late.merge_reads \
    jq "$WORDS_JUDGED" jq "$WORDS_MERGED"
unopened undecided "unopened_merged: the due tests, when the answers are read" 'late.due.*' late.merge_reads \
    jq "$WORDS_AT" awk "$WORDS_GLOBS"
main_at "$BASE"

# One reader may judge this one, as a merge, not as an edit of the branch's.
case_of unopened_read
on_main "a line" comment "$T"
merged
at_pass_counting
is_open "unopened_read: with every list there"
unopened undecided "unopened_read: what a merge did to a test, the second time it is read" late.merged late.merge_reads \
    awk "$WORDS_GLOBS" jq "$WORDS_AT"
main_at "$BASE"

# Another test is new since the panels judged, and nobody has read it.
case_of unopened_since
late_edit
# shellcheck disable=SC2016  # the fixture script's own expansion
printf '#!/bin/sh\n[ -n "$(./greet.sh Eve)" ] || exit 1\n' > tests/added_test.sh
git add -- tests/added_test.sh && git commit -q -m "test: greet Eve"
at_pass_counting
sent_back "unopened_since: with every list there" "tests/added_test.sh changed since qa judged"
unopened undecided "unopened_since: the paths changed since a panel judged" 'late.since.*' late.merge_reads \
    jq "$WORDS_JUDGED" jq "$WORDS_AT"

# A finding on one of two due tests, whose row is lost from the list of due tests.
case_of lost_due
late_edit
reword "$U"
commit_all "test: another wording in another test"
at_pass_counting
is_open "lost_due: two edited tests" "$T"
finding_on "$T"
sent_back "lost_due: with every row there" "$T has a blocking finding, open or closed"
# lost_item <path> <name>: undecided, with each cat of a panel's due tests failing and
# leaving that one's row out.
lost_item() {
    export LOST_ITEM="$1"
    # shellcheck disable=SC2329  # called by the script under test
    cat() {
        case "${1:-}" in */late.due.*) command grep -vF "$LOST_ITEM" "$1"; return 1 ;; esac
        command cat "$@"
    }
    export -f cat
    undecided "$2"
    unset -f cat
    unset LOST_ITEM
}
lost_item "$T" "lost_due: a panel's due tests can't be added to the list"
failing sort '/late.all' "lost_due: the list of due tests can't be sorted"

# What a reader is shown.
case_of unopened_diffs
late_edit
at_pass_counting
is_open "unopened_diffs: with every list there"
failing sort "$WORDS_DIFFS" "unopened_diffs: the differences can't be listed"
unopened undecided "unopened_diffs: the differences, when they are measured" late.diffs late.diffs sort "$WORDS_DIFFS"
unopened no_packet "unopened_diffs: the differences, when the packet is written" late.diffs late.scope jq 'due for \('
unopened no_packet "unopened_diffs: the code the tests cover" late.paths late.scope awk "$WORDS_GLOBS"

case_of unread_came_in
on_main "another wording" reword "$U"
merged
main_at "$BASE"
at_pass_counting
is_open "unread_came_in: with the merge to be read" "$U"
# unread_merges <name>: no packet, with git not saying what was merged once the packet
# is being written. The question before it asks for the merges too.
unread_merges() {
    # shellcheck disable=SC2329  # called by the script under test
    git() {
        case "$*" in *--ancestry-path*) [ ! -e "${WORK:-}/late.scope" ] || return 128 ;; esac
        command git "$@"
    }
    export -f git
    no_packet "$1"
    unset -f git
}
unread_merges "unread_came_in: whether the lines came in with a merge"

# The comparison asks for the merges a second time, on its own.
MERGES_ASKED="$W/merges_asked"
unread_in_comparison() {
    # shellcheck disable=SC2329  # called by the script under test
    git() {
        case "$*" in
            *--ancestry-path*)
                if [ -e "${WORK:-}/late.scope" ]; then
                    echo x >> "$MERGES_ASKED"
                    [ "$(command grep -c x "$MERGES_ASKED")" != 2 ] || return 128
                fi ;;
        esac
        command git "$@"
    }
    export -f git
    export MERGES_ASKED
    : > "$MERGES_ASKED"
    no_packet "$1"
    unset -f git
    [ "$(grep -c x "$MERGES_ASKED")" -ge 2 ] || bad "$1" "fixture: the merges were not asked for twice"
}
unread_in_comparison "unread_came_in: whether the branch's own change is still there"

# ------------------------------------------------ a name git finds at no commit ---
#
# "Nothing there" twice over looks like one text left alone. For a test the panels
# judged it can only be a failed look.

# unfound <check> <arg>...: the check, with git finding no entry of the judged test,
# whatever the commit. own_difference asks in a repository of its own, with --git-dir,
# and still finds it.
unfound() {
    export UNFOUND_NAME="$T"
    # shellcheck disable=SC2329  # called by the script under test
    git() {
        case "$*" in
            *--git-dir=*) ;;
            *"ls-tree "*"$UNFOUND_NAME") return 0 ;;
        esac
        command git "$@"
    }
    export -f git
    "$@"
    unset -f git
    unset UNFOUND_NAME
}

case_of unfound_behind
on_main "a check" add_check "$T"
settled ours
main_at "$BASE"
unfound at_both sent_back "unfound_behind: a name found at no commit isn't a test left alone" "$BY_CONFLICT"

case_of unfound_has_head
on_main "a check" add_check "$T"
settled ours
main_at HEAD
unfound at_both sent_back "unfound_has_head: a name found at no commit isn't a test left alone" "$BY_CONFLICT"
main_at "$BASE"

# A test only the branch has is missing both at the merge base and in what was merged,
# and that is left alone. A test that was only added is held for no panel, so this is
# asked of the function itself, with default-merge.sh, which panel-scope.sh loads for it.
# left_alone <want> <judged> <merged> <test> <name>: late_left_alone's exit.
left_alone() {
    local rc=0
    # shellcheck source=panel-scope-late.sh
    (. "$HERE/../../../scripts/lib/default-merge.sh" && . "$HERE/panel-scope-late.sh" && late_left_alone "$2" "$3" "$4") || rc=$?
    if [ "$rc" = "$1" ]; then ok "$5"; else bad "$5" "exit $rc"; fi
}
case_of only_the_branchs
cp "$U" tests/added_test.sh
git add -- tests/added_test.sh && git commit -q -m "test: one more"
on_main "a page" cp greet.sh page.md
left_alone 0 HEAD main tests/added_test.sh "only_the_branchs: a test only the branch has is left alone"
left_alone 1 HEAD main tests/no_such_test.sh "only_the_branchs: a name none of the commits has isn't"
main_at "$BASE"

# A name stored decomposed, an e and an accent. On macOS git composes the names it is
# given unless told not to, and the composed one isn't stored. A stand-in does elsewhere
# what git does there, to every argument.
ACCENT=$(printf 'tests/e\314\201_test.sh')
composing() {
    # shellcheck disable=SC2329  # called by the script under test
    git() {
        local a args=()
        case " $* " in
            *" core.precomposeunicode=false "*) command git "$@"; return ;;
        esac
        for a in "$@"; do args+=("${a//$DECOMPOSED/$COMPOSED}"); done
        command git "${args[@]}"
    }
    export -f git
    DECOMPOSED=$(printf 'e\314\201') COMPOSED=$(printf '\303\251')
    export DECOMPOSED COMPOSED
    "$@"
    unset -f git
    unset DECOMPOSED COMPOSED
}
# accented: a test of that name on main and on the branch, which the panels judged with
# a line of it changed by the branch.
accented() {
    on_main "an accent" cp "$U" "$ACCENT"
    merged
    reword "$ACCENT"
    commit_all "test: another wording"
    rejudged "$T"
    rejudged "$ACCENT"
    MAIN_ACCENT=$(git rev-parse main)
    printf '%s\n' "$MAIN_ACCENT" > "$STORE/$S/impl_base"
}
if [ "$(uname -s)" != Darwin ]; then
    case_of decomposed_dropped
    accented
    on_main "a line" comment "$ACCENT"
    merged -s ours
    main_at "$MAIN_ACCENT"
    composing at_both sent_back "decomposed_dropped: main's line is dropped and this clone's main is behind" "$BY_DIFFERENCE"
    main_at HEAD
    composing at_both sent_back "decomposed_dropped: and main has the head already" "$BY_DIFFERENCE"
    main_at "$BASE"

    case_of decomposed_left_alone
    accented
    on_main "a page" cp greet.sh page.md
    merged
    main_at "$MAIN_ACCENT"
    composing at_both counts "decomposed_left_alone: what was merged leaves the judged test alone"
    main_at "$BASE"

    case_of decomposed_edit
    accented
    comment "$ACCENT"
    commit_all "test: a line"
    main_at "$MAIN_ACCENT"
    at_pass_counting
    composing is_open "decomposed_edit: a late edit" "$ACCENT"
    composing plan_read
    in_packet "decomposed_edit: the packet shows it" "+# main says so"
    main_at "$BASE"
fi

# The function itself, which on macOS is asked with macOS's own git. The name is stored
# through the index, and no work tree holds it, since macOS would list it composed.
case_of decomposed_asked
# stored <parent> <file>: a commit on the parent with the test's text from <file>.
stored() {
    local tree blob
    blob=$(git hash-object -w "$2") && GIT_INDEX_FILE="$W/index" git read-tree "$1" \
        && GIT_INDEX_FILE="$W/index" git -c core.precomposeunicode=false update-index --add --cacheinfo "100644,$blob,$ACCENT" \
        && tree=$(GIT_INDEX_FILE="$W/index" git write-tree) && git commit-tree -m "$2" -p "$1" "$tree"
}
ROOT=$(stored "$JUDGED" "$U") && OURS=$(stored "$ROOT" "$T") && THEIRS=$(stored "$ROOT" "$P") \
    && SAME=$(git commit-tree -m same -p "$ROOT" "$ROOT^{tree}") || fixture_bad "the commits" "$S"
AS_MACOS=composing
if [ "$(uname -s)" = Darwin ]; then
    AS_MACOS=""
    git config core.precomposeunicode true
else
    echo "SKIP: decomposed_asked: with macOS's own git: only git on macOS composes the names it is given, and this is $(uname -s), so a stand-in does it"
fi
$AS_MACOS left_alone 1 "$OURS" "$THEIRS" "$ACCENT" "decomposed_asked: a name stored decomposed that the merged commit changed isn't left alone"
$AS_MACOS left_alone 0 "$OURS" "$SAME" "$ACCENT" "decomposed_asked: and one it didn't change is"

! grep -n '<<<' "$HERE/panel-scope-late.sh" \
    && ok "panel-scope-late.sh reads nothing through a here-string, which bash 3.2 keeps in a file" \
    || bad "panel-scope-late.sh reads through a here-string"

echo
echo "late-test-edit-undone: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
