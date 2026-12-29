#!/usr/bin/env bash
# coordinate-template-structure_engine_test.sh -- guarantees over coordinate.md,
# checked on the compiled template (koto template compile) and its source.
#
# Proves the check-state contract holds for every state with a default action:
# no accepts block (evidence can't skip the read), no polling or confirmation,
# every gate overridable: false, the only command gate is coord-verdict.sh over
# the state's own capture (save the informational cut_capture_loop,
# cut_capture_takeover and cut_capture_close gates, pinned below), and a
# context gate appears only on a decider
# input's key (context-exists), or on coord/pick.json, the facts pick_facts
# cuts the pick decider's input, coord/pick_slice.json, from. One command gate
# reads another state's capture on purpose:
# report_questions' report_holding re-reads report_facts' sealed verdict, the
# one report_facts routed on, to send a report with no questions on to
# classification only when it had a holding. Also: the design's decision
# states and edges exist; no cycle is made of check states only; the state set is the design's; no write script
# (state-open, state-write, state-holding, land-merge, merge-exec)
# appears in any default action or gate; no directive names
# merge-exec.sh; no check script calls `gh api` without --method GET (GraphQL
# queries aside) or sends a GraphQL mutation; nothing says the human merges;
# every reference file is named by a state; the three deciders are declared
# with their inputs gated; teardown takes `removed` and `stopped` to
# teardown_handoff. The GitHub record is gone
# (docs/designs/current/DESIGN-coordinator-record-teardown.md): no STORE
# variable, no move, predecessor close-out or rotation close-out state, a
# rotation's end (pick_facts's rotation-over and the hub's `end`) goes straight
# to rotation_end, and a roadmap's close ends the run with nothing to close.
# Every state-entry.sh call the templates, SKILL.md or the references give
# with an outward kind passes --on, which state-entry.sh requires. The Run
# `role` row is built only by state-stored-set.sh and state-open.sh's seed and
# --carry --role, a fixture script that builds it failing; its readers are an
# allow-list (the writers, state-handover.sh, coordinate-open.sh,
# coordinate-report.sh, the record line's reader, and dispatch-worker.sh's
# successor_inputs, a fixture adding a read to its input_role, its
# resolve_grant or a function that one calls failing) over three read forms
# (state-read.sh --run, `role` used as a Run key, a direct record/run read),
# with the scripts that read the Run section or the record at the branch base
# listed for a direct record/run read, an entry naming a function for a script
# with two paths, and fixtures adding each form failing; and no script passes
# --role to niwa dispatch. The reconcile directive's no-role fill (the
# opener's role= or one ask with no recommendation, never inferred) and its
# no-reports-to fill for a start given --dispatched-by sit in the reconcile
# state's directive and in no other state's text, and that directive closes
# every handover gap before it prints the first report with
# reconcile-report-get.sh --md, and submits reconciled: reported after both
# (Decision 3), all but carry-unacknowledged, which it names before the --md
# call and whose go-ahead it records, checking again, after the report and
# before the submit (Decision 6). A misbehavior finding's route: wait's
# misbehavior edge writes finding, finding_input, finding_topic and
# finding_ref; finding_facts routes each verdict along the design's table;
# the five finding write states accept exactly the design's values, and
# every edge out of them clears finding_input.
#
# Needs koto (to compile) and jq; SKIPs without koto, which
# run-tests.sh --engine turns into a failure.
set -uo pipefail
. "$(dirname "$0")/../../../scripts/lib/koto-test-guard.sh" || exit 1
HERE=$(cd "$(dirname "$0")" && pwd)
# COORD_STRUCTURE_TPL points the checks at another copy of the template, to
# show a new check failing on an older revision.
TPL="${COORD_STRUCTURE_TPL:-$HERE/../koto-templates/coordinate.md}"
for b in koto jq; do command -v "$b" >/dev/null 2>&1 || suite_skip "$b not on PATH"; done
PASS=0 FAIL=0
pass() { PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL %s\n     %s\n' "$1" "${2-}"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/coord-structure.XXXXXX") || exit 1; ktg_on_exit 'rm -rf "$T"'
export HOME="$T/home"; mkdir -p "$HOME"
J=$(koto template compile "$TPL" 2>/dev/null) || { echo "FAIL: coordinate.md does not compile"; exit 1; }

WANT="align_call ask_up checks_facts checks_notify classify_report decision_answer decision_apply decision_carry decision_evidence decision_next decision_open decision_raise decision_redirect decision_redirect_send decision_reply decision_reply_send decision_take decision_verdict decision_withdraw decision_withdraw_send deferral_dispose destroy director_hold dispatch dispatch_check done done_declined done_handed_over done_not_active done_stopped done_succeeded escalate escalate_send failure finding_ask finding_close finding_facts finding_judge finding_open finding_trace goal_fit land land_merge leg_pick leg_spent merge_confirm merged_facts milestone_reopen milestone_verdict off_path_facts origin_hold pick pick_facts pick_unread posture_ask predecessor_carry quiet_check rebrief rebrief_record reconcile reconcile_pass record record_conflict record_find record_open release_milestone release_roadmap_declined release_roadmap_handed_over release_roadmap_stopped report_facts report_link report_questions resume_read roadmap_blocked roadmap_close roadmap_close_step roadmap_hand_back roadmap_held_blocked roadmap_held_check roadmap_held_close roadmap_held_take roadmap_status rotation_end start start_posture status_message surface surface_check take_milestone take_milestone_write take_report take_roadmap take_roadmap_write teardown teardown_confirm teardown_defect teardown_handoff verified_confirm verify verify_board wait wait_leg"
GOT=$(jq -r '.states | keys[]' "$J" | sort | tr '\n' ' ' | sed 's/ $//')
[ "$GOT" = "$WANT" ] && pass "the state set is the design's" || fail "the state set is the design's" "$(diff <(echo "$WANT" | tr ' ' '\n') <(echo "$GOT" | tr ' ' '\n'))"

# The resume read (docs/designs/current/DESIGN-coordinator-authority-on-resume.md,
# Decision 1): every wait edge goes to resume_read, writing the event it
# matched as resume_event (the failure edge also its unit as resume_unit), and
# keeps its own when and assignments. resume_read has no accepts; its action
# is authority-refresh.sh --session over its own session, the one read; its
# gates are resume_route (resume-route.sh over its own session) and
# successor_kept. For every wait edge, resume_read has exactly one arm to that
# edge's old target: the code resume-route.sh exits for the edge's event (run
# here against a koto stand-in holding what the edge writes), with the edge's
# variable conditions and gates and no others. The one arm left over is a
# failure with a blank unit, back to wait. A missing arm would hold a run at
# resume_read with no evidence to give, so a template with one arm dropped
# fails the check. JH is the template with each wait edge resolved to its
# arm's target, the assignments resume_read routes on dropped and resume_read
# removed: the checks below that are about where an event goes read it.
mkdir -p "$T/rr"
cat > "$T/rr/koto" <<KEOF
#!/usr/bin/env bash
case "\$1 \$2" in
    "context get") [ -f "$T/rr/key-\$4" ] && cat "$T/rr/key-\$4" && exit 0; exit 1 ;;
    "context exists") [ -f "$T/rr/key-\$4" ] ;;
    *) exit 9 ;;
