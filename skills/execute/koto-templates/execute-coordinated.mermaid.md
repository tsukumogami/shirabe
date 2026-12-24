```mermaid
stateDiagram-v2
    direction LR
    [*] --> coord_setup
    coord_loop --> coord_verdict : loop_exit: done, vars.UNIT_ENDED: {"is_set":false}
    coord_loop --> coord_verdict : loop_exit: pause, vars.UNIT_ENDED: {"is_set":false}
    coord_loop --> coord_verdict : loop_exit: error, vars.UNIT_ENDED: {"is_set":false}
    coord_loop --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    coord_merge_confirm --> merged : gates.confirmed_merged.matches: true, vars.UNIT_ENDED: {"is_set":false}
    coord_merge_confirm --> ready_awaiting_merge : gates.confirmed_merged.matches: false, vars.UNIT_ENDED: {"is_set":false}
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
    coord_verdict --> coord_merge_confirm : gates.verdict_dirty.matches: false, gates.verdict_error.matches: false, gates.verdict_merged.matches: true, gates.verdict_paused.matches: false, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> ready_awaiting_merge : gates.verdict_dirty.matches: false, gates.verdict_error.matches: false, gates.verdict_merged.matches: false, gates.verdict_paused.matches: false, gates.verdict_ready.matches: true, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> paused_awaiting_merges : gates.verdict_dirty.matches: false, gates.verdict_error.matches: false, gates.verdict_merged.matches: false, gates.verdict_paused.matches: true, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> done_blocked : gates.verdict_dirty.matches: true, gates.verdict_error.matches: false, gates.verdict_merged.matches: false, gates.verdict_paused.matches: false, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> done_blocked : gates.verdict_dirty.matches: false, gates.verdict_error.matches: true, gates.verdict_merged.matches: false, gates.verdict_paused.matches: false, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> done_blocked : gates.verdict_dirty.matches: false, gates.verdict_error.matches: false, gates.verdict_merged.matches: false, gates.verdict_paused.matches: false, gates.verdict_ready.matches: false, vars.UNIT_ENDED: {"is_set":false}
    coord_verdict --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    done_blocked --> [*]
    done_error --> [*]
    merged --> [*]
    paused_awaiting_merges --> [*]
    ready_awaiting_merge --> [*]
    unit_ended --> [*]
    note left of coord_merge_confirm
        gate: confirmed_merged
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
```
