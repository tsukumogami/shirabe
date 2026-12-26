---
schema: prd/v1
status: Done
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
  fleet, stays correct through handovers and restarts, and records an answer
  picked there as the owner's, verified, wherever the question was raised.
upstream: docs/briefs/BRIEF-fleet-pending-scope.md
---

# PRD: Fleet-wide pending scope

## Status

Done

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
- As the owner at the coordinator while one machine is off, I want the list to
  name that machine's part as not read and show the rest, so that I know what I
  can't see instead of thinking nothing is waiting.
- As a coordinator that hands its lane to a successor, I want the successor to
  stay in my owner's tree without extra steps, so that handing over never moves
  work out of view.

## Terms

- **Fleet.** All sessions under one top coordinator, on every machine. The
  owner's fleet is a single tree with that coordinator at its root; a session
  started by hand with no dispatcher is the root of a separate tree.
- **Owner question.** A question the decision ladder recorded as waiting on the
  owner, whether raised to the owner directly or passed up to the owner.
- **Open.** An owner question with no answer, settle or withdrawal recorded
  against it.
- **Raised by.** The session where a question was first raised. A question that
  is passed up keeps the session that first raised it; passing it up adds where
  it waits now and does not change who raised it.
- **Dispatcher.** The session recorded as having started a session, or the
  session it was adopted under when the owner placed an already running session
  in a lane. A session's dispatcher is the session that owns it: a manager owns
  the workers it dispatches or adopts, and the coordinator owns the managers it
  dispatches or adopts.
- **Verified answer.** An answer the decision record attributes to the owner
  because the owner picked it in the prompt rendered for that question, with the
  stored question's exact text and labels. A reply relayed by another session,
  typed in chat, or given in a prompt worded by hand is never a verified answer.
- **Settlement kind.** How a question was closed: by a verified owner answer, by
  a session settling it from the owner's stated intent, by withdrawal, or as
  moot. The record keeps the kind, and nothing reads one kind as another.
- **Moot.** A question whose matter was decided elsewhere or whose work shipped
  or stopped, closed with the reason and, when there is one, the question or
  change that superseded it.
- **Read bound.** The per-read time limit the person-facing listing uses today,
  10 seconds per read within a 20-second budget for the whole listing.

## Requirements

### Scope of the listing

- **R1.** The pending list at a session includes an open owner question if and
  only if the session that raised it is that session or is below it in the
  fleet's tree.
- **R2.** "Below" follows dispatch and adoption: a session is below its
  dispatcher, and below everything its dispatcher is below, to any depth.
- **R3.** "Below" crosses machines: a session started on one machine and
  dispatched by a session on another is below its dispatcher, and the list at the
  dispatcher includes its questions.
- **R4.** Questions raised in other trees, on the same machine or another, are
  not in a session's list unless that session is above them.
- **R5.** At the root of a tree, the list holds every open owner question in
  that tree on every machine.
- **R6.** Each item in the list keeps today's fields and adds the machine that
  raised it, its age, and the session waiting on it.

### Handovers

- **R7.** When a lane hands over to a successor, the successor's recorded
  dispatcher is the session that owns the lane, not its finished predecessor.
- **R8.** A lane that has handed over any number of times keeps every
  predecessor's still-open questions in the list at the lane's manager and above.
- **R9.** A coordinator that hands over keeps its whole tree: its successor's
  list holds what the predecessor's would have held, and the session above it, if
  any, still holds the same questions in its list.

### Restarts

- **R10.** Restarting, resuming, retasking or respawning a session keeps its
  recorded dispatcher, whichever session ran the restart.
- **R11.** A session recorded with a dispatcher that differs from the one its
  launcher recorded when starting it is corrected, the next time it starts,
  restarts or hands over, to the launcher's recorded dispatcher. When the
  launcher has no record for it, the session's dispatcher is left as it is.
  This correction is the one exception to R10, and it writes one record entry
  naming the old dispatcher and the new.

### Answers

- **R12.** An answer the owner picks in the prompt at any session whose list holds
  the question is a verified answer, whichever machine raised the question and
  whichever machine the owner answered on.
- **R13.** After the answer is recorded, the session that raised the question
  reads the answer on its next read of its own questions, and the question
  leaves every list it appeared in.
