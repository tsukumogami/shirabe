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
#   a question that moves while the script runs: passed up to the owner before
#     its carry, or while it waits on the dispatcher, it isn't carried (exit
#     1) and the next run leaves it with the owner; passed up as koto carries it, the script refuses (exit 1) naming
#     it and the owner, and so does every later run, also once another carry
#     has moved it on, until the dispatcher passes it back up
#   a pass-up to the owner in a file koto can't read, or not as a pass-up:
#     refuses (exit 1) with nothing carried, and the next run leaves the
#     question with the owner once the file reads again
#   a question the owner answered is named as answered while no run cites the
#     answer, also when the answer came between a refused run and the next
#   two listings that disagree on a question's holder, and a read of the
#     raised questions or of a history that fails, refuse (exit 1) with
#     nothing carried; a history that can't be read right after the carry
#     refuses too, and so does a carry koto stored without counting it
#   a question a session settled isn't named as answered by a person
#   a question raised below the unit by a session outside it, waiting on
#     person:owner, isn't the unit's: refuses (exit 1) with nothing carried,
#     and so it does once a carry has taken it from the owner to the unit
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
#   a question to the owner that koto doesn't list at coord: its run is linked
#     to coord, once, and coord then lists it, for a run with no dispatcher,
#     one held by an anchor, one below another run of the unit (that run gets
#     the link) and one started with --parent (it gets the link itself). A run
#     another run dispatched and a question asked in an anchor refuse (exit 1)
#     with nothing linked or carried, and pass once the owner has answered. So
#     do a link that fails, one that doesn't bring the question to coord's
#     list, and a read of that list that fails or is partial
#   a question's file koto drops, whichever required field is gone or wrong,
#     and one with no recipient: refuses (exit 1) naming the session and the
#     file, with nothing carried; so does a damaged file in a session that
#     passed a question up, a listing of a session's decisions that fails, is
#     killed or too slow, isn't whole or says something was left out, and a
#     limit that can't be set. koto's hints about how it searched, what a
#     replaced session leaves and a file without koto's optional fields don't
#     refuse
#   a carry whose `from` is a session though the owner had the question by
#     then refuses, and so do runs that name each other as dispatcher
#   a list the script can't write, at its start or partway, refuses (exit 1)
#     naming it; so does each read of koto that is killed or over its limit,
#     naming the read, listings that are too slow together, naming the session
#     they had reached, and a limit for them that can't be set. Nothing is
#     linked or carried, and the same unit then passes
#   the limit for all reads holds until the first link or carry: over the read
#     right before the first carry when there's nothing to link, and over every
#     read when there's nothing to write
#   a damaged pass-up beside a question the owner answered: the refusal names
#     the session and the file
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
mkdir -p "$HOME" "$T/coord" "$T/other" "$T/w1" "$T/w2" "$T/w3" "$T/w3b" "$T/w4" "$T/w5" "$T/w6" "$T/w7" "$T/w7sub" "$T/w8" "$T/w9" "$T/w10" "$T/w11" "$T/w12" "$T/peer" "$T/bin" \
    "$T/lone" "$T/held" "$T/top" "$T/below" "$T/par" "$T/child" "$T/apart" "$T/stuck" "$T/seen" "$T/good" "$T/good2" "$T/failed-after" "$T/partial-after"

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
start w8 --dispatched-by coord
start w9 --dispatched-by coord
start w10 --dispatched-by coord
start w11 --dispatched-by w10
start w12 --dispatched-by coord
start peer --dispatched-by coord

# --- four questions ----------------------------------------------------------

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
    && grep -qxF "left $QA waiting on person:owner: $STAYS" "$T/tq.out" \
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
    "decisions open --person="*) [ -z "\$LIST_SAYS" ] || { printf '%s\n' "\$LIST_SAYS"; exit "\$LIST_RC"; } ;;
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
refuses "a person whose handle starts with a dash, not on the list of that name" "$(edit '.addressee = {kind: "person", handle: "-x", typed: true}')" "" 0 "isn't on that person's list (koto decisions open --person=-x)"
refuses "a read of the person's list that fails" "" '{"error":{"code":"read_deadline"}}' 4 "can't tell"
refuses "a read of the person's list that fails after printing it" "" "$LIST" 4 "can't tell"
refuses "a person's list with something unread" "" "$(printf '%s' "$LIST" | jq -c '.unread = ["w9"]')" 0 "can't tell"
refuses "a person's list that holds no question list" "" '{"v":1}' 0 "can't tell"
refuses "a person's list without the question" "" '{"person":"owner","questions":[],"v":1}' 0 "isn't on that person's list"
AT_EDIT='' LIST_SAYS='' LIST_RC=0 KOTO="$T/bin/koto" bash "$TQ" --to coord --reason "$REASON" w6 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
ended && pass "with koto's own answers w6's two questions go the usual way" \
    || fail "teardown-questions on w6 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"

# --- a question that moves while the script runs -------------------------------

# passup <session> <raiser> <identity>: <session>, which holds the question or
# raised it, passes it up to the owner in the real koto. race stands in for
# koto: right before the first call named by RACE_AT it runs passup on RACE_Q
# as RACE_BY, then hands every call to koto.
cat >"$T/bin/passup" <<'EOF'
#!/usr/bin/env bash
a=$(koto decisions record "$1" --kind judgment --outcome settled --subject what=pass-up --subject result=undecided \
    --by session --basis "$2:${3##*/}" | jq -r .id)
koto decisions readdress --in "$1" --to person:owner --reason "for the owner" --by=session --basis "$1:$a" -- "$2" "${3##*/}"
EOF
cat >"$T/bin/race" <<EOF
#!/usr/bin/env bash
if [ "\$1 \$2" = "\$RACE_AT" ] && [ ! -e "$T/raced" ]; then
    : >"$T/raced"
    "$T/bin/passup" "\$RACE_BY" "\$RACE_BY" "\$RACE_Q" >"$T/passup.out" 2>&1 || echo "passup failed" >>"$T/passup.out"
fi
exec koto "\$@"
EOF
chmod +x "$T/bin/passup" "$T/bin/race"

raise w8 proxy "Which proxy should the nightly jobs use?" || finish
QS=$QID
rm -f "$T/raced"
RACE_AT="session origin" RACE_BY=w8 RACE_Q=$QS KOTO="$T/bin/race" bash "$TQ" --to coord --reason "$REASON" w8 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
[ "$RC" -eq 1 ] && on_list "$QS" && grep -qF "left $QS waiting on person:owner: it waited on session:coord when this pass read it" "$T/tq.out" \
    && pass "a question waiting on coord, passed up to the owner after the script read it, refuses instead of being named as coord's" \
    || fail "a question passed up from coord, exit $RC: $(cat "$T/tq.out" "$T/tq.err" "$T/passup.out")"
rm -f "$T/raced"
raise w8 mirror "Which mirror should the nightly jobs read from?" --to session:peer || finish
QS=$QID
RACE_AT="session origin" RACE_BY=w8 RACE_Q=$QS KOTO="$T/bin/race" bash "$TQ" --to coord --reason "$REASON" w8 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
history_of "$QS" "$T/history.json"
[ "$RC" -eq 1 ] && on_list "$QS" && jq -e '[.entries[] | select(.entry == "carried")] == []' "$T/history.json" >/dev/null \
    && grep -qF "left $QS waiting on person:owner: it waited on session:peer when this pass read it" "$T/tq.out" \
    && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: refused: could not carry $QS to session:coord; carried before it: none" ] \
    && pass "a question passed up to the owner after the script read it isn't carried: refuses, and it stays on the owner's list" \
    || fail "a question passed up before its carry, exit $RC: $(cat "$T/tq.out" "$T/tq.err" "$T/passup.out")"
