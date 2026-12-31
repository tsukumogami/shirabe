#!/usr/bin/env bash
# alignment_engine_test.sh -- the director's alignment gate and the manager's
# copy of a hold, through the shipped coordinate.md on real koto, from
# sessions coordinate-open.sh opens, against the testdata/gh stand-in
# (docs/designs/DESIGN-director-alignment-review.md, Phase 4). Shares the
# engine suites' setup (testdata/coordinate-engine-lib.sh).
#
# Proves, one line per case:
#   1. a director's land on a pull request with no call reports uncalled and
#      goes to align_call, never rebrief; the refusal is one entry over
#      repeated visits; a recorded fits call takes land on to the posture,
#      and an unreadable source goes back to wait with no call;
#   2. a diverges call places a hold and land reads held, with no refusal
#      written for it; a fits call on a new head lifts it, prints the lift
#      message, and --require passes at that head;
#   3. a manager's land reads as it did, with no call;
#   4. a manager takes its director's hold as a director-hold event, records
#      its copy at director_hold, goes to rebrief on rework and reads held at
#      land; the lift message comes back the same way, is applied at the
#      holding's verified head, and reverify runs verify with no fresh
#      report, to a land permit at the new head; with the holding at Phase
#      held (the progress view reads it held) and a newer report from
#      another worker planted before the lift, Phase is rewritten before
#      reverify, and the board read, the Verified head and the land check are
#      the lifted pull request's, the view no longer reading it held;
#   5. a worker pull request a manager sends up ready, at classify_report:
#      uncalled with an unreadable source goes up as an access need, the
#      next visit records the call in place with one refusal over the two,
#      and the reserved-step merge reaches the reviewer without land, the
#      progress table naming the called head (#1519) and refusing another;
#   6. the same visit with a diverges call (needs_fix to rebrief, no
#      surface), a fits call at the held head (--require names the hold, no
#      refusal), a fits call on a new head whose lift couldn't read the head
#      (--require lifts and passes), and an unreadable live head (an access
#      need, no rebrief or verify).
#   7. a milestone verdict pull request at milestone_verdict: --require
#      stops it until its call is recorded, the Side effects row carries
#      the called head, and a diverges call, a held head and a new head
#      each leave by the state's own edge;
#   8. a roadmap edit in its one roadmap_status visit: uncalled, one
#      refusal, the call recorded in place, handed to the reviewer on fits,
#      and on diverges opened but not handed, record going on to pick_facts;
#   9. a worker pull request whose roadmap's upstream file is missing: an
#      alignment-sources.sh file failure, a decision opened naming the path,
#      escalated, and the run on to pick_facts with no merge recommended;
#  10. a manager-authored pull request uncalled over three land visits: one
#      refusal entry, the call recorded, land reached again, a count of one;
#  11. a call's Sources: none, a roadmap clause, a settled owner decision a
#      fits call names and a diverges call's hold reason names, and a fits
#      with follow-ups call whose follow-ups read back; no review seat;
#  12. a manager's reports rendered with unit= and open= lines, each naming
#      the hold, which the read finds as the hold's report;
#  13. a director's four starts on one lineage (new, resume, takeover and
#      successor), each after the first reading --since the previous
#      Director start entry, with an unreviewed merge, a closed held pull
#      request and a releasable hold it lifts, the takeover and the
#      successor with a lineage gap, each writing its own entry;
#  14. a director without the merge grant: a fits call on a
#      manager-authored pull request goes to surface at the called head,
#      never to land_merge.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1

HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/testdata/coordinate-engine-lib.sh"

AC="$PS/alignment-call.sh"
PRREF=acme/widgets#12

# as_role <name> <role>: rewrite the seeded record's role row for the next
# open_run of <name>.
as_role() {
    local f="$T/seed-$1.json"
    jq -c --arg r "$2" '.run = [.run[] | if .key == "role" then .value = $r else . end]' "$f" > "$f.new" && mv "$f.new" "$f"
}

# role_land_run <name> <role> [reports-to]: land_run with the record's role
# set, to verified_confirm.
role_land_run() {
    db '.prs = [{repo: "acme/widgets", number: 12, title: "feat: the loader", body: $b, state: "OPEN", isDraft: false,
        isCrossRepository: false, baseRefName: "main", headRefName: "feat/x", headRefOid: $h, author: "alice",
        mergeStateStatus: "CLEAN"}]' --arg h "$H" --arg b "$(bt_body)"
    bt_board complete-board
    seed_roadmap "$1"
    seed_record "$1" "$(record_json roadmap "$1" | jq -c --argjson h "$(land_row)" '.holdings = [$h]')"
    as_role "$1" "$2"
    OPEN_ROLE=$2 open_run "$1" || return 1
    [ "$(at)" = reconcile ] || return 1
    # A director's address as reports-to, sourced as the handover gate's own
    # fix names it, since this start has no dispatch link. The seeded record
    # names the human, so the move is the director's (shirabe#2726).
    if [ -n "${3-}" ]; then
        write_as_agent state-stored-set.sh --run reports-to "$3" \
            --inferred "Report to coord-test: named by the director that dispatched this lane" --by coord-test \
            --intervention dispatcher --reason "the director took the lane" || return 1
    fi
    [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] || return 1
    [ "$(at --with-data '{"choice":"hold"}')" = wait ] || return 1
    [ "$(at --with-data "$(jq -nc --arg r "PR #12 is ready; CI is green.
$(bt_result "$(bt_round)")" '{event: "report", unit: "feat-1", report: $r}')")" = classify_report ] || return 1
    [ "$(at --with-data '{"classification":"done"}')" = verify ] || return 1
    [ "$(at --with-data '{"predicted":"recorded","prediction":"every job green"}')" = verified_confirm ]
}

# call_text <call> [sources] [action]: an alignment entry on $PRREF at
# $CALL_HEAD ($H when unset).
call_text() {
    printf 'Alignment: %s at %s -- %s\nRead: full\nSources: %s\nReason: %s\nEvidence: none\nFollow-ups: none\nAction: %s\n' \
        "$PRREF" "${CALL_HEAD:-$H}" "$1" "${2:-none}" "the loader follows the roadmap's order" "${3:-recommend}" > "$T/call.txt"
}
move_head() { db '(.prs[] | select(.repo == "acme/widgets" and .number == 12)).headRefOid = $h' --arg h "$1"; }
refusals() { # refusals: how many refusal entries the run's record holds
    (cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list) \
        | jq '[.[] | select((.text | split("\n")[0]) | startswith("Refused: no-alignment-call "))] | length'
}
land_cap() { bash "$PS/coord-log.sh" capture --session "$S" --name LAND; }
phase_view() { # phase_view: the progress view over pick facts read now, as pick_facts' action writes them
    (cd "$WD" && bash "$PS/pick-facts.sh" --session "$S" > /dev/null \
        && koto context get "$S" coord/pick.json > "$T/pv-facts.json" \
        && bash "$PS/progress-view.sh" --session "$S" --merge-order "" "$T/pv-facts.json") 2>&1
}

# ---- 1. a director's land with no call ---------------------------------------
echo "== 1. a director's land with no call goes to align_call =="
if role_land_run dirland director; then
    snap_save dir-verified
    record_verified
    eq "1: no call for the pinned head: land goes to align_call" align_call "$(at)"
    case "$(land_cap)" in
        "uncalled 12 $H "*) ok "1: LAND is the sealed uncalled" ;; *) bad "1: LAND is the sealed uncalled" "$(land_cap)" ;;
    esac
    eq "1: rebrief is never entered" 0 "$(entered rebrief)"
    write_as_agent alignment-call.sh --refuse --on "$PRREF" --head "$H"
    eq "1: the refusal is written" 0 $?
    write_as_agent alignment-call.sh --refuse --on "$PRREF" --head "$H"
    eq "1: a second refusal of the same head exits 0" 0 $?
    eq "1: one refusal entry over two visits" 1 "$(refusals)"
    snap_save dir-align-call
    call_text fits
    write_as_agent alignment-call.sh --on "$PRREF" --text-file "$T/call.txt"
    eq "1: the fits call is written" 0 $?
    eq "1: call recorded goes back to land, which permits, to goal_fit" goal_fit \
        "$(at --with-data '{"call":"recorded","rationale":"fits: no plan source"}')"
    case "$(land_cap)" in
        "permit 12 $H "*) ok "1: LAND is the sealed permit" ;; *) bad "1: LAND is the sealed permit" "$(land_cap)" ;;
    esac
    eq "1: still one refusal entry" 1 "$(refusals)"
else
    bad "1: reach verified_confirm as a director" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi
if snap_load dir-align-call; then
    eq "1: an unreadable source records no call and goes to wait" wait \
        "$(at --with-data '{"call":"unreadable","rationale":"roadmap docs/roadmaps/ROADMAP-x.md: repository unreadable"}')"
    eq "1: the record holds no alignment entry" 0 \
        "$( (cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list) | jq '[.[] | select(.kind == "alignment")] | length')"
else
    bad "1: load the align_call visit"
fi

