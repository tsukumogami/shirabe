#!/usr/bin/env bash
# decision-next_test.sh -- decision-next.sh against the gh and koto stand-ins,
# from fixtures built of the rules they owe.
#
# Covers: every word from a fixture owing only it; the routing order, pair by
# pair, from fixtures owing two adjacent rules; a copy of the script with two
# adjacent rules swapped failing that order; held entries skipped; a cited or
# withdrawal-only report counting as recorded; a report left behind by
# overflow or a detour through wait giving clear; only this run's stamps
# counting; an identical answer's line counting it recorded; the verdict's
# entry in coord/decision.json; clear-report only for a report with a
# holding; a record of any size routing its owed write (no size budget);
# --owed dispatch and pick by the DESIGN's blocking table, --owed over the
# caller's --parsed record (rs_record's output) alone. The record is the run's session's;
# carry is never routed (a rotation carries its predecessor's decisions when
# it opens).
#
# Usage: bash skills/coordinate/scripts/decision-next_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
CL="$HERE/coord-log.sh"
RUN=20260926T080000Z
DN="$HERE/decision-next.sh"

ESC='"round": "1", "verdict": "escalate", "recommendation": "wait", "reason": "r", "context": "c", "problem": "p", "grounds": "scope", "target": "a person"'
E() { # E <n> <state> <extra JSON members, without braces>
    printf '{"decision": "%s", "round": "0", "question": "Q%s?", "options": "ship -- now\\nwait -- later", "state": "%s", "source": "self [20260925T080000Z raise %s]", "updated": "2026-09-26T07:00Z"%s}' \
        "$1" "$1" "$2" "$1" "${3:+, $3}"
}
# The entry each message and entry rule owes, by rule.
entry_for() {
    case "$1" in
        withdraw) E 2 coordinator-verdict '"owed": "withdrawal"' ;;
        reply) E 3 settled '"owed": "reply", "outcome": "wait; reason: r", "decided_by": "a person", "source": "worker w1 [20260925T080000Z report 1.1]"' ;;
        redirect) E 4 proposed "\"source\": \"worker w1 [$RUN report 7.1]\", \"evidence\": \"2026-09-26T07:10Z worker w1 [$RUN report 7.1]: addressed to a person\"" ;;
        escalate) E 5 escalated "$ESC, \"owed\": \"escalation\"" ;;
        take) E 6 proposed ;;
        verdict) E 7 coordinator-verdict ;;
    esac
}

