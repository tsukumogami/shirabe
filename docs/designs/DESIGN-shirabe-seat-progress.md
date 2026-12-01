---
schema: design/v1
status: Draft
problem: |
  The seat dashboard document shows each seat's holder, unit, workflow state
  and last koto write, but not what a seat running work-on, execute, deliver,
  scope or coordinate is doing now, what it has produced, what it is blocked
  on and who that waits for, or what comes next. The operator still asks a
  coordinator, whose progress view renders a pick fact written at one step
  only, so a run stuck at an escalation shows a frozen row with no signal.
  This design decides how those cells are derived from what the skills
  already record in koto, without any agent writing anything new for the
  view, and how a cell that may be stale says so.
---

# DESIGN: Seat progress for the workflow skills

## Status

Draft

## Context and Problem Statement

`docs/designs/DESIGN-shirabe-dashboard-read.md` fixes one producer in the
shirabe binary that prints the `shirabe-dashboard/v1` document: a seat
entry per seat, a progress table per coordinator, and a session section per
holder. Every value in it is a fact with a time and one of seven sources, and
each fact carries a reserved `mark` slot that this design fills. That
document tells the operator who holds a seat and what state its workflow is
in. It doesn't say what the seat is doing in words the operator can act on,
what it has produced so far, what it is waiting for and from whom, or what
it will do next.

For seats running the five workflow skills (work-on, execute, deliver, scope
and coordinate), this design adds those cells. Each is derived from what the
skill and its scripts already give koto: the workflow state and its gates,
the context keys the scripts write, the evidence submitted at transitions,
and the question records koto keeps. No agent writes anything new for the
view, and no koto call an agent makes costs more than it did.

## Decision Drivers

- **Agents write nothing new.** Every cell comes from records the skills
  already make. A template change is allowed only when it adds no step and no
  koto call to the agent.
- **Never silently stale.** A cell either matches the record and GitHub at
  read time or carries when it was computed and marks what may be stale.
- **One document, one producer.** The cells live in the dashboard document
  from its one producer, redacted once. A change this design needs to that
  document is a change to it, not a second producer.
- **Real names.** Every state and gate shown is a real one in the shipped
  template, through a display mapping that hides internal steps and repeat
  visits.
- **Addressee at every level.** "Blocked on" names who the need waits for:
  a worker's manager, a manager's seat above, a person only when the need is
  addressed to one.
- **Blanks are counted.** Where koto holds no answer the cell is null with a
  reason, so the view can count the blanks.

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
