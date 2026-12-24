#!/usr/bin/env bash
#
# loopback-resume_test.sh - a second review round must not re-run the first
# round's loop-back
#
# When /review-plan returns a loop-back verdict, its loopback key
# (work/review_loopback.md) stays in the plan session after the loop-back has
# run, so Phases 3 and 4 can read its correction hints; only the next verdict
# replaces it. A resume check that routes on that key existing, alone, sends
# a run that comes back for its second review round straight into the first
# round's loop-back again, instead of reviewing the rebuilt plan.
#
# The rule each resume check must state instead compares two numbers: R, the
# loopback key's `round`, and N, `review_rounds` in work/analysis.md (0 when
# absent). R == N + 1 means the loop-back is pending and runs; R <= N means it
# already ran and the next review round (N + 1) runs, removing nothing;
# R > N + 1 is an inconsistent state that stops and reports.
#
# This suite reads the prose, not an agent's behaviour (the evals cover that):
#   1. plan Phase 6 Resume Check states the round rule
#   2. review-plan's own Resume Logic states the round rule
#   3. review-plan Phase 6's loopback key lifecycle note states the round rule
#      and no longer decides "already ran" by the manifest
#   4. plan Phase 1 step 1.4 carries review_rounds from the loopback key's
#      round, since a loop-back to Phase 1 removes the old analysis key
#   5. the loop_target 1 note carries the loopback key's round, not
#      "that value plus one"
#   6. plan's Resume Logic sends a pending loop-back (R == N + 1) to Phase 6
#      ahead of the key-by-key rows, so a loop-back interrupted after its
#      removals but before its counter write finishes instead of the target
#      phase rebuilding the plan under it
#   7. review-plan Phase 6's opening says the loop-back sets the counter to
#      the verdict's round, not that it increments it
#   8. for every loop target, the loop-back removes no key that the target
#      phase reads and doesn't write, and /plan's Resume Logic then enters
#      that phase
#   9. for every loop target, the target phase's file names the loopback key,
#      where the finding that sent the plan back is
#  10. every sentence in plan's Phase 7 that removes work/review.md removes it
#      last: a resume after any removal but the last enters Phase 7, where the
#      check that the keys agree finishes the rest, and after the last it enters
#      the phase the sentence says to go back to, if it names one. And no
#      loop-back removes work/added_work.md
#  11. an edge settled at a Phase 7 stop without missing work survives a
#      loop-back to Phase 3 and one to Phase 1: it gets a row in
#      work/added_work.md before the outline changes, the loop-back keeps that
#      key, the rebuild passes through Phase 3, and Phase 3 reads the key and
#      the row's mark. The row doesn't count as a round of missing work
#  12. with the issues already filed, Phase 7 corrects outlines that differ from
#      the graph and says so when the filed issues agree with the graph. When
#      they don't, it changes nothing, stops and asks, and carries the answer
#      out with the outlines last. The check that the keys agree leads there
#
# Check 8 takes its facts from the skills' text, so it relies on how they are
# written, and fails rather than passes when it can't find one of these:
#   - the loop targets: every "→ loop_target: N" line of
#     review-result-schema.md, each with a "### loop_target: N " section in
#     phase-6-loop-back.md
#   - the keys a loop-back removes: every line inside that section's ``` blocks,
#     one key a line with at most a note in parentheses after it, the note
#     without a ".", "/" or ")" of its own. Any other line, or a ~~~ fence,
#     fails the check. A removal written outside a block isn't seen
#   - the phase files: the "Read: `references/phases/phase-N-...`" lines of
#     plan's SKILL.md
#   - the keys a phase reads: every work/<name>.md or .json its file names,
#     whatever the reason. A key the phase reads only through another file or a
#     script isn't seen, so name each key in the phase file
#   - the keys a phase writes: those the key table in plan's SKILL.md gives to
#     "Phase N" and the phase file itself adds (koto context add, or ingest for
#     the issue bodies). Both are needed, because a phase may also update a key
#     that another phase writes. A row that names a key and one of Phases 1 to 5
#     in any other form fails the check
#   - the phase a resume enters: the "if key work/... exists -> Resume at Phase
#     N" rows of plan's Resume Logic, in order. A row that names a key in any
#     other form fails the check, except the pending loop-back row, which
#     check 6 reads. With no key left, the "else -> Start at Phase N" row
#
# Check 9 sees that the key is named, not what the phase does with it.
#
# Check 10 takes a sentence from its first "remove" to the next full stop with a space
# after it, and the keys in the order the sentence names them. It doesn't see a
# removal written any other way, or what the phase's check compares. For the
# steps under "Adding missing work" it compares the order of the keys that the
# first line of each numbered step names.
#
# Checks 11 and 12 read the wording of Phase 7's two passages, so a reworded
# passage fails them until they are read again. Check 11 tries the example rows
# against the words that count the rounds.
#
# Its limits: it matches line patterns and doesn't understand the text. A
# condition written after "Resume at Phase N", text on a ``` line itself and a
# second section for the same loop target, among others, aren't seen, so read a
# change to these passages as well as running this suite.
#
# Usage (from the repository root, as check-skill.sh runs it):
#   bash skills/review-plan/scripts/loopback-resume_test.sh
#
# Exit codes:
#   0 - all checks passed
#   1 - one or more checks failed
#   2 - the suite could not run (a file it names below is missing; a phase file
#       check 8 looks up and does not find is a failed check instead)

