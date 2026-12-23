---
schema: brief/v1
status: Accepted
problem: |
  A coordinate manager records a unit as ended and then leaves its worker's
  koto run unfinished, because nothing in the skill closes it. A manager that
  cancels the run by hand is held for the owner, a removal niwa refuses never
  reaches the next report, and the record keeps showing the unit as executing.
outcome: |
  Once a unit is recorded as ended, its worker's run is closed, by the worker
  when it is alive and by the manager when it is gone, and niwa is asked to
  remove the worker. A removal niwa refuses is a finding in the next report,
  the slot is free, and the record says what state each unit is in.
---

# BRIEF: Closing a Worker's Run After Its Unit Ends

## Status

Accepted

## Problem Statement

`/shirabe:coordinate` runs a manager session that dispatches one worker per
unit, waits for it, lands its pull request and retires the worker. A worker
is another Claude Code session in its own niwa instance, and its work runs
as a koto workflow run of its own (`/work-on`, `/scope`, `/execute` or
`/deliver`), usually bound to a request leg the manager reads the result
from.

Since v0.68.0 a manager can record a unit as ended whichever way it ended:
landed on the listed path, or closed off it through the `off-path` event.
What happens to the worker after that record is where the skill stops short.

Nothing closes the worker's koto run. A worker that finished answered its
leg and its run is at an end state. A worker that stopped partway, was
abandoned, or whose unit was closed under it leaves a run that koto still
lists as unfinished. The teardown pass copies that run into its archive and
closes nothing. niwa then refuses to remove the instance while the run is
unfinished, and names `koto cancel` as the way to release it.

