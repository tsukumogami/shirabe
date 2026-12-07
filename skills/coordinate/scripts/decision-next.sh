#!/usr/bin/env bash
# decision-next.sh -- the one owed predicate of the decision flow. The
# decision_next state's default action, and, with --owed, the reading
# dispatch_check's deferral-check.sh and pick_facts' pick-facts.sh make of it.
#
# Usage:
#   decision-next.sh --session S                  route: print the sealed verdict
#   decision-next.sh --session S --owed dispatch|pick [--parsed FILE]
#
# --parsed, with --owed only, names the record this session's caller read in
# the same tick: rs_record's output FILE, readable (otherwise usage, 64).
# pick-facts.sh and deferral-check.sh pass their own, so the record is read
# once in the tick (shirabe#840, shirabe#1156). Nothing checks that FILE
# is this session's record; only a caller that just read it may pass it.
# Without --parsed the record is read here.
#
# It reads the Decisions section (state-decision.sh --list, or its projection
# over the --parsed record) and the session log (coord-log.sh). The rules, in
# routing order; the first that holds is the verdict:
#
#   1 carry             never printed now: a discipline rotation carries its
#                       predecessor's unsettled entries and Next decision when
#                       it opens (state-open.sh --carry), so nothing is left
#                       to carry by the time this runs; the rule keeps its
#                       place in the order
#   2 unrecorded-open   the latest report_questions visit sealed a list, the run
#                       went on to decision_open and not to wait since, and no
#                       Source or Evidence line carries this run's
#                       `report <seq>.` stamp for it
#     unrecorded-answer the latest answer (a `wait` answer event, or
#                       escalate_send's `answered`) reached decision_answer and
#                       no line carries this run's `wait <seq>` stamp for it (a
#                       re-sent identical answer writes its own stamped line
#                       too). An arrival state-decision.sh can't write (no
#                       decision, one that isn't a plain number, one the
#                       record has no entry for, or an answer with no plain
#                       round) is never owed: routing back to it would loop
#                       with no way out
#     unrecorded-answer <n> koto
#                       after the log's unrecorded writes: entry <n>, the
#                       lowest unsettled one held by a question identity
#                       (Source `question <identity>`), whose question koto
#                       shows closed (koto decisions history: open false).
#                       state-decision.sh --answer settles it from koto's
#                       answer
#     unrecorded-evidence  likewise for the latest `wait` evidence event
#     unrecorded-raise  the latest visit to decision_raise left no entry with
#                       this run's `raise <seq>` stamp; when that visit is a
#                       park's (the pick before it chose await_decision, with
#                       no visit to wait between), instead, until the next
#                       pick: no `decision` Work row
#                       (state-stored-set.sh --list) parks the unit pick named,
#                       on a new entry or on one already open. When pick's
#                       facts (coord/pick.json) list units and pick named none
#                       of them, such as a dispatch topic, any decision row
#                       written since that pick parks it, since the record
#                       writers take a decision row only for a unit pick lists
#   3 withdraw <n>      an entry owes a withdrawal
#   4 reply <n>         an entry owes a reply
#   5 redirect <n> <seq>  a report of this run (its `report <seq>.` stamps) has
#                       an entry with the addressed mark and no entry with a
#                       `redirect <seq>` line; <n> is the first entry it wrote
#   6 escalate <n>      an entry owes its escalation
#   7 take <n>          a proposed entry, lowest identifier first
#   8 verdict <n>       an entry awaiting a verdict with none recorded, lowest
#                       first (a held or queued verdict is recorded); the entry
#                       goes to the detail key coord/decision.json
#   9 clear-report      nothing owed, and the latest report_questions visit
#                       sealed a list for a report with a holding, routed to
#                       decision_open, and neither classify_report nor wait has
#                       been entered since: the report is still to classify
#     clear             nothing owed
#
# A record moved from a GitHub record may keep archived entries (an Archived
# line, and this run's stamps on them as kept stamps), which the rules read as
# they read a row's. An arrival naming an archived entry is writable:
# state-decision.sh restores the entry first.
#
# --owed prints the rule that blocks the given step, or `none`, and seals and
# writes nothing. What each rule blocks (the DESIGN's table):
#   dispatch  before the run's first dispatch: every rule 1 to 8;
#             after it: rules 2 to 6
#   pick      every rule 1 to 8
# A held entry, and an escalated entry that owes nothing, block nothing.
#
# Exit codes: 0 a verdict (or with --owed, a rule or `none`) was printed; 2 a
# read failed; 64 usage.
set -uo pipefail

