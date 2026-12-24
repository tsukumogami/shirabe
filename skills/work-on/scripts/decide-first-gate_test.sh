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
#     session whose decide_question that dispatcher answered (1)
#   a dispatcher koto records as an anchor, in anchor-<id> sessions this suite
#     opens with `koto session anchor open`:
#     passes: a run the anchor dispatched; a step whose parent run it, or a
#       workflow, dispatched, the step worked by the parent's agent session or
#       by one it started; --resume; a run handed over before its question,
#       and after it; a run opened after a /clear; a workflow's answer in a
#       run another of its coordinator's workers continued; the anchor above
#       the dispatching anchor, and above a dispatching workflow; the new
#       dispatcher of a worker koto moved, by a correction, an adoption or a
#       run it took over, and the first one while it stands above it, but not
#       after a takeover; a run's
#       dispatcher after another anchor that holds the run, or the session
#       that started its agent session, was moved, and the one a run names
#       itself after the only anchor that holds it was; the anchor a
#       coordinator had before a /clear, for a run it didn't work on; a run
#       that continues one no anchor holds
#     refused: the anchor that holds the run, or its parent run, or held the
#       run either continues, also linked as its dispatcher, or the dispatcher
#       of another that holds it, or, moved, above the run at any level; a
#       session more than 20 levels up, and a level koto can't read (2);
#       another workflow of its agent session that it doesn't name; the
#       anchor its agent session had before a
#       /clear; a dispatcher whose agent session worked on the run, also after
#       a /clear; a step's parent run; the run itself and a session
#       it continues (koto's own refusals); a run, or its dispatcher, tied to
#       the anchor after the raise, or at a time that can't be read; a lineage
#       whose dispatcher changed; an anchor past a dispatcher koto doesn't
#       hold; a coordinator that took the dispatcher over, under its own name
#     both: the table at `rows`, a coordinator that does a /clear, somebody
#       taking its workers' run over, or both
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
answers() {
    ANS=$(koto decisions answer --in="$1" --text=SQLite --by=session -- "$2" "${3##*/}" 2>"$T/ans.err" \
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

# The rewound session's check: its decide_question answered by a session with
# no authority over it holds the gate, whatever it cites.
gate late
expect "the check in a session whose question a late-linked dispatcher answered" 1
finding_says "the check in a session whose question a late-linked dispatcher answered" "carries no authority"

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
# defers <session> [raise args...]: a deferral, asked about; the question's
# identity in $Q. $EARLIER is how many arrivals the run already had.
EARLIER=0
defers() {
    local s=$1 name="deferral_approval:$((EARLIER + 1))"
    shift
    arrive "$s" deferral_approval
    gate --arrive "$s"
    [ "$RC:$G" = "0:$name" ] || fail "at $s: --arrive printed [$G], exit $RC, want $name: $(cat "$T/gate.err")"
    attempt "$s" --result undecided --state "$name"
    raise "$s" --content "$T/q.json" --attempt "$A" --state "$name" "$@"
}
# passed_to <answerer> <raiser>: the raiser's question $Q, readdressed to the
# session and answered there; the answer's id in $ANS.
passed_to() {
    local to="session:$1"
    case "$1" in anchor-*) to="anchor:$1" ;; esac
    koto decisions readdress --in="$2" --to="$to" --by=session --reason "it decides" -- "$2" "${Q##*/}" > "$T/readdress.out" 2>"$T/readdress.err" \
        || fail "readdress $Q to $to: $(cat "$T/readdress.out" "$T/readdress.err")"
    answers "$1" "$2" "$Q"
}
# judged <label> <code> <session> <answerer>: the session cites the
# answerer's $ANS, and --approval exits <code>.
judged() {
    attempt "$3" --result decided --chosen "defer it" --basis "$4:$ANS" --state deferral_approval:1
    gate --approval "$3"
    expect "$1" "$2"
}
# prints <label> <session> <identity> <want>: --answer exits 0 printing <want>.
prints() {
    gate --answer "$2" "$3"
    [ "$RC:$G" = "0:$4" ] && pass "$1" || fail "$1: --answer printed [$G], exit $RC, want [$4]: $(cat "$T/gate.err")"
}
# origin_is <session> <dispatcher> <kind>: what koto records, so a case can't
# pass on a set-up koto reads some other way.
origin_is() {
    local got
    got=$(koto session origin "$1" | jq -r '.origin | "\(.dispatcher) \(.dispatcher_kind)"')
    [ "$got" = "$2 $3" ] || fail "the origin of $1 reads [$got], want [$2 $3]"
}
# joins <session> <anchor>: a tick from that anchor's agent session, which koto
# records as the anchor holding the run too.
joins() {
    KOTO_ANCHOR="$2" tick "$1" '{"step":"implementation"}'
    koto context exists "$1" "koto/links/held-by/$2" > /dev/null || fail "$1 holds no held-by link to $2"
}

anchor top
anchor boss --dispatched-by anchor-top
anchor own --dispatched-by anchor-boss
anchor heir --dispatched-by anchor-boss

KOTO_ANCHOR=anchor-own open an1
defers an1
Q_AN1=$Q
origin_is an1 anchor-boss anchor
answers anchor-boss an1 "$Q_AN1"
ANS_AN1=$ANS
judged "an answer settled by the anchor that dispatched the run, linked before the question was raised, passes the gate" 0 an1 anchor-boss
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
passed_to anchor-own anp.own
judged "a step answered by the anchor that holds its run" 1 anp.own anchor-own
KOTO_ANCHOR=anchor-own open anp.lk --parent anp --dispatched-by anp
defers anp.lk
answers anp anp.lk "$Q"
judged "a step answered by its parent run, linked as its dispatcher" 1 anp.lk anp
# A step worked by an agent session the parent's own dispatched: koto names the
# parent's anchor as the step's dispatcher, and the parent's still decides.
anchor stepper --dispatched-by anchor-own
KOTO_ANCHOR=anchor-stepper open anp.ag --parent anp
origin_is anp.ag anchor-own anchor
defers anp.ag
passed_to anchor-boss anp.ag
judged "a step worked by an agent session its parent run's dispatched: the parent's dispatcher" 0 anp.ag anchor-boss
KOTO_ANCHOR=anchor-stepper open anp.ag2 --parent anp
defers anp.ag2
answers anchor-own anp.ag2 "$Q"
judged "such a step answered by the anchor that holds its parent run" 1 anp.ag2 anchor-own
finding_says "such a step answered by the anchor that holds its parent run" "for a step, its parent run's"

# A run continued in the same agent session, resumed on the answer.
KOTO_ANCHOR=anchor-heir open anr
at anr implementation implementation:1
attempt anr --result undecided --state implementation:1
raise anr --content "$T/q.json" --attempt "$A" --state implementation:1
answers anchor-boss anr "$Q"
KOTO_ANCHOR=anchor-heir open anr2 --continues anr --supersede
put anr2 decide_question "$Q"
attempt anr2 --result decided --chosen SQLite --basis "anchor-boss:$ANS"
gate --resume anr2
expect "--resume on the dispatching anchor's answer" 11

# A handed-over run keeps the anchor that dispatched it: `own` hands its run to
# `helper`, an agent session it started itself, so only the run it took over
# ties `helper`'s to `boss`.
anchor helper --dispatched-by anchor-own
KOTO_ANCHOR=anchor-own open anh
KOTO_ANCHOR=anchor-helper open anh2 --continues anh --supersede
origin_is anh2 anchor-boss anchor
defers anh2
answers anchor-boss anh2 "$Q"
judged "a run handed over before its question: the anchor that dispatched it" 0 anh2 anchor-boss
KOTO_ANCHOR=anchor-own open anh3
defers anh3
answers anchor-boss anh3 "$Q"
KOTO_ANCHOR=anchor-heir open anh4 --continues anh3 --supersede
prints "a run handed over after its question: the anchor that dispatched it" anh4 "$Q" "anchor-boss:$ANS"
KOTO_ANCHOR=anchor-own open anh5 --dispatched-by anchor-heir
KOTO_ANCHOR=anchor-heir open anh6 --continues anh5 --supersede --dispatched-by anchor-own
defers anh6
answers anchor-own anh6 "$Q"
judged "a handed-over run answered in the anchor of the agent session that had it before" 1 anh6 anchor-own
KOTO_ANCHOR=anchor-heir open anh6.step --parent anh6
defers anh6.step
passed_to anchor-own anh6.step
judged "a step of such a run, answered there" 1 anh6.step anchor-own

# The run's own anchor.
KOTO_ANCHOR=anchor-own open ano1
defers ano1
passed_to anchor-own ano1
judged "the run's own anchor" 1 ano1 anchor-own
finding_says "the run's own anchor" "an anchor that holds it"
KOTO_ANCHOR=anchor-own open ano2 --dispatched-by anchor-own
defers ano2
answers anchor-own ano2 "$Q"
judged "the run's own anchor, linked as its dispatcher" 1 ano2 anchor-own
KOTO_ANCHOR=anchor-own open ano3 --dispatched-by anchor-heir
defers ano3
answers anchor-heir ano3 "$Q"
joins ano3 anchor-heir
prints "--answer prints nothing for a dispatcher whose own agent session has worked on the run" ano3 "$Q" ""
# After a /clear the agent session has a new anchor, linked to its dispatcher
# and to the anchor it had before: that one is the same agent session's too.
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
for s in anl2 anl; do
    koto decisions readdress --in=anl2 --to="session:$s" --by=session --reason "it decides" -- anl2 "${Q##*/}" > "$T/readdress.out" 2>"$T/readdress.err"
    if ANS=$(koto decisions answer --in="$s" --text=SQLite --by=session -- anl2 "${Q##*/}" 2>"$T/ans.err" | jq -er '.decision.id // .id'); then
        judged "an answer by $s to anl2, which is or continues it" 1 anl2 "$s"
    else
        pass "koto refuses an answer by $s to anl2, which is or continues it"
    fi
done

# Tied to the dispatcher only after the raise: the run to the anchor, and the
# run to the anchor that holds it.
open anlate
defers anlate
koto session link anlate --dispatched-by anchor-boss > "$T/link.out" 2>"$T/link.err" || fail "link anlate: $(cat "$T/link.out" "$T/link.err")"
passed_to anchor-boss anlate
judged "an anchor the run was linked to after the raise" 1 anlate anchor-boss
open anheld
defers anheld
joins anheld anchor-own
origin_is anheld anchor-boss anchor
passed_to anchor-boss anheld
prints "--answer prints nothing for the dispatcher of an anchor that held the run only after the raise" anheld "$Q" ""
# The holding anchor's link with no time shows nothing. The stand-in changes
# only that link's.
KOTO_BIN=$(command -v koto)
mkdir -p "$T/timekoto"
cat > "$T/timekoto/koto" <<EOF
#!/bin/sh
case "\$1 \$2 \$4" in
    "context history koto/links/dispatched-by/anchor-boss")
        "$KOTO_BIN" "\$@" | jq 'map(del(.timestamp))' ;;
    *) exec "$KOTO_BIN" "\$@" ;;
