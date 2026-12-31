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
#  12. with a throwaway key enrolled on host b (an owner-typed `koto owner
#      trust`), the owner's pick there to a question raised there is recorded
#      by answer (exit 0), signed by host-b; on host a, which doesn't trust
#      host-b, that answer reads unverified (untrusted_key), and the question
#      stays listed waiting on the owner with it unverified;
#  13. once host a trusts host-b's key (`koto owner trust --add`, in a change
#      the owner answered), the same answer reads verified there, signed by
#      host-b, and koto's open read on host a no longer lists the question;
#  14. with 50 more anchors in the tree, moot and settle --on-intent each
#      finish inside the 10-second read bound;
# 14b. so does a signed answer on host b to a fresh question raised there;
#  15. question adopt in an unattended session whose latest turn the owner
#      typed links an anchor outside the tree under anchor-top (koto's origin
#      for it: dispatched, by anchor-top, changed_by adopted), and pending at
#      anchor-top then lists the adopted anchor's owner question;
#  16. anchor-top moots that question: the dispatcher chain follows the
#      adoption, and pending no longer lists it;
# 16b. on koto 0.64.0 and later, the owner's pick on host a, which has a key of
#      its own and a copy of host b's raiser taken from the bucket, is refused
#      (exit 4, session_place_unread): the raiser runs on host b, no answer is
#      recorded on either host, and the question stays open and listed there.
#      An older koto records that pick, so there the case prints a NOTE and
#      counts as neither passed nor failed;
#  17. a question carried to a lane's successor (koto init --continues
#      --supersede, then the open step's carry) is listed once at the
#      successor with its raiser and age, not at the fenced predecessor;
#  18. a question passed up to the owner and carried again stays in the owner
#      group and is neither settled nor closed moot;
#  19. a review question of a provisional decision closed without the owner's
#      answer (settle --on-intent, a withdrawal, withdraw --moot) and a second
#      one closed on their pick: the listing at the root and at the session
#      that decided shows the pick, and a further --review raises nothing.
#
# The cases that need a person's answer or typed turn (11, 12, 13, the answers
# of 13b, 13c and 13e, 13d, 14b, 15, 16 and 16b) install harness records. They
# go under a stand-in account home, which only debug builds of koto and shirabe
# read (KOTO_TEST_ACCOUNT_HOME). With release builds they go under the real one
# only on a GitHub-hosted Actions runner; anywhere else each of those cases
# prints a SKIP line and the rest of the suite runs to its own result. On
# GitHub Actions a run that would skip them fails instead, so a pass there
# means they ran.
#
# A case judges a listing only once it is complete (complete_listing below).
#
# Needs koto, jq, python3 and a built shirabe (SHIRABE_BIN, else
# target/release/shirabe, else target/debug/shirabe); skips itself (exit 87)
# without one.
# Usage: bash skills/pending/scripts/question-lifecycle_engine_test.sh [tree|machines]
#
# The cases come in two parts, each run after the shared setup: tree is 1 to 9
# and 17 to 19, on host a's local tree, and machines is 10 to 16, on the
# anchors both hosts read. With no argument both run. Each part is a script
# case of its own (scripts/cases/pending.sh), and a numbered case outside both
# parts fails the suite.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

PART=${1:-all}
case "$PART" in
    all | tree | machines) ;;
    *) echo "usage: question-lifecycle_engine_test.sh [tree|machines]" >&2; exit 2 ;;
esac
# part <name>: whether this run has that part.
part() { [ "$PART" = all ] || [ "$PART" = "$1" ]; }

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../../.." && pwd)
CH="$ROOT/skills/coordinate/scripts"
for bin in koto jq python3; do
    command -v "$bin" >/dev/null 2>&1 || suite_skip "$bin not on PATH -- the engine cases did not run"
done
SH="${SHIRABE_BIN:-}"
[ -n "$SH" ] || for c in "$ROOT/target/release/shirabe" "$ROOT/target/debug/shirabe"; do
    [ -x "$c" ] && { SH=$c; break; }
done
[ -n "$SH" ] && [ -x "$SH" ] || suite_skip "no built shirabe -- the engine cases did not run"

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
SELF="$PENDING/question-lifecycle_engine_test.sh"
pass() { PASS=$((PASS + 1)); echo "PASS: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }

# Where harness records go: scripts/lib/test-account-home.sh decides, and
# skip_record prints a case that needs one when there is nowhere to write it.
. "$ROOT/scripts/lib/test-account-home.sh"
records_home_choose "$T" "$(command -v koto)" "$SH"
case $? in
    0) ;;
    1) fail "$RECORDS_WHY" ;;
    *) echo "FAIL: $RECORDS_WHY"; exit 1 ;;
esac
if [ -n "$RECORDS_HOME" ]; then
    records_dir_make shirabe-lifecycle-test || { echo "FAIL: $RECORDS_WHY"; exit 1; }
    ktg_on_exit 's3_stop; rm -rf "$T" "$RECORDS"'
fi

