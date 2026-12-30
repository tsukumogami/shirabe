#!/usr/bin/env bash
# question-ladder_engine_test.sh -- a question going up the coordinator ladder
# by its identity, against the real koto and the branch's shirabe: pass-up,
# the unseen owner answers, seen, settle on the owner's precedent, and a
# relayed claim recorded as the coordinator's own word.
#
# Five sessions of a two-state template: director, manager (dispatched by
# director), and w1, w2, w3 (dispatched by manager), so koto's origin gives
# each worker manager as its dispatcher and manager director. The carried
# cases open their own runs of the same template.
#
# An owner's answer comes from a recorded harness session, never a live
# prompt, as scripts/question-commands_test.sh records one: a record built
# from scripts/fixtures/question-commands/accepted.jsonl with the rendered
# question in it, in a folder of its own under .claude/projects/ in the
# account's home as the user database gives it (koto reads it there), removed
# at exit.
#
# Cases:
#   pass-up: w1's decision question passed up by manager is refused with no
#     attempt and with w1's own attempt, nothing recorded; with manager's
#     undecided attempt tied to it, it goes to director; pending at director
#     lists it once, grouped as passed up to it, and pending at manager
#     still lists it once, below, waiting on director (koto 0.48.1 keeps a
#     passed-up question listed along its raise chain; on an older koto, as
#     the entry floor job runs, manager no longer lists it)
#   unheld link: a run held by an anchor and linked by hand to a name koto
#     holds nothing for passes up, with no --to, to the anchor its holding
#     anchor was dispatched from, which answers it; --to the unheld name or
#     another session is refused. With a second link to a run koto holds, the
#     question goes to that run whichever link was written first, and with
#     two such links written after the wrong one it is refused
#   a need addressed to manager (recorded with koto decisions record) is
#     refused with an attempt and passes up to director with none
#   unseen: the owner's answer to w3's question, given in w1, is listed unseen
#     at manager; seen records one judgment, empties manager's listing while
#     director's still shows it, and leaves koto decisions show's bytes as
#     they were; a second seen adds nothing
#   precedent: w2's question with the same label, addressed to manager, has
#     the owner's answer as its precedent (koto decisions precedent --person
#     owner --chain manager --label cache); settle with that basis closes it
#     and it leaves koto decisions open --at manager
#   relayed: settle --owner-note on a question addressed to manager is
#     recorded as manager's, and precedent doesn't return it; on a question
#     waiting on person:owner it is refused and the question stays open
#   moot: w2's question raised on an attempt with an owner-reserved ground
#     waits on manager; manager's settle is refused and names the moot close;
#     settle --moot with the person's ruling closes it as a session's answer
#     whose text names no option, so no owner answer exists for its label and
#     pending at manager no longer lists it
#   carried: a run whose dispatched-by link names the cancelled run it
#     carried (the link a carry wrote before shirabe 0.67.0) raises with no
#     --to to manager, the chain's dispatcher; pending at manager lists it and
#     manager's settle closes it. A takeover through koto's fence with no link
#     of its own raises to the superseded run's dispatcher, not the owner
#     (skipped on a koto with no session chain), and a worker whose
#     dispatcher was taken over that way raises to the run that took its
#     place, while a top-level run taken over still raises to the owner (both
#     skipped the same way). A chain whose cancelled
#     dispatcher has no live one above it is refused naming --to, nothing
#     recorded; a live dispatcher is still the recipient
#   carried coordinator: a worker whose coordinator was carried (the keys
#     coordinate-open.sh writes, coord/carried-by among them) raises to the
#     run that carried it, which lists it; after a second carry to the
#     newest run, which lists it; with that run cancelled too, to its
#     dispatcher. The run that took over a worker's dispatcher lists the
#     worker's question too
#   returned: a manager's merge question waiting on director, a worker's
#     passed up to the owner and a manager's raised straight to the owner are
#     each withdrawn by their raiser with the fixed reason in
#     references/question-procedure.md. Each leaves director's and the
#     owner's listings, reads withdrawn with no answer text and gives the
#     owner no precedent; director can't withdraw one itself. The run whose
#     record holds all three settles each as withdrawn (decision-next.sh and
#     state-decision.sh, in a template cut to those states) and goes on
#   corrected: a worker's question raised on an untrue changes-scope ground,
#     and a merge question on an untrue reserved-step, are refused at settle,
#     withdrawn, raised again on an attempt with no reserved ground, and
#     answered by the manager's settle
#   claude name: a coordinator held by an anchor, whose reports-to names only
#     a Claude session: once its reports-to-unsourced gap is closed with the
#     fix the handover read prints, koto's origin names a session koto holds
#     and a pass-up with no --to is recorded at the dispatcher's anchor
#   late anchor: link-dispatcher.sh links a run to an anchor that isn't open
#     yet with one notice; once it is opened the run's pass-up goes to it
#
# Not here: a leg whose result payload names a question identity waiting
# until koto shows that question closed. wait-target_test.sh proves its
# disposition from fixtures (testdata/waiting-leg/); a leg through real koto
# needs a whole coordinate run, which this suite doesn't open.
#
# Usage: bash skills/coordinate/scripts/question-ladder_engine_test.sh
#   koto 0.65.0 or later and jq on PATH; shirabe from SHIRABE_BIN, else the
#   tree's target/release/shirabe, else PATH, and it must have `question
#   pass-up`. skips itself (exit 87) without koto, which run-tests.sh --engine turns
#   into a failure; fails without such a shirabe.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

# The suite stands in for an attended harness session: a run mode inherited
# from the session running it would refuse every answer before koto checks it.
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
FIXTURE="$REPO/scripts/fixtures/question-commands/accepted.jsonl"