# build <rule>...: a session owing exactly those rules, at decision_next, its
# discipline record in its keys. Sets S.
build() {
    local r entries="" open=0 ans=0 evi=0 raise=0
    for r in "$@"; do
        case "$r" in
            unrecorded-open) open=1 ;; unrecorded-answer) ans=1 ;; unrecorded-evidence) evi=1 ;; unrecorded-raise) raise=1 ;;
            *) entries="$entries${entries:+, }$(entry_for "$r")" ;;
        esac
    done
    [ "$ans$evi" = 00 ] || entries="$entries${entries:+, }$(E 1 escalated "$ESC")"
    rm -rf "$KOTO_STORE/sessions" "$KOTO_STORE/context"; mkdir -p "$KOTO_STORE/sessions"
    db_init
    S="coordinate-discipline-ci-$RUN"
    found_session "$S" "$(discipline_vars ci)"
    put_record "$(record_json discipline ci | jq -c --argjson e "[$entries]" '.decisions = {next: 20, entries: $e}')"
    LAST=reconcile
    # The log, in the order the rules need: arrivals at wait before the report.
    [ "$raise" = 1 ] && { to decision_raise; to decision_next; }
    [ "$evi" = 1 ] && { to wait; log_evidence "$S" wait '{"event":"evidence","decision":"1"}'; to decision_evidence; to decision_next; }
    [ "$ans" = 1 ] && { to wait; log_evidence "$S" wait '{"event":"answer","decision":"1","round":"1"}'; to decision_answer; to decision_next; }
    [ "$open" = 1 ] && report holding
    [ "$LAST" = decision_next ] || to decision_next
}
to() { log_to "$S" "$LAST" "$1"; LAST=$1; }
put_record() { seed_session "$S" "$1"; } # put_record <record-json>: the run's record
# reader_state: the record as a reader is handed it (rs_record's output).
reader_state() {
    ( RS_SESSION=${1:-$S} PROG=reader SCOPE=discipline NAME=ci
      . "$HERE/state-common.sh"; . "$HERE/state-read.sh"; RS_RETRY_PAUSE=0
      rs_record "$T/reader" > /dev/null 2>&1 && jq -cS . "$T/reader" )
}
# report <holding|unknown> [questions|overflow]: a report reaches decision_open
report() {
    to report_facts
    if [ "$1" = holding ]; then log_capture "$S" REPORT "$(bash "$CL" seal --session "$S" --state report_facts --token "holding none w1")"
    else log_capture "$S" REPORT "$(bash "$CL" seal --session "$S" --state report_facts --token "unknown w1")"; fi
    to report_questions
    if [ "${2:-questions}" = questions ]; then
        printf '[{"index":1,"kind":"question","text":"x?","source":"worker w1","addressed":false,"cite":null}]' > "$T/q.json"
        KS=$(bash "$CL" seal --session "$S" --state report_questions --file "$T/q.json" --key coord/questions.json)
        RSEQ=${KS#sealed:}; RSEQ=${RSEQ%%:*}
        log_capture "$S" QUESTIONS "$(bash "$CL" seal --session "$S" --state report_questions --token "questions 1 keyseal:${KS#sealed:}")"
        to decision_open
    else
        log_capture "$S" QUESTIONS "$(bash "$CL" seal --session "$S" --state report_questions --token overflow)"
        to rebrief
    fi
}
# next [script]: the routed verdict's words, without its seal
next() { bash "${1:-$DN}" --session "$S" 2>"$T/err" | sed 's/ sealed:.*//'; }
word() { next "$@" | cut -d' ' -f1; }

RULES="unrecorded-open unrecorded-answer unrecorded-evidence unrecorded-raise withdraw reply redirect escalate take verdict"

echo "== each word =="
for r in $RULES; do
    build "$r"
    eq "$r alone routes to $r" "$r" "$(word)"
done
build redirect
eq "a redirect names its entry and its report" "redirect 4 7" "$(next)"
build verdict
next >/dev/null
eq "a verdict writes its entry to coord/decision.json" "7" "$(koto context get "$S" coord/decision.json | jq -r .decision)"
build
eq "nothing owed is clear" "clear" "$(word)"

echo "== the order, pair by pair =="
# pairs <script>: how many adjacent pairs route to the higher rule
pairs() {
    local prev="" r n=0
    for r in $RULES; do
        if [ -n "$prev" ]; then
            build "$prev" "$r"
            [ "$(word "$1")" = "$prev" ] && n=$((n + 1))
        fi
        prev=$r
    done
    printf '%s' "$n"
}
eq "every adjacent pair routes to the higher rule" 9 "$(pairs "$DN")"
# The same suite against a copy with withdraw and reply swapped must fail.
# That checks the pair test can fail, not the script, so it runs in CI only
# (CI is set there), where its nine extra pairs don't slow a local gate
# (shirabe#841).
if [ -n "${CI:-}" ]; then
    SW="$T/swapped/skills/coordinate/scripts"; mkdir -p "$SW" "$T/swapped/scripts/lib"; cp "$HERE"/*.sh "$HERE"/*.jq "$SW/"; cp -R "$HERE/../references" "$T/swapped/skills/coordinate/"
    cp "$HERE/../../../scripts/lib/claim-state.sh" "$HERE/../../../scripts/lib/session-name.sh" "$T/swapped/scripts/lib/"
    awk '/elif lowest\(.owed == "withdrawal"\)/ { w = $0; getline r1; print r1; print w; next } { print }' "$DN" > "$SW/decision-next.sh"
    if cmp -s "$DN" "$SW/decision-next.sh"; then bad "the swapped copy differs from the script"
    else [ "$(pairs "$SW/decision-next.sh")" -lt 9 ] && ok "a copy with two adjacent rules swapped fails the order" || bad "a copy with two adjacent rules swapped fails the order"; fi
fi

echo "== the entry read fails closed =="
# The script reads its entry seqs in one `coord-log.sh entries` call. A copy
# whose coord-log.sh answers `entries` wrongly (a read failure, a state left
# out, a seq that isn't a number) must stop with the read error and route
# nothing, never take the missing seq as "not entered".
# The copy sits at the plugin-relative path, since state-common.sh sources
# scripts/lib/claim-state.sh three levels up from itself.
FC="$T/failclosed/skills/coordinate/scripts"; mkdir -p "$FC" "$T/failclosed/scripts/lib"; cp "$HERE"/*.sh "$HERE"/*.jq "$FC/"
cp "$HERE/../../../scripts/lib/claim-state.sh" "$HERE/../../../scripts/lib/session-name.sh" "$T/failclosed/scripts/lib/"
cat > "$FC/coord-log.sh" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = entries ]; then
    case "\$ENTRIES_MODE" in
        fail) echo "coord-log: cannot read" >&2; exit 2 ;;
        short) bash "$HERE/coord-log.sh" "\$@" | sed '\$d'; exit 0 ;;
        garbled) bash "$HERE/coord-log.sh" "\$@" | sed 's/^wait [0-9]*/wait x/'; exit 0 ;;
    esac
fi
exec bash "$HERE/coord-log.sh" "\$@"
EOF
build verdict
eq "the wrapped copy routes as the script does when entries answers right" verdict \
    "$(ENTRIES_MODE=ok bash "$FC/decision-next.sh" --session "$S" 2>/dev/null | cut -d' ' -f1)"
for mode in fail short garbled; do
    out=$(ENTRIES_MODE=$mode bash "$FC/decision-next.sh" --session "$S" 2>"$T/err"); rc=$?
    eq "entries answering $mode: exit 2" 2 "$rc"
    eq "entries answering $mode: no verdict" "" "$out"
    grep -q 'cannot read the session log' "$T/err" && ok "entries answering $mode: names the read" \
        || bad "entries answering $mode: names the read" "$(cat "$T/err")"
done

echo "== what counts =="
build
put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 7 coordinator-verdict '"verdict": "hold", "reason": "the benchmark"')]" '.decisions = {next: 20, entries: $e}')"
eq "a held entry is skipped" "clear" "$(word)"
build
report holding
to decision_next
eq "a report whose write didn't land is unrecorded" "unrecorded-open" "$(word)"
put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 8 settled "\"outcome\": \"w; reason: r\", \"decided_by\": \"a person\", \"evidence\": \"2026-09-26T07:20Z worker w1 [$RUN report $RSEQ.1]: the cap\"")]" '.decisions = {next: 20, entries: $e}')"
eq "a report recorded only as evidence (all cited) counts as recorded, and is still to classify" "clear-report" "$(word)"
put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 8 settled "\"outcome\": \"w; reason: r\", \"decided_by\": \"a person\", \"evidence\": \"2026-09-26T07:20Z worker w1 [20260925T080000Z report $RSEQ.1]: another run\"")]" '.decisions = {next: 20, entries: $e}')"
eq "another run's stamp with the same sequence doesn't count" "unrecorded-open" "$(word)"
build
report holding overflow
to decision_next
eq "a report that overflowed leaves nothing owed" "clear" "$(word)"
build
report holding
to wait; to decision_next
eq "a report left behind by a detour through wait is clear" "clear" "$(word)"
build
report unknown
put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 8 proposed "\"source\": \"worker w1 [$RUN report $RSEQ.1]\"")]" '.decisions = {next: 20, entries: $e}')"
put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 8 settled "\"outcome\": \"w; reason: r\", \"decided_by\": \"a person\", \"source\": \"worker w1 [$RUN report $RSEQ.1]\"")]" '.decisions = {next: 20, entries: $e}')"
to decision_next
eq "a recorded report with no holding is clear, not clear-report" "clear" "$(word)"
build unrecorded-answer
put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 1 settled "\"round\": \"1\", \"outcome\": \"wait; reason: r\", \"decided_by\": \"a person\", \"evidence\": \"2026-09-20T07:20Z a person [20260920T080000Z wait 9]: answer for round 1: wait\"")]" '.decisions = {next: 20, entries: $e}')"
eq "an answer line from an earlier run doesn't count: a re-sent answer owes its own stamped line" "unrecorded-answer" "$(word)"
WSEQ=$(bash "$CL" evidence --session "$S" --state wait --where event=answer | jq -r .seq)
put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 1 settled "\"round\": \"1\", \"outcome\": \"wait; reason: r\", \"decided_by\": \"a person\", \"evidence\": \"2026-09-20T07:20Z a person [20260920T080000Z wait 9]: answer for round 1: wait\\n2026-09-26T08:20Z a person [$RUN wait $WSEQ]: answer for round 1 again: wait\"")]" '.decisions = {next: 20, entries: $e}')"
eq "the re-sent answer's own line, with this run's stamp, counts as recorded" "clear" "$(word)"
put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 1 settled "\"round\": \"1\", \"outcome\": \"ship; reason: r\", \"decided_by\": \"a person\", \"evidence\": \"2026-09-26T07:20Z a person [$RUN wait 3]: answer for round 1: ship\"")]" '.decisions = {next: 20, entries: $e}')"
eq "another answer line for the same round, under another stamp, doesn't hide this one" "unrecorded-answer" "$(word)"
# An arrival naming no decision can't be written, so it is never owed: routing
# back to decision_answer for it would loop with no way out.
build
to wait; log_evidence "$S" wait '{"event":"answer"}'; to decision_answer; to decision_next
eq "an answer that names no decision is not owed" "clear" "$(word)"
build
to wait; log_evidence "$S" wait '{"event":"evidence"}'; to decision_evidence; to decision_next
eq "evidence that names no decision is not owed" "clear" "$(word)"
# Nor any other arrival state-decision.sh refuses: an answer naming no round,
# a decision the record has no entry for, one that isn't a plain number.
unwritable() { # unwritable <label> <state> <wait fields-json> <build rule>: entry 1 and an earlier arrival, then this one
    build ${4-}
    to wait; log_evidence "$S" wait "$3"; to "$2"; to decision_next
    eq "$1 is not owed" "clear" "$(word)"
}
unwritable "an answer naming no round" decision_answer '{"event":"answer","decision":"1"}' unrecorded-answer
unwritable "an answer naming a decision with no entry" decision_answer '{"event":"answer","decision":"9","round":"1"}' unrecorded-answer
unwritable "an answer naming a decision that isn't a number" decision_answer '{"event":"answer","decision":"#1","round":"1"}' unrecorded-answer
unwritable "evidence naming a decision with no entry" decision_evidence '{"event":"evidence","decision":"9"}' unrecorded-evidence