KOTO=koto bash "$TQ" --to coord --reason "$REASON" w8 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
[ "$RC" -eq 0 ] && grep -qxF "left $QS waiting on person:owner: $STAYS" "$T/tq.out" && on_list "$QS" \
    && pass "  ... and the next run leaves it with the owner" || fail "the run after it exited $RC: $(cat "$T/tq.out" "$T/tq.err")"

# A pass-up whose file koto can't read: koto then lists the question at its
# first holder, and only its history says something went unread. A second
# session question beside it isn't carried either. With the folder of those
# files closed koto lists none of the session's questions.
mkdir "$T/torn"
start torn --dispatched-by coord
raise torn index "Which index should the nightly jobs rebuild?" --to session:peer || finish
Q8=$QID
raise torn region "Which region should the nightly jobs run in?" --to session:peer || finish
QS=$QID
"$T/bin/passup" torn torn "$QS" >"$T/passup.out" 2>&1
AREA="$(koto session dir torn)/ctx/koto/aimed"
UPF=$(ls -d "$AREA/${QS%/*}"/*)
on_list "$QS" && [ -f "$UPF" ] || fail "torn passing $QS up: $(cat "$T/passup.out")"
history_of "$QS" "$T/u.before"
history_of "$Q8" "$T/s.before"
cp "$UPF" "$T/up.saved"
for how in cut mode object folder; do
    case "$how" in
        cut) head -c 200 "$T/up.saved" >"$T/up.new"; chmod u+w "$UPF"; cat "$T/up.new" >"$UPF" ;;
        mode) chmod 000 "$UPF" ;;
        object) chmod u+w "$UPF"; echo '{}' >"$UPF" ;;
        folder) chmod 000 "$AREA" ;;
    esac
    KOTO=koto bash "$TQ" --to coord --reason "$REASON" torn >"$T/tq.out" 2>"$T/tq.err"
    RC=$?
    chmod u+rwx "$AREA"
    chmod u+rw "$UPF"
    cat "$T/up.saved" >"$UPF"
    history_of "$QS" "$T/u.after"
    history_of "$Q8" "$T/s.after"
    if [ "$how" = folder ]; then
        [ "$RC" -eq 1 ] && tail -n 1 "$T/tq.out" | grep -qF "koto can't read 1 decision(s) of torn (no id: "
    else
        [ "$RC" -eq 1 ] && grep -qF "left $QS waiting on session:peer: koto can't read an entry about it" "$T/tq.out"
    fi && cmp -s "$T/u.before" "$T/u.after" && cmp -s "$T/s.before" "$T/s.after" && on_list "$QS" \
        && pass "a question passed up to the owner in a file koto can't read ($how): nothing is carried" \
        || fail "a pass-up koto can't read ($how), exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
done
KOTO=koto bash "$TQ" --to coord --reason "$REASON" torn >"$T/tq.out" 2>"$T/tq.err"
RC=$?
[ "$RC" -eq 0 ] && grep -qxF "left $QS waiting on person:owner: $STAYS" "$T/tq.out" && on_list "$QS" && carried_to "$Q8" coord \
    && pass "  ... and once it reads again, the run leaves it with the owner and carries the other" \
    || fail "torn, reading again, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"

# Passed up between the script's last look and koto's own carry: koto takes
# the question from the owner, and its history says so afterwards.
raise w9 image "Which image should the nightly jobs start from?" --to session:peer || finish
QS=$QID
raise w9 zone "Which time zone should the nightly jobs use?" --to session:peer || finish
Q8=$QID
rm -f "$T/raced"
RACE_AT="decisions carry" RACE_BY=w9 RACE_Q=$QS KOTO="$T/bin/race" bash "$TQ" --to coord --reason "$REASON" w9 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
history_of "$QS" "$T/history.json"
jq -e '[.entries[] | select(.entry == "carried") | .from] == ["person:owner"]' "$T/history.json" >/dev/null \
    || fail "the race didn't take the question from the owner: $(cat "$T/history.json" "$T/passup.out")"
[ "$RC" -eq 1 ] && case "$(tail -n 1 "$T/tq.out")" in "teardown-questions: refused: $QS waited on person:owner when it was carried to session:coord"*) true ;; *) false ;; esac \
    && grep -q "^left $Q8 waiting on session:peer: not tried" "$T/tq.out" \
    && pass "a carry that took a question from the owner refuses, naming the question and the owner" \
    || fail "a carry from the owner exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
history_of "$Q8" "$T/s.before"
KOTO=koto bash "$TQ" --to coord --reason "$REASON" w9 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
history_of "$Q8" "$T/s.after"
[ "$RC" -eq 1 ] && grep -qF "left $QS waiting on session:coord: a carry took it from person:owner" "$T/tq.out" \
    && cmp -s "$T/s.before" "$T/s.after" \
    && pass "  ... and so does the next run, before it carries anything" || fail "the run after a carry from the owner exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
"$SHIRABE" question settle "$QS" --in coord --chosen cron --reason "coord keeps the jobs on cron" >"$T/settle.out" 2>"$T/settle.err"
RC=$?
[ "$RC" -ne 0 ] && jq -e '.error.carried_from == "person:owner"' "$T/settle.out" >/dev/null \
    && pass "  ... and coord can't settle it as its own: shirabe says it was carried from the owner" \
    || fail "coord's settle of $QS exited $RC: $(cat "$T/settle.out" "$T/settle.err")"
# A later carry, as when the coordinator's own run is replaced, doesn't hide
# it: neither at another session nor back at the dispatcher.
for to in peer coord; do
    BACK="pass it back up to them, then run the teardown again"
    [ "$to" = coord ] || BACK="carry it to session:coord with koto decisions carry, $BACK"
    koto decisions carry --in w9 --to "session:$to" --reason "the run was replaced" --by=session -- w9 "${QS##*/}" >"$T/move.out" 2>&1
    jq -e '.counts == true' "$T/move.out" >/dev/null || fail "moving $QS to $to: $(cat "$T/move.out")"
    KOTO=koto bash "$TQ" --to coord --reason "$REASON" w9 >"$T/tq.out" 2>"$T/tq.err"
    RC=$?
    history_of "$Q8" "$T/s.after"
    [ "$RC" -eq 1 ] && grep -qF "left $QS waiting on session:$to: a carry took it from person:owner; $BACK" "$T/tq.out" \
        && ! grep -q '^carried ' "$T/tq.out" && cmp -s "$T/s.before" "$T/s.after" \
        && pass "  ... and still when another carry has moved it to $to since" \
        || fail "the run after a later carry to $to exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
done
# Nor does a pass-up koto doesn't count, or one to a session: a stand-in adds
# the entry to the history koto prints.
cat >"$T/bin/added" <<EOF
#!/usr/bin/env bash
[ "\$1 \$2 \$3" = "decisions history $QS" ] || exec koto "\$@"
koto "\$@" | jq -c --argjson e "\$ENTRY" '.entries += [\$e]'
EOF
chmod +x "$T/bin/added"
for e in '{"entry":"pass-up","counted":false,"recipient":{"kind":"person","handle":"owner"}}' \
    '{"entry":"pass-up","counted":true,"recipient":{"kind":"session","name":"coord"}}'; do
    ENTRY=$e KOTO="$T/bin/added" bash "$TQ" --to coord --reason "$REASON" w9 >"$T/tq.out" 2>"$T/tq.err"
    RC=$?
    history_of "$Q8" "$T/s.after"
    [ "$RC" -eq 1 ] && grep -qF "left $QS waiting on session:coord: a carry took it from person:owner" "$T/tq.out" \
        && ! grep -q '^carried ' "$T/tq.out" && cmp -s "$T/s.before" "$T/s.after" \
        && pass "  ... and still with a later $e" || fail "the run with $e exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
