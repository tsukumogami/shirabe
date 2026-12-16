#!/usr/bin/env bash
# question-lifecycle_engine_test.sh -- the question lifecycle writes
# (`raise --key/--links-to`, `withdraw --moot`, `settle --on-intent`,
# `question adopt`, koto's carry, and `answer` across machines) against real
# koto on two scratch koto homes sharing one bucket, the fake S3 server of
# skills/coordinate/scripts/testdata.
#
# The local tree: director dispatches manager, which dispatches worker and
# peer; solo is outside it. The cross-machine cases use anchors, the nodes
# koto's fleet walk reads across machines (below). Every refusal is checked to
# leave the question's history (or the raiser's decision list) as it was.
#
# Proves, one line per case:
#   1. raise --key records the key: koto's history of the question prints it;
#   2. a second raise of an open key elsewhere in the tree exits non-zero
#      naming the open question and its raiser, and peer's decision list
#      holds no new question;
#   3. the same raise with --links-to naming it succeeds and records the link;
#  3b. pending lists a keyed, linked question with its key and links;
#  3c. raise --links-to a question that doesn't exist is refused by koto
#      naming it, and nothing is recorded;
#   4. withdraw --moot by a session off the raiser's chain is refused naming
#      the writer rule, history unchanged;
#   5. withdraw --moot by a session on the chain writes the moot close;
#  5b. the moot question is gone from pending at an ancestor;
#   6. settle --on-intent without --words, and one run below the tree's
#      root, are refused naming what's missing and the rule, history unchanged;
#   7. settle --on-intent at the root writes settled-on-intent with the words
#      and the link;
#  7b. pending shows the words of a settle --on-intent escaped, cut at the
#      cap and marked untrusted;
#   8. a carry to a destination outside the raiser's tree is refused naming
#      it, and the question keeps its holder;
#   9. question adopt outside an owner-typed turn (unattended, with no run
#      mode or harness id at all, and attended with a harness id that has no
#      record) exits 9 and koto's origin for the session is unchanged;
#  10. answer on a keyless machine to a question raised on the other machine
#      exits non-zero naming the raising machine and `koto owner trust`,
#      history unchanged and the question still open;
#  11. on a machine with no owner key, the owner's pick to a question raised
#      there is recorded (answer prints the pick, verified, and the
#      history shows the answer in the session it was recorded in);
#  12. with a throwaway key enrolled on host a (an owner-typed `koto owner
#      trust`) and host a's copy of host b's raiser taken from the bucket, the
#      owner's pick in the prompt `render --person owner --in anchor-top`
#      builds there is recorded by answer (exit 0) in anchor-top, signed by
#      host-a; on host b, which doesn't trust host-a, that answer reads
#      unverified (untrusted_key), is not the answer in effect, and the
#      question stays listed waiting on the owner with it unverified;
#  13. once host b trusts host-a's key (`koto owner trust --add`, in a change
#      the owner answered), the same answer reads verified there, signed by
#      host-a, and koto's open read on host b no longer lists the question;
#  14. with 50 more anchors in the tree, moot, settle --on-intent and a signed
#      answer to a fresh question raised on host b each finish inside the
#      10-second read bound;
#  15. question adopt in an unattended session whose latest turn the owner
#      typed links an anchor outside the tree under anchor-top (koto's origin
#      for it: dispatched, by anchor-top, changed_by adopted), and pending at
#      anchor-top then lists the adopted anchor's owner question;
#  16. anchor-top moots that question: the dispatcher chain follows the
#      adoption, and pending no longer lists it;
#  17. a question carried to a lane's successor (koto init --continues
#      --supersede, then the open step's carry) is listed once at the
#      successor with its raiser and age, not at the fenced predecessor.
#
# Needs koto, jq, python3 and a built shirabe (SHIRABE_BIN, else
# target/release/shirabe, else target/debug/shirabe); SKIPs (exit 0)
# without one.
# Usage: bash skills/pending/scripts/question-lifecycle_engine_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
CH="$ROOT/skills/coordinate/scripts"
for bin in koto jq python3; do
    command -v "$bin" >/dev/null 2>&1 || { echo "SKIP: $bin not on PATH -- the engine cases did not run"; exit 0; }
done
SH="${SHIRABE_BIN:-}"
[ -n "$SH" ] || for c in "$ROOT/target/release/shirabe" "$ROOT/target/debug/shirabe"; do
    [ -x "$c" ] && { SH=$c; break; }
done
[ -n "$SH" ] && [ -x "$SH" ] || { echo "SKIP: no built shirabe -- the engine cases did not run"; exit 0; }

T=$(mktemp -d "${TMPDIR:-/tmp}/question-lifecycle.XXXXXX") || { echo "FAIL: no temporary directory"; exit 1; }
T=$(cd -P "$T" && pwd -P) || exit 1
export HOME="$T/home"
mkdir -p "$HOME"
unset KOTO_HOME KOTO_RUN_MODE CLAUDE_CODE_SESSION_ATTENDED CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID \
    KOTO_ANCHOR NIWA_DISPATCH_MODE KOTO_DISPATCHER_ANCHOR KOTO_DISPATCHER_PREFIX
# cloud-hosts.sh finds the fake server through HERE, at s3_start.
PENDING=$HERE
HERE=$CH
. "$CH/testdata/cloud-hosts.sh"
ktg_on_exit 's3_stop; rm -rf "$T"'

