```mermaid
stateDiagram-v2
    direction LR
    [*] --> open_request
    confirm --> execute_run : gates.mode_auto.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    confirm --> execute_run : decision: proceed, gates.mode_auto.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    confirm --> done_stopped : decision: stop, gates.mode_auto.exit_code: 1, vars.UNIT_ENDED: {"is_set":false}
    confirm --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    execute_absent --> execute_run : vars.UNIT_ENDED: {"is_set":false}
    execute_absent --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    execute_lost --> done_error : vars.UNIT_ENDED: {"is_set":false}
    execute_lost --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    execute_returned --> done_stopped : gates.still_waiting.matches: true, gates.waiting_read.exists: true, vars.UNIT_ENDED: {"is_set":false}
    execute_returned --> execute_absent : gates.still_waiting.matches: false, gates.waiting_read.exists: true, vars.UNIT_ENDED: {"is_set":false}
    execute_returned --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    execute_run --> merged_check : gates.exec_leg.disposition: resolved, gates.exec_leg.payload.outcome: merged, gates.exec_leg.source: promoted, gates.exec_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> done : gates.exec_leg.disposition: resolved, gates.exec_leg.payload.outcome: ready-awaiting-merge, gates.exec_leg.source: promoted, gates.exec_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> done_stopped : gates.exec_leg.disposition: resolved, gates.exec_leg.payload.outcome: paused-for-review, gates.exec_leg.source: promoted, gates.exec_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> done_stopped : gates.exec_leg.disposition: resolved, gates.exec_leg.payload.outcome: paused-awaiting-merges, gates.exec_leg.source: promoted, gates.exec_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> done_stopped : gates.exec_leg.disposition: resolved, gates.exec_leg.payload.outcome: waiting, gates.exec_leg.source: promoted, gates.exec_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> done_error : gates.exec_leg.disposition: resolved, gates.exec_leg.payload.outcome: error, gates.exec_leg.source: promoted, gates.exec_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> done_error : gates.exec_leg.disposition: resolved, gates.exec_leg.source: promoted, gates.exec_leg.valid: false, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> done_error : gates.exec_leg.disposition: resolved, gates.exec_leg.payload.outcome: unit-ended, gates.exec_leg.source: promoted, gates.exec_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> execute_lost : gates.exec_leg.disposition: resolved, gates.exec_leg.source: refused, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> done_error : gates.exec_leg.disposition: resolved, gates.exec_leg.source: explicit, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> done_error : gates.exec_leg.disposition: abandoned, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> execute_lost : gates.exec_leg.disposition: missing, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> execute_returned : child_returned: yes, gates.exec_leg.bound: false, gates.exec_leg.disposition: open, vars.UNIT_ENDED: {"is_set":false}
    execute_run --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    executed_check --> done : gates.executed_merged.matches: true, gates.executed_open.matches: false, gates.executed_pr.matches: true, vars.UNIT_ENDED: {"is_set":false}
    executed_check --> done : gates.executed_merged.matches: false, gates.executed_open.matches: true, gates.executed_pr.matches: true, vars.UNIT_ENDED: {"is_set":false}
    executed_check --> done_error : gates.executed_merged.matches: false, gates.executed_open.matches: false, vars.UNIT_ENDED: {"is_set":false}
    executed_check --> done_error : gates.executed_merged.matches: true, gates.executed_open.matches: false, gates.executed_pr.matches: false, vars.UNIT_ENDED: {"is_set":false}
    executed_check --> done_error : gates.executed_merged.matches: false, gates.executed_open.matches: true, gates.executed_pr.matches: false, vars.UNIT_ENDED: {"is_set":false}
    executed_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    isolation_check --> mode_route : gates.isolation_pass.matches: true, vars.UNIT_ENDED: {"is_set":false}
    isolation_check --> done_error : gates.isolation_isolated.matches: true, gates.isolation_pass.matches: false, vars.UNIT_ENDED: {"is_set":false}
    isolation_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    merged_check --> done : gates.merged_confirmed.matches: true, gates.merged_pr.matches: true, vars.UNIT_ENDED: {"is_set":false}
    merged_check --> done : gates.merged_confirmed.matches: false, vars.UNIT_ENDED: {"is_set":false}
    merged_check --> done : gates.merged_confirmed.matches: true, gates.merged_pr.matches: false, vars.UNIT_ENDED: {"is_set":false}
    merged_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    mode_route --> confirm : gates.plan_mode.exit_code: 0, vars.UNIT_ENDED: {"is_set":false}
    mode_route --> confirm : gates.plan_mode.exit_code: 10, vars.UNIT_ENDED: {"is_set":false}
    mode_route --> done_stopped : gates.plan_mode.exit_code: 20, vars.UNIT_ENDED: {"is_set":false}
    mode_route --> done_error : gates.plan_mode.exit_code: 4, vars.UNIT_ENDED: {"is_set":false}
    mode_route --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    open_request --> scope_run : vars.UNIT_ENDED: {"is_set":false}
    open_request --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    scope_absent --> scope_run : vars.UNIT_ENDED: {"is_set":false}
    scope_absent --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    scope_run --> scoped_check : gates.scope_leg.disposition: resolved, gates.scope_leg.payload.outcome: scoped, gates.scope_leg.source: promoted, gates.scope_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> scoped_check : gates.scope_leg.disposition: resolved, gates.scope_leg.payload.outcome: handed-off-multi-pr, gates.scope_leg.source: promoted, gates.scope_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> executed_check : gates.scope_leg.disposition: resolved, gates.scope_leg.payload.outcome: executed, gates.scope_leg.source: promoted, gates.scope_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_stopped : gates.scope_leg.disposition: resolved, gates.scope_leg.payload.outcome: re-evaluation, gates.scope_leg.source: promoted, gates.scope_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_stopped : gates.scope_leg.disposition: resolved, gates.scope_leg.payload.outcome: abandonment, gates.scope_leg.source: promoted, gates.scope_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_stopped : gates.scope_leg.disposition: resolved, gates.scope_leg.payload.outcome: cancelled, gates.scope_leg.source: promoted, gates.scope_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_stopped : gates.scope_leg.disposition: resolved, gates.scope_leg.payload.outcome: waiting, gates.scope_leg.source: promoted, gates.scope_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_error : gates.scope_leg.disposition: resolved, gates.scope_leg.payload.outcome: error, gates.scope_leg.source: promoted, gates.scope_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_error : gates.scope_intent.valid: true, gates.scope_leg.disposition: resolved, gates.scope_leg.payload.outcome: refused, gates.scope_leg.source: promoted, gates.scope_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_error : gates.scope_intent.valid: false, gates.scope_leg.disposition: resolved, gates.scope_leg.payload.outcome: refused, gates.scope_leg.source: promoted, gates.scope_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_error : gates.scope_leg.disposition: resolved, gates.scope_leg.source: promoted, gates.scope_leg.valid: false, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_error : gates.scope_leg.disposition: resolved, gates.scope_leg.payload.outcome: unit-ended, gates.scope_leg.source: promoted, gates.scope_leg.valid: true, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_error : gates.scope_intent.valid: true, gates.scope_leg.disposition: resolved, gates.scope_leg.source: refused, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_error : gates.scope_intent.valid: false, gates.scope_leg.disposition: resolved, gates.scope_leg.source: refused, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_error : gates.scope_leg.disposition: resolved, gates.scope_leg.source: explicit, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_error : gates.scope_leg.disposition: abandoned, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> done_error : gates.scope_leg.disposition: missing, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> scope_absent : child_returned: yes, gates.scope_leg.bound: false, gates.scope_leg.disposition: open, vars.UNIT_ENDED: {"is_set":false}
    scope_run --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    scoped_check --> isolation_check : gates.scoped_pass.matches: true, gates.scoped_pr.matches: true, vars.UNIT_ENDED: {"is_set":false}
    scoped_check --> done_error : gates.scoped_pass.matches: false, vars.UNIT_ENDED: {"is_set":false}
    scoped_check --> done_error : gates.scoped_pass.matches: true, gates.scoped_pr.matches: false, vars.UNIT_ENDED: {"is_set":false}
    scoped_check --> unit_ended : vars.UNIT_ENDED: {"is_set":true}
    done --> [*]
    done_error --> [*]
    done_stopped --> [*]
    unit_ended --> [*]
    note left of confirm
        gate: mode_auto
    end note
    note left of execute_returned
        gate: still_waiting
    end note
    note left of execute_returned
        gate: waiting_read
    end note
    note left of execute_run
        gate: exec_leg
    end note
    note left of executed_check
        gate: executed_merged
    end note
    note left of executed_check
        gate: executed_open
    end note
    note left of executed_check
        gate: executed_pr
    end note
    note left of isolation_check
        gate: isolation_isolated
    end note
    note left of isolation_check
        gate: isolation_pass
    end note
    note left of merged_check
        gate: merged_confirmed
    end note
    note left of merged_check
        gate: merged_pr
    end note
    note left of mode_route
        gate: plan_mode
    end note
    note left of scope_run
        gate: scope_intent
    end note
    note left of scope_run
        gate: scope_leg
    end note
    note left of scoped_check
        gate: scoped_pass
    end note
    note left of scoped_check
        gate: scoped_pr
    end note
```
