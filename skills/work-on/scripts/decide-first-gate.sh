#!/usr/bin/env bash
# decide-first-gate.sh -- for /work-on, and /execute's decide_first: what koto
# holds for the run's arrival at decide_first, the state in front of every
# covered exit.
#
# A covered exit is one the run used to take straight to done_blocked or
# validation_exit when it could not settle something. The run now arrives at
# decide_first first, and it leaves only once koto holds an attempt for that
# arrival: a deciding one lets it go back to its work or take the exit, an
# undecided one with the question it raised ends it at done_waiting. The
# procedure the session follows there is references/question-procedure.md;
# this script only reads the record and names what it found.
#
# Usage:
#   decide-first-gate.sh <session>                    the attempt_recorded gate
#   decide-first-gate.sh --arrive <session>           decide_first's default action
#   decide-first-gate.sh --from <session>             the decide_from gate
#   decide-first-gate.sh --laps <session>             the decide_laps gate
#   decide-first-gate.sh --record-question <session>  waiting_record's default action
#   decide-first-gate.sh --recorded <session>         waiting_record's gate
#   decide-first-gate.sh --approval <session>         deferral_approval's answer gate
#   decide-first-gate.sh --resume <session>           resume_waiting's decide_resume gate
#   decide-first-gate.sh --answer <session> <identity>
#                                                     the answer with authority,
#                                                     for /execute's park.sh
#
# Only the two default actions, --arrive and --record-question, write to
# context. The gates read it and exit; a gate's output never reaches context.
#
# The arrival. Each edge into decide_first assigns decide_origin, the covered
# state the run left, and koto records that write in the session's context
# history as the transition's. The arrivals are read from that record, never
# from a key the session can rewrite: the run's arrivals are the transition
# writes of decide_origin in this session and every session it continues, the
# newest names the origin, their number is the arrival count, and those with
# the newest's value are the arrivals from that state. --arrive writes
# decide_arrival, <origin>:<count>, the name the session passes as --state to
# `shirabe question attempt` and `raise`, and prints it. Run again on the
# same arrival, it writes the same name, so a tick that fails part-way counts
# nothing twice. A session writing decide_origin itself (writer agent), or a
# succession carrying it (writer koto), adds no arrival.
#
# The gates read the arrival from the same record, not from decide_arrival.
# finalization's deferral_requested edge clears decide_arrival to none; when
# that transition write is newer in this session than its newest arrival,
# there is no arrival, whatever decide_arrival holds now.
#
# A question for the arrival is one whose state is the arrival's name and whose
# raiser is this session or a session it continues: one tied to an undecided
# attempt for the arrival, an open need raised from it, or decide_question
# when it names one.
#
# attempt_recorded (no option) exits:
#   0  an attempt with result decided or provisional is recorded in the
#      session for this arrival, and no question for the arrival is open.
#      In a session rewound to the arrival it waited from (/execute's
#      continuation), whose decide_question was raised for this arrival and
#      has since been answered, the attempt must also cite that answer in
#      its basis, or the gate is at 1.
#   3  a question for the arrival is open, tied to an undecided attempt or
#      an open need; a deciding attempt beside it prints a finding too, since
#      the run can't carry on past its own open question
#   1  neither: one ::koto-finding:: line says what is missing
#   2  the record cannot be read (koto or shirabe missing, below the minimum,
#      or failing); no edge is taken and the run holds
# An attempt counts only when it is in effect, was recorded in this session,
# and its state is this arrival's name. A question answered or withdrawn since
# is not open and does not count.
#
# --record-question removes decide_question, then writes the identity of the
# open question for the arrival into it; when none is open and the value it
# removed names one of the arrival's questions (a session rewound from
# done_waiting), it writes that value back, so decide_first still requires
# the answer to be cited. It exits 0 whether or not one is
# open: koto judges no gate after a failed action, so a question answered or
# withdrawn since `raised` must not hold the run here. 2 when the record
# cannot be read.
#
# --recorded, waiting_record's gate, exits 0 when decide_question names an
# open question for the arrival (on to done_waiting), and 1, with a finding,
# when none is open (back to decide_first, which reads the answer or the
# withdrawal; the arrival is unchanged, since that edge writes no
# decide_origin); 2 when the record cannot be read.
#
# --from exits with the code of the arrival's origin, so decide_first's edges
# can pair it with the submitted outcome: 10 analysis, 11 implementation,
# 12 introspection, 13 task_validation, 14 post_research_validation,
# 15 plan_validation, 16 deferral_approval, /execute's
# 20 worktree_discipline_check, and /scope's 30 hop_brief, 31 hop_prd,
# 32 hop_design, 33 hop_plan and 34 full_run_blocked; 2 when there is no
# arrival or its origin is no covered state.
#
# --laps exits 0 while the arrivals from the origin number at most 3, and 1,
# with a finding, from the fourth: the resume edges need 0.
#
# --approval exits 0 when, for a deferral_approval arrival, a question for the
# arrival has an answer in effect that is one of:
#   - a person's answer in effect that koto reads as verified;
#   - a settle whose basis holds such a person's answer (whether that answer
#     speaks to this deferral is the settling session's judgment; the gate
#     checks only what the settle rests on);
#   - a session's answer from the dispatcher the raiser had when it raised the
#     question, or a session above that one. The dispatcher is the session
#     koto's recorded origin names, a workflow or an anchor (an agent
#     session's own koto session), and koto's record has to show it was the
#     dispatcher before the raise:
#       - named by the raiser's own dispatched-by link, that link sits earlier
#         in its log than the question's escalate entry;
#       - named through the anchor that holds the raiser, the raiser's link to
#         that anchor sits earlier in its log, and that anchor's link to the
#         dispatcher is older than the raise and holds the id of the session
#         that answered. A handed-over run may show both through the run it
#         continues instead.
#     Each link above it must be older than the raise too, and hold the id of
#     the session that answered; the walk up ends at the first anchor. Every
#     session of the lineage newer than the raiser names that dispatcher or
#     none. One dispatcher may have two names: the run links to its
#     coordinator's workflow, and a newer session reads the coordinator's
#     anchor, which held that workflow before the raise.
# and a deciding attempt in this session cites that answer. 1 otherwise, with
# a finding; 2 when the record cannot be read.
#
# Never counted for a deferral, whatever the links say: an answer from the run
# itself, from a session it continues, from a run it is a batch child of, or
# from an anchor that holds any of these, whenever it joined, or that was the
# same agent session before a /clear. A run could otherwise count as its own
# dispatcher.
#
# Nor does a session's answer to a deferral count when the asking agent
# session gave it, or when it was given in an anchor of that agent's, or in a
# workflow such an anchor holds. koto stamps the agent session (its harness id,
# and the anchor in KOTO_ANCHOR) on every entry it makes. The asking one is
# read from the raise and from the raiser's and this session's attempts, the
# answering one from the answer. Two anchors are one agent's when one continues
# the other (after a /clear or a resume), or the same process opened both, as
# their logs record. An answer stamped by an agent session koto doesn't connect
# to the anchor it was given in, or to one that holds the workflow it was given
# in, is refused too: somebody else gave it. An answer with no harness id on it
# never counts in an anchor, which is an agent session's own and whose answers
# koto stamps. In a workflow an answer counts only where above_by_link names
# that workflow, the one rule there was before anchors were read, or where its
# harness id is that of the agent session whose anchor was the first to hold
# the workflow, before the question was raised: one that worked in it later
# may be anybody. The stamp only refuses. A raise or an attempt with none leaves the
# other rules as they are.
# koto passes no harness id to a gate command, so none is read from the
# environment.
# An agent and the subagents it starts share one id, so neither can approve the
# other's deferral: a coordinated /execute run passes a step's deferral up to its own
# dispatcher or to a person, and doesn't answer it.
#
# Which rules a question gets is read from the state koto recorded on it, in
# every mode, never from the mode: a question raised for deferral_approval is
# a deferral, and so is one whose state is missing or names no covered state.
# Any other question is an ordinary one, and a coordinator answers its own
# nodes' ordinary questions, also from the agent session that asked. The run
# itself and the sessions it continues still never count. Any other session's
# answer counts when that session is above the raiser by the sessions' own
# dispatched-by links (above_by_link), or is a dispatcher --approval counts and
# no anchor that holds the run; the agent session behind it isn't looked at. No
# ordinary question's answer approves a deferral: --approval reads only the
# questions raised for the arrival it stands at.
#
# koto keeps an answered question closed: it can't be passed up or answered
# again. After an answer that doesn't count the run raises the question again,
# and the answer to the new one is read on its own.
#
# Refused for a deferral because koto's record doesn't show the dispatcher came
# first: a link as old as the raise, or with a missing or malformed time; a
# dispatcher a launcher corrected or adopted, whose time koto doesn't show; a
# dispatcher koto held no session of when an anchor, or a session above the
# run, was linked to it; and the anchor a coordinator has after it is reopened
# or cleared, which is not the one the link names. So is a session that took the
# dispatcher over: koto's origin of the run still names the one it replaced,
# and its anchor isn't the first that held the dispatching workflow.
# The refusal says who can still answer. Refused because the record is
# incomplete: any session's answer to a deferral once koto no longer holds an
# anchor that held the run or the workflow the answer was given in, or one such
# an anchor continues, or when a chain is too long to walk (WALK_CAP), each with
# a finding. koto's prune never takes an anchor from a live run, so only a
# cleanup by hand leads there. A verified person's answer needs none of this.
#
# What the gate can't prove: a dispatched-by link is a claim a session
# records, and koto records which session a link names, not whether that
# session has authority over the work: a run linked to another worker's
# workflow counts that workflow and the dispatcher above it. Nor does koto
# check the harness id on an entry, which is the one the calling process gave:
# an answer under a made-up or borrowed id reads as that agent session's. A
# workflow opened with no anchor is first held by the first agent session that
# works in it, whoever that is, and koto's record doesn't tell the two apart.
# In a workflow the run's own link names, an answer with no stamp, or
# any answer when no anchor holds the workflow, shows nothing of the agent
# behind it and counts, as it did before anchors were read. Nor does an anchor
# only a stamp names, once koto no longer holds it.
#
# --resume runs at resume_waiting, which entry routes to only when
# decide_question is in context (a run continuing one that stopped to wait),
# so a fresh run never calls it. It exits the origin code of the question's
# state (10 to 16, as --from) once a deciding attempt in this session cites
# the question's answer in its basis, and 1, with a finding, while the
# question is open, after it was withdrawn, when its answer carries no
# authority over the run (as --answer reads it), before the answer is cited,
# or when decide_question names a deferral of another run, or one raised for
# another arrival than the one the run waited at; 2 when the record cannot be
# read. Run directly in a session with no
# decide_question, it exits 0 and calls nothing.
#
# --answer prints the question's answer in effect as <session>:<id> when it
# carries authority over <session>'s run, by the rules above for its kind (a
# verified person's answer, a session answer from the raiser's dispatcher
# linked before the raise, or a settle whose basis holds a verified person's
# answer), and nothing otherwise; it exits 0 either way, and 2 when the record
# cannot be read. When a deferral's answer doesn't count, stderr says why where
# the rules above name a reason, and otherwise who can still answer; for an
# ordinary question's it says nothing. An
# answer from <session>'s own lineage never counts, nor, for a deferral, does
# one from its own agent session in any session (see --approval).
# <session> is the run the answer has to carry authority over: the raiser, or
# for a step's question /execute's run, the step's batch parent. A batch
# child has no dispatcher link of its own, so its question counts its parent's
# dispatcher, never the parent. /execute's park.sh calls it, so the rule has
# one copy.
#
# Nothing here writes a decision. stdout carries the finding or the arrival
# name; koto's and jq's own messages reach stderr unchanged.
set -uo pipefail

