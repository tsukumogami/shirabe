---
schema: brief/v1
status: Draft
problem: |
  On a busy host, coordinate workflow steps fail because they run out of
  time, not because anything is wrong. The person running a manager re-runs
  them by hand or watches the session push commands to the background, and
  a read that never returns is killed without saying which read it was.
outcome: |
  A manager on a busy host gets through every step of a unit: a slow read
  makes a step slower and nothing more. When a read never returns, the step
  names it and holds, and once the read can succeed one prompt carries on.
---

# BRIEF: Coordinate steps survive a loaded host

## Status

Draft

## Problem Statement

A manager session running the coordinate workflow does its bookkeeping in
steps the workflow engine runs for it: reading and writing the holdings
record, asking GitHub about pull requests and checks, asking niwa about
workers, and recording what changed. The engine stops any such step after 30
seconds. The workflow was written around that limit rather than past it.
About two dozen internal time budgets, from 6 to 26 seconds, are tuned so each
step finishes under the cutoff, and where a step can't, it is split into
several "pending" visits the manager has to make in turn.

That arrangement holds on a quiet machine and breaks on a busy one, which is
where managers usually run: the same host carries the workers they dispatch.
In three measured manager runs in December 2026 a holdings read or write took
24 seconds on average, a dispatch with its bookkeeping took two to three and a
half minutes, and the sessions moved 15 coordinate commands to the background
because they ran too long. Each of those is a step the person running the
manager, or the manager itself, had to notice and re-run by hand. Nothing was
wrong with the work; the clock ran out.

The failure is worst when a read never returns at all, as when the host loses
its route to GitHub. The step is killed at the limit with the same message as
a slow step, it doesn't say which read was outstanding, and the run is left at
a point that takes more than a retry to get past. The person supervising
can't tell a busy host from a broken dependency, and can't tell when it is
safe to go on.

## User Outcome

The person who runs a manager on a shared, busy host sees it take a unit from
dispatch to the worker's removal without a step failing on time. Steps get
slower when the host is loaded, and that is the only effect. The manager
doesn't move its own commands to the background to escape a limit, and nobody
re-runs a step by hand because it was cut off.

When a step's read can't complete, because GitHub or another dependency is
unreachable, the step says which read did not return and holds there rather
than dying. Once the dependency is back, one prompt carries the run on from
where it stopped.

The people who maintain the coordinate skill stop tuning budgets to fit under
a fixed cutoff. Adding a read to a step no longer means re-measuring how much
of 30 seconds is left.

## User Journeys

### A manager works through a unit on a loaded host

An owner has a manager with five open units on a host whose load average sits
above 25, because the workers it dispatched are building and testing on the
same machine. The manager dispatches the next unit, records it, follows it,
lands its pull request and removes the worker. Each step takes longer than it
would on an idle host. None reports a timeout, none is re-run, and the owner
reads a run log with no step ended by the engine's limit.

### GitHub drops out in the middle of a step

During a step that reads pull request state, the host loses its access to
GitHub. The owner watching the manager sees the step report that the GitHub
read did not return, naming it, and the run hold at that step instead of
failing it. When access returns, the owner (or the manager's next turn) gives
one prompt and the run continues from the held step without anyone repairing
the record by hand.

### A maintainer adds a read to a step

A maintainer extending the coordinate workflow needs one more GitHub read in
an existing step. Today that means finding the step's budget, measuring what
is left under 30 seconds, and perhaps splitting the step into pending passes.
With this feature the step's time allowance fits the work it does, so the
maintainer adds the read and the step still completes under load.

## Scope Boundary

**In scope:**

- Every step of the coordinate workflow completing on a loaded host, from a
  manager's dispatch of a unit to the removal of its worker
- How long a coordinate step may run, and what decides that, including a
  change to the workflow engine if the coordinate workflow needs one
- What a step does when a read it depends on never returns: naming the read,
  holding the step, and carrying on after one prompt
- The internal time budgets and multi-pass pending visits that exist only to
  fit under the current cutoff: which stay, which change and which go
- Reads a step makes that it does not need, where removing them is what lets
  the step finish

**Out of scope:**

- Refusing or delaying new work because the host is overloaded; admission
  control on a loaded host is separate work
- Tests that fail intermittently under load
- How a manager's wait for its workers ends, which other work is redesigning
- A general way out of the workflow for a unit that ends off the listed path,
  also being designed elsewhere
- Reworking the shared helpers that count a manager's capacity, check whether
  a worker has stopped, or join workers to their records by name, which other
  work is changing at the same time
- Lowering the manager's token cost per unit, even where fewer reads would
  help it

## Open Questions

- Whether long steps should run as the engine's detached background steps, or
  under a longer per-step limit the engine would gain, or both, is for the
  PRD and design to settle.
- Whether "holds" means the step stays in place for a retry or moves to a
  named waiting state is for the PRD to define.

None of these questions block the brief.
