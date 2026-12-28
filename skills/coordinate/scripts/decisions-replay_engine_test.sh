#!/usr/bin/env bash
# decisions-replay_engine_test.sh -- the decision flow's acceptance tests, in
# real koto, against records held in each run's own session.
#
# The skeleton template holds the decision states and the states whose edges
# they change (wait, resume_read, report_facts), cut from STATES_FROM, and a record_find
# state that seals `found` so the run has a record as a real run does; the
# record itself is seeded into the run's keys (testdata/engine-session.sh).
# Every state they route to that isn't under test is a terminal, or a
# pass-through (take_report, pick_facts, classify_report) so one run can take
# several arrivals. The states are cut from the shipped coordinate.md, and
# every script is the shipped one, copied from this directory. The driver, the arrivals, the fixtures and the assertions use only
# what the shipped scripts own: state-decision.sh's modes and flags, the sealed captures and context
# keys (coord/decision_message.txt, coord/questions.json), and records
# normalized by state_json, with the forms the DESIGN records under "Forms the
# scripts share".
#
# Proves:
#   1. the niwa#330 replay: a settled entry whose source is the worker, the
#      dispatcher's mixed check result recorded as evidence on it, and the
#      worker's "please decide whether to ship" in a report.
#      decision_verdict is entered before any escalation, withdrawal or reply
#      is rendered; no escalation is rendered; and no read of the section
#      during the run shows an entry escalated to a person that isn't held
#      by a question identity with its pass-up ground (what the person is
#      shown is that question's content in koto). The redirect is outside the first check:
#      the DESIGN owes it per report, before the take (rule 5 before rule 7),
#      and it asks no one anything.
#   2. three levels (a person, a workspace coordinator W, a roadmap
#      coordinator R reporting to W, koto recording W as R's dispatcher): R
#      raises its own question in koto on its undecided attempt and passes it
#      up to W by identity; R's report opens a proposed entry at W held by
#      the same identity, with koto's option labels; W passes it up to the
#      owner on its own attempt; the owner's answer (a recorded harness
#      session) settles W's entry from koto, W owes R no reply, and R's entry
#      settles from the same answer naming the owner; a withdrawal from R
#      reopens W's escalated entry, W withdraws it from the person, and when
#      W settles it nothing goes back down.
#
# Proved elsewhere, so not here: that wait's evidence edge goes to
# decision_evidence and not straight to escalate is pinned by
# coordinate-template-structure_engine_test.sh; the teardown's removed route
# is driven by teardown-pass_engine_test.sh, its routes pinned by the
# structure suite.
#
# Needs koto, jq and git; skips itself (exit 87) without koto, which
# run-tests.sh --engine turns into a failure.
# Usage: bash skills/coordinate/scripts/decisions-replay_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
for bin in koto jq git; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- the engine cases did not run"
done
# koto's recorded command environment hides this harness's stand-in variables
# from the commands koto runs; the knob keeps the old environment where the
# koto accepts it (scripts/lib/koto-legacy-env.sh; temporary, #483).
. "$HERE/../../../scripts/lib/koto-legacy-env.sh"
koto_legacy_env_enable
ORIG_PATH=$PATH

STATES_FROM="$HERE/../koto-templates/coordinate.md"

# test-lib.sh gives the GitHub DB, state_json and ok/bad/eq.
# It also puts testdata/ (the koto stand-in too) first on PATH; this suite
# needs the real koto, so only the gh stand-in goes in front.
. "$HERE/testdata/test-lib.sh"
. "$HERE/testdata/engine-why.sh"
why_on_fail bad
T=$(cd -P "$T" && pwd -P) || exit 1
# KEEP_T=1 keeps the scratch directory for a look after a failure.
if [ -n "${KEEP_T-}" ]; then trap - EXIT; echo "keeping $T"; fi
unset KOTO_STORE KOTO_COMPILED_HASH
# session_seed and session_record: the record in each run's own keys.
. "$HERE/testdata/engine-session.sh"
mkdir -p "$T/bin"
ln -sf "$HERE/testdata/gh" "$T/bin/gh"
# `shirabe question` goes to the branch's shirabe through the board stand-in,
# and the q_ helpers raise, attempt and answer questions in koto
# (testdata/engine-questions.sh).
ln -sf "$HERE/testdata/board/stand-in-shirabe" "$T/bin/shirabe"
REPO_ROOT=$(cd "$HERE/../../.." && pwd -P)
. "$HERE/testdata/engine-questions.sh"
PATH="$T/bin:$ORIG_PATH"
export PATH HOME="$T/home" GIT_CEILING_DIRECTORIES="$T"
mkdir -p "$HOME" "$T/ws"
cd "$T/ws" || exit 1
db_init
finish() { done_tests decisions-replay; exit $?; }

