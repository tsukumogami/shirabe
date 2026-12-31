#!/usr/bin/env bash
# standing-covers_engine_test.sh -- a coordinator that writes a person's word
# deciding a matter its own open question asks closes that question in the
# same call (state-stored-set.sh --standing ... --covers <identity>), on real
# koto sessions of the shipped coordinate.md (shirabe#2356).
#
# The run raises its own question to person:owner, the way a coordinator puts
# a decision to the owner; the owner then decides it outside the prompt and
# another session relays the word. Prints one line per criterion:
#   1. before the row, `shirabe question pending --in <run> --person owner` lists the
#      question;
#   2. a standing approval written with --covers exits 0, prints the
#      withdrawal, and the owner's list no longer holds the question;
#   3. koto's history shows it closed as withdrawn by the run's session, with
#      no option chosen, and a reason naming the standing row, the record's
#      session, the relayer and that it is not the owner's answer; the
#      owner's precedent lists nothing for it;
#   4. the refusals write nothing (the Standing rows unchanged, the question
#      still open): a question already closed, an identity this run didn't
#      raise, a stuck run's question (`go on to` a state beside `stop the run`,
#      the state's name with spaces or exact) by itself and beside another
#      question, --covers on a rule row and on --end, and a malformed identity;
#   5. a standing row written without --covers reads no questions: under a
#      koto that fails every `decisions` call it writes with no such call,
#      and exits, prints (stdout and stderr) and stores the same as the same
#      row written through the real koto, with the run's own question open;
#   6. no decision write closes an owner question: `question settle` with an
#      --owner-note is refused (exit 1) and without one koto refuses it (exit
#      4), the question still open, so the withdrawal is the only way it
#      leaves the owner's list.
#
# Every koto call runs on a store under this suite's scratch directory
# (scripts/lib/koto-test-guard.sh). Needs koto, jq, git and a shirabe with
# `question withdraw` (SHIRABE_BIN, else the tree's target/release/shirabe,
# else the one on PATH when the suite starts); skips itself (exit 87) without koto,
# which run-tests.sh --engine turns into a failure.
# Usage: bash skills/coordinate/scripts/standing-covers_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd -P)
# The shirabe on PATH before the lib rebuilds it, for a tree with no build.
PATH_SHIRABE=$(command -v shirabe 2>/dev/null || true)
. "$HERE/testdata/coordinate-engine-lib.sh"
if { [ -z "${SHIRABE_BIN:-}" ] || [ ! -x "${SHIRABE_BIN:-}" ]; } && [ ! -x "$REPO_ROOT/target/release/shirabe" ] \
    && [ -n "$PATH_SHIRABE" ]; then
    SHIRABE_BIN=$PATH_SHIRABE
fi
. "$HERE/testdata/engine-questions.sh"
q_have || { echo "FAIL: no shirabe with the question ladder (SHIRABE_BIN, target/release/shirabe or PATH)"; exit 1; }
"$SHIRABE_BIN" question withdraw --help > /dev/null 2>&1 || { echo "FAIL: this shirabe has no question withdraw"; exit 1; }

SS="$PS/state-stored-set.sh"
standing() { live_body | jq -c '[(.standing // [])[] | {standing, kind, what}]'; }   # the Standing rows as the record holds them
owner_list() { # owner_list: the identities shirabe lists as waiting on the owner
    (cd "$WD" && "$SHIRABE_BIN" question pending --in "$S" --person owner 2> "$T/pending.err") | jq -r '[.questions[]?.identity] | join(" ")'
}
listed() { case " $(owner_list) " in *" $1 "*) echo listed ;; *) echo "not listed" ;; esac; }
ss() { (cd "$WD" && bash "$SS" --session "$S" "$@" > "$T/ss.out" 2> "$T/ss.err"); SS_RC=$?; }

# A run with its record found, at its hub.
to_reconciled covers "$(record_json roadmap covers)" || { echo "FAIL: the run didn't reach its hub: $(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"; exit 1; }

# 1. The run's own question, raised to the owner.
q_raise "$WD" "$S" person:owner "Ship the loader before the registry?" loader-order \
    "ship -- the loader is ready" "wait -- the registry needs it" || { echo "FAIL: raise: $(cat "$T/q.err")"; exit 1; }
Q1=$QI
eq "before the row, pending --person owner lists the run's question" "listed" "$(listed "$Q1")"