- **R18.** A prompt the owner answers in a background session they are attached
  to records a verified answer, the same as in a foreground session, including
  when the question was raised on another machine. (The same-machine case is
  already fixed and awaiting release; this requirement keeps the cross-machine
  part.)
- **R19.** The record of a closed question keeps its settlement kind, and every
  session that reads the question afterwards, on any machine, sees that kind and
  who closed it, so no session asks the owner again for a question the owner
  already answered. One kind is a ruling the merge seat relays as the owner's
  intent: it may close a question reserved for the owner, and the product writes
  and checks it with the owner's quoted words, the time, the session that relayed
  them and a link to where the owner said them. It shows in the owner's pending
  list as settled on their intent, and a later verified answer from the owner
  overrides it. Until this kind ships, a lane closes such a question by
  withdrawing it with a reason that cites the record.

### Question lifecycle

- **R20.** An open owner question stays open, listed and answerable when the
  session that raised it finishes, stops on a usage limit, is archived, or is
  replaced, until it is answered, settled, withdrawn or closed as moot.
- **R21.** A run that replaces an earlier run for the same work, whether the
  earlier run finished or stalled while still live, takes over the earlier run's
  open owner questions, which stay open and listed under the new run; an earlier
  run holding an open owner question never blocks its replacement from starting.
- **R22.** A restart that starts a copy in place of the original session gives
  the copy the original's dispatcher; when it can't, the list names the copy's
  questions as having no known place in the tree rather than dropping them.
- **R23.** A question can be closed as moot, with its reason and what superseded
  it, by the session that raised it or a session above it, including a question
  reserved for the owner and one waiting on a session; the moot record names no
  chosen option, and the closed question leaves every list.
- **R24.** A question carries a key its raiser supplies, naming the unit of work
  and the decision. Raising a question with the key of an open question already in
  the same tree, by a successor or on another machine, is refused unless the
  raiser links the new raising to the open one, and a linked raising appears once
  in a list. Matching is by key only, never by similarity of wording.
- **R28.** Retiring or tearing down a session moves each open question that
  waits on a session of the retired unit, or that the unit raised to another
  session, to its dispatcher, recorded with the move, and leaves each one that
  waits on a person with that person, named in the record of the dispatcher,
  which then acts on the answer, so no question waits on a session that can no
  longer act; when the session has no dispatcher, the retire step refuses until
  each question is closed as moot or named in the handoff.
- **R29.** At a manager, the list separates questions waiting on the owner from
  questions a worker passed up to the manager, and shows a retired worker's open
  questions as raised by that worker, still answerable there.
- **R26.** A question whose raising run has reached its end (merged, finished or
  abandoned) is marked in every list as having a finished raiser, so a stale
  question stands out without anyone having to remember to close it.

### Routing and identity

- **R30.** A question raised without a named recipient, and a question passed
  up, goes to the live session that owns the raiser in the same tree record the
  listing reads, never to a finished predecessor.
- **R31.** Raising or passing up a question to a recipient that is not in the
  raiser's tree is refused.
- **R32.** A session's place in the tree is its anchor, which stays the same
  across every workflow run the session drives.
- **R33.** Answering, settling and withdrawing a question read only the chains of
  the raiser, the addressee and the closing session, and finish within the read
  bound's budget for a tree of at least 50 anchors.

### Deterministic behaviour

- **R27.** Every behaviour this PRD requires happens through the commands,
  launchers and records themselves, on every run: none depends on an agent or a
  person remembering a rule, a step or a flag. Where a requirement names a
  session's action (closing a question as moot, settling one), the product
  records it, carries it and lists it without further steps.

### Partial reads

- **R14.** A part of a session's scope is not read when a read of it exceeds the
  read bound, fails, or reaches a machine or store that doesn't answer. The list
  names each such part, by machine, and never shows it as empty.
- **R15.** A machine running versions without the new record is reported as not
  read, under R14, rather than skipped silently.
- **R16.** The list at the root of a tree returns within the read bound's
  20-second budget, with every part not read named.
- **R25.** Nothing that reads the list, a gate, a coordinator's report or a
  count, treats a part not read as having no open questions. A coordinator's
  report of what is blocked on the owner is built from the same scope read as
  the pending list, with the same unread parts named.

