#!/usr/bin/env bash
# state-confirm_test.sh -- state-confirm.sh reads the source step from the
# session log and confirms the change it implies with a newer Written: time.
#
# Covers, with a passing and a failing fixture each: dispatch (the topic's
# row, and its Work row: none, or one for another unit, waits), surface (the unit's Verified head), merge_confirm and merged_facts
# (merged: the unit's row kept with its Pull request cell cleared; unconfirmed: a
# Side effects row naming owner/repo#n at the sha), teardown (done and kept),
# decision_apply (reversal and deferral), posture_ask, roadmap_status (the
# feature's roadmap-status row), milestone_verdict (a milestone-done or
# milestone-verdict row for the unit; another kind, unit or an older row
# waits; no unit is a conflict), milestone_reopen (a milestone-reopen row
# for the unit; a verdict's row, another unit, no row or an older row
# waits; no unit is a conflict), and --verified
# (confirmed, waiting, moved). A multi-repository record where acme/widgets#12
# and acme/gadgets#12 are both held: the unit is found by its Worker from the
# log, links are matched by their full URL, and the live head is read from
# the unit's own repository; a bare #12 never confirms. The natural order:
# for decision_apply (reversal and deferral) and surface(merge_table), a
# record written after the run reached the hub but before the evidence that
# leaves the step confirms with no rewrite, and one written before the hub
# waits. posture_ask asked again mid-run, through record_find after the run
# had been at the hub, doesn't accept an answer from before this ask.
# teardown, which writes after its evidence, still compares with the
# evidence's time. Also: an older
# Written: time waits even when the rows match (dispatch, merged, destroy,
# teardown, roadmap_status and the milestone rows), except for an
# unconfirmed merge, whose Side effects row confirms in a record written
# before the capture, or carried into a continued run; a record that isn't canonical
# is a conflict, and a session whose record is gone a failed read; a directed transition is `directed`; a capture with a
# broken seal is a conflict; the sealed token and its context detail.
# off_path_facts: a landed or ended outcome written through state-holding.sh
# --off-path confirms as off-path-closed while GitHub is as the check read
# it, and each pull request change after the write (a new one, a state, a
# draft flag, a merge commit, the merge commit off the default branch, an
# ended unit's pull request reopened) is a conflict, its detail naming it.
# Before the write, with GitHub unchanged, an untouched record waits, and a
# row changed or gone since the check, or a changed Side effects merge row the
# landed write would drop, is a conflict, its detail naming it. The two
# checks that look for an entry (off_path_facts, milestone_verdict) read only
# the entries koto's log doesn't put before the step, up to the first match,
# with 3 older entries and with 300; a missing, old, stampless, malformed or
# other unit's entry waits, and one that can't be read is a failed read. The
# record is the run's session's, its Written: time record/meta's.
#
# Usage: bash skills/coordinate/scripts/state-confirm_test.sh
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
command -v jq >/dev/null 2>&1 || suite_skip "jq not on PATH"
. "$HERE/testdata/test-lib.sh"
C="$HERE/state-confirm.sh"
CL="$HERE/coord-log.sh"

EVT=2026-09-26T10:00:00.000Z
AFTER=2026-09-26T10:05:00Z
BEFORE=2026-09-26T09:55:00Z
N=0

# body <record-json> [written]: make this the run's record, written at that
# time, in the current session (S) and each one session() opens after.
body() {
    BODY_REC=$1 BODY_W=${2:-$AFTER}
    [ -z "${S:-}" ] || seed_session "$S" "$BODY_REC" "$BODY_W"
    db_init
    db '.prs += [{repo: "acme/widgets", number: 12, title: "feat", body: "", state: "OPEN", isDraft: false, isCrossRepository: false,
                    baseRefName: "main", headRefName: "feat/x", headRefOid: $h, author: "alice", editor: null},
                   {repo: "acme/gadgets", number: 12, title: "feat", body: "", state: "OPEN", isDraft: false, isCrossRepository: false,
                    baseRefName: "main", headRefName: "feat/y", headRefOid: $o, author: "alice", editor: null}]' \
        --arg h "$SHA_HEAD" --arg o "$SHA_OTHER"
}
rec() { record_json roadmap plugin-system; }
# session: a fresh run with a found record, the last one body() made.
session() {
    N=$((N + 1))
    S=coordinate-plugin-system-20260926T0800$(printf '%02d' "$N")Z
    found_session "$S" "$(roadmap_vars plugin-system)"
    [ -z "${BODY_REC:-}" ] || seed_session "$S" "$BODY_REC" "$BODY_W"
}
confirm() { local o rc; o=$(bash "$C" --session "$S" --no-seal "$@" 2>"$T/err"); rc=$?; [ -z "$o" ] || seen "$o"; return $rc; }
sealed_capture() { # sealed_capture <state> <KEY> <token> [timestamp]
    log_to "$S" wait "$1"
    log_capture "$S" "$2" "$(bash "$CL" seal --session "$S" --state "$1" --token "$3")" "${4:-$EVT}"
}

# checked <topic>: the run passed dispatch_check on <topic>, sealed, then dispatched.
checked() {
    log_to "$S" pick dispatch_check
    log_capture "$S" DISPATCH_CHECK "$(bash "$HERE/coord-log.sh" seal --session "$S" --state dispatch_check --token "ok $1")"
    log_to "$S" dispatch_check dispatch
}
echo "== dispatch =="
session
checked alpha
log_evidence "$S" dispatch '{"outcome":"sent","topic":"alpha"}' "$EVT"
log_to "$S" dispatch record "$EVT"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h] | .work = [{item: $h.unit, kind: "holding", who: $h.worker, next: "x", updated: "2026-09-26T09:59Z"}]')"
eq "dispatch: the topic's row with a newer Written: confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')"
eq "dispatch: the row without its Work row waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h] | .work = [{item: "Feature 9", kind: "holding", who: "alpha", next: "x", updated: "2026-09-26T09:59Z"}]')"
eq "dispatch: a Work row for another unit waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding beta)" '.holdings = [$h] | .work = [{item: $h.unit, kind: "holding", who: $h.worker, next: "x", updated: "2026-09-26T09:59Z"}]')"
eq "dispatch: another topic's row waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h] | .work = [{item: $h.unit, kind: "holding", who: $h.worker, next: "x", updated: "2026-09-26T09:59Z"}]')" "$BEFORE"
eq "dispatch: an older Written: time waits even with the row" waiting "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h] | .work = [{item: $h.unit, kind: "holding", who: $h.worker, next: "x", updated: "2026-09-26T09:59Z"}]')" 2026-09-26T10:00:00Z
eq "dispatch: a Written: time in the event's own second waits" waiting "$(confirm)"
session
checked alpha
log_evidence "$S" dispatch '{"outcome":"sent","topic":"beta"}' "$EVT"
log_to "$S" dispatch record "$EVT"
body "$(rec | jq -c --argjson h "$(holding beta)" '.holdings = [$h] | .work = [{item: $h.unit, kind: "holding", who: $h.worker, next: "x", updated: "2026-09-26T09:59Z"}]')"
eq "dispatch: a topic other than the one dispatch_check passed is a conflict" conflict "$(confirm)"
session
log_evidence "$S" dispatch '{"outcome":"sent","topic":"alpha"}' "$EVT"
log_to "$S" dispatch record "$EVT"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h] | .work = [{item: $h.unit, kind: "holding", who: $h.worker, next: "x", updated: "2026-09-26T09:59Z"}]')"
eq "dispatch: a topic named only in the evidence, with no dispatch_check pass, is a conflict" conflict "$(confirm)"

echo "== dispatch after send_execution (shirabe#553) =="
send_exec() { # a run that picked send_execution for alpha, passed dispatch_check and dispatched it
    session
    log_to "$S" pick_facts pick 2026-09-26T09:50:00.000Z
    log_evidence "$S" pick '{"choice":"send_execution","unit":"alpha"}' 2026-09-26T09:51:00.000Z
    checked alpha
    log_evidence "$S" dispatch '{"dispatched":"sent","topic":"alpha"}' "$EVT"
    log_to "$S" dispatch record "$EVT"
}
send_exec
body "$(rec | jq -c --argjson h "$(holding alpha '{"phase":"executing","entry_point":"/shirabe:execute"}')" '.holdings = [$h] | .work = [{item: $h.unit, kind: "holding", who: $h.worker, next: "x", updated: "2026-09-26T09:59Z"}]')"
eq "send_execution: the row moved to executing confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha '{"phase":"scoping-ahead","entry_point":"/shirabe:scope"}')" '.holdings = [$h] | .work = [{item: $h.unit, kind: "holding", who: $h.worker, next: "x", updated: "2026-09-26T09:59Z"}]')"
eq "send_execution: a row still scoping ahead never confirms" waiting "$(confirm)"
bash "$C" --session "$S" >/dev/null 2>&1
jq -r '.expectation' "$KOTO_STORE/context/$S/coord/record_confirm.json" 2>/dev/null | grep -q 'means no execution was sent' \
    && ok "send_execution: the expectation says no execution was sent" || bad "send_execution: the expectation says no execution was sent" "$(cat "$KOTO_STORE/context/$S/coord/record_confirm.json" 2>/dev/null)"
session
log_to "$S" pick_facts pick 2026-09-26T09:50:00.000Z
log_evidence "$S" pick '{"choice":"dispatch","unit":"alpha"}' 2026-09-26T09:51:00.000Z
checked alpha
log_evidence "$S" dispatch '{"dispatched":"sent","topic":"alpha"}' "$EVT"
log_to "$S" dispatch record "$EVT"
body "$(rec | jq -c --argjson h "$(holding alpha '{"phase":"scoping-ahead","entry_point":"/shirabe:scope"}')" '.holdings = [$h] | .work = [{item: $h.unit, kind: "holding", who: $h.worker, next: "x", updated: "2026-09-26T09:59Z"}]')"
eq "a plain dispatch of a scoping-ahead row confirms as before" confirmed "$(confirm)"

