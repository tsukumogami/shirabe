#!/usr/bin/env bash
# panel-retry-budget.sh -- for /work-on: may this panel send the work back again?
#
# A review panel (scrutiny, review, qa_validation, or light_review, the single
# seat of the `light` review level) that finds blocking defects
# either submits `blocking_retry`, which returns the run to `implementation`, or
# `blocking_escalate`, which ends it at `done_blocked`. This script makes that
# call, and on a grant records the retry, so the panel directives run it before
# the retry loop and submit what it says.
#
# The rule (docs/decisions/DECISION-work-on-panel-retry-progress-cap-2026-10-01.md):
#
#   - The first FLOOR retries in a run are granted whatever the counts.
#   - Past those, a retry is granted when the run shows progress, in either
#     of two ways:
#       - this panel's blocking count is lower than its own count on its
#         previous blocking round; or
#       - none of this round's open blocking findings was open on the run's
#         previous blocking round, whichever panel that was (amended for
#         shirabe#2061). Every finding that round raised has been cleared,
#         and what is open now is new.
#     A round that shows neither is refused: a finding still open from the
#     previous round, alone or beside new ones, is not progress unless the
#     count fell.
#   - No run gets more than CEILING retries.
#
# Counts are compared within one panel because the panels count different
# things: scrutiny, review and light_review count blocking findings,
# qa_validation counts failed scenarios. Finding ids need no such care: an id
# hashes its panel, so it is either the same finding or a different one. A
# run's previous blocking round is the record's last line. A grant never
# closes a finding: the panel's --verdict gate still blocks on every finding
# open in the ledger until a later round's reviewer closes it.
#
# The record is the koto context key `panel_retries`: one line per granted
# retry, "<panel> <count> <ids>", oldest first, <ids> the round's open
# blocking finding ids joined by commas, <count> of them. A line written
# before #2061 has no <ids>; it still counts toward the ceiling and the count
# rule, but it can't show which findings were open, so a round compared with
# it is judged on the count alone. The retry loops in the phase files clear
# the panel result keys and summary.md, never this one, so it lasts the whole
# run. A refusal records nothing.
#
# Fails closed where it can tell. A record koto reports present but won't
# return, a record line this script didn't write, or a read-back that doesn't
# show the new record is a refusal (exit 64 or 66), never a grant: a retry
# nobody recorded would not count against the ceiling. An absent record is the
# first retry of the run.
#
# A write koto reports as failed may still have landed: with cloud sync on,
# `koto context add` stores the key here and then fails when its upload does.
# So the record is read back whatever the write's exit, and the grant stands
# only when it holds exactly the lines it had plus this round's (#3361). After
# a failed write that means exit 0 with a note on stderr; a record that is
# unchanged, holds anything else or can't be read is exit 66. Refusing a retry
# already on record would end the run, and calling again would count the round
# twice.
#
# What it can't tell: koto gives no way to separate an absent key from a store
# it can't read. `get` fails the same way for both, and `exists` and `list`
# report both as absent. On koto's local store an unreadable directory also
# refuses the write, so the grant still fails closed; that is the case the
# suite drives. On a store whose reads can fail while its writes succeed, a
# failed read would look like an empty record and the write would replace the
# real one, giving the run up to 3 more retries. That is reasoned from koto's
# behaviour, not observed; if it happens, the run spends more panel rounds than
# the ceiling allows rather than stopping early.
#
# One call per round. A second call for the same round records a second retry,
# so a run that repeats a call counts against the ceiling early and may read a
# repeated count as no progress. Both mistakes stop the run sooner, never later.
#
# The count is not the agent's to give. The script reads it from the findings
# ledger through `panel-scope.sh --open-count`: the number of the panel's
# blocking findings with no closing record, which is the number of findings
# the panel's --verdict gate printed (failed scenarios for qa_validation).
# Advisory findings are never counted. The ids come from the same ledger
# through `panel-scope.sh --open-ids`, and must number exactly the count. A
# count or ids it can't read -- the ledger unreadable, the round not fully
# recorded, the script missing, ids that don't match the count -- is a
# refusal (64), never a grant, and a count of 0 is a refusal too: a panel
# with nothing open passes, it doesn't retry.
#
# Usage: panel-retry-budget.sh <koto-session-name> <panel>
#   <panel>           scrutiny | review | qa_validation | light_review
#        panel-retry-budget.sh --remaining <koto-session-name>
#
# --remaining is read-only, for test-change.sh status at the counting gates: it
# reads the record and prints `remaining=<n> used=<u> ceiling=<CEILING>`, where
# <n> is CEILING less the retries the run has used, never below 0. It writes
# nothing and reads no count. With no retry left, status sends a unit held on a
# due item back to the panels in at most two late rounds, which use no retry and
# grant none (test-change.sh, Going back to the panels); past those, and for an
# open adverse judgment, no panel round can clear the hold. Past the floor a retry
# also needs progress, which only the next blocking round can show, so a
# remaining retry is one the ceiling still allows, not one that is sure to be
# granted. Exit 0 with the line, 64 when the record can't be read or holds a
# line this script didn't write, 67 on bad arguments.
#
# Prints one line on stdout, first:
#   verdict=retry retry=<n> ceiling=<CEILING>
#   verdict=escalate reason=<why>
# The grant of the run's last retry adds a second line: a test edited from then on
# still needs a panel's judgment, and no retry is left to get it with. It says how
# the run gets one (references/red-first.md, A late edit with no retry left).
#
# Exit codes:
#   0  -- retry granted and recorded; submit blocking_retry through the retry loop
#   1  -- refused; submit blocking_escalate with the printed reason
#   64 -- no answer: the record or the ledger's count or ids could not be
#         read, or the record holds a line this script didn't write; escalate
#   66 -- the grant could not be recorded: the read-back, made after a write
#         that failed too, fails or isn't the prior record plus this round's
#         line; escalate
#   67 -- bad arguments, a count among them; nothing was read or written
#
# Bash 3.2: no associative arrays, no mapfile.
set -uo pipefail

