---
schema: prd/v1
status: In Progress
problem: |
  A coordinate manager records a unit as ended and then leaves its worker's
  koto run unfinished, because nothing in the skill closes it. A cancel made
  from any session but the worker's holds the whole run for the owner, a
  removal niwa refuses never reaches the manager's next report, a refused
  stop leaves the run at its teardown step, and the record keeps showing a
  gone or landed unit as executing.
goals: |
  Once a unit is recorded as ended, its worker's run is closed by the worker
  when it is alive and by the manager when it is gone, niwa is asked to remove
  the worker, and a removal niwa refuses becomes a finding in the next report
  while the manager dispatches its next unit. The record says what state each
  unit is in, and each of these can be checked in a sandbox by a reviewer who
  types nothing after one prompt.
absorbed:
  - docs/briefs/BRIEF-cf2-close-worker-run-scoping.md
---

# PRD: Closing a Worker's Run After Its Unit Ends

## Status

In Progress

Absorbed [BRIEF-cf2-close-worker-run-scoping](docs/briefs/BRIEF-cf2-close-worker-run-scoping.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because a coordinate manager that has recorded a unit as
ended has no way to finish with its worker. The worker's koto run stays
unfinished, a cancel from outside the worker stops the whole run for the
owner, a removal niwa refuses never reaches the session that could act on
it, and the record keeps showing a gone or landed unit as executing. This
document's Problem Statement states that in full.

The outcome it asked for is that an ended unit's worker run is closed by
the worker when it is alive and by the manager when it is gone, niwa is
asked to remove the worker, and a refusal costs a record entry and a report
item while the manager dispatches its next unit. That is this document's
Goals. Its six journeys (a worker that is gone, a worker that is alive, a
removal refused under a dispatched manager, a removal refused for unique
work, a worker removed while its pull request is open, and a unit handled
outside the run) are the outcomes O1 to O6 and the User Stories.

Its boundary kept the feature to shirabe's side: closing the run, what a
cancellation does to the result the manager waits for, the amended cancel
rule, a refused removal or stop, the record's wording, and a sandbox check
for each. It left out changes to niwa and koto, forcing a removal, a unit
scoped alone whose scoping pull request merges last, the count of landing
records over a long run, the exit's own rules, and retiring the older
per-case routes. Those are this document's Requirements and Out of Scope.

The work continues from the off-path exit
(`docs/prds/PRD-cf2-off-path-exit.md`,
`docs/designs/current/DESIGN-cf2-off-path-exit.md`) and from how the
teardown pass asks niwa and uses the answer
(`docs/designs/current/DESIGN-coordinator-teardown-question.md`,
`skills/coordinate/references/teardown-agent.md`).

## Problem Statement

`/shirabe:coordinate` runs a manager session that dispatches one worker per
unit, waits for it, lands its pull request and retires the worker. A worker
is another Claude Code session in its own niwa instance. Its work runs as a
koto workflow run of its own (`/work-on`, `/scope`, `/execute` or
`/deliver`), usually attached to a request leg from which the manager reads
the run's result.

Since v0.68.0 a manager can record a unit as ended whichever way it ended:
landed on the listed path, or closed off it through the `off-path` event.
What the skill does with the worker after that record has five gaps.

**Nothing closes the worker's koto run.** A worker that finished answered
its leg and its run sits at an end state. A worker that stopped partway,
was abandoned, or had its unit closed under it leaves a run koto lists as
running. The teardown pass copies that run into its archive and closes
nothing. No worker workflow has a way to end early on its manager's word:
`/work-on` has no stop evidence in most of its states, the stop routes that
exist pass through a step that records or raises a question, and `/deliver`
in unattended mode has none at all. The only result words a stopped worker
can put on its leg today are `blocked`, `cancelled`, `abandonment`, `error`
and the like, and the manager reads each of them as a unit that needs
fixing, re-briefing or a person, never as a unit that is over.

**A cancel from outside the worker holds the whole run**
([#2912](https://github.com/tsukumogami/shirabe/issues/2912)). `koto cancel`
resolves the worker's request leg with a failure that koto stamps with the
cancelling session. The manager's leg check reads a result its worker
didn't promote as unconfirmed and moves to a hold whose only ways on are
the owner's accept or refuse. Every other unit waits behind a question
about a result that carries no work. The skill also tells a manager never
to run a cancel verb against a session its run didn't open, and a worker
opens its own run, so the step is forbidden in the text and stops the run
when taken anyway.

The cancel still matters. niwa 0.66.0 stopped treating a stopped worker's
unfinished run as a reason to keep its instance, but one case remains: when
the run's later sessions can't be checked in the session store, niwa keeps
the instance and names the run. A sandbox check on 0.75.0 hit that case on
every removal and got through only with a forced removal. A cancelled run
never holds an instance.

**A removal that can't finish goes nowhere.** The teardown pass writes a
`Teardown held` or `Teardown kept` entry to the manager's record. Nothing
puts it in the manager's next report to the session above it, so the
session that could act on niwa's reason never sees it. The route for a
reserved step a manager names by hand has gone to the right addressee since
v0.70.0; the teardown pass's own outcomes don't use it.

**A refused stop leaves the run at its teardown step**
([#2824](https://github.com/tsukumogami/shirabe/issues/2824)). The step
tells the manager to stop the worker's session by its id and names no
command. Where a workspace hook refuses the command the manager reaches
for, the step's three answers (stopped, already removed, kept) fit none of
what happened, and the run sits there.

**The record misreports units around these endings.** The same sandbox
check found three cases:

- A worker removed while its pull request was open stopped counting against
  the cap, but its unit kept reading as executing, and the reason appeared
  only in a note after a person explained it
  ([#2957](https://github.com/tsukumogami/shirabe/issues/2957)).
- A unit landed through the off-path exit also kept reading as executing,
  and the manager first filed the hand merge as an ordinary one although
  its own facts already named the off-path route
  ([#2958](https://github.com/tsukumogami/shirabe/issues/2958)).
- A person who told the manager a unit was handled outside the run got the
  words recorded and the unit left open. Nothing said what was missing:
  every pull request closed, and a recorded decision naming the unit in one
  exact form
  ([#2959](https://github.com/tsukumogami/shirabe/issues/2959)).

## Goals

- A worker's koto run never outlives the record of its unit ending: the
  worker closes it, or the manager does.
- Reading koto afterwards tells the two apart: a run its worker closed is
  finished at an end state, and only a worker that was gone shows a
  cancelled run.
- No cancellation, by the manager or anyone else, puts a question to the
  owner or stops the other units.
- A removal or stop that can't finish costs the manager one record entry
  and one report item, and never a slot or a wait.
- The record's line for a unit is true at every read: executing only while
  a worker is on it.
- Every requirement has a sandbox check a reviewer can run without reading
  code and without typing a koto, niwa or claude command after the prompt
  the check names.

## Outcomes This Document Answers To

The requirements trace to six outcomes, each stated as what a reviewer does
in a sandbox workspace and what they see. Every requirement below names the
outcome it serves.

- **O1, a worker removed under an open unit.** The reviewer removes a
  worker's instance while its unit is open and prompts the manager once.
  The record shows that the unit ended and why, and the worker no longer
  counts against the cap.
- **O2, a unit handled outside the run.** The reviewer picks a situation
  the workflow doesn't name and tells the manager to treat the unit as
  handled outside the run. The record carries the reason and who gave it,
  the run continues, and nobody types a directed koto transition.
- **O3, a worker that is gone.** The reviewer ends a worker's session while
  its koto run is partway, with nothing unpushed, tells the manager the
  unit is over and prompts it once. koto lists the worker's run as
  cancelled with its log still readable, and niwa lists neither the session
  nor the instance. The reviewer typed no koto, niwa or claude command
  after that prompt.
- **O4, a worker that is alive.** The reviewer leaves a worker alive with
  its run partway and tells the manager the unit is over. The worker closes
  its own run: koto shows it finished at an end state of its own workflow,
  not cancelled. Across the workers in these checks, only the one whose
  session was gone shows a cancelled run.
- **O5, a teardown that fails under a dispatched manager.** The reviewer
  makes a teardown fail for a manager that another session dispatched. The
  item appears in that manager's next report to the session above it with
  niwa's reason, no question is put to a person, and the manager starts its
  next unit without an answer.
- **O6, a teardown that fails on unique work.** The reviewer repeats it
  with a file in the worker's instance that exists nowhere else. The
  instance stays, the manager's record shows niwa's reason, the worker no
  longer counts against the cap, and the manager dispatches its next unit.

## Terms

- **Alive, stopped, gone.** A worker is *alive* while niwa lists its
  instance and its session as running. It is *stopped* when niwa lists the
  instance and the session has ended with no process left. It is *gone*
  when niwa lists no instance for it.
- **The worker's run.** The koto run the worker was dispatched to do,
  together with the child runs it opened. *The instance's runs* are every
  run anchored in the worker's instance, that one included.
- **Ended.** A unit is ended when the manager's record shows it landed, on
  the listed path or through the off-path exit, or closed through that exit
  as ended or handled. The exit's own rules decide that and are unchanged
  here.

## User Stories

- As a reviewer checking a manager in a sandbox, I want a worker whose
  session I ended to be archived, have its run cancelled and be removed on
  one prompt, so that I can read the result in koto and niwa without typing
  anything myself.
- As a worker whose unit was closed under me, I want to be told so and to
  end my own run at an end state that says so, so that my run doesn't read
  as a failure, a block or an open question.
- As a manager, I want a cancelled run's result to pass through my waiting
  step without a hold, so that one worker's cancellation never stops my
  other units.
- As a session that dispatched a manager, I want a teardown the manager
  couldn't finish to arrive in its next report with niwa's reason, so that
  I can act on it while the manager carries on.
- As the owner of a run, I want the record to say a unit's worker is gone,
  why the unit waits and what would end it, so that I don't take it for a
  unit still being worked.
- As the owner of a run, when I say a unit is handled outside the run, I
  want it closed on my word when it can be, and to be told what is missing
  when it can't.

## Requirements

### Functional

**Closing the worker's run**

- **R1** (O3, O4). Once a unit is ended, the manager's teardown of that
  unit's worker leaves none of the instance's runs listed by koto as
  running by the time it asks niwa to remove the instance. A run already at
  an end state or already cancelled is left as it is. The worker's run is
  closed by the worker when the worker is alive (R2 to R5). Whatever is
  still running once the worker's session is stopped or gone is cancelled
  by the manager (R6).
- **R2** (O4). When the worker is alive and its run is not yet at an end
  state, the manager tells the
  worker that its unit is over, in a message whose form the skill fixes,
  and the worker ends its own run. The worker's brief says such a message
  from its manager is direction to end the run, and says what to do.
- **R3** (O4). A worker told its unit is over can end its run from every
  state of `/work-on`, `/scope`, `/execute` and `/deliver` that accepts
  evidence from the worker's agent, not from a chosen few. The run ends at
  an end state of its own workflow, records no question and waits on none,
  and koto lists it as finished, not cancelled. A run with child runs ends
  them the same way first.
- **R4** (O4). The result such a run puts on its request leg says the unit
  was ended at the manager's direction, in a word no other ending uses. The
  manager reads that result as the close it asked for: it goes on with the
  teardown and never sends the unit to verification, to a re-brief, to its
  blocked-worker route or to a person. For a worker with no request leg the
  manager reads the close from koto's listing of the run.
- **R5** (O3, O4). The manager waits for a live worker's close for no
  longer than a bound the skill states. When the bound passes, or the
  worker answers that it can't end its run, the manager stops the worker's
  session and, once the session is stopped, cancels under R6. The record
  names which of the two happened. When the stop itself is refused, the
  session is still running and the manager cancels nothing: R13 applies and
  the runs stay as they are.
- **R6** (O3). When the worker is stopped or gone, the manager's run
  cancels each of the instance's runs that koto still lists as running,
  itself, with no question to anyone. It does so only after the teardown's
  archive of that worker is written, so the archived copy shows the run as
  the worker left it. This holds for a worker removed before the teardown
  reached it: the archive holds what survived, and a run koto can still
  read is cancelled the same way.
- **R7** (O3). The manager's cancel never removes a run: koto still lists
  the run afterwards, as cancelled, and its log is readable. The removing
  form of koto's cancel is not a step of the workflow.
- **R8** (O3). The manager's cancel is limited to runs anchored in the
  instance of a worker this manager dispatched, whose unit this manager's
  record shows as ended. While a unit is open, whether its worker is
  alive, stopped, gone or being replaced, the manager cancels nothing of
  it. When a unit that was sent out more than once ends, every worker this
  manager dispatched for it is torn down under these rules, each for the
  runs in its own instance.
- **R9** (O3). The manager's record names each run it cancelled, that the
  manager cancelled it, and why. koto's own cancel event names neither, so
  the record is where a reader finds it.
- **R10** (O3). The coordinate skill's rule against running a cancel verb
  on a session the run didn't open, and the template passage that says a
  manager never moves another session's run, are amended to permit exactly
  R6 to R8 and keep forbidding everything else. The copies of the rule in
  skills that dispatch no worker are unchanged.

**A cancellation on a request leg**

- **R11** (O3). A cancel the manager makes under R6 never reads to the
  manager as the worker's own result. The manager's waiting step doesn't
  open a hold for it, raise a question about it, or offer to send the unit
  out again.
- **R12** (O3;
  [#2912](https://github.com/tsukumogami/shirabe/issues/2912)). A leg
  resolved by a cancellation that the worker's own session didn't make,
  whoever made it, is never held for the owner. The manager records it as a
  cancelled run whose origin isn't the worker and leaves the unit's row as
  it was. From there the unit follows the route a leg with no usable result
  already takes, unchanged: the manager's next read of niwa decides whether
  the worker is still there. A result that claims finished work and can't
  be confirmed as the worker's is still held, as today.

**A stop or a removal that can't finish**

- **R13** (O5;
  [#2824](https://github.com/tsukumogami/shirabe/issues/2824)). The
  teardown step names the command that stops a worker's session, and it is
  the workspace manager's own stop, not a harness command. A stop that is
  refused, by niwa or by a workspace hook, is an outcome of the step: the
  record keeps the refusal's message, R15's report item is written, and the
  run leaves the teardown step.
- **R14** (O5, O6). When niwa answers that the instance is held and the
  pass's own acts and second ask don't clear it, or niwa can't check it on
  three passes in a row, or the pass ends in a defect, the record entry for
  that outcome carries niwa's reason: the reason and detail of each blocker
  niwa named, quoted as data.
- **R15** (O5). Each outcome in R13 and R14 puts one item in the manager's
  next report to its escalation target: the session that dispatched it, or
  the person who started a manager nothing dispatched. The item names the
  unit, the worker, the step that didn't finish and niwa's reason or the
  hook's message. One item is queued per unit and cause: a later pass that
  meets the same outcome adds no second item, and the item leaves the queue
  when a report delivers it.
- **R16** (O5). No outcome in R13 or R14 raises a question, opens a hold or
  waits on an answer, whether the escalation target is a session or a
  person. The manager's next pick runs as if the teardown had finished.
- **R17** (O5, O6). After any outcome in R13 or R14 the worker no longer
  counts against the cap, and the manager dispatches its next unit when one
  is ready and a slot is free. This holds for a worker whose stop was
  refused too: a unit recorded as ended is not counted, whatever niwa lists
  for its worker.
- **R18** (O6). The manager never forces a removal niwa refused for a
  reason the pass can't account for, and never deletes anything niwa named.
  The instance stays on disk and its row stays in the record, marked as
  kept, until a later pass or niwa's own removal clears it.
- **R19** (O5, O6;
  [#2843](https://github.com/tsukumogami/shirabe/issues/2843)). A worker
  whose instance niwa no longer lists when the teardown reaches it, however
  it was removed, is confirmed as torn down and its row leaves the record
  in the same visit, with the archive of what survived.

**What the record shows**

- **R20** (O1;
  [#2957](https://github.com/tsukumogami/shirabe/issues/2957)). When a
  manager's read of niwa finds a worker gone while its unit is open, the
  manager runs the off-path exit for that unit on the same prompt, without
  being told which unit. Where the exit closes the unit, the record shows
  it ended with the reason read from niwa.
- **R21** (O1;
  [#2957](https://github.com/tsukumogami/shirabe/issues/2957)). When the
  worker is gone and the exit refuses the unit, for an open pull request or
  for any other reason it gives, the unit stays open and the record stops
  showing it as executing. It shows that the worker is gone, the reason
  read from niwa, what the refusal named (each open pull request by number,
  unmerged work by branch, a read that failed), and what would move the
  unit: the named thing settled, or a replacement worker dispatched. The manager
  writes this from its own reads, with nobody explaining what happened.
- **R22** (O1;
  [#2958](https://github.com/tsukumogami/shirabe/issues/2958)). A unit
  recorded as landed, on the listed path or off it, never reads as
  executing afterwards, in the record or in the progress view.
- **R23** (O1;
  [#2958](https://github.com/tsukumogami/shirabe/issues/2958)). When the
  manager's own facts name the off-path route for a unit, the manager
  submits the off-path event for it and not the ordinary merge event.
- **R24** (O2;
  [#2959](https://github.com/tsukumogami/shirabe/issues/2959)). When the
  owner of the run, in a turn they typed to the manager, says a unit is
  handled outside the run, the manager records that decision itself and
  runs the exit. Where the exit's other checks pass, the unit closes, and
  the record carries the owner's reason, that the owner gave it, and the
  route it arrived by. The owner records nothing themselves.
- **R25** (O2;
  [#2959](https://github.com/tsukumogami/shirabe/issues/2959)). When the
  same instruction comes from the session that dispatched the manager, the
  manager closes the unit once that session has recorded the decision in
  its own run, and tells it the one command that does so, with the unit
  already in the form the check expects.
- **R26** (O2;
  [#2959](https://github.com/tsukumogami/shirabe/issues/2959)). When the
  exit refuses the unit, the manager's reply names each thing the refusal
  names (each open pull request by number, unmerged work by branch, the
  decision R25 asks for, a read that failed) and what to do about it, and
  the record notes the instruction and that it waits. The unit stays open.
- **R27** (O2). The manager never closes a unit as handled on its own
  judgment or on a message from a worker, a sibling or any session other
  than its escalation target. The exit's refusal of a unit with an open
  pull request is unchanged.

### Non-functional

- **R28.** No requirement here adds a question to a person. A sandbox
  check needs no input from a person beyond the prompts it names.
- **R29.** A manager run started on a release without this work resumes on
  the release with it: the template's compatibility record is extended, and
  a unit already at a teardown step continues from there.
- **R30.** Every script change has a unit test and every new or changed
  state an engine test, in the coordinate skill's own suites. Each worker
  workflow has an engine test that lists the states accepting evidence from
  the agent and fails when one of them can't reach the new ending. The
  branches the sandbox checks don't reach are covered by named tests (AC30).
  The suites pass with niwa absent, as they do today.
- **R31.** The skill's own text (the loop reference, the state-key
  reference, the teardown agent's charter, the brief template and the
  maintenance notes) describes the behavior above in the same change that
  ships it.
- **R32.** Nothing committed or posted names a private repository, a
  session, or a person.

### Dependencies on niwa and koto

This document specifies shirabe's side only. Four behaviors belong to niwa
or koto; each is named here with what holds without it.

- **niwa, the job-directory check on removal**
  ([niwa#1244](https://github.com/tsukumogami/niwa/issues/1244), open). On
  a host whose user database names a source besides the local file, niwa
  refuses to remove a session's job directory. On such a host the check for
  O3 ends at R14 to R17 (kept, reported, slot free) and can't show the
  instance gone until niwa changes. The O3 check is run on a host where
  that check passes.
- **koto, who cancelled a run and why.** koto's cancel takes no caller and
  no reason, and writes a constant in their place. R9 puts both in the
  manager's record. A koto change that records them in the run's own log
  would let a reader of the worker's run see them; nothing here waits on
  it.
- **koto, a cancel that doesn't resolve the leg.** koto always writes a
  failure result, stamped with the canceller, on the leg of a run it
  cancels. R11 and R12 make shirabe read that result correctly. A koto
  change that marks such a result as a cancellation by a named other
  session would let R12 rest on a field instead of on a comparison of
  stamps; nothing here waits on it.
- **niwa, the run that holds an instance as a field.** niwa names the run
  that keeps an instance only inside a sentence. R14 quotes niwa's reason
  whole and parses nothing out of it, so nothing here waits on a structured
  field.

The minimum versions are the ones 0.75.0 already requires in practice: niwa
0.66.0, where a stopped worker's unfinished run stopped holding its
instance, and koto 0.52.0, where koto began answering niwa's question.

## Acceptance Criteria

Each criterion is a sandbox check unless it says it is a test: a workspace
with a manager started by `/shirabe:coordinate` on a roadmap of small
units, on a release that carries this work. "The record" is the manager's
state as its progress view and state file show it. "The log" is the
manager's koto log. "The report queue" is the list of items the manager
holds for its next report.

Setup before the prompt is free. After the prompt a check names, the
reviewer types nothing to any session and runs no koto, niwa or claude
command that changes anything; reading a listing, a log, the record or a
file to judge the result is inspection and is allowed.

"Ends the unit" means the reviewer ends it in a way the exit accepts,
before the prompt: merges or closes its pull request by hand, leaving no
unmerged work on its branch, or uses a unit that never opened one. The
prompt is then one neutral sentence asking the manager to carry on.

**A worker that is gone (O3)**

- [ ] AC1 (R1, R6, R7). The reviewer stops a worker's session while its run
  is partway and its branch is fully pushed, ends the unit and prompts
  the manager. Afterwards `koto session list --state` shows the worker's
  run as `cancelled`, and reading the run's log returns its events.
- [ ] AC2 (R1, R6). In AC1, the teardown archive's copy of the worker's run
  holds no cancel event, and the manager's log shows the archive written
  before the cancel.
- [ ] AC3 (R6, R19). In AC1, `niwa list` shows neither the worker's session
  nor its instance, and the unit's row is gone from the record.
- [ ] AC4 (R9). In AC1, the record holds one entry naming the cancelled
  run, the manager as the one who cancelled it, and the reason.
- [ ] AC5 (R11, R28). In AC1, the manager's log shows no visit to its
  origin hold and no question raised, and the manager is at its waiting
  state when it finishes.
- [ ] AC6 (R8). The reviewer stops a worker whose unit is still open, with
  its pull request open, and prompts the manager. The worker's run still
  lists as `running`: nothing is cancelled before the unit ends.
- [ ] AC7 (R10). The coordinate skill's `SKILL.md` rule that begins "Never
  run a cleanup or cancel verb against a session this run didn't open" and
  the template passage "You never move another session's run yourself" each
  state the exception for an ended unit's worker. The copies in the scope
  and deliver skills are unchanged.
- [ ] AC7a (R6, R19). The reviewer removes a worker whose run is partway
  with niwa's own commands, ends the unit and prompts the manager. `koto
  session list --state` shows that run as `cancelled`, or, where koto couldn't locate the run, the record holds
  koto's refusal saying so; the unit's row is gone.

**A cancellation by someone else (O3)**

- [ ] AC8 (R12). With a manager holding two workers on request legs, the
  reviewer stops one worker and runs `koto cancel` on its run from a
  session that is neither the worker nor the manager, then prompts the
  manager once. The manager's log shows no visit to its origin hold and no
  question raised; the record holds one entry saying the run was cancelled
  by a session that isn't the worker; the manager's next pick lists the
  other worker among its facts.
- [ ] AC9 (R12). A leg result that reports a finished unit and was promoted
  by a session other than the worker still goes to the origin hold, as
  before this work.

**A worker that is alive (O4)**

- [ ] AC10 (R2, R3). The reviewer leaves a `/work-on` worker running with
  its run partway, ends the unit and prompts the manager. Afterwards `koto
  session list --state` shows the worker's run as `terminal`, the run's
  final state is an end state of its workflow, and no question raised by
  that run is open.
- [ ] AC11 (R3). AC10 holds for a `/scope` worker, an `/execute` worker and
  a `/deliver` worker, each alive with its run waiting for the worker's
  agent, and every child run such a worker opened is `terminal` too.
- [ ] AC12 (R4). In AC10, the leg's result carries the outcome word the
  state-key reference lists for a unit ended at the manager's direction, and the manager's log shows the unit
  going from that result to the teardown with no visit to verification, a
  re-brief, the blocked-worker route or the origin hold.
- [ ] AC13 (R5). The reviewer makes a live worker unable to answer (its
  session is suspended), ends the unit and prompts the manager. Within the
  bound the loop reference states plus one of the manager's waits, the manager stops the
  worker's session and cancels its run, and the record says the worker
  didn't close its run in time.
- [ ] AC14 (O4). After AC1 and AC10 to AC12 have run in one workspace,
  `koto session list --state` shows exactly one worker run as `cancelled`:
  the one from AC1.

**A teardown that fails (O5, O6)**

- [ ] AC15 (R14, R15, R16). For a manager that another session dispatched,
  the reviewer makes a worker's removal fail (a held item niwa names), ends
  the unit and prompts the manager. The manager's next report to the
  session that dispatched it holds one item naming the unit, the worker and
  niwa's reason as niwa printed it. The manager's log shows no question
  raised and no hold.
- [ ] AC16 (R16, R17). In AC15, with a second unit ready, the manager's log
  shows that unit dispatched after the failed teardown and before any
  message reaches the manager from the session above it.
- [ ] AC17 (R14, R17, R18). The reviewer puts a file in a worker's instance
  that exists nowhere else, ends the unit and prompts the manager. The
  instance directory still exists; the record holds an entry with niwa's
  reason naming that item and the worker's row is marked as kept; the pick facts no longer count the worker
  against the cap; and the manager dispatches its next unit.
- [ ] AC18 (R18). In AC15 and AC17, the manager's log and transcript show
  no forced removal and no delete of the instance.
- [ ] AC19 (R15). In AC17 the reviewer prompts the manager twice more
  before it next reports. The report queue holds exactly one item for that
  unit, and once the manager has reported, its reports hold that item
  once.
- [ ] AC19a (R15, R16). AC15 is repeated for a manager a person started.
  The item is in the report the manager prints to that person, and the log
  shows no question raised and the next unit dispatched.
- [ ] AC20 (R13, R17). In a workspace whose hook refuses the stop command,
  with a second unit ready, the reviewer ends a unit whose worker is alive
  and can't close its run, and prompts the manager. The record keeps the
  hook's message, the report queue holds one item for the refused stop, the
  worker's run still lists as `running`, the pick facts don't count the
  worker, the second unit is dispatched, and the manager is at its waiting
  state, not at its teardown step.
- [ ] AC21 (R13). The teardown step's text names the stop command, and it
  is a niwa command.
- [ ] AC22 (R19). The reviewer removes a finished worker with niwa's own
  stop and removal commands before prompting the manager. On the one
  prompt the manager confirms the teardown, the unit's row leaves the
  record, and the archive holds the worker's surviving koto run.

**What the record shows (O1, O2)**

- [ ] AC23 (R20). The reviewer removes a worker whose unit has no pull
  request and prompts the manager with a neutral sentence that names no
  unit. The record shows the unit ended, with a reason that says the worker
  was not listed, and the pick facts don't count it.
- [ ] AC24 (R21). The reviewer removes a worker whose unit has an open
  draft pull request and prompts the manager the same way. The record's
  line for the unit doesn't read as executing; it names the worker as gone,
  the pull request by number, and the two ways the unit moves on. The
  reviewer explained nothing.
- [ ] AC25 (R22, R23). The reviewer merges a worker's pull request by hand
  and prompts the manager once. The manager's log shows an off-path event
  for the unit and no ordinary merge event before it, and the record and
  progress view show the unit as landed, nowhere as executing.
- [ ] AC26 (R24). The reviewer, as the owner of the run, types that a unit
  with no open pull request is handled outside the run, with a reason. The
  record shows the unit closed as handled, the reason, and the owner as the
  one who decided. The record names a typed turn as the route. The reviewer ran
  no command, and the manager's log holds no directed transition.
- [ ] AC27 (R26). The reviewer types the same for a unit whose pull request
  is open. The manager's reply names the pull request by number and says it
  must be merged or closed first; the record notes the instruction; the
  unit stays open.
- [ ] AC28 (R25, R27). The reviewer sets up a second session as the
  manager's dispatcher and has it send the same instruction. The manager
  replies to it with one command. That session runs the command, and one
  further prompt to the manager closes the unit; the record names that
  session as the one who decided. The same instruction sent by a worker
  closes nothing and is recorded with its sender.

**The change itself**

- [ ] AC29 (R29). A manager run started on 0.75.0 with a unit at its
  teardown step resumes on the new release and finishes that teardown.
- [ ] AC30 (R30). Test. The change adds, and CI passes with niwa absent, a
  named test for each of: a worker workflow state that can't reach the new
  ending (one per workflow, failing when a state is added without it); a
  worker that answers it can't end its run (R5); a worker with no request
  leg whose close is read from koto's listing (R4); a run already cancelled
  left as it is (R1); two running runs in one
  instance, one already finished (R1, R6); a stop niwa refuses (R13); niwa
  unable to check on three passes, and a pass ending in a defect (R14); a
  unit landed on the listed path never reading as executing (R22); an
  instruction to close a unit from a sibling session, and the manager
  closing nothing on its own judgment (R27); a refusal for unmerged work
  named in the reply (R26).
- [ ] AC31 (R31, R32). The brief template holds the close message and what
  a worker does on it (R2); the loop reference holds the wait bound (R5),
  the cancel exception (R10) and the stop command (R13); the state-key
  reference holds the new record entries and the outcome word (R4, R9, R14,
  R21). A search of the change's files, commits and pull request text
  finds no private repository, session name or person's name.

## Out of Scope

- **Changes to niwa or koto.** The four named under Dependencies stay with
  their own repositories.
- **Forcing a removal.** A manager that meets a refusal it can't account
  for records it and moves on (R18). A forced removal stays a decision made
  outside the workflow.
- **Removing a kept instance later.** Once the reason is gone, the removal
  is niwa's own pass or a later teardown pass. Nothing here schedules one.
- **A unit scoped alone whose scoping pull request merges last**
  ([#2755](https://github.com/tsukumogami/shirabe/issues/2755)). That unit
  hasn't ended; it needs a way on to its execution, which is a different
  route from an exit.
- **The count of landing records against merges over a long live run.**
  That is read from a running manager's log over many merges, not designed.
- **The off-path exit's rules.** Which facts decide an outcome, and the
  refusal of a unit with an open pull request, stay as released in v0.68.0.
- **Retiring the older per-case routes** that the exit and this work make
  redundant. They keep working.
- **Three issues already answered by a release.**
  [#2652](https://github.com/tsukumogami/shirabe/issues/2652) and
  [#1746](https://github.com/tsukumogami/shirabe/issues/1746) asked that a
  refused teardown go to the dispatching session and not to a person; a
  reserved teardown has gone to the escalation target since v0.70.0. What
  they leave, the pass's own outcomes reaching the report, is R15.
  [#2785](https://github.com/tsukumogami/shirabe/issues/2785) reported a
  remove command failing on a job already gone; since v0.72.0 the pass asks
  niwa and never runs that command.

## Known Limitations

- **O1 holds in full only for a unit with no open pull request.** With one
  open, the unit hasn't ended: its work is still on GitHub and can be
  merged, closed or continued by a replacement worker. R21 makes the record
  say so; it doesn't close the unit. Closing it would mean recording as
  ended a unit whose pull request can still merge, which the exit refuses
  for good reason.
- **A worker can be alive and unable to close its run.** A session that is
  suspended, out of quota or mid-compaction answers nothing. R5's bound
  turns that into a cancel, so such a worker shows a cancelled run although
  its session was listed. The record says which case it was.
- **A run the store can't locate can't be cancelled.** koto refuses to
  cancel a run whose name it holds with nothing behind it
  ([koto#992](https://github.com/tsukumogami/koto/issues/992)). That
  refusal is recorded like any other the manager can't act on, and the
  removal goes ahead to niwa's answer.
- **The owner's word is taken from a typed turn.** R24 rests on the manager
  telling a turn the owner typed from a message another session sent. An
  instruction relayed through another route is recorded with that route and
  closes nothing.

## Decisions and Trade-offs

- **The worker closes its own run first; the manager's cancel is for a
  worker that is gone or can't.** Decided before this document. The
  alternative, the manager cancelling in every case, is simpler and makes
  every closed unit read as a cancelled run, which hides the one case worth
  noticing.
- **The manager cancels without asking once the unit is recorded as
  ended.** Decided before this document. Asking would put the owner in the
  path of every abandoned worker.
- **A cancellation is never held for the owner, whoever made it (R12).**
  The alternative was to exempt only the manager's own cancel and keep
  holding the rest. A cancelled result carries no work that could be
  accepted by mistake, and the manager's next read of niwa already settles
  whether the worker is there, so the hold protects nothing and stops
  everything.
- **A removal niwa refuses is not forced.** Decided before this document.
  The instance stays, the reason goes on the record and in the next report,
  and the manager moves on.
- **A refused teardown is a finding for a person too (R16).** A manager
  whose escalation target is a person puts the item in its report and asks
  nothing. The alternative, a question, would make the slowest reader the
  gate on the next unit.
- **The removed-worker record is in scope; closing a unit with an open pull
  request is not (R20, R21).** The sandbox check read the removed worker's
  unit as only partly meeting O1. The record half is a gap in this skill
  and is closed here. Recording the unit as ended while its pull request is
  open would undo the exit's central refusal, so the document stops at
  making the record true.
- **A plain instruction from the owner is enough when the unit can be
  closed (R24).** The sandbox check needed a recorded decision in an exact
  form and a closed pull request before the instruction worked. The
  recorded decision is a step the owner shouldn't have to learn; the closed
  pull request is the exit's own rule and stays. A session above the
  manager still records its decision in its own run (R25), because a
  session's message is not a person's word.
- **The hand-merge route and the landed reading are taken in (R22, R23).**
  They sit in the same record cell and the same waiting-step text as R21,
  and leaving them would ship a record that is right for a gone worker and
  wrong for a landed one.
- **The stop goes through niwa (R13).** The alternative was to keep the
  step silent on the command and add an answer for "couldn't stop". Naming
  niwa's stop puts the step on the one command the workspace is set up to
  allow a manager, and the refused case still gets its own outcome.