# How long a case waits for a complete listing, in seconds. When the bucket
# drops a connection, koto's combined read names the parts it couldn't read
# and can still show a closed question as open (shirabe#2768). The fake S3
# server's listen queue keeps that rare, and this wait is the backstop. The
# limit is for a heavily loaded machine: at load averages of 30 to 60 a
# listing of the 50-anchor tree took 4 to 10 seconds, so 60 is at least five
# reads, and it is longer than the 55 one listing takes when it runs to every
# cap (25 for the combined read, FLEET_READ_TIMEOUT, 10 for this machine's
# store when that leaves anything unread, CALL_TIMEOUT, and 20 for the
# questions' own reads, LISTING_BUDGET). It can't be much longer: an eval case gets 300
# seconds in all, and both parts together took up to about 205 of them under
# that load.
# For the same reason only one listing waits the limit out. The suite has
# failed by then, so the listings after it are read once each.
LISTING_WAIT=60
LISTINGS=0
LISTINGS_REREAD=0
LISTINGS_SLOWEST=0
# complete_listing <host> <command...>: run a command that lists open
# questions (`question pending`, `question render --person`, or koto's
# `decisions open --format v1`) until its listing is complete, and leave the
# last output in LISTING. Returns 1 when none was complete within
# LISTING_WAIT, which the case has to count as a failure. It stops at the first complete one, whatever that shows: a
# complete listing that is wrong is the case's to fail, never to retry. Call
# it in the suite's own shell, not in $( ), or LISTING is lost.
complete_listing() {
    local host=$1 start=$SECONDS
    shift
    LISTING_CMD="${*##*/}"
    LISTING_READS=0
    LISTINGS=$((LISTINGS + 1))
    while :; do
        LISTING=$(on "$host" "$@" 2>"$T/listing.err")
        LISTING_READS=$((LISTING_READS + 1))
        LISTING_SECS=$((SECONDS - start))
        [ "$LISTING_READS" -ne 2 ] || LISTINGS_REREAD=$((LISTINGS_REREAD + 1))
        [ "$LISTING_SECS" -le "$LISTINGS_SLOWEST" ] || LISTINGS_SLOWEST=$LISTING_SECS
        if jq -e 'if has("listing") then .listing == "complete"
            else (.items | type) == "array" and .unread == [] end' <<<"$LISTING" >/dev/null 2>&1; then
            LISTING_STATE=complete
            return 0
        fi
        LISTING_STATE=incomplete
        if [ "$LISTING_SECS" -ge "$LISTING_WAIT" ]; then
            LISTING_WAIT=0
            return 1
        fi
        sleep 1
    done
}
# listing_report: the last listing for a failure message: whether it was
# complete, each part that went unread with its reason, and the listing.
listing_report() {
    echo "$LISTING_STATE listing after $LISTING_READS read(s) in ${LISTING_SECS}s ($LISTING_CMD)"
    echo "    unread: $(jq -c 'if has("listing") then
            {parts: .unread, tree_unread, unread_questions,
             errors: (with_entries(select((.key | endswith("_error")) and .value != null)))}
        else .unread end' <<<"$LISTING" 2>/dev/null || echo "not a listing")"
    echo "    listing: ${LISTING:-empty}"
    [ ! -s "$T/listing.err" ] || echo "    stderr: $(head -c 600 "$T/listing.err")"
}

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
jq -n '{context:"The build cache is lost on every runner restart, so each run fills it again.",
    problem:"Two stores fit, and they differ in what an operator has to run.",question:"Which store?",
    options:[{label:"A",reason:"One file, with no server to run.",next:"I move the cache to a file today."},
        {label:"B",reason:"Shared, but a server to keep up.",next:"I set up the server and move the cache to it."}],ground:"g",waiting:["i-1"],label:"store"}' >"$CONTENT"

# raise <host> <session> [args...]: an undecided attempt, then the raise.
raise() {
    local h=$1 s=$2 a
    shift 2
    a=$(on "$h" "$SH" question attempt --in "$s" --what store --result undecided | jq -r .id)
    on "$h" "$SH" question raise --in "$s" --content "$CONTENT" --attempt "$a" "$@"
}
hist() { on "${2:-a}" koto decisions history -- "$1" | jq -S -c 'del(.age_seconds)'; }
code_of() { jq -r '.error.field // .error.code // empty' 2>/dev/null; }

# Every numbered case sits in a part, so the two parts together run them all.
# The scan starts below the header, which lists the cases too.
loose=$(awk '/^set -uo pipefail$/ { body = 1 } !body { next }
    /^if part [a-z]+; then$/ { inside = 1 } /^fi # part / { inside = 0 }
    /^# [0-9]+[a-z]?\. / { cases++; if (!inside) print $2 }
    END { if (!cases) print "no numbered case found" }' "$SELF")
[ -z "$loose" ] || fail "numbered cases in no part: $(printf '%s' "$loose" | tr '\n' ' ')"

# The body of each part keeps its indentation.
if part tree; then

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
# pending_item <identity>: the item LISTING has for it, in any group.
pending_item() {
    jq -c --arg q "$1" \
        '[.questions[], .needs[], .held[]] | map(select(.identity == $q)) | first // empty | {key, links}' <<<"$LISTING"
}
complete_listing a "$SH" question pending --at director; complete=$?
got=$(pending_item "$Q2")
if [ "$complete" -eq 0 ] && [ "$(jq -r .key <<<"$got")" = unit-9/store ] && jq -e --arg q "$Q1" '.links | index($q) != null' <<<"$got" >/dev/null 2>&1; then
    pass "pending lists the key and the links of a keyed, linked question"
else
    fail "pending key and links: ${got:-not listed}; $(listing_report)"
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
complete_listing a "$SH" question pending --at director; complete=$?
if [ "$complete" -eq 0 ] && [ -z "$(pending_item "$Q1")" ] && [ -n "$(pending_item "$Q2")" ]; then
    pass "a moot question is gone from pending at an ancestor"
else
    fail "moot still pending at director ($Q1), or $Q2 not listed: $(listing_report)"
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
complete_listing a "$SH" question pending --at director; complete=$?
row=$(jq -c --arg q "$QW" '.settled_on_intent[] | select(.identity == $q)' <<<"$LISTING")
w=$(jq -r '.intent_words // empty' <<<"$row")
# raw: whether the words still hold an escape character or a line break.
raw=no
case $w in *$'\033'* | *$'\n'*) raw=yes ;; esac
if [ "$rc" -eq 0 ] && [ "$complete" -eq 0 ] && [ "${w#use B}" != "$w" ] && [ "$raw" = no ] && [ "${w% \[truncated\]}" != "$w" ] \
    && [ "${#w}" -lt 1000 ] && [ "$(jq -r .intent_source_link <<<"$row")" = msg-2 ] \
    && [ "$(jq -r .intent_relayed_by <<<"$row")" = director ] \
    && jq -e '.untrusted | index("intent_words") != null' <<<"$row" >/dev/null; then
    pass "pending shows the words of a settle --on-intent, escaped and cut at the cap, marked untrusted"