PASS=0
FAIL=0
pass() { printf 'PASS: %s\n' "$*"; PASS=$((PASS + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL=$((FAIL + 1)); }
finish() {
    echo
    echo "question-ladder_engine_test.sh: $PASS passed, $FAIL failed"
    [ "$FAIL" -eq 0 ]
    exit $?
}

command -v koto > /dev/null 2>&1 || suite_skip "koto not on PATH -- the engine cases did not run"
command -v jq > /dev/null 2>&1 || { fail "jq is not on PATH"; finish; }

SHIRABE=""
if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then SHIRABE=$SHIRABE_BIN
elif [ -x "$REPO/target/release/shirabe" ]; then SHIRABE="$REPO/target/release/shirabe"
else SHIRABE=$(command -v shirabe); fi
T=$(mktemp -d "${TMPDIR:-/tmp}/question-ladder-test.XXXXXX") || { fail "mktemp failed"; finish; }
ACCOUNT_HOME=$(eval echo "~$(id -un)")
RECORDS=""
cleanup() {
    [ -n "${T:-}" ] && rm -rf "$T"
    [ -n "$RECORDS" ] && rm -rf "$RECORDS"
    return 0
}
ktg_on_exit cleanup

if [ -z "$SHIRABE" ] || ! "$SHIRABE" question pass-up --help > /dev/null 2> "$T/probe.err"; then
    fail "no shirabe with \`question pass-up\` (SHIRABE_BIN, target/release/shirabe or PATH); build the branch's (cargo build --release): $(head -n 2 "$T/probe.err")"
    finish
fi

# koto's store under the scratch tree; the harness records stay where koto
# reads them, in the account's home.
export HOME="$T/home"
mkdir -p "$HOME" "$T/ws" || { fail "cannot make the scratch tree"; finish; }
cd "$T/ws" || { fail "cd $T/ws"; finish; }

cat > "$T/two.md" <<'EOF'
---
name: two
version: "1.0"
initial_state: work
states:
  work:
    accepts:
      done:
        type: enum
        values: [yes]
        required: true
    transitions:
      - target: end
        when:
          done: yes
  end:
    terminal: true
---

## work

Do the work.

## end

Done.
EOF
start() { # start <session> [koto init flags...]
    local s=$1
    shift
    koto init "$s" --template "$T/two.md" "$@" > /dev/null 2> "$T/init.err" || { fail "koto init $s: $(cat "$T/init.err")"; finish; }
}
start director
start manager --dispatched-by director
for w in w1 w2 w3; do start "$w" --dispatched-by manager; done

# --- helpers -----------------------------------------------------------------

# content <file> <label> <question>
content() {
    jq -n --arg label "$2" --arg q "$3" '{
        context: "The build cache is lost on every runner restart, so each run fills it again.",
        problem: "Two stores fit, and they differ in what an operator has to run.",
        question: $q,
        options: [
            {label: "SQLite", reason: "One file beside the runner, no server to run.", next: "I move the cache to a file today."},
            {label: "Postgres", reason: "Shared across runners, but a server to keep up.", next: "I set up the server and move the cache to it."}
        ],
        ground: "Picking a server changes what the team operates.",
        waiting: [],
        label: $label
    }' > "$1"
}
# attempt <session> -> an undecided attempt's id, recorded with koto
attempt() {
    koto decisions record "$1" --kind judgment --outcome settled \
        --subject what="which store" --subject result=undecided --by session > "$T/att.json" 2> "$T/att.err" || return 1
    jq -r '.id // empty' "$T/att.json"
}
# raise <session> <label> <question> [more args...]: QID the identity, QN its
# decision id; RC the exit, output in $T/raise.out
raise() {
    local s=$1 l=$2 q=$3 a
    shift 3
    QID= QN=
    content "$T/c.json" "$l" "$q"
    a=$(attempt "$s") || { fail "an attempt in $s: $(cat "$T/att.err")"; return 1; }
    "$SHIRABE" question raise --in "$s" --content "$T/c.json" --attempt "$a" "$@" > "$T/raise.out" 2> "$T/raise.err"
    RC=$?
    [ "$RC" -eq 0 ] || { fail "raise in $s exited $RC: $(cat "$T/raise.out" "$T/raise.err")"; return 1; }
    QID=$(jq -r '.identity' "$T/raise.out")
    QN=$(jq -r '.id' "$T/raise.out")
}
# run <name> <args...>: shirabe, output in $T/<name>.out, exit in RC
run() {
    local n=$1
    shift
    "$SHIRABE" "$@" > "$T/$n.out" 2> "$T/$n.err"
    RC=$?
}
# history <identity>: koto's history of it in $T/history.json
history() { koto decisions history "$1" > "$T/history.json" 2> "$T/history.err" || { fail "koto decisions history $1: $(cat "$T/history.err")"; return 1; }; }
addressee() { history "$1" && jq -r '.addressee | "\(.kind):\(.name // .handle)"' "$T/history.json"; }
pending() { # pending <session>: shirabe question pending --in <session> into $T/pending-<session>.json
    "$SHIRABE" question pending --in "$1" > "$T/pending-$1.json" 2> "$T/pending.err" \
        || { fail "pending --in $1: $(cat "$T/pending.err")"; return 1; }
}

harness_id() {
    od -An -N16 -tx1 /dev/urandom | tr -d ' \n' \
        | sed 's/^\(........\)\(....\)\(....\)\(....\)\(............\)$/\1-\2-\3-\4-\5/'
}
# answer <identity> <label picked> <session>: the owner's answer from a
# recorded harness session, given in <session>; output in $T/answer.out
answer() {
    local h now
    if [ -z "$RECORDS" ]; then
        mkdir -p "$ACCOUNT_HOME/.claude/projects" || { fail "cannot make $ACCOUNT_HOME/.claude/projects"; return 1; }
        RECORDS=$(mktemp -d "$ACCOUNT_HOME/.claude/projects/shirabe-question-ladder-test.XXXXXX") \
            || { RECORDS=; fail "mktemp under the account's .claude/projects failed"; return 1; }
    fi
    "$SHIRABE" question render "$1" > "$T/render.out" 2> "$T/render.err" || { fail "render $1: $(cat "$T/render.err")"; return 1; }
    # The call must come no earlier than the question was raised.
    sleep 1
    h=$(harness_id)
    now=$(date -u +%Y-%m-%dT%H:%M:%S.000Z)
    jq -c --slurpfile r "$T/render.out" --arg h "$h" --arg pick "$2" --arg now "$now" '
        ($r[0].prompts[0].questions) as $qs
        | if .type == "assistant" then
              .message.content[0].input.questions = $qs
              | .wireToolInputs["toolu_ZQXMARKERcall000000000001"].questions = $qs
          else
              .toolUseResult.questions = $qs
              | .toolUseResult.answers = {($qs[0].question): $pick}
          end
        | .timestamp = $now | .session_id = $h | .sessionId = $h' "$FIXTURE" > "$RECORDS/$h.jsonl" \
        || { fail "cannot write the harness record"; return 1; }
    CLAUDE_CODE_SESSION_ID="$h" "$SHIRABE" question answer "$1" --in "$3" > "$T/answer.out" 2> "$T/answer.err"
    RC=$?
    [ "$RC" -eq 0 ] || { fail "answer $1 in $3 exited $RC: $(cat "$T/answer.out" "$T/answer.err")"; return 1; }
}

# --- pass-up -----------------------------------------------------------------

raise w1 store "Which store should the build cache use?" || finish
Q1=$QID Q1N=$QN
[ "$(addressee "$Q1")" = session:manager ] && pass "w1's question waits on manager, its dispatcher" \
    || fail "w1's question waits on $(addressee "$Q1")"

run passup question pass-up "$Q1" --in manager --ground changes-scope
history "$Q1"
if [ "$RC" -eq 1 ] && [ "$(jq '[(.entries // [])[] | select(.entry == "pass-up")] | length' "$T/history.json")" = 0 ] \
    && [ "$(addressee "$Q1")" = session:manager ]; then
    pass "a pass-up with no attempt is refused (exit 1) and koto records nothing"
else
    fail "pass-up with no attempt exited $RC: $(cat "$T/passup.out" "$T/passup.err")"
fi

# The raiser's own attempt is not the passing session's.
koto decisions attempts --in=w1 --question "$Q1" > "$T/w1att.json" 2> "$T/att.err" || fail "koto decisions attempts --in=w1: $(cat "$T/att.err")"
W1ATT=$(jq -r '.attempts[0].id // empty' "$T/w1att.json")
run passup question pass-up "$Q1" --in manager --ground changes-scope --attempt "w1:$W1ATT"
if [ -n "$W1ATT" ] && [ "$RC" -eq 1 ] && [ "$(addressee "$Q1")" = session:manager ]; then
    pass "a pass-up resting on the raiser's attempt is refused (exit 1), the question where it was"
else
    fail "pass-up with w1's attempt exited $RC: $(cat "$T/passup.out" "$T/passup.err")"
fi

run attempt question attempt --in manager --what "which store the build cache uses" --result undecided --basis "w1:$Q1N"
MA=$(jq -r '.id // empty' "$T/attempt.out")
[ "$RC" -eq 0 ] && [ -n "$MA" ] || { fail "manager's attempt exited $RC: $(cat "$T/attempt.out" "$T/attempt.err")"; finish; }
run passup question pass-up "$Q1" --in manager --ground changes-scope --attempt "$MA"
if [ "$RC" -eq 0 ] && [ "$(jq -r '.to' "$T/passup.out")" = session:director ] && [ "$(addressee "$Q1")" = session:director ]; then
    pass "with manager's own undecided attempt the question passes up to director, keeping its identity"
else
    fail "pass-up with manager's attempt exited $RC: $(cat "$T/passup.out" "$T/passup.err")"
fi

pending director && N=$(jq --arg q "$Q1" '[.questions[], .held[] | select(.identity == $q)] | length' "$T/pending-director.json")
pending director && N=$(jq --arg q "$Q1" '[.questions[], .held[] | select(.identity == $q)] | length' "$T/pending-director.json")
[ "${N:-}" = 1 ] && pass "pending at director lists the question once" || fail "pending at director lists it ${N:-?} times"
G=$(jq -r --arg q "$Q1" '[.groups[] | select(.items | index($q) != null) | .name] | first // "none"' "$T/pending-director.json")
[ "${G:-}" = passed_up ] && pass "pending at director groups it as passed up to director" || fail "pending at director: group ${G:-?}"
# Since koto 0.48.1 the combined read keeps a question passed up past the
# position's tree listed at every session along its raise chain, with
# waiting_on naming where it waits now. Manager passed it up, so it still
# lists w1's question, grouped below it, waiting on director. Before 0.48.1
# (the entry floor job runs 0.48.0) manager no longer listed it, since
# director is above manager's tree.
KV=$(koto version 2>/dev/null | head -n 1 | sed -n 's/^koto v\{0,1\}\([0-9][0-9]*\)\.\([0-9][0-9]*\)\.\([0-9][0-9]*\).*$/\1 \2 \3/p')
CHAIN=1
if [ -n "$KV" ]; then
    read -r KMA KMI KPA <<< "$KV"
    [ "$((10#$KMA * 1000000 + 10#$KMI * 1000 + 10#$KPA))" -lt 48001 ] && CHAIN=0
else
    fail "koto's version could not be read: $(koto version 2>&1 | head -n 1)"
fi
pending manager && N=$(jq --arg q "$Q1" '[.questions[], .held[] | select(.identity == $q)] | length' "$T/pending-manager.json")
if [ "$CHAIN" = 0 ]; then
    [ "${N:-}" = 0 ] && pass "pending at manager no longer lists it before koto 0.48.1, since it waits on director, above manager's tree" || fail "pending at manager lists it ${N:-?} times"
else
    [ "${N:-}" = 1 ] && pass "pending at manager still lists it once, along its raise chain" || fail "pending at manager lists it ${N:-?} times"
    W=$(jq -r --arg q "$Q1" '[.questions[] | select(.identity == $q) | "\(.waiting_on) \(.passed_up)"] | first // "none"' "$T/pending-manager.json")
    [ "$W" = "session:director true" ] && pass "  ... waiting on director, passed up" || fail "pending at manager: waiting_on and passed_up [$W]"
    G=$(jq -r --arg q "$Q1" '[.groups[] | select(.items | index($q) != null) | .name] | first // "none"' "$T/pending-manager.json")
    [ "${G:-}" = below ] && pass "  ... grouped below manager" || fail "pending at manager: group ${G:-?}"
fi
# --- a need ------------------------------------------------------------------

koto decisions record w2 --kind escalate --outcome escalated --subject question=q --subject "text=A deploy token for the staging cluster" \
    --subject recipient=session:manager --subject label=staging-token --subject need=credential --by session > "$T/need.json" 2> "$T/need.err" \
    || { fail "koto records w2's need: $(cat "$T/need.err")"; finish; }
# Its identity: the raiser's session id, then the decision id.
NEED="$(jq -r '.decision.session.id // empty' "$T/need.json")/$(jq -r '.id // empty' "$T/need.json")"
case "$NEED" in /*|*/) fail "koto printed no identity for w2's need: $(cat "$T/need.json")"; finish ;; esac
run passup question pass-up "$NEED" --in manager --ground outward-facing --attempt "$MA"
if [ "$RC" -eq 1 ] && [ "$(addressee "$NEED")" = session:manager ]; then
    pass "a need passed up with an attempt is refused (exit 1)"
