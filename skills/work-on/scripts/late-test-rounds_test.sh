#!/usr/bin/env bash
# late-test-rounds_test.sh -- a late test edit in a run with no panel retry left:
# is there a way back to the panels, what does going back use, and what does
# test-change.sh status answer, plain and with its two flags
# (references/red-first.md, A late edit with no retry left)?
#
# It holds the count of the late rounds in koto's log, each fact that closes the
# way, the exits, the judgment in place before verification, and what `record`
# says of the rounds. late-test-rounds-merge_test.sh holds which merges of the
# default branch use no round.
#
# Usage: bash skills/work-on/scripts/late-test-rounds_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
# shellcheck source=testdata/late-edit-testlib.sh
. "$(dirname "$0")/testdata/late-edit-testlib.sh" || exit 1

# ------------------------------------------------------------- helpers --------

LATE=--late-rounds
BEFORE=--before-verification
USED_UP="late rounds used up, 2 of 2 used"

# asks <name> <exit> <first line> [<flag>]: status, plain or with the flag, exits
# so and its output starts with the words. `none` for the first line is output
# that says nothing of a round to use. What it printed stays in OUT.
asks() {
    OUT=$(bash "$TC" status "$S" ${4:+"$4"} 2>"$W/err")
    RC=$?
    [ "$FIXTURE_BAD" -eq 0 ] || return
    local first=${OUT%%$'\n'*} good=""
    case "$3" in
        none) [[ $OUT == *"late round: "* || $first == "late round"* ]] || good=1 ;;
        *) [[ $first == "$3"* ]] && good=1 ;;
    esac
    if [ "$RC" = "$2" ] && [ -n "$good" ]; then
        ok "$1: exit $2${4:+ with $4}, first line: $3"
    else
        bad "$1: exit $2${4:+ with $4}, first line: $3" "exit $RC: [$OUT] $(cat "$W/err")"
    fi
}
# says <name> <words> and says_not <name> <words>: about the last OUT.
says() { if [[ $OUT == *"$2"* ]]; then ok "$1"; else bad "$1" "[$OUT] lacks [$2] $(cat "$W/err")"; fi; }
says_not() { if [[ $OUT != *"$2"* ]]; then ok "$1"; else bad "$1" "[$OUT] has [$2]"; fi; }

LOG=""
# log_starts: an empty log of the session, opened.
log_starts() {
    LOG="$STORE/$S/koto-$S.state.jsonl"
    jq -nc '{type: "workflow_initialized", payload: {variables: {}}}' > "$LOG"
}
# moved <type> <from> <to>: a move of the run.
moved() { jq -nc --arg t "$1" --arg f "$2" --arg to "$3" '{type: $t, payload: {from: $f, to: $to}}' >> "$LOG"; }
# gate_of <state>: the gate that asks for the due tests there.
gate_of() { case "$1" in verification_ready) echo tests_due ;; *) echo tests_counted ;; esac; }
# gate_said <state> <stdout> [<gate>]: the gate ran there and printed that.
gate_said() {
    jq -nc --arg s "$1" --arg o "$2" --arg g "${3:-$(gate_of "$1")}" '
        {type: "gate_evaluated", payload: {state: $s, gate: $g, outcome: "failed",
            output: {error: "", exit_code: 1}, stdout: $o}}' >> "$LOG"
}
# answered <state> <field> <value>: evidence submitted there.
answered() {
    jq -nc --arg s "$1" --arg f "$2" --arg v "$3" \
        '{type: "evidence_submitted", payload: {state: $s, fields: {($f): $v}}}' >> "$LOG"
}
# lap <state> <stdout>: one visit whose check printed that, and back to implementation.
lap() { moved transitioned elsewhere "$1"; gate_said "$1" "$2"; moved transitioned "$1" implementation; }
# counted <n>: a check's output when one of the two rounds is about to be used.
HELD_T=$(printf '\nheld: %s due for scrutiny\nheld: %s due for qa' "$T" "$T")
counted() { printf 'late round: counts, %s of 2 used, at %s%s\n' "$1" "$JUDGED" "$HELD_T"; }
# both_used: two laps that count.
both_used() { lap pass_counting "$(counted 0)"; lap pass_counting "$(counted 1)"; }
# now_at <state>: the run stands there, with what its head rests on.
now_at() {
    moved transitioned elsewhere "$1"
    case "$1" in
        pass_counting) verified "$S" ;;
        ci_pass_counting)
            git rev-parse HEAD > "$GH_ANSWERS/head"
            echo '[{"name":"test","bucket":"pass"}]' > "$GH_ANSWERS/checks"
            echo OPEN > "$GH_ANSWERS/state" ;;
    esac
}
# ship: a change to what ships, so no single reader may judge in place.
ship() { echo '# a comment' >> greet.sh; commit_all "fix: a shipping file"; }
retry_left() { rm -f "$STORE/$S/panel_retries"; }
no_retry_left() { printf 'scrutiny 3\nscrutiny 2\nscrutiny 1\n' > "$STORE/$S/panel_retries"; }
# ledger <jq program> [<arg>...]: the panels' record, edited.
ledger() {
    local p=$1
    shift
    jq "$@" "$p" "$STORE/$S/verdict_ledger.json" > "$W/l" && cp "$W/l" "$STORE/$S/verdict_ledger.json" \
        || fixture_bad "the ledger is edited" "$p"
}
# observed: both halves of an observation pair no panel has judged.
observed() {
    printf '{"observations": {"before": {"digest": "aaaa1111", "text": "x"}, "after": {"digest": "bbbb2222", "text": "y"}}}' \
        > "$STORE/$S/red_first.json"
}

# ------------------------------------------------------------- the count ------