else
    fail "on-intent words in pending (exit $rc): $out row ${row:-not listed}; $(listing_report)"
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

fi # part tree, its first half

if part machines; then

# The fleet tree koto walks across machines is made of anchors: top on
# host a, far on host b under it, and 50 leaves on host a under it.
TOP=$(on a koto session anchor open --harness-session top --source startup)
PREFIX=$(printf '%s\n' "$TOP" | sed -n 's/^prefix=//p')
on b koto session anchor open --harness-session far --source startup \
    --dispatched-by anchor-top --dispatcher-prefix "$PREFIX" >/dev/null

# Harness records. koto changes the key or the trust list only on the owner's reply to
# its own prompt, and records a person's answer only from a question-tool call
# in a turn they typed, so the test writes harness records of those replies
# to $RECORDS (set above, empty when there is nowhere to write them).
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
# it, after the function $PICK_MEANWHILE names has run, if it's set; the
# answer's output in $T/pick.out, its exit in PICK_RC and the
# seconds it took in PICK_SECS. With --quick as the first render argument the
# prompt is the one `question first` gives with the arguments after it.
owner_pick() {
    local h=$1 i pos pick hid
    shift
    case " $* " in
        " --quick "*)
            on "$h" "$SH" question first "${@:2}" 2>"$T/render.err" | jq '{prompts: [.prompt // empty]}' >"$T/render.json"
            ;;
        # The prompts come from a listing. None of an incomplete one is picked
        # from.
        *" --person "*)
            : >"$T/render.json"
            ! complete_listing "$h" "$SH" question render "$@" || printf '%s\n' "$LISTING" >"$T/render.json"
            ;;
        *) on "$h" "$SH" question render "$@" >"$T/render.json" 2>"$T/render.err" ;;
    esac
    i=$(jq --arg q "$QA" '[.prompts[].identities | index($q)] | map(. != null) | index(true) // empty' "$T/render.json")
    if [ -z "$i" ]; then
        PICK_RC=99
        {
            echo "render shows no prompt for $QA:"
            case " $* " in
                *" --person "*) listing_report ;;
                *) head -c 600 "$T/render.json" "$T/render.err" ;;
            esac
        } >"$T/pick.out"
        return
    fi
    pos=$(jq --arg q "$QA" --argjson i "$i" '.prompts[$i].identities | index($q) + 1' "$T/render.json")
    pick=$(jq -r --argjson i "$i" '.prompts[$i].questions[0].options[0].label' "$T/render.json")
    # The answer has to come from a call made after the prompt was rendered.
    sleep 1
    # What another session does while the prompt is on the screen.
    [ -z "${PICK_MEANWHILE:-}" ] || "$PICK_MEANWHILE" >"$T/meanwhile.out" 2>&1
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
# listed_on <host> <at> <identity>: LISTED is how many of the owner's open items
# there are that question, or `unknown` when no listing was complete.
listed_on() {
    LISTED=unknown
    complete_listing "$1" koto decisions open --person owner --at "$2" --format v1 || return 0
    LISTED=$(jq -r --arg q "$3" '[.items[] | select(.identity == $q)] | length' <<<"$LISTING")
}
listed_on a anchor-top "$Q5"
if [ "$rc" -ne 0 ] && [ "$(code_of <<<"$out")" = key ] && grep -qF host-b <<<"$msg" && grep -qF "koto owner trust" <<<"$msg" \
    && [ "$(hist "$Q5" b)" = "$h0" ] && [ "$LISTED" = 1 ]; then
    pass "a keyless answer to another machine's question is refused naming that machine, nothing written, still listed"
else
    fail "keyless across machines (exit $rc, listed $LISTED): $out; $(listing_report)"
fi

# Cases 11 to 13 each need a harness record. The body keeps its indentation.
if [ -z "$RECORDS" ]; then
    skip_record "11. a keyless machine's owner answer to a question raised there"
    skip_record "12. the owner's pick on host b, signed by its key and unverified on host a"
    skip_record "13. the same answer once host a trusts host-b's key"
else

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
    fail "same machine (exit $PICK_RC, own key $own_b): $got $(cat "$T/pick.out")"
fi

