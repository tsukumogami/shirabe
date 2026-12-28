#!/usr/bin/env bash
# wait-target_test.sh -- wait-target.sh and report-source.sh against stand-ins
# for koto (context and request store) and the record's script.
#
# Covered, for wait-target.sh select: a resolved leg picked over an older open
# one; an abandoned or missing leg counted as waiting; the oldest open leg
# when none has resolved; message-path, undispatched and malformed holdings
# skipped; a request koto can't read skipped rather than routed; `none` printed
# and written when nothing is watched (never an empty capture); a refused
# record read; an unknown flag refused. For
# leg: the leg printed and report_topic written; exit 1 with no leg. For the
# leg keys: select records a bound child's name once, and a leg with no key
# is passed over; the leg mode writes `taken` with the result, or `spent`,
# and keeps a key already marked. For report-source.sh: a leg report
# admitted, a message admitted for a message-path worker; for a leg-bound
# one, sent back while its leg is open (exit 1), progress once the leg is
# spent (exit 4), held for the owner when this host doesn't hold its request
# (exit 5) and admitted only on the owner's settled accept; refused for an
# unknown topic, and malformed inputs.
# For a waiting run (a recorded leg payload, testdata/waiting-leg/, whose
# `question` names a question koto's history reads open): select holds the
# unit as waiting on it, picks an open leg over it or none, takes and marks
# nothing, and names it under wait_target's `waiting`; the leg mode run on it
# (the gate took it between ticks) doesn't mark it taken; a history koto
# can't read holds it too. Once the history reads closed it is offered with
# disposition `answered` and the question, and the leg mode marks it taken.
# A value that isn't an identity is taken as any resolved result; of two
# questions, only the closed one is named answered. Before it waits, the unit
# is offered once with disposition `question` (the leg mode puts it in
# question_legs, never taken_legs). The hold: select offers it again while
# the record's --open-questions read (a stand-in) shows its question with no
# entry, lists such questions under `unentered` with their age, and fails on
# a read that fails. A raiser name with `.` and `_` is an identity.
#
# Each section names the hand-offs it walks: `deliver`, `execute`, `scope` or
# `work-on`. wait-target.sh and report-source.sh never read an entry point: a
# leg is a request and a leg name read off the holding, and every leg-bound
# worker's result comes back through the same select, leg and source check
# (coordinate.md's wait_leg reads the templated {{WAIT_LEG}}). So the sections
# on that return path walk all four on purpose, whichever leg names their
# fixtures use. The usage refusals and the koto-call count, which walk no
# hand-off, run only with HANDOFF_ROUTE unset. HANDOFF_ROUTE=<route> runs only
# the sections on the hand-off to that entry point; with it unset every
# section runs. scripts/check-handoff.sh sets it for its routes check.
#
# Usage: [HANDOFF_ROUTE=deliver|execute|scope|work-on] bash skills/coordinate/scripts/wait-target_test.sh
# Exit codes: 0 all pass; 1 a failure, or a HANDOFF_ROUTE this suite has no
# sections for. Needs jq. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

ROUTE=${HANDOFF_ROUTE:-}
case "$ROUTE" in
    ''|deliver|execute|scope|work-on) ;;
    *) echo "FAIL HANDOFF_ROUTE=$ROUTE: this suite's routes are deliver, execute, scope and work-on"; exit 1 ;;
esac
# section <routes> <title>: print the section's header and succeed when it
# runs under HANDOFF_ROUTE, or fail so the caller skips it. An empty <routes>
# runs only with HANDOFF_ROUTE unset.
section() {
    if [ -n "$ROUTE" ]; then
        case " $1 " in *" $ROUTE "*) ;; *) return 1 ;; esac
    fi
    echo "== $2 =="
}

HERE=$(cd "$(dirname "$0")" && pwd)
S="$HERE/wait-target.sh"
R="$HERE/report-source.sh"

command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"

T=$(mktemp -d "${TMPDIR:-/tmp}/wait-target-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */wait-target-test.*) rm -rf "$T" ;; esac'

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }

BIN="$T/bin"
mkdir -p "$BIN"
export ST="$T/state"

# A key with slashes (legs/<request>/<leg>) is a file under directories; a
# request this host's store doesn't hold is marked <request>.gone, which koto
# answers with its exit 2.
cat >"$BIN/koto" <<'EOF'
#!/usr/bin/env bash
case "$1 $2" in
    "context get") [ -f "$ST/ctx/$4" ] || exit 1; cat "$ST/ctx/$4" ;;
    "context exists") [ -f "$ST/ctx/$4" ] ;;
    "context add")
        mkdir -p "$(dirname "$ST/ctx/$4")"
        if [ "${5-}" = --from-file ]; then cat "$6" >"$ST/ctx/$4"; else cat >"$ST/ctx/$4"; fi
        echo "add $4" >>"$ST/calls.log" ;;
    "context list")
        p=""; [ "${4-}" = --prefix ] && p=$5
        (cd "$ST/ctx" && find . -type f | sed 's#^\./##') | awk -v p="$p" 'index($0, p) == 1' | jq -R . | jq -sc . ;;
    "session dir") [ -f "$ST/koto-$3.state.jsonl" ] || exit 1; echo "$ST" ;;
    "request get")
        [ -f "$ST/req/$3.gone" ] && exit 2
        [ -f "$ST/req/$3.json" ] || exit 1; cat "$ST/req/$3.json" ;;
    "decisions history")
        echo "history $3" >>"$ST/calls.log"
        [ -f "$ST/q/$3.fail" ] && { echo "koto: the store is locked" >&2; exit 1; }
        [ -f "$ST/q/$3.json" ] || { echo '{"code":"decision_not_found"}' >&2; exit 2; }
        cat "$ST/q/$3.json" ;;
    *) exit 64 ;;