# 2. The owner decided outside the prompt; the word arrives relayed.
ss --standing approval --what "ship the loader before the registry" --owner "the owner" --relayed-by "the director" --covers "$Q1"
eq "a standing approval with --covers exits 0" "0" "$SS_RC"
eq "... and prints the withdrawal" "withdrawn=$Q1" "$(grep -o "^withdrawn=[^ ]*" "$T/ss.out")"
SID=$(standing | jq -r '[.[] | select(.kind == "approval")][0].standing // ""')
eq "... the row is written" "s" "${SID%%[0-9]*}"
eq "after the row, the owner's list drops it, not kept listing it as waiting on the owner" "not listed" "$(listed "$Q1")"

# 3. What koto holds for the question.
(cd "$WD" && koto decisions history "$Q1" > "$T/h1.json" 2> "$T/h1.err")
eq "koto shows the question closed" "false" "$(jq -r '.open' "$T/h1.json")"
eq "... closed as withdrawn" "withdrawn" "$(jq -r '.answer.outcome // .outcome // ""' "$T/h1.json")"
# The withdrawal's reason is on its own record, which `decisions show` reads.
(cd "$WD" && koto decisions show "$(jq -r '.answer.session // ""' "$T/h1.json")" "$(jq -r '.answer.id // ""' "$T/h1.json")" \
    > "$T/w1.json" 2> "$T/w1.err")
REASON=$(jq -r '.decision.reason // .reason // ""' "$T/w1.json" 2> /dev/null)
case "$REASON" in *"standing $SID"*) r=ok ;; *) r="reason: $REASON" ;; esac
eq "... its reason names the standing row" "ok" "$r"
case "$REASON" in *"$S"*) r=ok ;; *) r="reason: $REASON" ;; esac
eq "... and the record's session" "ok" "$r"
case "$REASON" in *"relayed by the director"*"not the owner's answer"*) r=ok ;; *) r="reason: $REASON" ;; esac
eq "... and says it was relayed and is not the owner's answer" "ok" "$r"
eq "... decided by the session, never person:owner" "session" "$(jq -r '.answer.decider.kind // .answer.by // ""' "$T/h1.json" | sed 's/:.*//')"
eq "... with no option chosen" "" "$(jq -r '.answer.text // .answer.chosen // ""' "$T/h1.json" | grep -v '^withdrawn$')"
PREC=$( (cd "$WD" && "$SHIRABE_BIN" question precedent --in "$S" --label loader-order 2>/dev/null) | jq -r '.answers | length')
eq "the owner's precedent lists no answer for it" "0" "$PREC"

# 4. Refusals write nothing.
q_raise "$WD" "$S" person:owner "Cut the release this week?" release-week "yes -- it is ready" "no -- it waits" \
    || { echo "FAIL: raise 2: $(cat "$T/q.err")"; exit 1; }
Q2=$QI
BEFORE=$(standing)
ss --standing approval --what "the loader again" --owner "the owner" --relayed-by "the director" --covers "$Q1"
eq "--covers naming a question already closed is refused (65)" "65" "$SS_RC"
eq "... writing no row" "$BEFORE" "$(standing)"
q_session "$WD" other-run || { echo "FAIL: other session: $(cat "$T/q.err")"; exit 1; }
q_raise "$WD" other-run person:owner "Rename the loader?" loader-name "yes -- clearer" "no -- churn" \
    || { echo "FAIL: raise 3: $(cat "$T/q.err")"; exit 1; }
QO=$QI
ss --standing approval --what "rename the loader" --owner "the owner" --relayed-by "the director" --covers "$QO"
eq "--covers naming a question another session raised is refused (65)" "65" "$SS_RC"
eq "... writing no row" "$BEFORE" "$(standing)"
eq "... and leaving that question open" "true" "$(q_open "$WD" "$QO")"
ss --standing approval --what "two at once" --owner "the owner" --covers "$Q2" --covers "$QO"
eq "one identity it may not withdraw refuses them all (65)" "65" "$SS_RC"
eq "... the others left open" "true" "$(q_open "$WD" "$Q2")"
# A stuck run's question, as the coordinator raises one: its labels are in the
# content koto stores, which the list of open questions doesn't carry.
for label in "go on to take report" "go on to take_report"; do
    q_raise "$WD" "$S" person:owner "How does the stuck run go on?" "stuck-${label##*take}" "$label -- it is ready" "stop the run -- it isn't needed" \
        || { echo "FAIL: raise a stuck run's question: $(cat "$T/q.err")"; exit 1; }
    QS=$QI
    ss --standing approval --what "let the run go on" --owner "the owner" --relayed-by "the director" --covers "$QS"
    eq "--covers naming a stuck run's question, '$label', is refused (65)" "65" "$SS_RC"
    eq "... writing no row" "$BEFORE" "$(standing)"
    eq "... and leaving it open" "true" "$(q_open "$WD" "$QS")"
    grep -qF "$QS" "$T/ss.err" && grep -qF "put it to the owner in a prompt" "$T/ss.err" && r=ok || r="stderr: $(cat "$T/ss.err")"
    eq "... naming it and what to do instead" "ok" "$r"
    ss --standing approval --what "both at once" --owner "the owner" --covers "$Q2" --covers "$QS"
    eq "a stuck run's question beside another one refuses both (65)" "65" "$SS_RC"
    eq "... writing no row, both left open" "$BEFORE true true" "$(standing) $(q_open "$WD" "$Q2") $(q_open "$WD" "$QS")"