echo "== no size budget =="
build take
BIG=$(head -c 57000 /dev/zero | tr '\0' 'x')
put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 6 proposed)]" --arg r "$BIG" \
    '.decisions = {next: 20, entries: $e} | .deferrals = [{deferral: "a long one", reason: $r, raised: "2026-09-26T07:00Z", disposition: ""}]')"
eq "an owed write on a record of 57,000 bytes of deferral is routed, not record-full" "take" "$(word)"
build take
eq "the same owed write on a small record is routed" "take" "$(word)"

echo "== --owed =="
owed() { bash "$DN" --session "$S" --owed "$1" 2>"$T/err"; }
for r in $RULES; do
    build "$r"
    eq "--owed pick: $r blocks pick" "$r" "$(owed pick)"
    eq "--owed dispatch before the first dispatch: $r blocks it" "$r" "$(owed dispatch)"
done
for r in take verdict; do
    build "$r"; to dispatch; to decision_next
    eq "--owed dispatch after the first dispatch: $r doesn't block it" none "$(owed dispatch)"
done
for r in unrecorded-raise withdraw reply redirect escalate; do
    build "$r"; to dispatch; to decision_next
    eq "--owed dispatch after the first dispatch: $r still blocks it" "$r" "$(owed dispatch)"
done
build
put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 7 coordinator-verdict '"verdict": "hold", "reason": "r"'), $(E 5 escalated "$ESC")]" '.decisions = {next: 20, entries: $e}')"
eq "--owed: a held entry and an escalated one owing nothing block nothing" "none none" "$(owed pick) $(owed dispatch)"
eq "--owed seals nothing and writes nothing" "" "$(owed pick >/dev/null; koto context get "$S" coord/decision.json 2>/dev/null)"
# --parsed: the record as the caller read and parsed it (pick-facts.sh's own
# read), taken in place of reading it again (shirabe#840).
build take
reader_state > /dev/null
cp "$T/reader" "$T/rec.json"
eq "--owed with --parsed reads the same rule" "take" "$(bash "$DN" --session "$S" --owed pick --parsed "$T/rec.json" 2>"$T/err")"
rm -rf "$KOTO_STORE/context/$S/record"
eq "  ... and doesn't read the record again: it answers with the session's record gone" "take" "$(bash "$DN" --session "$S" --owed pick --parsed "$T/rec.json" 2>"$T/err")"
bash "$DN" --session "$S" --parsed "$T/rec.json" >/dev/null 2>&1; eq "--parsed without --owed: exit 64" 64 $?
bash "$DN" --session "$S" --owed pick --parsed "$T/none.json" >/dev/null 2>&1; eq "--parsed naming no parse: exit 64" 64 $?