set -u

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P) || exit 2
REPO_ROOT=$(cd "$SCRIPT_DIR/../../.." && pwd -P) || exit 2

PLAN_SKILL="skills/plan/SKILL.md"
PLAN_REVIEW="skills/plan/references/phases/phase-6-review.md"
PLAN_CREATION="skills/plan/references/phases/phase-7-creation.md"
PLAN_ANALYSIS="skills/plan/references/phases/phase-1-analysis.md"
REVIEW_SKILL="skills/review-plan/SKILL.md"
REVIEW_LOOPBACK="skills/review-plan/references/phases/phase-6-loop-back.md"
REVIEW_SCHEMA="skills/review-plan/references/templates/review-result-schema.md"

for f in "$PLAN_SKILL" "$PLAN_REVIEW" "$PLAN_CREATION" "$PLAN_ANALYSIS" "$REVIEW_SKILL" "$REVIEW_LOOPBACK" "$REVIEW_SCHEMA"; do
    if [ ! -f "$REPO_ROOT/$f" ]; then
        echo "ERROR: missing $REPO_ROOT/$f" >&2
        exit 2
    fi
done

PASS_COUNT=0
FAIL_COUNT=0

pass() {
    PASS_COUNT=$((PASS_COUNT + 1))
    echo "PASS: $1"
}

fail() {
    FAIL_COUNT=$((FAIL_COUNT + 1))
    echo "FAIL: $1"
}

# The three conditions, tolerant of spacing. The leading class keeps a word
# ending in R (such as "OR") from counting.
EQ_RE='(^|[^A-Za-z0-9_])R[[:space:]]*==[[:space:]]*N[[:space:]]*\+[[:space:]]*1'
LE_RE='(^|[^A-Za-z0-9_])R[[:space:]]*<=[[:space:]]*N'
GT_RE='(^|[^A-Za-z0-9_])R[[:space:]]*>[[:space:]]*N[[:space:]]*\+[[:space:]]*1'
ANY_RE='(^|[^A-Za-z0-9_])R[[:space:]]*(==|<=|>)'
# A line that routes on the loopback key existing.
ROUTE_RE='review_loopback\.md`?[[:space:]]+exists'
NEXT_ROUND_RE='round[[:space:]]+N[[:space:]]*\+[[:space:]]*1'

