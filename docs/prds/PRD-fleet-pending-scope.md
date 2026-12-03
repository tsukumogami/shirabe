---
schema: prd/v1
status: Draft
problem: |
  The person who runs a fleet of agent sessions, arranged as a top coordinator,
  managers and workers across more than one machine, cannot list from any one
  session the questions waiting on them in that session's part of the fleet. The
  record the listing scopes by is kept per machine, places a lane's successor
  under its finished predecessor, and takes a respawned session's parent from
  whoever ran the respawn, so listings show too much, too little, or both.
goals: |
  Asking for pending questions at any session in the fleet, on any machine,
  lists exactly the open questions for the owner in that session's part of the
  fleet, stays correct through handovers and respawns, and records an answer
  picked there as the owner's, verified, wherever the question was raised.
upstream: docs/briefs/BRIEF-fleet-pending-scope.md
---

# PRD: Fleet-wide pending scope

## Status

Draft

## Problem Statement

The owner runs work through agent sessions arranged as a tree: a top
coordinator, managers that each run a lane, and workers under each manager.
Sessions run on more than one machine, and the top coordinator often runs on a
different machine from the lanes under it. A session that meets a choice only the
owner can make raises a question, and the owner finds those questions by asking
for the pending list in a session, which is meant to list what waits at and
below that session.

The record that listing scopes by doesn't match the fleet. It is kept on each
machine separately, so the coordinator's list holds nothing raised on another
machine. When a lane hands over, its successor is recorded under its finished
predecessor, and a coordinator that hands over is recorded under an earlier
coordinator, so lanes drift out of the live coordinator's part of the record.
When a session is restarted, the session that ran the restart can be recorded as
its parent. And the listing itself is not scoped where it should be: asked at a
worker or a manager, it lists every owner question on that machine, from any
tree.

So the owner sees questions that aren't theirs to see at that session, misses
questions that are, and falls back on asking coordinators in chat. An answer
given in chat is a relayed claim the record can't count as the owner's, and one
question in the observed fleet stayed listed as waiting for twelve hours after
the owner had decided it.

## Goals

- At any session in the fleet, on any machine, the pending list holds exactly
  the open owner questions in that session's part of the fleet, and says so when
  part of it couldn't be read.
- The part of the fleet a session owns stays the same through lane handovers and
  session restarts.
- An answer the owner picks at any session is recorded as the owner's, verified,
  and reaches the session waiting on it, whichever machine raised the question.
- The owner's own check at the top coordinator, at a manager and at a worker
  passes on the live fleet.

## User Stories

- As the owner at the top coordinator, I want the pending list to show every
  open question waiting on me across the whole fleet, on every machine, so that
  one morning review clears my queue without asking anyone in chat.
- As the owner at a manager, I want the pending list to show the open questions
  raised in that lane, by its current and earlier workers, and nothing from other
  lanes, so that I can unblock one lane on its own.
- As the owner at a worker, I want the pending list to show that worker's own
  open questions, including ones already passed up toward the coordinator, so
  that I can answer where the question started.
- As the owner after an account switch restarted my sessions, or after a lane
  handed over during the night, I want each session's pending list to be what it
  was before, so that restarts and handovers don't hide or misplace questions.
- As a coordinator that hands its lane to a successor, I want the successor to
  stay in my owner's tree without extra steps, so that handing over never moves
  work out of view.

## Requirements

### Scope of the listing

- **R1.** The pending list at a session includes an open owner question if and
  only if the session that raised it is that session or is below it in the
  fleet's tree.
- **R2.** "Below" follows dispatch: a session is below the session that
  dispatched it, and below everything that session is below.
- **R3.** "Below" crosses machines: a session started on one machine and
  dispatched by a session on another is below its dispatcher, and the list at the
  dispatcher includes its questions.
- **R4.** Questions raised in other trees on the same machine are not in a
  session's list unless that session is above them.
- **R5.** At a session that nothing dispatched (the top of a tree), the list
  holds every open owner question in that tree on every machine.

### Handovers

- **R6.** When a lane hands over to a successor, the successor is in the same
  place in the tree as the lane it continues: below the session that owns the
  lane, not below its finished predecessor.
- **R7.** A lane that has handed over any number of times keeps every
  predecessor's still-open questions in the list at the lane's manager and above.