# These two numbers are also stated in: the four panel directives (scrutiny,
# review, qa_validation, light_review) and the scrutiny directive's has_commits
# note in koto-templates/work-on.md (pinned by settled-policy_test.sh); this script's header; its tests; the scrutiny retry
# eval's fixture directive; this rule's decision record; and the supersession
# note in DECISION-contradiction-retry-caps-2026-09-28.md. Change them together.
FLOOR=2
CEILING=3
KEY=panel_retries

usage() {
    echo "verdict=escalate reason=panel-retry-budget.sh was called wrongly: $1"
    echo "panel-retry-budget: $1" >&2
    echo "usage: panel-retry-budget.sh <koto-session-name> <scrutiny|review|qa_validation|light_review>" >&2
    exit 67
}

no_answer() {
    echo "verdict=escalate reason=$1"
    echo "panel-retry-budget: $1" >&2
    exit 64
}

not_recorded() {
    echo "verdict=escalate reason=$1"
    echo "panel-retry-budget: $1" >&2
    exit 66
}

refuse() {
    echo "verdict=escalate reason=$1"
    exit 1
}

REMAINING=0
if [ "${1:-}" = --remaining ]; then
    [ "$#" -eq 2 ] || usage "--remaining takes the session name alone"
    REMAINING=1
    SESSION=$2
    PANEL=""
else
    [ "$#" -ne 3 ] || usage "the count is read from the ledger, not given: pass only the session and the panel"
    [ "$#" -eq 2 ] || usage "expected 2 arguments, got $#"
    SESSION=$1
    PANEL=$2
fi

[ -n "$SESSION" ] || usage "missing session name"
# The ledger names the panels after their seats' panel, not their state.
case "$REMAINING:$PANEL" in
    1:) LEDGER_PANEL="" ;;
    0:scrutiny) LEDGER_PANEL=scrutiny ;;
    0:review) LEDGER_PANEL=review ;;
    0:qa_validation) LEDGER_PANEL=qa ;;
    0:light_review) LEDGER_PANEL=light ;;
    *) usage "unknown panel [$PANEL]" ;;
esac