LAP_CAP=3

# The most sessions one walk of a chain reads before it gives up.
WALK_CAP=20

SELF_DIR=$(cd "$(dirname "$0")" && pwd -P) || exit 2
ROOT_SELF=$(cd "$SELF_DIR/../../.." && pwd -P) || exit 2

MODE=check
case "${1:-}" in
    --arrive|--from|--laps|--record-question|--recorded|--approval|--resume) MODE="${1#--}"; shift ;;
    --answer) MODE=answer; shift ;;
esac
WF="${1:-}"
IDENTITY=""
if [ "$MODE" = answer ]; then
    IDENTITY="${2:-}"
    if [ -z "$WF" ] || [ -z "$IDENTITY" ] || [ "$#" -ne 2 ]; then
        echo "usage: decide-first-gate.sh --answer <session> <identity>" >&2
        exit 2
    fi
elif [ -z "$WF" ] || [ "$#" -ne 1 ]; then
    echo "usage: decide-first-gate.sh [--arrive|--from|--laps|--record-question|--recorded|--approval|--resume] <session>" >&2
    exit 2
fi

unreadable() {
    echo "decide-first-gate: $*" >&2
    exit 2
}

finding() {
    local line
    line=$(jq -cn --arg m "$1" '{rule_id: "work-on/decide-first", level: "error", message: $m}') || exit 2
    printf '::koto-finding::%s\n' "$line"
    exit 1
}

# The covered states of every template whose decide_first runs this script,
# with the code --from exits with: one table, so the arrival derive() reads and
# the code decide_first's edges pair it with can't name different sets.
# /work-on's seven, /execute's covered exit, then /scope's: a hop's bail, and
# full_run_blocked's abandon.
COVERED_CODES="analysis:10 implementation:11 introspection:12 task_validation:13
post_research_validation:14 plan_validation:15 deferral_approval:16
worktree_discipline_check:20
hop_brief:30 hop_prd:31 hop_design:32 hop_plan:33 full_run_blocked:34"
COVERED=$(printf '%s\n' $COVERED_CODES | sed 's/:.*//')

code_of() {
    local e
    for e in $COVERED_CODES; do
        [ "${e%%:*}" = "$1" ] && { echo "${e#*:}"; return 0; }
    done
    return 1
}

need_tools() {
    command -v jq > /dev/null || unreadable "jq is not on PATH"
    local out
    out=$(env -u KOTO_FLOOR bash "$ROOT_SELF/scripts/assert-koto-floor.sh" 2>&1) \
        || unreadable "koto is below shirabe's minimum: $(printf '%s\n' "$out" | tail -n 1)"
    command -v shirabe > /dev/null || unreadable "shirabe is not on PATH"
    shirabe question precedent --help > /dev/null \
        || unreadable "this shirabe has no 'question precedent'; the session needs the shirabe this plugin ships"
}

# ctx <key>: the context value, or empty when the key is absent or holds the
# literal none an edge clears it with. `koto context exists` exits 1 for an
# absent key; any other failure is koto trouble, and the gate fails closed.
ctx() {
    local rc=0 v
    koto context exists "$WF" "$1" > /dev/null || rc=$?
    case "$rc" in
        0)
            v=$(koto context get "$WF" "$1") || unreadable "could not read context key $1"
            [ "$v" = none ] && v=""
            printf '%s' "$v"
            ;;
        1) ;;
        *) unreadable "koto context exists $WF $1 failed with exit $rc; read koto's message above" ;;
    esac
}

put() {
    printf '%s' "$2" | koto context add "$WF" "$1" > /dev/null || unreadable "could not write context key $1"
}

# attempts: the session's own attempts in effect, as JSON lines.
attempts() {
    local raw
    raw=$(koto decisions attempts --in="$WF") || unreadable "koto decisions attempts --in=$WF failed"
    printf '%s\n' "$raw" | jq -c --arg s "$WF" '.attempts[]? | select(.session == $s and .status == "in-effect")' \
        || unreadable "could not read the attempts of $WF"
}