- **R8.** A coordinator that hands over keeps its whole tree: its successor's
  list holds what the predecessor's would have held, and the coordinator above
  it, if any, still sees it.

### Restarts

- **R9.** Restarting, resuming, retasking or respawning a session keeps the
  dispatcher it was first recorded with, whichever session ran the restart.
- **R10.** A session whose recorded dispatcher is wrong when this ships is put
  right the next time it starts, restarts, or hands over, when the correct
  dispatcher is known at that moment.

### Answers

- **R11.** An answer the owner picks in the prompt at any session in a question's
  scope is recorded as the owner's, verified, whichever machine raised the
  question and whichever machine the owner answered on.
- **R12.** The answer reaches the session waiting on it, and that question
  leaves every list it appeared in.

### Partial reads

- **R13.** When part of a session's scope can't be read in time (a machine or
  store that doesn't answer), the list says which part was not read, and never
  shows that part as empty.
- **R14.** The list at the top of a tree answers within the same time bound the
  person-facing listing has today, with the unread parts named.

### Proof

- **R15.** The owner's own check, asking for pending questions at the top
  coordinator, at a manager and at a worker on the live fleet, with at least one
  open owner question on a machine other than the coordinator's, shows each
  session exactly its scope.

## Acceptance Criteria

- [ ] With trees A and B on one machine, the list at a worker in A holds A's
  worker's own open owner questions and none of B's.
- [ ] With a coordinator on machine 1 and a manager it dispatched on machine 2,
  an owner question raised by a worker under that manager appears in the list at
  the coordinator, at the manager and at the worker.
- [ ] After a lane hands over twice, an owner question raised by the first
  worker and still open appears in the list at the lane's manager and at the
  coordinator, and the third successor's own question appears there too.
- [ ] After a session is restarted by a command run from another session's
  shell, its recorded dispatcher is unchanged, and the list at its original
  dispatcher still holds its questions.
- [ ] After a coordinator hands over to a successor, the list at the successor
  holds every open owner question the predecessor's list held.
- [ ] An owner answer picked at the coordinator on machine 1, to a question
  raised on machine 2, is recorded as the owner's and verified, and the question
  leaves the lists at the worker, the manager and the coordinator.
- [ ] When machine 2's part of the scope can't be read in time, the list at the
  coordinator names that part as not read and lists the rest.
- [ ] The listing at the top of a tree returns within the current person-facing
  bound.
- [ ] On the live fleet, the owner asks for pending questions at the top
  coordinator, at a manager and at a worker, with an open owner question on the
  machine other than the coordinator's, and each list holds exactly that
  session's scope.

## Out of Scope

- Closing questions the owner decided outside the prompt, and any record for a
  relayed owner decision: separate work already filed.
- Making slow decision-store reads finish faster, or making a list complete
  when a read times out; this work only names the unread part.
- A web page, dashboard or notification for pending questions.
- Questions waiting on anyone other than the owner.
- Correcting existing sessions' records in bulk: records are put right as
  sessions next start, restart or hand over (R10).
- Changing who may answer a question or how a question climbs the ladder.

## Decisions and Trade-offs

- **A lane's scope keeps every predecessor's open questions (R7).** The
  alternative, only the live successor's, would hide a question raised before a
  handover that is still waiting on the owner, which is the failure this work
  removes. The brief left this open; the requirement settles it.
- **Cross-machine scope is required, and its mechanism is left to the design
  (R3, R11).** The research found that the records already sync to the shared
  store and that reads of a named session already work across machines, while
  every read that lists a subtree is local. Whether the design publishes a new
  record to the shared store or has each machine publish its part, the
  requirement is the same; the brief left this open, and the design decides it.
- **Handovers and restarts are fixed where a session is started, and the tree
  is fixed for what is started from now on (R6, R9, R10).** Correcting old
  records in bulk was considered and left out: those sessions are put right the
  next time they start or hand over, which in a fleet that hands over daily is
  soon.
- **The listing is scoped to the tree, not to the machine (R1, R4).** Today a
  worker's list holds every owner question on its machine; keeping that would
  satisfy no story above.

## Known Limitations

- A machine that is off or unreachable leaves its part of a scope unread; the
  list names it, but the owner can't answer what they can't see.
- Sessions started before this ships keep a wrong parent until they next start,
  restart or hand over.