# read_record: RECORD, USED, LAST_SAME, LAST_IDS and LAST_HAS_IDS from the
# retry record, or no answer.
read_record() {
    RECORD=""
    # `exists` is used only to find a record that is there; its "absent" is
    # taken as absent because koto offers nothing better (see the header).
    if koto context exists "$SESSION" "$KEY" >/dev/null; then
        RECORD=$(koto context get "$SESSION" "$KEY") \
            || no_answer "could not read the retry record ($KEY) for session $SESSION"
    fi
    USED=0
    LAST_SAME=""
    # The ids on the record's last line, the run's previous blocking round, and
    # whether that line carried any (a line written before #2061 doesn't).
    LAST_IDS=""
    LAST_HAS_IDS=0
    # Matched with [[ =~ ]] rather than piped into grep -q, which can stop
    # reading early and fail the pipe (scripts/check-pipe-readers.sh).
    IDS_RE='^[0-9a-f]{16}(,[0-9a-f]{16})*$'
    while IFS=' ' read -r rec_panel rec_count rec_ids rest; do
        [ -n "$rec_panel" ] || continue
        case "$rec_panel" in
            scrutiny|review|qa_validation|light_review) ;;
            *) no_answer "the retry record ($KEY) has a line this script did not write: [$rec_panel $rec_count]" ;;
        esac
        case "$rec_count" in
            ''|*[!0-9]*) no_answer "the retry record ($KEY) has a malformed count: [$rec_panel $rec_count]" ;;
        esac
        [ "${#rec_count}" -le 6 ] && [ -z "$rest" ] \
            || no_answer "the retry record ($KEY) has a line this script did not write: [$rec_panel $rec_count $rec_ids $rest]"
        if [ -n "$rec_ids" ]; then
            # 16 hex characters per id, joined by single commas, and as many
            # ids as the line's count: anything else is a line this script
            # didn't write.
            [[ $rec_ids =~ $IDS_RE ]] \
                && [ "$(printf '%s\n' "$rec_ids" | tr ',' '\n' | grep -c .)" -eq "$((10#$rec_count))" ] \
                || no_answer "the retry record ($KEY) has a line this script did not write: [$rec_panel $rec_count $rec_ids]"
            LAST_IDS=$rec_ids
            LAST_HAS_IDS=1
        else
            LAST_IDS=""
            LAST_HAS_IDS=0
        fi
        USED=$((USED + 1))
        [ "$rec_panel" = "$PANEL" ] && LAST_SAME=$rec_count
    done <<EOF_RECORD
$RECORD
EOF_RECORD
}

if [ "$REMAINING" -eq 1 ]; then
    read_record
    left=$((CEILING - USED))
    [ "$left" -ge 0 ] || left=0
    echo "remaining=$left used=$USED ceiling=$CEILING"
    exit 0
fi

# --- read the count ------------------------------------------------------------

SCOPE_SH="$(cd "$(dirname "$0")" && pwd)/panel-scope.sh"
[ -x "$SCOPE_SH" ] || no_answer "panel-scope.sh is missing beside this script, so the count can't be read"
COUNT=$("$SCOPE_SH" --open-count "$LEDGER_PANEL" "$SESSION" 2>/dev/null) \
    || no_answer "could not read $PANEL's open blocking findings from the ledger (panel-scope.sh --open-count $LEDGER_PANEL)"
case "$COUNT" in
    ''|*[!0-9]*) no_answer "the ledger's count for $PANEL is not a whole number: [$COUNT]" ;;
esac
# Six digits is far past any real round. The cap has to match the one the
# record reader below applies to each recorded count: a longer count granted
# within the floor would be recorded, and the next call would then reject the
# record as malformed (exit 64).
[ "${#COUNT}" -le 6 ] || no_answer "the ledger's count for $PANEL [$COUNT] is longer than 6 digits"
# Strip leading zeros so the arithmetic below never reads the count as octal.
COUNT=$(printf '%s' "$COUNT" | sed 's/^0*//')
[ -n "$COUNT" ] || refuse "$PANEL has no open blocking finding in the ledger; a panel with nothing open passes, it doesn't retry"

# The same findings' ids, joined by commas for the record line.
ID_LIST=$("$SCOPE_SH" --open-ids "$LEDGER_PANEL" "$SESSION" 2>/dev/null) \
    || no_answer "could not read $PANEL's open blocking finding ids from the ledger (panel-scope.sh --open-ids $LEDGER_PANEL)"
