---
schema: prd/v1
status: Done
problem: |
  A coordinator retiring a worker it dispatched has to assemble its own answer to "is the worker gone, and may its
  instance be removed". The teardown pass keeps its own inventory of what blocks a removal, runs niwa's destroy and
  Claude Code's session removal as separate steps and reads their wording, and the coordinate template sends a
  refusal, an incomplete pass or a handed-over teardown to a person. Units that end in a report can't be retired by
  script, a worker whose session was removed by hand fails the pass, and a pass cut short after its archive fails
  when run again.
goals: |
  A coordinator asks niwa one question per worker and acts on the answer alone. niwa says removed, held with the
  items named, or could-not-check with the failed check named, and each answer has a defined action the coordinator
  takes itself. Every instance the coordinator dispatched ends removed, and a refusal that survives the coordinator's
  own remedies is recorded as a defect and never handed to a person.
upstream: docs/briefs/BRIEF-coordinator-teardown-question.md
source_issue: 1270
---

# PRD: The coordinator's teardown question

## Status

Done

## Problem Statement

The coordinate skill retires a worker through a scripted teardown pass. Each retirement needs three facts: whether
the worker is gone, whether its instance may be removed, and the reason when it may not. The pass gets them from
several places. Its own inventory script decides what in the instance would be lost, using keep rules the
coordinator wrote and maintains. It then calls niwa's destroy without force, then Claude Code's session removal, and
reads what each printed. When any of that refuses, the template routes the run to a person: a refused or incomplete
teardown goes to its surface step, and a handed-over teardown skips the removal on the person's say.