echo "== leg_spent: a spent leg replaced (shirabe#506) =="
LS_REPLACED='{"move":"replaced","topic":"alpha"}'
leg_spent_run() { # leg_spent_run <evidence>: the wait read leg req-1:scope for alpha, spent; leg_spent replaced it
    session
    log_to "$S" wait leg_pick 2026-09-26T09:50:00.000Z
    log_capture "$S" WAIT_REQ req-1 2026-09-26T09:50:00.000Z
    log_to "$S" leg_pick wait_leg 2026-09-26T09:50:00.000Z
    log_capture "$S" WAIT_LEG scope 2026-09-26T09:50:00.000Z
    log_to "$S" wait_leg leg_spent 2026-09-26T09:50:00.000Z
    log_evidence "$S" leg_spent "$1" "$EVT"
    log_to "$S" leg_spent record "$EVT"
}
leg_spent_run "$LS_REPLACED"
body "$(rec | jq -c --argjson h "$(holding alpha '{"return_path":"leg req-2:scope"}')" '.holdings = [$h]')"
eq "leg_spent: the topic's row on a new leg confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha '{"return_path":"leg req-1:scope"}')" '.holdings = [$h]')"
eq "leg_spent: the row still on the spent leg waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha '{"return_path":"message"}')" '.holdings = [$h]')"
eq "leg_spent: a row moved to the message path isn't a replaced leg" waiting "$(confirm)"
body "$(rec | jq -c --argjson a "$(holding alpha '{"return_path":"leg req-2:scope"}')" --argjson b "$(holding beta '{"return_path":"leg req-1:scope"}')" '.holdings = [$a, $b]')"
eq "leg_spent: another row still on the spent leg waits" waiting "$(confirm)"
leg_spent_run '{"move":"replaced"}'
body "$(rec | jq -c --argjson h "$(holding alpha '{"return_path":"leg req-2:scope"}')" '.holdings = [$h]')"
eq "leg_spent: replaced with no topic is a conflict" conflict "$(confirm)"

echo "== surface =="
session
log_evidence "$S" wait '{"event":"report","unit":"alpha"}' 2026-09-26T09:50:00.000Z
log_to "$S" wait report_facts; log_to "$S" report_facts classify_report
log_to "$S" classify_report surface
log_evidence "$S" surface '{"surfaced":"merge_table"}' "$EVT"
log_to "$S" surface record "$EVT"
body "$(rec | jq -c --argjson h "$(holding alpha "{\"verified_head\":\"$SHA_HEAD\"}")" '.holdings = [$h]')"
eq "surface: the unit's row with a Verified head confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')"
eq "surface: the unit's row without a Verified head waits" waiting "$(confirm)"

echo "== surface after a hold the land check read =="
session
log_evidence "$S" wait '{"event":"report","unit":"alpha"}' 2026-09-26T09:50:00.000Z
log_to "$S" wait report_facts; log_to "$S" report_facts classify_report
log_to "$S" classify_report verify; log_to "$S" verify land
log_capture "$S" LAND "$(bash "$CL" seal --session "$S" --state land --token "held 12 $SHA_HEAD")" "$EVT"
log_to "$S" land surface "$EVT"
log_evidence "$S" surface '{"surfaced":"merge_table"}' "$EVT"
log_to "$S" surface record "$EVT"
HELD_X=$(jq -nc --arg s "$SHA_HEAD" '{verified_head: $s, phase: "held"}')
body "$(rec | jq -c --argjson h "$(holding alpha "$HELD_X")" '.holdings = [$h]')"
eq "held: a Verified head and a held Phase confirms" confirmed "$(confirm)"
EXEC_X=$(jq -nc --arg s "$SHA_HEAD" '{verified_head: $s, phase: "executing"}')
body "$(rec | jq -c --argjson h "$(holding alpha "$EXEC_X")" '.holdings = [$h]')"
eq "held: a Verified head with Phase executing waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha "{\"phase\":\"held\"}")" '.holdings = [$h]')"
eq "held: a held Phase without a Verified head waits" waiting "$(confirm)"
# A reserved merge reaches surface from goal_fit, not land: no hold, no Phase.
session
log_evidence "$S" wait '{"event":"report","unit":"alpha"}' 2026-09-26T09:50:00.000Z
log_to "$S" wait report_facts; log_to "$S" report_facts classify_report
log_to "$S" classify_report verify; log_to "$S" verify land
log_capture "$S" LAND "$(bash "$CL" seal --session "$S" --state land --token "deny 12 $SHA_HEAD")" "$EVT"
log_to "$S" land goal_fit; log_evidence "$S" goal_fit '{"fit":"fits","rationale":"r"}' "$EVT"
log_to "$S" goal_fit surface "$EVT"
log_evidence "$S" surface '{"surfaced":"merge_table"}' "$EVT"
log_to "$S" surface record "$EVT"
body "$(rec | jq -c --argjson h "$(holding alpha "$EXEC_X")" '.holdings = [$h]')"
eq "a reserved merge from goal_fit confirms with Phase executing" confirmed "$(confirm)"

GADGETS12='{"repo":"acme/gadgets","branch":"feat/y","pull_request":"[#12](https://github.com/acme/gadgets/pull/12)"}'

echo "== merge_confirm and merged_facts =="
# confirmed_detail <name>: the run, sealed, confirms; a failure prints the
# verdict and reason it gave instead.
confirmed_detail() {
    local d="$KOTO_STORE/context/$S/coord/record_confirm.json"
    bash "$C" --session "$S" > /dev/null 2>&1
    if [ "$(jq -r .verdict "$d" 2>/dev/null)" = confirmed ]; then ok "$1"
    else bad "$1" "want [confirmed], got $(jq -c '{verdict, reason}' "$d" 2>/dev/null)"; fi
}
for src in merge_confirm merged_facts; do
    KEY=MERGE_CONFIRM; [ "$src" = merged_facts ] && KEY=MERGED_FACTS
    session
    log_evidence "$S" wait '{"event":"merged","unit":"alpha"}' 2026-09-26T09:50:00.000Z
    sealed_capture "$src" "$KEY" "merged 12 $SHA_HEAD"
    log_to "$S" "$src" record "$EVT"
    # A confirmed merge clears the unit's Pull request cell and keeps its row
    # until teardown (the shirabe#490 comment of 2026-09-28).
    body "$(rec | jq -c --argjson h "$(holding alpha '{"pull_request":""}')" '.holdings = [$h]')"
    eq "$src merged: the unit's row kept with its Pull request cell cleared confirms" confirmed "$(confirm)"
    body "$(rec | jq -c --argjson h "$(holding alpha '{"pull_request":"","merged_pull_request":"[#12](https://github.com/acme/widgets/pull/12)"}')" '.holdings = [$h]')"
    eq "$src merged: the cleared row confirms with its merged pull request kept beside it" confirmed "$(confirm)"
    # Clearing the cell is this run's write, so it keeps the time ordering.
    body "$(rec | jq -c --argjson h "$(holding alpha '{"pull_request":""}')" '.holdings = [$h]')" "$BEFORE"
    eq "$src merged: the cleared cell in a record written before the capture waits" waiting "$(confirm)"
    body "$(rec | jq -c --argjson h "$(holding beta '{"pull_request":"[#13](https://github.com/acme/widgets/pull/13)"}')" '.holdings = [$h]')"
    eq "$src merged: the unit's row gone waits, since the row stays until teardown" waiting "$(confirm)"
    body "$(rec | jq -c --argjson h "$(holding alpha '{"pull_request":"[#14](https://github.com/acme/widgets/pull/14)"}')" '.holdings = [$h]')"
    eq "$src merged: the unit's row linking another pull request waits" waiting "$(confirm)"
    body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')"
    eq "$src merged: a row still linking #12 waits" waiting "$(confirm)"
    # Two units hold #12, in two repositories.
    body "$(rec | jq -c --argjson a "$(holding alpha)" --argjson g "$(holding gamma "$GADGETS12")" '.holdings = [$g, $a]')"
    eq "$src merged: the unit's widgets#12 row still there waits beside gadgets#12" waiting "$(confirm)"
    body "$(rec | jq -c --argjson a "$(holding alpha '{"pull_request":""}')" --argjson g "$(holding gamma "$GADGETS12")" '.holdings = [$g, $a]')"
    eq "$src merged: widgets#12's cell cleared confirms though gadgets#12's row stays" confirmed "$(confirm)"
    # The confirmed merge clears the pull request's Side effects merge row at
    # the merged head, one a takeover carried included (shirabe#1824): while
    # it stands the record step waits. A merge row at another head, another
    # pull request's or repository's, and a row of another action don't hold it.
    MSE=$(jq -nc --arg s "$SHA_HEAD" '{action: "merge", target: "acme/widgets#12", verified_head: $s, attempted: "2026-09-26T09:58Z", how_to_confirm: "compare blobs"}')
    CA=$(holding alpha '{"pull_request":""}')
    body "$(rec | jq -c --argjson h "$CA" --argjson m "$MSE" '.holdings = [$h] | .side_effects = [$m]')"
    eq "$src merged: the cleared cell beside the pull request's Side effects merge row waits" waiting "$(confirm)"
    bash "$C" --session "$S" >/dev/null 2>&1
    jq -r '.expectation' "$KOTO_STORE/context/$S/coord/record_confirm.json" 2>/dev/null | grep -q 'no Side effects merge row for acme/widgets#12' \
        && ok "$src merged:   ... naming the row it waits on" \
        || bad "$src merged:   ... naming the row it waits on" "$(cat "$KOTO_STORE/context/$S/coord/record_confirm.json" 2>/dev/null)"
    body "$(rec | jq -c --argjson h "$CA" --argjson m "$MSE" '.holdings = [$h] | .side_effects = [$m | .target = "merge of https://github.com/acme/widgets/pull/12"]')"
    eq "$src merged: the merge row naming the pull request's URL waits too" waiting "$(confirm)"
    body "$(rec | jq -c --argjson h "$CA" --argjson m "$MSE" --arg o "$SHA_OTHER" '.holdings = [$h] | .side_effects = [($m | .verified_head = $o), ($m | .target = "acme/widgets#13"), ($m | .target = "acme/gadgets#12"), ($m | .action = "teardown")]')"
    eq "$src merged: a merge row at another head, another pull request's or repository's, or another action's row, doesn't hold it" confirmed "$(confirm)"
    # A holding at Phase scoping landed its unit's scoping alone: its
    # execution goes into Work as a follow-up before the merge confirms.
    SCOPED=$(holding alpha '{"pull_request":"","phase":"scoping"}')
    FUROW=$(jq -nc '{item: "Feature 2", kind: "follow-up", who: "acme/widgets#12", next: "/shirabe:execute docs/plans/PLAN-x.md", wakes: "0", updated: "2026-09-26T09:59Z"}')
    body "$(rec | jq -c --argjson h "$SCOPED" '.holdings = [$h]')"
    eq "$src merged: a scoping holding with no follow-up row waits" waiting "$(confirm)"
    bash "$C" --session "$S" >/dev/null 2>&1
    jq -r '.expectation' "$KOTO_STORE/context/$S/coord/record_confirm.json" 2>/dev/null | grep -q 'a follow-up Work row for Feature 2' \
        && ok "$src merged:   ... naming the follow-up it waits for" \
        || bad "$src merged:   ... naming the follow-up it waits for" "$(cat "$KOTO_STORE/context/$S/coord/record_confirm.json" 2>/dev/null)"
    body "$(rec | jq -c --argjson h "$SCOPED" --argjson w "$FUROW" '.holdings = [$h] | .work = [$w]')"
    eq "$src merged: with its follow-up row it confirms" confirmed "$(confirm)"
    body "$(rec | jq -c --argjson h "$SCOPED" --argjson w "$(printf '%s' "$FUROW" | jq -c '.item = "Feature 3"')" '.holdings = [$h] | .work = [$w]')"
    eq "$src merged: another unit's follow-up row doesn't count" waiting "$(confirm)"
    # A Unit cell in the `<tag>: <title>` form is its tag, the form a follow-up row takes.
    body "$(rec | jq -c --argjson h "$(printf '%s' "$SCOPED" | jq -c '.unit = "Feature 2: the registry"')" --argjson w "$FUROW" '.holdings = [$h] | .work = [$w]')"
    eq "$src merged: a titled Unit cell confirms with its tag's follow-up row" confirmed "$(confirm)"
    session
    log_evidence "$S" wait '{"event":"merged","unit":"alpha"}' 2026-09-26T09:50:00.000Z
    sealed_capture "$src" "$KEY" "unconfirmed 12 $SHA_HEAD"
    log_to "$S" "$src" record "$EVT"
    SE=$(jq -nc --arg s "$SHA_HEAD" '[{action: "merge", target: "acme/widgets#12", verified_head: $s, attempted: "2026-09-26T09:58Z", how_to_confirm: "compare blobs"}]')
    HA=$(holding alpha)
    body "$(rec | jq -c --argjson se "$SE" --argjson a "$HA" '.side_effects = $se | .holdings = [$a]')"
    eq "$src unconfirmed: a Side effects row at the sha confirms" confirmed "$(confirm)"
    body "$(rec | jq -c --argjson se "$SE" --argjson a "$HA" '.side_effects = $se | .holdings = [$a] | .side_effects[0].target = "merge of https://github.com/acme/widgets/pull/12"')"
    eq "$src unconfirmed: the pull request's URL in Target confirms" confirmed "$(confirm)"
    body "$(rec | jq -c --argjson se "$SE" --argjson a "$HA" --arg o "$SHA_OTHER" '.side_effects = $se | .holdings = [$a] | .side_effects[0].verified_head = $o')"
    eq "$src unconfirmed: a Side effects row at another sha waits" waiting "$(confirm)"
    body "$(rec | jq -c --argjson se "$SE" --argjson a "$HA" '.side_effects = $se | .holdings = [$a] | .side_effects[0].target = "acme/widgets#123"')"
    eq "$src unconfirmed: #123 does not name #12" waiting "$(confirm)"
    body "$(rec | jq -c --argjson se "$SE" --argjson a "$HA" '.side_effects = $se | .holdings = [$a] | .side_effects[0].target = "#12"')"
    eq "$src unconfirmed: a bare #12 never confirms" waiting "$(confirm)"
    body "$(rec | jq -c --argjson se "$SE" --argjson a "$HA" --argjson g "$(holding gamma "$GADGETS12")" '.side_effects = $se | .holdings = [$g, $a] | .side_effects[0].target = "acme/gadgets#12"')"
    eq "$src unconfirmed: gadgets#12 in Target does not confirm widgets#12" waiting "$(confirm)"
    body "$(rec | jq -c --argjson se "$SE" '.side_effects = $se')"
    eq "$src unconfirmed: without the unit's row the repository can't be told, so it waits" waiting "$(confirm)"
    # The row states a merge GitHub already made at that head, so a record
    # written before the capture still records it: a row from earlier in the
    # run, or one a continued run carried over unchanged (shirabe#1608).
    for w in "$BEFORE" 2026-09-25T13:06:14Z; do
        body "$(rec | jq -c --argjson se "$SE" --argjson a "$HA" '.side_effects = $se | .holdings = [$a]')" "$w"
        confirmed_detail "$src unconfirmed: the row in a record written at $w, before the capture, confirms"
    done
    body "$(rec | jq -c --argjson se "$SE" --argjson a "$HA" --arg o "$SHA_OTHER" '.side_effects = $se | .holdings = [$a] | .side_effects[0].verified_head = $o')" "$BEFORE"
    eq "$src unconfirmed: an older record with the row at another sha still waits" waiting "$(confirm)"
    body "$(rec | jq -c --argjson se "$SE" --argjson a "$HA" --argjson g "$(holding gamma "$GADGETS12")" '.side_effects = $se | .holdings = [$g, $a] | .side_effects[0].target = "acme/gadgets#12"')" "$BEFORE"
    eq "$src unconfirmed: an older record with another repository's row still waits" waiting "$(confirm)"
    body "$(rec | jq -c --argjson se "$SE" '.side_effects = $se')" "$BEFORE"
    eq "$src unconfirmed: an older record without the unit's row still waits" waiting "$(confirm)"
    body "$(rec | jq -c --argjson a "$HA" '.holdings = [$a]')" "$BEFORE"
    eq "$src unconfirmed: an older record with no Side effects row still waits" waiting "$(confirm)"