# history <identity>: the question's history, or the gate fails closed.
history() {
    koto decisions history -- "$1" || unreadable "koto decisions history $1 failed"
}

# show <session> <id>: one decision, or the gate fails closed.
show() {
    koto decisions show -- "$1" "$2" || unreadable "koto decisions show $1 $2 failed"
}

# predecessor_of <session>: the session it continues, or nothing.
predecessor_of() {
    koto session hierarchy --json "$1" | jq -r '.predecessor // empty' \
        || unreadable "koto session hierarchy $1 failed"
}

# lineage [<session>]: the session, this one by default, and every session it
# continues, one per line.
lineage() {
    local s=${1:-$WF} p i=0
    while [ -n "$s" ] && [ "$i" -lt "$WALK_CAP" ]; do
        printf '%s\n' "$s"
        p=$(predecessor_of "$s") || exit 2
        s=$p
        i=$((i + 1))
    done
}

# whole_lineage [<session>]: the lineage, or 3 when it is longer than the walk.
whole_lineage() {
    local l p
    l=$(lineage "${1:-$WF}") || exit 2
    if [ "$(printf '%s\n' "$l" | wc -l)" -ge "$WALK_CAP" ]; then
        p=$(predecessor_of "$(printf '%s\n' "$l" | tail -n 1)") || exit 2
        [ -z "$p" ] || return 3
    fi
    printf '%s\n' "$l"
}

# sha <text>: the text's sha256, as `koto context history` hashes a value.
sha() {
    if command -v sha256sum > /dev/null; then
        printf '%s' "$1" | sha256sum | cut -d' ' -f1
    else
        printf '%s' "$1" | shasum -a 256 | cut -d' ' -f1
    fi
}

# writes <session> <key>: the writes an edge's context_assignments made to the
# key in the session (writer transition), as "<seq> <hash>" lines, oldest
# first.
writes() {
    local h
    h=$(koto context history "$1" "$2") || unreadable "koto context history $1 $2 failed"
    printf '%s\n' "$h" | jq -r '.[] | select(.writer == "transition") | "\(.seq) \(.hash)"' \
        || unreadable "could not read the history of $2 in $1"
}

# derive: the run's arrivals, from koto's record (see the header). Sets ORIGIN
# (the newest arrival's covered state, empty when its value names none), N
# (the run's arrivals), LAPS (those from ORIGIN) and ARRIVAL (<ORIGIN>:<N>,
# empty when there is none or this session cleared it since).
derive() {
    local lin l w all="" newest="" own=0 clear=0 o
    command -v jq > /dev/null || unreadable "jq is not on PATH"
    lin=$(lineage) || exit 2
    for l in $lin; do
        w=$(writes "$l" decide_origin) || exit 2
        [ -n "$w" ] || continue
        all="$all$w
"
        [ -n "$newest" ] || newest=$(printf '%s\n' "$w" | tail -n 1)
        [ "$l" = "$WF" ] && own=${newest%% *}
    done
    N=$(printf '%s' "$all" | awk 'NF { n++ } END { print n + 0 }')
    LAPS=$(printf '%s' "$all" | awk -v h="${newest#* }" 'NF && $2 == h { n++ } END { print n + 0 }')
    ORIGIN=""
    for o in $COVERED; do
        [ "$(sha "$o")" = "${newest#* }" ] && ORIGIN=$o
    done
    w=$(writes "$WF" decide_arrival) || exit 2
    clear=$(printf '%s\n' "$w" | awk -v h="$(sha none)" 'NF && $2 == h { s = $1 } END { print s + 0 }')
    ARRIVAL=""
    if [ -n "$ORIGIN" ] && [ "$clear" -le "$own" ]; then
        ARRIVAL="$ORIGIN:$N"
    fi
}

# dispatcher_of <session>: koto's recorded origin of the session, as
# "<dispatcher> <via> <changed_by>", with - for a field koto leaves out;
# nothing when it records no dispatcher, or there is no such session. <via> is
# the anchor the origin was read through: the anchor that holds the run (its
# KOTO_ANCHOR), or the session itself when it is an anchor. It is - when the
# session's own dispatched-by link names the dispatcher. An origin koto could
# not record but knows the name of reads "<name> - unrecorded".
dispatcher_of() {
    local out rc=0
    out=$(koto session origin "$1") || rc=$?
    case "$rc" in
        0) ;;
        2) return 0 ;;
        *) unreadable "koto session origin $1 failed with exit $rc" ;;
    esac
    printf '%s\n' "$out" | jq -r '
        if .origin.state == "dispatched" and (.origin.dispatcher // "") != "" then
            "\(.origin.dispatcher) \(.via // "-") \(.origin.changed_by // "-")"
        elif .origin.state == "unrecorded" and (.origin.named // "") != "" then
            "\(.origin.named) - unrecorded"
        else empty end' \
        || unreadable "could not read the origin of $1"
}

# link_first <session> <link> <field>: the seq or timestamp of the first write
# of the session's koto/links/<link>, or nothing when it has none.
link_first() {
    local h
    h=$(koto context history "$1" "koto/links/$2") || unreadable "koto context history $1 for its link $2 failed"
    printf '%s\n' "$h" | jq -r --arg f "$3" '.[0][$f] // empty | tostring' || unreadable "could not read $1's link $2"
}

# The one form koto writes a time in. Two times in it compare as text.
TIME_FORM='^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$'

# linked_before <session> <link> <time> [<seq>]: koto's record shows the link
# was written before the raise. With <seq>, the raise's position in this same
# session's log, by position; else by time, where an equal, missing or
# malformed time shows nothing.
linked_before() {
    local v
    if [ -n "${4:-}" ]; then
        v=$(link_first "$1" "$2" seq) || exit 2
        case "$v" in ''|*[!0-9]*) return 1 ;; esac
        [ "$v" -lt "$4" ]
        return
    fi
    v=$(link_first "$1" "$2" timestamp) || exit 2
    [[ "$v" =~ $TIME_FORM ]] && [[ "$3" =~ $TIME_FORM ]] && [[ "$v" < "$3" ]]
}

# link_id <session> <dispatcher>: the id of the dispatcher's session koto put
# in the link, or nothing when koto held no session of that name then.
link_id() {
    koto context get "$1" "koto/links/dispatched-by/$2" | jq -r '.session_id // empty' \
        || unreadable "could not read $1's link to $2"
}

# dispatcher_at <session> <time> [<seq>] [named]: the session's dispatcher,
# when koto's record shows it was the dispatcher before the raise, as
# "<dispatcher> <session id>"; nothing otherwise, and "! too-long" when the
# chain is longer than the walk.
#
# Named by the session's own link: that link came first. With `named`, for the
# run's own dispatcher, the name is enough and the id is -; above the run the
# link has to hold an id.
# Named through the anchor that holds the run: that anchor held the run, and
# was itself linked to the dispatcher, before the raise. The id is the one
# koto put in that link, which is null when koto held no session of that name
# as it wrote it: nothing then shows a session of that name is the dispatcher.
# Where the run took the dispatcher over with a run it continues
# (changed_by: continues), the holding anchor may have no such link, and the
# continued run has to show it instead. A dispatcher a launcher corrected or
# adopted has no time koto shows, so it never counts.
dispatcher_at() {
    local s=$1 t=$2 e=${3:-} named=${4:-} want="" o d via by id p i=0
    while [ "$i" -lt "$WALK_CAP" ]; do
        o=$(dispatcher_of "$s") || exit 2
        [ -n "$o" ] || return 0
        read -r d via by <<< "$o"
        [ -z "$want" ] || [ "$d" = "$want" ] || return 0
        case "$by" in -|continues) ;; *) return 0 ;; esac
        if [ "$via" = - ]; then
            linked_before "$s" "dispatched-by/$d" "$t" "$e" || return 0
            id=-
            [ -n "$named" ] || id=$(link_id "$s" "$d") || exit 2
            [ -n "$id" ] && printf '%s %s\n' "$d" "$id"
            return 0
        fi
        # An anchor: the walk up stops here.
        [ "$via" != "$s" ] || return 0
        linked_before "$s" "held-by/$via" "$t" "$e" || return 0
        if linked_before "$via" "dispatched-by/$d" "$t"; then
            id=$(link_id "$via" "$d") || exit 2
            [ -n "$id" ] && printf '%s %s\n' "$d" "$id"
            return 0
        fi
        [ "$by" = continues ] || return 0
        p=$(predecessor_of "$s") || exit 2
        [ -n "$p" ] && linked_before "$s" "continues/$p" "$t" "$e" || return 0
        want=$d
        s=$p
        e=""
        i=$((i + 1))
    done
    echo "! too-long"
}