# ---- 2. a diverges call holds ------------------------------------------------
echo "== 2. a diverges call places a hold, and land reads held =="
if snap_load dir-verified; then
    record_verified
    call_text diverges "roadmap docs/roadmaps/ROADMAP-dirland.md at $H Feature 1 clause 1" hold
    write_as_agent alignment-call.sh --on "$PRREF" --text-file "$T/call.txt"
    eq "2: the diverges call is written" 0 $?
    cp "$T/w.out" "$T/hold-message.txt"
    case "$(head -1 "$T/hold-message.txt")" in
        "Alignment hold: $PRREF at $H") ok "2: it prints the hold message" ;;
        *) bad "2: it prints the hold message" "$(cat "$T/hold-message.txt" "$T/w.err")" ;;
    esac
    eq "2: the hold is in the record" 1 "$(live_body | jq '[(.holds // [])[] | select(.hold | startswith("align-widgets-12-"))] | length')"
    eq "2: land reads held, to surface" surface "$(at)"
    case "$(land_cap)" in
        "held 12 $H "*) ok "2: LAND is the sealed held" ;; *) bad "2: LAND is the sealed held" "$(land_cap)" ;;
    esac
    eq "2: align_call is never entered" 0 "$(entered align_call)"
    eq "2: no refusal entry for a held head" 0 "$(refusals)"
    write_as_agent alignment-call.sh --require --on "$PRREF"
    eq "2: --require exits 4, stopped" 4 $?
    eq "2: --require names the hold" "stopped hold" "$(head -1 "$T/w.out" | cut -d' ' -f1-2)"
    eq "2: and writes no refusal" 0 "$(refusals)"
    # The worker pushes a new head; the director calls it fits, and the
    # guarded lift releases the hold and prints the lift message.
    move_head "$MOVED"
    CALL_HEAD=$MOVED call_text fits
    write_as_agent alignment-call.sh --on "$PRREF" --text-file "$T/call.txt"
    eq "2: a fits call on the new head is written" 0 $?
    cp "$T/w.out" "$T/lift-message.txt"
    eq "2: the guarded lift prints the lift message for the new head" "Alignment lift: $PRREF at $MOVED" "$(head -1 "$T/lift-message.txt")"
    eq "2: the hold is lifted in the director's record" 1 \
        "$(live_body | jq '[(.holds // [])[] | select((.hold | startswith("align-widgets-12-")) and .lifted != "")] | length')"
    write_as_agent alignment-call.sh --require --on "$PRREF"
    eq "2: --require now passes" 0 $?
    eq "2: and names the called head" "pass $MOVED" "$(head -1 "$T/w.out")"
    move_head "$H"
else
    bad "2: load the director's verified_confirm"
fi

# ---- 3. a manager's land is unchanged ----------------------------------------
echo "== 3. a manager's land reads as it did, with no call =="
if role_land_run mgrland manager; then
    record_verified
    eq "3: a manager with no call permits, to goal_fit" goal_fit "$(at)"
    eq "3: align_call is never entered" 0 "$(entered align_call)"
else
    bad "3: reach verified_confirm as a manager" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# ---- 4. a manager copies its director's hold ---------------------------------
echo "== 4. a manager takes its director's hold and lift at director_hold =="
if [ -s "$T/hold-message.txt" ] && role_land_run mgrhold manager "director at coord-test"; then
    record_verified
    eq "4: before the hold the manager's land permits" goal_fit "$(at)"
    snap_save mgr-goal-fit
    # Back to the hub as the manager would after handing the merge on.
    clear_seq=$(jq -nc --rawfile m "$T/hold-message.txt" '{event: "director-hold", message: $m, from: "coord-test", unit: "feat-1"}')
    eq "4: goal_fit with a gap goes back to rebrief" rebrief "$(at --with-data '{"fit":"gap","rationale":"held by the director"}')"
    eq "4: the re-brief sent goes back to wait" wait "$(at --with-data '{"sent":"sent"}')"
    eq "4: the hold message is a director-hold event, to director_hold" director_hold "$(at --with-data "$clear_seq")"
    SEQ=$(bash "$PS/coord-log.sh" evidence --session "$S" --state wait --where event=director-hold | jq -r .seq)
    write_as_agent alignment-call.sh --copy --add --message-file "$T/hold-message.txt" --event "$SEQ" --from coord-test
    eq "4: the copy is recorded" 0 $?
    eq "4: the manager's record holds the hold" 1 "$(live_body | jq '[(.holds // [])[] | select(.hold | startswith("align-widgets-12-"))] | length')"
    eq "4: rework goes to rebrief" rebrief "$(at --with-data '{"copied":"rework","rationale":"held: roadmap order"}')"
    eq "4: the re-brief goes back to wait" wait "$(at --with-data '{"sent":"sent"}')"
    snap_save mgr-held-wait
    eq "4: the worker reports ready again" classify_report "$(at --with-data "$(jq -nc --arg r "PR #12 is ready again.
$(bt_result "$(bt_round)")" '{event: "report", unit: "feat-1", report: $r}')")"
    eq "4: classified done, to verify" verify "$(at --with-data '{"classification":"done"}')"
    # The verified head is already in the record, so verify goes on to land.
    eq "4: with the copy standing the manager's land reads held, to surface" surface \
        "$(at --with-data '{"predicted":"recorded","prediction":"every job green"}')"
    case "$(land_cap)" in
        "held 12 $H "*) ok "4: LAND is the sealed held" ;; *) bad "4: LAND is the sealed held" "$(land_cap)" ;;
    esac
else
    bad "4: reach the manager's run with a director's hold message" "at $(now_at): $(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

if [ -s "$T/lift-message.txt" ] && snap_load mgr-held-wait; then
    # The worker pushed the head the director called fits; the holding's
    # verified head is that head, as verified_confirm writes it.
    move_head "$MOVED"
    bt_case complete-board | sed "s/$H/$MOVED/g" > "$T/case.json" && bt_materialize "$T/case.json" "$GH_BOARD_DIR"
    eq "4: the worker's checkpoint at the new head, with its round, is progress" wait \
        "$(at --with-data "$(jq -nc --arg r "Pushed the loader-first order.
$(bt_result "$(bt_round "$MOVED")")" '{event: "progress", unit: "feat-1", report: $r}')")"
    # The holding stands at Phase held, as the manager set it when its land
    # read held, so the progress view reads it held.
    LAND_PHASE=held land_row "$MOVED" > "$T/row.json"
    write_as_agent state-holding.sh --topic feat-1 --row-file "$T/row.json"
    eq "4: the holding reads Phase held" held "$(live_body | jq -r '.holdings[] | select(.worker == "feat-1") | .phase')"
    phase_view > "$T/view-held.txt"
    grep -F 'Feature 1' "$T/view-held.txt" | grep -qw held \
        && ok "4: the progress view reads the holding held" || bad "4: the progress view reads the holding held" "$(cat "$T/view-held.txt")"
    # A newer report from another worker, before the lift: report_facts'
    # capture is now feat-2's pull request, not the held one.
    db '.prs += [{repo: "acme/widgets", number: 13, title: "feat: second", body: "", state: "OPEN", isDraft: false,
        headRefOid: "1313131313131313131313131313131313131313", headRefName: "feat/y", isCrossRepository: false, mergeStateStatus: "CLEAN",
        url: "https://github.com/acme/widgets/pull/13"}]'
    holding feat-2 '{"branch": "feat/y", "pull_request": "[#13](https://github.com/acme/widgets/pull/13)"}' > "$T/row2.json"
    write_as_agent state-holding.sh --topic feat-2 --row-file "$T/row2.json"
    eq "4: another worker's newer report, to classify_report" classify_report \
        "$(at --with-data "$(jq -nc --arg r "PR #13 is ready.
$(bt_result "$(bt_round 1313131313131313131313131313131313131313)" issue_13 | sed 's,/pull/12,/pull/13,; s,#12,#13,')" '{event: "report", unit: "feat-2", report: $r}')")"
    REP=$(bash "$PS/coord-log.sh" capture --session "$S" --name REPORT)
    case " $REP " in
        *" 13 "*) ok "4: its report is the latest report_facts read" ;;
        *) bad "4: its report is the latest report_facts read" "$REP" ;;
    esac
    eq "4: re-briefed, to rebrief" rebrief "$(at --with-data '{"classification":"needs_fix"}')"
    eq "4: back to wait" wait "$(at --with-data '{"sent":"sent"}')"
    eq "4: the lift message is a director-hold event, to director_hold" director_hold \
        "$(at --with-data "$(jq -nc --rawfile m "$T/lift-message.txt" '{event: "director-hold", message: $m, from: "coord-test", unit: "feat-1"}')")"
    SEQ=$(bash "$PS/coord-log.sh" evidence --session "$S" --state wait --where event=director-hold | jq -r .seq)
    write_as_agent alignment-call.sh --copy --lift --message-file "$T/lift-message.txt" --event "$SEQ" --from coord-test
    eq "4: the lift is applied to the copy" 0 $?
    eq "4: the manager's copy reads lifted" 1 \
        "$(live_body | jq '[(.holds // [])[] | select((.hold | startswith("align-widgets-12-")) and .lifted != "")] | length')"
    # Before the reverify edge the manager rewrites Phase held to the Phase its
    # entry point gives: /shirabe:deliver, so executing.
    LAND_PHASE=executing land_row "$MOVED" > "$T/row.json"
    write_as_agent state-holding.sh --topic feat-1 --row-file "$T/row.json"
    eq "4: Phase held is rewritten to executing before reverify" executing \
        "$(live_body | jq -r '.holdings[] | select(.worker == "feat-1") | .phase')"
    W0=$(entered wait)
    eq "4: reverify runs verify with no fresh report" verify "$(at --with-data '{"copied":"reverify","rationale":"lifted: fits at the new head"}')"
    eq "4: wait is not entered between the lift and verify" "$W0" "$(entered wait)"
    eq "4: the manager's land check reports a posture token, to goal_fit" goal_fit \
        "$(at --with-data '{"predicted":"recorded","prediction":"every job green"}')"
    case "$(land_cap)" in
        "permit 12 $MOVED "*) ok "4: LAND is the sealed permit at the new head" ;;
        *) bad "4: LAND is the sealed permit at the new head" "$(land_cap) $(jq -sc '[.[] | select(.type == "transitioned" or .type == "directed_transition") | "\(.payload.from)>\(.payload.to)"] | .[-6:]' "$(logf)") $(bash "$PS/coord-log.sh" capture --session "$S" --name VERIFIED) $(jq -sc '[.[] | select((.type // "") | test("gate|action"))] | .[-3:] | map(.payload) ' "$(logf)" | cut -c1-1500)" ;;
    esac
    # Past the newer report from feat-2, every read is of the lifted pull request.
    case " $(bash "$PS/coord-log.sh" capture --session "$S" --name VERIFIED) " in
        *" 12 "*) ok "4: the board read is the lifted pull request, not the newer report's" ;;
        *) bad "4: the board read is the lifted pull request, not the newer report's" "$(bash "$PS/coord-log.sh" capture --session "$S" --name VERIFIED)" ;;
    esac
    eq "4: the Verified head is the lifted pull request's new head" "$MOVED" \
        "$(live_body | jq -r '.holdings[] | select(.worker == "feat-1") | .verified_head')"
    eq "4: feat-2's holding is untouched" "" "$(live_body | jq -r '.holdings[] | select(.worker == "feat-2") | .verified_head')"
    phase_view > "$T/view-lifted.txt"
    if grep -qF 'Feature 1' "$T/view-lifted.txt" && ! grep -F 'Feature 1' "$T/view-lifted.txt" | grep -qw held; then
        ok "4: the progress view no longer reads the holding held"
    else
        bad "4: the progress view no longer reads the holding held" "$(cat "$T/view-lifted.txt")"
    fi
    move_head "$H"
