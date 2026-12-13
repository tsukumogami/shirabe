---
schema: design/v1
status: Draft
problem: |
  No shirabe skill reads or writes an issue's assignee. The manager's only
  take-check is a prose instruction to read an issue's timeline for closing
  pull requests, `/work-on` starts any issue it is handed, and nothing changes
  on GitHub when a session takes, finishes or drops a unit. The manager, the
  worker and `/work-on` each need one shared, scripted reading of a unit's
  issue against the session's login, a take that assigns before any work
  exists and is confirmed by a read-back, a hand-back on the clean endings,
  and a status that names units held elsewhere and those gone silent.
upstream: docs/prds/PRD-assignment-take-release.md
---

# DESIGN: Taking and releasing a unit by assignment

## Status

Draft

## Context and Problem Statement

A roadmap is driven by a manager session (`/coordinate`), which runs a koto
workflow (`skills/coordinate/koto-templates/coordinate.md`) and dispatches
worker sessions to milestones through `dispatch-worker.sh`. A worker, or a
person, runs `/work-on` on one issue, and `/execute` runs a plan's issues
through `/work-on`. Earlier work gives every roadmap and every milestone its
own GitHub issue, and makes each unit the manager picks carry that issue.

Today none of those paths reads an assignee. The manager's pick facts
(`skills/coordinate/scripts/pick-facts.sh`) read the roadmap's features,
their dependencies and the run's own holdings; the only check against other
actors is a paragraph in `skills/coordinate/references/loop.md` ("Before
Dispatching an Issue") telling the agent to read the issue's timeline for a
pull request that closes it. That read is prose, runs after the pick, and
sees only pushed work. `/work-on`'s input resolution (`skills/work-on/SKILL.md`,
Input Resolution and Handling Blocking Labels) reads labels and stops on a
blocking one; it has no decline path for a unit someone else holds.

The PRD asks for the assignee to become the one signal every actor reads, so
the technical problem has five parts:

- **One reading.** Every skill must reduce an issue to the same five states
  against its own login: `done` (closed, or a merged pull request closes it),
  `contested` (assigned to its login and to another account), `own` (assigned
  to its login only), `held` (assigned to others only) and `free` (no
  assignee). For an unassigned open issue, an open closing pull request by
  another account reads `held` by its author, one by its own login reads
  `free`, and closed unmerged ones are ignored; an assignee always decides
  before any pull request. The timeline read in `loop.md` has to become part
  of this reading so the manager makes one read per unit, not two. A failed
  read is never `free`.
- **A take that can't silently fail.** A take adds the session's login as
  assignee before any branch, file, dispatch or pull request exists, and
  makes no write when the unit is already `own`. GitHub drops an assignee who
  lacks access without an error, and two takers can both succeed, so a take is
  confirmed by reading the issue back: login missing means the take fails
  with a way forward; another account beside it means the session removes its
  own login and declines. This write is outward, so it can't be a hidden side
  effect of a read script.
- **Placement in three workflows.** The manager takes the roadmap's issue
  when it starts driving the roadmap and each milestone's issue before it
  launches a worker, scoping-ahead included; the worker runs under the
  manager's login, so the assignment already names it. `/work-on` handed an
  issue takes it before its branch. `/execute` reads each plan issue before
  its work starts, skips any that reads `held`, `contested` or `done`, and
  assigns none. A manager asked to drive a roadmap whose issue reads `held` or
  `contested` declines at start.
- **Hand-back and its absence.** Exactly three endings are clean and remove
  the session's own login: a manager run that ends without closing its
  roadmap; a manager dropping a milestone without redispatching it; a
  `/work-on` run ending blocked or abandoned before any pull request exists.
  Every other ending, a crash, a worker that can't continue, a redispatch,
  leaves the assignment, and the next session on the same login reads it as
  `own`. A landed unit keeps its assignment.
- **What the manager shows.** Its pick facts and its status list every
  milestone of its roadmap that reads `held` or `contested`, with the holder,
  the issue and time since last activity; the pick never chooses one; with
  nothing `free` or `own` left whose dependencies have landed, it reports that
  nothing is free and names the held ones. A `held` milestone is named silent
  once 168 hours have passed since the latest of the issue's update time and
  each open referencing pull request's update time. A `contested` one is
  never silent. Naming writes nothing.

The only GitHub writes are adding and removing the session's own login as an
assignee: no comment, label, body text or marker. The files involved are
shared with neighbouring milestones (the pick facts script, the workflow
template, the roadmap status script, `/work-on`'s pickup and pull-request
steps), so every change here adds and removes or renames nothing. A later
change will let several sets of sessions on one login tell their claims apart
by pull request behind a per-user setting; this design reads no such setting
and keeps the decision that turns an assignee list into `own` in one function.

## Decision Drivers

- **One reading, one place.** The five-state reading and the `own` decision
  live in one script every skill calls, so the manager, `/work-on` and
  `/execute` can't drift apart, and the later per-user rule edits one
  function.
- **Deterministic happy path.** Reading the login, reading a unit, assigning,
  reading back and unassigning are scripts with documented output lines and
  exit codes and a test per exit code. No step needs agent judgement when
  everything works.
- **Outward writes are visible steps.** An assignee write changes a public
  object. Following the convention in
  `skills/scope/scripts/publish-scoping-pr.sh`, the write runs as an
  agent-run step whose result a read-only gate confirms, never as a side
  effect of a read or a `default_action`.
- **Fail toward not working.** Any read that can't decide (network, rate
  limit, permission, unreadable login) leaves the unit alone and prints a
  way forward: a command to re-run or a person action.
- **Additive changes to shared files.** No existing state, verdict word,
  pick-facts field, evidence field or output line in the shared files is
  removed or renamed. New verdicts take unused codes in the manager's verdict
  table (`skills/coordinate/scripts/coord-verdict.sh`).
- **Testable without GitHub.** Every new `gh` call is answered by the
  stubbed `gh` the suites already use, so a two-account scenario, a race and
  each failure run under `run-tests.sh`. The shared `gh` stub for `/work-on`'s
  engine suites (`scripts/lib/gh-issue-testlib.sh`) answers only
  `gh issue view --json labels,body` today and must learn the new calls.
- **One read per unit per pick.** The pick facts already query GitHub in one
  pass; folding assignees and closing pull requests into that pass keeps the
  pick within today's call budget for a roadmap of a few dozen milestones.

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
