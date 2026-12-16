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
#   three questions: w1 raises one waiting on coord and one waiting on
#     person:owner, and coord raises one waiting on w1; teardown-questions.sh
#     --to coord carries the two not already waiting on coord (exit 0), and
#     names the one waiting on coord as needing no carry; each carried
#     question's koto history holds exactly one `carried` entry, recorded in
#     coord with the retirement as its reason, and its addressee is coord;
#     shirabe question pending --in coord lists each once, waiting on
#     session:coord, w1's still raised by w1; koto still keeps w1 (cleanup
#     refuses holds_question), since the questions live in it; the carried
#     owner question stays the owner's: pending at coord lists it in the
#     owner group, render --person owner offers it, and coord's own settle
#     is refused, leaving it open
#   a unit of anchors: anchor-sub2, below anchor-wk2, raises a question that
#     waits on anchor:anchor-wk2; retiring anchor-wk2 to anchor-mgr2 carries
#     it to anchor:anchor-mgr2 (exit 0)
#   a cancelled and a fenced raiser: w2 is cancelled (koto cancel) and w3 is
#     replaced (koto init --replaces w3, or --continues w3 --supersede where
#     this koto has no --replaces) before teardown; each one's question is
#     still carried to coord, which koto takes from coord as a session on
#     the raiser's dispatcher chain. A koto with neither fence leaves w3 out
#     with a line saying so
#   a carry outside the tree: --to other refuses (exit 1), naming w4's
#     question and koto's recipient_outside_tree, and the question's koto
#     history is byte-for-byte what it was
#   a carry that fails partway: a stand-in KOTO that refuses the carry of
#     w5's second question refuses (exit 1) naming it and the first one,
#     carried before it; the second's history is unchanged
#
# Usage: bash skills/coordinate/scripts/teardown-questions_engine_test.sh
#   koto and jq on PATH; shirabe from SHIRABE_BIN, else the tree's
#   target/release/shirabe, else PATH. SKIPs (exit 0) without koto, which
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

command -v koto >/dev/null 2>&1 || { echo "SKIP: koto not on PATH -- the engine cases did not run"; exit 0; }
command -v jq >/dev/null 2>&1 || { fail "jq is not on PATH"; finish; }
SHIRABE=""
if [ -n "${SHIRABE_BIN:-}" ] && [ -x "$SHIRABE_BIN" ]; then SHIRABE=$SHIRABE_BIN
elif [ -x "$REPO/target/release/shirabe" ]; then SHIRABE="$REPO/target/release/shirabe"
else SHIRABE=$(command -v shirabe); fi
[ -n "$SHIRABE" ] || { fail "no shirabe (SHIRABE_BIN, target/release/shirabe or PATH)"; finish; }

T=$(mktemp -d "${TMPDIR:-/tmp}/teardown-questions-test.XXXXXX") || { fail "mktemp failed"; finish; }
T=$(cd -P "$T" && pwd -P)
ktg_on_exit 'case "$T" in */teardown-questions-test.*) rm -rf "$T" ;; esac'
export HOME="$T/home"
mkdir -p "$HOME" "$T/coord" "$T/other" "$T/w1" "$T/w2" "$T/w3" "$T/w3b" "$T/w4" "$T/w5" "$T/bin"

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
REASON="the unit w1 was retired at teardown, so the question moves to coord, which dispatched it"

start coord
start other
start w1 --dispatched-by coord
start w2 --dispatched-by coord
start w3 --dispatched-by coord
start w4 --dispatched-by coord
start w5 --dispatched-by coord

# --- three questions ----------------------------------------------------------

raise w1 scheduler "Which scheduler should the nightly jobs use?" || finish
Q1=$QID
raise w1 retention "How long should the nightly logs be kept?" --to person:owner || finish
Q2=$QID
raise coord rotation "Should the nightly logs rotate daily or weekly?" --to session:w1 || finish
Q3=$QID

KOTO=koto bash "$TQ" --to coord --reason "$REASON" w1 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
if [ "$RC" -eq 0 ] && grep -qxF "carried $Q2 to session:coord" "$T/tq.out" && grep -qxF "carried $Q3 to session:coord" "$T/tq.out" \
    && grep -qxF "left $Q1 waiting on session:coord: it already waits on the dispatcher, so it needs no carry" "$T/tq.out" \
    && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: done 2 carried" ]; then
    pass "teardown carries w1's question to person:owner and coord's question to w1 to coord, and names the one already waiting on coord"
