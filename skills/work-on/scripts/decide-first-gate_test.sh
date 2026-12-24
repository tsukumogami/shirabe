#!/usr/bin/env bash
# decide-first-gate_test.sh -- decide-first-gate.sh against the real koto and
# the branch's shirabe, each record prepared with `shirabe question attempt`
# and `raise`.
#
# decide-first-routes_test.sh drives the gate through work-on.md. This suite
# runs the script on its own, in sessions from a one-state template whose
# self-loop edges stand for the edges into decide_first: submitting
# `step: <state>` assigns decide_origin, and `step: clear` assigns
# decide_arrival: none, as finalization's deferral edge does, so each arrival
# is a transition koto records, and each code is reached by one prepared
# record and nothing else.
#
# Sessions: `manager`, and `worker...` sessions dispatched by it, whose
# questions go to session:manager and are answered there with `koto decisions
# answer --by session`; `solo...` sessions nothing dispatched, whose questions
# go to person:owner. An owner's answer comes from a recorded harness session
# built from scripts/fixtures/question-commands/accepted.jsonl, never a live
# prompt, as scripts/question-commands_test.sh records one.
#
# Cases:
#   --arrive  names the first arrival implementation:1 and writes it to
#     decide_arrival, prints the same name on a repeat run, names the next
#     arrival implementation:2; an agent's write of decide_origin or
#     decide_arrival changes neither the name nor the code; an arrival from a
#     state no covered exit names (2); koto failing `context history` (2)
#   --from    exits 10 to 16 for /work-on's seven covered states, 20 for
#             /execute's worktree_discipline_check, 30 to 34 for /scope's
#             hop_brief, hop_prd, hop_design, hop_plan and full_run_blocked,
#             2 for none
#   --laps  3 arrivals from one state (0), a fourth (1), an agent's write of
#     decide_origin changing nothing, and a session continuing the run going
#     on counting (1, arrival implementation:5)
#   the gate  no attempt (1, with one finding); an undecided attempt and no
#     question (1); an undecided attempt and its open question (3, writing
#     nothing); decided (0); provisional (0); a deciding attempt beside the
#     arrival's open question (3, with a finding); an open need raised from
#     the arrival with no attempt (3); an attempt for an earlier arrival, one
#     with no state, one in another session and one a predecessor recorded
#     for the arrival it waited on (1 each); a question answered since, and
#     one withdrawn since (1 each); koto failing, koto failing only `context
#     exists`, and a shirabe with no `question precedent` (2 each)
#   --record-question and --recorded  with the question open, the action
#     writes its identity and the gate exits 0; with a stale decide_question
#     and nothing open, the action clears the key and exits 0 and the gate
#     exits 1; once the question is answered, the gate exits 1
#   presenting  an owner question raised, rendered and answered from a
#     recorded prompt: the gate exits 3 before the answer, 1 after it (so
#     `raised` holds), and 0 once an attempt citing the answer is recorded
#   --approval  no attempt, and a deciding attempt that cites no answer (1
#     each); a deciding attempt citing the dispatcher's answer to the question
#     raised for the arrival (0), and the owner's verified answer (0); the
#     arrival cleared by a `clear` transition (1), and still 1 after an
#     agent writes decide_arrival back; the answer to a question another
#     session raised for the same arrival name (1); koto refusing to pass a
#     question to a session that is not the dispatcher; a dispatcher linked
#     after the question was raised, then answering it (1); a successor
#     linked to a different dispatcher than the run it continues (1), and one
#     linked to the same (0); a settle whose basis is a session's answer (1),
#     and one whose basis is the owner's verified answer (0); and koto's own
#     refusals of an answer by the run itself and of a person's answer with
#     no prompt evidence
#   --answer  the dispatcher's answer linked before the raise and a verified
#     person's answer printed; a late-linked dispatcher's answer and a
#     withdrawn question print nothing (exit 0); no identity, or koto
#     failing (2)
#   --resume  no decide_question: 0, with no shirabe call; the question open,
#     answered but not cited, and withdrawn (1 each); cited by a deciding
#     attempt (11, the code of the state the question names); cited, but
#     answered by a dispatcher linked after the raise (1); and the check in a
#     session whose decide_question that dispatcher answered (1); an ordinary
#     question of another arrival or another run (its own code), and a
#     deferral of either (1)
#   a dispatcher koto records as an anchor, in anchor-<id> sessions this suite
#     opens with `koto session anchor open`:
#     passes: a single run the anchor dispatched; a step whose parent run it
#       dispatched, asked for the step and for the parent; --resume; a fresh
#       run of an agent session that continued one before; a run handed over
#       before its question, and one handed over after it; a workflow's answer
#       in a run another of its coordinator's workers continued; the anchor
#       above a workflow dispatcher; a run opened after a /clear
#     refused: the anchor that holds the run, for a run, for a step, and
#       linked as the run's own dispatcher; the anchor its agent session had
#       before a /clear, linked the same way; a dispatcher whose anchor joined
#       the run after the raise; a step's parent run, also when linked as the
#       step's dispatcher; the run itself and a
#       session it continues (koto's own refusals); a predecessor's anchor and
#       a successor worker's; a fresh run of a worker whose dispatcher changed
#       by a takeover; the run, or its holding anchor, linked after the raise;
#       the anchor's link at the raise's millisecond, with no time, and in
#       another form; a corrected dispatcher; a lineage whose dispatcher
#       changed from a workflow to an anchor, back, and between anchors; an
#       anchor above the dispatching one; a dispatcher koto held no session
#       for when it was linked
#   the agent session behind the answer, by the ids koto stamps:
#     passes: the dispatching anchor, and the dispatching workflow, answered by
#       its own agent session, the anchor also after an attempt of its own and
#       after a /clear; the dispatcher above a workflow the asking agent
#       session opened; the dispatcher's answer to a second question, after
#       the run answered the first itself
#     refused: the asking agent session's first anchor, stamped and not; a
#       second one it opened; the one from before a /clear, with the later one
#       held and removed; an answer after a /clear in a second anchor, with
#       the /clear's predecessor recorded, known only by the process, and not
#       recorded at all; the dispatching anchor, and the dispatching workflow,
#       answered by the asking one; a workflow the asking one opened, stamped
#       and not, held by no anchor, and answered after a /clear; that workflow
#       answered by an agent session koto connects to neither; a coordinator
#       whose /clear koto recorded nothing for
#     not stamped: refused in an anchor, and in a workflow only the anchor
#       that holds the run links to; counted in a workflow the run links to
#   ordinary questions, raised from any covered state but deferral_approval:
#     passes: a run's answer to its own node's, the node then carrying on; an
#       anchor the asking agent session opened, linked as the dispatcher; a
#       session above the dispatcher koto didn't hold when it was named; a run
#       another coordinator's worker continued; a chain longer than the walk; a
#       batch child's own dispatcher (each as before an anchor counted); the
#       dispatching anchor
#     refused: the anchor that holds the run; a dispatcher linked after the
#       raise
#   a deferral the run answered itself: refused in every mode, saying to raise
#     it again, since koto passes up no answered question; raised again, the
#     dispatcher's answer takes the node on, and so does a verified person's
#     where nothing dispatched the run
#   a deferral by another name: an ordinary question asked at the deferral,
#     cited, written as decide_question, and as a settle's basis (1 each); a
#     state that names the deferral loosely, an unknown one, none, and one of
#     another type are held to a deferral's rules
#   names, links and chains:
#     passes: a step whose holding anchor's dispatcher koto couldn't record; a
#       dispatcher whose own dispatcher koto didn't hold; a workflow another
#       anchor ran, before the handover
#     refused: a parent run named like an anchor opened again; that workflow
#       after the handover; a session above the dispatcher koto didn't hold
#       when it was named; the anchor a coordinator has after a /clear (koto's
#       own refusal); a chain too long to walk, with a finding, and --answer
#       printing nothing
#
# Usage: bash skills/work-on/scripts/decide-first-gate_test.sh
#   shirabe from SHIRABE_BIN, else the tree's target/release/shirabe, else
#   PATH; it must have `question precedent`. koto 0.59.1 or later on PATH; jq.
#
# The owner's answers come from a harness record, written where
# scripts/lib/test-account-home.sh says. Where it says nowhere, each case that
# rests on one prints a SKIP line, and the result line counts them.
#
# Exit codes:
#   0 -- all cases pass, or the ones that need a harness record skipped
#   0 -- also when koto or jq is absent, every case skipped
#   1 -- one or more cases failed, or shirabe has no `question precedent`
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID
unset KOTO_DECIDER KOTO_DECIDER_API_KEY KOTO_DECIDER_ENDPOINT
unset KOTO_DISPATCHER_PREFIX

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$SCRIPT_DIR/../../.." && pwd)
GATE="$SCRIPT_DIR/decide-first-gate.sh"
FIXTURE="$REPO/scripts/fixtures/question-commands/accepted.jsonl"

PASS_COUNT=0
FAIL_COUNT=0
pass() { printf 'PASS: %s\n' "$*"; PASS_COUNT=$((PASS_COUNT + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL_COUNT=$((FAIL_COUNT + 1)); }
finish() {
    echo
    echo "decide-first-gate_test.sh: $PASS_COUNT passed, $FAIL_COUNT failed, ${RECORD_SKIPS:-0} skipped"
    [ "$FAIL_COUNT" -eq 0 ]
    exit $?
}

# The engine cases are all of it: without koto or jq nothing runs, as on the
# macOS floor runner, which has no koto.
for tool in koto jq; do
    command -v "$tool" > /dev/null || suite_skip "$tool is not on PATH -- no case ran"
done
SHIRABE=""
if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then
    SHIRABE=$SHIRABE_BIN
elif [ -x "$REPO/target/release/shirabe" ]; then
    SHIRABE="$REPO/target/release/shirabe"
else
    SHIRABE=$(command -v shirabe)
fi
case "$SHIRABE" in /*) ;; *) SHIRABE="" ;; esac
if [ -z "$SHIRABE" ] || ! "$SHIRABE" question precedent --help > /dev/null; then
    fail "no shirabe with \`question precedent\` (SHIRABE_BIN, target/release/shirabe or PATH); build the branch's (cargo build --release -p shirabe)"
    finish
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/decide-first-gate-test.XXXXXX") || { fail "mktemp failed"; finish; }
. "$REPO/scripts/lib/test-account-home.sh"
cleanup() {
    [ -n "${T:-}" ] && rm -rf "$T"
    [ -n "$RECORDS" ] && rm -rf "$RECORDS"
    return 0
}
ktg_on_exit cleanup
cd "$T" || { fail "cd $T"; finish; }
records_home_choose "$T" "$(command -v koto)" "$SHIRABE"
case $? in
    0) ;;
    1) fail "$RECORDS_WHY" ;;
    *) fail "$RECORDS_WHY"; finish ;;
esac

# The gate finds shirabe on PATH, as koto's gate commands do.
mkdir -p "$T/bin"
ln -s "$SHIRABE" "$T/bin/shirabe"
export PATH="$T/bin:$PATH"

# One `step` field, so koto sees every edge as exclusive: one edge per
# covered state, plus `nowhere` for a state no covered exit names, each
# assigning decide_origin as work-on.md's edges into decide_first do; `clear`
# assigns decide_arrival: none as finalization's deferral edge does; `done`
# ends the session.
{
    cat <<'EOF'
---
name: two
version: "1.0"
initial_state: work
states:
  work:
    accepts:
      step:
        type: enum
        values: [done, clear, analysis, implementation, introspection, task_validation, post_research_validation, plan_validation, deferral_approval, worktree_discipline_check, hop_brief, hop_prd, hop_design, hop_plan, full_run_blocked, nowhere]
        required: true
    transitions:
      - target: end
        when:
          step: done
      - target: work
        when:
          step: clear
        context_assignments:
          decide_arrival: none
EOF
    for o in analysis implementation introspection task_validation post_research_validation plan_validation deferral_approval worktree_discipline_check hop_brief hop_prd hop_design hop_plan full_run_blocked nowhere; do
        printf '      - target: work\n        when:\n          step: %s\n        context_assignments:\n          decide_origin: %s\n' "$o" "$o"
    done
    cat <<'EOF'
  end:
    terminal: true
---

## work

Do the work.

## end

Done.
EOF
} > "$T/two.md"

# open <session> [koto init args...]
open() {
    local s=$1
    shift
    koto init "$s" --template "$T/two.md" "$@" > "$T/init.out" 2>"$T/init.err" \
        || { fail "koto init $s: $(cat "$T/init.out" "$T/init.err")"; finish; }
}
# put <session> <key> <value>: an agent's write, which no arrival is read from.
put() {
    printf '%s' "$3" | koto context add "$1" "$2" > /dev/null 2>"$T/put.err" \
        || { fail "koto context add $1 $2: $(cat "$T/put.err")"; finish; }
}
# tick <session> <evidence>
tick() {
    koto next "$1" --with-data "$2" --no-cleanup > "$T/tick.out" 2>"$T/tick.err" \
        || fail "koto next $1 $2: $(cat "$T/tick.out" "$T/tick.err")"
}
# arrive <session> <state>: one transition assigning decide_origin.
arrive() { tick "$1" "{\"step\":\"$2\"}"; }
# gate [<mode>] <session> -> stdout in $G, exit in $RC
gate() {
    G=$(bash "$GATE" "$@" 2>"$T/gate.err")
    RC=$?
}
# at <session> <origin> <origin>:<n>: n arrivals from <origin>, then the
# default action's --arrive, which must name the n-th.
at() {
    local i=0 n=${3##*:}
    while [ "$i" -lt "$n" ]; do
        arrive "$1" "$2"
        i=$((i + 1))
    done
    gate --arrive "$1"
    [ "$RC:$G" = "0:$3" ] || fail "at $1: --arrive printed [$G], exit $RC, want $3: $(cat "$T/gate.err")"
}
# expect <label> <code>
expect() {
    if [ "$RC" -eq "$2" ]; then
        pass "$1: exit $2"
    else
        fail "$1: exit $RC, want $2: [$G] [$(cat "$T/gate.err")]"
    fi
}
# finding_says <label> <text>: one finding line whose message holds <text>.
finding_says() {
    local n m
    n=$(printf '%s\n' "$G" | grep -c '^::koto-finding::')
    m=$(printf '%s\n' "$G" | sed -n 's/^::koto-finding:://p' | jq -r 'select(.rule_id == "work-on/decide-first") | .message')
    case "$n:$m" in
        1:*"$2"*) pass "$1: one finding saying $2" ;;
        *) fail "$1: finding [$G]" ;;
    esac
}

# What a deferral's refusal says of who can still answer, whoever the run's
# dispatcher is.
WHO="who can still answer: a verified person, or the dispatcher the run had when it raised the question, with an answer stamped by an agent session koto connects to it; a session that took that dispatcher over doesn't count"
answers_next() { finding_says "$1, who can still answer" "$WHO"; }
# An ordinary question's refusal says nothing of it, on stdout or stderr.
says_no_more() {
    case "$G$(cat "$T/gate.err")" in
        *"who can still answer"*) fail "$1: an ordinary question's refusal says who can still answer: [$G] $(cat "$T/gate.err")" ;;
        *) pass "$1: an ordinary question's refusal says nothing of who can still answer" ;;
    esac
}

# attempt <session> <args...> -> the attempt's id in $A, exit in $RC
attempt() {
    local s=$1
    shift
    "$SHIRABE" question attempt --in "$s" --what "cache store" "$@" > "$T/att.out" 2>"$T/att.err"
    RC=$?
    A=$(jq -r '.id // empty' "$T/att.out")
    [ "$RC" -eq 0 ] && [ -n "$A" ] || fail "shirabe question attempt --in $s $*: exit $RC: $(cat "$T/att.out" "$T/att.err")"
}
content() {
    jq -n --arg label "${2:-build cache store}" '{
        context: "The build cache is lost on every runner restart.",
        problem: "Two stores fit, and they differ in what an operator has to run.",
        question: "Which store should the build cache use?",
        options: [
            {label: "SQLite", reason: "One file beside the runner, no server to run."},
            {label: "Postgres", reason: "Shared across runners, but a server to keep up."}
        ],
        ground: "Picking a server changes what the team operates.",
        waiting: ["issue-12"],
        label: $label
    }' > "$1"
}
content "$T/q.json"
jq -n '{
    context: "Publishing the package needs the registry token.",
    problem: "The token is not in the environment and only the owner holds it.",
    question: "Can you provide the registry token?",
    need: "credential",
    needed: "A registry token with publish rights, set as NPM_TOKEN.",
    ground: "Only the owner holds the token.",
    waiting: ["issue-12"],
    label: "registry token"
}' > "$T/need.json"
# raise <session> <args...> -> the question's identity in $Q
raise() {
    local s=$1
    shift
    "$SHIRABE" question raise --in "$s" "$@" > "$T/raise.out" 2>"$T/raise.err"
    RC=$?
    Q=$(jq -r '.identity // empty' "$T/raise.out")
    [ "$RC" -eq 0 ] && [ -n "$Q" ] || fail "shirabe question raise --in $s $*: exit $RC: $(cat "$T/raise.out" "$T/raise.err")"
}
# answers <answerer> <raiser> <identity> -> the answer's id in $ANS
# An answer in an anchor is stamped by that anchor's agent session, as a real
# one is, unless the caller names another or sets UNSTAMPED.
answers() {
    local id=${CLAUDE_CODE_SESSION_ID:-}
    if [ -z "$id" ] && [ -z "${UNSTAMPED:-}" ]; then
        case "$1" in anchor-*) id=$(printf '%s\n' "${1#anchor-}" | sed 's/-s[0-9][0-9]*$//') ;; esac
    fi
    ANS=$(CLAUDE_CODE_SESSION_ID="$id" koto decisions answer --in="$1" --text=SQLite --by=session -- "$2" "${3##*/}" 2>"$T/ans.err" \
        | jq -r '.decision.id // .id // empty')
    [ -n "$ANS" ] || fail "$1 could not answer $3: $(cat "$T/ans.err")"
}
manager_answers() { answers manager "$1" "$2"; }
# settle <raiser> <identity> <basis> -> the settle's id in $SET
settle() {
    koto decisions answer --in="$1" --outcome settled --by=session --basis "$3" --text "settled on the earlier answer" -- "$1" "${2##*/}" \
        > "$T/set.out" 2>"$T/set.err"
    SET=$(jq -r '.decision.id // .id // empty' "$T/set.out")
    [ -n "$SET" ] || fail "$1 could not settle $2 on $3: $(cat "$T/set.out" "$T/set.err")"
}