# 12. a throwaway key on host b, and the owner's pick there, where the raiser
# runs, recorded and signed (the harness records it needs are written as
# described above case 10).
# own_key <host>: enroll a key on that host in a change the owner answered,
# koto's output in $T/trust-<host>.out, and print its public half.
own_key() {
    local hid
    on "$1" koto owner trust >"$T/ask-$1.json" 2>/dev/null
    hid=$(owner_yes "$T/ask-$1.json")
    on "$1" env CLAUDE_CODE_SESSION_ID="$hid" koto owner trust --prompt "$hid/$CALL/1" >"$T/trust-$1.out" 2>&1
    on "$1" koto owner trust --list | jq -r '.own.public_key // empty'
}
# a_at_b <command...>: run as host a (its home, key and store) from host b's
# workspace path, as a machine with the same checkout does. koto finds host
# b's sessions in the bucket under the prefix of that path.
a_at_b() {
    local b
    b=$(cd "$T/hosts/b/work" && pwd -P) || return 1
    (cd "$b" && exec env -u CLAUDE_CODE_SESSION_ID -u KOTO_HOME -u AWS_ACCESS_KEY_ID -u AWS_SECRET_ACCESS_KEY \
        HOME="$T/hosts/a/userhome" XDG_CACHE_HOME="$T/hosts/a/cache" KOTO_MACHINE_NAME=host-a "$@")
}
# The answer <id> in session <s> as host a reads it: the reading and the
# attestation's reading, signer, reason and machine. Host a holds no copy of
# the session, so koto reads it from the bucket; its output is in $T/show.out.
read_on_a() {
    a_at_b koto decisions show "$1" "$2" >"$T/show.out" 2>&1
    jq -c '{reading, a: (.attestation // {} | {reading, signer, reason, machine})}' "$T/show.out" 2>/dev/null
}
# The workspace path's own koto settings name the bucket; host a takes them.
a_at_b koto config trust >/dev/null 2>&1
KEY_B=$(own_key b)
QA=$Q5 PICK_IN=anchor-far
owner_pick b --person owner --in anchor-far
PICK_IN=
# As in case 11, the answer is in the answering harness session's anchor.
rec=$(jq -r '.recorded_in // empty' "$T/pick.out" 2>/dev/null)
ans=$(jq -r '.id // empty' "$T/pick.out" 2>/dev/null)
on_b=$(on b koto decisions history -- "$Q5" | jq -c '.answer | {session, outcome, machine: .attestation.machine}' 2>/dev/null)
want=$(jq -n -c --arg s "$rec" '{session: $s, outcome: "answered", machine: "host-b"}')
before=$(read_on_a "$rec" "$ans")
listed_on a anchor-top "$Q5"
unv_a=$(jq -r --arg q "$Q5" '[.items[] | select(.identity == $q) | .unverified_answers[] | .attestation.reading] | join(",")' <<<"$LISTING")
if [ -n "$KEY_B" ] && [ "$PICK_RC" -eq 0 ] && [ -n "$rec" ] && [ "$on_b" = "$want" ] \
    && [ "$(jq -r '.a.reading' <<<"$before")" = unverified ] && [ "$(jq -r '.a.reason' <<<"$before")" = untrusted_key ] \
    && [ "$(jq -r '.a.machine' <<<"$before")" = host-b ] && [ "$LISTED" = 1 ] && [ "$unv_a" = unverified ]; then
    pass "the owner's pick on host b is recorded and signed by host-b's throwaway key, and reads unverified on host a, still waiting there"
else
    fail "signed answer on b (key ${KEY_B:-none}, exit $PICK_RC, listed on a $LISTED, unverified $unv_a): $(cat "$T/pick.out") | on b: $on_b | on a: ${before:-$(head -c 400 "$T/show.out")} | $(head -c 300 "$T/trust-b.out"); $(listing_report)"
fi

# 13. host a trusts host b's key, in a change the owner answered, and reads
# the same answer verified; Q5 no longer waits on the owner there.
on a koto owner trust --add host-b --key "$KEY_B" >"$T/ask-add.json" 2>/dev/null
HID=$(owner_yes "$T/ask-add.json")
on a env CLAUDE_CODE_SESSION_ID="$HID" koto owner trust --add host-b --key "$KEY_B" --prompt "$HID/$CALL/1" >"$T/trust-add.out" 2>&1
trusted=$(on a koto owner trust --list | jq -r --arg k "$KEY_B" '[.trusted[] | select(.public_key == $k) | .alias] | join(",")')
after=$(read_on_a "$rec" "$ans")
listed_on a anchor-top "$Q5"
if [ "$trusted" = host-b ] && [ "$(jq -r '.reading' <<<"$after")" = verified ] && [ "$(jq -r '.a.reading' <<<"$after")" = verified ] \
    && [ "$(jq -r '.a.signer' <<<"$after")" = host-b ] && [ "$LISTED" = 0 ]; then
    pass "once host a trusts host-b's key the answer reads verified there, signed by host-b, and is no longer listed"
else
    fail "trusted on a ($trusted, listed $LISTED): ${after:-$(head -c 400 "$T/show.out")} $(head -c 400 "$T/trust-add.out"); $(listing_report)"
fi
fi # cases 11 to 13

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
if [ -z "$RECORDS" ]; then
    skip_record "13b. the owner's answer to a carried question, given at the dispatcher"
else
QA=$QO PICK_IN=anchor-carry-mid
owner_pick a --person owner --in anchor-carry-mid
PICK_IN=
ans=$(on a koto decisions history -- "$QO" | jq -r '.answer.outcome // empty')
if [ "$PICK_RC" -eq 0 ] && [ "$ans" = answered ]; then
    pass "a carried owner question is rendered at the dispatcher and the owner's answer there is recorded"
else
    fail "render and answer of a carried owner question at anchor-carry-mid (exit $PICK_RC, answer ${ans:-none}): $(cat "$T/pick.out")"
fi
fi # 13b's answer

# 13c. a need carried while it waited on the owner is still rendered for the
# owner at the dispatcher it was carried to.
jq -n '{context:"The new release needs a column the production database does not have yet.",
    problem:"Changing production is reserved for the owner, so the release waits on it.",question:"Run the migration?",
    need:"reserved-step",needed:"Run the production migration.",
    options:[{label:"I ran it",reason:"The release can go out once the column is there.",next:"I check the column and release."},
        {label:"Not now",reason:"The release is worth less than a quiet database.",next:"The release waits, and I go on with other work."}],ground:"g",waiting:[],label:"migrate"}' >"$T/need.json"
