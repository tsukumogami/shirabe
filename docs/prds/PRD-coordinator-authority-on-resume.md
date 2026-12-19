---
schema: prd/v1
status: In Progress
problem: |
  A coordinate run reads its niwa authority fresh at each merge, close and
  release, but nothing reads it when the session resumes, and the run keeps
  no record of what it holds or since when. When a person changes a running
  manager's named grant or level, niwa enforces the change at its gate and
  retasks the session, yet the run routes a step it can't take and briefs a
  successor carrying its own grant from the read it made at start, tries a
  merge the workspace's gate table will refuse, and can't tell anyone when
  its authority changed.
goals: |
  A manager whose authority changed acts on what it holds now from its next
  step on, in the same run: it reads its authority when it resumes, says in
  its record what it holds and since when, hands over a step niwa's gate
  table denies and names the deny, routes held steps from its latest read,
  and dispatches a successor against its current grant.
absorbed:
  - docs/briefs/BRIEF-coordinator-authority-on-resume.md
---

# PRD: Coordinator Authority on Resume

## Status

In Progress

Absorbed [BRIEF-coordinator-authority-on-resume](docs/briefs/BRIEF-coordinator-authority-on-resume.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because a change to a running manager's authority reaches
niwa's gate and `niwa authority check` at once, but not all of the coordinate
run's own decisions. When the brief was written the run read its authority
only at start. Since then shirabe#2806 made each merge, close and release
read it again at the step, so a grant added or removed now reaches the next
finishing step. What's left is everything around those steps: the read on
resume, the record of what the run holds and since when, the gate table's
denies, the routing of a held step and the grant a successor carries. This
document's Problem Statement states that in full.

The outcome it asked for is an owner who changes a manager's grant or level
and sees the resumed manager act on it: merging the next reviewed pull
request itself once it holds `merge-pr`, handing merges to a person again
once it loses it, still deferring to the workspace's own rules and naming
them, recording what it holds and since when, and dispatching workers against
its current grant. The Goals and User Stories carry those journeys, including
a change that lands while the manager is busy, which the Decisions and
Trade-offs section settles. The boundary it drew, reading only through
niwa's answer and leaving niwa's side, recall of queued actions and pass-on
of authority out, is in the Requirements and Out of Scope.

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

Since shirabe#2806 the coordinate run reads `niwa authority check` again at
each merge, close and release, through `posture-read.sh`, and decides the
step from that read in both directions. So a manager given `merge-pr` merges
the next reviewed pull request itself, and one that loses it hands the next
merge over. Since shirabe#2810, `merge-exec.sh` runs no niwa lookup of its
own; niwa's workspace hook decides the `gh pr merge` call. That covers the
finishing steps. Five gaps remain.

A resume doesn't read. A retask arrives as a new turn while the run waits,
and nothing in the run's loop treats it as anything but a message, so the run
has no current view of its authority between finishing steps.

The run doesn't say what it holds or since when. The read at each step
decides and is thrown away. niwa's answer now dates each held authority
(`since`) and the level (`level_since`), but nobody reading the run's record
can see when it started or stopped holding `merge-pr`.

A gate-table deny isn't seen. niwa's answer now lists, under each point, the
gate operations the authority covers and marks each one the workspace's
`[gate]` table denies. The run ignores those marks, so a manager holding
`merge-pr` in a workspace whose table denies `pr-merge` tries the merge and
the gate refuses it, and the owner learns about the table only from the
failure.

Routing and dispatch work from the start read. `need-check.sh` decides
whether a held step goes to the dispatcher, the run's `reports-to` or a
person from the stored `coord/posture.json`, and `dispatch-worker.sh` builds
`grant: own` for a successor from the same stored read, on the stated
assumption that niwa never changes a running session's grant. A successor
asked to carry the run's grant gets the old one: too narrow after a gain,
and refused by niwa after a loss.

A failed read leaves no trace. When the lookup fails, the step falls back to
reading the workspace's settings, as it should, but the run records nothing
about it, so a run that has been reading the settings for an hour looks the
same as one acting on its grant.

## Goals

The owner adds `merge-pr` to a running manager and niwa retasks it. The
manager resumes, re-reads what it holds, and merges the next pull request it
has reviewed itself. Its record says it holds `merge-pr` and since when, so
anyone reading the run can see why it started merging. When the owner takes
the grant away again, the next merge goes to a person, the way it did before
the grant was added, and the hand-off says the grant is why.

Re-reading the grant never overrides the workspace's own rules. In a
workspace whose settings deny merging, a manager given `merge-pr` still hands
its merges to a person and says the workspace rule stopped it, not its grant.
In one whose gate table denies `pr-merge`, it hands the merge over without
trying it and names the table. Workers the manager dispatches after a change
are dispatched against its grant as it now stands.

## User Stories

- As the workspace owner, I want to add `merge-pr` to a running manager that
  has been handing merges to me, so that its next reviewed pull request
  merges without my starting a new run.
- As the workspace owner, I want to take `merge-pr` away from a running
  manager, so that its next merge comes back to me and it stops planning
  merges of its own.
- As the workspace owner, I want to move a running manager's level, so that
  who settles its steps follows the new level from its next step on.
- As a manager coordinator that was resumed, I want to re-read what I hold
  through niwa and record it with niwa's time, so that my next steps and
  anyone reading my record agree on what I may do.
- As a person reading a manager's record later, I want to see what it held,
  what changed and when, so that I can tell why it started or stopped
  merging.
- As a worker dispatched by a manager after its grant changed, I want my own
  `niwa authority check` to reflect what my manager holds now, so that my
  brief and my gate agree.
- As a workspace owner whose settings or gate table deny merging, I want a
  manager I give `merge-pr` to keep handing merges to a person and name my
  rule or my table, so that a grant never silently outranks the workspace's
  own policy.
- As the workspace owner, I want a manager that can't reach niwa to tell me
  it fell back to the workspace's settings, so that I can tell a run acting
  on its grant from one that couldn't read it.

## Requirements

Terms.

- The **authority answer** is the output of `niwa authority check --json
  --session <id> -C <instance>` with schema `niwa.authority.check/v1`, which
  after tsukumogami/niwa#1004 matches what niwa's gate decides for the
  session's grant and level.
- A **read** is one run of that command by the coordinate run, made through
  `posture-read.sh`'s lookup. A read is **accepted** when the lookup answers
  with a `bound` document that `posture-read.sh` takes as usable: exit 0
  within the time bound, schema `niwa.authority.check/v1`, about this
  session, and every state, grant, level, decider and author-exclusion value
  one the reader accepts, with the since-when and gate members (below) well
  formed where present. A read is **unreadable** when niwa was asked and the
  lookup failed: a non-zero exit, the time bound, a document the reader
  doesn't know, or an answer about another session. A well-formed answer
  that isn't `bound` (`not-dispatched`, `record-unusable`), or a lookup that
  never ran because niwa, a session id or an instance root is missing, is
  neither: the run holds no named grant to record.
- The **settings reading** is what `posture-read.sh` decides from the
  workspace's and instance's permission settings alone, with no grant: the
  reading every step falls back to when the answer isn't an accepted one
  (shirabe#2806), stamping its detail `grant lookup skipped: <reason>`.
- The answer **lets the session take** a step when it says the session holds
  the step's grant (`merge-pr` for a merge, `close-issue` for a close,
  `cut-release` for a release), names `session` as the step's decider, has
  author exclusion off, and doesn't mark the step's gate operation refused.
- A **gate-table deny** is an operation the workspace's `[gate]` table maps
  to `deny`, which niwa's gate refuses whatever the session holds. The
  answer lists, under each point named after an authority, the gate
  operations that authority covers, and marks each denied one `refused:
  true` with the table entry as its `source` and the gate's words as its
  `reason`. A point whose every operation is denied is itself `refused:
  true` (and answers `decider: person`); one with only some denied keeps
  its own answer. A step's **gate operation** is the one its command runs:
  `pr-merge` for a merge, `issue-close` for closing an issue and `pr-close`
  for closing a pull request, and `release-create` for a release. An answer
  that says `gate_table: unreadable` denies every operation, since the gate
  refuses every operation under such a table.
- An authority's **held-since time** is the `since` niwa's answer gives it,
  and the level's is `level_since`: the time of the newest change that added
  the authority or moved the level, or the dispatch time when none did. A
  missing member is unknown, and one marked `since_at_or_before` (or
  `level_since_at_or_before`) means at that time or earlier.
- The **notice** is the text niwa prepends to a turn it delivers to a session
  after an authority change (niwa#1020).
- A **resume** is any turn a coordinate run receives while it waits between
  pieces of work: a retask (with or without a notice), a watch or observer
  wake, `niwa resume` of a restored instance, or a person's message.
- A **finishing step** is a merge, a close, a release, or a teardown.
- A **workspace rule** is a Claude Code deny or ask rule, or a PreToolUse
  hook, that the run reads from the workspace's and instance's settings
  today.
- A **record row** is one of the rows the run keeps in its own record that
  can hold a step today: a pause, a hold, a narrowing row, or a person's
  relayed answer about what the run may take.
- The **baseline** is the run's last accepted read, kept in context key
  `coord/authority_read.json` with the outcome of its latest read. A run
  started before this feature has none until its first read after it.
- The **authority entries** are the part of the run's record this feature
  adds (R8), in record key `record/authority.jsonl`.

Requirements that shirabe#2806 already meets on main say so; this feature
keeps them and builds the rest.

### Functional

- **R1. Every resume reads.** On every resume, whether or not it carries a
  notice, the run makes one read before it takes or hands over its next
  finishing step and before its next dispatch, and records it (R8). The run
  doesn't try to recognise a notice.
- **R2. Messages are not a source.** The run takes no grant, level or role
  from the notice text or from any message, quoted reason or report. Only an
  accepted read changes what the run takes. A turn claiming the run gained
  an authority, a level or a role that the answer doesn't show changes
  nothing.
- **R3. Each finishing step reads.** Every merge, close and release reads the
  answer at the step and decides from that read, so a change reaches the
  step even when no resume or notice preceded it. Teardown keeps the source
  shirabe#2806 gave it: the permission settings, the session's launch mode
  and the own-worker teardown rule. Met by shirabe#2806.
- **R4. A fresh answer can widen.** When the read at a step lets the session
  take it, the run takes the step after its review, even when an earlier
  read in the same run did not. No earlier read and no stored copy of one
  holds the step. Only a workspace rule (R6), a gate-table deny (R7) or a
  record row (R9) can. Met by shirabe#2806 for the grant; the gate-table
  deny is new.
- **R5. A fresh answer narrows at once.** When the read at a step doesn't let
  the session take it, the run hands the step over by the same path a
  manager dispatched without that grant takes, with R7's cause. A step
  already queued, or a merge command already started, before the change is
  not recalled. Who the step goes to (the dispatcher, the run's
  `reports-to` or a person) follows the baseline, not the start read. When
  the latest read failed, the step is routed as a failed lookup is routed
  today (the `reports-to` row, else a person, naming the failed lookup). A
  run with no baseline routes the step to a person and names the missing
  baseline. The hand-over itself is met by shirabe#2806; routing by the
  baseline is new.
- **R6. Workspace rules still win.** A workspace deny or ask rule naming a
  step's command holds that step whatever the answer allows. The run doesn't
  trigger the ask prompt: it hands the step to a person and names the rule.
  Met by shirabe#2806, apart from the merge hand-off's wording (R7).
- **R7. The hand-off names its cause.** Every hand-off of a merge, close or
  release names the cause the step's read gives, with its source: the grant
  (what the answer says the session holds and what the step needs, or the
  decider it names), a gate-table deny of the step's gate operation (naming
  the operation and the table entry and reason niwa gives, or the unreadable
  table), a workspace rule (naming the rule), a fallback to the settings
  reading (naming the failed or skipped lookup), or a record row (naming the
  row). A gate-table deny is named ahead of the grant's own answer, since a
  grant change wouldn't let the step through. A step whose gate operation
  the answer marks refused, or whose answer says `gate_table: unreadable`,
  is handed to a person naming the deny, never attempted, so the gate never
  has to refuse it.
- **R8. The record says what the run holds and since when.** The first
  accepted read a run records writes an authority entry (`start`) for each
  named authority it holds and one for its level, each carrying its
  held-since time from the answer. After each later accepted read that
  differs from the baseline, the run writes one entry per difference:
  `gained` (an authority newly held, or held with a newer `since`, which is a
  removal and re-add between two reads), `lost`, or `moved` (for the level,
  including a newer `level_since`), with the authority or level. A `gained`
  or `moved` entry carries niwa's change time (`since` or `level_since`, with
  its at-or-before mark when niwa gives one), not the read's time; a `lost`
  entry carries the read's time, since the answer doesn't date a removal,
  and says so. An unreadable read writes an `unreadable` entry naming how it
  failed, once per run of consecutive failures. Every entry also carries the
  read's time. A read that matches the baseline writes nothing. Every read
  the run makes is recorded this way, at start, on resume, at a finishing
  step and before a dispatch. The run's progress view shows each held
  authority and the level with the held-since time the baseline gives, or
  `unknown` when niwa gives none, and a line naming the latest read when it
  failed. No gate, router or step reads the entries back to decide what the
  run may do.
