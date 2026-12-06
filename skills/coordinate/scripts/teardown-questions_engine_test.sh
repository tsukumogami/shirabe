#!/usr/bin/env bash
# teardown-questions_engine_test.sh -- teardown closes a retired worker's open
# questions on the real koto, in a koto store of its own.
#
# A coordinator session `coord` dispatches workers; each runs from its own
# directory and raises questions with the shirabe the suite builds.
#
# Cases:
#   two questions: w1 raises one waiting on coord and one waiting on
#     person:owner; koto session cleanup refuses w1 (holds_question);
#     teardown-questions.sh withdraws both in w1 (exit 0), each history's
#     withdrawal reason naming the retirement; koto decisions open --at w1
#     and shirabe question pending --in coord --person owner list neither; cleanup then
#     removes w1
#   a retired raiser: w2 is cancelled (koto cancel) before teardown; its
#     question waiting on person:owner is still withdrawn in it
#   a fenced raiser: w3's question waits on coord, and w3 is replaced
#     (koto init --replaces w3); teardown-questions.sh refuses (exit 1),
#     naming the question and coord's moot close; coord closes it with
#     `shirabe question settle --moot`, citing the person's ruling, no option
#     recorded, and koto decisions open --at coord no longer lists it. Where
#     koto has no --replaces, `--continues w3 --supersede` fences w3 instead;
#     a koto with neither leaves the case out with a line saying so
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
mkdir -p "$HOME" "$T/coord" "$T/w1" "$T/w2" "$T/w3" "$T/w3b"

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
open_has() { # open_has <session> <identity>: 0 when koto lists it open at the session
    koto decisions open --at "$1" >"$T/open.json" 2>"$T/open.err" || { fail "koto decisions open --at $1: $(cat "$T/open.err")"; return 2; }
    jq -e --arg q "$2" 'any(.questions[]; .identity == $q)' "$T/open.json" >/dev/null
}
# withdrawn <identity>: 0 when koto's history shows it closed by a withdrawal
# whose entry, as koto shows it, carries the retirement in its reason
withdrawn() {
    local s id
    koto decisions history "$1" >"$T/history.json" 2>"$T/history.err" || return 1
    [ "$(jq -r '"\(.open) \(.answer.outcome)"' "$T/history.json")" = "false withdrawn" ] || return 1
    s=$(jq -r '.answer.session' "$T/history.json")
    id=$(jq -r '.answer.id' "$T/history.json")
    koto decisions show "$s" "$id" >"$T/show.json" 2>"$T/show.err" || return 1
    grep -qF "was retired at teardown" "$T/show.json"
}
# cleaned <session>: koto session cleanup removes it (its JSON line, past any warning)
cleaned() {
    koto session cleanup "$1" >"$T/cleanup.out" 2>&1
    grep '^{' "$T/cleanup.out" | tail -n 1 | jq -e '.cleaned_up == true' >/dev/null 2>&1
}
REASON="the unit w1 was retired at teardown, so no session will act on the answer"

start coord
start w1 --dispatched-by coord
start w2 --dispatched-by coord
start w3 --dispatched-by coord

# --- two questions ------------------------------------------------------------

raise w1 scheduler "Which scheduler should the nightly jobs use?" || finish
Q1=$QID
raise w1 retention "How long should the nightly logs be kept?" --to person:owner || finish
Q2=$QID
koto session cleanup w1 >"$T/cleanup.out" 2>&1
[ "$(jq -r '.error.code // empty' "$T/cleanup.out" 2>/dev/null)" = holds_question ] \
    && pass "before teardown, koto keeps w1 for its open questions (holds_question)" \
    || fail "cleanup of w1 before teardown: $(cat "$T/cleanup.out")"

KOTO=koto SHIRABE="$SHIRABE" bash "$TQ" --reason "$REASON" w1 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
if [ "$RC" -eq 0 ] && grep -qxF "withdrew $Q1 in w1" "$T/tq.out" && grep -qxF "withdrew $Q2 in w1" "$T/tq.out" \
    && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: done 2 withdrawn" ]; then
    pass "teardown withdraws both of w1's questions, the one waiting on coord and the one waiting on person:owner"
else
    fail "teardown-questions on w1 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
