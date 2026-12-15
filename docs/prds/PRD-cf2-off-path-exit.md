---
schema: prd/v1
status: Draft
problem: |
  A coordinate manager can only close a unit along the path the template lists,
  and each unusual ending (a pull request merged by hand, a worker removed, no
  pull request, several) has its own verdict word and route. An ending nobody
  listed leaves a non-overridable step blocked, so managers merge and tear down
  beside the workflow, and the record of which units landed goes wrong.
goals: |
  A manager closes any unit that ended off the listed path in one step from its
  waiting state. The record says what was found or who decided, the run moves
  on with nobody typing a koto command, and a unit with an open pull request is
  never recorded as landed.
upstream: docs/briefs/BRIEF-cf2-off-path-exit.md
---

# PRD: Off-Path Exit for a Coordinate Unit

## Status

Draft

## Problem Statement

`/shirabe:coordinate` runs a manager session that dispatches one worker per
unit, waits for it, verifies and lands its pull request, and retires the
worker. The template walks each unit through a fixed path, and every check
state prints one verdict word from a script; the word picks the next state.
There are 104 such words today, and every one of the template's 48 gates is
non-overridable. A word the state doesn't route leaves it blocked, with no
evidence the manager can submit and no override to record.

The unusual endings that are covered each got their own word after someone
hit them: `merged` from the waiting state for a person's merge of a pull
request the run handed over, a `removed` teardown mode for a worker torn down
outside the run, a `pr none` retirement for a unit that ended with no pull
request, `not-open` and `no-pr` at the board check, `worker_gone` at a
re-brief. Each one handles a single case and needs the case to arrive at the
state that knows it. A pull request merged by hand before the run verified it,
a unit with two pull requests, or something the owner decides is finished for
reasons the template never imagined has no such route.

The cost shows up in the record. In the runs measured from 2026-12-12 to
2026-12-15 (UTC), three managers made 56 merges and recorded 26 landings; in
one lane 23 of 41 merges ran while the workflow sat in its waiting or picking
step, and most teardowns were done by hand from the waiting step. When a
manager can't work around a blocked step, the owner has to type a directed
`koto next --to` transition (issue #2634), and nothing records why the run
jumped or what it skipped. There is also a gap in the guard: the
removed-outside-the-run retirement reads no pull request state, so a unit
whose worker was removed while its pull request was still open can be retired
as if it were finished.

## Goals

- A manager can close a unit that ended off the listed path, including an
  ending nobody has listed yet, in one step it starts from its waiting state.
- The record of a unit closed this way says what happened: the merges that
  were found, the reason it ended, and, when a person decided, who decided and
  on what authority.
- The record's landings match the merges that happened: no merge exists that
  the record doesn't know about.
- Nobody types a koto command, and no merge or teardown has to happen beside
  the workflow because it had no route.
- An open, unmerged pull request is never recorded as landed.

## User Stories

- As a manager whose worker's pull request was merged by hand on GitHub, I
  want to record the unit as landed with the merge I found, so that the run
  goes on to retire the worker instead of waiting for a merge it was supposed
  to make.
- As a manager whose worker's niwa instance was removed while its unit was
  open, I want to record that the unit ended and why, so that the worker stops
  counting against my cap and I can dispatch the next unit.
- As an owner who knows a unit was handled some way the workflow can't see, I
  want to tell the manager to treat it as handled outside the run, so that the
  run continues and the record shows the reason and that I decided it.
- As a manager whose unit produced no pull request, or two, I want to close it
  with what it actually produced, so that the workflow doesn't insist on
  exactly one pull request first.
- As an owner reading a manager's record afterwards, I want a unit closed off
  the listed path to say so, so that I can tell it from one that walked the
  listed path and can see what was found or who decided.

## Requirements

### Functional

- **R1. One general exit.** The coordinate workflow offers one step, reachable
  from its waiting state, that closes a named unit whose ending the listed path
  doesn't cover. It takes the unit and the manager's reason. It isn't specific
  to any one kind of ending.
- **R2. The workflow reads the facts, not the manager.** The exit decides how
  the unit ended from what GitHub and niwa report at the time it runs: every
  pull request tied to the unit (the one on its holding and any opened from its
  branch), whether each is open, merged or closed unmerged, and whether the
  unit's worker instance still exists. What the manager writes in its reason is
  recorded but never decides the outcome.
- **R3. Landed when something merged and nothing is open.** When at least one
  of the unit's pull requests merged and none is open, the exit records the
  unit as landed, naming every merged pull request with its merge commit and
  who merged it. This is the same landing the listed path would record, so
  anything that reads landings counts it.
- **R4. Ended when nothing merged and nothing is open.** When none of the
  unit's pull requests merged and none is open (it had none, or each closed
  unmerged), the exit records the unit as ended, with the manager's reason and
  what was found (no pull request, closed unmerged pull requests, worker
  instance gone).