# section <file> <start-regex> <end-regex>
# Prints each line from the first start match up to, not including, the next
# end match, as <line number>:<text>. An end match inside a fenced code block
# does not end the section, so a template's own headings stay in it.
section() {
    awk -v start="$2" -v stop="$3" '
        on && !fence && $0 ~ stop { exit }
        !on && $0 ~ start { on = 1; print NR ":" $0; next }
        on { print NR ":" $0 }
        on && /^[ \t]*```/ { fence = !fence }
    ' "$1"
}

# check_conditions <label> <text>
# The three round conditions are stated, each with its outcome.
check_conditions() {
    local label="$1" text="$2" lines
    if lines=$(grep -E "$EQ_RE" <<<"$text"); then
        if grep -qi 'execute' <<<"$lines"; then
            pass "$label states R == N + 1 executes the loop-back"
        else
            fail "$label states R == N + 1 without executing the loop-back: $lines"
        fi
    else
        fail "$label does not state R == N + 1"
    fi
    if grep -qE "$LE_RE" <<<"$text"; then
        if grep -qiE "$NEXT_ROUND_RE" <<<"$text"; then
            pass "$label states R <= N runs round N + 1"
        else
            fail "$label states R <= N but not that round N + 1 runs"
        fi
    else
        fail "$label does not state R <= N"
    fi
    if lines=$(grep -E "$GT_RE" <<<"$text"); then
        if grep -qi 'stop' <<<"$lines"; then
            pass "$label states R > N + 1 stops"
        else
            fail "$label states R > N + 1 without stopping: $lines"
        fi
    else
        fail "$label does not state R > N + 1"
    fi
}

# check_rule <label> <text>
# No line routes on the loopback key existing without a round condition, and
# the three conditions are stated.
check_rule() {
    local label="$1" text="$2" line alone=0
    while IFS= read -r line; do
        if [[ $line =~ $ROUTE_RE ]] && ! [[ $line =~ $ANY_RE ]]; then
            fail "$label routes on the loopback key alone: $line"
            alone=1
        fi
    done <<<"$text"
    if [ "$alone" -eq 0 ]; then
        pass "$label does not route on the loopback key alone"
    fi
    check_conditions "$label" "$text"
}

# require_section <label> <text>: fails when the section was not found.
require_section() {
    if [ -z "$2" ]; then
        fail "$1 not found"
        return 1
    fi
    return 0
}

# --- 1. plan Phase 6 Resume Check -------------------------------------------
label="$PLAN_REVIEW Resume Check"
text=$(section "$REPO_ROOT/$PLAN_REVIEW" '^## Resume Check' '^## ')
if require_section "$label" "$text"; then
    check_rule "$label" "$text"
fi

# --- 2. review-plan Resume Logic --------------------------------------------
label="$REVIEW_SKILL Resume Logic"
text=$(section "$REPO_ROOT/$REVIEW_SKILL" '^## Resume Logic' '^## ')
if require_section "$label" "$text"; then
    check_rule "$label" "$text"
fi

# --- 3. loopback key lifecycle note -----------------------------------------
label="$REVIEW_LOOPBACK lifecycle note"
text=$(section "$REPO_ROOT/$REVIEW_LOOPBACK" 'Loopback key lifecycle' '^---')
if require_section "$label" "$text"; then
    check_conditions "$label" "$text"
    if grep -qiF -e 'manifest key exists' -e 'manifest key is gone' \
        -e 'because the manifest is absent' -e 'whether the manifest still exists' <<<"$text"; then
        fail "phase-6-loop-back.md lifecycle note decides \"already ran\" by the manifest"
    else
        pass "phase-6-loop-back.md lifecycle note does not decide \"already ran\" by the manifest"
    fi
fi

# --- 4. plan Phase 1 step 1.4 carries the counter ---------------------------
label="$PLAN_ANALYSIS step 1.4"
text=$(section "$REPO_ROOT/$PLAN_ANALYSIS" '^### 1.4 Write Artifact' '^## ')
if require_section "$label" "$text"; then
    if grep -qF 'work/review_loopback.md' <<<"$text" && grep -qF 'review_rounds' <<<"$text"; then
        pass "phase-1-analysis.md step 1.4 carries review_rounds across a loop-back"
    else
        fail "phase-1-analysis.md step 1.4 does not carry review_rounds across a loop-back"
    fi
fi

# --- 5. loop_target 1 note --------------------------------------------------
label="$REVIEW_LOOPBACK loop_target 1 note"
text=$(section "$REPO_ROOT/$REVIEW_LOOPBACK" '^### loop_target: 1[^0-9]' '^### ')
if require_section "$label" "$text"; then
    if grep -qi 'plus one' <<<"$text" || ! grep -qF '`round`' <<<"$text"; then
        fail "loop_target 1 note does not carry the loopback key's round"
    else
        pass "loop_target 1 note carries the loopback key's round"
    fi
fi

# --- 6. plan Resume Logic finishes a pending loop-back first ----------------
# The R == N + 1 row has to name Phase 6 and come before the first key row
# that would send the run into a rebuild (work/dependencies.md and below).
label="$PLAN_SKILL Resume Logic"
text=$(section "$REPO_ROOT/$PLAN_SKILL" '^### Resume Logic' '^##+ ')
if require_section "$label" "$text"; then
    pending=$(grep -E "$EQ_RE" <<<"$text" | grep -F 'Phase 6')
    pending=${pending%%$'\n'*}
    rebuild=$(grep -E 'work/dependencies\.md[[:space:]]+exists' <<<"$text")
    rebuild=${rebuild%%$'\n'*}
    if [ -z "$pending" ]; then
        fail "$label has no R == N + 1 row resuming at Phase 6"
    elif [ -z "$rebuild" ]; then
        fail "$label has no work/dependencies.md row to order the pending row against"
    elif [ "${pending%%:*}" -lt "${rebuild%%:*}" ]; then
        pass "$label sends a pending loop-back to Phase 6 before the key rows"
    else
        fail "$label checks the pending loop-back after the key rows: ${pending#*:}"
    fi
fi

# --- 7. review-plan Phase 6 opening sets the counter ------------------------
label="$REVIEW_LOOPBACK opening"
text=$(section "$REPO_ROOT/$REVIEW_LOOPBACK" '^# Phase 6' '^\*\*Steps')
if require_section "$label" "$text"; then
    if grep -qi 'increment' <<<"$text"; then
        fail "$label says the loop-back increments the counter; step 3 sets it to the verdict's round"
    else
        pass "$label does not say the loop-back increments the counter"
    fi
fi

# --- 8. a loop-back leaves its target phase what it reads -------------------

# plan_keys: the work/ keys named on stdin, one per line, every issue body key
# written as work/issue_<id>_body.md.
KEY_RE='work/[A-Za-z0-9_<>-]+\.(md|json)'
plan_keys() {
    grep -oE "$KEY_RE" |
        sed 's#^work/issue_.*_body\.md$#work/issue_<id>_body.md#' | sort -u
}

# has_line <line> <text>: the text has exactly this line.
has_line() {
    grep -qxF -e "$1" <<<"$2"
}

# fenced_lines <file> <section start>: the non-blank lines in the ``` blocks of
# the section, up to the next heading of level 3 or above or line starting with
# ---. A ~~~ fence line is returned too, wherever it is, so that a removal list
# using one fails.
fenced_lines() {
    section "$REPO_ROOT/$1" "$2" '^(##?#? |---)' |
        sed 's/^[0-9]*://' |
        awk '/^[ \t]*```/ { on = !on; next } (on && NF) || /^[ \t]*~~~/'
}

# written_keys <phase> <phase file>: the keys the key table gives the phase and
# the phase file adds.
written_keys() {
    local key
    while IFS= read -r key; do
        if grep -qF "context add plan-<topic> $key" "$2" ||
            { [ "$key" = 'work/issue_<id>_body.md' ] && grep -qF 'ingest plan-<topic> work ' "$2"; }; then
            printf '%s\n' "$key"
        fi
    done <<<"$(sed -n "s/^$1 //p" <<<"$key_table")"
}

# "<phase> <key>" per key that Phases 1 to 5 write, from plan's key table
KEY_ROW_RE='^\| `(work/[^`]+)` \| Phase ([1-5]) \|.*'
key_table=$(sed -nE "s#$KEY_ROW_RE#\\2 \\1#p" "$REPO_ROOT/$PLAN_SKILL")
key_rows_unread=$(awk -F'|' '/^[ \t]*\|/ && $2 ~ /work\// && $3 ~ /[Pp]hase.*[1-5]/' "$REPO_ROOT/$PLAN_SKILL" |
    grep -vE "$KEY_ROW_RE")
# "<phase> <key>" per key row of plan's Resume Logic, in order
RESUME_ROW_RE='^if key (work/[^ ]+) exists +-> Resume at Phase ([0-9]+).*'
resume_lines=$(fenced_lines "$PLAN_SKILL" '^### Resume Logic')
resume_rows=$(sed -nE "s#$RESUME_ROW_RE#\\2 \\1#p" <<<"$resume_lines")
resume_rows_unread=$(grep -F 'work/' <<<"$resume_lines" | grep -vE "$RESUME_ROW_RE" |
    grep -vxF 'if keys work/review_loopback.md and work/analysis.md exist')
start_phase=$(sed -nE 's/^else +-> Start at Phase ([0-9]+).*/\1/p' <<<"$resume_lines")
targets=$(sed -nE 's/.*→ loop_target: *//p' "$REPO_ROOT/$REVIEW_SCHEMA" | sort -u)
sections=$(sed -nE 's/^### loop_target: ([0-9]+) .*/\1/p' "$REPO_ROOT/$REVIEW_LOOPBACK" | sort -u)

[ -n "$key_table" ] || fail "$PLAN_SKILL: no key table rows found"
[ -n "$resume_rows" ] || fail "$PLAN_SKILL: no Resume Logic key rows found"
[ -z "$key_rows_unread" ] || fail "$PLAN_SKILL: a key table row wasn't read: $key_rows_unread"
[ -z "$resume_rows_unread" ] || fail "$PLAN_SKILL: a Resume Logic row wasn't read: $resume_rows_unread"
[ -n "$start_phase" ] || fail "$PLAN_SKILL: no Resume Logic else row found"
[ -n "$targets" ] || fail "$REVIEW_SCHEMA: no loop targets found"
if [ "$targets" != "$sections" ]; then
    fail "loop targets differ: schema [$(tr '\n' ' ' <<<"$targets")], sections in $REVIEW_LOOPBACK [$(tr '\n' ' ' <<<"$sections")]"
fi

for target in $targets; do
    label="loop_target $target"
    phase_file=$(sed -nE "s#.*Read: \`(references/phases/phase-$target-[^\`]+)\`.*#\1#p" "$REPO_ROOT/$PLAN_SKILL")
    if [ -z "$phase_file" ] || [ ! -f "$REPO_ROOT/skills/plan/$phase_file" ]; then
        fail "$label: Phase $target's file not found ($PLAN_SKILL names '$phase_file')"
        continue
    fi
    phase_file="$REPO_ROOT/skills/plan/$phase_file"

    # --- 9. the target phase names the key that holds the finding ---
    if grep -qF 'work/review_loopback.md' "$phase_file"; then
        pass "$label: Phase $target's file names work/review_loopback.md"
    else
        fail "$label: ${phase_file##*/} doesn't mention \`work/review_loopback.md\`, which holds the finding"
    fi

    lines=$(fenced_lines "$REVIEW_LOOPBACK" "^### loop_target: $target ")
    removed=$(plan_keys <<<"$lines")
    unread=$(grep -vE "^$KEY_RE( +\([^/.)]*\))?\$" <<<"$lines")
    named=$(plan_keys <"$phase_file")
    written=$(written_keys "$target" "$phase_file")
    [ -n "$removed" ] || fail "$label: found no keys the loop-back removes"
    [ -z "$unread" ] || fail "$label: a removal line wasn't read: $unread"
    [ -n "$named" ] || fail "$label: found no keys Phase $target reads"
    [ -n "$written" ] || fail "$label: found no keys Phase $target writes"
    if [ -z "$removed" ] || [ -z "$named" ] || [ -z "$written" ]; then
        continue
    fi

    missing=""
    while IFS= read -r key; do
        if has_line "$key" "$named" && ! has_line "$key" "$written"; then
            missing="$missing $key"
        fi
    done <<<"$removed"
    if [ -n "$missing" ]; then
        fail "$label removes what Phase $target reads and doesn't write:$missing"
    else
        pass "$label leaves Phase $target every key it reads and doesn't write"
    fi

    if has_line 'work/added_work.md' "$removed"; then
        fail "$label removes work/added_work.md, the only record of work the source document doesn't name"
    else
        pass "$label keeps work/added_work.md"
    fi

    # The plan under review holds every key in the table. The loop-back takes
    # its list away, and the first row whose key is left decides.
    entered=$start_phase
    while read -r phase key; do
        if grep -qE "^[1-5] $key\$" <<<"$key_table" && ! has_line "$key" "$removed"; then
            entered=$phase
            break
        fi
    done <<<"$resume_rows"
    if [ "$entered" = "$target" ]; then
        pass "$label: a resume enters Phase $target"
    else
        fail "$label: a resume enters Phase $entered, not Phase $target"
    fi
done

# --- 10. Phase 7's removals can be interrupted anywhere ---------------------

# entered_without <removed keys>: the phase a resume enters when every other key
# is there.
entered_without() {
    local phase key
    while read -r phase key; do
        if ! has_line "$key" "$1"; then
            echo "$phase"
            return
        fi
    done <<<"$resume_rows"
    echo "$start_phase"
}

# One line per sentence that removes work/review.md, from its first "remove" on.
removals=$(tr '\n' ' ' <"$REPO_ROOT/$PLAN_CREATION" | tr -s ' ' |
    awk '{ gsub(/\. /, ".\n"); print }' |
    awk 'match($0, /(^|[^A-Za-z])[Rr]emove[ ,]/) {
        s = substr($0, RSTART); sub(/^[^A-Za-z]/, "", s); print s }' |
    grep -F 'work/review.md')
