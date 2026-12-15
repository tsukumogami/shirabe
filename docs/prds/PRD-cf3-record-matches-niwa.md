---
schema: prd/v1
status: Draft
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
  report. A removed worker frees its slot on the manager's next step without a
  record write by anyone, workers are told apart however long and alike their
  topics are, and nothing frees a slot or clears a cell on a read that failed.
upstream: docs/briefs/BRIEF-cf3-record-matches-niwa.md
---

# PRD: The coordinator's record matches niwa and GitHub

## Status

Draft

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

- The manager's count of active workers equals the number of its holdings whose
  workers niwa still lists, apart from holdings parked or merged, at every step.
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
- As a manager restarting after a crash, or a successor taking over a run, I want
  my first view of the run's workers, branches and pull requests to come from
  niwa and GitHub as they stand, so that workers that disappeared while nobody
  was watching don't hold slots and nobody corrects the record by hand first.

## Requirements

### Functional

**R1. A per-dispatch identity is kept for every holding.** When a dispatch is
confirmed, the manager keeps the worker's niwa dispatch identity (its
`dispatch_id`) and the instance and session names niwa reported for it, for
every holding, whichever return path the holding uses (leg or message). A
re-dispatch or rebind replaces the kept identity with the new worker's.

**R2. Workers are joined by that identity, not by topic.** Every place the
manager pairs a holding with a worker in niwa's listing, with a Claude job, or
with a report's sender uses the identity R1 kept. Two holdings whose topics
share any prefix, including the full 40 characters niwa keeps, never match each
other's worker.

**R3. A holding with no kept identity still joins safely.** For a holding
dispatched before R1 existed, the manager falls back to the topic match. When
that match finds more than one worker, the result is reported as ambiguous and
treated as unknown under R5, never resolved to the first match. When a good
listing gives a unique match, the manager may adopt that worker's identity into
the holding.

**R4. A worker niwa no longer lists is gone.** When a successful read of niwa's
listing for the workspace the worker was dispatched from has no instance with
the holding's kept identity, the holding's worker is gone. A gone worker doesn't
count against the cap, and the next step that reads the cap treats its slot as
free without any record write.

**R5. A failed or partial read never frees a slot.** A listing that fails, times
out, isn't valid JSON, comes from a different workspace than the one the worker
was dispatched from, or lacks the dispatch identities for its rows leaves each
holding's liveness unknown. An unknown worker keeps its slot. The manager
reports that it couldn't decide, and why, rather than reporting the worker gone
or live.

**R6. A dispatch still settling keeps its slot.** A holding whose dispatch has
not yet been confirmed keeps counting as active, so the window between launching
a worker and niwa listing it never frees a slot.

**R7. Every reader of liveness agrees.** The active count used to choose the next
unit, the dispatch check, the start-up and takeover reconcile, the handover
classification, the teardown refusals, and the finished-worker set all decide a
worker's liveness and identity by R2, R4 and R5, so no two of them can disagree
about the same holding on the same listing.

**R8. Branch and pull request are refreshed from GitHub at every step that reads
the cap.** At each such step the manager reads, for each holding, the pull
request GitHub shows on the holding's branch and the state of any linked pull
request. The progress table and the facts the next decision reads carry those
live values.

**R9. The record changes only when GitHub disagrees with it.** When the refreshed
values differ from the holding's cells (a pull request opened on the branch with
none linked, the linked pull request closed and another opened, a merge done
outside the run), the manager writes the new values into the holding through
the same checks a report's link passes, and leaves a record entry saying what
changed. A pull request that another holding already links, that comes from a
fork, or that sits outside the run's repositories is reported as a conflict and
not adopted.

**R10. A failed GitHub read keeps the stored values.** When GitHub can't be read,
the manager keeps the stored branch and pull request, marks them in the progress
table as recorded but not re-read, and doesn't clear a cell or free a slot on
that read.

**R11. The progress table shows the manager's workers as niwa does.** Each row
names the worker by the session name niwa lists for the kept identity. A row
whose worker is gone or unknown says so. A worker niwa lists as dispatched by
this manager that no holding names is reported as an orphan alongside the table.

**R12. Restart and takeover start from the same reads.** A manager that restarts
or takes over a run applies R4, R5, R8 and R10 before it dispatches anything.

### Non-functional

**R13. Bounded cost per step.** The added reads at a step that reads the cap are
at most one niwa listing for the workspace and at most one open-pull-request
listing per repository in the run's scope, plus one pull request read for each
linked pull request that the open listing doesn't contain. Each read has a
deadline, and a read that passes its deadline counts as failed under R5 or R10.

**R14. Scripts, not workflow states.** The behaviour is delivered by changing the
coordinate skill's scripts. No coordinate workflow state is added, removed or
re-routed.

**R15. Testable without a live workspace.** Every requirement above can be
exercised by the skill's existing test stand-ins for niwa, Claude and GitHub.

## Acceptance Criteria

- [ ] A manager at its cap whose worker is removed with niwa, so niwa's listing
  no longer has that worker, dispatches the next waiting unit on its next step,
  with no retire, no record edit and no message sent to it. (R4, R7)
- [ ] With niwa's listing failing (non-zero exit), timing out, or returning rows
  without dispatch identities, the same manager doesn't dispatch, and its facts
  name the holding as unknown with the reason. (R5, R13)
- [ ] Two holdings with topics that share their first 40 characters and differ
  after, each with a live worker, are each paired with their own worker in the
  listing; a report from either lands on its own holding; when one worker is
  removed, only that holding's slot frees. (R1, R2, R4)
- [ ] A worker whose Claude job is finished on this host while a different
  topic sharing its first 40 characters still has a running job reads as stopped,
  and the other reads as live. (R2, R7)
- [ ] A holding with no kept identity and two listing rows matching its topic is
  reported ambiguous and keeps its slot; with exactly one matching row, it joins
  that row and may adopt its identity; with none on a good read, its slot frees.
  (R3, R4, R5)
- [ ] A holding whose dispatch is not yet confirmed and whose worker niwa doesn't
  list yet still counts against the cap. (R6)
- [ ] On the same listing and the same holding, the cap count, the dispatch check,
  the reconcile report, the handover classification and the teardown refusal
  agree on whether the worker is gone, live or unknown. (R7)
- [ ] A worker that opens a pull request on its branch before reporting has that
  pull request shown in its progress row on the manager's next step, and the
  holding carries it with a record entry. (R8, R9)
- [ ] A worker that closes its linked pull request and opens another on the same
  branch has the new one in its row on the next step; a pull request already
  linked by another holding is reported as a conflict and not adopted. (R8, R9)
- [ ] With GitHub unreadable, the progress table keeps each row's stored branch
  and pull request and marks them as not re-read, and no slot frees on GitHub's
  account. (R10)
- [ ] At any step of a run, the progress table names no worker niwa doesn't list
  without marking it gone or unknown, and every worker niwa lists with this
  manager's dispatch as its parent appears either in a row or as a reported
  orphan. (R11)
- [ ] A manager restarted with one of its workers already removed doesn't count
  that worker on its first step and dispatches into the freed slot. (R12)
- [ ] The change touches no state definition in the coordinate workflow
  templates. (R14)
- [ ] Each criterion above is covered by a test that runs with the stand-ins for
  niwa, Claude and GitHub and no live workspace. (R15)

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
- A worker niwa can't list because its mapping store failed to read looks the
  same as a dispatch that never happened; R5 treats both as unknown, so a slot
  can stay held for as long as that store is unreadable.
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