else
    fail "a need's pass-up with an attempt exited $RC: $(cat "$T/passup.out" "$T/passup.err")"
fi
run passup question pass-up "$NEED" --in manager --ground outward-facing
if [ "$RC" -eq 0 ] && [ "$(jq -r '.attempt' "$T/passup.out")" = null ] && [ "$(addressee "$NEED")" = session:director ]; then
    pass "a need passes up to director with no attempt"
else
    fail "a need's pass-up exited $RC: $(cat "$T/passup.out" "$T/passup.err")"
fi

# --- unseen and seen ---------------------------------------------------------

raise w3 cache "Which store should the shared cache use?" --to person:owner || finish
Q3=$QID
answer "$Q3" SQLite w1 || finish
ANS="$(jq -r '.session' "$T/answer.out"):$(jq -r '.id' "$T/answer.out")"
ANS_ID=${ANS#*:}
pending manager
if jq -e --arg a "$ANS" --arg q "$Q3" 'any(.unseen[]; .answer == $a and .identity == $q)' "$T/pending-manager.json" > /dev/null; then
    pass "the owner's answer given in w1 is listed unseen at manager"
else
    fail "manager's unseen: $(jq -c .unseen "$T/pending-manager.json")"
fi
koto decisions show w1 "$ANS_ID" > "$T/show-before.json" 2> "$T/show.err" || fail "koto decisions show w1 $ANS_ID: $(cat "$T/show.err")"
koto decisions list manager --format v1 > "$T/list-before.json" 2> "$T/list.err" || fail "koto decisions list manager: $(cat "$T/list.err")"
run seen question seen "$ANS" --in manager
koto decisions list manager --format v1 > "$T/list-after.json" 2> "$T/list.err" || fail "koto decisions list manager: $(cat "$T/list.err")"
ADDED=$(( $(jq '.decisions | length' "$T/list-after.json") - $(jq '.decisions | length' "$T/list-before.json") ))
if [ "$RC" -eq 0 ] && [ "$(jq -r '.recorded' "$T/seen.out")" = true ] && [ "$(jq -r '.id' "$T/seen.out")" != null ] && [ "$ADDED" = 1 ]; then
    pass "seen records one judgment in manager"
else
    fail "seen exited $RC, $ADDED decisions added: $(cat "$T/seen.out" "$T/seen.err")"
fi
pending manager && pending director
if jq -e --arg a "$ANS" 'any(.unseen[]; .answer == $a) | not' "$T/pending-manager.json" > /dev/null \
    && jq -e --arg a "$ANS" 'any(.unseen[]; .answer == $a)' "$T/pending-director.json" > /dev/null; then
    pass "the answer leaves manager's unseen listing and stays in director's"
else
    fail "unseen at manager $(jq -c .unseen "$T/pending-manager.json"), at director $(jq -c .unseen "$T/pending-director.json")"
fi
koto decisions show w1 "$ANS_ID" > "$T/show-after.json" 2> "$T/show.err" || fail "koto decisions show w1 $ANS_ID: $(cat "$T/show.err")"
cmp -s "$T/show-before.json" "$T/show-after.json" && pass "koto decisions show prints the answer's bytes unchanged" \
    || fail "the answer changed: $(diff "$T/show-before.json" "$T/show-after.json" | head -5)"
cp "$T/list-after.json" "$T/list-before.json"
run seen question seen "$ANS" --in manager
koto decisions list manager --format v1 > "$T/list-after.json" 2> "$T/list.err" || fail "koto decisions list manager: $(cat "$T/list.err")"
if [ "$RC" -eq 0 ] && [ "$(jq -r '.id' "$T/seen.out")" = null ] && [ "$(jq -r '.recorded' "$T/seen.out")" = false ] \
    && cmp -s "$T/list-before.json" "$T/list-after.json"; then
    pass "a second seen adds nothing and exits 0"
else
    fail "second seen exited $RC: $(cat "$T/seen.out" "$T/seen.err")"
fi

# --- precedent and settle ----------------------------------------------------

raise w2 cache "Which store should the build cache use, now for w2?" || finish
Q2=$QID
koto decisions precedent --person owner --chain manager --label cache > "$T/precedent.json" 2> "$T/precedent.err" \
    || fail "koto decisions precedent: $(cat "$T/precedent.err")"
if jq -e --arg id "$ANS_ID" 'any(.answers[]; .id == $id and .session == "w1" and .text == "SQLite")' "$T/precedent.json" > /dev/null; then
    pass "precedent at manager for label cache prints the owner's answer"
else
    fail "precedent: $(cat "$T/precedent.json")"
fi
run settle question settle "$Q2" --in manager --chosen SQLite --reason "the owner chose SQLite for the cache" --basis "$ANS"
koto decisions open --at manager > "$T/open.json" 2> "$T/open.err" || fail "koto decisions open --at manager: $(cat "$T/open.err")"
if [ "$RC" -eq 0 ] && jq -e --arg q "$Q2" 'any(.questions[]; .identity == $q) | not' "$T/open.json" > /dev/null; then
    pass "settle on the owner's answer closes w2's question, which leaves manager's open list"
else
    fail "settle exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi

# --- a relayed claim ---------------------------------------------------------

raise w2 runner "Which runner image should the deploy use?" || finish
QR=$QID
run settle question settle "$QR" --in manager --chosen SQLite --reason "relayed in chat" --owner-note "the owner said so in chat"
koto decisions precedent --person owner --chain manager --label runner > "$T/precedent.json" 2> "$T/precedent.err" \
    || fail "koto decisions precedent: $(cat "$T/precedent.err")"
if [ "$RC" -eq 0 ] && [ "$(jq '.answers | length' "$T/precedent.json")" = 0 ]; then
    pass "settle --owner-note is manager's own word: precedent doesn't return it"
else
    fail "settle --owner-note exited $RC, precedent $(cat "$T/precedent.json"): $(cat "$T/settle.out" "$T/settle.err")"
fi

raise w3 deploy "Which deploy window should the release use?" --to person:owner || finish
QO=$QID
run settle question settle "$QO" --in manager --chosen "Friday" --reason "relayed in chat" --owner-note "the owner said Friday"
history "$QO"
if [ "$RC" -eq 1 ] && [ "$(jq -r '.open' "$T/history.json")" = true ]; then
    pass "settle --owner-note on a question waiting on person:owner is refused (exit 1), the question still open"
else
    fail "settle --owner-note to the owner's question exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi

# --- a moot close past an owner-reserved ground -------------------------------

content "$T/c.json" scheduler "Which scheduler should the nightly jobs use?"
run gattempt question attempt --in w2 --what "which scheduler" --result undecided --ground changes-scope
GA=$(jq -r '.id // empty' "$T/gattempt.out")
[ "$RC" -eq 0 ] && [ -n "$GA" ] || { fail "w2's attempt with a ground exited $RC: $(cat "$T/gattempt.out" "$T/gattempt.err")"; finish; }
run graise question raise --in w2 --content "$T/c.json" --attempt "$GA"
QG=$(jq -r '.identity // empty' "$T/graise.out")
[ "$RC" -eq 0 ] && [ -n "$QG" ] || { fail "raise in w2 exited $RC: $(cat "$T/graise.out" "$T/graise.err")"; finish; }
[ "$(addressee "$QG")" = session:manager ] || fail "w2's grounded question waits on $(addressee "$QG")"

run settle question settle "$QG" --in manager --chosen "cron" --reason "the owner said it is moot"
if [ "$RC" -eq 1 ] && [ "$(jq -r '.error.field' "$T/settle.out")" = ground ] \
    && jq -e --arg q "$QG" '.error.moot_command | startswith("shirabe question settle \($q) --in manager --moot")' "$T/settle.out" > /dev/null; then
    pass "a settle of the grounded question is refused (exit 1) and the refusal names the moot close"
else
    fail "settle of the grounded question exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
fi

run moot question settle "$QG" --in manager --moot --owner-note "the owner said the nightly jobs are being retired, so this is moot" --reason "the owner ruled it moot"
history "$QG"
koto decisions open --at manager > "$T/open.json" 2> "$T/open.err" || fail "koto decisions open --at manager: $(cat "$T/open.err")"
if [ "$RC" -eq 0 ] && [ "$(jq -r '.moot' "$T/moot.out")" = true ] && [ "$(jq -r '.open' "$T/history.json")" = false ] \
    && jq -e --arg q "$QG" 'any(.questions[]; .identity == $q) | not' "$T/open.json" > /dev/null; then
    pass "settle --moot by manager closes the grounded question, which leaves manager's open list"
else
    fail "settle --moot exited $RC: $(cat "$T/moot.out" "$T/moot.err"); history open $(jq -r '.open' "$T/history.json")"
fi
ANSWER_ID=$(jq -r '.id // empty' "$T/moot.out")
koto decisions show manager "$ANSWER_ID" > "$T/moot-show.json" 2> "$T/show.err" || fail "koto decisions show manager $ANSWER_ID: $(cat "$T/show.err")"
if jq -e '.decision.decider.kind == "session" and (.decision.subject.text | startswith("moot: no option chosen (relayed, not the owner'"'"'s answer: "))' "$T/moot-show.json" > /dev/null; then
    pass "the moot close is recorded by a session decider, its text naming no option and the ruling as relayed"
else
    fail "the moot close as koto shows it: $(jq -c '.decision | {decider, subject}' "$T/moot-show.json")"
fi
koto decisions precedent --person owner --chain manager --label scheduler > "$T/precedent.json" 2> "$T/precedent.err" \
    || fail "koto decisions precedent: $(cat "$T/precedent.err")"
pending manager
if [ "$(jq '.answers | length' "$T/precedent.json")" = 0 ] \
    && jq -e --arg q "$QG" '[.questions[], .held[] | select(.identity == $q)] | length == 0' "$T/pending-manager.json" > /dev/null; then
    pass "no owner answer is recorded for the label, and pending at manager no longer lists the question"
else
    fail "precedent $(cat "$T/precedent.json"), pending $(jq -c '.questions' "$T/pending-manager.json")"
fi

# --- a carried run's default recipient (shirabe#2644) -------------------------

# A carry written before the coordinate opener kept routes apart linked the
# new run to the run it carried as its dispatcher; the run it carried was
# then cancelled. Raised with no --to, the question goes to the session that
# dispatched the chain, which lists it and settles it.
start coordinate-carry-20261207T130024Z --dispatched-by manager
start coordinate-carry-20261207T172505Z --dispatched-by coordinate-carry-20261207T130024Z
koto cancel coordinate-carry-20261207T130024Z > /dev/null 2> "$T/cancel.err" || fail "koto cancel: $(cat "$T/cancel.err")"
raise coordinate-carry-20261207T172505Z merge "Should the pull request merge now?" || finish
QC=$QID
A=$(addressee "$QC")
[ "$A" = session:manager ] && pass "a carry linked to its cancelled predecessor raises to manager, the chain's dispatcher" \
    || fail "the carried run's question waits on $A, not session:manager"
pending manager && N=$(jq --arg q "$QC" '[.questions[] | select(.identity == $q)] | length' "$T/pending-manager.json")
[ "${N:-}" = 1 ] && pass "  ... pending at manager lists it" || fail "  ... pending at manager lists it ${N:-?} times"
run settle question settle "$QC" --in manager --chosen SQLite --reason "the checks are green"
history "$QC"
if [ "$RC" -eq 0 ] && [ "$(jq -r '.open' "$T/history.json")" = false ]; then
    pass "  ... and manager's answer settles it"
else
    fail "  ... manager's settle exited $RC: $(cat "$T/settle.out" "$T/settle.err"); open $(jq -r '.open' "$T/history.json")"
fi

# A takeover through koto's fence (init --continues --supersede) that holds
# no link of its own takes the place of the run it superseded: the question
# goes to that run's dispatcher, not to the owner. Needs `koto session chain`.
if koto session chain --help > /dev/null 2>&1; then
    start coordinate-fence-20261207T130024Z --dispatched-by manager
    FS=$(koto status coordinate-fence-20261207T130024Z 2> /dev/null | jq -r '.current_state')
    start coordinate-fence-20261207T172505Z --continues coordinate-fence-20261207T130024Z --supersede --expect-state "$FS"
    raise coordinate-fence-20261207T172505Z merge "Should the pull request merge now?" || finish
    A=$(addressee "$QID")
    [ "$A" = session:manager ] && pass "a takeover with no link of its own raises to the superseded run's dispatcher" \
        || fail "the takeover's question waits on $A, not session:manager"
else
    echo "SKIP: this koto has no session chain; the takeover case did not run"
fi

# A worker whose dispatcher was taken over through koto's fence raises to the
# run that took its place, not to the fenced dispatcher or the one above it.
if koto session chain --help > /dev/null 2>&1; then
    start boss --dispatched-by director
    start crew --dispatched-by boss
    BS=$(koto status boss 2> /dev/null | jq -r '.current_state')
    start boss2 --continues boss --supersede --expect-state "$BS"
    raise crew merge "Should the pull request merge now?" || finish
    A=$(addressee "$QID")
    [ "$A" = session:boss2 ] && pass "a worker whose dispatcher was taken over raises to the run that took its place" \
        || fail "crew's question waits on $A, not session:boss2"
    QB=$QID
    pending boss2 && N=$(jq --arg q "$QB" '[.questions[] | select(.identity == $q)] | length' "$T/pending-boss2.json")
    [ "${N:-}" = 1 ] && pass "  ... which lists it" || fail "  ... pending at boss2 lists it ${N:-?} times"
else
    echo "SKIP: this koto has no session chain; the taken-over dispatcher case did not run"
fi

# A coordinator nothing dispatched, taken over through koto's fence, still
# raises to the owner: its chain never had a dispatcher.
if koto session chain --help > /dev/null 2>&1; then
    start chief
    CS=$(koto status chief 2> /dev/null | jq -r '.current_state')
    start chief2 --continues chief --supersede --expect-state "$CS"
    raise chief2 merge "Should the pull request merge now?" || finish
    A=$(addressee "$QID")
    [ "$A" = person:owner ] && pass "a top-level run taken over still raises to the owner" \
        || fail "chief2's question waits on $A, not person:owner"
else
    echo "SKIP: this koto has no session chain; the top-level takeover case did not run"
fi

# A worker whose coordinator was carried (shirabe#2803): the keys
# coordinate-open.sh writes on a carry, by hand. The new run routes to
# director, joins the run it carried through chain/parent and
# coord/predecessor, the carried run names it in coord/carried-by, and the
# carried run is cancelled. The worker's origin still names the carried run;
# its question goes to the run that carried it, which lists it.
carry() { # carry <from> <to>: <to> carries <from>, as the opener writes it
    start "$2" --dispatched-by director
    printf '%s' "$1" | koto context add "$2" chain/parent > /dev/null
    printf '%s' "$1" | koto context add "$2" coord/predecessor > /dev/null
    printf '%s' "$2" | koto context add "$1" coord/carried-by > /dev/null
    koto cancel "$1" > /dev/null 2> "$T/cancel.err" || fail "koto cancel $1: $(cat "$T/cancel.err")"
}
start lead --dispatched-by director
start hand --dispatched-by lead
carry lead lead2
raise hand merge "Should the pull request merge now?" || finish
QK=$QID
A=$(addressee "$QK")
[ "$A" = session:lead2 ] && pass "a worker whose coordinator was carried raises to the run that carried it" \
    || fail "hand's question waits on $A, not session:lead2"
pending lead2 && N=$(jq --arg q "$QK" '[.questions[] | select(.identity == $q)] | length' "$T/pending-lead2.json")
[ "${N:-}" = 1 ] && pass "  ... pending at the run that carried it lists it" || fail "  ... pending at lead2 lists it ${N:-?} times"
# Carried again: the question from a worker of the first run goes to the
# newest run.
carry lead2 lead3
raise hand merge "Should the pull request merge now?" || finish
A=$(addressee "$QID")
[ "$A" = session:lead3 ] && pass "  ... and after a second carry, to the newest run" \
    || fail "after a second carry, hand's question waits on $A, not session:lead3"
pending lead3 && N=$(jq --arg q "$QID" '[.questions[] | select(.identity == $q)] | length' "$T/pending-lead3.json")
[ "${N:-}" = 1 ] && pass "  ... which lists it" || fail "  ... pending at lead3 lists it ${N:-?} times"
# The newest run cancelled with nothing further: on to its dispatcher.
koto cancel lead3 > /dev/null 2>&1
raise hand merge "Should the pull request merge now?" || finish
A=$(addressee "$QID")
[ "$A" = session:director ] && pass "  ... and with the last carrier cancelled, to its dispatcher" \
    || fail "with lead3 cancelled, hand's question waits on $A, not session:director"

# A chain whose dispatcher is cancelled and that has no live dispatcher above
# it is refused, nothing recorded, naming --to.
start coordinate-orphan-20261207T130024Z
start coordinate-orphan-20261207T172505Z --dispatched-by coordinate-orphan-20261207T130024Z
koto cancel coordinate-orphan-20261207T130024Z > /dev/null 2>&1
content "$T/c.json" merge "Should the pull request merge now?"
OA=$(attempt coordinate-orphan-20261207T172505Z) || fail "an attempt in the orphan run: $(cat "$T/att.err")"
koto decisions list coordinate-orphan-20261207T172505Z --format v1 > "$T/orphan-before.json" 2> /dev/null
run oraise question raise --in coordinate-orphan-20261207T172505Z --content "$T/c.json" --attempt "$OA"
koto decisions list coordinate-orphan-20261207T172505Z --format v1 > "$T/orphan-after.json" 2> /dev/null
if [ "$RC" -eq 1 ] && [ "$(jq -r '.error.field' "$T/oraise.out")" = to ] \
    && jq -e '.error.message | contains("--to") and contains("nothing was recorded")' "$T/oraise.out" > /dev/null \
    && [ "$(jq '.decisions | length' "$T/orphan-after.json")" = "$(jq '.decisions | length' "$T/orphan-before.json")" ]; then
    pass "a chain with no live dispatcher is refused (exit 1) naming --to, nothing recorded"
else
    fail "the orphan raise exited $RC: $(cat "$T/oraise.out" "$T/oraise.err")"
fi

# --- a run linked by hand to a name koto holds nothing for -------------------

# anchor <harness id> [<dispatching anchor>] -> its name
anchor() {
    KOTO_DISPATCHER_ANCHOR=${2:-} koto session anchor open --harness-session="$1" --source=startup 2> "$T/anchor.err" \
        | sed -n 's/^anchor=//p'
}
# linked <session> <name...>: a run held by $A_WORK, linked to each name in
# turn, holding one question addressed to it. The question is in QID, the
# run's own undecided attempt at it in LA.
linked() {
    local s=$1 n
    shift
    KOTO_ANCHOR=$A_WORK start "$s"
    for n in "$@"; do
        koto session link "$s" --dispatched-by "$n" > /dev/null 2> "$T/link.err" \
            || { fail "koto session link $s --dispatched-by $n: $(cat "$T/link.err")"; return 1; }
        # Links are ordered by the second they were written in.
        sleep 1.1
    done
    start "$s-worker" --dispatched-by "$s"
    raise "$s-worker" "$s" "Which store should $s use?" || return 1
    run attempt question attempt --in "$s" --what "which store $s uses" --result undecided --basis "$s-worker:$QN"
    LA=$(jq -r '.id // empty' "$T/attempt.out")
    [ "$RC" -eq 0 ] && [ -n "$LA" ] || { fail "$s's attempt exited $RC: $(cat "$T/attempt.out" "$T/attempt.err")"; return 1; }
}
up() { run passup question pass-up "$QID" --in "$1" --ground outside-scope --attempt "$LA" ${2:+--to "$2"}; }
said() { cat "$T/passup.out" "$T/passup.err"; }

A_LEAD=$(anchor harness-lead) && [ -n "$A_LEAD" ] || { fail "anchor open: $(cat "$T/anchor.err")"; finish; }
A_WORK=$(anchor harness-work "$A_LEAD") && [ -n "$A_WORK" ] || { fail "anchor open: $(cat "$T/anchor.err")"; finish; }
# The run that did dispatch them, held by the leading anchor. koto takes a
# recipient only from the raiser's own tree, whose root is that anchor.
KOTO_ANCHOR=$A_LEAD start lead-run
KOTO_ANCHOR=$A_LEAD start lead-other

if linked seat gone-lead; then
    for to in session:gone-lead "anchor:$A_WORK" session:director; do
        up seat "$to"
        if [ "$RC" -eq 1 ] && [ "$(jq -r '.error.field' "$T/passup.out")" = to ] && [ "$(addressee "$QID")" = session:seat ]; then
            pass "a run linked to a name koto doesn't hold: --to $to is refused, the question where it was"
        else
            fail "pass-up --to $to exited $RC: $(said)"
        fi
    done
    up seat
    if [ "$RC" -eq 0 ] && [ "$(addressee "$QID")" = "anchor:$A_LEAD" ]; then
        pass "  ... and with no --to it goes to the anchor its holding anchor was dispatched from"
    else
        fail "seat's pass-up exited $RC, the question waits on $(addressee "$QID"): $(said)"
    fi
    run settle question settle "$QID" --in "$A_LEAD" --chosen SQLite --reason "One file beside the runner is enough."
    history "$QID"
    if [ "$RC" -eq 0 ] && [ "$(jq -r .open "$T/history.json")" = false ]; then
        pass "  ... which answers it"
    else
        fail "settle at $A_LEAD exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
    fi
fi

if linked wrongfirst gone-lead lead-run; then
    up wrongfirst
    [ "$RC" -eq 0 ] && [ "$(addressee "$QID")" = session:lead-run ] \
        && pass "linked first to a name koto doesn't hold and then to its dispatcher, it passes up to that dispatcher" \
        || fail "wrongfirst's pass-up exited $RC, the question waits on $(addressee "$QID"): $(said)"
fi
if linked rightfirst lead-run gone-lead; then
    up rightfirst
    [ "$RC" -eq 0 ] && [ "$(addressee "$QID")" = session:lead-run ] \
        && pass "linked to them in the other order, it passes up to that dispatcher too" \
        || fail "rightfirst's pass-up exited $RC, the question waits on $(addressee "$QID"): $(said)"
fi
if linked toanchor gone-lead "$A_LEAD"; then
    up toanchor
    [ "$RC" -eq 0 ] && [ "$(addressee "$QID")" = "session:$A_LEAD" ] \
        && pass "linked to a name koto doesn't hold and then to an anchor, it passes up to that anchor" \
        || fail "toanchor's pass-up exited $RC, the question waits on $(addressee "$QID"): $(said)"
fi
if linked twoheld gone-lead lead-run lead-other; then
    up twoheld
    [ "$RC" -eq 1 ] && [ "$(addressee "$QID")" = session:twoheld ] \
        && pass "with two links koto holds after the wrong one, the pass-up is refused" \
        || fail "twoheld's pass-up exited $RC, the question waits on $(addressee "$QID"): $(said)"
fi

# An ordinary live dispatcher is still the recipient.
raise w1 guard "Which store should the guard cache use?" || finish
[ "$(addressee "$QID")" = session:manager ] && pass "a run whose dispatcher is live raises to it" \
    || fail "w1's question waits on $(addressee "$QID")"

# --- a lane's own decision, returned -------------------------------------------
#
# references/question-procedure.md, "Returning one of the six decisions": the
# session that raised the question withdraws it with the reason written there.
# The reason is read from the procedure, so the text and this run can't part.

PROCEDURE="$REPO/references/question-procedure.md"
RETURN_REASON=$(sed -n 's/^ *--reason "\(A session returned .*\)"$/\1/p' "$PROCEDURE")
case "$RETURN_REASON" in
    *$'\n'*|'') fail "the procedure holds one fixed reason for a returned question: [$RETURN_REASON]"; finish ;;
    *"The owner gave no answer."*) pass "the procedure's one fixed reason says the owner gave no answer" ;;
    *) fail "the procedure's fixed reason doesn't say the owner gave no answer: $RETURN_REASON" ;;