case_of count
late_edit
ship
log_starts
now_at pass_counting
asks "no round used" 1 "late round: counts, 0 of 2 used"
says "the way back is named" "counting_status: panels_due"
says "and the answers of an older template" "\`declined\` at pass_counting, \`test_gap\` at ci_pass_counting"
says "and what it costs" "uses one of the run's two late rounds"
says_not "a budget line that isn't true any more is gone" "no further panel round can clear"
asks "no round used" 4 "late round: counts, 0 of 2 used" "$LATE"
says "the head it was asked at is on the line" "0 of 2 used, at $(git rev-parse HEAD)"
log_starts
lap pass_counting "$(counted 0)"
now_at pass_counting
asks "one round used" 4 "late round: counts, 1 of 2 used" "$LATE"
log_starts
both_used
now_at pass_counting
asks "the third is refused" 3 none "$LATE"
says "and says why" "both late rounds are used"
says "the budget line stays where it is true" "no further panel round can clear these items"
asks "the third is refused" 3 none
printf '%s\n' "$OUT" | grep -e '^held: late rounds' -e '^held:   ' > "$W/lines"
cat > "$W/want" <<EOF_WANT
held: late rounds: 2 of 2 used
held:   counted, from pass_counting at $JUDGED: $T
held:   counted, from pass_counting at $JUDGED: $T
EOF_WANT
if cmp -s "$W/want" "$W/lines"; then ok "the held lines name the rounds and the test of each"; else bad "the held lines name the rounds" "$(cat "$W/lines")"; fi

# Only what the checks printed counts, whatever the answer was.
log_starts
lap verification_ready "$(counted 0)"
now_at pass_counting
asks "a round from verification_ready counts" 4 "late round: counts, 1 of 2 used" "$LATE"
log_starts
lap ci_pass_counting "$(counted 0)"
now_at pass_counting
asks "one from ci_pass_counting counts" 4 "late round: counts, 1 of 2 used" "$LATE"
log_starts
moved transitioned elsewhere pr_precheck
gate_said pr_precheck "$(counted 0)" tests_counted
moved transitioned pr_precheck implementation
now_at pass_counting
asks "one from another state doesn't" 4 "late round: counts, 0 of 2 used" "$LATE"
log_starts
moved transitioned elsewhere pass_counting
gate_said pass_counting "$(counted 0)" another_gate
moved transitioned pass_counting implementation
now_at pass_counting
asks "another gate's words don't" 4 "late round: counts, 0 of 2 used" "$LATE"
log_starts
moved transitioned elsewhere pass_counting
gate_said pass_counting "$(counted 0)"
gate_said pass_counting "counted: the panels judged every edited test"
moved transitioned pass_counting implementation
now_at pass_counting
asks "the last answer of a visit is the one that says" 4 "late round: counts, 0 of 2 used" "$LATE"
log_starts
moved transitioned elsewhere pass_counting
gate_said pass_counting "$(counted 0)"
moved transitioned pass_counting pr_precheck
now_at pass_counting
asks "going on instead of back uses none" 4 "late round: counts, 0 of 2 used" "$LATE"
log_starts
moved transitioned elsewhere pass_counting
gate_said pass_counting "$(counted 0)"
moved transitioned pass_counting pr_precheck
moved transitioned pr_precheck pass_counting
moved transitioned pass_counting implementation
now_at pass_counting
asks "what an earlier visit printed isn't this one's" 4 "late round: counts, 0 of 2 used" "$LATE"
log_starts
both_used
moved rewound implementation scrutiny
moved directed_transition scrutiny verification
now_at pass_counting
asks "a rewind and a directed move hide no round" 3 none "$LATE"
log_starts
both_used
moved rewound implementation pass_counting
gate_said pass_counting "counted: nothing"
moved rewound pass_counting analysis
now_at pass_counting
asks "nor does a rewind to a counting state" 3 none "$LATE"
# However the run got back to implementation, the panels are reached again.
for how in directed_transition rewound; do
    for from in verification_ready pass_counting ci_pass_counting; do
        log_starts
        moved transitioned elsewhere "$from"
        gate_said "$from" "$(counted 0)"
        moved "$how" "$from" implementation
        now_at pass_counting
        asks "a $how from $from to implementation counts" 4 "late round: counts, 1 of 2 used" "$LATE"
        log_starts
        moved transitioned elsewhere "$from"
        gate_said "$from" "$(counted 0)"
        moved "$how" "$from" analysis
        now_at pass_counting
        asks "a $how from $from to another state doesn't" 4 "late round: counts, 0 of 2 used" "$LATE"
    done
done

# The other two lines about rounds never pass for one.
for words in "$USED_UP" "late rounds: 1 of 2 used" "late rounds: not known, koto's log could not be read"; do
    log_starts
    lap verification_ready "$words"
    now_at pass_counting
    asks "a check that printed [$words] used no round" 4 "late round: counts, 0 of 2 used" "$LATE"
done

# --------------------------------------------------- a log that can't be read ---

# broken <name>: whatever is asked, the way stays shut, no number is claimed, and
# the run doesn't end over it: the next status reads again.
broken() {
    local flag
    for flag in "$LATE" "" "$BEFORE"; do
        asks "$1" 2 none "$flag"
        says "$1${flag:+, $flag}: it says so" "held: late rounds: not known, koto's log could not be read"
        says "$1${flag:+, $flag}: and that it is read again" "held: not decided: koto's log could not be read, so the run stays here; the next status will read again"
        says_not "$1${flag:+, $flag}: it claims no number" "of 2 used"
        says_not "$1${flag:+, $flag}: it names no way to the panels" "panels_due"
        says_not "$1${flag:+, $flag}: nor any other answer" "submit"
        says_not "$1${flag:+, $flag}: it doesn't call the budget the end" "no further panel round can clear"
    done
}
case_of log
late_edit
ship
log_starts
lap pass_counting "$(counted 0)"
now_at pass_counting
cp "$LOG" "$W/log"
{ cat "$W/log"; printf '{"type": "transitioned", "payl'; } > "$LOG"
broken "a half-written log"
{ head -n 1 "$W/log"; echo 'not an event'; tail -n +2 "$W/log"; } > "$LOG"
broken "a log with a line that isn't JSON"
{ cat "$W/log"; echo '"a string"'; } > "$LOG"
broken "a log with a line that isn't an event"
tail -n +2 "$W/log" > "$LOG"
broken "a log without its start"
: > "$LOG"
broken "an empty log"
rm "$LOG"
broken "no log"
cp "$W/log" "$LOG"
asks "the log back" 4 "late round: counts, 1 of 2 used" "$LATE"