else
    bad "4: load the manager's held wait with a lift message"
fi

# ---- 5. a worker pull request a manager sends up ready -----------------------
echo "== 5. a director's worker pull request: --require at classify_report =="
# role_wait_run <name> <role>: a run with the land_row holding, at wait.
role_wait_run() {
    db '.prs = [{repo: "acme/widgets", number: 12, title: "feat: the loader", body: $b, state: "OPEN", isDraft: false,
        isCrossRepository: false, baseRefName: "main", headRefName: "feat/x", headRefOid: $h, author: "alice",
        mergeStateStatus: "CLEAN"}]' --arg h "$H" --arg b "$(bt_body)"
    seed_roadmap "$1"
    seed_record "$1" "$(record_json roadmap "$1" | jq -c --argjson h "$(land_row)" '.holdings = [$h]')"
    as_role "$1" "$2"
    OPEN_ROLE=$2 open_run "$1" || return 1
    [ "$(at)" = reconcile ] || return 1
    [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] || return 1
    [ "$(at --with-data '{"choice":"hold"}')" = wait ]
}
ready_report() { jq -nc --arg r "PR #12 is ready for your merge.
=== RESULT ===
worker=$PRREF
=== END RESULT ===" '{event: "report", unit: "feat-1", report: $r}'; }
if role_wait_run dirworker director; then
    eq "5: the manager's ready report reaches classify_report" classify_report "$(at --with-data "$(ready_report)")"
    snap_save dir-classify
    write_as_agent alignment-call.sh --require --on "$PRREF"
    eq "5: --require on the first visit: uncalled, exit 3" "3 uncalled $H" "$? $(head -1 "$T/w.out")"
    eq "5: the refusal is written" 1 "$(refusals)"
    # The plan source's repository can't be read: no call, blocked, access.
    eq "5: no call (a source unreadable) is classified blocked, to surface" surface "$(at --with-data '{"classification":"blocked","resolve":"escalate"}')"
    eq "5: an access need is accepted, back to wait" wait \
        "$(at --with-data '{"surfaced":"blocker","need":"access acme/plans"}')"
    eq "5: rebrief is never entered" 0 "$(entered rebrief)"
    eq "5: verify is never entered" 0 "$(entered verify)"
    eq "5: the manager's next report reaches classify_report again" classify_report "$(at --with-data "$(ready_report)")"
    write_as_agent alignment-call.sh --require --on "$PRREF"
    eq "5: --require on the second visit is uncalled again" 3 $?
    eq "5: one refusal entry over two visits" 1 "$(refusals)"
    call_text fits
    write_as_agent alignment-call.sh --on "$PRREF" --text-file "$T/call.txt"
    eq "5: the call is recorded in place" 0 $?
    write_as_agent alignment-call.sh --require --on "$PRREF"
    eq "5: --require again passes, naming the called head" "0 pass $H" "$? $(head -1 "$T/w.out")"
    eq "5: passing, blocked goes to surface" surface "$(at --with-data '{"classification":"blocked","resolve":"escalate"}')"
    eq "5: the reserved-step merge is accepted, back to wait" wait \
        "$(at --with-data "$(jq -nc --arg n "reserved-step merge $PRREF" '{surfaced: "blocker", need: $n}')")"
    eq "5: land is never entered" 0 "$(entered land)"
    eq "5: still one refusal entry" 1 "$(refusals)"
    # The report up (#1519): the progress table, with the head --require printed.
    (cd "$WD" && koto context get "$S" coord/pick.json) > "$T/pick.json" 2>/dev/null
    (cd "$WD" && bash "$PS/progress-view.sh" --session "$S" --merge-order "" --blocked "feat-1=reserved-step merge $PRREF" \
        --called "feat-1=$H" "$T/pick.json") > "$T/up.txt" 2> "$T/up.err"
    eq "5: the progress table renders with --called" 0 $?
    grep -F '| Blocked on you |' "$T/up.txt" | grep -qF "merge $PRREF at $H, reserved for a person" \
        && ok "5: the report up names the called head (#1519)" || bad "5: the report up names the called head (#1519)" "$(cat "$T/up.txt" "$T/up.err")"
    (cd "$WD" && bash "$PS/progress-view.sh" --session "$S" --merge-order "" --blocked "feat-1=reserved-step merge $PRREF" \
        --called "feat-1=$MOVED" "$T/pick.json") > /dev/null 2> "$T/up.err"
    eq "5: a head other than the called one is refused" 65 $?
else
    bad "5: reach wait as a director" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# ---- 6. the worker path's other exits ------------------------------------------
echo "== 6. a worker pull request stopped, held or unreadable at classify_report =="
headfail() { db '.fail = [{match: "pr view 12 --repo acme/widgets --json headRefOid", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]'; }
headok() { db '.fail = []'; }
diverge() { # a diverges call at $H naming the roadmap clause
    CALL_HEAD=$H call_text diverges "roadmap docs/roadmaps/ROADMAP-dirworker.md at $H Feature 1 clause 1" hold
    write_as_agent alignment-call.sh --on "$PRREF" --text-file "$T/call.txt"
}
if snap_load dir-classify; then
    diverge
    eq "6 diverges: the call places its hold" 0 $?
    # A fits call at the held head lifts nothing.
    CALL_HEAD=$H call_text fits
    write_as_agent alignment-call.sh --on "$PRREF" --text-file "$T/call.txt"
    eq "6 held head: a fits call at the placed-on head is written" 0 $?
    write_as_agent alignment-call.sh --require --on "$PRREF"
    eq "6 held head: --require stops, exit 4" 4 $?
    case "$(head -1 "$T/w.out")" in
        "stopped hold align-widgets-12-$H"*) ok "6 held head: --require names the hold" ;;
        *) bad "6 held head: --require names the hold" "$(cat "$T/w.out" "$T/w.err")" ;;
    esac
    eq "6 held head: no refusal entry" 0 "$(refusals)"
    eq "6 diverges: needs_fix goes to rebrief" rebrief "$(at --with-data '{"classification":"needs_fix"}')"
    eq "6 diverges: surface is never entered" 0 "$(entered surface)"
else
    bad "6: load the classify_report visit"
fi
if snap_load dir-classify; then
    diverge
    move_head "$MOVED"
    headfail
    CALL_HEAD=$MOVED call_text fits
    write_as_agent alignment-call.sh --on "$PRREF" --text-file "$T/call.txt"
    eq "6 failed lift: the fits call on the new head is written, its lift unread (13)" 13 $?
    eq "6 failed lift: the hold stands" 0 \
        "$(live_body | jq '[(.holds // [])[] | select((.hold | startswith("align-widgets-12-")) and .lifted != "")] | length')"
    headok
    write_as_agent alignment-call.sh --require --on "$PRREF"
    eq "6 failed lift: --require runs the lift and passes at the new head" "0 pass $MOVED" "$? $(head -1 "$T/w.out")"
    grep -qF "Alignment lift: $PRREF at $MOVED" "$T/w.out" && ok "6 failed lift: the lift message follows, for the manager" \
        || bad "6 failed lift: the lift message follows, for the manager" "$(cat "$T/w.out")"
    eq "6 failed lift: no refusal entry" 0 "$(refusals)"
    eq "6 failed lift: blocked goes to surface" surface "$(at --with-data '{"classification":"blocked","resolve":"escalate"}')"
    eq "6 failed lift: the reserved-step merge reaches the reviewer, back at wait" wait \
        "$(at --with-data "$(jq -nc --arg n "reserved-step merge $PRREF" '{surfaced: "blocker", need: $n}')")"
    eq "6 failed lift: land is never entered" 0 "$(entered land)"
    move_head "$H"
else
    bad "6: load the classify_report visit for the failed lift"
fi
if snap_load dir-classify; then
    headfail
    write_as_agent alignment-call.sh --require --on "$PRREF"
    eq "6 unreadable head: --require is blocked, exit 13" "13 blocked access acme/widgets" "$? $(head -1 "$T/w.out")"
    headok
    eq "6 unreadable head: no refusal entry" 0 "$(refusals)"
    eq "6 unreadable head: blocked goes to surface" surface "$(at --with-data '{"classification":"blocked","resolve":"escalate"}')"
    eq "6 unreadable head: the access need is accepted, back at wait" wait \
        "$(at --with-data '{"surfaced":"blocker","need":"access acme/widgets"}')"
    eq "6 unreadable head: rebrief is never entered" 0 "$(entered rebrief)"
    eq "6 unreadable head: verify is never entered" 0 "$(entered verify)"
else
    bad "6: load the classify_report visit for the unreadable head"
fi