A manager that takes niwa's advice is punished for it
([#2912](https://github.com/tsukumogami/shirabe/issues/2912)). The cancel
resolves the worker's request leg with a failure that koto stamps as
promoted by the manager's session. The manager's own leg check reads that
as a result of unconfirmed origin and moves to a hold whose only ways on
are the owner's accept or refuse. Every other unit waits behind a question
about a result that carries no work.

The skill also tells a manager never to run a cancel verb against a session
its run didn't open, and a worker opens its own run. So the one step that
would let the removal through is both forbidden in the text and, when taken
anyway, stops the run.

When a removal can't finish, the manager has no way to say so and move on.
The teardown pass writes a `Teardown kept` or `Teardown held` entry to the
record, but nothing puts it in the manager's next report to the session
above it. A teardown whose stop a workspace hook refuses leaves the run
sitting at the teardown step with no route out
([#2824](https://github.com/tsukumogami/shirabe/issues/2824)).

Last, the record misreports units around these endings. A sandbox check on
0.75.0 found three cases:

- A worker removed while its pull request was still open stopped counting
  against the cap, but its unit kept reading as executing, and the reason
  appeared only in a work note after a person explained it
  ([#2957](https://github.com/tsukumogami/shirabe/issues/2957)).
- A unit landed through the off-path exit also kept reading as executing,
  and the manager first filed the hand merge as an ordinary one although
  its own facts already named the off-path route
  ([#2958](https://github.com/tsukumogami/shirabe/issues/2958)).
- A person who told the manager a unit was handled outside the run got the
  words recorded and the unit left open, with nothing saying what was
  missing: every pull request closed, and a recorded decision naming the
  unit ([#2959](https://github.com/tsukumogami/shirabe/issues/2959)).

## User Outcome

A manager that has recorded a unit as ended finishes with its worker
without anybody typing a koto, niwa or claude command.

A worker that is still alive is told its unit is over and closes its own
run, which ends at one of its workflow's own end states. A worker whose
session is gone has its run cancelled by the manager, after the archive is
written, and that cancel never puts a question to the owner or holds the
other units. Reading koto afterwards tells the two cases apart: only the
worker that was gone shows a cancelled run.

niwa is then asked to remove the worker. When it does, the unit's row leaves
the record. When it refuses, the manager keeps niwa's reason in the record,
carries it as a finding in its next report to the session or person above
it, asks nobody anything, and dispatches its next unit into the free slot.

The record a person reads agrees with what happened. A unit whose worker is
gone reads as waiting, with the reason. A landed unit reads as landed. A
person who asks for a unit to be treated as handled outside the run and
can't have it yet is told what is missing and how to supply it.

## User Journeys

**A worker that is gone.** A reviewer ends a worker's session while its
koto run is partway, with nothing unpushed, tells the manager the unit is
over and prompts it once. The manager records the unit as ended, archives
the worker, cancels the worker's run and asks niwa to remove it. Afterwards
koto lists the run as cancelled with its log still readable, niwa lists
neither the session nor the instance, and the manager is back at its
waiting state with no question raised.

**A worker that is alive.** The reviewer leaves another worker running with
its run partway and tells the manager the unit is over. The manager tells
the worker, and the worker ends its own run at one of its workflow's end
states. koto shows that run finished, not cancelled. The manager then
retires the worker as it would any finished one.

**A removal niwa refuses, under a manager another session dispatched.** The
reviewer makes a teardown fail. The manager records niwa's reason, and its
next report to the session above it carries the item with that reason. No
question goes to a person, and the manager starts its next unit without an
answer.

**A removal niwa refuses because of unique work.** The reviewer puts a file
in a worker's instance that exists nowhere else. The instance stays on
disk, the record shows niwa's reason, the worker stops counting against the
cap, and the manager dispatches its next unit.

**A worker removed while its pull request is open.** The reviewer removes a
worker's instance while its unit has an open draft, and prompts the manager
once. The exit stays closed because the pull request is open. The record
now says the worker is gone, why the unit waits and what would end it,
without the reviewer explaining anything.

**A unit handled outside the run.** The owner of the run tells the manager
they are taking a unit over by hand. When the unit can be closed, the
manager closes it and the record carries the reason and who gave it. When
it can't, the manager says what is missing, in terms the owner can act on.

## Scope Boundary

**In:**

- Closing the worker's koto run once its unit is recorded as ended: the
  worker's own close first, the manager's cancel for a worker that is gone
  or can't, and where in the teardown it happens.
- What a manager's own cancel does to the result the manager was waiting
  for from that worker, so that it resolves
  [#2912](https://github.com/tsukumogami/shirabe/issues/2912).
- The wording of the skill's rule against cancelling a session the run
  didn't open, amended for a worker the manager dispatched.
- A removal niwa refuses, or a stop a hook refuses: the record entry, the
  finding in the next report, the freed slot and the next dispatch.
- What the record shows for a unit whose worker is gone, for a unit landed
  off the listed path, and what a person is told when a unit can't yet be
  treated as handled outside the run.
- A sandbox check for each of these that a reviewer can run without reading
  the code.

**Out:**

- Changes to niwa or koto. Where one of them has to change for an outcome
  above to hold, the requirements name the change as a dependency.
- Forcing a removal niwa refuses. The manager records the reason and moves
  on; a forced removal is not a step of the workflow.
- A unit scoped alone whose scoping pull request merges last
  ([#2755](https://github.com/tsukumogami/shirabe/issues/2755)). That unit
  hasn't ended, so what it needs is a way on to its execution.
- The count of landing records against merges over a long live run. That is
  a measurement of a running manager, not a behavior to design.
- The off-path exit's own rules: which facts decide an outcome, and the
  refusal of a unit with an open pull request. They stay as released.
- Retiring the older per-case routes that the exit and
  this work make redundant.

## References

- `docs/prds/PRD-cf2-off-path-exit.md` and
  `docs/designs/current/DESIGN-cf2-off-path-exit.md`: the exit this work
  continues from.
- `docs/designs/current/DESIGN-coordinator-teardown-question.md`: how the
  teardown pass asks niwa and what it does with the answer.
- `skills/coordinate/references/teardown-agent.md`: what the pass runs
  today.