# One judgment in place needs no count, so it stays on offer where the log still
# tells what that judgment rests on: here one event can't be counted, and the rest
# is whole. A half-written log tells neither.
case_of log_reader
late_edit
log_starts
now_at pass_counting
cp "$LOG" "$W/log"
printf '{"half' >> "$LOG"
broken "a half-written log, a reader not asked yet"
{ cat "$W/log"; echo '{"type":"gate_evaluated","payload":"not an object"}'; } > "$LOG"
for ask in "5 $LATE" "1 " "5 $BEFORE"; do
    asks "a log that can't be read, a reader open" "${ask%% *}" none "${ask#* }"
    says "a reader open${ask#* }: the commands are there" "--late-plan $S "
    says "a reader open${ask#* }: the log is named" "late rounds: not known, koto's log could not be read"
    says_not "a reader open${ask#* }: no number" "of 2 used"
done

# ------------------------------------------------------- what closes the way ---

# closed <name> <words>: no way, no reader, and the words say why.
closed() {
    asks "$1" 3 none "$LATE"
    says "$1: it says why" "$2"
    says_not "$1: no way is named" "panels_due"
    asks "$1" 3 none
}
# finding <rule> <path>: an open blocking finding of review.
finding() {
    ledger '.findings["0123456789abcdef"] = {id: "0123456789abcdef", panel: "review", severity: "blocking", round: 1,
        raiser: {kind: "reviewer", name: "architect"}, summary: "too narrow", rule_id: $r, location: {kind: "file", path: $t},
        records: [{kind: "raised", commit: $c}]}' --arg r "$1" --arg t "$2" --arg c "$JUDGED"
}

case_of open_finding
late_edit
log_starts
now_at pass_counting
finding review/test-edit-weakens "$T"
closed "an open weakens finding" "no way back to the panels: $T is held under an open weakens finding of review"
asks "an open weakens finding" 3 none "$BEFORE"
finding review/observation-not-shown docs/x.md
no_retry_left
closed "an open not-shown finding" "no way back to the panels: the observation pair is held under an open not-shown finding of review"

# Any open blocking finding closes it, whatever it is about and whichever panel
# raised it. A closed one doesn't, nor does one that blocks nothing.
case_of other_finding
late_edit
log_starts
now_at pass_counting
finding review/other docs/x.md
asks "an open finding on another file, a reader still open" 5 none "$LATE"
says "the finding is named" "no way back to the panels: finding [0123456789abcdef] of review on docs/x.md is open"
ship
now_at pass_counting
closed "an open finding on another file" "no way back to the panels: finding [0123456789abcdef] of review on docs/x.md is open"
asks "an open finding on another file" 3 none "$BEFORE"
ledger '.findings["0123456789abcdef"] |= (.panel = "scrutiny" | del(.rule_id, .location))'
closed "an open finding of another panel with no place" "no way back to the panels: finding [0123456789abcdef] of scrutiny is open"
ledger '.findings["0123456789abcdef"].severity = "advisory"'
asks "a finding that doesn't block" 4 "late round: counts, 0 of 2 used" "$LATE"
finding review/other docs/x.md
ledger '.findings["0123456789abcdef"].records += [{kind: "reverified", commit: $c,
    writer: {kind: "reviewer", name: "architect", run: "review-r1-architect"}}]' --arg c "$JUDGED"
asks "a closed finding on another file" 4 "late round: counts, 0 of 2 used" "$LATE"
ledger '.findings["fedcba9876543210"] = (.findings["0123456789abcdef"] | .id = "fedcba9876543210" | .records |= .[:1] | .location.path = "docs/y.md")'
closed "an open finding beside a closed one" "finding [fedcba9876543210] of review on docs/y.md is open"

# Repaired and judged again, the same finding closes nothing.
case_of repaired
late_edit
log_starts
now_at pass_counting
finding review/test-edit-weakens "$T"
ledger '.findings["0123456789abcdef"].records += [{kind: "reverified", commit: $c,
    writer: {kind: "reviewer", name: "architect", run: "review-r1-architect"}}]' --arg c "$JUDGED"
asks "a finding repaired and judged again" 4 "late round: counts, 0 of 2 used" "$LATE"
says_not "the finding is closed" "an open finding"

case_of reader_weakens
late_edit
log_starts
now_at pass_counting
judged_as weakens
closed "a reader said weakens" "no way back to the panels: $T was already read in this run as weakens"
printf '# reworked\n' >> "$T"
commit_all "test: reworked"
now_at pass_counting
closed "a reader said weakens, and the test was reworked" "no way back to the panels: $T was already read in this run as weakens"