# ---- 7. a milestone verdict pull request ---------------------------------------
echo "== 7. a director's milestone verdict pull request: --require at milestone_verdict =="
MVR=$(cat <<'EOF'
---
schema: roadmap/v2
status: Active
---

# ROADMAP: milestones

## Features

### MV2: the host serves

**Outcome:** The host answers on its public name.

**Evidence:**
- An operator curls the public name of the host and gets a 200.

**Left open:** None

**Dependencies:** None
**Status:** In progress

## Progress

- 2026-10-01: MV2 started
EOF
)
# mv_run <name>: a director's milestone run whose one holding, MV2, is a
# host-state milestone, driven to milestone_verdict with its entry recorded
# and its roadmap edit open; sets MVPR (the edit's owner/repo#n) and EN.
mv_run() {
    local rm="docs/roadmaps/ROADMAP-$1.md"
    # No board: the gh stand-in answers every read from its own DB.
    rm -rf "$GH_BOARD_DIR" && mkdir -p "$GH_BOARD_DIR"
    ROADMAP_TEXT=$MVR seed_roadmap "$1"
    mkdir -p "$T/work/docs/roadmaps" && printf '%s\n' "$MVR" > "$T/work/$rm"
    seed_record "$1" "$(record_json roadmap "$1" | jq -c --argjson h "$(holding mv2-worker '{"unit": "MV2", "dispatch_status": "dispatched", "branch": "", "verified_head": "", "pull_request": ""}')" '.holdings = [$h]')"
    as_role "$1" director
    OPEN_ROLE=director open_run "$1" || return 1
    [ "$(at)" = reconcile ] || return 1
    [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] || return 1
    [ "$(at --with-data '{"choice":"hold"}')" = wait ] || return 1
    [ "$(at --with-data '{"event":"report","unit":"mv2-worker","report":"MV2 is done: the host answers on its public name. Nothing to merge."}')" = classify_report ] || return 1
    [ "$(at --with-data '{"classification":"done"}')" = roadmap_status ] || return 1
    write_as_agent roadmap-status.sh --unit MV2 || return 1
    [ "$(at --with-data '{"status":"verdict_owed","unit":"MV2"}')" = milestone_verdict ] || return 1
    printf 'Verdict: MV2 -- verified\nChecked by: %s\nChecked on: %s\nSource: %s at %s\nWork checked: none\n\nEvidence:\n1. held -- the host answered 200 on its public name\n\nStrategy fit: fits -- it is the hosting bet\nFollow-ups: none\nChanges needed: none\n' \
        "$S" "$(date -u +%Y-%m-%d)" "$rm" "$SHA_MAIN" > "$T/verdict.txt"
    write_as_agent state-entry.sh --kind milestone-verdict --on none --text-file "$T/verdict.txt" || return 1
    EN=$(sed -n 's|^record/entries/0*\([0-9][0-9]*\)$|\1|p' "$T/w.out")
    write_as_agent roadmap-status.sh --verdict MV2 --entry "$EN" || return 1
    local n
    n=$(jq -r '[.prs[] | select(.title | test("record MV2"))][0].number // empty' "$GH_DB")
    [ -n "$n" ] || return 1
    MVPR="acme/widgets#$n"
}
mv_entries() { (cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list) | jq '[.[] | select(.kind == "milestone-verdict")] | length'; }
mv_head() { jq -r --arg n "${MVPR#*#}" '.prs[] | select(.number == ($n | tonumber)) | .headRefOid' "$GH_DB"; }
mv_call() { # mv_call <call> [head]
    printf 'Alignment: %s at %s -- %s\nRead: full\nSources: %s\nReason: %s\nEvidence: none\nFollow-ups: none\nAction: %s\n' \
        "$MVPR" "${2:-$(mv_head)}" "$1" "roadmap docs/roadmaps/ROADMAP-mvdir.md at $SHA_MAIN MV2 clause 1" \
        "the verdict matches the roadmap's clause" "$( [ "$1" = diverges ] && echo hold || echo recommend)" > "$T/call.txt"
    # The director's own pull request: no holding links it, so a hold names
    # its receiver, the lane that delivered the milestone.
    write_as_agent alignment-call.sh --on "$MVPR" --text-file "$T/call.txt" --receiver mv2-worker
}
# mv_record_head <head>: the agent writes the called head into the
# milestone-verdict Side effects row, through state-write.sh.
mv_record_head() {
    live_body > "$T/rec.json"
    jq -c --arg h "$1" '.side_effects |= map(if .action == "milestone-done" or .action == "milestone-verdict" then .verified_head = $h else . end)' "$T/rec.json" > "$T/rec2.json"
    write_as_agent state-write.sh --state-file "$T/rec2.json"
}
mv_back() { # a landed tick brings the run back to milestone_verdict
    [ "$(at --with-data '{"event":"landed","unit":"MV2"}')" = roadmap_status ] || return 1
    write_as_agent roadmap-status.sh --unit MV2 || return 1
    [ "$(at --with-data '{"status":"verdict_owed","unit":"MV2"}')" = milestone_verdict ]
}
if mv_run mvdir; then
    snap_save mv-verdict
    write_as_agent alignment-call.sh --require --on "$MVPR"
    RC=$?
    eq "7: --require on the open verdict pull request: uncalled" "3 uncalled $(mv_head)" "$RC $(head -1 "$T/w.out")"
    # A plan source can't be read on this visit: no call, deferred.
    eq "7: no call yet, deferred, back to wait" wait "$(at --with-data '{"verdict":"deferred"}')"
    snap_save mv-deferred
    if mv_back; then
        ok "7: a landed tick brings the run back to milestone_verdict"
        write_as_agent roadmap-status.sh --verdict MV2 --entry "$EN"
        eq "7: the same pull request is found again, no second one" 1 "$(jq '[.prs[] | select(.title | test("record MV2"))] | length' "$GH_DB")"
        write_as_agent alignment-call.sh --require --on "$MVPR"
        eq "7: --require on the second visit is uncalled again" 3 $?
        eq "7: one refusal entry over two visits" 1 "$(refusals)"
        mv_call fits
        eq "7: the call is recorded in place" 0 $?
        write_as_agent alignment-call.sh --require --on "$MVPR"
        RC=$?
        eq "7: --require passes at the pull request's head" "0 pass $(mv_head)" "$RC $(head -1 "$T/w.out")"
        mv_record_head "$(mv_head)"
        eq "7: the called head is written into the Side effects row" 0 $?
        eq "7: recorded: the record step confirms the row, to pick" pick "$(at --with-data '{"verdict":"recorded","unit":"MV2"}')"
        eq "7: no second verdict entry" 1 "$(mv_entries)"
        eq "7: the row carries the called head" "$(mv_head)" "$(live_body | jq -r '.side_effects[] | select(.action == "milestone-done") | .verified_head')"
        eq "7: land is never entered" 0 "$(entered land)"
    else
        bad "7: a landed tick brings the run back to milestone_verdict" "at $(now_at): $(cat "$T/tick.err" "$T/w.err" 2>/dev/null)"
    fi
else
    bad "7: reach milestone_verdict as a director" "at $(now_at): $(cat "$T/open.err" "$T/tick.err" "$T/w.err" 2>/dev/null)"
fi
mv_move() { db '(.prs[] | select(.number == ($n | tonumber))).headRefOid = $h' --arg n "${MVPR#*#}" --arg h "$1"; }
# The call recorded at the hub, before the landed tick.
if snap_load mv-deferred; then
    mv_call fits
    eq "7 hub: the call is recorded at wait" 0 $?
    if mv_back; then
        write_as_agent alignment-call.sh --require --on "$MVPR"
        RC=$?
        eq "7 hub: --require passes on the next visit" "0 pass $(mv_head)" "$RC $(head -1 "$T/w.out")"
        mv_record_head "$(mv_head)"
        eq "7 hub: recorded, to pick" pick "$(at --with-data '{"verdict":"recorded","unit":"MV2"}')"
        eq "7 hub: one refusal entry, from the first visit" 1 "$(refusals)"
        eq "7 hub: no second verdict entry" 1 "$(mv_entries)"
        eq "7 hub: the row carries the called head" "$(mv_head)" "$(live_body | jq -r '.side_effects[] | select(.action == "milestone-done") | .verified_head')"
    else
        bad "7 hub: back to milestone_verdict" "at $(now_at): $(cat "$T/tick.err" "$T/w.err" 2>/dev/null)"
    fi
else
    bad "7 hub: load the deferred visit"
fi
# A diverges call: held and deferred; a fits call at the held head is still
# refused; a fits call on a new head releases it on the next visit.
if snap_load mv-verdict; then
    MVH=$(mv_head)
    mv_call diverges
    eq "7 diverges: the call places its hold" 0 $?
    write_as_agent alignment-call.sh --require --on "$MVPR"
    eq "7 diverges: --require stops on the hold" 4 $?
    eq "7 diverges: no refusal entry" 0 "$(refusals)"
    eq "7 diverges: deferred, back to wait" wait "$(at --with-data '{"verdict":"deferred"}')"
    mv_call fits "$MVH"
    write_as_agent alignment-call.sh --require --on "$MVPR"
    RC=$?
    case "$RC $(head -1 "$T/w.out")" in
        "4 stopped hold align-widgets-${MVPR#*#}-$MVH"*) ok "7 held head: a fits call at the held head is refused naming the hold" ;;
        *) bad "7 held head: a fits call at the held head is refused naming the hold" "$RC $(cat "$T/w.out")" ;;
    esac
    eq "7 held head: still no refusal entry" 0 "$(refusals)"
    mv_move "$MOVED"
    mv_call fits "$MOVED"
    eq "7 new head: a fits call on the new head lifts the hold" 0 $?
    if mv_back; then
        write_as_agent alignment-call.sh --require --on "$MVPR"
        RC=$?
        eq "7 new head: --require passes at the new head" "0 pass $MOVED" "$RC $(head -1 "$T/w.out")"
        mv_record_head "$MOVED"
        eq "7 new head: recorded on the next visit, to pick" pick "$(at --with-data '{"verdict":"recorded","unit":"MV2"}')"
        eq "7 new head: no second verdict entry" 1 "$(mv_entries)"
        eq "7 new head: the row carries the called head" "$MOVED" "$(live_body | jq -r '.side_effects[] | select(.action == "milestone-done") | .verified_head')"
    else
        bad "7 new head: back to milestone_verdict" "at $(now_at): $(cat "$T/tick.err" "$T/w.err" 2>/dev/null)"
    fi