PROG=decision-next
HERE=$(cd "$(dirname "$0")" && pwd)
SESSION= OWED= PARSED= NO_SEAL=0
usage() { sed -n '/^# Usage:/,/^# It reads/p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION=$2; shift 2 ;;
        --owed) [ $# -ge 2 ] || usage; OWED=$2; shift 2 ;;
        --parsed) [ $# -ge 2 ] || usage; PARSED=$2; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
[ -z "$PARSED" ] || { [ -n "$OWED" ] && [ -r "$PARSED" ]; } || usage
case "$OWED" in ''|dispatch|pick) ;; *) usage ;; esac
SCOPE= NAME= REPO=
. "$HERE/state-common.sh"
lib_facts
lib_run_stamp
# The EXIT trap is set before the directory is made, and a signal that lands
# while mktemp runs is only recorded, then exits once T is assigned, so the
# EXIT trap always knows what to remove (shirabe#1695). A recorded signal wins
# over the refusal below.
T=
trap 'trap "" HUP INT TERM; lib_jobs_stop; [ -z "$T" ] || rm -rf "$T"' EXIT
SIG=
trap 'SIG=129' HUP
trap 'SIG=130' INT
trap 'SIG=143' TERM
T=$(mktemp -d "${TMPDIR:-/tmp}/decision-next.XXXXXX") || T=
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
[ -z "$SIG" ] || exit "$SIG"
[ -n "$T" ] || lib_die2 "cannot make a temporary directory"
# One record read for the step: the Decisions section, and the Work rows a
# park is judged on, come from one read of the sections they print
# (shirabe#1315).
rs_once_begin "$T/once" "decisions run standing work" || lib_die2 "cannot make a temporary directory"
CL() { bash "$HERE/coord-log.sh" "$@" --session "$SESSION"; }

# The latest entry into each state the rules read, 0 when none, in one read
# of the log (coord-log.sh entries) rather than one coord-log.sh per state.
# READS is the one list of <state>:<variable>: the request is built from it,
# and each variable is set from its state's line only after the line was
# found and its seq is a number, so a state added here can't be left unread,
# and a short or garbled answer stops the run instead of reading as 0.
READS="dispatch:DISPATCH_SEQ report_questions:RQ_SEQ decision_open:OPEN_SEQ wait:WAIT_SEQ
classify_report:CLASSIFY_SEQ decision_answer:ANSWER_SEQ decision_evidence:EVID_SEQ decision_raise:RAISE_SEQ"
states=
for pair in $READS; do states="$states${states:+,}${pair%%:*}"; done

# The log reads that don't wait on each other start here, together, as
# background jobs (state-common.sh lib_job_start), beside the section read:
# the entries, the two captures and the three latest evidences. Each answer is
# taken below where it was read before, in the same order, its stderr
# replayed there, so the verdict is the one the reads made in turn give.
# dispatch_check runs this inside koto's 30-second action limit, which the
# reads made one after another outran on a loaded host (shirabe#1406). The
# reads that need an earlier answer (a park's, after the entries) stay in turn.
lib_job_start "$T" entries CL entries --states "$states"
lib_job_start "$T" qcap CL capture --name QUESTIONS --state report_questions
lib_job_start "$T" wans CL evidence --state wait --where event=answer
lib_job_start "$T" tans CL evidence --state escalate_send --where sent=answered
lib_job_start "$T" wevi CL evidence --state wait --where event=evidence
lib_job_start "$T" rcap CL capture --name REPORT --state report_facts

# The section and the log facts the rules read.
if [ -n "$PARSED" ]; then
    jq -c -L "$HERE" 'include "state-schema"; decisions_list' "$PARSED" > "$T/section.json" || lib_die2 "cannot read the Decisions section"
else
    bash "$HERE/state-decision.sh" --session "$SESSION" --list > "$T/section.json" 2> "$T/rd.err" \
        || { cat "$T/rd.err" >&2; lib_die2 "cannot read the Decisions section"; }