else
    fail "teardown-questions on w1 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
fi
for q in "$Q2" "$Q3"; do
    carried_to "$q" coord && pass "$q: koto history holds one carried entry, recorded in coord with the retirement as its reason, and its addressee is coord" \
        || fail "$q's carry: $(jq -c '{open, addressee, entries: [.entries[] | select(.entry == "carried")]}' "$T/history.json" 2>&1) $(cat "$T/history.err" 2>/dev/null)"
done
koto decisions history "$Q1" >"$T/history.json" 2>"$T/history.err"
jq -e '[.entries[] | select(.entry == "carried")] | length == 0' "$T/history.json" >/dev/null \
    && pass "$Q1, already waiting on coord, holds no carried entry" || fail "$Q1's history: $(cat "$T/history.json" "$T/history.err")"
"$SHIRABE" question pending --in coord >"$T/pending.json" 2>"$T/pending.err" || fail "pending --in coord: $(cat "$T/pending.err")"
pending_has "$Q2" w1 && pass "shirabe question pending --in coord lists $Q2 once, waiting on coord, raised by w1" \
    || fail "pending --in coord for $Q2: $(cat "$T/pending.json")"
pending_has "$Q3" coord && pass "shirabe question pending --in coord lists $Q3 once, waiting on coord, raised by coord" \
    || fail "pending --in coord for $Q3: $(cat "$T/pending.json")"
koto session cleanup w1 >"$T/cleanup.out" 2>&1
[ "$(jq -r '.error.code // empty' "$T/cleanup.out" 2>/dev/null)" = holds_question ] \
    && pass "koto still keeps w1 after the carry (holds_question), since the carried questions live in it" \
    || fail "cleanup of w1 after the carry: $(cat "$T/cleanup.out")"
# Q2 waited on the owner when it was carried: it stays the owner's. pending
# at coord lists it in the owner group, render --person owner offers it, and
# coord's own settle is refused, leaving it open.
jq -e --arg q "$Q2" '[.groups[] | select(.name == "owner") | .items[]] | index($q) != null' "$T/pending.json" >/dev/null \
    && jq -e --arg q "$Q2" '.questions[] | select(.identity == $q) | .for_owner == true' "$T/pending.json" >/dev/null \
    && pass "pending at coord lists the carried owner question $Q2 in the owner group" \
    || fail "the carried owner question $Q2 dropped out of the owner view at coord: $(jq -c '[.groups[] | {name, items}]' "$T/pending.json")"
"$SHIRABE" question render --person owner --in coord >"$T/render.out" 2>"$T/render.err"
RC=$?
[ "$RC" -eq 0 ] && jq -e --arg q "$Q2" '[.listed[].identity] | index($q) != null' "$T/render.out" >/dev/null \
    && jq -e '.prompts | length >= 1' "$T/render.out" >/dev/null \
    && pass "render --person owner at coord offers the carried owner question $Q2" \
    || fail "render --person owner --in coord exited $RC: $(head -c 600 "$T/render.out") $(cat "$T/render.err")"
koto decisions history "$Q2" >"$T/before.json" 2>"$T/history.err"
"$SHIRABE" question settle "$Q2" --in coord --chosen cron \
    --reason "w1 was retired; coord keeps the jobs on cron, which every host already has" >"$T/settle.out" 2>"$T/settle.err"
RC=$?
koto decisions history "$Q2" >"$T/after.json" 2>"$T/history.err"
[ "$RC" -ne 0 ] && jq -e '.error.carried_from == "person:owner"' "$T/settle.out" >/dev/null \
    && jq -e '.open == true' "$T/after.json" >/dev/null && cmp -s "$T/before.json" "$T/after.json" \
    && pass "coord's own settle of the carried owner question $Q2 is refused, and it stays open" \
    || fail "settle of $Q2 in coord exited $RC: $(cat "$T/settle.out" "$T/settle.err") $(jq -c '{open, answer}' "$T/after.json" 2>&1)"

# --- a cancelled and a fenced raiser -----------------------------------------

