---
schema: brief/v1
status: Accepted
problem: |
  A coordinate manager with workers in flight sits idle until a person types
  or a fixed timer fires. A worker's report, a pull request's checks finishing
  and a question addressed to the manager don't reliably bring it back, so
  lanes have idled for 30 hours with work ready to act on.
outcome: |
  A manager with workers in flight acts within ten minutes of a worker's
  report, a pull request's checks finishing or a question reaching it, with
  no fixed-interval poll and nobody typing, and when none of these arrives it
  wakes only when a silent worker is due a check.
---

# BRIEF: Coordinate Manager Wait

## Status

Accepted

## Problem Statement

A manager running `/shirabe:coordinate` spends most of its life waiting: for
a worker to report, for a pull request's checks to finish, for an answer.
Idling is fine. What goes wrong is what ends the idle.

In measured runs from mid-December 2026, two managers sat 29.6 and 30.9 hours
in idle stretches that only a message from the owner ended; the longest
single stretches ran 13 and 15 hours. A third manager armed a 30-minute poll
instead, and 53 of its 72 scheduled wakes found nothing to do, each one
paying to re-read a context of 150 to 185 thousand tokens. Once awake, the
manager isn't slow: it merges a median two minutes after a pull request goes
green. The hours go to the wait, not to the work.

The coordinate workflow today names one wake it arms: a background
`koto request watch` on the manager's koto session while a worker's request
leg is open. That covers a worker reporting through a leg. Three gaps remain:

1. **A pull request's checks finishing wakes nobody.** Nothing in koto,
   niwa or the workflow notices that a hosted CI run ended. The manager waits
   for the worker to report green, and a worker that went idle with its own
   CI wait unarmed reports nothing. One measured case left a manager and its
   worker idle 22 hours on a run that had already finished red.
2. **A question addressed to the manager wakes nobody.** A worker raises a
   question with `shirabe question raise`, which records it in koto against
   the session that dispatched the worker. koto rings a session's wake file
   when a leg it requested resolves, and rings a raiser's when its question
   is answered, but it doesn't ring the addressee when a question is raised.
   The manager finds the question only when something else wakes it.
3. **The wait itself is easy to lose.** The watch is something the manager
   has to remember to arm, re-arm after every wake and replace if it dies.
   Nothing checks that one is running. A manager that forgets, or whose watch
   exits, is back to waiting on a person.

The obvious stopgap, a shorter fixed poll, is exactly what the third manager
did, and it trades idle hours for wakes that cost tokens and find nothing.

## User Outcome

The owner dispatches a manager, walks away, and comes back to a lane that
kept moving. When a worker reports, when a pull request's checks finish, or
when a worker raises a question to the manager, the manager acts on it
within ten minutes without anyone typing. When none of those happens the
manager stays quiet: it doesn't wake on a timer to find nothing, and it
wakes on its own only when a worker has been silent long enough to be due a
check. The owner's message stops being the thing that ends a manager's idle.

A reviewer can see this in a workspace set up fresh with the released tools:
a manager dispatches one worker, the worker reports, and the manager acts on
the report within ten minutes with no typed turn; the same holds for a
question the worker raises to the manager.

## User Journeys

### A worker reports while the owner is away

The owner dispatches a manager on a scope and leaves. The manager dispatches
a worker and goes idle. Hours later the worker finishes and reports its
result. Within ten minutes the manager is awake, reads the report and takes
the next step (landing, re-briefing or reporting up), with no message from
the owner.

### Checks finish on a pull request nobody is watching

A worker pushes a fix and goes idle waiting on CI. The run finishes red
twenty minutes later. The manager wakes on the finished run itself, not on
the worker, sees the red result on a pull request it holds, and tells the
worker to take it up. When the run finishes green on a pull request whose
worker already reported ready, the manager goes on to land it.

### A worker raises a question to the manager

A worker hits a choice it can't settle and raises it with
`shirabe question raise`, addressed to the manager that dispatched it. The
manager wakes within ten minutes, answers it or passes it up to whoever
dispatched the manager, and the worker's next koto tick finds the answer.

### Nothing happens for hours

All three workers are deep in long tasks. No report, no checks finishing,
no question. The manager stays idle and spends nothing. When a worker has
been silent past the threshold the workflow uses for a silence check, the
manager wakes once, runs that check, and goes back to waiting.

## Scope Boundary

### In

- What a coordinate manager's wait is armed on while workers are in flight,
  so a worker's report, a pull request's checks finishing and a question
  addressed to it each end the wait.
- What happens when none of those arrives: the one bound on the wait and
  the check it runs.
- How the workflow keeps exactly one wait armed: arming it, re-arming it
  after each wake, and noticing when it has died.
- The changes the wait needs in the workflow engine, where an event gives
  the manager no signal today (a question raised to it).
- How a reviewer confirms the outcome in a fresh workspace with the released
  tools.

### Out

- Waking a session stalled on a permission prompt or a usage limit. niwa's
  session watch owns that, and a manager stuck on a prompt can't take any
  wake this work arms.
- Any new wake path in niwa. niwa's observer is meant to be the only thing in
  niwa that wakes a dispatched session; this work either stays inside the
  manager's own session or goes through that observer, and adds nothing
  beside it.
- How a delegate's result reaches the manager's record. That has its own
  owner; this work covers the manager waking on the result, not how the
  result is recorded.
- The worker's own wait on its CI run. A worker that idles on CI is a gap in
  the worker's workflow; this work makes the manager notice the finished run
  whether or not the worker does.
- Making messages between sessions more reliable. A message from a worker
  still wakes the manager the way the harness delivers it; this work doesn't
  change delivery.
- Reducing what a wake costs once it happens (the size of what the waiting
  step sends each tick). Another piece of work owns per-wake cost.