# `cant_tell` is no verdict on the test, so the panels may still judge it, in a
# round that counts. No second reader is asked, whatever is edited since, and with
# both rounds used the run ends naming the test and what the reader said.
# no_second_reader <name>: --late-plan is refused, and the stored plan stays.
no_second_reader() {
    local before
    before=$(cksum < "$STORE/$S/late_edit_scope.json")
    if ! "$PS" --late-plan "$S" "$W/second" > "$W/out" 2>&1 \
        && [ "$before" = "$(cksum < "$STORE/$S/late_edit_scope.json")" ] \
        && grep -Fq "closed: $T was already read in this run as cant_tell" "$W/out"; then
        ok "$1: no second reader"
    else
        bad "$1: no second reader" "$(cat "$W/out")"
    fi
}
# Each lap leaves the test unjudged, the worst a lap can do.
for edited in "" ", edited since"; do
    case_of "reader_cant_tell${edited:+_edited}"
    late_edit
    log_starts
    now_at pass_counting
    judged_as cant_tell
    for n in 0 1; do
        name="a reader couldn't tell$edited, $n rounds used"
        asks "$name" 1 "late round: counts, $n of 2 used"
        asks "$name" 4 "late round: counts, $n of 2 used" "$LATE"
        says "$name: the way is named" "counting_status: panels_due"
        no_second_reader "$name"
        lap pass_counting "$OUT"
        if [ -n "$edited" ]; then
            printf '# reworked %s\n' "$n" >> "$T"
            commit_all "test: reworked $n"
        fi
        now_at pass_counting
    done
    name="a reader couldn't tell$edited, both rounds used"
    no_second_reader "$name"
    for flag in "$LATE" "" "$BEFORE"; do
        asks "$name" 3 none "$flag"
        says "$name${flag:+, $flag}: the test and the answer" "held: can't be judged in place: $T was already read in this run as cant_tell: the reader couldn't tell"
        says "$name${flag:+, $flag}: and the rounds" "no way back to the panels: both late rounds are used"
    done
done

# A test with both answers has a verdict, whichever came first.
for order in "weakens cant_tell" "cant_tell weakens"; do
    case_of "both_answers_${order%% *}_first"
    late_edit
    log_starts
    now_at pass_counting
    judged_as "${order%% *}"
    ledger '.late_edits += [.late_edits[0] | .run = "late-r2" | .items[0].judgment = $j]' --arg j "${order#* }"
    fixture_eq "the record has both answers" "$order" "$(jq -r '[.late_edits[].items[0].judgment] | join(" ")' "$STORE/$S/verdict_ledger.json")"
    closed "a reader said $order" "no way back to the panels: $T was already read in this run as weakens"
done

# The light panel judges no more once the run's level was raised (shirabe#3068).
case_of light
late_edit
ship
log_starts
now_at pass_counting
ledger '.seats = {"light/reviewer": (.seats | to_entries[0].value)} | .judgments = {} | .history = []'
printf '%s\n' '{"event":"from_facts","to":"light"}' > "$STORE/$S/review_level.jsonl"
asks "due for light, at the light level" 4 "late round: counts, 0 of 2 used" "$LATE"
printf '%s\n' '{"event":"raise","from":"light","to":"standard"}' >> "$STORE/$S/review_level.jsonl"
closed "due for light, the level raised" "due for the light panel, and the run's review level is standard"
# The level is what --late-way reads there. While it can't, nothing is decided.
export SHIM_FAIL_KEY=review_level.jsonl
for flag in "$LATE" "" "$BEFORE"; do
    asks "the level can't be read" 2 none "$flag"
    says "the level can't be read${flag:+, $flag}: it says so" "the run's review level could not be read"
    says "the level can't be read${flag:+, $flag}: and that it is read again" "held: not decided: whether the run may go back to the panels could not be told, so the run stays here; the next status will read again"
done
unset SHIM_FAIL_KEY

# With a retry left nothing above closes the way: the run goes back as it always
# could, whatever a reader said, whatever is open and whether or not koto's log can
# be read.
# goes_back <name>: so it is, at both states that ask with a flag.
goes_back() {
    local at
    for at in "verification_ready $BEFORE" "pass_counting $LATE"; do
        cp "$LOG" "$W/log"
        now_at "${at%% *}"
        [ -z "${BREAK_LOG:-}" ] || printf '{"half' >> "$LOG"
        asks "a retry left, $1, at ${at%% *}" 4 none "${at#* }"
        says "a retry left, $1, at ${at%% *}: the way is named" ": panels_due"
        says_not "a retry left, $1, at ${at%% *}: nothing is said to close it" "no way back"
        says_not "a retry left, $1, at ${at%% *}: no late round is spoken of as used" "late rounds:"
        asks "a retry left, $1, at ${at%% *}" 1 none
        cp "$W/log" "$LOG"
    done
}
for j in weakens cant_tell; do
    case_of "retry_reader_$j"
    late_edit
    log_starts
    now_at pass_counting
    judged_as "$j"
    retry_left
    goes_back "a reader said $j"
done
case_of retry_log
late_edit
log_starts
retry_left
BREAK_LOG=1 goes_back "koto's log unreadable"
rm "$LOG"
asks "a retry left, no log" 4 none "$LATE"
asks "a retry left, no log" 4 none "$BEFORE"
case_of retry_finding
late_edit
log_starts
retry_left
finding review/other docs/x.md
goes_back "an open finding on another file"
finding review/test-edit-weakens "$T"
goes_back "an open weakens finding on the due test"
case_of retry_light
late_edit
log_starts
retry_left
ledger '.seats = {"light/reviewer": (.seats | to_entries[0].value)} | .judgments = {} | .history = []'
printf '%s\n' '{"event":"raise","from":"light","to":"standard"}' > "$STORE/$S/review_level.jsonl"
goes_back "due for light, the level raised"
case_of retry_rounds
late_edit
log_starts
both_used
retry_left
goes_back "both late rounds used"

# Held by a finding alone, with nothing due, there is nothing to go back for.
case_of retry_not_due
log_starts
now_at pass_counting
retry_left
finding review/test-edit-weakens "$T"
asks "a retry left, an open weakens and nothing due" 1 none "$LATE"
says_not "a retry left, an open weakens and nothing due: no way is named" "panels_due"
asks "a retry left, an open weakens and nothing due" 0 none "$BEFORE"