- **R5. Handled outside the run, on a named decision.** The manager can ask to
  close a unit as handled outside the run. The exit accepts that only when the
  decision is recorded with who made it and on what authority, in the shape the
  workspace already uses for recording a decision and its decider. The record
  of the closed unit carries the reason and names the decider. A request with
  no recorded decider is refused.
- **R6. Refuse an open pull request.** When any pull request tied to the unit
  is open and unmerged, the exit refuses to close the unit, whatever the
  manager asked for (landed, ended or handled). The refusal names each open
  pull request, the record is unchanged, and the unit stays open.
- **R7. Refuse what it can't establish.** The exit refuses, naming the reason,
  when the unit isn't one the record holds, or when a GitHub or niwa read it
  needs doesn't return. A refusal leaves the record unchanged and returns the
  run to its waiting state.
- **R8. Move on in one step.** After the exit records a unit, the run continues
  without another command from anyone: a unit whose worker instance still
  exists goes on to the existing teardown, and a unit whose instance is gone is
  retired from the record directly, freeing its slot.
- **R9. No directed transition and no owner-typed command.** Every path through
  the exit is reachable by ordinary workflow evidence. Nothing in it needs a
  directed koto transition or a command the owner types.
- **R10. Close the open-pull-request gap in retirement.** Retiring a unit whose
  worker was removed outside the run checks its pull requests the same way R6
  does, so no route retires a unit with an open pull request.
- **R11. Say what it replaces.** The design names which of today's per-case
  verdict words and routes the exit makes redundant, says whether each is kept
  or retired, and says how many states a unit walks through for each of the
  endings above, before and after.

### Non-functional

- **R12. Fits the template's existing rules.** The exit keeps the template's
  rule that a check reads and the manager writes: the facts are read by a check
  state, and the record is written by the manager and then confirmed by the
  existing record step.
- **R13. Readable record.** A person reading the record can tell a unit closed
  by the exit from one that walked the listed path, and can see, for each, what
  was found or who decided, without reading the workflow log.
- **R14. Bounded reads.** The exit's reads finish within the time the workflow
  allows a check (koto's action limit), or hold and retry the way the
  template's other checks do; a slow read doesn't fail the step.
- **R15. Named surface.** The design lists every coordinate template state and
  script the exit changes, so it can be built beside other work on the same
  template.

## Acceptance Criteria

- [ ] In a sandbox workspace with a manager holding one worker, a reviewer
  merges the worker's pull request by hand on GitHub and prompts the manager
  once. The record shows the unit landed with that merge and who merged it,
  the run goes on to retire the worker, and no step stays blocked.
- [ ] The reviewer removes a second worker's instance with niwa while its unit
  is open and its pull request was never opened, and prompts the manager once.
  The record shows the unit ended with the reason, the holding is gone, and the
  worker no longer counts against the cap.
- [ ] The reviewer records a decision, naming themselves as decider, that a
  third unit was handled outside the run, and tells the manager. The record
  shows the unit closed as handled, with the reason and the decider, and the
  run continues.
- [ ] The reviewer tells the manager to close as handled a unit with no
  recorded decision. The manager refuses, naming the missing decider, and the
  unit stays open.
- [ ] A unit with two merged pull requests closes as landed and the record
  names both merges.
- [ ] A unit with no pull request and a gone worker closes as ended.
- [ ] The reviewer tells the manager to treat as landed a unit whose pull
  request is open and unmerged. The manager refuses, the refusal names that
  pull request, the record is unchanged, and the unit stays open. The same
  holds when the manager asks for ended or handled.
- [ ] A unit whose worker was removed while its pull request is open can't be
  retired by the removed-outside-the-run route either; the refusal names the
  pull request.
- [ ] Across all of the above, the workflow log shows no directed transition
  and no command typed by the owner.
- [ ] The design lists the verdict words and routes the exit makes redundant,
  states whether the per-unit path gets shorter for each ending above, and
  lists every template state and script it changes.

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
- A unit's tie to a pull request it never linked comes from the unit's branch.
  A pull request opened from a different branch for the same work isn't found,
  and the manager has to link it first through the existing report path.

## Decisions and Trade-offs

- **One exit, routed by facts, over one more verdict per case.** A new word per
  case is how the template reached 104 of them, and the next unlisted case
  still wedges. A single exit whose outcome comes from what GitHub and niwa
  report covers listed and unlisted endings alike.
- **Refuse every close while a pull request is open, not only "landed".** The
  alternative was to let "ended" or "handled" close a unit with an open pull
  request left for someone else. That leaves a live pull request with no unit
  behind it, which is exactly the drift the exit is meant to stop; closing or
  re-dispatching it first is one more step and keeps the record honest.
- **The decider comes from a recorded decision, not from the manager's text.**
  A relayed "the owner said" in a message isn't a decision in this workspace;
  the record of who decided and on what authority already exists, and the exit
  reads it rather than inventing a second one.