QN=$(on a "$SH" question raise --in anchor-carry-wk --content "$T/need.json" --to person:owner | jq -r .identity)
on a koto decisions carry --in anchor-carry-mid --to session:anchor-carry-mid --reason retired --by=session -- anchor-carry-wk "${QN#*/}" >/dev/null
out=$(on a "$SH" question render --need "$QN" --in anchor-carry-mid 2>&1); rc=$?
if [ "$rc" -eq 0 ] && jq -e '.prompts | length > 0' <<<"$out" >/dev/null 2>&1; then
    pass "render --need offers a carried owner need at the dispatcher"
else
    fail "render --need of a carried owner need at anchor-carry-mid (exit $rc): $(head -c 600 <<<"$out")"
fi
if [ -z "$RECORDS" ]; then
    skip_record "13c. the owner's answer to a carried need, given at the dispatcher"
else
QA=$QN PICK_IN=anchor-carry-mid
owner_pick a --need "$QN" --in anchor-carry-mid
PICK_IN=
ans=$(on a koto decisions history -- "$QN" | jq -r '.answer.outcome // empty')
if [ "$PICK_RC" -eq 0 ] && [ "$ans" = answered ]; then
    pass "the owner's answer to a carried need, given at the dispatcher, is recorded"
else
    fail "answer of a carried owner need at anchor-carry-mid (exit $PICK_RC, answer ${ans:-none}): $(head -c 600 "$T/pick.out")"
fi
fi # 13c's answer

# 13d. the owner picks for a step only they can take, or a question, that a
# session closed while the prompt was on their screen. koto takes the pick
# after a moot close and refuses it after the asker's own withdrawal, and
# answer's sentence says which.
if [ -z "$RECORDS" ]; then
    skip_record "13d. the owner's pick after a session closed what it answers"
else
moot_it() { on a "$SH" question withdraw "$QA" --moot --reason "the column is gone" --in anchor-carry-wk; }
withdraw_it() { on a "$SH" question withdraw "$QA" --reason "the column is gone" --in anchor-carry-wk; }
GONE="Nobody is waiting for this any more: the session that asked withdrew it."
# closed_first <what> <content> <moot_it|withdraw_it> <answered|none> <sentence>
#   [<attempt>], the attempt for a question, and none for a step
closed_first() {
    local got want
    QA=$(on a "$SH" question raise --in anchor-carry-wk --content "$2" --to person:owner \
        ${6:+--attempt "$6"} | jq -r .identity)
    PICK_IN=anchor-carry-mid PICK_MEANWHILE=$3
    if [ -n "${6:-}" ]; then
        owner_pick a --person owner --in anchor-carry-mid
    else
        owner_pick a --need "$QA" --in anchor-carry-mid
    fi
    PICK_IN='' PICK_MEANWHILE=
    # The file holds what answer said on stderr too.
    got=$(jq -R -r 'fromjson? | (.error // .).earlier_close.say // empty' "$T/pick.out" 2>/dev/null)
    want=$(on a koto decisions history -- "$QA" | jq -r 'if .answer.outcome == "answered" then "answered" else "none" end')
    if [ "$got" = "$5" ] && [ "$want" = "$4" ] && { [ "$PICK_RC" -eq 0 ] || [ "$4" = none ]; }; then
        pass "$1: answer says what became of the pick (koto holds: $4)"
    else
        fail "$1 (exit $PICK_RC, koto holds $want, said: ${got:-nothing}): $(head -c 900 "$T/pick.out") | $(head -c 300 "$T/meanwhile.out")"
    fi
}
undecided() { on a "$SH" question attempt --in anchor-carry-wk --what store --result undecided | jq -r .id; }
closed_first "a step closed as no longer needed" "$T/need.json" moot_it answered \
    "$GONE Your answer may change nothing."
closed_first "a step its asker withdrew" "$T/need.json" withdraw_it none \
    "$GONE Your answer wasn't recorded."
closed_first "a question its asker withdrew" "$CONTENT" withdraw_it none \
    "$GONE Your answer wasn't recorded." "$(undecided)"
fi # 13d

# 13e. a lane is replaced while two of its worker's questions wait on the
# owner. One is carried to the successor, one stays with the earlier run. The
# successor's first prompt, from `question first`, holds both, and the owner's
# pick on each from that prompt is on record.
on a koto init swap-1 --template "$TPL" --dispatched-by anchor-carry-mid >/dev/null
on a koto init swap-w --template "$TPL" --dispatched-by swap-1 >/dev/null
# asks <question>: swap-w asks the owner; a prompt can't hold two questions in
# the same words.
asks() {
    local a
    jq --arg q "$1" '.question = $q' "$CONTENT" >"$T/swap.json"
    a=$(on a "$SH" question attempt --in swap-w --what store --result undecided | jq -r .id)
    on a "$SH" question raise --in swap-w --content "$T/swap.json" --attempt "$a" --to person:owner | jq -r .identity
}
QC=$(asks "Which store should the carried cache use?")
QK=$(asks "Which store should the other cache use?")
on a koto init swap-2 --template "$TPL" --continues swap-1 --supersede --expect-state work >/dev/null
on a koto session link --dispatched-by anchor-carry-mid swap-2 >/dev/null
on a koto decisions carry --in swap-w --to session:swap-2 --reason "swap-1 was replaced" --by=session -- swap-w "${QC#*/}" >"$T/swap.out" 2>&1
got=$(on a "$SH" question first --in swap-2 2>&1 | tee "$T/swap-first.json" | jq -c '.prompt.identities // [] | sort')
want=$(printf '%s\n' "$QC" "$QK" | jq -Rnc '[inputs] | sort')
if [ -n "$QC" ] && [ -n "$QK" ] && [ "$got" = "$want" ]; then
    pass "the successor's first prompt holds the question carried to it and the one left with the earlier run"
