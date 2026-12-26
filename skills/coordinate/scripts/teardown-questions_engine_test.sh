#!/usr/bin/env bash
# teardown-questions_engine_test.sh -- teardown carries a retired worker's
# open questions to its dispatcher on the real koto, in a koto store of its
# own.
#
# A coordinator session `coord`, the root of the fleet tree here, dispatches
# workers; each runs from its own directory and raises questions with the
# shirabe the suite builds. A session `other`, dispatched by nobody, stands
# outside coord's tree.
#
# Cases:
#   four questions: w1 raises one waiting on coord and two waiting on
#     person:owner, and coord raises one waiting on w1; teardown-questions.sh
#     --to coord carries only coord's own (exit 0), names the one waiting on
#     coord as needing no carry and the owner's as staying where they are. The
#     carried question's koto history holds exactly one `carried` entry,
#     recorded in coord with the retirement as its reason, and shirabe
#     question pending --in coord lists it once, waiting on session:coord. The
#     owner's question is still on the owner's list (koto decisions open
#     --person owner) and its koto history is byte for byte what it was
#   a second run on w1 carries nothing and writes nothing
#   an answer after the teardown: w1 finished and its directory gone, koto
#     still keeps w1 (cleanup refuses holds_question), the owner answers
#     through a program, and the answer reads back from the question's
#     history; the question leaves the owner's list only then
#   an addressee koto's listing doesn't give plainly: a kind the script
#     doesn't know, a person with no handle, a session with no name, a bare
#     word and no addressee at all each refuse (exit 1) naming the question,
#     and the good question beside it, waiting on a session, isn't carried
#   a person's list that can't be told: a read of it that fails, prints no
#     question list or says something went unread, and one that lacks the
#     question, each refuse (exit 1) with nothing carried
#   a question raised below the unit by a session outside it, waiting on
#     person:owner, isn't the unit's: refuses (exit 1) with nothing carried
#   a unit of anchors: anchor-sub2, below anchor-wk2, raises a question that
#     waits on anchor:anchor-wk2; retiring anchor-wk2 to anchor-mgr2 carries
#     it to anchor:anchor-mgr2 (exit 0)
#   a cancelled and a fenced raiser: w2 is cancelled (koto cancel) and w3 is
#     taken over (koto init --continues w3 --supersede) before teardown; each
#     one's question is still carried to coord, which koto takes from coord
#     as a session on the raiser's dispatcher chain. A koto whose init lacks
#     --continues with --supersede leaves w3 out with a line saying so
#   a carry outside the tree: --to other refuses (exit 1), naming w4's
#     question and koto's recipient_outside_tree, and the question's koto
#     history is byte-for-byte what it was
#   a carry that fails partway: a stand-in KOTO that refuses the carry of
#     w5's second question refuses (exit 1) naming it and the first one,
#     carried before it; the second's history is unchanged
#
# Usage: bash skills/coordinate/scripts/teardown-questions_engine_test.sh
#   koto and jq on PATH; shirabe from SHIRABE_BIN, else the tree's
#   target/release/shirabe, else PATH. skips itself (exit 87) without koto, which
#   run-tests.sh --engine turns into a failure.
#
# bash 3.2 floor: no associative arrays, no namerefs, no mapfile.

set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
unset KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
TQ="$HERE/teardown-questions.sh"

PASS=0
FAIL=0
pass() { printf 'PASS: %s\n' "$*"; PASS=$((PASS + 1)); }
fail() { printf 'FAIL: %s\n' "$*"; FAIL=$((FAIL + 1)); }
finish() {
    echo
    echo "teardown-questions_engine_test.sh: $PASS passed, $FAIL failed"
    [ "$FAIL" -eq 0 ]
    exit $?
}

command -v koto >/dev/null 2>&1 || suite_skip "koto not on PATH -- the engine cases did not run"
command -v jq >/dev/null 2>&1 || { fail "jq is not on PATH"; finish; }
. "$(dirname "$0")/testdata/app-answer.sh"
SHIRABE=""
if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then SHIRABE=$SHIRABE_BIN
elif [ -x "$REPO/target/release/shirabe" ]; then SHIRABE="$REPO/target/release/shirabe"
else SHIRABE=$(command -v shirabe); fi
[ -n "$SHIRABE" ] || { fail "no shirabe (SHIRABE_BIN, target/release/shirabe or PATH)"; finish; }