done
A=$("$SHIRABE" question attempt --in coord --what "which image the nightly jobs start from" --result undecided \
    --ground reserved-step --basis "w9:${QS##*/}" 2>"$T/passup.err" | tee "$T/passup.out" | jq -r '.id // .attempt.id // empty')
"$SHIRABE" question pass-up "$QS" --in coord --to person:owner --ground reserved-step --attempt "$A" >>"$T/passup.out" 2>>"$T/passup.err" \
    || fail "coord passing $QS back up: $(cat "$T/passup.out" "$T/passup.err")"
KOTO=koto bash "$TQ" --to coord --reason "$REASON" w9 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
[ "$RC" -eq 0 ] && grep -qxF "left $QS waiting on person:owner: $STAYS" "$T/tq.out" && on_list "$QS" && carried_to "$Q8" coord \
    && pass "  ... until coord passes it back up: the next run leaves it with the owner and carries the other" \
    || fail "the run after the pass-up exited $RC: $(cat "$T/tq.out" "$T/tq.err")"

# --- answered by a person before the script reads it ---------------------------

# w11 is dispatched by w10, so both list w11's questions. The owner has
# answered one w10 raised; no run cites the answer.
app_ask w10 "Which jobs may stop first?" "imports" "exports" || { fail "$APP_WHY"; finish; }
QA=$AQI
app_give w10 "imports" || fail "the owner's answer to $QA: $APP_WHY"
# Among persons shirabe raises to the owner only, so this one is koto's own.
A=$(koto decisions record w10 --kind judgment --outcome settled --subject what=quota --subject result=undecided --by session | jq -r .id)
koto decisions record w10 --kind escalate --outcome escalated --subject question=quota --subject label=quota \
    --subject text="Which quota should the nightly jobs get?" --subject recipient=person:alice --subject need=decision \
    --basis "w10:$A" --need-file "$T/app-need.json" --by session >"$T/alice.out" 2>&1
koto decisions open --at w10 >"$T/alice.json" 2>>"$T/alice.out"
QP=$(jq -r '.questions[] | select(.addressee.handle == "alice") | .identity' "$T/alice.json")
[ -n "$QP" ] || { fail "a question to alice: $(cat "$T/alice.out")"; finish; }
KOTO=koto bash "$TQ" --to coord --reason "$REASON" w10 w11 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
[ "$RC" -eq 0 ] && grep -qxF "answered $QA by person:owner: no run has used the answer" "$T/tq.out" \
    && [ "$(grep -c '^answered ' "$T/tq.out")" = 1 ] \
    && pass "a question the owner answered, its answer used by no run, is named" \
    || fail "teardown-questions on w10 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
grep -qxF "left $QP waiting on person:alice: $STAYS" "$T/tq.out" \
    && pass "a question to another person than the owner is checked on that person's list and stays there" \
    || fail "w10's question to alice: $(cat "$T/tq.out" "$T/tq.err")"
koto decisions record w10 --kind judgment --outcome settled --subject what="the first jobs to stop" --by session \
    --basis "w10:$AA" >"$T/cite.out" 2>&1 || fail "w10 citing $AA: $(cat "$T/cite.out")"
KOTO=koto bash "$TQ" --to coord --reason "$REASON" w10 w11 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
[ "$RC" -eq 0 ] && ! grep -q '^answered ' "$T/tq.out" \
    && pass "  ... and once a run cites the answer it isn't" || fail "w10 with the answer cited exited $RC: $(cat "$T/tq.out" "$T/tq.err")"

# The answer comes between the script's read of the open questions and its
# check of the owner's list: that run refuses, and the next one names it.
app_ask w10 "Which jobs may start first?" "imports" "exports" || { fail "$APP_WHY"; finish; }
QA=$AQI
rm -f "$T/raced"
cat >"$T/bin/koto" <<EOF
#!/usr/bin/env bash
if [ "\$1 \$2" = "session origin" ] && [ ! -e "$T/raced" ]; then
    : >"$T/raced"
    env -u CLAUDE_CODE_SESSION_ID -u KOTO_ANCHOR koto decisions answer w10 "$AQ" --by person:owner --program desk-app --option exports >"$T/give.out" 2>&1
fi
exec koto "\$@"
EOF
KOTO="$T/bin/koto" bash "$TQ" --to coord --reason "$REASON" w10 w11 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
[ "$RC" -eq 1 ] && grep -qF "left $QA waiting on person:owner: it isn't on that person's list" "$T/tq.out" \
    || fail "an answer between the two reads exited $RC: $(cat "$T/tq.out" "$T/tq.err" "$T/give.out")"
KOTO=koto bash "$TQ" --to coord --reason "$REASON" w10 w11 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
[ "$RC" -eq 0 ] && grep -qxF "answered $QA by person:owner: no run has used the answer" "$T/tq.out" \
    && pass "a question answered between a refused run and the next is named by the next" \
    || fail "the run after the answer exited $RC: $(cat "$T/tq.out" "$T/tq.err")"

# --- reads that fail or disagree ----------------------------------------------

raise w11 depth "How deep should the nightly backups go?" --to session:peer || finish
QS=$QID
history_of "$QS" "$T/s.before"
# The stand-in changes what one read says, as SAYS names it: the holder w11's
# own listing gives, the read of the raised questions, or a history.
cat >"$T/bin/koto" <<EOF
#!/usr/bin/env bash
case "\$SAYS \$1 \$2 \$3 \$4" in
    "holder decisions open --at w11") koto "\$@" | jq -c --arg q "$QS" '.questions |= map(if .identity == \$q then .addressee = {kind: "person", handle: "owner", typed: true} else . end)'; exit ;;
    "raised decisions raised "*|"history decisions history "*) echo '{"error":{"code":"read_deadline"}}'; exit 4 ;;
esac
exec koto "\$@"
EOF
# unread <label> <SAYS> <words the output holds>
unread() {
    SAYS=$2 KOTO="$T/bin/koto" bash "$TQ" --to coord --reason "$REASON" w10 w11 >"$T/tq.out" 2>"$T/tq.err"
    RC=$?
    history_of "$QS" "$T/s.after"
    [ "$RC" -eq 1 ] && grep -qF -- "$3" "$T/tq.out" && cmp -s "$T/s.before" "$T/s.after" \
        && pass "$1: refuses and carries nothing" || fail "$1 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
}
unread "two listings that disagree on who a question waits on" holder "left $QS waiting on person:owner or session:peer: koto's listings disagree"
unread "a read of the raised questions that fails" raised "koto decisions raised w10 failed"
unread "an answered question's history that can't be read" history "refused: koto decisions history"

# w12 has no answered question, so the script reads a history only to follow an
# open one: before any write, right before its carry and right after it. The
# stand-in fails the read numbered NTH of READ_Q's history, in the way HOW says,
# or stores the carry without counting it.
raise w12 rotate "Which host should the nightly jobs rotate to?" --to session:peer || finish
QS=$QID
raise w12 lock "Which lock should the nightly jobs take?" || finish
QD=$QID
history_of "$QS" "$T/s.before"
cat >"$T/bin/koto" <<EOF
#!/usr/bin/env bash
case "\$1 \$2" in
    "decisions history")
        if [ "\$3" = "\$READ_Q" ]; then
            echo x >>"$T/reads"
            [ "\$(grep -c x "$T/reads")" != "\$NTH" ] || case "\${HOW:-}" in
                slow) sleep 20 ;;
                killed) kill -KILL \$\$ ;;
                *) echo '{"error":{"code":"read_deadline"}}'; exit 4 ;;
            esac
        fi ;;
    "decisions carry") [ "\$NTH" != uncounted ] || { echo '{"counts":false,"anomaly":{"reason":"made up"}}'; exit; } ;;