done
# merged_facts with no verified head in this run seals unconfirmed at the head
# GitHub merged (shirabe#560): the same token, so the same Side effects row
# confirms it, at that head and not at the one the record last held.
session
log_evidence "$S" wait '{"event":"merged","unit":"alpha"}' 2026-09-26T09:50:00.000Z
sealed_capture merged_facts MERGED_FACTS "unconfirmed 12 $SHA_OTHER"
log_to "$S" merged_facts record "$EVT"
SE=$(jq -nc --arg s "$SHA_OTHER" '[{action: "merge", target: "acme/widgets#12", verified_head: $s, attempted: "2026-09-26T09:58Z", how_to_confirm: "compare blobs"}]')
body "$(rec | jq -c --argjson se "$SE" --argjson a "$(holding alpha)" '.side_effects = $se | .holdings = [$a]')"
eq "merged_facts unconfirmed at a head this run never verified: the Side effects row at that head confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson se "$SE" --argjson a "$(holding alpha)" --arg h "$SHA_HEAD" '.side_effects = $se | .holdings = [$a] | .side_effects[0].verified_head = $h')"
eq "merged_facts unconfirmed at a head this run never verified: a row at the record's head waits" waiting "$(confirm)"
# A continued run's merged event for a pull request its predecessor verified
# and merged (shirabe#1640): this run holds no verify capture, and the record
# carried at the takeover, written before the event, already holds the Side
# effects row at the head GitHub merged. It confirms with no new write.
body "$(rec | jq -c --argjson se "$SE" --argjson a "$(holding alpha)" '.side_effects = $se | .holdings = [$a]')" 2026-09-25T13:06:14Z
confirmed_detail "merged_facts unconfirmed at a head this run never verified: the carried row in a record written before the event confirms"

echo "== a merge made while a hold stood =="
# hold <name> <until> [lifted]: a hold on acme/widgets#12.
hold() { jq -nc --arg h "$1" --arg u "$2" --arg l "${3-}" \
    '{hold: $h, on: "acme/widgets#12", until: $u, set_by: "the workspace coordinator", set: "2026-09-26T09:00Z", lifted: $l}'; }
CLEARED=$(holding alpha '{"pull_request":""}')
WHILE_HELD='{"date":"2026-09-26T10:05Z","reversed":"hold go-signal on acme/widgets#12","now":"merged while held, by someone","reason":"merged outside the run","from":"the coordinator"}'
session
log_evidence "$S" wait '{"event":"merged","unit":"alpha"}' 2026-09-26T09:50:00.000Z
sealed_capture merged_facts MERGED_FACTS "merged 12 $SHA_HEAD"
log_to "$S" merged_facts record "$EVT"
body "$(rec | jq -c --argjson a "$CLEARED" --argjson h "$(hold go-signal lifted)" '.holdings = [$a] | .holds = [$h]')"
eq "a standing hold with no Reversals row for it waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson a "$CLEARED" --argjson h "$(hold go-signal lifted)" --argjson r "$WHILE_HELD" '.holdings = [$a] | .holds = [$h] | .reversals = [$r]')"
eq "with a Reversals row saying it merged while held, it confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson a "$CLEARED" --argjson h "$(hold go-signal lifted '2026-09-26T09:30Z by the human')" '.holdings = [$a] | .holds = [$h]')"
eq "a hold lifted before the merge needs no row" confirmed "$(confirm)"
body "$(rec | jq -c --argjson a "$CLEARED" --argjson h "$(hold after-y 'merged acme/gadgets#12')" '.holdings = [$a] | .holds = [$h]')"
eq "a hold until another pull request merges, still open, needs its row" waiting "$(confirm)"
body "$(rec | jq -c --argjson a "$CLEARED" --argjson h "$(hold other lifted | jq -c '.on = "acme/widgets#13"')" '.holdings = [$a] | .holds = [$h]')"
eq "a hold on another pull request doesn't apply" confirmed "$(confirm)"
body "$(rec | jq -c --argjson a "$CLEARED" --argjson h "$(hold go lifted)" --argjson r "$WHILE_HELD" '.holdings = [$a] | .holds = [$h] | .reversals = [$r]')"
eq "a row for hold go-signal doesn't stand for a hold named go" waiting "$(confirm)"

session
log_to "$S" wait merge_confirm
log_capture "$S" MERGE_CONFIRM "merged 12 $SHA_HEAD sealed:99:abc" "$EVT"
log_to "$S" merge_confirm record "$EVT"
body "$(rec)"
eq "a capture with a broken seal is a conflict" conflict "$(confirm)"