T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-questions-test.XXXXXX") || { fail "mktemp failed"; finish; }
T=$(cd -P "$T" && pwd -P)
ktg_on_exit 'case "$T" in */teardown-questions-test.*) rm -rf "$T" ;; esac'
export HOME="$T/home"
mkdir -p "$HOME" "$T/coord" "$T/other" "$T/w1" "$T/w2" "$T/w3" "$T/w3b" "$T/w4" "$T/w5" "$T/w6" "$T/w7" "$T/w7sub" "$T/peer" "$T/bin"

cat >"$T/two.md" <<'EOF'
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
start() { # start <session> [koto init flags...], from the session's own directory
    local s=$1
    shift
    (cd "$T/$s" && koto init "$s" --template "$T/two.md" "$@") >/dev/null 2>"$T/init.err" \
        || { fail "koto init $s: $(cat "$T/init.err")"; finish; }
}
content() {
    jq -n --arg label "$1" --arg q "$2" '{
        context: "The nightly jobs run on two schedulers.",
        problem: "Either fits, and they differ in what an operator runs.",
        question: $q,
        options: [{label: "cron", reason: "Already on every host."}, {label: "systemd timers", reason: "Logs in the journal."}],
        ground: "Picking one changes what the team operates.",
        waiting: [], label: $label}' >"$T/c.json"
}
# raise <session> <label> <question> [--to <recipient>]: QID the identity
raise() {
    local s=$1 l=$2 q=$3 a
    shift 3
    QID=
    content "$l" "$q"
    a=$(koto decisions record "$s" --kind judgment --outcome settled --subject what="which scheduler" \
        --subject result=undecided --by session 2>"$T/att.err" | jq -r '.id // empty')
    [ -n "$a" ] || { fail "an attempt in $s: $(cat "$T/att.err")"; return 1; }
    "$SHIRABE" question raise --in "$s" --content "$T/c.json" --attempt "$a" "$@" >"$T/raise.out" 2>"$T/raise.err" \
        || { fail "raise in $s: $(cat "$T/raise.out" "$T/raise.err")"; return 1; }
    QID=$(jq -r '.identity' "$T/raise.out")
}
# carried_to <identity> <session>: 0 when koto's history holds exactly one
# `carried` entry for the question, recorded in <session> with the
# retirement in its reason, and the question, still open, waits on <session>
carried_to() {
    koto decisions history "$1" >"$T/history.json" 2>"$T/history.err" || return 1
    jq -e --arg s "$2" '.open == true
        and .addressee == {kind: "session", name: $s, typed: true}
        and ([.entries[] | select(.entry == "carried")] | length == 1)
        and ([.entries[] | select(.entry == "carried")][0] | .session == $s and .to == "session:\($s)"
             and (.reason | contains("was retired at teardown")))' "$T/history.json" >/dev/null
}
# pending_has <identity> <raised_by>: 0 when shirabe question pending --in
# coord lists the question exactly once, waiting on session:coord and raised
# by <raised_by>
pending_has() {
    jq -e --arg q "$1" --arg r "$2" '[.questions[] | select(.identity == $q)]
        | length == 1 and .[0].waiting_on == "session:coord" and .[0].raised_by == $r' "$T/pending.json" >/dev/null
}
# on_list <identity>: 0 when koto lists the question as open for the owner
on_list() {
    koto decisions open --person owner >"$T/list.json" 2>"$T/list.err" || return 1
    jq -e --arg q "$1" 'any(.questions[]; .identity == $q)' "$T/list.json" >/dev/null
}
history_of() { koto decisions history "$1" >"$2" 2>"$T/history.err" || fail "history of $1: $(cat "$T/history.err")"; }
STAYS="it stays there, for that person to answer, so it isn't carried"
REASON="the unit w1 was retired at teardown, so the question moves to coord, which dispatched it"

start coord
start other
start w1 --dispatched-by coord
start w2 --dispatched-by coord
start w3 --dispatched-by coord
start w4 --dispatched-by coord
start w5 --dispatched-by coord
start w6 --dispatched-by coord
start w7 --dispatched-by coord
start w7sub --dispatched-by w7
start peer --dispatched-by coord

# --- three questions ----------------------------------------------------------