esac
exec koto "\$@"
EOF
# nth <NTH> <READ_Q>: runs the script on w12 behind that stand-in
nth() {
    : >"$T/reads"
    NTH=$1 READ_Q=$2 KOTO="$T/bin/koto" bash "$TQ" --to coord --reason "$REASON" w12 >"$T/tq.out" 2>"$T/tq.err"
    RC=$?
    history_of "$QS" "$T/s.after"
}
for q in "$QD" "$QS"; do
    nth 1 "$q"
    [ "$RC" -eq 1 ] && grep -qF "left $q waiting on session:" "$T/tq.out" && grep -qF "koto decisions history $q failed" "$T/tq.out" \
        && case "$(tail -n 1 "$T/tq.out")" in *"nothing was carried: $q") true ;; *) false ;; esac && cmp -s "$T/s.before" "$T/s.after" \
        && pass "an open question's history that can't be read ($q) refuses with nothing carried" \
        || fail "the first history read of $q failing, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
done
nth 2 "$QS"
[ "$RC" -eq 1 ] && grep -qF "could not carry $QS to session:coord; carried before it: none" "$T/tq.out" && cmp -s "$T/s.before" "$T/s.after" \
    && pass "  ... and when it can't be read right before the carry, the question isn't carried" \
    || fail "the history read before the carry failing, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
for how in slow killed; do
    case "$how" in slow) words="took longer than 3 seconds and was stopped" ;; *) words="was killed" ;; esac
    HOW=$how TEARDOWN_LIST_SECS=3 nth 2 "$QS"
    [ "$RC" -eq 1 ] && grep -qF "left $QS waiting on session:peer: koto decisions history $QS $words" "$T/tq.out" && cmp -s "$T/s.before" "$T/s.after" \
        && pass "  ... nor when that read is $how, and the question's line says why" \
        || fail "the history read before the carry, $how, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
done
# The limit for all reads holds until the first write. w12 has nothing to link,
# so that is the carry, and the read right before it still counts.
HOW=slow TEARDOWN_READS_SECS=15 nth 2 "$QS"
[ "$RC" -eq 1 ] && grep -qF "left $QS waiting on session:peer: koto decisions history $QS was stopped when the 15 seconds for all of koto's reads were over" "$T/tq.out" \
    && grep -qF "could not carry $QS to session:coord; carried before it: none" "$T/tq.out" && cmp -s "$T/s.before" "$T/s.after" \
    && pass "with nothing to link, the history read right before the first carry has the limit for all reads too" \
    || fail "the read before the first carry past the limit for all reads, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
nth uncounted "$QS"
[ "$RC" -eq 1 ] && grep -qF "left $QS waiting on session:peer: koto stored the carry in coord without counting it (made up)" "$T/tq.out" \
    && ! grep -q '^carried ' "$T/tq.out" \
    && pass "a carry koto stored without counting it refuses" || fail "an uncounted carry, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
nth 3 "$QS"
[ "$RC" -eq 1 ] && carried_to "$QS" coord \
    && grep -qF "refused: $QS was carried to session:coord, and koto's history of it can't be read afterwards" "$T/tq.out" \
    && pass "a history that can't be read right after the carry refuses, saying the carry stands" \
    || fail "the history read after the carry failing, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
# Both of w12's questions wait on coord now, so there is nothing to write, and
# the limit for all reads holds to the end.
HOW=slow TEARDOWN_READS_SECS=15 nth 2 "$QD"
[ "$RC" -eq 1 ] && grep -qF "left $QD waiting on session:coord: koto decisions history $QD was stopped when the 15 seconds for all of koto's reads were over" "$T/tq.out" \
    && ! grep -q '^carried ' "$T/tq.out" \
    && pass "  ... and with nothing to link or carry, every read has it" \
    || fail "a read past the limit for all reads with nothing to write, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
# The read after a carry has the limit of each read, and says when it was stopped or
# killed, in the last line, which the pass quotes.
for how in slow killed; do
    raise w12 "after-$how" "Which host should the $how jobs move to?" --to session:peer || finish
    case "$how" in slow) words="took longer than 3 seconds and was stopped" ;; *) words="was killed" ;; esac
    HOW=$how TEARDOWN_LIST_SECS=3 nth 3 "$QID"
    [ "$RC" -eq 1 ] && carried_to "$QID" coord \
        && case "$(tail -n 1 "$T/tq.out")" in *"refused: $QID was carried to session:coord, "*"koto decisions history $QID $words"*) true ;; *) false ;; esac \
        && pass "the history read right after the carry, $how: refuses saying why, and that the carry stands" \
        || fail "the history read after the carry, $how, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
done
"$SHIRABE" question settle "$QD" --in coord --chosen cron --reason "coord keeps the jobs on cron" >"$T/settle.out" 2>&1 || fail "settle of $QD: $(cat "$T/settle.out")"
KOTO=koto bash "$TQ" --to coord --reason "$REASON" w12 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
[ "$RC" -eq 0 ] && ! grep -qF "$QD" "$T/tq.out" \
    && pass "a question a session settled isn't named as answered by a person" \
    || fail "w12 after coord settled $QD, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"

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

# The same question, now taken from the owner by a carry to w7 itself.
koto decisions carry --in w7 --to session:w7 --reason "w7 takes its helper's question" --by=session -- w7sub "${QP##*/}" >"$T/move.out" 2>&1
jq -e '.counts == true' "$T/move.out" >/dev/null || fail "moving $QP to w7: $(cat "$T/move.out")"
KOTO=koto bash "$TQ" --to coord --reason "$REASON" w7 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
history_of "$QS" "$T/s.after"
[ "$RC" -eq 1 ] && grep -qF "left $QP waiting on session:w7: a carry took it from person:owner" "$T/tq.out" \
    && ! grep -q '^carried ' "$T/tq.out" && cmp -s "$T/s.before" "$T/s.after" \
    && pass "a question from outside the unit that a carry took from the owner to w7 refuses with nothing carried" \
    || fail "teardown-questions on w7 after that carry exited $RC: $(cat "$T/tq.out" "$T/tq.err")"

# --- a question koto doesn't list at the dispatcher ---------------------------

# at_coord <identity>: 0 when koto lists the question at coord
at_coord() {
    koto decisions open --at coord >"$T/at.json" 2>"$T/at.err" || return 1
    jq -e --arg q "$1" 'any(.questions[]; .identity == $q)' "$T/at.json" >/dev/null
}
# What the script links goes to $T/links. SAYS makes one step fail: the link
# itself, a link that says it worked and wrote nothing, the read of a run's
# dispatcher, or the read of coord's list, always or only after a link.
cat >"$T/bin/koto" <<EOF
#!/usr/bin/env bash
case "\$1 \$2 \$3 \$4" in "session link "*) echo "\$3 \$4 \$5" >>"$T/links" ;; esac
case "\$SAYS \$1 \$2 \$3 \$4" in
    "refused session link "*) echo '{"error":"made up"}'; exit 2 ;;
    "nothing session link "*) echo '{"written":true}'; exit ;;
    "origin session origin "*) echo '{"error":{"code":"read_deadline"}}'; exit 4 ;;
    "failed-after decisions open --at coord"|"partial-after decisions open --at coord") [ ! -s "$T/links" ] || SAYS=\${SAYS%-after} ;;
