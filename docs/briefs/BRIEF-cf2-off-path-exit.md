---
schema: brief/v1
status: Accepted
problem: |
  When a coordinate unit ends some way the workflow doesn't list (a pull
  request merged by hand, a worker removed, no pull request, several), the
  manager can't record it in the run. The step blocks with no override, so
  managers work beside the workflow or ask the owner to type a koto command.
outcome: |
  A manager whose unit ended off the listed path records what happened, with
  the evidence and, when a person decided, who and why, and the run moves on
  in one step. Nobody types a koto command, nothing happens outside the
  workflow, and an open pull request is never recorded as landed.
---

# BRIEF: Off-Path Exit for a Coordinate Unit

## Status

Accepted

## Problem Statement

A manager running `/shirabe:coordinate` walks each unit through a fixed path:
dispatch, wait, check, review, merge, record the landing, retire the worker.
Every check state runs a script that prints one verdict word, and each word
routes one case. The cases the template knows about each got their own word
and route after someone hit them: a pull request merged outside the loop, a
worker that vanished, a unit with several pull requests, a unit with none. A
case nobody has listed yet prints a word the state doesn't accept, and the
state stays blocked. Every gate in the template is non-overridable, so there
is no evidence the manager can submit to get past it.

Managers have adapted, and the adaptation is the problem. In the runs measured
from 2026-12-12 to 2026-12-15 (UTC), three managers made 56 merges and recorded 26
landings. In one of them, 23 of 41 merges ran while the workflow sat in its
waiting or picking step, and most worker teardowns were done by hand from the
waiting step. The work happens beside the workflow, so its record of which
units landed is wrong by construction, and anything that reads that record
inherits the error. When a manager can't work around a blocked step, the only
way out today is an owner-typed directed transition: issue #2634 is a run that
sat stuck for over two hours until the owner typed a `koto next --to` command
by hand, with nothing recording why the jump happened or what it skipped.

Adding one more verdict word per new case doesn't close this. There are
already about 70 of them, and the next unlisted case will wedge the same way.

## User Outcome

A manager that finds one of its units ended somewhere the workflow didn't
expect can say so and keep going. It records what happened to the unit (the
merge it found, the worker that's gone, the reason it was handled elsewhere),
the run moves to whatever comes next for that unit, and the record reads the
same as one the listed path would have written. Where a person decided the
case, the record names who and on what grounds, in the same shape the
workspace already uses for who made a decision and on what authority.

The owner stops being the escape hatch. Nobody types a koto command to free a
run, and nobody has to merge or tear down beside the workflow because it had
no route. What the exit won't do matters as much: a unit whose pull request
is still open and unmerged is never recorded as landed, and the refusal names
that pull request so the manager knows what's still in flight.

## User Journeys

### A manager finds a pull request merged by hand

A manager sits in its waiting step. Someone merges one of its workers' pull
requests on GitHub directly. The next time the manager is prompted, it finds
the merge, records the unit as landed with that merge, and goes on to retire
the worker. No step stays blocked waiting for a merge the manager was
supposed to make itself.

### A manager finds its worker's instance gone

A worker's niwa instance is removed while its unit is still open. When the
manager is next prompted it records that the unit ended, with the reason,
and the worker stops counting against the manager's cap. The manager
doesn't need a teardown route that expects a live worker.

### The owner tells the manager a unit was handled outside the run

The owner (or the coordinator above) hits a situation the workflow has no
name for and tells the manager to treat the unit as handled outside the run.
The manager records the unit closed with the reason and who gave the
instruction, and the run continues. Nobody types a directed koto transition.

### A unit with no pull request, or with several

A unit's work produced no pull request (a verdict-only investigation), or it
produced two. The manager closes the unit with what it actually produced,
without the workflow insisting on exactly one pull request first.

### Someone asks to close a unit whose pull request is still open

The owner, or the manager by mistake, asks to treat a unit as landed while
its pull request is open and unmerged. The manager refuses, names the open
pull request, and the unit stays open.

## Scope Boundary

**In scope:**

- One general way to close a unit that ended off the listed path, usable for
  the cases above and for ones nobody has listed yet.
- What the record keeps about a unit closed that way, so a reader can tell
  it from one that walked the listed path and can see what was found or who
  decided.
- The refusal to treat an open, unmerged pull request as landed.
- Which of today's per-case verdict words and routes the exit makes
  redundant, and whether the per-unit path gets shorter as a result.
- The coordinate template states and scripts the exit touches, named so it
  can be built beside other work on the same template.

**Out of scope:**

- The teardown pass itself, and why a finished worker's koto session reads
  as running. Other work owns both; this exit hands a closed unit to the
  existing teardown step.
- A new kind of authority. Who may close a unit off the listed path, and on
  what authority, follows the workspace's existing record of who made a
  decision and on what authority. Grants, gates and posture belong to that
  work too.
- How a manager's wait ends on the event it waits for, keeping the
  manager's record of workers in step with niwa (cap counting, the stopped
  check, the name join), and moving template states to background actions
  to get past koto's 30-second limit. Each is a separate unit running at
  the same time.
- Building it. This brief and the documents after it scope the exit; the
  implementation is a later unit.
