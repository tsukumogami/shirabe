---
schema: brief/v1
status: Draft
problem: |
  A person running a fleet of agent sessions across several machines cannot see,
  from any one session, the questions waiting on them in that session's part of
  the fleet: the record of who dispatched whom is kept per machine, points at
  finished predecessors after a handover, and is rewritten by a respawn.
outcome: |
  The person types /shirabe:pending at the top coordinator, a manager or a
  worker, on any machine, and sees exactly the open questions in that session's
  part of the fleet, whatever handovers and respawns happened in between.
---

# BRIEF: Fleet-wide pending scope

## Status

Draft

## Problem Statement

A person who runs work through agent sessions organizes them as a tree: a top
coordinator, managers that each run a lane of work under it, and workers under
each manager. Sessions run on more than one machine, and a lane often starts on
a different machine from the coordinator above it. When a session meets a choice
only the person can make, it raises a question through the decision ladder, and
the question waits on the person.

The person's way to find those questions is `/shirabe:pending`, typed in a
session. It lists the questions at and below that session, using koto's record
of which session dispatched which. That record does not describe the fleet as it
actually is, in three ways:

1. **It is kept per machine.** A coordinator on one machine has no record of
   the sessions started on another, so `/shirabe:pending` at the top shows none
   of their questions.
2. **Handovers move a lane out from under its owner.** When a lane hands over to
   a successor, the successor is recorded as dispatched by its finished
   predecessor rather than by the coordinator that owns the lane, and a
   coordinator that hands over is recorded under an earlier coordinator. After a
   few handovers, most lanes no longer read as part of the live coordinator's
   tree.
3. **A respawn rewrites the parent.** Restarting a session in place records
   whichever session ran the restart as its dispatcher, so one session can end
   up recorded as the parent of lanes it never dispatched.

The result is that questions for the person sit unseen. In one observed case a
question stayed listed as waiting for twelve hours after the person had decided
the matter in conversation, and no session's listing put it in front of the
person who could have closed it. The person falls back on asking coordinators
in chat, and an answer given in chat is a relayed claim the record cannot count
as the person's own.

## User Outcome

The person sits down at whichever session they're already in, the top
coordinator during a morning review, a manager whose lane they're checking, or a
worker they've opened, on whichever machine it runs, and types
`/shirabe:pending`. They see exactly the open questions in that session's part
of the fleet: every open question at the top, the lane's questions at a manager,
the worker's own at a worker. Nothing from another lane appears where it doesn't
belong, and nothing in the session's own part is missing.

That view holds as the fleet changes underneath it. A lane that has handed over
three times still reads as part of the coordinator that owns it, and a session
restarted after an account switch keeps the parent it had. The person no longer
needs to ask in chat what is waiting on them, and when they pick an answer in the
prompt that opens, it is recorded as their answer wherever the question was
raised.

## User Journeys

### Morning review at the top coordinator

The person opens the top coordinator at the start of the day and types
`/shirabe:pending`. Every open question in the fleet is listed, including those
raised by workers on another machine and those under lanes that handed over
overnight, and the person answers them one prompt at a time from that one
session.

### Checking one lane at its manager

The person opens a manager because its lane looks stalled and types
`/shirabe:pending`. They see the questions its current and earlier workers
raised that are still open, and none from other lanes, so they can unblock that
lane without reading anyone else's queue.

### Answering at the worker that asked

The person opens a worker that has stopped on a question and types
`/shirabe:pending`. Its own open questions are listed, including one that has
already been passed up toward the coordinator, and the answer the person picks
there is recorded as theirs and reaches the session waiting on it.

### After a respawn or handover

The person's sessions were restarted in place after an account change, and a
lane handed over to a successor during the night. They type `/shirabe:pending`
at the coordinator and at that lane's manager, and both lists are the same as
they would have been before the restart and the handover.

## Scope Boundary

**IN:**

- `/shirabe:pending` at any session in the tree, on any machine the fleet runs
  on, lists the open questions in that session's part of the fleet.
- A lane that hands over stays in the scope of the coordinator that owns it,
  through any number of handovers, and so does a coordinator that hands over.
- Restarting or respawning a session keeps the dispatcher it was recorded with.
- The parts of koto, niwa and shirabe this needs: the record of who dispatched
  whom across machines, handovers and respawns, and the pending listing that
  reads it.
- The person's own check as the proof: `/shirabe:pending` at the top
  coordinator, a manager and a worker, each showing its own scope.

**OUT:**

- Closing a question the person decided outside the prompt, or recording a
  relayed decision as the person's: that is shirabe#2356's subject.
- Making slow koto reads complete faster or making the listing complete when
  reads time out (tracked in tsukumogami/koto#837, #841 and #843): a listing
  here can still be partial, and says so.
- A web page, dashboard or notification for pending questions: the entry point
  stays `/shirabe:pending` typed in a session.
- Questions waiting on anyone other than the owner.
- Repairing the records of sessions that already exist with wrong parents, beyond
  what the new record makes correct as sessions are next started, restarted or
  handed over.

## Open Questions

- When a lane has handed over several times, does the manager's scope cover every
  predecessor's still-open questions or only the live successor's? The journeys
  above assume every predecessor's.
- Is reading the record across machines done through koto's shared cloud store,
  or by each machine publishing its part? The person's need is satisfied either
  way; the PRD and design decide.