esac
case "\$SAYS \$1 \$2 \$3 \$4" in
    "failed decisions open --at coord") echo '{"error":{"code":"read_deadline"}}'; exit 4 ;;
    "partial decisions open --at coord") koto "\$@" | jq -c '. + {unread: [{session: "w1"}]}'; exit ;;
esac
exec koto "\$@"
EOF
# tq [SAYS=<step>] <session>...: the script on those sessions; RC its status
tq() {
    local says=
    case "$1" in SAYS=*) says=${1#SAYS=}; shift ;; esac
    : >"$T/links"
    SAYS=$says KOTO="$T/bin/koto" bash "$TQ" --to coord --reason "$REASON" "$@" >"$T/tq.out" 2>"$T/tq.err"
    RC=$?
}
under() { local a=$1; shift; KOTO_ANCHOR=$a "$@"; }
owner_asks() { app_ask "$1" "What should $1 do next?" "go on" "stop" || { fail "$APP_WHY"; finish; }; }

start lone
(cd "$T/coord" && koto session anchor open --harness-session cl4 --source startup) >/dev/null 2>"$T/anchor.err" \
    && (cd "$T/held" && koto session anchor open --harness-session wk4 --source startup --dispatched-by anchor-cl4) >/dev/null 2>"$T/anchor.err" \
    || fail "anchors for held: $(cat "$T/anchor.err")"
under anchor-wk4 start held
start top
start below --dispatched-by top
start par
start child --parent par
# linked <what> <run that asks> <run that gets the link> [more sessions]
linked() {
    local what=$1 s=$2 to=$3 q
    shift 3
    owner_asks "$s"
    q=$AQI
    at_coord "$q" && fail "$what: coord lists its question before the link, so this shows nothing"
    history_of "$q" "$T/q.before"
    tq "$s" "$@"
    history_of "$q" "$T/q.after"
    [ "$RC" -eq 0 ] && grep -qxF "left $q waiting on person:owner: $STAYS" "$T/tq.out" \
        && [ "$(cat "$T/links")" = "$to --dispatched-by coord" ] && at_coord "$q" && on_list "$q" && cmp -s "$T/q.before" "$T/q.after" \
        && pass "$what: $to is linked to coord, which then lists the question, still on the owner's list and unchanged" \
        || fail "$what, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"
    tq "$s" "$@"
    [ "$RC" -eq 0 ] && [ ! -s "$T/links" ] && pass "  ... and a second run links nothing" \
        || fail "$what, second run, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"
    app_give "$s" "go on" || fail "$what: $APP_WHY"
    "$SHIRABE" question pending --in coord >"$T/pending.json" 2>"$T/pending.err"
    jq -e --arg q "$q" 'any(.unseen[]?; .identity == $q)' "$T/pending.json" >/dev/null \
        && pass "  ... and the owner's answer shows at coord" || fail "$what: the answer isn't at coord: $(cat "$T/pending.json" "$T/pending.err")"
}
linked "a run with no dispatcher" lone lone
linked "a run held by an anchor" held held
linked "a run below another run of the unit" below top top
linked "a run started with --parent" child child par

# out_of_reach <what> <run that asks> <why>: the question can't be brought to
# coord. A question of the unit's to peer and a run that could be linked go
# with it, to show that nothing is carried or linked.
start good
owner_asks good
QG=$AQI
start seen --dispatched-by coord
raise seen sort2 "Which order should the reports go out in?" --to session:peer || finish
QS=$QID
history_of "$QS" "$T/s.before"
WAIT="wait for their answer, read it with koto decisions history"
out_of_reach() {
    owner_asks "$2"
    tq good "$2" seen
    history_of "$QS" "$T/s.after"
    [ "$RC" -eq 1 ] && grep -F "left $AQI waiting on person:owner: koto doesn't list it at coord" "$T/tq.out" | grep -F "$3" | grep -F "$WAIT $AQI, act on it, then run the teardown again" >/dev/null \
        && [ ! -s "$T/links" ] && cmp -s "$T/s.before" "$T/s.after" && on_list "$AQI" \
        && pass "$1: refuses with nothing linked or carried, saying why and what to do" \
        || fail "$1, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"
    app_give "$2" "go on" || fail "$1: $APP_WHY"
    tq "$2"
    [ "$RC" -eq 0 ] && grep -qxF "answered $AQI by person:owner: no run has used the answer" "$T/tq.out" \
        && pass "  ... and once the owner has answered, the next run passes and names the answer" \
        || fail "$1, after the answer, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
}
start apart --dispatched-by other
out_of_reach "a run another run dispatched" apart "its run apart belongs to another run, other"
out_of_reach "a question asked in an anchor" anchor-wk4 "it was asked in the anchor anchor-wk4"

start good2
owner_asks good2
tq good good2
[ "$RC" -eq 0 ] && [ "$(LC_ALL=C sort "$T/links")" = "$(printf '%s --dispatched-by coord\n' good good2)" ] && at_coord "$QG" && at_coord "$AQI" \
    && pass "two runs that both need a link: each is linked, and coord lists both questions" \
    || fail "good and good2, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"

# A step that fails; the question itself could be brought to coord.
# stopped <what> <SAYS> <words> <links made> [run]: the run is the one that
# asked last, stuck unless named.
stopped() {
    tq "SAYS=$2" "${5:-stuck}" seen
    history_of "$QS" "$T/s.after"
    [ "$RC" -eq 1 ] && grep -F "$AQI" "$T/tq.out" | grep -qF -- "$3" && [ "$(grep -c . "$T/links")" = "$4" ] \
        && cmp -s "$T/s.before" "$T/s.after" && on_list "$AQI" \
        && pass "$1: refuses with nothing carried" || fail "$1, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"
}
LIST="koto decisions open --at coord failed or gave a partial list"
for after in failed-after partial-after; do
    start "$after"
    owner_asks "$after"
    stopped "coord's list read after the link ($after)" "$after" "$LIST" 1 "$after"
done
start stuck
owner_asks stuck
stopped "a run's dispatcher can't be read" origin "koto session origin stuck failed" 0
stopped "coord's list can't be read" failed "$LIST" 0
stopped "coord's list is partial" partial "$LIST" 0
stopped "the link fails" refused "koto session link stuck --dispatched-by coord failed: made up" 1
stopped "the link doesn't bring the question to coord's list" nothing "koto still doesn't list it at coord" 1
tq stuck seen
[ "$RC" -eq 0 ] && [ "$(cat "$T/links")" = "stuck --dispatched-by coord" ] && at_coord "$AQI" && grep -qxF "carried $QS to session:coord" "$T/tq.out" \
    && pass "the run after those refusals makes the one link and carries the rest" \
    || fail "stuck after the refusals, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"

# --- a decision koto leaves out of its lists -----------------------------------