[ -n "$removals" ] || fail "$PLAN_CREATION: no sentence removes work/review.md"
back=0
while IFS= read -r sentence; do
    [ -n "$sentence" ] || continue
    keys=$(grep -oE "$KEY_RE" <<<"$sentence")
    label="$PLAN_CREATION, \"$(cut -c1-60 <<<"$sentence")...\""
    removed=""
    wrong=""
    while IFS= read -r key; do
        removed="$removed$key
"
        entered=$(entered_without "$removed")
        if ! has_line 'work/review.md' "$removed" && [ "$entered" != 7 ]; then
            wrong="$wrong $key"
        fi
    done <<<"$keys"
    if [ -n "$wrong" ] || [ "$(tail -n 1 <<<"$keys")" != 'work/review.md' ]; then
        fail "$label: work/review.md isn't removed last, so an interruption misses Phase 7's check"
    else
        pass "$label: an interruption before the last removal resumes at Phase 7"
    fi
    goes=$(sed -nE 's/.*go back to Phase ([0-9]+).*/\1/p' <<<"$sentence")
    [ -n "$goes" ] || continue
    back=$((back + 1))
    if [ "$entered" = "$goes" ]; then
        pass "$label: then a resume enters Phase $goes"
    else
        fail "$label: then a resume enters Phase $entered, not Phase $goes"
    fi