open manager

# --- --arrive and --from ---------------------------------------------------------

open arr
arrive arr implementation
gate --arrive arr
[ "$RC:$G" = "0:implementation:1" ] && pass "--arrive names the first arrival: implementation:1" || fail "--arrive printed [$G], exit $RC: $(cat "$T/gate.err")"
[ "$(koto context get arr decide_arrival)" = implementation:1 ] && pass "--arrive writes the name to decide_arrival" \
    || fail "decide_arrival is [$(koto context get arr decide_arrival)]"
gate --arrive arr
[ "$RC:$G" = "0:implementation:1" ] && pass "--arrive run again with no new arrival prints the same name" || fail "--arrive repeat printed [$G], exit $RC"
arrive arr implementation
gate --arrive arr
[ "$RC:$G" = "0:implementation:2" ] && pass "the next arrival is implementation:2" || fail "--arrive second printed [$G], exit $RC"
put arr decide_origin analysis
put arr decide_arrival analysis:9
gate --arrive arr
[ "$RC:$G" = "0:implementation:2" ] && pass "an agent's writes of decide_origin and decide_arrival change no arrival" \
    || fail "--arrive after agent writes printed [$G], exit $RC"
gate --from arr
expect "--from after an agent's write of decide_origin reads the transition's (implementation)" 11
arrive arr nowhere
gate --arrive arr
expect "--arrive from a state no covered exit names" 2

open frm
codes=""
for o in analysis implementation introspection task_validation post_research_validation plan_validation deferral_approval worktree_discipline_check hop_brief hop_prd hop_design hop_plan full_run_blocked; do
    arrive frm "$o"
    gate --from frm
    codes="$codes $RC"
done
[ "$codes" = " 10 11 12 13 14 15 16 20 30 31 32 33 34" ] && pass "--from exits 10 to 16 for /work-on's covered states, 20 for /execute's and 30 to 34 for /scope's" || fail "--from exits [$codes]"
# /execute's covered exit is an arrival too: --arrive names it, and the laps
# count it, from the same table --from reads.
open wdc
arrive wdc worktree_discipline_check
gate --arrive wdc
[ "$RC:$G" = "0:worktree_discipline_check:1" ] && pass "--arrive names /execute's arrival: worktree_discipline_check:1" \
    || fail "--arrive for worktree_discipline_check printed [$G], exit $RC: $(cat "$T/gate.err")"
arrive wdc worktree_discipline_check
arrive wdc worktree_discipline_check
gate --laps wdc
expect "--laps allows the third arrival from worktree_discipline_check" 0
arrive wdc worktree_discipline_check
gate --laps wdc
expect "--laps refuses the fourth arrival from worktree_discipline_check" 1
open frm2
gate --from frm2
expect "--from with no arrival" 2

# --- the gate ----------------------------------------------------------------------

open solo1
at solo1 implementation implementation:1
gate solo1
expect "no attempt recorded" 1
finding_says "no attempt recorded" "no attempt is recorded for implementation:1"

open solo2
at solo2 implementation implementation:1
attempt solo2 --result undecided --state implementation:1
gate solo2
expect "an undecided attempt with no question" 1
finding_says "an undecided attempt with no question" "has no open question naming it"

raise solo2 --content "$T/q.json" --attempt "$A" --state implementation:1
Q_SOLO2=$Q
gate solo2
expect "an undecided attempt and its open question" 3
koto context exists solo2 decide_question > /dev/null && fail "the gate wrote decide_question" \
    || pass "the gate writes nothing to context"
gate --record-question solo2
expect "--record-question with the arrival's question open" 0
[ "$(koto context get solo2 decide_question)" = "$Q_SOLO2" ] && pass "--record-question writes the question's identity to decide_question" \
    || fail "decide_question is [$(koto context get solo2 decide_question)], want $Q_SOLO2"
gate --recorded solo2
expect "--recorded with the question open" 0
open solo2b
at solo2b implementation implementation:1
put solo2b decide_question stale
gate --record-question solo2b
expect "--record-question with no open question" 0
koto context exists solo2b decide_question > /dev/null && fail "--record-question left a stale decide_question" \
    || pass "--record-question clears decide_question before it looks"
gate --recorded solo2b
expect "--recorded with nothing open" 1
finding_says "--recorded with nothing open" "back to decide_first"

open solo3
at solo3 implementation implementation:1
attempt solo3 --result decided --chosen SQLite --state implementation:1
gate solo3
expect "a decided attempt" 0

open solo4
at solo4 implementation implementation:1
KOTO_RUN_MODE=unattended attempt solo4 --result provisional --chosen SQLite --undo cheap --undo-reason "the cache is local to this branch" --state implementation:1
gate solo4
expect "a provisional attempt" 0

open solo5
at solo5 implementation implementation:1
raise solo5 --content "$T/need.json" --state implementation:1
gate solo5
expect "an open need raised from the arrival, with no attempt" 3

open solo6
at solo6 implementation implementation:2
attempt solo6 --result decided --chosen SQLite --state implementation:1
gate solo6
expect "an attempt for an earlier arrival from the same origin" 1
attempt solo6 --result decided --chosen SQLite
gate solo6
expect "an attempt with no state" 1

open solo7
at solo7 implementation implementation:1
attempt solo3 --result decided --chosen SQLite --state implementation:1
gate solo7
expect "an attempt recorded in another session" 1

open pred
attempt pred --result decided --chosen SQLite --state implementation:1
open succ --continues pred --supersede
at succ implementation implementation:1
gate succ
expect "an attempt the predecessor recorded for the arrival it waited on" 1

open worker1 --dispatched-by manager
at worker1 implementation implementation:1
attempt worker1 --result undecided --state implementation:1
raise worker1 --content "$T/q.json" --attempt "$A" --state implementation:1
gate worker1
expect "a worker's open question to its dispatcher" 3
attempt worker1 --result decided --chosen SQLite --state implementation:1
gate worker1
expect "a deciding attempt beside the arrival's open question" 3
finding_says "a deciding attempt beside the arrival's open question" "is still open, so a deciding attempt can't take the run on"
manager_answers worker1 "$Q"
gate worker1
expect "once the question is answered, the deciding attempt counts" 0
open worker1b --dispatched-by manager
at worker1b implementation implementation:1
attempt worker1b --result undecided --state implementation:1
raise worker1b --content "$T/q.json" --attempt "$A" --state implementation:1
gate --record-question worker1b
gate --recorded worker1b
expect "--recorded while the worker's question is open" 0
manager_answers worker1b "$Q"
gate worker1b
expect "a question answered since" 1
gate --recorded worker1b
expect "--recorded once the question was answered since it was raised" 1
finding_says "--recorded once the question was answered since it was raised" "back to decide_first"

# A leg-bound run continued under a new leg is rewound from done_waiting to
# waiting_record, whose action runs again: the question it waited on is kept
# once closed, so decide_first still requires its answer to be cited.
open worker1c --dispatched-by manager
at worker1c implementation implementation:1
attempt worker1c --result undecided --state implementation:1
raise worker1c --content "$T/q.json" --attempt "$A" --state implementation:1
Q1C=$Q
gate --record-question worker1c
expect "--record-question before the rewind" 0
manager_answers worker1c "$Q1C"
gate --record-question worker1c
expect "--record-question in a rewound session whose question has closed" 0
[ "$(koto context get worker1c decide_question)" = "$Q1C" ] && pass "--record-question keeps the closed question a rewound session waited on" \
    || fail "decide_question is [$(koto context get worker1c decide_question)], want $Q1C"
gate --recorded worker1c
expect "--recorded in a rewound session whose question has closed" 1
attempt worker1c --result decided --chosen SQLite --state implementation:1
gate worker1c
expect "a rewound session deciding without citing the answer" 1
finding_says "a rewound session deciding without citing the answer" "was answered"
attempt worker1c --result decided --chosen SQLite --basis "manager:$ANS" --state implementation:1
gate worker1c
expect "a rewound session deciding on the answer it waited for" 0

open worker2 --dispatched-by manager
at worker2 implementation implementation:1
attempt worker2 --result undecided --state implementation:1
raise worker2 --content "$T/q.json" --attempt "$A" --state implementation:1
"$SHIRABE" question withdraw "$Q" --in worker2 --reason "the dependency landed" > "$T/wd.out" 2>"$T/wd.err" \
    || fail "withdraw: $(cat "$T/wd.out" "$T/wd.err")"
gate worker2
expect "a question withdrawn since" 1

# koto failing, and a shirabe with no `question precedent`.
mkdir -p "$T/badkoto" "$T/oldshirabe"
printf '#!/bin/sh\necho "koto stand-in: unavailable" >&2\nexit 1\n' > "$T/badkoto/koto"
printf '#!/bin/sh\necho "error: unrecognized subcommand" >&2\nexit 2\n' > "$T/oldshirabe/shirabe"
chmod +x "$T/badkoto/koto" "$T/oldshirabe/shirabe"
G=$(PATH="$T/badkoto:$PATH" bash "$GATE" solo3 2>"$T/gate.err")
RC=$?
expect "koto failing" 2
G=$(PATH="$T/oldshirabe:$PATH" bash "$GATE" solo3 2>"$T/gate.err")
RC=$?
expect "a shirabe with no question precedent" 2
# koto failing only `context exists`: read as trouble, never as an absent key,
# so a continued run never routes as a fresh one; and failing only `context
# history`, which the arrivals are read from.
mkdir -p "$T/flakykoto" "$T/nohistory"
{
    echo '#!/bin/sh'
    echo 'if [ "$1 $2" = "context exists" ]; then echo "koto stand-in: store unreadable" >&2; exit 3; fi'
    printf 'exec "%s" "$@"\n' "$(command -v koto)"
} > "$T/flakykoto/koto"
{
    echo '#!/bin/sh'
    echo 'if [ "$1 $2" = "context history" ]; then echo "koto stand-in: log unreadable" >&2; exit 3; fi'
    printf 'exec "%s" "$@"\n' "$(command -v koto)"
} > "$T/nohistory/koto"
chmod +x "$T/flakykoto/koto" "$T/nohistory/koto"
G=$(PATH="$T/flakykoto:$PATH" bash "$GATE" --resume solo3 2>"$T/gate.err")
RC=$?
expect "--resume with koto context exists failing" 2
G=$(PATH="$T/nohistory:$PATH" bash "$GATE" --arrive solo3 2>"$T/gate.err")
RC=$?
expect "--arrive with koto context history failing" 2

# --- --laps -------------------------------------------------------------------------

open lap
arrive lap analysis
arrive lap implementation
arrive lap implementation
arrive lap implementation
gate --laps lap
expect "--laps at the third arrival from implementation" 0
arrive lap implementation
gate --laps lap
expect "--laps at the fourth" 1
finding_says "--laps at the fourth" "resume is refused"
put lap decide_origin analysis
gate --laps lap
expect "--laps after an agent's write of decide_origin" 1
koto next lap --with-data '{"step":"done"}' --no-cleanup > "$T/tick.out" 2>"$T/tick.err" || fail "lap to end: $(cat "$T/tick.out" "$T/tick.err")"
open lap2 --continues lap --supersede
arrive lap2 implementation
gate --arrive lap2
[ "$RC:$G" = "0:implementation:6" ] && pass "a session continuing the run goes on counting: implementation:6" \
    || fail "--arrive in the successor printed [$G], exit $RC: $(cat "$T/gate.err")"
gate --laps lap2
expect "--laps in a session continuing the run counts the predecessor's laps" 1

# --- presenting: an owner question answered from a recorded prompt ---------------

if [ -n "$RECORDS_HOME" ]; then
    records_dir_make shirabe-decide-first-gate-test || { fail "$RECORDS_WHY"; finish; }
fi
harness_id() {
    od -An -N16 -tx1 /dev/urandom | tr -d ' \n' \
        | sed 's/^\(........\)\(....\)\(....\)\(....\)\(............\)$/\1-\2-\3-\4-\5/'
}
# record <render file> <harness id> <label picked>: the harness record of a
# question-tool call showing the rendered question and the owner's pick.
record() {
    jq -c --slurpfile r "$1" --arg h "$2" --arg pick "$3" \
        --arg now "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" '
        ($r[0].prompts[0].questions) as $qs
        | if .type == "assistant" then
              .message.content[0].input.questions = $qs
              | .wireToolInputs["toolu_ZQXMARKERcall000000000001"].questions = $qs
          else
              .toolUseResult.questions = $qs
              | .toolUseResult.answers = {($qs[0].question): $pick}
          end
        | .timestamp = $now | .session_id = $h | .sessionId = $h' "$FIXTURE" > "$RECORDS/$2.jsonl"
}