# --- the plugin tree ---------------------------------------------------------------------

PR="$T/plugin"
S="$PR/skills/coordinate/scripts"
mkdir -p "$S" "$PR/skills/coordinate/koto-templates"
cp "$HERE"/*.sh "$HERE"/*.jq "$S/"
cp -R "$HERE/../references" "$PR/skills/coordinate/"
chmod +x "$S"/*.sh
# state-common.sh sources the login pattern and scrubber from scripts/lib.
mkdir -p "$PR/scripts/lib" && cp "$HERE/../../../scripts/lib/claim-state.sh" "$PR/scripts/lib/"

# --- the skeleton template ---------------------------------------------------------------

UNDER="wait resume_read report_facts report_questions decision_next decision_carry decision_take decision_verdict
decision_open decision_raise decision_answer decision_evidence escalate escalate_send decision_withdraw
decision_withdraw_send decision_reply decision_reply_send decision_redirect decision_redirect_send"
PASSTHROUGH="take_report pick_facts classify_report"
# Stand-ins where the run stops: states this suite doesn't drive, whatever
# their real routes (report_link, for one, loops back to report_facts).
TERMINAL="record_conflict rebrief surface report_link decision_apply leg_pick quiet_check merged_facts teardown rotation_end done_stopped release_roadmap_stopped done_succeeded roadmap_status milestone_reopen failure reconcile_pass finding_facts director_hold off_path_facts checks_facts"

# block <state>: the state's YAML block, from its `  <state>:` line to the next state's.
block() {
    awk -v s="  $1:" '
        $0 == s { on = 1; print; next }
        on && /^  [a-z_]+:$/ { exit }
        on && /^---$/ { exit }
        on { print }
    ' "$STATES_FROM"
}
# skeleton <file>
skeleton() {
    {
        cat <<'EOF'
---
name: coordinate
version: "1.0"
description: the decision states, for decisions-replay_engine_test.sh
initial_state: entry
variables:
  PLUGIN_ROOT:
    description: plugin root
    required: true
  SCOPE:
    description: scope
    default: roadmap
  ROADMAP:
    description: the roadmap's path
    default: ""
  DISCIPLINE:
    description: discipline
    default: ""
  HOST_REPO:
    description: host
    default: acme/widgets
  REPORTS_TO:
    description: the coordinator this run reports to; empty for a person
    default: ""
states:
  entry:
    accepts:
      go:
        type: enum
        values: [wait]
        required: true
    transitions:
      - target: record_find
        when:
          go: wait
  record_find:
    default_action:
      command: '"{{PLUGIN_ROOT}}/skills/coordinate/scripts/coord-log.sh" seal --session "{{SESSION_NAME}}" --state record_find --token "found"'
      capture_stdout_as: RECORD_FIND
      fallback: The seal failed.
    gates:
      record_find_verdict:
        type: command
        command: '"{{PLUGIN_ROOT}}/skills/coordinate/scripts/coord-verdict.sh" --session "{{SESSION_NAME}}" --state record_find --capture "{{RECORD_FIND}}"'
        overridable: false
    transitions:
      - target: wait
        when:
          gates.record_find_verdict.exit_code: 10  # found
EOF
        for st in $UNDER; do block "$st"; echo; done
        for st in $PASSTHROUGH; do
            next=wait
            [ "$st" = take_report ] && next=report_facts
            printf '  %s:\n    accepts:\n      go:\n        type: enum\n        values: [go]\n        required: true\n    transitions:\n      - target: %s\n        when:\n          go: go\n\n' "$st" "$next"
        done
        for st in $TERMINAL; do printf '  %s:\n    terminal: true\n\n' "$st"; done
        echo '---'
        for st in entry record_find $UNDER $PASSTHROUGH $TERMINAL; do printf '## %s\nStand-in.\n\n' "$st"; done
    } > "$1"
}
TPL="$PR/skills/coordinate/koto-templates/coordinate.md"
skeleton "$TPL"
koto template compile "$TPL" >"$T/compile.err" 2>&1 || { bad "the skeleton compiles" "$(cat "$T/compile.err")"; finish; }
ok "the skeleton compiles"

# --- the fixtures: records in each run's session ---------------------------------------

# new_run <session> <template> <roadmap-name> [reports-to [dispatcher]]: a
# session holding an empty record for the roadmap in its keys, that has found
# it, at wait. With a dispatcher, koto records that session as its origin, so a
# pass-up from it goes there.
new_run() {
    local by=
    [ -z "${5-}" ] || by="--dispatched-by=$5"
    # $KOTO_LEGACY_ENV_ARG: #483.
    koto init "$1" $KOTO_LEGACY_ENV_ARG $by --template "$2" --var PLUGIN_ROOT="$PR" --var ROADMAP="docs/roadmaps/ROADMAP-$3.md" \
        --var REPORTS_TO="${4-}" >/dev/null 2>"$T/init.err" ||
        { bad "session $1 starts" "$(cat "$T/init.err")"; return 1; }
    session_seed "$1" "$(record_json roadmap "$3")" || { bad "session $1 holds its record" ""; return 1; }
    why_next "$1" --no-cleanup --with-data '{"go":"wait"}' > "$T/next.json"
    [ "$(at "$1")" = wait ] || { bad "session $1 reaches wait" "$(cat "$T/next.json")"; return 1; }
}
# edit_record <session> <jq program over the record> [jq args]: the session's
# record, changed by the program, written back into its keys.
edit_record() {
    local s=$1 p=$2; shift 2
    session_record "$s" > "$T/parsed.json" || return 1
    jq -c "$@" "del(.written) | $p" "$T/parsed.json" > "$T/next.json" || return 1
    session_seed "$s" "$(cat "$T/next.json")"
}
seed_holding() { edit_record "$1" '.holdings += [$h]' --argjson h "$2"; }   # <session> <holding-json>
seed_decisions() { edit_record "$1" '.decisions = $d' --argjson d "$2"; }    # <session> <section-json>

# --- the driver --------------------------------------------------------------------------

# Ticks on while report_questions reads in the background (testdata/coordinate-engine-lib.sh's tick).
tick() { local s=$1; shift; (KTG_SETTLE_TRIES=1200; ktg_settle_background; why_next "$s" --no-cleanup "$@") > "$T/next.json"; }
at() { koto status "$1" | jq -r '.current_state // "gone"'; }
section() { bash "$S/state-decision.sh" --session "$1" --list; }
entry() { section "$1" | jq -c --arg n "$2" '.entries[] | select(.decision == $n)'; }
field() { entry "$1" "$2" | jq -r --arg f "$3" '.[$f] // ""'; }
routed() { bash "$S/coord-log.sh" capture --session "$1" --name DECISION_NEXT --state decision_next | cut -d' ' -f2; }
rd() { # rd <session> <mode args...>: state-decision.sh as the coordinator runs it
    local s=$1; shift
    bash "$S/state-decision.sh" --session "$s" "$@" >/dev/null 2>"$T/rd.err" || { RD_FAILED=1; bad "state-decision.sh $1 for $s" "$(cat "$T/rd.err")"; }
}
# visits <session>: the states entered, in order, one per line.
visits() {
    jq -r 'select(.type == "transitioned" or .type == "directed_transition") | .payload.to' \
        "$(koto session dir "$1")/koto-$1.state.jsonl"
}
# The decision a person would be asked to make: every entry escalated to a
# person is held by a question identity (so what the person is shown is that
# question's content in koto, through shirabe question render) and names its
# pass-up ground. Read after every step; one bad read marks the session.
table_check() {
    local rc
    section "$1" > "$T/table.json" 2> "$T/table.err" || { : > "$T/$1.bad-table"; return 0; }
    jq -e 'all(.entries[] | select(.state == "escalated" and .target == "a person");
        ((.source // "") | test("^question [^ ]+/[0-9]+ ")) and ((.grounds // "") | test("\\S")))' "$T/table.json" > /dev/null
    rc=$?
    [ "$rc" = 0 ] || : > "$T/$1.bad-table"
}
# verdict_for <session> <n>: the scenario's coordinator's verdict, one of
#   settle|<outcome>|<reason>
#   escalate|<pass-up ground>|<reason>
# Each scenario defines verdict_for before it drives; this one fails a drive
# that reaches a verdict no scenario planned for.
verdict_for() { echo "unplanned"; }
# q_hold <session> <n>: entry n held by a question identity, and QA an
# undecided attempt of the session's own tied to it, as an escalation needs.
# An entry with none is the session's own question: raised in koto on its own
# attempt (q_own), then held by it with --identity. One that has one gets the
# session's own attempt at it, the raiser's never counting.
q_hold() {
    local s=$1 n=$2 id opts
    id=$(field "$s" "$n" source | sed -n 's/^question \([^ ]*\) .*/\1/p')
    if [ -n "$id" ]; then
        q_attempt "$T/ws" "$s" "$id" || { RD_FAILED=1; bad "$s's attempt at question $id" "$(cat "$T/q.err")"; return 1; }
        return 0
    fi
    opts=$(field "$s" "$n" options)
    set --
    while IFS= read -r o; do [ -z "$o" ] || set -- "$@" "$o"; done <<EOF