echo "== teardown =="
session
log_evidence "$S" wait '{"event":"retire","unit":"alpha"}' 2026-09-26T09:50:00.000Z
log_to "$S" wait teardown
log_evidence "$S" teardown '{"outcome":"done"}' "$EVT"
log_to "$S" teardown record "$EVT"
body "$(rec | jq -c --argjson h "$(holding beta)" '.holdings = [$h]')"
eq "teardown done: no row for the unit confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')"
eq "teardown done: the unit's row still there waits" waiting "$(confirm)"
session
log_evidence "$S" wait '{"event":"retire","unit":"alpha"}' 2026-09-26T09:50:00.000Z
log_to "$S" wait teardown
log_evidence "$S" teardown '{"outcome":"kept"}' "$EVT"
log_to "$S" teardown record "$EVT"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')"
eq "teardown kept: a newer Written: confirms with the row kept" confirmed "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')" "$BEFORE"
eq "teardown kept: an older Written: waits" waiting "$(confirm)"
# teardown writes the record after its evidence, so it keeps the evidence's
# time: a body written after the hub but before `kept` doesn't count.
session
log_to "$S" pick_facts wait 2026-09-26T09:50:00.000Z
log_evidence "$S" wait '{"event":"retire","unit":"alpha"}' 2026-09-26T09:50:00.000Z
log_to "$S" wait teardown 2026-09-26T09:50:00.000Z
log_evidence "$S" teardown '{"outcome":"kept"}' "$EVT"
log_to "$S" teardown record "$EVT"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')" "$BEFORE"
eq "teardown kept: a body written after the hub but before the evidence still waits" waiting "$(confirm)"

echo "== destroy (the dispatch path's teardown) =="
# destroy became due at DUE, after BEFORE; MID falls between it and the evidence.
DUE=2026-09-26T09:56:00.000Z
MID=2026-09-26T09:58:00Z
# seal_handoff <topic>: the teardown_handoff verdict as the engine holds it,
# sealed to its key, captured as `handoff-ready keyseal:<seq>:<sha256>`.
seal_handoff() {
    printf 'topic %s\ninstance tsuku+%s /x/instances/alpha\n' "$1" "$1" > "$T/inv"
    local sealed
    sealed=$(bash "$HERE/coord-log.sh" seal --session "$S" --state teardown_handoff --file "$T/inv" --key teardown_handoff)
    log_capture "$S" TEARDOWN_HANDOFF "handoff-ready keyseal:${sealed#sealed:}"
}
destroy_run() { # destroy_run <outcome> <sealed topic>
    session
    # The teardown became due at the hub, when the retire arrived.
    log_to "$S" pick_facts wait "$DUE"
    log_evidence "$S" wait '{"event":"retire","unit":"alpha"}' "$DUE"
    log_to "$S" wait teardown
    log_to "$S" teardown teardown_handoff
    seal_handoff "$2"
    log_to "$S" teardown_handoff destroy "$DUE"
    log_evidence "$S" destroy "{\"destroyed\":\"$1\"}" "$EVT"
    log_to "$S" destroy record "$EVT"
}
destroy_run destroyed alpha
body "$(rec | jq -c --argjson h "$(holding beta)" '.holdings = [$h]')"
eq "destroy destroyed: no row for the sealed topic confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')"
eq "destroy destroyed: the topic's row still there waits" waiting "$(confirm)"
# live, kept and retry leave the unit in place: its row stays, and that confirms.
for o in live kept retry; do
    destroy_run "$o" alpha
    body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')"
    eq "destroy $o: the unit left in place, its row kept, confirms" confirmed "$(confirm)"
done
destroy_run handed_over alpha
body "$(rec)"
eq "destroy handed_over: no longer an outcome, a conflict" conflict "$(confirm)"
# The directive writes the record before it submits the evidence
# (shirabe#1148), so a write made after the step became due, though before
# the evidence, confirms.
destroy_run destroyed alpha
body "$(rec | jq -c --argjson h "$(holding beta)" '.holdings = [$h]')" "$MID"
eq "destroy destroyed: a record written after the step became due, before the evidence, confirms" confirmed "$(confirm)"
# A destroyed is this run's write, so it keeps the time ordering.
destroy_run destroyed alpha
body "$(rec | jq -c --argjson h "$(holding beta)" '.holdings = [$h]')" "$BEFORE"
eq "destroy destroyed: a record written before the evidence waits" waiting "$(confirm)"
destroy_run destroyed alpha
printf 'topic beta\ninstance /x\n' > "$KOTO_STORE/context/$S/teardown_handoff"
body "$(rec)"
eq "destroy: a handoff edited after sealing is a conflict" conflict "$(confirm)"
# A destroyed now passes through teardown_confirm before record; that entry
# is read as destroy's.
confirm_run() { # confirm_run <sealed topic>
    session
    log_evidence "$S" wait '{"event":"retire","unit":"alpha"}' 2026-09-26T09:50:00.000Z
    log_to "$S" wait teardown
    log_to "$S" teardown teardown_handoff
    seal_handoff "$1"
    log_to "$S" teardown_handoff destroy
    log_evidence "$S" destroy '{"destroyed":"destroyed"}' "$EVT"
    log_to "$S" destroy teardown_confirm "$EVT"
    log_to "$S" teardown_confirm record "$EVT"
}
confirm_run alpha
body "$(rec | jq -c --argjson h "$(holding beta)" '.holdings = [$h]')"
eq "teardown_confirm: no row for the sealed topic confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')"
eq "teardown_confirm: the topic's row still there waits" waiting "$(confirm)"
# A teardown that ended in a defect entry confirms at once, from either state.
session
log_to "$S" teardown_handoff teardown_defect
log_to "$S" teardown_defect record
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')"
eq "teardown_defect: the defect entry is its own record, confirmed" confirmed "$(confirm)"

echo "== decision_apply =="
REV='{"date":"2026-09-26T10:00Z","reversed":"merge on green","now":"hold","reason":"freeze","from":"the human"}'
session
log_to "$S" pick_facts wait "$EVT"; log_to "$S" wait decision_apply "$EVT"
log_evidence "$S" decision_apply '{"applied":"reversal"}' "$EVT"
log_to "$S" decision_apply record "$EVT"
body "$(rec | jq -c --argjson r "$REV" '.reversals = [$r]')"
eq "decision_apply reversal: a row dated at the event confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson r "$REV" '.reversals = [$r | .date = "2026-09-26T09:59Z"]')"
eq "decision_apply reversal: only an earlier row waits" waiting "$(confirm)"
session
log_to "$S" pick_facts wait "$EVT"; log_to "$S" wait decision_apply "$EVT"
log_evidence "$S" decision_apply '{"applied":"deferral"}' "$EVT"
log_to "$S" decision_apply record "$EVT"
DEF='{"deferral":"flaky","reason":"later","raised":"2026-09-26T10:01Z","disposition":""}'
body "$(rec | jq -c --argjson d "$DEF" '.deferrals = [$d]')"
eq "decision_apply deferral: a row raised after the event confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson d "$DEF" '.deferrals = [$d | .raised = "2026-09-25T10:01Z"]')"
eq "decision_apply deferral: only an older deferral waits" waiting "$(confirm)"

echo "== finding_open =="
MDEF='{"deferral":"misbehavior: security","reason":"queued for a person","raised":"2026-09-26T10:01Z","disposition":""}'
session
log_to "$S" wait finding_facts "$EVT"; log_to "$S" finding_facts finding_open "$EVT"
log_evidence "$S" finding_open '{"opened":"queued"}' "$EVT"
log_to "$S" finding_open record "$EVT"
body "$(rec | jq -c --argjson d "$MDEF" '.deferrals = [$d]')"
eq "finding_open queued: a misbehavior: row raised at or after the event confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson d "$MDEF" '.deferrals = [$d | .raised = "2026-09-25T10:01Z"]')"
eq "finding_open queued: only an older misbehavior: row waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson d "$DEF" '.deferrals = [$d]')"
eq "finding_open queued: a deferral that isn't a misbehavior: row waits" waiting "$(confirm)"
session
log_to "$S" wait finding_facts "$EVT"; log_to "$S" finding_facts finding_open "$EVT"
log_evidence "$S" finding_open '{"opened":"filed","finding":"3"}' "$EVT"
log_to "$S" finding_open record "$EVT"
body "$(rec | jq -c --argjson d "$MDEF" '.deferrals = [$d]')"
eq "finding_open: evidence that isn't queued, at record, is a conflict" conflict "$(confirm)"