raise w1 scheduler "Which scheduler should the nightly jobs use?" || finish
Q1=$QID
raise w1 retention "How long should the nightly logs be kept?" --to person:owner || finish
Q2=$QID
app_ask w1 "When may the old scheduler be switched off?" "next week" "next month" || { fail "$APP_WHY"; finish; }
QA=$AQI
raise coord rotation "Should the nightly logs rotate daily or weekly?" --to session:w1 || finish
Q3=$QID

history_of "$Q2" "$T/q2.json"
KOTO=koto bash "$TQ" --to coord --reason "$REASON" w1 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
if [ "$RC" -eq 0 ] && grep -qxF "carried $Q3 to session:coord" "$T/tq.out" \
    && grep -qxF "left $Q2 waiting on person:owner: $STAYS" "$T/tq.out" \
    && grep -qxF "left $Q1 waiting on session:coord: it already waits on the dispatcher, so it needs no carry" "$T/tq.out" \
    && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: done 1 carried" ]; then
    pass "teardown carries coord's question to w1, leaves w1's question to person:owner with the owner, and names the one already waiting on coord"
else
    fail "teardown-questions on w1 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
fi
on_list "$Q2" && pass "$Q2 is still on the person's list" \
    || fail "$Q2 is gone from that person's list without an answer: $(jq -c '[.questions[].identity]' "$T/list.json" 2>&1)"
history_of "$Q2" "$T/history.json"
cmp -s "$T/q2.json" "$T/history.json" && pass "  ... and its koto history is unchanged" \
    || fail "$Q2's history changed: $(diff "$T/q2.json" "$T/history.json")"
carried_to "$Q3" coord && pass "$Q3: koto history holds one carried entry, recorded in coord with the retirement as its reason, and its addressee is coord" \
    || fail "$Q3's carry: $(jq -c '{open, addressee, entries: [.entries[] | select(.entry == "carried")]}' "$T/history.json" 2>&1) $(cat "$T/history.err" 2>/dev/null)"
history_of "$Q1" "$T/history.json"
jq -e '[.entries[] | select(.entry == "carried")] | length == 0' "$T/history.json" >/dev/null \
    && pass "$Q1, already waiting on coord, holds no carried entry" || fail "$Q1's history: $(cat "$T/history.json" "$T/history.err")"
"$SHIRABE" question pending --in coord >"$T/pending.json" 2>"$T/pending.err" || fail "pending --in coord: $(cat "$T/pending.err")"
pending_has "$Q3" coord && pass "shirabe question pending --in coord lists $Q3 once, waiting on coord, raised by coord" \
    || fail "pending --in coord for $Q3: $(cat "$T/pending.json")"

# --- a second run -------------------------------------------------------------

history_of "$Q3" "$T/q3.json"
KOTO=koto bash "$TQ" --to coord --reason "$REASON" w1 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
history_of "$Q2" "$T/after2.json"
history_of "$Q3" "$T/after3.json"
[ "$RC" -eq 0 ] && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: done 0 carried" ] \
    && grep -qxF "left $Q2 waiting on person:owner: $STAYS" "$T/tq.out" \
    && cmp -s "$T/q2.json" "$T/after2.json" && cmp -s "$T/q3.json" "$T/after3.json" \
    && pass "a second run on w1 carries nothing, writes nothing and names the owner's question the same way" \
    || fail "the second run on w1 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"

# --- an answer after the teardown ---------------------------------------------

(cd "$T/w1" && koto next w1 --with-data '{"done":"yes"}') >"$T/next.out" 2>&1 \
    && [ "$(jq -r .state "$T/next.out")" = end ] || fail "koto next w1: $(cat "$T/next.out")"
rm -rf "${T:?}/w1"
koto session cleanup w1 >"$T/cleanup.out" 2>&1
[ "$(jq -r '.error.code // empty' "$T/cleanup.out" 2>/dev/null)" = holds_question ] \
    && pass "koto keeps w1, finished, while its question to the owner is open (holds_question)" \
    || fail "cleanup of the finished w1: $(cat "$T/cleanup.out")"
on_list "$Q2" && pass "with w1 finished and its directory gone, $Q2 is still on the person's list" \
    || fail "with w1 finished, $Q2 isn't on the person's list: $(cat "$T/list.json" "$T/list.err")"