niwa now holds the keep rules and answers a removal one of three ways (niwa#1159): removed, kept because named items
are held, or kept because a named check couldn't run. The coordinate pass doesn't treat that answer as its authority.
Four failures follow. A worker whose pull request never merged, because its result was a report posted as an issue
comment, is refused by the handoff script in both modes (shirabe#1270). A worker whose Claude session was removed by
hand before the pass runs fails the pass, though nothing is left to lose. A pass stopped after its archive was taken
and before removal was asked for fails when run again on a later day, because it finds two archives for one unit.
And the template accepts `destroyed` while the unit's record row still stands, which strands the run at its record
step (shirabe#2209).

Owners pay for this twice: every report-only unit needs a hand teardown, and every refusal becomes a question to a
person about an instance the coordinator dispatched and can settle itself.

## Terms

- **Dispatched by this coordinator**: the unit has a row in this coordinator's record, and niwa's dispatch lineage
  names this coordinator's session as the dispatcher of the instance.
- **Retired unit**: a unit the coordinator has decided is over, because its result landed (a merged pull request or a
  handoff comment) or its work was cancelled. Only a retired unit's instance is asked about. A unit still running
  and not retired is live and is left alone.
- **Finished**: the worker's session has ended and no process of it runs.
- **Pass**: one sweep of the coordinator's loop over its retired units. A worker is asked about at most once per pass.
- **Handoff comment**: a comment on the unit's pull request or issue that records what existed only in the worker's
  head. **Expected identity** is the login the coordinator itself posts as. A unit **expects a pull request** when
  its record row names a branch to be merged.
- **Release**: niwa's recorded permission to remove a branch's commits because a merged pull request holds them,
  made on the forge's confirmation that the pull request merged with the branch's commit in it.
- **Held**: niwa kept the instance because it names one or more items it holds: unpushed or uncommitted work, a stash,
  a live session, another command's use of the instance, or a before-removal gate's refusal.
- **Could-not-check**: niwa kept the instance because a named check could not run, such as a fetch that failed.
  Nothing is known to be held.
- **Unit's record**: the coordinator's koto session, which holds a row for each unit it dispatched.
- **Archive**: the copy of a unit's transcripts, session records and its koto sessions that the teardown takes before
  removal, with a manifest. It is whole when every file the manifest lists is present at its recorded size.
- **Defect**: an entry in the unit's record, made by the coordinator, naming the unit, niwa's last answer and the
  remedies tried. It asks nothing of anyone.

## Goals

- The coordinator asks one niwa command per worker and acts on its three-way answer alone.
- Every instance the coordinator dispatched ends removed. A held or could-not-check answer leads to an action the
  coordinator takes, and no outcome leads to a person.
- The coordinator keeps no keep rules of its own, unless the design shows one niwa can't give.
- A report-only unit, a worker whose session was removed by hand and a teardown interrupted after its archive all
  retire.
- The owner is never asked whether to force a removal or what may be deleted.

## User Stories

1. As a coordinator, I want to ask niwa one question about a worker I dispatched and act on the answer, so that I
   don't carry a second copy of niwa's keep rules.
2. As a coordinator, I want a held answer to name what it holds, so that I can push it, release a branch on proof of
   its merged pull request, or end my own worker, and ask again.
3. As a coordinator, I want a could-not-check answer to mean "ask again later", so that a failed fetch isn't taken
   for lost work.
4. As a coordinator, I want a refusal that survives my own remedies recorded as a defect, so that the run carries on
   and the record shows what needs fixing.
5. As a coordinator, I want a finished worker whose Claude session was already removed by hand recorded as done, so
   that clearing my session list doesn't fail my teardown.
6. As a coordinator, I want a teardown interrupted after its archive to finish when run again, so that a crash
   between two steps costs a rerun and nothing else.
7. As a coordinator, I want a report-only unit to retire the way a merged one does, so that a unit with no pull
   request needs no hand teardown.
8. As an owner, I want never to be asked whether to force a removal, so that I'm not the answer to a question the
   coordinator can settle.

## Requirements

### Functional

- **R1.** To tear down a retired unit's worker, the coordinator runs one niwa removal command, named in the design,
  against the worker's instance. That command also removes the worker's Claude session entry, so the coordinator
  runs no separate session removal. The coordinator acts on the command's answer alone: it runs no inventory of
  its own over the instance.
- **R2.** The coordinator reads the answer from niwa's structured output: the answer word (removed, held or
  could-not-check), the held items, the failed checks, and whether niwa reached the instance, found it gone or ran
  out of time first. It never reads niwa's or Claude Code's prose to decide.
  Output it can't parse as one of the three answers counts as could-not-check.
- **R3.** On removed, the coordinator records the unit done in the unit's record, retires the unit's row, and keeps
  the archive. Removed includes an instance whose Claude session entry niwa found already gone.
- **R4.** On held, the coordinator takes the action each held item calls for: it pushes committed unpushed work
  (committing uncommitted work on the unit's branch first), releases a branch whose commits a merged pull request
  holds, or ends its own worker when a live session of a retired unit holds the instance. A held item none of these
  fits (a stash, another command's use of the instance, a gate's refusal) it clears if the coordinator itself caused
  it, and otherwise leaves for the next ask. After the actions it asks again once in the same pass. The unit stays
  in the record until the answer is removed.
- **R5.** On could-not-check, the coordinator treats the instance as not known to hold work, takes no remedy, and
  asks again on a later pass. Two answers in one pass count as one. After three could-not-check answers for one
  instance on three consecutive passes, R7 applies; an answer of another kind resets the count. An instance niwa says
  it didn't reach (its time ran out first, or the instance was already gone) is not one of those answers: nothing is
  known to be wrong, so it neither adds to the count nor resets it, and however many come in a row none is a defect.
  The coordinator says it wasn't checked, with the check niwa names as out of time, or that niwa gave no reason. It
  never answers one with a cleanup, forced or not. An instance unchecked for more than 24 hours is named in the
  coordinator's report until niwa checks it or its teardown is confirmed. One niwa found already gone is said to be
  gone and starts no such wait, since the next teardown confirms it. One removed outside the coordinator stops being
  named once a teardown confirms it is gone: the report itself asks niwa nothing. A stranded unit whose row is retired
  gets no further teardown, so the coordinator ends its line by name once the instance is checked or gone.
- **R6.** When an instance it dispatched is still held after R4's actions, the coordinator may remove it by
  discarding unpushed work, but only when it can account for every held item niwa names: the item's pull request
  merged with the same content, or the item is scratch the worker made. The accounting names each item and its
  reason and is recorded in the unit's record before the removal. Work it can't account for stays kept: nothing is
  discarded, and the coordinator writes the unaccounted items as a finding in its report up, never as a question or
  a reserved step. It never forces or discards for an instance it didn't dispatch.
- **R7.** When an instance is still held after R4's actions and the second ask, with R6's discard refused by niwa
  or leaving items the flag can't clear, or after R5's three answers, the coordinator records a defect and carries on. No teardown outcome creates a
  question for a person, a pending request for the owner, or a step that waits on a person.
- **R8.** The coordinator takes the archive before it asks niwa to remove, checks it whole, and doesn't ask niwa to
  remove when the archive is missing or isn't whole.
- **R9.** A teardown stopped after its archive was whole and before niwa was asked to remove finishes when run again,
  on the same UTC day or a later one. The rerun uses the existing archive and takes no second one.
- **R10.** A retired unit whose worker's Claude session entry was removed by hand is torn down like any other: niwa
  reports the entry already gone and, when the instance holds nothing, answers removed (R3). When the instance holds
  work niwa names, R4 applies, so a missing session never makes a unit read as done by itself.
- **R11.** A unit whose result is a report, with no merged pull request, retires on a handoff comment in the
  unit's repository. The coordinator checks that the comment exists, is in that repository, and was posted by the
  identity the coordinator expects, after the unit opened. A unit whose holding says a pull request is expected is
  not retired this way (shirabe#1270).
- **R12.** The run doesn't accept a unit as destroyed while the unit's row is still in the record, and the
  instruction it gives at that point says what clears the row, including a merged row's pull request link
  (shirabe#2209).
- **R13.** The coordinator holds no keep rule of its own. If the design shows one niwa can't give, the design names
  it and the reason.

### Non-functional

- **R14.** Tests that exercise a teardown run against a scratch workspace created under the test's own directory,
  with home, configuration, koto session store, Claude home and archive root all under it. No test reads or changes
  a real workspace, session or instance.
- **R15.** The tests run in hosted CI, which is the build of record for this change.

## Acceptance Criteria

- [ ] **AC1.** In a scratch workspace with three workers, one finished and merged, one stopped with an unpushed
  commit (its unit retired), and one still running and not retired, a single teardown pass over all three: removes
  the first instance, records it done, retires its row and keeps its archive; leaves the second instance on disk,
  and the answer it acts on names the commit; never asks niwa about the third, whose instance and session stay
  untouched. The pass creates no question and no pending owner request.
- [ ] **AC2.** With the finished worker's Claude session entry removed by hand before the pass, the unit is recorded
  done. A second case, with the session entry removed and the instance holding an unpushed commit, is not recorded
  done and ends held.
- [ ] **AC3.** A pass killed after the archive is whole and before niwa is asked to remove, then run again with the
  clock moved to the next UTC day, ends done with one archive directory for the unit. The same holds on the same day.
- [ ] **AC4.** For each niwa answer a test drives the run and asserts the next action: held with unpushed work
  leads to a push and a second ask; held with a branch whose pull request merged leads to a release and a second
  ask; held by a live session of a retired unit leads to the coordinator ending its own worker and a second ask;
  held by a stash, another command's use or a gate's refusal leads to the second ask and then a defect;
  could-not-check leads to no remedy and a later ask, two answers in one pass count once, and an answer of another
  kind resets the count; a still-held instance after its actions, and the third consecutive could-not-check answer,
  each lead to one defect in the unit's record; an unknown answer word leads to could-not-check. Three or more answers
  in a row that niwa didn't reach the instance lead to no defect, leave the unit and its row, and run no cleanup.
- [ ] **AC5.** In every case of AC4, the run reaches no state that waits on a person, and no question or owner
  request exists afterward.
- [ ] **AC6.** A report-only unit with no branch and a handoff comment in its repository retires. The same unit is
  refused when the comment is absent, when it is in another repository, when it was posted by another identity, when
  it predates the unit, and when the holding expects a pull request.
- [ ] **AC7.** A test submits `destroyed` while the unit's row stands and the run refuses, naming the step that
  clears the row. A second case, a merged row that still shows its pull request link, is refused with a message
  that names the link (shirabe#2209). The plan's issue records that the test fails on the commit before the fix.
- [ ] **AC8.** The coordinator's inventory script and its test are gone from the skill, and a search of the skill's
  scripts and template finds no call to it.
- [ ] **AC9.** A test with a stub niwa that records its calls shows: a forced or discarding removal is made only for a
  unit dispatched by this coordinator, only after the judgment is in the record, and never for a unit dispatched
  elsewhere, which the pass refuses to touch. One case has a row in the record and a lineage naming another
  dispatcher; another has the lineage but no row.
- [ ] **AC10.** A test that rewords niwa's prose and renames its human-readable text leaves the coordinator's action
  unchanged, and a niwa output that is not valid JSON is treated as could-not-check.
- [ ] **AC11.** A test with a missing archive, one with a manifest file removed and one with a file truncated below
  its recorded size shows niwa is not asked to remove in any of the three.
- [ ] **AC12.** The stub niwa's call log from AC1 to AC11 shows one removal command per ask and no separate session
  removal call, and a guard in the test harness fails the test on any path read or
  written outside the scratch root. The tests are in the suite the hosted CI workflow runs.

## Out of Scope

- Changing niwa's keep rules. Its three answers are input.
- niwa's removal-ordering work, which runs separately.
- The merge step on a base branch with no protection (shirabe#2782).
- Forcing or discarding on any instance the coordinator didn't dispatch.
- Filing issues beyond those the plan step files.

## Decisions and Trade-offs

- **The owner is not a fallback for a refusal.** A coordinator dispatched the worker and can push, release by proof
  or end it. A refusal after that is a defect in the coordinator or in niwa, so it is recorded, not escalated.
  Alternative: keep a surface step for the rare refusal. Rejected, because that route is what made each teardown a
  question to a person.
- **niwa's answer is the source of truth.** The coordinator's inventory and niwa's loss scan decide the same thing
  and can disagree. Keeping only niwa's removes the second set. Alternative: keep the inventory as a fast pre-check.
  Rejected, since a pre-check that can refuse what niwa would allow brings the disagreement back.
- **Force is the coordinator's call, within its own units.** It dispatched them and has read their results.
  Alternative: never force. Rejected, because a unit whose work landed by a path niwa can't prove would then stay
  forever.
- **Three could-not-check answers end the retries.** One failed fetch is usually transient and three on separate
  passes are not. Alternative: retry without limit. Rejected, since an unreachable remote would then hold a unit for
  good with nothing in the record.
- **An instance niwa didn't reach is a wait, not a defect.** On a busy host niwa can run out of time before it gets to
  an instance, several passes running, and nothing is wrong with the unit. Counting those as failed checks wrote
  defects that named no fault. The wait still can't go unseen: past 24 hours the report names the instance.
- **The two open teardown issues are folded in.** Both touch the states and scripts this redesign rewrites, so
  fixing them separately would rewrite the same code twice.