else
    fail "first prompt at swap-2: got $got, wanted $want; carry: $(head -c 300 "$T/swap.out"); $(head -c 600 "$T/swap-first.json")"
fi
if [ -z "$RECORDS" ]; then
    skip_record "13e. the owner's answers from a successor's first prompt"
else
# first_pick <what>: the owner's pick on $QA from that prompt.
first_pick() {
    local ans
    PICK_IN=anchor-carry-mid
    owner_pick a --quick --in swap-2
    PICK_IN=
    ans=$(on a koto decisions history -- "$QA" | jq -r '.answer.outcome // empty')
    if [ "$PICK_RC" -eq 0 ] && [ "$ans" = answered ]; then
        pass "the owner's answer to $1, given from the first prompt, is on record"
    else
        fail "answer to $1 from the first prompt (exit $PICK_RC, answer ${ans:-none}): $(head -c 600 "$T/pick.out")"
    fi
}
QA=$QC
first_pick "the carried question"
QA=$QK
first_pick "the question left with the earlier run"
got=$(on a "$SH" question first --in swap-2 2>/dev/null | jq -c '[.found, .prompt]')
if [ "$got" = "[0,null]" ]; then
    pass "a first prompt after both answers asks neither again"
else
    fail "first prompt at swap-2 after both answers: $(head -c 600 <<<"$got")"
fi
fi # 13e's answers

# 14. the read bound on a tree of 50 more anchors.
# The leaves are opened five at a time because each open waits about a second
# without working: koto's storage client sleeps for one before it repeats a
# request, and it repeats the lookup of a session that isn't there yet, whose
# 404 is the expected answer (tsukumogami/koto#990). One by one, the 50 opens
# spend about 50 seconds on that. Opening them together only keeps this suite
# from paying for it; the wait is still there. Every open has to exit 0 and
# say it linked the leaf to its dispatcher, and koto has to list all 50 leaves
# before the timed part, since the bound means nothing on a smaller tree.
open_leaf() {
    on a koto session anchor open --harness-session "leaf$1" --source startup \
        --dispatched-by anchor-top --dispatcher-prefix "$PREFIX" >"$T/leaf$1.out" 2>&1 \
        && grep -qx 'origin=dispatched' "$T/leaf$1.out"
}
i=0
LEAF_FAILED=""
while [ "$i" -lt 50 ]; do
    opens=""
    for _ in 1 2 3 4 5; do
        i=$((i + 1))
        open_leaf "$i" &
        opens="$opens $!:$i"
    done
    for o in $opens; do
        wait "${o%%:*}" || LEAF_FAILED="$LEAF_FAILED leaf${o#*:} (exit $?): $(head -c 200 "$T/leaf${o#*:}.out")"
    done
done
LEAVES=$(on a koto session list | jq '[.. | .name? // .id? // empty | strings | select(test("^anchor-leaf[0-9]+$"))] | unique | length')
Q6=$(raise a anchor-leaf1 --to person:owner | jq -r .identity)
Q7=$(raise a anchor-leaf2 --to person:owner | jq -r .identity)
timed() { local s e; s=$(date +%s); "$@" >/dev/null 2>&1; e=$(date +%s); echo $((e - s)); }
t1=$(timed on a "$SH" question withdraw "$Q6" --moot --reason gone --in anchor-top)
t2=$(timed on a "$SH" question settle "$Q7" --on-intent --words "use A" --source-link msg-2 --in anchor-top)
st=$(on a koto decisions history -- "$Q6" | jq -r .open)/$(on a koto decisions history -- "$Q7" | jq -r .standing)
if [ -z "$LEAF_FAILED" ] && [ "$LEAVES" = 50 ] && [ "$t1" -lt 10 ] && [ "$t2" -lt 10 ] && [ "$st" = false/settled-on-intent ]; then
    pass "moot and settle --on-intent finish inside 10 s on a tree of 50+ anchors (${t1}s, ${t2}s)"
else
    fail "read bound: ${t1}s, ${t2}s, $st, ${LEAVES:-no} of 50 leaves listed, failed opens:${LEAF_FAILED:- none}"
fi

# 14b to 16b each need a harness record. The body keeps its indentation.
if [ -z "$RECORDS" ]; then
    skip_record "14b. a signed answer inside 10 s on a tree of 50+ anchors"
    skip_record "15. an owner-typed adopt links the session, whose owner questions the dispatcher then lists"
    skip_record "16. the adopter moots the adopted session's question, and pending no longer lists it"
    skip_record "16b. the owner's pick on a host the raiser doesn't run on is refused"
else

# 14b. the same bound on a signed answer, on host b to a question raised there:
# a host with a key of its own answers without the combined read of the tree.
a=$(on b "$SH" question attempt --in anchor-far --what store --result undecided | jq -r .id)
Q8=$(on b "$SH" question raise --in anchor-far --content "$CONTENT" --attempt "$a" --to person:owner | jq -r .identity)
QA=$Q8 PICK_IN=anchor-far
PICK_SECS=none
owner_pick b "$Q8" --in anchor-far
PICK_IN=
t3=$PICK_SECS
st=$(on b koto decisions history -- "$Q8" | jq -r '.answer | "\(.outcome)/\(.attestation.machine)"')
if [ "$PICK_RC" -eq 0 ] && [ "$t3" -lt 10 ] && [ "$st" = answered/host-b ]; then
    pass "a signed answer finishes inside 10 s on a tree of 50+ anchors (${t3}s)"
else
    fail "read bound of a signed answer (exit $PICK_RC): ${t3}s, $st $(head -c 300 "$T/pick.out")"
fi

# 15. an owner-typed adoption. anchor-stray, outside top's tree, raises a
# question for the owner; adopt in an unattended session whose latest turn
# the owner typed (a harness record, as for the answers above) links it under
# anchor-top, after which pending at anchor-top lists that question for the
# owner, and anchor-top, now on its dispatcher chain, may moot it.
on a koto session anchor open --harness-session stray --source startup >/dev/null
a=$(on a "$SH" question attempt --in anchor-stray --what store --result undecided | jq -r .id)
QS=$(on a "$SH" question raise --in anchor-stray --content "$CONTENT" --attempt "$a" --to person:owner | jq -r .identity)
# owner_items: the owner group's identities in LISTING.
owner_items() { jq -c '.groups[] | select(.name == "owner") | .items' <<<"$LISTING"; }
complete_listing a "$SH" question pending --at anchor-top; complete_before=$?
before=$(owner_items)
HID="lifecycle-test-adopt-$(od -An -N6 -tx1 /dev/urandom | tr -d ' \n')"
jq -n -c --arg h "$HID" --arg now "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" \
    '{type: "user", promptId: "p-adopt", origin: {kind: "human"}, promptSource: "typed", turnOrigin: "human",
      turnPosition: {turnIndex: 3}, message: {role: "user", content: "adopt the stray session"},
      timestamp: $now, sessionId: $h, session_id: $h}' >"$RECORDS/$HID.jsonl"