fi
lib_job_wait entries
cat "$T/entries.err" >&2
[ "$JOB_RC" = 0 ] || lib_die2 "cannot read the session log"
ENTRIES=$(cat "$T/entries.out")
for pair in $READS; do
    rest=$'\n'"$ENTRIES"
    case "$rest" in *$'\n'"${pair%%:*} "*) ;; *) lib_die2 "cannot read the session log" ;; esac
    rest=${rest#*$'\n'"${pair%%:*} "}
    sq=${rest%%[ $'\n']*}
    case "$sq" in ''|*[!0-9]*) lib_die2 "cannot read the session log" ;; esac
    printf -v "${pair#*:}" '%s' "$sq"
done
DISPATCHED=false
[ "$DISPATCH_SEQ" = 0 ] || DISPATCHED=true
# ev_json <state> [where]: the latest evidence at it, {} when none.
ev_json() {
    local e st=$1; shift
    e=$(CL evidence --state "$st" "$@")
    case $? in 0) printf '%s' "$e" ;; 1) printf '{}' ;; *) lib_die2 "cannot read the session log" ;; esac
}
# ev_answer <var> <job>: ev_json's answer, from a job, into <var>. ev_json is
# read in a command substitution, where a failed read prints its message and
# leaves the value empty, for the rules' read to fail on; so here.
ev_answer() {
    local v=
    lib_job_wait "$2"
    cat "$T/$2.err" >&2
    case $JOB_RC in
        0) v=$(cat "$T/$2.out") ;;
        1) v='{}' ;;
        *) echo "$PROG: cannot read the session log" >&2 ;;
    esac
    printf -v "$1" '%s' "$v"
}
# cap_answer <var> <job>: a capture, from a job, into <var>: empty when it
# failed, its stderr unshown.
cap_answer() {
    local v=
    lib_job_wait "$2"
    [ "$JOB_RC" != 0 ] || v=$(cat "$T/$2.out")
    printf -v "$1" '%s' "$v"
}
cap_answer QCAP qcap
ev_answer WAIT_ANS wans
ev_answer TOOL_ANS tans
ev_answer WAIT_EVI wevi
cap_answer RCAP rcap
# The latest visit to decision_raise belongs to a park when the pick before it
# chose await_decision and the run wasn't back at wait in between: the visit
# from pick, or one the run came back for. A park is judged by the unit pick
# named having its decision row, not by a stamp, since a visit it came back for
# opens nothing; it is judged until the next pick, and the chain can't reach a
# pick before the row is there. The Work section (state-stored-set.sh, its one
# reader) is read only while it is judged.
PARK=false CHAIN=false PARK_UNIT= PARK_SINCE= PARK_ANY=false
if [ "$RAISE_SEQ" -gt 0 ]; then
    PICK_EV=$(ev_json pick --before "$RAISE_SEQ")
    PICK_SEQ=$(printf '%s' "$PICK_EV" | jq -r '.seq // 0')
    WAIT_BEFORE=$(CL entry --state wait --before "$RAISE_SEQ")
    case $? in 0|1) ;; *) lib_die2 "cannot read the session log" ;; esac
    WAIT_BEFORE=${WAIT_BEFORE%% *}
    if [ "$(printf '%s' "$PICK_EV" | jq -r '.fields.choice // ""')" = await_decision ] && [ "${WAIT_BEFORE:-0}" -lt "$PICK_SEQ" ]; then
        CHAIN=true
        [ "$(ev_json pick | jq -r '.seq // 0')" -gt "$RAISE_SEQ" ] || PARK=true
    fi