open solo8
at solo8 analysis analysis:1
attempt solo8 --result undecided --state analysis:1
raise solo8 --content "$T/q.json" --attempt "$A" --state analysis:1
Q_SOLO8=$Q
gate solo8
expect "presenting: before the answer" 3
if [ -n "$RECORDS" ]; then
    "$SHIRABE" question render "$Q_SOLO8" > "$T/render.out" 2>"$T/render.err" || fail "render: $(cat "$T/render.err")"
    sleep 1
    H=$(harness_id)
    record "$T/render.out" "$H" SQLite
    CLAUDE_CODE_SESSION_ID="$H" "$SHIRABE" question answer "$Q_SOLO8" --in manager > "$T/answer.out" 2>"$T/answer.err"
    RC=$?
    OWNER_ANS="$(jq -r '.session // empty' "$T/answer.out"):$(jq -r '.id // empty' "$T/answer.out")"
    if [ "$RC" -eq 0 ] && [ "$(jq -r '.reading' "$T/answer.out")" = verified ]; then
        pass "presenting: the recorded prompt's answer reads verified"
    else
        fail "presenting: answer exited $RC: $(cat "$T/answer.out" "$T/answer.err")"
    fi
    gate solo8
    expect "presenting: after the answer, raised holds" 1
    attempt solo8 --result decided --chosen SQLite --basis "$OWNER_ANS" --state analysis:1
    gate solo8
    expect "presenting: once an attempt cites the answer" 0
else
    skip_record "presenting: the owner's verified answer, and going on from it"
fi

open solo9
at solo9 deferral_approval deferral_approval:1
attempt solo9 --result undecided --state deferral_approval:1
raise solo9 --content "$T/q.json" --attempt "$A" --state deferral_approval:1
Q_SOLO9=$Q
if [ -n "$RECORDS" ]; then
    "$SHIRABE" question render "$Q_SOLO9" > "$T/render.out" 2>"$T/render.err" || fail "render: $(cat "$T/render.err")"
    sleep 1
    H=$(harness_id)
    record "$T/render.out" "$H" SQLite
    CLAUDE_CODE_SESSION_ID="$H" "$SHIRABE" question answer "$Q_SOLO9" --in manager > "$T/answer.out" 2>"$T/answer.err" \
        || fail "the owner's answer to $Q_SOLO9: $(cat "$T/answer.out" "$T/answer.err")"
    OWNER9="$(jq -r '.session // empty' "$T/answer.out"):$(jq -r '.id // empty' "$T/answer.out")"
    attempt solo9 --result decided --chosen "defer it" --basis "$OWNER9" --state deferral_approval:1
    gate --approval solo9
    expect "--approval citing the owner's verified answer to the question raised for the arrival" 0
else
    skip_record "--approval citing the owner's verified answer to the question raised for the arrival"
fi

# --- --approval ---------------------------------------------------------------------

open worker3 --dispatched-by manager
at worker3 deferral_approval deferral_approval:1
gate --approval worker3
expect "--approval with no attempt" 1
attempt worker3 --result decided --chosen "defer it" --state deferral_approval:1
gate --approval worker3
expect "--approval with a deciding attempt that cites no answer" 1
arrive worker3 deferral_approval
gate --arrive worker3
[ "$RC:$G" = "0:deferral_approval:2" ] && pass "a second deferral arrival is deferral_approval:2" \
    || fail "--arrive worker3 second printed [$G], exit $RC: $(cat "$T/gate.err")"
attempt worker3 --result undecided --state deferral_approval:2
raise worker3 --content "$T/q.json" --attempt "$A" --state deferral_approval:2
manager_answers worker3 "$Q"
WORKER3_ANS="manager:$ANS"
attempt worker3 --result decided --chosen "defer it" --basis "$WORKER3_ANS" --state deferral_approval:2
gate --approval worker3
expect "--approval citing the dispatcher's answer to the question raised for the arrival" 0
tick worker3 '{"step":"clear"}'
gate --approval worker3
expect "--approval once a new deferral cleared the arrival" 1
finding_says "--approval once a new deferral cleared the arrival" "needs_answer"
put worker3 decide_arrival deferral_approval:2
gate --approval worker3
expect "--approval after an agent writes the cleared arrival back" 1

# Another session's question under the same arrival name, answered by its
# dispatcher, approves nothing here.
open aux --dispatched-by manager
at aux deferral_approval deferral_approval:1
attempt aux --result undecided --state deferral_approval:1
raise aux --content "$T/q.json" --attempt "$A" --state deferral_approval:1
manager_answers aux "$Q"
open worker6 --dispatched-by manager
at worker6 deferral_approval deferral_approval:1
attempt worker6 --result decided --chosen "defer it" --state deferral_approval:1 --basis "manager:$ANS"
gate --approval worker6
expect "--approval citing the answer to another session's question" 1
finding_says "--approval citing the answer to another session's question" "no question is raised for deferral_approval:1"

# koto passes a question up only to a person or the recording session's
# dispatcher: a session outside the dispatch chain cannot be made to answer it.
open scratch
open worker7 --dispatched-by manager
at worker7 deferral_approval deferral_approval:1
attempt worker7 --result undecided --state deferral_approval:1
raise worker7 --content "$T/q.json" --attempt "$A" --state deferral_approval:1
koto decisions readdress --in=worker7 --to=session:scratch --by=session --reason "a scratch session" -- worker7 "${Q##*/}" > "$T/readdress.out" 2>"$T/readdress.err"
RC=$?
[ "$RC" -ne 0 ] && grep -q 'invalid_decision' "$T/readdress.out" "$T/readdress.err" \
    && pass "koto refuses to pass a question to a session that is not the dispatcher" \
    || fail "readdress to scratch exited $RC: $(cat "$T/readdress.out" "$T/readdress.err")"

# A dispatcher named only after the question was raised: koto then lets the
# question pass to it and lets it answer, and the gate counts nothing.
open late
at late deferral_approval deferral_approval:1
attempt late --result undecided --state deferral_approval:1
raise late --content "$T/q.json" --attempt "$A" --state deferral_approval:1
Q_LATE=$Q
koto session link late --dispatched-by manager > "$T/link.out" 2>"$T/link.err" || fail "link late: $(cat "$T/link.out" "$T/link.err")"
koto decisions readdress --in=late --to=session:manager --by=session --reason "the manager decides" -- late "${Q_LATE##*/}" > "$T/readdress.out" 2>"$T/readdress.err" \
    || fail "readdress late to manager: $(cat "$T/readdress.out" "$T/readdress.err")"
manager_answers late "$Q_LATE"
ANS_LATE=$ANS
attempt late --result decided --chosen "defer it" --basis "manager:$ANS" --state deferral_approval:1
gate --approval late
expect "--approval citing a dispatcher linked after the question was raised" 1
finding_says "--approval citing a dispatcher linked after the question was raised" "approves nothing"

# A run continued under a different dispatcher than the one it raised under:
# the raiser's dispatcher's answer counts only across a lineage that names it.
open wa --dispatched-by manager
at wa deferral_approval deferral_approval:1
attempt wa --result undecided --state deferral_approval:1
raise wa --content "$T/q.json" --attempt "$A" --state deferral_approval:1
Q_WA=$Q
manager_answers wa "$Q_WA"
ANS_WA="manager:$ANS"
open wb --continues wa --supersede --dispatched-by scratch
put wb decide_question "$Q_WA"
attempt wb --result decided --chosen "defer it" --basis "$ANS_WA" --state deferral_approval:1
gate --approval wb
expect "--approval in a successor linked to a different dispatcher" 1
finding_says "--approval in a successor linked to a different dispatcher" "approves nothing"
open wd --dispatched-by manager
at wd deferral_approval deferral_approval:1
attempt wd --result undecided --state deferral_approval:1
raise wd --content "$T/q.json" --attempt "$A" --state deferral_approval:1
Q_WD=$Q
manager_answers wd "$Q_WD"
open we --continues wd --supersede --dispatched-by manager
put we decide_question "$Q_WD"
attempt we --result decided --chosen "defer it" --basis "manager:$ANS" --state deferral_approval:1
gate --approval we
expect "--approval in a successor linked to the same dispatcher" 0

# A settle approves only on a person's answer in its basis. koto refuses
# --basis on a question waiting on a person, and takes as basis only an
# answer to another question with the same label, so the settling runs are
# dispatched (their questions wait on session:manager) and both bases answer
# a question raised from the same content.
open set1 --dispatched-by manager
at set1 deferral_approval deferral_approval:1
attempt set1 --result undecided --state deferral_approval:1
raise set1 --content "$T/q.json" --attempt "$A" --state deferral_approval:1
settle set1 "$Q" "$WORKER3_ANS"
attempt set1 --result decided --chosen "defer it" --basis "set1:$SET" --state deferral_approval:1
gate --approval set1
expect "--approval citing a settle whose basis is a session's answer" 1
open set2 --dispatched-by manager
at set2 deferral_approval deferral_approval:1
attempt set2 --result undecided --state deferral_approval:1
raise set2 --content "$T/q.json" --attempt "$A" --state deferral_approval:1
if [ -n "$RECORDS" ]; then
    settle set2 "$Q" "$OWNER9"
    attempt set2 --result decided --chosen "defer it" --basis "set2:$SET" --state deferral_approval:1
    gate --approval set2
    expect "--approval citing a settle whose basis is the owner's verified answer" 0
else
    skip_record "--approval citing a settle whose basis is the owner's verified answer"
fi

# koto's own refusals: the run answering itself, and a person's answer with
# no prompt evidence.
open worker8 --dispatched-by manager
at worker8 deferral_approval deferral_approval:1
attempt worker8 --result undecided --state deferral_approval:1
raise worker8 --content "$T/q.json" --attempt "$A" --state deferral_approval:1
koto decisions answer --in=worker8 --text=Defer --by=session -- worker8 "${Q##*/}" > "$T/self.out" 2>"$T/self.err"
RC=$?
[ "$RC" -ne 0 ] && grep -q '"field":"in"' "$T/self.out" "$T/self.err" && pass "koto refuses an answer the run records for its own question" \
    || fail "a self-answer exited $RC: $(cat "$T/self.out" "$T/self.err")"
koto decisions answer --in=manager --text=Defer --by=person:owner -- worker8 "${Q##*/}" > "$T/person.out" 2>"$T/person.err"
RC=$?
[ "$RC" -ne 0 ] && grep -q '"field":"prompt"' "$T/person.out" "$T/person.err" && pass "koto refuses a person's answer with no prompt evidence" \
    || fail "an unproven person answer exited $RC: $(cat "$T/person.out" "$T/person.err")"

# --- --resume -----------------------------------------------------------------------

mkdir -p "$T/logbin"
printf '#!/bin/sh\necho "$*" >> "%s/shirabe.log"\nexec "%s" "$@"\n' "$T" "$SHIRABE" > "$T/logbin/shirabe"
chmod +x "$T/logbin/shirabe"
open fresh
: > "$T/shirabe.log"
G=$(PATH="$T/logbin:$PATH" bash "$GATE" --resume fresh 2>"$T/gate.err")
RC=$?
expect "--resume in a run that continues none" 0
[ -s "$T/shirabe.log" ] && fail "--resume in a fresh run called shirabe: $(cat "$T/shirabe.log")" || pass "--resume in a fresh run makes no shirabe call"

open worker4 --dispatched-by manager
at worker4 implementation implementation:1
attempt worker4 --result undecided --state implementation:1
raise worker4 --content "$T/q.json" --attempt "$A" --state implementation:1
Q4=$Q
open worker4b --continues worker4 --supersede --dispatched-by manager
put worker4b decide_question "$Q4"
gate --resume worker4b
expect "--resume while the question is open" 1
finding_says "--resume while the question is open" "still open"
manager_answers worker4 "$Q4"
ANS4=$ANS
gate --resume worker4b
expect "--resume with the answer not cited" 1
finding_says "--resume with the answer not cited" "is not cited yet"
attempt worker4b --result decided --chosen SQLite --basis "manager:$ANS"
gate --resume worker4b
expect "--resume once a deciding attempt cites the answer (implementation)" 11

open worker5 --dispatched-by manager
at worker5 analysis analysis:1
attempt worker5 --result undecided --state analysis:1
raise worker5 --content "$T/q.json" --attempt "$A" --state analysis:1
Q5=$Q
"$SHIRABE" question withdraw "$Q5" --in worker5 --reason "the dependency landed" > "$T/wd.out" 2>"$T/wd.err" \
    || fail "withdraw: $(cat "$T/wd.out" "$T/wd.err")"
open worker5b --continues worker5 --supersede
put worker5b decide_question "$Q5"
gate --resume worker5b
expect "--resume after the question was withdrawn" 1

# An answer from a dispatcher linked only after the raise carries no authority:
# the continuing run is not resumed on it, even once its attempt cites it.
# late's own decide_question is written first, for the check further down:
# once lateb takes late over, koto refuses every write to late.
put late decide_question "$Q_LATE"
open lateb --continues late --supersede
put lateb decide_question "$Q_LATE"
attempt lateb --result decided --chosen "defer it" --basis "manager:$ANS_LATE" --state deferral_approval:1
gate --resume lateb
expect "--resume on an answer from a dispatcher linked after the raise" 1
finding_says "--resume on an answer from a dispatcher linked after the raise" "carries no authority"
finding_says "--resume on it, who can still answer" "$WHO"

# The rewound session's check: its decide_question answered by a session with
# no authority over it holds the gate, whatever it cites.
gate late
expect "the check in a session whose question a late-linked dispatcher answered" 1
finding_says "the check in a session whose question a late-linked dispatcher answered" "carries no authority"
finding_says "the check, who can answer once it's raised again" "$WHO"

# --resume of an ordinary question asks only for its answer, cited: one raised
# for another arrival, or by another run, takes the run on as well.
open wr1 --dispatched-by manager
at wr1 analysis analysis:1
attempt wr1 --result undecided --state analysis:1
raise wr1 --content "$T/q.json" --attempt "$A" --state analysis:1
Q_WR_OTHER=$Q
manager_answers wr1 "$Q_WR_OTHER"
ANS_WR_OTHER=$ANS
arrive wr1 implementation
gate --arrive wr1
[ "$RC:$G" = "0:implementation:2" ] || fail "at wr1: --arrive printed [$G], exit $RC"
attempt wr1 --result undecided --state implementation:2
raise wr1 --content "$T/q.json" --attempt "$A" --state implementation:2
Q_WR=$Q
manager_answers wr1 "$Q_WR"
ANS_WR=$ANS
put wr1 decide_question "$Q_WR"
open wr2 --continues wr1 --supersede --dispatched-by manager
attempt wr2 --result decided --chosen SQLite --basis "manager:$ANS_WR_OTHER" --basis "manager:$ANS_WR" --basis "manager:$ANS4"
put wr2 decide_question "$Q_WR_OTHER"
gate --resume wr2
expect "--resume on another ordinary question of the same run" 10
put wr2 decide_question "$Q4"
gate --resume wr2
expect "--resume on another run's ordinary question" 11
put wr2 decide_question "$Q_WR"
gate --resume wr2
expect "--resume on the question the run waited on" 11
attempt wr2 --result undecided --state implementation:2
raise wr2 --content "$T/q.json" --attempt "$A" --state implementation:2
Q_WR_NEW=$Q
manager_answers wr2 "$Q_WR_NEW"
put wr2 decide_question "$Q_WR_NEW"
attempt wr2 --result decided --chosen SQLite --basis "manager:$ANS"
gate --resume wr2
expect "--resume on a question raised again for the same arrival" 11