out=$(on a env KOTO_RUN_MODE=unattended CLAUDE_CODE_SESSION_ID="$HID" "$SH" question adopt anchor-stray --under anchor-top); rc=$?
origin=$(on a koto session origin -- anchor-stray | jq -c '.origin | {state, dispatcher, changed_by}')
complete_listing a "$SH" question pending --at anchor-top; complete=$?
after=$(owner_items)
if [ "$rc" -eq 0 ] && [ "$complete_before" -eq 0 ] && [ "$complete" -eq 0 ] && [ "$origin" = '{"state":"dispatched","dispatcher":"anchor-top","changed_by":"adopted"}' ] \
    && ! jq -e --arg q "$QS" 'index($q) != null' <<<"$before" >/dev/null && jq -e --arg q "$QS" 'index($q) != null' <<<"$after" >/dev/null; then
    pass "an owner-typed adopt links the session under the dispatcher, which then lists its owner questions"
else
    fail "adopt (exit $rc, origin $origin, before $before, after $after, complete listing before $complete_before and after $complete, 0 for yes): $out; $(listing_report)"
fi

# 16. the adopter moots the adopted session's question: koto reports the
# adoption as origin state dispatched (changed_by adopted), so the writer
# rule's dispatcher chain reaches anchor-top.
out=$(on a "$SH" question withdraw "$QS" --moot --reason "covered by the adopter" --in anchor-top); rc=$?
complete_listing a "$SH" question pending --at anchor-top; complete=$?
if [ "$rc" -eq 0 ] && [ "$(on a koto decisions history -- "$QS" | jq -r .open)" = false ] \
    && [ "$complete" -eq 0 ] && owner_items | jq -e --arg q "$QS" 'index($q) == null' >/dev/null; then
    pass "the adopter moots the adopted session's question, and pending there no longer lists it"
else
    fail "moot by adopter (exit $rc): $out $(hist "$QS"); $(listing_report)"
fi

# 16b. koto records a person's answer only where the asking session runs, from
# 0.64.0 on. Host a gets everything else it needs: a key of its own, without
# which shirabe refuses the answer itself (case 10), and a copy of the raiser.
KOTO_VERSION=$(koto version | sed -n '1s/^koto v\{0,1\}\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')
if [ -z "$KOTO_VERSION" ]; then
    fail "16b: no version in what \`koto version\` prints: $(koto version 2>&1 | head -c 200)"
elif [ "${KOTO_VERSION%%.*}" -eq 0 ] && [ "${KOTO_VERSION#*.}" -lt 64 ]; then
    echo "NOTE: 16b doesn't apply to koto $KOTO_VERSION and didn't run: koto refuses an answer away from the asking session's machine from 0.64.0 on"
else
# answers <host>: how many answers Q9's history holds as that host reads it.
answers() { on "$1" koto decisions history -- "$Q9" | jq '[.entries[] | select(.entry == "answer")] | length'; }
KEY_A=$(own_key a)
a=$(on b "$SH" question attempt --in anchor-far --what store --result undecided | jq -r .id)
Q9=$(on b "$SH" question raise --in anchor-far --content "$CONTENT" --attempt "$a" --to person:owner | jq -r .identity)
cp_ok=0
a_at_b koto session resolve anchor-far --keep remote >"$T/copy.out" 2>&1 && cp_ok=1
h0=$(hist "$Q9" b)
QA=$Q9
owner_pick a "$Q9" --in anchor-top
# pick.out holds shirabe's line for the person above its JSON.
code=$(grep '^{' "$T/pick.out" | code_of)
left="$(answers a)/$(answers b)/$(on b koto decisions history -- "$Q9" | jq -r .open)"
listed_on b anchor-far "$Q9"
if [ -n "$KEY_A" ] && [ "$cp_ok" = 1 ] && [ "$PICK_RC" -eq 4 ] && [ "$code" = session_place_unread ] \
    && [ "$left" = 0/0/true ] && [ "$(hist "$Q9" b)" = "$h0" ] && [ "$LISTED" = 1 ]; then
    pass "the owner's pick on a host the raiser doesn't run on is refused, nothing recorded, still listed where it runs"
else
    fail "answer away from the raiser (key ${KEY_A:-none}, copy $cp_ok, exit $PICK_RC, code ${code:-none}, answers on a/on b/open $left, listed on b $LISTED): $(head -c 600 "$T/pick.out") $(head -c 300 "$T/copy.out"); $(listing_report)"