# A merged pull request is the one thing that closes it with a retry left.
case_of retry_merged
late_edit
log_starts
retry_left
now_at ci_pass_counting
asks "a retry left, an open pull request" 4 none "$LATE"
rm "$GH_ANSWERS/state"
asks "a retry left, a pull request that can't be read" 4 none "$LATE"
says_not "a retry left, a pull request that can't be read: it isn't undecided" "not decided"
echo MERGED > "$GH_ANSWERS/state"
asks "a retry left, a merged pull request, a reader open" 5 none "$LATE"
says "a retry left, a merged pull request: it says why" "no way back to the panels: the pull request is merged"
ship
now_at ci_pass_counting
echo MERGED > "$GH_ANSWERS/state"
asks "a retry left, a merged pull request, no reader" 1 none "$LATE"
says_not "a retry left, a merged pull request: no way is named" "panels_due"

# The pull request is asked about only where it may be merged, and only when the
# way is open otherwise.
case_of merged_pr
late_edit
ship
log_starts
now_at ci_pass_counting
asks "an open pull request" 4 "late round: counts, 0 of 2 used" "$LATE"
echo MERGED > "$GH_ANSWERS/state"
closed "a merged pull request" "the pull request is merged"
rm "$GH_ANSWERS/state"
asks "a pull request that can't be read" 2 none "$LATE"
says "it says so" "held: not decided: the pull request could not be read"
asks "a pull request that can't be read" 2 none
echo OPEN > "$GH_ANSWERS/state"
asks "and read the next time" 1 "late round: counts, 0 of 2 used"
echo MERGED > "$GH_ANSWERS/state"
log_starts
now_at pass_counting
: > "$GH_ANSWERS/calls"
asks "at pass_counting nobody asks" 4 "late round: counts, 0 of 2 used" "$LATE"
fixture_eq "no call to GitHub" "" "$(cat "$GH_ANSWERS/calls")"
log_starts
both_used
now_at ci_pass_counting
: > "$GH_ANSWERS/calls"
asks "with both rounds used nobody asks" 3 none "$LATE"
fixture_eq "no question about the state" "" "$(grep -e '--json state' "$GH_ANSWERS/calls")"

# What doesn't close it.
case_of still_open
late_edit
ship
{ echo ': "a table of names'; seq 1 201 | sed 's/^/name /'; echo '"'; } >> "$T"
echo 'exit 0' >> "$T"
commit_all "test: a long table, and an early end"
log_starts
now_at pass_counting
asks "product code, an edit over the limit and a test switched off" 4 "late round: counts, 0 of 2 used" "$LATE"
says "what one reader can't settle is still said" "can't be judged in place: "

# ------------------------------------------------------ no panel has judged ----

case_of no_panel
rm "$STORE/$S/verdict_ledger.json"
late_edit
log_starts
now_at pass_counting
asks "no panel, the budget spent" 3 none "$LATE"
says "it says that no panel judged the test" "held: $T due: no panel has judged it"
asks "no panel, the budget spent" 3 none
asks "no panel, the budget spent" 3 none "$BEFORE"
retry_left
asks "no panel, a retry left: one lap back" 4 none "$LATE"
says "it says that no panel judged the test" "held: $T due: no panel has judged it"
asks "no panel, a retry left: one lap back" 4 none "$BEFORE"
asks "no panel, a retry left: one lap back" 1 none
# went_back <name> <state> <field> <value>: that answer, and the lap, end it.
went_back() {
    log_starts
    moved transitioned elsewhere "$2"
    gate_said "$2" "held: $T due: no panel has judged it"
    answered "$2" "$3" "$4"
    moved transitioned "$2" implementation
    now_at pass_counting
    asks "$1" 3 none "$LATE"
    says "$1: it says so" "no panel reached: the run already went back once"
    asks "$1" 3 none
    asks "$1" 3 none "$BEFORE"
}
went_back "no panel, back once as declined" pass_counting counting_status declined
went_back "no panel, back once as panels_due" pass_counting counting_status panels_due
went_back "no panel, back once from ci as panels_due" ci_pass_counting counting_status panels_due
went_back "no panel, back once from ci as test_gap" ci_pass_counting counting_status test_gap
went_back "no panel, back once from verification_ready" verification_ready verification_go panels_due
log_starts
moved transitioned elsewhere ci_pass_counting
gate_said ci_pass_counting "counted: nothing"
answered ci_pass_counting counting_status test_gap
moved transitioned ci_pass_counting implementation
now_at pass_counting
asks "a lap for a gap in the tests isn't one for the panels" 4 none "$LATE"

# --------------------------------------------- the flags, and the plain call ---

case_of flags
log_starts
now_at pass_counting
asks "nothing held" 0 none
rm -f "$STORE/$S/counted_head"
asks "nothing held" 0 none "$LATE"
fixture_eq "a pass keeps the head it counted at" "$(git rev-parse HEAD)" "$(cat "$STORE/$S/counted_head")"
echo '# dirty' >> greet.sh
asks "uncommitted changes alone" 1 none "$LATE"
git checkout -q -- greet.sh
late_edit
echo '# dirty' >> greet.sh
asks "uncommitted changes beside a due test" 1 "late round: counts, 0 of 2 used" "$LATE"
says "uncommitted changes beside a due test: they come first" "commit or undo the uncommitted changes first, then tick"
says_not "uncommitted changes beside a due test: no answer yet" "submit"
retry_left
asks "uncommitted changes beside a due test, a retry left" 1 none "$LATE"
says "uncommitted changes, a retry left: they come first" "commit or undo the uncommitted changes first, then tick"
no_retry_left
git checkout -q -- greet.sh
mv "$STORE/$S/test_change_ledger.jsonl" "$W/header"
asks "no header" 1 none "$LATE"
asks "no header" 2 none "$BEFORE"
says "no header: it says so" "held: no header"
mv "$W/header" "$STORE/$S/test_change_ledger.jsonl"
retry_left
asks "a retry left" 4 none "$LATE"
says "a retry left: the way is named" "counting_status: panels_due"
says "a retry left: it uses no late round" "uses no late round"
asks "a retry left" 1 none
says_not "a retry left: the plain call says what it always did" "panels_due"
echo 'not a record line' > "$STORE/$S/panel_retries"
asks "a retry record that can't be read" 2 none "$LATE"
asks "a retry record that can't be read" 2 none "$BEFORE"
for args in "$LATE $BEFORE" "--other" "$LATE more"; do
    # shellcheck disable=SC2086  # one word for each argument
    bash "$TC" status "$S" $args >"$W/out" 2>&1
    fixture_eq "status with [$args] is a usage error" 64 "$?"