esac
EOF
cat >"$T/state-holding.sh" <<'EOF'
#!/usr/bin/env bash
MODE=""; TOPIC=""
while [ $# -gt 0 ]; do
    case "$1" in
        --list) MODE=list; shift ;;
        --read) MODE=read; shift ;;
        --topic) TOPIC="$2"; shift 2 ;;
        --session) shift 2 ;;
        *) exit 64 ;;
    esac
done
[ "${RECORD_MODE:-}" = refuse ] && exit 10
case "$MODE" in
    list) cat "$ST/rows.json" ;;
    read) jq -ce --arg t "$TOPIC" '.[] | select(.worker == $t)' "$ST/rows.json" || exit 1 ;;
esac
EOF
# The stored set's reader: the Standing rows the test wrote, or none.
cat >"$T/state-stored-set.sh" <<'EOF'
#!/usr/bin/env bash
if [ -f "$ST/state.json" ]; then cat "$ST/state.json"; else echo '{"run":[],"standing":[],"work":[]}'; fi
EOF
# The record's decision script: --open-questions prints $ST/oq.json (no
# question open when there is none) and exits with $ST/oq.rc, as
# state-decision.sh does (0 all handled, 1 one unhandled, 2 a failed read).
cat >"$T/state-decision.sh" <<'EOF'
#!/usr/bin/env bash
case " $* " in *" --open-questions "*) ;; *) exit 64 ;; esac
echo "open-questions" >>"$ST/calls.log"
rc=0; [ -f "$ST/oq.rc" ] && rc=$(cat "$ST/oq.rc")
[ "$rc" = 2 ] && { echo "koto: the store is locked" >&2; exit 2; }
if [ -f "$ST/oq.json" ]; then cat "$ST/oq.json"; else echo '{"questions":[],"unhandled":[]}'; fi
exit "$rc"
EOF
chmod +x "$BIN/koto" "$T/state-holding.sh" "$T/state-stored-set.sh" "$T/state-decision.sh"
export PATH="$BIN:$PATH"
export DC_RECORD_HOLDING="$T/state-holding.sh" DC_RECORD_STATE="$T/state-stored-set.sh" DC_RECORD_DECISION="$T/state-decision.sh"

reset() {
    rm -rf "$ST"
    mkdir -p "$ST/ctx" "$ST/req"
    : >"$ST/calls.log"
    printf '%s\n' "$1" >"$ST/rows.json"
    unset RECORD_MODE
}
req() { printf '{"request_id":"%s","legs":{"%s":{"name":"%s","disposition":"%s"}}}\n' "$1" "$2" "$2" "$3" >"$ST/req/$1.json"; }
sel() { bash "$S" select --session coord "$@"; }
target() { jq -r "$1" "$ST/ctx/wait_target"; }

ROWS='[
 {"worker":"alpha","dispatch_status":"dispatched","return_path":"leg req_a:scope"},
 {"worker":"beta","dispatch_status":"dispatched","return_path":"message"},
 {"worker":"gamma","dispatch_status":"dispatched","return_path":"leg req_g:execute"},
 {"worker":"delta","dispatch_status":"dispatching","return_path":"leg req_d:scope"},
 {"worker":"eps","dispatch_status":"dispatched","return_path":"leg req_e;rm -rf:scope"}
]'

# --- select --------------------------------------------------------------------------------

if section "deliver execute scope work-on" "select"; then
reset "$ROWS"
req req_a scope open; req req_g execute resolved; req req_d scope resolved
eq  "select: a resolved leg over an older open one" req_g "$(sel)"
eq  "select: wait_target path" leg "$(target .path)"
eq  "select: wait_target topic" gamma "$(target .topic)"
eq  "select: wait_target leg" execute "$(target .leg)"
# Both captures (WAIT_REQ from select, WAIT_LEG from leg) must be characters
# koto admits in a capture.
safe() { if grep -Eq '^[A-Za-z0-9 :/_.@-]+$' <<<"$2"; then ok "$1"; else bad "$1" "$2"; fi; }
safe "capture: select's request id is capture-safe" "$(sel)"
safe "capture: leg's leg name is capture-safe" "$(bash "$S" leg --session coord)"
reset '[]'
safe "capture: none is capture-safe" "$(sel)"
reset "$ROWS"
req req_a scope open; req req_g execute resolved; req req_d scope resolved

reset "$ROWS"
req req_a scope open; req req_g execute abandoned
eq  "select: an abandoned leg counts as waiting" req_g "$(sel)"

reset "$ROWS"
req req_a scope open; req req_g execute missing-ignored
printf '{"request_id":"req_g","legs":{}}\n' >"$ST/req/req_g.json"
eq  "select: a leg missing from its request counts as waiting" req_g "$(sel)"

reset "$ROWS"
req req_a scope open; req req_g execute open
eq  "select: the oldest open leg when none resolved" req_a "$(sel)"

# A ring's leg tick doesn't open a leg that is still open; one made for a
# worker gone quiet does. wait_log <wait fields>...: the run's log, with each
# as evidence at wait, in order.
wait_log() {
    echo '{"schema_version":1}' >"$ST/koto-coord.state.jsonl"
    local f
    for f in "$@"; do
        jq -nc --argjson f "$f" '{type: "evidence_submitted", timestamp: "2026-10-01T10:00:00Z", payload: {state: "wait", fields: $f}}' >>"$ST/koto-coord.state.jsonl"
    done
}
wait_log '{"event":"leg","wake":"ring"}'
eq  "ring: only open legs, so nothing is picked" none "$(sel)"
eq  "ring: wait_target path none" none "$(target .path)"
printf '%s\n' '{"questions":[{"identity":"aaaa1111/bbbb22223333","raiser":"w","raised":"2026-10-01T09:59:00Z","age_minutes":1,"decision":null}],"unhandled":[]}' >"$ST/oq.json"
echo 1 >"$ST/oq.rc"
eq  "ring: a question raised here with no entry is still named on the way back" "none aaaa1111/bbbb22223333" \
    "$(sel) $(target '[.unentered[].identity] | join(" ")')"