done <<<"$removals"
[ "$back" -gt 0 ] || fail "$PLAN_CREATION: no sentence that removes work/review.md names the phase to go back to"

# The steps under "Adding missing work" are sentences of their own, so their
# order is read from the numbered lines.
order=$(sed -n '/^\*\*Adding missing work\.\*\*/,/^\*\*When the work/p' "$REPO_ROOT/$PLAN_CREATION" |
    grep -E '^[0-9]+\. ' | grep -oE "$KEY_RE" |
    tr '\n' ' ')
if [ "$order" = 'work/added_work.md work/manifest.json work/dependencies.md work/decomposition.md work/review.md ' ]; then
    pass "$PLAN_CREATION: missing work is recorded, the old keys go, the outline is added, and work/review.md goes last"
else
    fail "$PLAN_CREATION: the steps that add missing work touch the keys in another order: ${order:-none found}"
fi

# --- 11. a settled edge survives a new cut ----------------------------------

# one_line <text>: the text on one line, with single spaces.
one_line() {
    tr '\n' ' ' <<<"$1" | tr -s ' '
}

# has_text <needle> <text>: the text contains the words.
has_text() {
    grep -qF -e "$1" <<<"$2"
}

label="$PLAN_CREATION, a stop without missing work"
settled=$(sed -n '/^- \*\*There is none\*\*:/,/^\*\*Adding missing work/p' "$REPO_ROOT/$PLAN_CREATION")
steps=$(grep -E '^  [0-9]+\. ' <<<"$settled" | grep -oE "$KEY_RE" | sed -n '1,2p' | tr '\n' ' ')
edge_row=$(sed -nE 's/^ *(- Phase 7, edge: .*)/\1/p' <<<"$settled")
if [ "$steps" = 'work/added_work.md work/decomposition.md ' ] && [ -n "$edge_row" ]; then
    pass "$label records the edge in work/added_work.md before the outline"