- **R9. Record rows narrow, never widen.** A record row can hold a step the
  answer lets the session take, as each row kind does before this change. No
  record row can let the run take a step the answer doesn't allow. Met by
  shirabe#2806.
- **R10. Dispatch uses the current grant.** Before a dispatch that passes
  any authority (a named list, or `own`), the run makes one read. `own`
  resolves to the grant that read shows when it is accepted, and to no named
  authority when the answer is well formed but not `bound`, as today. Under
  an accepted read, a named list may hold only authorities the read shows
  held; one naming any other is refused before launch, naming it. A
  dispatch that passes no authority makes no read. The run never asks niwa
  to pass an authority its latest read doesn't show.
- **R11. An unreadable read falls back and is recorded.** When a read at a
  finishing step is unreadable, the step reads the settings reading, as
  shirabe#2806 does: the detail carries `grant lookup skipped: niwa error`,
  the hand-off names the failed lookup, and a `record-unusable` answer still
  denies merge and release. The run writes an `unreadable` entry naming how
  the read failed (R8), leaves the baseline as it was, and says so in its
  next report through the progress view's line. It never treats an earlier
  read as current to take a step. A dispatch that passes authority needs an
  accepted read, since it can't pass what it can't see: on an unreadable read
  it is refused before launch, naming the failed read, and the run tries it
  again later. A dispatch that passes no authority goes ahead.