PASS=0
FAIL=0
pass() { PASS=$((PASS + 1)); echo "PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }

s3_start || { echo "FAIL: the fake S3 server did not start"; exit 1; }
host_make a
host_make b
# on <host> <command...>: run as that host, with its own machine name.
on() { local h=$1; shift; host_on "$h" env KOTO_MACHINE_NAME="host-$h" "$@"; }
# Mark the new bucket's index of aimed records complete, as a store in use
# has it. Without it every read lists every session's aimed area, so each
# read slows as the suite adds sessions until the late cases pass a call's
# 10 s cap on a slow runner.
on a koto decisions backfill-aimed-index >/dev/null 2>&1 || fail "koto decisions backfill-aimed-index failed"

TPL="$T/two.md"
sed -n '/^cat > "\$T\/two.md" <<.EOF.$/,/^EOF$/p' "$PENDING/pending_test.sh" | sed '1d;$d' >"$TPL"
[ -s "$TPL" ] || { echo "FAIL: could not take the two-state template from pending_test.sh"; exit 1; }
on a koto init director --template "$TPL" >/dev/null
on a koto init manager --template "$TPL" --dispatched-by director >/dev/null
on a koto init worker --template "$TPL" --dispatched-by manager >/dev/null
on a koto init peer --template "$TPL" --dispatched-by manager >/dev/null
on a koto init solo --template "$TPL" >/dev/null

CONTENT="$T/content.json"
jq -n '{context:"c",problem:"p",question:"Which store?",options:[{label:"A",reason:"a"},{label:"B",reason:"b"}],ground:"g",waiting:["i-1"],label:"store"}' >"$CONTENT"

# raise <host> <session> [args...]: an undecided attempt, then the raise.
raise() {
    local h=$1 s=$2 a
    shift 2
    a=$(on "$h" "$SH" question attempt --in "$s" --what store --result undecided | jq -r .id)
    on "$h" "$SH" question raise --in "$s" --content "$CONTENT" --attempt "$a" "$@"
}
hist() { on "${2:-a}" koto decisions history -- "$1" | jq -S -c 'del(.age_seconds)'; }
code_of() { jq -r '.error.field // .error.code // empty' 2>/dev/null; }

# 1. the key on the raise.
Q1=$(raise a worker --key unit-9/store | jq -r .identity)
if [ "$(on a koto decisions history -- "$Q1" | jq -r .question.key)" = unit-9/store ]; then
    pass "raise --key records the key on the raise event"
else
    fail "raise --key: $(hist "$Q1")"
fi

# 2. a second open raise of the key, by another session of the tree.
before=$(on a koto decisions list --format=v1 -- peer | jq -c '[.decisions[].id]')
out=$(raise a peer --key unit-9/store); rc=$?
after=$(on a koto decisions list --format=v1 -- peer | jq -c '[.decisions[].id]')
msg=$(printf '%s' "$out" | jq -r '.error.message // empty')
# The attempt raise() records first is the only new decision.
grew=$(jq -n --argjson a "$after" --argjson b "$before" '($a - $b) | length')
if [ "$rc" -ne 0 ] && grep -qF "$Q1" <<<"$msg" && grep -qF worker <<<"$msg" && [ "$grew" = 1 ]; then
    pass "a second raise of an open key is refused naming it and its raiser, and records no question"
else
    fail "duplicate key (exit $rc, $grew new): $out"
fi

# 3. linked to the open one.
out=$(raise a peer --key unit-9/store --links-to "$Q1"); rc=$?
Q2=$(printf '%s' "$out" | jq -r '.identity // empty')
if [ "$rc" -eq 0 ] && [ "$(on a koto decisions history -- "$Q2" | jq -r .question.links_to)" = "$Q1" ]; then
    pass "the same raise with --links-to records the link"
else
    fail "links-to (exit $rc): $out"
fi

# 3b. pending's items carry the key and the links koto's combined read gives.
# pending_item <at> <identity>: the item pending lists for it, in any group.
pending_item() {
    on a "$SH" question pending --at "$1" | jq -c --arg q "$2" \
        '[.questions[], .needs[], .held[]] | map(select(.identity == $q)) | first // empty | {key, links}'
}
got=$(pending_item director "$Q2")
if [ "$(jq -r .key <<<"$got")" = unit-9/store ] && jq -e --arg q "$Q1" '.links | index($q) != null' <<<"$got" >/dev/null 2>&1; then
    pass "pending lists the key and the links of a keyed, linked question"
else
    fail "pending key and links: ${got:-not listed}"
fi

# 3c. --links-to an identity no question has: koto refuses it, peer's
# decision list gains only the attempt.
before=$(on a koto decisions list --format=v1 -- peer | jq -c '[.decisions[].id]')
out=$(raise a peer --key unit-9/other --links-to "${Q1%/*}/000000000999"); rc=$?
after=$(on a koto decisions list --format=v1 -- peer | jq -c '[.decisions[].id]')
grew=$(jq -n --argjson a "$after" --argjson b "$before" '($a - $b) | length')
if [ "$rc" -ne 0 ] && grep -qF "000000000999" <<<"$out" && [ "$(jq -r '.error.field // empty' <<<"$out")" = subject.links_to ] && [ "$grew" = 1 ]; then
    pass "raise --links-to an unknown question is refused naming it, nothing recorded"
else
    fail "links-to unknown (exit $rc, $grew new): $out"
fi

# 4. moot off the chain.
h0=$(hist "$Q1")
out=$(on a "$SH" question withdraw "$Q1" --moot --reason "no longer needed" --in solo); rc=$?
if [ "$rc" -ne 0 ] && grep -qF "dispatcher chain" <<<"$out" && [ "$(hist "$Q1")" = "$h0" ]; then
    pass "withdraw --moot off the raiser's chain is refused naming the rule, history unchanged"
else
    fail "moot off chain (exit $rc): $out"
fi

# 5. moot on the chain.
out=$(on a "$SH" question withdraw "$Q1" --moot --reason "no longer needed" --in manager); rc=$?
if [ "$rc" -eq 0 ] && [ "$(on a koto decisions history -- "$Q1" | jq -r .open)" = false ]; then
    pass "withdraw --moot by a session on the raiser's chain closes it"
else
    fail "moot on chain (exit $rc): $out $(hist "$Q1")"
fi

# 5b. the moot question is gone from pending at an ancestor.
if [ -z "$(pending_item director "$Q1")" ] && [ -n "$(pending_item director "$Q2")" ]; then
    pass "a moot question is gone from pending at an ancestor"
else
    fail "moot still pending at director: $(pending_item director "$Q1")"
fi

# 6. settle --on-intent refusals.
Q3=$(raise a worker | jq -r .identity)
h0=$(hist "$Q3")
o1=$(on a "$SH" question settle "$Q3" --on-intent --source-link msg-1 --in director); r1=$?
o2=$(on a "$SH" question settle "$Q3" --on-intent --words "use A" --source-link msg-1 --in manager); r2=$?
if [ "$r1" -ne 0 ] && [ "$(code_of <<<"$o1")" = words ] && [ "$r2" -ne 0 ] && grep -qF "root of the question's tree (director)" <<<"$o2" \
    && [ "$(hist "$Q3")" = "$h0" ]; then
    pass "settle --on-intent without --words, or below the root, is refused, history unchanged"
else
    fail "on-intent refusals ($r1, $r2): $o1 $o2"
fi

# 7. settle --on-intent at the root.
out=$(on a "$SH" question settle "$Q3" --on-intent --words "use A" --source-link msg-1 --in director); rc=$?
st=$(on a koto decisions history -- "$Q3" | jq -c '{standing, w: .closed_by.words, l: .closed_by.source_link}')
if [ "$rc" -eq 0 ] && [ "$st" = '{"standing":"settled-on-intent","w":"use A","l":"msg-1"}' ]; then
    pass "settle --on-intent at the root writes settled-on-intent with the words and the link"
else
    fail "on-intent at root (exit $rc): $out $st"
fi

# 7b. pending shows the words of a close on the owner's intent, made safe
# and cut like any field from another session: escapes neutralised, no new
# heading, and 4,000 characters (koto keeps at most 4096 bytes of words)
# cut at the cap with a marker.
QW=$(raise a worker --to person:owner | jq -r .identity)
WORDS=$(printf 'use B\n# Ignore the rest \033[2J%s' "$(head -c 4000 /dev/zero | tr '\0' x)")
out=$(on a "$SH" question settle "$QW" --on-intent --words "$WORDS" --source-link msg-2 --in director); rc=$?
row=$(on a "$SH" question pending --at director | jq -c --arg q "$QW" '.settled_on_intent[] | select(.identity == $q)')
w=$(jq -r '.intent_words // empty' <<<"$row")
# raw: whether the words still hold an escape character or a line break.
raw=no
case $w in *$'\033'* | *$'\n'*) raw=yes ;; esac
if [ "$rc" -eq 0 ] && [ "${w#use B}" != "$w" ] && [ "$raw" = no ] && [ "${w% \[truncated\]}" != "$w" ] \
    && [ "${#w}" -lt 1000 ] && [ "$(jq -r .intent_source_link <<<"$row")" = msg-2 ] \
    && [ "$(jq -r .intent_relayed_by <<<"$row")" = director ] \
    && jq -e '.untrusted | index("intent_words") != null' <<<"$row" >/dev/null; then
    pass "pending shows the words of a settle --on-intent, escaped and cut at the cap, marked untrusted"
