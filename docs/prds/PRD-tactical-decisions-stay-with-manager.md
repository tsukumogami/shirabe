---
schema: prd/v1
status: Draft
problem: |
  Decisions about one lane (whether to review, merge, close or leave
  something open, what goes next, who does it) keep reaching the owner. A
  manager's brief tells it to wait for clearance, a director can only settle
  a question or pass it up, nothing checks a merge question before it reaches
  the owner, and several workflow steps ask the owner directly. The owner
  answers with less evidence than the manager had, and finished work waits.
goals: |
  A manager makes every tactical decision in its lane within the authority it
  holds and reports afterwards. A director returns such a question without
  answering it, and the record says so. The owner is asked only for what a
  person alone can do or judge, and still gets every such request. No session
  gains a permission and no gate gets easier to pass.
upstream: docs/briefs/BRIEF-tactical-decisions-stay-with-manager.md
source_issue: 2977
---

# PRD: Tactical decisions stay with the manager

## Status

Draft

Covers #2977 with its first comment, #2971, #2501, #2956, the part of #2834 about
who approves a verdict pull request, and the parts of #2665 about who a manager
reports to, what its review covers, and its merge, close and teardown posture.

## Problem Statement

A manager runs a lane: it dispatches workers, checks what they push and lands
it. Whether a pull request is reviewed, merged, closed or left open, what goes
next and who does it are calls about that lane, and the manager has the facts.
Those calls still arrive in the owner's queue. On one day three directors,
working separately, each passed the owner questions of this kind (#2977). The
owner then decides with less evidence than the session that asked, and finished
work waits for the answer.

Four separate things send the question up, and fixing one leaves the rest:

- **What sessions are told.** The brief of a manager that holds the merge grant
  says to merge only after its coordinator clears the pull request. Without a
  grant it says a merge isn't the manager's at all. The text is fixed at
  dispatch, so a grant added later is contradicted every time the manager
  re-reads its brief. The Director list says to route questions to the owner and
  never says to send one back.
- **No way down.** A director deciding on a question can settle it, escalate it
  or hold it. Settling decides for the lane. Escalating needs a record that the
  director is undecided, which isn't true.
- **No check on the way up.** Any session can put "may this merge?" to the owner,
  and nothing asks what makes it need a person.
- **Steps that ask the owner themselves.** A worker's result that can't be tied
  to its session holds the lane until the owner answers, even when the pull
  request merged days ago. If the owner accepts it, the result can be dropped
  while the record says it landed (#2971). A milestone verdict waits for a
  reviewer that a manager with nobody above it reads as the owner (#2834).

Two neighbouring gaps have the same shape. A dispatcher can't answer a worker's
question about the brief it wrote, because the ground on the question reserves
it for the owner (#2501). And when the gate refuses a worker a step, no text
says what its coordinator does next, so one ran the refused step without
checking its own grant (#2956).

Some questions do need a person. They arrive in the same queue, looking the
same as the rest.

## Goals

- A manager decides its lane's reviews, merges, closes, order and assignment,
  acts within the authority it holds at that moment, and reports afterwards.
- A question that was the manager's to decide comes back to it from any level,
  the owner's queue included, and the record can't be read as the owner's
  answer.
- The owner's queue holds only what a person alone can do or judge, each with
  its reason, and nothing of that kind is lost or slowed on the way.
- Authority stays as it is: a step a gate refuses is still refused, and a
  failing check is fixed rather than asked about.

## User Stories

In these stories a manager runs one lane, a director dispatches managers, and
the owner is the person the workspace runs for.

- As a manager that holds the merge grant, I want to merge a worker's pull
  request once its checks are green and my review is done, so that finished work
  lands without a question.
- As a manager without the merge grant, I want to decide that a pull request
  should merge and hand up only the step, so that whoever holds the authority
  can take it without deciding again.
- As a director, I want to return a lane's own question to its manager without
  answering it or claiming doubt, so that I don't become a relay.
- As a director, I want to do the same for a question already waiting on the
  owner, so that a mistake made below me doesn't cost the owner a read.
- As a manager whose question came back, I want to be told by a channel I act on,
  so that I decide it instead of waiting.
- As a worker that needs a credential, I want my request to reach the owner
  directly, so that nobody returns it to me as my own decision.
- As a manager holding a result I can't tie to its worker, I want to close the
  unit when GitHub shows its pull request merged, so that the lane keeps moving.
- As a manager, I want to answer a worker's question about the brief I wrote, so
  that a one-file change of scope doesn't climb to the owner.
- As a coordinator whose worker was refused a step, I want to know when I may run
  it and when it goes up, so that I never work around a refusal by accident.

## Requirements

A **tactical decision** is whether a pull request or issue in a lane is
reviewed, merged, closed or left open, the order of the lane's work, or who
does a piece of it, running a check included. A **step** is the act itself, such
as the merge. Deciding belongs to the manager. Taking the step needs authority,
which this document doesn't change.

A **person's matter** is one of three things: a credential or access only a
person can supply; a step that the live authority reading shows no coordinator
on the asking session's dispatcher chain may take; or a judgment only the owner
can make, such as reversing the owner's earlier answer or changing scope above
the lane. A failing check is never one.

### Who decides

- **R1.** The coordinate skill's Manager list says the manager makes every
  tactical decision in its lane and reports it afterwards.
- **R2.** The same list says a manager brings its director only what affects work
  outside its lane, and says what it affects.
- **R3.** The Director list makes a director accountable for returning a tactical
  decision to the manager whose lane it belongs to, neither answering it nor
  passing it up.
- **R4.** The question procedure says, before it lists any ground for passing a
  question up, that tactical decisions belong to the lane's manager, names what
  is a person's matter, and says a failing check is fixed and never asked about.
- **R5.** Every other text that states who decides a merge, a close or the order
  of work agrees with R1 to R4: the loop reference, the state-key reference, the
  question command guide, the workflow's own directives, and the guidance shown
  to a run resumed on an older template.

### What a brief says

- **R6.** A coordinator's brief says which decisions are the manager's, whether
  or not a grant is named, and doesn't make a manager wait for clearance of its
  own lane's pull requests. A manager without the authority for a step is told to
  hand up the step, with its decision made.
- **R7.** A coordinator's brief presents any authority it names as what was true
  at dispatch, names the command that reads it live, and says the live reading
  wins.
- **R8.** A worker's brief keeps its present rules: a worker merges only what its
  coordinator cleared, and reports a step it was refused.

### Returning a question

- **R9.** A director deciding on a question can return it to the lane it came
  from as that lane's own decision. The return needs no record that the director
  is undecided and chooses no option.
- **R10.** A return works on a question waiting on the returning session, one
  passed further up, and one waiting on the owner. Only the question's raiser, a
  session continuing the raiser, or a session on the raiser's dispatcher chain
  can make it. From any other session it is refused and writes nothing.
- **R11.** After a return the question is in no queue above the lane, the owner's
  included. The record shows that it was returned, which session returned it,
  that the lane decides it, and that the owner gave no answer. It shows no chosen
  option, never counts as an earlier answer of the owner's, and its reason
  follows a fixed form that can't be filled with words credited to the owner.
- **R12.** Closing or moving a question the owner was asked never reads as the
  owner's answer, whichever command did it. If the owner's own answer arrives
  after a return, the owner's answer stands.
- **R13.** The raiser is told of the return in a form it acts on: from its
  dispatcher's address, or as the outcome of its own question in its own run. A
  return whose notice hasn't been sent shows as owed until it is.
- **R14.** When the question was raised by a worker, the return names the lane's
  manager as the one who decides, and the manager is told as well.
- **R15.** A question that states a person's matter can't be returned. The refusal
  names the matter and says where the question goes instead.

### Before a question reaches the owner

- **R16.** Raising or passing up a question to a person about merging, closing or
  leaving open a pull request or issue is refused unless it states a person's
  matter. The refusal names whose decision it is and what to do instead. The same
  rule holds where a run checks what it is about to surface.
- **R17.** The check reads what the question declares, never its prose. A question
  to a person that links a pull request or issue must declare whether it asks to
  merge, close or leave it open; without that declaration it is refused with the
  missing part named.
- **R18.** A step offered as a person's matter carries the authority reading that
  shows it. The rule doesn't accept a statement that no reading supports.
- **R19.** The owner's prompt leaves out an open question that R16 would refuse
  and names it to the session as one to return. The question isn't closed or
  hidden from any listing by that.
- **R20.** A request for a credential, for access, or for a step the gate table
  denies reaches the owner with no added step.

### A result that can't be tied to its worker

- **R21.** When GitHub shows the unit's pull request merged, the manager closes
  the unit on that fact with no question to anyone. The pull request must be
  matched to the unit by something other than the unconfirmed result. The result
  stays marked unconfirmed and isn't cited as evidence.
- **R22.** When GitHub can't be read, the unit stays held and the read is retried.
  An unreadable answer is neither a merge nor a reason to ask the owner.
- **R23.** A unit held for this reason doesn't stop the run from landing its other
  units.
- **R24.** An accepted result is then processed for its own unit, whatever other
  workers reported in the meantime. This holds for a result that came on a
  request and for one that came by message.

- **R25.** When the pull request hasn't merged, the first reader of the held
  result is the manager's reviewer. A director may refuse the result or pass it up
  with its own reading. Accepting it stays with a person, as today. A manager that
  no session dispatched asks the person who started it.

### A question about a brief

- **R26.** The session that dispatched a worker can settle, as the addressee and
  in its own name, a question about the scope of the brief it wrote. A deviation
  from the wording of a plan step, inside that step's own files, counts as one.
- **R27.** A scope question about anything the dispatcher didn't set, such as a
  plan's or roadmap's scope, is still refused to every session below the owner.
- **R28.** Neither path needs a false record of doubt or a withdrawal. When the
  dispatcher finds that the worker named the wrong ground, the record keeps the
  worker's ground and shows who set it aside and why.

### A step the gate refused a worker

- **R29.** A coordinator that receives a refused step runs it only when its own
  authority, read at that moment, names that step for that repository. Its next
  report then quotes the worker's refusal.
- **R30.** Otherwise the step goes up with the refusal quoted. Nobody retries it
  another way or hands it to another session at the same level. This is written
  once in the brief template's reference and once in the loop reference, and the
  worker's half is in the brief a worker receives.

### A manager's standing

- **R31.** The milestone verdict step says who approves a verdict pull request: the
  director when one dispatched the manager, otherwise the person who started it.
  Whoever wrote the verdict still never approves it. Once it is approved, a manager
  that holds the merge grant merges it at the approved head and asks nobody.
- **R32.** A manager that no session dispatched reports to the person who started
  it, without asking. A manager's review of a worker's pull request checks fit
  with the roadmap item and the lane's other work. A manager tears down each
  finished worker. A run whose authority can be read never asks which of merge,
  close and teardown it may do.

### Constraints

- **R33.** No change adds a permission to any session, and none lets a step
  through that a gate refuses today. Each change in the design says why.
- **R34.** The first change to ship is the wording in R1 to R4 and R6 to R8. It
  changes no workflow template, tells a director to use only commands that already
  exist, and can be merged and released with nothing after it.
- **R35.** The changes work beside the open work on direction that doesn't come
  from a coordinator's parent (#2926), whichever lands first.
- **R36.** Every test of these rules that runs the real engine uses an isolated
  local store.

## Acceptance Criteria

Each criterion names what a reviewer runs or reads once the change it belongs to
has landed. Paths are under `skills/coordinate/` unless given in full. A test
named here by what it drives may live in a new or an existing suite.

**Who decides, and what a brief says**

- [ ] **AC1** (R1, R2, R3). In `SKILL.md`, the Manager list says the manager makes
  the lane's review, merge, close, leave-open, order and assignment decisions,
  reports them afterwards, and brings its director only what affects work outside
  the lane. The Director list says a director returns such a decision and is
  accountable for doing so. `scripts/rule-coverage_test.sh` and
  `scripts/entry-ceiling_test.sh` pass.
- [ ] **AC2** (R4). In `references/question-procedure.md` at the repository root,
  step 3 states the manager's decisions, the three person's matters and the
  failing-check rule above the first ground it lists.
- [ ] **AC3** (R5). `grep` for the merge and close rules in `references/loop.md`,
  `references/state-keys.md`, `docs/guides/question-commands.md`, the coordinate
  template and the resumed-run wording table finds no sentence that sends a
  tactical decision above the manager or calls merging a decision for the owner.
- [ ] **AC4** (R6, R7). `scripts/render-brief_test.sh` renders a coordinator brief
  with the merge grant, one with another grant and one with none. Each names the
  manager's decisions and the live authority command and says the live reading
  wins. None contains the sentence that makes the manager wait for clearance. The
  two without the merge grant say to hand the step up with the decision made.
- [ ] **AC5** (R8). The same suite renders a worker brief with and without a grant,
  and its authority line reads as it did before the change.

**Returning a question**

- [ ] **AC6** (R9, R10, R11, R13). An engine test raises "may this merge?" from a
  manager, runs it through a director's decision step, and returns it. The
  question is then absent from the director's and the owner's listings, the
  manager's run reports that the decision is its own, and no undecided attempt
  by the director exists.
- [ ] **AC7** (R10, R11, R12). The same test, starting from a question passed up to
  the owner and from one raised straight to the owner, ends the same way. The
  record shows a return, the returning session, no chosen option and no answer,
  and a lookup of the owner's earlier answers finds nothing.
- [ ] **AC8** (R10). A return attempted by a session dispatched by the same
  director, by a worker below the raiser, and by an unrelated session is refused
  each time, and the question's history is unchanged.
- [ ] **AC9** (R11, R12). A return whose reason text claims the owner answered is
  refused or stored under wording that says a session wrote it. A verified owner
  answer recorded after a return is the one in effect.
- [ ] **AC10** (R13). When sending the notice fails, the run lists the notice as
  owed and offers it again. It stops being owed once sent.
- [ ] **AC11** (R14). A worker's question returned by a director names the manager
  as the one who decides, and both the worker and the manager get a notice.
- [ ] **AC12** (R15). Returning a credential request, a step that the authority
  reading shows no coordinator above may take, and a question that would reverse
  the owner's earlier answer is refused each time with the matter named.

**Before a question reaches the owner**

- [ ] **AC13** (R16, R17). `shirabe question raise` and `shirabe question pass-up`
  to a person refuse a question declared as a merge, a close and a leave-open that
  states no person's matter, and one that links a pull request or issue and
  declares nothing. Each refusal names the manager as the decider or the missing
  declaration, and writes nothing.
- [ ] **AC14** (R16, R18). The run's check on what it surfaces refuses a merge or
  close request whose authority reading shows that the session itself, or a
  coordinator above it, may take the step. It accepts one whose reading shows
  none may. A request that states a person's matter but has no reading behind it
  is refused.
- [ ] **AC15** (R19). With such a question already open, the owner's prompt doesn't
  contain it, the session is told to return it, and the listing still shows it.
- [ ] **AC16** (R20). A credential request, an access request and a step the gate
  table denies each reach the owner's listing in the same number of commands as
  before the change.
- [ ] **AC17** (R16). A question that asks to merge past a failing check is refused,
  whatever else it states.

**Unconfirmed results**

- [ ] **AC18** (R21). An engine test holds a result it can't confirm, with GitHub
  stubbed to show the unit's pull request merged. The unit closes, no question is
  raised, and the record marks the result unconfirmed. When only the unconfirmed
  result names the pull request and nothing else matches it to the unit, the unit
  doesn't close this way.
- [ ] **AC19** (R22). With GitHub stubbed to fail, the unit stays held, no question
  is raised, and the next read is made.
- [ ] **AC20** (R23). With one unit held, a second unit's ready pull request lands in
  the same run.
- [ ] **AC21** (R24). After an accept, the result is classified for its own unit in
  three cases: the log already holds another worker's progress message, it holds
  another worker's report, and the accepted result itself came by message.

- [ ] **AC22** (R25). With the pull request open, a manager that a director
  dispatched sends the held result to that director and raises nothing to the
  owner. The director's refusal releases the unit for a new attempt. Its pass-up
  reaches the owner with the director's reading attached. A manager nobody
  dispatched raises it to the person who started it.

**Briefs, refused steps and a manager's standing**

- [ ] **AC23** (R26, R28). In a fresh repository a worker raises a question about its
  brief's scope and its dispatcher settles it. koto records the dispatcher as the
  decider, with no undecided attempt by it and no withdrawal. A second case has the
  worker name the wrong ground: the record keeps that ground and shows who set it
  aside and why.
- [ ] **AC24** (R27). The same settle on a question about the plan's own scope is
  refused, and so is one from a session that didn't dispatch the raiser.
- [ ] **AC25** (R29, R30). A test gives a coordinator a worker's refused merge. With
  the grant for that repository the coordinator is told to take the step and its
  report carries the refusal. With no grant, with a grant for another repository
  and with a grant for another step, the step goes up with the refusal quoted.
  The rule appears once in `references/brief-template.md` and once in
  `references/loop.md`.
- [ ] **AC26** (R32). `scripts/manager-role_test.sh` asserts the reporting, review and
  teardown rules, and a start whose authority reading succeeds never reaches the
  step that asks about merge and close.
- [ ] **AC27** (R31). The milestone verdict step names the approver in both cases,
  a dispatched manager and one nobody dispatched, and tells a manager with the
  merge grant to merge at the approved head without asking again.

**Constraints**

- [ ] **AC28** (R33). For each change the design states what stops it from adding a
  permission or passing a step a gate refuses. The suites that cover the authority
  reading and the merge gate pass with no expectation loosened.
- [ ] **AC29** (R34). The first pull request changes no file that defines a workflow
  state, and every command its text names exists on `main` at its base.
- [ ] **AC30** (R35). A manager that got a return while the #2926 rule is in force
  acts on it: the notice comes from its dispatcher's address, or is the outcome of
  a question the manager raised.
- [ ] **AC31** (R36). Each engine test here runs with a temporary home and with the
  variables that select a shared session store cleared.

### Where the issues' criteria are covered

| Issue and criterion | Covered by |
|---|---|
| #2977: a verdict that returns a question to its raiser | R9, R11, R13; AC6 |
| #2977: works on a passed-up or owner-addressed question, no false attempt | R9, R10; AC6, AC7, AC8 |
| #2977: Manager and Director lists | R1, R2, R3; AC1 |
| #2977: question procedure, before the grounds | R4; AC2 |
| #2977: refusal on raising or passing up a merge or close question | R16 to R19; AC13, AC14, AC15 |
| #2977: coordinator brief names the decisions, no wait for clearance | R6; AC4 |
| #2977: brief points to the live authority reading | R7; AC4 |
| #2977: a test drives "may this merge?" through a director | AC6 |
| #2977: a credential still reaches the owner | R15, R20; AC12, AC16 |
| #2977, first comment: a merged unit closes with no owner question | R21, R23; AC18, AC20 |
| #2977, first comment: who first reads an unmerged result | R25; AC22 |
| #2971: an accepted result is processed for its own unit | R24; AC21 |
| #2834, in part: who approves and merges a verdict pull request | R31; AC27 |
| #2501: a dispatcher settles a question about its brief | R26, R27, R28; AC23, AC24 |
| #2956: what a coordinator does with a refused step | R29, R30; AC25 |
| #2665: reporting, review coverage and posture | R32; AC26 |

## Out of Scope

- New permissions, or a gate that lets more through. Decisions move only within
  authority sessions already hold.
- Merging past a failing check on anyone's decision.
- Tying a result to the worker that sent it (#2912), scoped in draft pull request
  #2978. This document covers only what happens once that can't be done.
- The exit from a long coordinator run that can hang (#2976). If the design uses
  that exit, it names the issue as a dependency.
- The rest of #2834: letting a manager merge its own verdict without someone
  else's approval. That approval is a control and stays, so #2834 stays open.
- Accepting a result that can't be tied to its worker on a session's word. Only a
  verified person accepts one, as today.
- The rest of #2665: anything beyond reporting, review coverage and posture.
- Changes to koto or niwa. Where one would help, the design names it.
- `/execute` and `/deliver` leaving a ready pull request unmerged without their
  merge flag. That is the caller's own choice, not a question to the owner.
- Going through the questions already in the owner's queue.

## Known Limitations

- The check on the way up reads declarations. A session that asks about a merge
  in prose, links nothing and declares nothing gets through, and the director's
  return is what catches it.
- A return relies on the returning session's judgment that the matter is tactical.
  The record names that session, and the raiser and the owner can both still act on
  the question afterwards.
- koto's own next step doesn't report a closed question to its raiser unless the
  closing was an answer. The notice in R13 is shirabe's to deliver until koto does.
- Calling koto directly gets past rules that live in shirabe's commands. That's true
  of the present rules too.

## Decisions and Trade-offs

- **A return is not an answer.** A director can already settle a waiting question
  with the text "yours to decide", and koto delivers that to the raiser. We don't
  use it as the general form: the record would show an answer that chose something,
  and koto refuses it once the question waits on a person. One form that works at
  every level is easier to read and to count.
- **A return is not a move.** koto lets a session on the dispatcher chain move a
  question from the owner to the manager. shirabe still treats the moved question
  as the owner's, on purpose, so that a takeover can't turn the owner's question
  into a session's. Relaxing that would weaken a protection. The question closes
  and the manager records its own decision instead.
- **The check refuses rather than redirects.** Sending a refused question to the
  dispatcher instead would hide the mistake from the session that made it, and
  the next brief would repeat it.
- **Deciding is separate from taking the step.** A manager without the merge grant
  still decides. Otherwise the fix would help only lanes that hold the grant, or
  would read as permission to merge without it.
- **Pull requests a manager wrote itself still get another reader.** #2977 lists that
  rule among the causes. The rule makes someone other than the author review the
  work, which is a control rather than a question, so it stays. R31 covers the one
  case where it sends the work to the owner for no gain.
- **Workers keep their present rule.** A worker's merge waits for its coordinator
  because reviewing it is the coordinator's job.
- **The design covers existing owner questions one at a time.** Returning them in
  bulk is an operating task, and each needs a judgment.