# A deferral takes the run on only when it is the one the run waited on, or one
# raised for the same arrival in its place: not another of its deferrals, nor
# another run's, answered and cited as they are.
open wd0 --dispatched-by manager
at wd0 deferral_approval deferral_approval:1
attempt wd0 --result undecided --state deferral_approval:1
raise wd0 --content "$T/q.json" --attempt "$A" --state deferral_approval:1
Q_WD_THEIRS=$Q
manager_answers wd0 "$Q_WD_THEIRS"
ANS_WD_THEIRS=$ANS
open wd1 --dispatched-by manager
at wd1 deferral_approval deferral_approval:1
attempt wd1 --result undecided --state deferral_approval:1
raise wd1 --content "$T/q.json" --attempt "$A" --state deferral_approval:1
Q_WD_OTHER=$Q
manager_answers wd1 "$Q_WD_OTHER"
ANS_WD_OTHER=$ANS
arrive wd1 deferral_approval
gate --arrive wd1
[ "$RC:$G" = "0:deferral_approval:2" ] || fail "at wd1: --arrive printed [$G], exit $RC"
attempt wd1 --result undecided --state deferral_approval:2
raise wd1 --content "$T/q.json" --attempt "$A" --state deferral_approval:2
Q_WD=$Q
manager_answers wd1 "$Q_WD"
put wd1 decide_question "$Q_WD"
open wd2 --continues wd1 --supersede --dispatched-by manager
attempt wd2 --result decided --chosen "defer it" --basis "manager:$ANS_WD_OTHER" --basis "manager:$ANS" --basis "manager:$ANS_WD_THEIRS"
put wd2 decide_question "$Q_WD_OTHER"
gate --resume wd2
expect "--resume on another deferral of the same run" 1
finding_says "--resume on another deferral of the same run" "isn't the one this run waited on"
put wd2 decide_question "$Q_WD_THEIRS"
gate --resume wd2
expect "--resume on another run's deferral" 1
finding_says "--resume on another run's deferral" "another run's"
put wd2 decide_question "$Q_WD"
gate --resume wd2
expect "--resume on the deferral the run waited on" 16

# --- --answer: the rule /execute's park.sh calls --------------------------------------

gate --answer worker4 "$Q4"
[ "$RC:$G" = "0:manager:$ANS4" ] && pass "--answer prints the answer of the dispatcher linked before the raise" \
    || fail "--answer worker4 printed [$G], exit $RC: $(cat "$T/gate.err")"
if [ -n "$RECORDS" ]; then
    gate --answer solo8 "$Q_SOLO8"
    [ "$RC:$G" = "0:$OWNER_ANS" ] && pass "--answer prints a verified person's answer" \
        || fail "--answer solo8 printed [$G], exit $RC: $(cat "$T/gate.err")"
else
    skip_record "--answer prints a verified person's answer"
fi
gate --answer late "$Q_LATE"
[ "$RC:$G" = "0:" ] && pass "--answer prints nothing for a dispatcher linked after the raise" \
    || fail "--answer late printed [$G], exit $RC: $(cat "$T/gate.err")"
gate --answer worker5 "$Q5"
[ "$RC:$G" = "0:" ] && pass "--answer prints nothing for a withdrawn question" \
    || fail "--answer worker5 printed [$G], exit $RC: $(cat "$T/gate.err")"
gate --answer worker4
expect "--answer with no identity" 2
G=$(PATH="$T/badkoto:$PATH" bash "$GATE" --answer worker4 "$Q4" 2>"$T/gate.err")
RC=$?
expect "--answer with koto failing" 2

# --- a dispatcher koto records as an anchor -------------------------------------------
#
# An agent session's anchor holds the runs it opens (KOTO_ANCHOR on their
# init) and carries the dispatched-by link the runs don't: `boss` dispatched
# the agent sessions `own` and `heir`, and `top` dispatched `boss`. koto lets
# any session in that tree answer once the run readdresses its question, so
# each refusal below is an answer koto itself took.

# anchor <id> [koto session anchor open args...]: opens anchor-<id>.
anchor() {
    local id=$1
    shift
    koto session anchor open --harness-session "$id" --source startup "$@" > "$T/anchor.out" 2>"$T/anchor.err" \
        || { fail "koto session anchor open $id: $(cat "$T/anchor.out" "$T/anchor.err")"; finish; }
}
# defers <session> [raise args...]: its first deferral, asked about; the
# question's identity in $Q.
defers() {
    local s=$1
    shift
    at "$s" deferral_approval deferral_approval:1
    attempt "$s" --result undecided --state deferral_approval:1
    raise "$s" --content "$T/q.json" --attempt "$A" --state deferral_approval:1 "$@"
}
# readdress <raiser> <identity> <anchor:name|session:name>
readdress() {
    koto decisions readdress --in="$1" --to="$3" --by=session --reason "it decides" -- "$1" "${2##*/}" > "$T/readdress.out" 2>"$T/readdress.err" \
        || fail "readdress $2 to $3: $(cat "$T/readdress.out" "$T/readdress.err")"
}
# judged <label> <code> <session> <answerer>: the session cites the
# answerer's $ANS, and --approval exits <code>.
judged() {
    attempt "$3" --result decided --chosen "defer it" --basis "$4:$ANS" --state deferral_approval:1
    gate --approval "$3"
    expect "$1" "$2"
}
# prints <label> <raiser> <identity> <want>: --answer exits 0 printing <want>.
prints() {
    gate --answer "$2" "$3"
    [ "$RC:$G" = "0:$4" ] && pass "$1" || fail "$1: --answer printed [$G], exit $RC, want [$4]: $(cat "$T/gate.err")"
}
# origin_is <session> <dispatcher> <kind> [<changed_by>]: what koto records,
# so a case can't pass on a set-up koto reads some other way.
origin_is() {
    local got
    got=$(koto session origin "$1" | jq -r '.origin | "\(.dispatcher) \(.dispatcher_kind) \(.changed_by // "-")"')
    [ "$got" = "$2 $3 ${4:--}" ] || fail "the origin of $1 reads [$got], want [$2 $3 ${4:--}]"
}
# joins <session> <anchor>: a tick from that anchor's session, which koto
# records as the anchor holding the run too.
joins() {
    KOTO_ANCHOR="$2" tick "$1" '{"step":"implementation"}'
    koto context exists "$1" "koto/links/held-by/$2" > /dev/null || fail "$1 holds no held-by link to $2"
}

anchor top
anchor boss --dispatched-by anchor-top
anchor own --dispatched-by anchor-boss
# heir's record names boss with a workspace prefix, as one opened by a cloud
# launcher does, so koto writes the dispatcher again when heir continues a run.
anchor heir --dispatched-by anchor-boss --dispatcher-prefix 0123456789abcdef

# Each call as its own session makes it, with its KOTO_ANCHOR: answering the
# run's question doesn't make the dispatcher one of the anchors that hold it.
KOTO_ANCHOR=anchor-own open an1
KOTO_ANCHOR=anchor-own defers an1
Q_AN1=$Q
origin_is an1 anchor-boss anchor
KOTO_ANCHOR=anchor-boss answers anchor-boss an1 "$Q_AN1"
ANS_AN1=$ANS
KOTO_ANCHOR=anchor-own judged "an answer settled by the anchor that dispatched the run, linked before the question was raised, passes the gate" 0 an1 anchor-boss
prints "--answer prints the dispatching anchor's answer" an1 "$Q_AN1" "anchor-boss:$ANS_AN1"

# A step: a batch child is read against its parent run's dispatcher.
KOTO_ANCHOR=anchor-own open anp
KOTO_ANCHOR=anchor-own open anp.step --parent anp
defers anp.step
answers anchor-boss anp.step "$Q"
judged "a step whose parent run an anchor dispatched: that anchor's answer" 0 anp.step anchor-boss
prints "--answer, asked for the parent run, prints the dispatching anchor's answer to the step" anp "$Q" "anchor-boss:$ANS"
KOTO_ANCHOR=anchor-own open anp.own --parent anp
defers anp.own
readdress anp.own "$Q" anchor:anchor-own
answers anchor-own anp.own "$Q"
judged "a step answered by the anchor that holds its run" 1 anp.own anchor-own
answers_next "a step answered by the anchor that holds its run"
prints "--answer prints nothing for a step answered by the anchor that holds its run" anp "$Q" ""
grep -F "$WHO" "$T/gate.err" > /dev/null \
    && pass "and its stderr says who can still answer" || fail "--answer's stderr: $(cat "$T/gate.err")"
KOTO_ANCHOR=anchor-own open anp.up --parent anp
defers anp.up
readdress anp.up "$Q" session:anp
answers anp anp.up "$Q"
judged "a step answered by its parent run" 1 anp.up anp
KOTO_ANCHOR=anchor-own open anp.lk --parent anp --dispatched-by anp
defers anp.lk
answers anp anp.lk "$Q"
judged "a step answered by its parent run, linked as its dispatcher" 1 anp.lk anp
# The refusal never names a session whose answer the gate would refuse. koto
# reads a step's origin through the anchor that holds it, but the step counts
# its parent run's dispatcher: another one here, and below the parent itself.
anchor top9
anchor boss9 --dispatched-by anchor-top9
anchor own9 --dispatched-by anchor-boss9
open sidework --dispatched-by anchor-top9
KOTO_ANCHOR=anchor-own9 open anside --dispatched-by sidework
KOTO_ANCHOR=anchor-own9 open anside.step --parent anside
origin_is anside.step anchor-boss9 anchor
defers anside.step
answers anchor-boss9 anside.step "$Q"
judged "a step answered by its worker's coordinator, its parent run linked to another" 1 anside.step anchor-boss9
answers_next "a step whose parent run is linked to another dispatcher"
attempt anside.step --result undecided --state deferral_approval:1
raise anside.step --content "$T/q.json" --attempt "$A" --state deferral_approval:1 --to session:sidework
answers sidework anside.step "$Q"
gate --answer anside "$Q"
[ "$RC:$G" = "0:sidework:$ANS" ] && pass "and the one it names counts, once the step raises again" || fail "sidework's answer to anside.step: [$G], exit $RC: $(cat "$T/gate.err")"
anchor anphand --dispatched-by anp
KOTO_ANCHOR=anchor-anphand open anp.hand --parent anp
origin_is anp.hand anp anchor
defers anp.hand
answers anp anp.hand "$Q"
judged "a step answered by its parent run, which dispatched the step's worker" 1 anp.hand anp
answers_next "a step whose worker its parent run dispatched"

# The run continued in the same agent session (--resume): koto marks the
# anchor's origin changed_by continues, with the same dispatcher.
KOTO_ANCHOR=anchor-heir open anr
at anr implementation implementation:1
attempt anr --result undecided --state implementation:1
raise anr --content "$T/q.json" --attempt "$A" --state implementation:1
answers anchor-boss anr "$Q"
KOTO_ANCHOR=anchor-heir open anr2 --continues anr --supersede
origin_is anr2 anchor-boss anchor continues
put anr2 decide_question "$Q"
attempt anr2 --result decided --chosen SQLite --basis "anchor-boss:$ANS"
gate --resume anr2
expect "--resume on the dispatching anchor's answer, in a run continued in the same agent session" 11
KOTO_ANCHOR=anchor-heir open anr3
origin_is anr3 anchor-boss anchor continues
defers anr3
answers anchor-boss anr3 "$Q"
judged "a fresh run of an agent session that continued one before" 0 anr3 anchor-boss

# A handed-over run: another agent session continues it, and its origin is
# still the anchor that dispatched the first. `aide` opened `helper`, so only
# the run it took over names `boss`.
anchor aide --dispatched-by anchor-boss
anchor helper --dispatched-by anchor-aide
KOTO_ANCHOR=anchor-own open anh
KOTO_ANCHOR=anchor-helper open anh2 --continues anh --supersede
origin_is anh2 anchor-boss anchor continues
defers anh2
answers anchor-boss anh2 "$Q"
judged "a handed-over run whose origin is an anchor: that anchor's answer" 0 anh2 anchor-boss
KOTO_ANCHOR=anchor-own open anh3
defers anh3
answers anchor-boss anh3 "$Q"
KOTO_ANCHOR=anchor-heir open anh4 --continues anh3 --supersede
prints "--answer, in a run handed over after its question to a worker of the same dispatcher" anh4 "$Q" "anchor-boss:$ANS"
# Every anchor that held the run, before or after it raised, is the run.
KOTO_ANCHOR=anchor-own open anh5
KOTO_ANCHOR=anchor-heir open anh6 --continues anh5 --supersede
defers anh6
readdress anh6 "$Q" anchor:anchor-own
answers anchor-own anh6 "$Q"
judged "a handed-over run answered by its predecessor's anchor" 1 anh6 anchor-own
KOTO_ANCHOR=anchor-own open anh7
defers anh7
readdress anh7 "$Q" anchor:anchor-heir
answers anchor-heir anh7 "$Q"
KOTO_ANCHOR=anchor-heir open anh8 --continues anh7 --supersede
prints "--answer prints nothing for the anchor of the worker that took the run over" anh8 "$Q" ""
# A later run of `helper` reads `boss` as its origin too, but continues
# nothing of boss's: no link shows when that began.
KOTO_ANCHOR=anchor-helper open anh9
origin_is anh9 anchor-boss anchor continues
defers anh9
answers anchor-boss anh9 "$Q"
judged "a fresh run of a worker whose dispatcher changed by a takeover" 1 anh9 anchor-boss
answers_next "a fresh run of a worker whose dispatcher changed by a takeover"

# The run's own anchor.
KOTO_ANCHOR=anchor-own open ano1
defers ano1
readdress ano1 "$Q" anchor:anchor-own
answers anchor-own ano1 "$Q"
judged "the run's own anchor" 1 ano1 anchor-own
KOTO_ANCHOR=anchor-own open ano2 --dispatched-by anchor-own
origin_is ano2 anchor-own workflow
defers ano2
answers anchor-own ano2 "$Q"
judged "the run's own anchor, linked as its dispatcher" 1 ano2 anchor-own
finding_says "the run's own anchor, linked as its dispatcher" "approves nothing"
answers_next "the run's own anchor, linked as its dispatcher"
open alone
defers alone
gate --approval alone
expect "a run with no dispatcher" 1
answers_next "a run with no dispatcher"
KOTO_ANCHOR=anchor-own open ano3 --dispatched-by anchor-heir
defers ano3
answers anchor-heir ano3 "$Q"
joins ano3 anchor-heir
prints "--answer prints nothing for a dispatcher whose anchor joined the run after the raise" ano3 "$Q" ""
# After a /clear the agent session has a new anchor, linked to its dispatcher
# and to the anchor it had before: that one is the same agent too.
PROCESS="$(uname -n):$$:1"
anchor before --dispatched-by anchor-boss --process "$PROCESS"
koto session anchor open --harness-session after --source clear --dispatched-by anchor-boss --process "$PROCESS" > "$T/anchor.out" 2>"$T/anchor.err" \
    || fail "koto session anchor open after a clear: $(cat "$T/anchor.out" "$T/anchor.err")"
koto context exists anchor-after koto/links/dispatched-by/anchor-before > /dev/null || fail "anchor-after holds no link to anchor-before"
KOTO_ANCHOR=anchor-after open ano4 --dispatched-by anchor-before
defers ano4
answers anchor-before ano4 "$Q"
judged "the anchor the agent session had before a clear, linked as the run's dispatcher" 1 ano4 anchor-before
KOTO_ANCHOR=anchor-after open ano5
defers ano5
answers anchor-boss ano5 "$Q"
judged "the dispatching anchor's answer to a run opened after a clear" 0 ano5 anchor-boss

