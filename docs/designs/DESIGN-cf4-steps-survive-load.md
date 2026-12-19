---
schema: design/v1
status: Draft
problem: |
  Every command in the coordinate template runs inside `koto next`, and all
  but three of its 99 run under a 30-second limit: an ordinary action can't be
  given more, and 55 of the 58 command gates don't ask for it. Scripts carry
  about two dozen budgets sized to that limit, a hung read dies with generic
  "fix it" text, and a tick that chains several action-and-gate states has no
  time ceiling at all, so on a loaded host steps fail or ticks outlast the
  agent shell's 120-second limit.
upstream: docs/prds/PRD-cf4-steps-survive-load.md
---

# DESIGN: Coordinate steps survive a loaded host

## Status

Draft

## Context and Problem Statement

The coordinate workflow is a koto template (`skills/coordinate/koto-templates/coordinate.md`)
plus about a hundred shell scripts under `skills/coordinate/scripts/`. Of its
states, 52 run commands: 41 through a `default_action` and 11 through gates
alone, with 58 command gates in all. None uses `background` or
`timeout_secs`; three gates, the ones that check and write a unit's claim, set
`timeout: 60`. The common shape for a check state is an action that prints a
sealed verdict token captured into a template variable, followed by a gate
(`coord-verdict.sh --capture`, 41 of the 58) that reads the verdict back out
of the session log and routes on it.

koto gives that shape three time limits, and the coordinate scripts are
written around all of them:

- An ordinary action runs in-tick for at most 30 seconds. The literal sits
  at `src/cli/mod.rs:9575` in koto 0.58.0, and the compiler refuses
  `timeout_secs` without `background: true`.
- A command gate runs in-tick for its `timeout`, 30 seconds when unset, with
  no upper cap. A state's gates run one after another.
- A tick has no limit. `koto next` walks every auto-advancing state in a
  chain, running each one's action and gates, so `start`, `start_posture`
  and `record_find` together can hold one tick for three minutes without any
  single command breaking its own limit. The longest chain in the logs
  described below took 48.8 seconds.

The scripts fit inside the first two by budgeting: a 24-second board
deadline with 10-second runs; a 26-second report deadline; a reconcile cutoff
of 20 seconds; cut-capture reads of 5, 12 and 20 seconds; need checks of 8
within 24; and more. About two dozen constants exist only for this, about
twenty script comments give the 30-second limit as the reason, and some
environment overrides can only lower a value (`BOARD_DEADLINE_SECS` from 1 to
24). Where a step couldn't fit, it was split into multi-visit pending passes
(the reconcile pass's `pending:<seq>:<n>:<sha>` protocol).

One read is not slow. On a manager's host at a load average between 35 and
46, measured on 19 December 2026, a read of one koto context key took 0.4
seconds at the median, a `gh` read 0.4 to 0.5 and `niwa list --json` 0.26.
Steps are slow because they make many: reading the whole holdings record takes
about a dozen koto calls and took 5.7 seconds, and the manager runs measured
between 12 and 15 December averaged 24 seconds for it. The koto logs of seven
manager sessions on that host between 12 and 19 December put a tick's chain at
4 to 10 seconds at the median. The tail is what breaks: in the busiest session
the step that picks the next unit (`pick_facts`) took 10.8 seconds at the
median and 20 at the 90th percentile, was killed at 30 seconds seven times, and
finished between 29.7 and 31.6 seconds four more times. So most steps fit in a
tick, a tail doesn't, and which step lands in the tail depends on the host.

A hung read has no distinct report. Every action has a generic fallback ("fix
the cause and tick again"), a gate killed at its limit exits -1, which no
transition matches, and only the reconcile pass names the read it was waiting
on. Reads that have a bound have a short one (8 to 24 seconds, shared), and
many have none: the holdings record, the session log, and the GitHub reads in
`pick_facts`, `report_link`, `verified_confirm` and `quiet_check` are bounded
only by the kill.

The kill itself does harm in a few places, because a script that is cut between
two writes can't always be run again. A dispatch cut after it records the
worker and before it writes the worker's ids leaves a result that is later
handed to a person as unrecognised; `teardown-defect.sh` cut before its entry
says the entry exists; a teardown pass cut between the removal and its result
refuses to run again.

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
seconds. The shared capacity-count, stopped-check and name-join helpers may be
edited with small changes, and the waiting state's transitions must not change.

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
- **Keep edits to shared helpers small.** `dispatch-common.sh`,
  `state-common.sh` and `pick-facts.sh` (cap counting, the stopped check, the
  name join) may change their time bounds, their reporting and how often they
  read. What they decide stays as it is.
- **A cut script can't always be repeated.** Not cutting the work is worth more
  than cutting it cleanly, and reads belong before writes where a script can be
  reordered.
- **Keep the verdict-token routing.** The action-prints-a-token,
  gate-reads-the-token shape is how every check state routes today; a design
  that preserves it changes far fewer transitions.
- **Atomic holdings writes.** A hold that interrupts a write must leave the
  record whole, which the existing write path (`state-write-core.sh`) must be
  checked against.
- **A quiet host shouldn't pay.** Most ticks finish a chain of several states in
  under ten seconds today. A design that makes every state cost another manager
  turn fixes the tail by slowing the rest.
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