else
    bad "7 diverges: load the verdict visit"
fi

# ---- 8. a roadmap edit ------------------------------------------------------------
echo "== 8. a director's roadmap edit: --require in its one roadmap_status visit =="
# rm_run <name>: a director's feature run whose Feature 1 landed, at
# roadmap_status with its Done pull request open; sets RMPR.
rm_run() {
    rm -rf "$GH_BOARD_DIR" && mkdir -p "$GH_BOARD_DIR"
    seed_roadmap "$1"
    seed_record "$1" "$(record_json roadmap "$1" | jq -c --argjson h "$(holding feat-1 "$(jq -nc --arg h "$SHA_HEAD" '{unit: "Feature 1", dispatch_status: "dispatched", branch: "feat/first", verified_head: $h, pull_request: ""}')")" '.holdings = [$h]')"
    as_role "$1" director
    OPEN_ROLE=director open_run "$1" || return 1
    [ "$(at)" = reconcile ] || return 1
    [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] || return 1
    [ "$(at --with-data '{"choice":"hold"}')" = wait ] || return 1
    [ "$(at --with-data '{"event":"landed","unit":"Feature 1"}')" = roadmap_status ] || return 1
    write_as_agent roadmap-status.sh --unit "Feature 1" --outcome "acme/widgets#12, the loader" || return 1
    local n
    n=$(jq -r '[.prs[] | select(.title | test("record Feature 1"))][0].number // empty' "$GH_DB")
    [ -n "$n" ] || return 1
    RMPR="acme/widgets#$n"
}
rm_call() { # rm_call <call>
    printf 'Alignment: %s at %s -- %s\nRead: full\nSources: %s\nReason: %s\nEvidence: none\nFollow-ups: none\nAction: %s\n' \
        "$RMPR" "$(jq -r --arg n "${RMPR#*#}" '.prs[] | select(.number == ($n | tonumber)) | .headRefOid' "$GH_DB")" "$1" \
        "roadmap docs/roadmaps/ROADMAP-rmdir.md at $SHA_MAIN Feature 1 clause 1" "the edit records what the roadmap's order delivered" \
        "$( [ "$1" = diverges ] && echo hold || echo recommend)" > "$T/call.txt"
    write_as_agent alignment-call.sh --on "$RMPR" --text-file "$T/call.txt" --receiver feat-1
}
if rm_run rmdir; then
    snap_save rm-status
    write_as_agent alignment-call.sh --require --on "$RMPR"
    eq "8: --require in the visit that opened the edit: uncalled" 3 $?
    eq "8: one refusal entry" 1 "$(refusals)"
    rm_call fits
    eq "8: the call is recorded in place" 0 $?
    write_as_agent alignment-call.sh --require --on "$RMPR"
    eq "8: --require passes in the same visit" 0 $?
    eq "8: still one refusal entry" 1 "$(refusals)"
    eq "8: opened and handed: the record step confirms the row, on to pick" pick "$(at --with-data '{"status":"opened","unit":"Feature 1"}')"
    from_to record pick_facts && ok "8: the run went on through pick_facts" || bad "8: the run went on through pick_facts" "now at $(now_at)"
else
    bad "8: reach roadmap_status as a director" "at $(now_at): $(cat "$T/open.err" "$T/tick.err" "$T/w.err" 2>/dev/null)"
fi
if snap_load rm-status; then
    write_as_agent alignment-call.sh --require --on "$RMPR"
    rm_call diverges
    eq "8 diverges: the call places its hold" 0 $?
    write_as_agent alignment-call.sh --require --on "$RMPR"
    eq "8 diverges: --require stops on the hold" 4 $?
    eq "8 diverges: one refusal entry, from the uncalled check" 1 "$(refusals)"
    eq "8 diverges: opened with the edit not handed, the row confirmed, on to pick" pick "$(at --with-data '{"status":"opened","unit":"Feature 1"}')"
    from_to record pick_facts && ok "8 diverges: the run went on through pick_facts" || bad "8 diverges: the run went on through pick_facts" "now at $(now_at)"
    eq "8 diverges: land is never entered" 0 "$(entered land)"
else
    bad "8 diverges: load the roadmap_status visit"
fi

# ---- 9. a missing upstream file ------------------------------------------------
echo "== 9. a worker pull request whose roadmap's upstream file is missing: a decision, escalated =="
UPS=docs/strategies/STRATEGY-gone.md
if ROADMAP_TEXT=$(roadmap_text Active | awk -v l="upstream: $UPS" '{print} NR==2{print l}') role_wait_run dirupstream director; then
    eq "9: the manager's ready report reaches classify_report" classify_report "$(at --with-data "$(ready_report)")"
    write_as_agent alignment-call.sh --require --on "$PRREF"
    eq "9: --require: uncalled, exit 3" "3 uncalled $H" "$? $(head -1 "$T/w.out")"
    eq "9: one refusal entry" 1 "$(refusals)"
    write_as_agent alignment-sources.sh --session "$S" --on "$PRREF"
    eq "9: alignment-sources.sh can't read the plan source, exit 3" 3 $?
    case "$(cat "$T/w.err")" in
        *"cannot read acme/widgets $UPS file"*) ok "9: ... naming the missing file in a readable repository" ;;
        *) bad "9: ... naming the missing file in a readable repository" "$(cat "$T/w.err")" ;;
    esac
    eq "9: no call, so blocked, to surface" surface "$(at --with-data '{"classification":"blocked","resolve":"escalate"}')"
    eq "9: a missing file is a decision, to decision_raise" decision_raise "$(at --with-data '{"surfaced":"decision"}')"
    Q9="$PRREF: the roadmap's upstream $UPS is missing; restore it, or point the roadmap at a readable strategy?"
    write_as_agent state-decision.sh --open --question "$Q9" \
        --option "restore -- put $UPS back at that path" --option "repoint -- point the roadmap's upstream at a readable strategy" --source self
    eq "9: one entry opens, naming the pull request and the path" 0 $?
    T9=$(at --with-data '{"raised":"raised"}')
    if [ "$T9" = decision_raise ]; then
        # A unit's entry is taken up once the unit is parked on it.
        write_as_agent state-stored-set.sh --work "Feature 1" --kind decision --who "decision 1" --next "dispatch it with the answer"
        T9=$(at --with-data '{"raised":"raised"}')
    fi
    eq "9: the entry is taken up" decision_take "$T9"
    write_as_agent state-decision.sh --take
    eq "9: and comes up for a verdict" decision_verdict "$(at --with-data '{"taken":"taken"}')"
    # The question a person may read says in plain words what the entry names.
    q_own "$WD" "$S" "The strategy the roadmap builds on is missing. Restore it, or point the roadmap at another?" "upstream-gone" \
        "restore -- put the missing strategy back" "repoint -- point the roadmap at a strategy that can be read" \
        || bad "9: the run raises its question in koto" "$(cat "$T/q.err")"
    write_as_agent state-decision.sh --identity "$QI"
    eq "9: the entry is held by the question's identity" 0 $?
    write_as_agent state-decision.sh --escalate --grounds changes-scope --attempt "$QA" --reason "the plan source $UPS is missing"
    eq "9: escalated" 0 $?
    eq "9: the escalation renders" escalate_send "$(at --with-data '{"verdict":"escalate","rationale":"a missing plan source"}')"
    write_as_agent state-decision.sh --sent --route message
    at --with-data '{"sent":"sent"}' > /dev/null
    from_to decision_next pick_facts && ok "9: decision_next goes on to pick_facts" || bad "9: decision_next goes on to pick_facts" "now at $(now_at)"
    eq "9: one decision entry, escalated, naming the path" "1 escalated 1" \
        "$(live_body | jq -r --arg p "$UPS" '[.decisions.entries[]] | "\(length) \(.[0].state) \([.[0] | tostring | contains($p)] | map(select(.)) | length)"')"
    for st in surface_check rebrief verify land; do eq "9: $st is never entered" 0 "$(entered "$st")"; done
    eq "9: no merge is recommended: no alignment entry" 0 \
        "$( (cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list) | jq '[.[] | select(.kind == "alignment")] | length')"
else
    bad "9: reach wait as a director" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# ---- 10. one refusal over three visits ------------------------------------------