rm -f "$ST/oq.json" "$ST/oq.rc"
wait_log '{"event":"leg","wake":"ring"}' '{"event":"leg"}'
eq  "ring: the leg tick that follows a ring's picks nothing either" none "$(sel)"
wait_log '{"event":"leg","wake":"ring"}' '{"event":"quiet"}' '{"event":"leg"}'
eq  "quiet: a leg tick after a quiet one opens the oldest open leg" req_a "$(sel)"
wait_log '{"event":"leg","wake":"ring"}'
echo 'not json' >>"$ST/koto-coord.state.jsonl"
eq  "ring: a log that can't be read opens the leg" req_a "$(sel 2>"$ST/err")"
case "$(cat "$ST/err")" in *"the oldest open leg is opened"*) ok "ring:   ... and says so on stderr" ;; *) bad "ring:   ... and says so on stderr" "$(cat "$ST/err")" ;; esac
wait_log '{"event":"leg","wake":"ring"}'
req req_g execute resolved
eq  "ring: a leg with a result is picked" req_g "$(sel)"
req req_g execute abandoned
eq  "ring: an abandoned leg is picked" "req_g abandoned" "$(sel) $(target .disposition)"

# delta is still dispatching; its leg has resolved, and it comes first. It
# must not be picked: only a dispatched worker is watched.
reset '[
 {"worker":"delta","dispatch_status":"dispatching","return_path":"leg req_d:scope"},
 {"worker":"alpha","dispatch_status":"dispatched","return_path":"leg req_a:scope"}
]'
req req_d scope resolved; req req_a scope open
eq  "select: skips a holding that isn't dispatched yet" req_a "$(sel)"

# A leg read once isn't read again.
reset "$ROWS"
req req_a scope open; req req_g execute resolved
eq  "taken: the resolved leg first" req_g "$(sel)"
eq  "taken: its disposition recorded" resolved "$(target .disposition)"
bash "$S" leg --session coord >/dev/null
eq  "taken: reading a resolved leg marks it taken" "req_g:execute" "$(cat "$ST/ctx/taken_legs")"
eq  "taken: the next pick skips it" req_a "$(sel)"
bash "$S" leg --session coord >/dev/null
eq  "taken: reading an open leg doesn't mark it" "req_g:execute" "$(cat "$ST/ctx/taken_legs")"
# The leg resolves after select picked it open: the next tick's leg run sees
# it resolved and marks it, so it's never read twice.
req req_a scope resolved
bash "$S" leg --session coord >/dev/null
eq  "taken: a leg that resolved after select is marked on the tick that takes it" "$(printf 'req_a:scope\nreq_g:execute')" "$(cat "$ST/ctx/taken_legs")"
eq  "taken: and isn't picked again" none "$(sel)"

reset "$ROWS"
req req_g execute open
eq  "select: a request koto can't read is skipped, not routed" req_g "$(sel 2>/dev/null)"

reset '[{"worker":"beta","dispatch_status":"dispatched","return_path":"message"}]'
eq  "select: nothing to watch prints none" none "$(sel)"
eq  "select: nothing to watch writes path none" none "$(target .path)"

reset '[]'
eq  "select: an empty record prints none" none "$(sel)"

reset "$ROWS"
export RECORD_MODE=refuse
sel >/dev/null 2>&1; eq "select: a refused record read is exit 10" 10 "$?"

# A paused holding's leg is passed over and left untaken.
PROWS='[
 {"worker":"alpha","unit":"Feature 2","dispatch_status":"dispatched","return_path":"leg req_a:scope"},
 {"worker":"gamma","unit":"Feature 3","dispatch_status":"dispatched","return_path":"leg req_g:execute"}
]'
pause_state() { # pause_state <on>: one lifted pause on <on>
    jq -nc --arg o "$1" '{run: [], work: [], standing: [{standing: "s1", kind: "pause", on: $o, until: "lifted", what: "x", owner: "the human", relayed_by: "", set: "2026-10-01T19:37Z"}]}' >"$ST/state.json"
}
reset "$PROWS"
req req_a scope open; req req_g execute resolved
pause_state "Feature 3"
eq  "select: a paused holding's resolved leg is passed over for an unpaused open one" req_a "$(sel)"
eq  "select: wait_target names the topic passed over" '["gamma"]' "$(target '.passed_over | tojson')"
eq  "select: the passed-over leg isn't taken" "" "$(cat "$ST/ctx/taken_legs" 2>/dev/null)"
pause_state all
eq  "select: under a pause on all no leg is picked" none "$(sel)"
eq  "select: and both topics are named passed over" '["alpha","gamma"]' "$(target '.passed_over | tojson')"
# The passed-over topics reach jq through a file, not an argument: Linux caps
# one argument at 131072 bytes, and nothing caps how many holdings a pause holds.
reset "$(jq -nc '[range(2000) | {worker: ("w\(.)-" + ("x" * 70)), unit: "Feature \(. + 2)", dispatch_status: "dispatched", return_path: "leg req_a:scope"}]')"
req req_a scope open
pause_state all
eq  "select: under a pause on all, 2000 holdings over 131072 bytes pick none" none "$(sel 2>"$ST/err")"
N_PASSED=$(target '.passed_over | length' 2>/dev/null)
[ "$N_PASSED" = 2000 ] && ok "select: and all 2000 are named passed over" \
    || bad "select: and all 2000 are named passed over" "got [$N_PASSED]; $(head -3 "$ST/err")"