done

# The held lines name the answer of the state the run stands at. The plain question
# is asked at two more, and each of them goes back to pass_counting first.
case_of answers
late_edit
ship
for at in "pr_precheck precheck_status: recount" "pr_creation pr_status: shared"; do
    log_starts
    now_at "${at%% *}"
    asks "at ${at%% *}" 1 "late round: counts, 0 of 2 used"
    says "at ${at%% *}: its own answer is named" "submit \`${at#* }\`"
    says "at ${at%% *}: and where that leads" "goes back to pass_counting"
    says_not "at ${at%% *}: no answer it doesn't take" "counting_status"
done
log_starts
now_at elsewhere
asks "at a state that isn't known" 1 "late round: counts, 0 of 2 used"
says "at a state that isn't known: the counting answers" "counting_status: panels_due"

# The way is open, but whether one reader could settle it can't be read.
case_of no_answer_yet
late_edit
log_starts
now_at ci_pass_counting
rm "$GH_ANSWERS/checks"
for flag in "$LATE" ""; do
    asks "the checks can't be read" 2 "late round: counts, 0 of 2 used" "$flag"
    says "the checks can't be read${flag:+, $flag}: it is read again" "the next status will read again"
    says_not "the checks can't be read${flag:+, $flag}: no answer is offered" "submit"
done
echo '[{"name":"test","bucket":"fail"}]' > "$GH_ANSWERS/checks"
asks "an open pull request whose checks failed" 4 "late round: counts, 0 of 2 used" "$LATE"
says "an open pull request whose checks failed: no reader" "not every check of the pull request passed at HEAD"

# ------------------------------------------------------- uncommitted changes ---

# waits <name> <words> [<flag>]: the run stays, no lap is open to it (exit 2), and
# the words say what committing the changes leads to.
waits() {
    asks "$1" 2 none "${3:-}"
    says "$1: what to do" "commit or undo"
    says "$1: what follows" "$2"
    says "$1: what keeps the run going" "puts the test back as it was judged"
    says_not "$1: no answer is offered" "submit"
}
ENDS="once they are committed the run ends, unless"
ENDS_ANYWAY="once they are committed or undone the run ends, unless"
UNDONE="once they are undone, one judgment here can clear this"
case_of uncommitted
late_edit
log_starts
both_used
now_at pass_counting
echo '# dirty' >> greet.sh
for flag in "$LATE" ""; do
    waits "both used, uncommitted changes${flag:+, $flag}" "$ENDS" "$flag"
    says "both used, uncommitted changes${flag:+, $flag}: undoing them" "$UNDONE"
done
cp -R "$STORE/$S" "$W/kept"
commit_all "fix: committed"
asks "and once they are committed" 3 none "$LATE"
git reset -q --hard HEAD~1
asks "and once they are undone" 5 none "$LATE"
echo scratch > scratch.txt
waits "both used, an untracked file" "$ENDS" "$LATE"
rm scratch.txt
git show "$JUDGED:$T" > "$T"
waits "both used, the test put back and not committed" "$ENDS" "$LATE"
commit_all "test: as it was judged"
asks "and once that is committed" 0 none "$LATE"
git reset -q --hard HEAD~1
# The older template's one further lap: uncommitted changes neither add one nor
# end the run.
rm -rf "${STORE:?}/$S" && mv "$W/kept" "$STORE/$S"
lap pass_counting "$USED_UP$HELD_T"
now_at pass_counting
echo '# dirty' >> greet.sh
waits "sent back once since, uncommitted changes" "$ENDS_ANYWAY"
git checkout -q -- greet.sh
asks "sent back once since, undone" 3 none

# No reader could settle it on a clean tree either.
case_of uncommitted_no_reader
late_edit
ship
log_starts
both_used
now_at pass_counting
echo '# dirty' >> greet.sh
for flag in "$LATE" ""; do
    waits "both used, no reader, uncommitted changes${flag:+, $flag}" "$ENDS_ANYWAY" "$flag"
    says_not "both used, no reader${flag:+, $flag}: no judgment is promised" "$UNDONE"
done
now_at pr_precheck
asks "at pr_precheck the recount comes first" 3 none
git checkout -q -- greet.sh
now_at pass_counting
asks "both used, no reader, undone" 3 none "$LATE"

# A way that is shut for good stays shut, clean tree or not.
case_of uncommitted_weakens
late_edit
log_starts
now_at pass_counting
judged_as weakens
echo '# dirty' >> greet.sh
closed "a reader said weakens, uncommitted changes" "$T was already read in this run as weakens"
git checkout -q -- greet.sh

# What a commit leads to depends on what vouches for the head.
case_of uncommitted_hosted
late_edit
log_starts
jq -nc '{type: "workflow_initialized", payload: {variables: {VERIFICATION: "hosted-ci"}}}' > "$LOG"
both_used
moved transitioned elsewhere pass_counting
echo '# dirty' >> "$T"
waits "verification left to hosted CI" "once they are committed the run ends, unless the commit changes tests alone and one judgment can still be made here" "$LATE"
commit_all "test: one more line"
asks "and a commit of tests alone" 5 none "$LATE"
case_of uncommitted_ci
late_edit
log_starts
both_used
now_at ci_pass_counting
echo '# dirty' >> greet.sh
waits "after CI" "every check of the pull request has passed" "$LATE"
commit_all "fix: committed"
asks "and a commit that isn't pushed" 3 none "$LATE"
case_of uncommitted_before
late_edit
log_starts
both_used
now_at verification_ready
echo '# dirty' >> greet.sh
waits "before verification" "one judgment here can clear this only when the commit changes tests alone" "$BEFORE"
git checkout -q -- greet.sh
asks "before verification, undone" 5 none "$BEFORE"