echo "== 10. a manager-authored pull request uncalled over three land visits =="
# back_to_land: the manager reports the pull request again; the director
# classifies it done and verify takes it on to land, which goes to align_call.
back_to_land() {
    [ "$(at --with-data "$(jq -nc --arg r "PR #12 is still ready.
$(bt_result "$(bt_round)")" '{event: "report", unit: "feat-1", report: $r}')")" = classify_report ] || return 1
    [ "$(at --with-data '{"classification":"done"}')" = verify ] || return 1
    at --with-data '{"predicted":"recorded","prediction":"every job green"}'
}
if snap_load dir-verified; then
    record_verified
    eq "10 visit 1: land goes to align_call" align_call "$(at)"
    write_as_agent alignment-call.sh --refuse --on "$PRREF" --head "$H"
    eq "10 visit 1: one refusal entry" 1 "$(refusals)"
    eq "10 visit 1: a source unreadable, back to wait" wait \
        "$(at --with-data '{"call":"unreadable","rationale":"roadmap: repository unreadable"}')"
    eq "10 visit 2: land goes to align_call again" align_call "$(back_to_land)"
    write_as_agent alignment-call.sh --refuse --on "$PRREF" --head "$H"
    eq "10 visit 2: still one refusal entry" 1 "$(refusals)"
    eq "10 visit 2: unreadable again, back to wait" wait \
        "$(at --with-data '{"call":"unreadable","rationale":"roadmap: repository unreadable"}')"
    eq "10 visit 3: land goes to align_call a third time" align_call "$(back_to_land)"
    write_as_agent alignment-call.sh --refuse --on "$PRREF" --head "$H"
    eq "10 visit 3: still one refusal entry" 1 "$(refusals)"
    call_text fits
    write_as_agent alignment-call.sh --on "$PRREF" --text-file "$T/call.txt"
    eq "10: the call is recorded" 0 $?
    eq "10: land is reached again and permits, to goal_fit" goal_fit \
        "$(at --with-data '{"call":"recorded","rationale":"fits: no plan source"}')"
    eq "10: rebrief is never entered" 0 "$(entered rebrief)"
    write_as_agent alignment-read.sh --session "$S"
    eq "10: the next start's read counts one refusal" 1 "$(jq -r .refusals "$T/w.out")"
else
    bad "10: load the director's verified_confirm"
fi

# ---- 11. what a call's Sources name ---------------------------------------------
echo "== 11. Sources: none, a roadmap clause, an owner decision that covers or contradicts, follow-ups =="
# The board fixture's canned answers (git/ref/heads among them) stand aside:
# no case here lands, and alignment-sources.sh reads the roadmap at main's head.
mv "$GH_BOARD_DIR" "$T/gh-board-aside"; mkdir -p "$GH_BOARD_DIR"
# src_run <name> <record jq filter>: role_wait_run as a director with the
# record put through the filter, at classify_report on the ready report.
src_run() {
    db '.prs = [{repo: "acme/widgets", number: 12, title: "feat: the loader", body: $b, state: "OPEN", isDraft: false,
        isCrossRepository: false, baseRefName: "main", headRefName: "feat/x", headRefOid: $h, author: "alice",
        mergeStateStatus: "CLEAN"}]' --arg h "$H" --arg b "$(bt_body)"
    seed_roadmap "$1"
    # alignment-sources.sh reads the roadmap at the default branch's head.
    db '.branches["acme/widgets"].main //= "5555555555555555555555555555555555555555"'
    seed_record "$1" "$(record_json roadmap "$1" | jq -c --argjson h "$(land_row)" ".holdings = [\$h] | $2")"
    as_role "$1" director
    OPEN_ROLE=director open_run "$1" || return 1
    [ "$(at)" = reconcile ] || return 1
    [ "$(at --with-data '{"reconciled":"reported"}')" = pick ] || return 1
    [ "$(at --with-data '{"choice":"hold"}')" = wait ] || return 1
    [ "$(at --with-data "$(ready_report)")" = classify_report ]
}
sources() { write_as_agent alignment-sources.sh --session "$S" --on "$PRREF" --unit "Feature 1"; }
call_on() { # call_on <call> <sources> <reason> <follow-ups> <action>
    printf 'Alignment: %s at %s -- %s\nRead: full\nSources: %s\nReason: %s\nEvidence: none\nFollow-ups: %s\nAction: %s\n' \
        "$PRREF" "$H" "$1" "$2" "$3" "$4" "$5" > "$T/call.txt"
    write_as_agent alignment-call.sh --on "$PRREF" --text-file "$T/call.txt"
}
calls() { write_as_agent alignment-read.sh --session "$S" && cp "$T/w.out" "$T/read.json"; }

# No plan source: the pull request changes code alone, and no decision or
# standing row names it.
db '.pr_files["acme/widgets#12"] = ["src/loader.go"]'
if src_run srcnone '.'; then
    sources
    eq "11 none: alignment-sources.sh reads" 0 $?
    eq "11 none: no trigger and no candidate" "0 0" "$(jq -r '"\(.triggers | length) \(.candidates | length)"' "$T/w.out")"
    call_on fits none "the loader is code alone and no plan source names it" none recommend
    eq "11 none: a fits call with Sources none and a one-line reason is written" 0 $?
    calls
    eq "11 none: the call reads back with no sources" "fits 0" "$(jq -r '.calls[-1] | "\(.call) \(.sources | length)"' "$T/read.json")"
else
    bad "11 none: reach classify_report as a director" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# A roadmap change: its Sources name the roadmap clause.
db '.pr_files["acme/widgets#12"] = ["docs/roadmaps/ROADMAP-srcroad.md"]'
if src_run srcroad '.'; then
    sources
    eq "11 roadmap: alignment-sources.sh names a roadmap-change trigger" "roadmap-change docs/roadmaps/ROADMAP-srcroad.md" \
        "$(jq -r '.triggers[] | select(.reason == "roadmap-change") | "\(.reason) \(.path)"' "$T/w.out")"
    C=$(jq -r .commit "$T/w.out")
    call_on fits "roadmap docs/roadmaps/ROADMAP-srcroad.md at $C Feature 1 clause 1" "the edit keeps the roadmap's order" none recommend
    eq "11 roadmap: a call naming the roadmap clause is written" 0 $?
    calls
    eq "11 roadmap: its Sources read back" "roadmap docs/roadmaps/ROADMAP-srcroad.md at $C Feature 1 clause 1" \
        "$(jq -r '.calls[-1].sources[0]' "$T/read.json")"
else
    bad "11 roadmap: reach classify_report as a director" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi

# An owner decision that names the changed path: one call it covers, one
# it contradicts.
DEC='.decisions = {next: 2, entries: [{decision: "1", round: "1", question: "Does the loader read src/loader.go before the registry?",
    options: "loader -- loader first\nregistry -- registry first", state: "settled", outcome: "loader; reason: the owner asked", decided_by: "a person",
    source: "self [20260925T080000Z raise 1]", updated: "2026-09-26T07:00Z"}]}'
db '.pr_files["acme/widgets#12"] = ["src/loader.go"]'
if src_run srcdec "$DEC"; then
    snap_save src-decision
    sources
    eq "11 decision: the settled decision is a candidate, matched on the path" "decision 1 src/loader.go" \
        "$(jq -r '.candidates[] | select(.source == "decision 1") | "\(.source) \(.matched | join(","))"' "$T/w.out")"
    call_on fits "decision 1" "decision 1 settled loader first, and the loader goes first" none recommend
    eq "11 covers: a fits call naming decision 1 is written" 0 $?
    calls
    eq "11 covers: Sources name it" "decision 1" "$(jq -r '.calls[-1].sources[0]' "$T/read.json")"
else
    bad "11 decision: reach classify_report as a director" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi
if snap_load src-decision; then
    call_on diverges "decision 1" "it puts the registry first, against decision 1's loader first" none hold
    eq "11 contradicts: a diverges call naming decision 1 places its hold" 0 $?
    case "$(cat "$T/w.out")" in
        *"Reason: it puts the registry first, against decision 1's loader first"*) ok "11 contradicts: the hold message's reason names the decision" ;;
        *) bad "11 contradicts: the hold message's reason names the decision" "$(cat "$T/w.out" "$T/w.err")" ;;
    esac
    calls
    eq "11 contradicts: the hold reads with the decision in its reason" 1 \
        "$(jq '[.holds[] | select(.reason | contains("decision 1"))] | length' "$T/read.json")"
else
    bad "11 contradicts: load the decision visit"
fi

# fits with follow-ups: the follow-ups read back for the next report.
db '.pr_files["acme/widgets#12"] = ["src/loader.go"]'
if src_run srcfollow '.'; then
    call_on "fits with follow-ups" none "the loader fits; its retry policy is unwritten" "new: write the loader's retry policy; new: cover the cold-cache path" recommend
    eq "11 follow-ups: the call is written" 0 $?
    calls
    eq "11 follow-ups: both read back for the next report" "write the loader's retry policy|cover the cold-cache path" \
        "$(jq -r '.calls[-1].follow_ups | map(sub("^new: "; "")) | join("|")' "$T/read.json")"
else
    bad "11 follow-ups: reach classify_report as a director" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
fi
eq "11: no review seat is dispatched for a call" 0 "$(entered dispatch)"
rm -rf "$GH_BOARD_DIR"; mv "$T/gh-board-aside" "$GH_BOARD_DIR"