on_list "$QA" || fail "with w1 finished, $QA isn't on the person's list: $(cat "$T/list.json" "$T/list.err")"
app_give w1 "next week" || fail "the owner's answer to $QA: $APP_WHY"
history_of "$QA" "$T/history.json"
jq -e '.answer.outcome == "answered" and .answer.text == "next week" and .answer.decider.kind == "person"' "$T/history.json" >/dev/null \
    && ! on_list "$QA" && on_list "$Q2" \
    && pass "the owner answers $QA after the teardown, and the answer reads back from its history" \
    || fail "$QA after the owner's answer: $(jq -c '{open, answer}' "$T/history.json")"

# --- a cancelled and a fenced raiser -----------------------------------------

# ended: the session's question waiting on session:peer (QS) is carried to
# coord, and its question waiting on the owner (QP) stays on the owner's list.
ended() {
    [ "$RC" -eq 0 ] && grep -qxF "carried $QS to session:coord" "$T/tq.out" && carried_to "$QS" coord \
        && grep -qxF "left $QP waiting on person:owner: $STAYS" "$T/tq.out" && on_list "$QP"
}
raise w2 window "Which night should the maintenance window move to?" --to session:peer || finish
QS=$QID
raise w2 notice "How much notice should the window get?" --to person:owner || finish
QP=$QID
koto cancel w2 >/dev/null 2>"$T/cancel.err" || fail "koto cancel w2: $(cat "$T/cancel.err")"
(cd "$T" && KOTO=koto bash "$TQ" --to coord --reason "$REASON" w2) >"$T/tq.out" 2>"$T/tq.err"
RC=$?
ended && pass "w2, cancelled before teardown: its question waiting on peer is still carried to coord, from another directory, and its question to the owner stays" \
    || fail "teardown-questions on the cancelled w2 exited $RC: $(cat "$T/tq.out" "$T/tq.err") $(cat "$T/history.json" 2>/dev/null)"

INIT_HELP=$(koto init --help) || INIT_HELP=
case "$INIT_HELP" in
    *--continues*--supersede*) FENCE="--continues w3 --supersede" ;;
    *) FENCE="" ;;
esac
if [ -z "$FENCE" ]; then
    echo "left out w3, fenced: this koto's init has no --continues with --supersede"
else
    raise w3 runner "Which runner should the nightly jobs move to?" --to session:peer || finish
    QS=$QID
    raise w3 budget "Which budget pays for the runner?" --to person:owner || finish
    QP=$QID
    # shellcheck disable=SC2086 # FENCE is three words, split on purpose
    start w3b --dispatched-by coord $FENCE
    KOTO=koto bash "$TQ" --to coord --reason "$REASON" w3 >"$T/tq.out" 2>"$T/tq.err"
    RC=$?
    ended && pass "w3, fenced by a later session: its question waiting on peer is still carried to coord, which writes the carry in its own session, and its question to the owner stays" \
        || fail "teardown-questions on the fenced w3 exited $RC: $(cat "$T/tq.out" "$T/tq.err") $(cat "$T/history.json" 2>/dev/null)"
fi

# --- a carry outside the tree -------------------------------------------------

raise w4 cache "Which cache layout should the nightly jobs keep?" --to session:peer || finish
Q6=$QID
koto decisions history "$Q6" >"$T/before.json" 2>"$T/history.err" || fail "history of $Q6: $(cat "$T/history.err")"
KOTO=koto bash "$TQ" --to other --reason "$REASON" w4 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
koto decisions history "$Q6" >"$T/after.json" 2>"$T/history.err"
if [ "$RC" -eq 1 ] && grep -qF "left $Q6 waiting on session:peer: koto refused the carry to session:other: recipient_outside_tree" "$T/tq.out" \
    && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: refused: could not carry $Q6 to session:other; carried before it: none" ]; then
    pass "--to other, outside w4's tree: refuses (exit 1), naming the question and koto's recipient_outside_tree"
else
    fail "teardown-questions --to other exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
fi
cmp -s "$T/before.json" "$T/after.json" && pass "  ... and $Q6's koto history is unchanged" \
    || fail "$Q6's history changed: $(diff "$T/before.json" "$T/after.json")"

# --- a unit of anchors -------------------------------------------------------

# anchor-mgr2 over anchor-wk2 over anchor-sub2. anchor-sub2's question goes
# to its dispatcher, so it waits on anchor:anchor-wk2, an anchor of the
# unit. Retiring anchor-wk2 carries it to anchor-mgr2. Before, only an
# addressee of kind session counted as in the unit, so the script left it
# "outside the unit", exited 1 and carried nothing.
MGR=$(cd "$T/coord" && koto session anchor open --harness-session mgr2 --source startup 2>"$T/anchor.err") \
    || fail "anchor open mgr2: $(cat "$T/anchor.err")"