esac
KEOF
chmod +x "$T/rr/koto"
# rr_code <event> [unit]: resume-route.sh's exit for what a wait edge writes.
rr_code() {
    rm -f "$T/rr/key-"*
    printf '%s' "$1" > "$T/rr/key-resume_event"
    [ $# -lt 2 ] || printf '%s' "$2" > "$T/rr/key-resume_unit"
    KOTO_BIN="$T/rr/koto" bash "$HERE/resume-route.sh" --session coord-structure-test 2>/dev/null
    echo $?
}
RRCODES=$(jq -r '.states.wait.accepts.event.values[]' "$J" | while read -r ev; do
    printf '{"event":"%s","code":%s}\n' "$ev" "$(rr_code "$ev" unit-a)"
done | jq -sc 'map({key: .event, value: .code}) | from_entries')
RRBLANK=$(rr_code failure " ")
# rr_check <compiled>: one line per way the hub and resume_read disagree.
rr_check() {
    jq -r --argjson c "$RRCODES" --argjson blank "$RRBLANK" '
        .states.resume_read as $rr
        | [.states.wait.transitions[] | . as $w
            | ($w.when | with_entries(select(.key | test("^(vars|gates)\\.")))) as $cond
            | [$rr.transitions | to_entries[]
                | select(.value.when["gates.resume_route.exit_code"] == $c[$w.when.event]
                         and ((.value.when | del(.["gates.resume_route.exit_code"])) == $cond))] as $m
            | {w: $w, m: $m}] as $pairs
        | ($pairs | map(.m[].key)) as $used
        | (if $rr == null then "resume_read: missing" else empty end),
          (if ($rr.accepts // null) != null then "resume_read: has accepts" else empty end),
          (if $rr.default_action.command != "\"{{PLUGIN_ROOT}}/skills/coordinate/scripts/authority-refresh.sh\" --session \"{{SESSION_NAME}}\"" then "resume_read: its action is not authority-refresh.sh --session" else empty end),
          (if ($rr.default_action.polling // null) != null or ($rr.default_action.requires_confirmation // false) then "resume_read: polls or confirms" else empty end),
          (if (($rr.gates // {}) | keys) != ["resume_route", "successor_kept"] then "resume_read: gates other than resume_route and successor_kept" else empty end),
          (if $rr.gates.resume_route.command != "\"{{PLUGIN_ROOT}}/skills/coordinate/scripts/resume-route.sh\" --session \"{{SESSION_NAME}}\"" then "resume_read: resume_route is not resume-route.sh --session" else empty end),
          ($pairs[] | .w as $w
            | (if $w.target != "resume_read" then "wait \($w.when.event) -> \($w.target): not to resume_read" else empty end),
              (if ($w.context_assignments.resume_event // null) != $w.when.event then "wait \($w.when.event): resume_event is not its event" else empty end),
              (if $w.when.event == "failure" and ($w.context_assignments.resume_unit // null) != "${evidence.unit}" then "wait failure: resume_unit is not its unit" else empty end),
              (if ($c[$w.when.event] // 3) < 10 then "wait \($w.when.event): resume-route.sh gives it no code" else empty end),
              (if (.m | length) != 1 then "wait \($w.when.event) \($w.when | tojson): \(.m | length) resume_read arms, not one" else empty end)),
          ($rr.transitions | to_entries[] | select(.key as $k | $used | index($k) | not)
            | select((.value.target == "wait" and .value.when == {"gates.resume_route.exit_code": $blank}) | not)
            | "resume_read -> \(.value.target) \(.value.when | tojson): no wait edge"),
          (if $blank < 10 or $blank == $c.failure then "resume-route.sh: a failure with a blank unit has no code of its own" else empty end),
          (if [$rr.transitions[] | select(.target == "wait")] != [{target: "wait", when: {"gates.resume_route.exit_code": $blank}}] then "resume_read: back to wait other than on a blank failure" else empty end)' "$1"
}
RRBAD=$(rr_check "$J"); RRRC=$?
[ "$RRRC" -eq 0 ] && [ -z "$RRBAD" ] && pass "every wait edge goes through resume_read to its own handler, with its own conditions and gates" \
    || fail "every wait edge goes through resume_read to its own handler, with its own conditions and gates" "rc=$RRRC $RRBAD"
jq '.states.resume_read.transitions |= map(select(.target != "leg_pick"))' "$J" > "$T/rr-missing.json"
[ -n "$(rr_check "$T/rr-missing.json")" ] && pass "  ... and the check fails a template whose resume_read lacks the leg arm" \
    || fail "  ... and the check fails a template whose resume_read lacks the leg arm"
jq '(.states.resume_read.transitions[] | select(.target == "done_succeeded") | .when) |= del(.["gates.successor_kept.exists"])
    | .states.resume_read.transitions |= map(select(.target != "release_roadmap_stopped"))' "$J" > "$T/rr-gate.json"
[ -n "$(rr_check "$T/rr-gate.json")" ] && pass "  ... and one whose end arm drops the successor_kept gate" \
    || fail "  ... and one whose end arm drops the successor_kept gate"
JH="$T/hub.json"
jq --argjson c "$RRCODES" '
    .states.resume_read as $rr
    | .states.wait.transitions |= map(. as $w
        | ($w.when | with_entries(select(.key | test("^(vars|gates)\\.")))) as $cond
        | .target = ([$rr.transitions[] | select(.when["gates.resume_route.exit_code"] == $c[$w.when.event]
                       and ((.when | del(.["gates.resume_route.exit_code"])) == $cond)) | .target] | if length == 1 then .[0] else "unresolved" end)
        | .context_assignments |= del(.resume_event, .resume_unit)
        | if .context_assignments == {} then del(.context_assignments) else . end)
    | del(.states.resume_read)' "$J" > "$JH" || { echo "FAIL: the hub couldn't be resolved"; exit 1; }

# The GitHub record's states and its store choice are gone, and a rotation's
# end and a roadmap's close no longer pass through a close-out on GitHub.
# A close comes seven times, once for each code cut_capture_close can end with
# (0, -1, 1, 126, 127, 137 and 143), all ending the run as closed, and seven
# more ending it handed_over when the run kept a successor it dispatched.
GONE=$(jq -r '[(.states | keys[] | select(test("^(record_move|predecessor_(handoff|close|step|done|handed_over)|rotation_(close|step|done))$"))),
               (.variables // {} | keys[] | select(. == "STORE"))] | .[]' "$J")
[ -z "$GONE" ] && pass "no GitHub record state or STORE variable is declared" || fail "no GitHub record state or STORE variable is declared" "$GONE"
jq -e '([.states.pick_facts.transitions[] | select(.when["gates.pick_facts_verdict.exit_code"] == 32) | .target] == ["rotation_end"])
       and ([.states.wait.transitions[] | select(.when.event == "end" and .when["vars.DISCIPLINE"].is_set == true) | .target] == ["rotation_end"])
       and ([.states.record_find.transitions[] | .when["gates.record_find_verdict.exit_code"] | select(. == 17 or . == 18 or . == 19)] == [])
       and ([.states.roadmap_close_step.transitions[] | select(.when.step == "closed") | [.target, .context_assignments.outcome]] == [range(7) | ["done", "closed"]] + [range(7) | ["done_succeeded", "handed_over"]])' "$JH" >/dev/null \
    && pass "a rotation's end goes straight to rotation_end and a roadmap's close ends the run" \
    || fail "a rotation's end goes straight to rotation_end and a roadmap's close ends the run"

# The dispatch path's three action states keep their own contract, checked in
# DISPATCH below: leg_pick routes on a context-matches gate over the
# wait_target its own action writes; wait_leg reads one leg through a
# request-leg gate and accepts rescan or back while the leg is open, so the
# hub is never held by one worker. origin_hold records a
# leg's origin with its action and waits on the owner's answer through
# origin-hold.sh answer, accepting the raised question's identity
# (shirabe#2682).
DISPATCH_STATES='["leg_pick","wait_leg","origin_hold","resume_read"]'
BADCHECK=$(jq -r --argjson skip "$DISPATCH_STATES" '.states | to_entries[] | select(.value.default_action != null) | select(.key as $k | ($skip | index($k)) | not) | .key as $s | .value as $v
  | [ (if $v.accepts != null then "\($s): has accepts" else empty end),
      (if ($v.default_action.polling // null) != null then "\($s): polls" else empty end),
      (if ($v.default_action.requires_confirmation // false) then "\($s): requires confirmation" else empty end),
      (($v.default_action.capture_stdout_as // "") as $cap
        | ($v.gates // {}) | to_entries[]
        | if .value.overridable != false then "\($s).\(.key): overridable"
          elif $s == "report_questions" and .key == "report_holding" then
            (if (.value.command | test("coord-verdict\\.sh\" --session \"\\{\\{SESSION_NAME\\}\\}\" --state report_facts --capture \"\\{\\{REPORT\\}\\}\"")) then empty
             else "\($s).\(.key): not coord-verdict over report_facts\u0027 capture" end)
          elif (.key | test("^cut_capture_(loop|takeover|close)$")) then
            (if .value.type == "command" and (.value.command | test("^\"\\{\\{PLUGIN_ROOT\\}\\}/skills/coordinate/scripts/cut-capture\\.sh\" gate --session \"\\{\\{SESSION_NAME\\}\\}\"( --capture (takeover|close))?$")) then empty
             else "\($s).\(.key): not cut-capture.sh gate over its own session" end)
          elif .value.type == "command" and ((.value.command | test("coord-verdict\\.sh\" --session \"\\{\\{SESSION_NAME\\}\\}\" --state " + $s + " --capture \"\\{\\{" + $cap + "\\}\\}\"")) | not) then "\($s).\(.key): not coord-verdict over its own capture"
          elif .value.type == "context-matches" then "\($s).\(.key): a context-matches gate"
          elif .value.type == "context-exists" and ((.value.key | test("^coord/(pick|pick_slice|report|decision)\\.json$")) | not) then "\($s).\(.key): a context gate that is not a decider input"
          else empty end) ] | .[]' "$J")
[ -z "$BADCHECK" ] && pass "every check state keeps the contract" || fail "every check state keeps the contract" "$BADCHECK"

# The cut capture gates are informational: cut_capture_loop sits on exactly
# the two loop read states, cut_capture_takeover on reconcile_pass (a
# takeover's handover) and cut_capture_close on the two end states
# (rotation_end and roadmap_close_step, a finish), each named for the capture
# it carries, and none can move a run. Each capture has its own gate name
# because scripts/validate-template-mermaid.sh check 4 holds one gate name to
# one command within a template too. Only roadmap_close_step, whose only gate it is,
# reads it, because koto refuses a state none of whose gates a transition
# routes on (short of --allow-legacy-gates, which would make the capture a
# pass/block gate). koto 0.44.1 has no catch-all match, so there each step's
# transition comes once per code the gate can end with: 0 (the script always
# exits 0), -1 (koto: timed out, not waited on, not spawned), 1 (koto: the
# shell killed by a signal), 126 and 127 (the shell: the script can't start),
# 137 and 143 (the shell: the script killed by SIGKILL or SIGTERM), each copy
# with the same target, evidence and assignments, so every outcome lands in
# the same place.
# In every other state that carries it, another gate is routed and no
# transition reads it.
CUTGATE=$(jq -r '[.states | to_entries[] | .key as $s | (.value.gates // {}) | keys[] | select(startswith("cut_capture")) | "\($s):\(.)"] | sort | join(" ")' "$J")
[ "$CUTGATE" = "pick_facts:cut_capture_loop reconcile_pass:cut_capture_takeover roadmap_close_step:cut_capture_close rotation_end:cut_capture_close take_report:cut_capture_loop" ] \
    && pass "cut_capture_loop sits on pick_facts and take_report, cut_capture_takeover on reconcile_pass, cut_capture_close on rotation_end and roadmap_close_step, and nowhere else" \
    || fail "cut_capture_loop sits on pick_facts and take_report, cut_capture_takeover on reconcile_pass, cut_capture_close on rotation_end and roadmap_close_step, and nowhere else" "$CUTGATE"
CUTMODE=$(jq -r '[.states | to_entries[] | .key as $s | (.value.gates // {}) | to_entries[] | select(.key | startswith("cut_capture")) | .key as $g | .value
    | ([.command | capture("--capture (?<m>[a-z]+)$") | .m][0] // "loop") as $m
    | "\($s):\(if .overridable == false then "" else "overridable," end)\($m)\(if $g == "cut_capture_" + $m then "" else ",named-" + $g end)"] | sort | join(" ")' "$J")
[ "$CUTMODE" = "pick_facts:loop reconcile_pass:takeover roadmap_close_step:close rotation_end:close take_report:loop" ] \
    && pass "each cut capture gate is overridable: false and carries the capture it is named for" \
    || fail "each cut capture gate is overridable: false and carries the capture it is named for" "$CUTMODE"
CUTREAD=$(jq -r '[.states | to_entries[] | .key as $s | (.value.transitions // [])[] | select((.when // {}) | keys | any(startswith("gates.cut_capture"))) | $s] | join(" ")' "$J")
[ "$CUTREAD" = "$(printf 'roadmap_close_step %.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 | sed 's/ $//')" ] \
    && pass "only roadmap_close_step's twenty-one transitions read cut_capture_close" \
    || fail "only roadmap_close_step's twenty-one transitions read cut_capture_close" "$CUTREAD"
# Each transition, with its cut_capture_close read taken out, appears exactly seven
# times, once per code, and the state reads nothing else of it.
CUTPAIR=$(jq -r '.states.roadmap_close_step.transitions as $t
    | ([$t[] | (.when // {}) | to_entries[] | select(.key | startswith("gates.cut_capture")) | "\(.key)=\(.value)"] | sort | unique | join(" ")) as $reads
    | ([$t[] | {target, when: ((.when // {}) | with_entries(select(.key | startswith("gates.cut_capture") | not))), context_assignments}]
       | group_by(.) | map(length) | unique | join(" ")) as $groups
    | ([$t[] | (.when // {})["gates.cut_capture_close.exit_code"]] | group_by(.) | map(length) | join(" ")) as $codes
    | "\($reads)|\($groups)|\($codes)"' "$J")
[ "$CUTPAIR" = "gates.cut_capture_close.exit_code=-1 gates.cut_capture_close.exit_code=0 gates.cut_capture_close.exit_code=1 gates.cut_capture_close.exit_code=126 gates.cut_capture_close.exit_code=127 gates.cut_capture_close.exit_code=137 gates.cut_capture_close.exit_code=143|7|3 3 3 3 3 3 3" ] \
    && pass "  ... each step read on 0, -1, 1, 126, 127, 137 and 143 with the same target, evidence and assignments" \
    || fail "  ... each step read on 0, -1, 1, 126, 127, 137 and 143 with the same target, evidence and assignments" "$CUTPAIR"
# Exactly: the state has twenty-one transitions, every one reads
# cut_capture_close, and each target's seven read the seven codes, one each.
CUTTWIN=$(jq -r '.states.roadmap_close_step.transitions
    | "\(length)|" + ([group_by(.target)[] | "\(.[0].target):\([.[] | (.when // {})["gates.cut_capture_close.exit_code"]] | sort | map(tostring) | join(","))"] | join(" "))' "$J")
[ "$CUTTWIN" = "21|done:-1,0,1,126,127,137,143 done_succeeded:-1,0,1,126,127,137,143 roadmap_hand_back:-1,0,1,126,127,137,143" ] \
    && pass "  ... the twenty-one are done, done_succeeded and roadmap_hand_back (the hand-back's gate before release_roadmap_handed_over), each on 0, -1, 1, 126, 127, 137 and 143 once" \
    || fail "  ... the twenty-one are done, done_succeeded and roadmap_hand_back (the hand-back's gate before release_roadmap_handed_over), each on 0, -1, 1, 126, 127, 137 and 143 once" "$CUTTWIN"

# The dispatch path's action states: no polling or confirmation, every gate
# overridable: false, and each gate the one the design names.
DISPATCH=$(jq -r '.states as $st
  | [ (if ($st.leg_pick.gates.leg_target.type != "context-matches" or $st.leg_pick.gates.leg_target.key != "wait_target") then "leg_pick: not leg_target over wait_target" else empty end),
      (if $st.leg_pick.accepts != null then "leg_pick: has accepts" else empty end),
      (if $st.wait_leg.gates.leg_result.type != "request-leg" then "wait_leg: not a request-leg gate" else empty end),
      (if (($st.wait_leg.accepts // {}) | keys) != ["watch"] then "wait_leg: accepts more than watch" else empty end),
      (if ($st.wait_leg.gates.leg_origin.command | test("leg-origin\\.sh\" \"\\{\\{SESSION_NAME\\}\\}\" \"\\{\\{WAIT_REQ\\}\\}:\\{\\{WAIT_LEG\\}\\}\" --gate$") | not) then "wait_leg: not leg-origin.sh --gate over its own leg" else empty end),
      (if ([$st.wait_leg.transitions[] | select(.target == "take_report") | .when["gates.leg_origin.exit_code"]] != [0]) then "wait_leg: take_report not only on a confirmed origin" else empty end),
      (if ([$st.wait_leg.transitions[] | select(.target == "origin_hold") | .when["gates.leg_origin.exit_code"]] | sort) != [2,3,4] then "wait_leg: origin_hold not on unreadable, unchecked and not confirmed" else empty end),
      (if ($st.origin_hold.gates.origin_answer.command | test("origin-hold\\.sh\" answer --session \"\\{\\{SESSION_NAME\\}\\}\"$") | not) then "origin_hold: not origin-hold.sh answer" else empty end),
      (if (($st.origin_hold.accepts // {}) | keys) != ["owner","question"] then "origin_hold: accepts other than owner and question" else empty end),
      (if ([$st.take_report.transitions[] | select(.when["gates.report_source_ok.exit_code"] == 4)
            | [.target, .when["gates.report_present.matches"], (.when.withdrawn // null), (.context_assignments // {})]]
           != [["report_facts", true, null, {"report_source": "progress"}], ["wait", false, "withdrawn", {"worker_report": "", "report_topic": ""}]])
          then "take_report: a message on a spent leg (exit 4) not to report_facts as progress with text, withdrawn to wait without" else empty end),
      (if ([$st.take_report.transitions[] | select(.when["gates.report_source_ok.exit_code"] == 5)
            | [.target, .when["gates.report_present.matches"], (.when.withdrawn // null), (.context_assignments // null)]]
           != [["origin_hold", true, null, null], ["wait", false, "withdrawn", {"worker_report": "", "report_topic": ""}]])
          then "take_report: a message whose request is not on this host (exit 5) not to origin_hold with text, withdrawn to wait without" else empty end),
      ($st | to_entries[] | select(.key == "leg_pick" or .key == "wait_leg" or .key == "origin_hold") | .key as $s | .value
        | (if (.default_action.polling // null) != null then "\($s): polls" else empty end),
          (if (.default_action.requires_confirmation // false) then "\($s): requires confirmation" else empty end),
          ((.gates // {}) | to_entries[] | select(.value.overridable != false) | "\($s).\(.key): overridable")) ] | .[]' "$J")
# DRC guards the check itself: a jq program that fails to run (a quote in a
# message ends it early) yields no lines, which would read as a pass.
DRC=$?
[ "$DRC" -eq 0 ] && [ -z "$DISPATCH" ] && pass "the dispatch path's action states keep theirs" || fail "the dispatch path's action states keep theirs" "rc=$DRC $DISPATCH"

# The teardown path (docs/designs/current/DESIGN-coordinator-teardown-question.md): the
# `teardown` state goes to teardown_handoff for stopped and removed, with no
# inventory or promote state in between; every refusal ends at teardown_defect
# and none at surface, handed_over or a reserved step; destroy routes each pass
# exit to a named state, with a gate on `destroyed` that holds while the row
# stands.
jq -e '(.states.teardown.accepts.teardown.values | index("removed")) != null
       and ([.states.teardown.transitions[] | select(.when.teardown == "stopped" or .when.teardown == "removed") | .target] == ["teardown_handoff","teardown_handoff"])
       and (.states | has("teardown_inventory") or has("promote") | not)
       and ([.states.teardown_handoff.transitions[] | select(.when["gates.handoff_verdict.exit_code"] == 201) | .target] == ["teardown_defect"])
       and ([.states.teardown_confirm.transitions[] | select(.when["gates.confirm_verdict.exit_code"] == 203) | .target] == ["teardown_defect"])
       and ([.states.teardown_defect.transitions[] | [.target, .when["gates.defect_verdict.exit_code"], .context_assignments.teardown_topic]] == [["record", 204, ""]])
       and ([.states.destroy.transitions[] | [.target, .when.destroyed]] == [["teardown_confirm","destroyed"],["record","live"],["record","kept"],["record","retry"],["teardown_defect","defect"]])
       and (.states.destroy.accepts.destroyed.values == ["destroyed","live","kept","retry","defect"])
       and ([.states.destroy.transitions[] | select(.when.destroyed == "destroyed") | .when["gates.row_gone.exit_code"]] == [0])
       and (.states.destroy.gates.row_gone.overridable == false)
       and (.states.destroy.gates.row_gone.command | test("teardown-row-gate\\.sh\" --session \"\\{\\{SESSION_NAME\\}\\}\"$"))
       and ([.states | to_entries[] | select(.key | test("^(teardown|destroy|teardown_handoff|teardown_confirm|teardown_defect)$")) | .value.transitions[] | select(.target == "surface" or .target == "handed_over")] | length == 0)' "$J" >/dev/null \
    && pass "teardown goes to the handoff; every refusal ends at teardown_defect; destroy routes each exit to a named state, destroyed behind the row gate" \
    || fail "teardown goes to the handoff; every refusal ends at teardown_defect; destroy routes each exit to a named state, destroyed behind the row gate"
jq -e '(.states.teardown.directive + .states.teardown.details | contains("`removed`"))
       and (.states.teardown_handoff.details | contains("removed yes"))
       and (.states.destroy.details | contains("removed yes"))' "$J" >/dev/null \
    && pass "the teardown, handoff and destroy directives explain removed" \
    || fail "the teardown, handoff and destroy directives explain removed"
# destroy orders its steps: clear a merged row's Pull request cell, then
# --retire, then submit destroyed; and it names the exit for each outcome.
jq -e '(.states.destroy.directive | test("clear the Pull request cell of a merged holding.*then remove the worker.s holding with\\s+`\"[^`]*state-holding\\.sh\" --session\\s+\"\\{\\{SESSION_NAME\\}\\}\" --topic <topic> --retire`, then submit `destroyed:\\s+destroyed`"; "p"))
       and (.states.destroy.directive | test("exit 3 \\(live\\).*exit 4 \\(kept\\).*exit 5 \\(retry\\).*any other exit"; "p"))
       and (.states.destroy.details | test("For any pass, removed\\s+or not, on `done` remove the\\s+holding row with `state-holding\\.sh --retire`"))' "$J" >/dev/null \
    && pass "destroy orders the cell, --retire, then destroyed, and names each pass exit" \
    || fail "destroy orders the cell, --retire, then destroyed, and names each pass exit"
# The teardown is not gated on the posture: the template has no posture
# teardown dimension and no --teardown-of read. (A session whose grant lacks
# the step still names `reserved-step teardown`; that is an authority need,
# not a removal's refusal, which ends at teardown_defect.)
jq -e '(.states.posture_ask.accepts | has("teardown") | not)
       and ([.states | to_entries[] | (.value | tostring)] | map(select(test("teardown-of|steps\\.teardown"))) | length == 0)' "$J" >/dev/null \
    && pass "the posture has no teardown dimension and nothing reads --teardown-of" \
    || fail "the posture has no teardown dimension and nothing reads --teardown-of"

# The design's decision states and changed edges, as from>to pairs.
EDGES='decision_next>decision_carry decision_next>decision_open decision_next>decision_answer
decision_next>decision_evidence decision_next>decision_raise decision_next>decision_withdraw
decision_next>decision_reply decision_next>decision_redirect decision_next>escalate
decision_next>decision_take decision_next>decision_verdict decision_next>classify_report
decision_next>pick_facts decision_carry>decision_next
decision_take>decision_next decision_verdict>decision_next escalate>escalate_send
escalate>record_conflict decision_withdraw>decision_withdraw_send decision_withdraw>record_conflict
decision_reply>decision_reply_send decision_reply>record_conflict decision_redirect>decision_redirect_send
decision_redirect>record_conflict escalate_send>decision_next escalate_send>decision_answer
decision_withdraw_send>decision_next decision_reply_send>decision_next decision_redirect_send>decision_next
report_questions>decision_open report_questions>classify_report report_questions>wait
report_questions>rebrief report_questions>surface decision_open>decision_next
decision_raise>decision_next decision_answer>decision_next decision_answer>decision_apply
decision_evidence>decision_next surface_check>wait surface_check>surface
wait>decision_answer wait>decision_evidence wait>decision_raise pick_facts>decision_next
roadmap_close>roadmap_blocked roadmap_blocked>wait report_facts>report_questions
failure>decision_raise surface>decision_raise surface>surface_check dispatch_check>decision_next
wait_leg>leg_spent leg_spent>record leg_spent>surface
wait_leg>origin_hold origin_hold>take_report origin_hold>leg_spent origin_hold>surface
roadmap_status>milestone_verdict milestone_verdict>record milestone_verdict>wait classify_report>roadmap_status
wait>milestone_reopen milestone_reopen>record milestone_reopen>wait
pick_facts>pick_unread pick_unread>wait'
MISSING=$(for e in $EDGES; do
    jq -e --arg f "${e%%>*}" --arg t "${e#*>}" 'any(.states[$f].transitions[]?; .target == $t)' "$JH" >/dev/null || echo "$e"
done)
[ -z "$MISSING" ] && pass "every decision state and edge the design names exists" || fail "every decision state and edge the design names exists" "$MISSING"
for e in report_facts\>classify_report report_facts\>wait failure\>wait; do
    jq -e --arg f "${e%%>*}" --arg t "${e#*>}" 'any(.states[$f].transitions[]?; .target == $t)' "$J" >/dev/null \
        && fail "the edge the design replaced is gone: $e" || pass "the edge the design replaced is gone: $e"
done
# A need never goes from surface to wait without surface_check, and a step is
# the session's own only on surface_check's fresh read: surface has no edge
# to wait at all, surface_check's own-step refusal (191) is its one way back
# there besides an accepted need (190), and classify_report's own_grant goes
# to surface_check, never straight to wait.
jq -e '[.states.surface.transitions[] | select(.target == "wait")] == []' "$J" >/dev/null \
    && pass "the edge the design replaced is gone: surface>wait" \
    || fail "the edge the design replaced is gone: surface>wait"
jq -e '[.states.surface_check.transitions[] | select(.target == "wait") | .when["gates.need_verdict.exit_code"]] | sort == [190, 191]' "$J" >/dev/null \
    && pass "surface_check goes to wait on an accepted need or its own-step refusal, and nothing else" \
    || fail "surface_check goes to wait on an accepted need or its own-step refusal, and nothing else"
jq -e '[.states.classify_report.transitions[] | select(.when.resolve == "own_grant") | .target] == ["surface_check"]' "$J" >/dev/null \
    && pass "own_grant goes to surface_check, where the fresh read decides" \
    || fail "own_grant goes to surface_check, where the fresh read decides"
# pick's two routes (shirabe#549, #550): a unit waiting on a person goes to
# decision_raise with the unit it parks and never to a dispatch, and a unit
# scoped alone is a dispatch like any other, its topic passed on.
jq -e '([.states.pick.transitions[] | select(.when.choice == "await_decision") | [.target, .when["evidence.unit"]]] == [["decision_raise", "present"]])
       and ([.states.pick.transitions[] | select(.when.choice == "scope") | [.target, .context_assignments.dispatch_topic]] == [["dispatch_check", "${evidence.unit}"]])' "$J" >/dev/null \
    && pass "pick parks a unit through decision_raise and dispatches a scope like any unit" \
    || fail "pick parks a unit through decision_raise and dispatches a scope like any unit"
# A checkpoint report (progress, 64) goes through report_questions like any
# report, so a question it asks is still read; from there it goes back to
# wait, never to classify_report or a re-brief (shirabe#491).
jq -e '(.states.report_facts.transitions | any(.target == "report_questions" and .when["gates.report_facts_verdict.exit_code"] == 64))
       and ([.states.report_questions.transitions[] | select(.when["gates.report_holding.exit_code"] == 64) | .target] | unique) == ["wait"]' "$J" >/dev/null \
    && pass "a checkpoint report is read for questions and goes back to wait" || fail "a checkpoint report is read for questions and goes back to wait"
# A report's pull request reaches its holding through report_link, and `done`
# reaches verify only with a pull request: report_pr reads report_facts' seal.
jq -e '(.states.report_facts.transitions | any(.target == "report_link" and .when["gates.report_facts_verdict.exit_code"] == 63))
       and (.states.wait.transitions | any(.target == "take_report" and .when.event == "progress"))
       and (.states.report_link.transitions | any(.target == "report_facts" and .when.linked == "written"))
       and .states.classify_report.gates.report_pr.overridable == false
       and (.states.classify_report.gates.report_pr.command | test("report-pr\\.sh\" --session"))
       and ([.states.classify_report.transitions[] | select(.when.classification == "done")
             | [.target, .when["gates.report_pr.exit_code"], (.when["vars.ROADMAP_FORM"] // null)]]
            == [["verify", 0, null], ["wait", 1, "feature"], ["roadmap_status", 1, "milestone"]])
       and ([.states.classify_report.transitions[] | select(.when["gates.report_pr.exit_code"] == 1) | .context_assignments]
            | length == 2 and all(. == {report_topic: "", worker_report: ""}))
       and (.states.verify_board.transitions | any(.target == "wait" and .when["gates.verify_board_verdict.exit_code"] == 77))
       and (.states.verify_board.transitions | any(.target == "wait" and .when["gates.verify_board_verdict.exit_code"] == 78))' "$JH" >/dev/null \
    && pass "report_link links a report's pull request; done needs one; verify_board leaves on no-pr" \
    || fail "report_link links a report's pull request; done needs one; verify_board leaves on no-pr"
# The verdict arm waits on the entry decision-next.sh writes, as pick waits on pick_input.
jq -e '.states.decision_next.gates.decision_input == {type: "context-exists", key: "coord/decision.json", overridable: false}
       and any(.states.decision_next.transitions[]; .target == "decision_verdict" and .when["gates.decision_input.exists"] == true)' "$J" >/dev/null \
    && pass "decision_next's verdict arm needs coord/decision.json" || fail "decision_next's verdict arm needs coord/decision.json"
# surface_check passes through to wait in the same tick, so the step that
# reports an accepted need must be in wait's own directive, the one shown.
jq -e '.states.surface_check.accepts == null and (.states.wait.directive | contains("coord/need.json") and contains("--blocked"))' "$J" >/dev/null \
    && pass "wait's directive says to report an accepted need, since surface_check is passed through" \
    || fail "wait's directive says to report an accepted need, since surface_check is passed through"
# The words surface_check routes a need by are the words the agent is told to
# act on: a dropped need is reported by no one (wait and surface both say so),
# a need for the person who started the run takes --root, and a merge, close
# or release goes to the dispatcher.
jq -e '(.states.wait.directive | contains("`dropped`") and contains("message the worker to go on"))
       and ((.states.surface.directive + (.states.surface.details // ""))
            | contains("`dropped`") and contains("for the person who started this run") and contains("`--root`")
              and test("a teardown\\s+goes there like a merge, close or release")
              and (contains("Only a root coordinator") | not))' "$J" >/dev/null \
    && pass "wait and surface word need routing as surface_check does: dropped, --root, a merge, close or release to the dispatcher" \
    || fail "wait and surface word need routing as surface_check does: dropped, --root, a merge, close or release to the dispatcher"
# The arms that reach decision_answer and decision_evidence need the fields
# state-decision.sh reads: koto has no conditional required, so the arm does.
jq -e '
  any(.states.wait.transitions[]; .target == "decision_answer" and .when.event == "answer"
      and .when["evidence.decision"] == "present" and .when["evidence.round"] == "present")
  and any(.states.wait.transitions[]; .target == "decision_evidence" and .when.event == "evidence"
      and .when["evidence.decision"] == "present")
  and any(.states.escalate_send.transitions[]; .target == "decision_answer" and .when.sent == "answered"
      and .when["evidence.decision"] == "present" and .when["evidence.round"] == "present")' "$JH" >/dev/null \
    && pass "an answer or evidence arm needs its decision (and round) present" \
    || fail "an answer or evidence arm needs its decision (and round) present"
# A reply and a redirect go to the entry's source, never to whatever report
# arrived last: a newer report can overwrite report_topic first.
for st in decision_reply_send decision_redirect_send; do
    jq -e --arg s "$st" '.states[$s].directive | test("to the entry.s source")' "$J" >/dev/null \
        && pass "$st sends to the entry's source" || fail "$st sends to the entry's source"
done
jq -e '.states.decision_redirect_send.details | contains("report_topic")' "$J" >/dev/null \
    && pass "decision_redirect_send warns off report_topic" || fail "decision_redirect_send warns off report_topic"
for w in answer evidence raise misbehavior; do
    jq -e --arg w "$w" '.states.wait.accepts.event.values | index($w)' "$J" >/dev/null && pass "wait takes the $w event" || fail "wait takes the $w event"
done

# A misbehavior finding (docs/designs/DESIGN-shirabe-finding-source-fix.md):
# wait's misbehavior edge writes the finding, the tick's one entry, the
# subject's topic and its ref; finding_facts is a check state like any other
# (BADCHECK above) and routes each verdict along the design's table; the five
# write states accept exactly the design's values, and every edge out of them
# clears finding_input, so an entry is acted on once.
jq -e '.states.wait.accepts.finding.field_type == "string" and .states.wait.accepts.ref.field_type == "string"
       and ([.states.wait.transitions[] | select(.when.event == "misbehavior") | [.target, .context_assignments]]
            == [["finding_facts", {finding: "${evidence.finding}", finding_input: "${evidence.report}",
                                   finding_topic: "${evidence.unit}", finding_ref: "${evidence.ref}"}]])' "$JH" >/dev/null \
    && pass "wait's misbehavior edge assigns finding, finding_input, finding_topic and finding_ref" \
    || fail "wait's misbehavior edge assigns finding, finding_input, finding_topic and finding_ref" \
        "$(jq -c '[.states.wait.transitions[] | select(.when.event == "misbehavior")]' "$J")"
FROUTES='220 finding_open
221 finding_ask
222 wait
223 finding_trace
224 finding_trace
225 wait
226 finding_close
227 finding_close
228 wait
229 finding_trace
230 finding_ask
231 finding_judge
62 wait
172 wait'
GOTR=$(jq -r '.states.finding_facts.transitions[] | "\(.when["gates.finding_facts_verdict.exit_code"]) \(.target)"' "$J")
[ "$GOTR" = "$FROUTES" ] && pass "finding_facts routes each verdict along the design's table" \
    || fail "finding_facts routes each verdict along the design's table" "$(diff <(echo "$FROUTES") <(echo "$GOTR"))"
jq -e '.states.finding_facts.accepts == null
       and (.states.finding_facts.default_action.command | test("/skills/coordinate/scripts/finding-facts\\.sh\" --session \"\\{\\{SESSION_NAME\\}\\}\"$"))
       and .states.finding_facts.default_action.capture_stdout_as == "FINDING_FACTS"
       and (.states.finding_facts.gates | keys) == ["finding_facts_verdict"]' "$J" >/dev/null \
    && pass "finding_facts runs finding-facts.sh and has one gate, its verdict" \
    || fail "finding_facts runs finding-facts.sh and has one gate, its verdict"
jq -e '.states.finding_open.accepts.opened.values == ["filed", "queued", "refused"]
       and .states.finding_open.accepts.finding.field_type == "string"
       and .states.finding_ask.accepts.asked.values == ["sent", "self", "raised", "refused", "worker_gone"]
       and .states.finding_trace.accepts.traced.values == ["written"]
       and .states.finding_judge.accepts.class.values == ["none", "authority", "owner-words", "lost-work"]
       and .states.finding_judge.accepts.class.required and .states.finding_judge.accepts.reason.required
       and .states.finding_close.accepts.closed.values == ["written", "refused", "person_answered", "answer_unrecorded", "end_refused", "read_failed"]' "$J" >/dev/null \
    && pass "the finding write states accept exactly the design's values" \
    || fail "the finding write states accept exactly the design's values"
jq -e '([.states.finding_open.transitions[] | [(.when.opened), .target, (.when["evidence.finding"] // null), (.context_assignments.finding // null)]]
         == [["filed", "finding_facts", "present", "${evidence.finding}"], ["queued", "record", null, null], ["refused", "wait", null, null]])
       and ([.states.finding_ask.transitions[] | .target] | unique) == ["finding_facts"]
       and ([.states.finding_ask.transitions[] | .when.asked] | sort) == (["sent", "self", "raised", "refused", "worker_gone"] | sort)
       and ([.states.finding_trace.transitions[] | [.when.traced, .target]]) == [["written", "finding_facts"]]
       and ([.states.finding_judge.transitions[] | [.when.class, .target]])
           == [["none", "finding_facts"], ["authority", "finding_facts"], ["owner-words", "finding_facts"], ["lost-work", "finding_facts"]]
       and ([.states.finding_close.transitions[] | [.when.closed, .target]])
           == [["person_answered", "finding_facts"], ["answer_unrecorded", "wait"],["written", "finding_facts"], ["refused", "finding_facts"], ["end_refused", "wait"], ["read_failed", "wait"]]' "$J" >/dev/null \
    && pass "the finding write states route as the design names, filed writing the issue number to finding" \
    || fail "the finding write states route as the design names, filed writing the issue number to finding"
NOCLEAR=$(jq -r '.states | to_entries[] | select(.key | test("^finding_(open|ask|trace|judge|close)$")) | .key as $s
    | .value.transitions[] | select((.context_assignments.finding_input // null) != "") | "\($s) -> \(.target)"' "$J")
[ -z "$NOCLEAR" ] && pass "every finding write state's edge clears finding_input" \
    || fail "every finding write state's edge clears finding_input" "$NOCLEAR"
jq -e '.states.rotation_end.directive + (.states.rotation_end.details // "") | test("open misbehavior findings")' "$J" >/dev/null \
    && pass "rotation_end's directive asks the reasoning to name the open findings" \
    || fail "rotation_end's directive asks the reasoning to name the open findings"

# check_cycle <compiled template>: the states left in a cycle made of check
# states only (a default action and no accepts), found by pruning every check
# state no other remaining one leads to. Such a cycle would re-read forever
# with no evidence to break it; roadmap_close reaching wait through
# roadmap_blocked, an agent state, is what keeps the close out of one.
# Two edges are left out on purpose. decision_next's `clear` to pick_facts:
# pick_facts goes back to decision_next only on decision-next.sh --owed pick,
# which fires on exactly the rules whose absence is `clear`, read in one pass
# over the same record, so the pair can't turn twice without a write between.
# release_milestone's `released` to pick_facts: pick_facts owes a release only
# on an issue whose latest coord/takes.json entry is a take, and
# release_milestone passes only once it has recorded the release or found
# none owed, by the same predicate over the same key.
check_cycle() {
    jq -r --argjson skip '["decision_next>pick_facts","release_milestone>pick_facts"]' '
        def prune: . as {n: $n, e: $e}
            | ($n | map(. as $x | select(any($e[]; .[1] == $x)))) as $k
            | if ($k | length) == ($n | length) then $n
              else {n: $k, e: ($e | map(select((.[0] as $a | $k | index($a)) and (.[1] as $b | $k | index($b)))))} | prune end;
        .states as $st
        | [$st | to_entries[] | select(.value.default_action != null and .value.accepts == null) | .key] as $c
        | [$st | to_entries[] | .key as $f | select($c | index($f)) | .value.transitions[]? | .target
           | select(. as $t | $c | index($t)) | select(($f + ">" + .) as $p | $skip | index([$p]) | not) | [$f, .]] as $e
        | {n: $c, e: $e} | prune | .[]' "$1"
}
CYC=$(check_cycle "$J")
[ -z "$CYC" ] && pass "no cycle is made of check states only" || fail "no cycle is made of check states only" "$CYC"
jq '(.states.roadmap_close.transitions[] | select(.target == "roadmap_blocked")) .target = "pick_facts"' "$J" > "$T/cycle.json"
[ -n "$(check_cycle "$T/cycle.json")" ] && pass "the cycle check finds a close routed straight back to pick_facts" \
    || fail "the cycle check finds a close routed straight back to pick_facts"

NONOVR=$(jq -r '.states | to_entries[] | .key as $s | (.value.gates // {}) | to_entries[] | select(.value.overridable != false) | "\($s).\(.key)"' "$J")
[ -z "$NONOVR" ] && pass "every gate in the template is overridable: false" || fail "every gate in the template is overridable: false" "$NONOVR"

WRITES=$(jq -r '.states | to_entries[] | .key as $s | [(.value.default_action.command // ""), ((.value.gates // {}) | to_entries[] | .value.command // "")] | .[] | select(test("state-open|state-write|state-write-core|state-holding|state-hold\\.sh|state-decision.sh\" --session \"[^\"]*\" --(carry|open|take|settle|escalate|hold|evidence|answer|sent)|land-merge|merge-exec")) | $s' "$J")
[ -z "$WRITES" ] && pass "no write script runs as an action or a gate" || fail "no write script runs as an action or a gate" "$WRITES"

MEXEC=$(jq -r '.states | to_entries[] | select(((.value.directive // "") + (.value.details // "")) | test("merge-exec")) | .key' "$J")
[ -z "$MEXEC" ] && pass "no directive names merge-exec.sh" || fail "no directive names merge-exec.sh" "$MEXEC"

CHECKS=$(jq -r '.states[] | .default_action.command // empty' "$J" | sed -n 's#.*/skills/coordinate/scripts/\([a-z-]*\.sh\).*#\1#p' | sort -u)
for c in $CHECKS; do
    f="$HERE/$c"
    [ -f "$f" ] || { fail "check script $c exists"; continue; }
    # Every `gh api` call in a check script is a GET, or a GraphQL query.
    # One exception, by name and call: roadmap-held.sh keeps the roadmap's
    # held pull request current through GitHub's update-branch, pinned to
    # expected_head_sha, which is a merge GitHub makes on the held branch and
    # carries no text of the script's.
    bad=$(grep -n 'gh api' "$f" | grep -v -- '--method GET' | grep -v 'gh api graphql' | grep -v '^[0-9]*:[[:space:]]*#' \
        | { if [ "$c" = roadmap-held.sh ]; then grep -v 'gh api --method PUT "repos/$REPO/pulls/$PRN/update-branch" -f "expected_head_sha=$PR_HEAD"'; else cat; fi; } || true)
    [ -z "$bad" ] && pass "$c: every gh api call is a GET or a GraphQL query" || fail "$c: every gh api call is a GET or a GraphQL query" "$bad"
    grep -qi 'mutation' "$f" && fail "$c: sends no GraphQL mutation" || pass "$c: sends no GraphQL mutation"
    # authority-refresh.sh, resume_read's action, is the one writer of the
    # record's authority entries (state-write-core.sh's core_write_authority,
    # opened only by its AUTHORITY_WRITER=1), as the land check's and the
    # start pass's own calls to it are; no other check script may source it.
    if [ "$c" = authority-refresh.sh ]; then
        [ "$(grep -cx 'AUTHORITY_WRITER=1' "$f")" = 1 ] && [ -z "$(grep -oE 'core_write_[a-z_]+' "$f" | grep -vx core_write_authority)" ] \
            && pass "$c: sources the write core only for the authority entries" \
            || fail "$c: sources the write core only for the authority entries"
        continue
    fi
    grep -qE '^[[:space:]]*(\.|source)[[:space:]]+[^#]*state-write-core' "$f" && fail "$c: sources no write core" || pass "$c: sources no write core"
done
grep -qE '^[[:space:]]*(\.|source)[[:space:]]+[^#]*state-write-core' "$HERE/state-common.sh" && fail "state-common.sh sources no write core" || pass "state-common.sh sources no write core"

# decisions_writers <dir>: every script there, other than state-decision.sh
# and the tests, that opens the Decisions section (sets DECISIONS_WRITER=1).
decisions_writers() {
    grep -lE '^[^#]*DECISIONS_WRITER=["'\'']?1' "$1"/*.sh 2>/dev/null | grep -v '_test\.sh$' | grep -v '/state-decision\.sh$' || true
}
OPENERS=$(decisions_writers "$HERE")
[ -z "$OPENERS" ] && pass "only state-decision.sh opens the Decisions section" || fail "only state-decision.sh opens the Decisions section" "$OPENERS"
grep -qE '^[^#]*DECISIONS_WRITER=1' "$HERE/state-decision.sh" && pass "state-decision.sh opens it" || fail "state-decision.sh opens it"
mkdir -p "$T/openers"
cp "$HERE/state-decision.sh" "$HERE/state-write.sh" "$T/openers/"
printf '\nDECISIONS_WRITER="1"\n' >> "$T/openers/state-write.sh"
[ "$(decisions_writers "$T/openers")" = "$T/openers/state-write.sh" ] && pass "the check names another script that opens it" ||
    fail "the check names another script that opens it" "$(decisions_writers "$T/openers")"
# The Holds section the same way: only state-hold.sh sets HOLDS_WRITER=1.
holds_writers() {
    grep -lE '^[^#]*HOLDS_WRITER=["'\'']?1' "$1"/*.sh 2>/dev/null | grep -v '_test\.sh$' | grep -v '/state-hold\.sh$' || true
}
HOPENERS=$(holds_writers "$HERE")
[ -z "$HOPENERS" ] && pass "only state-hold.sh opens the Holds section" || fail "only state-hold.sh opens the Holds section" "$HOPENERS"
grep -qE '^[^#]*HOLDS_WRITER=1' "$HERE/state-hold.sh" && pass "state-hold.sh opens it" || fail "state-hold.sh opens it"
printf '\nHOLDS_WRITER=1\n' >> "$T/openers/state-write.sh"
[ "$(holds_writers "$T/openers")" = "$T/openers/state-write.sh" ] && pass "the check names another script that opens the Holds section" ||
    fail "the check names another script that opens the Holds section" "$(holds_writers "$T/openers")"
# The stored set's sections the same way: only state-stored-set.sh sets STATE_WRITER=1.
state_writers() {
    grep -lE '^[^#]*STATE_WRITER=["'\'']?1' "$1"/*.sh 2>/dev/null | grep -v '_test\.sh$' | grep -v '/state-stored-set\.sh$' || true
}
SOPENERS=$(state_writers "$HERE")
[ -z "$SOPENERS" ] && pass "only state-stored-set.sh opens the Run, Standing and Work sections" || fail "only state-stored-set.sh opens the Run, Standing and Work sections" "$SOPENERS"
grep -qE '^[^#]*STATE_WRITER=1' "$HERE/state-stored-set.sh" && pass "state-stored-set.sh opens them" || fail "state-stored-set.sh opens them"
printf '\nSTATE_WRITER=1\n' >> "$T/openers/state-write.sh"
[ "$(state_writers "$T/openers")" = "$T/openers/state-write.sh" ] && pass "the check names another script that opens the stored set" ||
    fail "the check names another script that opens the stored set" "$(state_writers "$T/openers")"
# A milestone's verdict-owed Work row the same way: only roadmap-status.sh
# sets VERDICT_WRITER=1 (docs/designs/DESIGN-milestone-verdicts.md).
verdict_writers() {
    grep -lE '^[^#]*VERDICT_WRITER=["'\'']?1' "$1"/*.sh 2>/dev/null | grep -v '_test\.sh$' | grep -v '/roadmap-status\.sh$' || true
}
VOPENERS=$(verdict_writers "$HERE")
[ -z "$VOPENERS" ] && pass "only roadmap-status.sh opens the verdict-owed rows" || fail "only roadmap-status.sh opens the verdict-owed rows" "$VOPENERS"
grep -qE '^[^#]*VERDICT_WRITER=1' "$HERE/roadmap-status.sh" && pass "roadmap-status.sh opens them" || fail "roadmap-status.sh opens them"
printf '\nVERDICT_WRITER=1\n' >> "$T/openers/state-write.sh"
[ "$(verdict_writers "$T/openers")" = "$T/openers/state-write.sh" ] && pass "the check names another script that opens the verdict-owed rows" ||
    fail "the check names another script that opens the verdict-owed rows" "$(verdict_writers "$T/openers")"
# references/state-keys.md's key table names each flag beside the one script
# the checks above hold it to, so the reference and the scripts agree.
KEYS_REF="$HERE/../references/state-keys.md"
for fw in record/decisions:state-decision.sh:DECISIONS_WRITER record/holds:state-hold.sh:HOLDS_WRITER \
          record/run:state-stored-set.sh:STATE_WRITER record/work:roadmap-status.sh:VERDICT_WRITER; do
    key=${fw%%:*}; rest=${fw#*:}; script=${rest%%:*}; flag=${rest#*:}
    grep -E "^\| [^|]*\`$key\`" "$KEYS_REF" | grep -qF "\`$script\` (\`$flag\`)" \
        && pass "state-keys.md names $script ($flag) as $key's writer" \
        || fail "state-keys.md names $script ($flag) as $key's writer"
done

# A discipline rotation's own keys on the session store, record/rotation and
# record/reasoning (docs/designs/current/DESIGN-coordinator-record-teardown.md,
# Decision 3): only state-stored-set.sh writes them, through core_write_rotation,
# and no other script names either key in a koto context write.
rotation_writers() {
    grep -lE '^[^#]*core_write_rotation' "$1"/*.sh 2>/dev/null | grep -v '_test\.sh$' \
        | grep -v '/state-stored-set\.sh$' | grep -v '/state-write-core\.sh$' || true
    grep -lE '^[^#]*context add[^#]*record/(rotation|reasoning)' "$1"/*.sh 2>/dev/null | grep -v '_test\.sh$' || true
}
ROPENERS=$(rotation_writers "$HERE")
[ -z "$ROPENERS" ] && pass "only state-stored-set.sh writes record/rotation and record/reasoning" \
    || fail "only state-stored-set.sh writes record/rotation and record/reasoning" "$ROPENERS"
grep -qE '^[^#]*core_write_rotation' "$HERE/state-stored-set.sh" && pass "state-stored-set.sh writes them" || fail "state-stored-set.sh writes them"
printf '\n"$KOTO" context add "$S" record/reasoning --from-file f\n' >> "$T/openers/state-write.sh"
[ "$(rotation_writers "$T/openers")" = "$T/openers/state-write.sh" ] && pass "the check names another script that writes a rotation key" ||
    fail "the check names another script that writes a rotation key" "$(rotation_writers "$T/openers")"

# The run's authority entries, record/authority.jsonl
# (docs/designs/current/DESIGN-coordinator-authority-on-resume.md, Decision 4): only
# authority-refresh.sh opens their writer (AUTHORITY_WRITER=1), and only the
# write core's core_write_authority names the key in a koto context write.
authority_writers() {
    grep -lE '^[^#]*AUTHORITY_WRITER=["'\'']?1' "$1"/*.sh 2>/dev/null | grep -v '_test\.sh$' | grep -v '/authority-refresh\.sh$' || true
    grep -lE '^[^#]*context add[^#]*record/authority' "$1"/*.sh 2>/dev/null | grep -v '_test\.sh$' | grep -v '/state-write-core\.sh$' || true
}
AOPENERS=$(authority_writers "$HERE")
[ -z "$AOPENERS" ] && pass "only authority-refresh.sh writes record/authority.jsonl" \
    || fail "only authority-refresh.sh writes record/authority.jsonl" "$AOPENERS"
grep -qE '^[^#]*AUTHORITY_WRITER=1' "$HERE/authority-refresh.sh" && pass "authority-refresh.sh opens it" || fail "authority-refresh.sh opens it"
printf '\nAUTHORITY_WRITER=1\n' >> "$T/openers/state-write.sh"
[ "$(authority_writers "$T/openers")" = "$T/openers/state-write.sh" ] && pass "the check names another script that opens the authority entries" ||
    fail "the check names another script that opens the authority entries" "$(authority_writers "$T/openers")"
grep -E '^\| [^|]*`record/authority\.jsonl`' "$HERE/../references/state-keys.md" | grep -qF '`authority-refresh.sh` (`AUTHORITY_WRITER`)' \
    && pass "state-keys.md names authority-refresh.sh (AUTHORITY_WRITER) as record/authority.jsonl's writer" \
    || fail "state-keys.md names authority-refresh.sh (AUTHORITY_WRITER) as record/authority.jsonl's writer"

# The rest of the record's keys (references/state-keys.md): record/meta, the
# sections and record/host are written only by the write core, and
# record/entries/<n>, record/posted/<n> and record/archive/<n> only by
# state-entry.sh (and the legacy import, through core_import_add). No other
# script writes or removes a record/ key itself, and only state-stored-set.sh
# calls core_write_host.
record_key_writers() {
    grep -lE '^[^#]*context (add|remove)[^#]*record/' "$1"/*.sh 2>/dev/null | grep -v '_test\.sh$' \
        | grep -v '/state-write-core\.sh$' | grep -v '/state-entry\.sh$' || true
    grep -lE '^[^#]*context (add|remove)[^#]*record/(entries|posted|archive)/' "$1"/state-write-core.sh 2>/dev/null || true
    grep -lE '^[^#]*core_write_host' "$1"/*.sh 2>/dev/null | grep -v '_test\.sh$' \
        | grep -v '/state-stored-set\.sh$' | grep -v '/state-write-core\.sh$' || true
}
KOPENERS=$(record_key_writers "$HERE")
[ -z "$KOPENERS" ] && pass "only the write core and state-entry.sh write the record's keys" \
    || fail "only the write core and state-entry.sh write the record's keys" "$KOPENERS"
grep -qE '^[^#]*context add[^#]*record/entries/' "$HERE/state-entry.sh" && grep -qE '^[^#]*context add[^#]*record/posted/' "$HERE/state-entry.sh" \
    && pass "state-entry.sh writes record/entries and record/posted" || fail "state-entry.sh writes record/entries and record/posted"
grep -qE '^[^#]*context add[^#]*record/meta' "$HERE/state-write-core.sh" && grep -qE '^[^#]*context add[^#]*record/host' "$HERE/state-write-core.sh" \
    && pass "the write core writes record/meta and record/host" || fail "the write core writes record/meta and record/host"
grep -qE '^[^#]*core_write_host' "$HERE/state-stored-set.sh" && pass "state-stored-set.sh writes record/host" || fail "state-stored-set.sh writes record/host"
rm -rf "$T/keyw" && mkdir -p "$T/keyw" && cp "$HERE/state-write.sh" "$HERE/state-write-core.sh" "$HERE/state-entry.sh" "$HERE/state-stored-set.sh" "$T/keyw/"
printf '\n"$KOTO" context add "$S" record/meta --from-file f\n' >> "$T/keyw/state-write.sh"
[ "$(record_key_writers "$T/keyw")" = "$T/keyw/state-write.sh" ] && pass "the check names another script that writes a record key" ||
    fail "the check names another script that writes a record key" "$(record_key_writers "$T/keyw")"
printf '\n"$KOTO" context add "$S" "record/entries/$N" --from-file f\n' >> "$T/keyw/state-write-core.sh"
[ "$(record_key_writers "$T/keyw" | grep -c 'state-write-core')" = 1 ] && pass "the check names the write core writing an entry" ||
    fail "the check names the write core writing an entry" "$(record_key_writers "$T/keyw")"

# ---- The Run role row: its writers and its readers ---------------------------
# docs/designs/DESIGN-coordinator-named-roles.md, Decision 1. The row is built
# only by state-stored-set.sh and by state-open.sh's seed (seed_state) and its
# --carry --role (carry_role); every other change to it goes through
# state-stored-set.sh --run role. Its readers are held to an allow-list, which
# gains each named caller in the change that adds it.
#
# role_hits <root>: one line per counted use in every script under <root> (a
# skill directory) but the tests and testdata, `<path>\t<function>\t<form>\t<line>`,
# <path> relative to <root> and <function> the bash function the line sits in
# (`-` outside one, and in a jq file). Comment lines aren't counted. The forms:
#   run-read    a call to state-read.sh --run
#   role-key    the literal role used as a Run key: a `.key == "role"` or
#               `.key != "role"` comparison, or passed to a helper that takes
#               a Run key (`run_has role`, `runval("role")`)
#   record-run  a direct read of record/run (an rs_key, a koto context call)
#   role-row    a Run row built with the key role (`key: "role"`)
# A whole read (state-stored-set.sh --list, --record, rs_record,
# rs_record_api) names no row, so it isn't counted. A file the scan can't read
# prints a `scan-failed` line, which every check below reports.
cat > "$T/role-hits.awk" <<'AWK'
{
    line = $0
    if (line ~ /^[[:space:]]*#/) next
    fn = (n > 0 ? names[n] : "-")
    if (path ~ /\.sh$/ && match(line, /^[[:space:]]*(function[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*[[:space:]]*\(\)[[:space:]]*\{/)) {
        def = substr(line, RSTART, RLENGTH)
        ind = def; sub(/[^[:space:]].*$/, "", ind)
        name = def; sub(/^[[:space:]]*(function[[:space:]]+)?/, "", name); sub(/[[:space:]]*\(.*$/, "", name)
        fn = name
        rest = substr(line, RSTART + RLENGTH)
        if (rest !~ /\}[[:space:]]*;?[[:space:]]*$/) { n++; names[n] = name; inds[n] = ind }
    } else if (n > 0 && line ~ ("^" inds[n] "\\}")) {
        n--
    }
    if (line ~ /state-read\.sh[^|;&#]*--run([^A-Za-z0-9_-]|$)/) print path "\t" fn "\trun-read\t" FNR
    if (line ~ /\.key[[:space:]]*[!=]=[[:space:]]*\\?"role\\?"/ || line ~ /run_has[[:space:]]+\\?"?role([^A-Za-z0-9_-]|$)/ \
        || line ~ /runval\([[:space:]]*\\?"role\\?"[[:space:]]*\)/) print path "\t" fn "\trole-key\t" FNR
    if (line ~ /record\/run([^A-Za-z0-9_\/-]|$)/) print path "\t" fn "\trecord-run\t" FNR
    if (line ~ /(^|[^.A-Za-z0-9_])"?key"?[[:space:]]*:[[:space:]]*\\?"role\\?"/ || line ~ /\.key[[:space:]]*=[[:space:]]*\\?"role/) \
        print path "\t" fn "\trole-row\t" FNR
}
AWK
role_hits() {
    local f
    (cd "$1" && find . -type f \( -name '*.sh' -o -name '*.jq' \) ! -name '*_test.sh' ! -path './scripts/testdata/*' | sed 's|^\./||' | LC_ALL=C sort) \
        | while IFS= read -r f; do
            awk -v path="$f" -f "$T/role-hits.awk" "$1/$f" || printf '%s\t-\tscan-failed\t0\n' "$f"
        done
}

# The writers: a role row built anywhere but state-stored-set.sh and
# state-open.sh's seed_state and carry_role fails.
role_writers() {
    role_hits "$1" | awk -F'\t' '$3 == "scan-failed" || ($3 == "role-row" && $1 != "scripts/state-stored-set.sh" \
        && ($1 ":" $2) != "scripts/state-open.sh:seed_state" && ($1 ":" $2) != "scripts/state-open.sh:carry_role")'
}
RW=$(role_writers "$HERE/..") || RW="the writer check failed: $RW"
[ -z "$RW" ] && pass "only state-stored-set.sh and state-open.sh's seed and carry build the Run role row" \
    || fail "only state-stored-set.sh and state-open.sh's seed and carry build the Run role row" "$RW"
RH_ALL=$(role_hits "$HERE/..")
for w in "scripts/state-stored-set.sh	-" "scripts/state-open.sh	seed_state" "scripts/state-open.sh	carry_role"; do
    grep -q "^$w	role-row	" <<<"$RH_ALL" && pass "${w%%	*} (${w#*	}) builds the role row" || fail "${w%%	*} (${w#*	}) builds the role row" "$RH_ALL"
done
grep -nE '^[^#]*(^|[^A-Za-z_])seed_state "' "$HERE/state-open.sh" | grep -v 'seed_state()' > /dev/null \
    && grep -nE '^[^#]*(^|[^A-Za-z_])carry_role "' "$HERE/state-open.sh" | grep -v 'carry_role()' > /dev/null \
    && pass "state-open.sh writes it in its seed and its --carry --role" || fail "state-open.sh writes it in its seed and its --carry --role"
rm -rf "$T/rolew" && mkdir -p "$T/rolew/scripts" && cp "$HERE/state-write.sh" "$T/rolew/scripts/"
printf '%s\n' "jq '.run += [{key: \"role\", value: \"director\", set_by: \"x\", set: \"2026-09-26T08:00Z\"}]' \"\$F\" > \"\$F.next\"" >> "$T/rolew/scripts/state-write.sh"
[ "$(role_writers "$T/rolew" | cut -f1 | sort -u)" = scripts/state-write.sh ] && pass "the check names a fixture script that writes the role row" \
    || fail "the check names a fixture script that writes the role row" "$(role_writers "$T/rolew")"
mkdir -p "$T/rolew2/scripts" && cp "$HERE/state-open.sh" "$T/rolew2/scripts/"
printf '%s\n' 'rotation_role() {' "    jq '.run = [{key: \"role\", value: \"manager\", set_by: \"x\", set: \"y\"}]' \"\$1\"" '}' >> "$T/rolew2/scripts/state-open.sh"
[ "$(role_writers "$T/rolew2" | cut -f1,2 | sort -u)" = "scripts/state-open.sh	rotation_role" ] \
    && pass "  ... and one in another function of state-open.sh" || fail "  ... and one in another function of state-open.sh" "$(role_writers "$T/rolew2")"

# The readers. ROLE_ALLOW names who may read the row by any of the three read
# forms: the writers, state-handover.sh, coordinate-open.sh, which reads the
# role of the run a start continues, coordinate-report.sh, whose --record-line
# prints it on the record line (Decision 3), and dispatch-worker.sh's
# successor_inputs alone, which writes a successor brief's role from it
# (Decision 2); its input_role, the worker path, reads none. land-check.sh's
# run_role alone reads it there, for the director's call check
# (docs/designs/DESIGN-director-alignment-review.md, Decision 2). The script's
# resolve_grant, and every function that one calls, stays role-blind, so a
# grant never depends on a role. An entry
# `<path>:<function>` pins a script with two paths to the function that may
# read it, so a read in any other function of that script (or outside one)
# fails, the readers' list below included.
ROLE_ALLOW="scripts/state-schema.jq scripts/state-stored-set.sh scripts/state-open.sh scripts/state-handover.sh scripts/coordinate-open.sh scripts/dispatch-worker.sh:successor_inputs scripts/coordinate-report.sh scripts/land-check.sh:run_role"
# ROLE_READERS: the scripts that read the Run section or the record at the
# branch base this test landed on. Each may keep its whole reads for other rows,
# and may read record/run directly; any other script that adds a direct
# record/run read fails. The list is the output of this grep, run at that base
# (c17f9b0e) from the repository root, not typed:
#   git grep -lE '^[^#]*(rs_record|rs_session_state|rs_session_read|rs_facts|state-read\.sh|state-handover\.sh|state-stored-set\.sh[^#]*--(list|rules)|record/run|[^A-Za-z0-9_]\.run([^A-Za-z0-9_]|$))' \
#       c17f9b0e -- 'skills/coordinate/*.sh' 'skills/coordinate/*.jq' ':!:*_test.sh' ':!:skills/coordinate/scripts/testdata/*' \
#       | sed 's/^[^:]*:skills\/coordinate\///'
# Added since that base, each by hand with its reason:
#   scripts/standing-provenance.sh  reads a cited decision's entering session's
#                                   record/run for its reports-to row (the bound
#                                   test); it reads no role row.
#   scripts/session-finished.sh     reads a run's record/run for its coordinator
#                                   row, to tell who drives a run that stores no
#                                   driver; it reads no role row.
ROLE_READERS="legacy-import/import.sh
scripts/board-lib.sh
scripts/board-verdict.sh
scripts/closeout-read.sh
scripts/coord-log.sh
scripts/coordinate-open.sh
scripts/coordinate-report.sh
scripts/decision-next.sh
scripts/decision-render.sh
scripts/deferral-check.sh
scripts/dispatch-worker.sh
scripts/handover-classify.sh
scripts/land-check.sh
scripts/land-merge.sh
scripts/panel-evidence.sh
scripts/pick-facts.sh
scripts/quiet-check.sh
scripts/rebrief-record.sh
scripts/reconcile-deps.sh
scripts/reconcile-read.sh
scripts/resolve-coordinator.sh
scripts/roadmap-status.sh
scripts/session-finished.sh
scripts/standing-provenance.sh
scripts/state-common.sh
scripts/state-confirm.sh
scripts/state-decision.sh
scripts/state-entry.sh
scripts/state-find.sh
scripts/state-handover.sh
scripts/state-hold.sh
scripts/state-holding.sh
scripts/state-open.sh
scripts/state-read.sh
scripts/state-schema.jq
scripts/state-stored-set.sh
scripts/state-write-core.sh"
# role_readers <root> [<allow> [<readers>]]: each counted read the lists don't
# admit. The lists reach awk through its environment, which may hold a newline.
role_readers() {
    role_hits "$1" | ROLE_A="${2-$ROLE_ALLOW}" ROLE_R="${3-$ROLE_READERS}" awk -F'\t' '
        BEGIN {
            allow = ENVIRON["ROLE_A"]; readers = ENVIRON["ROLE_R"]
            na = split(allow, a, /[[:space:]]+/)
            for (i = 1; i <= na; i++) {
                if (a[i] == "") continue
                if (index(a[i], ":")) { p = a[i]; sub(/:.*/, "", p); pinned[p] = 1; okfn[a[i]] = 1 } else okfile[a[i]] = 1
            }
            nr = split(readers, r, /[[:space:]]+/)
            for (i = 1; i <= nr; i++) if (r[i] != "") rd[r[i]] = 1
        }
        $3 == "scan-failed" { print; next }
        $3 == "role-row" { next }
        ($1 in pinned) { if (!(($1 ":" $2) in okfn)) print; next }
        ($1 in okfile) { next }
        $3 == "record-run" && ($1 in rd) { next }
        { print }'
}
RR=$(role_readers "$HERE/..") || RR="the reader check failed: $RR"
[ -z "$RR" ] && pass "only the writers, state-handover.sh, coordinate-open.sh, dispatch-worker.sh's successor_inputs, coordinate-report.sh and land-check.sh's run_role read the Run role row, and only the listed readers read record/run" \
    || fail "only the writers, state-handover.sh, coordinate-open.sh, dispatch-worker.sh's successor_inputs, coordinate-report.sh and land-check.sh's run_role read the Run role row, and only the listed readers read record/run" "$RR"
grep -q '^scripts/dispatch-worker.sh	successor_inputs	role-key	' <<<"$RH_ALL" && pass "dispatch-worker.sh's successor_inputs reads it, a reader the check sees" \
    || fail "dispatch-worker.sh's successor_inputs reads it, a reader the check sees" "$RH_ALL"
grep -q '^scripts/coordinate-report.sh	-	run-read	' <<<"$RH_ALL" && grep -q '^scripts/coordinate-report.sh	-	role-key	' <<<"$RH_ALL" \
    && pass "coordinate-report.sh reads it through state-read.sh --run for the record line, a reader the check sees" \
    || fail "coordinate-report.sh reads it through state-read.sh --run for the record line, a reader the check sees" "$(grep coordinate-report <<<"$RH_ALL")"
grep -q '^scripts/state-handover.sh	-	role-key	' <<<"$RH_ALL" && pass "state-handover.sh reads it, a reader the check sees" \
    || fail "state-handover.sh reads it, a reader the check sees" "$RH_ALL"
grep -q '^scripts/coordinate-open.sh	[^	]*	run-read	' <<<"$RH_ALL" && pass "coordinate-open.sh reads it through state-read.sh --run, a reader the check sees" \
    || fail "coordinate-open.sh reads it through state-read.sh --run, a reader the check sees" "$RH_ALL"
eq_fx() { [ "$2" = "$3" ] && pass "$1" || fail "$1" "want [$2], got [$3]"; }
eq_fx "  ... and with coordinate-open.sh and coordinate-report.sh off the list, their reads fail the check" "scripts/coordinate-open.sh
scripts/coordinate-report.sh" \
    "$(role_readers "$HERE/.." "scripts/state-schema.jq scripts/state-stored-set.sh scripts/state-open.sh scripts/state-handover.sh scripts/dispatch-worker.sh:successor_inputs scripts/land-check.sh:run_role" | cut -f1 | sort -u)"
# into_fn <name> <function> <line>: a skill directory holding dispatch-worker.sh
# with <line> added as the first line of <function>; prints what role_readers
# reports there, path, function and form.
into_fn() {
    rm -rf "$T/rolef-$1" && mkdir -p "$T/rolef-$1/scripts"
    awk -v f="$2" -v l="$3" '{ print } $0 == (f "() {") { print "    " l }' "$HERE/dispatch-worker.sh" > "$T/rolef-$1/scripts/dispatch-worker.sh"
    role_readers "$T/rolef-$1" | cut -f1,2,3 | sort -u
}
RG_KEY="R=\$(jq -r '[.run[] | select(.key == \"role\") | .value][0]' \"\$WORK/state.json\")"
eq_fx "a fixture adding a state-read.sh --run call to dispatch-worker.sh's resolve_grant fails" "scripts/dispatch-worker.sh	resolve_grant	run-read" \
    "$(into_fn rg-run resolve_grant 'R=$(bash "$HERE/state-read.sh" --session "$SESSION" --run)')"
eq_fx "a fixture adding a .key == \"role\" filter to resolve_grant fails" "scripts/dispatch-worker.sh	resolve_grant	role-key" \
    "$(into_fn rg-key resolve_grant "$RG_KEY")"
eq_fx "  ... and one in probe_help, which resolve_grant calls" "scripts/dispatch-worker.sh	probe_help	role-key" \
    "$(into_fn ph-key probe_help "$RG_KEY")"
eq_fx "a fixture adding a .key == \"role\" filter to input_role fails, since a worker brief's role is never read from the record" "scripts/dispatch-worker.sh	input_role	role-key" \
    "$(into_fn ir-key input_role "$RG_KEY")"
eq_fx "  ... while dispatch-worker.sh as it is passes" "" \
    "$(role_readers "$HERE/.." | grep '^scripts/dispatch-worker.sh' | cut -f1,2,3)"
# The reconcile directive's order (Decision 3): every handover gap is closed
# before the first report is printed, so a role the no-role fix writes is the
# one its record line names, and the submit comes last. The one gap left open
# for the first report (Decision 6), carry-unacknowledged, is named in the gap
# paragraph before the --md call; the report asks for its go-ahead, and the
# go-ahead's record and the second check come after the report and before the
# submit.
RD=$(jq -r '.states.reconcile.directive' "$J")
pos() { awk -v p="$1" 'BEGIN { RS = "\001" } { i = index($0, p); print (i ? i : 0) }' <<<"$RD"; }
P_GAPS=$(pos 'state-handover.sh" --session {{SESSION_NAME}} --check')
P_EXC=$(pos 'all but `carry-unacknowledged`')
P_MD=$(pos 'reconcile-report-get.sh" --session {{SESSION_NAME}} --md')
P_ASK=$(pos 'and ask the person for a')
P_GO=$(pos '`state-stored-set.sh --standing go-ahead` call')
P_AGAIN=$(pos 'run the check again')
P_SUB=$(pos 'submit `reconciled: reported`')
[ "$P_GAPS" -gt 0 ] && [ "$P_MD" -gt "$P_GAPS" ] && [ "$P_SUB" -gt "$P_MD" ] \
    && pass "reconcile's directive closes the handover gaps, then prints with reconcile-report-get.sh --md, then submits" \
    || fail "reconcile's directive closes the handover gaps, then prints with reconcile-report-get.sh --md, then submits" "gaps=$P_GAPS md=$P_MD submit=$P_SUB"
[ "$P_EXC" -gt "$P_GAPS" ] && [ "$P_MD" -gt "$P_EXC" ] \
    && pass "  ... all but carry-unacknowledged, named in the gap paragraph before the --md call" \
    || fail "  ... all but carry-unacknowledged, named in the gap paragraph before the --md call" "gaps=$P_GAPS exception=$P_EXC md=$P_MD"
[ "$P_ASK" -gt "$P_MD" ] && [ "$P_GO" -gt "$P_ASK" ] && [ "$P_AGAIN" -gt "$P_GO" ] && [ "$P_SUB" -gt "$P_AGAIN" ] \
    && pass "  ... which the report asks for, its go-ahead recorded and the check run again after the report and before the submit" \
    || fail "  ... which the report asks for, its go-ahead recorded and the check run again after the report and before the submit" "md=$P_MD ask=$P_ASK go-ahead=$P_GO again=$P_AGAIN submit=$P_SUB"
N_SUB=$(grep -o 'submit `reconciled: reported`' <<<"$RD" | wc -l | tr -d ' ')
[ "$N_SUB" = 1 ] && pass "  ... the directive naming the submit once" || fail "  ... the directive naming the submit once" "$N_SUB"

# The reconcile directive's no-role and no-reports-to fills (Decision 1;
# PRD R2 and R9): in the reconcile state's directive, the part shown, and in
# no other state's directive or details.
for phrase in '`no-role` with the `role=` value the opener printed' 'is never inferred from the scope, the cap, the holdings,' \
              'A start given `--dispatched-by`'; do
    jq -e --arg p "$phrase" '.states.reconcile.directive | contains($p)' "$J" > /dev/null \
        && pass "reconcile's directive says: $phrase" || fail "reconcile's directive says: $phrase"
    OTHERS=$(jq -r --arg p "$phrase" '.states | to_entries[] | select(.key != "reconcile")
        | select(((.value.directive // "") + (.value.details // "")) | contains($p)) | .key' "$J")
    [ -z "$OTHERS" ] && pass "  ... and no other state does" || fail "  ... and no other state does" "$OTHERS"
done
# role_fixture <name> <script> <line>: a skill directory holding a copy of
# <script> (from scripts/, or a new empty one) with <line> appended; prints
# what role_readers reports there, path and form.
role_fixture() {
    rm -rf "$T/roler-$1" && mkdir -p "$T/roler-$1/scripts"
    if [ -f "$HERE/$2" ]; then cp "$HERE/$2" "$T/roler-$1/scripts/"; else printf '#!/usr/bin/env bash\n' > "$T/roler-$1/scripts/$2"; fi
    printf '%s\n' "$3" >> "$T/roler-$1/scripts/$2"
    role_readers "$T/roler-$1" | cut -f1,3 | sort -u
}
grep -q '^scripts/land-check.sh	run_role	run-read	' <<<"$RH_ALL" && grep -q '^scripts/land-check.sh	run_role	role-key	' <<<"$RH_ALL" \
    && pass "land-check.sh's run_role reads it through state-read.sh --run, a reader the check sees" \
    || fail "land-check.sh's run_role reads it through state-read.sh --run, a reader the check sees" "$(grep land-check <<<"$RH_ALL")"
eq_fx "  ... and a read in another function of land-check.sh fails" "scripts/land-check.sh	role-key" \
    "$(role_fixture lc land-check.sh "other_role() { jq -r '[.run[] | select(.key == \"role\") | .value][0]' \"\$F\"; }")"
for s in alignment-read.sh alignment-call.sh alignment-sources.sh; do
    eq_fx "a fixture adding a role read to $s fails" "scripts/$s	role-key" \
        "$(role_fixture "${s%.sh}" "$s" "R=\$(jq -r '[.run[] | select(.key == \"role\") | .value][0]' \"\$F\")")"
done
eq_fx "a fixture adding .key == \"role\" to land-merge.sh fails" "scripts/land-merge.sh	role-key" \
    "$(role_fixture lm land-merge.sh "R=\$(jq -r '[.run[] | select(.key == \"role\") | .value][0]' \"\$F\")")"
eq_fx "a fixture adding run_has role director to rebrief-record.sh fails" "scripts/rebrief-record.sh	role-key" \
    "$(role_fixture rb rebrief-record.sh 'run_has role director && echo yes')"
eq_fx "a fixture adding runval(\"role\") to a listed reader fails" "scripts/pick-facts.sh	role-key" \
    "$(role_fixture pf pick-facts.sh "jq -r 'runval(\"role\")' \"\$F\"")"
eq_fx "a fixture calling state-read.sh --run from a script not on the list fails" "scripts/posture-read.sh	run-read" \
    "$(role_fixture pr posture-read.sh 'bash "$HERE/state-read.sh" --session "$S" --run > "$T/run.json"')"
eq_fx "a fixture adding a record/run read to a new script fails" "scripts/new-reader.sh	record-run" \
    "$(role_fixture nr new-reader.sh 'koto context get "$S" record/run > "$T/run.json"')"
eq_fx "  ... and to need-check.sh, which reads no record today" "scripts/need-check.sh	record-run" \
    "$(role_fixture nc need-check.sh 'rs_key "$S" record/run "$T/run.json"')"
eq_fx "a record/run read added to a listed reader is its own to keep" "" \
    "$(role_fixture rc reconcile-read.sh 'rs_key "$S" record/run "$T/run.json"')"
eq_fx "a whole read (rs_record, --list) isn't counted by itself" "" \
    "$(role_fixture wr need-check.sh 'rs_record "$T/rec"; bash "$HERE/state-stored-set.sh" --session "$S" --list > "$T/l"')"
# A script with two paths, its allow-list entry naming the function that may read the row.
rm -rf "$T/roler-two" && mkdir -p "$T/roler-two/scripts"
printf '%s\n' '#!/usr/bin/env bash' 'brief_path() {' '    R=$(bash "$HERE/state-read.sh" --session "$S" --run)' \
    "    jq -r '[.[] | select(.key == \"role\") | .value][0]' <<<\"\$R\"" '}' 'grant_path() {' '    G=$(posture)' '}' \
    > "$T/roler-two/scripts/two-path.sh"
eq_fx "a read in the function the list names passes" "" \
    "$(role_readers "$T/roler-two" "scripts/two-path.sh:brief_path" "" | cut -f1,2,3)"
printf '%s\n' 'grant_path_role() {' "    jq -r '[.run[] | select(.key == \"role\")][0]' \"\$F\"" '}' >> "$T/roler-two/scripts/two-path.sh"
eq_fx "  ... and one in another function of that script fails" "scripts/two-path.sh	grant_path_role	role-key" \
    "$(role_readers "$T/roler-two" "scripts/two-path.sh:brief_path" "" | cut -f1,2,3)"
printf '%s\n' 'koto context get "$S" record/run > "$T/r"' >> "$T/roler-two/scripts/two-path.sh"
eq_fx "  ... as does one outside any function, even for a listed reader" \
    "scripts/two-path.sh	-	record-run
scripts/two-path.sh	grant_path_role	role-key" \
    "$(role_readers "$T/roler-two" "scripts/two-path.sh:brief_path" "scripts/two-path.sh" | cut -f1,2,3 | LC_ALL=C sort)"

# No script passes --role to niwa dispatch, whose own --role grants
# authorities: not on the dispatch command, not in an array that command
# expands, and not through a helper that appends to one (launch_flag).
cat > "$T/dispatch-role.awk" <<'AWK'
function has_role(s) { return s ~ /(^|[^A-Za-z0-9_-])--role([^A-Za-z0-9_-]|$)/ }
NR == FNR {
    line = $0
    if (line ~ /^[[:space:]]*#/) { cmd = ""; next }
    fn = (n > 0 ? names[n] : "-")
    if (match(line, /^[[:space:]]*(function[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*[[:space:]]*\(\)[[:space:]]*\{/)) {
        def = substr(line, RSTART, RLENGTH)
        ind = def; sub(/[^[:space:]].*$/, "", ind)
        name = def; sub(/^[[:space:]]*(function[[:space:]]+)?/, "", name); sub(/[[:space:]]*\(.*$/, "", name)
        fn = name
        if (substr(line, RSTART + RLENGTH) !~ /\}[[:space:]]*;?[[:space:]]*$/) { n++; names[n] = name; inds[n] = ind }
    } else if (n > 0 && line ~ ("^" inds[n] "\\}")) {
        n--
    }
    # Each array a line appends to or sets, by function.
    s = line
    while (match(s, /(^|[^A-Za-z0-9_])[A-Za-z_][A-Za-z0-9_]*\+?=\(/)) {
        a = substr(s, RSTART, RLENGTH); sub(/^[^A-Za-z_]/, "", a); sub(/\+?=\($/, "", a)
        sets[fn SUBSEP a] = 1
        s = substr(s, RSTART + RLENGTH)
    }
    # A command continued over lines is read whole.
    cmd = cmd " " line
    if (line ~ /\\$/) next
    if (cmd ~ /(niwa|NIWA)[}"']*[[:space:]]+dispatch([[:space:]]|$)/) {
        if (has_role(cmd)) print FILENAME ":" FNR ": --role on the niwa dispatch command"
        s = cmd
        while (match(s, /\$\{[A-Za-z_][A-Za-z0-9_]*\[@\]/)) {
            a = substr(s, RSTART + 2, RLENGTH - 5); arr[a] = 1
            s = substr(s, RSTART + RLENGTH)
        }
    }
    cmd = ""
    next
}
FNR == 1 {
    for (k in sets) { split(k, kk, SUBSEP); if ((kk[2] in arr) && kk[1] != "-") helper[kk[1]] = 1 }
}
{
    line = $0
    if (line ~ /^[[:space:]]*#/ || !has_role(line)) next
    for (a in arr) if (line ~ ("(^|[^A-Za-z0-9_])" a "\\+?=\\(")) { print FILENAME ":" FNR ": --role into " a ", which niwa dispatch is given"; next }
    for (h in helper) if (line ~ ("(^|[^A-Za-z0-9_])" h "([[:space:]]|$)") && line !~ ("^[[:space:]]*" h "[[:space:]]*\\(\\)")) {
        print FILENAME ":" FNR ": --role through " h ", which feeds niwa dispatch"; next
    }
}
AWK
dispatch_role() {
    local f
    find "$1" -type f -name '*.sh' ! -name '*_test.sh' ! -path '*/testdata/*' | LC_ALL=C sort | while IFS= read -r f; do
        awk -f "$T/dispatch-role.awk" "$f" "$f" || echo "$f: the check couldn't read it"
    done
}
DR=$(dispatch_role "$HERE/..")
[ -z "$DR" ] && pass "no script under skills/coordinate passes --role to niwa dispatch" \
    || fail "no script under skills/coordinate passes --role to niwa dispatch" "$DR"
rm -rf "$T/dispr" && mkdir -p "$T/dispr" && cp "$HERE/dispatch-worker.sh" "$T/dispr/a.sh" && cp "$HERE/dispatch-worker.sh" "$T/dispr/b.sh"
printf '%s\n' 'launch_flag --role --role manager' >> "$T/dispr/a.sh"
printf '%s\n' 'LAUNCH_ARGS+=(--role "$ROLE")' >> "$T/dispr/b.sh"
printf '%s\n' '#!/usr/bin/env bash' 'dc_with_deadline 30 "$NIWA" dispatch "$PROMPT" --name "$TOPIC" \' '    --role director --detach' > "$T/dispr/c.sh"
printf '%s\n' '#!/usr/bin/env bash' 'PROMPT="Run /shirabe:coordinate x --role manager"' '"$NIWA" dispatch "$PROMPT" --name "$TOPIC" --detach' > "$T/dispr/d.sh"
eq_fx "the check names --role through launch_flag, into LAUNCH_ARGS and on the command, not in the prompt" "a.sh b.sh c.sh" \
    "$(dispatch_role "$T/dispr" | sed 's|^.*/||; s|:.*||' | sort -u | tr '\n' ' ' | sed 's/ $//')"

# Every call that writes an outward kind names where the entry goes:
# state-entry.sh refuses one without --on (exit 65). The kinds are its own
# OUTWARD_KINDS, and each code span in the templates, SKILL.md and the
# references that passes --kind <outward kind> must pass --on too.
OUTWARD=$(sed -n 's/^OUTWARD_KINDS=" *\(.*[^ ]\) *"$/\1/p' "$HERE/state-entry.sh")
# outward_without_on <file>...: file:line and span of each such call with no
# --on. awk, not perl: run-tests.sh's PATH holds only the declared tools and
# the POSIX utilities. With RS a backtick, each record is the text between two
# backticks, so a call inside a fenced block is judged by the whole block.
outward_without_on() {
    awk -v kinds="$OUTWARD" 'BEGIN { RS = "`"; gsub(/ +/, "|", kinds); kre = "--kind[ \t\n]+(" kinds ")[^A-Za-z0-9_-]" }
        FNR == 1 { line = 1 }
        {
            s = $0 " "
            if (s !~ /--on[^A-Za-z0-9_-]/) {
                off = 0; rest = s
                while (match(rest, kre)) {
                    pre = substr(s, 1, off + RSTART - 1); nl = gsub(/\n/, "", pre)
                    span = $0; gsub(/[ \t\n]+/, " ", span)
                    printf "%s:%d: %s\n", FILENAME, line + nl, span
                    off += RSTART + RLENGTH - 1; rest = substr(s, off + 1)
                }
            }
            t = $0; line += gsub(/\n/, "", t)
        }' "$@"
}
case " $OUTWARD " in *" goal-fit "*) pass "state-entry.sh's outward kinds are read" ;; *) fail "state-entry.sh's outward kinds are read" "$OUTWARD" ;; esac
NOON=$(outward_without_on "$HERE"/../koto-templates/*.md "$HERE/../SKILL.md" "$HERE"/../references/*.md)
[ -z "$NOON" ] && pass "every outward-kind state-entry.sh call passes --on" || fail "every outward-kind state-entry.sh call passes --on" "$NOON"
mkdir -p "$T/outward"
printf '%s\n' 'Post it:' '`state-entry.sh --kind goal-fit --text-file f`.' 'Record it: `state-entry.sh --kind milestone-verdict --on none --text-file f`.' \
    'Count it: `state-entry.sh --kind work --text-file f`.' > "$T/outward/coordinate.md"
[ "$(outward_without_on "$T/outward/coordinate.md")" = "$T/outward/coordinate.md:2: state-entry.sh --kind goal-fit --text-file f" ] \
    && pass "the check names an outward-kind call with no --on" \
    || fail "the check names an outward-kind call with no --on" "$(outward_without_on "$T/outward/coordinate.md")"

grep -qiE 'the human merges|a person merges' "$TPL" "$HERE/../SKILL.md" && fail "nothing says the human merges" || pass "nothing says the human merges"
for r in loop.md brief-template.md verification-checklist.md state-keys.md; do
    n=$(jq -r --arg r "$r" '[.states[] | select(((.directive // "") + (.details // "")) | contains("references/" + $r))] | length' "$J")
    [ "$n" -gt 0 ] && pass "a state names references/$r" || fail "a state names references/$r"
done
for d in pick.choice classify_report.classification decision_verdict.verdict; do
    st=${d%%.*}; fld=${d#*.}
    jq -e --arg s "$st" --arg f "$fld" '.states[$s].accepts[$f].decider != null' "$J" >/dev/null && pass "$d carries a decider" || fail "$d carries a decider"
    [ -f "$HERE/../koto-templates/coordinate.$d.decider.jsonl" ] && pass "$d has fixtures" || fail "$d has fixtures"
done
# The pick decider reads the cap and the parked bound from its slice, which
# carries the bound in force: a CAP or PARKED_BOUND variable input beside it
# would show the decider the bound a Run row replaced (shirabe#2106).
PI=$(jq -c '[.states.pick.accepts.choice.decider.inputs[] | .source | keys[0] + ":" + (.context // .var // "")]' "$J")
[ "$PI" = '["context:coord/pick_slice.json"]' ] && pass "the pick decider's one input is the slice, with no bound variable beside it" \
    || fail "the pick decider's one input is the slice, with no bound variable beside it" "$PI"
TERMS=$(jq -r '.states | to_entries[] | select(.value.terminal == true) | .key' "$J" | sort | tr '\n' ' ')
[ "$TERMS" = "done done_declined done_handed_over done_not_active done_stopped done_succeeded " ] && pass "the terminals are the six the report names" || fail "the terminals are the six the report names" "$TERMS"
# Every terminal answers a caller's leg (shirabe#2681): outcome, scope, host,
# and record everywhere, and at done_succeeded, the handover to a
# successor this run dispatched, also successor and successor_id.
RK=$(jq -r '[.states | to_entries[] | select(.value.terminal == true) | select(.key != "done_succeeded") | (.value.result // {} | keys | sort | join(","))] | unique | join(";")' "$J")
[ "$RK" = "host,outcome,record,scope" ] && pass "every terminal's result carries outcome, scope, host, record" || fail "every terminal's result carries outcome, scope, host, record" "$RK"
SK=$(jq -r '.states.done_succeeded.result // {} | keys | sort | join(",")' "$J")
[ "$SK" = "host,outcome,record,scope,successor,successor_id" ] && pass "done_succeeded's result adds successor and successor_id" || fail "done_succeeded's result adds successor and successor_id" "$SK"
SI=$(jq -r '.states.done_succeeded.result.successor_id // ""' "$J")
[ "$SI" = '${context.coord/successor_id}' ] && pass "successor_id comes from coord/successor_id" || fail "successor_id comes from coord/successor_id" "$SI"
# Every edge into done_succeeded sets outcome handed_over and needs the
# successor kept; every edge from the same state into done or done_stopped
# needs it absent, so a run that dispatched a successor never closes as closed
# or stopped.
SUCC_IN=$(jq -r '[.states | to_entries[] | . as $s | .value.transitions[]? | select(.target == "done_succeeded")
    | select((.context_assignments.outcome // "") != "handed_over" or (.when["gates.successor_kept.exists"] // null) != true) | $s.key] | unique | join(",")' "$JH")
[ -z "$SUCC_IN" ] && pass "every edge into done_succeeded sets handed_over on a kept successor" || fail "every edge into done_succeeded sets handed_over on a kept successor" "$SUCC_IN"
SUCC_FROM=$(jq -r '[.states | to_entries[] | select(any(.value.transitions[]?; .target == "done_succeeded")) | .key] | sort | join(",")' "$JH")
[ "$SUCC_FROM" = "roadmap_close_step,rotation_end,wait" ] && pass "done_succeeded is reached from the hub, rotation_end and the roadmap close" || fail "done_succeeded is reached from the hub, rotation_end and the roadmap close" "$SUCC_FROM"
CLOSE_OPEN=$(jq -r '[.states | to_entries[] | select(.key == "wait" or .key == "rotation_end" or .key == "roadmap_close_step") | . as $s
    | .value.transitions[]? | select(.target == "done" or .target == "done_stopped") | select(.when["gates.successor_kept.exists"] != false) | $s.key] | unique | join(",")' "$JH")
[ -z "$CLOSE_OPEN" ] && pass "a close to done or done_stopped needs no successor kept" || fail "a close to done or done_stopped needs no successor kept" "$CLOSE_OPEN"
# wait's end edge with no successor kept stops the run through the release of
# the roadmap issue (merged from main), and only the kept successor's twin
# skips it: the run's successor holds the same login, so releasing the issue
# would unassign the successor too (shirabe#2681 review).
WEND=$(jq -r '[.states.wait.transitions[] | select(.when.event == "end" and (.when | has("gates.successor_kept.exists")))
    | "\(.when["gates.successor_kept.exists"]):\(.target):\(.context_assignments.outcome // "")"] | sort | join(" ")' "$JH")
[ "$WEND" = "false:release_roadmap_stopped:stopped true:done_succeeded:handed_over" ] \
    && pass "wait's end edge: successor_kept false goes to release_roadmap_stopped, true to done_succeeded" \
    || fail "wait's end edge: successor_kept false goes to release_roadmap_stopped, true to done_succeeded" "$WEND"
GK=$(jq -r '[.states | to_entries[] | .value.gates.successor_kept? // empty | "\(.type):\(.key)"] | unique | join(",")' "$J")
[ "$GK" = "context-exists:coord/successor_id" ] && pass "successor_kept reads coord/successor_id" || fail "successor_kept reads coord/successor_id" "$GK"
echo; echo "coordinate template structure: $PASS passed, $FAIL failed"; [ "$FAIL" -eq 0 ]