else
    fail "$label doesn't record a settled edge in work/added_work.md first: steps touch [$steps], row [$edge_row]"
fi

# The limit reads "rows of `Phase 7, round 2` exist". A missing-work row of that
# round has to match those words, and a settled edge's row must not.
limit=$(sed -n '/^\*\*When the work can.t be added\.\*\*/,/^$/p' "$REPO_ROOT/$PLAN_CREATION" |
    grep -oE '`Phase 7, round [0-9]+`' | tr -d '`')
work_row=$(sed -nE 's/^ *(- Phase 7, round )1(: .*)/\12\2/p' "$REPO_ROOT/$PLAN_CREATION")
if [ -z "$limit" ] || ! has_text "$limit" "$work_row"; then
    fail "$label: the limit on rounds of missing work wasn't found: limit [$limit], row [$work_row]"
elif [ -z "$edge_row" ] || has_text 'Phase 7, round' "$edge_row"; then
    fail "$label: the row of a settled edge counts as a round of missing work: [$edge_row]"
else
    pass "$label uses up no round of missing work"
fi

phase3=$(sed -nE 's#.*Read: `(references/phases/phase-3-[^`]+)`.*#\1#p' "$REPO_ROOT/$PLAN_SKILL")
reads=""
if [ -n "$phase3" ] && [ -f "$REPO_ROOT/skills/plan/$phase3" ]; then
    reads=$(one_line "$(sed -n '/^- Key `work\/added_work.md`/,/^$/p' "$REPO_ROOT/skills/plan/$phase3")")
