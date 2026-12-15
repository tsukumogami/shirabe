---
schema: prd/v1
status: In Progress
problem: |
  A coordinate manager can only close a unit along the path the template lists,
  and each unusual ending (a pull request merged by hand, a worker removed, no
  pull request, several) has its own verdict word and route. An ending nobody
  listed leaves a non-overridable step blocked, so managers merge and tear down
  beside the workflow, and the record of which units landed goes wrong.
goals: |
  A manager closes any unit that has no open pull request in one action from
  its waiting state. The record says what was found or who decided, the run
  moves on with nobody typing a command, and a unit with an open pull request
  is never recorded as landed.
absorbed:
  - docs/briefs/BRIEF-cf2-off-path-exit.md
---

# PRD: Off-Path Exit for a Coordinate Unit

## Status

In Progress

Absorbed [BRIEF-cf2-off-path-exit](docs/briefs/BRIEF-cf2-off-path-exit.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because a coordinate unit that ends some way the workflow
doesn't list can't be recorded in the run. The step blocks with no override,
so managers merge and tear down beside the workflow, or the owner types a
koto command to move the run on, and the record of which units landed drifts
from what merged. This document's Problem Statement states that in full,
with the figures.

The outcome it asked for is that a manager whose unit ended off the listed
path records what happened, with the evidence and, when a person decided,
who and why, and the run moves on in one step: nobody types a koto command,
nothing happens outside the workflow, and an open pull request is never
recorded as landed. That is this document's Goals. Its five journeys (a pull
request merged by hand, a worker's instance gone, an owner saying a unit was
handled outside the run, a unit with no pull request or several, and the
refusal on an open pull request) are the User Stories.

Its boundary kept the feature to the exit and its record: the teardown pass,
a new kind of authority, the wait mechanism, keeping the worker record in
step with niwa, and background actions stayed outside, and so did removing
the per-case routes the exit replaces. That is this document's Out of Scope.

## Problem Statement

`/shirabe:coordinate` runs a manager session that dispatches one worker per
unit, waits for it, verifies and lands its pull request, and retires the
worker. The manager keeps a record (its state file): one holding per open
unit, naming the worker, its branch and its pull request, and a landing for
each unit whose pull request merged. The number of holdings is what the
manager's worker cap counts.

The template walks each unit through a fixed path, and every check state
prints one verdict word from a script; the word picks the next state. There
are 104 such words today, and every one of the template's 48 gates is
non-overridable. A word the state doesn't route leaves it blocked, with no
evidence the manager can submit and no override to record.

The unusual endings that are covered each got their own word after someone
hit them: `merged` from the waiting state for a person's merge of a pull
request the run handed over, a `removed` teardown mode for a worker torn down
outside the run, a `pr none` retirement for a unit that ended with no pull
request, `not-open` and `no-pr` at the board check, `worker_gone` at a
re-brief. Each handles a single case and needs the case to arrive at the
state that knows it. A pull request merged by hand before the run verified
it, a unit with two pull requests, or a unit the owner decides is finished
for reasons the template never imagined has no route.

