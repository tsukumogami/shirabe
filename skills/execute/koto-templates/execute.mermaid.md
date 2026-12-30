```mermaid
stateDiagram-v2
    direction LR
    [*] --> write_set_record
    ci_monitor --> merge_readiness : gates.monitor_owned_pr.exit_code: 0, gates.owned_pr_merged.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> merge_readiness : gates.ci_fix_tests_judged.exit_code: 0, gates.monitor_owned_pr.exit_code: 0, gates.owned_ci_passing.exit_code: 0, gates.owned_merge_state_clean.exit_code: 0, gates.owned_pr_merged.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> done_blocked : ci_outcome: failing_unresolvable, gates.ci_fix_tests_judged.exit_code: 1, gates.monitor_owned_pr.exit_code: 0, gates.owned_ci_passing.exit_code: 0, gates.owned_merge_state_clean.exit_code: 0, gates.owned_pr_merged.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> done_blocked : ci_outcome: failing_unresolvable, gates.ci_fix_tests_judged.exit_code: 2, gates.monitor_owned_pr.exit_code: 0, gates.owned_ci_passing.exit_code: 0, gates.owned_merge_state_clean.exit_code: 0, gates.owned_pr_merged.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> done_blocked : ci_outcome: failing_unresolvable, gates.ci_fix_tests_judged.exit_code: -1, gates.monitor_owned_pr.exit_code: 0, gates.owned_ci_passing.exit_code: 0, gates.owned_merge_state_clean.exit_code: 0, gates.owned_pr_merged.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> escalate_dirty_merge_state : gates.monitor_owned_pr.exit_code: 0, gates.owned_merge_state_clean.exit_code: 1, gates.owned_pr_merged.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> merge_readiness : ci_outcome: failing_fixed, gates.ci_fix_tests_judged.exit_code: 0, gates.monitor_owned_pr.exit_code: 0, gates.owned_ci_passing.exit_code: 1, gates.owned_merge_state_clean.exit_code: 0, gates.owned_pr_merged.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> merge_readiness : ci_outcome: pending, gates.ci_fix_tests_judged.exit_code: 0, gates.monitor_owned_pr.exit_code: 0, gates.owned_ci_passing.exit_code: 1, gates.owned_merge_state_clean.exit_code: 0, gates.owned_pr_merged.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> done_blocked : ci_outcome: failing_unresolvable, gates.monitor_owned_pr.exit_code: 0, gates.owned_ci_passing.exit_code: 1, gates.owned_merge_state_clean.exit_code: 0, gates.owned_pr_merged.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> done_blocked : gates.monitor_owned_pr.exit_code: 0, gates.owned_ci_passing.exit_code: 4, gates.owned_merge_state_clean.exit_code: 0, gates.owned_pr_merged.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> done_blocked : gates.monitor_owned_pr.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> done_blocked : gates.monitor_owned_pr.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    claim_check --> spawn_and_await : gates.claims_read.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    claim_check --> spawn_and_await : gates.claims_read.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    claim_check --> done_blocked : claims_status: blocked, gates.claims_read.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    claim_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    closing_check --> run_brief : gates.worktree_closed.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> ci_monitor : closing_status: pushed, gates.verdict_merged.matches: false, gates.worktree_closed.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> done_blocked : closing_status: blocked, gates.verdict_merged.matches: false, gates.worktree_closed.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> done_blocked : closing_status: blocked, gates.verdict_merged.matches: false, gates.worktree_closed.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> done_blocked : closing_status: blocked, gates.verdict_merged.matches: false, gates.worktree_closed.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> done_blocked : closing_status: blocked, gates.verdict_merged.matches: false, gates.worktree_closed.exit_code: -1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> run_brief : closing_status: blocked, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> run_brief : closing_status: blocked, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> run_brief : closing_status: blocked, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> run_brief : closing_status: blocked, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: -1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    decide_first --> park_own : decide_outcome: raised, gates.attempt_recorded.exit_code: 3, gates.waiting_steps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> worktree_discipline_check : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 20, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> escalate_upstream_drift : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 20, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    drift_facts --> worktree_sync : gates.drift_facts_recorded.matches: true, gates.plan_intent_recorded.exists: true, vars.UNIT_ENDED: {"is_set":false}
    drift_facts --> worktree_sync : facts_status: override, gates.drift_facts_recorded.matches: false, vars.UNIT_ENDED: {"is_set":false}
    drift_facts --> done_blocked : facts_status: blocked, gates.drift_facts_recorded.matches: false, vars.UNIT_ENDED: {"is_set":false}
    drift_facts --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    escalate --> done_blocked : vars.UNIT_ENDED: {"is_set":false}
    escalate --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    escalate_dirty_merge_state --> done_blocked : vars.UNIT_ENDED: {"is_set":false}
    escalate_dirty_merge_state --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    escalate_parked --> escalate : vars.UNIT_ENDED: {"is_set":false}
    escalate_parked --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    escalate_upstream_drift --> done_blocked : vars.UNIT_ENDED: {"is_set":false}
    escalate_upstream_drift --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    merge_attempt --> ready_awaiting_merge : gates.merge_intent.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    merge_attempt --> merge_confirm : gates.merge_intent.exit_code: 0, merge_exec: called, vars.UNIT_ENDED: {"is_set":false}
    merge_attempt --> ready_awaiting_merge : gates.merge_intent.exit_code: 0, merge_exec: refused, vars.UNIT_ENDED: {"is_set":false}
    merge_attempt --> ready_awaiting_merge : gates.merge_intent.exit_code: 0, merge_exec: squash-message, vars.UNIT_ENDED: {"is_set":false}
    merge_attempt --> ci_monitor : gates.merge_intent.exit_code: 0, merge_exec: unjudged, vars.UNIT_ENDED: {"is_set":false}
    merge_attempt --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    merge_confirm --> merged : gates.confirmed_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    merge_confirm --> ready_awaiting_merge : gates.confirmed_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    merge_confirm --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    merge_readiness --> merge_route : gates.verdict_recorded.exists: true, vars.UNIT_ENDED: {"is_set":false}
    merge_readiness --> done_blocked : gates.verdict_recorded.exists: false, readiness_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    merge_readiness --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    merge_route --> closing_check : gates.verdict_awaiting.matches: false, gates.verdict_error.matches: false, gates.verdict_mergeable.matches: false, gates.verdict_merged.matches: true, gates.verdict_pending.matches: false, gates.verdict_unjudged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    merge_route --> closing_check : gates.verdict_awaiting.matches: false, gates.verdict_error.matches: false, gates.verdict_mergeable.matches: true, gates.verdict_merged.matches: false, gates.verdict_pending.matches: false, gates.verdict_unjudged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    merge_route --> closing_check : gates.verdict_awaiting.matches: true, gates.verdict_error.matches: false, gates.verdict_mergeable.matches: false, gates.verdict_merged.matches: false, gates.verdict_pending.matches: false, gates.verdict_unjudged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    merge_route --> done_blocked : gates.verdict_awaiting.matches: false, gates.verdict_error.matches: true, gates.verdict_mergeable.matches: false, gates.verdict_merged.matches: false, gates.verdict_pending.matches: false, gates.verdict_unjudged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    merge_route --> merge_readiness : gates.verdict_awaiting.matches: false, gates.verdict_error.matches: false, gates.verdict_mergeable.matches: false, gates.verdict_merged.matches: false, gates.verdict_pending.matches: true, gates.verdict_unjudged.matches: false, recheck: waited, vars.UNIT_ENDED: {"is_set":false}
    merge_route --> ci_monitor : gates.verdict_awaiting.matches: false, gates.verdict_error.matches: false, gates.verdict_mergeable.matches: false, gates.verdict_merged.matches: false, gates.verdict_pending.matches: false, gates.verdict_unjudged.matches: true, recheck: waited, vars.UNIT_ENDED: {"is_set":false}
    merge_route --> merge_readiness : gates.verdict_awaiting.matches: false, gates.verdict_error.matches: false, gates.verdict_mergeable.matches: false, gates.verdict_merged.matches: false, gates.verdict_pending.matches: false, gates.verdict_present.matches: false, gates.verdict_unjudged.matches: false, recheck: waited, vars.UNIT_ENDED: {"is_set":false}
    merge_route --> done_blocked : gates.verdict_awaiting.matches: false, gates.verdict_error.matches: false, gates.verdict_mergeable.matches: false, gates.verdict_merged.matches: false, gates.verdict_pending.matches: false, gates.verdict_present.matches: true, gates.verdict_unjudged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    merge_route --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    orchestrator_setup --> settled_branch_record : gates.setup_owned_pr.exit_code: 0, status: completed, vars.UNIT_ENDED: {"is_set":false}
    orchestrator_setup --> settled_branch_record : status: override, vars.UNIT_ENDED: {"is_set":false}
    orchestrator_setup --> done_blocked : status: blocked, vars.UNIT_ENDED: {"is_set":false}
    orchestrator_setup --> done_blocked : gates.setup_owned_pr.exit_code: 3, status: completed, vars.UNIT_ENDED: {"is_set":false}
    orchestrator_setup --> done_blocked : gates.setup_owned_pr.exit_code: 2, status: completed, vars.UNIT_ENDED: {"is_set":false}
    orchestrator_setup --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    park_own --> claim_check : gates.own_parked.exists: true, gates.question_recorded.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    park_own --> worktree_discipline_check : gates.question_recorded.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    park_own --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    plan_completion --> ci_monitor : gates.cascade_completed.matches: true, gates.cascade_partial.matches: false, gates.cascade_skipped.matches: false, gates.expected_head_recorded.matches: true, gates.ready_owned_pr.exit_code: 0, gates.shared_hosted_read.exit_code: 0, gates.shared_hosted_ready.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    plan_completion --> ci_monitor : gates.cascade_completed.matches: true, gates.cascade_partial.matches: false, gates.cascade_skipped.matches: false, gates.expected_head_recorded.matches: false, gates.ready_owned_pr.exit_code: 0, gates.shared_hosted_read.exit_code: 0, gates.shared_hosted_ready.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    plan_completion --> ci_monitor : gates.cascade_completed.matches: false, gates.cascade_partial.matches: false, gates.cascade_skipped.matches: true, gates.expected_head_recorded.matches: true, gates.ready_owned_pr.exit_code: 0, gates.shared_hosted_read.exit_code: 0, gates.shared_hosted_ready.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    plan_completion --> ci_monitor : gates.cascade_completed.matches: false, gates.cascade_partial.matches: false, gates.cascade_skipped.matches: true, gates.expected_head_recorded.matches: false, gates.ready_owned_pr.exit_code: 0, gates.shared_hosted_read.exit_code: 0, gates.shared_hosted_ready.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    plan_completion --> done_blocked : gates.ready_owned_pr.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    plan_completion --> done_blocked : gates.ready_owned_pr.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    plan_completion --> done_blocked : gates.ready_owned_pr.exit_code: 0, gates.shared_hosted_read.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    plan_completion --> done_blocked : gates.ready_owned_pr.exit_code: 0, gates.shared_hosted_read.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    plan_completion --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    pr_finalization --> paused_for_review : finalization_status: updated, gates.deferral_recorded.exit_code: 0, gates.final_owned_pr.exit_code: 0, gates.held_closing_line.exit_code: 0, gates.owned_pr_body_conformant.exit_code: 0, gates.rerun_recorded.exit_code: 0, gates.settled_commits.exit_code: 0, gates.settled_docs_visibility.exit_code: 0, vars.PAUSE_BEFORE_FINALIZE: true, vars.UNIT_ENDED: {"is_set":false}
    pr_finalization --> plan_completion : finalization_status: updated, gates.deferral_recorded.exit_code: 0, gates.final_owned_pr.exit_code: 0, gates.held_closing_line.exit_code: 0, gates.owned_pr_body_conformant.exit_code: 0, gates.rerun_recorded.exit_code: 0, gates.settled_commits.exit_code: 0, gates.settled_docs_visibility.exit_code: 0, vars.PAUSE_BEFORE_FINALIZE: false, vars.UNIT_ENDED: {"is_set":false}
    pr_finalization --> done_blocked : finalization_status: update_failed, gates.final_owned_pr.exit_code: 0, gates.owned_pr_body_conformant.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    pr_finalization --> done_blocked : finalization_status: update_failed, gates.final_owned_pr.exit_code: 0, gates.owned_pr_body_conformant.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    pr_finalization --> done_blocked : gates.final_owned_pr.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    pr_finalization --> done_blocked : gates.final_owned_pr.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    pr_finalization --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    run_brief --> merge_attempt : gates.brief_written.exit_code: 0, gates.verdict_awaiting.matches: false, gates.verdict_mergeable.matches: true, gates.verdict_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> ready_awaiting_merge : gates.brief_written.exit_code: 0, gates.verdict_awaiting.matches: true, gates.verdict_mergeable.matches: false, gates.verdict_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> merge_confirm : gates.brief_written.exit_code: 0, gates.verdict_awaiting.matches: false, gates.verdict_mergeable.matches: false, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> done_blocked : gates.brief_written.exit_code: 0, gates.verdict_awaiting.matches: false, gates.verdict_mergeable.matches: false, gates.verdict_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> closing_check : gates.brief_written.exit_code: 3, gates.verdict_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> closing_check : gates.brief_written.exit_code: 3, gates.left_named.matches: false, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> merge_confirm : gates.brief_written.exit_code: 3, gates.end_brief.matches: true, gates.left_named.matches: true, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> merge_confirm : brief_status: blocked, gates.brief_written.exit_code: 3, gates.end_brief.matches: false, gates.left_named.matches: true, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> merge_confirm : brief_status: blocked, gates.brief_written.exit_code: 1, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> merge_confirm : brief_status: blocked, gates.brief_written.exit_code: 2, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> merge_confirm : brief_status: blocked, gates.brief_written.exit_code: -1, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> done_blocked : brief_status: blocked, gates.brief_written.exit_code: 1, gates.verdict_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> done_blocked : brief_status: blocked, gates.brief_written.exit_code: 2, gates.verdict_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> done_blocked : brief_status: blocked, gates.brief_written.exit_code: -1, gates.verdict_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    settled_branch_record --> drift_facts : gates.settled_branch_recorded.matches: true, vars.UNIT_ENDED: {"is_set":false}
    settled_branch_record --> done_blocked : gates.settled_branch_recorded.matches: false, status: blocked, vars.UNIT_ENDED: {"is_set":false}
    settled_branch_record --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    spawn_and_await --> pr_finalization : gates.batch_done.all_complete: true, gates.batch_done.all_success: true, gates.parked_state.exit_code: 0, gates.steps_landed.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    spawn_and_await --> escalate : gates.batch_done.all_complete: true, gates.batch_done.all_success: false, gates.batch_done.needs_attention: true, gates.parked_state.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    spawn_and_await --> escalate_parked : gates.batch_done.all_complete: true, gates.batch_done.all_success: false, gates.batch_done.needs_attention: true, gates.parked_state.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    spawn_and_await --> waiting_record : gates.parked_state.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    spawn_and_await --> escalate_upstream_drift : gates.parked_state.exit_code: 4, gates.parked_stop.exit_code: 0, parked_next: stop, vars.UNIT_ENDED: {"is_set":false}
    spawn_and_await --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    waiting_record --> done_waiting : gates.none_open.matches: false, gates.questions_written.exists: true, vars.UNIT_ENDED: {"is_set":false}
    waiting_record --> claim_check : gates.none_open.matches: true, vars.UNIT_ENDED: {"is_set":false}
    waiting_record --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    worktree_discipline_check --> claim_check : impact: informational, vars.UNIT_ENDED: {"is_set":false}
    worktree_discipline_check --> decide_first : impact: intent-changing, vars.UNIT_ENDED: {"is_set":false}
    worktree_discipline_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    worktree_sync --> claim_check : gates.current_with_main.exit_code: 0, gates.drift_clear.matches: true, vars.UNIT_ENDED: {"is_set":false}
    worktree_sync --> worktree_discipline_check : gates.current_with_main.exit_code: 0, gates.drift_clear.matches: false, vars.UNIT_ENDED: {"is_set":false}
    worktree_sync --> worktree_discipline_check : gates.current_with_main.exit_code: 1, sync_status: override, vars.UNIT_ENDED: {"is_set":false}
    worktree_sync --> done_blocked : gates.current_with_main.exit_code: 1, sync_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    worktree_sync --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    write_set_record --> orchestrator_setup : gates.repos_recorded.matches: true, vars.UNIT_ENDED: {"is_set":false}
    write_set_record --> done_blocked : gates.repos_recorded.matches: false, vars.UNIT_ENDED: {"is_set":false}, write_set_status: blocked
    write_set_record --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    done --> [*]
    done_blocked --> [*]
    done_waiting --> [*]
    merged --> [*]
    paused_for_review --> [*]
    ready_awaiting_merge --> [*]
    unit_ended --> [*]
    note left of ci_monitor
        gate: ci_fix_tests_judged
    end note
    note left of ci_monitor
        gate: monitor_owned_pr
    end note
    note left of ci_monitor
        gate: owned_ci_passing
    end note
    note left of ci_monitor
        gate: owned_merge_state_clean
    end note
    note left of ci_monitor
        gate: owned_pr_merged
    end note
    note left of claim_check
        gate: claims_read
    end note
    note left of closing_check
        gate: verdict_merged
    end note
    note left of closing_check
        gate: worktree_closed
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
    note left of decide_first
        gate: waiting_steps
    end note
    note left of drift_facts
        gate: drift_facts_recorded
    end note
    note left of drift_facts
        gate: plan_intent_recorded
    end note
    note left of merge_attempt
        gate: merge_intent
    end note
    note left of merge_confirm
        gate: confirmed_merged
    end note
    note left of merge_readiness
        gate: verdict_recorded
    end note
    note left of merge_route
        gate: verdict_awaiting
    end note
    note left of merge_route
        gate: verdict_error
    end note
    note left of merge_route
        gate: verdict_mergeable
    end note
    note left of merge_route
        gate: verdict_merged
    end note
    note left of merge_route
        gate: verdict_pending
    end note
    note left of merge_route
        gate: verdict_present
    end note
    note left of merge_route
        gate: verdict_unjudged
    end note
    note left of orchestrator_setup
        gate: setup_owned_pr
    end note
    note left of park_own
        gate: own_parked
    end note
    note left of park_own
        gate: question_recorded
    end note
    note left of plan_completion
        gate: cascade_completed
    end note
    note left of plan_completion
        gate: cascade_partial
    end note
    note left of plan_completion
        gate: cascade_skipped
    end note
    note left of plan_completion
        gate: expected_head_recorded
    end note
    note left of plan_completion
        gate: ready_owned_pr
    end note
    note left of plan_completion
        gate: shared_hosted_read
    end note
    note left of plan_completion
        gate: shared_hosted_ready
    end note
    note left of pr_finalization
        gate: deferral_recorded
    end note
    note left of pr_finalization
        gate: final_owned_pr
    end note
    note left of pr_finalization
        gate: held_closing_line
    end note
    note left of pr_finalization
        gate: owned_pr_body_conformant
    end note
    note left of pr_finalization
        gate: rerun_recorded
    end note
    note left of pr_finalization
        gate: settled_commits
    end note
    note left of pr_finalization
        gate: settled_docs_visibility
    end note
    note left of run_brief
        gate: brief_written
    end note
    note left of run_brief
        gate: end_brief
    end note
    note left of run_brief
        gate: left_named
    end note
    note left of run_brief
        gate: verdict_awaiting
    end note
    note left of run_brief
        gate: verdict_mergeable
    end note
    note left of run_brief
        gate: verdict_merged
    end note
    note left of settled_branch_record
        gate: settled_branch_recorded
    end note
    note left of spawn_and_await
        gate: batch_done
    end note
    note left of spawn_and_await
        gate: parked_state
    end note
    note left of spawn_and_await
        gate: parked_stop
    end note
    note left of spawn_and_await
        gate: steps_landed
    end note
    note left of waiting_record
        gate: none_open
    end note
    note left of waiting_record
        gate: questions_written
    end note
    note left of worktree_sync
        gate: current_with_main
    end note
    note left of worktree_sync
        gate: drift_clear
    end note
    note left of write_set_record
        gate: repos_recorded
    end note
```