echo "== roadmap_status =="
RSROW='{"action":"roadmap-status","target":"Feature 2 [#8](https://github.com/acme/widgets/pull/8)","verified_head":"","attempted":"2026-09-26T09:58Z","how_to_confirm":"the roadmap on main reads Feature 2 Done"}'
session
log_to "$S" pick_facts wait "$EVT"; log_to "$S" wait roadmap_status "$EVT"
log_evidence "$S" roadmap_status '{"status":"opened","unit":"Feature 2"}' "$EVT"
log_to "$S" roadmap_status record "$EVT"
body "$(rec | jq -c --argjson r "$RSROW" '.side_effects = [$r]')"
eq "roadmap_status: the feature's roadmap-status row confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson r "$RSROW" '.side_effects = [$r | .target = "Feature 3 [#8](https://github.com/acme/widgets/pull/8)"]')"
eq "roadmap_status: another feature's row waits" waiting "$(confirm)"
body "$(rec)"
eq "roadmap_status: no row waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson r "$RSROW" '.side_effects = [$r]')" "$BEFORE"
eq "roadmap_status: a row from before the step became due waits" waiting "$(confirm)"
session
log_to "$S" pick_facts wait "$EVT"; log_to "$S" wait roadmap_status "$EVT"
log_evidence "$S" roadmap_status '{"status":"opened"}' "$EVT"
log_to "$S" roadmap_status record "$EVT"
body "$(rec | jq -c --argjson r "$RSROW" '.side_effects = [$r]')"
eq "roadmap_status: evidence naming no unit is a conflict" conflict "$(confirm)"

echo "== milestone_verdict =="
# landed on a milestone roadmap: roadmap_status (verdict_owed), then the
# verdict's roadmap edit at milestone_verdict (docs/designs/DESIGN-milestone-verdicts.md).
MVROW='{"action":"milestone-done","target":"MV1 [#8](https://github.com/acme/widgets/pull/8)","verified_head":"","attempted":"2026-09-26T09:58Z","how_to_confirm":"the roadmap on main reads MV1 Done"}'
mv_session() { # mv_session <evidence>
    session
    log_to "$S" pick_facts wait "$EVT"; log_to "$S" wait roadmap_status "$EVT"
    log_evidence "$S" roadmap_status '{"status":"verdict_owed","unit":"MV1"}' "$EVT"
    log_to "$S" roadmap_status milestone_verdict "$EVT"
    log_evidence "$S" milestone_verdict "$1" "$EVT"
    log_to "$S" milestone_verdict record "$EVT"
}
mv_session '{"verdict":"recorded","unit":"MV1"}'
body "$(rec | jq -c --argjson r "$MVROW" '.side_effects = [$r]')"
eq "milestone_verdict: the milestone's milestone-done row confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson r "$MVROW" '.side_effects = [$r | .action = "milestone-verdict" | .how_to_confirm = "the roadmap on main carries x in Progress"]')"
eq "milestone_verdict: a milestone-verdict row confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson r "$MVROW" '.side_effects = [$r | .action = "roadmap-status"]')"
eq "milestone_verdict: a feature's roadmap-status row waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson r "$MVROW" '.side_effects = [$r | .target = "MV2 [#8](https://github.com/acme/widgets/pull/8)"]')"
eq "milestone_verdict: another milestone's row waits" waiting "$(confirm)"
body "$(rec)"
eq "milestone_verdict: no row waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson r "$MVROW" '.side_effects = [$r]')" "$BEFORE"
eq "milestone_verdict: a row from before the step became due waits" waiting "$(confirm)"
mv_session '{"verdict":"recorded"}'
body "$(rec | jq -c --argjson r "$MVROW" '.side_effects = [$r]')"
eq "milestone_verdict: evidence naming no unit is a conflict" conflict "$(confirm)"

echo "== milestone_reopen =="
# failure on a milestone roadmap: the reopen's roadmap edit at milestone_reopen.
MRROW='{"action":"milestone-reopen","target":"MV1 [#9](https://github.com/acme/widgets/pull/9)","verified_head":"","attempted":"2026-09-26T09:58Z","how_to_confirm":"the roadmap on main reads MV1 In progress"}'
mr_session() { # mr_session <evidence>
    session
    log_to "$S" pick_facts wait "$EVT"; log_to "$S" wait milestone_reopen "$EVT"
    log_evidence "$S" milestone_reopen "$1" "$EVT"
    log_to "$S" milestone_reopen record "$EVT"
}
mr_session '{"status":"opened","unit":"MV1"}'
body "$(rec | jq -c --argjson r "$MRROW" '.side_effects = [$r]')"
eq "milestone_reopen: the milestone's milestone-reopen row confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson r "$MRROW" '.side_effects = [$r | .action = "milestone-done" | .how_to_confirm = "the roadmap on main reads MV1 Done"]')"
eq "milestone_reopen: a verdict's milestone-done row waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson r "$MRROW" '.side_effects = [$r | .target = "MV2 [#9](https://github.com/acme/widgets/pull/9)"]')"
eq "milestone_reopen: another milestone's row waits" waiting "$(confirm)"
body "$(rec)"
eq "milestone_reopen: no row waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson r "$MRROW" '.side_effects = [$r]')" "$BEFORE"
eq "milestone_reopen: a row from before the step became due waits" waiting "$(confirm)"
mr_session '{"status":"opened"}'
body "$(rec | jq -c --argjson r "$MRROW" '.side_effects = [$r]')"
eq "milestone_reopen: evidence naming no unit is a conflict" conflict "$(confirm)"

echo "== the natural order: written before the evidence that leaves the step =="
# decision_apply: the coordinator reached the hub at 09:50, the human's
# reversal arrived, it was recorded at 09:55:30, and only then was the
# decision ticked (09:56) and `change` submitted (10:00).
session
log_to "$S" pick_facts wait 2026-09-26T09:50:00.000Z
log_evidence "$S" wait '{"event":"decision"}' 2026-09-26T09:56:00.000Z
log_to "$S" wait decision_apply 2026-09-26T09:56:00.000Z
log_evidence "$S" decision_apply '{"change":"reversal"}' "$EVT"
log_to "$S" decision_apply record "$EVT"
body "$(rec | jq -c --argjson r "$REV" '.reversals = [$r | .date = "2026-09-26T09:55Z"]')" 2026-09-26T09:55:30Z
eq "decision_apply: a reversal recorded before the tick, since the hub, confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson r "$REV" '.reversals = [$r | .date = "2026-09-26T09:55Z"]')" 2026-09-26T09:49:00Z
eq "decision_apply: a body written before the run reached the hub waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson r "$REV" '.reversals = [$r | .date = "2026-09-26T09:40Z"]')" 2026-09-26T09:55:30Z
eq "decision_apply: only a reversal dated before the hub waits" waiting "$(confirm)"
session
log_to "$S" pick_facts wait 2026-09-26T09:50:00.000Z
log_to "$S" wait decision_apply 2026-09-26T09:56:00.000Z
log_evidence "$S" decision_apply '{"change":"deferral"}' "$EVT"
log_to "$S" decision_apply record "$EVT"
body "$(rec | jq -c --argjson d "$DEF" '.deferrals = [$d | .raised = "2026-09-26T09:55Z"]')" 2026-09-26T09:55:30Z
eq "decision_apply: a deferral recorded before the tick, since the hub, confirms" confirmed "$(confirm)"
# surface(merge_table): the Verified head was written and confirmed at
# verified_confirm (09:52), before land and surface; nothing is left to write.
session
log_to "$S" pick_facts wait 2026-09-26T09:50:00.000Z
log_evidence "$S" wait '{"event":"report","unit":"alpha"}' 2026-09-26T09:50:10.000Z
log_to "$S" wait take_report 2026-09-26T09:50:10.000Z; log_to "$S" take_report report_facts; log_to "$S" report_facts classify_report
log_to "$S" classify_report verify; log_to "$S" verify verify_board; log_to "$S" verify_board verified_confirm
log_to "$S" verified_confirm land; log_to "$S" land surface
log_evidence "$S" surface '{"surfaced":"merge_table"}' "$EVT"
log_to "$S" surface record "$EVT"
body "$(rec | jq -c --argjson h "$(holding alpha "{\"verified_head\":\"$SHA_HEAD\"}")" '.holdings = [$h]')" 2026-09-26T09:52:00Z
eq "surface: the Verified head written at verified_confirm confirms with no rewrite" confirmed "$(confirm)"
body "$(rec | jq -c --argjson h "$(holding alpha "{\"verified_head\":\"$SHA_HEAD\"}")" '.holdings = [$h]')" 2026-09-26T09:45:00Z
eq "surface: a body written before the run reached the hub waits" waiting "$(confirm)"
bash "$C" --session "$S" > /dev/null 2>&1
eq "and the detail names the hub arrival as the point" "2026-09-26T09:50:00.000Z" "$(jq -r .event_time "$KOTO_STORE/context/$S/coord/record_confirm.json" 2>/dev/null)"

# posture_ask asked again mid-run: dispatch_check found the record changed, the
# run went back through record_find (09:05) to posture_ask (09:06) after it had
# been at the hub (09:00). A posture answer from before this ask doesn't count.
PREV_OLD='{"date":"2026-09-26T09:03Z","reversed":"posture unread","now":"coordinator holds merge","reason":"asked once","from":"the human"}'
session
log_to "$S" pick_facts wait 2026-09-26T09:00:00.000Z
log_to "$S" dispatch_check record_find 2026-09-26T09:05:00.000Z
log_to "$S" record_find reconcile_pass 2026-09-26T09:05:10.000Z; log_to "$S" reconcile_pass reconcile 2026-09-26T09:05:20.000Z
log_to "$S" reconcile posture_ask 2026-09-26T09:06:00.000Z
log_evidence "$S" posture_ask '{"merge":"permitted","close":"reserved","teardown":"reserved"}' "$EVT"
log_to "$S" posture_ask record "$EVT"
body "$(rec | jq -c --argjson r "$PREV_OLD" '.reversals = [$r]')" 2026-09-26T09:07:00Z
eq "posture_ask mid-run: an answer dated before this ask's record_find waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson r "$PREV_OLD" '.reversals = [$r | .date = "2026-09-26T09:08Z"]')" 2026-09-26T09:08:30Z
eq "posture_ask mid-run: the answer to this ask confirms" confirmed "$(confirm)"

echo "== posture_ask =="
session
log_to "$S" reconcile posture_ask "$EVT"
log_evidence "$S" posture_ask '{"merge":"permitted","close":"reserved","teardown":"reserved"}' "$EVT"
log_to "$S" posture_ask record "$EVT"
PREV='{"date":"2026-09-26T10:02Z","reversed":"posture unread","now":"coordinator holds merge","reason":"asked once","from":"the human"}'
body "$(rec | jq -c --argjson r "$PREV" '.reversals = [$r]')"
eq "posture_ask: the human's posture answer confirms" confirmed "$(confirm)"
body "$(rec | jq -c --argjson r "$PREV" '.reversals = [$r | .from = "the coordinator"]')"
eq "posture_ask: a row not from the human waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson r "$PREV" '.reversals = [$r | .reversed = "merge order" | .now = "hold"]')"
eq "posture_ask: a row not about the posture waits" waiting "$(confirm)"

echo "== --verified =="
session
log_evidence "$S" wait '{"event":"done","unit":"alpha"}' 2026-09-26T09:50:00.000Z
log_to "$S" wait verify
log_to "$S" verify verify_board
log_capture "$S" VERIFIED "$(bash "$CL" seal --session "$S" --state verify_board --token "verified 12 $SHA_HEAD")" "$EVT"
log_to "$S" verify_board verified_confirm "$EVT"
body "$(rec | jq -c --argjson h "$(holding alpha "{\"verified_head\":\"$SHA_HEAD\"}")" '.holdings = [$h]')"
eq "--verified: the row's Verified head equal to the capture confirms" confirmed "$(confirm --verified)"
grep -q "pr view 12 --repo acme/widgets --json headRefOid" "$GH_DB.calls" && ok "--verified re-reads the live head" || bad "--verified re-reads the live head" "$(calls)"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h]')"
eq "--verified: no head written yet waits" waiting "$(confirm --verified)"
body "$(rec | jq -c --argjson h "$(holding alpha "{\"verified_head\":\"$SHA_OTHER\"}")" '.holdings = [$h]')"
eq "--verified: another head in the row waits" waiting "$(confirm --verified)"
body "$(rec | jq -c --argjson h "$(holding alpha "{\"verified_head\":\"$SHA_HEAD\"}")" '.holdings = [$h]')"
db '.prs[0].headRefOid = $o' --arg o "$SHA_OTHER"
eq "--verified: a moved live head is moved" moved "$(confirm --verified)"
db '.fail = [{match: "headRefOid", rc: 1}]'
confirm --verified >/dev/null; eq "--verified: a failed head read exits 2" 2 $?
# Two units hold #12: gamma's gadgets#12 (head SHA_OTHER) is listed first.
body "$(rec | jq -c --argjson a "$(holding alpha "{\"verified_head\":\"$SHA_HEAD\"}")" --argjson g "$(holding gamma "$GADGETS12")" '.holdings = [$g, $a]')"
eq "--verified: the unit's widgets#12 row confirms beside gadgets#12" confirmed "$(confirm --verified)"
grep -q "pr view 12 --repo acme/widgets --json headRefOid" "$GH_DB.calls" && ok "--verified reads the head from the unit's repository" || bad "--verified reads the head from the unit's repository" "$(calls)"
grep -q "pr view 12 --repo acme/gadgets" "$GH_DB.calls" && bad "--verified never reads the other unit's #12" "$(calls)" || ok "--verified never reads the other unit's #12"
body "$(rec | jq -c --argjson g "$(holding gamma "$GADGETS12" | jq -c --arg h "$SHA_HEAD" '.verified_head = $h')" '.holdings = [$g]')"
eq "--verified: only another unit's #12 row waits" waiting "$(confirm --verified)"
body "$(rec | jq -c --argjson a "$(holding alpha '{"pull_request":"[#13](https://github.com/acme/widgets/pull/13)"}')" '.holdings = [$a]')"
eq "--verified: the unit's row linking another pull request is a conflict" conflict "$(confirm --verified)"
body "$(rec | jq -c --argjson h "$(holding alpha "{\"verified_head\":\"$SHA_HEAD\"}")" '.holdings = [$h]')"
log_ev "$S" directed_transition '{"from":"verify","to":"verified_confirm"}'
eq "--verified: a directed transition in the run is directed" directed "$(confirm --verified)"

echo "== --verified after a director's lift =="
# A manager's director_hold `reverify` edge: gamma's newer report came first,
# then the director's lift for alpha arrived as a director-hold event naming
# alpha's holding. The unit is alpha's, from that arrival (lib_unit), not
# gamma's from the report before it.
session
log_evidence "$S" wait '{"event":"report","unit":"gamma"}' 2026-09-26T09:40:00.000Z
log_to "$S" wait report_facts; log_to "$S" report_facts wait
log_evidence "$S" wait '{"event":"director-hold","unit":"alpha","message":"Alignment lift: x","from":"dir"}' 2026-09-26T09:50:00.000Z
log_to "$S" wait director_hold
log_to "$S" director_hold verify
log_to "$S" verify verify_board
log_capture "$S" VERIFIED "$(bash "$CL" seal --session "$S" --state verify_board --token "verified 12 $SHA_HEAD")" "$EVT"
log_to "$S" verify_board verified_confirm "$EVT"
reset_calls
body "$(rec | jq -c --argjson a "$(holding alpha "{\"verified_head\":\"$SHA_HEAD\"}")" --argjson g "$(holding gamma "$GADGETS12")" '.holdings = [$g, $a]')"
eq "--verified after a lift: the lifted unit's row confirms, not the newer report's" confirmed "$(confirm --verified)"
grep -q "pr view 12 --repo acme/widgets --json headRefOid" "$GH_DB.calls" && ok "  ... its head read from alpha's repository" || bad "  ... its head read from alpha's repository" "$(calls)"
body "$(rec | jq -c --argjson a "$(holding alpha)" --argjson g "$(holding gamma "$(printf '%s' "$GADGETS12" | jq -c --arg h "$SHA_HEAD" '.verified_head = $h')")" '.holdings = [$g, $a]')"
eq "  ... and waits while alpha's row has no head, whatever gamma's holds" waiting "$(confirm --verified)"

echo "== the leg path =="
# A report arriving on a koto request leg: the hub's wait evidence names no
# unit, so the unit is the holding whose Return path is the captured leg, as
# report-facts.sh finds it. alpha's earlier message report, and its own #12 in
# acme/gadgets, must not stand in for it.
leg_arrival() { # leg_arrival <request-id> <leg>
    log_evidence "$S" wait '{"event":"report","unit":"alpha"}' 2026-09-26T09:40:00.000Z
    log_to "$S" wait report_facts; log_to "$S" report_facts wait
    log_evidence "$S" wait '{"event":"leg"}' 2026-09-26T09:50:00.000Z
    log_to "$S" wait leg_pick
    log_capture "$S" WAIT_REQ "$1"
    log_to "$S" leg_pick wait_leg
    log_capture "$S" WAIT_LEG "$2"
    log_to "$S" wait_leg take_report
    log_to "$S" take_report report_facts
}
THETA_X=$(jq -nc --arg s "$SHA_HEAD" '{return_path: "leg req-1:execute", verified_head: $s}')
session
leg_arrival req-1 execute
log_to "$S" report_facts verify
log_to "$S" verify verify_board
log_capture "$S" VERIFIED "$(bash "$CL" seal --session "$S" --state verify_board --token "verified 12 $SHA_HEAD")" "$EVT"
log_to "$S" verify_board verified_confirm "$EVT"
reset_calls
body "$(rec | jq -c --argjson a "$(holding alpha "$GADGETS12")" --argjson t "$(holding theta "$THETA_X")" '.holdings = [$a, $t]')"
eq "leg --verified: the leg's holding confirms, not the last message's unit" confirmed "$(confirm --verified)"
grep -q "pr view 12 --repo acme/widgets --json headRefOid" "$GH_DB.calls" && ok "leg --verified: the head is read from the leg holding's repository" || bad "leg --verified: the head is read from the leg holding's repository" "$(calls)"
body "$(rec | jq -c --argjson a "$(holding alpha "$GADGETS12")" '.holdings = [$a]')"
eq "leg --verified: a leg no holding carries waits, as a unit with no row does" waiting "$(confirm --verified)"
TWO_X='{"return_path":"leg req-1:execute"}'
body "$(rec | jq -c --argjson a "$(holding alpha "$TWO_X")" --argjson t "$(holding theta "$THETA_X")" '.holdings = [$a, $t]')"
eq "leg --verified: a leg two holdings carry is a conflict" conflict "$(confirm --verified)"
session
leg_arrival req-1 execute
sealed_capture merge_confirm MERGE_CONFIRM "merged 12 $SHA_HEAD"
log_to "$S" merge_confirm record "$EVT"
body "$(rec | jq -c --argjson a "$(holding alpha "$GADGETS12")" --argjson t "$(holding theta "$(printf '%s' "$THETA_X" | jq -c '.pull_request = ""')")" '.holdings = [$a, $t]')"
eq "leg merge_confirm: the leg's unit with its cell cleared confirms though alpha links gadgets#12" confirmed "$(confirm)"
body "$(rec | jq -c --argjson a "$(holding alpha "$GADGETS12")" '.holdings = [$a]')"
eq "leg merge_confirm: the leg's unit gone waits" waiting "$(confirm)"
body "$(rec | jq -c --argjson a "$(holding alpha "$GADGETS12")" --argjson t "$(holding theta "$THETA_X")" '.holdings = [$a, $t]')"
eq "leg merge_confirm: the leg's holding still linking #12 waits" waiting "$(confirm)"

echo "== conflicts and refusals =="
session
checked alpha
log_evidence "$S" dispatch '{"outcome":"sent","topic":"alpha"}' "$EVT"
log_to "$S" dispatch record "$EVT"
body "$(rec)"; printf '"gone"' | koto context add "$S" record/holdings
eq "a record that isn't canonical is a conflict" conflict "$(confirm)"
rm -rf "$KOTO_STORE/context/$S/record"
confirm >/dev/null; eq "a session whose record is gone is a failed read (2), not a conflict" 2 $?
body "$(rec)"
KOTO_NO_LIST_PREFIX=1 bash "$C" --session "$S" --no-seal >/dev/null 2>&1; eq "a failed record read exits 2" 2 $?
log_ev "$S" directed_transition '{"from":"record","to":"pick_facts"}'
body "$(rec)"
eq "a directed transition in the run is directed" directed "$(confirm)"
session
log_to "$S" reconcile record "$EVT"
body "$(rec)"
eq "an entry from a state with nothing to confirm is a conflict" conflict "$(confirm)"

echo "== sealing =="
session
checked alpha
log_evidence "$S" dispatch '{"outcome":"sent","topic":"alpha"}' "$EVT"
log_to "$S" dispatch record "$EVT"
body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h] | .work = [{item: $h.unit, kind: "holding", who: $h.worker, next: "x", updated: "2026-09-26T09:59Z"}]')"
OUT=$(bash "$C" --session "$S" 2>"$T/err")
seen "$OUT" > /dev/null
case "$OUT" in "confirmed sealed:"*) ok "the verdict is sealed to the record visit" ;; *) bad "the verdict is sealed to the record visit" "$OUT $(cat "$T/err")" ;; esac
bash "$CL" check --session "$S" --state record --sealed "$OUT" && ok "the seal checks" || bad "the seal checks"
eq "the detail names the source" dispatch "$(jq -r .source "$KOTO_STORE/context/$S/coord/record_confirm.json")"
bash "$C" --no-seal >/dev/null 2>&1; eq "no session is a usage error" 64 $?

