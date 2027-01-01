---
schema: prd/v1
status: In Progress
problem: |
  A manager running the coordinate workflow on a busy host has its steps
  killed by koto's fixed 30-second action limit. The template is built to
  squeeze under that limit, with sixteen internal budgets and
  multi-pass pending visits, so under load a step fails or is moved to the
  background and re-run by hand, and a read that never returns dies without
  saying which read it was.
goals: |
  Every coordinate step completes on a host at load average 25 or more,
  slower but whole. Every `koto next` on a coordinate session, and every
  command the workflow tells the manager to run, returns before the session's
  harness would push it to the background. A read that never returns is
  named, the step holds in place, and one prompt carries the run on once the
  read can succeed.
absorbed:
  - docs/briefs/BRIEF-cf4-steps-survive-load.md
---

# PRD: Coordinate steps survive a loaded host

## Status

In Progress

Absorbed [BRIEF-cf4-steps-survive-load](docs/briefs/BRIEF-cf4-steps-survive-load.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because the coordinate workflow's steps were built to fit
under koto's fixed 30-second limit and the hosts managers run on are busy
with the workers those managers dispatch. The brief framed the cost from real
manager runs: holdings reads that averaged 24 seconds, dispatches that took
minutes with their bookkeeping, 15 commands the sessions moved to the
background by hand, and a read that never returns dying with the same
generic text as a slow one. This document's Problem Statement states that in
full.

The outcome it asked for is that a step on a busy host is slower but whole,
that nobody re-runs a step by hand, and that a read which never returns is
named and held rather than killed, with one prompt carrying the run on once
the dependency is back. That is this document's Goals. Its three journeys (a
manager working a unit through on a loaded host, GitHub dropping out in the
middle of a step, and a maintainer adding a read to a step) are the first,
second and fourth User Stories here.

Its scope put in: every step completing on a loaded host; how long a step may
run, including a change to koto's engine; naming and holding a read that
never returns; the budgets and pending passes that exist only to fit the
cutoff; and reads a step doesn't need. It left out admission control on a
loaded host, flaky tests under load, how a manager's wait ends, a general
exit for units off the listed path, reworking the capacity count, stopped
check and name join, and token cost. Those are this document's Requirements
and Out of Scope. Its two open questions, background runs against a per-step
limit and what "holds" means, are answered in Decisions and Trade-offs.

## Problem Statement

A manager session running the coordinate workflow (the `coordinate` skill and
its koto template) does its bookkeeping in steps koto runs for it: reading and
writing the holdings record, asking GitHub about pull requests, checks and
issues, asking niwa about workers, and reading the koto session log. koto
kills an ordinary action at 30 seconds, and a command gate at 30 seconds
unless the gate sets its own timeout. The template uses no koto background
action, and only three of its gates set a timeout (60 seconds). It has 52
states that run commands (41 actions and 58 command gates), and all but those
three gates run under the fixed limit.

The workflow was written to fit under the limit rather than past it. Sixteen
time budgets in its scripts exist only to finish inside 30 seconds (a
24-second board deadline, a 26-second report deadline, a 20-second reconcile
cutoff and others), and where a step can't fit, it is split into several
"pending" visits the manager has to make in turn. Most of the actions a unit
passes through have no budget of their own at all and are bounded only by the
kill.

That holds on a quiet machine and breaks on a busy one, which is where
managers run: the same host carries the workers they dispatch. In three
manager runs measured between 12 and 15 December 2026 a holdings read or
write took 24 seconds on average, a dispatch with its bookkeeping took two to
three and a half minutes, and the sessions moved 15 coordinate commands to the
background because they ran too long. Each was a step someone had to notice
and re-run. The koto logs of seven manager sessions on the same host between
12 and 19 December show where the kill lands: in the busiest one the step that
picks the next unit took 10.8 seconds at the median, was killed at 30 seconds
seven times, and four more times finished within two seconds of the
limit. On the teardown path the step that gathers what the worker's
removal needs reads niwa, Claude Code and GitHub under the same limit, so a
busy host can leave a finished worker in place.

