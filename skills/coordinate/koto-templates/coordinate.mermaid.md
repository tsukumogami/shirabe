```mermaid
stateDiagram-v2
    direction LR
    [*] --> start
    align_call --> land : call: recorded
    align_call --> wait : call: unreadable
    ask_up --> wait : asked: sent
    checks_facts --> checks_notify : gates.checks_facts_verdict.exit_code: 250
    checks_facts --> checks_notify : gates.checks_facts_verdict.exit_code: 251
    checks_facts --> verify : gates.checks_facts_verdict.exit_code: 252
    checks_facts --> wait : gates.checks_facts_verdict.exit_code: 253
    checks_facts --> wait : gates.checks_facts_verdict.exit_code: 135
    checks_facts --> wait : gates.checks_facts_verdict.exit_code: 172
    checks_facts --> surface : gates.checks_facts_verdict.exit_code: 62
    checks_notify --> wait : told: sent
    checks_notify --> wait : told: unreachable
    classify_report --> verify : classification: done, gates.report_pr.exit_code: 0
    classify_report --> wait : classification: done, gates.report_pr.exit_code: 1, vars.ROADMAP_FORM: feature
    classify_report --> roadmap_status : classification: done, gates.report_pr.exit_code: 1, vars.ROADMAP_FORM: milestone
    classify_report --> surface_check : classification: blocked, resolve: own_grant
    classify_report --> surface : classification: blocked, resolve: escalate
    classify_report --> rebrief : classification: needs_fix
    decision_answer --> decision_next : answered: recorded
    decision_answer --> decision_apply : answered: reversal
    decision_apply --> record : change: reversal
    decision_apply --> record : change: deferral
    decision_apply --> pick_facts : change: none
    decision_carry --> decision_next : carried: carried
    decision_evidence --> decision_next : recorded: recorded
    decision_next --> decision_carry : gates.decision_next_verdict.exit_code: 150
    decision_next --> decision_open : gates.decision_next_verdict.exit_code: 151
    decision_next --> decision_answer : gates.decision_next_verdict.exit_code: 152
    decision_next --> decision_evidence : gates.decision_next_verdict.exit_code: 153
    decision_next --> decision_raise : gates.decision_next_verdict.exit_code: 154
    decision_next --> decision_withdraw : gates.decision_next_verdict.exit_code: 155
    decision_next --> decision_reply : gates.decision_next_verdict.exit_code: 156
    decision_next --> decision_redirect : gates.decision_next_verdict.exit_code: 157
    decision_next --> escalate : gates.decision_next_verdict.exit_code: 158
    decision_next --> decision_take : gates.decision_next_verdict.exit_code: 159
    decision_next --> decision_verdict : gates.decision_input.exists: true, gates.decision_next_verdict.exit_code: 160
    decision_next --> pick_facts : gates.decision_next_verdict.exit_code: 161
    decision_next --> classify_report : gates.decision_next_verdict.exit_code: 162
    decision_open --> decision_next : opened: opened
    decision_raise --> decision_next : raised: raised
    decision_redirect --> decision_redirect_send : gates.decision_redirect_verdict.exit_code: 180
    decision_redirect --> record_conflict : gates.decision_redirect_verdict.exit_code: 62
    decision_redirect_send --> decision_next : sent: sent
    decision_reply --> decision_reply_send : gates.decision_reply_verdict.exit_code: 180
    decision_reply --> record_conflict : gates.decision_reply_verdict.exit_code: 62
    decision_reply_send --> decision_next : sent: sent
    decision_take --> decision_next : taken: taken
    decision_verdict --> decision_next : verdict: settle
    decision_verdict --> decision_next : verdict: escalate
    decision_verdict --> decision_next : verdict: hold
    decision_withdraw --> decision_withdraw_send : gates.decision_withdraw_verdict.exit_code: 180
    decision_withdraw --> record_conflict : gates.decision_withdraw_verdict.exit_code: 62
    decision_withdraw_send --> decision_next : sent: sent
    deferral_dispose --> dispatch_check : rewritten: rewritten
    destroy --> teardown_confirm : destroyed: destroyed, gates.row_gone.exit_code: 0
    destroy --> record : destroyed: live
    destroy --> record : destroyed: kept
    destroy --> record : destroyed: retry
    destroy --> teardown_defect : destroyed: defect
    director_hold --> rebrief : copied: rework
    director_hold --> verify : copied: reverify
    director_hold --> wait : copied: wait
    dispatch --> record : dispatched: sent, gates.holding_recorded.exit_code: 0
    dispatch --> failure : dispatched: failed
    dispatch --> wait : dispatched: paused
    dispatch_check --> roadmap_held_check : gates.dispatch_check_verdict.exit_code: 40
    dispatch_check --> deferral_dispose : gates.dispatch_check_verdict.exit_code: 41
    dispatch_check --> record_find : gates.dispatch_check_verdict.exit_code: 42
    dispatch_check --> wait : gates.dispatch_check_verdict.exit_code: 43
    dispatch_check --> pick_facts : gates.dispatch_check_verdict.exit_code: 44
    dispatch_check --> decision_next : gates.dispatch_check_verdict.exit_code: 45
    dispatch_check --> pick_facts : gates.dispatch_check_verdict.exit_code: 46
    dispatch_check --> pick_facts : gates.dispatch_check_verdict.exit_code: 49
    dispatch_check --> failure : gates.dispatch_check_verdict.exit_code: 47
    dispatch_check --> wait : gates.dispatch_check_verdict.exit_code: 48
    escalate --> escalate_send : gates.escalate_verdict.exit_code: 180
    escalate --> record_conflict : gates.escalate_verdict.exit_code: 62
    escalate_send --> decision_next : sent: sent
    escalate_send --> decision_answer : evidence.decision: present, evidence.round: present, sent: answered
    failure --> dispatch_check : move: redispatch
    failure --> decision_raise : move: escalate
    finding_ask --> finding_facts : asked: sent
    finding_ask --> finding_facts : asked: self
    finding_ask --> finding_facts : asked: raised
    finding_ask --> finding_facts : asked: refused
    finding_ask --> finding_facts : asked: worker_gone
    finding_close --> finding_facts : closed: person_answered
    finding_close --> wait : closed: answer_unrecorded
    finding_close --> finding_facts : closed: written
    finding_close --> finding_facts : closed: refused
    finding_close --> wait : closed: end_refused
    finding_close --> wait : closed: read_failed
    finding_facts --> finding_open : gates.finding_facts_verdict.exit_code: 220
    finding_facts --> finding_ask : gates.finding_facts_verdict.exit_code: 221
    finding_facts --> wait : gates.finding_facts_verdict.exit_code: 222
    finding_facts --> finding_trace : gates.finding_facts_verdict.exit_code: 223
    finding_facts --> finding_trace : gates.finding_facts_verdict.exit_code: 224
    finding_facts --> wait : gates.finding_facts_verdict.exit_code: 225
    finding_facts --> finding_close : gates.finding_facts_verdict.exit_code: 226
    finding_facts --> finding_close : gates.finding_facts_verdict.exit_code: 227
    finding_facts --> wait : gates.finding_facts_verdict.exit_code: 228
    finding_facts --> finding_trace : gates.finding_facts_verdict.exit_code: 229
    finding_facts --> finding_ask : gates.finding_facts_verdict.exit_code: 230
    finding_facts --> finding_judge : gates.finding_facts_verdict.exit_code: 231
    finding_facts --> wait : gates.finding_facts_verdict.exit_code: 62
    finding_facts --> wait : gates.finding_facts_verdict.exit_code: 172
    finding_judge --> finding_facts : class: none
    finding_judge --> finding_facts : class: authority
    finding_judge --> finding_facts : class: owner-words
    finding_judge --> finding_facts : class: lost-work
    finding_open --> finding_facts : evidence.finding: present, opened: filed
    finding_open --> record : opened: queued
    finding_open --> wait : opened: refused
    finding_trace --> finding_facts : traced: written
    goal_fit --> land_merge : fit: fits, gates.goal_fit_land.exit_code: 80
    goal_fit --> surface : fit: fits, gates.goal_fit_land.exit_code: 81
    goal_fit --> surface : fit: fits, gates.goal_fit_land.exit_code: 82
    goal_fit --> land_merge : fit: fits_with_follow_ups, gates.goal_fit_land.exit_code: 80
    goal_fit --> surface : fit: fits_with_follow_ups, gates.goal_fit_land.exit_code: 81
    goal_fit --> surface : fit: fits_with_follow_ups, gates.goal_fit_land.exit_code: 82
    goal_fit --> rebrief : fit: gap
    land --> goal_fit : gates.land_verdict.exit_code: 80
    land --> goal_fit : gates.land_verdict.exit_code: 81
    land --> goal_fit : gates.land_verdict.exit_code: 82
    land --> rebrief : gates.land_verdict.exit_code: 83
    land --> verify : gates.land_verdict.exit_code: 53
    land --> failure : gates.land_verdict.exit_code: 84
    land --> surface : gates.land_verdict.exit_code: 85
    land --> rebrief : gates.land_verdict.exit_code: 48
    land --> align_call : gates.land_verdict.exit_code: 86
    land_merge --> merge_confirm : merge: attempted
    land_merge --> failure : merge: failed
    land_merge --> rebrief : merge: paused
    leg_pick --> wait_leg : gates.leg_target.matches: true
    leg_pick --> wait : gates.leg_target.matches: false
    leg_spent --> record : move: replaced
    leg_spent --> surface : move: surface
    merge_confirm --> record : gates.merge_confirm_verdict.exit_code: 90
    merge_confirm --> record : gates.merge_confirm_verdict.exit_code: 91
    merged_facts --> record : gates.merged_facts_verdict.exit_code: 90
    merged_facts --> record : gates.merged_facts_verdict.exit_code: 91
    merged_facts --> wait : gates.merged_facts_verdict.exit_code: 92
    merged_facts --> wait : gates.merged_facts_verdict.exit_code: 46
    milestone_reopen --> record : evidence.unit: present, status: opened
    milestone_reopen --> wait : status: failed
    milestone_verdict --> record : evidence.unit: present, verdict: recorded
    milestone_verdict --> wait : verdict: deferred
    off_path_facts --> record : gates.off_path_facts_verdict.exit_code: 240
    off_path_facts --> record : gates.off_path_facts_verdict.exit_code: 242
    off_path_facts --> record : gates.off_path_facts_verdict.exit_code: 243
    off_path_facts --> wait : gates.off_path_facts_verdict.exit_code: 241
    off_path_facts --> wait : gates.off_path_facts_verdict.exit_code: 172
    off_path_facts --> wait : gates.off_path_facts_verdict.exit_code: 244
    off_path_facts --> wait : gates.off_path_facts_verdict.exit_code: 245
    off_path_facts --> wait : gates.off_path_facts_verdict.exit_code: 46
    origin_hold --> origin_hold : gates.origin_answer.exit_code: 1, owner: raised
    origin_hold --> origin_hold : gates.origin_answer.exit_code: 4, owner: raised
    origin_hold --> take_report : gates.origin_answer.exit_code: 0
    origin_hold --> leg_spent : gates.origin_answer.exit_code: 3
    origin_hold --> surface : gates.origin_answer.exit_code: 2, owner: unreadable
    pick --> dispatch_check : choice: dispatch
    pick --> dispatch_check : choice: scope
    pick --> dispatch_check : choice: scope_ahead
    pick --> decision_raise : choice: await_decision, evidence.unit: present
    pick --> dispatch_check : choice: send_execution
    pick --> ask_up : choice: ask_up
    pick --> wait : choice: hold
    pick_facts --> pick : gates.pick_facts_verdict.exit_code: 30, gates.pick_input.exists: true, gates.pick_slice_input.exists: true
    pick_facts --> roadmap_close : gates.pick_facts_verdict.exit_code: 31
    pick_facts --> rotation_end : gates.pick_facts_verdict.exit_code: 32
    pick_facts --> decision_next : gates.pick_facts_verdict.exit_code: 136
    pick_facts --> wait : gates.pick_facts_verdict.exit_code: 33
    pick_facts --> release_milestone : gates.pick_facts_verdict.exit_code: 34
    pick_facts --> pick_unread : gates.pick_facts_verdict.exit_code: 35
    pick_unread --> wait : go: wait
    posture_ask --> record : merge: permitted
    posture_ask --> record : merge: reserved
    predecessor_carry --> record_find : carry: carried
    predecessor_carry --> record_conflict : carry: refused
    quiet_check --> wait : gates.quiet_check_verdict.exit_code: 100
    quiet_check --> status_message : gates.quiet_check_verdict.exit_code: 101
    quiet_check --> failure : gates.quiet_check_verdict.exit_code: 102
    rebrief --> rebrief_record : sent: sent
    rebrief --> wait : sent: refused
    rebrief --> rebrief_record : sent: worker_gone
    rebrief_record --> wait : gates.rebrief_record_verdict.exit_code: 210
    rebrief_record --> pick_facts : gates.rebrief_record_verdict.exit_code: 211
    rebrief_record --> pick_facts : gates.rebrief_record_verdict.exit_code: 212
    reconcile --> reconcile_pass : gates.reconcile_report.exit_code: 3
    reconcile --> pick_facts : gates.reconcile_handover.exit_code: 0, gates.reconcile_posture.exit_code: 25, gates.reconcile_report.exit_code: 0, reconciled: reported
    reconcile --> posture_ask : gates.reconcile_handover.exit_code: 0, gates.reconcile_posture.exit_code: 26, gates.reconcile_report.exit_code: 0, reconciled: reported
    reconcile_pass --> reconcile : gates.reconcile_pass_verdict.exit_code: 140
    record --> pick_facts : gates.record_verdict.exit_code: 50
    record --> record_conflict : gates.record_verdict.exit_code: 52
    record --> record_conflict : gates.record_verdict.exit_code: 54
    record --> teardown : gates.record_verdict.exit_code: 55
    record_conflict --> record_find : resolution: recheck
    record_conflict --> release_roadmap_stopped : resolution: stop
    record_find --> reconcile_pass : gates.record_find_verdict.exit_code: 10
    record_find --> record_open : gates.record_find_verdict.exit_code: 11
    record_find --> record_open : gates.record_find_verdict.exit_code: 12
    record_find --> record_open : gates.record_find_verdict.exit_code: 13
    record_find --> record_conflict : gates.record_find_verdict.exit_code: 14
    record_find --> record_conflict : gates.record_find_verdict.exit_code: 15
    record_find --> record_conflict : gates.record_find_verdict.exit_code: 16
    record_find --> record_open : gates.record_find_verdict.exit_code: 205
    record_find --> predecessor_carry : gates.record_find_verdict.exit_code: 206
    record_find --> record_conflict : gates.record_find_verdict.exit_code: 172
    record_open --> record_find : opened: opened
    release_milestone --> pick_facts : gates.release_milestone_verdict.exit_code: 58
    release_roadmap_declined --> done_declined : gates.release_roadmap_declined_verdict.exit_code: 58
    release_roadmap_handed_over --> done_handed_over : gates.release_roadmap_handed_over_verdict.exit_code: 58
    release_roadmap_stopped --> done_stopped : gates.release_roadmap_stopped_verdict.exit_code: 58
    report_facts --> report_questions : gates.report_facts_verdict.exit_code: 60, gates.report_input.exists: true
    report_facts --> report_questions : gates.report_facts_verdict.exit_code: 61
    report_facts --> report_questions : gates.report_facts_verdict.exit_code: 62
    report_facts --> report_link : gates.report_facts_verdict.exit_code: 63
    report_facts --> report_questions : gates.report_facts_verdict.exit_code: 64
    report_link --> report_facts : linked: written
    report_link --> surface : linked: refused
    report_questions --> decision_open : gates.report_questions_verdict.exit_code: 170
    report_questions --> classify_report : gates.report_holding.exit_code: 60, gates.report_questions_verdict.exit_code: 11
    report_questions --> wait : gates.report_holding.exit_code: 61, gates.report_questions_verdict.exit_code: 11
    report_questions --> wait : gates.report_holding.exit_code: 62, gates.report_questions_verdict.exit_code: 11
    report_questions --> wait : gates.report_holding.exit_code: 64, gates.report_questions_verdict.exit_code: 11
    report_questions --> rebrief : gates.report_holding.exit_code: 60, gates.report_questions_verdict.exit_code: 171
    report_questions --> rebrief : gates.report_holding.exit_code: 61, gates.report_questions_verdict.exit_code: 171
    report_questions --> rebrief : gates.report_holding.exit_code: 62, gates.report_questions_verdict.exit_code: 171
    report_questions --> wait : gates.report_holding.exit_code: 64, gates.report_questions_verdict.exit_code: 171
    report_questions --> surface : gates.report_questions_verdict.exit_code: 172
    resume_read --> director_hold : gates.resume_route.exit_code: 31
    resume_read --> take_report : gates.resume_route.exit_code: 10
    resume_read --> take_report : gates.resume_route.exit_code: 11
    resume_read --> leg_pick : gates.resume_route.exit_code: 12
    resume_read --> quiet_check : gates.resume_route.exit_code: 13
    resume_read --> decision_apply : gates.resume_route.exit_code: 14
    resume_read --> decision_apply : gates.resume_route.exit_code: 15
    resume_read --> merged_facts : gates.resume_route.exit_code: 16
    resume_read --> finding_facts : gates.resume_route.exit_code: 17
    resume_read --> teardown : gates.resume_route.exit_code: 18
    resume_read --> off_path_facts : gates.resume_route.exit_code: 19
    resume_read --> decision_answer : gates.resume_route.exit_code: 20
    resume_read --> decision_evidence : gates.resume_route.exit_code: 21
    resume_read --> decision_raise : gates.resume_route.exit_code: 22
    resume_read --> roadmap_status : gates.resume_route.exit_code: 23, vars.ROADMAP: {"is_set":true}
    resume_read --> milestone_reopen : gates.resume_route.exit_code: 24, vars.ROADMAP: {"is_set":true}
    resume_read --> wait : gates.resume_route.exit_code: 25
    resume_read --> pick_facts : gates.resume_route.exit_code: 26
    resume_read --> reconcile_pass : gates.resume_route.exit_code: 27
    resume_read --> failure : gates.resume_route.exit_code: 28
    resume_read --> rotation_end : gates.resume_route.exit_code: 29, vars.DISCIPLINE: {"is_set":true}
    resume_read --> release_roadmap_stopped : gates.resume_route.exit_code: 29, gates.successor_kept.exists: false, vars.DISCIPLINE: {"is_set":false}
    resume_read --> checks_facts : gates.resume_route.exit_code: 30
    resume_read --> done_succeeded : gates.resume_route.exit_code: 29, gates.successor_kept.exists: true, vars.DISCIPLINE: {"is_set":false}
    roadmap_blocked --> wait : noted: noted
    roadmap_close --> roadmap_held_close : gates.roadmap_close_verdict.exit_code: 130
    roadmap_close --> roadmap_blocked : gates.roadmap_close_verdict.exit_code: 49
    roadmap_close --> roadmap_blocked : gates.roadmap_close_verdict.exit_code: 131
    roadmap_close --> roadmap_blocked : gates.roadmap_close_verdict.exit_code: 132
    roadmap_close --> roadmap_blocked : gates.roadmap_close_verdict.exit_code: 133
    roadmap_close --> roadmap_blocked : gates.roadmap_close_verdict.exit_code: 134
    roadmap_close --> roadmap_blocked : gates.roadmap_close_verdict.exit_code: 136
    roadmap_close --> roadmap_blocked : gates.roadmap_close_verdict.exit_code: 137
    roadmap_close --> done : gates.roadmap_close_verdict.exit_code: 135
    roadmap_close_step --> done : gates.cut_capture_close.exit_code: 0, gates.successor_kept.exists: false, step: closed
    roadmap_close_step --> done : gates.cut_capture_close.exit_code: -1, gates.successor_kept.exists: false, step: closed
    roadmap_close_step --> done : gates.cut_capture_close.exit_code: 1, gates.successor_kept.exists: false, step: closed
    roadmap_close_step --> done : gates.cut_capture_close.exit_code: 126, gates.successor_kept.exists: false, step: closed
    roadmap_close_step --> done : gates.cut_capture_close.exit_code: 127, gates.successor_kept.exists: false, step: closed
    roadmap_close_step --> done : gates.cut_capture_close.exit_code: 137, gates.successor_kept.exists: false, step: closed
    roadmap_close_step --> done : gates.cut_capture_close.exit_code: 143, gates.successor_kept.exists: false, step: closed
    roadmap_close_step --> done_succeeded : gates.cut_capture_close.exit_code: 0, gates.successor_kept.exists: true, step: closed
    roadmap_close_step --> done_succeeded : gates.cut_capture_close.exit_code: -1, gates.successor_kept.exists: true, step: closed
    roadmap_close_step --> done_succeeded : gates.cut_capture_close.exit_code: 1, gates.successor_kept.exists: true, step: closed
    roadmap_close_step --> done_succeeded : gates.cut_capture_close.exit_code: 126, gates.successor_kept.exists: true, step: closed
    roadmap_close_step --> done_succeeded : gates.cut_capture_close.exit_code: 127, gates.successor_kept.exists: true, step: closed
    roadmap_close_step --> done_succeeded : gates.cut_capture_close.exit_code: 137, gates.successor_kept.exists: true, step: closed
    roadmap_close_step --> done_succeeded : gates.cut_capture_close.exit_code: 143, gates.successor_kept.exists: true, step: closed
    roadmap_close_step --> roadmap_hand_back : gates.cut_capture_close.exit_code: 0, step: handed_over
    roadmap_close_step --> roadmap_hand_back : gates.cut_capture_close.exit_code: -1, step: handed_over
    roadmap_close_step --> roadmap_hand_back : gates.cut_capture_close.exit_code: 1, step: handed_over
    roadmap_close_step --> roadmap_hand_back : gates.cut_capture_close.exit_code: 126, step: handed_over
    roadmap_close_step --> roadmap_hand_back : gates.cut_capture_close.exit_code: 127, step: handed_over
    roadmap_close_step --> roadmap_hand_back : gates.cut_capture_close.exit_code: 137, step: handed_over
    roadmap_close_step --> roadmap_hand_back : gates.cut_capture_close.exit_code: 143, step: handed_over
    roadmap_hand_back --> release_roadmap_handed_over : gates.roadmap_hand_back_verdict.exit_code: 122
    roadmap_hand_back --> roadmap_held_blocked : gates.roadmap_hand_back_verdict.exit_code: 118
    roadmap_held_blocked --> wait : noted: noted
    roadmap_held_check --> take_milestone : gates.roadmap_held_check_verdict.exit_code: 110
    roadmap_held_check --> take_milestone : gates.roadmap_held_check_verdict.exit_code: 113
    roadmap_held_check --> release_roadmap_declined : gates.roadmap_held_check_verdict.exit_code: 112
    roadmap_held_check --> roadmap_held_blocked : gates.roadmap_held_check_verdict.exit_code: 114
    roadmap_held_check --> roadmap_held_blocked : gates.roadmap_held_check_verdict.exit_code: 115
    roadmap_held_check --> roadmap_held_blocked : gates.roadmap_held_check_verdict.exit_code: 116
    roadmap_held_check --> roadmap_held_blocked : gates.roadmap_held_check_verdict.exit_code: 117
    roadmap_held_check --> roadmap_held_blocked : gates.roadmap_held_check_verdict.exit_code: 118
    roadmap_held_close --> roadmap_close_step : gates.roadmap_held_close_verdict.exit_code: 110
    roadmap_held_close --> roadmap_close_step : gates.roadmap_held_close_verdict.exit_code: 119
    roadmap_held_close --> release_roadmap_declined : gates.roadmap_held_close_verdict.exit_code: 112
    roadmap_held_close --> roadmap_held_blocked : gates.roadmap_held_close_verdict.exit_code: 114
    roadmap_held_close --> roadmap_held_blocked : gates.roadmap_held_close_verdict.exit_code: 115
    roadmap_held_close --> roadmap_held_blocked : gates.roadmap_held_close_verdict.exit_code: 116
    roadmap_held_close --> roadmap_held_blocked : gates.roadmap_held_close_verdict.exit_code: 117
    roadmap_held_close --> roadmap_held_blocked : gates.roadmap_held_close_verdict.exit_code: 118
    roadmap_held_close --> roadmap_held_blocked : gates.roadmap_held_close_verdict.exit_code: 120
    roadmap_held_close --> roadmap_held_blocked : gates.roadmap_held_close_verdict.exit_code: 121
    roadmap_held_take --> start_posture : gates.roadmap_held_take_verdict.exit_code: 110
    roadmap_held_take --> start_posture : gates.roadmap_held_take_verdict.exit_code: 111
    roadmap_held_take --> release_roadmap_declined : gates.roadmap_held_take_verdict.exit_code: 112
    roadmap_status --> record : evidence.unit: present, status: opened
    roadmap_status --> milestone_verdict : evidence.unit: present, status: verdict_owed
    roadmap_status --> wait : status: failed
    rotation_end --> done : gates.reasoning_written.exit_code: 0, gates.successor_kept.exists: false, reasoning: written
    rotation_end --> done_succeeded : gates.reasoning_written.exit_code: 0, gates.successor_kept.exists: true, reasoning: written
    start --> take_roadmap : gates.start_verdict.exit_code: 20
    start --> start_posture : gates.start_verdict.exit_code: 21
    start --> done_not_active : gates.start_verdict.exit_code: 22
    start_posture --> record_find : gates.start_posture_verdict.exit_code: 25
    start_posture --> record_find : gates.start_posture_verdict.exit_code: 26
    status_message --> wait : sent: sent
    surface --> record : surfaced: merge_table
    surface --> surface_check : surfaced: blocker
    surface --> decision_raise : surfaced: decision
    surface_check --> wait : gates.need_verdict.exit_code: 190
    surface_check --> wait : gates.need_verdict.exit_code: 191
    surface_check --> surface : gates.need_verdict.exit_code: 62
    take_milestone --> take_milestone_write : gates.take_milestone_verdict.exit_code: 23
    take_milestone --> dispatch : gates.take_milestone_verdict.exit_code: 24
    take_milestone --> pick_facts : gates.take_milestone_verdict.exit_code: 27
    take_milestone --> pick_facts : gates.take_milestone_verdict.exit_code: 28
    take_milestone --> pick_facts : gates.take_milestone_verdict.exit_code: 46
    take_milestone_write --> dispatch : gates.take_milestone_write_verdict.exit_code: 29
    take_milestone_write --> release_milestone : gates.take_milestone_write_verdict.exit_code: 56
    take_milestone_write --> wait : gates.take_milestone_write_verdict.exit_code: 57
    take_report --> report_facts : gates.report_present.matches: true, gates.report_source_ok.exit_code: 0
    take_report --> wait : gates.report_source_ok.exit_code: 1
    take_report --> report_facts : gates.report_present.matches: true, gates.report_source_ok.exit_code: 4
    take_report --> wait : gates.report_present.matches: false, gates.report_source_ok.exit_code: 4, withdrawn: withdrawn
    take_report --> origin_hold : gates.report_present.matches: true, gates.report_source_ok.exit_code: 5
    take_report --> wait : gates.report_present.matches: false, gates.report_source_ok.exit_code: 5, withdrawn: withdrawn
    take_report --> wait : gates.report_present.matches: false, gates.report_source_ok.exit_code: 0, withdrawn: withdrawn
    take_report --> surface : gates.report_source_ok.exit_code: 3
    take_report --> wait : gates.report_source_ok.exit_code: 2, withdrawn: withdrawn
    take_report --> surface : gates.report_source_ok.exit_code: 2, withdrawn: unreadable
    take_roadmap --> take_roadmap_write : gates.take_roadmap_verdict.exit_code: 23
    take_roadmap --> roadmap_held_take : gates.take_roadmap_verdict.exit_code: 24
    take_roadmap --> done_declined : gates.take_roadmap_verdict.exit_code: 27
    take_roadmap --> start_posture : gates.take_roadmap_verdict.exit_code: 28
    take_roadmap_write --> roadmap_held_take : gates.take_roadmap_write_verdict.exit_code: 29
    take_roadmap_write --> release_roadmap_declined : gates.take_roadmap_write_verdict.exit_code: 56
    take_roadmap_write --> done_declined : gates.take_roadmap_write_verdict.exit_code: 57
    teardown --> teardown_handoff : teardown: stopped
    teardown --> teardown_handoff : teardown: removed
    teardown --> record : teardown: kept
    teardown_confirm --> record : gates.confirm_verdict.exit_code: 202
    teardown_confirm --> teardown_defect : gates.confirm_verdict.exit_code: 203
    teardown_defect --> record : gates.defect_verdict.exit_code: 204
    teardown_handoff --> destroy : gates.handoff_verdict.exit_code: 200
    teardown_handoff --> teardown_defect : gates.handoff_verdict.exit_code: 201
    verified_confirm --> land : gates.verified_confirm_verdict.exit_code: 50
    verified_confirm --> record_conflict : gates.verified_confirm_verdict.exit_code: 52
    verified_confirm --> verify : gates.verified_confirm_verdict.exit_code: 53
    verified_confirm --> record_conflict : gates.verified_confirm_verdict.exit_code: 54
    verify --> verify_board : predicted: recorded
    verify_board --> verified_confirm : gates.verify_board_verdict.exit_code: 70
    verify_board --> failure : gates.verify_board_verdict.exit_code: 71
    verify_board --> wait : gates.verify_board_verdict.exit_code: 72
    verify_board --> wait : gates.verify_board_verdict.exit_code: 73
    verify_board --> wait : gates.verify_board_verdict.exit_code: 78
    verify_board --> rebrief : gates.verify_board_verdict.exit_code: 79
    verify_board --> surface : gates.verify_board_verdict.exit_code: 74
    verify_board --> surface : gates.verify_board_verdict.exit_code: 75
    verify_board --> surface : gates.verify_board_verdict.exit_code: 76
    verify_board --> wait : gates.verify_board_verdict.exit_code: 77
    wait --> resume_read : event: director-hold
    wait --> resume_read : event: report
    wait --> resume_read : event: progress
    wait --> resume_read : event: leg
    wait --> resume_read : event: quiet
    wait --> resume_read : event: decision
    wait --> resume_read : event: deferral
    wait --> resume_read : event: merged
    wait --> resume_read : event: misbehavior
    wait --> resume_read : event: retire
    wait --> resume_read : event: off-path
    wait --> resume_read : event: answer, evidence.decision: present, evidence.round: present
    wait --> resume_read : event: evidence, evidence.decision: present
    wait --> resume_read : event: raise
    wait --> resume_read : event: landed, vars.ROADMAP: {"is_set":true}
    wait --> resume_read : event: failure, evidence.unit: present, vars.ROADMAP: {"is_set":true}
    wait --> resume_read : event: resume
    wait --> resume_read : event: moved
    wait --> resume_read : event: redispatch
    wait --> resume_read : event: end, vars.DISCIPLINE: {"is_set":true}
    wait --> resume_read : event: end, gates.successor_kept.exists: false, vars.DISCIPLINE: {"is_set":false}
    wait --> resume_read : event: checks
    wait --> resume_read : event: end, gates.successor_kept.exists: true, vars.DISCIPLINE: {"is_set":false}
    wait_leg --> take_report : gates.leg_origin.exit_code: 0, gates.leg_result.disposition: resolved, gates.leg_result.source: promoted
    wait_leg --> origin_hold : gates.leg_origin.exit_code: 3, gates.leg_result.disposition: resolved, gates.leg_result.source: promoted
    wait_leg --> origin_hold : gates.leg_origin.exit_code: 4, gates.leg_result.disposition: resolved, gates.leg_result.source: promoted
    wait_leg --> origin_hold : gates.leg_origin.exit_code: 2, gates.leg_result.disposition: resolved, gates.leg_result.source: promoted
    wait_leg --> leg_spent : gates.leg_result.disposition: resolved, gates.leg_result.source: explicit
    wait_leg --> leg_spent : gates.leg_result.disposition: resolved, gates.leg_result.source: refused
    wait_leg --> leg_spent : gates.leg_result.disposition: abandoned
    wait_leg --> leg_spent : gates.leg_result.disposition: missing
    wait_leg --> leg_pick : gates.leg_result.disposition: open, watch: rescan
    wait_leg --> wait : gates.leg_result.disposition: open, watch: back
    done --> [*]
    done_declined --> [*]
    done_handed_over --> [*]
    done_not_active --> [*]
    done_stopped --> [*]
    done_succeeded --> [*]
    note left of checks_facts
        gate: checks_facts_verdict
    end note
    note left of classify_report
        gate: report_pr
    end note
    note left of decision_next
        gate: decision_input
    end note
    note left of decision_next
        gate: decision_next_verdict
    end note
    note left of decision_redirect
        gate: decision_redirect_verdict
    end note
    note left of decision_reply
        gate: decision_reply_verdict
    end note
    note left of decision_withdraw
        gate: decision_withdraw_verdict
    end note
    note left of destroy
        gate: row_gone
    end note
    note left of dispatch
        gate: holding_recorded
    end note
    note left of dispatch_check
        gate: dispatch_check_verdict
    end note
    note left of escalate
        gate: escalate_verdict
    end note
    note left of finding_facts
        gate: finding_facts_verdict
    end note
    note left of goal_fit
        gate: goal_fit_land
    end note
    note left of land
        gate: land_verdict
    end note
    note left of leg_pick
        gate: leg_target
    end note
    note left of merge_confirm
        gate: merge_confirm_verdict
    end note
    note left of merged_facts
        gate: merged_facts_verdict
    end note
    note left of off_path_facts
        gate: off_path_facts_verdict
    end note
    note left of origin_hold
        gate: origin_answer
    end note
    note left of pick_facts
        gate: cut_capture_loop
    end note
    note left of pick_facts
        gate: pick_facts_verdict
    end note
    note left of pick_facts
        gate: pick_input
    end note
    note left of pick_facts
        gate: pick_slice_input
    end note
    note left of quiet_check
        gate: quiet_check_verdict
    end note
    note left of rebrief_record
        gate: rebrief_record_verdict
    end note
    note left of reconcile
        gate: reconcile_handover
    end note
    note left of reconcile
        gate: reconcile_posture
    end note
    note left of reconcile
        gate: reconcile_report
    end note
    note left of reconcile_pass
        gate: cut_capture_takeover
    end note
    note left of reconcile_pass
        gate: reconcile_pass_verdict
    end note
    note left of record
        gate: record_verdict
    end note
    note left of record_find
        gate: record_find_verdict
    end note
    note left of release_milestone
        gate: release_milestone_verdict
    end note
    note left of release_roadmap_declined
        gate: release_roadmap_declined_verdict
    end note
    note left of release_roadmap_handed_over
        gate: release_roadmap_handed_over_verdict
    end note
    note left of release_roadmap_stopped
        gate: release_roadmap_stopped_verdict
    end note
    note left of report_facts
        gate: report_facts_verdict
    end note
    note left of report_facts
        gate: report_input
    end note
    note left of report_questions
        gate: report_holding
    end note
    note left of report_questions
        gate: report_questions_verdict
    end note
    note left of resume_read
        gate: resume_route
    end note
    note left of resume_read
        gate: successor_kept
    end note
    note left of roadmap_close
        gate: roadmap_close_verdict
    end note
    note left of roadmap_close_step
        gate: cut_capture_close
    end note
    note left of roadmap_close_step
        gate: successor_kept
    end note
    note left of roadmap_hand_back
        gate: roadmap_hand_back_verdict
    end note
    note left of roadmap_held_check
        gate: roadmap_held_check_verdict
    end note
    note left of roadmap_held_close
        gate: roadmap_held_close_verdict
    end note
    note left of roadmap_held_take
        gate: roadmap_held_take_verdict
    end note
    note left of rotation_end
        gate: cut_capture_close
    end note
    note left of rotation_end
        gate: reasoning_written
    end note
    note left of rotation_end
        gate: successor_kept
    end note
    note left of start
        gate: start_verdict
    end note
    note left of start_posture
        gate: start_posture_verdict
    end note
    note left of surface_check
        gate: need_verdict
    end note
    note left of take_milestone
        gate: take_milestone_verdict
    end note
    note left of take_milestone_write
        gate: take_milestone_write_verdict
    end note
    note left of take_report
        gate: cut_capture_loop
    end note
    note left of take_report
        gate: report_present
    end note
    note left of take_report
        gate: report_source_ok
    end note
    note left of take_roadmap
        gate: take_roadmap_verdict
    end note
    note left of take_roadmap_write
        gate: take_roadmap_write_verdict
    end note
    note left of teardown_confirm
        gate: confirm_verdict
    end note
    note left of teardown_defect
        gate: defect_verdict
    end note
    note left of teardown_handoff
        gate: handoff_verdict
    end note
    note left of verified_confirm
        gate: verified_confirm_verdict
    end note
    note left of verify_board
        gate: verify_board_verdict
    end note
    note left of wait
        gate: successor_kept
    end note
    note left of wait_leg
        gate: leg_origin
    end note
    note left of wait_leg
        gate: leg_result
    end note
```
