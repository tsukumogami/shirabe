---
schema: brief/v1
status: Draft
problem: |
  A /coordinate manager keeps its own copy of which workers it has running and
  which branch and pull request each unit has, and that copy drifts from what
  niwa and GitHub report: a worker niwa removed keeps holding a cap slot, and two
  workers whose names share a long prefix are mistaken for each other.
outcome: |
  The manager's count of active workers, and each unit's worker, branch and pull
  request, agree with niwa and GitHub at every step. A worker that is gone frees
  its slot on the next prompt with nobody telling the record, and similar names
  never cross.
---

# BRIEF: The coordinator's record matches niwa and GitHub

## Status

Draft

## Problem Statement

A `/coordinate` manager hands units of work to workers that niwa dispatches,
each in its own instance, and it keeps a record of what it handed out: which
worker holds which unit, how many workers are active against its cap, and the
branch and pull request each unit is on. Every decision the manager makes reads
that record. Whether it may dispatch the next unit depends on the active count;
where a worker's report lands depends on which unit the record says that worker
holds; what the progress table shows a person depends on the branches and pull
requests the record carries.

The record isn't kept in step with the things it describes. niwa is what knows
whether a worker's instance still exists, and GitHub is what knows a unit's
branch and pull request, but the manager learns of changes in either only when
something tells it. When a worker is removed with niwa, nothing does: the path
that used to report a reaped instance back to the record is gone, and the
manager counts a worker as active until it sees that worker's Claude job
finish. A worker removed outright has no job to see, so it holds its cap slot
forever. In measured runs one manager sat at its cap for about seven and a half
hours with no live worker behind the slot it was waiting on (shirabe#2664), and
another reported a holding out of step with its worker about 23 times over a few
days.

The record also matches a worker to its unit by a shortened form of the topic,
lowercased and cut to the first 40 characters, copied from the way niwa shortens
a dispatch slug. Two topics that share their first 40 characters therefore match
either worker, and a report from one can land on the other's unit. Topic names
in a long roadmap grow long and share prefixes, so this isn't a corner case.

## User Outcome

The manager running a roadmap, and the person who reads its progress, see the
same workers, branches and pull requests that niwa and GitHub show, at every
step of the run. When a worker is removed, the manager notices on its next
prompt because niwa no longer lists it, frees the slot, and dispatches the next
unit; nobody has to tell the record by hand, and nobody has to find the stall
hours later.

Each worker's report reaches the unit that worker holds, however long and
however similar the topic names in the roadmap are. A person comparing the
progress table with `niwa list` and with GitHub finds the same rows, the same
workers and the same branches and pull requests, so the table can be trusted
without a cross-check.

## User Journeys

### A removed worker frees its slot

A manager is at its cap of active workers, with more units waiting. The person
running the workspace removes one of those workers with niwa, because it was
stuck or no longer needed, and says nothing to the manager. On its next prompt
the manager sees that niwa no longer lists the worker, stops counting it as
active, and dispatches the next waiting unit. The slot is free within one step,
not hours later and not after someone notices the stall.

### Two workers with nearly the same name

A roadmap has two units whose topics begin with the same long phrase and differ
only in their last words, and the manager dispatches both. Each worker finishes
and reports. Each report lands on the unit its own worker holds, the other unit
is left alone, and the progress table shows two separate rows with their own
workers.

### Reading the progress table mid-run

Partway through a run, a person opens the manager's progress table and checks it
against `niwa list` and against the pull requests on GitHub. Every worker the
table names is one niwa lists as this manager's, no worker niwa lists as the
manager's is missing, and each row's branch and pull request are the ones GitHub
shows for that unit, including a pull request a worker opened or replaced since
the manager last heard from it.

### A manager picks up a run it didn't start

A manager restarts after a crash, or a successor takes over the run. Before it
dispatches anything, its view of the run's workers, branches and pull requests
comes from niwa and GitHub as they stand, so workers that disappeared while no
manager was watching don't hold slots and nobody has to correct the record by
hand first.

## Scope Boundary

**In scope:**

- How the manager decides which workers count against its cap, including a
  worker whose instance niwa no longer lists.
- How the manager matches a unit to the worker holding it, and a worker's report
  to its unit, so that topics sharing a long prefix stay apart.
- Where each unit's branch and pull request come from when the manager acts on
  them or shows them in its progress table.
- The same view for a manager that restarts or takes over a run.

**Out of scope:**

- Why a finished worker's koto session can still read as running. That is a
  separate fault in how a worker's end is recorded, and other work owns it.
- The teardown pass that removes a finished worker's instance. This feature
  makes the manager notice a removal, not perform one.
- A general way out for units that ended somewhere other than the expected
  path, such as a worker that stopped without reporting. That is a separate
  design.
- How a manager's wait ends when the event it waits for arrives. The manager
  still checks on its own prompts here; waking it early is other work.
- Changes to niwa. Its listing already reports each dispatched instance's
  identity and the session that dispatched it, so the work is on the
  coordinator's side.
