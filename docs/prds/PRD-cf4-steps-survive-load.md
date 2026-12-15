---
schema: prd/v1
status: Draft
problem: |
  A manager running the coordinate workflow on a busy host has its steps
  killed by koto's fixed 30-second action limit. The template is built to
  squeeze under that limit, with about two dozen internal budgets and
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
upstream: docs/briefs/BRIEF-cf4-steps-survive-load.md
---

# PRD: Coordinate steps survive a loaded host

## Status

Draft

## Problem Statement

A manager session running the coordinate workflow (the `coordinate` skill and
its koto template) does its bookkeeping in steps koto runs for it: reading and
writing the holdings record, asking GitHub about pull requests, checks and
issues, asking niwa about workers, and reading the koto session log. koto
kills an ordinary action at 30 seconds, and a command gate at 30 seconds
unless the gate sets its own timeout. The template uses neither koto's
background actions nor gate timeouts. It has 36 states that run commands (29
actions and 41 command gates), and every one of them runs under that fixed
limit.

The workflow was written to fit under the limit rather than past it. Of the 36
time budgets in its scripts, 24 exist only to finish inside 30 seconds (a
24-second board deadline, a 26-second report deadline, a 20-second reconcile
cutoff, a 24-second teardown scan and others), and where a step can't fit,
it is split into several "pending" visits the manager has to make in turn.
Most of the actions a unit passes through have no budget of their own at all
and are bounded only by the kill.

That holds on a quiet machine and breaks on a busy one, which is where
managers run: the same host carries the workers they dispatch. In three
measured manager runs in December 2026 a holdings read or write took 24
seconds on average, a dispatch with its bookkeeping took two to three and a
half minutes, and the sessions moved 15 coordinate commands to the background
because they ran too long. Each was a step someone had to notice and re-run.
On the teardown path a scan that runs out of its budget becomes an error
verdict handed to a person, so a busy host turns a finished worker into an
owner's question.

When a read never returns, as when the host loses its route to GitHub, the
step is killed with the same generic "fix the cause and tick again" text as a
slow step. Only the reconcile pass names the read it was waiting on; a gate
that times out comes back as an exit code no transition matches, and the name
of the read is lost in stderr everywhere else. The supervising owner can't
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

## Requirements

### Functional

- **R1. Steps complete under load.** Every state in the coordinate template
  that runs a command (an action or a command gate) completes on a host at
  load average 25 or more when its dependencies answer. No step on a unit's
  path from dispatch to worker removal ends in a koto timeout, an action
  failure caused by a budget running out, or an unmatched gate exit code.
- **R2. Bounded tick.** Every `koto next` on a coordinate session returns
  within 90 seconds of wall time on a host at load average 25 or more,
  across the whole auto-advance chain of that tick. Work that can't fit runs
  outside the tick (koto reports it running and the manager ticks again)
  rather than lengthening it.
- **R3. Bounded manager commands.** Every command the coordinate directives
  or its skill tell the manager to run in its own shell (dispatching a
  worker, merging, destroying a worker, recording to the holdings record)
  returns within 90 seconds on a host at load average 25 or more, or is
  started in a form that returns at once and is collected by a later step.
- **R4. A read that never returns is named.** Each external read a step makes
  (GitHub, niwa, the koto session store or the holdings record) has a bound.
  When a read passes its bound, the step reports which dependency did not
  answer and what was being read (for example, the pull request whose checks
  were being listed), in the response the manager receives from that tick.
- **R5. The step holds.** A step whose read did not return stays in the same
  state, reported to the manager as something to wait on rather than
  something to fix. It writes no partial change to the holdings record, and
  it doesn't move the run to the waiting state or to the owner's surface on
  that ground alone.
- **R6. One prompt resumes.** Once the dependency answers again, one prompt
  to the manager, which ticks with no evidence, carries the run on from the
  held step. Resuming needs no override, no evidence, no edit of the
  holdings record and no re-run of an earlier step.
- **R7. Slow is not missing.** A read's bound is long enough that a read
  which is only slow on a host at load average 25 or more completes inside
  it. Only a read that passes the bound is treated as not returned.
- **R8. Budgets follow the step's real limit.** Every time budget whose only
  purpose is to finish inside koto's 30-second limit is removed or
  re-derived from the limit the step runs under after this change. No script
  comment or directive gives the 30-second action limit as the reason for a
  budget. An environment override that could only lower a constant beneath
  a 30-second-derived cap no longer carries that cap.