esac
EOF
chmod +x "$T/timekoto/koto"
G=$(PATH="$T/timekoto:$PATH" bash "$GATE" --answer an1 "$Q_AN1" 2>"$T/gate.err")
RC=$?
[ "$RC:$G" = "0:" ] && pass "an anchor's link with no time doesn't count" || fail "an anchor's link with no time: printed [$G], exit $RC: $(cat "$T/gate.err")"

# A lineage whose dispatcher changed, each way. Each answer counts for the run
# that raised, and not for the one that continues it under another dispatcher.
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
# A step worked by an agent session the run's own started, in a run a workflow
# dispatched: the anchors lead to the run's own agent session, the run to lead.
open anq --dispatched-by lead
KOTO_ANCHOR=anchor-stepper open anq.step --parent anq
origin_is anq.step anchor-own anchor
defers anq.step
passed_to lead anq.step
judged "a step worked by another agent session: the workflow that dispatched its parent run" 0 anq.step lead
# Unchanged, though koto names it two ways: a run linked to the coordinator's
# run and held by a worker of the coordinator's anchor, continued by another
# worker of it, reads the anchor.
KOTO_ANCHOR=anchor-own open anw7 --dispatched-by lead
defers anw7
answers lead anw7 "$Q"
KOTO_ANCHOR=anchor-heir open anw8 --continues anw7 --supersede
origin_is anw8 anchor-boss anchor
prints "a workflow dispatcher's answer, the run continued by another worker of the same coordinator" anw8 "$Q" "lead:$ANS"

# A session above the dispatcher counts, through an anchor as through a
# workflow. A workflow whose dispatcher koto doesn't hold ends the walk.
KOTO_ANCHOR=anchor-own open anu
defers anu
passed_to anchor-top anu
judged "the anchor above the anchor that dispatched the run" 0 anu anchor-top
KOTO_ANCHOR=anchor-own open anu2 --dispatched-by lead
defers anu2
passed_to anchor-top anu2
judged "the anchor above the workflow that dispatched the run" 0 anu2 anchor-top
KOTO_ANCHOR=anchor-boss open lead2 --dispatched-by gone
KOTO_ANCHOR=anchor-own open anu3 --dispatched-by lead2
defers anu3
passed_to anchor-top anu3
judged "an anchor past a dispatcher koto doesn't hold" 1 anu3 anchor-top
open lead4
open anu4 --dispatched-by lead4
defers anu4
koto session link lead4 --dispatched-by anchor-top > "$T/link.out" 2>"$T/link.err" || fail "link lead4: $(cat "$T/link.out" "$T/link.err")"
koto decisions readdress --in=lead4 --to=anchor:anchor-top --by=session --reason "it decides" -- anu4 "${Q##*/}" > "$T/readdress.out" 2>"$T/readdress.err" \
    || fail "lead4 passes $Q up: $(cat "$T/readdress.out" "$T/readdress.err")"