echo "== a raise from pick's await_decision is done when the unit is parked =="
# parked_run <work-json>: a record holding entry 5 (escalated, owing nothing)
# and those Work rows, and a run that went pick (await_decision Feature 2) ->
# decision_raise -> decision_next.
parked_run() {
    build
    put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 5 escalated "$ESC")]" --argjson w "$1" \
        '.decisions = {next: 20, entries: $e} | .work = $w')"
    to pick; log_evidence "$S" pick '{"choice":"await_decision","unit":"Feature 2","rationale":"its framing is the human'"'"'s"}'
    to decision_raise; to decision_next
}
wrow() { jq -nc --arg i "$1" --arg w "$2" --arg u "${3:-2026-09-26T10:00Z}" '[{item: $i, kind: "decision", who: $w, next: "dispatch once decided", wakes: "0", updated: $u}]'; }
parked_run '[]'
eq "no decision row for the unit pick named: the raise is still owed" "unrecorded-raise" "$(word)"
eq "  ... and it blocks pick" "unrecorded-raise" "$(owed pick)"
parked_run "$(wrow "Feature 2" "decision 5")"
eq "the unit parked on an entry already open: nothing owed, though this visit opened none" "clear" "$(word)"
parked_run "$(wrow "Feature 3" "decision 5")"
eq "another unit's row doesn't park this one" "unrecorded-raise" "$(word)"
parked_run "$(wrow "Feature 2" "decision 5" "2026-09-26T09:59Z")"
eq "a row from an earlier park, written before this pick, doesn't park it again" "unrecorded-raise" "$(word)"
parked_run "$(wrow "acme/widgets#7" "decision 5" | jq -c '.[0].item = "Feature 2"')"
to wait; to decision_raise; to decision_next
eq "a later raise through wait, with the unit parked, is judged by its stamp" "unrecorded-raise" "$(word)"
parked_run "$(wrow "Feature 2" "decision 5")"
to decision_raise; to decision_next
eq "a second visit the chain came back for still reads the park" "clear" "$(word)"
to pick_facts; to pick; log_evidence "$S" pick '{"choice":"dispatch","unit":"plugin-api","rationale":"the next unit"}'
eq "after the next pick, the finished park's unstamped visit is owed nothing" "none" "$(owed dispatch)"
parked_run '[]'
to pick_facts; to pick; log_evidence "$S" pick '{"choice":"dispatch","unit":"plugin-api","rationale":"the next unit"}'
eq "  ... and the park itself is no longer judged once the run picked again" "none" "$(owed dispatch)"
to pick; log_evidence "$S" pick '{"choice":"hold","rationale":"nothing to start"}'
to decision_raise; to decision_next
eq "after a later pick with another choice, a raise is judged by its stamp again" "unrecorded-raise" "$(word)"