When a read never returns, as when the host loses its route to GitHub, the
step is killed with the same generic "fix the cause and tick again" text as a
slow step. The reconcile pass names the read it was waiting on; a gate that
times out comes back as an exit code no transition matches, and nearly
everywhere else the name of the read is at best in stderr. The supervising owner can't
tell a busy host from a broken dependency, or when it is safe to go on.

A second limit sits above the per-step one. koto puts no time budget on a
whole `koto next`: one tick runs every auto-advancing state in a chain, each
with an action and gates, so a loaded host can hold one tick for minutes
without any single command breaking its own limit. The agent's shell moves a
command to the background after 120 seconds, so a tick like that is pushed
to the background the same way a slow script is.

## Goals

- The owner who runs a manager on a busy host sees it take a unit from
  dispatch to the worker's removal without any step failing on time and
  without re-running anything by hand.
- Neither the manager's koto ticks nor the commands its directives give it
  run long enough for the session to push them to the background.
- When a dependency doesn't answer, the owner reads which read is
  outstanding, the run waits at that step, and one prompt carries it on once
  the dependency is back.
- A maintainer adding a read to a step doesn't re-measure what is left of a
  30-second window.

## User Stories

- As the owner of a manager on a shared host held above load average 25 by
  the workers it dispatched, I want it to dispatch, follow, land and remove
  a unit while five units are open, so that the run finishes without a step
  timing out or being re-run.
- As the owner watching a manager when the host loses access to GitHub
  during a step that reads it, I want the step to say which read did not
  return and wait there, so that I know what is broken and that the record
  is safe, and one prompt restarts it once access is back.
- As the manager session itself, I want every `koto next` and every command
  my directives give me to return before my shell's limit, so that I never
  have to move a coordinate command to the background and come back for it.
- As a maintainer of the coordinate skill adding one more GitHub read to an
  existing step, I want the step's time allowance to fit the work it does,
  so that I add the read without splitting the step into pending passes.
- As the owner of a manager whose holdings record or niwa listing stops
  answering, I want the same named hold as for GitHub, so that a stuck
  dependency on the host is told apart from a slow one.

## Requirements

Throughout, "a loaded host" means a host whose one-minute load average stays
between 25 and 35 for the whole run, and "external read" means a call a
coordinate script makes to GitHub (through `gh`), to niwa, or to the holdings
record. Reads of the koto session log go through koto on the same host and
count as external reads too.

### Functional

- **R1. Steps complete under load.** Every state in the coordinate template
  that runs a command (an action or a command gate) completes on a loaded
  host when its dependencies answer. On a unit's path from dispatch to worker
  removal, no step produces a timeout, meaning any of: a koto `timed_out`
  result, a gate exit code of -1, an action failure or error verdict caused
  by a script budget running out (including any read the teardown steps
  make), or a gate exit code no transition matches.
- **R2. Bounded tick.** Every `koto next` on a coordinate session returns
  within 90 seconds of wall time on a loaded host, across the whole
  auto-advance chain of that tick, including a tick on which a read is held
  (R5). Work that can't fit runs outside the tick (koto reports it as running
  and the manager ticks again) rather than lengthening it. Where a read's
  bound (R7) would push a tick past 90 seconds, the read runs outside the
  tick; the tick bound wins.
- **R3. Bounded manager commands.** Each command the coordinate directives or
  skill tell the manager to run in its own shell (dispatching a worker,
  merging a pull request, destroying a worker, writing to the holdings
  record) returns within 90 seconds on a loaded host, or returns at once
  having started the work, with a later step collecting the result.
- **R4. A read that never returns is named.** Every external read has a bound
  (R7). When a read passes its bound, the tick's response names the
  dependency that did not answer (GitHub, niwa, the holdings record or the
  koto session store) and what was being read (for example, the checks of
  pull request 123), in the directive text the manager receives.
- **R5. The step holds.** A step whose read did not return stays in the same
  state. koto reports it as a condition to wait on (a temporal blocking
  condition, or a running background action), not as a corrective one, and
  the response carries no instruction to fix anything. The step writes no
  partial change to the holdings record, including when the read that hangs
  comes after an earlier write in the same step: either the whole change
  lands on a later tick or none of it does. It doesn't move the run to the
  waiting state or put a question on the owner's surface on that ground,
  however many times it is ticked.
