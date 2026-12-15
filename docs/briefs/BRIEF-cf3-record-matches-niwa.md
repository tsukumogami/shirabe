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

<Phase 3 will name the concrete journeys that exercise the feature.>

## Scope Boundary

<Phase 3 will record what this feature holds in and pushes out.>