$opts
EOF
    q_own "$T/ws" "$s" "$(field "$s" "$n" question)" "decision-$n" "$@" \
        || { RD_FAILED=1; bad "$s raises entry $n's question in koto" "$(cat "$T/q.err")"; return 1; }
    rd "$s" --identity "$QI"
    [ "$RD_FAILED" = 0 ]
}

# What an arrival carries into the agent state it lands on.
PEND_SRC="" PEND_TEXT="" PEND_Q="" PEND_OUT="" PEND_REASON="" PEND_FINAL=""
PEND_OPTS=()
RD_FAILED=0

# drive <session>: answer each agent state as the coordinator does, until the
# run is back at a hub or a terminal. Every message sent goes to the session's
# outbox, "$T/<session>.sent", one JSON line {kind, n, text}.
drive() {
    local s=$1 st i=0 n v a b c d e cn rs o
    while [ $i -lt 60 ]; do
        i=$((i + 1))
        # A refused write stops the drive: ticking on would only repeat it.
        [ "$RD_FAILED" = 0 ] || { RD_FAILED=0; return 0; }
        table_check "$s"
        st=$(at "$s")
        case "$st" in
            wait|pick_facts|classify_report|gone) return 0 ;;
            record_conflict|rebrief|surface|decision_apply|leg_pick|quiet_check|merged_facts|teardown|rotation_end|done_stopped|release_roadmap_stopped|done_succeeded|roadmap_status) return 0 ;;
            take_report) tick "$s" --with-data '{"go":"go"}' ;;
            decision_take) rd "$s" --take; tick "$s" --with-data '{"taken":"taken"}' ;;
            decision_verdict)
                n=$(routed "$s")
                IFS='|' read -r v a b c d e <<EOF