- **R6. One prompt resumes.** Once the dependency answers again, the first
  `koto next` the manager runs with no evidence, on whatever single turn the
  owner or a watcher starts, carries the run on from the held step. Resuming
  needs no override, no evidence, no edit of the holdings record and no
  re-run of an earlier step.
- **R7. Slow is not missing.** Each external read's bound is at least three
  times that read's median duration measured on a loaded host, and never
  less than 60 seconds. A read that finishes inside its bound is used, not
  reported as missing. Only a read that passes its bound is treated as not
  returned.
- **R8. Budgets follow the step's real limit.** Every time budget in the
  coordinate scripts whose only purpose is to finish inside koto's 30-second
  limit is removed or re-derived from the bound the step runs under after
  this change (R2, R7). No script comment or directive gives the 30-second
  action limit as the reason for a budget. An environment override whose
  accepted range was capped to fit 30 seconds (such as
  `BOARD_DEADLINE_SECS`, accepted only from 1 to 24 today) accepts values up
  to the new bound.
- **R9. Pending passes go where they exist only for the limit.** A
  multi-visit "pending" protocol that exists only because a step couldn't
  finish in 30 seconds is retired; a step on a loaded host finishes in one
  visit. A pass that waits for something outside the host's speed (a niwa
  listing re-read after a delay, a worker's answer) stays.
- **R10. No wasted reads.** No step on a unit's path makes an external read
  whose result it doesn't use, or repeats a read it already made earlier in
  the same visit to that state.
