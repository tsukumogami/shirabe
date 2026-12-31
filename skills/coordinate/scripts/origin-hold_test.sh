#!/usr/bin/env bash
# origin-hold_test.sh -- origin-hold.sh against a stand-in for koto's context,
# request and decision stores.
#
# Covered: enter on each status that reaches the hold (not confirmed with its
# reason, unchecked, and a leg-origin read that failed, held as origin
# unchecked), writing origin_hold and one record entry; a re-entry on the
# same leg writing nothing more; a new leg replacing the old hold; a
# wait_target that names no leg (exit 2); a failed entry write said and not
# fatal. A message take_report held (report_source message, its request not
# on this host): the holding's leg from the record, reason
# request_not_on_host, no leg-origin read, the content saying why, and a
# settle with no leg key; a holding on the message path or none, exit 2.
# content: valid JSON naming the topic and why its origin is in doubt, refuse and
# accept, waiting on the topic. answer: waiting with no question, an open
# question, or an answer settle hasn't recorded; 0 accept and 3 refuse once
# settled; 4 for a withdrawn question, an answer by a non-person, an
# unverified reading, an answer no longer in effect and text that is neither
# option; a settle whose basis holds a person's answer counting; 2 for an
# unreadable history or no origin_hold. settle: accept writes origin_answer
# on the leg key and origin_hold and an entry; refuse abandons the request
# too; a re-run writes nothing; a failed abandon said and not fatal. Every
# output, entry, key and content: no harness or dispatch id, and no accusing
# word. The question's content says it in plain words, the others with one of
# the two phrases.
#
# Usage: bash skills/coordinate/scripts/origin-hold_test.sh
# Exit codes: 0 all pass; 1 a failure. Needs jq. bash 3.2.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
S="$HERE/origin-hold.sh"

command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"

T=$(mktemp -d "${TMPDIR:-/tmp}/origin-hold-test.XXXXXX") || exit 1
T=$(cd -P "$T" && pwd -P) || exit 1
ktg_on_exit 'case "$T" in */origin-hold-test.*) rm -rf "$T" ;; esac'

PASS=0
FAIL=0
ok()  { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
eq()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "want [$2], got [$3]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) bad "$1" "[$3] not in [$2]" ;; esac; }
lacks() { case "$2" in *"$3"*) bad "$1" "[$3] in [$2]" ;; *) ok "$1" ;; esac; }

BIN="$T/bin"
mkdir -p "$BIN"
export ST="$T/state"

# Context keys are files under $ST/ctx. History for question <s>/<n> is
# $ST/hist/<s>_<n>.json; an answer entry <s> <n> is $ST/show/<s>_<n>.json.
cat >"$BIN/koto" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$ST/calls.log"
case "$1 $2" in
    "context get") [ -f "$ST/ctx/$4" ] || exit 1; cat "$ST/ctx/$4" ;;
    "context add")
        [ -f "$ST/add.fail" ] && exit 1
        mkdir -p "$(dirname "$ST/ctx/$4")"; cat >"$ST/ctx/$4" ;;
    "context list")
        p=""; [ "${4-}" = --prefix ] && p=$5
        (cd "$ST/ctx" && find . -type f | sed 's#^\./##') | awk -v p="$p" 'index($0, p) == 1' | jq -R . | jq -sc . ;;
    "request get")
        [ -f "$ST/req/$3.gone" ] && exit 2
        [ -f "$ST/req/$3.json" ] || exit 1; cat "$ST/req/$3.json" ;;
    "request abandon-request")
        [ -f "$ST/abandon.fail" ] && { echo "request is closed" >&2; exit 1; }
        exit 0 ;;
    "decisions history")
        f="$ST/hist/$(printf '%s' "$3" | tr / _).json"
        [ -f "$f" ] || exit 1; cat "$f" ;;
    "decisions show")
        f="$ST/show/$3_$4.json"
        [ -f "$f" ] || exit 1; cat "$f" ;;
    *) exit 64 ;;
esac
EOF
chmod +x "$BIN/koto"
export PATH="$BIN:$PATH"

# The record entry stand-in: logs each entry's text, or fails when told to.
cat >"$BIN/entry.sh" <<'EOF'
#!/usr/bin/env bash
[ -f "$ST/entry.fail" ] && { echo "no open record" >&2; exit 8; }
while [ $# -gt 0 ]; do
    case "$1" in --text-file) cat "$2" >>"$ST/entries.log"; shift 2 ;; *) shift ;; esac