fi
for target in 3 1; do
    label="a settled edge and loop_target $target"
    removed=$(plan_keys <<<"$(fenced_lines "$REVIEW_LOOPBACK" "^### loop_target: $target ")")
    if [ -z "$removed" ]; then
        fail "$label: found no keys the loop-back removes"
    elif ! has_line 'work/decomposition.md' "$removed"; then
        fail "$label: the loop-back keeps the outlines, so Phase 3 doesn't cut again"
    elif has_line 'work/added_work.md' "$removed"; then
        fail "$label: the loop-back removes the edge's row"
    elif ! has_text 'A row marked `edge` gets the edge' "$reads"; then
        fail "$label: Phase 3 doesn't give the new issues the edge of a row marked \`edge\`"
    elif [ -z "$edge_row" ]; then
        fail "$label: no row to survive"
    else
        pass "$label: the row stays, and Phase 3 cuts with it"
    fi
done

# --- 12. issues filed from outlines that differ from the graph --------------
label="$PLAN_CREATION, issues already filed"
filed=$(sed -n '/^\*\*When the issues are already filed\.\*\*/,/^Read `plan_version`/p' "$REPO_ROOT/$PLAN_CREATION")
route=$(one_line "$(sed -n '/^Remove in the order given/,/^$/p' "$REPO_ROOT/$PLAN_CREATION")")
order=$(sed -n '/^- \*\*One of them/,/^  Then go on/p' <<<"$filed" | grep -E '^  [0-9]+\. ')
if has_text 'go to "When the issues are already filed" below' "$route"; then
    pass "$label: the check that the keys agree leads to the passage"
else
    fail "$label: the check that the keys agree doesn't lead to the passage: $route"
fi
if has_text '1. The filed issues' "$order" && has_text '2. Key `work/dependencies.md`' "$order" &&
    has_text '3. The outlines, always last' "$order"; then
    pass "$label: the author's answer reaches the filed issues, then the graph, and the outlines last"
else
    fail "$label: an interruption could leave outline and graph equal and the filed issue wrong: [$order]"
fi
# With two issues, one answered as the graph has it and one not, the second has
# to be edited first: after the other edit alone, both filed issues would agree
# with the graph, and a resume would correct the outline against the answer.
edits=$(one_line "$(sed -n '/^  1\. The filed issues/,/^  2\. /p' <<<"$filed")")
case "$edits" in
    *'First the Downstream Dependencies'*'Then the Dependencies section of every issue whose answer differs from the graph'*'after those'*'of the rest'*)
        pass "$label: the filed issues whose answer differs from the graph are edited before the rest" ;;
    *) fail "$label: with two issues, an interruption could overrule one answer: $edits" ;;