### Proof

- **R17.** On the live fleet, the owner asks for pending questions at the top
  coordinator, at a manager and at a worker, after the setup in the last
  acceptance criterion below, and each list holds exactly its expected questions.

## Acceptance Criteria

Setups use at least two machines, called machine 1 and machine 2, a tree of
depth three (coordinator, manager, worker) and a second tree on the same machine.

- [ ] With trees A and B on machine 1, the list at a worker in A holds that
  worker's open owner questions and none of B's, and the list at a manager in A
  holds none from another manager's lane in A.
- [ ] A worker four levels below the root (coordinator, manager, sub-manager,
  worker) raises an owner question; it appears in the list at every session above
  it and at the worker.
- [ ] With a coordinator on machine 1 and a manager it dispatched on machine 2,
  an owner question raised by a worker under that manager appears in the lists at
  the coordinator, at the manager and at the worker, and each item names
  machine 2.
- [ ] A worker passes its owner question up toward the coordinator; the
  question still appears in the worker's list and in the manager's, with the
  worker as the session that raised it.
- [ ] After a lane hands over twice, the third successor's recorded dispatcher
  is the lane's manager, and an owner question raised by the first worker and
  still open appears in the lists at the manager and at the coordinator, beside
  the third successor's own question.
- [ ] After the coordinator hands over to a successor, the successor's list
  holds every open owner question the predecessor's list held, and when that
  coordinator has a session above it, that session's list holds the same
  questions as before the handover.
- [ ] For each of restart, resume, retask and respawn, run from another
  session's shell, the session's recorded dispatcher is unchanged afterwards, and
  the list at that dispatcher still holds its questions.
- [ ] A session whose recorded dispatcher differs from its launcher's record is
  restarted; afterwards its recorded dispatcher equals the launcher's record and
  the list at that dispatcher holds its questions. A session with no launcher
  record keeps its dispatcher after a restart.
- [ ] The owner answers, at the coordinator on machine 1, a question raised on
  machine 2. The decision record attributes the answer to the owner, verified;
  the raising session reads the answer on its next read of its own questions;
  and the question is absent from the lists at the worker, the manager and the
  coordinator.
- [ ] With machine 2 unreachable, the list at the coordinator names machine 2 as
  not read and lists machine 1's questions, and the list at a manager whose
  workers run on machine 2 does the same.
- [ ] With machine 2 running the versions before this work, the list at the
  coordinator names machine 2 as not read.
- [ ] With a store read that takes longer than 10 seconds, that part is named as
  not read, and the list at the root returns within 20 seconds.
- [ ] Each item in a list shows the machine that raised it, its age, and the
  session waiting on it.
- [ ] The owner answers, in a background session they are attached to, a prompt
  rendered for an open question; the record attributes the answer to the owner,
  verified. A reply relayed by another session, or a pick in a prompt whose
  wording differs from the stored question, is refused as an owner answer.
- [ ] A question closed by a session from the owner's stated intent shows that
  settlement kind, and who closed it, when read from a session on the other
  machine; a question answered by the owner shows the owner and verified.
- [ ] A worker that raised an open owner question is archived; the question is
  still listed at its manager and at the coordinator, and an answer picked there
  is recorded and closes it.
- [ ] A finished run holds an open owner question, and a new run for the same
  work starts; the start succeeds, and the question is listed under the new run,
  still open.
- [ ] A restart starts a copy with a new session id in place of a worker; the
  copy's recorded dispatcher is the worker's, or, where it can't be, its questions
  are listed as having no known place in the tree.
- [ ] The raiser closes an open question as moot, naming the change that
  superseded it; the question leaves every list, and its record shows moot and the
  reason.
- [ ] A successor raises the same question its predecessor raised and left open;
  the list at the manager shows it once, with both raisings linked.
- [ ] With machine 2 not read, a coordinator's report and any gate that counts
  open owner questions report machine 2 as unknown, not as zero.
