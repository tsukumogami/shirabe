---
schema: design/v1
status: Draft
problem: |
  A coordinate manager records a unit as ended and has nothing that closes
  its worker's koto run. No worker workflow can end early on its manager's
  word, a cancel from outside the worker sends the manager to a hold only
  its owner can leave, the teardown pass's failures stay in the record and
  never reach a report, a refused stop fits none of the teardown step's
  answers, and the off-path exit never rewrites the phase of the unit it
  closed or refused.
upstream: docs/prds/PRD-cf2-close-worker-run-scoping.md
---

# DESIGN: Closing a Worker's Run After Its Unit Ends

## Status

Draft

## Context and Problem Statement

The requirements in `docs/prds/PRD-cf2-close-worker-run-scoping.md` ask for
five behaviors from the coordinate skill once a unit is recorded as ended.
Each lands on a different part of the skill, and the parts were built at
different times with different assumptions.

**The worker's run.** A worker runs one of four workflows (`/work-on`,
`/scope`, `/execute`, `/deliver`). Each template defines its own terminal
states and each terminal's `result:` map carries an `outcome` word that
koto promotes to the request leg. None has a route that means "my manager
ended this unit". The stop evidence that exists is per state, most states
have none, and the common routes pass through `decide_first`, which needs a
recorded question attempt or ends at `done_waiting`. On the manager's side,
`classify_report` accepts three verdicts for a worker-promoted result
(done, blocked, needs a fix) and routes none of them to teardown.

**The manager's cancel.** `teardown-pass.sh run --cleanup` archives the
worker's koto sessions into its manifest and closes none. The skill's rule
in `SKILL.md` forbids a cancel verb on a session the run didn't open.
`koto cancel` takes no caller or reason, keeps the run's log unless given
`--cleanup`, and on a self-attached leg always promotes a failure result
with `outcome: cancelled` and `result_final_state: cancelled`, stamped with
the cancelling process.

**The leg check.** `wait_leg` runs `leg-origin.sh --gate`, which compares
the result's stamp with the worker's. A result stamped by any other session
exits 4 and routes to `origin_hold`, whose only exits are the owner's
accept or refuse. The gate doesn't look at what the result says, so a
cancellation is held like a claim of finished work.

**Teardown outcomes.** The pass writes `Teardown held:` (with niwa's
detail), `Teardown kept:` (with the items, not niwa's reason) and
`Teardown defect:` entries. `report-item.sh` queues items for the next
report and has a `hook-stop` kind, but only `need-check.sh` calls it. The
`teardown` directive tells the manager to stop the session "by its id" and
names no command; its three answers are stopped, removed and kept. The cap
counts a row as active unless it is parked, merged, stopped or its worker
is gone (`lib_active` in `state-common.sh`), so a unit recorded as ended
whose worker is still listed keeps its slot.

**The record.** `off-path-facts.sh` and `state-holding.sh` record an
ending and never write the unit's phase, so a landed or refused unit keeps
reading as executing. The `wait` directive never mentions the off-path
route, and nothing tells a manager what to do with a plain instruction that
a unit is handled outside the run: the `handled` outcome needs a settled
koto judgment whose subject is exactly `unit:<topic>`.

Another change is in flight on the same files: the plan for steps that
survive load reworks how every command state waits, how scripts finish when
rerun, and which commands a manager runs by hand. This design's states and
scripts follow that plan's conventions and its work is ordered after it.

## Decision Drivers

- The worker closes first; the manager's cancel is for a worker that is
  stopped or gone, without asking, once the unit is ended (decided upstream).
- No forced removal, and no question to a person for a teardown that
  couldn't finish (decided upstream).
- shirabe's side only: koto's cancel and niwa's removal are used as they
  are today. Minimum versions are koto 0.52.0 and niwa 0.66.0.
- One close route for four worker templates, so a fifth workflow or a new
  state can't miss it, and an engine test can enforce it.
- The manager's template grows as little as possible: every new state costs
  a compatibility entry, a waits row, a diagram edit and an engine test, and
  the `wait` directive is near its byte ceiling.
- Deterministic steps go in scripts with unit tests; the template routes on
  their exit codes. A script finishes when rerun.
- A run started on 0.75.0 resumes on the release that carries this.
- The origin hold keeps its job for results that claim work.

## Considered Options

Not written yet: a later /design phase replaces this line.

## Decision Outcome

Not written yet: a later /design phase replaces this line.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
