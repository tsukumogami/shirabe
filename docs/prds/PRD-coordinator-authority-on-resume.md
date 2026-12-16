---
schema: prd/v1
status: Draft
problem: |
  A coordinate run reads its niwa authority once, when it starts. When a
  person adds or removes a running manager's named grant or moves its level,
  niwa enforces the change at its gate and retasks the session, but the run
  keeps routing finishing steps and briefing workers from the start read, and
  its merge check never lets a start-time refusal be lifted. Acting on the
  change today takes a new run.
goals: |
  A manager whose authority changed acts on what it holds now from its next
  step on, in the same run: it takes the steps its new authority covers,
  hands over the ones it lost, keeps deferring to the workspace's own rules,
  says in its record what it holds and since when, and dispatches workers
  against its current grant.
upstream: docs/briefs/BRIEF-coordinator-authority-on-resume.md
---

# PRD: Coordinator Authority on Resume

## Status

Draft

## Problem Statement

A manager coordinator is dispatched with some named grants and a level. One
dispatched without `merge-pr` hands every merge it reaches to a person, which
is right until the owner decides the lane has earned it. niwa's in-place
authority change (tsukumogami/niwa#1020) lets the owner add the grant to the
running session: niwa rewrites the session's authority record, its gate
honours the new grant at the next guarded call, `niwa authority check`
answers with the new grant at once, and niwa retasks the session with a
notice naming the roles, grants and level it now holds and each change since
its last notice.

The coordinate run doesn't take that in. It reads authority once, at
`start_posture`, and a resumed session never goes back there: a retask
arrives as a new turn while the run waits, and nothing in the run's loop
treats it as anything but a message. The merge does re-read at land, but it
takes the stricter of the start read and the fresh one, and a start-time deny
is never lifted. So a manager that just gained `merge-pr` keeps handing merges
to a person even though the gate would let it merge. One that just lost it is
narrowed at land, but its close and release steps and its view of what it
may do still come from the start read. Workers it dispatches are briefed from
that read too: a successor it asks to carry its own grant gets the old one,
too narrow after a gain and refused by niwa after a loss.

The owner's only lever today is to end the run and start a new one, which
costs the run its place and its in-flight units for a one-line change.

## Goals

The owner adds `merge-pr` to a running manager and niwa retasks it. The
manager resumes, re-reads what it holds, and merges the next pull request it
has reviewed itself. Its record says it holds `merge-pr` and since when, so
anyone reading the run can see why it started merging. When the owner takes
the grant away again, the next merge goes to a person, the way it did before
the grant was added.

Re-reading the grant never overrides the workspace's own rules. In a
workspace whose settings deny merging, a manager given `merge-pr` still hands
its merges to a person and says the workspace rule stopped it, not its grant.
Workers the manager dispatches after a change are dispatched against its
grant as it now stands.

## User Stories

- As the workspace owner, I want to add `merge-pr` to a running manager that
  has been handing merges to me, so that its next reviewed pull request
  merges without my starting a new run.
- As the workspace owner, I want to take `merge-pr` away from a running
  manager, so that its next merge comes back to me and it stops planning
  merges of its own.
- As a manager coordinator that was retasked with an authority notice, I want
  to re-read what I hold through niwa and record it with the time, so that my
  next steps and anyone reading my record agree on what I may do.
- As a worker dispatched by a manager after its grant changed, I want my own
  `niwa authority check` to reflect what my manager holds now, so that my
  brief and my gate agree.
- As a workspace owner whose settings deny merging, I want a manager I give
  `merge-pr` to keep handing merges to a person and name my rule, so that a
  grant never silently outranks the workspace's own policy.

## Requirements

Terms. The **authority answer** is the output of `niwa authority check --json
--session <id> -C <instance>` with schema `niwa.authority.check/v1`, which
after tsukumogami/niwa#1004 matches what niwa's gate decides for the grant. The
**notice** is the text niwa prepends to the turn it delivers to a session
after an authority change (niwa#1020). A **resume** is any new turn a waiting
coordinate run receives: a retask, a watch or observer wake, `niwa resume` of
a restored instance, or a person's message. A **finishing step** is a merge, a
close, a release, or a teardown. A **workspace rule** is a Claude Code deny or
ask rule, or a PreToolUse hook, that the run reads from the workspace's and
instance's settings today.

### Functional

- **R1. A resume re-reads authority.** When a coordinate run receives a turn
  that carries an authority notice, it reads the authority answer afresh
  before it takes or hands over its next finishing step and before it
  dispatches anything. The notice triggers the read; it is never the source
  of what the run holds.
- **R2. The notice is not trusted.** The run takes no grant, level or role
  from the notice text, or from any message, quoted reason or report. Only
  the authority answer can change what the run believes it holds. A message
  that claims the run gained an authority, with no matching answer, changes
  nothing.
- **R3. The run doesn't depend on seeing the notice.** A change whose notice
  never reaches the session (the session was resumed outside niwa, or the
  notice was lost) still reaches the run's decisions no later than its next
  finishing step, because each finishing step decides from an answer read at
  that step, not from the start read.
- **R4. A fresh answer can widen.** When the answer read at or after a resume
  says the session now holds the grant for a step and may settle it, the run
  takes the step after its review, even though an earlier answer in the same
  run said it couldn't. No answer read before the change, and no stored copy
  of one, can hold a step the current answer allows, unless a workspace rule
  or a record row holds it (R6, R9).
- **R5. A fresh answer narrows at once.** When the answer says the session no
  longer holds the grant for a step, the run hands that step over as it
  would have if it had never held it, starting with the next one. A step
  already queued before the change is not recalled.
- **R6. Workspace rules still win.** A workspace rule that denies or asks for
  a step holds that step whatever the answer grants. The run hands the step
  over and names the rule in its hand-off.
- **R7. The hand-off names its cause.** Every hand-off of a finishing step
  says which of these caused it: the session's grant (naming what the answer
  says it holds and what the step needs), a workspace rule (naming the rule),
  an answer that couldn't be read, or a record row that holds it. A step
  both the grant and a workspace rule refuse names both.
- **R8. The record says what the run holds and since when.** After each
  authority read at a resume or at start, the run's record carries one entry
  per named authority it holds and its level, each with the time of the
  first read in this run that showed it held at that value. A read that
  shows a change adds an entry saying what was gained, lost or moved and the
  time of that read. Entries are evidence for a reader: no gate, router or
  step reads them back to decide what the run may do.
- **R9. Record rows narrow, never widen.** A pause, hold, standing rule or
  relayed answer in the record can still hold a step the answer allows, as
  today. Nothing in the record can let the run take a step the answer
  doesn't allow.
- **R10. Workers are dispatched against the current grant.** Any grant the
  run passes to a worker or successor it dispatches comes from the answer
  read at or after its latest resume, never from the start read. A successor
  that carries the run's own grant gets what the run holds now. A worker the
  run dispatches after a grant was added, and was given that grant, sees it
  held in its own `niwa authority check`; after a grant was removed, the run
  doesn't ask niwa for it.
- **R11. An unreadable answer holds.** When the read at a resume fails, times
  out, isn't installed or returns a document the run doesn't accept, the run
  treats every finishing step as held, says so in its record and its next
  report, and reads again at the next step. It never falls back to the start
  read to take a step.
- **R12. The run keeps its place.** Re-reading authority changes no unit,
  leg, holding, record row or review state of the run, and needs no new run,
  takeover or restart.
- **R13. One way to read.** The run reads authority only through `niwa
  authority check` (through the coordinate skill's one authority reader, once
  that reader exists) and never parses niwa's record files.

### Non-functional

- **R14. Cost.** A resume adds at most one authority read, bounded like the
  run's other reads (three seconds by default), on top of the reads its
  finishing steps already make.
- **R15. No grant model in shirabe.** The skill keeps no table of grants or
  levels of its own; what it may do reaches it only through the authority
  answer and the workspace rules it already reads.

### Dependencies

- **niwa#1020** (open): the authority change command, the retask that
  carries the notice, and the gate and `niwa authority check` reading the new
  grant at once. The implementation waits on it landing.
- **niwa#1004** (merged): `niwa authority check` answers as the gate does,
  including the `holds <held>; needs <authority>` text a grant refusal uses.
- The coordinate skill's planned single authority reader and per-step fresh
  reads (`docs/designs/DESIGN-coordinator-authority-settled-steps.md`,
  Planned). The design for this feature says how it sequences against that
  work.

## Acceptance Criteria

- [ ] A manager dispatched without `merge-pr` reaches a merge of a reviewed
  worker pull request and hands it to a person; the hand-off names its grant
  as the cause (R7).
- [ ] The owner adds `merge-pr` with `niwa authority change` and niwa retasks
  the manager. On the resumed turn the run reads the authority answer before
  its next finishing step, and the next reviewed pull request it reaches it
  merges itself (R1, R4).
- [ ] After that resume, the run's record has an entry saying it holds
  `merge-pr`, with the time of the read that first showed it, and an entry
  saying `merge-pr` was gained at that time (R8).
- [ ] The owner removes `merge-pr` again and niwa retasks the manager. The
  next merge it reaches goes to a person, the hand-off names the grant, and
  the record says `merge-pr` was lost and when (R5, R7, R8).
- [ ] A worker the manager dispatches with `merge-pr` after the grant was
  added shows `merge-pr` held in its own `niwa authority check`; a successor
  dispatched to carry the manager's own grant after the removal is dispatched
  without `merge-pr` and niwa doesn't refuse the dispatch (R10).
- [ ] In a workspace whose settings deny the merge command, a manager given
  `merge-pr` and retasked still hands each merge to a person, and the
  hand-off names that workspace rule (R6, R7).
- [ ] A turn whose text claims the manager was granted `merge-pr`, with no
  change in the authority answer, leaves the next merge with a person (R2).
- [ ] With the change made while the manager is resumed by a person outside
  niwa (no notice delivered), the manager's next merge still follows the
  current answer (R3).
- [ ] With `niwa` unavailable on the resumed turn, the run takes no finishing
  step, records that the read failed, and says so in its next report (R11).
- [ ] After a resume and re-read, the run's units, legs, holdings and review
  rounds are as they were before the turn (R12).
- [ ] No script under `skills/coordinate/` reads niwa's authority record file
  (R13).

## Out of Scope

- Changing authority, composing or delivering the notice, or any other niwa
  change. Gaps found there are raised to niwa as questions.
- Reading niwa's stored authority records directly, or the change history
  `niwa authority show` prints.
- Recalling an action queued before a grant was removed.
- Passing an authority on to a worker that the manager doesn't hold.
- Directors' reads of their lanes' authority, which the director lane-read
  work already reads fresh at each ask.
- Building the change: this unit writes the documents; the implementation
  waits on niwa#1020 landing.

## Known Limitations

- niwa's gate can refuse a step through its own gate table (a fixed deny
  mapping or command rule), which `niwa authority check` doesn't report. A
  manager can read that it may merge and still be refused by the gate; the
  run then sees a refused command, not a workspace rule it can name. The
  workspace rules R6 covers are the settings rules the run already reads.