$(verdict_for "$s" "$n")
EOF
                case "$v" in
                    settle) rd "$s" --settle --outcome "$a" --reason "$b"; tick "$s" --with-data '{"verdict":"settle"}' ;;
                    escalate) q_hold "$s" "$n" && rd "$s" --escalate --grounds "$a" --attempt "$QA" --reason "$b"
                              tick "$s" --with-data '{"verdict":"escalate"}' ;;
                    *) bad "drive $s: no verdict planned for entry $n" "$v"; return 0 ;;
                esac ;;
            decision_open)
                # The coordinator words each extracted question for the record;
                # one held by a question identity is worded by koto alone.
                koto context get "$s" coord/questions.json |
                    jq '[.[] | select(.kind != "withdrawal" and (.identity // "") == "") | {key: (.index | tostring), value: {question: .text, options: (.options // ["ship", "hold"])}}] | from_entries' \
                    > "$T/words.json"
                rd "$s" --open-from-report --text-file "$T/words.json"; tick "$s" --with-data '{"opened":"opened"}' ;;
            decision_raise)
                set --
                for o in "${PEND_OPTS[@]}"; do set -- "$@" --option "$o"; done
                rd "$s" --open --question "$PEND_Q" "$@"; tick "$s" --with-data '{"raised":"raised"}' ;;
            decision_evidence) rd "$s" --evidence --source "$PEND_SRC" --text "$PEND_TEXT"; tick "$s" --with-data '{"recorded":"recorded"}' ;;
            decision_answer)
                set -- --outcome "$PEND_OUT"
                [ -n "$PEND_REASON" ] && set -- "$@" --reason "$PEND_REASON"
                [ -n "$PEND_FINAL" ] && set -- "$@" --final "$PEND_FINAL"
                rd "$s" --answer "$@"; tick "$s" --with-data '{"answered":"recorded"}' ;;
            escalate_send|decision_withdraw_send|decision_reply_send|decision_redirect_send)
                case "$st" in
                    escalate_send) rs=escalate cn=ESCALATE_MESSAGE ;;
                    decision_withdraw_send) rs=decision_withdraw cn=WITHDRAW_MESSAGE ;;
                    decision_reply_send) rs=decision_reply cn=REPLY_MESSAGE ;;
                    *) rs=decision_redirect cn=REDIRECT_MESSAGE ;;
                esac
                koto context get "$s" coord/decision_message.txt > "$T/message.txt"
                bash "$S/coord-log.sh" capture --session "$s" --name "$cn" --state "$rs" |
                    jq -Rc --rawfile t "$T/message.txt" 'split(" ") | {kind: .[1], n: .[2], text: $t}' >> "$T/$s.sent"
                # Nobody is in conversation with a harness coordinator, so a person
                # is asked by message.
                if [ "$st" = escalate_send ] && [ -z "$(bash "$S/coord-log.sh" vars --session "$s" | jq -r ".REPORTS_TO // \"\"")" ]; then
                    rd "$s" --sent --route message
                else rd "$s" --sent; fi
                tick "$s" --with-data '{"sent":"sent"}' ;;
            *) tick "$s" ;;
        esac
    done
    bad "drive $s reaches a hub" "still at $(at "$s") after $i steps"
}
# The arrivals, each named at wait the way the coordinator names them.
arrive_report() { # arrive_report <session> <topic> <text>
    tick "$1" --with-data "$(jq -nc --arg u "$2" --arg r "$3" '{event: "report", unit: $u, report: $r}')"
    drive "$1"
}
arrive_evidence() { # arrive_evidence <session> <n> <source> <text>
    PEND_SRC=$3 PEND_TEXT=$4
    tick "$1" --with-data "$(jq -nc --arg n "$2" '{event: "evidence", decision: $n}')"
    drive "$1"
}
arrive_answer() { # arrive_answer <session> <n> <round> <outcome> [reason] [final decider]
    PEND_OUT=$4 PEND_REASON=${5-} PEND_FINAL=${6-}
    tick "$1" --with-data "$(jq -nc --arg n "$2" --arg r "$3" '{event: "answer", decision: $n, round: $r}')"
    drive "$1"
}
arrive_raise() { # arrive_raise <session> <question> <option>...
    local s=$1; PEND_Q=$2; shift 2; PEND_OPTS=("$@")
    tick "$s" --with-data '{"event":"raise"}'
    drive "$s"
}
back_to_wait() { case "$(at "$1")" in pick_facts|classify_report) tick "$1" --with-data '{"go":"go"}' ;; esac; }
last_sent() { tail -1 "$T/$1.sent" | jq -r "$2"; }