answers anchor-top anu4 "$Q"
judged "an anchor the run's dispatcher was linked to after the raise" 1 anu4 anchor-top

# A worker's dispatcher changes, which koto records with no dispatched-by link to
# the new one: a launcher corrects it, or another anchor adopts the worker. The
# first dispatcher counts while it stands above the present one.
changed() {
    if [ "$1" = correct ]; then
        koto session anchor correct --anchor "$2" --old "$3" --new "$4"
    else
        koto session link "$2" --adopted-by "$4"
    fi > "$T/link.out" 2>"$T/link.err" || fail "$1 $2: $(cat "$T/link.out" "$T/link.err")"
    origin_is "$2" "$4" anchor
}
# passed_up <by> <answerer> <raiser>: $Q, passed on by its present addressee.
passed_up() {
    koto decisions readdress --in="$1" --to="anchor:$2" --by=session --reason "it decides" -- "$3" "${Q##*/}" > "$T/readdress.out" 2>"$T/readdress.err" \
        || fail "$1 passes $Q on: $(cat "$T/readdress.out" "$T/readdress.err")"
    answers "$2" "$3" "$Q"
}
for how in correct adopt; do
    anchor "$how" --dispatched-by anchor-top
    changed "$how" "anchor-$how" anchor-top anchor-boss
    KOTO_ANCHOR="anchor-$how" open "$how.new"
    defers "$how.new"
    answers anchor-boss "$how.new" "$Q"
    judged "a worker's new dispatcher ($how)" 0 "$how.new" anchor-boss
    KOTO_ANCHOR="anchor-$how" open "$how.up"
    defers "$how.up"
    passed_up anchor-boss anchor-top "$how.up"
    judged "a worker's first dispatcher, above the new one ($how)" 0 "$how.up" anchor-top
    KOTO_ANCHOR="anchor-$how" open "$how.run"
    KOTO_ANCHOR="anchor-$how" open "$how.run.step" --parent "$how.run"
    defers "$how.run.step"
    answers anchor-boss "$how.run.step" "$Q"
    judged "a step of such a worker's run, the new dispatcher ($how)" 0 "$how.run.step" anchor-boss
    KOTO_ANCHOR="anchor-$how" open "$how.old"
    defers "$how.old"
    answers anchor-boss "$how.old" "$Q"
    KOTO_ANCHOR=anchor-heir open "$how.next" --continues "$how.old" --supersede
    origin_is "$how.next" anchor-boss anchor
    prints "such a worker's run handed over after its question, the new dispatcher ($how)" "$how.next" "$Q" "anchor-boss:$ANS"
    KOTO_ANCHOR="anchor-$how" open "$how.past"
    KOTO_ANCHOR=anchor-heir open "$how.heir" --continues "$how.past" --supersede
    defers "$how.heir"
    answers anchor-boss "$how.heir" "$Q"
    judged "such a worker's run handed over before its question, the new dispatcher ($how)" 0 "$how.heir" anchor-boss
    anchor "$how-aside" --dispatched-by anchor-rival
    changed "$how" "anchor-$how-aside" anchor-rival anchor-boss
    KOTO_ANCHOR="anchor-$how-aside" open "$how.aside"
    defers "$how.aside"
    passed_to anchor-rival "$how.aside"
    judged "a worker's first dispatcher, not above the new one ($how)" 1 "$how.aside" anchor-rival
done
anchor late --dispatched-by anchor-top
KOTO_ANCHOR=anchor-late open adopt.late
defers adopt.late
changed adopt anchor-late anchor-top anchor-boss
passed_up anchor-top anchor-boss adopt.late
judged "an anchor that adopted the worker after the raise" 1 adopt.late anchor-boss
# A session that takes a run over is moved under that run's dispatcher, which
# koto records on its anchor with no link and no time.
anchor taker --dispatched-by anchor-top
KOTO_ANCHOR=anchor-own open taken
KOTO_ANCHOR=anchor-taker open taken2 --continues taken --supersede
[ "$(koto session origin anchor-taker | jq -r .origin.changed_by)" = continues ] || fail "anchor-taker wasn't moved by the takeover"
KOTO_ANCHOR=anchor-taker open taker.next
origin_is taker.next anchor-boss anchor
defers taker.next
answers anchor-boss taker.next "$Q"
judged "the next run of a session that took one over, its dispatcher" 0 taker.next anchor-boss
KOTO_ANCHOR=anchor-taker open taker.next.step --parent taker.next
defers taker.next.step
answers anchor-boss taker.next.step "$Q"
judged "a step of that run, the same dispatcher" 0 taker.next.step anchor-boss
KOTO_ANCHOR=anchor-taker open taker.other
defers taker.other
passed_to anchor-heir taker.other
judged "such a run answered by a session that isn't its dispatcher" 1 taker.other anchor-heir
# The takeover comes after the question: koto then names the new dispatcher for
# the waiting run too. The first one, unless it stands above the new
# one, stops counting, even for an answer it gave before the takeover, and the
# question is raised again.
anchor mover --dispatched-by anchor-rival
KOTO_ANCHOR=anchor-mover open moved
defers moved
Q_MOVED=$Q
KOTO_ANCHOR=anchor-mover open moved.old
defers moved.old
answers anchor-rival moved.old "$Q"
prints "the first dispatcher's answer, before the takeover" moved.old "$Q" "anchor-rival:$ANS"
KOTO_ANCHOR=anchor-own open taken3
KOTO_ANCHOR=anchor-mover open taken4 --continues taken3 --supersede
prints "that answer, after the takeover" moved.old "$Q" ""
raise moved.old --content "$T/q.json" --attempt "$A" --state deferral_approval:1
answers anchor-boss moved.old "$Q"
prints "the question raised again, the new dispatcher" moved.old "$Q" "anchor-boss:$ANS"
Q=$Q_MOVED
origin_is moved anchor-boss anchor
passed_up anchor-rival anchor-boss moved
judged "a question raised before the takeover, the new dispatcher" 0 moved anchor-boss
# Two agent sessions hold a run and one of them is moved: the run's dispatcher
# hasn't changed, and the links of the moved one don't make it the run's own.
# moved_to_rival <how> <anchor>: the anchor goes from anchor-boss to anchor-rival.
moved_to_rival() {
    if [ "$1" != takeover ]; then
        changed "$1" "$2" anchor-boss anchor-rival
        return
    fi
    KOTO_ANCHOR=anchor-mate open "$2.far"
    KOTO_ANCHOR="$2" open "$2.far2" --continues "$2.far" --supersede
    origin_is "$2" anchor-rival anchor
}
anchor mate --dispatched-by anchor-rival
n=1
for how in takeover correct adopt; do
    n=$((n + 1))
    PROCESS="$(uname -n):$$:$n"
    anchor "pre-$how" --dispatched-by anchor-boss --process "$PROCESS"
    koto session anchor open --harness-session "post-$how" --source clear --dispatched-by anchor-boss --process "$PROCESS" > "$T/anchor.out" 2>"$T/anchor.err" \
        || fail "koto session anchor open after a clear: $(cat "$T/anchor.out" "$T/anchor.err")"
    KOTO_ANCHOR="anchor-pre-$how" open "both.$how"
    defers "both.$how"
    Q_BOTH=$Q
    KOTO_ANCHOR="anchor-pre-$how" open "both2.$how"
    defers "both2.$how"
    joins "both.$how" "anchor-post-$how"
    joins "both2.$how" "anchor-post-$how"
    moved_to_rival "$how" "anchor-post-$how"
    origin_is "both.$how" anchor-boss anchor
    answers anchor-boss "both.$how" "$Q_BOTH"
    prints "the dispatcher of a run held from before and after a /clear, the later anchor moved ($how)" "both.$how" "$Q_BOTH" "anchor-boss:$ANS"
    passed_to "anchor-pre-$how" "both2.$how"
    prints "the anchor from before that /clear ($how)" "both2.$how" "$Q" ""
    # A helper takes over a run of the session that started it, so both stand
    # under anchor-boss; then that session is moved.
    anchor "first-$how" --dispatched-by anchor-boss
    anchor "helper-$how" --dispatched-by "anchor-first-$how"
    KOTO_ANCHOR="anchor-first-$how" open "help.$how"
    KOTO_ANCHOR="anchor-helper-$how" open "help2.$how" --continues "help.$how" --supersede
    moved_to_rival "$how" "anchor-first-$how"
    KOTO_ANCHOR="anchor-helper-$how" open "help3.$how"
    origin_is "help3.$how" anchor-boss anchor
    defers "help3.$how"
    answers anchor-boss "help3.$how" "$Q"
    judged "a helper's dispatcher, the session that started it moved ($how)" 0 "help3.$how" anchor-boss
    # The run names its dispatcher itself, so moving the only anchor that holds
    # it changes nothing for it.
    anchor "sole-$how" --dispatched-by anchor-boss
    KOTO_ANCHOR="anchor-sole-$how" open "named.$how" --dispatched-by anchor-boss
    defers "named.$how"
    moved_to_rival "$how" "anchor-sole-$how"
    origin_is "named.$how" anchor-boss workflow
    answers anchor-boss "named.$how" "$Q"
    judged "the dispatcher a run names itself, the anchor that holds it moved ($how)" 0 "named.$how" anchor-boss