# hurt raises one question to the owner and one waiting on peer. koto's file
# of the first is changed in place: where koto then drops the question, only
# its versioned listing of hurt says so.
mkdir "$T/hurt" "$T/hurt2" "$T/way" "$T/loopa" "$T/loopb"
start hurt --dispatched-by coord
owner_asks hurt
QP=$AQI
raise hurt spool "Where should the nightly jobs spool?" --to session:peer || finish
QS=$QID
HF="$(koto session dir hurt)/ctx/koto/decisions/${QP##*/}"
[ -f "$HF" ] || { fail "hurt's question isn't in $HF"; finish; }
cp "$HF" "$T/hurt.saved"
chmod u+w "$HF"
history_of "$QS" "$T/s.before"
# held <words>: the run refused with those words last, and wrote nothing
held() {
    local last
    history_of "$QS" "$T/s.after"
    last=$(tail -n 1 "$T/tq.out")
    case "$last" in *"$1"*"; nothing was carried") ;; *) return 1 ;; esac
    [ "$RC" -eq 1 ] && ! grep -q '^carried ' "$T/tq.out" && [ ! -s "$T/links" ] && cmp -s "$T/s.before" "$T/s.after"
}
# lost <jq edit> <words the refusal holds>
lost() {
    jq -c "$1" "$T/hurt.saved" >"$HF"
    on_list "$QP" && fail "with $1 koto still lists the question, so this shows nothing"
    tq hurt
    held "$2" && pass "a question's file with $1: refuses, naming hurt and the file, with nothing carried" \
        || fail "a question's file with $1, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
}
UNREAD="koto can't read 1 decision(s) of hurt (${QP##*/}: "
NOBODY="koto has 1 question(s) or pass-up(s) of hurt (${QP##*/}) with no recipient"
for f in v id session time state log_seq kind outcome subject decider authority chain; do
    lost "del(.$f)" "$UNREAD"
done
for e in 'del(.session.id)' 'del(.session.name)' 'del(.decider.kind)' 'del(.decider.session)' 'del(.authority.kind)' 'del(.authority.grants)' 'del(.authority.run_mode)' 'del(.chain.links)' 'del(.chain.incomplete)' '.kind = ""' '.outcome = 5' '.subject = ""' '.decider.kind = 5' '.basis = "x"' '.evidence = "x"' '.written_by = 5'; do
    lost "$e" "$UNREAD"
done
for e in 'del(.subject.recipient)' '.subject.recipient = ""' '.subject.recipient = " "' '.subject.recipient = 5' '.subject.recipient = "person:"'; do
    lost "$e" "$NOBODY"
done

cat "$T/hurt.saved" >"$HF"

# The listing itself. The stand-in changes what koto answers for hurt, as
# LISTS says, and hands every other call to koto.
cat >"$T/bin/listing" <<'EOF'
#!/usr/bin/env bash
[ "$1 $2 $3" = "decisions list hurt" ] || exec koto "$@"
case "$LISTS" in
    format) exec koto decisions list hurt --format v9 ;;
    deadline) echo '{"error":{"code":"read_deadline","message":"the bucket was too slow"}}'; exit 4 ;;
    fails) echo '{"error":"made up"}'; exit 3 ;;
    killed) kill -KILL $$ ;;
    slow) sleep 20; exec koto "$@" ;;
    nothing) exit 0 ;;
    half) koto "$@" | head -c 200 ;;
    twice) koto "$@"; koto "$@" ;;
    other) echo '{"v":2,"decisions":[]}' ;;
    warns) koto "$@"; echo "koto: 1 entry was left out" >&2 ;;
    hint) koto "$@"; echo "koto: this bucket's index of aimed records isn't marked complete, so this read listed every session's aimed area" >&2 ;;
    slowhint) koto "$@"; echo "hint: cloud sync: looking this session up listed every workspace prefix in the bucket; made up" >&2 ;;
    replaced) koto "$@" | jq -c '.decisions += [{session: "hurt", id: null, status: "unreadable", reason: "replaced", detail: "the session was replaced"}]' ;;
    *) exec koto "$@" ;;
esac
EOF
chmod +x "$T/bin/listing"
# tl <LISTS> <session>...
tl() {
    local lists=$1
    shift
    : >"$T/links"
    LISTS=$lists KOTO="$T/bin/listing" bash "$TQ" --to coord --reason "$REASON" "$@" >"$T/tq.out" 2>"$T/tq.err"
    RC=$?
}
READ="koto decisions list hurt --format v1"
while IFS='|' read -r how words; do
    TEARDOWN_LIST_SECS=$([ "$how" = slow ] && echo 3 || echo 60) tl "$how" hurt
    held "$READ $words" && pass "koto's listing of hurt, $how: refuses with nothing carried, saying why" \
        || fail "koto's listing of hurt, $how, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
done <<'EOF'
format|isn't a command this koto knows (exit 2: --format takes v1)
deadline|ran into koto's own time limit (exit 4: the bucket was too slow)
fails|failed (exit 3: made up)
killed|was killed (exit 137)
slow|took longer than 3 seconds and was stopped (exit 124)
nothing|printed no list of decisions
half|printed no list of decisions
twice|printed no list of decisions
other|printed no list of decisions
warns|says something may be left out: koto: 1 entry was left out
EOF
for n in 0 111 1000 1.5 soon; do
    TEARDOWN_LIST_SECS=$n tl plain hurt
    [ "$RC" -eq 1 ] && grep -q '^teardown-questions: refused: TEARDOWN_LIST_SECS isn.t a number of seconds from 1 to 110' "$T/tq.out" \
        && pass "a limit of $n for koto's listing refuses" || fail "a limit of $n, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
done
mkdir "$T/nosleep"
for c in bash dirname jq mktemp rm cat koto; do ln -s "$(command -v "$c")" "$T/nosleep/$c"; done
PATH="$T/nosleep" KOTO=koto bash "$TQ" --to coord --reason "$REASON" hurt >"$T/tq.out" 2>"$T/tq.err"
RC=$?
[ "$RC" -eq 1 ] && [ "$(cat "$T/tq.out")" = "teardown-questions: refused: sleep is not on PATH, so koto's reads can't be given a time limit" ] \
    && pass "without sleep no limit can be set, and it refuses" || fail "without sleep, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"

# hurt2's question reached the owner through way, a session of nobody's unit:
# a damaged file in way counts too, whatever it held.
start way --dispatched-by coord
start hurt2 --dispatched-by coord
raise hurt2 through "Which route should the nightly jobs take?" --to session:way || finish
QP=$QID
"$T/bin/passup" way hurt2 "$QP" >"$T/passup.out" 2>&1
on_list "$QP" || fail "way passing $QP up: $(cat "$T/passup.out")"
raise way spare "Which spare should the nightly jobs use?" --to session:peer || finish
WF="$(koto session dir way)/ctx/koto/decisions/${QID##*/}"
cp "$WF" "$T/way.saved"
chmod u+w "$WF"
jq -c 'del(.state)' "$T/way.saved" >"$WF"
tq hurt2
[ "$RC" -eq 1 ] && [ ! -s "$T/links" ] && tail -n 1 "$T/tq.out" | grep -qF "koto can't read 1 decision(s) of way (${QID##*/}: " \
    && pass "a damaged file in the session that passed a question up refuses, naming that session" \
    || fail "a damaged file in way, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
cat "$T/way.saved" >"$WF"
tq hurt2
[ "$RC" -eq 0 ] && grep -qxF "left $QP waiting on person:owner: $STAYS" "$T/tq.out" \
    && pass "  ... and once it reads again the run leaves the question with the owner" || fail "hurt2 with way whole, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"

# A carry whose `from` is the session before, though the question had been
# passed up to the owner by then: only the entries before the carry say so.
cat >"$T/bin/added" <<EOF
#!/usr/bin/env bash
[ "\$1 \$2 \$3" = "decisions history $QS" ] || exec koto "\$@"
koto "\$@" | jq -c '.entries += [
    {entry: "pass-up", counted: true, session: "hurt", recipient: {kind: "person", handle: "owner"}},
    {entry: "carried", counted: true, session: "hurt", from: "session:peer", to: "session:peer"}]'