esac
grep -qF 'shirabe question withdraw <identity> --in <its own session> \' "$PROCEDURE" \
    && pass "the procedure's return is the raiser's own withdrawal" || fail "the procedure doesn't name the raiser's withdrawal"
if tr '\n' ' ' < "$PROCEDURE" | grep -qE 'withdraw[^.]*--moot'; then fail "the procedure tells someone to run withdraw --moot"
else pass "the procedure never says to run withdraw --moot"; fi

# LANE: a manager under director whose run holds questions in its record, in a
# template cut to the decision states it settles them in. lw is its worker.
# state-decision.sh takes only a session made from its own plugin's template,
# so the scripts run from a scratch plugin that ships the cut one.
LP="$T/plugin"
LS="$LP/skills/coordinate/scripts"
mkdir -p "$LS" "$LP/skills/coordinate/koto-templates" "$LP/scripts/lib"
cp "$HERE"/*.sh "$HERE"/*.jq "$LS/"
cp -R "$HERE/../references" "$LP/skills/coordinate/"
cp "$REPO/scripts/lib/claim-state.sh" "$LP/scripts/lib/"
# The record's write asks GitHub one thing, whether the host is private. This
# stand-in answers that and refuses anything else.
mkdir -p "$T/lane-bin"
cat > "$T/lane-bin/gh" <<'EOF'
#!/bin/sh
case "$*" in
    "api --method GET repos/acme/widgets --jq .private") echo true ;;
    *) echo "gh stand-in: not expected: $*" >&2; exit 1 ;;
esac
EOF
chmod +x "$T/lane-bin/gh"
cat > "$LP/skills/coordinate/koto-templates/coordinate.md" <<'EOF'
---
name: coordinate
version: "1.0"
initial_state: hold
variables:
  PLUGIN_ROOT:
    description: plugin root
    required: true
  SCOPE:
    description: scope
    default: roadmap
  ROADMAP:
    description: the roadmap's path
    default: docs/roadmaps/ROADMAP-lane.md
  DISCIPLINE:
    description: discipline
    default: ""
  HOST_REPO:
    description: host
    default: acme/widgets
states:
  hold:
    accepts:
      go:
        type: enum
        values: [next]
        required: true
    transitions:
      - target: decision_next
        when:
          go: next
  decision_next:
    default_action:
      command: '"{{PLUGIN_ROOT}}/skills/coordinate/scripts/decision-next.sh" --session "{{SESSION_NAME}}"'
      capture_stdout_as: DECISION_NEXT
      fallback: The read failed.
    accepts:
      go:
        type: enum
        values: [answer, work]
        required: true
    transitions:
      - target: decision_answer
        when:
          go: answer
      - target: hold
        when:
          go: work
  decision_answer:
    accepts:
      go:
        type: enum
        values: [next, stop]
        required: true
    transitions:
      - target: decision_next
        when:
          go: next
      - target: end
        when:
          go: stop
  end:
    terminal: true
---

## hold

Work goes on.

## decision_next

What the record owes.

## decision_answer

Record the answer.

## end

Done.
EOF
LANE=coordinate-roadmap-lane-20261223T080000Z
koto init "$LANE" --template "$LP/skills/coordinate/koto-templates/coordinate.md" \
    --dispatched-by director --var PLUGIN_ROOT="$LP" > /dev/null 2> "$T/init.err" \
    || { fail "koto init lane: $(cat "$T/init.err")"; finish; }
start lw --dispatched-by "$LANE"

# undecided <session> <what> [args...]: AID, the id of an undecided attempt
undecided() {
    local s=$1 w=$2
    shift 2
    run undecided question attempt --in "$s" --what "$w" --result undecided "$@"
    AID=$(jq -r '.id // empty' "$T/undecided.out")
    [ "$RC" -eq 0 ] && [ -n "$AID" ] || { fail "an undecided attempt in $s exited $RC: $(cat "$T/undecided.out" "$T/undecided.err")"; return 1; }
}
# merge_content <file> <ground>: a merge question's content
merge_content() {
    jq -n --arg g "$2" '{context: "Pull request 12 carries the unit plugin-api, and its checks are green.",
        problem: "The unit is finished and nothing else waits on it.",
        question: "May pull request 12 merge now?",
        options: [{label: "Merge it", reason: "It is finished and green.", next: "I merge pull request 12 and close the unit."},
                  {label: "Leave it open", reason: "Another unit could go first.", next: "I leave pull request 12 open and ask again later."}],
        ground: $g, waiting: [], label: "merge-12"}' > "$1"
}
# raise_merge <session> [args...]: QID, a merge question raised in the session
raise_merge() {
    local s=$1
    shift
    QID=
    undecided "$s" "whether pull request 12 merges" || return 1
    merge_content "$T/c.json" "It takes a merge."
    run mraise question raise --in "$s" --content "$T/c.json" --attempt "$AID" "$@"
    QID=$(jq -r '.identity // empty' "$T/mraise.out")
    [ "$RC" -eq 0 ] && [ -n "$QID" ] || { fail "the merge question in $s exited $RC: $(cat "$T/mraise.out" "$T/mraise.err")"; return 1; }
}
raise_merge "$LANE" || finish
RQ1=$QID
raise_merge lw || finish
RQ2=$QID
undecided "$LANE" "whether pull request 12 merges" --basis "lw:${RQ2##*/}" || finish
run passup question pass-up "$RQ2" --in "$LANE" --ground reserved-step --attempt "$AID" --to person:owner
[ "$RC" -eq 0 ] || { fail "lane's pass-up to the owner exited $RC: $(cat "$T/passup.out" "$T/passup.err")"; finish; }
raise_merge "$LANE" --to person:owner || finish
RQ3=$QID
WAITS="$(addressee "$RQ1") $(addressee "$RQ2") $(addressee "$RQ3")"
[ "$WAITS" = "session:director person:owner person:owner" ] \
    && pass "a merge question waits on the director, one passed up on the owner, one raised straight to the owner" \
    || fail "the three merge questions wait on: $WAITS"