done
# A coordinator's agent session goes on after a /clear and works on the run of a
# helper it started before: its earlier anchor, the helper's dispatcher, is the
# run's own from then on, and stays the dispatcher of a run it didn't touch.
n=$((n + 1))
PROCESS="$(uname -n):$$:$n"
anchor coord --dispatched-by anchor-boss --process "$PROCESS"
anchor aide --dispatched-by anchor-coord
for s in aide.kept aide.shared; do
    KOTO_ANCHOR=anchor-aide open "$s"
done
koto session anchor open --harness-session coord-now --source clear --dispatched-by anchor-boss --process "$PROCESS" > "$T/anchor.out" 2>"$T/anchor.err" \
    || fail "koto session anchor open after a clear: $(cat "$T/anchor.out" "$T/anchor.err")"
defers aide.kept
answers anchor-coord aide.kept "$Q"
prints "a coordinator's anchor from before its /clear, a run it didn't work on" aide.kept "$Q" "anchor-coord:$ANS"
defers aide.shared
joins aide.shared anchor-coord-now
answers anchor-coord aide.shared "$Q"
prints "a coordinator's anchor from before its /clear, a run it worked on since" aide.shared "$Q" ""
# step_up <by> <workflow> <raiser>: $Q, passed on to a workflow above.
step_up() {
    koto decisions readdress --in="$1" --to="session:$2" --by=session --reason "it decides" -- "$3" "${Q##*/}" > "$T/readdress.out" 2>&1 \
        || fail "$1 passes $Q on: $(cat "$T/readdress.out")"
}
# The first dispatcher of a moved anchor stands two levels above the run's
# present one, in two ways: above the anchor koto moved it to (faro), or above
# the workflow the run names itself (farn). The question is passed up one level
# at a time. After a takeover it is refused: koto's record then looks the same as
# for a coordinator that took over a run from its own workers after a /clear.
anchor below --dispatched-by anchor-own
open mid --dispatched-by anchor-top
open low --dispatched-by mid
for how in takeover correct adopt; do
    above=0
    [ "$how" != takeover ] || above=1
    for at in own rival; do
        anchor "far-$at-$how" --dispatched-by anchor-top
        if [ "$how" = takeover ]; then
            case "$at" in own) by=anchor-below ;; *) by=anchor-mate ;; esac
            KOTO_ANCHOR="$by" open "far.$at"
            KOTO_ANCHOR="anchor-far-$at-$how" open "far2.$at" --continues "far.$at" --supersede
            origin_is "anchor-far-$at-$how" "anchor-$at" anchor
        else
            changed "$how" "anchor-far-$at-$how" anchor-top "anchor-$at"
        fi
    done
    KOTO_ANCHOR="anchor-far-own-$how" open "faro.$how"
    defers "faro.$how"
    passed_up anchor-own anchor-top "faro.$how"
    judged "a moved anchor's first dispatcher, two levels above the new one ($how)" "$above" "faro.$how" anchor-top
    KOTO_ANCHOR="anchor-far-rival-$how" open "farn.$how" --dispatched-by low
    defers "farn.$how"
    step_up low mid "farn.$how"
    passed_up mid anchor-top "farn.$how"
    judged "a moved anchor's first dispatcher, two levels above the workflow the run names ($how)" "$above" "farn.$how" anchor-top