done
ss --standing rule --what "cut weekly" --source inferred --covers "$Q2"
eq "--covers on a rule row is a usage error (64)" "64" "$SS_RC"
ss --end "$SID" --by "the director" --covers "$Q2"
eq "--covers with --end is a usage error (64)" "64" "$SS_RC"
ss --standing approval --what "malformed" --owner "the owner" --covers "not-an-identity"
eq "a malformed identity is a usage error (64)" "64" "$SS_RC"
eq "... every refusal left the rows as they were" "$BEFORE" "$(standing)"
eq "... and the question open" "true" "$(q_open "$WD" "$Q2")"

# 5. Without --covers the write is what it was before the flag existed: it
# reads no questions, so a koto that fails any `decisions` call changes
# nothing. The same row written through the real koto and through that stub,
# with the run's own question Q2 open, exits, prints and stores the same.
REAL_KOTO=$(command -v koto)
mkdir -p "$T/stub"
printf '#!/usr/bin/env bash\nif [ "${1:-}" = decisions ]; then echo "$*" >> "%s"; exit 99; fi\nexec "%s" "$@"\n' \
    "$T/stub-called" "$REAL_KOTO" > "$T/stub/koto"
chmod +x "$T/stub/koto"
# norm SID FILE: the file with the row's id and the entry's sequence number,
# which every write moves on, made neutral.
norm() { sed -E -e "s/(^|[^a-z0-9])$1([^0-9]|\$)/\\1s#\\2/g" -e 's|record/entries/[0-9]+|record/entries/#|g' "$2"; }
row() { live_body | jq -c --arg s "$1" '[(.standing // [])[] | select(.standing == $s) | del(.standing, .set)]'; }
ss --standing answer --what "keep the docs short" --owner "the owner" --relayed-by "the director"
RC_REAL=$SS_RC; cp "$T/ss.out" "$T/real.out"; cp "$T/ss.err" "$T/real.err"
SID_REAL=$(standing | jq -r '.[-1].standing')
ROW_REAL=$(row "$SID_REAL")
(cd "$WD" && PATH="$T/stub:$PATH" KOTO_BIN="$T/stub/koto" bash "$SS" --session "$S" \
    --standing answer --what "keep the docs short" --owner "the owner" --relayed-by "the director" \
    > "$T/ss.out" 2> "$T/ss.err"); SS_RC=$?
SID_STUB=$(standing | jq -r '.[-1].standing')
eq "a standing row without --covers writes under a koto that fails every decisions call" "0" "$SS_RC"
eq "... and made no decisions call" "" "$(cat "$T/stub-called" 2>/dev/null)"
eq "... a new row" "yes" "$([ "$SID_STUB" != "$SID_REAL" ] && echo yes || echo "no: $SID_STUB")"
eq "... the same exit as through the real koto" "$RC_REAL" "$SS_RC"
eq "... the same stdout, its row id and entry number aside" "$(norm "$SID_REAL" "$T/real.out")" "$(norm "$SID_STUB" "$T/ss.out")"
eq "... the same stderr, its row id and entry number aside" "$(norm "$SID_REAL" "$T/real.err")" "$(norm "$SID_STUB" "$T/ss.err")"
eq "... the same row stored, its id and time aside" "$ROW_REAL" "$(row "$SID_STUB")"
eq "... nothing on stderr about the run's questions" "" "$(grep -i "question" "$T/ss.err")"
eq "... leaving Q2 open" "true" "$(q_open "$WD" "$Q2")"

# 6. No decision write closes an owner question.
(cd "$WD" && "$SHIRABE_BIN" question settle "$Q2" --in "$S" --chosen yes --reason "relayed" --owner-note "the owner said yes" \
    > /dev/null 2> "$T/settle.err"); rc=$?
eq "settle --owner-note on the owner's question is refused (exit 1)" "1" "$rc"
(cd "$WD" && "$SHIRABE_BIN" question settle "$Q2" --in "$S" --chosen yes --reason "the coordinator's call" \
    > /dev/null 2> "$T/settle.err"); rc=$?
eq "a settle with no owner answer behind it is refused by koto (exit 4)" "4" "$rc"
eq "... the question still waiting on the owner" "listed" "$(listed "$Q2")"

echo
echo "standing-covers_engine_test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