# The run itself, and one it continues: koto takes no such answer.
KOTO_ANCHOR=anchor-own open anl
KOTO_ANCHOR=anchor-own open anl2 --continues anl --supersede
defers anl2
if koto decisions answer --in=anl2 --text=SQLite --by=session -- anl2 "${Q##*/}" > "$T/ans.out" 2>"$T/ans.err"; then
    ANS=$(jq -r '.decision.id // .id // empty' "$T/ans.out")
    judged "the run itself, under an anchor" 1 anl2 anl2
else
    pass "koto refuses an answer by the run itself, under an anchor"
fi
if koto decisions readdress --in=anl2 --to=session:anl --by=session --reason "it decides" -- anl2 "${Q##*/}" > "$T/readdress.out" 2>"$T/readdress.err" \
    && koto decisions answer --in=anl --text=SQLite --by=session -- anl2 "${Q##*/}" > "$T/ans.out" 2>"$T/ans.err"; then
    ANS=$(jq -r '.decision.id // .id // empty' "$T/ans.out")
    judged "a session the run continues, under an anchor" 1 anl2 anl
else
    pass "koto refuses an answer by a session the run continues, under an anchor"
fi

# Linked after the raise: the run to the anchor, and the run to its holding
# anchor.
open anlate
defers anlate
koto session link anlate --dispatched-by anchor-boss > "$T/link.out" 2>"$T/link.err" || fail "link anlate: $(cat "$T/link.out" "$T/link.err")"
readdress anlate "$Q" anchor:anchor-boss
answers anchor-boss anlate "$Q"
judged "an anchor the run was linked to after the raise" 1 anlate anchor-boss
anchor joiner --dispatched-by anchor-boss
open anheld
defers anheld
joins anheld anchor-joiner
origin_is anheld anchor-boss anchor
readdress anheld "$Q" anchor:anchor-boss
answers anchor-boss anheld "$Q"
prints "--answer prints nothing for the dispatcher of an anchor that held the run only after the raise" anheld "$Q" ""

# The holding anchor's own link at the raise's millisecond, with no time, or
# with one in another form: none of them shows it came first. The stand-in
# changes only that link's time.
KOTO_BIN=$(command -v koto)
mkdir -p "$T/timekoto"
cat > "$T/timekoto/koto" <<EOF
#!/bin/sh
case "\$1 \$2 \$4" in
    "context history koto/links/dispatched-by/anchor-boss")
        "$KOTO_BIN" "\$@" | jq --arg t "\$LINK_TIME" 'map(if \$t == "" then del(.timestamp) else .timestamp = \$t end)' ;;
    "context list --prefix")
        [ "\$3" != "\${UNLISTED:-}" ] || { echo "list failed" >&2; exit 1; }
        exec "$KOTO_BIN" "\$@" ;;
    *) exec "$KOTO_BIN" "\$@" ;;
esac
EOF
chmod +x "$T/timekoto/koto"
G=$(UNLISTED=anchor-own LINK_TIME=2020-01-01T00:00:00.000Z PATH="$T/timekoto:$PATH" bash "$GATE" --answer an1 "$Q_AN1" 2>"$T/gate.err")
RC=$?
expect "a holding anchor whose links can't be read" 2
[ -z "$G" ] && pass "and no answer is printed for it" || fail "an answer was printed: [$G]"
RAISED=$(koto decisions history -- "$Q_AN1" | jq -r '[.entries[] | select(.entry == "raise")][0].time')
# timed <label> <time> <want>
timed() {
    G=$(LINK_TIME="$2" PATH="$T/timekoto:$PATH" bash "$GATE" --answer an1 "$Q_AN1" 2>"$T/gate.err")
    RC=$?
    [ "$RC:$G" = "0:$3" ] && pass "$1" || fail "$1: printed [$G], exit $RC, want [$3]: $(cat "$T/gate.err")"
}
timed "an anchor's link older than the raise counts through the stand-in" "2020-01-01T00:00:00.000Z" "anchor-boss:$ANS_AN1"
timed "an anchor's link at the raise's own millisecond doesn't count" "$RAISED" ""
timed "an anchor's link with no time doesn't count" "" ""
timed "an anchor's link with a time in another form doesn't count" "2020-01-01" ""

# A dispatcher changed: by a launcher's correction, which koto shows no time
# for, and between the run and the one that continues it, each way.
anchor fixed --dispatched-by anchor-top
koto session anchor correct --anchor anchor-fixed --old anchor-top --new anchor-boss > "$T/correct.out" 2>"$T/correct.err" \
    || fail "correct anchor-fixed: $(cat "$T/correct.out" "$T/correct.err")"
KOTO_ANCHOR=anchor-fixed open anc
origin_is anc anchor-boss anchor correction
defers anc
answers anchor-boss anc "$Q"
judged "a dispatcher recorded by a correction" 1 anc anchor-boss
# Each answer is read from the run that continues the raiser, whose dispatcher
# is the one that changed.
anchor rival --dispatched-by anchor-top
anchor rivalhand --dispatched-by anchor-rival
KOTO_ANCHOR=anchor-boss open lead
open anw --dispatched-by lead
defers anw
answers lead anw "$Q"
prints "a workflow dispatcher's answer, before the handover to another dispatcher's worker" anw "$Q" "lead:$ANS"
KOTO_ANCHOR=anchor-rivalhand open anw2 --continues anw --supersede
origin_is anw2 anchor-rival anchor
prints "a lineage whose dispatcher changed from a workflow to an anchor" anw2 "$Q" ""
KOTO_ANCHOR=anchor-own open anw3
defers anw3
answers anchor-boss anw3 "$Q"
prints "a dispatching anchor's answer, before the handover to a workflow's run" anw3 "$Q" "anchor-boss:$ANS"
open anw4 --continues anw3 --supersede --dispatched-by lead
origin_is anw4 lead workflow
prints "a lineage whose dispatcher changed from an anchor to a workflow" anw4 "$Q" ""
KOTO_ANCHOR=anchor-own open anw5
defers anw5
answers anchor-boss anw5 "$Q"
open anw6 --continues anw5 --supersede --dispatched-by anchor-rival
prints "a lineage whose dispatcher changed from one anchor to another" anw6 "$Q" ""
# Unchanged, though koto names it two ways: a run linked to the coordinator's
# run and held by a worker of the coordinator's anchor, continued by another
# worker of it, reads the anchor.
KOTO_ANCHOR=anchor-own open anw7 --dispatched-by lead
defers anw7 --to anchor:anchor-boss
readdress anw7 "$Q" session:lead
answers lead anw7 "$Q"
KOTO_ANCHOR=anchor-heir open anw8 --continues anw7 --supersede
origin_is anw8 anchor-boss anchor continues
prints "a workflow dispatcher's answer, the run continued by another worker of the same coordinator" anw8 "$Q" "lead:$ANS"

# Above the dispatcher: the walk counts an anchor when it reaches one, and
# goes no further.
KOTO_ANCHOR=anchor-own open anu
defers anu
readdress anu "$Q" anchor:anchor-top
answers anchor-top anu "$Q"
judged "an anchor above the anchor that dispatched the run" 1 anu anchor-top
KOTO_ANCHOR=anchor-own open anu2 --dispatched-by lead
defers anu2 --to anchor:anchor-top
answers anchor-top anu2 "$Q"
judged "the anchor that dispatched the workflow which dispatched the run" 0 anu2 anchor-top

# A dispatcher name koto held no session for when it was linked: a session
# opened under that name since isn't shown to be the one that dispatched.
anchor orphan --dispatched-by anchor-ghost
anchor ghost
KOTO_ANCHOR=anchor-orphan open ang
origin_is ang anchor-ghost anchor
defers ang
answers anchor-ghost ang "$Q"
judged "a dispatcher koto held no session for when the link was written" 1 ang anchor-ghost

# --- the agent session behind the answer ----------------------------------------------
#
# koto stamps the agent session that made each entry (CLAUDE_CODE_SESSION_ID,
# and KOTO_ANCHOR when it names an anchor it holds) on the raise, the attempts
# and the answer. as_agent <id> <anchor> <command...> makes a call as that
# agent session makes it.
as_agent() {
    local h=$1 a=$2
    shift 2
    CLAUDE_CODE_SESSION_ID="$h" KOTO_ANCHOR="$a" "$@"
}
# stamped <answerer> <id> <harness>: the answer in $ANS carries that stamp, so
# a case can't pass on an answer koto stamped some other way.
stamped() {
    local got
    got=$(koto decisions show -- "$1" "$ANS" | jq -r '.decision.decider.harness.value')
    [ "$got" = "$2" ] || fail "the answer $1:$ANS is stamped [$got], want [$2]"
}

# Its first anchor, linked by hand as the dispatcher of a run no anchor holds.
anchor agent --dispatched-by anchor-boss
as_agent agent "" open ags1 --dispatched-by anchor-agent
as_agent agent "" defers ags1
as_agent agent "" answers anchor-agent ags1 "$Q"
stamped anchor-agent agent
judged "the asking agent session's first anchor, holding nothing" 1 ags1 anchor-agent

# The same with no stamp on the answer: the anchor's name still tells.
as_agent agent "" open ags2 --dispatched-by anchor-agent
as_agent agent "" defers ags2
UNSTAMPED=1
answers anchor-agent ags2 "$Q"
UNSTAMPED=""
judged "the asking agent session's first anchor, the answer not stamped" 1 ags2 anchor-agent
finding_says "the asking agent session's first anchor, the answer not stamped" "given by the agent session that asked"

# A second one it opened itself, which its name doesn't tell.
anchor second --dispatched-by anchor-boss
as_agent agent "" open ags3 --dispatched-by anchor-second
as_agent agent "" defers ags3
as_agent agent "" answers anchor-second ags3 "$Q"
stamped anchor-second agent
judged "a second anchor the asking agent session opened itself" 1 ags3 anchor-second
finding_says "a second anchor the asking agent session opened itself" "given by the agent session that asked"

# The one from before a /clear, which the anchor after it names as its
# dispatcher: koto then keeps one link for both, so only the stamp tells.
PROCESS2="$(uname -n):$$:2"
anchor cleared --dispatched-by anchor-boss --process "$PROCESS2"
koto session anchor open --harness-session fresh1 --source clear --dispatched-by anchor-cleared --process "$PROCESS2" > "$T/anchor.out" 2>"$T/anchor.err" \
    || fail "koto session anchor open fresh1: $(cat "$T/anchor.out" "$T/anchor.err")"
as_agent fresh1 anchor-fresh1 open ags4
origin_is ags4 anchor-cleared anchor
as_agent fresh1 anchor-fresh1 defers ags4
as_agent fresh1 anchor-fresh1 answers anchor-cleared ags4 "$Q"
stamped anchor-cleared fresh1
judged "the anchor from before a clear, named as the dispatcher of the one after it" 1 ags4 anchor-cleared

# The same, with the anchor that held the run since removed: its links go
# with it.
anchor cleared3 --dispatched-by anchor-boss --process "$PROCESS2.3"
koto session anchor open --harness-session fresh3 --source clear --dispatched-by anchor-boss --process "$PROCESS2.3" > "$T/anchor.out" 2>"$T/anchor.err" \
    || fail "koto session anchor open fresh3: $(cat "$T/anchor.out" "$T/anchor.err")"
as_agent fresh3 anchor-fresh3 open ags5 --dispatched-by anchor-cleared3
as_agent fresh3 anchor-fresh3 defers ags5
as_agent fresh3 anchor-fresh3 answers anchor-cleared3 ags5 "$Q"
Q_AGS5=$Q
prints "the anchor from before a clear, while the one after it is there" ags5 "$Q_AGS5" ""
koto session cleanup anchor-fresh3 > "$T/clean.out" 2>"$T/clean.err" || fail "cleanup anchor-fresh3: $(cat "$T/clean.out" "$T/clean.err")"
koto session origin anchor-fresh3 > "$T/origin.out" 2>&1 && fail "anchor-fresh3 is still held after its cleanup"
prints "the anchor from before a clear, once the one after it was removed" ags5 "$Q_AGS5" ""

# Raised before a /clear and answered after it: the attempt that cites the
# answer carries the new id.
anchor later4 --dispatched-by anchor-boss
as_agent cleared4 "" open ags7 --dispatched-by anchor-later4
as_agent cleared4 "" defers ags7
as_agent fresh4 "" answers anchor-later4 ags7 "$Q"
as_agent fresh4 "" judged "an answer by the agent session that cites it, under an id the raise doesn't carry" 1 ags7 anchor-later4
finding_says "an answer by the agent session that cites it, under an id the raise doesn't carry" "given by the agent session that asked"

# The same, read before any attempt carries the new id, as --answer reads it
# for a waiting run: the anchor after the /clear names the one before it.
# clears <new id> <process or nothing>: the /clear the start hook reports.
clears() {
    koto session anchor open --harness-session "$1" --source clear --dispatched-by anchor-boss ${2:+--process "$2"} > "$T/anchor.out" 2>"$T/anchor.err" \
        || fail "koto session anchor open $1: $(cat "$T/anchor.out" "$T/anchor.err")"
}
anchor cleared5 --dispatched-by anchor-boss --process "$PROCESS2.5"
anchor other5 --dispatched-by anchor-boss
as_agent cleared5 anchor-cleared5 open ags10 --dispatched-by anchor-other5
as_agent cleared5 anchor-cleared5 defers ags10
clears fresh5 "$PROCESS2.5"
as_agent fresh5 anchor-fresh5 answers anchor-other5 ags10 "$Q"
stamped anchor-other5 fresh5
prints "a second anchor the agent opened, answered after a clear" ags10 "$Q" ""
grep "given by the agent session that asked" "$T/gate.err" > /dev/null && pass "and it says why" || fail "it says [$(cat "$T/gate.err")]"

# The second one opened under the agent's own process, so the /clear continues
# that one: only the process connects them to the one that asked.
anchor cleared6 --dispatched-by anchor-boss --process "$PROCESS2.6"
anchor other6 --dispatched-by anchor-boss --process "$PROCESS2.6"
as_agent cleared6 anchor-cleared6 open ags11 --dispatched-by anchor-other6
as_agent cleared6 anchor-cleared6 defers ags11
clears fresh6 "$PROCESS2.6"
as_agent fresh6 anchor-fresh6 answers anchor-other6 ags11 "$Q"
prints "a second anchor of the agent's process, answered after a clear" ags11 "$Q" ""

# A /clear koto recorded no predecessor for: nothing connects the agent
# session that answered to the anchor it answered in.
anchor cleared7 --dispatched-by anchor-boss
anchor other7 --dispatched-by anchor-boss
as_agent cleared7 anchor-cleared7 open ags12 --dispatched-by anchor-other7
as_agent cleared7 anchor-cleared7 defers ags12
clears fresh7 ""
as_agent fresh7 anchor-fresh7 answers anchor-other7 ags12 "$Q"
prints "an answer by an agent session koto doesn't connect to the anchor" ags12 "$Q" ""
as_agent cleared7 anchor-cleared7 open ags13 --dispatched-by anchor-other7
as_agent cleared7 anchor-cleared7 defers ags13
as_agent fresh7 anchor-other7 answers anchor-other7 ags13 "$Q"
prints "the same, naming that anchor as its own" ags13 "$Q" ""