done
# The moved anchor that holds the run stands above it itself, directly and two
# levels up, by the anchors or by the dispatcher the run names. Its own answer
# never counts.
for how in takeover correct adopt; do
    me="far-rival-$how"
    anchor "one-$how" --dispatched-by "anchor-$me"
    anchor "two-$how" --dispatched-by "anchor-one-$how"
    KOTO_ANCHOR="anchor-one-$how" open "self1.$how"
    defers "self1.$how"
    joins "self1.$how" "anchor-$me"
    origin_is "self1.$how" "anchor-$me" anchor
    answers "anchor-$me" "self1.$how" "$Q"
    judged "a run's own moved anchor, directly above it ($how)" 1 "self1.$how" "anchor-$me"
    KOTO_ANCHOR="anchor-two-$how" open "self2.$how"
    defers "self2.$how"
    joins "self2.$how" "anchor-$me"
    origin_is "self2.$how" "anchor-one-$how" anchor
    passed_up "anchor-one-$how" "anchor-$me" "self2.$how"
    judged "a run's own moved anchor, two levels above it ($how)" 1 "self2.$how" "anchor-$me"
    KOTO_ANCHOR="anchor-$me" open "self3.$how" --dispatched-by "anchor-$me"
    defers "self3.$how"
    origin_is "self3.$how" "anchor-$me" workflow
    answers "anchor-$me" "self3.$how" "$Q"
    judged "a run's own moved anchor, named as its dispatcher ($how)" 1 "self3.$how" "anchor-$me"
    open "via.$how" --dispatched-by "anchor-$me"
    KOTO_ANCHOR="anchor-$me" open "self4.$how" --dispatched-by "via.$how"
    defers "self4.$how"
    passed_up "via.$how" "anchor-$me" "self4.$how"
    judged "a run's own moved anchor, above the dispatcher the run names ($how)" 1 "self4.$how" "anchor-$me"
done
# The same with an anchor that was never moved.
open via.own --dispatched-by anchor-own
KOTO_ANCHOR=anchor-own open self4.own --dispatched-by via.own
defers self4.own
passed_up via.own anchor-own self4.own
judged "a run's own anchor, above the dispatcher the run names" 1 self4.own anchor-own
# Another workflow of the same agent session, which the run doesn't name.
KOTO_ANCHOR=anchor-own open sibling
KOTO_ANCHOR=anchor-own open self5
defers self5
passed_to sibling self5
judged "another workflow of the run's own agent session, not named as its dispatcher" 1 self5 sibling
# The walk up reads 20 levels. A session above those is refused.
up=anchor-top
i=1
while [ "$i" -le 22 ]; do
    open "long$i" --dispatched-by "$up"
    up="long$i"
    i=$((i + 1))
done
KOTO_ANCHOR=anchor-far-rival-correct open long.run --dispatched-by long22
defers long.run
i=22
while [ "$i" -gt 1 ]; do
    step_up "long$i" "long$((i - 1))" long.run
    i=$((i - 1))
done
passed_up long1 anchor-top long.run
judged "a session more than 20 levels above the run" 1 long.run anchor-top
finding_says "a session more than 20 levels above the run" "no question raised for deferral_approval:1 has an answer"
# A level koto can't read holds the gate, with the reason.
mkdir -p "$T/deafkoto"
cat > "$T/deafkoto/koto" <<EOF
#!/bin/sh
case "\$1 \$2 \$3" in
    "session origin mid") exit 3 ;;
    *) exec "$KOTO_BIN" "\$@" ;;
esac
EOF
chmod +x "$T/deafkoto/koto"
G=$(PATH="$T/deafkoto:$PATH" bash "$GATE" --approval farn.correct 2>"$T/gate.err")
RC=$?
expect "a level above the run that can't be read" 2
grep -F "koto session origin mid failed" "$T/gate.err" > /dev/null && pass "the gate names the level it couldn't read" \
    || fail "the gate doesn't name the level: $(cat "$T/gate.err")"
# An anchor that holds the run stays the run's own, also as the dispatcher of
# another that holds it.
anchor under --dispatched-by anchor-own
KOTO_ANCHOR=anchor-under open shared
origin_is shared anchor-own anchor
defers shared
joins shared anchor-own
answers anchor-own shared "$Q"
prints "an anchor that holds the run and dispatched another that does" shared "$Q" ""