echo "== a park from pick named by a dispatch topic is judged on the unit parked (shirabe#2629) =="
# topic_parked_run <pick-unit> <work-json>: as parked_run, with pick's facts
# (coord/pick.json) listing Feature 2 and Feature 3, and pick naming the unit
# it parks as <pick-unit>. The record writers take a decision row only for a
# unit pick lists, so a pick that named a dispatch topic (ed2-freshness) can
# only ever be parked under the unit's tag.
topic_parked_run() {
    build
    put_record "$(record_json discipline ci | jq -c --argjson e "[$(E 5 escalated "$ESC")]" --argjson w "$2" \
        '.decisions = {next: 20, entries: $e} | .work = $w')"
    jq -nc '{scope: "discipline", units: [{unit: "Feature 2", title: "Freshness"}, {unit: "Feature 3", title: "Search"}]}' \
        | koto context add "$S" coord/pick.json
    to pick; log_evidence "$S" pick "$(jq -nc --arg u "$1" '{choice: "await_decision", unit: $u, rationale: "waits on a person"}')"
    to decision_raise; to decision_next
}
topic_parked_run ed2-freshness "$(wrow "Feature 2" "decision 5")"
eq "pick named a topic, the unit is parked under its tag: the raise is done" "clear" "$(word)"
eq "  ... and it blocks neither pick nor dispatch" "none none" "$(owed pick) $(owed dispatch)"
topic_parked_run ed2-freshness '[]'
eq "pick named a topic and nothing is parked: the raise is still owed" "unrecorded-raise" "$(word)"
topic_parked_run ed2-freshness "$(wrow "Feature 2" "decision 5" "2026-09-26T09:59Z")"
eq "pick named a topic and the only row predates the pick: still owed" "unrecorded-raise" "$(word)"
topic_parked_run "Feature 2" "$(wrow "Feature 3" "decision 5")"
eq "pick named a unit it lists: another unit's row still doesn't park it" "unrecorded-raise" "$(word)"
topic_parked_run "Feature 2" "$(wrow "Feature 2" "decision 5")"
eq "pick named a unit it lists, and that unit is parked: done" "clear" "$(word)"