# ---- 12. a manager's reports: unit= and open= lines, and the hold ------------------
echo "== 12. manager reports carry unit= and open= lines and name the hold until it lifts =="
HOLD12="align-widgets-12-$H"
# mgr_report <text> <render-result args...>: a manager's report up, its result
# block from render-result.sh; submitted at the director's wait.
mgr_report() {
    local text=$1; shift
    (cd "$WD" && bash "$PS/render-result.sh" --session "$S" "$@") > "$T/block.txt" 2> "$T/block.err" || return 1
    at --with-data "$(jq -nc --arg r "$text
$(cat "$T/block.txt")" '{event: "report", unit: "feat-1", report: $r}')"
}
if snap_load dir-classify; then
    db '.prs += [{repo: "acme/widgets", number: 13, title: "feat: the registry", body: "", state: "OPEN", isDraft: false,
        isCrossRepository: false, baseRefName: "main", headRefName: "feat/registry", headRefOid: $m, author: "alice",
        mergeStateStatus: "CLEAN"}]' --arg m "$MOVED"
    diverge
    eq "12: the director's diverges call places its hold" 0 $?
    eq "12: needs_fix to rebrief" rebrief "$(at --with-data '{"classification":"needs_fix"}')"
    eq "12: the re-brief sent, back to wait" wait "$(at --with-data '{"sent":"sent"}')"
    write_as_agent alignment-read.sh --session "$S"
    eq "12: before any report names it the hold's report is unconfirmed, so the director re-sends it" \
        "standing unconfirmed" "$(jq -r --arg h "$HOLD12" '.holds[] | select(.hold == $h) | "\(.state) \(.report)"' "$T/w.out")"
    R1="Lane report. Held: $PRREF by $HOLD12, the registry ahead of the loader against the roadmap's order; waiting on the director; a new head it calls fits releases it."
    eq "12: the first report after the hold, rendered with --unit and --open, reaches classify_report" classify_report \
        "$(mgr_report "$R1" --unit "feat-0 done acme/widgets#13" --open "$PRREF" --open acme/widgets#13)"
    grep -qx "unit=feat-0 done acme/widgets#13" "$T/block.txt" && grep -qx "open=$PRREF" "$T/block.txt" && grep -qx "open=acme/widgets#13" "$T/block.txt" \
        && ok "12: its result block carries the unit= and open= lines" || bad "12: its result block carries the unit= and open= lines" "$(cat "$T/block.txt" "$T/block.err")"
    SEQ1=$(bash "$PS/coord-log.sh" evidence --session "$S" --state wait --where event=report | jq -s -r '.[-1].seq')
    write_as_agent alignment-read.sh --session "$S"
    eq "12: the hold's report is that report" "$SEQ1" \
        "$(jq -r --arg h "$HOLD12" '.holds[] | select(.hold == $h) | .report.seq' "$T/w.out")"
    eq "12: both open lane pull requests are read from the open= lines" "acme/widgets#12 acme/widgets#13" \
        "$(jq -r '[.open[].pull_request] | sort | join(" ")' "$T/w.out")"
    eq "12: still held, needs_fix to rebrief" rebrief "$(at --with-data '{"classification":"needs_fix"}')"
    eq "12: the re-brief sent, back to wait" wait "$(at --with-data '{"sent":"sent"}')"
    R2="Lane report. Held: $PRREF by $HOLD12, still waiting on the director; a new head it calls fits releases it."
    eq "12: the next report names the hold again" classify_report "$(mgr_report "$R2" --open "$PRREF")"
    SEQ2=$(bash "$PS/coord-log.sh" evidence --session "$S" --state wait --where event=report | jq -s -r '.[-1].seq')
    write_as_agent alignment-read.sh --session "$S"
    eq "12: the hold's report is the latest one" "$SEQ2" \
        "$(jq -r --arg h "$HOLD12" '.holds[] | select(.hold == $h) | .report.seq' "$T/w.out")"
else
    bad "12: load the classify_report visit"
fi

# ---- 14. a director with no merge grant -----------------------------------------
echo "== 14. a director without the merge grant sends a fits call up at the called head =="
# The work dir's settings deny gh pr merge, so the posture reserves the merge.
cp "$T/work/.claude/settings.json" "$T/settings.bak"
jq '.permissions.deny = ["Bash(gh pr merge:*)"]' "$T/settings.bak" > "$T/work/.claude/settings.json"
if snap_load dir-verified; then
    call_text fits
    write_as_agent alignment-call.sh --on "$PRREF" --text-file "$T/call.txt"
    eq "14: the fits call on the manager-authored pull request is written" 0 $?
    record_verified
    eq "14: land passes the gate and reads the posture, to goal_fit" goal_fit "$(at)"
    case "$(land_cap)" in
        "deny 12 $H "*) ok "14: LAND is the sealed deny at the called head" ;; *) bad "14: LAND is the sealed deny at the called head" "$(land_cap)" ;;
    esac
    eq "14: fits with the merge reserved goes to surface, not land_merge" surface \
        "$(at --with-data '{"fit":"fits","rationale":"fits: the call and the reading go up"}')"
    eq "14: land_merge is never entered" 0 "$(entered land_merge)"
    write_as_agent alignment-read.sh --session "$S"
    eq "14: the call sent up names the head the merge is to be made at" "$H fits" \
        "$(jq -r --arg p "$PRREF" '[.calls[] | select(.pull_request == $p)][-1] | "\(.head) \(.call)"' "$T/w.out")"
    eq "14: no merge is made: the pull request stays open" OPEN \
        "$(jq -r '.prs[] | select(.repo == "acme/widgets" and .number == 12) | .state' "$GH_DB")"
else
    bad "14: load the director's verified_confirm"
fi
cp "$T/settings.bak" "$T/work/.claude/settings.json"

# ---- 13. a director's four starts on one lineage --------------------------------
echo "== 13. a director's starts: new, resume, takeover and successor, each reading --since the last =="
# One director lineage: A's new run, A resumed, B taking A over, and C, the
# successor B dispatches. Each start after the first reads --since the
# previous Director start entry, with an unreviewed manager-authored merge, a
# closed held pull request and a releasable hold planted in its window; it
# lifts the releasable hold and writes its own entry. The takeover and the
# successor each read with their predecessor's log unreadable: a lineage gap.
. "$HERE/testdata/takeover-flags.sh"
DS_A=$(printf '%s-0000-4000-8000-%012d' aaaaaaaa 11)
DS_B=$(printf '%s-0000-4000-8000-%012d' bbbbbbbb 12)
DS_C=$(printf '%s-0000-4000-8000-%012d' cccccccc 13)
export DC_CLAUDE_HOME="$T/claude"
for j in b:"$DS_B" c:"$DS_C"; do
    mkdir -p "$DC_CLAUDE_HOME/jobs/ds-${j%%:*}"
    jq -n --arg s "${j#*:}" --arg n "ds-${j%%:*}" '{sessionId: $s, name: $n, state: "working"}' > "$DC_CLAUDE_HOME/jobs/ds-${j%%:*}/state.json"
done
for d in ds2 ds3; do
    mkdir -p "$T/$d/.niwa" "$T/$d/.claude"
    (cd "$T/$d" && git init -q && git remote add origin https://github.com/acme/widgets.git)
    cp "$T/work/.niwa/instance.json" "$T/$d/.niwa/"; cp "$T/work/.claude/settings.json" "$T/$d/.claude/"
done
NS="$T/niwa-ds"; mkdir -p "$NS"; echo '[]' > "$NS/sessions.json"
cat > "$NS/niwa" <<'EOF'
#!/usr/bin/env bash
case "${1-}" in
    list) cat "$NS/sessions.json" ;;
    # The fresh read a successor's `grant: own` dispatch makes (posture-read.sh
    # finds niwa on PATH, so the dispatch puts $NS first): a coordinator niwa
    # didn't dispatch, so the successor is passed no named authority.
    authority) printf '%s\n' '{"schema":"niwa.authority.check/v1","state":"not-dispatched","reason":"no-mapping","grant":[]}' ;;
    dispatch)
        if [ "${2-}" = --help ]; then
            printf 'Flags:\n      --brief string\n      --detach\n      --grant strings\n      --name string\n      --parent-from string\n      --skill string\n'
            exit 0
        fi
        shift; name=""
        while [ $# -gt 0 ]; do [ "$1" = --name ] && name=$2; shift; done
        n="$(printf '%s' "$name" | tr 'A-Z-' 'a-z_' | cut -c1-40)-1a2b3c4d"
        jq -c --arg n "$n" '. + [{name: "x", path: "/p", session_name: $n}]' "$NS/sessions.json" > "$NS/s.tmp" && mv "$NS/s.tmp" "$NS/sessions.json"
        printf 'Dispatched session 0\n  instance: /p\n  session name: %s\n' "$n"
        ;;
    *) exit 64 ;;
esac
EOF
chmod +x "$NS/niwa"
export NS