EOF
KOTO="$T/bin/added" bash "$TQ" --to coord --reason "$REASON" hurt >"$T/tq.out" 2>"$T/tq.err"
RC=$?
history_of "$QS" "$T/s.after"
[ "$RC" -eq 1 ] && grep -qF "left $QS waiting on session:peer: a carry took it from person:owner" "$T/tq.out" \
    && ! grep -q '^carried ' "$T/tq.out" && cmp -s "$T/s.before" "$T/s.after" \
    && pass "a carry that names a session as the holder, after a pass-up to the owner, counts as taken from the owner" \
    || fail "a carry after a pass-up it didn't see, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"

# The listing with either of koto's hints, one with what a replaced session
# leaves, and a file without the fields koto can do without. That file is
# today's with those fields taken out, not one an older koto wrote.
QP=$(jq -r '"\(.session.id)/\(.id)"' "$T/hurt.saved")
for how in hint slowhint replaced; do
    tl "$how" hurt
    [ "$RC" -eq 0 ] && grep -qxF "left $QP waiting on person:owner: $STAYS" "$T/tq.out" \
        && pass "koto's listing with its $how entry or line doesn't refuse" || fail "koto's listing, $how, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
done
carried_to "$QS" coord || fail "$QS after a whole listing: $(cat "$T/history.json")"
jq -c 'del(.written_by, .basis, .evidence, .authority.level, .subject.need, .subject.need_kind, .subject.packet, .subject.label)' "$T/hurt.saved" >"$HF"
tq hurt
[ "$RC" -eq 0 ] && grep -qxF "left $QP waiting on person:owner: $STAYS" "$T/tq.out" \
    && pass "a file without the fields koto can do without doesn't refuse" || fail "a file without them, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
cat "$T/hurt.saved" >"$HF"

# --- a list the script can't write, and a read that doesn't end ----------------

# full has something for each list the script keeps: a question the owner
# answered, one that waits on the owner and needs a link, and one to carry.
# made/mktemp gives the script $T/work as its folder, with a folder in the
# place of the list BLOCK names, so nothing can be written to it. With AT,
# made/koto puts that folder there at the first call AT names, when the list
# is already begun. HANG names a call of koto that sleeps, dies or takes its
# time, as HOW says. A link or a carry is noted in $T/links and made only with
# WRITE, so a case that goes too far leaves the store as it was for the next.
mkdir "$T/full" "$T/full2" "$T/full3" "$T/made"
start full
start full2
start full3
owner_asks full
QA=$AQI
app_give full "go on" || fail "full: $APP_WHY"
owner_asks full
QP=$AQI
raise full prune "Which scheduler should prune the old reports?" --to session:peer || finish
QS=$QID
history_of "$QS" "$T/s.before"
cat >"$T/made/mktemp" <<EOF
#!$(command -v bash)
case "\$*" in */teardown-questions.X*) ;; *) exec $(command -v mktemp) "\$@" ;; esac
$(command -v mkdir) "$T/work" || exit 1
[ -z "\$BLOCK" ] || [ -n "\$AT" ] || $(command -v mkdir) "$T/work/\$BLOCK"
echo "$T/work"
EOF
cat >"$T/made/koto" <<EOF
#!$(command -v bash)
case "\$1 \$2" in
    "session link") echo "\$3 \$4 \$5" >>"$T/links"; [ -n "\$WRITE" ] || exit 1 ;;
    "decisions carry") echo carry >>"$T/links"; [ -n "\$WRITE" ] || exit 1 ;;
esac
if [ -n "\$AT" ] && [ -f "$T/work/\$BLOCK" ]; then
    case "\$*" in "\$AT"*) $(command -v rm) "$T/work/\$BLOCK"; $(command -v mkdir) "$T/work/\$BLOCK" ;; esac
fi
if [ -n "\$HANG" ]; then
    case "\$HOW \$*" in
        "slow \$HANG"*) $(command -v sleep) 20 ;;
        "pause \$HANG"*) $(command -v sleep) 4 ;;
        "killed \$HANG"*) kill -KILL \$\$ ;;
    esac
fi
exec $(command -v koto) "\$@"
EOF
chmod +x "$T/made/mktemp" "$T/made/koto"
# kept: the run refused, and linked and carried nothing
kept() {
    history_of "$QS" "$T/s.after"
    [ "$RC" -eq 1 ] && ! grep -q "^carried " "$T/tq.out" && [ ! -s "$T/links" ] && cmp -s "$T/s.before" "$T/s.after"
}
# made <session>...: the script with both stand-ins; BLOCK, AT, HANG, HOW and
# WRITE come from the caller
made() {
    : >"$T/links"
    WRITE="${WRITE:-}" BLOCK="${BLOCK:-}" AT="${AT:-}" HANG="${HANG:-}" HOW="${HOW:-}" PATH="$T/made:$PATH" KOTO="$T/made/koto" \
        bash "$TQ" --to coord --reason "$REASON" "$@" >"$T/tq.out" 2>"$T/tq.err"
    RC=$?
}
for list in sessions all questions raised raised.once involved answered todo links involved.once list.said runs; do
    BLOCK=$list made full
    held "can't write its list $list" \
        && pass "the list $list can't be written: refuses naming it, with nothing linked or carried" \
        || fail "the list $list can't be written, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"
done
while read -r list at; do
    BLOCK=$list AT=$at made full
    grep -qF "can't write its list $list" "$T/tq.out" && kept \
        && pass "the list $list can't be added to: refuses naming it, with nothing linked or carried" \
        || fail "the list $list can't be added to, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"
done <<EOF
all decisions open --at full
raised decisions raised full
involved decisions history $QA
answered decisions history $QA
links decisions history $QP
todo decisions history $QS
EOF

# Each read has the limit, one that is over it and one that is killed say
# which, and neither passes for an answer. The limit is 3 seconds, so that a
# busy host doesn't reach it with a read that ends.
while IFS='|' read -r call read; do
    for how in slow killed; do
        # session origin is never stopped: its own cases are below.
        case "$how $call" in "slow session origin"*) continue ;; esac
        case "$how" in slow) words="took longer than 3 seconds and was stopped" ;; *) words="was killed" ;; esac
        TEARDOWN_LIST_SECS=3 HANG=$call HOW=$how made full
        grep -qF "$read $words" "$T/tq.out" && kept \
            && pass "$read, $how: refuses with nothing linked or carried, saying why" \
            || fail "$read, $how, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"
    done
done <<EOF
decisions open --at full|koto decisions open --at full
session origin -- full|koto session origin full
decisions raised full|koto decisions raised full
decisions history $QA|koto decisions history $QA
decisions open --person=owner|koto decisions open --person=owner
decisions open --at coord|koto decisions open --at coord
decisions list full|koto decisions list full --format v1
EOF

# koto session origin may be writing a downloaded entry, so it isn't stopped:
# past the limit of a read its answer counts, and past the one for all reads
# the script refuses once it has ended.
TEARDOWN_LIST_SECS=3 HANG="session origin" HOW=pause made full
[ "$(cat "$T/links")" = "full --dispatched-by coord" ] && ! grep -q 'stopped' "$T/tq.out" \
    && pass "koto session origin past a read's limit: not stopped, and its answer counts" \
    || fail "koto session origin past a read's limit, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"
TEARDOWN_READS_SECS=15 HANG="session origin" HOW=slow made full
grep -qF "koto session origin full ended after the 15 seconds for all of koto's reads were over" "$T/tq.out" && kept \
    && pass "koto session origin past the limit for all reads: refuses once it has ended, with nothing linked or carried" \
    || fail "koto session origin past the limit for all reads, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"

