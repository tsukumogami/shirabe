```mermaid
stateDiagram-v2
    direction LR
    [*] --> entry
    analysis --> offload_canary : gates.plan_artifact.exists: true, plan_outcome: plan_ready, vars.UNIT_ENDED: {"is_set":false}
    analysis --> closing_check : plan_outcome: already_complete, vars.UNIT_ENDED: {"is_set":false}
    analysis --> analysis : plan_outcome: scope_changed_retry, vars.UNIT_ENDED: {"is_set":false}
    analysis --> decide_first : plan_outcome: scope_changed_escalate, vars.UNIT_ENDED: {"is_set":false}
    analysis --> decide_first : plan_outcome: blocked_missing_context, vars.UNIT_ENDED: {"is_set":false}
    analysis --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    cascade_entry --> cascade_run : gates.anchor_present.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    cascade_entry --> closing_check : gates.anchor_present.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    cascade_entry --> release_issue : gates.anchor_present.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    cascade_entry --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    cascade_run --> release_issue : cascade_status: partial, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> closing_check : cascade_status: completed, post_state: verified, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> closing_check : cascade_status: skipped, post_state: verified, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> release_issue : cascade_status: completed, post_state: plan_present, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> release_issue : cascade_status: completed, post_state: no_commit, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> release_issue : cascade_status: completed, post_state: wrong_status, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> release_issue : cascade_status: completed, post_state: not_in_commit, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> release_issue : cascade_status: completed, post_state: undecided, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> release_issue : cascade_status: skipped, post_state: plan_present, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> release_issue : cascade_status: skipped, post_state: no_commit, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> release_issue : cascade_status: skipped, post_state: wrong_status, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> release_issue : cascade_status: skipped, post_state: not_in_commit, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> release_issue : cascade_status: skipped, post_state: undecided, vars.UNIT_ENDED: {"is_set":false}
    cascade_run --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    changed_paths_record --> issue_type_routing : gates.changed_paths_recorded.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    changed_paths_record --> issue_type_routing : gates.changed_paths_recorded.exit_code: 1, paths_status: override, vars.UNIT_ENDED: {"is_set":false}
    changed_paths_record --> release_issue : gates.changed_paths_recorded.exit_code: 1, paths_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    changed_paths_record --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    check_exit --> release_issue : vars.UNIT_ENDED: {"is_set":false}
    check_exit --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    ci_monitor --> ci_pass_counting : gates.ci_passing.exit_code: 0, gates.hosted_settled.exit_code: 0, gates.hosted_twins.exit_code: 0, gates.merge_state_clean.exit_code: 0, gates.probe_value_absent.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> verification_ready : gates.ci_passing.exit_code: 0, gates.hosted_settled.exit_code: 0, gates.hosted_twins.exit_code: 1, gates.merge_state_clean.exit_code: 0, gates.probe_value_absent.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> hosted_record : gates.ci_passing.exit_code: 0, gates.hosted_settled.exit_code: 1, gates.merge_state_clean.exit_code: 0, gates.probe_value_absent.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> release_issue : gates.ci_passing.exit_code: 0, gates.merge_state_clean.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> release_issue : gates.ci_passing.exit_code: 1, gates.merge_state_clean.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> release_issue : gates.ci_passing.exit_code: 4, gates.merge_state_clean.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> release_issue : gates.ci_passing.exit_code: 4, gates.merge_state_clean.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> verification_plan : gates.ci_passing.exit_code: 1, gates.merge_state_clean.exit_code: 0, gates.zero_checks_route.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> ci_pass_counting : gates.ci_passing.exit_code: 1, gates.hosted_settled.exit_code: 0, gates.merge_state_clean.exit_code: 0, gates.probe_value_absent.exit_code: 0, gates.zero_checks_route.exit_code: 5, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> ci_monitor : ci_outcome: failing_fixed, gates.ci_passing.exit_code: 1, gates.merge_state_clean.exit_code: 0, gates.zero_checks_route.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> release_issue : ci_outcome: failing_unresolvable, gates.ci_passing.exit_code: 1, gates.merge_state_clean.exit_code: 0, gates.zero_checks_route.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_monitor --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    ci_pass_counting --> cascade_entry : gates.fix_green.exit_code: 0, gates.is_root.exit_code: 0, gates.tests_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> done : gates.fix_green.exit_code: 0, gates.is_root.exit_code: 1, gates.tests_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> release_issue : gates.tests_counted.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> ci_monitor : counting_status: green_failed, gates.fix_green.exit_code: 1, gates.tests_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> ci_monitor : counting_status: green_failed, gates.fix_green.exit_code: 1, gates.tests_counted.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> ci_monitor : counting_status: declined, gates.tests_counted.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> implementation : counting_status: test_gap, gates.tests_counted.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> implementation : counting_status: test_gap, gates.fix_green.exit_code: 1, gates.tests_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> implementation : counting_status: panels_due, gates.tests_counted.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> ci_monitor : counting_status: green_failed, gates.fix_green.exit_code: 1, gates.tests_counted.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> ci_monitor : counting_status: declined, gates.tests_counted.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> implementation : counting_status: test_gap, gates.tests_counted.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> ci_monitor : counting_status: green_failed, gates.fix_green.exit_code: 1, gates.tests_counted.exit_code: 5, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> release_issue : counting_status: blocked, gates.fix_green.exit_code: 1, gates.tests_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> release_issue : counting_status: blocked, gates.fix_green.exit_code: 2, gates.tests_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> release_issue : counting_status: blocked, gates.tests_counted.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> release_issue : counting_status: blocked, gates.tests_counted.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> release_issue : counting_status: blocked, gates.tests_counted.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> release_issue : counting_status: blocked, gates.tests_counted.exit_code: 5, vars.UNIT_ENDED: {"is_set":false}
    ci_pass_counting --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    closing_check --> result_report : gates.worktree_closed.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> ci_monitor : closing_status: pushed, gates.worktree_closed.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> release_issue : closing_status: blocked, gates.worktree_closed.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> release_issue : closing_status: blocked, gates.worktree_closed.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> release_issue : closing_status: blocked, gates.worktree_closed.exit_code: -1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> release_issue : closing_status: blocked, gates.worktree_closed.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    context_injection --> take_issue : gates.await_removals.exit_code: 0, gates.context_artifact.exists: true, status: completed, vars.UNIT_ENDED: {"is_set":false}
    context_injection --> take_issue : gates.await_removals.exit_code: 0, status: override, vars.UNIT_ENDED: {"is_set":false}
    context_injection --> done_blocked : status: blocked, vars.UNIT_ENDED: {"is_set":false}
    context_injection --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    decide_first --> waiting_record : decide_outcome: raised, gates.attempt_recorded.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> analysis : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 10, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> implementation : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 11, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> introspection : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 12, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> task_validation : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 13, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> post_research_validation : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 14, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> plan_validation : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 15, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> deferral_approval : decide_outcome: decided, decided_next: resume, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 16, gates.decide_laps.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> release_issue : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 10, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> release_issue : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 11, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> release_issue : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 12, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> exit_closing : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 13, gates.is_child.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> exit_closing : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 14, gates.is_child.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> exit_closing : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 15, gates.is_child.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> validation_exit : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 13, gates.is_child.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> validation_exit : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 14, gates.is_child.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> validation_exit : decide_outcome: decided, decided_next: stop, gates.attempt_recorded.exit_code: 0, gates.decide_from.exit_code: 15, gates.is_child.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    decide_first --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    deferral_approval --> pr_precheck : approval_decision: approved, cleanup_done: removed, design_diagram: updated, gates.answer_cited.exit_code: 0, gates.cleanup_referent.exit_code: 0, gates.commit_convention.exit_code: 0, gates.diagram_referent.exit_code: 0, gates.summary_exists.exists: true, gates.summary_shape.matches: true, vars.UNIT_ENDED: {"is_set":false}
    deferral_approval --> pr_precheck : approval_decision: approved, cleanup_done: removed, design_diagram: not_applicable, gates.answer_cited.exit_code: 0, gates.cleanup_referent.exit_code: 0, gates.commit_convention.exit_code: 0, gates.diagram_referent.exit_code: 0, gates.summary_exists.exists: true, gates.summary_shape.matches: true, vars.UNIT_ENDED: {"is_set":false}
    deferral_approval --> pr_precheck : approval_decision: approved, cleanup_done: none_found, design_diagram: updated, gates.answer_cited.exit_code: 0, gates.cleanup_referent.exit_code: 0, gates.commit_convention.exit_code: 0, gates.diagram_referent.exit_code: 0, gates.summary_exists.exists: true, gates.summary_shape.matches: true, vars.UNIT_ENDED: {"is_set":false}
    deferral_approval --> pr_precheck : approval_decision: approved, cleanup_done: none_found, design_diagram: not_applicable, gates.answer_cited.exit_code: 0, gates.cleanup_referent.exit_code: 0, gates.commit_convention.exit_code: 0, gates.diagram_referent.exit_code: 0, gates.summary_exists.exists: true, gates.summary_shape.matches: true, vars.UNIT_ENDED: {"is_set":false}
    deferral_approval --> release_issue : approval_decision: rejected, gates.answer_cited.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    deferral_approval --> decide_first : approval_decision: needs_answer, vars.UNIT_ENDED: {"is_set":false}
    deferral_approval --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    entry --> context_injection : gates.continues_waiting.exists: false, mode: issue_backed, vars.UNIT_ENDED: {"is_set":false}
    entry --> task_validation : gates.continues_waiting.exists: false, mode: free_form, vars.UNIT_ENDED: {"is_set":false}
    entry --> plan_context_injection : gates.continues_waiting.exists: false, mode: plan_backed, vars.UNIT_ENDED: {"is_set":false}
    entry --> skipped_due_to_dep_failure : gates.continues_waiting.exists: false, mode: skipped, vars.UNIT_ENDED: {"is_set":false}
    entry --> resume_waiting : gates.continues_waiting.exists: true, vars.UNIT_ENDED: {"is_set":false}
    entry --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    exit_closing --> validation_exit : gates.brief_written.exit_code: 0, gates.worktree_closed.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    exit_closing --> release_issue : closing_status: blocked, gates.worktree_closed.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    exit_closing --> release_issue : closing_status: blocked, gates.worktree_closed.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    exit_closing --> release_issue : closing_status: blocked, gates.worktree_closed.exit_code: -1, vars.UNIT_ENDED: {"is_set":false}
    exit_closing --> release_issue : closing_status: blocked, gates.brief_written.exit_code: 1, gates.worktree_closed.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    exit_closing --> release_issue : closing_status: blocked, gates.brief_written.exit_code: 2, gates.worktree_closed.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    exit_closing --> release_issue : closing_status: blocked, gates.brief_written.exit_code: -1, gates.worktree_closed.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    exit_closing --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    finalization --> implementation : finalization_status: issues_found, vars.UNIT_ENDED: {"is_set":false}
    finalization --> check_exit : finalization_status: check_unsatisfiable, gates.commit_convention.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    finalization --> pr_precheck : cleanup_done: removed, design_diagram: updated, finalization_status: ready_for_pr, gates.cleanup_referent.exit_code: 0, gates.commit_convention.exit_code: 0, gates.diagram_referent.exit_code: 0, gates.summary_exists.exists: true, gates.summary_shape.matches: true, vars.UNIT_ENDED: {"is_set":false}
    finalization --> pr_precheck : cleanup_done: removed, design_diagram: not_applicable, finalization_status: ready_for_pr, gates.cleanup_referent.exit_code: 0, gates.commit_convention.exit_code: 0, gates.diagram_referent.exit_code: 0, gates.summary_exists.exists: true, gates.summary_shape.matches: true, vars.UNIT_ENDED: {"is_set":false}
    finalization --> pr_precheck : cleanup_done: none_found, design_diagram: updated, finalization_status: ready_for_pr, gates.cleanup_referent.exit_code: 0, gates.commit_convention.exit_code: 0, gates.diagram_referent.exit_code: 0, gates.summary_exists.exists: true, gates.summary_shape.matches: true, vars.UNIT_ENDED: {"is_set":false}
    finalization --> pr_precheck : cleanup_done: none_found, design_diagram: not_applicable, finalization_status: ready_for_pr, gates.cleanup_referent.exit_code: 0, gates.commit_convention.exit_code: 0, gates.diagram_referent.exit_code: 0, gates.summary_exists.exists: true, gates.summary_shape.matches: true, vars.UNIT_ENDED: {"is_set":false}
    finalization --> deferral_approval : finalization_status: deferral_requested, vars.UNIT_ENDED: {"is_set":false}
    finalization --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    fix_determination --> implementation : gates.kind_route.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    fix_determination --> reproduce : gates.kind_route.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    fix_determination --> release_issue : gates.kind_route.exit_code: 1, gates.kind_unchanged.exit_code: 1, kind_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    fix_determination --> release_issue : gates.kind_route.exit_code: 4, gates.kind_unchanged.exit_code: 1, kind_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    fix_determination --> release_issue : gates.kind_route.exit_code: 66, gates.kind_unchanged.exit_code: 1, kind_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    fix_determination --> release_issue : gates.kind_route.exit_code: 2, gates.kind_unchanged.exit_code: 2, kind_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    fix_determination --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    hosted_record --> ci_monitor : gates.hosted_read.exit_code: 0, gates.hosted_ready.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    hosted_record --> verification_ready : gates.hosted_read.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: local
    hosted_record --> verification_deferred : gates.hosted_read.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci
    hosted_record --> verification_plan : gates.hosted_read.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    hosted_record --> release_issue : gates.hosted_read.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    hosted_record --> release_issue : gates.hosted_read.exit_code: 75, hosted_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    hosted_record --> release_issue : gates.hosted_read.exit_code: 2, hosted_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    hosted_record --> release_issue : gates.hosted_read.exit_code: -1, hosted_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    hosted_record --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    implementation --> changed_paths_record : gates.local_suites_passed.exit_code: 0, gates.on_feature_branch_impl.exit_code: 0, implementation_status: complete, vars.UNIT_ENDED: {"is_set":false}
    implementation --> changed_paths_record : gates.local_suites_passed.exit_code: 3, gates.on_feature_branch_impl.exit_code: 0, implementation_status: complete, local_suites: left_to_verification, vars.UNIT_ENDED: {"is_set":false}
    implementation --> changed_paths_record : evidence.rationale: present, gates.local_suites_passed.exit_code: 3, gates.on_feature_branch_impl.exit_code: 0, implementation_status: complete, local_suites: none_needed, vars.UNIT_ENDED: {"is_set":false}
    implementation --> changed_paths_record : gates.local_suites_passed.exit_code: 4, gates.on_feature_branch_impl.exit_code: 0, implementation_status: complete, local_suites: left_to_verification, vars.UNIT_ENDED: {"is_set":false}
    implementation --> changed_paths_record : evidence.rationale: present, gates.local_suites_passed.exit_code: 5, gates.on_feature_branch_impl.exit_code: 0, implementation_status: complete, local_suites: left_to_verification, vars.UNIT_ENDED: {"is_set":false}
    implementation --> changed_paths_record : gates.local_suites_passed.exit_code: 0, gates.on_feature_branch_impl.exit_code: 0, implementation_status: verification_rerun, vars.UNIT_ENDED: {"is_set":false}
    implementation --> changed_paths_record : gates.local_suites_passed.exit_code: 3, gates.on_feature_branch_impl.exit_code: 0, implementation_status: verification_rerun, vars.UNIT_ENDED: {"is_set":false}
    implementation --> changed_paths_record : gates.local_suites_passed.exit_code: 4, gates.on_feature_branch_impl.exit_code: 0, implementation_status: verification_rerun, vars.UNIT_ENDED: {"is_set":false}
    implementation --> changed_paths_record : gates.local_suites_passed.exit_code: 5, gates.on_feature_branch_impl.exit_code: 0, implementation_status: verification_rerun, vars.UNIT_ENDED: {"is_set":false}
    implementation --> implementation : implementation_status: partial_tests_failing_retry, vars.UNIT_ENDED: {"is_set":false}
    implementation --> analysis : implementation_status: scope_expanded_retry, vars.UNIT_ENDED: {"is_set":false}
    implementation --> decide_first : implementation_status: partial_tests_failing_escalate, vars.UNIT_ENDED: {"is_set":false}
    implementation --> decide_first : implementation_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    implementation --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    introspection --> decide_first : introspection_outcome: issue_superseded, vars.UNIT_ENDED: {"is_set":false}
    introspection --> analysis : gates.introspection_artifact.exists: true, introspection_outcome: approach_unchanged, vars.UNIT_ENDED: {"is_set":false}
    introspection --> analysis : gates.introspection_artifact.exists: true, introspection_outcome: approach_updated, vars.UNIT_ENDED: {"is_set":false}
    introspection --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    introspection --> analysis
    issue_type_routing --> review_level_check : gates.code_route.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    issue_type_routing --> review_level_check : gates.code_route.exit_code: 1, issue_type: code, vars.UNIT_ENDED: {"is_set":false}
    issue_type_routing --> verification_ready : gates.code_route.exit_code: 1, gates.has_commits.exit_code: 0, issue_type: docs, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: local
    issue_type_routing --> verification_deferred : gates.code_route.exit_code: 1, gates.has_commits.exit_code: 0, issue_type: docs, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci
    issue_type_routing --> verification_plan : gates.code_route.exit_code: 1, gates.has_commits.exit_code: 0, issue_type: docs, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    issue_type_routing --> verification_ready : gates.code_route.exit_code: 1, issue_type: task, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: local
    issue_type_routing --> verification_deferred : gates.code_route.exit_code: 1, issue_type: task, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci
    issue_type_routing --> verification_plan : gates.code_route.exit_code: 1, issue_type: task, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    issue_type_routing --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    light_review --> verification_ready : gates.audited.exit_code: 1, gates.level_unchanged.exit_code: 0, gates.light_carried.exit_code: 0, gates.light_escalate.exit_code: 1, gates.light_level.exit_code: 11, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: local
    light_review --> verification_deferred : gates.audited.exit_code: 1, gates.level_unchanged.exit_code: 0, gates.light_carried.exit_code: 0, gates.light_escalate.exit_code: 1, gates.light_level.exit_code: 11, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci
    light_review --> verification_plan : gates.audited.exit_code: 1, gates.level_unchanged.exit_code: 0, gates.light_carried.exit_code: 0, gates.light_escalate.exit_code: 1, gates.light_level.exit_code: 11, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    light_review --> verification_ready : gates.audited.exit_code: 1, gates.has_commits.exit_code: 0, gates.level_unchanged.exit_code: 0, gates.light_carried.exit_code: 1, gates.light_escalate.exit_code: 1, gates.light_level.exit_code: 11, gates.light_recorded.exit_code: 0, gates.light_verdict.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: local
    light_review --> verification_deferred : gates.audited.exit_code: 1, gates.has_commits.exit_code: 0, gates.level_unchanged.exit_code: 0, gates.light_carried.exit_code: 1, gates.light_escalate.exit_code: 1, gates.light_level.exit_code: 11, gates.light_recorded.exit_code: 0, gates.light_verdict.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci
    light_review --> verification_plan : gates.audited.exit_code: 1, gates.has_commits.exit_code: 0, gates.level_unchanged.exit_code: 0, gates.light_carried.exit_code: 1, gates.light_escalate.exit_code: 1, gates.light_level.exit_code: 11, gates.light_recorded.exit_code: 0, gates.light_verdict.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    light_review --> scrutiny : gates.audited.exit_code: 0, gates.level_unchanged.exit_code: 0, gates.light_carried.exit_code: 0, gates.light_escalate.exit_code: 1, gates.light_level.exit_code: 11, vars.UNIT_ENDED: {"is_set":false}
    light_review --> scrutiny : gates.audited.exit_code: 0, gates.has_commits.exit_code: 0, gates.level_unchanged.exit_code: 0, gates.light_carried.exit_code: 1, gates.light_escalate.exit_code: 1, gates.light_level.exit_code: 11, gates.light_recorded.exit_code: 0, gates.light_verdict.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    light_review --> review_level_check : gates.light_level.exit_code: 12, light_outcome: escalate, vars.UNIT_ENDED: {"is_set":false}
    light_review --> review_level_check : gates.light_level.exit_code: 13, light_outcome: escalate, vars.UNIT_ENDED: {"is_set":false}
    light_review --> implementation : gates.light_carried.exit_code: 1, gates.light_recorded.exit_code: 0, gates.light_verdict.exit_code: 1, light_outcome: blocking_retry, vars.UNIT_ENDED: {"is_set":false}
    light_review --> release_issue : gates.light_carried.exit_code: 1, gates.light_verdict.exit_code: 1, light_outcome: blocking_escalate, vars.UNIT_ENDED: {"is_set":false}
    light_review --> release_issue : gates.light_carried.exit_code: 1, gates.light_verdict.exit_code: 2, light_outcome: blocking_escalate, vars.UNIT_ENDED: {"is_set":false}
    light_review --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    offload_arm_preloaded --> probe_draw : vars.UNIT_ENDED: {"is_set":false}
    offload_arm_preloaded --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    offload_arm_withheld --> probe_draw : vars.UNIT_ENDED: {"is_set":false}
    offload_arm_withheld --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    offload_canary --> offload_arm_withheld : gates.offload_arm.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    offload_canary --> offload_arm_preloaded : gates.offload_arm.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    offload_canary --> probe_draw : gates.offload_arm.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    offload_canary --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    pass_counting --> finalization : gates.fix_green.exit_code: 0, gates.tests_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> release_issue : gates.tests_counted.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> implementation : counting_status: green_failed, gates.fix_green.exit_code: 1, gates.tests_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> implementation : counting_status: green_failed, gates.fix_green.exit_code: 1, gates.tests_counted.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> implementation : counting_status: declined, gates.tests_counted.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> implementation : counting_status: test_gap, gates.tests_counted.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> implementation : counting_status: test_gap, gates.fix_green.exit_code: 1, gates.tests_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> implementation : counting_status: panels_due, gates.tests_counted.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> implementation : counting_status: green_failed, gates.fix_green.exit_code: 1, gates.tests_counted.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> implementation : counting_status: declined, gates.tests_counted.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> implementation : counting_status: test_gap, gates.tests_counted.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> release_issue : counting_status: blocked, gates.fix_green.exit_code: 1, gates.tests_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> release_issue : counting_status: blocked, gates.fix_green.exit_code: 2, gates.tests_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> release_issue : counting_status: blocked, gates.tests_counted.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> release_issue : counting_status: blocked, gates.tests_counted.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> release_issue : counting_status: blocked, gates.tests_counted.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> release_issue : counting_status: blocked, gates.tests_counted.exit_code: 5, vars.UNIT_ENDED: {"is_set":false}
    pass_counting --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    plan_context_injection --> setup_plan_backed : gates.await_removals.exit_code: 0, gates.context_artifact.exists: true, issue_source: github, status: completed, vars.UNIT_ENDED: {"is_set":false}
    plan_context_injection --> plan_validation : gates.await_removals.exit_code: 0, gates.context_artifact.exists: true, issue_source: plan_outline, status: completed, vars.UNIT_ENDED: {"is_set":false}
    plan_context_injection --> setup_plan_backed : gates.await_removals.exit_code: 0, status: override, vars.UNIT_ENDED: {"is_set":false}
    plan_context_injection --> release_issue : status: blocked, vars.UNIT_ENDED: {"is_set":false}
    plan_context_injection --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    plan_validation --> setup_plan_backed : gates.step_detail.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, verdict: proceed
    plan_validation --> decide_first : vars.UNIT_ENDED: {"is_set":false}, verdict: exit
    plan_validation --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    post_research_validation --> setup_free_form : gates.await_removals.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, verdict: ready
    post_research_validation --> decide_first : vars.UNIT_ENDED: {"is_set":false}, verdict: needs_design
    post_research_validation --> decide_first : vars.UNIT_ENDED: {"is_set":false}, verdict: exit
    post_research_validation --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    pr_creation --> check_exit : gates.pr_body_conformant.exit_code: 1, pr_status: check_unsatisfiable, vars.UNIT_ENDED: {"is_set":false}
    pr_creation --> ci_monitor : gates.closing_keyword.exit_code: 0, gates.hosted_record_line.exit_code: 0, gates.pr_body_conformant.exit_code: 0, gates.pr_url_exact.exit_code: 0, gates.probe_ack.exit_code: 0, gates.probe_value_absent.exit_code: 0, gates.verification_deferral_recorded.exit_code: 0, gates.verification_rerun_recorded.exit_code: 0, pr_status: created, vars.UNIT_ENDED: {"is_set":false}
    pr_creation --> ci_monitor : gates.closing_keyword.exit_code: 0, gates.hosted_record_line.exit_code: 0, gates.pr_body_conformant.exit_code: 0, gates.pr_url_exact.exit_code: 0, gates.probe_ack.exit_code: 4, gates.probe_value_absent.exit_code: 0, gates.verification_deferral_recorded.exit_code: 0, gates.verification_rerun_recorded.exit_code: 0, pr_status: created, vars.UNIT_ENDED: {"is_set":false}
    pr_creation --> ci_monitor : gates.closing_keyword.exit_code: 0, gates.hosted_record_line.exit_code: 0, gates.pr_body_conformant.exit_code: 0, gates.pr_url_exact.exit_code: 0, gates.probe_ack.exit_code: 5, gates.probe_value_absent.exit_code: 0, gates.verification_deferral_recorded.exit_code: 0, gates.verification_rerun_recorded.exit_code: 0, pr_status: created, vars.UNIT_ENDED: {"is_set":false}
    pr_creation --> ci_monitor : gates.closing_keyword.exit_code: 0, gates.hosted_record_line.exit_code: 0, gates.pr_body_conformant.exit_code: 0, gates.pr_url_exact.exit_code: 0, gates.probe_ack.exit_code: 6, gates.probe_value_absent.exit_code: 0, gates.verification_deferral_recorded.exit_code: 0, gates.verification_rerun_recorded.exit_code: 0, pr_status: created, vars.UNIT_ENDED: {"is_set":false}
    pr_creation --> release_issue : gates.closing_keyword.exit_code: 1, pr_status: created, vars.UNIT_ENDED: {"is_set":false}
    pr_creation --> done : gates.shared_tests_counted.exit_code: 0, pr_status: shared, vars.SHARED_BRANCH: {"is_set":true}, vars.UNIT_ENDED: {"is_set":false}
    pr_creation --> pass_counting : gates.shared_tests_counted.exit_code: 1, pr_status: shared, vars.SHARED_BRANCH: {"is_set":true}, vars.UNIT_ENDED: {"is_set":false}
    pr_creation --> pass_counting : gates.shared_tests_counted.exit_code: 3, pr_status: shared, vars.SHARED_BRANCH: {"is_set":true}, vars.UNIT_ENDED: {"is_set":false}
    pr_creation --> pr_creation : pr_status: creation_failed_retry, vars.UNIT_ENDED: {"is_set":false}
    pr_creation --> release_issue : pr_status: creation_failed_escalate, vars.UNIT_ENDED: {"is_set":false}
    pr_creation --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    pr_precheck --> check_exit : gates.branch_docs_visibility.exit_code: 1, precheck_status: check_unsatisfiable, vars.UNIT_ENDED: {"is_set":false}
    pr_precheck --> probe_near : gates.branch_docs_visibility.exit_code: 0, gates.on_feature_branch_pr.exit_code: 0, gates.probe_value_absent.exit_code: 0, gates.tests_still_counted.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    pr_precheck --> probe_near : gates.branch_docs_visibility.exit_code: 0, gates.on_feature_branch_pr.exit_code: 1, gates.probe_value_absent.exit_code: 0, gates.tests_still_counted.exit_code: 0, precheck_status: override, vars.UNIT_ENDED: {"is_set":false}
    pr_precheck --> pass_counting : gates.tests_still_counted.exit_code: 1, precheck_status: recount, vars.UNIT_ENDED: {"is_set":false}
    pr_precheck --> pass_counting : gates.tests_still_counted.exit_code: 3, precheck_status: recount, vars.UNIT_ENDED: {"is_set":false}
    pr_precheck --> pass_counting : gates.tests_still_counted.exit_code: 2, precheck_status: recount, vars.UNIT_ENDED: {"is_set":false}
    pr_precheck --> release_issue : gates.on_feature_branch_pr.exit_code: 1, precheck_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    pr_precheck --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    probe_arm_far --> fix_determination : vars.UNIT_ENDED: {"is_set":false}
    probe_arm_far --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    probe_arm_far_redeliver --> fix_determination : vars.UNIT_ENDED: {"is_set":false}
    probe_arm_far_redeliver --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    probe_arm_near --> fix_determination : vars.UNIT_ENDED: {"is_set":false}
    probe_arm_near --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    probe_draw --> probe_arm_near : gates.probe_arm.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    probe_draw --> probe_arm_far : gates.probe_arm.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    probe_draw --> probe_arm_far_redeliver : gates.probe_arm.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    probe_draw --> fix_determination : gates.probe_arm.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    probe_draw --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    probe_near --> pr_creation : vars.UNIT_ENDED: {"is_set":false}
    probe_near --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    qa_validation --> verification_ready : gates.qa_carried.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: local
    qa_validation --> verification_deferred : gates.qa_carried.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci
    qa_validation --> verification_plan : gates.qa_carried.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    qa_validation --> verification_ready : gates.qa_carried.exit_code: 1, gates.qa_recorded.exit_code: 0, gates.qa_verdict.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: local
    qa_validation --> verification_deferred : gates.qa_carried.exit_code: 1, gates.qa_recorded.exit_code: 0, gates.qa_verdict.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci
    qa_validation --> verification_plan : gates.qa_carried.exit_code: 1, gates.qa_recorded.exit_code: 0, gates.qa_verdict.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    qa_validation --> implementation : gates.qa_carried.exit_code: 1, gates.qa_recorded.exit_code: 0, gates.qa_verdict.exit_code: 1, qa_outcome: blocking_retry, vars.UNIT_ENDED: {"is_set":false}
    qa_validation --> release_issue : gates.qa_carried.exit_code: 1, gates.qa_verdict.exit_code: 1, qa_outcome: blocking_escalate, vars.UNIT_ENDED: {"is_set":false}
    qa_validation --> release_issue : gates.qa_carried.exit_code: 1, gates.qa_verdict.exit_code: 2, qa_outcome: blocking_escalate, vars.UNIT_ENDED: {"is_set":false}
    qa_validation --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    release_issue --> done_blocked : gates.release.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    release_issue --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    reproduce --> implementation : gates.red_recorded.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    reproduce --> release_issue : gates.red_recorded.exit_code: 1, reproduce_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    reproduce --> release_issue : gates.red_recorded.exit_code: 2, reproduce_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    reproduce --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    research --> post_research_validation : vars.UNIT_ENDED: {"is_set":false}
    research --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    result_check --> done : gates.result_fields.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    result_check --> done_already_complete : gates.result_fields.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    result_check --> result_report : gates.result_fields.exit_code: 1, result_status: resubmit, vars.UNIT_ENDED: {"is_set":false}
    result_check --> result_report : gates.result_fields.exit_code: 2, result_status: resubmit, vars.UNIT_ENDED: {"is_set":false}
    result_check --> done_blocked : gates.result_fields.exit_code: 1, result_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    result_check --> done_blocked : gates.result_fields.exit_code: 2, result_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    result_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    result_report --> result_check : gates.brief_written.exit_code: 0, outcome: pr_ready, vars.UNIT_ENDED: {"is_set":false}
    result_report --> result_check : gates.brief_written.exit_code: 0, outcome: already_complete, vars.UNIT_ENDED: {"is_set":false}
    result_report --> closing_check : gates.brief_written.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    result_report --> release_issue : gates.brief_written.exit_code: 1, outcome: blocked, vars.UNIT_ENDED: {"is_set":false}
    result_report --> release_issue : gates.brief_written.exit_code: 2, outcome: blocked, vars.UNIT_ENDED: {"is_set":false}
    result_report --> release_issue : gates.brief_written.exit_code: -1, outcome: blocked, vars.UNIT_ENDED: {"is_set":false}
    result_report --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    resume_waiting --> analysis : gates.decide_resume.exit_code: 10, vars.UNIT_ENDED: {"is_set":false}
    resume_waiting --> implementation : gates.decide_resume.exit_code: 11, vars.UNIT_ENDED: {"is_set":false}
    resume_waiting --> introspection : gates.decide_resume.exit_code: 12, vars.UNIT_ENDED: {"is_set":false}
    resume_waiting --> task_validation : gates.decide_resume.exit_code: 13, vars.UNIT_ENDED: {"is_set":false}
    resume_waiting --> post_research_validation : gates.decide_resume.exit_code: 14, vars.UNIT_ENDED: {"is_set":false}
    resume_waiting --> plan_validation : gates.decide_resume.exit_code: 15, vars.UNIT_ENDED: {"is_set":false}
    resume_waiting --> deferral_approval : gates.decide_resume.exit_code: 16, vars.UNIT_ENDED: {"is_set":false}
    resume_waiting --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    review --> verification_ready : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 0, vars.REVIEW_LEVEL: standard, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: local
    review --> verification_deferred : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 0, vars.REVIEW_LEVEL: standard, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci
    review --> verification_plan : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 0, vars.REVIEW_LEVEL: standard, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    review --> qa_validation : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 0, vars.REVIEW_LEVEL: full, vars.UNIT_ENDED: {"is_set":false}
    review --> qa_validation : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 0, vars.REVIEW_LEVEL: light, vars.UNIT_ENDED: {"is_set":false}
    review --> qa_validation : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 0, vars.REVIEW_LEVEL: {"is_set":false}, vars.UNIT_ENDED: {"is_set":false}
    review --> verification_ready : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 1, gates.review_recorded.exit_code: 0, gates.review_verdict.exit_code: 0, vars.REVIEW_LEVEL: standard, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: local
    review --> verification_deferred : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 1, gates.review_recorded.exit_code: 0, gates.review_verdict.exit_code: 0, vars.REVIEW_LEVEL: standard, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci
    review --> verification_plan : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 1, gates.review_recorded.exit_code: 0, gates.review_verdict.exit_code: 0, vars.REVIEW_LEVEL: standard, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    review --> qa_validation : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 1, gates.review_recorded.exit_code: 0, gates.review_verdict.exit_code: 0, vars.REVIEW_LEVEL: full, vars.UNIT_ENDED: {"is_set":false}
    review --> qa_validation : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 1, gates.review_recorded.exit_code: 0, gates.review_verdict.exit_code: 0, vars.REVIEW_LEVEL: light, vars.UNIT_ENDED: {"is_set":false}
    review --> qa_validation : gates.level_unchanged.exit_code: 0, gates.review_carried.exit_code: 1, gates.review_recorded.exit_code: 0, gates.review_verdict.exit_code: 0, vars.REVIEW_LEVEL: {"is_set":false}, vars.UNIT_ENDED: {"is_set":false}
    review --> implementation : gates.review_carried.exit_code: 1, gates.review_recorded.exit_code: 0, gates.review_verdict.exit_code: 1, review_outcome: blocking_retry, vars.UNIT_ENDED: {"is_set":false}
    review --> release_issue : gates.review_carried.exit_code: 1, gates.review_verdict.exit_code: 1, review_outcome: blocking_escalate, vars.UNIT_ENDED: {"is_set":false}
    review --> release_issue : gates.review_carried.exit_code: 1, gates.review_verdict.exit_code: 2, review_outcome: blocking_escalate, vars.UNIT_ENDED: {"is_set":false}
    review --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    review_level_check --> light_review : gates.level_floor.exit_code: 0, gates.level_route.exit_code: 11, vars.UNIT_ENDED: {"is_set":false}
    review_level_check --> scrutiny : gates.level_floor.exit_code: 0, gates.level_route.exit_code: 12, vars.UNIT_ENDED: {"is_set":false}
    review_level_check --> scrutiny : gates.level_floor.exit_code: 0, gates.level_route.exit_code: 13, vars.UNIT_ENDED: {"is_set":false}
    review_level_check --> release_issue : gates.level_floor.exit_code: 1, level_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    review_level_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    scrutiny --> review : gates.scrutiny_carried.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    scrutiny --> review : gates.has_commits.exit_code: 0, gates.scrutiny_carried.exit_code: 1, gates.scrutiny_recorded.exit_code: 0, gates.scrutiny_verdict.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    scrutiny --> implementation : gates.scrutiny_carried.exit_code: 1, gates.scrutiny_recorded.exit_code: 0, gates.scrutiny_verdict.exit_code: 1, scrutiny_outcome: blocking_retry, vars.UNIT_ENDED: {"is_set":false}
    scrutiny --> release_issue : gates.scrutiny_carried.exit_code: 1, gates.scrutiny_verdict.exit_code: 1, scrutiny_outcome: blocking_escalate, vars.UNIT_ENDED: {"is_set":false}
    scrutiny --> release_issue : gates.scrutiny_carried.exit_code: 1, gates.scrutiny_verdict.exit_code: 2, scrutiny_outcome: blocking_escalate, vars.UNIT_ENDED: {"is_set":false}
    scrutiny --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    setup_free_form --> analysis : gates.baseline_exists.exists: true, gates.on_feature_branch.exit_code: 0, status: completed, vars.UNIT_ENDED: {"is_set":false}
    setup_free_form --> analysis : status: override, vars.UNIT_ENDED: {"is_set":false}
    setup_free_form --> release_issue : status: blocked, vars.UNIT_ENDED: {"is_set":false}
    setup_free_form --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    setup_free_form --> analysis
    setup_issue_backed --> staleness_check : gates.baseline_exists.exists: true, gates.held_take_refused.matches: false, gates.on_feature_branch.exit_code: 0, status: completed, vars.UNIT_ENDED: {"is_set":false}
    setup_issue_backed --> staleness_check : gates.held_take_refused.matches: false, status: override, vars.UNIT_ENDED: {"is_set":false}
    setup_issue_backed --> release_issue : gates.held_take_refused.matches: true, status: completed, vars.UNIT_ENDED: {"is_set":false}
    setup_issue_backed --> release_issue : gates.held_take_refused.matches: true, status: override, vars.UNIT_ENDED: {"is_set":false}
    setup_issue_backed --> release_issue : status: blocked, vars.UNIT_ENDED: {"is_set":false}
    setup_issue_backed --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    setup_issue_backed --> staleness_check
    setup_plan_backed --> analysis : vars.SHARED_BRANCH: {"is_set":true}, vars.UNIT_ENDED: {"is_set":false}
    setup_plan_backed --> analysis : gates.baseline_exists.exists: true, gates.on_feature_branch.exit_code: 0, status: completed, vars.SHARED_BRANCH: {"is_set":false}, vars.UNIT_ENDED: {"is_set":false}
    setup_plan_backed --> analysis : gates.baseline_exists.exists: true, status: override, vars.SHARED_BRANCH: {"is_set":false}, vars.UNIT_ENDED: {"is_set":false}
    setup_plan_backed --> release_issue : status: blocked, vars.SHARED_BRANCH: {"is_set":false}, vars.UNIT_ENDED: {"is_set":false}
    setup_plan_backed --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    staleness_check --> analysis : gates.staleness_fresh.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    staleness_check --> introspection : gates.staleness_fresh.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    staleness_check --> analysis : gates.staleness_fresh.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    staleness_check --> analysis : gates.staleness_fresh.exit_code: -1, vars.UNIT_ENDED: {"is_set":false}
    staleness_check --> analysis : gates.staleness_fresh.exit_code: 2, staleness_signal: override, vars.UNIT_ENDED: {"is_set":false}
    staleness_check --> release_issue : gates.staleness_fresh.exit_code: 2, staleness_signal: blocked, vars.UNIT_ENDED: {"is_set":false}
    staleness_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    take_issue --> setup_issue_backed : gates.claim.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    take_issue --> take_issue_write : gates.claim.exit_code: 20, vars.UNIT_ENDED: {"is_set":false}
    take_issue --> done_blocked : gates.claim.exit_code: 10, vars.UNIT_ENDED: {"is_set":false}
    take_issue --> done_blocked : gates.claim.exit_code: 2, status: blocked, vars.UNIT_ENDED: {"is_set":false}
    take_issue --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    take_issue_write --> setup_issue_backed : gates.verify_take.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, write: ran
    take_issue_write --> release_issue : gates.verify_take.exit_code: 10, vars.UNIT_ENDED: {"is_set":false}, write: ran
    take_issue_write --> release_issue : gates.verify_take.exit_code: 13, vars.UNIT_ENDED: {"is_set":false}, write: ran
    take_issue_write --> release_issue : gates.verify_take.exit_code: 2, status: blocked, vars.UNIT_ENDED: {"is_set":false}
    take_issue_write --> release_issue : gates.verify_take.exit_code: -1, status: blocked, vars.UNIT_ENDED: {"is_set":false}
    take_issue_write --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    task_validation --> research : vars.UNIT_ENDED: {"is_set":false}, verdict: proceed
    task_validation --> decide_first : vars.UNIT_ENDED: {"is_set":false}, verdict: exit
    task_validation --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    verification --> pass_counting : gates.verification_verdict.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    verification --> implementation : gates.verification_verdict.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    verification --> verification_ready : gates.verification_verdict.exit_code: 6, vars.UNIT_ENDED: {"is_set":false}
    verification --> release_issue : gates.verification_verdict.exit_code: 7, vars.UNIT_ENDED: {"is_set":false}, verification_status: blocked
    verification --> release_issue : gates.verification_verdict.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    verification --> release_issue : gates.verification_verdict.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    verification --> verification_hosted : gates.route_reason_given.exit_code: 0, gates.verification_route.exit_code: 0, gates.verification_verdict.exit_code: 5, vars.UNIT_ENDED: {"is_set":false}, verification_status: hosted_of_record
    verification --> implementation : gates.verification_verdict.exit_code: 5, vars.UNIT_ENDED: {"is_set":false}, verification_status: fix
    verification --> release_issue : gates.verification_verdict.exit_code: 5, vars.UNIT_ENDED: {"is_set":false}, verification_status: blocked
    verification --> verification : gates.route_reason_given.exit_code: 0, gates.verification_verdict.exit_code: 5, vars.UNIT_ENDED: {"is_set":false}, verification_status: rerun
    verification --> release_issue : gates.verification_verdict.exit_code: 75, vars.UNIT_ENDED: {"is_set":false}, verification_status: blocked
    verification --> verification : gates.route_reason_given.exit_code: 0, gates.verification_verdict.exit_code: 75, vars.UNIT_ENDED: {"is_set":false}, verification_status: rerun
    verification --> release_issue : gates.verification_verdict.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}, verification_status: blocked
    verification --> release_issue : gates.verification_verdict.exit_code: -1, vars.UNIT_ENDED: {"is_set":false}, verification_status: blocked
    verification --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    verification_deferred --> pass_counting : vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci, vars.VERIFICATION_DEFERRAL_REASON: {"is_set":true}
    verification_deferred --> release_issue : vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci, vars.VERIFICATION_DEFERRAL_REASON: {"is_set":false}
    verification_deferred --> pass_counting : gates.deferral_reason.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    verification_deferred --> pass_counting : gates.deferral_reason.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    verification_deferred --> pass_counting : gates.deferral_reason.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    verification_deferred --> pass_counting : gates.deferral_reason.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    verification_deferred --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    verification_hosted --> pass_counting : gates.hosted_record_valid.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    verification_hosted --> verification_ready : gates.hosted_record_valid.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: local
    verification_hosted --> verification_deferred : gates.hosted_record_valid.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: hosted-ci
    verification_hosted --> verification_plan : gates.hosted_record_valid.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}, vars.VERIFICATION: auto
    verification_hosted --> release_issue : gates.hosted_record_valid.exit_code: 2, hosted_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    verification_hosted --> release_issue : gates.hosted_record_valid.exit_code: -1, hosted_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    verification_hosted --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    verification_plan --> verification_deferred : gates.verification_route_plan.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    verification_plan --> verification_ready : gates.verification_route_plan.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    verification_plan --> verification_deferred : gates.verification_route_plan.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    verification_plan --> verification_deferred : gates.verification_route_plan.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    verification_plan --> verification_deferred : gates.verification_route_plan.exit_code: -1, vars.UNIT_ENDED: {"is_set":false}
    verification_plan --> release_issue : gates.verification_route_plan.exit_code: 5, plan_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    verification_plan --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    verification_ready --> verification_plan : gates.plan_fits.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}, verification_go: go
    verification_ready --> verification : gates.plan_fits.exit_code: 0, gates.tests_due.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, verification_go: go
    verification_ready --> verification : gates.plan_fits.exit_code: 4, gates.tests_due.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, verification_go: go
    verification_ready --> implementation : gates.tests_due.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}, verification_go: panels_due
    verification_ready --> release_issue : gates.plan_fits.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}, verification_go: blocked
    verification_ready --> release_issue : gates.plan_fits.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}, verification_go: blocked
    verification_ready --> release_issue : gates.plan_fits.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}, verification_go: blocked
    verification_ready --> release_issue : gates.plan_fits.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}, verification_go: blocked
    verification_ready --> release_issue : gates.plan_fits.exit_code: -1, vars.UNIT_ENDED: {"is_set":false}, verification_go: blocked
    verification_ready --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    waiting_record --> done_waiting : gates.question_recorded.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    waiting_record --> decide_first : gates.question_recorded.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    waiting_record --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    done --> [*]
    done_already_complete --> [*]
    done_blocked --> [*]
    done_waiting --> [*]
    skipped_due_to_dep_failure --> [*]
    unit_ended --> [*]
    validation_exit --> [*]
    note left of analysis
        gate: plan_artifact
    end note
    note left of cascade_entry
        gate: anchor_present
    end note
    note left of changed_paths_record
        gate: changed_paths_recorded
    end note
    note left of ci_monitor
        gate: ci_passing
    end note
    note left of ci_monitor
        gate: hosted_settled
    end note
    note left of ci_monitor
        gate: hosted_twins
    end note
    note left of ci_monitor
        gate: merge_state_clean
    end note
    note left of ci_monitor
        gate: probe_value_absent
    end note
    note left of ci_monitor
        gate: zero_checks_route
    end note
    note left of ci_pass_counting
        gate: fix_green
    end note
    note left of ci_pass_counting
        gate: is_root
    end note
    note left of ci_pass_counting
        gate: tests_counted
    end note
    note left of closing_check
        gate: worktree_closed
    end note
    note left of context_injection
        gate: await_removals
    end note
    note left of context_injection
        gate: context_artifact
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
        gate: is_child
    end note
    note left of deferral_approval
        gate: answer_cited
    end note
    note left of deferral_approval
        gate: cleanup_referent
    end note
    note left of deferral_approval
        gate: commit_convention
    end note
    note left of deferral_approval
        gate: diagram_referent
    end note
    note left of deferral_approval
        gate: summary_exists
    end note
    note left of deferral_approval
        gate: summary_shape
    end note
    note left of entry
        gate: continues_waiting
    end note
    note left of exit_closing
        gate: brief_written
    end note
    note left of exit_closing
        gate: worktree_closed
    end note
    note left of finalization
        gate: cleanup_referent
    end note
    note left of finalization
        gate: commit_convention
    end note
    note left of finalization
        gate: diagram_referent
    end note
    note left of finalization
        gate: summary_exists
    end note
    note left of finalization
        gate: summary_shape
    end note
    note left of fix_determination
        gate: kind_route
    end note
    note left of fix_determination
        gate: kind_unchanged
    end note
    note left of hosted_record
        gate: hosted_read
    end note
    note left of hosted_record
        gate: hosted_ready
    end note
    note left of implementation
        gate: local_suites_passed
    end note
    note left of implementation
        gate: on_feature_branch_impl
    end note
    note left of introspection
        gate: introspection_artifact
    end note
    note left of issue_type_routing
        gate: code_route
    end note
    note left of issue_type_routing
        gate: has_commits
    end note
    note left of light_review
        gate: audited
    end note
    note left of light_review
        gate: has_commits
    end note
    note left of light_review
        gate: level_unchanged
    end note
    note left of light_review
        gate: light_carried
    end note
    note left of light_review
        gate: light_escalate
    end note
    note left of light_review
        gate: light_level
    end note
    note left of light_review
        gate: light_recorded
    end note
    note left of light_review
        gate: light_verdict
    end note
    note left of offload_canary
        gate: offload_arm
    end note
    note left of pass_counting
        gate: fix_green
    end note
    note left of pass_counting
        gate: tests_counted
    end note
    note left of plan_context_injection
        gate: await_removals
    end note
    note left of plan_context_injection
        gate: context_artifact
    end note
    note left of plan_validation
        gate: step_detail
    end note
    note left of post_research_validation
        gate: await_removals
    end note
    note left of pr_creation
        gate: closing_keyword
    end note
    note left of pr_creation
        gate: hosted_record_line
    end note
    note left of pr_creation
        gate: pr_body_conformant
    end note
    note left of pr_creation
        gate: pr_url_exact
    end note
    note left of pr_creation
        gate: probe_ack
    end note
    note left of pr_creation
        gate: probe_value_absent
    end note
    note left of pr_creation
        gate: shared_tests_counted
    end note
    note left of pr_creation
        gate: verification_deferral_recorded
    end note
    note left of pr_creation
        gate: verification_rerun_recorded
    end note
    note left of pr_precheck
        gate: branch_docs_visibility
    end note
    note left of pr_precheck
        gate: on_feature_branch_pr
    end note
    note left of pr_precheck
        gate: probe_value_absent
    end note
    note left of pr_precheck
        gate: tests_still_counted
    end note
    note left of probe_draw
        gate: probe_arm
    end note
    note left of qa_validation
        gate: qa_carried
    end note
    note left of qa_validation
        gate: qa_recorded
    end note
    note left of qa_validation
        gate: qa_verdict
    end note
    note left of release_issue
        gate: release
    end note
    note left of reproduce
        gate: red_recorded
    end note
    note left of result_check
        gate: result_fields
    end note
    note left of result_report
        gate: brief_written
    end note
    note left of resume_waiting
        gate: decide_resume
    end note
    note left of review
        gate: level_unchanged
    end note
    note left of review
        gate: review_carried
    end note
    note left of review
        gate: review_recorded
    end note
    note left of review
        gate: review_verdict
    end note
    note left of review_level_check
        gate: level_floor
    end note
    note left of review_level_check
        gate: level_route
    end note
    note left of scrutiny
        gate: has_commits
    end note
    note left of scrutiny
        gate: scrutiny_carried
    end note
    note left of scrutiny
        gate: scrutiny_decider
    end note
    note left of scrutiny
        gate: scrutiny_recorded
    end note
    note left of scrutiny
        gate: scrutiny_verdict
    end note
    note left of setup_free_form
        gate: baseline_exists
    end note
    note left of setup_free_form
        gate: on_feature_branch
    end note
    note left of setup_issue_backed
        gate: baseline_exists
    end note
    note left of setup_issue_backed
        gate: held_take_refused
    end note
    note left of setup_issue_backed
        gate: on_feature_branch
    end note
    note left of setup_plan_backed
        gate: baseline_exists
    end note
    note left of setup_plan_backed
        gate: on_feature_branch
    end note
    note left of staleness_check
        gate: staleness_fresh
    end note
    note left of take_issue
        gate: claim
    end note
    note left of take_issue_write
        gate: verify_take
    end note
    note left of verification
        gate: route_reason_given
    end note
    note left of verification
        gate: verification_route
    end note
    note left of verification
        gate: verification_verdict
    end note
    note left of verification_deferred
        gate: deferral_reason
    end note
    note left of verification_hosted
        gate: hosted_record_valid
    end note
    note left of verification_plan
        gate: verification_route_plan
    end note
    note left of verification_ready
        gate: plan_fits
    end note
    note left of verification_ready
        gate: tests_due
    end note
    note left of waiting_record
        gate: question_recorded
    end note
```