- **R12. The run keeps its place.** A resume and its read change none of the
  run's units, legs, record rows, or review rounds; only authority entries
  and the baseline change. No new run, takeover or restart is needed.
- **R13. One way to read.** The run reads authority only through `niwa
  authority check`, and every read this feature adds goes through
  `posture-read.sh`'s lookup, the one the finishing steps already use. The
  only other call under `skills/coordinate/` is `state-stored-set.sh
  --rules`, which reports a row's `session_allows` and decides nothing. No
  script or instruction under `skills/coordinate/` reads or tells the agent
  to read niwa's authority record file.

### Non-functional

- **R14. Cost.** A resume makes at most one read. A close and a release make
  one read each; a merge makes two, the land check's and the land step's
  just before the command, and `merge-exec.sh` makes none (shirabe#2810).
  A dispatch that passes authority makes one; one that passes none makes
  none. Recording a read makes no read of its own. Each read is bounded like
  the run's other niwa reads (three seconds by default).
- **R15. No grant model in shirabe.** The skill keeps no table of grants,
  levels or deciders of its own beyond the step-to-grant and
  step-to-operation mappings in the Terms; what it may do reaches it only
  through the authority answer and the workspace rules.

### Dependencies

- **niwa#1020** (merged, closing niwa#1046): the authority change command,
  the retask that carries the notice, the gate and `niwa authority check`
  reading the new grant at once, the since-when members (`since` per held
  authority, `level_since`) and the per-point gate operations with their
  `refused` marks and `gate_table: unreadable`.
- **niwa#1004** (merged): `niwa authority check` answers as the gate does,
  including the `holds <held>; needs <authority>` text a grant refusal uses.
- **shirabe#2806** (merged): the grant-first posture read at each finishing
  step, in both directions, with the fallback to the settings reading.
- **shirabe#2810** (merged): `merge-exec.sh` runs no niwa lookup.
- `docs/designs/DESIGN-coordinator-authority-settled-steps.md` (Planned)
  plans a shared reader, `authority-read.sh`. This feature doesn't need it:
  when that work builds it, `posture-read.sh`'s lookup moves into it and
  every read here follows.

## Acceptance Criteria

Each criterion runs against a coordinate run whose niwa answers come from a
niwa build that includes niwa#1020, or from a test double of `niwa authority
check` that returns the documents described. Checked criteria already hold
on main since shirabe#2806.

- [ ] A manager dispatched without `merge-pr` reaches a merge of a reviewed
  worker pull request and hands it to a person; the hand-off names the grant
  as the cause, with what it holds and `needs merge-pr` (R5, R7).
- [ ] The owner adds `merge-pr` and niwa retasks the manager. The run reads
  the answer on that turn before any finishing step, and merges the next
  reviewed pull request it reaches itself (R1, R4).
- [ ] After that resume, the authority entries show `merge-pr` `gained` with
  the `since` time niwa's answer gives, not the read's time, and the progress
  view shows `merge-pr` held since that time (R8).
- [ ] At the first read a run records, the authority entries hold one
  `start` entry per named authority the answer shows held and one for the
  level, each with the held-since time the answer gives it (R8).
- [ ] An answer with no `since` for a held authority records and shows it as
  unknown, and one marked `since_at_or_before` shows the time with "or
  earlier" (R8).
- [ ] A later resume with no authority change writes no authority entry (R8).
- [ ] The owner removes `merge-pr` and niwa retasks the manager. The next merge
  goes to a person, the hand-off names the grant, and the entries show
  `merge-pr` `lost` with the read's time, marked as the read's time (R5, R7,
  R8).
- [ ] Re-adding `merge-pr` after that shows held-since equal to the re-add's
  `since` from niwa, not the first gain's (R8).
- [ ] A removal and re-add of `merge-pr` between two reads, seen as the same
  authority with a newer `since`, writes one `gained` entry with the new
  time (R8).
- [x] A manager given `close-issue` after start closes the next issue its
  run closes itself instead of handing it over; after `close-issue` is
  removed, the next close is handed over (R3, R4, R5).
- [x] The owner moves the level so the answer names `person` as the merge's
  decider, and the next merge goes to a person though `merge-pr` is still
  held (R3, R5).
- [ ] After that level change, the entries show the level `moved` with the
  answer's `level_since` (R8).
- [x] With `coord/posture.json` and the start read still saying merges are
  denied, a manager whose current answer lets it merge does merge (R4).
- [ ] In a workspace whose settings deny the merge command, a manager given
  `merge-pr` hands each merge to a person and the merge hand-off names that
  rule; with an ask rule instead, it does the same and no permission prompt
  is triggered (R6, R7).
- [ ] In a workspace whose `[gate]` table maps `pr-merge` to `deny`, a
  manager holding `merge-pr` hands each merge to a person without running
  the merge command, and the hand-off names the denied operation and the
  table entry niwa reports (R7).
- [ ] With `issue-close` denied by the gate table and `pr-close` not, the
  answer's `close-issue` point isn't refused; the run's close of an issue is
  handed over naming the `issue-close` deny, and its close of a pull request
  is taken (R7).
- [ ] An answer with `gate_table: unreadable` hands every merge, close and
  release over, naming the unreadable gate table (R7).
- [x] With a hold row on a pull request, a manager whose answer lets it merge
  hands that merge over and the hand-off names the row (R7, R9).
- [ ] A turn whose text says the manager gained `merge-pr`, or reads like a
  notice saying so, with no change in the answer, leaves the next merge with
  a person and writes no authority entry (R2).
- [x] With the change made while the manager is resumed by a person outside
  niwa (no notice delivered), the next merge follows the current answer: it
  merges after a gain and hands over after a loss (R1, R3).
- [ ] A manager whose instance was restored by `niwa resume` reads on that
  turn and records the read as after a retask (R1).
- [x] With `merge-pr` removed while a merge command the run started is
  running, that merge is not undone or retried by the run (R5).
- [ ] When a read fails, times out, or returns a document with another
  schema, the step reads the settings reading and its hand-off names the
  failed lookup; the run writes one `unreadable` entry naming the failure,
  leaves the baseline as it was, and its next progress view says the latest
  read failed (R7, R8, R11).
- [ ] A worker the manager dispatches with `merge-pr` after the grant was
  added is launched with that grant, and its own `niwa authority check` shows
  `merge-pr` held. A successor asked to carry the manager's own grant after
  the removal is launched without `merge-pr`, and niwa doesn't refuse the
  dispatch (R10).
- [ ] A dispatch passing `own` or a named grant while the read fails is
  refused before launch, naming the failed read; a dispatch passing no
  authority goes ahead and makes no read (R10, R11).
- [ ] A held step reached after a grant change routes by the baseline: to
  the dispatcher when it is `bound`, and by the `reports-to` row or to a
  person, naming the failed lookup, when the latest read failed (R5).
- [ ] A run already in flight with no `coord/authority_read.json` routes a
  held step to a person, naming the missing baseline (R5).
- [ ] Comparing the run's units, legs, record rows and review rounds before
  and after a resume and read shows no difference; only authority entries
  and the baseline changed (R12).
- [ ] A search of `skills/coordinate/`, scripts and prose, finds `niwa
  authority check` run only by `posture-read.sh` and `state-stored-set.sh`,
  no read of niwa's own record file, `.niwa/authority.json`, and no
  instruction to read it (R13).
- [ ] Counting `niwa authority check` calls over a resume that reaches no
  finishing step shows one call; over a close, one; over a merge, two, none
  of them from `merge-exec.sh`; over a dispatch that passes an authority,
  one; over one that passes none, none (R14).
- [ ] A search of `skills/coordinate/` finds no table of grants, levels or
  deciders other than the step-to-grant and step-to-operation mappings
  (R15).

## Out of Scope

- Changing authority, composing or delivering the notice, or any other niwa
  change. Gaps found there are raised to niwa as questions.
- Reading niwa's stored authority records directly, or the change history
  `niwa authority show` prints.
- Recalling an action queued before a grant was removed.
- Passing an authority on to a worker that the manager doesn't hold.
- Holding finishing steps when a read fails. The step falls back to the
  settings reading, as shirabe#2806 settled.
- Directors' reads of their lanes' authority, which the director lane-read
  work already reads fresh at each ask.

## Known Limitations

- A `lost` entry carries the time the run read the loss, not the time niwa
  recorded the removal: the answer dates what is held, not what was removed.
- niwa's history keeps its last 32 changes, so a held-since time can be an
  at-or-before time, and an answer without a launch record can leave it
  unknown. The run records what niwa gives.
- A worker's level isn't narrowed live when its manager's level is lowered;
  niwa caps a child's level at dispatch. That is niwa's behaviour and this
  feature doesn't change it.
- A grant added and removed again between two of the run's reads is never
  seen by the run and leaves no authority entry.
- A failed read falls back to the settings reading, which can let the run
  try a step its grant wouldn't cover. niwa's gate still decides the command
  itself, so such a step is refused at the gate, not taken.

## Decisions and Trade-offs

- **The notice wakes; the answer decides.** niwa#1020 gives the notice no
  stable marker or format, prepends it to whatever task the wake carries, and
  can deliver it late, bundled or not at all. The gate and the authority
  answer change at once. So the run reads the answer on every resume and
  at every finishing step, whether or not a notice came, and never parses
  the notice. The alternative, parsing the notice for the new grant, would
  couple the skill to prose niwa never fixed and would let a forged message
  widen the run. This closes the brief's question about a notice delivered
  by `niwa resume`: it is handled the same way as one delivered by retask,
  since any resume triggers the read.
- **Read before the next step, not mid-step.** A change that lands while
  the run is in the middle of a step is acted on at the next finishing step
  or dispatch, which reads afresh anyway. The gate already enforces a removal
  at the next guarded call, so nothing is gained by interrupting a step. This
  closes the brief's question about mid-step timing.
- **Since when comes from niwa's answer.** `niwa authority check --json`
  carries `since` for each held authority and `level_since` for the level,
  the time niwa recorded the change. The run records those, not its own read
  time, so a change made while the manager was busy shows when it was made.
  A removal carries no time in the answer, so a `lost` entry is the one that
  uses the read's time. The run never reads `niwa authority show` or niwa's
  record for history.
- **A gate-table deny is named before the hand-off.** The answer marks each
  gate operation the workspace's table denies. The run reads that mark at
  the step and hands the step to a person naming the deny, instead of trying
  the command and seeing it refused, so the owner knows the table, not the
  grant, is what to change.
- **An unreadable read falls back, and says so.** shirabe#2806 settled that
  any answer other than a usable `bound` one reads the workspace's settings,
  as a run did before grants existed, and niwa's gate still decides each
  command. Holding every step on a failed read would turn a niwa hiccup into
  a stalled run. This feature keeps the fallback and adds the trace: an
  `unreadable` entry and a progress-view line, so a run reading the settings
  can be told from one acting on its grant. Dispatch is the exception: a
  grant passed on is one the run has to see, so a dispatch that passes
  authority waits for an accepted read.
- **No new reader.** `posture-read.sh`'s lookup already bounds the call,
  checks the answer against niwa's vocabularies and the session, and is what
  every finishing step reads through. The resume read, the dispatch read and
  the record all take its detail, so one place validates every answer the
  run acts on. The shared `authority-read.sh` the settled-steps design plans
  can take that lookup over when it's built.