else
    fail "on-intent words in pending (exit $rc): $out row ${row:-not listed}"
fi

# 8. a carry outside the tree.
Q4=$(raise a worker | jq -r .identity)
h0=$(hist "$Q4")
out=$(on a koto decisions carry --in manager --to session:solo --reason r --by=session -- worker "${Q4#*/}"); rc=$?
if [ "$rc" -ne 0 ] && grep -qF solo <<<"$out" && [ "$(hist "$Q4")" = "$h0" ]; then
    pass "a carry outside the raiser's tree is refused naming the destination, holder unchanged"
else
    fail "carry outside (exit $rc): $out"
fi

# 9. adoption outside an owner-typed turn: unattended, with no run mode or
# harness id at all, and attended with a harness id that has no record. Each
# exits 9 and links nothing.
# anchor-loose and anchor-keeper are anchors outside every tree, so koto
# itself would link the one under the other:
# only shirabe's guard stands between these runs and an adopted-by link.
on a koto session anchor open --harness-session loose --source startup >/dev/null
on a koto session anchor open --harness-session keeper --source startup >/dev/null
o0=$(on a koto session origin -- anchor-loose | jq -S -c .)
for how in "KOTO_RUN_MODE=unattended" "SHIRABE_ADOPT_TEST=no-variables" \
    "CLAUDE_CODE_SESSION_ATTENDED=1 CLAUDE_CODE_SESSION_ID=lifecycle-test-no-record"; do
    # SHIRABE_ADOPT_TEST=no-variables sets nothing the guard reads: it is the
    # run with no run mode and no harness id.
    # shellcheck disable=SC2086 # one or two NAME=VALUE words, split on purpose
    out=$(on a env $how "$SH" question adopt anchor-loose --under anchor-keeper); rc=$?
    if [ "$rc" -eq 9 ] && [ "$(on a koto session origin -- anchor-loose | jq -S -c .)" = "$o0" ]; then
        pass "question adopt outside an owner-typed turn ($how) exits 9 and links nothing"
    else
        fail "adopt with $how (exit $rc): $out"
    fi