echo "== record and --verified: the koto calls don't grow with the entries (shirabe#1315) =="
# The confirm gets the sections its checks read, each directly, and never
# lists record/, which names every entry: the same confirm on a record with 3
# entries and with 300 makes the same koto calls, and reads no entry.
# filler <session> <count>: plain entries numbered from 1.
filler() {
    local d="$KOTO_STORE/context/$1/record/entries" i
    mkdir -p "$d"
    for ((i = 1; i <= $2; i++)); do
        printf '{"n":%d,"stamp":"2026-09-26T08:00:00Z","kind":"entry","text":"note %d"}' "$i" "$i" > "$d/$(printf '%06d' "$i")"
    done
}
# The first dispatch and --verified runs above, each confirmed.
dispatch_run() {
    session
    checked alpha
    log_evidence "$S" dispatch '{"outcome":"sent","topic":"alpha"}' "$EVT"
    log_to "$S" dispatch record "$EVT"
    body "$(rec | jq -c --argjson h "$(holding alpha)" '.holdings = [$h] | .work = [{item: $h.unit, kind: "holding", who: $h.worker, next: "x", updated: "2026-09-26T09:59Z"}]')"
}
verified_run() {
    session
    log_evidence "$S" wait '{"event":"done","unit":"alpha"}' 2026-09-26T09:50:00.000Z
    log_to "$S" wait verify
    log_to "$S" verify verify_board
    log_capture "$S" VERIFIED "$(bash "$CL" seal --session "$S" --state verify_board --token "verified 12 $SHA_HEAD")" "$EVT"
    log_to "$S" verify_board verified_confirm "$EVT"
    body "$(rec | jq -c --argjson h "$(holding alpha "{\"verified_head\":\"$SHA_HEAD\"}")" '.holdings = [$h]')"
}
# koto_calls <run> <entries> [flag]: the confirm's verdict and its koto calls
# for that run on a record with <entries> entries, the calls kept in
# $T/kc.calls.
koto_calls() {
    "$1"
    filler "$S" "$2"
    : > "$KOTO_STORE/calls"
    printf '%s %s' "$(confirm ${3:+"$3"})" "$(wc -l < "$KOTO_STORE/calls" | tr -d ' ')"
    cp "$KOTO_STORE/calls" "$T/kc.calls"
}
for run in "dispatch_run record" "verified_run verified_confirm --verified"; do
    set -- $run
    FEW=$(koto_calls "$1" 3 ${3:+"$3"})
    MANY=$(koto_calls "$1" 300 ${3:+"$3"})
    eq "$2: the same verdict and koto calls with 3 entries and with 300 (${FEW##* } calls)" "$FEW" "$MANY"
    eq "  ... confirmed" confirmed "${MANY% *}"
    eq "  ... reading no entry and never listing record/" "0 0" \
        "$(grep -c '^context get [^ ]* record/entries/' "$T/kc.calls") $(grep -c '^context list [^ ]* --prefix record/$' "$T/kc.calls")"
