---
schema: brief/v1
status: Draft
problem: |
  A shirabe workflow run that stops to wait on CI, a review, the sessions it
  dispatched or the owner records nothing about that wait unless the agent
  declares it by hand, which it usually doesn't. From outside, every such stop
  reads as idle, and nobody can tell a stop something will end from one that
  will sit until a person looks.
outcome: |
  Whoever looks at a stopped shirabe run, a person or a program, reads from
  koto what the run waits on and whether anything will wake it, without the
  agent having done anything. A stop that can't be recorded that way is a
  known, listed case with a stated reason, not a silent gap.
---

# BRIEF: Template-Declared Waits

## Status

Draft

## Problem Statement

shirabe's workflow skills run on koto templates, and a lot of what those
templates do is wait. `/work-on` sits on CI after it opens a pull request.
`/execute` waits on the pull request it finalizes. `/coordinate` waits on the
workers it dispatched and on the request legs it opened. `/scope` and
`/execute` can end a turn waiting on a question they raised for the owner.
Each of these is a moment where the run stops and something outside it has to
happen before it can go on.

None of those stops is recorded. koto now keeps a record of what a session
waits on: the items it is stopped on, whether any of them will signal the
session, and which of its open needs are holding it up. A session gets that
record only by declaring it. An agent can declare one by hand with a koto
command, but shirabe's directives don't ask for it, and an agent following a
long directive rarely adds a step nobody asked for. So the record stays empty,
and a shirabe run parked on CI reads exactly like a run that stopped with work
left and nothing coming.

That matters most when the owner isn't watching. One person running many
sessions has to find, among the stopped ones, the few that need them. A stalled
run that nothing will wake holds work up until someone happens to look, and
right now the tools that watch sessions can only guess which stops those are.

koto shipped a way for a template to declare a state's wait itself, so entering
the state records it. shirabe's templates don't use it yet, and shirabe's
declared koto minimum is older than the release that has it, so a template
that used it today wouldn't load for anyone running the minimum.

Not every waiting stop can be declared this way. koto refuses a wait on a
terminal state, and some of shirabe's waiting stops end at one. Some waits
name a target only the agent knows at the time, such as a check name or a
pull request address that no variable or stored value holds. Those stops will
keep reading as unarmed, and today nothing tells a reader whether that is
expected or a fault.

## User Outcome

The owner scanning a dozen stopped sessions can tell, from what koto reports,
which shirabe runs are parked on something that will wake them (a CI run, a
dispatched worker, a child session) and which are stuck. They stop opening
sessions just to find out what each one is doing.

A program that checks stopped sessions for faults gets a fact instead of a
guess for every shirabe run that stops in a waiting state, and for the few
stops that can't carry a record it can look up that the gap is known and why.

Someone changing a shirabe template finds out, before the change merges, when
they've added a waiting stop with no record and no documented reason, so the
coverage doesn't decay as the templates grow.

## User Journeys

**The owner checks on a fleet of sessions.** The owner has several
`/work-on` and `/execute` runs going and steps away. When they come back, the
runs that opened pull requests and are waiting on CI read as armed, waiting on
named checks, and the one run that stopped on a question reads as waiting on
that question. The owner answers the question and leaves the rest alone.

**A stalled-session checker sweeps a coordinator.** A program sweeps the
sessions under a `/coordinate` run looking for stops nothing will wake. The
coordinator, sitting in the state where it waits for its dispatched workers,
reads as armed on those sessions, so the checker leaves it alone. A run
that ended at a terminal waiting state reads as unarmed, and the checker
finds that state on shirabe's list of stops that can't carry a record, which
tells it the stop is expected rather than a fault.

**A contributor adds a waiting state.** A contributor adds a new state to
`/execute` where the run waits on a review. The test suite fails because the
state ends a turn waiting but neither carries a wait nor appears on the
documented list. The contributor adds the wait, or adds the state to the list
with its reason, and the test passes.

## Scope Boundary

**In:**

- Recording the wait in every shirabe workflow state where a run stops
  waiting on something outside it and the template can say what that is.
- A short documented list of the waiting stops that can't be recorded this
  way, each with its reason.
- Raising shirabe's declared koto minimum to the release that understands
  template-declared waits, so the templates load.
- Tests that keep the recorded waits, the documented list and the templates
  in agreement.
- Deciding, for a wait whose target only the agent knows, whether the
  template captures that target earlier so it can be recorded, or leaves the
  stop on the list.

**Out:**

- Waking stalled sessions, or noticing and reporting them. Those are readers
  of the record, built elsewhere.
- How the owner's window or any other tool displays waits.
- Changes to koto itself. This work uses what koto shipped.
- Workflow skills that don't run on a koto template, whose stops stay
  undeclared.
- Changing what any workflow does when it waits. A run waits on the same
  things in the same places; only the record is new.

## Open Questions

- Whether shirabe's question-asking paths should tag the owner's dialog with
  the question's identity and declare the wait right before it, as koto's
  design suggests, or leave that for separate work. The PRD should decide and
  say why.
- The order the templates are converted in, given they ship together in one
  change.