The cost shows up in the record. In the manager records of three runs over
the three days ending 2026-12-15 (UTC), the managers made 56 merges and
recorded 26 landings; in one run 23 of 41 merges happened while the workflow
sat in its waiting or picking step, and most teardowns were done by hand from
the waiting step. When a manager can't work around a blocked step, the owner
has to type a directed `koto next --to` transition (issue #2634), and nothing
records why the run jumped or what it skipped. There is also a gap in the
guard: the removed-outside-the-run retirement reads no pull request state, so
a unit whose worker was removed while its pull request was still open can be
retired as if it were finished.

## Goals

- A manager can close any unit that has no open pull request, whatever way it
  ended, in one action it starts from its waiting state. The class is defined
  by the facts, not by a list of endings, so an ending nobody has named yet is
  covered.
- The record of a unit closed this way says what happened: the merges that
  were found, the reason it ended, and, when a person decided, who decided and
  on what authority.
- Every merge the manager knows about appears as a landing in its record.
- Nobody types a command (a koto command or a shell command), and no merge or
  teardown has to happen beside the workflow because it had no route. Telling
  the manager something in conversation is not a command.
- An open, unmerged pull request is never recorded as landed.

## User Stories

- As a manager whose worker's pull request was merged by hand on GitHub, I
  want to record the unit as landed with the merge I found, so that the run
  goes on to retire the worker instead of waiting for a merge it was supposed
  to make.
- As a manager whose worker's niwa instance was removed while its unit was
  open, I want to record that the unit ended and why, so that the worker stops
  counting against my cap and I can dispatch the next unit.
- As an owner, or a coordinator above the manager, who knows a unit was
  handled some way the workflow can't see, I want to record that decision and
  have the manager close the unit on it, so that the run continues and the
  record shows the reason and who decided.
- As a manager whose unit produced no pull request, or two, I want to close it
  with what it actually produced, so that the workflow doesn't insist on
  exactly one pull request first.
- As a manager told to close a unit whose pull request is still open, I want
  the workflow to refuse and name that pull request, so that I don't record
  work as finished while it's still in review.
- As an owner reading a manager's record afterwards, I want a unit closed off
  the listed path to say so, so that I can tell it from one that walked the
  listed path and see what was found or who decided.

## Requirements

### Functional

- **R1. One general exit.** The coordinate workflow offers one exit, started
  by a single manager action from its waiting state, that closes a named unit.
  The manager supplies the unit, a reason, and optionally a recorded decision
  (R5). The exit isn't specific to any one kind of ending. Inside, it may be
  several template states (R12); "one action" means the manager makes no
  choice of route after starting it. It still carries out what each state
  asks: the one write the record step needs and, for a unit with a live or
  gone worker, the existing teardown's mode.
- **R2. The facts decide the outcome.** The exit decides how the unit ended
  from what GitHub and niwa report when it runs: every pull request tied to
  the unit, the state of each (open, draft, merged or closed unmerged), and
  whether the unit's worker instance still exists. A pull request is tied to
  the unit when it is the one on the unit's holding, or when its head branch
  is the unit's branch in the unit's repository. The manager's reason is
  recorded but never changes the outcome.
- **R3. Outcome rule.** The outcome follows this table. Draft pull requests
  count as open, and "merged" means merged into the repository's default
  branch; a pull request merged into another base counts as closed unmerged.

  | Pull requests found | No decision supplied | Decision supplied |
  |---------------------|----------------------|-------------------|
  | any open | refused (R6) | refused (R6) |
  | at least one merged, none open | landed | landed, decision recorded with it |
  | none merged, none open | ended | handled |

  One more refusal applies before ended or handled: when the worker
  instance still exists and its branch holds commits no merged pull request
  carries, the exit refuses and names the branch, because the existing
  teardown refuses to remove such a worker.

- **R4. What each outcome records.** A landed unit records every merged pull
  request with its merge commit and who merged it, and lists any closed
  unmerged ones; it is a landing like the one the listed path records, so
  anything that counts landings counts it. An ended unit records the reason
  and what was found: no pull request, the closed unmerged ones, and whether
  the worker instance was gone. A handled unit records the same as ended plus
  the decision: its reason, who decided, and the authority it was given on.
- **R5. A decision must be recorded, and must name this unit.** A decision is
  accepted only when it was recorded before the exit runs, through the record
  the workspace already keeps of a decision, its decider (a person or a
  session) and the authority it was given on, and when it names this unit.
  The exit checks that those fields are present and that the unit matches; it
  does not judge whether the decider was allowed to decide. A supplied
  decision that is missing, lacks a decider, or names another unit is refused,
  and the refusal says which. Two mechanical checks also apply, since they
  need no judgment: a decision recorded before the unit was dispatched is
  refused, and so is one whose decider is the manager's own run.
- **R6. Refuse an open pull request.** When any pull request tied to the unit
  is open or draft, the exit refuses whatever the manager supplied. The
  refusal names each open pull request, the record is unchanged, and the unit
  stays open.
- **R7. Refuse what it can't establish.** The exit refuses, naming the reason,
  when the record holds no such unit (including a unit already closed), or
  when a GitHub or niwa read fails or doesn't finish within the time the
  workflow gives a check. Every refusal leaves the record unchanged and
  returns the run to its waiting state, where the manager can try again.
- **R8. Move on without another action.** After the exit records a unit, the
  run continues on its own. A unit whose worker instance still exists goes to
  the existing teardown, whatever its outcome. A unit whose instance is gone
  has its holding removed through the existing retirement route, which frees
  its slot in the cap.
- **R9. No directed transition and no command.** Every path through the exit
  is reachable by ordinary workflow evidence. Nothing in it needs a directed
  koto transition or a command the owner types.
- **R10. Close the open-pull-request gap in retirement.** The existing route
  that retires a unit whose worker was removed outside the run applies R6's
  check before it retires: a unit with an open or draft pull request is
  refused, the refusal names the pull request, and the record is unchanged.
  A removed-worker unit with merged or no pull requests retires as it does
  today.
- **R11. Say what it replaces.** The design names which of today's per-case
  verdict words and routes the exit makes redundant and says whether each is
  kept or retired. For each of these endings, it gives the number of states
  the unit walks through from the waiting state until its holding is removed,
  before and after: a pull request merged by hand; a worker instance removed
  with no pull request; a unit handled on an owner's decision; a unit with
  two merged pull requests.

### Non-functional

- **R12. Check reads, manager writes.** The exit keeps the template's rule
  that a check reads and the manager writes: the facts are read by a check
  state, the manager writes the record, and the existing record step confirms
  the write. The record step reads the pull requests again and refuses a write
  whose outcome no longer matches them, so a pull request that opens or
  merges between the read and the write can't produce a wrong record.
- **R13. Readable record.** Each unit closed by the exit carries a marker in
  the record that names the exit and its outcome (landed, ended or handled),
  next to what was found or who decided. A unit that walked the listed path
  carries no such marker.
- **R14. Bounded reads.** The exit's reads finish within the time koto gives a
  check action, or the check returns the unreadable refusal of R7 rather than
  blocking the step.
- **R15. Named surface.** The design lists every coordinate template state and
  script the exit changes, so it can be built beside other work on the same
  template.

## Acceptance Criteria

The criteria run in a sandbox workspace with a manager and its workers. "The
record" means the manager's state file; "the unit stays open" means its
holding is still there afterwards; the cap is read from the number of
holdings. The workflow log is the manager's koto session.

- [ ] A reviewer merges a worker's pull request by hand on GitHub and prompts
  the manager once. The record shows a landing for the unit with that merge
  commit and the merger, marked as closed by the exit, and the manager's next
  state is the existing teardown for that worker.
- [ ] A worker opens no pull request, the reviewer removes its instance with
  niwa, and prompts the manager once. The record shows the unit ended, with
  the reason, "no pull request" and "instance gone", the holding is gone, and
  the holding count is one lower.
- [ ] A unit has one merged and one closed unmerged pull request. It closes as
  landed; the record names the merged one as the landing and lists the closed
  one.
- [ ] A unit has two merged pull requests. It closes as landed and the record
  names both merges.
- [ ] A unit's only pull request was closed unmerged, its worker instance
  still exists, and its branch holds no commit beyond its base. It closes as
  ended and the manager's next state is the existing teardown.
- [ ] A unit's only pull request was closed unmerged and its worker instance
  still exists with that pull request's commits on its branch. The exit
  refuses, naming the branch, and the record is unchanged.
- [ ] The reviewer opens a pull request from a unit's branch without linking
  it to the holding, merges it, and prompts the manager. The unit closes as
  landed with that merge.
- [ ] The reviewer records a decision, naming themselves as decider, that a
  unit with no pull request was handled outside the run, and tells the
  manager. The record shows the unit handled, with the reason and the
  decider, and the run continues.
- [ ] The reviewer tells the manager to close as handled a unit with no
  recorded decision, then with a decision that names no decider, then with a
  decision that names a different unit. Each time the manager's run refuses,
  naming the problem, and the unit stays open.
- [ ] A unit whose pull request merged is closed with a recorded decision. It
  closes as landed, and the record carries the decision beside the landing.
- [ ] A unit's pull request is open. The manager is told to close it with no
  decision, and again with a recorded decision. Each time the run refuses,
  the refusal names that pull request, the record is unchanged, and the unit
  stays open. The same holds when the pull request is a draft, and when the
  unit has one merged and one open pull request.
- [ ] The manager is told to close a unit the record doesn't hold. The run
  refuses, the record is unchanged, and the manager is back in its waiting
  state.
- [ ] With GitHub unreachable from the sandbox, the manager starts the exit.
  The run refuses as unreadable, the record is unchanged, and the manager is
  back in its waiting state. The same holds when the niwa read fails, and
  when a read is held past the check's time limit.
- [ ] The reviewer opens a pull request between the exit's read and the
  manager's write. The record step refuses the write and the record is
  unchanged.
- [ ] A unit whose worker was removed while its pull request is open can't be
  retired by the removed-outside-the-run route; the refusal names the pull
  request. The same route still retires a removed-worker unit whose pull
  request merged.
- [ ] A unit that walked the listed path carries no exit marker in the record.
- [ ] Across all of the above, the workflow log shows no directed transition
  and no command typed by the owner.
- [ ] Review of the design confirms it lists the redundant verdict words and
  routes, the before and after state counts for each ending in R11, and every
  template state and script it changes.

## Out of Scope

- The teardown pass itself (inventory, handoff, destroy), and why a finished
  worker's koto session reads as running. The exit hands a unit with a live
  instance to the existing teardown and changes nothing inside it.
- A new kind of authority, and grants, gates and posture. Who may close a unit
  off the listed path follows the existing record of who made a decision and
  on what authority.
- How the manager's wait ends on the event it waits for, keeping the record of
  workers in step with niwa (cap counting, the stopped check, the name join),
  and moving template states to background actions. Each is separate work on
  the same template.
- Removing the per-case routes the exit makes redundant. The design says which
  they are; whether and when they go is decided there and in the PLAN.
- A merge the run itself makes. The exit records endings; it never merges or
  closes a pull request.

## Known Limitations

- The exit trusts GitHub's report of who merged a pull request. A merge made
  through an automation account names that account.
- A pull request from a fork, or from a branch other than the unit's, isn't
  tied to the unit. If it holds the unit's work, the manager links it to the
  holding first through the existing report path, or closes the unit as
  handled on a recorded decision.
- A branch reused across two units ties its pull requests to both.

## Decisions and Trade-offs

- **One exit, routed by facts, over one more verdict per case.** A new word per
  case is how the template reached 104 of them, and the next unlisted case
  still wedges. A single exit whose outcome comes from what GitHub and niwa
  report covers listed and unlisted endings alike.
- **The manager can't pick landed or ended.** The alternative was to let the
  manager name the outcome and have the exit check it. The facts already say
  which it is, so asking the manager adds a way to be wrong and nothing else.
  The one thing the facts can't supply is a person's decision, so that is the
  one input that changes the outcome (ended becomes handled).
- **Refuse every close while a pull request is open, not only landed.** The
  alternative was to let ended or handled close a unit with an open pull
  request left for someone else. That leaves a live pull request with no unit
  behind it, which is the drift the exit is meant to stop; closing or
  re-dispatching it first is one more step and keeps the record honest.
- **The decider comes from a recorded decision, not from the manager's text.**
  A relayed "the owner said" in a message isn't a decision in this workspace;
  the record of who decided and on what authority already exists, and the exit
  reads it rather than inventing a second one.
- **A slow read refuses rather than holds.** Holding the step to retry would
  keep the run in a state the manager can't leave. A refusal returns it to the
  waiting state, where the manager can try again or do other work.
