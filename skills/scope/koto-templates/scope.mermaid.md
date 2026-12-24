```mermaid
stateDiagram-v2
    direction LR
    [*] --> intake
    bail --> exit_abandonment : bail_ack: force_materialize, gates.child_intermediate_present.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    bail --> exit_abandonment : bail_ack: force_materialize, gates.child_intermediate_present.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    bail --> exit_abandonment : bail_ack: force_materialize, gates.child_intermediate_present.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    bail --> done_cancelled : bail_ack: cancel, vars.UNIT_ENDED: {"is_set":false}
    bail --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    branch_check --> resume_route : gates.on_named_non_default_branch.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    branch_check --> resume_route : branch_status: override, gates.on_named_non_default_branch.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    branch_check --> bail : branch_status: blocked, gates.on_named_non_default_branch.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    branch_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    chain_proposal --> hop_brief : author_decision: proceed, vars.UNIT_ENDED: {"is_set":false}
    chain_proposal --> discovery : author_decision: adjust, vars.UNIT_ENDED: {"is_set":false}
    chain_proposal --> bail : author_decision: bail, vars.UNIT_ENDED: {"is_set":false}
    chain_proposal --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    check_exit --> exit_abandonment : vars.UNIT_ENDED: {"is_set":false}
    check_exit --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    cleanup_abandonment --> done_abandonment : cleanup_result: done, gates.exit_recorded.matches: true, vars.UNIT_ENDED: {"is_set":false}
    cleanup_abandonment --> done_error : cleanup_result: done, gates.exit_recorded.matches: false, vars.UNIT_ENDED: {"is_set":false}
    cleanup_abandonment --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    cleanup_full_run --> done_full_run : cleanup_result: done, gates.exit_recorded.matches: true, gates.mode_multi.matches: true, vars.UNIT_ENDED: {"is_set":false}
    cleanup_full_run --> done_full_run : cleanup_result: done, gates.exit_recorded.matches: true, gates.mode_multi.matches: false, vars.UNIT_ENDED: {"is_set":false}
    cleanup_full_run --> done_error : cleanup_result: done, gates.exit_recorded.matches: false, vars.UNIT_ENDED: {"is_set":false}
    cleanup_full_run --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    cleanup_re_evaluation --> done_re_evaluation : cleanup_result: done, gates.exit_recorded.matches: true, vars.UNIT_ENDED: {"is_set":false}
    cleanup_re_evaluation --> done_error : cleanup_result: done, gates.exit_recorded.matches: false, vars.UNIT_ENDED: {"is_set":false}
    cleanup_re_evaluation --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    decide_first --> waiting_record : decide_outcome: raised, gates.attempt_recorded.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> hop_brief : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 30, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> hop_prd : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 31, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> hop_design : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 32, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> hop_plan : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 33, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> full_run_blocked : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 34, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> bail : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 30, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> bail : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 31, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> bail : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 32, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> bail : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 33, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> exit_abandonment : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 34, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    discovery --> chain_proposal : discovery_result: proposed, vars.UNIT_ENDED: {"is_set":false}
    discovery --> bail : discovery_result: blocked, vars.UNIT_ENDED: {"is_set":false}
    discovery --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    executed_report --> done_executed : gates.executed_live.matches: true, gates.executed_one.matches: true, vars.UNIT_ENDED: {"is_set":false}
    executed_report --> done_error : gates.executed_live.matches: false, gates.executed_one.matches: true, vars.UNIT_ENDED: {"is_set":false}
    executed_report --> done_error : gates.executed_one.matches: false, vars.UNIT_ENDED: {"is_set":false}
    executed_report --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    exit_abandonment --> publish_abandonment : gates.forced_artifact_present.matches: true, gates.intent_declared.exit_code: 0, retry_or_cancel: retry, vars.UNIT_ENDED: {"is_set":false}
    exit_abandonment --> cleanup_abandonment : gates.forced_artifact_present.matches: true, gates.intent_declared.exit_code: 1, retry_or_cancel: retry, vars.UNIT_ENDED: {"is_set":false}
    exit_abandonment --> exit_abandonment : gates.forced_artifact_present.matches: false, retry_or_cancel: retry, vars.UNIT_ENDED: {"is_set":false}
    exit_abandonment --> done_cancelled : retry_or_cancel: cancel, vars.UNIT_ENDED: {"is_set":false}
    exit_abandonment --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    exit_full_run --> publish_full_run : evidence.exit_artifacts: present, gates.chain_complete.exit_code: 0, gates.intent_declared.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    exit_full_run --> cleanup_full_run : evidence.exit_artifacts: present, gates.chain_complete.exit_code: 0, gates.intent_declared.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    exit_full_run --> full_run_blocked : evidence.exit_artifacts: present, gates.chain_complete.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    exit_full_run --> full_run_blocked : evidence.exit_artifacts: present, gates.chain_complete.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    exit_full_run --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    exit_re_evaluation --> publish_re_evaluation : gates.decision_record_present.exit_code: 0, gates.intent_declared.exit_code: 0, retry_or_abandon: retry, vars.UNIT_ENDED: {"is_set":false}
    exit_re_evaluation --> cleanup_re_evaluation : gates.decision_record_present.exit_code: 0, gates.intent_declared.exit_code: 1, retry_or_abandon: retry, vars.UNIT_ENDED: {"is_set":false}
    exit_re_evaluation --> exit_re_evaluation : gates.decision_record_present.exit_code: 1, retry_or_abandon: retry, vars.UNIT_ENDED: {"is_set":false}
    exit_re_evaluation --> exit_abandonment : retry_or_abandon: abandon, vars.UNIT_ENDED: {"is_set":false}
    exit_re_evaluation --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    finalize --> exit_full_run : exit: full-run, vars.UNIT_ENDED: {"is_set":false}
    finalize --> exit_re_evaluation : exit: re-evaluation, vars.UNIT_ENDED: {"is_set":false}
    finalize --> exit_abandonment : exit: abandonment-forced, vars.UNIT_ENDED: {"is_set":false}
    finalize --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    fold --> bail : vars.UNIT_ENDED: {"is_set":false}, verdict: bail
    fold --> check_exit : gates.fold_documents.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, verdict: check_unsatisfiable
    fold --> finalize : gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, verdict: keep
    fold --> finalize : gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, verdict: absorb
    fold --> hop_plan : gates.design_present.exit_code: 0, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, verdict: keep
    fold --> hop_plan : gates.design_present.exit_code: 0, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, verdict: absorb
    fold --> hop_design : gates.design_present.exit_code: 1, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, verdict: keep
    fold --> hop_design : gates.design_present.exit_code: 1, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, verdict: absorb
    fold --> hop_design : gates.design_present.exit_code: 2, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, verdict: keep
    fold --> hop_design : gates.design_present.exit_code: 2, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, verdict: absorb
    fold --> hop_plan : gates.design_present.exit_code: 0, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}, verdict: keep
    fold --> hop_plan : gates.design_present.exit_code: 0, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}, verdict: absorb
    fold --> hop_design : gates.design_present.exit_code: 1, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}, verdict: keep
    fold --> hop_design : gates.design_present.exit_code: 1, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}, verdict: absorb
    fold --> hop_design : gates.design_present.exit_code: 2, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}, verdict: keep
    fold --> hop_design : gates.design_present.exit_code: 2, gates.fold_documents.exit_code: 0, gates.plan_present.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}, verdict: absorb
    fold --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    full_run_blocked --> publish_full_run : gates.chain_complete.exit_code: 0, gates.intent_declared.exit_code: 0, next_move: recheck, vars.UNIT_ENDED: {"is_set":false}
    full_run_blocked --> cleanup_full_run : gates.chain_complete.exit_code: 0, gates.intent_declared.exit_code: 1, next_move: recheck, vars.UNIT_ENDED: {"is_set":false}
    full_run_blocked --> full_run_blocked : gates.chain_complete.exit_code: 1, next_move: recheck, vars.UNIT_ENDED: {"is_set":false}
    full_run_blocked --> full_run_blocked : gates.chain_complete.exit_code: 2, next_move: recheck, vars.UNIT_ENDED: {"is_set":false}
    full_run_blocked --> decide_first : next_move: abandon, vars.UNIT_ENDED: {"is_set":false}
    full_run_blocked --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    hop_brief --> check_exit : gates.brief_document.exit_code: 1, outcome: check_unsatisfiable, vars.UNIT_ENDED: {"is_set":false}
    hop_brief --> hop_prd : gates.brief_complete.exit_code: 0, gates.brief_document.exit_code: 0, outcome: landed, vars.UNIT_ENDED: {"is_set":false}
    hop_brief --> hop_prd : outcome: skipped, vars.UNIT_ENDED: {"is_set":false}
    hop_brief --> exit_re_evaluation : outcome: rejected, vars.UNIT_ENDED: {"is_set":false}
    hop_brief --> decide_first : outcome: bail, vars.UNIT_ENDED: {"is_set":false}
    hop_brief --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    hop_design --> check_exit : gates.design_document.exit_code: 1, outcome: check_unsatisfiable, vars.UNIT_ENDED: {"is_set":false}
    hop_design --> fold : gates.design_complete.exit_code: 0, gates.design_document.exit_code: 0, outcome: landed, vars.UNIT_ENDED: {"is_set":false}
    hop_design --> hop_plan : outcome: skipped, vars.UNIT_ENDED: {"is_set":false}
    hop_design --> exit_re_evaluation : outcome: rejected, vars.UNIT_ENDED: {"is_set":false}
    hop_design --> decide_first : outcome: bail, vars.UNIT_ENDED: {"is_set":false}
    hop_design --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    hop_plan --> check_exit : gates.plan_document.exit_code: 1, outcome: check_unsatisfiable, vars.UNIT_ENDED: {"is_set":false}
    hop_plan --> fold : gates.plan_complete.exit_code: 0, gates.plan_document.exit_code: 0, gates.plan_filing.exit_code: 0, gates.plan_mode_consistent.exit_code: 0, outcome: landed, vars.UNIT_ENDED: {"is_set":false}
    hop_plan --> fold : gates.filing_approval.matches: true, gates.plan_complete.exit_code: 0, gates.plan_document.exit_code: 0, gates.plan_filing.exit_code: 3, gates.plan_mode_consistent.exit_code: 0, outcome: landed, vars.UNIT_ENDED: {"is_set":false}
    hop_plan --> bail : gates.filing_approval.matches: false, gates.plan_complete.exit_code: 0, gates.plan_filing.exit_code: 3, gates.plan_mode_consistent.exit_code: 0, outcome: landed, vars.UNIT_ENDED: {"is_set":false}
    hop_plan --> bail : gates.plan_complete.exit_code: 0, gates.plan_filing.exit_code: 1, gates.plan_mode_consistent.exit_code: 0, outcome: landed, vars.UNIT_ENDED: {"is_set":false}
    hop_plan --> bail : gates.plan_complete.exit_code: 0, gates.plan_mode_consistent.exit_code: 1, outcome: landed, vars.UNIT_ENDED: {"is_set":false}
    hop_plan --> finalize : outcome: skipped, vars.UNIT_ENDED: {"is_set":false}
    hop_plan --> decide_first : outcome: bail, vars.UNIT_ENDED: {"is_set":false}
    hop_plan --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    hop_prd --> check_exit : gates.prd_document.exit_code: 1, outcome: check_unsatisfiable, vars.UNIT_ENDED: {"is_set":false}
    hop_prd --> fold : gates.prd_complete.exit_code: 0, gates.prd_document.exit_code: 0, outcome: landed, vars.UNIT_ENDED: {"is_set":false}
    hop_prd --> hop_design : outcome: skipped, vars.UNIT_ENDED: {"is_set":false}
    hop_prd --> exit_re_evaluation : outcome: rejected, vars.UNIT_ENDED: {"is_set":false}
    hop_prd --> decide_first : outcome: bail, vars.UNIT_ENDED: {"is_set":false}
    hop_prd --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    hop_select --> hop_brief : gates.sel_brief.matches: true, vars.UNIT_ENDED: {"is_set":false}
    hop_select --> hop_prd : gates.sel_brief.matches: false, gates.sel_prd.matches: true, vars.UNIT_ENDED: {"is_set":false}
    hop_select --> hop_design : gates.sel_brief.matches: false, gates.sel_design.matches: true, gates.sel_prd.matches: false, vars.UNIT_ENDED: {"is_set":false}
    hop_select --> hop_plan : gates.sel_brief.matches: false, gates.sel_design.matches: false, gates.sel_plan.matches: true, gates.sel_prd.matches: false, vars.UNIT_ENDED: {"is_set":false}
    hop_select --> hop_brief : gates.first_open.exit_code: 11, gates.sel_brief.matches: false, gates.sel_design.matches: false, gates.sel_plan.matches: false, gates.sel_prd.matches: false, vars.UNIT_ENDED: {"is_set":false}
    hop_select --> hop_prd : gates.first_open.exit_code: 12, gates.sel_brief.matches: false, gates.sel_design.matches: false, gates.sel_plan.matches: false, gates.sel_prd.matches: false, vars.UNIT_ENDED: {"is_set":false}
    hop_select --> hop_design : gates.first_open.exit_code: 13, gates.sel_brief.matches: false, gates.sel_design.matches: false, gates.sel_plan.matches: false, gates.sel_prd.matches: false, vars.UNIT_ENDED: {"is_set":false}
    hop_select --> hop_plan : gates.first_open.exit_code: 14, gates.sel_brief.matches: false, gates.sel_design.matches: false, gates.sel_plan.matches: false, gates.sel_prd.matches: false, vars.UNIT_ENDED: {"is_set":false}
    hop_select --> finalize : gates.first_open.exit_code: 0, gates.sel_brief.matches: false, gates.sel_design.matches: false, gates.sel_plan.matches: false, gates.sel_prd.matches: false, vars.UNIT_ENDED: {"is_set":false}
    hop_select --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    intake --> branch_check : gates.intake_ok.matches: true, vars.UNIT_ENDED: {"is_set":false}
    intake --> done_refused : gates.intake_ok.matches: false, gates.intake_refused.matches: true, vars.UNIT_ENDED: {"is_set":false}
    intake --> done_error : gates.intake_ok.matches: false, gates.intake_refused.matches: false, vars.UNIT_ENDED: {"is_set":false}
    intake --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    publish_abandonment --> cleanup_abandonment : gates.published.exit_code: 0, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_abandonment --> done_error : gates.publish_push.matches: true, gates.published.exit_code: 1, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_abandonment --> done_error : gates.publish_push.matches: false, gates.published.exit_code: 1, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_abandonment --> done_error : gates.publish_push.matches: true, gates.published.exit_code: 2, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_abandonment --> done_error : gates.publish_push.matches: false, gates.published.exit_code: 2, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_abandonment --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    publish_full_run --> cleanup_full_run : gates.published.exit_code: 0, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_full_run --> done_error : gates.publish_push.matches: true, gates.published.exit_code: 1, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_full_run --> done_error : gates.publish_push.matches: false, gates.published.exit_code: 1, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_full_run --> done_error : gates.publish_push.matches: true, gates.published.exit_code: 2, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_full_run --> done_error : gates.publish_push.matches: false, gates.published.exit_code: 2, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_full_run --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    publish_re_evaluation --> cleanup_re_evaluation : gates.published.exit_code: 0, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_re_evaluation --> done_error : gates.publish_push.matches: true, gates.published.exit_code: 1, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_re_evaluation --> done_error : gates.publish_push.matches: false, gates.published.exit_code: 1, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_re_evaluation --> done_error : gates.publish_push.matches: true, gates.published.exit_code: 2, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_re_evaluation --> done_error : gates.publish_push.matches: false, gates.published.exit_code: 2, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    publish_re_evaluation --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    republish --> republish_record : gates.published.exit_code: 0, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    republish --> done_error : gates.publish_push.matches: true, gates.published.exit_code: 1, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    republish --> done_error : gates.publish_push.matches: false, gates.published.exit_code: 1, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    republish --> done_error : gates.publish_push.matches: true, gates.published.exit_code: 2, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    republish --> done_error : gates.publish_push.matches: false, gates.published.exit_code: 2, publish_result: attempted, vars.UNIT_ENDED: {"is_set":false}
    republish --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    republish_record --> done_republished : gates.exit_recorded.matches: true, gates.mode_multi.matches: true, vars.UNIT_ENDED: {"is_set":false}
    republish_record --> done_republished : gates.exit_recorded.matches: true, gates.mode_multi.matches: false, vars.UNIT_ENDED: {"is_set":false}
    republish_record --> done_error : gates.exit_recorded.matches: false, vars.UNIT_ENDED: {"is_set":false}
    republish_record --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    resume_boundary --> exit_re_evaluation : boundary_choice: re_evaluate, vars.UNIT_ENDED: {"is_set":false}
    resume_boundary --> setup : boundary_choice: revise, vars.UNIT_ENDED: {"is_set":false}
    resume_boundary --> done_cancelled : boundary_choice: bail, vars.UNIT_ENDED: {"is_set":false}
    resume_boundary --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    resume_draft --> setup : draft_choice: continue, vars.UNIT_ENDED: {"is_set":false}
    resume_draft --> setup : draft_choice: discard, vars.UNIT_ENDED: {"is_set":false}
    resume_draft --> done_cancelled : draft_choice: bail, vars.UNIT_ENDED: {"is_set":false}
    resume_draft --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    resume_exit_set --> finalize : exit_set_choice: revise, vars.UNIT_ENDED: {"is_set":false}
    resume_exit_set --> setup : exit_set_choice: start_fresh, vars.UNIT_ENDED: {"is_set":false}
    resume_exit_set --> done_cancelled : exit_set_choice: bail, vars.UNIT_ENDED: {"is_set":false}
    resume_exit_set --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    resume_malformed --> setup : malformed_choice: discard, vars.UNIT_ENDED: {"is_set":false}
    resume_malformed --> done_cancelled : malformed_choice: stop, vars.UNIT_ENDED: {"is_set":false}
    resume_malformed --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    resume_route --> setup : gates.ladder.exit_code: 10, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> setup : gates.ladder.exit_code: 11, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> setup : gates.ladder.exit_code: 12, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> setup : gates.ladder.exit_code: 49, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> discovery : gates.ladder.exit_code: 20, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> hop_select : gates.ladder.exit_code: 21, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> finalize : gates.ladder.exit_code: 22, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> resume_stale : gates.ladder.exit_code: 24, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> resume_malformed : gates.ladder.exit_code: 25, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> resume_exit_set : gates.ladder.exit_code: 26, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> publish_full_run : gates.ladder.exit_code: 27, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> publish_re_evaluation : gates.ladder.exit_code: 28, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> publish_abandonment : gates.ladder.exit_code: 29, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> republish : gates.ladder.exit_code: 40, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> done_refused : gates.ladder.exit_code: 41, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> done_refused : gates.ladder.exit_code: 42, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> resume_draft : gates.ladder.exit_code: 43, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> executed_report : gates.ladder.exit_code: 44, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> resume_boundary : gates.ladder.exit_code: 45, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> resume_draft : gates.ladder.exit_code: 46, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> resume_boundary : gates.ladder.exit_code: 47, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> resume_draft : gates.ladder.exit_code: 48, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> resume_draft : gates.ladder.exit_code: 50, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> setup : gates.ladder.exit_code: 60, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> setup : gates.ladder.exit_code: 61, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> setup : gates.ladder.exit_code: 62, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> setup : gates.ladder.exit_code: 63, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> done_error : gates.ladder.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    resume_route --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    resume_stale --> discovery : gates.pointer.exit_code: 20, stale_choice: resume, vars.UNIT_ENDED: {"is_set":false}
    resume_stale --> hop_select : gates.pointer.exit_code: 21, stale_choice: resume, vars.UNIT_ENDED: {"is_set":false}
    resume_stale --> finalize : gates.pointer.exit_code: 22, stale_choice: resume, vars.UNIT_ENDED: {"is_set":false}
    resume_stale --> exit_abandonment : stale_choice: force_materialize, vars.UNIT_ENDED: {"is_set":false}
    resume_stale --> setup : stale_choice: discard, vars.UNIT_ENDED: {"is_set":false}
    resume_stale --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    setup --> hop_select : gates.held_take_refused.matches: false, gates.resume_hop_set.matches: true, setup_result: ready, vars.UNIT_ENDED: {"is_set":false}
    setup --> discovery : gates.held_take_refused.matches: false, gates.resume_hop_set.matches: false, setup_result: ready, vars.UNIT_ENDED: {"is_set":false}
    setup --> bail : gates.held_take_refused.matches: true, setup_result: ready, vars.UNIT_ENDED: {"is_set":false}
    setup --> bail : setup_result: blocked, vars.UNIT_ENDED: {"is_set":false}
    setup --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    waiting_record --> done_waiting : gates.question_recorded.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    waiting_record --> decide_first : gates.question_recorded.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    waiting_record --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    done_abandonment --> [*]
    done_cancelled --> [*]
    done_error --> [*]
    done_executed --> [*]
    done_full_run --> [*]
    done_re_evaluation --> [*]
    done_refused --> [*]
    done_republished --> [*]
    done_waiting --> [*]
    unit_ended --> [*]
    note left of bail
        gate: child_intermediate_present
    end note
    note left of branch_check
        gate: on_named_non_default_branch
    end note
    note left of cleanup_abandonment
        gate: exit_recorded
    end note
    note left of cleanup_full_run
        gate: exit_recorded
    end note
    note left of cleanup_full_run
        gate: mode_multi
    end note
    note left of cleanup_re_evaluation
        gate: exit_recorded
    end note
    note left of decide_first
        gate: attempt_recorded
    end note
    note left of decide_first
        gate: decide_from
    end note
    note left of decide_first
        gate: decide_laps
    end note
    note left of executed_report
        gate: executed_live
    end note
    note left of executed_report
        gate: executed_one
    end note
    note left of exit_abandonment
        gate: forced_artifact_present
    end note
    note left of exit_abandonment
        gate: intent_declared
    end note
    note left of exit_full_run
        gate: chain_complete
    end note
    note left of exit_full_run
        gate: intent_declared
    end note
    note left of exit_re_evaluation
        gate: decision_record_present
    end note
    note left of exit_re_evaluation
        gate: intent_declared
    end note
    note left of fold
        gate: design_present
    end note
    note left of fold
        gate: fold_documents
    end note
    note left of fold
        gate: plan_present
    end note
    note left of full_run_blocked
        gate: chain_complete
    end note
    note left of full_run_blocked
        gate: intent_declared
    end note
    note left of hop_brief
        gate: brief_complete
    end note
    note left of hop_brief
        gate: brief_document
    end note
    note left of hop_design
        gate: design_complete
    end note
    note left of hop_design
        gate: design_document
    end note
    note left of hop_plan
        gate: filing_approval
    end note
    note left of hop_plan
        gate: plan_complete
    end note
    note left of hop_plan
        gate: plan_document
    end note
    note left of hop_plan
        gate: plan_filing
    end note
    note left of hop_plan
        gate: plan_mode_consistent
    end note
    note left of hop_prd
        gate: prd_complete
    end note
    note left of hop_prd
        gate: prd_document
    end note
    note left of hop_select
        gate: first_open
    end note
    note left of hop_select
        gate: sel_brief
    end note
    note left of hop_select
        gate: sel_design
    end note
    note left of hop_select
        gate: sel_plan
    end note
    note left of hop_select
        gate: sel_prd
    end note
    note left of intake
        gate: intake_ok
    end note
    note left of intake
        gate: intake_refused
    end note
    note left of publish_abandonment
        gate: publish_push
    end note
    note left of publish_abandonment
        gate: published
    end note
    note left of publish_full_run
        gate: publish_push
    end note
    note left of publish_full_run
        gate: published
    end note
    note left of publish_re_evaluation
        gate: publish_push
    end note
    note left of publish_re_evaluation
        gate: published
    end note
    note left of republish
        gate: publish_push
    end note
    note left of republish
        gate: published
    end note
    note left of republish_record
        gate: exit_recorded
    end note
    note left of republish_record
        gate: mode_multi
    end note
    note left of resume_route
        gate: ladder
    end note
    note left of resume_stale
        gate: pointer
    end note
    note left of setup
        gate: held_take_refused
    end note
    note left of setup
        gate: resume_hop_set
    end note
    note left of waiting_record
        gate: question_recorded
    end note
```
