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
#   4. withdraw --moot by a session off the raiser's chain is refused naming
#      the writer rule, history unchanged;
#   5. withdraw --moot by a session on the chain writes the moot close;
#   6. settle --on-intent without --words, and one run below the tree's
#      root, are refused naming what's missing and the rule, history unchanged;
#   7. settle --on-intent at the root writes settled-on-intent with the words
#      and the link;
#   8. a carry to a destination outside the raiser's tree is refused naming
#      it, and the question keeps its holder;
#   9. question adopt outside an owner-typed turn exits 9 and koto's origin
#      for the session is unchanged;
#  10. answer on a keyless machine to a question raised on the other machine
#      exits non-zero naming the raising machine and `koto owner trust`,
#      history unchanged and the question still open;
#  11. the same machine's answer to its own question is not refused for a key;
#  12. once the answering machine enrols a throwaway key, the key refusal no
#      longer applies;
#  13. with 50 more anchors in the tree, moot, settle --on-intent and the
#      answer refusal each finish inside the 10-second read bound.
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

# 8. a carry outside the tree.
Q4=$(raise a worker | jq -r .identity)
h0=$(hist "$Q4")
out=$(on a koto decisions carry --in manager --to session:solo --reason r --by=session -- worker "${Q4#*/}"); rc=$?
if [ "$rc" -ne 0 ] && grep -qF solo <<<"$out" && [ "$(hist "$Q4")" = "$h0" ]; then
    pass "a carry outside the raiser's tree is refused naming the destination, holder unchanged"
else
    fail "carry outside (exit $rc): $out"
fi

# 9. adoption outside an owner-typed turn.
o0=$(on a koto session origin -- solo | jq -S -c .)
out=$(on a env KOTO_RUN_MODE=unattended "$SH" question adopt solo --under director); rc=$?
if [ "$rc" -eq 9 ] && [ "$(on a koto session origin -- solo | jq -S -c .)" = "$o0" ]; then
    pass "question adopt outside an owner-typed turn exits 9 and links nothing"
else
    fail "adopt (exit $rc): $out"
fi

# The fleet tree koto walks across machines is made of anchors: top on
# host a, far on host b under it, and 50 leaves on host a under it.
TOP=$(on a koto session anchor open --harness-session top --source startup)
PREFIX=$(printf '%s\n' "$TOP" | sed -n 's/^prefix=//p')
on b koto session anchor open --harness-session far --source startup \
    --dispatched-by anchor-top --dispatcher-prefix "$PREFIX" >/dev/null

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

# 11. the raising machine needs no key.
out=$(answer b anchor-far)
if [ "$(code_of <<<"$out")" != key ]; then
    pass "an answer on the raising machine is not refused for a missing key"
else
    fail "same machine: $out"
fi

# 12. a throwaway key, made in the scratch host's own home, lifts the refusal.
# koto makes the key only on the owner's reply to its own prompt, so the
# test writes a harness record of that reply (a "Yes"), as pending_test.sh
# does for answers, where koto reads records: the account's .claude/projects.
ACCOUNT_HOME=$(eval echo "~$(id -un)")
RECORDS=$(mktemp -d "$ACCOUNT_HOME/.claude/projects/shirabe-lifecycle-test.XXXXXX") || { fail "no record directory"; RECORDS=""; }
ktg_on_exit 's3_stop; rm -rf "$T"; [ -n "$RECORDS" ] && rm -rf "$RECORDS"'
ASK=$(on a koto owner trust 2>/dev/null | jq -c '{prompts: [{questions: [.ask + {multiSelect: false}]}]}')
HID="lifecycle-test-$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')"
printf '%s\n' "$ASK" >"$T/ask.json"
jq -c --slurpfile r "$T/ask.json" --arg h "$HID" --arg now "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" '
    ($r[0].prompts[0].questions) as $qs
    | if .type == "assistant" then
          .message.content[0].input.questions = $qs
          | .wireToolInputs["toolu_ZQXMARKERcall000000000001"].questions = $qs
      else
          .toolUseResult.questions = $qs
          | .toolUseResult.answers = {($qs[0].question): "Yes"}
      end
    | .timestamp = $now | .session_id = $h | .sessionId = $h' \
    "$ROOT/scripts/fixtures/question-commands/accepted.jsonl" >"$RECORDS/$HID.jsonl"
on a env CLAUDE_CODE_SESSION_ID="$HID" koto owner trust --prompt "$HID/toolu_ZQXMARKERcall000000000001/1" >"$T/trust.out" 2>&1
out=$(answer a anchor-top)
if [ "$(on a koto owner trust --list | jq -r '.own != null')" = true ] && [ "$(code_of <<<"$out")" != key ]; then
    pass "with an enrolled throwaway key the key refusal no longer applies"
else
    fail "enrolled key: $out $(head -c 400 "$T/trust.out")"
fi

# 13. the read bound on a tree of 50 more anchors.
i=0
while [ "$i" -lt 50 ]; do
    i=$((i + 1))
    on a koto session anchor open --harness-session "leaf$i" --source startup \
        --dispatched-by anchor-top --dispatcher-prefix "$PREFIX" >/dev/null 2>&1
done
Q6=$(raise a anchor-leaf1 --to person:owner | jq -r .identity)
Q7=$(raise a anchor-leaf2 --to person:owner | jq -r .identity)
timed() { local s e; s=$(date +%s); "$@" >/dev/null 2>&1; e=$(date +%s); echo $((e - s)); }
t1=$(timed on a "$SH" question withdraw "$Q6" --moot --reason gone --in anchor-top)
t2=$(timed on a "$SH" question settle "$Q7" --on-intent --words "use A" --source-link msg-2 --in anchor-top)
t3=$(timed answer a anchor-top)
st=$(on a koto decisions history -- "$Q6" | jq -r .open)/$(on a koto decisions history -- "$Q7" | jq -r .standing)
if [ "$t1" -lt 10 ] && [ "$t2" -lt 10 ] && [ "$t3" -lt 10 ] && [ "$st" = false/settled-on-intent ]; then
    pass "moot, settle --on-intent and answer finish inside 10 s on a tree of 50+ anchors (${t1}s, ${t2}s, ${t3}s)"
else
    fail "read bound: ${t1}s, ${t2}s, ${t3}s, $st"
fi

echo "question-lifecycle engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