# peers <session> <kind>: the sessions its links of the kind name, one per
# line.
peers() {
    local k
    k=$(koto context list "$1" --prefix "koto/links/$2/") || unreadable "koto context list $1 failed"
    printf '%s\n' "$k" | jq -r --arg p "koto/links/$2/" '.[] | select(startswith($p)) | .[($p | length):]' \
        || unreadable "could not read the $2 links of $1"
}

# parent_of <session>: the batch parent koto spawned the session under, or
# nothing.
parent_of() {
    local out
    out=$(koto session hierarchy --json "$1") || unreadable "koto session hierarchy $1 failed"
    printf '%s\n' "$out" | jq -r --arg s "$1" \
        '[.members[]? | select(.name == $s) | .joined_by[]? | select(.via == "parent_workflow" and .holder == $s and .named != $s) | .named][0] // empty' \
        || unreadable "could not read the hierarchy of $1"
}

# above_at_raise <identity>: the sessions above the run whose session answer to
# the question counts, one "<session> <session id>" per line, the id - where
# the name is all koto's record gives (see --approval in the header): the
# raiser's dispatcher, linked before the question was raised, then each
# dispatcher above it linked before the raise, up to the first anchor; nothing
# when the raiser had no dispatcher then, or a newer session of the lineage
# names another. A batch child (an /execute step) has no dispatcher link of
# its own: its question is read against its parent run's dispatcher, linked
# before the raise by timestamp, since the two sessions' log positions don't
# compare. A child under an anchor reads that anchor's dispatcher as its
# origin, which may be the session that runs the parent, so that origin is
# never used while the child has a parent; nor is one koto couldn't record.
# The parent run itself is never among them. "! too-long" ends the list when
# the chain above is longer than the walk.
above_at_raise() {
    local h r t shown e base o d via by lin l s i p up held dh a
    h=$(history "$1") || exit 2
    r=$(printf '%s\n' "$h" | jq -r '.raiser.name // empty')
    t=$(printf '%s\n' "$h" | jq -r '[.entries[]? | select(.entry == "raise")][0].time // empty')
    [ -n "$r" ] && [ -n "$t" ] || unreadable "the history of $1 names no raiser or raise time"
    o=$(dispatcher_of "$r") || exit 2
    read -r d via by <<< "$o"
    base=$r
    if [ -z "$d" ] || [ "$via" != - ] || [ "$by" = unrecorded ]; then
        p=$(parent_of "$r") || exit 2
        [ -z "$p" ] || base=$p
    fi
    e=""
    if [ "$base" = "$r" ]; then
        [ -n "$d" ] || return 0
        shown=$(show "$r" "${1##*/}") || exit 2
        e=$(printf '%s\n' "$shown" | jq -r '.decision.log_seq // empty')
        case "$e" in ''|*[!0-9]*) unreadable "the escalate entry of $1 has no log position" ;; esac
    fi
    up=$(dispatcher_at "$base" "$t" "$e" named) || exit 2
    [ -n "$up" ] || return 0
    [ "$up" != "! too-long" ] || { printf '%s\n' "$up"; return 0; }
    d=${up%% *}
    # A run linked to its coordinator's run, and held by a worker of that
    # coordinator's anchor, has two names for one dispatcher. Another worker
    # that continues it may read the second, which is no change. That anchor
    # has to have held the coordinator's run before the raise: another one's
    # run is another dispatcher.
    held=""
    p=$(peers "$base" held-by) || exit 2
    dh=$(peers "$d" held-by) || exit 2
    for a in $p; do
        o=$(dispatcher_of "$a") || exit 2
        [ -n "$o" ] || continue
        s=${o%% *}
        in_lines "$s" "$dh" && linked_before "$d" "held-by/$s" "$t" || continue
        linked_before "$base" "held-by/$a" "$t" "$e" && linked_before "$a" "dispatched-by/$s" "$t" && held="$held$s
"
    done
    lin=$(lineage) || exit 2
    for l in $lin; do
        [ "$l" = "$r" ] && break
        o=$(dispatcher_of "$l") || exit 2
        [ -n "$o" ] || continue
        read -r s via by <<< "$o"
        [ "$s" = "$d" ] || { [ "$via" != - ] && in_lines "$s" "$held"; } || return 0
    done
    printf '%s\n' "$up"
    i=0
    while [ "$i" -lt "$WALK_CAP" ]; do
        up=$(dispatcher_at "$d" "$t") || exit 2
        [ -n "$up" ] || return 0
        printf '%s\n' "$up"
        [ "$up" != "! too-long" ] || return 0
        d=${up%% *}
        i=$((i + 1))
    done
    echo "! too-long"
}

# linked_dispatcher <session>: the dispatcher the session's own dispatched-by
# link names, as koto's recorded origin reads it, or nothing.
linked_dispatcher() {
    local out rc=0
    out=$(koto session origin "$1") || rc=$?
    case "$rc" in
        0) ;;
        2) return 0 ;;
        *) unreadable "koto session origin $1 failed with exit $rc" ;;
    esac
    printf '%s\n' "$out" | jq -r 'select(.origin.state == "dispatched" and .origin.dispatcher_kind == "workflow") | .origin.dispatcher // empty' \
        || unreadable "could not read the origin of $1"
}

# above_by_link <identity>: for an ordinary question, the sessions above the
# run by the sessions' own links alone, one per line: the raiser's dispatcher,
# or its parent run's for a batch child, linked before the raise, then each
# one above it linked before the raise. Nothing when a newer session of the
# lineage links to another. It asks less of a link than above_at_raise, which
# a deferral is held to: no session id, and a chain longer than the walk
# counts as far as the walk goes.
above_by_link() {
    local h r t shown e d first lin l s i p
    h=$(history "$1") || exit 2
    r=$(printf '%s\n' "$h" | jq -r '.raiser.name // empty')
    t=$(printf '%s\n' "$h" | jq -r '[.entries[]? | select(.entry == "raise")][0].time // empty')
    [ -n "$r" ] && [ -n "$t" ] || unreadable "the history of $1 names no raiser or raise time"
    d=$(linked_dispatcher "$r") || exit 2
    if [ -n "$d" ]; then
        shown=$(show "$r" "${1##*/}") || exit 2
        e=$(printf '%s\n' "$shown" | jq -r '.decision.log_seq // empty')
        case "$e" in ''|*[!0-9]*) unreadable "the escalate entry of $1 has no log position" ;; esac
        first=$(link_first "$r" "dispatched-by/$d" seq) || exit 2
        case "$first" in ''|*[!0-9]*) return 0 ;; esac
        [ "$first" -lt "$e" ] || return 0
    else
        p=$(parent_of "$r") || exit 2
        [ -n "$p" ] || return 0
        d=$(linked_dispatcher "$p") || exit 2
        [ -n "$d" ] || return 0
        first=$(link_first "$p" "dispatched-by/$d" timestamp) || exit 2
        [ -n "$first" ] && [[ "$first" < "$t" ]] || return 0
    fi
    lin=$(lineage) || exit 2
    for l in $lin; do
        [ "$l" = "$r" ] && break
        s=$(linked_dispatcher "$l") || exit 2
        [ -z "$s" ] || [ "$s" = "$d" ] || return 0
    done
    printf '%s\n' "$d"
    s=$d
    i=0
    while [ "$i" -lt "$WALK_CAP" ]; do
        d=$(linked_dispatcher "$s") || exit 2
        [ -n "$d" ] || break
        first=$(link_first "$s" "dispatched-by/$d" timestamp) || exit 2
        [ -n "$first" ] && [[ "$first" < "$t" ]] || break
        printf '%s\n' "$d"
        s=$d
        i=$((i + 1))
    done
}