# replay_check <session>: the niwa#330 replay's pass condition.
replay_check() {
    local order first_verdict first_render
    order=$(visits "$1" | grep -n .)
    first_verdict=$(grep -m1 ':decision_verdict$' <<<"$order" | cut -d: -f1)
    first_render=$(grep -m1 -E ':(escalate|decision_withdraw|decision_reply)$' <<<"$order" | cut -d: -f1)
    [ -n "$first_verdict" ] || return 1
    [ -z "$first_render" ] || [ "$first_verdict" -lt "$first_render" ] || return 1
    ! grep -q ':escalate$' <<<"$order" || return 1
    [ ! -e "$T/$1.bad-table" ]
}

# --- 1: the niwa#330 replay --------------------------------------------------------------

# Entry 1 as an earlier run left it: settled, owing nothing, and so compacted
# by state-schema.jq's compact_settled (verdict and evidence blank, options kept).
SETTLED_D='{"next":2,"entries":[{"decision":"1","round":"0","question":"Which marketplace layout do we ship?",
  "options":"(c) per-project clones -- each project pins its own marketplace version\n(d) a shared clone -- one clone serves every project",
  "state":"settled","source":"worker w1 [20260920T080000Z report 3.1]",
  "outcome":"(d) a shared clone; reason: the flip condition is a per-project version moving, which is untested",
  "decided_by":"the coordinator","updated":"2026-09-20T08:30Z"}]}'