reset "$PROWS"
req req_a scope open; req req_g execute resolved
rm -f "$ST/state.json"
eq  "select: after the resume the resolved leg is offered first" req_g "$(sel)"
fi

if section "deliver execute scope work-on" "a waiting run"; then
WL="$HERE/testdata/waiting-leg"
Q1=5b0e7a52-w/4
# qstate <identity> open|closed|fail: what koto decisions history answers.
qstate() {
    mkdir -p "$(dirname "$ST/q/$1")"
    rm -f "$ST/q/$1.json" "$ST/q/$1.fail"
    case "$2" in
        open) cp "$WL/history-open.json" "$ST/q/$1.json" ;;
        closed) cp "$WL/history-closed.json" "$ST/q/$1.json" ;;
        fail) : >"$ST/q/$1.fail" ;;
    esac
}
WROWS='[
 {"worker":"gamma","dispatch_status":"dispatched","return_path":"leg req_w:work-on"},
 {"worker":"alpha","dispatch_status":"dispatched","return_path":"leg req_a:scope"}
]'
WONLY='[{"worker":"gamma","dispatch_status":"dispatched","return_path":"leg req_w:work-on"}]'
# asked: the unit already went through for its question (question_legs).
asked() { printf 'req_w:work-on\n' >"$ST/ctx/question_legs"; }
# oq <identity> <decision|null>: koto lists <identity> open here, the record
# holding it under entry <decision>, or under none.
oq() {
    jq -nc --arg q "$1" --argjson d "$2" '{questions: [{identity: $q, raiser: "work-on-w1", raised: "2026-11-28T08:00:00Z",
        age_minutes: 12, decision: $d, state: (if $d == null then null else "open" end), handled: false}], unhandled: [$q]}' >"$ST/oq.json"
    echo 1 >"$ST/oq.rc"
}
reset "$WROWS"
cp "$WL/request.json" "$ST/req/req_w.json"; req req_a scope open; qstate "$Q1" open
eq  "question: a result waiting on an open question is offered once, over an open leg" req_w "$(sel)"
eq  "  ... with disposition question and the question" "question $Q1 0" "$(target '"\(.disposition) \(.question) \(.waiting | length)"')"
eq  "  ... nothing taken by select" "" "$(cat "$ST/ctx/taken_legs" 2>/dev/null)"
eq  "question: the leg mode on it prints its leg" work-on "$(bash "$S" leg --session coord)"
eq  "  ... joins question_legs, never taken_legs" "req_w:work-on|" "$(cat "$ST/ctx/question_legs")|$(cat "$ST/ctx/taken_legs" 2>/dev/null)"
echo yes >"$ST/ctx/leg_consumed"
sel >/dev/null
eq  "question: the gate's consumed mark adds it no second time" "req_w:work-on" "$(cat "$ST/ctx/question_legs")"
: >"$ST/calls.log"
eq  "waiting: an open leg is picked over a result waiting on an open question" req_a "$(sel)"
eq  "  ... the waiting unit named under waiting, with its question" \
    "[{\"topic\":\"gamma\",\"request\":\"req_w\",\"leg\":\"work-on\",\"question\":\"$Q1\"}]" "$(target '.waiting | tojson')"
eq  "  ... koto read the question's history" "history $Q1" "$(grep '^history' "$ST/calls.log")"
reset "$WONLY"
cp "$WL/request.json" "$ST/req/req_w.json"; qstate "$Q1" open; asked
eq  "waiting: alone, nothing is picked" none "$(sel)"
eq  "  ... wait_target path none, the unit still named waiting" "none gamma" "$(target '"\(.path) \(.waiting[0].topic)"')"
eq  "  ... nothing taken" "" "$(cat "$ST/ctx/taken_legs" 2>/dev/null)"
eq  "  ... and no key written" "" "$(grep 'add legs/' "$ST/calls.log")"
# The gate took the waiting result between two ticks: the leg mode runs on it.
printf '{"path":"leg","topic":"gamma","request":"req_w","leg":"work-on"}\n' >"$ST/ctx/wait_target"
eq  "waiting: the leg mode on a waiting result still prints its leg" work-on "$(bash "$S" leg --session coord)"
eq  "  ... and doesn't mark it taken while the question is open" "" "$(cat "$ST/ctx/taken_legs" 2>/dev/null)"
eq  "  ... so the next pick still holds it" none "$(sel)"
qstate "$Q1" fail
eq  "waiting: a history koto can't read holds the unit, never read as an answer" none "$(sel 2>"$ST/err")"
grep -q "cannot read the history of question $Q1" "$ST/err" && ok "  ... and says so" || bad "  ... and says so" "$(cat "$ST/err")"
qstate "$Q1" missing
eq  "waiting: a history koto doesn't find holds it too" none "$(sel 2>/dev/null)"
qstate "$Q1" closed
eq  "answered: once the question is closed the unit is offered again" req_w "$(sel)"
eq  "  ... with disposition answered and the question" "answered $Q1 0" "$(target '"\(.disposition) \(.question) \(.waiting | length)"')"
bash "$S" leg --session coord >/dev/null
eq  "  ... the leg mode marks it taken" "req_w:work-on" "$(cat "$ST/ctx/taken_legs")"
eq  "  ... and it isn't offered again" none "$(sel)"
reset "$WONLY"
jq -c '.legs["work-on"].result.payload.question = "q1"' "$WL/request.json" >"$ST/req/req_w.json"
eq  "waiting: a question that isn't an identity is taken as any resolved result" "req_w resolved" "$(sel 2>"$ST/err") $(target .disposition)"
grep -q "not an identity" "$ST/err" && ok "  ... and says so" || bad "  ... and says so" "$(cat "$ST/err")"
reset "$WONLY"
jq -c --arg q "$Q1 w2/5" '.legs["work-on"].result.payload.question = $q' "$WL/request.json" >"$ST/req/req_w.json"
qstate "$Q1" open; qstate w2/5 open; asked
eq  "waiting: two questions, both open, hold the unit" none "$(sel)"
eq  "  ... both named" "$Q1 w2/5" "$(target '.waiting[0].question')"
qstate w2/5 closed
eq  "answered: one of two closed offers the unit" req_w "$(sel)"
eq  "  ... naming only the closed one" "answered w2/5" "$(target '"\(.disposition) \(.question)"')"
reset "$ROWS"
req req_g execute resolved
sel >/dev/null
eq  "a result with no question carries no question field" false "$(target 'has("question")')"