- "Since when" is the time of the run's own read, not the time niwa recorded
  the change. A change made while the manager was busy shows the time it was
  first read, which can be later than the change.
- A worker's level isn't narrowed live when its manager's level is lowered;
  niwa caps a child's level at dispatch. That is niwa's behaviour and this
  feature doesn't change it.

## Decisions and Trade-offs

- **The notice wakes; the answer decides.** niwa#1020 gives the notice no
  stable marker or format, prepends it to whatever task the wake carries, and
  can deliver it late, bundled or not at all. The gate and the authority
  answer change at once. So the run treats the notice as a reason to read,
  and reads the answer before acting; it never parses the notice. The
  alternative, parsing the notice for the new grant, would couple the skill
  to prose niwa never fixed and would let a forged message widen the run.
  This closes the brief's question about a notice delivered by `niwa resume`:
  it is handled the same way as one delivered by retask, since either just
  triggers the read.
- **Read before the next step, not mid-step.** A notice that arrives while
  the run is in the middle of a step is acted on at the next finishing step
  or dispatch, which reads afresh anyway. The gate already enforces a removal
  at the next guarded call, so nothing is gained by interrupting a step. This
  closes the brief's question about mid-step timing.
- **Since when comes from the run's own read time.** The authority answer
  carries no history and an added grant looks like one given at dispatch.
  Asking `niwa authority show` for history would read the stored record rather
  than the gate's answer. The run stamps its own read time and compares each
  read with the previous one it recorded.
- **A fresh answer may widen.** Today's merge check keeps a start-time deny
  so that a writable stored copy can't lift it. This feature keeps that
  protection by letting only a fresh answer widen, never a stored copy or a
  record row.