# family <session>: an anchor's name without the -s<n> koto adds when the same
# agent session opens it again; any other name as it is.
family() {
    case "$1" in
        anchor-*) printf '%s\n' "$1" | sed 's/-s[0-9][0-9]*$//' ;;
        *) printf '%s\n' "$1" ;;
    esac
}

# held <session>: koto holds a session of that name.
held() {
    local rc=0
    koto session origin "$1" > /dev/null || rc=$?
    case "$rc" in
        0) return 0 ;;
        2) return 1 ;;
        *) unreadable "koto session origin $1 failed with exit $rc" ;;
    esac
}

# is_anchor <session>: koto reads the session as an anchor, whose origin is
# read through itself.
is_anchor() {
    local out rc=0
    out=$(koto session origin "$1") || rc=$?
    case "$rc" in
        0) ;;
        2) return 1 ;;
        *) unreadable "koto session origin $1 failed with exit $rc" ;;
    esac
    printf '%s\n' "$out" | jq -e --arg s "$1" '.via == $s' > /dev/null || rc=$?
    case "$rc" in
        0) return 0 ;;
        1) return 1 ;;
        *) unreadable "could not read the origin of $1" ;;
    esac
}

# own_sessions <raiser>: every session whose answer is the run answering
# itself, one per line, an anchor by its name and by its family: this session,
# the raiser and the runs it is a batch child of, each with the sessions it
# continues, and every anchor that holds one of them, whenever it joined. An
# anchor opened after a /clear links to the agent's earlier anchor beside its
# dispatcher, so a holding anchor's links to anything but the dispatcher koto
# reads for it count too. "! removed" is a line of its own when koto no longer
# holds one of those anchors, whose links are then unknown. 3 when a chain is
# longer than the walk.
own_sessions() {
    local runs s p i=0 todo="" seen="" a o d next links
    runs=$(whole_lineage) || return $?
    s=$1
    while [ -n "$s" ]; do
        [ "$i" -lt "$WALK_CAP" ] || return 3
        p=$(whole_lineage "$s") || return $?
        runs="$runs
$p"
        s=$(parent_of "$s") || exit 2
        i=$((i + 1))
    done
    runs=$(printf '%s\n' "$runs" | sort -u)
    printf '%s\n' "$runs"
    for s in $runs; do
        p=$(peers "$s" held-by) || exit 2
        todo="$todo $p"
    done
    i=0
    while has_words "$todo"; do
        [ "$i" -lt "$WALK_CAP" ] || return 3
        next=""
        for a in $todo; do
            in_lines "$a" "$seen" && continue
            seen="$seen$a
"
            printf '%s\n' "$a"
            family "$a"
            if ! held "$a"; then
                echo "! removed"
                continue
            fi
            o=$(dispatcher_of "$a") || exit 2
            d=${o%% *}
            links=$(peers "$a" dispatched-by) || exit 2
            for p in $links; do
                [ "$p" = "$d" ] || next="$next $p"
            done
        done
        todo=$next
        i=$((i + 1))
    done
}

in_lines() {
    grep -Fx -- "$1" > /dev/null <<< "$2"
}

# has_words <text>: the text holds something but white space.
has_words() {
    [ -n "$(printf '%s' "$1" | tr -d ' \n')" ]
}

# meet <lines> <lines>: the two share a line, "! removed" aside.
meet() {
    local l
    while IFS= read -r l; do
        [ -n "$l" ] && [ "$l" != "! removed" ] && in_lines "$l" "$2" && return 0
    done <<< "$1"
    return 1
}

# STAMP: the agent session koto stamped on an entry, as the names of its
# anchors, one per line: the one its harness id gives, then the one it named.
STAMP='def v: (.value? // "") | select(type == "string" and . != "" and . != "unknown");
    .decider | ((.harness | v | "anchor-" + .), (.anchor | v))'

# harness_of <answer>: the harness id koto stamped on it, or nothing.
harness_of() {
    printf '%s\n' "$1" | jq -r '.decision.decider.harness.value? // "" | strings | select(. != "unknown")' \
        || unreadable "could not read who gave the answer"
}

# askers <question history> <raiser>: the agent sessions that asked, as STAMP
# prints them: those that made the raise and the raiser's attempts, and this
# session's.
askers() {
    local raw
    printf '%s\n' "$1" | jq -r --arg r "$2" \
        ".entries[]? | select(.session == \$r and (.entry == \"raise\" or .entry == \"attempt\")) | $STAMP" \
        || unreadable "could not read who asked"
    raw=$(koto decisions attempts --in="$WF") || unreadable "koto decisions attempts --in=$WF failed"
    printf '%s\n' "$raw" | jq -r --arg s "$WF" ".attempts[]? | select(.session == \$s) | $STAMP" \
        || unreadable "could not read the attempts of $WF"
}

