---
schema: design/v1
status: Draft
problem: |
  Every command in the coordinate template runs inside `koto next` under a
  30-second limit: ordinary actions can't be given more, and none of the 41
  command gates sets its own timeout. Scripts carry about two dozen budgets
  sized to that limit, a hung read dies with generic "fix it" text, and a tick
  that chains several action-and-gate states has no time ceiling at all, so on
  a loaded host steps fail or ticks outlast the agent shell's 120-second limit.
upstream: docs/prds/PRD-cf4-steps-survive-load.md
---

# DESIGN: Coordinate steps survive a loaded host

## Status

Draft

## Context and Problem Statement

The coordinate workflow is a koto template (`skills/coordinate/koto-templates/coordinate.md`)
plus about forty shell scripts under `skills/coordinate/scripts/`. Of its
states, 36 run commands: 29 through a `default_action` and 7 through gates
alone, with 41 command gates in all. None uses `background`, `timeout_secs`
or a gate `timeout`. The common shape for a check state is an action that
prints a sealed verdict token captured into a template variable, followed by
a gate (`coord-verdict.sh --capture`) that reads the verdict back out of the
session log and routes on it.

koto gives that shape three time limits, and the coordinate scripts are
written around all of them:

- An ordinary action runs in-tick for at most 30 seconds. The literal sits
  at `src/cli/mod.rs:9331` in koto, and the compiler refuses `timeout_secs`
  without `background: true`.
- A command gate runs in-tick for its `timeout`, 30 seconds when unset, with
  no upper cap. A state's gates run one after another.
- A tick has no limit. `koto next` walks every auto-advancing state in a
  chain, running each one's action and gates, so `start`, `start_posture`
  and `record_find` together can hold one tick for three minutes on a busy
  host without any single command breaking its own limit.

The scripts fit inside the first two by budgeting: a 24-second board
deadline with 10-second runs and retry waits of 2, 5 and 10 seconds; a
26-second report deadline; a reconcile cutoff of 20 seconds with reads ending
at 24; a teardown scan of 6 seconds per fetch and 24 in total; cut-capture
reads of 5, 3 and 20 seconds; and more. 24 constants exist only for this,
seven script comments state the 30-second invariant, and some environment
overrides can only lower a value (`BOARD_DEADLINE_SECS` from 1 to 24). Where
a step couldn't fit, it was split into multi-visit pending passes (the
reconcile pass's `pending:<seq>:<n>:<sha>` protocol). On a loaded host these
budgets run out: a holdings read alone averaged 24 seconds in measured runs,
and the teardown scan turns an exhausted budget into an error verdict for a
person.

A hung read has no distinct report. Every action shares one generic fallback
("fix the cause and tick again"), a gate killed at its limit exits -1, which
no transition matches, and only the reconcile pass names the read it was
waiting on.

The PRD sets what this design must meet. Every state that runs a command has
to complete on a host held between load average 25 and 35 when its
dependencies answer, with no koto `timed_out`, no gate exit -1, no
budget-exhausted failure and no unmatched exit code on a unit's path from
dispatch to worker removal. Every `koto next` has to return within 90 seconds
across its whole chain, including a tick on which a read is held, and every
command the directives give the manager (dispatching, merging, destroying a
worker, writing the holdings record) has to return within 90 seconds or
return at once and be collected later. Each external read (GitHub, niwa, the
holdings record, the koto session store) needs a bound of at least three
times its loaded median and never less than 60 seconds; a read past its bound
is named in the directive, koto reports a condition to wait on rather than a
corrective one, the step stays where it is with no partial holdings write,
and the next evidence-free tick after the dependency recovers carries the run
on. Budgets that exist only for 30 seconds go or are re-derived, capped
overrides accept the new bound, pending passes that exist only for the limit
retire, and no step makes an unused or repeated read. If the design relies
on background runs, a manager on a host without them says so and stops at
start; if it changes koto, shirabe's minimum koto version rises with it. A
static test must prove every auto-advance chain's in-tick bound stays under 90
seconds, and the shared capacity-count, stopped-check and name-join helpers
and the waiting state's transitions must not change shape.

## Decision Drivers

- **The tick bound is the binding constraint.** A 90-second ceiling on a
  whole `koto next` rules out any answer that only raises per-command limits
  in-tick: a 60-second read floor means even two in-tick reads in a chain
  would break it.
- **A hold must be temporal and named.** koto's vocabulary decides how an
  agent reacts: `corrective` tells it to fix something, `temporal` tells it to
  wait. The PRD needs the second, carrying the name of the read.
- **Ship on released koto where it is enough.** A koto change is allowed, but
  each one means a koto release and a minimum-version bump before shirabe can
  rely on it, and it changes the engine every other template runs on.
- **Leave the shared helpers' logic alone.** `dispatch-common.sh`,
  `state-common.sh` and `pick-facts.sh` (cap counting, the stopped check, the
  name join) may only see time bounds and late-read reporting change.
- **Keep the verdict-token routing.** The action-prints-a-token,
  gate-reads-the-token shape is how every check state routes today; a design
  that preserves it changes far fewer transitions.
- **Atomic holdings writes.** A hold that interrupts a write must leave the
  record whole, which the existing write path (`state-confirm.sh` and
  `holding-recorded.sh`) must be checked against.
- **Platform reach.** koto background runs work only on Linux and macOS and
  can be disabled per host in `~/.koto/config.toml`.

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