fi
for q in "$Q1" "$Q2"; do
    open_has w1 "$q"
    [ $? -eq 1 ] && pass "koto no longer lists $q open at w1" || fail "$q still open at w1: $(cat "$T/open.json")"
    withdrawn "$q" && pass "$q is closed as withdrawn, the reason naming the retirement" \
        || fail "$q's withdrawal: $(jq -c '{open, answer}' "$T/history.json" 2>&1) $(cat "$T/show.json" "$T/show.err" 2>/dev/null)"
done
"$SHIRABE" question pending --in coord --person owner >"$T/pending.json" 2>"$T/pending.err" || fail "pending --person owner: $(cat "$T/pending.err")"
jq -e --arg a "$Q1" --arg b "$Q2" '[.. | objects | select(.identity? == $a or .identity? == $b)] | length == 0' "$T/pending.json" >/dev/null \
    && pass "shirabe question pending --in coord --person owner lists neither" || fail "pending still lists one: $(cat "$T/pending.json")"
cleaned w1 && pass "koto session cleanup then removes w1" || fail "cleanup of w1 after teardown: $(cat "$T/cleanup.out")"

# --- a retired raiser ---------------------------------------------------------

raise w2 window "Which night should the maintenance window move to?" --to person:owner || finish
Q3=$QID
koto cancel w2 >/dev/null 2>"$T/cancel.err" || fail "koto cancel w2: $(cat "$T/cancel.err")"
(cd "$T" && KOTO=koto SHIRABE="$SHIRABE" bash "$TQ" --reason "$REASON" w2) >"$T/tq.out" 2>"$T/tq.err"
RC=$?
open_has w2 "$Q3"
OPEN=$?
[ "$RC" -eq 0 ] && grep -qxF "withdrew $Q3 in w2" "$T/tq.out" && [ "$OPEN" -eq 1 ] \
    && pass "w2, cancelled before teardown: its question waiting on person:owner is still withdrawn in it, from another directory" \
    || fail "teardown-questions on the cancelled w2 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"

# --- a fenced raiser ----------------------------------------------------------

# w3 is fenced by a later session: `koto init --replaces w3` where this koto
# has it, else `--continues w3 --supersede` (shirabe's oldest supported koto
# has only that), else the case is left out with a line saying so. Either
# fence makes koto refuse the withdrawal in w3.
INIT_HELP=$(koto init --help) || INIT_HELP=
case "$INIT_HELP" in
    *--replaces*) FENCE="--replaces w3" ;;
    *--continues*--supersede*) FENCE="--continues w3 --supersede" ;;
    *) FENCE="" ;;
esac
if [ -z "$FENCE" ]; then
    echo "left out w3, fenced: this koto's init has neither --replaces nor --continues with --supersede"
    finish
fi
raise w3 runner "Which runner should the nightly jobs move to?" || finish
Q4=$QID
# shellcheck disable=SC2086 # FENCE is two or three words, split on purpose
start w3b --dispatched-by coord $FENCE
KOTO=koto SHIRABE="$SHIRABE" bash "$TQ" --reason "$REASON" w3 >"$T/tq.out" 2>"$T/tq.err"
RC=$?
if [ "$RC" -eq 1 ] && grep -qF "left $Q4 waiting on session:coord: withdraw in w3 refused" "$T/tq.out" \
    && grep -qF "shirabe question settle $Q4 --in coord --moot" "$T/tq.out" \
    && [ "$(tail -n 1 "$T/tq.out")" = "teardown-questions: refused: 1 open question(s) left: $Q4" ]; then
    pass "w3, fenced: teardown can't withdraw its question, refuses (exit 1) and names it and coord's moot close"
else
    fail "teardown-questions on the fenced w3 exited $RC: $(cat "$T/tq.out" "$T/tq.err")"
fi
open_has coord "$Q4"
[ $? -eq 0 ] && pass "  ... and the question is still open, waiting on coord" || fail "Q4 not open at coord: $(cat "$T/open.json")"
"$SHIRABE" question settle "$Q4" --in coord --moot \
    --owner-note "the person said the nightly jobs are being retired, so the runner no longer matters" \
    --reason "the unit was retired; the person ruled the question moot" >"$T/moot.out" 2>"$T/moot.err"
RC=$?
open_has coord "$Q4"
OPEN=$?
[ "$RC" -eq 0 ] && [ "$OPEN" -eq 1 ] && jq -e '.text | startswith("moot: no option chosen")' "$T/moot.out" >/dev/null \
    && pass "coord closes w3's question as moot on the person's ruling, choosing no option" \
    || fail "settle --moot by coord exited $RC: $(cat "$T/moot.out" "$T/moot.err")"

finish