# Reads that each keep their own limit still end together.
TEARDOWN_READS_SECS=7 HANG="decisions list" HOW=pause made full full2 full3
tail -n 1 "$T/tq.out" | grep -Eq "koto decisions list (full|full2|full3) --format v1 (was stopped when|wasn't started, since) the 7 seconds for all of koto's reads were over" && kept \
    && pass "listings that are too slow together: refuses naming the session it had reached" \
    || fail "listings too slow together, where the refusal names the session they had reached: exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"
for n in 0 541 1.5 soon; do
    TEARDOWN_READS_SECS=$n made full
    [ "$RC" -eq 1 ] && grep -q '^teardown-questions: refused: TEARDOWN_READS_SECS isn.t a number of seconds from 1 to 540' "$T/tq.out" \
        && pass "a limit of $n for all reads refuses" || fail "a limit of $n for all reads, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"
done

WRITE=yes made full
[ "$RC" -eq 0 ] && [ "$(tr '\n' ' ' <"$T/links")" = "full --dispatched-by coord carry " ] && at_coord "$QP" \
    && grep -qxF "answered $QA by person:owner: no run has used the answer" "$T/tq.out" \
    && grep -qxF "carried $QS to session:coord" "$T/tq.out" && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: done 1 carried" ] \
    && pass "after those refusals the same unit passes: one link, one carry, the answer named" \
    || fail "full after the refusals, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"

# What the script prints is the pass's list of the unit's questions, so a line
# it can't print stops it, here the answered one, before the carry. Nobody reads
# the pipe.
raise full region "Which region should the nightly jobs run in?" --to session:peer || finish
: >"$T/links"
(trap '' PIPE
 WRITE=yes BLOCK="" AT="" HANG="" HOW="" PATH="$T/made:$PATH" KOTO="$T/made/koto" \
     bash "$TQ" --to coord --reason "$REASON" full 2>"$T/tq.err"
 echo $? >"$T/tq.rc") | :
RC=$(cat "$T/tq.rc")
[ "$RC" -eq 74 ] && ! grep -q carry "$T/links" && grep -qF "teardown-questions: can't write what it prints" "$T/tq.err" \
    && pass "what the script prints can't be written: exit 74, with nothing carried" \
    || fail "what the script prints can't be written, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.err")"

# A damaged pass-up beside a question the owner answered: the answered one's
# history is read first, and it has to say where the damage is.
mkdir "$T/torn2" "$T/via"
start via --dispatched-by coord
start torn2 --dispatched-by coord
owner_asks torn2
QA=$AQI
app_give torn2 "go on" || fail "torn2: $APP_WHY"
raise torn2 mirror "Which mirror should the nightly jobs use?" --to session:via || finish
QP=$QID
"$T/bin/passup" via torn2 "$QP" >"$T/passup.out" 2>&1
UPF=$(ls -d "$(koto session dir via)/ctx/koto/aimed/${QP%/*}"/*)
on_list "$QP" && [ -f "$UPF" ] || fail "via passing $QP up: $(cat "$T/passup.out")"
chmod u+w "$UPF"
echo '{}' >"$UPF"
tq torn2
LAST=$(tail -n 1 "$T/tq.out")
[ "$RC" -eq 1 ] && [ ! -s "$T/links" ] && ! grep -q '^carried ' "$T/tq.out" && grep -qF "via/${UPF##*/}" <<<"$LAST" && grep -qF "$QA" <<<"$LAST" \
    && pass "a damaged pass-up beside an answered question: the refusal names the session and the file" \
    || fail "a damaged pass-up beside an answered question, exit $RC: $(cat "$T/tq.out" "$T/tq.err")"

# --- runs that name each other as dispatcher -----------------------------------

start loopa
start loopb
owner_asks loopa
cat >"$T/bin/koto" <<EOF
#!/usr/bin/env bash
case "\$1 \$2 \$4" in
    "session link "*) echo "\$3" >>"$T/links" ;;
    "session origin loopa") echo '{"session":"loopa","via":null,"origin":{"state":"dispatched","dispatcher":"loopb","dispatcher_kind":"workflow"}}'; exit ;;
    "session origin loopb") echo '{"session":"loopb","via":null,"origin":{"state":"dispatched","dispatcher":"loopa","dispatcher_kind":"workflow"}}'; exit ;;
esac
exec koto "\$@"
EOF
tq loopa loopb
[ "$RC" -eq 1 ] && [ ! -s "$T/links" ] && on_list "$AQI" \
    && grep -F "left $AQI waiting on person:owner: " "$T/tq.out" | grep -qF "since the runs above loopa name each other as dispatcher" \
    && pass "runs that name each other as dispatcher refuse, with nothing linked" \
    || fail "loopa and loopb, exit $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"

# --- read only, and a unit that goes on in another session (shirabe#3259) --------

mkdir -p "$T/ck"
start ck --dispatched-by coord
raise ck move "Which night should the jobs move?" --to session:peer || finish
QS=$QID
history_of "$QS" "$T/ck.before"
ck() { KOTO=koto bash "$TQ" "$@" --to coord --reason "$REASON" ck >"$T/tq.out" 2>"$T/tq.err"; RC=$?; }
same() { history_of "$1" "$T/ck.after"; cmp -s "$2" "$T/ck.after"; }
ck --check --no-person
[ "$RC" -eq 0 ] && grep -qxF "open $QS waiting on session:peer" "$T/tq.out" \
    && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: check 1 to carry" ] && same "$QS" "$T/ck.before" \
    && pass "--check names the question it would carry and writes nothing" || fail "--check exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
raise ck pay "Which budget pays for the move?" --to person:owner || finish
QP=$QID
for how in "--check --no-person" "--no-person"; do
    # shellcheck disable=SC2086 # the flags, split on purpose
    ck $how
    [ "$RC" -eq 1 ] && grep -qF "left $QP waiting on person:owner: only they can answer it" "$T/tq.out" \
        && same "$QS" "$T/ck.before" && on_list "$QP" \
        && pass "$how refuses a question that waits on a person, naming it, with nothing carried" \
        || fail "$how exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
done
ck --check --no-person
grep -qxF "open $QS waiting on session:peer" "$T/tq.out" \
    && pass "a --check that refuses over one question still names the others" || fail "--check left one out: $(cat "$T/tq.out")"
ck
[ "$RC" -eq 0 ] && carried_to "$QS" coord && grep -qxF "left $QP waiting on person:owner: $STAYS" "$T/tq.out" \
    && pass "without either flag the teardown carries and leaves as before" || fail "ck exited $RC: $(cat "$T/tq.out" "$T/tq.err")"

# A run opened with no record of its dispatcher: koto refuses the carry until
# the script links it. A link that names somebody else stays.
mkdir -p "$T/solo" "$T/theirs"
start solo
start theirs --dispatched-by other
for s in solo theirs; do
    raise "$s" move "Which night should the jobs move?" --to session:peer || finish
    QS=$QID
    history_of "$QS" "$T/ck.before"
    tq "$s"
    if [ "$s" = solo ]; then
        [ "$RC" -eq 0 ] && [ "$(cat "$T/links")" = solo ] && carried_to "$QS" coord \
            && pass "a run nothing dispatched is linked to the dispatcher, and its question carried" \
            || fail "solo exited $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"
    else
        [ "$RC" -eq 1 ] && [ ! -s "$T/links" ] && same "$QS" "$T/ck.before" \
            && grep -qF "left $QS waiting on session:peer: koto refused the carry to session:coord: recipient_outside_tree" "$T/tq.out" \
            && pass "a run somebody else dispatched keeps its link: refused, naming the question" \
            || fail "theirs exited $RC, links $(cat "$T/links"): $(cat "$T/tq.out" "$T/tq.err")"
    fi
done

finish