# listed <identity> -> how many of the director's and the owner's listings hold it
listed() {
    koto decisions open --person owner > "$T/open-owner.json" 2> "$T/open.err" || { fail "koto decisions open --person owner: $(cat "$T/open.err")"; return 1; }
    pending director || return 1
    jq -n --arg q "$1" --slurpfile d "$T/pending-director.json" --slurpfile o "$T/open-owner.json" \
        '[any($d[0] | (.questions // [])[], (.held // [])[]; .identity == $q), any(($o[0].questions // [])[]; .identity == $q)] | map(select(.)) | length'
}
for q in "$RQ1:1" "$RQ2:2" "$RQ3:2"; do
    N=$(listed "${q%:*}")
    [ "$N" = "${q##*:}" ] || fail "before its return ${q%:*} is in $N of the two listings, not ${q##*:}"
done

# lane's record holds all three as escalated entries, as its run wrote them.
jq -n -c '{scope: {kind: "roadmap", name: "lane"}, store: "session", written: "2026-12-23T09:00:00Z", pending: false}' \
    | koto context add "$LANE" record/meta > /dev/null 2> "$T/ctx.err" || fail "lane's record/meta: $(cat "$T/ctx.err")"
jq -n -c '{imported: true}' | koto context add "$LANE" coord/source.json > /dev/null 2> "$T/ctx.err" || fail "lane's coord/source.json: $(cat "$T/ctx.err")"
jq -n -c --arg a "$RQ1" --arg b "$RQ2" --arg c "$RQ3" -L "$LS" 'include "state-schema";
    def held($n; $id; $to): {decision: $n, round: "1", question: "May pull request 12 merge now?",
        options: "Merge it -- it is finished and green\nLeave it open -- another unit could go first",
        state: "escalated", source: "question \($id) [20260923T080000Z raise \($n)]", target: $to,
        grounds: "reserved-step", asked: "2026-12-23T08:30Z", updated: "2026-12-23T08:30Z"};
    {scope: {kind: "roadmap", name: "lane"}, holdings: [], deferrals: [], side_effects: [], reversals: [],
     decisions: {next: 4, entries: [held("1"; $a; "coordinator director"), held("2"; $b; "a person"), held("3"; $c; "a person")]}}
    | normalize_state([]) | .decisions' > "$T/lane-decisions.json" 2> "$T/ctx.err" || fail "lane's decisions: $(cat "$T/ctx.err")"