# Who may answer after a /clear, a takeover or both. One coordinator, c0, starts
# a worker j, and at depth 2 that one starts a helper; the worker, or the
# helper, holds the run. The coordinator does 0, 1 or 2 /clears, each a new
# anchor of the same agent session. Then somebody takes the run over
# (--continues): the coordinator itself, a worker it started before the /clears
# (old), or one it started after them (new). "early" is the coordinator taking
# the run over before its /clears. A root coordinator has no dispatcher; for a
# dispatched one that is g, which top dispatched.
#
# Two runs are asked about in each row: the one taken over, and the next one the
# same agent session opens. Each column is one answer to it:
#   yes   it counts
#   own   refused: the run answering itself
#   LIMIT refused, though an honest answer; the gate's header says why, what the
#         refusal says and what to do then
#   koto  koto itself takes no such answer
#   .     refused: the session isn't above the run
#   -     no such session in the row
# The rows marked + run every time. DECIDE_FIRST_ALL_ROWS=1 runs all of them,
# about ten minutes more; no CI job sets it, and a change to own_sessions or
# above_at_raise needs that run. The marked rows hold the case where a gate that
# reads a changed anchor's link as one to its dispatcher counts the run's own
# answer (one /clear, taken over by the coordinator), root and dispatched, at
# depth 1 and 2, each limit, and an honest answer from each of c0, j, g and top.
# The rows left out are variations of a marked one:
#   - no /clear at depth 1, but for a dispatched coordinator that takes the run
#     over itself or starts a new worker for it
#   - no /clear at depth 2, but for "old"
#   - "early", but for two: the /clear comes after the takeover
#   - two /clears, but for three
#   - depth 2 with a worker after a /clear: as without one, since the worker's
#     own anchor is what koto moved
# Two sequences of more than one takeover, and a question answered before the
# takeover, have their own rows below the table. A correction and an adoption
# have their cases above, and no row here. No row rests on a person's answer, so
# none skips.
#
# coordinator depth /clears taker       this run: c0 j g top    next run: c0 j g top
rows() {
    cat <<'ROWS'
. root       1 0 coordinator  own   own  -     -      own   .    -     -
. root       1 0 old          yes   own  -     -      yes   .    -     -
. root       1 0 new          yes   own  -     -      yes   .    -     -
+ root       1 1 coordinator  own   own  -     -      own   .    -     -
. root       1 1 early        own   own  -     -      koto  koto -     -
+ root       1 1 old          yes   own  -     -      yes   .    -     -
+ root       1 1 new          LIMIT own  -     -      LIMIT .    -     -
+ root       1 2 coordinator  own   own  -     -      own   .    -     -
. root       1 2 early        own   own  -     -      koto  koto -     -
. root       1 2 old          yes   own  -     -      yes   .    -     -
. root       1 2 new          LIMIT own  -     -      LIMIT .    -     -
. root       2 0 coordinator  own   yes  -     -      own   yes  -     -
+ root       2 0 old          LIMIT yes  -     -      LIMIT yes  -     -
. root       2 0 new          LIMIT yes  -     -      LIMIT yes  -     -
+ root       2 1 coordinator  own   yes  -     -      own   yes  -     -
. root       2 1 early        own   yes  -     -      koto  koto -     -
. root       2 1 old          LIMIT yes  -     -      LIMIT yes  -     -
. root       2 1 new          LIMIT yes  -     -      LIMIT yes  -     -
+ root       2 2 coordinator  own   yes  -     -      own   yes  -     -
. root       2 2 early        own   yes  -     -      koto  koto -     -
. root       2 2 old          LIMIT yes  -     -      LIMIT yes  -     -
. root       2 2 new          LIMIT yes  -     -      LIMIT yes  -     -
+ dispatched 1 0 coordinator own   own  yes   yes    own   .    yes   yes
. dispatched 1 0 old          yes   own  yes   yes    yes   .    yes   yes
+ dispatched 1 0 new         yes   own  yes   yes    yes   .    yes   yes
+ dispatched 1 1 coordinator  own   own  LIMIT yes    own   .    LIMIT yes
+ dispatched 1 1 early       own   own  yes   yes    own   .    yes   yes
+ dispatched 1 1 old         yes   own  yes   yes    yes   .    yes   yes
+ dispatched 1 1 new          LIMIT own  yes   yes    LIMIT .    yes   yes
+ dispatched 1 2 coordinator  own   own  LIMIT yes    own   .    LIMIT yes
. dispatched 1 2 early        own   own  yes   yes    own   .    yes   yes
. dispatched 1 2 old          yes   own  yes   yes    yes   .    yes   yes
. dispatched 1 2 new          LIMIT own  yes   yes    LIMIT .    yes   yes
. dispatched 2 0 coordinator  own   yes  koto  koto   own   yes  koto  koto
+ dispatched 2 0 old          LIMIT yes  yes   yes    LIMIT yes  yes   yes
. dispatched 2 0 new          LIMIT yes  yes   yes    LIMIT yes  yes   yes
+ dispatched 2 1 coordinator  own   yes  LIMIT yes    own   yes  LIMIT yes
+ dispatched 2 1 early       own   yes  koto  koto   koto  koto yes   yes
. dispatched 2 1 old          LIMIT yes  yes   yes    LIMIT yes  yes   yes
. dispatched 2 1 new          LIMIT yes  yes   yes    LIMIT yes  yes   yes
. dispatched 2 2 coordinator  own   yes  LIMIT yes    own   yes  LIMIT yes
. dispatched 2 2 early        own   yes  koto  koto   koto  koto yes   yes
. dispatched 2 2 old          LIMIT yes  yes   yes    LIMIT yes  yes   yes
. dispatched 2 2 new          LIMIT yes  yes   yes    LIMIT yes  yes   yes
ROWS
}
# asked <run> <answerer>: what an answer from there to the run's deferral does.
asked() {
    local id
    defers "$1"
    koto decisions readdress --in="$1" --to="anchor:$2" --by=session --reason "it decides" -- "$1" "${Q##*/}" > "$T/readdress.out" 2>"$T/readdress.err"
    if ! id=$(koto decisions answer --in="$2" --text=SQLite --by=session -- "$1" "${Q##*/}" 2>"$T/ans.err" | jq -er '.decision.id // .id'); then
        GOT=koto
        return
    fi
    gate --answer "$1" "$Q"
    case "$RC:$G" in
        "0:$2:$id") GOT=yes ;;
        0:) GOT=no ;;
        *) GOT="exit $RC: $G" ;;
    esac
}
# cleared <id> [koto session anchor open args...]: the anchor after a /clear of
# the agent session $PROCESS.
cleared() {
    local id=$1
    shift
    koto session anchor open --harness-session "$id" --source clear --process "$PROCESS" "$@" > "$T/anchor.out" 2>"$T/anchor.err" \
        || fail "koto session anchor open after a clear: $(cat "$T/anchor.out" "$T/anchor.err")"
}
anchor g --dispatched-by anchor-top
R=0
while read -r run_it kind depth clears taker t0 tj tg tt n0 nj ng nt; do
    [ "$run_it" = + ] || [ "${DECIDE_FIRST_ALL_ROWS:-}" = 1 ] || continue
    R=$((R + 1))
    n=$((n + 1))
    PROCESS="$(uname -n):$$:$n"
    by=""
    whom="c0 j"
    [ "$kind" = root ] || { by="--dispatched-by anchor-g"; whom="c0 j g top"; }
    # shellcheck disable=SC2086
    anchor "r$R-c0" --process "$PROCESS" $by
    anchor "r$R-j" --dispatched-by "anchor-r$R-c0"
    anchor "r$R-old" --dispatched-by "anchor-r$R-c0"
    holder="anchor-r$R-j"
    if [ "$depth" = 2 ]; then
        anchor "r$R-k" --dispatched-by "$holder"
        holder="anchor-r$R-k"
    fi
    for who in $whom; do
        KOTO_ANCHOR="$holder" open "r$R.$who"
    done
    now="anchor-r$R-c0"
    takes() {
        for who in $whom; do
            KOTO_ANCHOR="$1" open "r$R.$who.this" --continues "r$R.$who" --supersede
        done
    }
    [ "$taker" != early ] || takes "$now"
    i=1
    while [ "$i" -le "$clears" ]; do
        # shellcheck disable=SC2086
        cleared "r$R-c$i" $by
        now="anchor-r$R-c$i"
        i=$((i + 1))
    done
    case "$taker" in
        early) by=$now ;;
        coordinator) by=$now; takes "$by" ;;
        old) by="anchor-r$R-old"; takes "$by" ;;
        new) anchor "r$R-new" --dispatched-by "$now"; by="anchor-r$R-new"; takes "$by" ;;
    esac
    for run in this next; do
        for who in $whom; do
            case "$run.$who" in
                this.c0) want=$t0 ;; this.j) want=$tj ;; this.g) want=$tg ;; this.top) want=$tt ;;
                next.c0) want=$n0 ;; next.j) want=$nj ;; next.g) want=$ng ;; next.top) want=$nt ;;
            esac
            [ "$run" = this ] || KOTO_ANCHOR="$by" open "r$R.$who.next"
            case "$who" in g|top) from="anchor-$who" ;; *) from="anchor-r$R-$who" ;; esac
            asked "r$R.$who.$run" "$from"
            case "$want" in own|LIMIT|.) code=no ;; *) code=$want ;; esac
            label="$kind coordinator, depth $depth, $clears /clears, taken over by $taker, $run run: $who $want"
            [ "$GOT" = "$code" ] && pass "$label" || fail "$label: got [$GOT] $(cat "$T/gate.err" "$T/ans.err" 2>/dev/null)"
        done
    done