# ------------------------------------------- both ways, and which comes first ---

case_of reader_too
late_edit
log_starts
now_at pass_counting
asks "a round left and a reader could settle it" 4 "late round: counts, 0 of 2 used" "$LATE"
says "the reader's commands are there too" "--late-plan $S "
says "and end with the same question" "test-change.sh\" status $S --late-rounds"
log_starts
both_used
now_at pass_counting
asks "both used and a reader could settle it" 5 none "$LATE"
says "the reader's commands" "--late-plan $S "
says "the rounds are named" "held:   counted, from pass_counting at $JUDGED: $T"
says_not "no way back is named" "panels_due"
cp -R "$STORE/$S" "$W/kept"
judged_as corrects
asks "the reader said corrects" 0 none "$LATE"
rm -rf "${STORE:?}/$S" && cp -R "$W/kept" "$STORE/$S"
for j in weakens cant_tell; do
    judged_as "$j"
    asks "the reader said $j" 3 none "$LATE"
    rm -rf "${STORE:?}/$S" && cp -R "$W/kept" "$STORE/$S"
done
rm -rf "$W/kept"

# The plain call, both rounds used, a reader still able to settle it: the older
# template sends the run back on exit 1, so that happens once. The same at both
# counting states.
for at in pass_counting ci_pass_counting; do
    case_of "used_up_$at"
    late_edit
    log_starts
    both_used
    now_at "$at"
    asks "$at: both used, the reader's turn" 1 "$USED_UP"
    says "$at: the reader's commands" "--late-plan $S "
    fixture_eq "$at: the line is whole" "$USED_UP" "${OUT%%$'\n'*}"
    lap "$at" "$OUT"
    now_at "$at"
    asks "$at: sent back once since" 3 none
    says_not "$at: no command is offered" "--late-plan"
    asks "$at: the flag still offers the reader" 5 none "$LATE"
    judged_as corrects
    asks "$at: a judgment that clears the test comes first" 0 none
done

# A reader who couldn't tell adds no lap to the one the older template gets.
case_of used_up_cant_tell
late_edit
log_starts
both_used
now_at pass_counting
asks "both used, the reader's turn" 1 "$USED_UP"
cp -R "$STORE/$S" "$W/kept"
judged_as cant_tell
asks "both used, the reader couldn't tell" 3 none
rm -rf "${STORE:?}/$S" && mv "$W/kept" "$STORE/$S"
lap pass_counting "$USED_UP$HELD_T"
now_at pass_counting
judged_as cant_tell
asks "sent back once since, the reader couldn't tell" 3 none

# At ci_pass_counting `declined` goes to ci_monitor, which is no lap back.
case_of used_up_waits
late_edit
log_starts
both_used
moved transitioned elsewhere ci_pass_counting
gate_said ci_pass_counting "$USED_UP$HELD_T"
moved transitioned ci_pass_counting ci_monitor
now_at ci_pass_counting
asks "declined at ci_pass_counting isn't a lap" 1 "$USED_UP"

# Laps from before these scripts printed no such line.
case_of old_laps
late_edit
log_starts
for n in 1 2 3; do lap pass_counting "held: $T due for scrutiny (old lap $n)"; done
now_at pass_counting
asks "three old laps" 4 "late round: counts, 0 of 2 used" "$LATE"
asks "three old laps" 1 "late round: counts, 0 of 2 used"
both_used
now_at pass_counting
asks "three old laps and both rounds" 1 "$USED_UP"

# ------------------------------------------------------- before verification ---

# never_counted <name>: the head it was counted at was never written.
never_counted() { fixture_eq "$1: no head is recorded as counted" "" "$(cat "$STORE/$S/counted_head" 2>/dev/null)"; }

case_of before
rm -f "$STORE/$S/counted_head"
log_starts
now_at verification_ready
asks "nothing due" 0 none "$BEFORE"
never_counted "nothing due"
echo '# dirty' >> greet.sh
asks "uncommitted changes don't matter yet" 0 none "$BEFORE"
git checkout -q -- greet.sh
# The after half of the observation pair is recorded later.
observed
asks "the observation pair doesn't either" 0 none "$BEFORE"
asks "though the counting gates hold on it" 4 "late round: counts, 0 of 2 used" "$LATE"
late_edit
asks "a due test and the way open" 4 "late round: counts, 0 of 2 used" "$BEFORE"
says "the answer is named" "verification_go: panels_due"
says_not "the observation isn't held" "held: observation"
says "one reader may settle it here" "--late-plan $S "
log_starts
both_used
now_at verification_ready
asks "both used, the reader left" 5 none "$BEFORE"
says "what else to do is named" "put the test back as it was judged and commit"
says "or to stop" "verification_go: blocked"
says "with the held lines" "\`detail\`"
ship
asks "both used, no reader" 3 none "$BEFORE"
says "what else to do is named" "put the test back as it was judged and commit"
says "the rounds are named" "held:   counted, from pass_counting at $JUDGED: $T"
retry_left
asks "a retry left" 4 none "$BEFORE"
says "the answer is named" "verification_go: panels_due"
echo '{"seats"' > "$STORE/$S/verdict_ledger.json"
asks "a verdict record that can't be read" 2 none "$BEFORE"
never_counted "after all of these"