koto context add "$LANE" record/decisions < "$T/lane-decisions.json" > /dev/null 2> "$T/ctx.err" || fail "lane's record/decisions: $(cat "$T/ctx.err")"
owed() { bash "$LS/decision-next.sh" --session "$LANE" --owed pick 2> "$T/owed.err" || cat "$T/owed.err"; }
O=$(owed)
[ "$O" = none ] || fail "before the return, lane's record owes [$O], not none"

# The raiser, and nobody else, withdraws.
run foreign question withdraw "$RQ1" --in director --reason "$RETURN_REASON"
history "$RQ1"
if [ "$RC" -ne 0 ] && [ "$(jq -r '.open' "$T/history.json")" = true ]; then
    pass "the director can't withdraw lane's question itself: it stays open"
else
    fail "the director's withdrawal of lane's question exited $RC"
fi
for q in "$LANE $RQ1 waiting-on-the-director" "lw $RQ2 passed-up-to-the-owner" "$LANE $RQ3 raised-to-the-owner"; do
    read -r s id how <<< "$q"
    run withdraw question withdraw "$id" --in "$s" --reason "$RETURN_REASON"
    [ "$RC" -eq 0 ] || fail "$how: $s's withdrawal exited $RC: $(cat "$T/withdraw.out" "$T/withdraw.err")"
    history "$id"
    H=$(jq -r '"\(.open) \(.answer.outcome // "none") [\(.answer.text // "")]"' "$T/history.json")
    [ "$H" = "false withdrawn []" ] && pass "$how: the raiser's withdrawal closes it as withdrawn, with no answer text" \
        || fail "$how: koto shows it $H"
    E=$(jq -r '.entry' "$T/withdraw.out")
    koto decisions show "$s" "${E##*:}" > "$T/entry.json" 2> "$T/entry.err"
    jq -e --arg r "$RETURN_REASON" 'any(.. | strings; . == $r)' "$T/entry.json" > /dev/null \
        && pass "$how: koto stored the procedure's reason" || fail "$how: entry $E: $(cat "$T/entry.json" "$T/entry.err")"
    N=$(listed "$id")
    [ "$N" = 0 ] && pass "$how: it leaves the director's and the owner's listings" || fail "$how: still in $N of the two listings"
