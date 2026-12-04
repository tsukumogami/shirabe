#!/usr/bin/env bash
# alignment_engine_test.sh -- the director's alignment gate and the manager's
# copy of a hold, through the shipped coordinate.md on real koto, from
# sessions coordinate-open.sh opens, against the testdata/gh stand-in
# (docs/plans/PLAN-director-alignment-review.md, Step 5's Check). Shares the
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
#      report, to a land permit at the new head;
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
    # A director's address as reports-to is sourced as the handover gate's
    # own fix names it, since this start has no dispatch link.
    if [ -n "${3-}" ]; then
        write_as_agent state-stored-set.sh --run reports-to "$3" \
            --inferred "Report to coord-test: named by the director that dispatched this lane" --by coord-test || return 1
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
    land_row "$MOVED" > "$T/row.json"
    write_as_agent state-holding.sh --topic feat-1 --row-file "$T/row.json"
    eq "4: the lift message is a director-hold event, to director_hold" director_hold \
        "$(at --with-data "$(jq -nc --rawfile m "$T/lift-message.txt" '{event: "director-hold", message: $m, from: "coord-test", unit: "feat-1"}')")"
    SEQ=$(bash "$PS/coord-log.sh" evidence --session "$S" --state wait --where event=director-hold | jq -r .seq)
    write_as_agent alignment-call.sh --copy --lift --message-file "$T/lift-message.txt" --event "$SEQ" --from coord-test
    eq "4: the lift is applied to the copy" 0 $?
    eq "4: the manager's copy reads lifted" 1 \
        "$(live_body | jq '[(.holds // [])[] | select((.hold | startswith("align-widgets-12-")) and .lifted != "")] | length')"
    W0=$(entered wait)
    eq "4: reverify runs verify with no fresh report" verify "$(at --with-data '{"copied":"reverify","rationale":"lifted: fits at the new head"}')"
    eq "4: wait is not entered between the lift and verify" "$W0" "$(entered wait)"
    eq "4: the manager's land check reports a posture token, to goal_fit" goal_fit \
        "$(at --with-data '{"predicted":"recorded","prediction":"every job green"}')"
    case "$(land_cap)" in
        "permit 12 $MOVED "*) ok "4: LAND is the sealed permit at the new head" ;;
        *) bad "4: LAND is the sealed permit at the new head" "$(land_cap) $(jq -sc '[.[] | select(.type == "transitioned" or .type == "directed_transition") | "\(.payload.from)>\(.payload.to)"] | .[-6:]' "$(logf)") $(bash "$PS/coord-log.sh" capture --session "$S" --name VERIFIED) $(jq -sc '[.[] | select(.type | test("gate|action"))] | .[-3:] | map(.payload) ' "$(logf)" | cut -c1-1500)" ;;
    esac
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
    eq "5: no call (a source unreadable) is classified blocked, to surface" surface "$(at --with-data '{"classification":"blocked"}')"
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
    eq "5: passing, blocked goes to surface" surface "$(at --with-data '{"classification":"blocked"}')"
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
    eq "6 failed lift: blocked goes to surface" surface "$(at --with-data '{"classification":"blocked"}')"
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
    eq "6 unreadable head: blocked goes to surface" surface "$(at --with-data '{"classification":"blocked"}')"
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
- An operator curls the host's public name and gets a 200.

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

echo
echo "alignment_engine: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