- **R9. Pending passes go where they exist only for the limit.** A
  multi-visit "pending" protocol that exists only because a step couldn't
  finish in 30 seconds is retired, or kept only as a fallback that a step on
  a host at load average 25 or more doesn't reach. A pass that waits for
  something real (a niwa listing re-read after a delay, a worker's answer)
  stays.
- **R10. Reads that do no work go.** The design lists each step's external
  reads on the unit path. A read whose result the step doesn't use, or
  already holds from earlier in the same visit, is removed.
- **R11. Host prerequisites are checked up front.** If the change relies on
  koto background runs and the host has them disabled or unsupported, the
  manager says so when it starts, naming the setting, before it touches any
  unit.
- **R12. koto changes ship with a floor.** If the design needs a koto change,
  it lands in the koto repository first and shirabe raises its minimum koto
  version in the same change that starts relying on it.

### Non-Functional

- **R13. Tested without a loaded host.** The repository's tests cover R4 to
  R6 with a stand-in GitHub that never answers, and R2 with a check of the
  template's per-tick bound, so the behavior is checked in CI rather than
  only on a loaded machine.
- **R14. Concurrent work is left alone.** The change doesn't restructure the
  shared helpers that count a manager's capacity, check whether a worker has
  stopped, or join workers to their records by name, and doesn't change how
  the manager's waiting state ends. Where it touches a script those helpers
  live in, it changes only time bounds and how a late read is reported.

## Acceptance Criteria

- [ ] In a sandbox workspace on a host held at load average 25 or more, a
      manager with five open units takes one unit from dispatch to worker
      removal, and no step reports a timeout (R1).
- [ ] In the same run, the session log shows no coordinate command moved to
      the background by the session for running too long, and every
      `koto next` returned within 90 seconds (R2, R3).
- [ ] With the host's access to GitHub blocked during a step that reads it,
      the tick's response names GitHub and the read that did not return, and
      the session stays in that state (R4, R5).
- [ ] While GitHub is blocked, repeated ticks keep the session in the held
      state and the holdings record is byte-for-byte unchanged (R5).
- [ ] After access is restored, one prompt to the manager advances the run
      past the held step with no override, evidence or record edit (R6).
- [ ] A read that takes longer than the old budget but less than its new
      bound completes and the step advances, rather than being reported as
      not returned (R7).
- [ ] No coordinate script or template directive names koto's 30-second
      action limit as the reason for a budget, and each remaining time
      constant's comment says what it bounds (R8).
- [ ] On a host at load average 25 or more, the reconcile pass, the board
      check and the cut capture finish in one visit, without a pending
      re-visit caused by a budget (R9).
- [ ] The design lists each unit-path step's external reads, and every read
      it marks removable is gone from the scripts (R10).
- [ ] With koto background runs disabled on the host (if the design uses
      them), the manager's start reports the setting and stops before any
      unit work (R11).
- [ ] If koto changed, shirabe's minimum koto version is the release that
      carries the change, in the same pull request that relies on it (R12).
- [ ] A test with a stand-in GitHub that never answers shows a held, named
      step that resumes on the next tick once the stand-in answers, and a
      test fails if a template state's bounds could let one tick exceed 90
      seconds (R13).
- [ ] The diff to the capacity-count, stopped-check and name-join helpers is
      limited to time bounds and late-read reporting, and the waiting state's
      transitions are unchanged (R14).

## Out of Scope

- Refusing or delaying new work because the host is overloaded; admission
  control on a loaded host is separate work.
- Tests that fail intermittently under load.
- How a manager's wait for its workers ends, which other work is
  redesigning.
- A general way out of the workflow for a unit that ends off the listed
  path, also being designed elsewhere.
- Reworking the shared helpers that count a manager's capacity, check whether
  a worker has stopped, or join workers to their records by name.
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
  state, which other work owns. A move to the owner's surface on time alone
  was rejected for the same reason.
- **Background runs or a koto per-step limit is left to the design.** The
  brief deferred this. A longer in-tick limit (a koto change) conflicts with
  R2 for any step that would use it, while background actions exist today;
  the requirements constrain the outcome and leave the choice to the design.
- **Reads are bounded generously rather than tightly.** R7 trades a slower
  report of a truly missing dependency for not mistaking a busy host for a
  broken one, since the second mistake is the one this feature exists to
  remove.