done
koto decisions precedent --person owner --chain "$LANE" --label merge-12 > "$T/precedent.json" 2> "$T/precedent.err" \
    || fail "koto decisions precedent: $(cat "$T/precedent.err")"
[ "$(jq '.answers | length' "$T/precedent.json")" = 0 ] && pass "no owner answer is recorded for any of the three" \
    || fail "precedent for merge-12: $(cat "$T/precedent.json")"

# The run that held them goes on: its record settles each as withdrawn and then
# owes nothing.
lane_tick() { koto next "$LANE" --no-cleanup --with-data "{\"go\":\"$1\"}" > "$T/lane.json" 2>&1 || fail "lane's tick $1: $(cat "$T/lane.json")"; }
lane_tick next
for n in 1 2 3; do
    O=$(bash "$LS/coord-log.sh" capture --session "$LANE" --name DECISION_NEXT --state decision_next 2>&1)
    case "$O" in "unrecorded-answer $n koto "*) ;; *) fail "lane's run at decision_next reads [$O], not unrecorded-answer $n koto" ;; esac
    lane_tick answer
    PATH="$T/lane-bin:$PATH" bash "$LS/state-decision.sh" --session "$LANE" --answer > "$T/sd.out" 2>&1 || fail "lane records entry $n's close: $(cat "$T/sd.out")"
    lane_tick next
done
bash "$LS/state-decision.sh" --session "$LANE" --list > "$T/lane-list.json" 2> "$T/sd.out" || fail "lane's entries: $(cat "$T/sd.out")"
S3=$(jq -r '[.entries[] | "\(.state):\(.outcome | sub(";.*"; ""))"] | join(" ")' "$T/lane-list.json")
[ "$S3" = "settled:withdrawn settled:withdrawn settled:withdrawn" ] \
    && pass "the run that held them settles each entry as withdrawn" || fail "lane's entries: $S3"
O=$(owed)
lane_tick work
[ "$O" = none ] && [ "$(koto status "$LANE" | jq -r .current_state)" = hold ] \
    && pass "  ... owes nothing more, and goes back to its work" || fail "lane owes [$O], at $(koto status "$LANE" | jq -r .current_state)"

# --- a ground that isn't true ---------------------------------------------------
#
# The same file, "When the ground isn't true": the raiser withdraws the
# question, records a new attempt with no reserved ground and raises it again
# to its manager, whose settle then records a real answer.