fi
fi # a koto that refuses it
fi # cases 14b to 16b

fi # part machines

if part tree; then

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
# listed <wanted> <args...>: LISTED is every item pending lists with those arguments,
# in any group, or `incomplete`; a listing that isn't what's wanted
# adds its report to REPORTS.
REPORTS=""
listed() {
    local wanted=$1
    shift
    LISTED=incomplete
    if complete_listing a "$SH" question pending "$@"; then
        LISTED=$(jq -c --arg q "$QL" \
            '[.questions[], .needs[], .held[]] | map(select(.identity == $q) | {raised_by, waiting_on, age: (.age_seconds | type)})' <<<"$LISTING")
    fi
    [ "$LISTED" = "$wanted" ] || REPORTS="$REPORTS; $(listing_report)"
}
want='[{"raised_by":"lane-w","waiting_on":"session:lane-2","age":"number"}]'
listed "$want" --at lane-2; at2=$LISTED
listed "$want" --in lane-2; in2=$LISTED
listed "[]" --at lane-1; at1=$LISTED
listed "$want" --at director; atd=$LISTED
if [ "$rc" -eq 0 ] && [ "$at2" = "$want" ] && [ "$in2" = "$want" ] && [ "$at1" = "[]" ] && [ "$atd" = "$want" ]; then
    pass "a question carried to a lane's successor is listed once there, with its raiser and age, and not at the fenced predecessor"
else
    fail "lane replacement (carry exit $rc: $out): at lane-2 $at2, in lane-2 $in2, at lane-1 $at1, at director $atd$REPORTS"
fi

# 17b. a succession chain koto fails to read is named in `tree_unread`, not
# taken as no chain: the question carried in to lane-2 would otherwise
# vanish from its listing without a word. The listing is meant to be
# incomplete here, and only the chain's own part is judged, so parts the
# bucket didn't serve don't matter.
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
complete_listing a "$SH" question pending --in c-top; complete=$?
grp=$(jq -r --arg q "$QR" '[.groups[] | select(.items | index($q)) | .name] | join(",")' <<<"$LISTING")
h0=$(hist "$QR")
out1=$(on a "$SH" question settle "$QR" --in c-top --moot --owner-note "owner said drop it" --reason "the owner ruled it moot"); rc1=$?
out2=$(on a "$SH" question settle "$QR" --in c-top --chosen A --reason "c-top picks"); rc2=$?
if [ "$complete" -eq 0 ] && [ "$grp" = owner ] && [ "$rc1" -ne 0 ] && [ "$rc2" -ne 0 ] && [ "$(hist "$QR")" = "$h0" ]; then
    pass "a question passed up to the owner and carried again stays in the owner group and is neither settled nor closed moot"
else
    fail "re-carried owner question at c-top (group ${grp:-none}, moot exit $rc1, settle exit $rc2): $out1 $out2; $(listing_report)"
fi

# 19. koto names the earliest review question of a decision once none is open.
# The owner's pick on a later one is the review all the same.
on a koto init r-top --template "$TPL" >/dev/null
on a koto init r-wk --template "$TPL" --dispatched-by r-top >/dev/null
for how in on-intent withdraw moot; do
    d=$(on a env KOTO_RUN_MODE=unattended "$SH" question attempt --in r-wk --what "store $how" --result provisional \
        --chosen A --undo cheap --undo-reason "a file" | jq -r .id)
    r1=$(on a "$SH" question provisional --review "r-wk:$d" --in r-top | jq -r .identity)
    case $how in
        on-intent) on a "$SH" question settle "$r1" --in r-top --on-intent --words "please overturn it" --source-link chat >/dev/null ;;
        withdraw) on a "$SH" question withdraw "$r1" --in r-top --reason "asked too early" >/dev/null ;;
        moot) on a "$SH" question withdraw "$r1" --in r-top --moot --reason "asked too early" >/dev/null ;;
    esac
    r2=$(on a "$SH" question provisional --review "r-wk:$d" --in r-top | jq -r .identity)
    # The close `question answer` makes on a pick in the session that asked.
    on a koto decisions settle-on-intent --in=r-top --by=session --agent=shirabe-question-answer --source-link=prompt:h/t/1 \
        --words="Overturn (the owner's answer in the question prompt on 2026-12-01T00:00:00Z, kept after koto refused it)" \
        -- r-top "${r2#*/}" >/dev/null
    seen=""
    for at in r-top r-wk; do
        seen="$seen $(on a "$SH" question provisional --in "$at" \
            | jq -r --arg e "r-wk:$d" '(.decisions[] | select(.entry == $e) | .outcome), (.unreadable | length)' | paste -sd: -)"
    done
    n0=$(on a koto decisions list --format=v1 -- r-top | jq '.decisions | length')
    on a "$SH" question provisional --review "r-wk:$d" --in r-top >/dev/null 2>&1; rc=$?
    n1=$(on a koto decisions list --format=v1 -- r-top | jq '.decisions | length')
    if [ "$r1" != "$r2" ] && [ "$seen" = " overturned:0 overturned:0" ] && [ "$rc" -eq 1 ] && [ "$n0" = "$n1" ]; then
        pass "after a first review question closed by $how, the owner's pick on the second is listed and nothing more is raised"
    else
        fail "second review question after $how: first $r1, second $r2, seen$seen, exit $rc, entries $n0 then $n1"
    fi
done

fi # part tree, its second half

echo "listings: $LISTINGS waited for, $LISTINGS_REREAD read more than once, the slowest complete or given up after ${LISTINGS_SLOWEST}s"
echo "question-lifecycle engine: $PASS passed, $FAIL failed, $RECORD_SKIPS skipped"
[ "$FAIL" -eq 0 ]