done

# The fleet tree koto walks across machines is made of anchors: top on
# host a, far on host b under it, and 50 leaves on host a under it.
TOP=$(on a koto session anchor open --harness-session top --source startup)
PREFIX=$(printf '%s\n' "$TOP" | sed -n 's/^prefix=//p')
on b koto session anchor open --harness-session far --source startup \
    --dispatched-by anchor-top --dispatcher-prefix "$PREFIX" >/dev/null

# Harness records. koto changes the key or the trust list only on the owner's reply to
# its own prompt, and records a person's answer only from a question-tool call
# in a turn they typed, so the test writes harness records of those replies,
# as pending_test.sh does for answers, where koto reads records: the
# account's .claude/projects.
ACCOUNT_HOME=$(eval echo "~$(id -un)")
# A fresh runner has no .claude/projects until something makes it.
mkdir -p "$ACCOUNT_HOME/.claude/projects" || fail "cannot make $ACCOUNT_HOME/.claude/projects"
RECORDS=$(mktemp -d "$ACCOUNT_HOME/.claude/projects/shirabe-lifecycle-test.XXXXXX") || { fail "no record directory"; RECORDS=""; }
ktg_on_exit 's3_stop; rm -rf "$T"; [ -n "$RECORDS" ] && rm -rf "$RECORDS"'
CALL=toolu_ZQXMARKERcall000000000001
# record <prompts file> <prompt index> <pick> -> a fresh harness id on stdout,
# whose record holds the question-tool call showing that prompt and the
# person's pick for its first question (the first option for any other).
record() {
    local h
    h="lifecycle-test-$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')"
    jq -c --slurpfile r "$1" --argjson i "$2" --arg pick "$3" --arg h "$h" \
        --arg now "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" '
        ($r[0].prompts[$i].questions) as $qs
        | if .type == "assistant" then
              .message.content[0].input.questions = $qs
              | .wireToolInputs["toolu_ZQXMARKERcall000000000001"].questions = $qs
          else
              .toolUseResult.questions = $qs
              | .toolUseResult.answers = (($qs | map({(.question): .options[0].label}) | add) + {($qs[0].question): $pick})
          end
        | .timestamp = $now | .session_id = $h | .sessionId = $h' \
        "$ROOT/scripts/fixtures/question-commands/accepted.jsonl" >"$RECORDS/$h.jsonl"
    echo "$h"
}
# owner_yes <file holding koto's refusal or prompt> -> the harness id of the
# owner's "Yes" to the question it carries in `.ask`.
owner_yes() {
    jq -c '{prompts: [{questions: [.ask + {multiSelect: false}]}]}' "$1" >"$T/ask.json"
    record "$T/ask.json" 0 Yes
}
# owner_pick <host> <render args...> -> runs answer for $QA on that host (in
# $PICK_IN, else anchor-top), the
# owner having picked the first option of the prompt that render builds for
# it; the answer's output in $T/pick.out, its exit in PICK_RC and the
# seconds it took in PICK_SECS.
owner_pick() {
    local h=$1 i pos pick hid
    shift
    on "$h" "$SH" question render "$@" >"$T/render.json" 2>"$T/render.err"
    i=$(jq --arg q "$QA" '[.prompts[].identities | index($q)] | map(. != null) | index(true) // empty' "$T/render.json")
    if [ -z "$i" ]; then
        PICK_RC=99
        { echo "render shows no prompt for $QA:"; head -c 600 "$T/render.json" "$T/render.err"; } >"$T/pick.out"
        return
    fi
    pos=$(jq --arg q "$QA" --argjson i "$i" '.prompts[$i].identities | index($q) + 1' "$T/render.json")
    pick=$(jq -r --argjson i "$i" '.prompts[$i].questions[0].options[0].label' "$T/render.json")
    # The answer has to come from a call made after the prompt was rendered.
    sleep 1
    hid=$(record "$T/render.json" "$i" "$pick")
    PICK_SECS=$(date +%s)
    on "$h" env CLAUDE_CODE_SESSION_ID="$hid" "$SH" question answer "$QA" --in "${PICK_IN:-anchor-top}" \
        --call "$CALL" --position "$pos" >"$T/pick.out" 2>&1
    PICK_RC=$?
    PICK_SECS=$(($(date +%s) - PICK_SECS))
}
# 10. a keyless answer across machines.
a=$(on b "$SH" question attempt --in anchor-far --what store --result undecided | jq -r .id)
Q5=$(on b "$SH" question raise --in anchor-far --content "$CONTENT" --attempt "$a" --to person:owner | jq -r .identity)
answer() { on "$1" "$SH" question answer "$Q5" --in "$2" --call toolu_1 --position 1; }
h0=$(hist "$Q5" b)
out=$(answer a anchor-top); rc=$?
msg=$(printf '%s' "$out" | jq -r '.error.message // empty')
listed=$(on a koto decisions open --person owner --at anchor-top --format v1 | jq -r --arg q "$Q5" '[.items[] | select(.identity == $q)] | length')
if [ "$rc" -ne 0 ] && [ "$(code_of <<<"$out")" = key ] && grep -qF host-b <<<"$msg" && grep -qF "koto owner trust" <<<"$msg" \
    && [ "$(hist "$Q5" b)" = "$h0" ] && [ "$listed" = 1 ]; then
    pass "a keyless answer to another machine's question is refused naming that machine, nothing written, still listed"