# The coordinator, itself cleared since, answers in the anchor the run's link
# names: koto connects the two, so it counts.
anchor chief5 --process "$PROCESS2.7"
anchor hand5 --dispatched-by anchor-chief5
as_agent hand5 anchor-hand5 open ags14
as_agent hand5 anchor-hand5 defers ags14
clears chief6 "$PROCESS2.7"
as_agent chief6 anchor-chief6 answers anchor-chief5 ags14 "$Q"
stamped anchor-chief5 chief6
as_agent hand5 anchor-hand5 judged "the dispatching anchor's answer, its agent session cleared since" 0 ags14 anchor-chief5

# In the dispatcher's own anchor, but given by the asking agent session.
as_agent own anchor-own open ags6
as_agent own anchor-own defers ags6
as_agent own anchor-own answers anchor-boss ags6 "$Q"
stamped anchor-boss own
as_agent own anchor-own judged "an answer in the dispatching anchor, given by the asking agent session" 1 ags6 anchor-boss
finding_says "an answer in the dispatching anchor, given by the asking agent session" "given by the agent session that asked"

# The real dispatcher, stamped: its own id is not the run's.
as_agent own anchor-own open ags8
as_agent own anchor-own defers ags8
as_agent boss anchor-boss answers anchor-boss ags8 "$Q"
stamped anchor-boss boss
as_agent own anchor-own judged "the dispatching anchor's answer, each call stamped by its own agent session" 0 ags8 anchor-boss
# A coordinator that recorded an attempt of its own on the question first is
# still not the run.
as_agent own anchor-own open ags9
as_agent own anchor-own defers ags9
as_agent boss anchor-boss "$SHIRABE" question attempt --in anchor-boss --what "cache store" --result undecided --state deferral_approval:1 > "$T/att.out" 2>"$T/att.err" || true
as_agent boss anchor-boss answers anchor-boss ags9 "$Q"
as_agent own anchor-own judged "the dispatching anchor's answer, after an attempt of its own" 0 ags9 anchor-boss
# A coordinator whose /clear koto recorded nothing for: refused on purpose,
# since koto's record doesn't tell it from any other agent session, and said
# with the way on.
anchor chief8
anchor hand8 --dispatched-by anchor-chief8
as_agent hand8 anchor-hand8 open ags15
as_agent hand8 anchor-hand8 defers ags15
clears chief9 ""
as_agent chief9 anchor-chief9 answers anchor-chief8 ags15 "$Q"
as_agent hand8 anchor-hand8 judged "the dispatching anchor's answer, its agent session cleared with nothing recorded" 1 ags15 anchor-chief8
finding_says "a coordinator koto doesn't connect to its anchor" "koto recorded nothing that connects"
answers_next "a coordinator koto doesn't connect to its anchor"

# --- a workflow the asking agent session opened ----------------------------------------

# One agent session opens a run and its parent: koto names its anchor in both
# and stamps the answer, so it is the agent answering itself.
as_agent own anchor-own open agparent
as_agent own anchor-own open agchild --dispatched-by agparent
as_agent own anchor-own defers agchild --to session:agparent
as_agent own anchor-own answers agparent agchild "$Q"
stamped agparent own
as_agent own anchor-own judged "a workflow the asking agent session opened" 1 agchild agparent
finding_says "a workflow the asking agent session opened" "given by the agent session that asked"
# The stamp alone tells, for a workflow no anchor holds; the anchor alone, for
# an answer with no stamp.
as_agent own "" open agp2
as_agent own "" open agc2 --dispatched-by agp2
as_agent own "" defers agc2 --to session:agp2
as_agent own "" answers agp2 agc2 "$Q"
as_agent own "" judged "a workflow it opened that no anchor holds" 1 agc2 agp2
KOTO_ANCHOR=anchor-own open agp3
KOTO_ANCHOR=anchor-own open agc3 --dispatched-by agp3
KOTO_ANCHOR=anchor-own defers agc3 --to session:agp3
answers agp3 agc3 "$Q"
prints "a workflow it opened, the answer not stamped" agc3 "$Q" ""
# Its question passed up to the dispatcher above both: that answer counts, as
# it does for a step /execute's own session opened.
as_agent own anchor-own open agp4 --dispatched-by anchor-boss
as_agent own anchor-own open agc4 --dispatched-by agp4
as_agent own anchor-own defers agc4 --to anchor:anchor-boss
as_agent boss anchor-boss answers anchor-boss agc4 "$Q"
as_agent own anchor-own judged "the dispatcher above a workflow the same agent session opened" 0 agc4 anchor-boss
# A coordinator's workflow, answered by its own agent session.
as_agent boss anchor-boss open bosswork
as_agent own anchor-own open agc5 --dispatched-by bosswork
as_agent own anchor-own defers agc5 --to session:bosswork
as_agent boss anchor-boss answers bosswork agc5 "$Q"
stamped bosswork boss
as_agent own anchor-own judged "a workflow dispatcher's answer, each call stamped by its own agent session" 0 agc5 bosswork
# The same workflow, answered by the asking agent session, and by one koto
# connects to neither.
as_agent own anchor-own open agc6 --dispatched-by bosswork
as_agent own anchor-own defers agc6 --to session:bosswork
as_agent own anchor-own answers bosswork agc6 "$Q"
as_agent own anchor-own judged "an answer in the dispatching workflow, given by the asking agent session" 1 agc6 bosswork
finding_says "an answer in the dispatching workflow, given by the asking agent session" "given by the agent session that asked"
as_agent own anchor-own open agc7 --dispatched-by bosswork
as_agent own anchor-own defers agc7 --to session:bosswork
as_agent stray "" answers bosswork agc7 "$Q"
prints "an answer in the dispatching workflow, by an agent session koto doesn't connect to it" agc7 "$Q" ""
# Opened before a /clear and answered after it.
anchor cleared9 --dispatched-by anchor-boss --process "$PROCESS2.9"
as_agent cleared9 anchor-cleared9 open agp8
as_agent cleared9 anchor-cleared9 open agc8 --dispatched-by agp8
as_agent cleared9 anchor-cleared9 defers agc8 --to session:agp8
clears fresh9 "$PROCESS2.9"
as_agent fresh9 anchor-fresh9 answers agp8 agc8 "$Q"
prints "a workflow it opened, answered after a clear" agc8 "$Q" ""

# The same agent session's workflow, its answer not stamped, once an anchor
# that would show it is gone: the record can no longer tell, so it approves
# nothing. gone <anchor>: koto removes it.
gone() {
    koto session cleanup "$1" > "$T/clean.out" 2>"$T/clean.err" || fail "cleanup $1: $(cat "$T/clean.out" "$T/clean.err")"
    koto session origin "$1" > "$T/origin.out" 2>&1 && fail "$1 is still held after its cleanup"
}
# The one that held the run, opened after a /clear.
anchor cleared10 --dispatched-by anchor-boss --process "$PROCESS2.10"
as_agent cleared10 anchor-cleared10 open agp9
clears fresh10 "$PROCESS2.10"
as_agent fresh10 anchor-fresh10 open agc9 --dispatched-by agp9
as_agent fresh10 anchor-fresh10 defers agc9 --to session:agp9
answers agp9 agc9 "$Q"
prints "a workflow it opened before a clear, while the anchor after it is there" agc9 "$Q" ""
gone anchor-fresh10
judged "a workflow it opened before a clear, once the anchor that held the run was removed" 1 agc9 agp9
finding_says "a workflow it opened before a clear, once the anchor that held the run was removed" "needs a verified person's answer"
# The one that held the run, the workflow held by a second one of the same
# process.
anchor twin11 --dispatched-by anchor-boss --process "$PROCESS2.11"
anchor twin12 --dispatched-by anchor-boss --process "$PROCESS2.11"
as_agent twin12 anchor-twin12 open agp10
as_agent twin11 anchor-twin11 open agc10 --dispatched-by agp10
as_agent twin11 anchor-twin11 defers agc10 --to session:agp10
answers agp10 agc10 "$Q"
prints "a workflow a second anchor of its process holds, while both are there" agc10 "$Q" ""
gone anchor-twin11
prints "a workflow a second anchor of its process holds, once the run's was removed" agc10 "$Q" ""
# The one that held the workflow.
anchor twin13 --dispatched-by anchor-boss --process "$PROCESS2.13"
anchor twin14 --dispatched-by anchor-boss --process "$PROCESS2.13"
as_agent twin14 anchor-twin14 open agp11
as_agent twin13 anchor-twin13 open agc11 --dispatched-by agp11
as_agent twin13 anchor-twin13 defers agc11 --to session:agp11
answers agp11 agc11 "$Q"
gone anchor-twin14
prints "a workflow a second anchor of its process held, once that one was removed" agc11 "$Q" ""
# One the workflow's anchor continues, resumed by another process.
anchor twin15 --dispatched-by anchor-boss --process "$PROCESS2.15" --transcript-path "$T/twin15.jsonl"
anchor twin16 --dispatched-by anchor-boss --process "$PROCESS2.15"
koto session anchor open --harness-session twin17 --source resume --dispatched-by anchor-boss --process "$PROCESS2.17" --transcript-path "$T/twin15.jsonl" > "$T/anchor.out" 2>"$T/anchor.err" \
    || fail "koto session anchor open twin17: $(cat "$T/anchor.out" "$T/anchor.err")"
koto context exists anchor-twin17 koto/links/dispatched-by/anchor-twin15 > /dev/null || fail "anchor-twin17 doesn't continue anchor-twin15"
as_agent twin17 anchor-twin17 open agp12
as_agent twin16 anchor-twin16 open agc12 --dispatched-by agp12
as_agent twin16 anchor-twin16 defers agc12 --to session:agp12
answers agp12 agc12 "$Q"
prints "a workflow an anchor that continues one of its process holds" agc12 "$Q" ""
gone anchor-twin15
prints "the same, once the one it continues was removed" agc12 "$Q" ""
# A coordinator's workflow still counts beside an anchor koto removed that has
# nothing to do with either.
anchor bystander --dispatched-by anchor-boss
gone anchor-bystander
as_agent own anchor-own open agc13 --dispatched-by bosswork
as_agent own anchor-own defers agc13 --to session:bosswork
as_agent boss anchor-boss answers bosswork agc13 "$Q"
as_agent own anchor-own judged "a workflow dispatcher's answer, an unrelated anchor removed" 0 agc13 bosswork

# The asking agent session in the anchor above the dispatcher, which counts
# when that anchor's own agent session answers there (anu2).
as_agent boss anchor-boss open toplead
as_agent own anchor-own open agu --dispatched-by toplead
as_agent own anchor-own defers agu --to anchor:anchor-top
as_agent own anchor-own answers anchor-top agu "$Q"
stamped anchor-top own
as_agent own anchor-own judged "an answer in the anchor above the dispatcher, given by the asking agent session" 1 agu anchor-top
as_agent own anchor-own open agu2 --dispatched-by toplead
as_agent own anchor-own defers agu2 --to anchor:anchor-top
as_agent top anchor-top answers anchor-top agu2 "$Q"
as_agent own anchor-own judged "the anchor above the dispatcher, given by its own agent session" 0 agu2 anchor-top

# A handed-over run keeps that refusal: the first agent session's answer, and
# the one that continues it, in the dispatching anchor.
as_agent own anchor-own open agh1
as_agent own anchor-own defers agh1
as_agent own anchor-own answers anchor-boss agh1 "$Q"
as_agent heir anchor-heir open agh2 --continues agh1 --supersede
origin_is agh2 anchor-boss anchor continues
as_agent heir anchor-heir judged "a handed-over run, answered by the agent session that asked" 1 agh2 anchor-boss
as_agent own anchor-own open agh3
as_agent own anchor-own defers agh3
as_agent heir anchor-heir open agh4 --continues agh3 --supersede
as_agent heir anchor-heir answers anchor-boss agh3 "$Q"
as_agent heir anchor-heir judged "a handed-over run, answered by the agent session that continues it" 1 agh4 anchor-boss

# A coordinator is replaced: its successor's run continues its own, and the
# workers' runs live on. koto still names the replaced one as their
# dispatcher, so the new one's answer doesn't count, and the refusal says who
# can answer; it counts once koto records the new one as the run's dispatcher.
anchor lead5
as_agent lead5 anchor-lead5 open steer5
anchor crew5 --dispatched-by anchor-lead5
as_agent crew5 anchor-crew5 open taken1 --dispatched-by steer5
as_agent crew5 anchor-crew5 defers taken1 --to session:steer5
as_agent crew5 anchor-crew5 open taken2
as_agent crew5 anchor-crew5 defers taken2
Q_TAKEN2=$Q
as_agent crew5 anchor-crew5 open taken3
anchor lead6
as_agent lead6 anchor-lead6 open steer6 --continues steer5 --supersede
Q=$(koto decisions list taken1 --format v1 --kind escalate | jq -r '.decisions[0] | "\(.decision.session.id)/\(.id)"')
as_agent lead6 anchor-lead6 answers steer6 taken1 "$Q"
as_agent crew5 anchor-crew5 judged "a coordinator that took the run's dispatcher over" 1 taken1 steer6
finding_says "a coordinator that took the run's dispatcher over" "$WHO"
as_agent lead6 anchor-lead6 answers anchor-lead6 taken2 "$Q_TAKEN2"
as_agent crew5 anchor-crew5 judged "a coordinator's new anchor, the run dispatched by the old one" 1 taken2 anchor-lead6
finding_says "a coordinator's new anchor, the run dispatched by the old one" "$WHO"
koto session link taken3 --dispatched-by steer6 > "$T/link.out" 2>"$T/link.err" || fail "link taken3: $(cat "$T/link.out" "$T/link.err")"
origin_is taken3 steer6 workflow
as_agent crew5 anchor-crew5 defers taken3 --to session:steer6
as_agent lead6 anchor-lead6 answers steer6 taken3 "$Q"
as_agent crew5 anchor-crew5 judged "a coordinator that took over, once koto records it as the run's dispatcher" 0 taken3 steer6

# What an ordinary removal leaves. niwa's reap closes a finished agent
# session's anchor with a record of its own, and a prune, even with no
# retention, keeps it while a run linked to it lives: a closed anchor is not a
# gone one. shuts <harness id>: the reap's close, then the prune.
koto config set --user retention.keep 1s > "$T/config.out" 2>&1 || fail "retention.keep: $(cat "$T/config.out")"
shuts() {
    koto session anchor close --key="key-$1" --harness-session="$1" > "$T/close.out" 2>"$T/close.err" || fail "close $1: $(cat "$T/close.out" "$T/close.err")"
    grep '^closed=1$' "$T/close.out" > /dev/null || fail "closing anchor-$1 printed $(cat "$T/close.out")"
    sleep 2
    koto session prune --all --apply > "$T/prune.out" 2>"$T/prune.err" || fail "prune: $(cat "$T/prune.err")"
    koto session origin "anchor-$1" > "$T/origin.out" 2>&1 || fail "the prune took anchor-$1"
}
# A coordinator's answer, its session finished since.
anchor lead1 --observed-key key-lead1
anchor crew1 --dispatched-by anchor-lead1
as_agent crew1 anchor-crew1 open end1
as_agent crew1 anchor-crew1 defers end1
as_agent lead1 anchor-lead1 answers anchor-lead1 end1 "$Q"
shuts lead1
as_agent crew1 anchor-crew1 judged "the dispatching anchor's answer, its session closed and pruned since" 0 end1 anchor-lead1
# A coordinator that handed over to another agent session, and finished: the
# successor's answer to a run the successor's workflow dispatched.
anchor lead2 --observed-key key-lead2
as_agent lead2 anchor-lead2 open steer1
anchor lead3
as_agent lead3 anchor-lead3 open steer2 --continues steer1 --supersede
shuts lead2
anchor crew2 --dispatched-by anchor-lead3
as_agent crew2 anchor-crew2 open end2 --dispatched-by steer2
as_agent crew2 anchor-crew2 defers end2 --to session:steer2
as_agent lead3 anchor-lead3 answers steer2 end2 "$Q"
as_agent crew2 anchor-crew2 judged "a successor's answer to a run it dispatched, its predecessor closed and pruned" 0 end2 steer2
# The worker that asked finished, and another continues the run.
anchor crew3 --dispatched-by anchor-lead3 --observed-key key-crew3
as_agent crew3 anchor-crew3 open end3
as_agent crew3 anchor-crew3 defers end3
Q_END3=$Q
as_agent lead3 anchor-lead3 answers anchor-lead3 end3 "$Q_END3"
anchor crew4 --dispatched-by anchor-lead3
as_agent crew4 anchor-crew4 open end4 --continues end3 --supersede
shuts crew3
prints "the dispatching anchor's answer, the worker that asked closed and pruned" end4 "$Q_END3" "anchor-lead3:$ANS"
koto config unset --user retention.keep > "$T/config.out" 2>&1 || fail "retention.keep: $(cat "$T/config.out")"