verdict_for() {
    case "$2" in
        1) echo "settle|(d) a shared clone|the per-project installs held, so the flip condition didn't happen, and the record already accepts the shared clone moving" ;;
        *) echo "settle|ship|the check the worker ran supports (d), and nothing in it is a reason to hold" ;;
    esac
}
replay() { # replay <session> <template> <n>: the roadmap replay-<n>
    new_run "$1" "$2" "replay-$3" || return 1
    seed_holding "$1" "$(holding w1 '{"entry_point":"/shirabe:work-on","pull_request":""}')"
    seed_decisions "$1" "$SETTLED_D"
    arrive_evidence "$1" 1 dispatcher "check result, mixed: the shared marketplace clone moved, the installed per-project versions held"
    # Read now: entry 1 settles again, owing only the reply, and once that is
    # sent a later write may compact its evidence away.
    E1_AFTER_EVIDENCE=$(field "$1" 1 evidence)
    E1_STATE_AFTER=$(field "$1" 1 state)
    back_to_wait "$1"
    [ "$(at "$1")" = wait ] || return 0
    arrive_report "$1" w1 "Ran the check the decision named.
Please decide whether to ship."
}

replay coordinate-roadmap-replay-11-20260928T100001Z "$TPL" 11
R1=coordinate-roadmap-replay-11-20260928T100001Z
if replay_check "$R1"; then ok "replay: the verdict comes before any render, and nothing is escalated"; else
    bad "replay: the verdict comes before any render, and nothing is escalated" "$(visits "$R1" | tr '\n' ' ')"; fi
eq "replay: the evidence reopened entry 1, which settled again on (d)" 'settled|settled|(d) a shared clone' \
    "$E1_STATE_AFTER|$(field "$R1" 1 state)|$(field "$R1" 1 outcome | sed 's/; reason:.*//')"
case "$E1_AFTER_EVIDENCE" in
    *"previous outcome"*"check result, mixed"*) ok "replay: the old outcome and the mixed result are kept as evidence" ;;
    *) bad "replay: the old outcome and the mixed result are kept as evidence" "$E1_AFTER_EVIDENCE" ;;
esac
eq "replay: the worker's question is entry 2, opened with its source" "worker w1" "$(field "$R1" 2 source | sed 's/ \[.*//')"
case "$(field "$R1" 2 evidence)" in *"addressed to a person"*) ok "replay: entry 2 is noted as addressed to a person" ;;
    *) bad "replay: entry 2 is noted as addressed to a person" "$(field "$R1" 2 evidence)" ;; esac
eq "replay: entry 2 was taken up and settled" "settled" "$(field "$R1" 2 state)"
eq "replay: the messages sent are the reply, the redirect and the reply, none to a person" 'reply redirect reply' \
    "$(jq -r .kind "$T/$R1.sent" | tr '\n' ' ' | sed 's/ $//')"
eq "replay: the run ends at the report's classification" classify_report "$(at "$R1")"

# --- 2: three levels ---------------------------------------------------------------------