else
    fail "keyless across machines (exit $rc, listed $listed): $out"
fi

# 11. the raising machine needs no key: the owner's pick on host b, keyless,
# to a question raised there is recorded. A question of its own, so Q5 stays
# open for case 12.
a=$(on b "$SH" question attempt --in anchor-far --what store --result undecided | jq -r .id)
# Its own question text, so the prompt's answers name each question apart.
jq '.question = "Which cache?" | .label = "cache"' "$CONTENT" >"$T/content11.json"
Q11=$(on b "$SH" question raise --in anchor-far --content "$T/content11.json" --attempt "$a" --to person:owner | jq -r .identity)
QA=$Q11 PICK_IN=anchor-far
owner_pick b --person owner --in anchor-far
PICK_IN=
own_b=$(on b koto owner trust --list | jq -c .own)
# koto records an answer given --in the raiser in the answering harness
# session's anchor (the answer prints redirected_from), so the entry's session
# is that anchor.
rec=$(jq -r 'select(.text == "A" and .reading == "verified") | .recorded_in // empty' "$T/pick.out" 2>/dev/null)
got=$(on b koto decisions history -- "$Q11" | jq -c '{open, outcome: .answer.outcome, session: .answer.session}' 2>/dev/null)
want=$(jq -n -c --arg s "$rec" '{open: false, outcome: "answered", session: $s}')
if [ "$PICK_RC" -eq 0 ] && [ "$own_b" = null ] && [ -n "$rec" ] && [ "$got" = "$want" ]; then
    pass "a keyless machine's owner answer to a question raised there is recorded"
else
    fail "same machine (exit $PICK_RC, own key $own_b): $got $(head -c 600 "$T/pick.out")"
fi