# A long due list is held like a short one. A pipe into `grep -q` that asks
# whether anything is due ends early once it finds the first, and under pipefail
# that reads as nothing. --due-items is a stand-in here, beside the real
# test-change.sh: after a due row it prints 300000 bytes, more than a pipe and one
# read of it hold, as one row's reason, which the held line caps.
case_of long_due
late_edit
log_starts
now_at verification_ready
M="$W/many/skills/work-on"
mkdir -p "$M/scripts"
ln -s "$PLUGIN/scripts" "$W/many/scripts"
ln -s "$PLUGIN/references" "$W/many/references"
ln -s "$PLUGIN/skills/work-on/references" "$M/references"
for f in "$HERE"/*.sh; do ln -s "$f" "$M/scripts/${f##*/}"; done
rm "$M/scripts/panel-scope.sh"
cat > "$M/scripts/panel-scope.sh" <<'EOF_STUB'
#!/usr/bin/env bash
case "$1" in
    --due-items) awk 'BEGIN { print "t\tdue\tqa"; printf "t\t"; for (i = 0; i < 30000; i++) printf "xxxxxxxxxx"; print "\tqa" }'; exit 1 ;;
    *) echo "closed: a stand-in"; exit 1 ;;
esac
EOF_STUB
chmod +x "$M/scripts/panel-scope.sh"
bash "$M/scripts/test-change.sh" status "$S" "$BEFORE" > "$W/many.out" 2>"$W/err"
RC=$?
if [ "$RC" = 3 ] && grep -Fxq 'held: t due for qa' "$W/many.out"; then
    ok "a long due list: exit 3 with $BEFORE"
else
    bad "a long due list: exit 3 with $BEFORE" "exit $RC: $(head -c 300 "$W/many.out") $(head -c 300 "$W/err")"
fi

# ------------------------------------- one judgment, made before verification ---

case_of judged_before
rm -f "$STORE/$S/verification_results.json"
late_edit
log_starts
both_used
now_at verification_ready
judged_as corrects
fixture_eq "the record names what it rested on" before_verification "$(jq -r '.late_edits[0].basis.kind' "$STORE/$S/verdict_ledger.json")"
asks "it counts there" 0 none "$BEFORE"
now_at pass_counting
asks "and at the same head once verified" 0 none "$LATE"
unrelated later
asks "a later head before pr_precheck: due again" 3 none "$LATE"
moved transitioned pass_counting pr_precheck
asks "a later head after it, verification having passed at the judged one" 0 none
rm "$STORE/$S/verification_results.json"
asks "a later head and no verification at the judged one" 3 none
now_at verification_ready
asks "a later head before verification: due again" 3 none "$BEFORE"

# Putting the judged content back is the way on that needs no panel.
# put_back <name> <exit>: held so at verification_ready, and passes once the test
# is as it was judged, in a commit of its own.
put_back() {
    asks "$1" "$2" none "$BEFORE"
    git show "$JUDGED:$T" > "$T"
    commit_all "test: as it was judged"
    asks "$1, the test put back" 0 none "$BEFORE"
}
for how in reader ship weakens cant_tell; do
    case_of "put_back_$how"
    late_edit
    log_starts
    both_used
    now_at verification_ready
    case "$how" in
        reader) put_back "both used, the reader left" 5 ;;
        ship) ship; put_back "both used, no reader" 3 ;;
        *) judged_as "$how"; put_back "both used, a reader said $how" 3 ;;
    esac
done

case_of before_with_observation
late_edit
log_starts
both_used
now_at verification_ready
observed
asks "an old observation doesn't stop the reader" 5 none "$BEFORE"
judged_as corrects
asks "whose judgment then counts" 0 none "$BEFORE"

# ---------------------------------------- the type question on the way back ---

# The docs and task routes skip the panels, so while a test waits for one the
# route is code (issue-type-route.sh, here with the real status).
case_of type_question
log_starts
now_at issue_type_routing
printf 'base: %s\ncommits: 1\nM\tdocs/guide.md\n' "$BASE" > "$STORE/$S/changed_paths.txt"
for hint in task docs; do
    fixture_eq "nothing due: the $hint hint asks" "route: ask (the type hint is $hint, not code)" "$(bash "$HERE/issue-type-route.sh" "$S" "$hint" 2>"$W/err")"
done
late_edit
for hint in task docs code; do
    OUT=$(bash "$HERE/issue-type-route.sh" "$S" "$hint" 2>"$W/err")
    fixture_eq "a due test: the $hint hint takes the code route" 0 "$?"
    says "the $hint hint: the test is named" "route: code ($T "
done

# --------------------------------------------------------------- record -------

# recorded <name> <want>: the lines about rounds in test-change.sh record.
recorded() {
    bash "$TC" record "$S" > "$W/out" 2>"$W/err"
    grep -e '^late rounds' -e '^  counted, from' -e '^  not counted' "$W/out" > "$W/lines"
    if [ "$(cat "$W/lines")" = "$2" ]; then ok "record: $1"; else bad "record: $1" "[$(cat "$W/lines")] want [$2] $(cat "$W/err")"; fi
}
case_of recorded
late_edit
ship
log_starts
now_at pass_counting
recorded "nothing with no round used" ""
lap verification_ready "$(printf 'late round: merge %s, 0 of 2 used, at %s%s\nheld: %s due for qa' "$BASE" "$JUDGED" "$HELD_T" "$U")"
now_at pass_counting
recorded "one that isn't counted" "late rounds: 0 of 2 used
  not counted, after the merge of $BASE, from verification_ready at $JUDGED: $T, $U"
lap ci_pass_counting "late round: counts, 0 of 2 used$HELD_T"
now_at pass_counting
recorded "and one that is, its head not known" "late rounds: 1 of 2 used
  not counted, after the merge of $BASE, from verification_ready at $JUDGED: $T, $U
  counted, from ci_pass_counting: $T"
printf '{"half' >> "$LOG"
recorded "a log that can't be read" "late rounds: not known, koto's log could not be read"

echo
echo "late-test-rounds: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