done <<EOF
$(rows)
EOF
# The same with a question answered before the takeover, when that answer still
# counted: the coordinator takes the run over itself after a /clear, or a worker
# it started since does. The second is refused because koto's record looks the
# same as for a coordinator that takes the run over after two /clears.
for kind in root dispatched; do
    for depth in 1 2; do
        n=$((n + 1))
        w="wait$n"
        PROCESS="$(uname -n):$$:$n"
        by=""
        [ "$kind" = root ] || by="--dispatched-by anchor-g"
        # shellcheck disable=SC2086
        anchor "$w-c0" --process "$PROCESS" $by
        anchor "$w-j" --dispatched-by "anchor-$w-c0"
        holder="anchor-$w-j"
        if [ "$depth" = 2 ]; then
            anchor "$w-k" --dispatched-by "$holder"
            holder="anchor-$w-k"
        fi
        label="$kind coordinator, depth $depth, a question answered before the takeover"
        self=""
        for who in self new; do
            KOTO_ANCHOR="$holder" open "$w.$who"
            asked "$w.$who" "anchor-$w-c0"
            [ "$GOT" = yes ] && pass "$label: c0 counts until then ($who)" || fail "$label: c0 until then ($who): got [$GOT] $(cat "$T/gate.err" "$T/ans.err" 2>/dev/null)"
            [ "$who" = new ] || self=$Q
        done
        # shellcheck disable=SC2086
        cleared "$w-c1" $by
        anchor "$w-new" --dispatched-by "anchor-$w-c1"
        KOTO_ANCHOR="anchor-$w-c1" open "$w.self2" --continues "$w.self" --supersede
        prints "$label: the coordinator takes the run over after a /clear" "$w.self2" "$self" ""
        KOTO_ANCHOR="anchor-$w-new" open "$w.new2" --continues "$w.new" --supersede
        prints "$label: a worker started after a /clear takes it over (a limit)" "$w.new2" "$Q" ""
    done
done

# Two sequences of /clears and takeovers in which the run's own answer COUNTS,
# though it shouldn't: c0 is the first anchor of the agent session that holds the
# run. The gate's header names them; tsukumogami/koto#1208 asks koto for what
# the gate needs to refuse them, and #3154 is the gate's part. A row that fails
# here because c0 is refused is good news: turn it to own, and take the case out
# of the header.
#   twice    /clear, a second worker, /clear; the coordinator takes over the
#            second worker's run, then the first one's; asked about the former
#   between  /clear, a takeover from another part of the tree, /clear; then the
#            coordinator takes over its first worker's run
# The last column is the way out the refusal names: a new worker of g, or of the
# coordinator when it has no dispatcher, opens a fresh run without --continues,
# under another name while the refused run is still there, and the session that
# started it answers.
#
# coordinator sequence   c0     g     top   fresh run
own_counts() {
    cat <<'ROWS'
root       twice    COUNTS -     -     yes
root       between  COUNTS -     -     yes
dispatched twice    COUNTS LIMIT yes   yes
dispatched between  COUNTS LIMIT yes   yes
ROWS
}
while read -r kind sequence t0 tg tt tf; do
    n=$((n + 1))
    w="gap$n"
    PROCESS="$(uname -n):$$:$n"
    by=""
    whom="c0"
    [ "$kind" = root ] || { by="--dispatched-by anchor-g"; whom="c0 g top"; }
    # shellcheck disable=SC2086
    anchor "$w-c0" --process "$PROCESS" $by
    anchor "$w-j" --dispatched-by "anchor-$w-c0"
    KOTO_ANCHOR="anchor-$w-j" open "$w.first"
    for who in $whom; do
        [ "$sequence" = twice ] || KOTO_ANCHOR="anchor-$w-j" open "$w.$who"
    done
    # shellcheck disable=SC2086
    cleared "$w-c1" $by
    if [ "$sequence" = twice ]; then
        anchor "$w-second" --dispatched-by "anchor-$w-c1"
        for who in $whom; do
            KOTO_ANCHOR="anchor-$w-second" open "$w.$who"
        done
    else
        anchor "$w-else" --dispatched-by anchor-top
        KOTO_ANCHOR="anchor-$w-else" open "$w.else"
        KOTO_ANCHOR="anchor-$w-c1" open "$w.else2" --continues "$w.else" --supersede
    fi
    # shellcheck disable=SC2086
    cleared "$w-c2" $by
    for who in $whom; do
        KOTO_ANCHOR="anchor-$w-c2" open "$w.$who.this" --continues "$w.$who" --supersede
    done
    [ "$sequence" != twice ] || KOTO_ANCHOR="anchor-$w-c2" open "$w.first2" --continues "$w.first" --supersede
    for who in $whom; do
        case "$who" in
            c0) want=$t0 from="anchor-$w-c0" ;;
            g) want=$tg from=anchor-g ;;
            top) want=$tt from=anchor-top ;;
        esac
        asked "$w.$who.this" "$from"
        case "$want" in COUNTS) code=yes ;; LIMIT) code=no ;; *) code=$want ;; esac
        label="$kind coordinator, $sequence: $who $want"
        [ "$GOT" = "$code" ] && pass "$label" || fail "$label: got [$GOT]; for c0, see the comment above own_counts $(cat "$T/gate.err" "$T/ans.err" 2>/dev/null)"
    done
    from=anchor-g
    [ "$kind" = dispatched ] || from="anchor-$w-c2"
    anchor "$w-fresh" --dispatched-by "$from"
    KOTO_ANCHOR="anchor-$w-fresh" open "$w.fresh"
    asked "$w.fresh" "$from"
    label="$kind coordinator, $sequence: a new worker's fresh run, the session that started it $tf"
    [ "$GOT" = "$tf" ] && pass "$label" || fail "$label: got [$GOT] $(cat "$T/gate.err" "$T/ans.err" 2>/dev/null)"
done <<EOF
$(own_counts)
EOF