# corrected <case> <label> <ground> <content-ground> <chosen>: lw's question,
# in $T/c.json, raised with an untrue reserved ground and then corrected.
corrected() {
    local how=$1 label=$2 ground=$3 truth=$4 chosen=$5 old
    undecided lw "$how" --ground "$ground" || return 1
    old=$AID
    run graise question raise --in lw --content "$T/c.json" --attempt "$old"
    QID=$(jq -r '.identity // empty' "$T/graise.out")
    [ "$RC" -eq 0 ] && [ -n "$QID" ] || { fail "$how: the raise exited $RC: $(cat "$T/graise.out" "$T/graise.err")"; return 1; }
    run settle question settle "$QID" --in "$LANE" --chosen "$chosen" --reason "the lane's own evidence covers it"
    [ "$RC" -eq 1 ] && [ "$(jq -r '.error.field' "$T/settle.out")" = ground ] \
        && pass "$how: lane's settle is refused for the recorded $ground" \
        || fail "$how: lane's settle exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
    run withdraw question withdraw "$QID" --in lw --reason "The ground was wrong: the answer changes nothing outside the lane. It is raised again without it."
    history "$QID"
    [ "$RC" -eq 0 ] && [ "$(jq -r '.answer.outcome' "$T/history.json")" = withdrawn ] \
        && pass "$how: the raiser withdraws it, saying the ground was wrong" \
        || fail "$how: the withdrawal exited $RC: $(cat "$T/withdraw.out" "$T/withdraw.err")"
    undecided lw "$how" --undo costly --undo-reason "other work builds on the answer" || return 1
    jq --arg g "$truth" '.ground = $g' "$T/c.json" > "$T/c2.json"
    run graise question raise --in lw --content "$T/c2.json" --attempt "$AID"
    QID=$(jq -r '.identity // empty' "$T/graise.out")
    [ "$RC" -eq 0 ] && [ "$(addressee "$QID")" = "session:$LANE" ] || { fail "$how: raised again it exited $RC and waits on $(addressee "$QID")"; return 1; }
    run settle question settle "$QID" --in "$LANE" --chosen "$chosen" --reason "the lane's own evidence covers it"
    history "$QID"
    H=$(jq -r '"\(.open) \(.answer.session // "none") \(.answer.text // "")"' "$T/history.json")
    [ "$RC" -eq 0 ] && [ "$H" = "false $LANE $chosen" ] \
        && pass "$how: raised again with no reserved ground, lane's settle is the answer in effect" \
        || fail "$how: lane's settle exited $RC, koto shows [$H]: $(cat "$T/settle.out" "$T/settle.err")"
    koto decisions precedent --person owner --chain "$LANE" --label "$label" > "$T/precedent.json" 2> "$T/precedent.err" \
        || fail "koto decisions precedent: $(cat "$T/precedent.err")"
    [ "$(jq '.answers | length' "$T/precedent.json")" = 0 ] || fail "$how: an owner's answer is recorded: $(cat "$T/precedent.json")"
}
content "$T/c.json" lane-store "Which store should this unit's cache use?"
corrected "a worker's changes-scope question" lane-store changes-scope outside-scope SQLite
merge_content "$T/c.json" reserved-step
corrected "a merge question that carried reserved-step" merge-12 reserved-step "It takes a merge the manager decides." "Merge it"

# --- a reports-to that names only a Claude session -----------------------------
#
# Run B is a coordinator held by an anchor, itself dispatched from the leading
# anchor. Its record's reports-to names its dispatcher by the Claude session's
# name, which koto holds nothing for. The gap that leaves is closed the way
# the handover read says, whatever command it prints.
RUNB=coordinate-roadmap-runb-20261223T090000Z
KOTO_ANCHOR=$A_WORK koto init "$RUNB" --template "$LP/skills/coordinate/koto-templates/coordinate.md" \
    --var PLUGIN_ROOT="$LP" --var ROADMAP=docs/roadmaps/ROADMAP-runb.md > /dev/null 2> "$T/init.err" || { fail "koto init run B: $(cat "$T/init.err")"; finish; }
koto status coord-lead > "$T/status.out" 2>&1 && fail "koto holds a session named coord-lead: $(cat "$T/status.out")"
jq -n -c '{scope: {kind: "roadmap", name: "runb"}, store: "session", written: "2026-12-23T09:00:00Z", pending: false}' \
    | koto context add "$RUNB" record/meta > /dev/null 2> "$T/ctx.err" || fail "run B's record/meta: $(cat "$T/ctx.err")"
jq -n -c '{imported: true}' | koto context add "$RUNB" coord/source.json > /dev/null 2> "$T/ctx.err" || fail "run B's coord/source.json: $(cat "$T/ctx.err")"
stored() { PATH="$T/lane-bin:$PATH" bash "$LS/state-stored-set.sh" --session "$RUNB" "$@"; }
stored --run reports-to "director at coord-lead" --by "$RUNB" > "$T/stored.out" 2>&1 || fail "run B's reports-to: $(cat "$T/stored.out")"
# gap: the fix the handover read prints for reports-to-unsourced, or nothing.
gap() { PATH="$T/lane-bin:$PATH" bash "$LS/state-handover.sh" --session "$RUNB" --check 2>&1 > /dev/null | sed -n 's/^  reports-to-unsourced: //p'; }
FIX=$(gap)
[ -n "$FIX" ] || fail "run B's handover read names no reports-to-unsourced: $(PATH="$T/lane-bin:$PATH" bash "$LS/state-handover.sh" --session "$RUNB" --check 2>&1)"
case "$FIX" in
    *"koto session link"*)
        # coord-lead did launch this run, so advice that offers the link for
        # that case is followed as it reads. The shipped fix doesn't offer it.
        koto session link "$RUNB" --dispatched-by coord-lead > "$T/stored.out" 2>&1 || fail "the link the fix names: $(cat "$T/stored.out")" ;;
    'state-stored-set.sh --run reports-to "director at coord-lead" --inferred "'*'" --by <you>')
        SENTENCE=${FIX#*--inferred \"}
        SENTENCE=${SENTENCE%\" --by*}
        stored --run reports-to "director at coord-lead" --inferred "${SENTENCE/<where>/the brief this run was given}" --by "$RUNB" \
            > "$T/stored.out" 2>&1 || fail "the write the fix names: $(cat "$T/stored.out")" ;;
    *) fail "run B's fix is neither command: $FIX" ;;
esac
O=$(gap)
[ -n "$FIX" ] && [ -z "$O" ] && pass "a run whose reports-to is only a Claude session's name: the fix the handover read prints closes the gap" \
    || fail "after the fix the gap is still there: $O"
koto session origin "$RUNB" > "$T/origin.json" 2> "$T/origin.err" || fail "koto session origin run B: $(cat "$T/origin.err")"
BY=$(jq -r '.origin.dispatcher // empty' "$T/origin.json")
if [ -n "$BY" ] && koto status "$BY" > /dev/null 2> "$T/status.out"; then
    pass "  ... after which koto's origin for it names a session koto holds"
else
    fail "koto's origin for run B names [$BY]: $(cat "$T/origin.json" "$T/status.out")"
fi
start runb-worker --dispatched-by "$RUNB"
content "$T/c.json" runb-store "Which store should run B use?"
undecided runb-worker "which store run B uses" || finish
run raised question raise --in runb-worker --content "$T/c.json" --attempt "$AID"
QID=$(jq -r '.identity // empty' "$T/raised.out")
[ "$RC" -eq 0 ] && [ "$(addressee "$QID")" = "session:$RUNB" ] || fail "run B's worker's question exited $RC: $(cat "$T/raised.out" "$T/raised.err")"
undecided "$RUNB" "which store run B uses" --basis "runb-worker:${QID##*/}" || finish
LA=$AID
up "$RUNB"
[ "$RC" -eq 0 ] && [ "$(addressee "$QID")" = "anchor:$A_LEAD" ] \
    && pass "  ... and its pass-up with no --to is recorded at its dispatcher's anchor" \
    || fail "run B's pass-up exited $RC, the question waits on $(addressee "$QID"): $(said)"

# --- a link to an anchor that is opened later ----------------------------------
#
# The link is written with a notice, and works once the anchor is there.
KOTO_ANCHOR=$A_WORK start early
bash "$HERE/link-dispatcher.sh" early --dispatched-by anchor-harness-late > "$T/early.out" 2> "$T/early.err"
RC=$?
W="link-dispatcher: koto finds no anchor named anchor-harness-late here. This doesn't stop the link. A link to it works once that anchor is opened. If the name is wrong, questions this session passes up may not reach its dispatcher."
[ "$RC" -eq 0 ] && [ "$(cat "$T/early.out" "$T/early.err")" = "$W" ] \
    && pass "a link to an anchor that isn't open yet is written, with one notice" \
    || fail "the link to anchor-harness-late exited $RC: $(cat "$T/early.out" "$T/early.err")"
A_LATE=$(anchor harness-late "$A_LEAD")
[ "$A_LATE" = anchor-harness-late ] || fail "anchor open gave [$A_LATE]: $(cat "$T/anchor.err")"
start early-worker --dispatched-by early
content "$T/c.json" early-store "Which store should early use?"
undecided early-worker "which store early uses" || finish
run raised question raise --in early-worker --content "$T/c.json" --attempt "$AID"
QID=$(jq -r '.identity // empty' "$T/raised.out")
[ "$RC" -eq 0 ] || fail "early's worker's question exited $RC: $(cat "$T/raised.out" "$T/raised.err")"
undecided early "which store early uses" --basis "early-worker:${QID##*/}" || finish
LA=$AID
up early
[ "$RC" -eq 0 ] && [ "$(addressee "$QID")" = "session:anchor-harness-late" ] \
    && pass "  ... and once the anchor is opened, the run's pass-up with no --to goes to it" \
    || fail "early's pass-up exited $RC, the question waits on $(addressee "$QID"): $(said)"

finish