# The hold: a question addressed here with no entry brings its leg back.
reset "$WONLY"
cp "$WL/request.json" "$ST/req/req_w.json"; qstate "$Q1" open; asked; oq "$Q1" null
eq  "hold: a unit whose question has no entry is offered again" "req_w question" "$(sel) $(target .disposition)"
eq  "  ... wait_target lists the question unentered, with its age" "$Q1 12" "$(target '.unentered[0] | "\(.identity) \(.age_minutes)"')"
eq  "  ... read once per select" 1 "$(grep -c '^open-questions' "$ST/calls.log")"
oq "$Q1" 4
eq  "hold: once its entry exists the unit waits again" "none 0" "$(sel) $(target '.unentered | length')"
oq w9/2 null
eq  "hold: a question on no leg is listed unentered and holds no leg" "none w9/2" "$(sel) $(target '.unentered[0].identity')"
echo 2 >"$ST/oq.rc"
sel >/dev/null 2>"$ST/err"
eq  "hold: a listing that can't be read fails select" 2 "$?"
grep -q "could not be read against the record" "$ST/err" && ok "  ... and says so" || bad "  ... and says so" "$(cat "$ST/err")"
rm -f "$ST/oq.rc" "$ST/oq.json"
reset "$ROWS"
req req_g execute resolved
eq  "hold: with no question open, unentered is empty" "req_g []" "$(sel) $(target '.unentered | tojson')"
# The one identity shape: a raiser's session id may hold `.` and `_`.
reset "$WONLY"
jq -c '.legs["work-on"].result.payload.question = "work-on_w1.a/12"' "$WL/request.json" >"$ST/req/req_w.json"
qstate work-on_w1.a/12 open; asked
eq  "identity: a raiser name with . and _ is an identity" none "$(sel 2>"$ST/err")"
eq  "  ... not refused as one" "" "$(grep 'not an identity' "$ST/err")"
fi

if section "" "usage"; then
bash "$S" select --session coord --watch-secs 5 >/dev/null 2>&1; eq "usage: an unknown flag is 64" 64 "$?"
bash "$S" nope --session coord >/dev/null 2>&1; eq "usage: an unknown mode is 64" 64 "$?"
fi

# --- leg ---------------------------------------------------------------------------------------------

if section "deliver execute scope work-on" "leg"; then
reset "$ROWS"
req req_g execute resolved
sel >/dev/null
eq  "leg: prints the leg" execute "$(bash "$S" leg --session coord)"
eq  "leg: writes report_topic" gamma "$(cat "$ST/ctx/report_topic")"
printf '{"path":"none"}\n' >"$ST/ctx/wait_target"
bash "$S" leg --session coord >/dev/null 2>&1; eq "leg: no leg is exit 1" 1 "$?"
printf '{"path":"leg","topic":"gamma","request":"req_g","leg":"bad leg"}\n' >"$ST/ctx/wait_target"
bash "$S" leg --session coord >/dev/null 2>&1; eq "leg: a malformed leg is exit 2" 2 "$?"
fi

# --- the leg keys (PRD R13) ------------------------------------------------------------------------------

if section "deliver execute scope work-on" "the leg keys"; then
key() { cat "$ST/ctx/legs/$1/$2" 2>/dev/null; }
mkkey() { mkdir -p "$ST/ctx/legs/$1"; jq -nc --arg r "$1" --arg l "$2" --arg t "$3" '{request: $r, leg: $l, topic: $t, state: "open", templates: ["scope.md"], inputs: {TOPIC: "x"}}' >"$ST/ctx/legs/$1/$2"; }
reset "$ROWS"
printf '{"request_id":"req_a","legs":{"scope":{"name":"scope","disposition":"open","bound_child":"scope-x"}}}\n' >"$ST/req/req_a.json"
req req_g execute open
mkkey req_a scope alpha; mkkey req_g execute gamma
sel >/dev/null
eq  "child: select records the bound child's name in the leg's key" scope-x "$(key req_a scope | jq -r .child)"
eq  "  ... and changes nothing else in it" open "$(key req_a scope | jq -r .state)"
eq  "  ... and a leg nobody attached to gets no child" null "$(key req_g execute | jq -r .child)"
eq  "  ... and leg_children lists the recorded leg" req_a:scope "$(cat "$ST/ctx/leg_children")"
: >"$ST/calls.log"
sel >/dev/null
eq  "child: the next select writes no key again" "" "$(grep 'add legs/' "$ST/calls.log")"
rm -rf "$ST/ctx/legs" "$ST/ctx/leg_children"
sel >/dev/null; eq "child: a leg with no key (opened before keys) is passed over without a failure" 0 "$?"
eq  "  ... and no key is made for it" "" "$(ls "$ST/ctx/legs" 2>/dev/null)"