done

echo "== off_path_facts: the written outcome confirmed, or a conflict once a pull request changed =="
# A run at record after off_path_facts read feat-1 (the real
# off-path-facts.sh, on the db gh stand-in) and state-holding.sh --off-path
# wrote it. The confirm reads GitHub again: as the check read it, the verdict
# is off-path-closed; any change to a pull request the outcome rests on (a
# new one, a state, a draft flag, a merge commit, or whether that commit is on
# the default branch) is a conflict, which record routes to record_conflict.
OPWS="$T/opws"
mkdir -p "$OPWS/.niwa"
: > "$OPWS/.niwa/workspace.toml"
printf '#!/usr/bin/env bash\necho "[]"\n' > "$T/niwa-none"
chmod +x "$T/niwa-none"
OPMC=4444444444444444444444444444444444444444 OPMC2=5555555555555555555555555555555555555555
# op_pr <n> <state> [draft]: a same-repository pull request from feat/x into
# main; a merged one with its merge commit, time and merger.
op_pr() { db '.prs += [{repo: "acme/widgets", number: ($n | tonumber), state: $s, isDraft: ($d == "draft"), isCrossRepository: false,
    baseRefName: "main", headRefName: "feat/x", headRefOid: "3333333333333333333333333333333333333333", title: "t", body: "", author: "alice"}
    + (if $s == "MERGED" then {mergeCommit: $m, mergedAt: "2026-12-01T08:00:00Z", mergedBy: "alice"} else {} end)]' \
    --arg n "$1" --arg s "$2" --arg d "${3-}" --arg m "$OPMC"; }
# op_db [closed]: #12 merged onto main (each merge commit behind main), or closed.
op_db() {
    db_init
    if [ "${1-}" = closed ]; then op_pr 12 CLOSED; else op_pr 12 MERGED; fi
    db '.compare = {"acme/widgets": {($b + "..." + $c): "behind", ($b + "..." + $c2): "behind"}}' --arg b "$SHA_MAIN" --arg c "$OPMC" --arg c2 "$OPMC2"
}
OPN=0
# op_written [closed]: a fresh run whose off-path outcome for feat-1 is
# written, the log and record as the engine leaves them.
op_written() {
    [ -z "${S:-}" ] || log_end "$S"
    op_db "${1-}"
    OPN=$((OPN + 1))
    S=coordinate-roadmap-off-path-20261201T08$(printf '%02d' "$OPN")00Z
    seed_session "$S" "$(record_json roadmap off-path | jq -c --argjson h "$(holding feat-1 "${OP_HOLD-}")" '.holdings = [$h]')"
    found_session "$S" "$(roadmap_vars off-path)"
    log_to "$S" reconcile wait 2026-12-01T09:00:00.000Z
    log_evidence "$S" wait '{"event":"off-path","unit":"feat-1","report":"merged by hand"}' 2026-12-01T09:00:01.000Z
    log_to "$S" wait off_path_facts 2026-12-01T09:00:01.000Z
    log_capture "$S" OFF_PATH_FACTS "$(cd "$OPWS" && NIWA="$T/niwa-none" bash "$HERE/off-path-facts.sh" --session "$S" 2>"$T/opf.err")" 2026-12-01T09:00:02.000Z
    log_to "$S" off_path_facts record 2026-12-01T09:00:02.000Z
    printf 'feat-1' | koto context add "$S" teardown_topic
    [ "${OP_NOWRITE:-0}" = 1 ] && return 0
    bash "$HERE/state-holding.sh" --session "$S" --topic feat-1 --off-path > /dev/null 2>"$T/opw.err" \
        || echo "the off-path write failed: $(cat "$T/opw.err")" >&2
}
# op_edit <jq program> [args...]: the run's record changed by hand, written
# after the capture.
op_edit() {
    local p=$1; shift
    seed_session "$S" "$(session_state "$S" | jq -c "$@" "$p")" 2026-12-01T09:00:05Z
}
op_reason() { jq -r '"\(.verdict) \(.reason)"' "$KOTO_STORE/context/$S/coord/record_confirm.json"; }
op_written
eq "off_path_facts: landed, written, GitHub as the check read it: off-path-closed" off-path-closed "$(confirm)"
op_conflict() { # op_conflict <label> <db program> [args...]: GitHub changed after the write
    local l=$1; shift
    db "$@"
    eq "off_path_facts: $l: conflict" conflict "$(confirm)"
    bash "$C" --session "$S" > /dev/null 2>"$T/err"
    jq -r '"\(.verdict) \(.reason)"' "$KOTO_STORE/context/$S/coord/record_confirm.json" | grep -q '^conflict off_path_facts read feat-1 as landed' \
        && ok "  ... the sealed detail says what changed" || bad "  ... the sealed detail says what changed" "$(cat "$KOTO_STORE/context/$S/coord/record_confirm.json")"
    op_db
}
op_conflict "a new pull request from the branch" '.prs += [(.prs[0] | .number = 13 | .state = "OPEN" | del(.mergeCommit, .mergedAt, .mergedBy))]'
op_conflict "#12 now closed" '.prs[0].state = "CLOSED" | .prs[0] |= del(.mergeCommit, .mergedAt, .mergedBy)'
op_conflict "#12's draft flag" '.prs[0].isDraft = true'
op_conflict "#12's merge commit" '.prs[0].mergeCommit = $m' --arg m "$OPMC2"
op_conflict "#12's merge commit no longer on main" '.compare["acme/widgets"][$k] = "diverged"' --arg k "$SHA_MAIN...$OPMC"
eq "off_path_facts: GitHub back as it was: off-path-closed again" off-path-closed "$(confirm)"
op_written closed
eq "off_path_facts: ended, written: off-path-closed" off-path-closed "$(confirm)"
db '.prs[0].state = "OPEN"'
eq "off_path_facts: ended, its pull request reopened: conflict" conflict "$(confirm)"
# The row was already the merged pair, with a blank Pull request cell, when
# the check read it: the write adds only the entry and rewrites no record, so
# the record's Written stays before the capture and the entry orders it.
OP_HOLD='{"pull_request": "", "verified_head": "3333333333333333333333333333333333333333"}' op_written
eq "off_path_facts: landed, a blank Pull request cell already the merged pair, entry written: off-path-closed" off-path-closed "$(confirm)"
OP_HOLD=

# Nothing written yet, and the record changed by hand since the check read it
# while GitHub didn't: state-holding.sh --off-path refuses to write, so record
# would wait with nothing that can end the wait. A row that is neither the
# cells the check read nor the pair the write puts there, or a merge row the
# write would drop that changed, is a conflict, which goes to record_conflict.
OP_NOWRITE=1 op_written
eq "off_path_facts: landed, nothing written and nothing changed: waiting" waiting "$(confirm)"
op_edit '.holdings[0].verified_head = $h' --arg h "$SHA_OTHER"
eq "off_path_facts: landed, a changed row before the write: conflict" conflict "$(confirm)"
bash "$C" --session "$S" > /dev/null 2>"$T/err"
op_reason | grep -q "^conflict the Holdings row for feat-1 changed since off_path_facts read it" \
    && ok "  ... the sealed detail names the row" || bad "  ... the sealed detail names the row" "$(op_reason)"
OP_NOWRITE=1 op_written
op_edit '.holdings[0].pull_request = ""'
eq "off_path_facts: landed, a changed row (its cell cleared, its head not the merge's): conflict" conflict "$(confirm)"
OP_NOWRITE=1 op_written
op_edit '.side_effects += [{action: "merge", target: "acme/widgets#12", verified_head: $h, attempted: "2026-12-01T09:00Z",
    how_to_confirm: "gh pr view 12 --repo acme/widgets --json mergeCommit"}]' --arg h 3333333333333333333333333333333333333333
eq "off_path_facts: landed, a changed Side effects merge row before the write: conflict" conflict "$(confirm)"
bash "$C" --session "$S" > /dev/null 2>"$T/err"
op_reason | grep -q "^conflict the Side effects merge row for acme/widgets#12 changed since off_path_facts read it" \
    && ok "  ... the sealed detail names the merge row" || bad "  ... the sealed detail names the merge row" "$(op_reason)"
OP_NOWRITE=1 op_written closed
eq "off_path_facts: ended, nothing written and nothing changed: waiting" waiting "$(confirm)"
op_edit '.holdings[0].verified_head = $h' --arg h "$SHA_OTHER"
eq "off_path_facts: ended, a changed row before the entry: conflict" conflict "$(confirm)"
OP_NOWRITE=1 op_written
op_edit '.holdings = []'
eq "off_path_facts: landed, the row gone: conflict" conflict "$(confirm)"