# W reports to a person and holds R, a coordinator, under the topic rr. R reports to W,
# whose dispatch topic is ws, and koto records W as R's dispatcher, so a pass-up from R
# goes to W. A question travels by its identity: R raises its own and passes it up to W;
# W reads it from koto's listing when R reports, and passes it up to the owner, whose
# answer koto records; each entry then settles from koto's answer.
LW=coordinate-roadmap-ws-20260928T100003Z
LR=coordinate-roadmap-rr-20260928T100004Z
new_run "$LW" "$TPL" ws || finish
new_run "$LR" "$TPL" rr ws "$LW" || finish
seed_holding "$LW" "$(holding rr '{"entry_point":"/shirabe:coordinate","pull_request":""}')"
# The session the owner answers from: koto never records an answer in the asker's.
q_session "$T/ws" owner-desk || { bad "the owner's session starts" "$(cat "$T/q.err")"; finish; }
verdict_for() {
    case "$1:$2:$(field "$1" "$2" question)" in
        *:Merge*) echo "escalate|changes-scope|the release is Friday and the migration rides it" ;;
        "$LR":*:Pin*) if field "$LR" "$2" evidence | grep -q "release moved"; then
                          owner_answers "$(ident "$LR" "$2")" "don't pin"
                          echo "settle|don't pin|the release moved, so the question is moot"
                      else echo "escalate|changes-scope|the bug fix lands next week"; fi ;;
        "$LW":*:Pin*) if field "$LW" "$2" evidence | grep -q "withdrawn:"; then
                          echo "settle|don't pin|the question was withdrawn below"
                      else echo "escalate|changes-scope|the bug fix lands next week"; fi ;;
    esac
}
ident() { field "$1" "$2" source | sed -n 's/^question \([^ ]*\) .*/\1/p'; }   # ident <session> <n>
# owner_answers <identity> <choice>: the owner answers the question in koto
# from its own session, once; a later call finds it closed and adds nothing.
# A reserved ground keeps such a question for the owner: the coordinators
# then settle their entries from koto's answer, never on their own word.
owner_answers() {
    [ "$(q_open "$T/ws" "$1")" = true ] || return 0
    q_answer "$T/ws" "$1" "$2" owner-desk || bad "levels: the owner's answer to $1 is recorded in koto" "$(cat "$T/q.err")"
}
# addressee <identity>: who koto shows the question waiting on, as <kind>:<name>.
addressee() {
    koto decisions history "$1" > "$T/addr.json" 2> "$T/addr.err" || { cat "$T/addr.err"; return 1; }
    jq -r '.addressee | "\(.kind):\(.name // .handle)"' "$T/addr.json"
}
sent_count() { echo $(( $(wc -l < "$T/$1.sent") )); }

arrive_raise "$LR" "Merge the migration before the release?" "merge now -- the format lands this week" "wait for the release -- one upgrade carries both changes"
back_to_wait "$LR"
Q1=$(ident "$LR" 1)
eq "levels: R escalates its entry to coordinator ws, held by its own question" 'escalated|coordinator ws|held' \
    "$(field "$LR" 1 state)|$(field "$LR" 1 target)|$([ -n "$Q1" ] && echo held)"
eq "levels: koto shows R's question passed up to W" "session:$LW" "$(addressee "$Q1")"
eq "levels: R's escalation is rendered naming the question by its identity" "escalation|Passed up to you in koto, by identity:|named" \
    "$(last_sent "$LR" .kind)|$(last_sent "$LR" .text | head -1)|$(last_sent "$LR" .text | grep -qF "$Q1" && echo named)"

arrive_report "$LW" rr "$(last_sent "$LR" .text)"
eq "levels: W opens R's question as its own entry, held by the same identity" "question $Q1" "$(field "$LW" 1 source | sed 's/ \[.*//')"
eq "levels: W took it up as a proposed entry" 1 "$(visits "$LW" | grep -c '^decision_take$')"
eq "levels: W carries R's options as koto holds them" "merge now|wait for the release" "$(entry "$LW" 1 | jq -r '.options | split("\n") | join("|")')"
eq "levels: W escalates it to a person on its pass-up ground" 'escalated|a person|changes-scope' \
    "$(field "$LW" 1 state)|$(field "$LW" 1 target)|$(field "$LW" 1 grounds)"
eq "levels: koto shows the question passed up again, to the owner" "person:owner" "$(addressee "$Q1")"
back_to_wait "$LW"

