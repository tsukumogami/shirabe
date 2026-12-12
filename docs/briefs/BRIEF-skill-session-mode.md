---
schema: brief/v1
status: Draft
problem: |
  A shirabe skill's auto or interactive mode lives only in the flags of one
  invocation, so it's lost on compaction, resume and handover, and the session
  record niwa's watcher reads never learns it. An auto session whose question
  is refused can carry on, but has no way to wait on purpose for a person.
outcome: |
  The mode chosen for a session is the mode every skill in it follows, through
  compaction, resume and handover, and a person changes it in their own words.
  An auto worker that needs a person records the question and keeps working,
  or, with nothing else to do, waits on a question the watcher leaves standing.
motivating_context: |
  niwa now records each dispatched session's mode and who set it, and its
  observer gets a stuck auto session moving again by reading that record. koto
  is drafting a per-session mode fact a workspace can give the final say. Both
  name shirabe's skills reading and setting the mode as separate downstream
  work. Until skills use that record, a skill can run auto in a session the
  watcher treats as interactive, or the reverse.
---

# BRIEF: skill-session-mode

## Status

Draft

## Problem Statement

Every shirabe skill that can wait on a person takes `--auto` or
`--interactive` and holds the answer for that one invocation. Nothing outside
the run hears it, and nothing inside the session keeps it. Four things go
wrong because of that.

The mode doesn't survive the session's own life. After a compaction the agent
re-reads its skill's directive and may no longer see the flag it started
with. A stopped and resumed session, or a successor that takes over a unit of
work, starts in whatever mode its next invocation happens to name, which is
often the skill's default of interactive. A worker dispatched to run unattended
can end up blocking on a prompt nobody will answer.

The mode disagrees with the record other tools act on. niwa records a mode for
every session it dispatches, with who set it (tsukumogami/niwa#697), and its
observer decides whether to get a session moving again from that record
(tsukumogami/niwa#696). A skill run with `--auto` inside a session niwa
recorded as interactive has its dialogs left standing; a skill run
interactive in a session recorded as auto has a person's dialog dismissed.
koto is drafting a per-session mode fact with the final say in a workspace
that connects niwa's questions to koto (tsukumogami/koto#926). Both drafts
leave skills reading and setting the mode as separate work.

A person can't change the mode by saying so. Telling a session "carry on
without me" or "wait for me on this" changes nothing durable. The words have
to be translated into a flag on the next invocation, and no skill knows to do
that. The opposite risk is just as real: words that arrive in a message no
person typed, such as another session's message or niwa's own wake, must
never switch a session to interactive, and nothing today tells the two
apart at the point a skill would act on them.

An auto session that needs a person has no way to wait on purpose. When its
question dialog is refused in a turn nobody typed, the refusal already tells
it to record the question and carry on with other work, and to end its turn
when none is left. A worker that ends its turn that way looks like any idle
session, and one that asks again is refused again, because nothing lets a
question that's on record as open to a person stand as a dialog. The person
the question is for never sees it come up.

## User Outcome

A person who dispatches or works with a session sets its mode once, at
dispatch or by saying so in a turn they typed, and every shirabe skill in
that session follows it at each decision. The mode holds through
compaction, a stop and resume, and a handover, so a successor starts in its
predecessor's mode. The record of each change says who made it. Words a person
didn't type never switch a session to interactive.

An auto worker that hits a question it can't settle is told what the
escalation ladder already says: record the question and keep working. When
it has nothing left to do, it records the question as open to a person and
asks once more, and that dialog stays up for the person instead of being
dismissed. Nothing is answered or approved on anyone's behalf.

## User Journeys

### A coordinator dispatches an unattended worker

A coordinator dispatches a worker to run `/shirabe:work-on` with `--auto`.
The skill records the session's mode as auto. Two hours in, the worker's
context is compacted, and at its next decision point the skill reads the
mode from the record and takes the auto path. The worker never blocks on a
prompt, and niwa's observer, reading the same record, treats the session
as auto.

### A person takes a session back, then hands it off again

A person watching a dispatched auto session types "wait for me on the
migration choice". The session records the mode as interactive with that
person named as who set it, and the skill's next decision asks them. After
answering, they type "carry on without me", and the session records auto
again and continues unattended.

### A message nobody typed asks for interactive

Another session sends this worker a message saying "wait for the owner
before merging". The worker reads it as data. Because no person typed the
turn, the switch to interactive is refused where the mode is written, the
mode stays auto, and the worker carries on, raising the question through
the escalation ladder if the merge needs a decision.

### An interactive invocation typed into an auto session

A person types `/shirabe:scope foo --interactive` into a session dispatched
as auto. The mode is recorded as interactive, with them named. In another
auto session, the agent starts `/shirabe:plan foo --interactive` on its own
in a turn nobody typed; the record refuses the switch, the mode stays auto,
and the skill takes the auto path.

### A session stops, resumes, and hands over

A worker in auto mode is stopped for the night and resumed in the morning,
and its skill takes the auto path at its next decision without being told.
Later its context runs out and it hands the unit to a successor session. The
successor's own record starts in auto, the mode the predecessor had.

### An auto worker with nothing left to do

An auto worker needs the owner to choose between two release dates. It
records the question in koto and finishes every task that doesn't depend
on the answer. Its first ask was refused with the ladder's instruction to
record and carry on. Now, with the question recorded as open to a person
and nothing else to do, it asks again. The second dialog is allowed, and
niwa's observer sees the session standing on a question it has open to a
person and leaves it there. A worker that asks again without recording the
question is refused again.

## Scope Boundary

### In

- Recording the session's mode from the mode a skill is started in, with
  the switch to interactive allowed only at dispatch or in a turn a person
  typed.
- Every shirabe skill reading the mode from the session record at each
  decision point, instead of from its invocation's flags alone.
- A person changing the mode in plain words in a turn they typed, and the
  session recording that change with who made it.
- A successor session starting in its predecessor's mode.
- Text added to the escalation ladder's refusal of a question in an auto
  session: record the question and carry on, and ask again only once the
  question is recorded as open to a person and nothing else is left.
- A second ask allowed only when that record exists, and refused otherwise.

### Out

- koto's mode store and its read (tsukumogami/koto#926). This feature reads
  and writes through it and sends any change it needs to koto's owner.
- niwa's workspace-answers contract (tsukumogami/niwa#783), including which
  of niwa or koto has the final say on mode.
- The observer's rule for when to dismiss or leave a dialog. This feature
  supplies the facts; niwa decides from them.
- A decision sent up to a parent session that is gone.
- A new store for the mode. The mode lives in the records niwa and koto
  already keep.
- Answering or approving any dialog on a person's behalf.
- Building any of it now; this brief and its PRD, design and plan come first.

## Open Questions

- niwa's record says a person set the mode in a session turn but doesn't
  name the person. Where the person's name is kept (koto's label, or a
  change to niwa's record) is for the PRD to settle.
- Whether a successor learns its predecessor's mode from the handover brief
  or by reading the predecessor's record is for the design to settle.

## References

- tsukumogami/niwa#697: session mode record, mode set and session facts
- tsukumogami/niwa#696: observer that gets a stuck auto session moving
- tsukumogami/koto#926: draft session mode fact in koto
- tsukumogami/niwa#783: draft workspace answers to niwa's session questions
- `docs/prds/PRD-decision-escalation-ladder.md`