- **R11. Host prerequisites are checked up front.** The design records
  whether the change relies on koto background runs. If it does, a manager
  on a host where they are disabled (`[background] enabled = false`) or
  unsupported (a platform koto doesn't run them on) says so when it starts,
  naming the setting or the platform, and stops before it touches any unit.
- **R12. koto changes ship with a floor.** The design records whether it
  needs a koto change. If it does, the change lands in the koto repository
  first, and shirabe raises its minimum koto version in the same pull
  request that starts relying on it.

### Non-Functional

- **R13. Tested without a loaded host.** The repository's tests cover R4 to
  R6 with stand-ins for GitHub, niwa and the holdings record that never
  answer, and cover R2 with a static check: for every chain of
  auto-advancing states in the coordinate template, the sum of the longest
  time each in-tick action and gate may run stays under 90 seconds.
- **R14. Shared helpers change only where needed.** The change may edit the
  shared helpers that count a manager's capacity, check whether a worker has
  stopped, or join workers to their records by name, where a step's time
  needs it, and keeps those edits small: what they count, check and join
  stays the same, and their existing tests pass, altered only where a test
  asserts a time bound or a read this change removes. It doesn't change how
  the manager's waiting state ends: that state's transitions in the template
  are identical before and after.

## Acceptance Criteria

The first five criteria are checked twice, on a host whose own work holds its load
average at 25 or more; nobody loads a shared host on purpose, and a sample above 35
counts. Before merge, the real template and koto take one unit through the whole path
with stubs for GitHub, niwa and Claude Code, and GitHub is blocked for the process
under test alone. After release, a real manager with five open units makes the full
run. The load average is sampled every 30 seconds into each run's log, and the pull
request says what the run before merge doesn't show.

- [ ] A manager with five open units takes one unit from dispatch to worker
      removal, including the teardown steps, and no step produces a timeout
      as R1 defines it (R1).
- [ ] In the same run, every `koto next` returned within 90 seconds, each
      manager command (dispatch, merge, worker destroy, holdings write)
      returned within 90 seconds or returned at once, and the session log
      shows no coordinate command moved to the background for running too
      long (R2, R3).
- [ ] With access to GitHub blocked during a step that reads it,
      the tick returns within 90 seconds, its directive names GitHub and the
      read, koto reports a temporal condition or a running action rather
      than a corrective one, and the session is still in that state (R2, R4,
      R5).
- [ ] While GitHub stays blocked, five further ticks keep the session in the
      held state, never in the waiting state, with no question raised to the
      owner, and the holdings record byte-for-byte unchanged (R5).
- [ ] After access is restored, the first tick with no evidence advances the
      run past the held step with no override, evidence or record edit (R6).
- [ ] Tests with a stand-in that never answers, one each for GitHub, niwa
      and the holdings record, show the held step named for that dependency
      and resuming on the first tick after the stand-in answers (R4, R5, R6,
      R13).
- [ ] A test in which the holdings read hangs after the step has made an
      earlier write shows the record either unchanged or fully written once
      the step resumes, never half-written (R5).
- [ ] A test that delays a read to just under its bound shows the step
      advancing with the read's result, and a test that delays it past the
      bound shows it reported as not returned (R7).
- [ ] Each bound in the scripts is at least 60 seconds and at least three
      times the median the design records for that read on a loaded host
      (R7).
- [ ] A search of the coordinate skill's scripts and template for comments or
      directives that cite the 30-second action limit finds none, and setting
      `BOARD_DEADLINE_SECS` and every other formerly capped override above its
      old cap takes effect (R8).
- [ ] In both runs, no response carries a pending marker for a budget
      reason, and no state is visited twice in a row except to wait on a
      worker or a delayed niwa re-read (R9).
- [ ] Tests that count each unit-path step's external reads with stubs show
      every read's result used and no read repeated within a visit, against
      a read inventory committed with the tests (R10).
- [ ] The design states whether it relies on background runs and whether it
      changes koto. If it relies on background runs, a manager started with
      them disabled reports `[background] enabled` and stops before any unit
      work; otherwise this criterion is marked not applicable in the pull
      request (R11).
- [ ] If the design changes koto, shirabe's minimum koto version is the
      release that carries the change, in the pull request that relies on
      it; otherwise this criterion is marked not applicable (R12).
- [ ] A test computes, from the template, the longest total in-tick bound of
      every auto-advance chain, and fails if any is 90 seconds or more (R13).
- [ ] The capacity-count, stopped-check and name-join helpers' existing tests
      pass, with no change to an expected count, check or join, and the
      waiting state's transitions are identical before and after (R14).

## Out of Scope

- Refusing or delaying new work because the host is overloaded; admission
  control on a loaded host is separate work.
- Tests that fail intermittently under load.
- How a manager's wait for its workers ends, which
  `docs/designs/current/DESIGN-cf1-manager-wait.md` settled and shipped.
- A general way out of the workflow for a unit that ends off the listed
  path, which `docs/designs/current/DESIGN-cf2-off-path-exit.md` covers.
- Reworking what the shared helpers decide: how a manager's capacity is
  counted, when a worker counts as stopped, or how workers are joined to
  their records by name.
- Lowering the manager's token cost per unit, even where fewer reads would
  help it.
- Making reads faster in themselves, such as caching GitHub responses across
  steps.

## Known Limitations

- A run that ticks while a long step runs outside the tick costs extra turns:
  the manager waits on a "running" report and ticks again. That is the price
  of R2 and R3.
- A dependency that stays down holds the run at that step for as long as it
  is down. This feature names the hold; it doesn't route around a missing
  dependency.
- The 90-second figure assumes the agent's shell pushes a command to the
  background at 120 seconds. A harness with a shorter limit would need a
  smaller bound.

## Decisions and Trade-offs

- **The bound is per tick, not only per step.** Research found that koto has
  no time budget across one `koto next`, which chains several states each
  with an action and gates. Raising per-step limits alone would make steps
  complete and push ticks past the shell's limit, which is the failure the
  feature removes. R2 bounds the tick; the mechanism that keeps long work out
  of it is the design's choice.
- **"Holds" means staying in the same state.** The brief left open whether a
  held step stays in place or moves to a named waiting state. Staying in
  place keeps one prompt sufficient to resume and doesn't change the waiting
  state, which has its own design. A move to the owner's surface on time alone
  was rejected for the same reason.
- **Background runs or a koto per-step limit is left to the design.** The
  brief deferred this. A longer in-tick limit (a koto change) conflicts with
  R2 for any step that would use it, while background actions exist today;
  the requirements constrain the outcome and leave the choice to the design.
- **Reads are bounded generously rather than tightly.** R7 trades a slower
  report of a truly missing dependency for not mistaking a busy host for a
  broken one, since the second mistake is the one this feature exists to
  remove.