# More sequences in which the run's own answer COUNTS and shouldn't, for the same
# reason: koto's record doesn't show that two anchors are the same agent
# session's. m0, m1 and m2 are a manager's anchors, one /clear apart, a worker
# m0 started holds the run, and `from` is the anchor that answers. Every row is
# measured with koto 0.59.1 and runs every time. When koto#1208 is done and the
# gate reads it, each has to turn to `no`.
#   one      a /clear; the manager's dispatcher changes (how) and the manager ticks
#            the run, before or after that (first, last). `none` is the control:
#            without a change the answer is refused
#   between  a /clear, the change, a /clear; the manager takes the run over
#   ticked   m1 starts a second worker, which holds the run; /clear; the manager
#            takes the first worker's run over and only ticks this one
#   skipped  m1 starts the worker that holds the run; m0's log is written again, by
#            a resume or a correction, so koto links m2 to m0 and not to m1; the
#            manager ticks the run (last) or takes it over (over)
#   adopts   the run's own agent session adopts after a /clear: a session that
#            ticked the run adopts its worker (worker), or a worker adopts its
#            earlier anchor (itself)
#
# sequence how       order  coordinator  from  counts
class_counts() {
    cat <<'ROWS'
one      none       last   dispatched   m0    no
one      none       first  dispatched   m0    no
one      takeover   last   dispatched   m0    COUNTS
one      takeover   first  dispatched   m0    COUNTS
one      adopt      last   dispatched   m0    COUNTS
one      adopt      first  dispatched   m0    COUNTS
one      correct    last   dispatched   m0    COUNTS
one      correct    first  dispatched   m0    COUNTS
between  adopt      over   root         m0    COUNTS
between  adopt      over   dispatched   m0    COUNTS
between  correct    over   dispatched   m0    COUNTS
ticked   none       last   dispatched   m1    COUNTS
skipped  resume     last   dispatched   m1    COUNTS
skipped  resume     over   dispatched   m1    COUNTS
skipped  correct    last   dispatched   m1    COUNTS
skipped  correct    over   dispatched   m1    COUNTS
adopts   worker     last   dispatched   m1    COUNTS
adopts   itself     last   dispatched   m1    COUNTS
ROWS
}
# works_on <run> <anchor>: a tick by that session, which is the run's first
# arrival, so the deferral after it is its second.
works_on() {
    joins "$1" "$2"
    EARLIER=1
}
anchor elsewhere
anchor near --dispatched-by anchor-top
anchor nearhand --dispatched-by anchor-near
while read -r sequence how order kind from want; do
    EARLIER=0
    n=$((n + 1))
    w="cls$n"
    PROCESS="$(uname -n):$$:$n"
    by=""
    [ "$kind" = root ] || by="--dispatched-by anchor-g"
    run="$w.run"
    # shellcheck disable=SC2086
    anchor "$w-m0" --process "$PROCESS" $by
    anchor "$w-j" --dispatched-by "anchor-$w-m0"
    KOTO_ANCHOR="anchor-$w-j" open "$run"
    case "$sequence" in
        one)
            # shellcheck disable=SC2086
            cleared "$w-m1" $by
            [ "$order" = last ] || works_on "$run" "anchor-$w-m1"
            case "$how" in
                takeover)
                    KOTO_ANCHOR=anchor-nearhand open "$w.near"
                    KOTO_ANCHOR="anchor-$w-m1" open "$w.near2" --continues "$w.near" --supersede
                    ;;
                adopt|correct) changed "$how" "anchor-$w-m1" anchor-g anchor-near ;;
            esac
            [ "$order" = first ] || works_on "$run" "anchor-$w-m1"
            ;;
        between)
            # shellcheck disable=SC2086
            cleared "$w-m1" $by
            changed "$how" "anchor-$w-m1" anchor-g anchor-elsewhere
            # shellcheck disable=SC2086
            cleared "$w-m2" $by
            KOTO_ANCHOR="anchor-$w-m2" open "$run.this" --continues "$run" --supersede
            run="$run.this"
            ;;
        ticked|skipped)
            # shellcheck disable=SC2086
            cleared "$w-m1" $by
            anchor "$w-second" --dispatched-by "anchor-$w-m1"
            KOTO_ANCHOR="anchor-$w-second" open "$w.second"
            # koto picks m2's earlier anchor by the time of the last write.
            [ "$sequence" = ticked ] || sleep 1
            case "$how" in
                resume)
                    # shellcheck disable=SC2086
                    koto session anchor open --harness-session "$w-m0" --source resume --process "$PROCESS" $by > "$T/anchor.out" 2>"$T/anchor.err" \
                        || fail "resume $w-m0: $(cat "$T/anchor.out" "$T/anchor.err")"
                    ;;
                correct) changed correct "anchor-$w-m0" anchor-g anchor-near ;;
            esac
            [ "$sequence" = ticked ] || sleep 1
            # shellcheck disable=SC2086
            cleared "$w-m2" $by
            [ "$sequence" = skipped ] || KOTO_ANCHOR="anchor-$w-m2" open "$run.this" --continues "$run" --supersede
            run="$w.second"
            if [ "$order" = over ]; then
                KOTO_ANCHOR="anchor-$w-m2" open "$run.this" --continues "$run" --supersede
                run="$run.this"
            else
                works_on "$run" "anchor-$w-m2"
            fi
            ;;
        adopts)
            if [ "$how" = itself ]; then
                run="$w.own"
                KOTO_ANCHOR="anchor-$w-m0" open "$run"
                worker="anchor-$w-m0"
            else
                # Another worker's run, which the manager's session ticks.
                anchor "$w-lent" --dispatched-by anchor-near
                run="$w.lent"
                KOTO_ANCHOR="anchor-$w-lent" open "$run"
                works_on "$run" "anchor-$w-m0"
                worker="anchor-$w-lent"
            fi
            # shellcheck disable=SC2086
            cleared "$w-m1" $by
            changed adopt "$worker" - "anchor-$w-m1"
            ;;
    esac
    asked "$run" "anchor-$w-$from"
    code=no
    [ "$want" != COUNTS ] || code=yes
    label="$kind manager, $sequence, $how, $order: its own answer from $from $want"
    [ "$GOT" = "$code" ] && pass "$label" || fail "$label: got [$GOT]; see the comment above class_counts $(cat "$T/gate.err" "$T/ans.err" 2>/dev/null)"
done <<EOF
$(class_counts)
EOF

# The other side of an adoption: a session that adopts a worker whose run it never
# worked on answers for it, and one that did work on it doesn't.
for who in clean ticked; do
    EARLIER=0
    anchor "ad-$who" --dispatched-by anchor-g
    anchor "adw-$who" --dispatched-by anchor-near
    KOTO_ANCHOR="anchor-adw-$who" open "ad.$who"
    [ "$who" = clean ] || works_on "ad.$who" "anchor-ad-$who"
    changed adopt "anchor-adw-$who" - "anchor-ad-$who"
    asked "ad.$who" "anchor-ad-$who"
    want=yes
    [ "$who" = clean ] || want=no
    [ "$GOT" = "$want" ] && pass "a session that adopts the run's worker, $who: $want" || fail "a session that adopts the run's worker, $who: got [$GOT], want $want"
done
EARLIER=0

# A run no anchor holds, continued by one that an anchor does.
open bare
KOTO_ANCHOR=anchor-own open bare.next --continues bare --supersede
defers bare.next
answers anchor-boss bare.next "$Q"
judged "a run that continues one no anchor holds, its dispatcher" 0 bare.next anchor-boss

# A coordinator is replaced and the runs it dispatched go on. koto still names
# the replaced one as the run's dispatcher, though it passes the open question to
# the successor, so the refusal says who can answer.
KOTO_ANCHOR=anchor-heir open lead3 --continues lead --supersede
KOTO_ANCHOR=anchor-own open ant --dispatched-by lead
defers ant
answers lead3 ant "$Q"
judged "a coordinator that took the run's dispatcher over, under its own name" 1 ant lead3
finding_says "a coordinator that took the run's dispatcher over" "a verified person can answer it then"
finding_says "the way out when nobody can answer this run" "a dispatcher starts a new worker on a fresh run, without --continues"

finish