echo "== the two checks that look for an entry read only those written since the step (shirabe#2976) =="
# One koto process per entry read, inside koto's 30-second action limit. The
# entries koto's log says were written before the step can't match, and aren't
# read, whatever their numbers and stamps; the rest are read oldest first, up
# to the first match. An entry the log says nothing about is read.
ent() { # ent <n> <entry-json> [logged-at]: that entry, and koto's log line for its write when given
    local k
    k=record/entries/$(printf '%06d' "$1")
    printf '%s' "$2" | koto context add "$S" "$k"
    [ -z "${3-}" ] || log_ev "$S" context_added "{\"key\":\"$k\"}" "$3"
}
note() { printf '{"n":%d,"stamp":"%s","kind":"entry","text":"a note"}' "$1" "$2"; }
# olds <count>: plain entries numbered from 1001, above the one looked for, as
# old stamps can be after an import, each logged and stamped before the step.
olds() {
    local i
    for ((i = 1001; i < 1001 + $1; i++)); do ent "$i" "$(note "$i" 2026-09-01T08:00:00Z)" 2026-09-01T08:00:00.000Z; done
}
# reads: the confirm's verdict (or its exit status, with no verdict) and the
# numbers of the entries it read.
reads() {
    local v
    : > "$KOTO_STORE/calls"
    v=$(confirm) || v="exit $?"
    printf '%s:%s' "$v" "$(sed -n 's|^context get [^ ]* record/entries/0*||p' "$KOTO_STORE/calls" | sed 's/^/ /' | tr -d '\n')"
}
# A koto that lists every key and fails to read an entry.
cat > "$T/koto-noget" <<'EOF'
#!/usr/bin/env bash
case "${1-} ${2-} ${4-}" in "context get record/entries/"*) printf '%s\n' "$*" >> "$KOTO_STORE/calls"; exit 1 ;; esac
exec koto "$@"
EOF
# A koto that fails to list the entries, and nothing else.
cat > "$T/koto-nolist" <<'EOF'
#!/usr/bin/env bash
case "${1-} ${2-} ${5-}" in "context list record/entries/") exit 1 ;; esac
exec koto "$@"
EOF
chmod +x "$T/koto-noget" "$T/koto-nolist"
# The scripts, with a coord-log.sh that fails keys-before and nothing else.
NOKB=$T/nokb
mkdir -p "$NOKB/skills/coordinate/scripts"
ln -s "$HERE/../../../scripts" "$HERE/../../../references" "$NOKB/"
ln -s "$HERE/../koto-templates" "$HERE/../references" "$NOKB/skills/coordinate/"
ln -s "$HERE"/* "$NOKB/skills/coordinate/scripts/"
rm "$NOKB/skills/coordinate/scripts/coord-log.sh"
printf '#!/usr/bin/env bash\n[ "$1" != keys-before ] || exit 2\nexec bash "%s" "$@"\n' "$HERE/coord-log.sh" > "$NOKB/skills/coordinate/scripts/coord-log.sh"
MV_ENT='{"n":1,"stamp":"2026-09-26T10:00:30Z","kind":"roadmap-status","text":"MV1 reads Done on main; confirmed"}'
OP_AT=2026-12-01T09:00:04.000Z MV_AT=2026-09-26T10:00:30.000Z
# Each run, ready but for its entry: ENT the entry that confirms it, AT when
# it was written, GOOD the verdict it then gives.
op_run() {
    op_written
    ENT=$(koto context get "$S" record/entries/000001); koto context remove "$S" record/entries/000001
    AT=$OP_AT GOOD=off-path-closed
}
mv_run() {
    mv_session '{"verdict":"recorded","unit":"MV1"}'
    body "$(rec)"
    ENT=$MV_ENT AT=$MV_AT GOOD=confirmed
}
for run in op_run mv_run; do
    for n in 3 300; do
        $run; ent 1 "$ENT" "$AT"; olds "$n"
        eq "$run: $n entries from before the step, numbered after the match: only the match is read" "$GOOD: 1" "$(reads)"
    done
    $run; olds 300
    eq "$run: no entry since the step: waiting, none of 300 read" "waiting:" "$(reads)"
    # A run that sat at record while other entries were written.
    $run; ent 1 "$ENT" "$AT"
    for i in 2 3 4 5; do ent "$i" "$(note "$i" 2026-12-02T09:00:00Z)" 2026-12-02T09:00:00.000Z; done
    eq "$run: the match, then newer entries: the read stops at the match" "$GOOD: 1" "$(reads)"
    # One old, stampless or malformed entry doesn't end the read before the match.
    $run
    ent 1 "$(note 1 2026-01-01T00:00:00Z)" 2026-12-01T10:00:00.000Z
    ent 2 '{"n":2,"kind":"off-path","text":"no stamp"}' 2026-12-01T10:00:00.000Z
    ent 3 '{"n":3,"stamp":7,"kind":"roadmap-status","text":["MV1 reads Done"]}' 2026-12-01T10:00:00.000Z
    ent 4 "$ENT" 2026-12-01T10:00:00.000Z
    eq "$run: an old, a stampless and a malformed entry don't hide the match after them" "$GOOD: 1 2 3 4" "$(reads)"
    $run; ent 1 "$ENT"; ent 2 "$(note 2 2026-01-01T00:00:00Z)"
    eq "$run: entries koto's log doesn't name are read" "$GOOD: 1" "$(reads)"
    # Refused as before: each is read and doesn't match.
    refused_entry() { # refused_entry <label> <jq edit of the entry>
        $run; ent 1 "$(printf '%s' "$ENT" | jq -c "$2")" "$AT"
        eq "$run: $1: waiting" "waiting: 1" "$(reads)"
    }
    refused_entry "an entry stamped before the step" '.stamp = "2026-09-01T09:59:59Z"'
    refused_entry "an entry with no stamp" 'del(.stamp)'
    refused_entry "an entry of another kind" '.kind = "entry"'
    refused_entry "an entry with no text" 'del(.text)'
    refused_entry "another unit's entry" '.text |= (gsub("feat-1"; "feat-2") | gsub("MV1"; "MV2"))'
    # An entry that may match and can't be read is a failed read, no verdict.
    $run; ent 1 'not json' "$AT"
    eq "$run: an entry since the step that isn't JSON: a failed read" "exit 2: 1" "$(reads)"
    $run; ent 1 'not json'
    eq "$run: an entry the log doesn't name that isn't JSON: a failed read" "exit 2: 1" "$(reads)"
    $run; ent 1 "$ENT" "$AT"
    eq "$run: an entry koto fails to read: a failed read" "exit 2: 1" "$(KOTO_BIN=$T/koto-noget reads)"
    $run; ent 1 "$ENT" "$AT"
    eq "$run: koto fails to list the entries: a failed read" "exit 2:" "$(KOTO_BIN=$T/koto-nolist reads)"
    $run; ent 1 '"a string"' "$AT"
    eq "$run: an entry since the step that isn't an object: a failed read" "exit 2: 1" "$(reads)"
    # An empty or null entry is no entry, as it was when every entry was read.
    $run; ent 1 '' "$AT"; ent 2 null "$AT"
    eq "$run: an empty and a null entry: waiting" "waiting: 1 2" "$(reads)"
    ent 3 "$ENT" "$AT"
    eq "$run:   ... and the match after them confirms" "$GOOD: 1 2 3" "$(reads)"
    # One that can't match no longer fails the step, as it did when every
    # entry was read: a broken entry from before the step, or after the match.
    $run; ent 1 'not json' 2026-09-01T08:00:00.000Z; ent 2 "$ENT" "$AT"
    eq "$run: a broken entry from before the step doesn't fail it" "$GOOD: 2" "$(reads)"
    $run; ent 1 "$ENT" "$AT"; ent 2 'not json' "$AT"
    eq "$run: a broken entry after the match doesn't fail it" "$GOOD: 1" "$(reads)"
    # A run that took another over holds that run's entries, logged as writes
    # of its own at the carry. An old one with the words this step looks for
    # confirms nothing: logged before the step it isn't read, and logged later
    # it's read and its stamp refuses it.
    OLD_ENT=$(printf '%s' "$ENT" | jq -c '.stamp = "2026-09-01T08:00:00Z"')
    $run; ent 1 "$OLD_ENT" 2026-09-02T08:00:00.000Z
    eq "$run: a matching entry carried in before the step: waiting, not read" "waiting:" "$(reads)"
    ent 2 "$ENT" "$AT"
    eq "$run:   ... and this step's own entry then confirms" "$GOOD: 2" "$(reads)"
    $run; ent 1 "$OLD_ENT" "$AT"
    eq "$run: a matching entry from before the step, logged since: read, and refused by its stamp" "waiting: 1" "$(reads)"
    # koto's log is the better witness of when an entry was written: one
    # logged before the step confirms nothing, though its stamp says later.
    $run; ent 1 "$ENT" 2026-09-02T08:00:00.000Z
    eq "$run: a matching entry logged before the step but stamped after it: waiting, not read" "waiting:" "$(reads)"
    # koto's log unreadable is never "no entry": the write times failing to
    # read is a failed read, and a broken log a conflict before that.
    $run; ent 1 "$ENT" "$AT"
    eq "$run: the entries' write times can't be read: a failed read, no entry read" "exit 2:" "$(C=$NOKB/skills/coordinate/scripts/state-confirm.sh reads)"
    printf '{"seq":\n' >> "$KOTO_STORE/sessions/$S/koto-$S.state.jsonl"
    eq "$run: a broken log: conflict, no entry read" "conflict:" "$(reads)"
done
# The milestone's directive writes the entry before it submits `recorded`, so
# both the log's time and the stamp are compared with the moment the step
# became due (step_start), not with that evidence's time.
mv_late() { # the step due at 10:00:00, its evidence submitted at 10:02:00
    session; body "$(rec)"
    log_to "$S" pick_facts wait "$EVT"; log_to "$S" wait roadmap_status "$EVT"
    log_evidence "$S" roadmap_status '{"status":"verdict_owed","unit":"MV1"}' "$EVT"
    log_to "$S" roadmap_status milestone_verdict "$EVT"
    [ -z "${1-}" ] || ent 1 "$(printf '%s' "$MV_ENT" | jq -c --arg s "${1:0:19}Z" '.stamp = $s')" "$1"
    log_evidence "$S" milestone_verdict '{"verdict":"recorded","unit":"MV1"}' 2026-09-26T10:02:00.000Z
    log_to "$S" milestone_verdict record 2026-09-26T10:02:00.000Z
}
mv_late 2026-09-26T10:00:30.000Z
eq "milestone_verdict: an entry written after the step became due, before its evidence, confirms" "confirmed: 1" "$(reads)"
mv_late "$EVT"
eq "milestone_verdict: one written in the second the step became due confirms" "confirmed: 1" "$(reads)"
mv_late 2026-09-26T09:59:59.000Z
eq "milestone_verdict: one written the second before the step became due waits, not read" "waiting:" "$(reads)"

tokens_ok state-confirm
done_tests state-confirm