IDS=$(printf '%s\n' "$ID_LIST" | grep . | paste -sd ',' -)
ID_COUNT=$(printf '%s\n' "$ID_LIST" | grep -c .)
[ "$ID_COUNT" -eq "$COUNT" ] \
    || no_answer "the ledger gave $COUNT open blocking findings for $PANEL but $ID_COUNT ids"
case ",$IDS," in
    *,,*|*[!0-9a-f,]*) no_answer "the ledger's ids for $PANEL are malformed: [$IDS]" ;;
esac

# --- read the record ---------------------------------------------------------

read_record

# --- decide ------------------------------------------------------------------

if [ "$USED" -ge "$CEILING" ]; then
    refuse "this run has used all $CEILING blocking retries"
fi
if [ "$USED" -ge "$FLOOR" ]; then
    # Progress by count: this panel's count fell below its own previous one.
    FELL=0
    if [ -n "$LAST_SAME" ]; then
        LAST_SAME=$(printf '%s' "$LAST_SAME" | sed 's/^0*//')
        LAST_SAME=${LAST_SAME:-0}
        # Only a comparison that succeeds sets FELL: if `[` can't compare the
        # two, it fails, and the count rule grants nothing.
        if [ "$COUNT" -lt "$LAST_SAME" ]; then
            FELL=1
        fi
    fi
    # Progress by findings: nothing open now was open on the previous round.
    # It needs the previous round's ids; a line without them shows nothing.
    CLEARED=0
    STILL_OPEN=""
    if [ "$LAST_HAS_IDS" -eq 1 ]; then
        for id in $(printf '%s\n' "$IDS" | tr ',' ' '); do
            case ",$LAST_IDS," in
                *",$id,"*) STILL_OPEN="$STILL_OPEN $id" ;;
            esac
        done
        [ -n "$STILL_OPEN" ] || CLEARED=1
    fi
    if [ "$FELL" -ne 1 ] && [ "$CLEARED" -ne 1 ]; then
        if [ -n "$LAST_SAME" ]; then
            WHY="$PANEL found $COUNT, not fewer than its previous $LAST_SAME"
        else
            WHY="$PANEL has no earlier blocking round to show progress against"
        fi
        if [ -n "$STILL_OPEN" ]; then
            WHY="$WHY, and its findings$STILL_OPEN were open on the previous blocking round too"
        elif [ "$LAST_HAS_IDS" -ne 1 ]; then
            WHY="$WHY, and the previous blocking round's record names no findings to compare with"
        fi
        refuse "$USED blocking retries used and $WHY"
    fi
fi

# --- record the grant, then confirm it landed ----------------------------------

LINE="$PANEL $COUNT $IDS"
if [ -n "$RECORD" ]; then
    NEW=$(printf '%s\n%s\n' "$RECORD" "$LINE")
else
    NEW=$(printf '%s\n' "$LINE")
fi
# The write's exit doesn't settle it (see the header): the read-back does.
ADDED=1
printf '%s\n' "$NEW" | koto context add "$SESSION" "$KEY" >/dev/null || ADDED=0
FAILED="could not write the retry record ($KEY) for session $SESSION"

if ! BACK=$(koto context get "$SESSION" "$KEY"); then
    [ "$ADDED" -eq 1 ] || not_recorded "$FAILED, and it could not be read back"
    not_recorded "could not read back the retry record ($KEY) for session $SESSION"
fi
if [ "$BACK" != "$NEW" ]; then
    [ "$ADDED" -eq 1 ] || not_recorded "$FAILED"
    not_recorded "the retry record ($KEY) did not take this round's line"
fi
[ "$ADDED" -eq 1 ] \
    || echo "panel-retry-budget: the write reported a failure, but the retry record ($KEY) holds this round's line, so the retry stands" >&2

echo "verdict=retry retry=$((USED + 1)) ceiling=$CEILING"
[ $((USED + 1)) -lt "$CEILING" ] \
    || echo "last retry: a test edited from now on still needs a panel's judgment. The run gets it by going back to the panels in at most two late rounds, or by one judgment in place; test-change.sh status says which is open. Finish the test edits before the panels run again."
exit 0
