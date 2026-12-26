```mermaid
stateDiagram-v2
    direction LR
    [*] --> coord_setup
    closing_check --> run_brief : gates.worktree_closed.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> coord_loop : closing_status: pushed, gates.verdict_merged.matches: false, gates.worktree_closed.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> done_blocked : closing_status: blocked, gates.verdict_merged.matches: false, gates.worktree_closed.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> done_blocked : closing_status: blocked, gates.verdict_merged.matches: false, gates.worktree_closed.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> done_blocked : closing_status: blocked, gates.verdict_merged.matches: false, gates.worktree_closed.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> done_blocked : closing_status: blocked, gates.verdict_merged.matches: false, gates.worktree_closed.exit_code: -1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> run_brief : closing_status: blocked, gates.merge_unseen.matches: false, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> run_brief : closing_status: blocked, gates.merge_unseen.matches: false, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> run_brief : closing_status: blocked, gates.merge_unseen.matches: false, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> run_brief : closing_status: blocked, gates.merge_unseen.matches: false, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: -1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> coord_merge_confirm : closing_status: blocked, gates.merge_unseen.matches: true, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> coord_merge_confirm : closing_status: blocked, gates.merge_unseen.matches: true, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: 2, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> coord_merge_confirm : closing_status: blocked, gates.merge_unseen.matches: true, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: 3, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> coord_merge_confirm : closing_status: blocked, gates.merge_unseen.matches: true, gates.verdict_merged.matches: true, gates.worktree_closed.exit_code: -1, vars.UNIT_ENDED: {"is_set":false}
    closing_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    coord_loop --> coord_verdict : loop_exit: done, vars.UNIT_ENDED: {"is_set":false}
    coord_loop --> coord_verdict : loop_exit: pause, vars.UNIT_ENDED: {"is_set":false}
    coord_loop --> coord_verdict : loop_exit: error, vars.UNIT_ENDED: {"is_set":false}
    coord_loop --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    coord_merge_confirm --> merged : gates.confirmed_merged.matches: true, gates.merge_unseen.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_merge_confirm --> merged : gates.confirmed_merged.matches: true, gates.left_named.matches: false, gates.merge_unseen.matches: true, vars.UNIT_ENDED: {"is_set":false}
    coord_merge_confirm --> run_brief : gates.confirmed_merged.matches: true, gates.left_named.matches: true, gates.merge_unseen.matches: true, vars.UNIT_ENDED: {"is_set":false}
    coord_merge_confirm --> merged : gates.confirmed_merged.matches: false, gates.merge_unseen.matches: false, gates.seen_here.matches: true, vars.UNIT_ENDED: {"is_set":false}
    coord_merge_confirm --> ready_awaiting_merge : gates.confirmed_merged.matches: false, gates.merge_unseen.matches: false, gates.seen_here.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_merge_confirm --> ready_awaiting_merge : gates.brief_failed.matches: false, gates.confirmed_merged.matches: false, gates.left_named.matches: false, gates.merge_unseen.matches: true, vars.UNIT_ENDED: {"is_set":false}
    coord_merge_confirm --> done_blocked : gates.confirmed_merged.matches: false, gates.left_named.matches: true, gates.merge_unseen.matches: true, vars.UNIT_ENDED: {"is_set":false}
    coord_merge_confirm --> done_blocked : gates.brief_failed.matches: true, gates.confirmed_merged.matches: false, gates.left_named.matches: false, gates.merge_unseen.matches: true, vars.UNIT_ENDED: {"is_set":false}
    coord_merge_confirm --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    coord_setup --> coord_loop : gates.coord_branch_recorded.matches: true, gates.home_repo_recorded.matches: true, gates.repos_recorded.matches: true, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: blocked, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: store-mismatch, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: coordination-pr-missing, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: coordination-pr-ambiguous, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: coordination-pr-mismatch, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: coordination-pr-closed, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: session-absent, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: recovery-unproven, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: recovery-plan-gone, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: coordination-index-missing, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: coordination-body-full, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: adopt-run-refused, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: follow-up-node, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: follow-up-repo, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: follow-up-base, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: follow-up-author, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: follow-up-closed, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> done_error : gates.repos_recorded.matches: false, setup_status: worktree-isolated, vars.UNIT_ENDED: {"is_set":false}
    coord_setup --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    coord_verdict --> closing_check : gates.verdict_dirty.matches: false, gates.verdict_error.matches: false, gates.verdict_merged.matches: true, gates.verdict_paused.matches: false, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> closing_check : gates.verdict_dirty.matches: false, gates.verdict_error.matches: false, gates.verdict_merged.matches: false, gates.verdict_paused.matches: false, gates.verdict_ready.matches: true, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> paused_awaiting_merges : gates.verdict_dirty.matches: false, gates.verdict_error.matches: false, gates.verdict_merged.matches: false, gates.verdict_paused.matches: true, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> done_blocked : gates.verdict_dirty.matches: true, gates.verdict_error.matches: false, gates.verdict_merged.matches: false, gates.verdict_paused.matches: false, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> done_blocked : gates.verdict_dirty.matches: false, gates.verdict_error.matches: true, gates.verdict_merged.matches: false, gates.verdict_paused.matches: false, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> done_blocked : gates.verdict_dirty.matches: false, gates.verdict_error.matches: false, gates.verdict_merged.matches: false, gates.verdict_paused.matches: false, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    run_brief --> ready_awaiting_merge : gates.brief_written.exit_code: 0, gates.verdict_merged.matches: false, gates.verdict_ready.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> coord_merge_confirm : gates.brief_written.exit_code: 0, gates.verdict_merged.matches: true, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> done_blocked : gates.brief_written.exit_code: 0, gates.verdict_merged.matches: false, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> closing_check : gates.brief_written.exit_code: 3, gates.verdict_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> closing_check : gates.brief_written.exit_code: 3, gates.left_named.matches: false, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> coord_merge_confirm : gates.brief_written.exit_code: 3, gates.end_brief.matches: true, gates.left_named.matches: true, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> coord_merge_confirm : brief_status: blocked, gates.brief_written.exit_code: 3, gates.end_brief.matches: false, gates.left_named.matches: true, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> coord_merge_confirm : brief_status: blocked, gates.brief_written.exit_code: 1, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> coord_merge_confirm : brief_status: blocked, gates.brief_written.exit_code: 2, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> coord_merge_confirm : brief_status: blocked, gates.brief_written.exit_code: -1, gates.verdict_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> done_blocked : brief_status: blocked, gates.brief_written.exit_code: 1, gates.verdict_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> done_blocked : brief_status: blocked, gates.brief_written.exit_code: 2, gates.verdict_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> done_blocked : brief_status: blocked, gates.brief_written.exit_code: -1, gates.verdict_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
    run_brief --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    done_blocked --> [*]
    done_error --> [*]
    merged --> [*]
    paused_awaiting_merges --> [*]
    ready_awaiting_merge --> [*]
    unit_ended --> [*]
    note left of closing_check
        gate: merge_unseen
    end note
    note left of closing_check
        gate: verdict_merged
    end note
    note left of closing_check
        gate: worktree_closed
    end note
    note left of coord_merge_confirm
        gate: brief_failed
    end note
    note left of coord_merge_confirm
        gate: confirmed_merged
    end note
    note left of coord_merge_confirm
        gate: left_named
    end note
    note left of coord_merge_confirm
        gate: merge_unseen
    end note
    note left of coord_merge_confirm
        gate: seen_here
    end note
    note left of coord_setup
        gate: coord_branch_recorded
    end note
    note left of coord_setup
        gate: home_repo_recorded
    end note
    note left of coord_setup
        gate: repos_recorded
    end note
    note left of coord_verdict
        gate: verdict_dirty
    end note
    note left of coord_verdict
        gate: verdict_error
    end note
    note left of coord_verdict
        gate: verdict_merged
    end note
    note left of coord_verdict
        gate: verdict_paused
    end note
    note left of coord_verdict
        gate: verdict_ready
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
        gate: verdict_merged
    end note
    note left of run_brief
        gate: verdict_ready
    end note
```