done
EOF
chmod +x "$BIN/entry.sh"
export ORIGIN_HOLD_ENTRY="$BIN/entry.sh"

# The record's holding reader: a row is $ST/rows/<topic>.json, or exit 1.
cat >"$BIN/state-holding.sh" <<'EOF'
#!/usr/bin/env bash
t=""
while [ $# -gt 0 ]; do case "$1" in --topic) t=$2; shift 2 ;; *) shift ;; esac; done
[ -f "$ST/rows/$t.json" ] || exit 1
cat "$ST/rows/$t.json"
EOF
chmod +x "$BIN/state-holding.sh"
export DC_RECORD_HOLDING="$BIN/state-holding.sh"

# Synthetic hex ids, never UUID-shaped.
W=a1b2c3d4e5f60718      # the dispatched worker, as the key keeps it
O=0f1e2d3c4b5a6978      # another session
Q=sid-owner/000000000003

reset() {
    rm -rf "$ST"
    mkdir -p "$ST/ctx/legs/req_a" "$ST/req" "$ST/hist" "$ST/show"
    : >"$ST/calls.log"
    : >"$ST/entries.log"
    jq -cn '{path:"leg", topic:"alpha", request:"req_a", leg:"work-on"}' >"$ST/ctx/wait_target"
}
key() { # key [<harness_id>]
    if [ $# -ge 1 ]; then
        jq -cn --arg h "$1" '{request:"req_a",leg:"work-on",state:"open",topic:"alpha",harness_id:$h,dispatch_id:"disp-7"}'
    else
        jq -cn '{request:"req_a",leg:"work-on",state:"open",topic:"alpha"}'
    fi >"$ST/ctx/legs/req_a/work-on"
}
stamp() { jq -cn --arg h "$1" '{harness_id:$h, anchor:("anchor-" + $h), label:"observed"}'; }
promoted_by() { # promoted_by <id>: req_a's leg, self-attached, bound by W
    jq -cn --argjson b "$(stamp $W)" --argjson p "$(stamp "$1")" \
        '{request_id:"req_a", legs:{"work-on":{name:"work-on", disposition:"resolved", result_source:"promoted", result:{status:"success"}, attach:"self", bound_by:$b, promoted_by:$p, different_driver:false}}}' \
        >"$ST/req/req_a.json"
}
run() { OUT=$(bash "$S" "$@" --session coord 2>"$T/err"); RC=$?; ERR=$(cat "$T/err"); }
field() { jq -r ".$1" "$ST/ctx/origin_hold"; }
nentries() { grep -c . "$ST/entries.log" | tr -d ' '; }

# clean <title>: nothing written or printed so far names an id or accuses
# anyone.
clean() {
    local all
    all=$(cat "$ST/entries.log" "$ST/ctx/origin_hold" "$ST/ctx/legs/req_a/work-on" "$T/content.json" 2>/dev/null; printf '%s\n%s\n' "$OUT" "$ERR")
    # The leg key holds the worker's own ids by design; leave it out of the id check.
    local shown
    shown=$(cat "$ST/entries.log" "$ST/ctx/origin_hold" "$T/content.json" 2>/dev/null; printf '%s\n%s\n' "$OUT" "$ERR")
    if grep -qE "$W|$O|disp-7|[0-9a-f]{12,}" <<<"$shown"; then
        bad "$1: no id in what it writes or says" "$shown"
    else
        ok "$1: no id in what it writes or says"
    fi
    if grep -qiE 'impostor|forged|spoofed|impersonat' <<<"$all"; then
        bad "$1: no accusing word" "$all"
    else
        ok "$1: no accusing word"
    fi
}

# history <outcome> [<answer session> <answer id>]: Q's history, closed.
history() {
    if [ "$1" = open ]; then
        jq -cn '{open:true}'
    elif [ $# -ge 3 ]; then
        jq -cn --arg o "$1" --arg s "$2" --arg i "$3" --arg t "${4-}" '{open:false, answer:{session:$s, id:$i, outcome:$o, text:$t}}'
    else
        jq -cn --arg o "$1" '{open:false, answer:{outcome:$o}}'
    fi >"$ST/hist/$(printf '%s' "$Q" | tr / _).json"
}
# show <session> <id> <kind> <reading> [<status>] [<basis session:id>]
show() {
    jq -cn --arg k "$3" --arg r "$4" --arg st "${5-}" --arg b "${6-}" '{
        decision: ({decider:{kind:$k}, reading:$r}
            + (if $b == "" then {} else {basis:[{session:($b | split(":")[0]), id:($b | split(":")[1])}]} end))}
        + (if $st == "" then {} else {status:$st} end)' >"$ST/show/$1_$2.json"
}
# show_app <session> <id> <counted> <text>: an answer given through an app, in
# the exact form the koto release with koto#1286 prints: no `meaning`, the
# label as the text and as `option`.
show_app() {
    jq -c --argjson c "$3" --arg l "$4" '.counted = $c | .option = $l | .decision.subject = {text: $l, option: $l}' \
        "$HERE/../../../scripts/fixtures/app-answer/show.json" >"$ST/show/$1_$2.json"
}
# raised: origin_hold for not_confirmed and Q raised.
raised() {
    reset; key "$W"; promoted_by "$O"
    bash "$S" enter --session coord >/dev/null 2>&1
    : >"$ST/entries.log"
    printf '%s' "$Q" >"$ST/ctx/origin_question"
}

echo "== enter =="
reset; key "$W"; promoted_by "$O"
run enter
eq  "not confirmed: exit 0" 0 "$RC"
eq  "not confirmed: says the status" "origin_hold=not_confirmed" "$OUT"
eq  "not confirmed: origin_hold names the topic" alpha "$(field topic)"
eq  "not confirmed: and the leg" "req_a:work-on" "$(field request):$(field leg)"
eq  "not confirmed: its status" not_confirmed "$(field status)"
eq  "not confirmed: its reason" id_differs "$(field reason)"
eq  "not confirmed: its phrase" "not confirmed as the delegate's" "$(field phrase)"
eq  "not confirmed: no answer yet" "" "$(field answer)"
eq  "not confirmed: one record entry" 1 "$(nentries)"
has "not confirmed: the entry names the topic" "$(cat "$ST/entries.log")" "alpha"
has "not confirmed: the entry says the phrase" "$(cat "$ST/entries.log")" "not confirmed as the delegate's (reason id_differs)"
has "not confirmed: the entry says it waits on the owner" "$(cat "$ST/entries.log")" "held for the owner's answer"
clean "not confirmed"
run enter
eq  "re-entry on the same leg: exit 0" 0 "$RC"
eq  "re-entry: no second entry" 1 "$(nentries)"
eq  "re-entry: origin_hold kept" id_differs "$(field reason)"
promoted_by "$W"; run enter
eq  "re-entry after the stamps change: the first status kept" not_confirmed "$(field status)"

reset; key; promoted_by "$W"
run enter
eq  "unchecked: exit 0" 0 "$RC"
eq  "unchecked: status" unchecked "$(field status)"
eq  "unchecked: phrase" "origin unchecked" "$(field phrase)"
has "unchecked: the entry says so" "$(cat "$ST/entries.log")" "origin unchecked (no identity was kept at launch)"
clean "unchecked"

reset; key "$W"; touch "$ST/req/req_a.gone"
run enter
eq  "a failed origin read: exit 0" 0 "$RC"
eq  "a failed origin read: held as unreadable" unreadable "$(field status)"
eq  "a failed origin read: phrase origin unchecked" "origin unchecked" "$(field phrase)"
has "a failed origin read: the entry says so" "$(cat "$ST/entries.log")" "its origin could not be read"
clean "a failed origin read"

reset; key "$W"; promoted_by "$O"
bash "$S" enter --session coord >/dev/null 2>&1
jq -cn '{path:"leg", topic:"alpha", request:"req_b", leg:"work-on"}' >"$ST/ctx/wait_target"
mkdir -p "$ST/ctx/legs/req_b"; sed 's/req_a/req_b/' "$ST/ctx/legs/req_a/work-on" >"$ST/ctx/legs/req_b/work-on"
sed 's/req_a/req_b/' "$ST/req/req_a.json" >"$ST/req/req_b.json"
run enter
eq  "a new leg: origin_hold names it" req_b "$(field request)"
eq  "a new leg: a second entry" 2 "$(nentries)"

reset; jq -cn '{path:"message", topic:"alpha"}' >"$ST/ctx/wait_target"
run enter
eq  "a wait_target on the message path: exit 2" 2 "$RC"
reset; rm "$ST/ctx/wait_target"
run enter
eq  "no wait_target: exit 2" 2 "$RC"
reset; key "$W"; promoted_by "$O"; touch "$ST/entry.fail"
run enter
eq  "a failed entry write: exit 0" 0 "$RC"
has "a failed entry write: said" "$ERR" "could not be written"
eq  "a failed entry write: origin_hold still written" not_confirmed "$(field status)"
reset; key "$W"; promoted_by "$O"; touch "$ST/add.fail"
run enter
eq  "origin_hold can't be written: exit 2" 2 "$RC"

echo "== content =="
reset; key "$W"; promoted_by "$O"; bash "$S" enter --session coord >/dev/null 2>&1
OUT=$(bash "$S" content --session coord --out "$T/content.json" 2>"$T/err"); RC=$?; ERR=$(cat "$T/err")
eq  "content: exit 0" 0 "$RC"
eq  "content: is a JSON object" object "$(jq -r type "$T/content.json")"
for k in context problem question ground label; do
    eq "content: $k is a non-empty string" true "$(jq --arg k "$k" '(.[$k] | type) == "string" and (.[$k] | length) > 0' "$T/content.json")"
done
eq  "content: options refuse then accept" "refuse,accept" "$(jq -r '[.options[].label] | join(",")' "$T/content.json")"
eq  "content: each option has a reason" true "$(jq '[.options[] | (.reason | length) > 0] | all' "$T/content.json")"
eq  "content: each option says what happens next" true "$(jq '[.options[] | (.next | length) > 0] | all' "$T/content.json")"
eq  "content: waits on the topic" '["alpha"]' "$(jq -c .waiting "$T/content.json")"
has "content: the question names the topic" "$(jq -r .question "$T/content.json")" "Should the coordinator use this result for alpha?"
has "content: the problem says why it can't tell" "$(jq -r .problem "$T/content.json")" "the record names another session than the one the coordinator started"
eq  "content: what happens after refuse" "The result isn't used, and the work has to be done again. The record shows that you refused it." "$(jq -r '.options[0].next' "$T/content.json")"
eq  "content: what happens after accept" "The result is used as if it were confirmed, and the record shows that you accepted it." "$(jq -r '.options[1].next' "$T/content.json")"
lacks "content: no reason code" "$(cat "$T/content.json")" "id_differs"
clean "content"
# Only id_differs says that the record names another session. A move to another
# computer has a sentence of its own. Every other reason, an empty one included,
# says no more than that the record doesn't show who wrote it.
while IFS='|' read -r why want; do
    raised
    jq -c --arg r "$why" '.reason = $r' "$ST/ctx/origin_hold" >"$T/hold.json"
    cp "$T/hold.json" "$ST/ctx/origin_hold"
    rm -f "$T/content.json"
    bash "$S" content --session coord --out "$T/content.json" 2>/dev/null
    eq  "content, not confirmed, reason [$why]: the problem says only what is known" \
        "For this one it can't tell: $want. Until you answer, the work is held and nothing is merged." "$(jq -r .problem "$T/content.json")"
done <<'EOF'
id_differs|the record names another session than the one the coordinator started
stamp_missing|the record doesn't show whether the worker the coordinator started wrote it
stamp_unknown|the record doesn't show whether the worker the coordinator started wrote it
different_driver|the record doesn't show whether the worker the coordinator started wrote it
|the record doesn't show whether the worker the coordinator started wrote it
request_not_on_host|the coordinator moved to another computer, and the record the worker's result belongs in isn't there
EOF
reset; key; promoted_by "$W"; bash "$S" enter --session coord >/dev/null 2>&1
bash "$S" content --session coord --out "$T/content.json" 2>/dev/null
has "content, unchecked: the problem says no note was kept" "$(jq -r .problem "$T/content.json")" "the coordinator kept no note of which worker it started"
reset
OUT=$(bash "$S" content --session coord --out "$T/content.json" 2>"$T/err"); RC=$?
eq  "content with no origin_hold: exit 2" 2 "$RC"
run content
eq  "content without --out: usage" 2 "$RC"

echo "== answer =="
raised; rm "$ST/ctx/origin_question"
run answer
eq  "no question raised: waiting" 1 "$RC"
has "no question raised: said" "$ERR" "no question has been raised"
raised; history open
run answer
eq  "the question still open: waiting" 1 "$RC"
raised; history answered sid-owner 000000000004 accept; show sid-owner 000000000004 person verified
run answer
eq  "answered accept, not yet settled: waiting" 1 "$RC"
has "answered, not settled: says to settle" "$ERR" "run origin-hold.sh settle"
raised; history answered sid-owner 000000000004 "Accept"; show sid-owner 000000000004 person verified
bash "$S" settle --session coord >/dev/null 2>&1
run answer
eq  "accept, settled: exit 0" 0 "$RC"
raised; history answered sid-owner 000000000004 refuse; show sid-owner 000000000004 person verified
bash "$S" settle --session coord >/dev/null 2>&1
run answer
eq  "refuse, settled: exit 3" 3 "$RC"
raised; history withdrawn
run answer
eq  "withdrawn: closed with no usable answer, 4" 4 "$RC"
raised; history answered sid-mgr 000000000002 accept; show sid-mgr 000000000002 session verified
run answer
eq  "answered by a session: 4" 4 "$RC"
raised; history answered sid-owner 000000000004 accept; show sid-owner 000000000004 person unverified
run answer
eq  "an unverified reading: 4" 4 "$RC"
raised; history answered sid-owner 000000000004 accept; show_app sid-owner 000000000004 false accept
run settle
eq  "given through an app and not counted here: settle records nothing" "1||0" "$RC|$OUT|$(nentries)"
has "  ... and says it doesn't count here" "$ERR" "is not a person's answer that counts on this machine"
run answer
eq  "given through an app and not counted here: 4" 4 "$RC"
raised; history answered sid-owner 000000000004 accept; show sid-owner 000000000004 person program
run answer
eq  "the reading program with no word on whether it counts: 4" 4 "$RC"
raised; history settled sid-mgr 000000000005 accept; show sid-mgr 000000000005 session verified "" "sid-owner:000000000004"; show_app sid-owner 000000000004 false accept
run answer
eq  "settled on an app's answer not counted here: 4" 4 "$RC"
raised; history answered sid-owner 000000000004 accept; show sid-owner 000000000004 person verified superseded
run answer
eq  "an answer no longer in effect: 4" 4 "$RC"
# An app's answer read reversed settles nothing, even were koto to say it
# still counts here.
reversed_app() {
    show_app sid-owner 000000000004 true accept
    jq -c '.status = "reversed"' "$ST/show/sid-owner_000000000004.json" >"$ST/reversed.json" &&
        mv "$ST/reversed.json" "$ST/show/sid-owner_000000000004.json"
}
raised; history answered sid-owner 000000000004 accept; reversed_app
run settle
eq  "a reversed answer given through an app: settle records nothing" "1||0" "$RC|$OUT|$(nentries)"
has "  ... and says it is no longer in effect" "$ERR" "is no longer in effect"
run answer
eq  "  ... and answer reads 4" 4 "$RC"
raised; history settled sid-mgr 000000000005 accept; show sid-mgr 000000000005 session verified "" "sid-owner:000000000004"; reversed_app
run settle
eq  "settled on a reversed app's answer: settle records nothing" "1||0" "$RC|$OUT|$(nentries)"
raised; history answered sid-owner 000000000004 "land it"; show sid-owner 000000000004 person verified
run answer
eq  "text neither accept nor refuse: 4" 4 "$RC"
raised; history answered sid-owner 000000000004 "acceptable"; show sid-owner 000000000004 person verified
run answer
eq  "a word that only starts with accept: 4" 4 "$RC"
raised; history settled sid-mgr 000000000005 accept; show sid-mgr 000000000005 session verified "" "sid-owner:000000000004"; show sid-owner 000000000004 person verified
bash "$S" settle --session coord >/dev/null 2>&1
run answer
eq  "settled on a person's answer: counts, exit 0" 0 "$RC"
raised; history settled sid-mgr 000000000005 accept; show sid-mgr 000000000005 session verified
run answer
eq  "settled with no person behind it: 4" 4 "$RC"
raised
run answer
eq  "a history koto can't read: 2" 2 "$RC"
raised; printf 'not an identity' >"$ST/ctx/origin_question"
run answer
eq  "origin_question that isn't an identity: 2" 2 "$RC"
reset
run answer
eq  "no origin_hold: 2" 2 "$RC"

echo "== settle =="
raised; history answered sid-owner 000000000004 accept; show sid-owner 000000000004 person verified
run settle
eq  "accept: exit 0" 0 "$RC"
eq  "accept: says so" "settled=accept" "$OUT"
eq  "accept: origin_answer on the leg key" accept "$(jq -r .origin_answer "$ST/ctx/legs/req_a/work-on")"
eq  "accept: the leg key keeps the worker's identity" "$W" "$(jq -r .harness_id "$ST/ctx/legs/req_a/work-on")"
eq  "accept: origin_hold records it" accept "$(field answer)"
eq  "accept: the status stays" not_confirmed "$(field status)"
eq  "accept: one entry" 1 "$(nentries)"
has "accept: the entry says the owner accepted it" "$(cat "$ST/entries.log")" "the owner accepted the leg result, which stays not confirmed as the delegate's"
lacks "accept: nothing abandoned" "$(cat "$ST/calls.log")" "abandon-request"
clean "accept"
lacks "accept: a prompt's answer names no app" "$(cat "$ST/entries.log")" "through an app"
raised; history answered sid-owner 000000000004 accept; show_app sid-owner 000000000004 true accept
run settle
eq  "accept through an app that koto counts here: exit 0" "0|settled=accept" "$RC|$OUT"
has "accept through an app: the entry names the app" "$(cat "$ST/entries.log")" "it lands. The answer came through an app, desk-app."
raised; history answered sid-owner 000000000004 refuse; show_app sid-owner 000000000004 true refuse
run settle
has "refuse through an app: the entry names the app" "$(cat "$ST/entries.log")" "a new leg. The answer came through an app, desk-app."
raised; history settled sid-mgr 000000000005 accept; show sid-mgr 000000000005 session verified "" "sid-owner:000000000004"; show_app sid-owner 000000000004 true accept
run settle
has "settled on an app's answer koto counts here: the entry names the app" "$(cat "$ST/entries.log")" "The answer came through an app, desk-app."
raised; history answered sid-owner 000000000004 accept; show sid-owner 000000000004 person verified
run settle
run settle
eq  "accept again: exit 0" 0 "$RC"
eq  "accept again: no second entry" 1 "$(nentries)"

raised; history answered sid-owner 000000000004 refuse; show sid-owner 000000000004 person verified
run settle
eq  "refuse: exit 0" 0 "$RC"
eq  "refuse: origin_answer on the leg key" refuse "$(jq -r .origin_answer "$ST/ctx/legs/req_a/work-on")"
has "refuse: the request is abandoned" "$(cat "$ST/calls.log")" "request abandon-request req_a --rationale"
has "refuse: the entry says the result stays on record" "$(cat "$ST/entries.log")" "stays on koto's record"
clean "refuse"
raised; history answered sid-owner 000000000004 refuse; show sid-owner 000000000004 person verified; touch "$ST/abandon.fail"
run settle
eq  "refuse with a request already closed: exit 0" 0 "$RC"
has "refuse with a failed abandon: said" "$ERR" "dispatch-worker.sh --releg abandons it"
eq  "refuse with a failed abandon: still recorded" refuse "$(field answer)"

raised; history open
run settle
eq  "settle with the question open: 1" 1 "$RC"
eq  "settle with the question open: nothing written" "" "$(field answer)"
raised; history withdrawn
run settle
eq  "settle with no usable answer: 1" 1 "$RC"
raised
run settle
eq  "settle with an unreadable history: 2" 2 "$RC"

echo "== a message held from take_report (shirabe#2683) =="
# report-source.sh exit 5: the worker reported by message and this host's
# store doesn't hold its leg's request. The leg is the holding's own, read
# from the record (wait_target names whatever the wait last read), and
# leg-origin.sh isn't run: nothing can be compared.
message_held() {
    reset; key "$W"
    mkdir -p "$ST/rows"
    jq -cn '{worker:"alpha", dispatch_status:"dispatched", return_path:"leg req_a:work-on"}' >"$ST/rows/alpha.json"
    jq -cn '{path:"leg", topic:"beta", request:"req_z", leg:"scope"}' >"$ST/ctx/wait_target"
    printf message >"$ST/ctx/report_source"
    printf alpha >"$ST/ctx/report_topic"
    touch "$ST/req/req_a.gone"
}
message_held
run enter
eq  "message held: exit 0" 0 "$RC"
eq  "message held: says the status" "origin_hold=not_confirmed" "$OUT"
eq  "message held: origin_hold names the holding's leg, not wait_target's" "alpha req_a:work-on" "$(field topic) $(field request):$(field leg)"
eq  "message held: reason request_not_on_host" request_not_on_host "$(field reason)"
eq  "message held: its phrase" "not confirmed as the delegate's" "$(field phrase)"
eq  "message held: no answer yet" "" "$(field answer)"
lacks "message held: leg-origin isn't run" "$(cat "$ST/calls.log")" "request get"
has "message held: the entry gives the reason" "$(cat "$ST/entries.log")" "not confirmed as the delegate's (reason request_not_on_host)"
clean "message held"
OUT=$(bash "$S" content --session coord --out "$T/content.json" 2>"$T/err"); RC=$?; ERR=$(cat "$T/err")
eq  "message held: content exit 0" 0 "$RC"
has "message held: the content says why" "$(jq -r .problem "$T/content.json")" "the record the worker's result belongs in isn't there"
clean "message held content"
printf '%s' "$Q" >"$ST/ctx/origin_question"; : >"$ST/entries.log"
rm -f "$ST/ctx/legs/req_a/work-on"
history answered sid-owner 000000000004 accept; show sid-owner 000000000004 person verified
run settle
eq  "message held, accept with no leg key: exit 0" 0 "$RC"
eq  "message held, accept with no leg key: origin_hold records it" accept "$(field answer)"
# An accept of a held message leaves the leg key alone: --releg reads
# origin_answer accept there as the owner's accept of a leg result's origin.
message_held
run enter
printf '%s' "$Q" >"$ST/ctx/origin_question"; : >"$ST/entries.log"
history answered sid-owner 000000000004 accept; show sid-owner 000000000004 person verified
run settle
eq  "message held, accept with a leg key: exit 0" 0 "$RC"
eq  "message held, accept with a leg key: origin_hold records it" accept "$(field answer)"
eq  "message held, accept with a leg key: no origin_answer on the key" null "$(jq -c '.origin_answer' "$ST/ctx/legs/req_a/work-on")"
has "message held, accept with a leg key: the entry says message" "$(cat "$ST/entries.log")" "accepted the message"
# A hold of the other kind already on this leg is replaced, never reused: a
# leg result's settled accept would loop take_report, which admits a message
# only on a request_not_on_host accept.
message_held
jq -cn '{topic:"alpha", request:"req_a", leg:"work-on", status:"not_confirmed", reason:"id_differs", answer:"accept"}' >"$ST/ctx/origin_hold"
run enter
eq  "message held over a leg result's hold: exit 0" 0 "$RC"
eq  "message held over a leg result's hold: reason request_not_on_host" request_not_on_host "$(field reason)"
eq  "message held over a leg result's hold: no answer carried over" "" "$(field answer)"
message_held
jq -cn '{topic:"alpha", request:"req_a", leg:"work-on", status:"not_confirmed", reason:"request_not_on_host", answer:"accept"}' >"$ST/ctx/origin_hold"
run enter
eq  "message held again on its own settled hold: kept" "request_not_on_host accept" "$(field reason) $(field answer)"
message_held
jq -cn '{worker:"alpha", dispatch_status:"dispatched", return_path:"message"}' >"$ST/rows/alpha.json"
run enter
eq  "message held, the holding on the message path: exit 2" 2 "$RC"
message_held; rm "$ST/rows/alpha.json"
run enter
eq  "message held, no holding: exit 2" 2 "$RC"

echo "== usage =="
run frobnicate
eq "an unknown mode: usage" 2 "$RC"
OUT=$(bash "$S" enter 2>/dev/null); eq "no --session: usage" 2 "$?"
OUT=$(bash "$S" enter --session 'bad name' 2>/dev/null); eq "a malformed session: 2" 2 "$?"
OUT=$(bash "$S" answer --session coord --out x 2>/dev/null); eq "--out on another mode: usage" 2 "$?"

echo
echo "origin-hold_test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