- [ ] Live proof. Before the check, seed: one open owner question at a worker on
  machine 2; one at a different lane's worker on machine 1; one passed up from a
  worker on machine 2 to its manager; one raised by a worker on machine 1 that is
  then archived; and one raised by a lane on machine 2 that then hands over to a
  successor. Write down each session's expected list. The owner then asks for
  pending questions at the top coordinator (expected: all five), at the machine 2
  lane's manager (expected: the three from its lane), and at the machine 2 worker
  (expected: its own two), and each list matches its expected list exactly.
  Run on 2026-12-22 on one machine, after the owner dropped the second: all three
  lists matched. The owner typed the command one level above the tree rather than
  in the three sessions, and accepted that as the check. Their first try listed
  no questions (#2942); a second read, at that session's anchor, listed all five.
  The [record](../measurement/fleet-pending-live-proof/README.md) has the details.

## Out of Scope

- Closing questions the owner decided outside the prompt, and any record for a
  relayed owner decision: separate work already filed in this repository's issue
  tracker.
- Making slow decision-store reads finish faster, or making a list complete
  when a read times out; this work only names the part not read.
- A web page, dashboard or notification for pending questions.
- Questions waiting on anyone other than the owner.
- Correcting existing sessions' records in bulk: records are put right as
  sessions next start, restart or hand over (R11).
- Changing who may answer a question or how a question climbs the ladder.
- The execution workflow's own way to retire a stalled live batch, filed
  separately; R21 requires only that the replacement takes over the batch's open
  owner questions.

## Decisions and Trade-offs

- **A lane's scope keeps every predecessor's open questions (R8).** The
  alternative, only the live successor's, would hide a question raised before a
  handover that is still waiting on the owner, which is the failure this work
  removes. The brief left this open; the requirement settles it.
- **Cross-machine scope is required, and its mechanism is left to the design
  (R3, R12).** The research found that the records already sync to the shared
  store and that reads of a named session already work across machines, while
  every read that lists a subtree is local. Whether the design publishes a new
  record to the shared store or has each machine publish its part, the
  requirement is the same; the brief left this open, and the design decides it.
- **Handovers and restarts are fixed where a session is started, and the tree
  is fixed for what is started from now on (R7, R10, R11).** Correcting old
  records in bulk was considered and left out: those sessions are put right the
  next time they start or hand over, which in a fleet that hands over daily is
  soon.
- **The listing is scoped to the tree, not to the machine (R1, R4).** Today a
  worker's list holds every owner question on its machine; keeping that would
  satisfy no story above.
- **The coordinators' review shaped the question lifecycle (R18 to R25).** The
  coordinators running the fleet reported answers refused in background sessions,
  a finished run's open question blocking its replacement, questions lost or left
  stale when their session finished, the same question raised twice, answers
  re-asked because a relayed answer carried no proof, and a part not read counted
  as zero by a gate. Each became a requirement here; a dashboard and finer than
  per-machine reporting of unread parts were judged not worth doing.
- **Fixes in flight are prerequisites, not part of this work.** Several of the
  failures the coordinators reported are already being fixed in shirabe on their
  own issues: the attached-background answer on one machine (#2448, fixed by
  #2488), withdrawing a question decided outside the prompt with a reason
  (#2356), a moot question whose raiser has retired (#2480), a pass-up routed to
  a finished predecessor (#2452), settle timing out on long chains (#2484), and
  #2481, #2482 and #2483. They land first, as they are, and the design builds on
  them rather than redoing them; the execution workflow's stalled-batch case is
  #2495.
- **A relayed owner ruling gets its own settlement kind (R19).** The owner
  decided this. The alternative, closing such a question only by withdrawal,
  records a false kind for something the owner decided; the relayed kind is
  written and checked by the product, so no agent has to apply it by hand.
- **Adopted sessions count as dispatched (R2).** Sessions placed in a lane by the
  owner's word, after starting elsewhere, are below the lane that adopted them;
  how adoption is recorded is separate work this PRD depends on.
- **A passed-up question stays attributed to the session that raised it.**
  Attributing it to where it waits now would drop it from the raising worker's
  list, which the worker story needs.

## Known Limitations

- A machine that is off or unreachable leaves its part of a scope unread; the
  list names it, but the owner can't answer what they can't see.
- Sessions started before this ships keep a wrong parent until they next start,
  restart or hand over, and those with no launcher record keep it after that.
- During rollout, machines still on the earlier versions are reported as not
  read until they update.
