---
schema: brief/v1
status: Accepted
problem: |
  A coordinator retiring a worker it dispatched has no single answer to act on. The teardown pass runs its own
  inventory, then niwa destroy, then claude rm, and reads their wording; a refusal ends the pass and the template
  routes it to a person. Units that end in a report, not a merged pull request, can't be retired by the script at all.
outcome: |
  A coordinator asks niwa one question about a worker and acts on the answer alone: removed, held with the items
  named, or could not check with the failed check named. Every instance the coordinator dispatched ends removed, and
  a refusal that survives the coordinator's own push, release or stop is recorded as a defect, not handed to a person.
---

# BRIEF: Coordinator teardown question

## Status

Accepted

## Problem Statement

When a coordinator retires a worker it dispatched, it needs to know three things: is the worker gone, may its
instance be removed, and if not, why not. Today it learns this by assembling the answer itself. The teardown pass
inventories the instance with its own script, calls `niwa destroy` without `--force`, then calls `claude rm`, and
falls back to reading what each command printed. The coordinate template then routes a refusal, an incomplete pass or
a handed-over teardown to a person, as a reserved step.

That leaves four gaps. The coordinator keeps a second set of keep rules (its own inventory) beside the ones niwa
applies, so the two can disagree. A refusal ends in a person's hands even though the coordinator dispatched the
worker and can push, release by proof or end it. A worker whose result is a report, with no merged pull request,
is refused by the handoff script in both modes, so the coordinator edits the record by hand (shirabe#1270). And the
template lets a run leave its destroy step before the worker's record row is retired, which strands the run
(shirabe#2209).

niwa now answers a removal one of three ways: removed, kept because named items are held, or kept because a named
check couldn't run (niwa#1159). That answer is the thing the coordinator should act on, and nothing in the teardown
tells it so.

## User Outcome

A coordinator retires a worker by asking niwa one command and acting on its answer. When the answer is removed, the
coordinator records the unit done, including when the worker's Claude session was already removed by hand. When the
answer is held, the coordinator pushes the named work, releases a branch by proof of its merged pull request, or ends
its own worker, then asks again. When the answer is could-not-check, it asks again later. When a refusal survives
all of that, the coordinator records a defect in its own record and carries on. The owner is never asked whether to
force a removal or what may be deleted.

A coordinator may pass `--force` or `--discard-unpushed` for an instance it dispatched when it has judged the
work landed or not needed, and never for anything it didn't dispatch.

## User Journeys

1. **A finished and merged worker.** The coordinator asks niwa about a worker whose pull request merged and whose
   session has finished. niwa answers removed. The coordinator archives, records the unit done and moves on, with no
   one asked.
2. **A stopped worker with an unpushed commit.** The coordinator asks. niwa answers held and names the commit. The
   coordinator pushes it or releases the branch on its merged pull request's proof, then asks again and gets removed.
   Until then the instance stays.
3. **A worker still running.** niwa answers held because a session is live. The coordinator treats the unit as live
   and, when the work is over and the worker idle, ends the worker itself before asking again.
4. **A worker's session removed by hand.** The Claude session is gone before the teardown runs. niwa reports the
   agent entry as already gone and removes the instance. The coordinator records the unit done, not failed.
5. **An interrupted pass.** A teardown stops after the archive is taken and before removal is asked for. Run again,
   it reuses the archive and finishes.
6. **A report-only unit.** The worker ended with an issue comment and no pull request. The teardown accepts the
   comment as the handoff, and the unit retires through the same question.
7. **A refusal that survives.** The coordinator has pushed, released and ended the worker, and niwa still keeps the
   instance, or the check can't run on a retry. The coordinator records a defect and does not route it to a person.

## Scope Boundary

In:

- Naming the one niwa question the coordinator asks about a worker, and what it does on each of niwa's three
  answers: removed ends the unit as done, held leads to pushing, releasing by proof or ending the worker, and
  could-not-check leads to asking again later.
- Dropping the coordinator's own reading of what blocks a removal, unless the design shows one niwa can't give it.
- Closing every teardown route that ends with a person as a reserved step, and recording a refusal that survives
  the coordinator's own remedies as a defect.
- A finished worker whose Claude session was removed by hand counting as done.
- A teardown stopped between taking its archive and asking for removal finishing when run again.
- Retiring a unit whose result is a report, with no merged pull request, and holding the run at teardown until the
  unit's record entry is retired (the two open teardown issues named in the problem), or the design says why not.
- A test in a scratch workspace with a merged, a stopped-with-unpushed-work and a running worker.

Out:

- Changing niwa's keep rules. Its three answers are input, not something this feature redesigns.
- niwa's own work on the order of removal steps, which runs separately.
- The merge step on a base branch with no protection.
- Forcing a removal or discarding work on an instance the coordinator didn't dispatch.
- Handing any teardown outcome to the owner for a decision, including whether to force a removal.