echo "== routing: the koto calls don't grow with the entries (shirabe#1315) =="
# The routing gets the sections it reads, each directly, and never lists
# record/, which names every entry: the same run on a record with a few
# entries and with 300 makes the same koto calls.
# filler <session> <count>: plain entries numbered from 1.
filler() {
    local d="$KOTO_STORE/context/$1/record/entries" i
    mkdir -p "$d"
    for ((i = 1; i <= $2; i++)); do
        printf '{"n":%d,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"note %d"}' "$i" "$i" > "$d/$(printf '%06d' "$i")"
    done
}
# koto_calls <setup> <entries>: the routed verdict and its koto calls after
# <setup> builds the run, its record given <entries> entries; the calls are
# kept in $T/kc.calls.
koto_calls() {
    $1 > /dev/null
    filler "$S" "$2"
    : > "$KOTO_STORE/calls"
    printf '%s %s' "$(next)" "$(wc -l < "$KOTO_STORE/calls" | tr -d ' ')"
    cp "$KOTO_STORE/calls" "$T/kc.calls"
}
kc_take() { build take; }
kc_parked() { parked_run "$(wrow "Feature 2" "decision 5")"; }
for setup in kc_take kc_parked; do
    FEW=$(koto_calls "$setup" 3)
    MANY=$(koto_calls "$setup" 300)
    case "${FEW##* }" in ''|*[!0-9]*) bad "$setup: the routing runs" "$FEW"; continue ;; esac
    eq "$setup: the same verdict and koto calls with 3 entries and with 300 (${FEW##* } calls)" "$FEW" "$MANY"
    eq "  ... never listing record/" 0 "$(grep -cE '^context list (.* )?--prefix record/( |$)' "$T/kc.calls")"
    eval "VERDICT_$setup=\${FEW% *}"
done
eq "kc_take routes to take" "take 6" "$VERDICT_kc_take"
eq "kc_parked is judged parked: clear" "clear" "$VERDICT_kc_parked"

# A rule read killed while it makes its temporary directory (shirabe#1695): a
# mktemp in front of the real one that, for decision-next's own template,
# makes the directory and then sends TERM to the script before handing back
# its name. The pid comes from a file the test writes once the script has
# started; every other template passes straight through.
build take
mkdir -p "$T/mk"
cat > "$T/mk/mktemp" <<EOF
#!/usr/bin/env bash
out=\$("$(command -v mktemp)" "\$@") || exit \$?
case "\$*" in *"\$MKTEMP_TERM_PREFIX"*)
    i=0
    while [ ! -s "\$MKTEMP_TERM_PIDFILE" ] && [ "\$i" -lt 50 ]; do sleep 0.1; i=\$((i + 1)); done
    kill -TERM "\$(cat "\$MKTEMP_TERM_PIDFILE")" 2> /dev/null ;;
