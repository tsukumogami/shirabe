---
schema: prd/v1
status: In Progress
problem: |
  A /coordinate manager decides how many workers are active, which unit each
  worker holds, and each unit's branch and pull request from its own record,
  and nothing keeps that record in step with niwa or GitHub. A worker removed
  with niwa keeps its cap slot until someone retires it by hand, which stalled
  one manager for about seven and a half hours (shirabe#2664), and two workers
  whose topics share their first 40 characters are matched to each other's
  units.
goals: |
  At every step the manager's active count, the worker it pairs with each unit,
  and each unit's branch and pull request agree with what niwa and GitHub
  report, or say they couldn't be read. A removed worker frees its slot on the
  manager's next step without a record write by anyone, workers are told apart
  however long and alike their topics are, and nothing frees a slot or clears a
  cell on a read that failed.
absorbed:
  - docs/briefs/BRIEF-cf3-record-matches-niwa.md
---

# PRD: The coordinator's record matches niwa and GitHub

## Status

In Progress

Absorbed [BRIEF-cf3-record-matches-niwa](docs/briefs/BRIEF-cf3-record-matches-niwa.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because a coordinator's record of its workers drifts from
the systems that know the truth: niwa knows whether a worker's instance still
exists and GitHub knows each unit's branch and pull request, but the manager
hears of a change only when something tells it. The brief named two failures
that follow, which this document's Problem Statement states in full: a worker
removed with niwa keeps holding a cap slot, and two workers whose topics share a
long prefix are mistaken for each other.

The outcome it asked for is that the manager and the person reading its progress
see the same workers, branches and pull requests niwa and GitHub show, at every
step: a removed worker frees its slot on the next prompt with nobody telling the
record, and each report reaches its own unit however alike the names are. Those
are this document's Goals. The four people it imagined (a manager at its cap
whose worker is removed, a manager with two nearly identical topics, a person
checking the table mid-run, and a manager that restarts or takes over) are its
User Stories.

Its boundary held the work to how the manager counts, joins and refreshes, and
left out why a finished worker's session can read as running, the teardown pass,
a general exit for units that ended off the expected path, waking a manager's
wait, and any niwa change. Those are this document's Out of Scope.

## Problem Statement

A `/coordinate` manager hands units to workers that niwa dispatches, each in its
own instance, and keeps a record of what it handed out: a holding per unit that
names the worker, the branch and the pull request. Three decisions read that
record on every loop. Whether the manager may dispatch the next unit depends on
how many holdings it counts as active against its cap. Where a worker's report
lands depends on which holding the record pairs with that worker. What the
progress table shows a person depends on the branch and pull request cells.

None of those reads checks the record against the systems it describes. A
holding counts as active unless its worker is seen to have stopped, and "seen to
have stopped" means a finished Claude job for the topic is found on this host.
A worker removed with niwa leaves no job behind, so it is never seen to stop,
and its holding keeps a cap slot until a person retires it. The niwa reap path
that used to tell the record about a removed instance was retired, and nothing
replaced it. One manager sat at its cap for about seven and a half hours with
no live worker behind the slot it was waiting on (shirabe#2664).

The record pairs a holding with a worker by its topic, reduced to the form niwa
gives a dispatch's name: lowercased, folded to `[a-z0-9_]`, and cut to 40
characters. Topics may be 64 characters long, so two topics that share their
first 40 characters reduce to the same form and each one matches the other's
worker. The lookup that finds a worker in niwa's listing takes whichever match
comes first and says nothing about the second. The same reduced match decides
whether a worker has stopped, whether a teardown may proceed, and whether a
worker is still live at handover.

Branch and pull request are written into a holding only when a worker's report
links a pull request. Nothing refreshes them during the loop. A pull request a
worker opened before reporting, or one it closed and replaced, doesn't reach
the progress table until a later report links it, and only a start-up or
takeover reconcile measures the drift.

## Goals

- At every step, the manager counts against its cap exactly the holdings that
  are neither parked, merged nor known gone, so a holding leaves the count as
  soon as niwa shows its worker is gone and never on a read that failed.
- A worker removed with niwa frees its slot on the manager's next step, with no
  record write by a person or by niwa.
- Each worker's report and liveness reach the holding of the unit that worker
  holds, whatever the topic names are.
- The progress table names the workers, branches and pull requests that niwa and
  GitHub show, and says so when it couldn't read one of them.
- A manager that restarts or takes over a run gets the same view before it
  dispatches anything.

## User Stories

- As a manager at its cap of active workers, when a person removes one of my
  workers with niwa and tells me nothing, I want my next step to see the worker
  is gone and dispatch the next waiting unit, so that the run doesn't stall on a
  slot nobody holds.
- As a manager running two units whose topics differ only after their first 40
  characters, I want each worker's report and liveness to land on its own unit,
  so that one unit is never closed, reworked or held on the other's evidence.
- As a person reading the progress table partway through a run, I want every row
  to name a worker niwa lists, every worker niwa lists as the manager's to appear,
  and each row's branch and pull request to be the ones GitHub shows, including a
  pull request the worker opened or replaced since its last report, so that I can
  trust the table without cross-checking it.
- As a person who sees the manager hold back from dispatching, I want the table
  to say which holdings it couldn't judge and why, so that I can fix the read
  that failed instead of guessing.
- As a manager restarting after a crash, or a successor taking over a run, I want
  my first view of the run's workers, branches and pull requests to come from
  niwa and GitHub as they stand, so that workers that disappeared while nobody
  was watching don't hold slots and nobody corrects the record by hand first.

## Requirements

### Terms

- **Holding**: the record's row for one unit handed to a worker.
- **Verified head**: the commit the manager verified on the holding's branch,
  kept in the holding.
- **Pick facts**: the facts file the manager's next-unit pick reads at each step;
  the progress table is rendered from it.
- **Parked**: a holding with a verified head whose linked pull request is open
  and not a draft. **Merged**: a holding whose linked pull request is merged, or
  whose verified head is set with a blank pull request cell after a confirmed
  merge. Both keep their current meaning; neither counts against the cap.
- **Confirmed dispatch**: the dispatch step recorded the holding as dispatched,
  having seen niwa launch the worker. Until the dispatch step finishes, the
  holding's dispatch status is *dispatching*.
- **Kept identity**: what R1 stores for a holding's worker.
- **Liveness**: one of three values for a holding's worker: *live* (niwa lists
  it), *gone* (a good read of niwa's listing doesn't), or *unknown* (the manager
  couldn't decide), with a reason when unknown.
- **Stopped**: a holding whose paired Claude job on this host is finished. As
  today, a stopped holding doesn't count against the cap; only the pairing
  changes (R2).
- **Step that reads the cap**: every pass of the manager's loop that chooses
  whether to dispatch the next unit. Every loop iteration makes one.

### Functional

**R1. A per-dispatch identity is kept for every holding.** When a dispatch is
confirmed, the manager keeps, for that holding, the worker's niwa dispatch
identity (its `dispatch_id`), the instance name and session name niwa reported
for it, the Claude session id niwa reported for the launched session, and the
workspace root it was dispatched from. This holds whichever return path the
holding uses, leg or message. A re-dispatch or rebind replaces all five with the
new worker's.

**R2. Workers are joined by that identity, not by topic.** A holding is paired
with a row of niwa's listing when the row's dispatch identity (top level or in
its authority record) equals the kept one, or its instance name equals the kept
one. A holding is paired with a Claude job when the job's name equals the kept
session name or its session id equals the Claude session id kept at dispatch. A
report is paired with a holding when its sender's session name equals the kept
session name. Two holdings whose topics share any prefix, including the full 40
characters niwa keeps, never match each other's worker.

**R3. A holding with no kept identity joins by topic, safely.** A holding that
has no kept identity (dispatched before R1 existed, or whose dispatch step ended
without confirming) is matched by topic: the topic reduced the way niwa reduces
a dispatch name (lowercased, folded to `[a-z0-9_]`, cut to 40 characters),
followed by `-` and an 8-hex token, compared with both a row's session name and
the part of its instance name after the `+`, so a row that lost its session name
still matches. Its listing is read from the manager's own workspace root. On a
good read:
exactly one matching row means the holding is live and the manager stores that
row's identity as the kept identity, which later steps then use; more than one
matching row means liveness is unknown with reason *ambiguous*; no matching row
means the worker is gone.

**R4. A worker niwa no longer lists is gone.** When a good read of niwa's listing
for the kept workspace root has no row paired with the holding under R2, the
holding's worker is gone. A gone worker doesn't count against the cap, and the
same step treats its slot as free without any record write.

**R5. A failed read never frees a slot.** A read of niwa's listing is good only
when the command exits zero within its deadline and prints a JSON array, run
from the kept workspace root. Otherwise every holding judged from it has liveness
unknown with one of these reasons: *listing-failed* (non-zero exit),
*listing-timeout* (deadline passed), *listing-invalid* (output not a JSON
array), *workspace-unreadable* (the kept root is missing or isn't a niwa
workspace). An unknown worker keeps its slot, and the manager doesn't report it
gone or live.

**R6. A dispatch in flight keeps its slot.** A holding whose dispatch status is
*dispatching* counts against the cap whatever niwa lists, with liveness unknown
and reason *dispatching*. Once the dispatch step finishes, confirmed or not, R3
or R4 applies.

**R7. Every reader of liveness agrees.** These readers all decide a holding's
worker identity and liveness by R2 to R6, so no two of them can disagree about
the same holding on the same listing: the active count the next-unit pick uses,
the check before a dispatch, the start-up and takeover reconcile report, the
handover classification of each worker as live, pending or missing, the teardown
refusal while niwa still lists a worker, and the set of merged-and-finished
holdings read at handover.

**R8. Branch and pull request are refreshed from GitHub at every step that reads
the cap.** For every holding that has a branch and isn't merged, the step reads
the open pull requests GitHub shows on that branch and the state of the linked
pull request. The pick facts, and so the progress table, carry those values. A merged holding keeps its blank pull request cell. A holding with
no branch yet shows no pull request. A linked pull request closed without a merge
and not replaced is shown as closed and stays linked.

**R9. The record changes only when GitHub disagrees with it.** When the refreshed
values differ from the holding's cells, the manager writes the new values into
the holding, and leaves a record entry naming the unit, the field, the old value,
the new value and the reason. The cases are: an open pull request on the branch
with none linked, which is linked; the linked pull request closed and exactly
one other open on the branch, which replaces it; the linked pull request merged
outside the run, which leaves the cells as they are and writes only the entry,
since a merged linked pull request already makes the holding merged. A pull
request is adopted only if it is in one of the run's repositories, isn't from a
fork, isn't linked by another holding, and has the holding's branch as its head.
One that fails a check, or a branch with more than one open pull request and
none linked or the linked one closed, is reported as a conflict in the pick
facts and the progress table, naming the unit and the pull requests; nothing is
adopted and no record entry is written. When the refreshed values match the
cells, nothing is written.

**R10. A failed GitHub read keeps the stored values.** When a GitHub read for a
holding fails or passes its deadline, the holding's facts carry its stored
branch and pull request marked *stale*, the progress table shows the same
marker, and the read neither clears a cell nor changes the holding's parked or
merged standing.

**R11. The progress table shows the manager's workers as niwa does.** Each row
names its worker by the session name niwa lists for the kept identity, and shows
its liveness and, when unknown, the reason. A worker niwa lists whose authority
record names this manager's dispatch or session as its parent, and that no
holding is paired with, is listed as an orphan below the table. A worker whose
parent is another session, or that has no parent recorded, is neither a row nor
an orphan.

**R12. Restart and takeover start from the same reads.** A manager that restarts
or takes over a run applies R4 to R6, R8 and R10 before its first dispatch, so a
failed niwa or GitHub read at that point frees nothing and clears nothing.

### Non-functional

**R13. Bounded cost per step.** A step that reads the cap makes at most one niwa
listing read per kept workspace root, at most one open-pull-request listing per
repository in the run's scope, and one pull request read for each linked pull
request missing from those listings. The added reads share one budget per step,
20 seconds by default: each read's deadline is the smaller of 10 seconds and
what is left of the budget, and a read that can't start because the budget is
spent counts as failed. Tests can shorten both values.

**R14. Scripts, not workflow states.** The behaviour is delivered by changing the
coordinate skill's scripts. No coordinate workflow state is added, removed or
re-routed.

**R15. Testable without a live workspace.** The skill's test stand-ins for niwa,
Claude and GitHub can produce every input the acceptance criteria use: listings
with and without a given worker, failing, slow and invalid listings, and pull
request listings with forks, conflicts and merges.

## Acceptance Criteria

Identity and join:

- [ ] After a confirmed dispatch on the leg path and another on the message path,
  each holding has the worker's dispatch identity, instance name, session name,
  Claude session id and workspace root kept; after a rebind of one of them, its
  five values are the new worker's. (R1)
- [ ] Two holdings with topics that share their first 40 characters and differ
  after, each with a live worker, are each paired with their own row in the
  listing; a report sent by either worker lands on its own holding; when one
  worker is removed from the listing, only that holding's slot frees. (R2, R4)
- [ ] A finished Claude job for one of those two topics, while the other topic's
  job runs, makes only the first holding read as stopped; this holds both when
  the jobs are found by session name and when they are found by Claude session
  id. (R2, R7)
- [ ] A listing row with no session name and no top-level dispatch identity, but
  with the kept instance name, pairs with its holding and reads live; for a
  holding with no kept identity, the same row matches by the part of its
  instance name after the `+`. (R2, R3)
- [ ] A holding with no kept identity and two listing rows matching its topic has
  liveness unknown with reason *ambiguous* and keeps its slot; with exactly one
  matching row it reads live and has that row's identity kept, and the next step
  pairs it by identity; with none on a good read, it reads gone and its slot
  frees. (R3, R4)

Liveness and the cap:

- [ ] A manager at its cap whose worker is removed with niwa, so niwa's listing
  no longer has that worker, dispatches the next waiting unit on its next step,
  with no retire, no record edit and no message sent to it. (R4, R7)
- [ ] With niwa's listing exiting non-zero, sleeping past its deadline, printing
  something other than a JSON array, or run against a kept workspace root that no
  longer exists or isn't a niwa workspace, the same manager doesn't dispatch, and
  the holding's liveness is unknown with reason *listing-failed*,
  *listing-timeout*, *listing-invalid* or *workspace-unreadable* respectively.
  (R5)
- [ ] A holding whose dispatch status is *dispatching* and whose worker niwa
  doesn't list still counts against the cap, with reason *dispatching*; once its
  dispatch step ends without confirming, the next step judges it by topic under
  R3 (ambiguous, one match, or none). (R6, R3)
- [ ] A parked holding and a merged holding don't count against the cap, whether
  their workers are live, gone or unknown. (R4, Terms)
- [ ] On one listing and one holding, the next-unit pick's active count, the
  check before a dispatch, the reconcile report, the handover classification, the
  teardown refusal and the merged-and-finished set all give the same liveness.
  (R7)

Branch and pull request:

- [ ] A worker that opens a pull request on its branch before reporting has that
  pull request in its progress row on the manager's next step, and the holding
  carries it with a record entry naming the unit, the field, the old and new
  values and the reason. (R8, R9)
- [ ] A worker that closes its linked pull request and opens another on the same
  branch has the new one in its row on the next step, with a record entry. (R8,
  R9)
- [ ] A linked pull request merged outside the run is shown merged on the next
  step, with a record entry, and the holding then counts as merged. (R8, R9)
- [ ] A pull request that is from a fork, in a repository outside the run's
  scope, already linked by another holding, or whose head is a different branch
  is reported as a conflict in the pick facts and the table and isn't adopted;
  so is a branch with two open pull requests and none linked, and a closed linked
  pull request with two others open. No record entry is written for a conflict.
  (R9)
- [ ] A linked pull request closed without a merge and with no other open on the
  branch shows as closed in the row, stays linked, and doesn't make the holding
  merged. (R8)
- [ ] A holding with no branch shows no pull request, and no pull request read is
  made for it. (R8, R13)
- [ ] When GitHub's values match a holding's cells, the step writes nothing to
  the holding and adds no record entry. (R9)
- [ ] A merged holding keeps its blank pull request cell after the refresh. (R8)
- [ ] With GitHub reads failing or passing their deadline, every row keeps its
  stored branch and pull request marked *stale*, no cell is cleared, and no
  holding's parked or merged standing changes. (R10)

The progress table:

- [ ] Each row names its worker by the session name niwa lists for the kept
  identity and shows its liveness; an unknown row shows its reason. (R11)
- [ ] A worker niwa lists with this manager as its parent and no paired holding
  appears as an orphan; a worker with another parent, or with none recorded,
  appears neither as a row nor as an orphan. (R11)

Restart, cost and boundaries:

- [ ] A manager restarted, or a successor taking over, with one worker already
  removed doesn't count that worker on its first step and dispatches into the
  freed slot; with niwa unreadable at that point it dispatches nothing, and with
  GitHub unreadable it clears no cell. (R12)
- [ ] Over one step with three holdings in two repositories and one linked pull
  request missing from the open listings, the stand-ins record exactly one niwa
  listing read, two open-pull-request listings and one pull request read. With
  the per-read deadline set to 1 second, the budget to 2 seconds, and every
  stand-in sleeping 5 seconds, the step's added reads end within 3 seconds, and
  every read past the budget counts as failed. (R13)
- [ ] The change touches no state definition in the coordinate workflow
  templates. (R14)
- [ ] The tests for the criteria above run with the stand-ins for niwa, Claude
  and GitHub and no live workspace. (R15)

## Out of Scope

- Why a finished worker's koto session can still read as running. That is a
  separate fault in how a worker's end is recorded, and other work owns it.
- The teardown pass that removes a finished worker's instance. This feature makes
  the manager notice a removal, not perform one.
- A general way out for units that ended somewhere other than the expected path,
  such as a worker that stopped without reporting. That is a separate design.
- Waking a manager's wait when the event it waits for arrives. The manager still
  checks on its own steps here.
- Changes to niwa. Its dispatch output and listing already carry the dispatch
  identity, instance and session names, and parent links the requirements use.
- Changing the name niwa gives a dispatch. People may still see two workers whose
  names look alike in agent listings; the manager tells them apart by identity.
- Judging liveness for a worker on another host. A manager that can't read the
  workspace a worker was dispatched from treats that worker as unknown (R5)
  rather than reading another host.

## Known Limitations

- Orphan reporting (R11) depends on niwa recording the manager as a worker's
  parent. niwa records no parent when it can't identify the caller, which
  includes a manager a person started from a terminal, so some managers can't
  see orphans at all. Rows for workers the manager dispatched itself aren't
  affected: they come from the kept identity.
- Failing closed has a cost: while niwa's listing or GitHub can't be read, the
  manager dispatches nothing new into a slot it can't prove free. That is
  intended; the table says why, so a person can fix the read.
- When niwa fails to read its own session mappings, rows lose their top-level
  dispatch identity and session name. The instance name and the authority
  record survive that failure, which is why R2 and R3 pair on them too. A
  worker whose instance is listed but whose session has ended still reads live
  here; noticing an ended session inside a kept instance is the teardown work's
  concern, not this feature's.
- The refresh in R8 relies on the holding's branch. A worker that hasn't pushed a
  branch yet has no pull request to find, and its row shows none until it does.

## Decisions and Trade-offs

**Join on niwa's dispatch identity.** The alternatives were a better topic
reduction or the session name. No reduction can help, because niwa itself cuts
the name to 40 characters, so two such topics get identical names apart from the
random token. The session name is unique within a workspace but niwa documents
it as display-only. The dispatch identity is a random identifier that survives a
resume and that niwa already returns at launch and lists for each instance, so
it needs no niwa change.

**Gone means absent from a good listing; anything else is unknown.** The
alternative was keeping the Claude-job check alone, which can't see a worker
removed with niwa because no job is left. Absence from a successful listing is
the one signal niwa gives for a removed instance. A three-way answer (gone, live,
unknown) keeps the existing rule that only a positive answer frees a slot.

**Keep storing branch and pull request, and refresh them every step.** The
alternative was to stop storing them and derive them live. Deriving can't work:
the worker picks its own branch name, every worker shares one GitHub identity,
and after teardown the stored cells are the only trace of a unit's branch. The
cells also carry meaning GitHub doesn't, such as the blank pull request cell
after a confirmed merge. Refreshing at the step that already reads the cap, and
writing only on drift, keeps the table live without a record write every step.

**Select the manager's workers by kept identity, not by niwa's parent links.**
Parent links are missing for many instances, so they serve only to find orphans.

## Downstream Artifacts

- `docs/designs/DESIGN-cf3-record-matches-niwa.md` (planned): how the identity is
  kept, how the reads are shared across scripts, and how the refresh writes
  through the record's checks.