reset "$ROWS"
printf '{"request_id":"req_g","legs":{"execute":{"name":"execute","disposition":"resolved","result_source":"promoted","result_final_state":"done","bound_child":"execute-p","result":{"status":"success","payload":{"outcome":"ready","pr":"https://github.com/acme/widgets/pull/9"}}}}}\n' >"$ST/req/req_g.json"
mkkey req_g execute gamma
sel >/dev/null
bash "$S" leg --session coord >/dev/null
eq  "taken: the leg mode marks a promoted result's key taken" taken "$(key req_g execute | jq -r .state)"
eq  "  ... with the result beside it, before take_report reads anything" \
    '{"status":"success","final_state":"done","source":"promoted","payload":{"outcome":"ready","pr":"https://github.com/acme/widgets/pull/9"}}' \
    "$(key req_g execute | jq -c .result)"
eq  "  ... and keeps the declaration" '{"TOPIC":"x"}' "$(key req_g execute | jq -c .inputs)"
reset "$ROWS"
req req_g execute abandoned
mkkey req_g execute gamma
sel >/dev/null; bash "$S" leg --session coord >/dev/null
eq  "spent: an abandoned leg's key reads spent" spent "$(key req_g execute | jq -r .state)"
reset "$ROWS"
req req_g execute abandoned
sel >/dev/null; bash "$S" leg --session coord >/dev/null
eq  "spent: a leg with no key gets one naming its worker" "gamma spent" "$(key req_g execute | jq -r '"\(.topic) \(.state)"')"
mkdir -p "$ST/ctx/legs/req_g"; jq -c '.state = "taken"' "$ST/ctx/legs/req_g/execute" >"$ST/x" && mv "$ST/x" "$ST/ctx/legs/req_g/execute"
bash "$S" leg --session coord >/dev/null
eq  "  ... and a key already marked keeps its state" taken "$(key req_g execute | jq -r .state)"
fi

# --- report-source.sh ----------------------------------------------------------------------------------

if section "deliver execute scope work-on" "report-source.sh"; then
src() { printf '%s' "$1" >"$ST/ctx/report_topic"; printf '%s' "$2" >"$ST/ctx/report_source"; bash "$R" --session coord >/dev/null 2>&1; echo $?; }
reset "$ROWS"
# req_g's execute leg, resolved with a result gamma's own session promoted, and
# the report wait_leg's edge builds from it.
printf '{"request_id":"req_g","legs":{"execute":{"name":"execute","disposition":"resolved","result_source":"promoted","result_final_state":"done","result":{"status":"success","payload":{"outcome":"ready","pr":"https://github.com/acme/widgets/pull/9"}}}}}\n' >"$ST/req/req_g.json"
LEGREPORT='leg result: status success; final state done; outcome ready; step ; reason ; pull request https://github.com/acme/widgets/pull/9; artifact ; version ; scope ; host ; record ; successor '
printf '%s' "$LEGREPORT" >"$ST/ctx/worker_report"
printf '{"path":"leg","topic":"gamma","request":"req_g","leg":"execute"}\n' >"$ST/ctx/wait_target"
eq  "source: a leg report from the recorded leg the wait read is admitted" 0 "$(src gamma leg)"
# Values rendered as koto renders them into the edge: false as `false`, and a
# payload that isn't an object as empty fields.
printf '{"request_id":"req_g","legs":{"execute":{"name":"execute","disposition":"resolved","result_source":"promoted","result_final_state":"done","result":{"status":"success","payload":{"outcome":false,"step":3}}}}}\n' >"$ST/req/req_g.json"
printf '%s' 'leg result: status success; final state done; outcome false; step 3; reason ; pull request ; artifact ; version ; scope ; host ; record ; successor ' >"$ST/ctx/worker_report"
eq  "source: false and a number render as koto renders them" 0 "$(src gamma leg)"
printf '{"request_id":"req_g","legs":{"execute":{"name":"execute","disposition":"resolved","result_source":"promoted","result_final_state":"done","result":{"status":"success","payload":"a string"}}}}\n' >"$ST/req/req_g.json"
printf '%s' 'leg result: status success; final state done; outcome ; step ; reason ; pull request ; artifact ; version ; scope ; host ; record ; successor ' >"$ST/ctx/worker_report"
eq  "source: a payload that isn't an object renders as empty fields" 0 "$(src gamma leg)"
printf '{"request_id":"req_g","legs":{"execute":{"name":"execute","disposition":"resolved","result_source":"promoted","result_final_state":"done","result":{"status":"success","payload":{"outcome":"ready","pr":"https://github.com/acme/widgets/pull/9"}}}}}\n' >"$ST/req/req_g.json"
printf '%s' "${LEGREPORT%/9}/66" >"$ST/ctx/worker_report"
eq  "source: a leg report that isn't the leg's promoted result is refused as a spent leg" 3 "$(src gamma leg)"
printf '%s' "$LEGREPORT" >"$ST/ctx/worker_report"
jq -c '.legs.execute.result_source = "explicit"' "$ST/req/req_g.json" >"$ST/req/x" && mv "$ST/req/x" "$ST/req/req_g.json"
eq  "source: a leg whose result its session didn't promote is refused as a spent leg" 3 "$(src gamma leg)"
rm -f "$ST/req/req_g.json"
eq  "source: a request koto can't read is 2" 2 "$(src gamma leg)"
printf '{"path":"leg","topic":"beta","request":"req_b","leg":"scope"}\n' >"$ST/ctx/wait_target"
eq  "source: a leg report for a message-path worker goes to the human, even when the wait names it" 3 "$(src beta leg)"
printf '{"path":"leg","topic":"gamma","request":"req_other","leg":"execute"}\n' >"$ST/ctx/wait_target"
eq  "source: a leg report whose read leg isn't the recorded one goes to the human" 3 "$(src gamma leg)"
printf '{"path":"none"}\n' >"$ST/ctx/wait_target"
eq  "source: a leg report with no leg read goes to the human" 3 "$(src gamma leg)"
eq  "source: a leg report for a topic with no holding goes to the human" 3 "$(src nobody leg)"
eq  "source: a message for a message-path worker is admitted" 0 "$(src beta message)"
jq -c 'map(if .worker == "beta" then .dispatch_status = "stranded" else . end)' "$ST/rows.json" >"$ST/rows.x" && mv "$ST/rows.x" "$ST/rows.json"
eq  "source: a message for a stranded worker is refused" 1 "$(src beta message)"
eq  "source: so is its progress" 1 "$(src beta progress)"
jq -c 'map(if .worker == "beta" then .dispatch_status = "dispatched" else . end)' "$ST/rows.json" >"$ST/rows.x" && mv "$ST/rows.x" "$ST/rows.json"
req req_g execute open
eq  "source: a message for a leg-bound worker is refused" 1 "$(src gamma message)"
# shirabe#2683: a message is never a leg-bound worker's result. Its leg open,
# it goes back to the hub (exit 1); its leg spent, it is progress (exit 4);
# its request not on this host, it waits for the owner at origin_hold
# (exit 5), and stands (exit 0) only on the owner's settled accept there.
# PRD R16 admitted it as the worker's report in every spent case.
legkey() { mkdir -p "$ST/ctx/legs/$1"; jq -nc --arg r "$1" --arg l "$2" --arg s "$3" '{request: $r, leg: $l, topic: "gamma", state: $s}' >"$ST/ctx/legs/$1/$2"; }
legkey req_g execute taken
eq  "source: exit 4, a message for a worker whose leg was taken is progress" 4 "$(src gamma message)"
legkey req_g execute unwatchable
eq  "source: exit 4, a message for a worker whose leg is unwatchable is progress" 4 "$(src gamma message)"
legkey req_g execute open
eq  "source: exit 1, a message for a worker whose leg is open here goes back to the hub" 1 "$(src gamma message)"
printf '{"request_id":"req_g","legs":{"execute":{"name":"execute","disposition":"resolved","result_source":"promoted","result":{"status":"success"}}}}\n' >"$ST/req/req_g.json"
eq  "source: exit 4, a message for a worker whose leg holds its promoted result, the key not yet marked, is progress" 4 "$(src gamma message)"
printf '{"request_id":"req_g","legs":{"execute":{"name":"execute","disposition":"resolved","result_source":"explicit","result":{"status":"failure"}}}}\n' >"$ST/req/req_g.json"
eq  "source: exit 4, so is one whose leg was spent without its result" 4 "$(src gamma message)"
printf '{"request_id":"req_g","legs":{"execute":{"name":"execute","disposition":"abandoned"}}}\n' >"$ST/req/req_g.json"
eq  "source: exit 4, so is one whose leg was abandoned" 4 "$(src gamma message)"
printf '{"request_id":"req_g","legs":{}}\n' >"$ST/req/req_g.json"
eq  "source: exit 4, so is one whose leg is gone from its request" 4 "$(src gamma message)"
req req_g execute open
: >"$ST/req/req_g.gone"
eq  "source: exit 5, a message for a worker whose request this host doesn't hold waits for the owner" 5 "$(src gamma message)"
hold() { jq -nc --arg t "$1" --arg r "$2" --arg l "$3" --arg why "$4" --arg a "$5" \
    '{topic: $t, request: $r, leg: $l, status: "not_confirmed", reason: $why, phrase: "not confirmed as the delegate'"'"'s", answer: $a}' >"$ST/ctx/origin_hold"; }