APFX=$(printf '%s\n' "$MGR" | sed -n 's/^prefix=//p')
(cd "$T/coord" && koto session anchor open --harness-session wk2 --source startup \
    --dispatched-by anchor-mgr2 ${APFX:+--dispatcher-prefix "$APFX"}) >"$T/wk2.out" 2>"$T/anchor.err" \
    || fail "anchor open wk2: $(cat "$T/anchor.err")"
WPFX=$(sed -n 's/^prefix=//p' "$T/wk2.out")
(cd "$T/coord" && koto session anchor open --harness-session sub2 --source startup \
    --dispatched-by anchor-wk2 ${WPFX:+--dispatcher-prefix "$WPFX"}) >/dev/null 2>"$T/anchor.err" \
    || fail "anchor open sub2: $(cat "$T/anchor.err")"
raise anchor-sub2 sub2 "Which queue should the nightly jobs use?" || finish
Q9=$QID
[ "$(koto decisions history "$Q9" | jq -r '"\(.addressee.kind):\(.addressee.name // .addressee.handle)"')" = anchor:anchor-wk2 ] \
    || fail "anchor-sub2's question doesn't wait on anchor:anchor-wk2: $(koto decisions history "$Q9" | jq -c .addressee)"
KOTO=koto bash "$TQ" --to anchor-mgr2 --reason "$REASON" anchor-wk2 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
if [ "$RC" -eq 0 ] && grep -qxF "carried $Q9 to anchor:anchor-mgr2" "$T/tq.out" \
    && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: done 1 carried" ]; then
    pass "retiring anchor-wk2 carries the question waiting on anchor:anchor-wk2 to anchor:anchor-mgr2"
else
    fail "teardown-questions on anchor-wk2 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
fi

# --- a carry that fails partway -----------------------------------------------

raise w5 paging "Should the nightly jobs page the on-call engineer?" --to session:peer || finish
Q7=$QID
raise w5 posting "Should the nightly jobs post to the team channel?" --to session:peer || finish
Q8=$QID
# The stand-in passes every call to koto, but refuses the carry of Q8's
# decision id as koto refuses one outside the tree, writing nothing.
cat >"$T/bin/koto" <<EOF
#!/usr/bin/env bash
if [ "\$1 \$2" = "decisions carry" ]; then
    for last in "\$@"; do :; done
    if [ "\$last" = "${Q8##*/}" ]; then
        echo '{"code":"recipient_outside_tree","command":"decisions carry","error":"stand-in refusal; nothing was written"}'
        exit 2
    fi
fi
exec koto "\$@"
EOF
chmod +x "$T/bin/koto"
koto decisions history "$Q8" >"$T/before.json" 2>"$T/history.err" || fail "history of $Q8: $(cat "$T/history.err")"
KOTO="$T/bin/koto" bash "$TQ" --to coord --reason "$REASON" w5 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
koto decisions history "$Q8" >"$T/after.json" 2>"$T/history.err"
if [ "$RC" -eq 1 ] && grep -qxF "carried $Q7 to session:coord" "$T/tq.out" \
    && grep -qF "left $Q8 waiting on session:peer: koto refused the carry to session:coord: recipient_outside_tree" "$T/tq.out" \
    && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: refused: could not carry $Q8 to session:coord; carried before it: $Q7" ]; then
    pass "a carry that fails partway refuses (exit 1), naming the question it couldn't carry and the one carried before it"
else
    fail "teardown-questions with a failing carry exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
fi
cmp -s "$T/before.json" "$T/after.json" && pass "  ... and $Q8's koto history is unchanged" \
    || fail "$Q8's history changed: $(diff "$T/before.json" "$T/after.json")"
carried_to "$Q7" coord && pass "  ... while $Q7's carry stands" || fail "$Q7 after the partial run: $(cat "$T/history.json")"

# --- what can't be told refuses before any write ------------------------------

# w6 raises one good question waiting on peer and one to the owner. Each case
# runs a stand-in that passes every call to koto and changes one answer: the
# owner's question as `open --at` lists it, or the read of the owner's list.
# The stand-in logs every carry, and none may be tried.
raise w6 shard "How many shards should the nightly jobs use?" --to session:peer || finish
QS=$QID
raise w6 region "Which region should the nightly jobs run in?" --to person:owner || finish
QP=$QID
history_of "$QS" "$T/s.before"
history_of "$QP" "$T/p.before"
cat >"$T/bin/koto" <<EOF
#!/usr/bin/env bash
case "\$1 \$2 \$3" in
    "decisions carry "*) echo "\$*" >>"$T/carries" ;;
    "decisions open --at") [ -z "\$AT_EDIT" ] || { koto "\$@" | jq -c --arg q "$QP" "\$AT_EDIT"; exit; } ;;
    "decisions open --person") [ -z "\$LIST_SAYS" ] || { printf '%s\n' "\$LIST_SAYS"; exit "\$LIST_RC"; } ;;