# An anchor that's there but can't be read holds the gate, and prints nothing.
anchor blur --dispatched-by anchor-boss
as_agent blur anchor-blur open blurred --dispatched-by bosswork
as_agent blur anchor-blur defers blurred --to session:bosswork
as_agent boss anchor-boss answers bosswork blurred "$Q"
prints "a workflow dispatcher's answer, the run's anchor readable" blurred "$Q" "bosswork:$ANS"
BLUR_LOG="$(koto session dir anchor-blur)/koto-anchor-blur.state.jsonl"
cp "$BLUR_LOG" "$T/blur.log"
printf 'not a log\n' > "$BLUR_LOG"
gate --answer blurred "$Q"
expect "the same, the anchor's log damaged" 2
[ -z "$G" ] && pass "and no answer is printed for a damaged anchor" || fail "a damaged anchor printed [$G]"
# The same with only its last line cut off, which koto itself reads past.
head -c "$(($(wc -c < "$T/blur.log") - 5))" "$T/blur.log" > "$BLUR_LOG"
gate --answer blurred "$Q"
expect "the same, the last line of the anchor's log cut off" 2
[ -z "$G" ] && pass "and no answer is printed for a cut-off record" || fail "a cut-off record printed [$G]"
cp "$T/blur.log" "$BLUR_LOG"
prints "the same, the anchor's log whole again" blurred "$Q" "bosswork:$ANS"

# A workflow opened under an anchor koto never held: koto writes no link to
# one, so nothing holds it, and the asking agent session's stamp tells.
as_agent own anchor-never open unheld
[ -z "$(koto context list unheld --prefix koto/links/ | jq -r '.[]')" ] \
    && pass "koto links no workflow to an anchor it never held" || fail "unheld has links: $(koto context list unheld --prefix koto/links/)"
koto session link unheld --dispatched-by anchor-boss > "$T/link.out" 2>"$T/link.err" || fail "link unheld: $(cat "$T/link.out" "$T/link.err")"
as_agent own anchor-own open agn --dispatched-by unheld
as_agent own anchor-own defers agn --to session:unheld
as_agent own anchor-own answers unheld agn "$Q"
prints "a workflow opened under an anchor koto never held, answered by the asking agent session" agn "$Q" ""

# An approval already given is read again later in the run: once the anchor of
# the workflow that gave it is gone, it no longer passes.
anchor lead7 --dispatched-by anchor-boss
as_agent lead7 anchor-lead7 open steer7
as_agent own anchor-own open again7 --dispatched-by steer7
as_agent own anchor-own defers again7 --to session:steer7
as_agent lead7 anchor-lead7 answers steer7 again7 "$Q"
as_agent own anchor-own judged "a workflow dispatcher's approval, first read" 0 again7 steer7
gone anchor-lead7
gate --approval again7
expect "the same approval read again, its anchor removed by hand" 1
finding_says "the same approval read again, its anchor removed by hand" "no longer holds an anchor"

# An answer in the dispatching anchor with no agent session recorded on it: the
# asking one could have given it, so it approves nothing.
as_agent own anchor-own open uns1
as_agent own anchor-own defers uns1
UNSTAMPED=1
answers anchor-boss uns1 "$Q"
UNSTAMPED=""
stamped anchor-boss ""
as_agent own anchor-own judged "an answer in the dispatching anchor with no agent session on it" 1 uns1 anchor-boss
finding_says "an answer in the dispatching anchor with no agent session on it" "koto recorded no agent session on it"
answers_next "an answer in the dispatching anchor with no agent session on it"
prints "--answer prints nothing for it" uns1 "$Q" ""
# Raised again, the dispatcher's own answer takes the run on.
as_agent own anchor-own attempt uns1 --result undecided --state deferral_approval:1
as_agent own anchor-own raise uns1 --content "$T/q.json" --attempt "$A" --state deferral_approval:1
as_agent boss anchor-boss answers anchor-boss uns1 "$Q"
stamped anchor-boss boss
as_agent own anchor-own judged "raised again, the dispatching anchor's answer stamped by its agent session" 0 uns1 anchor-boss
# The anchor's name alone is no agent session.
as_agent own anchor-own open uns2
as_agent own anchor-own defers uns2
UNSTAMPED=1
KOTO_ANCHOR=anchor-boss answers anchor-boss uns2 "$Q"
UNSTAMPED=""
as_agent own anchor-own judged "an answer in the dispatching anchor stamped with that anchor's name alone" 1 uns2 anchor-boss
finding_says "an answer in the dispatching anchor stamped with that anchor's name alone" "koto recorded no agent session on it"
# An ordinary question asks for no stamp.
as_agent own anchor-own open uns3
at uns3 implementation implementation:1
as_agent own anchor-own attempt uns3 --result undecided --state implementation:1
as_agent own anchor-own raise uns3 --content "$T/q.json" --attempt "$A" --state implementation:1
UNSTAMPED=1
answers anchor-boss uns3 "$Q"
UNSTAMPED=""
prints "an ordinary question's answer in the dispatching anchor with no agent session on it" uns3 "$Q" "anchor-boss:$ANS"

# An answer in a workflow with no agent session recorded on it counts only
# where the run's own link names that workflow, not where only the anchor that
# holds the run does.
as_agent boss anchor-boss open steer8
anchor crew9 --dispatched-by steer8
for c in "unw1::none:1:the holding anchor's dispatcher, not stamped" \
    "unw2::name:1:the holding anchor's dispatcher, stamped with an anchor's name alone" \
    "unw3::boss:0:the holding anchor's dispatcher, stamped by its agent session" \
    "unw4:steer8:none:0:the run's own dispatcher too, not stamped"; do
    s=${c%%:*} c=${c#*:}
    by=${c%%:*} c=${c#*:}
    how=${c%%:*} c=${c#*:}
    if [ -n "$by" ]; then
        as_agent crew9 anchor-crew9 open "$s" --dispatched-by "$by"
    else
        as_agent crew9 anchor-crew9 open "$s"
    fi
    if [ -n "$by" ]; then origin_is "$s" steer8 workflow; else origin_is "$s" steer8 anchor; fi
    as_agent crew9 anchor-crew9 defers "$s" --to session:steer8
    case "$how" in
        none) answers steer8 "$s" "$Q"; stamped steer8 "" ;;
        name) KOTO_ANCHOR=anchor-boss answers steer8 "$s" "$Q"; stamped steer8 "" ;;
        boss) as_agent boss anchor-boss answers steer8 "$s" "$Q"; stamped steer8 boss ;;
    esac
    as_agent crew9 anchor-crew9 judged "an answer in ${c#*:}" "${c%%:*}" "$s" steer8
    [ "${c%%:*}" = 0 ] || finding_says "an answer in ${c#*:}" "koto recorded no agent session on it"
done

# A stamped answer in a workflow counts for a deferral only from the agent
# session whose anchor held that workflow first, before the raise, or where the
# run's own link names the workflow. bare9 is held by no anchor; steer8 by
# boss's, and later by other9's too, which only then works in it.
anchor other9 --dispatched-by anchor-boss
open bare9 --dispatched-by anchor-boss
[ -z "$(koto context list bare9 --prefix koto/links/held-by/ | jq -r '.[]')" ] \
    && pass "no anchor holds bare9" || fail "bare9 is held: $(koto context list bare9 --prefix koto/links/held-by/)"
anchor crewb --dispatched-by bare9
as_agent crewb anchor-crewb open flowb
as_agent crewb anchor-crewb open parb
UNHELD="was the first to hold the workflow it answered in"
# unheld <run> <by> <want> <label>: <run>'s deferral, answered in bare9.
unheld() {
    as_agent "$OWNER" "anchor-$OWNER" defers "$1" --to session:bare9
    as_agent "$2" "anchor-$2" answers bare9 "$1" "$Q"
    stamped bare9 "$2"
    as_agent "$OWNER" "anchor-$OWNER" judged "$4" "$3" "$1" bare9
    [ "$3" = 0 ] || finding_says "$4" "$UNHELD"
    [ "$3" = 0 ] || prints "$4, --answer" "$1" "$Q" ""
}
OWNER=crewb
as_agent crewb anchor-crewb open unh1
origin_is unh1 bare9 anchor
unheld unh1 other9 1 "another worker's answer in a dispatching workflow no anchor holds"
as_agent crewb anchor-crewb open unh2
unheld unh2 nosuch 1 "an answer in that workflow by an agent session koto holds no anchor for"
as_agent crewb anchor-crewb open unh3
unheld unh3 boss 1 "the answer in that workflow of the agent session above it"
as_agent crewb anchor-crewb open parb.step --parent parb
unheld parb.step other9 1 "another worker's answer there to a step's deferral"
as_agent crewb anchor-crewb open unh4 --dispatched-by bare9
unheld unh4 other9 0 "another worker's answer there when the run's own link names that workflow"
OWNER=own
as_agent own anchor-own open unh5 --dispatched-by flowb
unheld unh5 other9 1 "another worker's answer in an unheld workflow above the dispatcher"

as_agent crew9 anchor-crew9 open unh6
as_agent crew9 anchor-crew9 defers unh6 --to session:steer8
as_agent other9 anchor-other9 joins steer8 anchor-other9
as_agent other9 anchor-other9 answers steer8 unh6 "$Q"
stamped steer8 other9
as_agent crew9 anchor-crew9 judged "an agent session that worked in the dispatching workflow only after the raise" 1 unh6 steer8
finding_says "an agent session that worked in the dispatching workflow only after the raise" "$UNHELD"
as_agent crew9 anchor-crew9 attempt unh6 --result undecided --state deferral_approval:1
as_agent crew9 anchor-crew9 raise unh6 --content "$T/q.json" --attempt "$A" --state deferral_approval:1 --to session:steer8
as_agent boss anchor-boss answers steer8 unh6 "$Q"
as_agent crew9 anchor-crew9 judged "raised again, the answer of the agent session that held it first" 0 unh6 steer8

# other9 now holds steer8 since before the raise, and still isn't its first.
as_agent crew9 anchor-crew9 open unh7
as_agent crew9 anchor-crew9 defers unh7 --to session:steer8
as_agent other9 anchor-other9 answers steer8 unh7 "$Q"
stamped steer8 other9
as_agent crew9 anchor-crew9 judged "an agent session that worked in the dispatching workflow before the raise, but not first" 1 unh7 steer8
finding_says "an agent session that worked in the dispatching workflow before the raise, but not first" "$UNHELD"
prints "the same, --answer" unh7 "$Q" ""

# The first to hold it, answered after a recorded /clear, is the same agent.
anchor turn9 --dispatched-by anchor-boss --process "$PROCESS2.90"
as_agent turn9 anchor-turn9 open steer9
anchor crewd --dispatched-by steer9
as_agent crewd anchor-crewd open unh8
as_agent crewd anchor-crewd defers unh8 --to session:steer9
clears turn9b "$PROCESS2.90"
as_agent turn9b anchor-turn9b answers steer9 unh8 "$Q"
stamped steer9 turn9b
as_agent crewd anchor-crewd judged "the first holder's answer after a recorded /clear" 0 unh8 steer9

# Asked an ordinary question, the same answer counts, as one always did.
as_agent crew9 anchor-crew9 open unw5 --dispatched-by steer8
at unw5 implementation implementation:1
as_agent crew9 anchor-crew9 attempt unw5 --result undecided --state implementation:1
as_agent crew9 anchor-crew9 raise unw5 --content "$T/q.json" --attempt "$A" --state implementation:1 --to session:steer8
answers steer8 unw5 "$Q"
prints "an ordinary question's answer in the dispatching workflow, not stamped" unw5 "$Q" "steer8:$ANS"

# A run linked by hand to another worker's workflow: the anchor above that
# worker counts, which is a stated limit, but only by its own agent session's
# answer.
anchor boss8 --dispatched-by anchor-top9
anchor crew8 --dispatched-by anchor-boss8
as_agent crew8 anchor-crew8 open work8
for c in "uns4:1:with no agent session on it" "uns5:1:given by the asking agent session" "uns6:0:given by its own agent session"; do
    s=${c%%:*} want=${c#*:} want=${want%%:*} label=${c##*:}
    as_agent own9 anchor-own9 open "$s" --dispatched-by work8
    as_agent own9 anchor-own9 defers "$s" --to anchor:anchor-boss8
    case "$s" in
        uns4) UNSTAMPED=1; answers anchor-boss8 "$s" "$Q"; UNSTAMPED="" ;;
        uns5) as_agent own9 anchor-own9 answers anchor-boss8 "$s" "$Q" ;;
        uns6) as_agent boss8 anchor-boss8 answers anchor-boss8 "$s" "$Q" ;;
    esac
    as_agent own9 anchor-own9 judged "the anchor above another worker's workflow, $label" "$want" "$s" anchor-boss8
done

# A refused answer to one question doesn't hide the good one to another.
as_agent own anchor-own open agtwo
as_agent own anchor-own defers agtwo
as_agent own anchor-own answers anchor-boss agtwo "$Q"
raise agtwo --content "$T/q.json" --attempt "$A" --state deferral_approval:1
as_agent boss anchor-boss answers anchor-boss agtwo "$Q"
as_agent own anchor-own judged "a second question's answer by the dispatcher, after the run answered the first itself" 0 agtwo anchor-boss

# --- ordinary questions ----------------------------------------------------------------
#
# The rules above are a deferral's. A question raised from any other covered
# state is a coordinator's to answer for its own nodes, from whichever agent
# session: the cases marked "as before" pass on the gate from before an anchor
# counted, too.

# asks <session> <state> [raise args...]: the session's first arrival, from
# that state, asked about; the question's identity in $Q.
asks() {
    local s=$1 o=$2
    shift 2
    at "$s" "$o" "$o:1"
    attempt "$s" --result undecided --state "$o:1"
    raise "$s" --content "$T/q.json" --attempt "$A" --state "$o:1" "$@"
}

# A coordinated run and the nodes it dispatched, all one agent session's.
as_agent own anchor-own open coord --dispatched-by anchor-boss
for o in implementation analysis worktree_discipline_check hop_plan; do
    as_agent own anchor-own open "node.$o" --dispatched-by coord
    as_agent own anchor-own asks "node.$o" "$o" --to session:coord
    as_agent own anchor-own answers coord "node.$o" "$Q"
    stamped coord own
    prints "the run's answer to its node's question at $o, as before" "node.$o" "$Q" "coord:$ANS"
    if [ "$o" = implementation ]; then
        as_agent own anchor-own open node2 --continues "node.$o" --supersede --dispatched-by coord
        put node2 decide_question "$Q"
        as_agent own anchor-own attempt node2 --result decided --chosen SQLite --basis "coord:$ANS"
        gate --resume node2
        expect "the node carries on from it, as before" 11
    fi