hold gamma req_g execute request_not_on_host ""
eq  "source: exit 5, still, while the hold has no answer" 5 "$(src gamma message)"
hold gamma req_g execute request_not_on_host refuse
eq  "source: exit 5, and when the owner refused" 5 "$(src gamma message)"
hold gamma req_g execute id_differs accept
eq  "source: exit 5, and when the accept was for a leg result's hold, not this one" 5 "$(src gamma message)"
hold gamma req_other execute request_not_on_host accept
eq  "source: exit 5, and when the accept named another request" 5 "$(src gamma message)"
hold beta req_g execute request_not_on_host accept
eq  "source: exit 5, and when the accept named another topic" 5 "$(src gamma message)"
hold gamma req_g execute request_not_on_host accept
eq  "source: exit 0, the owner's settled accept for this topic and leg admits it" 0 "$(src gamma message)"
rm -f "$ST/ctx/origin_hold" "$ST/req/req_g.gone" "$ST/req/req_g.json"
eq  "source: exit 2, a message for a leg-bound worker whose request can't be read" 2 "$(src gamma message)"
rm -rf "$ST/ctx/legs"
# shirabe#2683: a unit's run moved to a continuation answers the
# continuation's own leg (the continues dispatch closed the stranded leg, so
# the resumed run attaches to the new one). A result promoted to an earlier
# leg of the same unit is never read for a message: whatever that leg holds,
# a message naming a pull request doesn't stand for the continuation
# (shirabe#2094 admitted it).
UNIT='acme/widgets#41: fix the widget'
jq -c --arg u "$UNIT" '. + [{"worker":"kappa-cont","dispatch_status":"dispatched","return_path":"leg req_c:work-on","unit":$u}]' \
    "$ST/rows.json" >"$ST/rows.x" && mv "$ST/rows.x" "$ST/rows.json"