esac
exec koto "\$@"
EOF
# refuses <label> <open --at edit> <--person answer> <its exit> <words the output holds>
refuses() {
    : >"$T/carries"
    AT_EDIT=$2 LIST_SAYS=$3 LIST_RC=$4 KOTO="$T/bin/koto" bash "$TQ" --to coord --reason "$REASON" w6 >"$T/tq.out" 2>"$T/tq.err"
    RC=$?
    history_of "$QS" "$T/s.after"
    history_of "$QP" "$T/p.after"
    if [ "$RC" -eq 1 ] && grep -qF -- "$5" "$T/tq.out" && [ ! -s "$T/carries" ] \
        && grep -q "^teardown-questions: refused: .*nothing was carried: $QP\$" <<<"$(tail -n 1 "$T/tq.out")" \
        && cmp -s "$T/s.before" "$T/s.after" && cmp -s "$T/p.before" "$T/p.after"; then
        pass "$1: refuses, names the question and carries nothing, the good question included"
    else
        fail "$1 exited $RC: $(cat "$T/tq.out" "$T/tq.err" "$T/carries")"
    fi
}
edit() { printf '.questions |= map(if .identity == $q then %s else . end)' "$1"; }
LIST=$(koto decisions open --person owner)
refuses "an addressee of a kind the script doesn't know" "$(edit '.addressee = {kind: "team", name: "peer", typed: true}')" "" 0 "left $QP waiting on team:peer: "
refuses "one of the unit's sessions under an unknown kind" "$(edit '.addressee = {kind: "team", name: "w6", typed: true}')" "" 0 "left $QP waiting on team:w6: "
refuses "a person with no handle" "$(edit '.addressee = {kind: "person", typed: true}')" "" 0 "can't be read"
refuses "a session with no name" "$(edit '.addressee = {kind: "session", name: "", typed: true}')" "" 0 "can't be read"
refuses "an addressee that is a bare word" "$(edit '.addressee = "owner"')" "" 0 "can't be read"
refuses "no addressee at all" "$(edit 'del(.addressee)')" "" 0 "can't be read"
refuses "a read of the person's list that fails" "" '{"error":{"code":"read_deadline"}}' 4 "can't tell"
refuses "a read of the person's list that fails after printing it" "" "$LIST" 4 "can't tell"
refuses "a person's list with something unread" "" "$(printf '%s' "$LIST" | jq -c '.unread = ["w9"]')" 0 "can't tell"
refuses "a person's list that holds no question list" "" '{"v":1}' 0 "can't tell"
refuses "a person's list without the question" "" '{"person":"owner","questions":[],"v":1}' 0 "isn't on that person's list"
AT_EDIT='' LIST_SAYS='' LIST_RC=0 KOTO="$T/bin/koto" bash "$TQ" --to coord --reason "$REASON" w6 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
ended && pass "with koto's own answers w6's two questions go the usual way" \
    || fail "teardown-questions on w6 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"

# --- raised below the unit, by a session outside it ---------------------------

raise w7 sort "Which order should the nightly jobs run in?" --to session:peer || finish
QS=$QID
raise w7sub below "Which jobs may be skipped?" --to person:owner || finish
QP=$QID
history_of "$QS" "$T/s.before"
KOTO=koto bash "$TQ" --to coord --reason "$REASON" w7 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
history_of "$QS" "$T/s.after"
[ "$RC" -eq 1 ] && grep -qF "left $QP waiting on person:owner: raised by w7sub, outside the unit" "$T/tq.out" \
    && cmp -s "$T/s.before" "$T/s.after" && on_list "$QP" \
    && pass "a question to the owner raised by w7sub, below w7 but outside the unit, refuses with nothing carried" \
    || fail "teardown-questions on w7 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"

finish