raise w2 window "Which night should the maintenance window move to?" --to person:owner || finish
Q4=$QID
koto cancel w2 >/dev/null 2>"$T/cancel.err" || fail "koto cancel w2: $(cat "$T/cancel.err")"
(cd "$T" && KOTO=koto bash "$TQ" --to coord --reason "$REASON" w2) >"$T/tq.out" 2>"$T/tq.err"
RC=$?
[ "$RC" -eq 0 ] && grep -qxF "carried $Q4 to session:coord" "$T/tq.out" && carried_to "$Q4" coord \
    && pass "w2, cancelled before teardown: its question waiting on person:owner is still carried to coord, from another directory" \
    || fail "teardown-questions on the cancelled w2 exited $RC: $(cat "$T/tq.out" "$T/tq.err") $(cat "$T/history.json" 2>/dev/null)"

INIT_HELP=$(koto init --help) || INIT_HELP=
case "$INIT_HELP" in
    *--replaces*) FENCE="--replaces w3" ;;
    *--continues*--supersede*) FENCE="--continues w3 --supersede" ;;
    *) FENCE="" ;;
esac
if [ -z "$FENCE" ]; then
    echo "left out w3, fenced: this koto's init has neither --replaces nor --continues with --supersede"
else
    raise w3 runner "Which runner should the nightly jobs move to?" --to person:owner || finish
    Q5=$QID
    # shellcheck disable=SC2086 # FENCE is two or three words, split on purpose
    start w3b --dispatched-by coord $FENCE
    KOTO=koto bash "$TQ" --to coord --reason "$REASON" w3 >"$T/tq.out" 2>"$T/tq.err"
    RC=$?
    [ "$RC" -eq 0 ] && grep -qxF "carried $Q5 to session:coord" "$T/tq.out" && carried_to "$Q5" coord \
        && pass "w3, fenced by a later session: its question is still carried to coord, which writes the carry in its own session" \
        || fail "teardown-questions on the fenced w3 exited $RC: $(cat "$T/tq.out" "$T/tq.err") $(cat "$T/history.json" 2>/dev/null)"
fi

# --- a carry outside the tree -------------------------------------------------

raise w4 cache "Which cache layout should the nightly jobs keep?" --to person:owner || finish
Q6=$QID
koto decisions history "$Q6" >"$T/before.json" 2>"$T/history.err" || fail "history of $Q6: $(cat "$T/history.err")"
KOTO=koto bash "$TQ" --to other --reason "$REASON" w4 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
koto decisions history "$Q6" >"$T/after.json" 2>"$T/history.err"
if [ "$RC" -eq 1 ] && grep -qF "left $Q6 waiting on person:owner: koto refused the carry to session:other: recipient_outside_tree" "$T/tq.out" \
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
(cd "$T/w1" && koto session anchor open --harness-session wk2 --source startup \
    --dispatched-by anchor-mgr2 ${APFX:+--dispatcher-prefix "$APFX"}) >"$T/wk2.out" 2>"$T/anchor.err" \
    || fail "anchor open wk2: $(cat "$T/anchor.err")"
WPFX=$(sed -n 's/^prefix=//p' "$T/wk2.out")
(cd "$T/w1" && koto session anchor open --harness-session sub2 --source startup \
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

raise w5 owner-a "Should the nightly jobs page the on-call engineer?" --to person:owner || finish
Q7=$QID
raise w5 owner-b "Should the nightly jobs post to the team channel?" --to person:owner || finish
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
    && grep -qF "left $Q8 waiting on person:owner: koto refused the carry to session:coord: recipient_outside_tree" "$T/tq.out" \
    && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: refused: could not carry $Q8 to session:coord; carried before it: $Q7" ]; then
    pass "a carry that fails partway refuses (exit 1), naming the question it couldn't carry and the one carried before it"
else
    fail "teardown-questions with a failing carry exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
fi
cmp -s "$T/before.json" "$T/after.json" && pass "  ... and $Q8's koto history is unchanged" \
    || fail "$Q8's history changed: $(diff "$T/before.json" "$T/after.json")"
carried_to "$Q7" coord && pass "  ... while $Q7's carry stands" || fail "$Q7 after the partial run: $(cat "$T/history.json")"

finish