# agent_of <anchors>: what koto records of the agent sessions the anchors
# belong to, one per line: each anchor and the ones it continues, by name and
# by family, and "process <digest>" for each process that opened one. Read
# from each anchor's own log, or, when this host has none, from its links,
# where the one to anything but its dispatcher is the anchor it continues.
# "! removed" is a line of its own when koto no longer holds an anchor one of
# them continues: what else it recorded of the agent went with it. 3 when a
# chain is longer than the walk.
agent_of() {
    local todo=$1 seen="" next a dir log got o links p i=0
    while has_words "$todo"; do
        [ "$i" -lt "$WALK_CAP" ] || return 3
        next=""
        for a in $todo; do
            in_lines "$a" "$seen" && continue
            seen="$seen$a
"
            printf '%s\n' "$a"
            family "$a"
            if ! held "$a"; then
                # One given may only be a name a stamp makes; one reached from
                # another anchor's record was there.
                [ "$i" -eq 0 ] || echo "! removed"
                continue
            fi
            is_anchor "$a" || continue
            dir=$(koto session dir "$a") || unreadable "koto session dir $a failed"
            log="$dir/koto-$a.state.jsonl"
            if [ -f "$log" ]; then
                # koto ends every record with a newline. A last line without
                # one is cut off, and may be what connects two anchors.
                [ -s "$log" ] && [ -z "$(tail -c 1 "$log")" ] || unreadable "the log of $a ends in the middle of a record"
                got=$(jq -Rr 'fromjson? | objects | select(.type == "anchor_started") | .payload
                    | (.process | strings | "process " + .), (.predecessor | strings)' "$log") \
                    || unreadable "could not read the log of $a"
                printf '%s\n' "$got" | grep '^process '
                next="$next $(printf '%s\n' "$got" | grep -v '^process ')"
            else
                o=$(dispatcher_of "$a") || exit 2
                links=$(peers "$a" dispatched-by) || exit 2
                for p in $links; do
                    [ "$p" = "${o%% *}" ] || next="$next $p"
                done
            fi
        done
        todo=$next
        i=$((i + 1))
    done
}

# by_another <answer> <session> <question history> <raiser> <own sessions>: 0
# when koto's record lets the answer be another agent session's than the one
# that asked. 4 when it is the asking one's: its stamp, the anchor it was given
# in, or an anchor that holds the workflow it was given in, is the asking agent
# session's or an anchor's that holds the run. 5 when it is stamped by an agent
# session koto doesn't connect to that anchor. 6 when koto no longer holds an
# anchor that held the workflow, or one that any of these continues, so the
# record can't tell. 7 when it was given in an anchor with no harness id on
# it. 3 when a chain is longer than the walk. A workflow no anchor holds is
# judged by the stamp alone here, and by dispatcher_gave after it.
by_another() {
    local mine by at there typist="" p
    mine=$(askers "$3" "$4") || exit 2
    mine=$(agent_of "$mine $(printf '%s\n' "$5" | grep '^anchor-')") || return $?
    at=$2
    is_anchor "$2" || at=$(peers "$2" held-by) || exit 2
    there=$(agent_of "$at") || return $?
    meet "$there" "$mine" && return 4
    by=$(printf '%s\n' "$1" | jq -r ".decision | $STAMP") || unreadable "could not read who gave the answer in $2"
    if [ -n "$by" ]; then
        typist=$(agent_of "$by") || return $?
        meet "$typist" "$mine" && return 4
    fi
    in_lines "! removed" "$mine
$there
$typist" && return 6
    for p in $at; do
        held "$p" || return 6
    done
    # The name of the anchor alone won't do: it is the caller's.
    if is_anchor "$2"; then
        by=$(harness_of "$1") || exit 2
        [ -n "$by" ] || return 7
        by="anchor-$by"
    fi
    [ -n "$by" ] && [ -n "$there" ] || return 0
    # The harness id, where there is one: an anchor's name is the caller's.
    typist=$(agent_of "${by%%$'\n'*}") || return $?
    meet "$typist" "$there" || return 5
    return 0
}

# first_holder <workflow>: the anchor whose held-by link was the first koto
# wrote in the workflow, by the position in its log. Nothing when no anchor
# holds it, or when a link's position is missing or another link has it too.
first_holder() {
    local p a n low="" name=""
    p=$(peers "$1" held-by) || exit 2
    for a in $p; do
        n=$(link_first "$1" "held-by/$a" seq) || exit 2
        case "$n" in ''|*[!0-9]*) return 0 ;; esac
        if [ -z "$low" ] || [ "$n" -lt "$low" ]; then
            low=$n name=$a
        elif [ "$n" -eq "$low" ]; then
            name=""
        fi
    done
    printf '%s\n' "$name"
}

# dispatcher_gave <answer> <session> <question history> <identity>: whether a
# deferral's answer, given in one of the sessions above the run and by another
# agent session than the asking one, was the dispatcher's to give. There are
# two ways to a yes, the two `return 0` lines below, and anything
# else is refused, so a case nobody thought of ends refused:
#   1. koto connects the answer's harness id to the anchor it was given in, or
#      to the first one that held the workflow it was given in, before the
#      raise;
#   2. above_by_link names that workflow, the one rule there was before
#      anchors were read.
# 7 when the answer has no harness id, 9 when koto doesn't connect it to that
# anchor, 3 when a chain is longer than the walk.
dispatcher_gave() {
    local by t up first theirs typist
    by=$(harness_of "$1") || exit 2
    t=$(printf '%s\n' "$3" | jq -r '[.entries[]? | select(.entry == "raise")][0].time // empty') \
        || unreadable "could not read when $4 was raised"
    if is_anchor "$2"; then
        first=$2
    else
        first=$(first_holder "$2") || exit 2
        [ -z "$first" ] || linked_before "$2" "held-by/$first" "$t" || first=""
    fi
    if [ -n "$by" ] && [ -n "$first" ]; then
        theirs=$(agent_of "$first") || return $?
        typist=$(agent_of "anchor-$by") || return $?
        meet "$typist" "$theirs" && return 0
    fi
    up=$(above_by_link "$4") || exit 2
    in_lines "$2" "$up" && return 0
    [ -n "$by" ] || return 7
    return 9
}

# questions <arrival>: the identities of the questions for the arrival, one
# per line, whatever their standing.
questions() {
    local arrival=$1 rows q h lin
    lin=$(lineage) || exit 2
    {
        printf '%s\n' "$ALL" | jq -r --arg a "$arrival" 'select(.state == $a and .result == "undecided") | .questions[]?' \
            || unreadable "could not read the attempts"
        rows=$(koto decisions list "$WF" --format v1 --kind escalate) || unreadable "koto decisions list $WF failed"
        printf '%s\n' "$rows" | jq -r --arg a "$arrival" \
            '.decisions[]? | select(.decision.subject.state == $a) | "\(.decision.session.id)/\(.id)"' \
            || unreadable "could not read the questions of $WF"
        q=$(ctx decide_question) || exit 2
        [ -z "$q" ] || printf '%s\n' "$q"
    } | sort -u | while read -r q; do
        [ -n "$q" ] || continue
        h=$(history "$q") || exit 2
        if printf '%s\n' "$h" | jq -e --arg a "$arrival" '.question.state == $a' > /dev/null \
            && in_lines "$(printf '%s\n' "$h" | jq -r '.raiser.name // empty')" "$lin"; then
            printf '%s\n' "$q"
        fi
    done
}

is_open() {
    local h
    h=$(history "$1") || exit 2
    printf '%s\n' "$h" | jq -e '.open == true' > /dev/null
}

# person_answer <session> <id>: the entry is a person's answer in effect that
# koto reads as verified.
person_answer() {
    local s
    s=$(show "$1" "$2") || exit 2
    printf '%s\n' "$s" | jq -e '((.reading // .decision.reading) == "verified")
        and (.decision.decider.kind == "person")
        and (.status == null or .status == "in-effect")' > /dev/null
}

# is_deferral <question history>: the question is held to a deferral's rules:
# its recorded state is deferral_approval's, or can't be read, or names no
# covered state. Only a state known to be another one's makes it ordinary.
is_deferral() {
    local state
    state=$(printf '%s\n' "$1" | jq -r '.question.state // empty | strings') || return 0
    state=${state%%:*}
    [ "$state" != deferral_approval ] || return 0
    ! code_of "$state" > /dev/null
}