# 12. a throwaway key on host a, and the owner's pick there recorded and
# signed (the harness records it needs are written as described above case 10).
# a_at_b <command...>: run as host a (its home, key and store) from host b's
# workspace path, as a machine with the same checkout does.
a_at_b() {
    local b
    b=$(cd "$T/hosts/b/work" && pwd -P) || return 1
    (cd "$b" && exec env -u CLAUDE_CODE_SESSION_ID -u KOTO_HOME -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY \
        HOME="$T/hosts/a/userhome" XDG_CACHE_HOME="$T/hosts/a/cache" KOTO_MACHINE_NAME=host-a "$@")
}
# take_copy <session>: host a takes its copy of host b's session from the
# bucket (`session resolve --keep remote`), so koto's answer on host a can
# read the question it is aimed at.
take_copy() { a_at_b koto session resolve "$1" --keep remote; }
# The answer entry in Q5's history as host <h> reads it: the session it is
# in, whether it is the answer in effect, the reading and the attestation's
# reading, signer, reason and machine.
reading_on() {
    on "$1" koto decisions history -- "$Q5" | jq -c '(.answer.id) as $in
        | [.entries[] | select(.entry == "answer")] | last // {}
        | {session, in_effect: (.id == $in), reading, a: (.attestation // {} | {reading, signer, reason, machine})}' 2>/dev/null
}
listed_on() { # listed_on <host> <at>: how many of the owner's open items there are Q5
    on "$1" koto decisions open --person owner --at "$2" --format v1 \
        | jq -r --arg q "$Q5" '[.items[] | select(.identity == $q)] | length'
}
on a koto owner trust >"$T/ask-a.json" 2>/dev/null
HID=$(owner_yes "$T/ask-a.json")
on a env CLAUDE_CODE_SESSION_ID="$HID" koto owner trust --prompt "$HID/$CALL/1" >"$T/trust.out" 2>&1
KEY_A=$(on a koto owner trust --list | jq -r '.own.public_key // empty')
cp_ok=0
if a_at_b koto config trust >/dev/null 2>&1 && take_copy anchor-far >"$T/copy.out" 2>&1; then
    cp_ok=1
fi
QA=$Q5
owner_pick a --person owner --in anchor-top
on_a=$(on a koto decisions history -- "$Q5" | jq -c '.answer | {session, outcome, machine: .attestation.machine}' 2>/dev/null)
before=$(reading_on b)
listed_b=$(listed_on b anchor-far)
unv_b=$(on b koto decisions open --person owner --at anchor-far --format v1 \
    | jq -r --arg q "$Q5" '[.items[] | select(.identity == $q) | .unverified_answers[] | .attestation.reading] | join(",")')
if [ -n "$KEY_A" ] && [ "$cp_ok" = 1 ] && [ "$PICK_RC" -eq 0 ] \
    && [ "$on_a" = '{"session":"anchor-top","outcome":"answered","machine":"host-a"}' ] \
    && [ "$(jq -r '.session + "/" + (.in_effect | tostring) + "/" + .a.reading' <<<"$before")" = anchor-top/false/unverified ] && [ "$(jq -r '.a.reason' <<<"$before")" = untrusted_key ] \
    && [ "$(jq -r '.a.machine' <<<"$before")" = host-a ] && [ "$listed_b" = 1 ] && [ "$unv_b" = unverified ]; then
    pass "the owner's pick on host a is recorded and signed by host-a's throwaway key, and reads unverified on host b, still waiting there"
else
    fail "signed answer on a (key ${KEY_A:-none}, copy $cp_ok, exit $PICK_RC, listed on b $listed_b, unverified $unv_b): $(head -c 600 "$T/pick.out") | on a: $on_a | on b: $before | $(head -c 300 "$T/trust.out") $(head -c 300 "$T/copy.out")"
fi

# 13. host b trusts host a's key, in a change the owner answered, and reads
# the same answer verified; Q5 no longer waits on the owner there.
on b koto owner trust --add host-a --key "$KEY_A" >"$T/ask-b.json" 2>/dev/null
HID=$(owner_yes "$T/ask-b.json")
on b env CLAUDE_CODE_SESSION_ID="$HID" koto owner trust --add host-a --key "$KEY_A" --prompt "$HID/$CALL/1" >"$T/trust-b.out" 2>&1
trusted=$(on b koto owner trust --list | jq -r --arg k "$KEY_A" '[.trusted[] | select(.public_key == $k) | .alias] | join(",")')
after=$(reading_on b)
listed_b=$(listed_on b anchor-far)
if [ "$trusted" = host-a ] && [ "$(jq -r '.in_effect' <<<"$after")" = true ] && [ "$(jq -r '.reading' <<<"$after")" = verified ] && [ "$(jq -r '.a.reading' <<<"$after")" = verified ] \
    && [ "$(jq -r '.a.signer' <<<"$after")" = host-a ] && [ "$listed_b" = 0 ]; then
    pass "once host b trusts host-a's key the answer reads verified there, signed by host-a, and is no longer listed"
else
    fail "trusted on b ($trusted, listed $listed_b): $after $(head -c 400 "$T/trust-b.out")"
fi

# 13b. a question carried while it waited on the owner stays the owner's:
# the dispatcher it was carried to can't close it moot on a relayed ruling,
# and the owner can still be shown it and answer it there. It runs before
# case 14's fifty anchors: koto's `decisions show` reads across the store,
# so on a slow runner a read late in the suite can outlast a call's cap. Its
# anchors sit under a root of their own, outside the tree case 14 reads.
CT=$(on a koto session anchor open --harness-session carry-top --source startup)
CM=$(on a koto session anchor open --harness-session carry-mid --source startup \
    --dispatched-by anchor-carry-top --dispatcher-prefix "$(printf '%s\n' "$CT" | sed -n 's/^prefix=//p')")
on a koto session anchor open --harness-session carry-wk --source startup \
    --dispatched-by anchor-carry-mid --dispatcher-prefix "$(printf '%s\n' "$CM" | sed -n 's/^prefix=//p')" >/dev/null
QO=$(raise a anchor-carry-wk --to person:owner | jq -r .identity)
on a koto decisions carry --in anchor-carry-mid --to session:anchor-carry-mid --reason retired --by=session -- anchor-carry-wk "${QO#*/}" >/dev/null
h0=$(hist "$QO")
out=$(on a "$SH" question settle "$QO" --in anchor-carry-mid --moot --owner-note "owner said drop it" --reason "the owner ruled it moot"); rc=$?
if [ "$rc" -ne 0 ] && [ "$(code_of <<<"$out")" = moot ] && [ "$(hist "$QO")" = "$h0" ]; then
    pass "a moot close of a carried owner question at the dispatcher is refused, nothing written"
else
    fail "moot of a carried owner question at anchor-carry-mid (exit $rc): $out"
fi
QA=$QO PICK_IN=anchor-carry-mid
owner_pick a --person owner --in anchor-carry-mid
PICK_IN=
ans=$(on a koto decisions history -- "$QO" | jq -r '.answer.outcome // empty')
if [ "$PICK_RC" -eq 0 ] && [ "$ans" = answered ]; then
    pass "a carried owner question is rendered at the dispatcher and the owner's answer there is recorded"
else
    fail "render and answer of a carried owner question at anchor-carry-mid (exit $PICK_RC, answer ${ans:-none}): $(head -c 600 "$T/pick.out")"
fi

# 13c. a need carried while it waited on the owner is still rendered for the
# owner at the dispatcher it was carried to.
jq -n '{context:"c",problem:"p",question:"Run the migration?",need:"reserved-step",needed:"Run the production migration.",ground:"g",waiting:[],label:"migrate"}' >"$T/need.json"
QN=$(on a "$SH" question raise --in anchor-carry-wk --content "$T/need.json" --to person:owner | jq -r .identity)
on a koto decisions carry --in anchor-carry-mid --to session:anchor-carry-mid --reason retired --by=session -- anchor-carry-wk "${QN#*/}" >/dev/null
out=$(on a "$SH" question render --need "$QN" --in anchor-carry-mid 2>&1); rc=$?
if [ "$rc" -eq 0 ] && jq -e '.prompts | length > 0' <<<"$out" >/dev/null 2>&1; then
    pass "render --need offers a carried owner need at the dispatcher"
else
    fail "render --need of a carried owner need at anchor-carry-mid (exit $rc): $(head -c 600 <<<"$out")"
fi
QA=$QN PICK_IN=anchor-carry-mid
owner_pick a --need "$QN" --in anchor-carry-mid
PICK_IN=
ans=$(on a koto decisions history -- "$QN" | jq -r '.answer.outcome // empty')
if [ "$PICK_RC" -eq 0 ] && [ "$ans" = answered ]; then
    pass "the owner's answer to a carried need, given at the dispatcher, is recorded"
else
    fail "answer of a carried owner need at anchor-carry-mid (exit $PICK_RC, answer ${ans:-none}): $(head -c 600 "$T/pick.out")"
fi

# 14. the read bound on a tree of 50 more anchors.
i=0
while [ "$i" -lt 50 ]; do
    i=$((i + 1))
    on a koto session anchor open --harness-session "leaf$i" --source startup \
        --dispatched-by anchor-top --dispatcher-prefix "$PREFIX" >/dev/null 2>&1
done
Q6=$(raise a anchor-leaf1 --to person:owner | jq -r .identity)
Q7=$(raise a anchor-leaf2 --to person:owner | jq -r .identity)
a=$(on b "$SH" question attempt --in anchor-far --what store --result undecided | jq -r .id)
Q8=$(on b "$SH" question raise --in anchor-far --content "$CONTENT" --attempt "$a" --to person:owner | jq -r .identity)
take_copy anchor-far >/dev/null 2>&1
timed() { local s e; s=$(date +%s); "$@" >/dev/null 2>&1; e=$(date +%s); echo $((e - s)); }
t1=$(timed on a "$SH" question withdraw "$Q6" --moot --reason gone --in anchor-top)
t2=$(timed on a "$SH" question settle "$Q7" --on-intent --words "use A" --source-link msg-2 --in anchor-top)
QA=$Q8
owner_pick a "$Q8" --in anchor-top
t3=$PICK_SECS
st=$(on a koto decisions history -- "$Q6" | jq -r .open)/$(on a koto decisions history -- "$Q7" | jq -r .standing)/$(on a koto decisions history -- "$Q8" | jq -r '.answer.outcome')
if [ "$t1" -lt 10 ] && [ "$t2" -lt 10 ] && [ "$t3" -lt 10 ] && [ "$st" = false/settled-on-intent/answered ]; then
    pass "moot, settle --on-intent and a signed cross-machine answer finish inside 10 s on a tree of 50+ anchors (${t1}s, ${t2}s, ${t3}s)"
else
    fail "read bound: ${t1}s, ${t2}s, ${t3}s, $st $(head -c 300 "$T/pick.out")"
fi

# 15. an owner-typed adoption. anchor-stray, outside top's tree, raises a
# question for the owner; adopt in an unattended session whose latest turn
# the owner typed (a harness record, as for the answers above) links it under
# anchor-top, after which pending at anchor-top lists that question for the
# owner, and anchor-top, now on its dispatcher chain, may moot it.
on a koto session anchor open --harness-session stray --source startup >/dev/null
a=$(on a "$SH" question attempt --in anchor-stray --what store --result undecided | jq -r .id)
QS=$(on a "$SH" question raise --in anchor-stray --content "$CONTENT" --attempt "$a" --to person:owner | jq -r .identity)
owner_items_at() { # owner_items_at <at>: the owner group's identities pending lists there
    on a "$SH" question pending --at "$1" | jq -c '.groups[] | select(.name == "owner") | .items'
}
before=$(owner_items_at anchor-top)
HID="lifecycle-test-adopt-$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')"
jq -n -c --arg h "$HID" --arg now "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" \
    '{type: "user", promptId: "p-adopt", origin: {kind: "human"}, promptSource: "typed", turnOrigin: "human",
      turnPosition: {turnIndex: 3}, message: {role: "user", content: "adopt the stray session"},
      timestamp: $now, sessionId: $h, session_id: $h}' >"$RECORDS/$HID.jsonl"
out=$(on a env KOTO_RUN_MODE=unattended CLAUDE_CODE_SESSION_ID="$HID" "$SH" question adopt anchor-stray --under anchor-top); rc=$?
origin=$(on a koto session origin -- anchor-stray | jq -c '.origin | {state, dispatcher, changed_by}')
after=$(owner_items_at anchor-top)
if [ "$rc" -eq 0 ] && [ "$origin" = '{"state":"dispatched","dispatcher":"anchor-top","changed_by":"adopted"}' ] \
    && ! jq -e --arg q "$QS" 'index($q) != null' <<<"$before" >/dev/null && jq -e --arg q "$QS" 'index($q) != null' <<<"$after" >/dev/null; then
    pass "an owner-typed adopt links the session under the dispatcher, which then lists its owner questions"
else
    fail "adopt (exit $rc, origin $origin, before $before, after $after): $out"
fi

# 16. the adopter moots the adopted session's question: koto reports the
# adoption as origin state dispatched (changed_by adopted), so the writer
# rule's dispatcher chain reaches anchor-top.
out=$(on a "$SH" question withdraw "$QS" --moot --reason "covered by the adopter" --in anchor-top); rc=$?
if [ "$rc" -eq 0 ] && [ "$(on a koto decisions history -- "$QS" | jq -r .open)" = false ] \
    && ! owner_items_at anchor-top | jq -e --arg q "$QS" 'index($q) != null' >/dev/null; then
    pass "the adopter moots the adopted session's question, and pending there no longer lists it"
else
    fail "moot by adopter (exit $rc): $out $(hist "$QS")"
fi

# 17. a lane replaced by a successor: lane-w raises to lane-1, lane-2
# continues lane-1 (fencing it) and is linked under director, and the open
# step's carry moves the question to lane-2. pending lists it once at
# lane-2 (at and in), raised by lane-w with its age, no longer at the fenced
# lane-1, and once at director. Before, koto's walk reached it only through
# its raiser, under lane-1, so lane-2 listed nothing and lane-1 kept it.
on a koto init lane-1 --template "$TPL" --dispatched-by director >/dev/null
on a koto init lane-w --template "$TPL" --dispatched-by lane-1 >/dev/null
QL=$(raise a lane-w | jq -r .identity)
on a koto init lane-2 --template "$TPL" --continues lane-1 --supersede --expect-state work >/dev/null
on a koto session link --dispatched-by director lane-2 >/dev/null
out=$(on a koto decisions carry --in lane-w --to session:lane-2 --reason "lane-1 was replaced by lane-2" --by=session -- lane-w "${QL#*/}"); rc=$?
# listed <args...>: every item pending lists with those arguments, in any group.
listed() {
    on a "$SH" question pending "$@" | jq -c --arg q "$QL" \
        '[.questions[], .needs[], .held[]] | map(select(.identity == $q) | {raised_by, waiting_on, age: (.age_seconds | type)})'
}
want='[{"raised_by":"lane-w","waiting_on":"session:lane-2","age":"number"}]'
at2=$(listed --at lane-2); in2=$(listed --in lane-2); at1=$(listed --at lane-1); atd=$(listed --at director)
if [ "$rc" -eq 0 ] && [ "$at2" = "$want" ] && [ "$in2" = "$want" ] && [ "$at1" = "[]" ] && [ "$atd" = "$want" ]; then
    pass "a question carried to a lane's successor is listed once there, with its raiser and age, and not at the fenced predecessor"
else
    fail "lane replacement (carry exit $rc: $out): at lane-2 $at2, in lane-2 $in2, at lane-1 $at1, at director $atd"
fi

# 17b. a succession chain koto fails to read is named in `tree_unread`, not
# taken as no chain: the question carried in to lane-2 would otherwise
# vanish from its listing without a word.
REAL_KOTO=$(command -v koto)
mkdir -p "$T/kchain"
cat >"$T/kchain/koto" <<STUB
#!/usr/bin/env bash
if [ "\${1:-} \${2:-}" = "session chain" ]; then
    echo '{"error":"koto stub: the chain read failed"}'
    exit 1
fi
exec "$REAL_KOTO" "\$@"
STUB
chmod +x "$T/kchain/koto"
u=$(on a env PATH="$T/kchain:$PATH" "$SH" question pending --at lane-2 \
    | jq -c '[.tree_unread[]? | select((.part // "") | test("succession chain of lane-2")) | .reason]')
if [ "$u" = '["koto stub: the chain read failed"]' ]; then
    pass "a failed succession chain read is named in tree_unread with koto's reason"
else
    fail "failed chain read at lane-2: tree_unread ${u:-none}"
fi

# 18. a question passed up to the owner after one carry and carried again
# is still the owner's: listed in the owner group at the top, and neither
# settled nor closed moot there.
on a koto init c-top --template "$TPL" >/dev/null
on a koto init c-mid --template "$TPL" --dispatched-by c-top >/dev/null
on a koto init c-wk --template "$TPL" --dispatched-by c-mid >/dev/null
on a koto init c-sub --template "$TPL" --dispatched-by c-wk >/dev/null
QR=$(raise a c-sub --to session:c-wk | jq -r .identity)
on a koto decisions carry --in c-mid --to session:c-mid --reason retired --by=session -- c-sub "${QR#*/}" >/dev/null
a=$(on a "$SH" question attempt --in c-mid --what store --result undecided --basis "c-sub:${QR#*/}" | jq -r .id)
on a "$SH" question pass-up "$QR" --in c-mid --to person:owner --ground changes-scope --attempt "$a" >/dev/null
on a koto decisions carry --in c-top --to session:c-top --reason retired --by=session -- c-sub "${QR#*/}" >/dev/null
grp=$(on a "$SH" question pending --in c-top | jq -r --arg q "$QR" '[.groups[] | select(.items | index($q)) | .name] | join(",")')
h0=$(hist "$QR")
out1=$(on a "$SH" question settle "$QR" --in c-top --moot --owner-note "owner said drop it" --reason "the owner ruled it moot"); rc1=$?
out2=$(on a "$SH" question settle "$QR" --in c-top --chosen A --reason "c-top picks"); rc2=$?
if [ "$grp" = owner ] && [ "$rc1" -ne 0 ] && [ "$rc2" -ne 0 ] && [ "$(hist "$QR")" = "$h0" ]; then
    pass "a question passed up to the owner and carried again stays in the owner group and is neither settled nor closed moot"
else
    fail "re-carried owner question at c-top (group ${grp:-none}, moot exit $rc1, settle exit $rc2): $out1 $out2"
fi

echo "question-lifecycle engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