q_answer "$T/ws" "$Q1" "wait for the release" owner-desk || bad "levels: the owner's answer is recorded in koto" "$(cat "$T/q.err")"
W_SENT=$(sent_count "$LW")
arrive_answer "$LW" 1 1 "wait for the release"
eq "levels: the owner's answer settles W's entry from koto" 'settled|person owner|wait for the release' \
    "$(field "$LW" 1 state)|$(field "$LW" 1 decided_by)|$(field "$LW" 1 outcome | sed 's/; reason:.*//')"
# An entry held by a question owes no reply: R reads the answer in koto.
eq "levels: W sends R no reply and owes none" "$W_SENT|" "$(sent_count "$LW")|$(field "$LW" 1 owed)"
back_to_wait "$LW"
W_SENT=$(sent_count "$LW")
W_ENTRY=$(entry "$LW" 1 | jq -c 'del(.evidence, .updated)')
arrive_answer "$LW" 1 1 "wait for the release"
eq "levels: the same answer sent again leaves the entry as it is and sends nothing" "same $W_SENT" \
    "$([ "$(entry "$LW" 1 | jq -c 'del(.evidence, .updated)')" = "$W_ENTRY" ] && echo same || echo changed) $(sent_count "$LW")"
back_to_wait "$LW"

# R's entry settles from the same answer in koto, whoever relays its arrival.
eq "levels: koto shows R's question closed" false "$(q_open "$T/ws" "$Q1")"
arrive_answer "$LR" 1 1 "wait for the release"
eq "levels: R's entry settles from koto, naming the owner as the decider" 'settled|person owner' \
    "$(field "$LR" 1 state)|$(field "$LR" 1 decided_by)"
back_to_wait "$LR"

# A withdrawal from below.
arrive_raise "$LR" "Pin the plugin before the release?" "pin -- freezes a version with a known bug" "don't pin -- lets a breaking release through"
back_to_wait "$LR"
Q2=$(ident "$LR" 2)
arrive_report "$LW" rr "$(last_sent "$LR" .text)"
back_to_wait "$LW"
eq "levels: W has R's second entry escalated to a person" "escalated|question $Q2" \
    "$(field "$LW" 2 state)|$(field "$LW" 2 source | sed 's/ \[.*//')"
R_BEFORE=$(sent_count "$LR")
arrive_evidence "$LR" 2 dispatcher "the release moved a week"
back_to_wait "$LR"
eq "levels: evidence on R's sent escalation renders a withdrawal" "withdrawal|Withdrawn: decision 2 round 1." \
    "$(sed -n "$((R_BEFORE + 1))p" "$T/$LR.sent" | jq -r .kind)|$(sed -n "$((R_BEFORE + 1))p" "$T/$LR.sent" | jq -r '.text | split("\n")[0]')"
eq "levels: R settles it afterwards from the owner's answer in koto, owing nothing" 'settled||person owner' \
    "$(field "$LR" 2 state)|$(field "$LR" 2 owed)|$(field "$LR" 2 decided_by)"
W_BEFORE=$(sent_count "$LW")
# The owner's answer to Pin reaches W as an answer too: its outcome is koto's.
PEND_OUT="don't pin" PEND_REASON= PEND_FINAL=
arrive_report "$LW" rr "$(sed -n "$((R_BEFORE + 1))p" "$T/$LR.sent" | jq -r .text)"
case "$(field "$LW" 2 evidence)" in *"withdrawn: decision 2 round 1"*) ok "levels: the withdrawal is evidence on W's entry" ;;
    *) bad "levels: the withdrawal is evidence on W's entry" "$(field "$LW" 2 evidence)" ;; esac
eq "levels: W's entry settles from the owner's answer in koto and owes nothing" 'settled||person owner' \
    "$(field "$LW" 2 state)|$(field "$LW" 2 owed)|$(field "$LW" 2 decided_by)"
# The owner has answered Pin, so W has no escalation left to withdraw: it
# sends the person nothing, and nothing goes back down to R.
eq "levels: W sends nothing after R's withdrawal, the owner having answered" "$W_BEFORE" "$(sent_count "$LW")"
[ ! -e "$T/$LW.bad-table" ] && ok "levels: no read of W's section showed a person an escalation not held by a question" ||
    bad "levels: no read of W's section showed a person an escalation not held by a question"

finish