# authoritative_answer <identity>: the question's answer in effect as
# <session>:<id>, when it carries authority over this run; nothing otherwise.
# For a deferral's answer that doesn't, 3 to 7 and 9 for the reasons refusal()
# names and 8 for any other; an ordinary question's returns 0 either way.
authoritative_answer() {
    local h s id kind outcome shown b bs up own sid lin deferral="" no=0 rc=0
    h=$(history "$1") || exit 2
    s=$(printf '%s\n' "$h" | jq -r '.answer.session // empty')
    id=$(printf '%s\n' "$h" | jq -r '.answer.id // empty')
    outcome=$(printf '%s\n' "$h" | jq -r '.answer.outcome // empty')
    [ -n "$s" ] && [ -n "$id" ] || return 0
    is_deferral "$h" && deferral=yes no=8
    shown=$(show "$s" "$id") || exit 2
    printf '%s\n' "$shown" | jq -e '.status == null or .status == "in-effect"' > /dev/null || return "$no"
    case "$outcome" in
        answered)
            if person_answer "$s" "$id"; then
                printf '%s:%s\n' "$s" "$id"
                return 0
            fi
            kind=$(printf '%s\n' "$shown" | jq -r '.decision.decider.kind // empty')
            [ "$kind" = session ] || return "$no"
            if [ -z "$deferral" ]; then
                lin=$(lineage) || exit 2
                in_lines "$s" "$lin" && return 0
                up=$(above_by_link "$1") || exit 2
                if in_lines "$s" "$up"; then
                    printf '%s:%s\n' "$s" "$id"
                    return 0
                fi
            fi
            b=$(printf '%s\n' "$h" | jq -r '.raiser.name // empty')
            own=$(own_sessions "$b") || rc=$?
            case "$rc" in 0) ;; 3) [ -z "$deferral" ] || return 3; return 0 ;; *) exit 2 ;; esac
            # By its name and by its family: a workflow may be named as koto
            # names an anchor opened again.
            in_lines "$s" "$own" && return "$no"
            in_lines "$(family "$s")" "$own" && return "$no"
            if [ -n "$deferral" ]; then
                in_lines "! removed" "$own" && return 6
                by_another "$shown" "$s" "$h" "$b" "$own" || rc=$?
                case "$rc" in 0) ;; 3|4|5|6|7) return "$rc" ;; *) exit 2 ;; esac
            fi
            up=$(above_at_raise "$1") || exit 2
            sid=$(printf '%s\n' "$shown" | jq -r '.decision.session.id // empty')
            if in_lines "$s -" "$up" || { [ -n "$sid" ] && in_lines "$s $sid" "$up"; }; then
                if [ -n "$deferral" ]; then
                    dispatcher_gave "$shown" "$s" "$h" "$1" || rc=$?
                    case "$rc" in 0) ;; 3|7|9) return "$rc" ;; *) exit 2 ;; esac
                fi
                printf '%s:%s\n' "$s" "$id"
                return 0
            fi
            [ -z "$deferral" ] || ! in_lines "! too-long" "$up" || return 3
            ;;
        settled)
            bs=$(printf '%s\n' "$shown" | jq -r '.decision.basis[]? | "\(.session):\(.id)"') \
                || unreadable "could not read the basis of $s:$id"
            for b in $bs; do
                if person_answer "${b%%:*}" "${b#*:}"; then
                    printf '%s:%s\n' "$s" "$id"
                    return 0
                fi
            done
            ;;
    esac
    return "$no"
}

# Who can still answer a deferral, for a refusal's text.
WHO="who can still answer: a verified person, or the dispatcher the run had when it raised the question, with an answer stamped by an agent session koto connects to it; a session that took that dispatcher over doesn't count"

# refusal <code> <identity>: why the question's answer doesn't count, for the
# codes authoritative_answer returns, and that the question has to be raised
# again, since koto keeps an answered one closed.
refusal() {
    case "$1" in
        3) echo "the chain of sessions behind $2 is too long to walk (more than $WALK_CAP), so no session's answer to it counts: raise the question again, since it needs a verified person's answer" ;;
        4) echo "koto records the answer to $2 as given by the agent session that asked, or in a session of its own, so it approves nothing: raise the question again, since it needs the answer of the run's dispatcher, or, when that is this same agent session's, of the dispatcher above it, or of a verified person" ;;
        5) echo "koto recorded nothing that connects the agent session that answered $2 to the session it answered in, so nothing shows the dispatcher gave that answer: raise the question again; $WHO" ;;
        6) echo "koto no longer holds an anchor its record names for the run or for the session that answered, so it can't show that another agent session answered $2: raise the question again, since it needs a verified person's answer" ;;
        7) echo "the answer to $2 was given in an anchor, or in a workflow the run's own links don't name, and koto recorded no agent session on it, so nothing shows the dispatcher gave it: raise the question again; $WHO" ;;
        9) echo "koto's record doesn't show that the agent session that answered $2 was the first to hold the workflow it answered in, before the question was raised, and the run's own links don't name that workflow, so nothing shows the dispatcher gave that answer: raise the question again; $WHO" ;;
    esac
}

# answer_of <identity>: authoritative_answer in $ANSWER; when a deferral's
# answer doesn't count, $DEFERRAL is set, and $WHY to the reason, where there
# is one to give. An ordinary question's sets neither.
answer_of() {
    local rc=0
    WHY="" DEFERRAL=""
    ANSWER=$(authoritative_answer "$1") || rc=$?
    case "$rc" in
        0) ;;
        3|4|5|6|7|9) ANSWER="" DEFERRAL=yes WHY=$(refusal "$rc" "$1") ;;
        8) ANSWER="" DEFERRAL=yes ;;
        *) exit 2 ;;
    esac
}

# basis_of <attempt id>: the attempt's basis as <session>:<id> lines.
basis_of() {
    local s
    s=$(show "$WF" "$1") || exit 2
    printf '%s\n' "$s" | jq -r '.decision.basis[]? | "\(.session):\(.id)"' || unreadable "could not read the basis of $1"
}

deciding() {
    jq -c 'select(.result == "decided" or .result == "provisional")'
}

# cited <entry>: a deciding attempt in this session cites the entry.
cited() {
    local a as b bs
    as=$(printf '%s\n' "$ALL" | deciding | jq -r '.id') || unreadable "could not read the attempts"
    for a in $as; do
        bs=$(basis_of "$a") || exit 2
        for b in $bs; do
            [ "$b" = "$1" ] && return 0
        done
    done
    return 1
}

if ! command -v koto > /dev/null; then
    unreadable "koto is not on the PATH koto runs this gate with; every /work-on run holds here until it is"
fi

case "$MODE" in
arrive)
    derive
    [ -n "$ORIGIN" ] || unreadable "no edge into decide_first recorded a covered state as decide_origin"
    put decide_arrival "$ORIGIN:$N"
    printf '%s\n' "$ORIGIN:$N"
    exit 0
    ;;
from)
    derive
    c=$(code_of "$ORIGIN") || unreadable "no edge into decide_first recorded a covered state as decide_origin"
    exit "$c"
    ;;
laps)
    derive
    [ -n "$ORIGIN" ] || unreadable "no edge into decide_first recorded a covered state as decide_origin"
    [ "$LAPS" -le "$LAP_CAP" ] && exit 0
    finding "this is arrival $LAPS from $ORIGIN, past the cap of $LAP_CAP: resume is refused; stop with decided_next: stop, or raise the question"
    ;;
answer)
    command -v jq > /dev/null || unreadable "jq is not on PATH"
    answer_of "$IDENTITY"
    if [ -n "$WHY" ]; then
        echo "decide-first-gate: $WHY" >&2
    elif [ -n "$DEFERRAL" ]; then
        echo "decide-first-gate: the answer to $IDENTITY doesn't count for $WF; $WHO" >&2
    fi
    [ -z "$ANSWER" ] || printf '%s\n' "$ANSWER"
    exit 0
    ;;
resume)
    # A run that continues no waiting run is a fresh one: nothing else is
    # read, and no shirabe call is made.
    question=$(ctx decide_question) || exit 2
    [ -n "$question" ] || exit 0
    ;;
esac

need_tools
ALL=$(attempts) || exit 2