done
# Main's walk, whose links ask less than a deferral's: an anchor linked by
# hand, a session above the dispatcher koto didn't hold when it was named, a
# newer session held by another coordinator's worker, and a long chain.
as_agent agent "" open ord1 --dispatched-by anchor-second
as_agent agent "" asks ord1 implementation
as_agent agent "" answers anchor-second ord1 "$Q"
prints "an anchor the asking agent session opened, linked as the dispatcher, as before" ord1 "$Q" "anchor-second:$ANS"
open ordmid --dispatched-by ordboss
open ordboss
open ord2 --dispatched-by ordmid
asks ord2 implementation --to session:ordboss
answers ordboss ord2 "$Q"
prints "a session above the dispatcher koto didn't hold when it was named, as before" ord2 "$Q" "ordboss:$ANS"
open ord3 --dispatched-by lead
asks ord3 implementation
answers lead ord3 "$Q"
KOTO_ANCHOR=anchor-rivalhand open ord4 --continues ord3 --supersede
prints "a run another coordinator's worker continued, as before" ord4 "$Q" "lead:$ANS"
open ordc0 --dispatched-by manager
i=0
while [ "$i" -lt 20 ]; do
    open "ordc$((i + 1))" --continues "ordc$i" --supersede --dispatched-by manager
    i=$((i + 1))
done
asks ordc20 implementation
answers manager ordc20 "$Q"
prints "a run that continues more sessions than the gate walks, as before" ordc20 "$Q" "manager:$ANS"

# An anchor that dispatched the run counts here too; the anchor that holds it,
# its parent run and a dispatcher linked after the raise don't.
as_agent own anchor-own open ord5
as_agent own anchor-own asks ord5 implementation
as_agent boss anchor-boss answers anchor-boss ord5 "$Q"
prints "the dispatching anchor's answer to an ordinary question" ord5 "$Q" "anchor-boss:$ANS"
KOTO_ANCHOR=anchor-own open ord6
KOTO_ANCHOR=anchor-own asks ord6 implementation
readdress ord6 "$Q" anchor:anchor-own
answers anchor-own ord6 "$Q"
prints "the anchor that holds the run, on an ordinary question" ord6 "$Q" ""
open anchor-o-s2
open ord7 --parent anchor-o-s2 --dispatched-by manager
asks ord7 implementation --to session:manager
answers manager ord7 "$Q"
prints "a batch child's own dispatcher, on an ordinary question, as before" ord7 "$Q" "manager:$ANS"
open ord8
asks ord8 implementation
koto session link ord8 --dispatched-by manager > "$T/link.out" 2>"$T/link.err" || fail "link ord8: $(cat "$T/link.out" "$T/link.err")"
readdress ord8 "$Q" session:manager
answers manager ord8 "$Q"
prints "a dispatcher linked after an ordinary question was raised" ord8 "$Q" ""
says_no_more "--answer on it"
put ord8 decide_question "$Q"
gate ord8
expect "the check on it" 1
says_no_more "the check on it"
gate --resume ord8
expect "--resume on it" 1
says_no_more "--resume on it"

# --- a deferral the run answered itself ------------------------------------------------

# koto keeps the question closed, so the refusal says to raise it again; the
# second one goes to the run's own dispatcher, whose answer takes the node on.
as_agent own anchor-own open defn --dispatched-by coord
as_agent own anchor-own defers defn --to session:coord
Q_DEFN=$Q
as_agent own anchor-own answers coord defn "$Q_DEFN"
ANS_DEFN=$ANS
as_agent own anchor-own judged "the run's answer to its node's deferral" 1 defn coord
finding_says "the run's answer to its node's deferral" "raise the question again"
put defn decide_question "$Q_DEFN"
gate defn
expect "decide_first holds the node on that answer" 1
finding_says "decide_first holds the node on that answer" "raise the question again"
gate --resume defn
expect "--resume on that answer" 1
finding_says "--resume on that answer" "write its identity to this session's decide_question"
gate --answer defn "$Q_DEFN"
[ "$RC:$G" = "0:" ] && grep -q "raise the question again" "$T/gate.err" && pass "--answer says why it prints nothing for that answer" \
    || fail "--answer defn printed [$G], exit $RC: $(cat "$T/gate.err")"
koto decisions readdress --in=coord --to=anchor:anchor-boss --by=session --reason "it decides" -- defn "${Q_DEFN##*/}" > "$T/readdress.out" 2>"$T/readdress.err"
RC=$?
[ "$RC" -ne 0 ] && grep -q "already closed" "$T/readdress.out" "$T/readdress.err" && pass "koto doesn't pass up a question once it is answered" \
    || fail "readdress of the answered $Q_DEFN: exit $RC: $(cat "$T/readdress.out" "$T/readdress.err")"
as_agent own anchor-own attempt defn --result undecided --state deferral_approval:1
as_agent own anchor-own raise defn --content "$T/q.json" --attempt "$A" --state deferral_approval:1 --to session:coord
as_agent own anchor-own readdress defn "$Q" anchor:anchor-boss
as_agent boss anchor-boss answers anchor-boss defn "$Q"
put defn decide_question "$Q"
as_agent own anchor-own judged "the dispatcher's answer once the node raised it again and it was passed up" 0 defn anchor-boss
gate defn
expect "decide_first lets the node go on it" 0
gate --resume defn
expect "--resume goes back to deferral_approval on it" 16

# The same with no dispatcher above the run: a verified person answers.
as_agent lone "" open lonerun
as_agent lone "" open lonenode --dispatched-by lonerun
as_agent lone "" defers lonenode --to session:lonerun
as_agent lone "" answers lonerun lonenode "$Q"
as_agent lone "" judged "a run nothing dispatched, answering its node's deferral" 1 lonenode lonerun
as_agent lone "" attempt lonenode --result undecided --state deferral_approval:1
as_agent lone "" raise lonenode --content "$T/q.json" --attempt "$A" --state deferral_approval:1 --to person:owner
if [ -n "$RECORDS" ]; then
    "$SHIRABE" question render "$Q" > "$T/render.out" 2>"$T/render.err" || fail "render: $(cat "$T/render.err")"
    sleep 1
    H=$(harness_id)
    record "$T/render.out" "$H" SQLite
    CLAUDE_CODE_SESSION_ID="$H" "$SHIRABE" question answer "$Q" --in manager > "$T/answer.out" 2>"$T/answer.err" \
        || fail "the owner's answer to $Q: $(cat "$T/answer.out" "$T/answer.err")"
    ANS=$(jq -r '.id // empty' "$T/answer.out")
    as_agent lone "" judged "a verified person's answer once that node raised it again" 0 lonenode "$(jq -r '.session // empty' "$T/answer.out")"
else
    skip_record "a verified person's answer once that node raised it again"
fi

# --- a deferral asked for by another name ----------------------------------------------

# The node stands at deferral_approval and asks under another state; the run
# answers. The answer counts for the question, and approves no deferral.
as_agent own anchor-own open alias1 --dispatched-by coord
at alias1 deferral_approval deferral_approval:1
as_agent own anchor-own attempt alias1 --result undecided --state deferral_approval:1
ALIAS_A=$A
as_agent own anchor-own raise alias1 --content "$T/q.json" --attempt "$ALIAS_A" --state implementation:1 --to session:coord
Q_ALIAS=$Q
as_agent own anchor-own answers coord alias1 "$Q_ALIAS"
prints "an ordinary question's answer, asked at a deferral" alias1 "$Q_ALIAS" "coord:$ANS"
as_agent own anchor-own judged "that answer, cited for the deferral" 1 alias1 coord
finding_says "that answer, cited for the deferral" "no question is raised for deferral_approval:1"
put alias1 decide_question "$Q_ALIAS"
gate --approval alias1
expect "that answer, its question written as the one the run waits on" 1
gate --resume alias1
expect "a continued run goes back to the state the question names, not to the deferral" 11
# The deferral's own question, settled by the node on that answer.
as_agent own anchor-own attempt alias1 --result undecided --state deferral_approval:1
as_agent own anchor-own raise alias1 --content "$T/q.json" --attempt "$A" --state deferral_approval:1 --to session:coord
as_agent own anchor-own settle alias1 "$Q" "coord:$ANS"
as_agent own anchor-own attempt alias1 --result decided --chosen "defer it" --basis "alias1:$SET" --state deferral_approval:1
gate --approval alias1
expect "the deferral's question, settled on that answer" 1

# States that name the deferral loosely, one koto's templates don't hold, and
# none at all: each is held to a deferral's rules, and none is the arrival's.
i=0
for o in deferral_approval deferral_approval:9 Deferral_approval:1 "deferral_approval :1" nowhere:1 none; do
    i=$((i + 1))
    as_agent own anchor-own open "odd$i" --dispatched-by coord
    at "odd$i" deferral_approval deferral_approval:1
    as_agent own anchor-own attempt "odd$i" --result undecided --state deferral_approval:1
    if [ "$o" = none ]; then
        as_agent own anchor-own raise "odd$i" --content "$T/q.json" --attempt "$A" --to session:coord
    else
        "$SHIRABE" question raise --in "odd$i" --content "$T/q.json" --attempt "$A" --state "$o" --to session:coord > "$T/raise.out" 2>"$T/raise.err" \
            || { pass "shirabe raises no question for the state '$o'"; continue; }
        Q=$(jq -r '.identity // empty' "$T/raise.out")
    fi
    as_agent own anchor-own answers coord "odd$i" "$Q"
    prints "the run's answer to a question whose state is '$o'" "odd$i" "$Q" ""
    as_agent own anchor-own judged "the same, cited for the deferral" 1 "odd$i" coord
done
# A state koto's record gives in no form the gate reads, for a question whose
# answer counts otherwise. The stand-in changes only that field.
mkdir -p "$T/statekoto"
cat > "$T/statekoto/koto" <<EOF
#!/bin/sh
case "\$1 \$2" in
    "decisions history") "$KOTO_BIN" "\$@" | jq --argjson s "\$STATE_JSON" '.question.state = \$s' ;;
    *) exec "$KOTO_BIN" "\$@" ;;
esac
EOF
chmod +x "$T/statekoto/koto"
Q=$Q_ALIAS
for o in '"implementation:1"' null 7 '["implementation:1"]' '""'; do
    want=""
    [ "$o" = '"implementation:1"' ] && want=1
    G=$(STATE_JSON="$o" PATH="$T/statekoto:$PATH" bash "$GATE" --answer alias1 "$Q" 2>"$T/gate.err")
    RC=$?
    [ "$RC" -eq 0 ] && [ "${G:+1}" = "$want" ] && pass "the run's answer, the question's state read as $o: ${want:+counts}${want:-refused}" \
        || fail "the question's state read as $o: printed [$G], exit $RC: $(cat "$T/gate.err")"
done

# --- names and links that don't show what they seem to --------------------------------

# A workflow named as koto names an anchor opened again is matched by its own
# name too.
open anchor-p-s2
open anp2 --parent anchor-p-s2 --dispatched-by anchor-p-s2
defers anp2
answers anchor-p-s2 anp2 "$Q"
judged "a step's parent run named like an anchor opened again" 1 anp2 anchor-p-s2

# Two names for one dispatcher only when that anchor held the workflow: here
# a sibling opened it.
KOTO_ANCHOR=anchor-rival open sidelead
KOTO_ANCHOR=anchor-own open anx --dispatched-by sidelead
defers anx --to session:sidelead
answers sidelead anx "$Q"
prints "a workflow dispatcher another anchor ran, before the handover" anx "$Q" "sidelead:$ANS"
KOTO_ANCHOR=anchor-heir open anx2 --continues anx --supersede
origin_is anx2 anchor-boss anchor continues
prints "a workflow dispatcher another anchor ran, once the run reads its own coordinator's anchor" anx2 "$Q" ""

# A holding anchor whose dispatcher koto couldn't record says nothing about a
# step, whose parent run has its own.
koto session anchor open --harness-session lost --source startup --dispatched-by anchor-lost > "$T/anchor.out" 2>"$T/anchor.err" || true
[ "$(koto session origin anchor-lost | jq -r .origin.state)" = unrecorded ] || fail "anchor-lost's origin reads $(koto session origin anchor-lost)"
open anq --dispatched-by manager
open anq.step --parent anq
defers anq.step --to session:manager
answers manager anq.step "$Q"
KOTO_ANCHOR=anchor-lost koto next anq.step --no-cleanup > "$T/tick.out" 2>"$T/tick.err" || true
[ "$(koto session origin anq.step | jq -r .origin.state)" = unrecorded ] || fail "anq.step's origin reads $(koto session origin anq.step)"
judged "a step held by an anchor koto recorded no dispatcher for: its parent run's dispatcher" 0 anq.step manager

# Above the dispatcher, a link counts for the session koto held when it was
# written: not for one opened under that name since, and not for the
# coordinator's own answer the less.
open mid --dispatched-by lateboss
open lateboss
open anv --dispatched-by mid
defers anv --to session:lateboss
answers lateboss anv "$Q"
judged "a session above the dispatcher koto didn't hold when it was named" 1 anv lateboss
open anv2 --dispatched-by mid
defers anv2
answers mid anv2 "$Q"
judged "the dispatcher itself, whose own dispatcher koto didn't hold" 0 anv2 mid

# The anchor a coordinator has after it is opened again is not the one the
# run's link names.
PROCESS3="$(uname -n):$$:3"
anchor chief --process "$PROCESS3"
anchor hand --dispatched-by anchor-chief
koto session anchor open --harness-session chief2 --source clear --process "$PROCESS3" > "$T/anchor.out" 2>"$T/anchor.err" \
    || fail "koto session anchor open chief2: $(cat "$T/anchor.out" "$T/anchor.err")"
KOTO_ANCHOR=anchor-hand open anz --dispatched-by anchor-chief
defers anz
if koto decisions readdress --in=anz --to=anchor:anchor-chief2 --by=session --reason "it decides" -- anz "${Q##*/}" > "$T/readdress.out" 2>"$T/readdress.err" \
    && CLAUDE_CODE_SESSION_ID=chief2 koto decisions answer --in=anchor-chief2 --text=SQLite --by=session -- anz "${Q##*/}" > "$T/ans.out" 2>"$T/ans.err"; then
    ANS=$(jq -r '.decision.id // .id // empty' "$T/ans.out")
    judged "the anchor a coordinator has after a clear" 1 anz anchor-chief2
else
    pass "koto refuses an answer by the anchor a coordinator has after a clear"
fi

# More sessions than the gate walks: refused, and said.
KOTO_ANCHOR=anchor-own open chain0 --dispatched-by manager
i=0
while [ "$i" -lt 20 ]; do
    open "chain$((i + 1))" --continues "chain$i" --supersede --dispatched-by manager
    i=$((i + 1))
done
defers chain20
answers manager chain20 "$Q"
judged "a run that continues more sessions than the gate walks" 1 chain20 manager
finding_says "a run that continues more sessions than the gate walks" "too long to walk"
gate --answer chain20 "$Q"
[ "$RC:$G" = "0:" ] && grep -q 'too long to walk' "$T/gate.err" && pass "--answer says why it prints nothing for it" \
    || fail "--answer chain20 printed [$G], exit $RC: $(cat "$T/gate.err")"

finish
