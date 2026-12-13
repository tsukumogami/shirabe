---
schema: brief/v1
status: Accepted
problem: |
  Sessions that can't message each other, and people who don't run shirabe,
  have no way to see who is working a roadmap or a milestone. No skill reads
  or sets an issue's assignee, so a session starts a unit someone else holds,
  and a unit a person took by hand looks free to every session.
outcome: |
  Anyone looking at a roadmap's or a milestone's issue sees who holds it. A
  session never starts a unit assigned to a different account, a clean
  hand-back leaves the issue unassigned for the next taker, and a claim that
  has gone quiet is named to a person instead of being taken.
---

# BRIEF: Taking and releasing a unit by assignment

## Status

Accepted

## Problem Statement

shirabe's skills already coordinate sessions that can reach each other. A
coordinator dispatches a worker, reads its session and messages it. Past
that edge nothing works. A second set of sessions on another machine under
another GitHub account can't be messaged, and a teammate who doesn't run
shirabe can't be reached at all. The only thing they all see is GitHub.

Once every roadmap and every milestone has its own issue, there is an
obvious place on GitHub to say who holds a unit: the issue's assignee. But
no skill reads or writes an assignee today. `/coordinate` picks its next
milestone from the roadmap without asking whether anyone holds it, and its
one check before dispatching reads the pull requests that reference the
issue, which says nothing about a person who took the unit by hand and
hasn't pushed anything yet. `/work-on`, handed an issue, starts on it
whoever it is assigned to. So the failure is concrete: a teammate assigns
themselves a milestone, and the next session that asks for work picks it
anyway.

The gap runs the other way too. When a session finishes with a unit, or
stops partway, nothing on GitHub changes, so a reader can't tell whether a
unit is held, free, or held by something that went quiet weeks ago.

## User Outcome

A maintainer, a teammate or a second set of sessions can open a roadmap's
or a milestone's issue and see who holds it, with nothing to install and
nothing to read but the issue. Whoever is assigned owns the unit. A manager
session holds the roadmap's issue and a worker or a person holds a
milestone's, and taking either shows up as an assignment.

A session asked to start a unit assigned to a different account declines
and names who holds it, however long the unit has sat untouched. Handing a
unit back cleanly unassigns it, so the next session or person can take it.
A claim held by someone else that has gone quiet is named as silent in a
manager's status for a person to act on; no session takes it, comments on
it or reassigns it.

## User Journeys

### A manager takes a roadmap and dispatches a milestone

A maintainer starts a manager session on a roadmap whose issue is
unassigned. The manager assigns the roadmap's issue to its own account as
it takes the roadmap, picks a free milestone and dispatches a worker, and
the milestone's issue is assigned to the worker's account. The maintainer
opens both issues on GitHub and sees each assigned.

### A teammate takes a milestone by hand

A teammate with a different GitHub account assigns themselves a milestone
under a roadmap a manager is driving. The maintainer asks the manager for
its next unit. The manager passes over the hand-taken milestone and picks
another, or reports nothing free, and it keeps passing it over however
long the teammate's milestone sits with no activity.

### A session is asked to work someone else's issue

A maintainer runs `/work-on` on an issue assigned to a different account.
The session declines before branching or writing anything, names the
assignee, and says what would let it proceed: the holder unassigning, or a
person reassigning the issue.

### A clean hand-back

A worker finishes with a milestone it won't carry further, or a manager
stops driving a roadmap, through the normal closing step. The issue it held
ends unassigned. Another session asked for work then sees the unit as free
and takes it.

### A claim goes quiet

A milestone has sat assigned to a different account with no activity on
its issue for longer than the silence period. A maintainer asks the manager
for its status and sees that milestone named as silent, with its assignee
and how long it has been quiet. Nothing on GitHub changes: the manager
doesn't assign, comment on or start it. A person decides whether to
unassign it.

## Scope Boundary

### In

- Assigning a roadmap's issue when a manager takes the roadmap, and a
  milestone's issue when a worker or a person takes the milestone.
- A check, in every skill that picks or starts work from an issue, that
  refuses a unit assigned to a different account and names the assignee.
- Unassigning on a clean hand-back, from the skills' normal closing steps.
- What a manager shows about milestones it doesn't hold, including naming
  a silent one, with the silence period this work sets.
- What happens to a held unit when a session stops without handing back.
- How the existing pull-request read before dispatching fits with the
  assignee check.

### Out

- Several sets of sessions on one GitHub login telling each other apart.
  Assignment alone can't do that; a later change adds a pull-request-held
  claim behind a per-user setting, and this work neither builds nor
  depends on it.
- A session taking over a silent claim. It reports one; a person
  releases it.
- A manager assigning milestones to people.
- Review or approval between different sets of sessions.
- Labels, bot comments, hidden markers or anything in an issue or pull
  request that names a tool, a set of sessions or a run.
- A GitHub App, a separate identity per machine, a tracker or a web page.
- Release, deployment, merge ordering and freezes.
- Creating the roadmap and milestone issues themselves, which earlier
  work does.