esac
printf '%s\n' "\$out"
EOF
chmod +x "$T/mk/mktemp"
MT="$T/mk-tmp"
mkdir -p "$MT"
rm -f "$T/mk.pid"
(MKTEMP_TERM_PREFIX=decision-next. MKTEMP_TERM_PIDFILE="$T/mk.pid" PATH="$T/mk:$PATH" TMPDIR="$MT" exec bash "$DN" --session "$S" > /dev/null 2>&1) &
pid=$!
echo "$pid" > "$T/mk.pid.new" && mv "$T/mk.pid.new" "$T/mk.pid"
wait "$pid" 2> /dev/null
if [ -z "$(ls -A "$MT")" ]; then ok "a rule read killed while it makes its temporary directory leaves none"; else bad "a rule read killed while it makes its temporary directory leaves none" "$(ls -A "$MT")"; fi

echo "== a question koto shows closed routes to decision_answer =="
# An unsettled entry held by a question identity whose question koto's
# history shows closed is an answer to record: `unrecorded-answer <n> koto`,
# the lowest such entry first. koto's history comes from the stand-in's
# fixtures (testdata/koto-decisions).
QA=0a1b2c3d-a/000000000002
QB=0a1b2c3d-b/000000000003
KH() { # KH <identity> <true|false>: koto's history of the question, open or closed
    mkdir -p "$KOTO_STORE/decisions/history"
    jq -nc --arg q "$1" --argjson o "$2" '{identity: $q, open: $o, answer: null, entries: []}' \
        > "$KOTO_STORE/decisions/history/$(printf '%s' "$1" | tr '/' '_').json"
}
held() { # held <n> <state> <identity> [extra members]: an entry held by the question, escalated and sent
    E "$1" "$2" "\"round\": \"1\", \"source\": \"question $3 [20260926T070000Z report 3.$1]\", \"grounds\": \"changes-scope\", \"target\": \"a person\", \"verdict\": \"escalate\", \"asked\": \"2026-09-26T07:30Z\"${4:+, $4}"
}
held_run() { # held_run <entries...>: a run owing nothing else, its record those entries
    rm -rf "$KOTO_STORE/decisions"
    build
    put_record "$(record_json discipline ci | jq -c --argjson e "[$(IFS=,; echo "$*")]" '.decisions = {next: 20, entries: $e}')"
}
held_run "$(held 5 escalated "$QA")" "$(held 6 escalated "$QB")"
KH "$QA" true; KH "$QB" true
eq "questions koto shows open: nothing owed" "clear" "$(next)"
KH "$QB" false
eq "a closed question routes its entry to decision_answer" "unrecorded-answer 6 koto" "$(next)"
KH "$QA" false
eq "with two closed, the lowest entry first" "unrecorded-answer 5 koto" "$(next)"
held_run "$(held 5 settled "$QA" '"outcome": "ship; reason: koto answer", "decided_by": "a person"')" "$(held 6 escalated "$QB")"
KH "$QA" false; KH "$QB" false
eq "a settled entry's closed question owes nothing" "unrecorded-answer 6 koto" "$(next)"
# A worker's withdrawal of its question is koto's withdrawn outcome: the entry
# held by it, escalated or still awaiting a verdict, is owed its settle the
# same way, from koto, never from the report's text.
held_run "$(held 5 coordinator-verdict "$QA")"
KH "$QA" false
f="$KOTO_STORE/decisions/history/$(printf '%s' "$QA" | tr '/' '_').json"
jq -c '.answer = {session: "w1", id: "000000000004", outcome: "withdrawn", text: null}' "$f" > "$f.new" && mv "$f.new" "$f"
eq "a question its raiser withdrew routes its entry to decision_answer, though no verdict was given" "unrecorded-answer 5 koto" "$(next)"
held_run "$(held 5 escalated "$QA")"
eq "a history koto can't give is an error, not an open question" "2|" "$(bash "$DN" --session "$S" > "$T/out" 2>"$T/err"; echo "$?|$(cat "$T/out")")"
build take
: > "$KOTO_STORE/calls"
next > /dev/null
eq "an entry with no identity reads no history from koto" 0 "$(grep -c '^decisions history' "$KOTO_STORE/calls")"

done_tests decision-next