esac
agree=$(one_line "$(sed -n '/^- \*\*Both are true\*\*/,/^- \*\*One of them/p' <<<"$filed" | sed '$d')")
differ=$(one_line "$(sed -n '/^- \*\*One of them/,/^  Then go on/p' <<<"$filed")")
filed=$(one_line "$filed")
if ! has_text 'The graph holds when both of these are true' "$filed" ||
    ! has_text 'It is newer than the outlines' "$filed" || ! has_text 'The filed issues agree with it' "$filed"; then
    fail "$label: the graph isn't held to being newer and to agreeing with the filed issues"
elif has_text 'set the `**Dependencies**` of those outlines to the graph' "$agree" &&
    has_text 'Print a line for each' "$agree" && has_text 'outline corrected from' "$agree" &&
    has_text 'none is filed again' "$agree"; then
    pass "$label and agreeing with the graph: the outlines are corrected, and each correction is named"
else
    fail "$label and agreeing with the graph: the outlines aren't corrected and named: $agree"
fi
if has_text 'change nothing and stop' "$differ" && has_text 'ask the author' "$differ" &&
    has_text 'the blockers its outline, the graph and the filed issue have' "$differ"; then
    pass "$label and differing from the graph: nothing changes, and the stop names the difference"
else
    fail "$label and differing from the graph: no stop that names the difference: $differ"
fi
# A start without a mode flag may be unattended too, when CLAUDE.md says so.
if has_text '**Under `--auto`** nobody is there to answer: end the run with that message, and ask and edit nothing' "$differ" &&
    has_text 'start `/plan` again with `--interactive` and answer' "$differ" &&
    has_text 'correcting the filed issues by hand is enough' "$differ" &&
    has_text '**In an interactive run** ask the author' "$differ"; then
    pass "$label and differing from the graph: an unattended run ends, and says how it goes on"
else
    fail "$label and differing from the graph: an unattended run could wait for an answer: $differ"
fi

echo ""
echo "loopback-resume_test: $PASS_COUNT passed, $FAIL_COUNT failed"
[ "$FAIL_COUNT" -eq 0 ]