stamp_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
url() { printf 'https://github.com/acme/widgets/pull/%s' "$1"; }
ds_pr() { # ds_pr <n> <head>: an open pull request on the stand-in
    db '.prs += [{repo: "acme/widgets", number: ($n | tonumber), title: "feat: lane \($n)", body: "", state: "OPEN", isDraft: false,
        isCrossRepository: false, baseRefName: "main", headRefName: "feat/l\($n)", headRefOid: $h, author: "alice",
        mergeStateStatus: "CLEAN"}]' --arg n "$1" --arg h "$2"
}
ds_set() { db '(.prs[] | select(.number == ($n | tonumber))) |= (. + $x)' --arg n "$1" --argjson x "$2"; }
ds_hold() { # ds_hold <n> <head> <call>: a call on acme/widgets#n at <head>, sent to the lane's manager
    printf 'Alignment: acme/widgets#%s at %s -- %s\nRead: full\nSources: %s\nReason: %s\nEvidence: none\nFollow-ups: none\nAction: %s\n' \
        "$1" "$2" "$3" "roadmap docs/roadmaps/ROADMAP-dstart.md at $2 Feature 1 clause 1" "lane $1 against the roadmap's order" "$([ "$3" = diverges ] && echo hold || echo recommend)" > "$T/call.txt"
    write_as_agent alignment-call.sh --on "acme/widgets#$1" --text-file "$T/call.txt" --receiver ds-manager
}
# plant <n>: in the current run's window, acme/widgets#n merged at its row's
# verified head with no call (manager-authored, unreviewed), #n+1 held and
# then closed, and #n+2 held, moved to a new head called fits while the
# guarded lift couldn't read it (releasable).
plant() {
    local m=$1 c=$(($1 + 1)) r=$(($1 + 2)) hm hc r1 r2
    hm=$(printf 'd%039d' "$m"); hc=$(printf 'd%039d' "$c"); r1=$(printf 'e%039d' "$r"); r2=$(printf 'f%039d' "$r")
    ds_pr "$m" "$hm"; ds_pr "$c" "$hc"; ds_pr "$r" "$r1"
    holding "mgr-$m" "$(jq -nc --arg p "[#$m]($(url "$m"))" --arg h "$hm" --arg b "feat/l$m" \
        '{unit: "Feature 1", pull_request: $p, verified_head: $h, branch: $b}')" > "$T/row.json"
    write_as_agent state-holding.sh --topic "mgr-$m" --row-file "$T/row.json" || { bad "13: plant #$m's row" "$(cat "$T/w.err")"; return 1; }
    ds_set "$m" "$(jq -nc --arg t "$(stamp_now)" '{state: "MERGED", mergedAt: $t}')"
    ds_hold "$c" "$hc" diverges || { bad "13: plant #$c's hold" "$(cat "$T/w.err")"; return 1; }
    ds_set "$c" '{"state": "CLOSED"}'
    ds_hold "$r" "$r1" diverges || { bad "13: plant #$r's hold" "$(cat "$T/w.err")"; return 1; }
    db '(.prs[] | select(.number == ($n | tonumber))).headRefOid = $h' --arg n "$r" --arg h "$r2"
    db '.fail = [{match: "pr view \($n) --repo acme/widgets --json headRefOid", rc: 1, stderr: "gh: Server Error (HTTP 502)"}]' --arg n "$r"
    # The call is written and the guarded lift is blocked, so the hold stands.
    ds_hold "$r" "$r2" fits
    db '.fail = []'
    grep -q "^alignment-call: lift blocked: acme/widgets#$r's live head can't be read" "$T/w.err" \
        || { bad "13: plant #$r's fits call, its lift blocked" "$(cat "$T/w.err")"; return 1; }
}
last_start() { # the stamp of the run's latest Director start entry, or nothing
    (cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list) \
        | jq -r '[.[] | (.text | split("\n")[0]) | select(startswith("Director start: ")) | ltrimstr("Director start: ")] | last // empty'
}
write_start() { # write_start <stamp>
    printf 'Director start: %s\n' "$1" > "$T/start.txt"
    write_as_agent state-entry.sh --text-file "$T/start.txt"
}
# a_start <label> <previous stamp> <n> <gap session>: a start after the first,
# reading the window plant <n> filled.
a_start() {
    local l=$1 prev=$2 m=$3 c=$(($3 + 1)) r=$(($3 + 2)) gap=$4 now
    eq "13 $l: the latest Director start entry is the previous start's" "$prev" "$(last_start)"
    now=$(stamp_now)
    write_as_agent alignment-read.sh --since "$prev"
    eq "13 $l: alignment-read.sh --since reads" 0 $?
    cp "$T/w.out" "$T/read-$l.json"
    eq "13 $l: the merge in its window is unreviewed" "acme/widgets#$m unreviewed" \
        "$(jq -r --arg p "acme/widgets#$m" '.merges[] | select(.pull_request == $p) | "\(.pull_request) \(.review)"' "$T/read-$l.json")"
    eq "13 $l: no earlier window's merge is read" 1 "$(jq '.merges | length' "$T/read-$l.json")"
    eq "13 $l: the closed pull request reads closed while held" "closed while held" \
        "$(jq -r --arg p "acme/widgets#$c" '.holds[] | select(.pull_request == $p) | .state' "$T/read-$l.json")"
    eq "13 $l: the moved one called fits is releasable" releasable \
        "$(jq -r --arg p "acme/widgets#$r" '.holds[] | select(.pull_request == $p) | .state' "$T/read-$l.json")"
    eq "13 $l: the lineage gap" "$gap" "$(jq -r '.gaps | join(" ")' "$T/read-$l.json")"
    write_as_agent alignment-call.sh --lift-releasable --on "acme/widgets#$r"
    eq "13 $l: the start lifts it with --lift-releasable" 0 $?
    write_as_agent alignment-read.sh --since "$prev"
    eq "13 $l: ... and it reads lifted" lifted \
        "$(jq -r --arg p "acme/widgets#$r" '.holds[] | select(.pull_request == $p) | .state' "$T/w.out")"
    write_start "$now"
    eq "13 $l: its Director start entry is written" "0 $now" "$? $(last_start)"
    START=$now
}
# to_reconcile: tick the opened run on to its first reconcile, as the agent does.
to_reconcile() { local n=0 st; st=$(at); while [ "$st" != reconcile ] && [ $n -lt 6 ]; do st=$(at); n=$((n + 1)); done; [ "$st" = reconcile ]; }
tell_all() { # the run tells every holding's worker its address and records each one's next step
    local w
    for w in $(live_body | jq -r '.holdings[].worker'); do
        write_as_agent state-stored-set.sh --told "$w" --by ds-director || return 1
        write_as_agent state-stored-set.sh --work "Feature 1" --kind holding --who "$w" --next "read its merge at the next start" || return 1
    done
}
# opener <workdir> <claude session> [args...]: the start, as the agent runs it.
ds_open() {
    local wd=$1 id=$2; shift 2
    OUT=$(cd "$wd" && CLAUDE_CODE_SESSION_ID=$id bash "$PS/coordinate-open.sh" --plugin-root "$PR" "$@" "$T/args.json" 2> "$T/open.err"); ORC=$?
}
oline() { printf '%s\n' "$OUT" | sed -n "s/^$1=//p"; }

if ! needs_takeover "13: the four director starts"; then
    :
else
    export CLAUDE_CODE_SESSION_ID=$DS_A
    db '.prs = [] | .fail = []'
    db '.branches["acme/widgets"].main //= "5555555555555555555555555555555555555555"'
    seed_roadmap dstart
    seed_record dstart "$(record_json roadmap dstart)"
    as_role dstart director
    # ---- new
    if OPEN_ROLE=director open_run dstart && [ "$(at)" = reconcile ]; then
        DA=$S
        eq "13 new: no Director start entry yet" "" "$(last_start)"
        NOW=$(stamp_now)
        write_as_agent alignment-read.sh
        eq "13 new: alignment-read.sh with no --since reads" 0 $?
        eq "13 new: nothing merged, held or missing" "0 0 0" "$(jq -r '"\(.merges | length) \(.holds | length) \(.gaps | length)"' "$T/w.out")"
        write_start "$NOW"
        eq "13 new: the first Director start entry is written" "0 $NOW" "$? $(last_start)"
        START=$NOW
        eq "13 new: then reconciled, to pick" pick "$(at --with-data '{"reconciled":"reported"}')"
        eq "13 new: on to wait" wait "$(at --with-data '{"choice":"hold"}')"
        sleep 1
        plant 20
        sleep 1
        # ---- resume
        if OPEN_ROLE=director open_run dstart && [ "$S" = "$DA" ]; then
            grep -qx 'resumed=1' <<< "$OPEN_OUT" && ok "13 resume: the start resumes A" || bad "13 resume: the start resumes A" "$OPEN_OUT"
            a_start resume "$START" 20 ""
            sleep 1
            plant 30
            sleep 1
            # ---- takeover
            printf '["docs/roadmaps/ROADMAP-dstart.md","--role","director"]' > "$T/args.json"
            ds_open "$T/ds2" "$DS_B"
            eq "13 takeover: B continues A" "0 continued $DA" "$ORC $(oline outcome) $(oline predecessor)"
            DB=$(oline session); S=$DB; WD=$T/ds2
            export CLAUDE_CODE_SESSION_ID=$DS_B
            if [ -n "$DB" ] && to_reconcile; then
                ADIR=$(koto session dir "$DA")
                mv "$ADIR" "$T/ds-a-aside"
                a_start takeover "$START" 30 "$DA"
                mv "$T/ds-a-aside" "$ADIR"
                tell_all || bad "13 takeover: B tells its workers" "$(cat "$T/w.err")"
                tick --with-data '{"reconciled":"reported"}' > "$T/rec-tick.json"
                eq "13 takeover: then reconciled, to pick" pick "$(jq -r '.state // empty' "$T/rec-tick.json")"
                [ "$(jq -r '.state // empty' "$T/rec-tick.json")" = pick ] || jq -c '.blocking_conditions // .' "$T/rec-tick.json" | cut -c1-1500
                eq "13 takeover: on to wait" wait "$(at --with-data '{"choice":"hold"}')"
                sleep 1
                plant 40
                sleep 1
                # ---- successor
                jq -nc '{topic: "dstart-successor-1", authority: "You are working for the owner on acme/widgets.",
                    goal: "Continue this roadmap from where its record stands.",
                    checkpoints: ["The run is taken over and its first reconcile is reported."],
                    acceptance: ["The first report names this run."]}' > "$T/succ.json"
                (cd "$WD" && koto context add "$S" successor_input.json --from-file "$T/succ.json" > /dev/null)
                : > "$WD/.niwa/workspace.toml"
                (cd "$WD" && PATH="$NS:$PATH" NIWA="$NS/niwa" bash "$PS/dispatch-worker.sh" --session "$S" --successor > "$T/succ.out" 2> "$T/succ.err"); SRC=$?
                rm -f "$WD/.niwa/workspace.toml"
                eq "13 successor: B dispatches its successor" 0 "$SRC"
                grep '^Run `/shirabe:coordinate ' "$WD/.niwa/dispatch-briefs/dstart-successor-1.md" \
                    | sed -e 's/^Run `\/shirabe:coordinate //' -e 's/` in .*$//' | jq -R -c 'split(" ")' > "$T/args.json"
                ds_open "$T/ds3" "$DS_C" --dispatched-by "$DB"
                eq "13 successor: C continues B" "0 continued $DB" "$ORC $(oline outcome) $(oline predecessor)"
                DC=$(oline session); S=$DC; WD=$T/ds3
                export CLAUDE_CODE_SESSION_ID=$DS_C
                if [ -n "$DC" ] && to_reconcile; then
                    BDIR=$(koto session dir "$DB")
                    mv "$BDIR" "$T/ds-b-aside"
                    a_start successor "$START" 40 "$DB"
                    mv "$T/ds-b-aside" "$BDIR"
                    eq "13 successor: the carried record holds every start's entry" 4 \
                        "$( (cd "$WD" && bash "$PS/state-entry.sh" --session "$S" --list) | jq '[.[] | select(.text | startswith("Director start: "))] | length')"
                else
                    bad "13 successor: C reaches its first reconcile" "$OUT $(cat "$T/open.err" "$T/succ.err" "$T/tick.err" 2>/dev/null)"
                fi
            else
                bad "13 takeover: B reaches its first reconcile" "$OUT $(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
            fi
        else
            bad "13 resume: the start resumes A" "$OPEN_OUT $(cat "$T/open.err")"
        fi
    else
        bad "13 new: reach reconcile as a director" "$(cat "$T/open.err" "$T/tick.err" 2>/dev/null)"
    fi
    unset CLAUDE_CODE_SESSION_ID
fi

echo
echo "alignment_engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