case "$MODE" in
check|record-question|recorded)
    derive
    arrival=$ARRIVAL
    [ -n "$arrival" ] || unreadable "no arrival is recorded at decide_first"
    mine=$(printf '%s\n' "$ALL" | jq -c --arg a "$arrival" 'select(.state == $a)') || unreadable "could not read the attempts"
    # The key is cleared before the questions are read, so an earlier value,
    # whatever it holds, is never read as one of them. The one exception is
    # below: an earlier value that koto's record lists as a question of this
    # arrival is kept once that question has closed.
    prior=""
    if [ "$MODE" = record-question ]; then
        prior=$(ctx decide_question) || exit 2
        rc=0
        koto context exists "$WF" decide_question > /dev/null || rc=$?
        case "$rc" in
            0) koto context remove "$WF" decide_question > /dev/null || unreadable "could not clear context key decide_question" ;;
            1) ;;
            *) unreadable "koto context exists $WF decide_question failed with exit $rc; read koto's message above" ;;
        esac
    fi
    qs=$(questions "$arrival") || exit 2
    open=""
    for q in $qs; do
        if is_open "$q"; then open=$q; break; fi
    done
    if [ "$MODE" = record-question ]; then
        if [ -z "$open" ]; then
            # A session rewound from done_waiting to this state (a leg-bound
            # run continued under a new leg, work-on-open.sh --continue-waiting)
            # held the question it waited on. Kept, it is what decide_first
            # reads to require that the deciding attempt cite its answer;
            # cleared, the run could decide around the answer it waited for.
            if [ -n "$prior" ] && in_lines "$prior" "$qs"; then
                put decide_question "$prior"
                echo "decide-first-gate: $prior, the question $arrival waited on, has closed; decide_question keeps it and waiting_record's gate sends the run back to decide_first"
                exit 0
            fi
            echo "decide-first-gate: no open question names $arrival now; waiting_record's gate sends the run back to decide_first"
            exit 0
        fi
        put decide_question "$open"
        exit 0
    fi
    if [ "$MODE" = recorded ]; then
        recorded=$(ctx decide_question) || exit 2
        [ -n "$recorded" ] && in_lines "$recorded" "$qs" && is_open "$recorded" && exit 0
        finding "no question for $arrival is open now (answered or withdrawn since it was raised): back to decide_first, where the answer is cited or a new attempt recorded"
    fi
    if [ -n "$open" ]; then
        if [ -n "$(printf '%s\n' "$mine" | deciding)" ]; then
            line=$(jq -cn --arg m "the question $open raised for $arrival is still open, so a deciding attempt can't take the run on: wait for its answer and cite it, or withdraw it with shirabe question withdraw $open --in $WF --reason <why>" \
                '{rule_id: "work-on/decide-first", level: "error", message: $m}') || exit 2
            printf '::koto-finding::%s\n' "$line"
        fi
        exit 3
    fi
    if [ -n "$(printf '%s\n' "$mine" | deciding)" ]; then
        # A session rewound to the arrival it waited from still holds that
        # arrival's question. Once the question is closed with an answer, the
        # deciding attempt must cite it: the run resumes on the answer to the
        # question it raised for this stop, not on a decision of its own
        # made around it. A question withdrawn without an answer leaves the
        # session's own deciding attempt standing. An answer without authority
        # over the run (see --approval) is no answer to resume on, and does
        # not leave the run free to decide around it either.
        question=$(ctx decide_question) || exit 2
        if [ -n "$question" ]; then
            h=$(history "$question") || exit 2
            answer=""
            if printf '%s\n' "$h" | jq -e --arg a "$arrival" '.question.state == $a and .open != true' > /dev/null; then
                answer_of "$question"
                answer=$ANSWER
                raw=$(printf '%s\n' "$h" | jq -r '.answer | select(. != null) | "\(.session):\(.id)"') \
                    || unreadable "could not read the history of $question"
                if [ -z "$answer" ] && [ -n "$raw" ]; then
                    [ -z "$WHY" ] || finding "$WHY (for $arrival)"
                    finding "the answer $raw to $question carries no authority over this run (its own, or from a session that is not its dispatcher linked before the raise): raise the question again for $arrival${DEFERRAL:+; $WHO}"
                fi
            fi
            if [ -n "$answer" ]; then
                for a in $(printf '%s\n' "$mine" | deciding | jq -r '.id'); do
                    bases=$(basis_of "$a") || exit 2
                    for b in $bases; do
                        [ "$b" = "$answer" ] && exit 0
                    done
                done
                finding "the question $question raised for $arrival was answered ($answer): record shirabe question attempt --in $WF --state $arrival --result decided --basis $answer before leaving decide_first"
            fi
        fi
        exit 0
    fi
    if [ -n "$(printf '%s\n' "$mine" | jq -c 'select(.result == "undecided")')" ]; then
        finding "the undecided attempt for $arrival has no open question naming it: raise one with shirabe question raise --attempt <id> --state $arrival, or record a deciding attempt"
    fi
    finding "no attempt is recorded for $arrival: record one with shirabe question attempt --in $WF --state $arrival before leaving decide_first"
    ;;
approval)
    derive
    arrival=$ARRIVAL
    case "$arrival" in
        deferral_approval:*) ;;
        *) finding "deferral_approval needs an answer first: submit approval_decision: needs_answer and settle the deferral at decide_first" ;;
    esac
    qs=$(questions "$arrival") || exit 2
    [ -n "$qs" ] || finding "no question is raised for $arrival: a deferral is approved or rejected only on the answer to the question raised for it"
    why=""
    for q in $qs; do
        answer_of "$q"
        ans=$ANSWER
        why=${WHY:-$why}
        [ -n "$ans" ] || continue
        cited "$ans" && exit 0
        finding "the answer $ans to $q is not cited yet: record shirabe question attempt --in $WF --state $arrival --result decided --basis $ans"
    done
    [ -z "$why" ] || finding "$why (submit approval_decision: needs_answer, and raise it at decide_first)"
    finding "no question raised for $arrival has an answer from a verified person, or from the dispatcher the run had when it raised the question: an answer given by this run, a session it continues, an anchor that holds it, its own agent session in any session, a session it did not name as its dispatcher before raising, or a lineage whose dispatcher changed approves nothing: submit approval_decision: needs_answer and raise the question again at decide_first; $WHO"
    ;;
resume)
    h=$(history "$question") || exit 2
    state=$(printf '%s\n' "$h" | jq -r '.question.state // ""') || unreadable "could not read the history of $question"
    c=$(code_of "${state%%:*}") || unreadable "the question's state '$state' names no covered state"
    # The key may be written by hand, to go on from a question raised again:
    # that one is this run's too, and for the arrival the run waited at, which
    # the session it continues still names. Asked of a deferral only.
    raiser="" before="" waited=""
    if is_deferral "$h"; then
        raiser=$(printf '%s\n' "$h" | jq -r '.raiser.name // empty') || unreadable "could not read the history of $question"
        before=$(predecessor_of "$WF") || exit 2
        [ -z "$before" ] || waited=$(WF=$before; ctx decide_question) || exit 2
    else
        raiser=$WF
    fi
    if [ -z "$raiser" ] || { [ "$raiser" != "$WF" ] && [ "$raiser" != "$before" ]; }; then
        lin=$(lineage) || exit 2
        in_lines "$raiser" "$lin" \
            || finding "the question $question is another run's: decide_question names the question this run waited on, or the one raised again for the same arrival"
    fi
    if [ -n "$waited" ] && [ "$waited" != "$question" ]; then
        was=$(history "$waited") || exit 2
        was=$(printf '%s\n' "$was" | jq -r '.question.state // ""') || unreadable "could not read the history of $waited"
        [ "$state" = "$was" ] \
            || finding "the question $question, raised for $state, isn't the one this run waited on: $before waited on $waited, raised for $was"
    fi
    if printf '%s\n' "$h" | jq -e '.open == true' > /dev/null; then
        finding "the question $question is still open: this run continues once it is answered"
    fi
    raw=$(printf '%s\n' "$h" | jq -r '.answer | select(. != null) | "\(.session):\(.id)"') \
        || unreadable "could not read the history of $question"
    [ -n "$raw" ] || finding "the question $question was closed without an answer: there is nothing to continue from; start the work fresh"
    answer_of "$question"
    answer=$ANSWER
    again="record shirabe question attempt --in $WF --state $state --result undecided, raise it with that attempt's id as --attempt and --state $state, then write its identity to this session's decide_question"
    [ -n "$answer" ] || [ -z "$WHY" ] || finding "$WHY ($again)"
    [ -n "$answer" ] || finding "the answer $raw to $question carries no authority over this run (its own, or from a session that is not its dispatcher linked before the raise): raise the question again${DEFERRAL:+ ($again); $WHO}"
    cited "$answer" && exit "$c"
    finding "the answer $answer is not cited yet: record shirabe question attempt --in $WF --result decided --basis $answer before going back to ${state%%:*}"
    ;;
esac