ukey() { mkdir -p "$ST/ctx/legs/$1"; jq -nc --arg r "$1" --arg l "$2" --arg t "$3" --arg s "$4" --arg u "$5" \
    '{request: $r, leg: $l, topic: $t, state: $s} + (if $u == "" then {} else {unit: $u} end)' >"$ST/ctx/legs/$1/$2"; }
promoted() { printf '{"request_id":"%s","legs":{"%s":{"name":"%s","disposition":"resolved","result_source":"promoted","result_final_state":"%s","result":{"status":"%s"}}}}\n' \
    "$1" "$2" "$2" "$3" "$4" >"$ST/req/$1.json"; }
ukey req_c work-on kappa-cont open "$UNIT"
req req_c work-on open
eq  "source: a continuation's message with no earlier leg of its unit is refused" 1 "$(src kappa-cont message)"
ukey req_k work-on kappa replaced "$UNIT"
promoted req_k work-on done success
eq  "source: a message whose unit's run promoted to the predecessor's leg, under another topic, is refused" 1 "$(src kappa-cont message)"
promoted req_k work-on done_blocked failure
eq  "source: so is one whose run promoted a failure to the predecessor's leg" 1 "$(src kappa-cont message)"
ukey req_k work-on kappa spent "$UNIT"
eq  "source: a promoted result on a spent key of the same unit is refused" 1 "$(src kappa-cont message)"
rm -rf "$ST/ctx/legs/req_k"
ukey req_o work-on omega replaced 'acme/widgets#99: another widget'
promoted req_o work-on done success
eq  "source: a promoted result on a leg of a different unit is refused" 1 "$(src kappa-cont message)"
rm -rf "$ST/ctx/legs" "$ST/req/req_c.json" "$ST/req/req_k.json" "$ST/req/req_o.json"
eq  "source: a message for an unknown topic is refused" 1 "$(src nobody message)"
eq  "source: an unknown source is 2" 2 "$(src beta email)"
eq  "source: a malformed topic is 2" 2 "$(src ../x message)"
export RECORD_MODE=refuse
eq  "source: a refused record read is 2" 2 "$(src beta message)"
unset RECORD_MODE
rm -f "$ST/ctx/report_source"
bash "$R" --session coord >/dev/null 2>&1; eq "source: no report_source is 2" 2 "$?"
fi

# --- select: the koto calls don't grow with the entries (shirabe#1315) ---------------------------------

if section "" "select: the koto calls don't grow with the entries (shirabe#1315)"; then
# select's holdings and Standing pauses come from one read of their sections,
# each got directly, and never from a listing of record/, which names every
# entry: the same select on a record with 3 entries and with 300 makes the
# same koto calls, and reads no entry. The stand-ins above replace the record
# readers, so this runs the real state-holding.sh and state-stored-set.sh
# against a session record in the shared koto stand-in (testdata/test-lib.sh),
# each count in a subshell of its own.
# koto_calls <entries>: select's request id, its koto calls, and how many of
# them get an entry or list record/, on a record holding alpha's open leg and
# gamma's resolved one under a pause on Feature 3, with <entries> entries.
koto_calls() (
    . "$HERE/testdata/test-lib.sh"
    export DC_RECORD_HOLDING="$HERE/state-holding.sh" DC_RECORD_STATE="$HERE/state-stored-set.sh" DC_RECORD_DECISION="$HERE/state-decision.sh"
    C=coordinate-roadmap-plugin-system-20260926T080000Z
    found_session "$C" "$(roadmap_vars plugin-system)"
    seed_session "$C" "$(record_json roadmap plugin-system | jq -c \
        --argjson a "$(holding alpha '{"return_path": "leg req_a:scope"}')" \
        --argjson g "$(holding gamma '{"unit": "Feature 3", "return_path": "leg req_g:execute"}')" \
        '.holdings = [$a, $g] | .standing = [{standing: "s1", kind: "pause", on: "Feature 3", until: "lifted", what: "x", owner: "the human", relayed_by: "", set: "2026-10-01T19:37Z"}]')"
    mkdir -p "$KOTO_STORE/requests"
    printf '{"request_id":"req_a","legs":{"scope":{"name":"scope","disposition":"open"}}}\n' > "$KOTO_STORE/requests/req_a.json"
    printf '{"request_id":"req_g","legs":{"execute":{"name":"execute","disposition":"resolved"}}}\n' > "$KOTO_STORE/requests/req_g.json"
    d="$KOTO_STORE/context/$C/record/entries"
    mkdir -p "$d"
    for ((i = 1; i <= $1; i++)); do
        printf '{"n":%d,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"note %d"}' "$i" "$i" > "$d/$(printf '%06d' "$i")"
    done
    : > "$KOTO_STORE/calls"
    out=$(bash "$S" select --session "$C" 2>&1)
    printf '%s %s %s %s %s' "$out" "$(wc -l < "$KOTO_STORE/calls" | tr -d ' ')" \
        "$(grep -c '^context get [^ ]* record/entries/' "$KOTO_STORE/calls")" "$(grep -c '^context list [^ ]* --prefix record/$' "$KOTO_STORE/calls")" \
        "$(sed -n "s|^context get $C record/\([a-z-]*\)\$|\1|p" "$KOTO_STORE/calls" | grep -vx meta | LC_ALL=C sort | tr '\n' ',' | sed 's/,$//')"
)
FEW=$(koto_calls 3)
MANY=$(koto_calls 300)
set -- $FEW
eq  "select: the same request and koto calls with 3 entries and with 300 (${2:-?} calls)" "$FEW" "$MANY"
eq  "  ... the paused holding's resolved leg passed over for alpha's open one" req_a "${1:-}"
eq  "  ... reading no entry and never listing record/" "0 0" "${3:-} ${4:-}"
eq  "  ... one read of the sections the three readers print, each got once" decisions,holdings,run,standing,work "${5:-}"
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
