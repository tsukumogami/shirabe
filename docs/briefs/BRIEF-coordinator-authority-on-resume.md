---
schema: brief/v1
status: Accepted
problem: |
  When a person changes a running manager's named grants or level, niwa
  enforces the new authority at its gate and retasks the session, but the
  coordinate run keeps deciding who settles a step from what it read when it
  started. The only way to make the run act on the change is a new run.
outcome: |
  The owner changes a manager's authority and the resumed manager acts on it:
  it merges the next pull request itself once it holds merge-pr, hands merges
  to a person again once it loses it, says in its record what it holds and
  since when, and briefs its next workers from the grant as it now stands.
---

# BRIEF: Coordinator Authority on Resume

## Status

Accepted

## Problem Statement

A manager coordinator is dispatched with some named grants and a level. A
manager without `merge-pr` hands every merge it reaches to a person, which is
right, until the owner decides the lane has earned it. niwa's in-place
authority change (tsukumogami/niwa#1020) lets the owner add the grant to the
running session: niwa rewrites the session's authority record, its gate
honours the new grant at the next guarded call, and it retasks the session
with a notice that names the roles, grants and level the session now holds
and each change since its last notice.

The coordinate run doesn't take that in. It reads its authority when the run
starts, keeps the answer in its own record, and routes its finishing steps
from it. So a manager that just gained `merge-pr` carries on handing merges
to a person, and one that just lost it still plans its next merge as its own
until the gate refuses the command. The workers it dispatches after the
change are briefed from the old reading too. The notice arrives and changes
nothing the run decides.

Today the owner's only lever is to end the run and start a new one, which
costs the run its place and its in-flight units for what should be a
one-line change.

## User Outcome

The owner adds `merge-pr` to a running manager and niwa retasks it. The
manager resumes, re-reads what it holds, and merges the next pull request it
has reviewed itself. Its record says it holds `merge-pr` and since when, so
anyone reading the run can see why it started merging. When the owner takes
the grant away again, the next merge goes to a person, the way it did before
the grant was added.

Re-reading the grant never overrides the workspace's own settings. In a workspace whose rules deny merging, a manager given `merge-pr`
still hands its merges to a person, and it says the workspace rule stopped
it, not its grant. Workers the manager dispatches after a change check their
own authority with niwa and see the manager's grant as it now stands.

## User Journeys

### A grant added mid-run

**Trigger:** The owner runs `niwa authority change` to add `merge-pr` to a
manager that was dispatched without it and has already handed one merge to a
person. niwa retasks the manager.

**Outcome shape:** The manager resumes, re-reads its authority through niwa,
and records that it holds `merge-pr` from the time of the read. The next pull
request that passes its land-step review it merges itself.

### A grant taken away

**Trigger:** The owner removes `merge-pr` from the same manager, and niwa
retasks it.

**Outcome shape:** The resumed manager records that it no longer holds the
grant and hands the next merge to a person with its own reading, as it did
before the grant was added.

### A worker dispatched after the change

**Trigger:** The resumed manager dispatches a new worker after `merge-pr` was
added.

**Outcome shape:** The worker's own `niwa authority check` reflects what the
manager holds now, not what it held at the run's start.

### A workspace rule that still says no

**Trigger:** The workspace's settings deny merging, and the owner gives a
manager `merge-pr`.

**Outcome shape:** The resumed manager still hands each merge to a person,
and its hand-off names the workspace rule as the reason rather than its
grant.

### A change that arrives while the manager is busy

**Trigger:** The owner changes the grant while the manager is mid-turn; niwa
keeps the notice pending and delivers it at the next wake.

**Outcome shape:** The manager acts on the change once the notice reaches
it. Until then the gate already applies the new grant, so a removed grant
can't be used in the meantime.

## Scope Boundary

**IN:**

- Re-reading the session's authority when the coordinate run resumes on a
  retask that carries niwa's authority notice, and on any later resume.
- What the run's record says about the authority it holds and when it read
  it.
- Telling a refusal that comes from the session's own grant from one that
  comes from a workspace rule, in what the manager writes and hands over.
- Workers dispatched after a change seeing the manager's current grant.
- Reading authority only through niwa's own answer and the notice it sends,
  the same answer its gate gives.

**OUT:**

- Changing authority, composing the notice, or any other niwa change. Those
  belong to tsukumogami/niwa#1020; gaps found there are raised as questions.
- Reading niwa's stored authority records directly.
- Recalling an action the manager already queued before a grant was removed.
  niwa's design says removal doesn't recall queued work; this feature doesn't
  either.
- Passing an authority on to a worker that the manager doesn't hold itself.
- Directors and lane reads of authority, beyond whatever follows from the
  same resume re-read.
- Building the change. This unit writes the documents; the implementation
  waits on niwa's change landing.

## References

- `docs/prds/PRD-coordinator-authority-settled-steps.md`: reading who settles
  each finishing step from the workspace's authority answer.
- `skills/coordinate/scripts/posture-read.sh`: the start read of authority.
- tsukumogami/niwa#1004: `niwa authority check` answers as the gate does.