fi
if [ "$PARK" = true ]; then
    PARK_UNIT=$(printf '%s' "$PICK_EV" | jq -r '.fields.unit // "" | tostring')
    # The pick's minute: a park row older than the pick is an earlier park.
    PARK_SINCE=$(printf '%s' "$PICK_EV" | jq -r '(.timestamp // "")[0:16]')
    # The park's name is the unit as pick lists it, the only name the record
    # writers (state-stored-set.sh, state-write.sh) take for a decision row.
    # When pick's facts list units and pick's unit names none of them (a
    # dispatch topic, such as ed2-freshness), no row could ever match it, so
    # the park is judged by any decision row written since that pick: the
    # writers hold its item to a unit pick lists (shirabe#2629). With no
    # facts, or no units in them, pick's unit is matched as written.
    if "$KOTO" context exists "$SESSION" coord/pick.json 2> /dev/null; then
        "$KOTO" context get "$SESSION" coord/pick.json > "$T/pick.json" 2> /dev/null || lib_die2 "cannot read coord/pick.json"
        PARK_LISTED=$(jq -r --arg u "$PARK_UNIT" '((.units // []) | if type == "array" then . else [] end) as $us
            | .host as $h
            | if ($us | length) == 0 then "no-units"
              elif any($us[]; .unit == $u or ($h != null and ($h + .unit) == $u)) then "listed"
              else "unlisted" end' "$T/pick.json") || lib_die2 "cannot read coord/pick.json"
        [ "$PARK_LISTED" = unlisted ] && PARK_ANY=true
    fi
    if [ -n "$PARSED" ]; then
        jq -c -L "$HERE" 'include "state-schema"; state_list' "$PARSED" > "$T/state.json" || lib_die2 "cannot read the Work section"
    else
        bash "$HERE/state-stored-set.sh" --session "$SESSION" --list > "$T/state.json" 2> "$T/rs.err" \
            || { cat "$T/rs.err" >&2; lib_die2 "cannot read the Work section"; }
    fi
else
    echo '{"work":[]}' > "$T/state.json"
fi

# Rule 1: the carry. A rotation carried its predecessor's unsettled entries
# when it opened (state-open.sh --carry), so there is nothing left to carry.
CARRY=false

# Rules 2 to 9, over the section and the log facts.
NEXT=$(jq -r -L "$HERE" --arg run "$RUN" --argjson carry "$CARRY" --arg qcap "$QCAP" --arg rcap "$RCAP" \
    --argjson rq "$RQ_SEQ" --argjson op "$OPEN_SEQ" --argjson wt "$WAIT_SEQ" --argjson cls "$CLASSIFY_SEQ" \
    --argjson an "$ANSWER_SEQ" --argjson evs "$EVID_SEQ" --argjson rs "$RAISE_SEQ" \
    --argjson wans "$WAIT_ANS" --argjson tans "$TOOL_ANS" --argjson wevi "$WAIT_EVI" \
    --argjson park "$PARK" --argjson chain "$CHAIN" --argjson anyunit "$PARK_ANY" --arg pu "$PARK_UNIT" --arg since "$PARK_SINCE" --arg host "$REPO" --slurpfile st "$T/state.json" '
  include "state-schema";
  .entries as $es
  | (.archived // []) as $archived
  | [d_section_stamps[] | select(.run == $run)] as $mine
  # A raise from pick is done when the unit it named has its decision row,
  # on a new entry or on one already open, written since that pick; when pick
  # named no unit it lists ($anyunit), any decision row written since then.
  | ($park and (any(($st[0].work // [])[]; .kind == "decision" and (.updated // "")[0:16] >= $since
        and ($anyunit or .item == $pu or .item == ($host + $pu) or ($host + .item) == $pu)) | not)) as $unparked
  | def stamped($k; $s): any($mine[]; .kind == $k and .seq == $s);
    def report_stamped($s): any($mine[]; .kind == "report" and (.seq | split(".")[0]) == $s);
    def lowest(f): [$es[] | select(f) | .decision | tonumber] | min;
    ($qcap | split(" ")) as $q
  | ($q[0] == "questions" and $rq > 0) as $listed
  | ([$q[] | select(startswith("keyseal:")) | split(":")[1]] | first // "") as $qseq
  | ($listed and $op > $rq and $wt < $rq) as $to_open
  # The latest answer, by either route, and whether it reached decision_answer.
  | ([$wans, $tans] | map(select(.seq != null)) | max_by(.seq)) as $ans
  # An arrival state-decision.sh can write: a decision that is a plain
  # number with an entry in the record, and for an answer a plain-number
  # round. Anything else it refuses, so owing it would loop back forever.
  | def writable($a; $round):
      (($a.fields.decision // "") | tostring) as $d
      | ($d | test("^[1-9][0-9]*$")) and (any($es[]; .decision == $d) or (($archived | index($d | tonumber)) != null))
        and ((($round | not)) or ((($a.fields.round // "") | tostring) | test("^[1-9][0-9]*$")));
  (if $ans == null or (writable($ans; true) | not) then false else $an > $ans.seq end) as $ans_taken
  # Every answer state-decision.sh takes, a re-sent identical one included,
  # writes a line with its arrival stamp, so the stamp alone says it landed; an
  # answer line without it may be another answer for the same round.
  | ($ans_taken and stamped("wait"; ($ans.seq | tostring))) as $ans_recorded
  | (if $wevi.seq == null or (writable($wevi; false) | not) then false else $evs > $wevi.seq end) as $evi_taken
  # Rule 5: the reports of this run that addressed someone and have no redirect.
  | ([$mine[] | select(.kind == "report") | .seq | split(".")[0]] | unique) as $reports
  | ([ $reports[] as $r
       | select(any($mine[]; .kind == "report" and (.seq | split(".")[0]) == $r and (.text | startswith(d_addressed_mark))))
       | select(any($mine[]; .kind == "redirect" and .seq == $r) | not)
       | {r: $r, n: ([$mine[] | select(.kind == "report" and (.seq | split(".")[0]) == $r) | .decision | tonumber] | min)} ]
     | sort_by(.n) | first) as $redir
  | if $carry then "carry"
    elif $to_open and ($qseq != "") and (report_stamped($qseq) | not) then "unrecorded-open"
    elif $ans_taken and ($ans_recorded | not) then "unrecorded-answer"
    elif $evi_taken and (stamped("wait"; ($wevi.seq | tostring)) | not) then "unrecorded-evidence"
    elif $unparked then "unrecorded-raise"
    elif ($chain | not) and $rs > 0 and (stamped("raise"; ($rs | tostring)) | not) then "unrecorded-raise"
    elif lowest(.owed == "withdrawal") != null then "withdraw \(lowest(.owed == "withdrawal"))"
    elif lowest(.owed == "reply") != null then "reply \(lowest(.owed == "reply"))"
    elif $redir != null then "redirect \($redir.n) \($redir.r)"
    elif lowest(.owed == "escalation") != null then "escalate \(lowest(.owed == "escalation"))"
    elif lowest(.state == "proposed") != null then "take \(lowest(.state == "proposed"))"
    elif lowest(.state == "coordinator-verdict" and (.verdict // "") == "") != null
      then "verdict \(lowest(.state == "coordinator-verdict" and (.verdict // "") == ""))"
    elif $to_open and $cls < $rq and (($rcap | split(" "))[0] == "holding") then "clear-report"
    else "clear" end' "$T/section.json") || lib_die2 "cannot read the owed rules"
# Rule 2's koto answer: below the log's own unrecorded writes and above every
# message and entry rule, an unsettled entry held by a question that koto
# shows closed (answered or withdrawn) is owed its settle, lowest first. One
# koto decisions history read per unsettled entry held by a question; a read
# that fails stops the run.
case "${NEXT%% *}" in
    carry|unrecorded-*) ;;
    *)
        jq -r -L "$HERE" 'include "state-schema"; [.entries[] | select(.state != "settled") | select(d_identity != "")
            | {n: (.decision | tonumber), id: d_identity}] | sort_by(.n) | .[] | "\(.n) \(.id)"' "$T/section.json" > "$T/held.txt" \
            || lib_die2 "cannot read the entries held by a question"
        while read -r hn hid; do
            "$KOTO" decisions history "$hid" > "$T/history.json" 2> "$T/history.err" \
                || { lib_scrub < "$T/history.err" >&2; echo >&2; lib_die2 "cannot read question $hid's history from koto"; }
            if [ "$(jq -r '.open' "$T/history.json")" = false ]; then NEXT="unrecorded-answer $hn koto"; break; fi
        done < "$T/held.txt"
        ;;
esac
WORD=${NEXT%% *}

# --owed: what blocks the step, without sealing or writing anything.
if [ -n "$OWED" ]; then
    case "$WORD" in
        clear|clear-report) printf 'none\n' ;;
        carry|take|verdict)
            if [ "$OWED" = pick ] || [ "$DISPATCHED" = false ]; then printf '%s\n' "$WORD"; else printf 'none\n'; fi ;;
        *) printf '%s\n' "$WORD" ;;
    esac
    exit 0
fi

if [ "$WORD" = verdict ]; then
    jq -c --arg n "${NEXT#* }" '.entries[] | select(.decision == $n)' "$T/section.json" > "$T/decision.json" || lib_die2 "cannot write the entry"
    lib_emit decision_next "$NEXT" coord/decision.json "$T/decision.json"
fi
lib_emit decision_next "$NEXT" "" ""
