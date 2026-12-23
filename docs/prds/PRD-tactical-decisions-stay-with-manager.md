---
schema: prd/v1
status: In Progress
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
absorbed:
  - docs/briefs/BRIEF-tactical-decisions-stay-with-manager.md
source_issue: 2977
---

# PRD: Tactical decisions stay with the manager

## Status

In Progress

Absorbed [BRIEF-tactical-decisions-stay-with-manager](docs/briefs/BRIEF-tactical-decisions-stay-with-manager.md); carried in Absorbed Brief.

Covers #2977 with its comments on held results and on the scope ground, #2971,
#2501, #2835, #2956, the part of #2834 about who approves a verdict pull request, and the
parts of #2665 about who a manager reports to, what its review covers, and its
merge, close and teardown posture. #2971 is fixed on its own, ahead of this work.

## Absorbed Brief

The feature exists because the owner keeps being asked questions that belong to
the manager running a lane: may this merge, should this stay open, who does this
next. The manager's own brief tells it to ask, every route it can take leads
upward, and nobody above it has a way to send the question back. The owner answers
with less evidence than the session that asked, and finished work waits.

The outcome wanted is a manager that reads its brief and knows which decisions are
its own, a director that stops being a relay, and an owner whose queue holds only
what needs a person, with a credential request getting there as fast as before. No
session gains a permission. The journeys behind it are a manager finishing a unit,
a director receiving a lane's question, one that already reached the owner, a
worker that needs a credential, a merged unit whose result can't be confirmed, a
worker asking about its own brief, and a step the gate refused. They're the User
Stories below, and the brief's boundary is the Requirements and the Out of Scope
list.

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
  and nothing asks what makes it need a person. The reverse happens too: when a
  worker labels its question as one that changes scope, its manager is refused the
  answer even if the change stays inside the manager's lane (#2977, #2501).
- **Steps that ask the owner themselves.** A worker's result that can't be tied
  to its session holds the lane until the owner answers, even when the pull
  request merged days ago. If the owner accepts it, the result can be dropped
  while the record says it landed (#2971). A milestone verdict waits for a
  reviewer that a manager with nobody above it reads as the owner (#2834).

A neighbouring gap has the same shape. When the gate refuses a worker a step, no
text says what its coordinator does next, so one ran the refused step without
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
- As a manager, I want to answer a worker's question about scope inside my lane,
  so that a one-file change or a version number doesn't climb to the owner.
- As a manager that nobody dispatched, I want to know which few things I bring to
  the person who started me, so that I decide the rest without asking.
- As the owner, I want each question I get to say what only I can supply, so that
  I can answer it without finding out whose decision it was.
- As the owner, I want a question that was taken off my queue to say so in the
  session's name, so that nothing reads as an answer I never gave.
- As a coordinator whose worker was refused a step, I want to know when I may run
  it and when it goes up, so that I never work around a refusal by accident.

## Requirements

### Terms

A **tactical decision** is one of six: whether a pull request or issue in a lane
is reviewed, merged, closed or left open, the order of the lane's work, and who
does a piece of it, running a check included. It belongs to the lane's manager.

A **lane** is the units in one manager's record, with the repositories, branches
and files those units name.

A **step** is the act itself, such as the merge. Deciding doesn't need authority.
Taking the step does, and this document doesn't change who has it.

A manager's **reviewer** is the director that dispatched it. When no session
dispatched it, the reviewer is the person who started it, and every rule below that
sends something to "the manager's director" sends it to that person.

A **person's matter** is one of the six kinds below and nothing else. The first
column is what a question or request declares.

| Kind | What it must state | What is checked |
|---|---|---|
| Credential or access | what is needed and for what | nothing more; it goes through as today |
| Denied step | the step and its link | the live authority reading shows that neither the asking session nor any coordinator that dispatched it, at any level, may take the step; or the request declares and quotes a refusal of this step that only a person can lift, and that quote counts even when the reading permits the step |
| Owner's earlier answer | the answer it would reverse, by its identity | that answer exists, is the owner's and is in effect |
| Outward-facing action | what becomes public, can't be taken back or spends money, other than the merge or close itself | that the statement is there |
| Scope outside the lane | what outside the lane would change | that the statement is there |
| Review of a manager's own work, or of a result that can't be tied to its worker | the pull request or the unit | for the manager's own work, no session dispatched the manager; for a result, no session dispatched the manager, or the director or the live session above it that the manager raised to has passed it up, or koto shows no live session above the manager |

The last kind covers two controls that stay as they are: nobody approves work
they wrote, and only a verified person accepts a result that can't be tied to its
worker. They aren't tactical decisions, so they can't be returned as such.

Only a person can lift three kinds of refusal: a GitHub rule that asks for a person's
review or approval; a merge, close, release or teardown that the workspace's gate table
marks refused, or any of them while that table can't be read, whoever dispatched the
session; and a refusal by the gate or the harness of a session that no session
dispatched. Any other refusal goes to the session's dispatcher.

A reserved ground recorded on a question counts as a person's matter when it's
true of the question. `contradicts-answer` is an owner's earlier answer,
`outward-facing` is an outward-facing action, and `reserved-step` is a denied step,
each checked as the table says. `reserved-step` isn't true of a merge or close that
the manager's grant covers, unless a refusal only a person can lift stands against
it. A merge or close the grant doesn't cover is handed up as a step with
the decision made. It is a denied step only when the table's check says so.

A step counts as one a session may take only when the gate table doesn't refuse it, its
live grant names it, and no line of its brief, and no word of its parent, recorded in
that session's run takes it away. The table comes first: a step it refuses, or any step
while it can't be read, is one no session may take, whatever a grant says. When the
run's records can't be read, the reading is unavailable. A session no session dispatched
has no grant, so its step is read as `posture-read.sh` reads it today, from the
workspace's settings and the lines in its run that narrow it. The table comes first for
such a session too: a step it refuses isn't one the session may take, even when the
settings permit it, and when it can't be read the need goes to the person, as it does
today. This holds wherever this document speaks of the live authority reading.

A failing check is never a person's matter.

These kinds limit only questions about tactical decisions. For any other question
the present grounds stand, including outward-facing, costly and irreversible
actions.

### Who decides

- **R1.** The coordinate skill's Manager list says the manager makes every
  tactical decision in its lane and reports it afterwards.
- **R2.** The same list says that of the decisions about its lane, a manager
  brings its director only one that affects work outside it, and says what it
  affects. This limits decisions only. A step it can't take, a result it can't
  confirm, approval of its own verdict and a scope question it is
  refused, other than one the question procedure keeps open, aren't
  its decisions to make, and still go up.
- **R3.** The Director list makes a director accountable for returning a
  tactical decision to the manager whose lane it belongs to, neither answering
  it nor passing it up.
- **R4.** The question procedure says, before it lists any ground for passing a
  question up, that tactical decisions belong to the lane's manager, names the
  person's matters, and says a failing check is fixed and never asked about. It
  says the scope ground (`changes-scope`) is only for an answer that would
  change something outside the manager's lane, not for any change to a brief. It
  has a worker name the unit its question is about. It keeps the present rule
  for a choice that is cheap to undo: in an unattended run the worker decides it
  and records it as provisional, and raises nothing.
- **R5.** Every other text that states who decides one of the six agrees with R1
  to R4: the loop reference, the state-key reference, the question command
  guide, the workflow's own directives, and the guidance shown to a run resumed
  on an older template.

### What a brief says

- **R6.** A coordinator's brief says which decisions are the manager's, whether
  or not a grant is named, and doesn't make a manager wait for clearance of its
  own lane's pull requests. A manager without the authority for a step is told
  to hand up the step, with its decision made.
- **R7.** A coordinator's brief presents any authority it names as what was true at
  dispatch, names the command that reads it live, and says that the live reading
  replaces the grant the brief names and nothing else. A line of the brief that narrows
  the grant, or the word of the manager's parent, still decides.
- **R8.** A worker's brief keeps its present authority line: a worker merges
  only what its coordinator cleared.

### Returning a question

- **R9.** A director deciding on a question can return it to the lane it came
  from as that lane's own decision. The return names which of the six decisions
  the question asks for, and is refused without that. It needs no record that
  the director is undecided and chooses no option. Which decision it is, is the
  returning session's judgment, made under its own name, and it can differ from
  what the question declared. The command refuses a return that names none of
  the six. A session doesn't return a question about anything else, which keeps
  its present route.
- **R10.** A return works on a question waiting on the returning session, one passed
  further up, and one waiting on the owner. Any session above the lane's manager on the
  raiser's dispatcher chain, at any level, can make it. When koto recorded such a
  session by its anchor, a new run under that anchor can make it too, under the anchor's
  name. When koto recorded it by its run, only that run can. Any other session that took
  over from a director can't, with a takeover on koto's record or without one. Its
  return is refused, writes nothing and says to ask the manager to withdraw its own
  question. The manager may do that on its own judgment, whichever address the message
  came from. It then decides the matter and records its decision. From any other session
  it is refused and writes nothing, and so is a return of a question already closed. A
  raiser takes its own question back by withdrawing it, as today.
- **R11.** After a return the question is in no queue above the lane, the
  owner's included. The record shows that it was returned, which session
  returned it, that the lane decides it, and that the owner gave no answer. It
  shows no chosen option and never counts as an earlier answer of the owner's.
  The command writes the statement that a session returned it. Anything the
  session adds is stored after that statement and marked as the session's words.
- **R12.** Closing or moving a question the owner was asked never reads as the owner's
  answer, whichever command did it: return, withdrawal, moot or carry. Each names the
  session that acted and leaves the owner's answer empty. Who may close or move a
  question stays as it is today. The raiser, or a session continuing it, withdraws it.
  The raiser, or a session on its dispatcher chain, closes it as moot. The session it
  waits on may settle it with `settle --moot` on the person's ruling, which is recorded
  as that session's answer and not as a moot close. The raiser, a session on its chain,
  or a run that took its anchor over carries it. The session at the root of the
  question's tree may settle it on the owner's stated intent, quoting the owner. If the
  owner's own verified answer arrives afterwards, the owner's answer stands, and the
  raiser and the lane's manager are told of it. A step already taken by then isn't
  undone by any command. The manager reports it to its director.
- **R13.** The raiser is told of the return in a form it acts on: from its
  dispatcher's address, or as the outcome of its own question in its own run. A
  returning session that isn't the raiser's dispatcher sends the notice to the
  next session down the chain, which passes it on. No session sends it under
  another's name. A return whose notice hasn't been sent shows as owed until it
  is. If the raiser has ended, the session continuing it is told. If nothing
  continues it, the lane's manager is.
- **R14.** When the question was raised by a worker, the return names the lane's
  manager as the one who decides, and the manager is told as well. The manager
  records its decision and sends it to the worker, which waits for it as it does
  for any answer. A manager can't return its own worker's question: that
  decision is the manager's. It settles it. When a reserved ground stops the
  settle, R39 says what happens.
- **R15.** A question whose stated person's matter passes the check in the table can't
  be returned. The refusal names the matter and says to pass the question up. A
  credential or access is the exception: stating one on a question about a tactical
  decision doesn't block the return, since it's requested on its own. That holds only
  for such a question. One that is itself a credential or access request is never
  returned. A question that states a denied step, an earlier answer, an outward-facing
  action or scope outside the lane can be returned when that check fails. One that asks
  for review of a manager's own work, or of a result that can't be tied to its worker,
  is never returned, since the manager can't act on it: the director handles it. When a
  denied step's authority reading is unavailable, the return is refused until it can be
  read. The return is also refused when an earlier-answer or outward-facing ground is
  recorded with nothing stated for it, and when an entry can't be read or carries a
  reserved ground that can't be tied to the raiser or a session above it.

### Before a question reaches the owner

- **R16.** A question put to a person, whether raised or passed up, declares
  which of the six tactical decisions it asks for, or that it asks for none.
  Without the declaration it is refused, with the missing part named. A
  credential or access request needs no declaration. The person's prompt and
  listing show the matter a question declares and what it states.
- **R17.** A question put to a person that declares a tactical decision is refused
  unless it also states a person's matter that passes the check in the table.
  Needing a credential or access isn't a reason to ask for a decision: it's
  requested on its own. The refusal names the lane's manager as the one who
  decides and says to decide it, or to hand up the step. The same rule holds where
  a run checks what it is about to surface to a person. One pass-up is accepted
  without a person's matter: the record shows that no session dispatched the
  lane's manager, and the question is a worker's, is one `settle` refuses, and
  states that a reserved ground other than the scope ground isn't true and that
  the raiser can't raise the question again. It is never accepted for a question
  whose only reserved ground is the scope ground, which is a tactical question and
  stays open instead (R31, R39). The person's prompt and listing show the reason.
  The question says that the recorded ground looks wrong and that the worker that
  raised it can't raise it again, so the person sees they're clearing a stuck
  record and not being asked for a tactical decision. A manager that has a
  director never reaches a person this way. A question to a manager or a director
  isn't refused by this rule.
- **R18.** The check reads what the question declares, never its prose. When a
  question to a person states a denied step with no such refusal quoted, and the
  authority reading is unavailable, the question is refused, and the refusal
  says to send it to the session's dispatcher. When there is no dispatcher, it
  is accepted for the person. Both say the reading failed. A failed reading
  touches no other question. No command redirects a question by itself. A failed
  reading is never read as permission.
- **R19.** A run refuses to surface to a person a merge request for a pull
  request whose latest check result, as the run read it from GitHub, is anything
  but passing: failing, still running, or unread. It names the check. Raising or
  passing up a question reads no checks. A merge question raised straight to a
  person says whether the session that raised it has read the checks at the pull
  request's head, and is refused when it doesn't say. On a pass-up a missing
  statement isn't refused: it's shown as "checks not read". One raised on a head
  whose checks nobody read shows that to its reader. What counts as passing is
  what the run's own merge check, `board-verdict.sh`, reads as verified today. A
  job GitHub never started, over billing or a missing runner, still goes to a
  person as today: as an access request, not as a merge.
- **R20.** The owner's prompt leaves out an already open request whose recorded
  need names a merge or close step, when the live authority reading shows that
  the asking session or one that dispatched it, at any level, may take that
  step. It is left out only when it records none of these: a quoted refusal only
  a person can lift, the reason R17 accepts from a manager nobody dispatched, an
  owner's answer it would reverse, an outward-facing action, a change outside
  the lane, or a review of the manager's own work or of a result that can't be
  tied to its worker. The session is told to withdraw such a request if it
  raised it, or to return it if it may. When it may do neither, or in any other
  case, a failed reading included, the request is shown. An omitted request
  stays in every listing. Any other open question that has no declaration is
  shown as today.
- **R21.** A credential request, an access request and a step the gate table
  denies to everyone each reach the owner in no more commands than today.

### A result that can't be tied to its worker

- **R22.** When GitHub shows the unit's pull request merged, the manager closes the unit
  on that fact with no question to anyone. The pull request must match the unit in one
  of two ways: the unit's record named it before the result arrived, or its head is, in
  the unit's own repository and not a fork, the branch recorded for the unit at
  dispatch. A unit with several pull requests needs every one merged. The result stays
  marked unconfirmed and isn't cited as evidence. This holds whenever the merge is seen,
  also after the result went to the director or a person, and also when one of them has
  refused it and the refusal hasn't been acted on. The refusal stays on the record
  beside the merge. A refusal already acted on isn't undone: the unit is out on a new
  attempt, and only a merge after that dispatch counts. A question still open about it
  is then withdrawn, naming the merge.
- **R23.** When GitHub can't be read, the unit stays held. The read is made
  again each time the run looks for new reports, and each report the manager
  sends names the unit and how long it has been held. An unreadable answer is
  neither a merge nor a reason to ask the owner.
- **R24.** A unit held for this reason doesn't stop the run from landing its
  other units.
- **R25.** In every other case where GitHub can be read, including no pull request and
  one closed without merging, the first reader of the held result is the manager's
  director. The director refuses the result or passes it up with its own reading, and
  can't accept it. A refusal releases the unit for a new attempt. A session that took
  the director over may refuse too, when koto's own takeover record shows it, and gets
  nothing beyond that. A message, or a session's claim that it took over, counts for
  nothing. Without that record its refusal is refused, and a verified person releases
  the unit, through a pass-up by the session the question waits on. When that session is
  gone, the manager withdraws the question and raises it to a live session above it,
  which can only pass it up. A session above counts as gone only when it, the newest run
  that superseded it and the run that carried it have all ended. One that can't be read
  isn't taken for gone. Only when koto shows no live session above does the manager
  raise it to the person itself. That lets the manager ask and nothing more. A manager
  that no session dispatched asks the person who started it. Only a verified person
  accepts, as today.
- **R26.** An accepted result is then processed for its own unit, whatever other workers
  reported in the meantime. This holds for a result that came on a request and for one
  that came by message. What is processed is the text that was held when the person was
  asked.

### A question about scope inside the lane

- **R27.** A manager can settle, as the addressee and in its own name, a
  question with the scope ground raised by a worker it dispatched, when the
  change stays inside its own lane. A change to the brief it wrote, and a
  deviation from the wording of a plan step inside the files that step names,
  are both inside when nothing outside the lane changes with them.
- **R28.** The settle is accepted only when all of these hold: the settling
  session dispatched the raiser, the scope ground is the only ground recorded,
  nobody on the question's chain recorded that the change reaches outside the
  lane, the question names a unit in the manager's own record, and the manager
  states what the change touches. A manager has two names in the record, its run
  and its session's own anchor, and may have dispatched the worker under either.
  Both count when koto's record joins them.
- **R29.** A change that reaches outside the lane is still refused to the
  manager. It goes to the manager's reviewer first, and to the owner only as the
  person's matter for scope outside the lane. The refusal says so. A question
  that names no unit is refused too, and the refusal says that is why. Every
  refusal of a scope question names both routes in R39 for a question inside the
  lane.
- **R30.** Settling this way needs no false record of doubt and no withdrawal.
  The record keeps the worker's ground beside the manager's statement, and names
  the manager as the one who decided. It works on questions that were open
  before the change.
- **R31.** A manager that took the lane over counts as the one that dispatched the
  raiser only when koto's record shows the takeover. The manager's own statement, or a
  link it wrote itself, isn't enough. Without that record the settle is refused. When
  the question is wholly inside the manager's lane and its only reserved ground is the
  scope ground, a dispatched manager reports it to its director by message, and one no
  session dispatched sends it to nobody. Any other goes as R29 says, or is passed up for
  its true ground. When a dispatched manager reports it and the question is wholly
  inside that manager's lane, the director has the manager record its decision, then
  closes the question as in the second route of R39, citing that entry, which koto
  allows when the director is on the raiser's dispatcher chain. When the director isn't
  on it, a coordinator that koto's record shows on that chain closes the question
  instead. It cites the manager's recorded decision and decides nothing itself. If no
  such coordinator is live, the question stays open and the director reports it. This is
  a known limit. These closes wait for the fix of #2835 too. Before it the question
  stays open, and nobody sends it to a person for that reason. The raiser can still
  withdraw it. If the raiser has ended too, the question stays listed until a command
  records the handover (tsukumogami/niwa#1666), and the manager's recorded decision
  stands meanwhile. A question with any other reserved ground that is true is passed up,
  not closed. A question that reaches outside the lane stays open, and the director
  decides it or takes it up. One inside the lane whose only reserved ground is the scope
  ground never reaches the owner because a command can't close it. It stays open, the
  manager's recorded decision stands, and the manager sends that decision to the worker
  if it's still running, so the open question holds up no decision. No command records a
  handover where no takeover happened (tsukumogami/niwa#1666), so that case stays
  refused until one does.
- **R32.** After a recorded takeover, a ground recorded below the manager that was
  replaced still counts. The new manager may settle a question that carries the scope
  ground when R28 is met, and none that carries another reserved ground. An entry with a
  reserved ground that can't be tied to the settling session is refused and named, never
  skipped. The fix of #2982 brought this to `main` for the plain settle, in #2990. The
  change for R27 keeps it for the scoped one.

### A step the gate refused a worker

- **R33.** A coordinator that receives a refused step runs it only when its own
  authority, read at that moment, names that step for that repository. Its next
  report then quotes the worker's refusal. If its own attempt is refused too,
  the step goes up as R34 says. A step handed up by a manager that lacks the
  authority for it travels in its report, with the decision stated, and not as a
  question, so there is nothing to return. It is treated the same way: the
  receiver takes it at the head the manager decided on, without deciding again.
  If the head has moved or a check isn't passing, the receiver sends it back to
  the manager. A step that reaches a person this way goes as a denied step.
- **R34.** Otherwise, an unavailable reading included, the step goes up with the
  refusal quoted: to the coordinator's dispatcher, or to the person who started
  it when there is none. Nobody retries it another way or hands it to another
  session at the same level. This is written once in the brief template's
  reference and once in the loop reference. A worker's brief carries the
  worker's half: report the refusal quoted, don't retry it, don't ask another
  session.

### A manager's standing

- **R35.** Nobody approves a verdict pull request they wrote. When a director
  dispatched the manager, the director is the approver, not the owner. Otherwise
  it is the person who started the manager. Once it is approved, a manager that
  holds the merge grant merges it at the approved head without asking again. A
  head that moved since needs a new approval.
- **R36.** The loop reference says that a manager no session dispatched reports to the
  person who started it, that a manager's review of a worker's pull request checks fit
  with the roadmap item and the lane's other work, and that a manager tears down each
  finished worker. A run whose authority can be read never asks whether it may merge or
  close. One whose authority can't be read asks as it does today.

### Constraints

- **R37.** No change adds to what a session may do to a repository, a pull request, an
  issue or a release, and none lets a step through that a gate refuses today. Two of
  them let a session answer something it can't answer today. The scope settle in R27
  lets a manager answer a question about its own lane. The refusal in R25 lets a
  director, or a session koto's record shows took it over, refuse a held result, which
  only sends the unit back to work. Neither grants a step. Each change in the design
  says why this holds.
- **R38.** The first change to ship is wording: R1 to R4, R6 to R8, and the approver in
  R35, stated in the loop reference. The template's own verdict step changes later. It
  changes no workflow template and can be merged and released with nothing after it.
  Until R9 exists it tells a director to return a question by message: it tells the
  manager, through the manager's own director when that is another session, that the
  decision is the lane's and which of the six it is. When a worker raised the question,
  the manager tells the worker to withdraw it, records its decision and sends the worker
  that decision. The session that raised the question withdraws it with the present
  command, `shirabe question withdraw <identity> --in <its own session> --reason`,
  giving one fixed reason that says a session returned it as the lane's own decision and
  the owner gave no answer, and the manager decides. That works at every level, the
  owner's queue included. Once R9 exists, it stays the way back for a session that took
  over from a director. For returns, the wording limits it to the six decisions, forbids
  it for a person's matter, and says it wins over any text R5 covers that hasn't changed
  yet. It adds no instruction to run `withdraw --moot`, which can stop a run until R42
  is met. The wording also says that `reserved-step` isn't true of a merge or close the
  manager's grant covers, unless a refusal only a person can lift stands against it, and
  points to #2979.
- **R39.** The question procedure gives two routes for a worker's question that
  `settle` refuses today because of the scope ground. The first ships with R38's
  wording. The first also serves a
  question about one of the six decisions that carries any other reserved ground
  that isn't true of it. The second is for the scope ground only. Both are only
  for a question wholly inside the manager's own lane. When it reaches outside,
  or the manager is unsure, it goes to the manager's director and stays open.
  1. **The raiser corrects the ground.** It withdraws the question, saying the
     ground was wrong. It records a new undecided attempt with no reserved
     ground, marked costly to undo when that is true. It raises the question
     again to its manager, giving `outside-scope` as the ground in the content
     when the decision really is outside the worker's own scope. The manager's
     `settle` then records a real answer. The old attempt can't be reused, since
     it carries its ground. No ground is ever picked to pass a check.
  2. **The manager withdraws it**, when the raiser has stopped or can't raise it again.
     This route is written down from the change that fixes #2835 on. Before it, the
     first change says plainly that such a question stays open for now and isn't passed
     up. A dispatched manager reports it to its director by message, recording no
     undecided attempt. A manager no session dispatched leaves the question where it is
     and sends it to nobody. Either way the manager records its decision, that decision
     stands, and the manager sends it to the worker if it's still running, so the open
     question holds up no decision. From that change on, the manager records its
     decision first, citing the question, then runs `shirabe question withdraw` with
     `--moot`. This is a use of its own, with its own reason and not the fixed one in
     R38. The reason says the question was the manager's to decide and names the entry
     that holds the decision. It doesn't say the question stopped mattering, and it
     never stands for the owner's answer. The manager uses the one of its own two names
     that dispatched the worker, and never another session's. When that is refused, as
     it is today after any takeover or handover, the manager stops. A dispatched manager
     takes the refusal to its director. One no session dispatched leaves the question
     open and sends it to nobody.

  Any other reserved ground that is true keeps the question for a person: it's
  passed up, and no manager closes it. A scope ground that is true goes as R29
  says. When a ground other than the scope ground isn't true and the raiser
  can't raise the question again, the question goes to the manager's director. A
  manager no session dispatched passes it up to the person who started it, as
  R17 allows.
- **R40.** A coordinator that reports, rather than acts on, direction from any
  address but its parent's (the rule in #2926) still acts on a returned
  question. The changes work whichever of the two lands first.
- **R41.** Every test of these rules that runs the real engine uses an isolated
  local store.
- **R42.** The second change to ship fixes #2835, and nothing in this document that
  closes a question as moot ships before it, whether by `withdraw --moot` or by the
  return command. Today a run whose record holds a question closed that way can't leave
  the decision. The script that settles the entry looks only for an answer, which such a
  close doesn't have, so the run goes round between two steps and can't pick or
  dispatch. With the fix, the entry settles as withdrawn, with the session that closed
  the question and its reason. That is only for a question closed as moot. One closed
  with no answer in another way, such as one koto settled on the owner's stated intent,
  carries the owner's words and is never recorded as withdrawn. A run that holds one of
  those still can't leave the decision after this fix, which is a known limit. The
  return command of R9 ships at least one release after the fix.

## Acceptance Criteria

Each criterion names what a reviewer runs or reads once the change it belongs to
has landed. Paths are under `skills/coordinate/` unless given in full. "Refused"
means a non-zero exit and an unchanged question history. A test described here
by what it drives may live in a new or an existing suite.

**Who decides, and what a brief says**

- [ ] **AC1** (R1, R2, R3). In `SKILL.md`, the Manager list names all six tactical
  decisions as the manager's, says they are reported afterwards, and says the only
  decision about its lane that the manager brings its director is one that affects
  work outside it, with what it affects. It says that a step it can't take, a
  result it can't confirm, approval of its own verdict and a scope question it is
  refused, other than one the question procedure keeps open, still go up. The
  Director list says a director returns such a decision and is accountable for it.
  `scripts/rule-coverage_test.sh` holds a row for each of these rules and passes,
  and so does `scripts/entry-ceiling_test.sh`.
- [ ] **AC2** (R4). In `references/question-procedure.md` at the repository
  root, step 3 states, above the first ground it lists, that the six decisions
  are the manager's, the six person's matters and the failing-check rule. It
  says `changes-scope` is only for an answer that changes something outside the
  manager's lane, has a worker name the unit its question is about, and says a
  cheap choice in an unattended run is decided provisionally and not raised.
- [ ] **AC3** (R5). A suite holds a list of phrases that send one of the six
  decisions above the manager, taken from the text on `main` before the change:
  at least "Review comes before every merge", "A merge you may not take goes up
  with your own reading", "such as a merge your posture denies you" and
  "dispatch nothing new until the human has worked through the merge-order
  table". A second list holds, for each file, a phrase that names the manager as
  the one who decides. The suite passes when every phrase in the second list is
  present and none in the first is left in `references/loop.md`,
  `references/state-keys.md`, `koto-templates/coordinate.md`,
  `scripts/coordinate-open.wording.tsv` or `docs/guides/question-commands.md` at
  the repository root.
- [ ] **AC4** (R6, R7). `scripts/render-brief_test.sh` renders a coordinator brief with
  the merge grant, one with another grant and one with none. Each names the six
  decisions as the manager's, says any grant it names was read at dispatch, names `niwa
  authority check`, and says that its answer replaces that grant and nothing else, and
  that a line that narrows the grant, or the coordinator's word, still decides. None
  contains "merge only after the coordinator's own message clears that pull request".
  The two without the merge grant say to hand the step up with the decision made.
- [ ] **AC5** (R8). The same suite renders a worker brief with and without a
  grant, and its authority line is the same text as before the change.

**Returning a question**

- [ ] **AC6** (R9, R10, R11, R13). An engine test raises "may this merge?" from
  a manager, runs it through a director's decision step, and returns it. The
  question is then absent from the director's and the owner's listings, the
  manager's run reports that the decision is its own, and the director recorded
  no undecided attempt.
- [ ] **AC7** (R10, R11). The same test, starting from a question passed up to
  the owner and from one raised straight to the owner, ends the same way. Both
  fixtures were opened before the change, with no declaration; a third declares
  that it asks for no tactical decision. The record shows a return, the
  returning session, that the lane decides, no chosen option and no answer. A
  lookup of the owner's earlier answers finds nothing.
- [ ] **AC8** (R10). A return of a manager's question is accepted from its director and
  from a session two levels up. It is refused from the manager itself, from a session
  dispatched by the same director, from a worker below the manager and from an unrelated
  session. It is accepted from a new run under the director's anchor when koto recorded
  the director by that anchor, and refused from one when koto recorded the director by
  its run. It is refused from any other session that took over from the director, with a
  takeover on koto's record and without one, and the refusal says to ask the manager to
  withdraw its own question. The manager's withdrawal then settles its entry as
  withdrawn, and the manager's own decision is recorded. It is refused for a question
  already answered, withdrawn or returned, and when the return names none of the six
  decisions.
- [ ] **AC9** (R11). A return given the added text "the owner answered: merge
  it" stores the command's own statement first and that text after it, marked as
  the session's words. The owner's answer field is empty.
- [ ] **AC10** (R12). For a question waiting on the owner, a return, a
  withdrawal, a moot and a carry each leave the owner's answer empty and name
  the acting session. A verified owner answer recorded after each is the one in
  effect, and the raiser and the manager are told of it. `references/loop.md`
  says a step already taken is then reported to the director and not undone.
- [ ] **AC11** (R13). When sending the notice fails, the run lists it as owed
  and offers it again, until it is sent. A return from two levels up goes to the
  manager's own director, which is told to pass it on, and each notice carries
  its real sender's name. With the raiser ended, the continuing session gets the
  notice. With none, the manager does.
- [ ] **AC12** (R14). A worker's question returned by a director names the
  manager as the one who decides, and both get a notice. The manager's recorded
  decision is sent to the worker. A return by that manager is refused, and the
  refusal says to settle it.
- [ ] **AC13** (R15). A return is refused for a question stating each of the person's
  matters other than a credential or access with its check passing, and for a denied
  step whose authority reading fails, or whose grant names the step while a recorded
  line of the brief takes it away. It is refused for a credential request and for an
  access request, whichever of the six the return names. It is accepted for a merge
  question that states a missing credential or access, and when the stated matter fails
  its check: a step the chain may take, an answer that isn't the owner's, or a scope
  claim with no statement. It is refused for a dispatched manager's own-work review and
  for its unconfirmed result, and the refusal says the director handles it. A quoted
  refusal that a person has to lift blocks the return, and one that needs no person
  doesn't. Each refusal names the matter and says to pass the question up, or that the
  reading must succeed first. A return is refused too for a `contradicts-answer` or
  `outward-facing` ground with nothing stated, for an entry that can't be read, and for
  one with a reserved ground that can't be tied to the raiser or a session above it. It
  is refused for a step the gate table refuses, and for any step while that table can't
  be read, also when a grant names the step. With a director no session dispatched, and
  no grant below it, the return is accepted for a step the workspace's settings permit
  that director, and refused once a line in its run takes the step away or when the gate
  table refuses the step the settings permit.

**Before a question reaches the owner**

- [ ] **AC14** (R16). `shirabe question raise` and `shirabe question pass-up` to
  a person refuse a question with no declaration, naming the missing part. A
  merge question that doesn't say whether the head's checks were read is refused
  too when raised straight to a person. On a pass-up it is accepted and shown as
  "checks not read", and one that says they weren't read shows it in the
  listing. The owner's prompt and listing show the matter a question declares
  and what it states. The commands accept a question that declares no tactical
  decision and has a present ground, linked pull request or not. A credential
  request and an access request that link a pull request and declare nothing are
  accepted.
- [ ] **AC15** (R17). Both commands refuse a question declaring each of the six
  decisions with no person's matter. The refusal names the manager and says to decide it
  or hand up the step. Both accept a merge question that names a verified owner answer
  it would reverse, one that states what would change outside the lane, one that states
  an outward-facing action other than the merge or close itself, one for a step the
  authority reading denies the whole chain, one for a step the gate table refuses or for
  any step while that table can't be read, whatever a grant says, one that quotes a
  refusal only a person can lift, one that asks for review of an undispatched manager's
  own pull request, and a pass-up of an unconfirmed result by the director or by the
  live session above it that the manager raised to. They refuse one naming an answer
  that doesn't exist, isn't the owner's or is no longer in effect, one that claims scope
  outside the lane without saying what changes, one for a step the chain may take with
  no refusal quoted or with one that needs no person, one that gives a missing
  credential or access as its reason, and a dispatched manager's own-work review. A
  question whose prose names a credential but whose declaration is a merge with no
  matter is refused. A merge question raised to a manager or a director is accepted.
  With no session recorded as the manager's dispatcher, the reason R17 names is accepted
  without a person's matter and shown in the listing. The prompt says that the recorded
  ground looks wrong, that the worker can't raise the question again, and that no
  tactical decision is asked for. It is refused from a dispatched manager, for a
  question the manager raised itself, for one with no reserved ground, for one `settle`
  would accept, and for one whose only reserved ground is the scope ground, also when no
  takeover is recorded.
- [ ] **AC16** (R17, R18). The run's check on what it surfaces refuses a merge or close
  request whose authority reading shows that the session, or a coordinator one or two
  levels above, may take the step. It accepts one whose reading shows none may, one the
  gate table refuses, and one that quotes GitHub's refusal for want of a human review.
  For a session no session dispatched, it refuses one for a step the workspace's
  settings permit, and accepts it once a line in that session's run takes the step away,
  or when the gate table refuses the step the settings permit. With the reading failing
  for a denied step, it refuses and names the dispatcher, or accepts for the person when
  there is none, and says the reading failed. `raise` and `pass-up` do the same, and
  accept a credential request and a question that declares no tactical decision while
  the reading fails.
- [ ] **AC17** (R19). The same check refuses a merge request when the stubbed
  GitHub result for the pull request has a failing check, when it has one still
  running, and when it can't be read. Each refusal names the check, or says it
  couldn't be read. It never refuses for this reason when
  `scripts/board-verdict.sh` prints `verified` for the same head. When that
  prints `not-run`, the request about the job still reaches the person.
- [ ] **AC18** (R20). With an open merge request, and again with an open close request,
  for a step a session on the chain may take, the owner's prompt doesn't contain it, the
  session is told to return it, and the listing still shows it. The fixture's request
  carries the step in its recorded need. The same request is shown when the reading
  fails, when the gate table refuses the step or can't be read, also for a session no
  session dispatched whose settings permit it, when no session on the chain may take the
  step, when it records GitHub's refusal for want of a human review, when it gives a
  reason R17 accepts from a manager nobody dispatched, when it names an owner's answer
  it would reverse, when it states a change outside the lane, and when it asks for
  review of an undispatched manager's own work. A request the session raised itself is
  named as one to withdraw. An open question on another subject with no declaration is
  in the prompt.
- [ ] **AC19** (R21). A credential request, an access request and a step the
  gate table denies each reach the owner's listing in no more commands than on
  `main` before the change.

**Unconfirmed results**

- [ ] **AC20** (R22). An engine test holds a result it can't confirm, with GitHub
  stubbed to show the pull request merged. The unit closes and no question is raised,
  once with the link already in the unit's record and once with only the dispatched
  branch matching. The record marks the result unconfirmed, and the unit's evidence
  names the merge and not the result. The unit doesn't close when only the unconfirmed
  result names the pull request, when the head is a fork's, and when one of two pull
  requests is still open. When the merge is seen after the director passed the result
  up, and again after a person had it, the unit closes and the open question is
  withdrawn with the merge named. When it's seen after a person refused the result and
  before the refusal is acted on, the unit closes on the merge and the record keeps the
  refusal. Once the refusal was acted on, only a merge after the new dispatch closes the
  unit. When the record didn't name the pull request, the unit doesn't close on a head
  from another branch than the one dispatched.
- [ ] **AC21** (R23). With GitHub stubbed to fail, the unit stays held and no
  question is raised. The next time the run looks for reports it reads again,
  and its report names the unit and how long it has been held.
- [ ] **AC22** (R24). With one unit held, a second unit's ready pull request
  lands in the same run.
- [ ] **AC23** (R25). With the pull request open, with none, and with one closed without
  merging, a dispatched manager sends the held result to its director and raises nothing
  to the owner. An accept by the manager and one by the director are refused. The
  director's refusal releases the unit for a new attempt, and so does one by a session
  koto's record shows took the director over. That session's accept is refused. A
  refusal by a session that replaced the director with no such record, and by one that
  only claims it, is refused and the unit stays held. A verified person's refusal then
  releases it. When the session the question waited on is gone, the manager raises it to
  a live session above it, and that session's pass-up reaches the owner. With none live
  on koto's record the manager raises it to the person, and with one live that raise is
  refused. It's refused too when the director was superseded, its successor is live and
  nobody is above them, and when a session above can't be read. A refusal given under
  the wrong one of a session's two names writes nothing and names the right one. The
  director's pass-up reaches the owner with its reading attached. A manager nobody
  dispatched raises it to the person who started it, and a verified person's accept is
  taken as today.
- [ ] **AC24** (R26). After an accept, the result is classified for its own unit in
  three cases: the log already holds another worker's progress message, it holds another
  worker's report, and the accepted result itself came by message. In each case what is
  classified is the text that was held, not a later report's.

**Scope, refused steps and a manager's standing**

- [ ] **AC25** (R27, R28, R30). A worker raises a question with `changes-scope`
  that names a unit its manager holds, and the manager settles it with a
  statement of what the change touches. koto records the manager as the decider.
  The record shows the worker's ground and the statement, with no undecided
  attempt by the manager and no withdrawal. A change to the brief the manager
  wrote, a deviation from a plan step's wording inside that step's files, a
  question raised before the change, and a worker dispatched under the manager's
  anchor settle the same way.
- [ ] **AC26** (R28, R29). The settle is refused, one condition at a time, when
  the session didn't dispatch the raiser, when the raiser was dispatched under
  an anchor koto's record doesn't join to the manager's run, when a second
  ground is recorded, when a session on the chain recorded that the change
  reaches outside the lane, when no unit of the manager's is named, and when the
  statement is missing. The refusal for a change outside the lane names the
  manager's reviewer as the next reader. The one for a missing unit says so.
  Each names both routes in R39.
- [ ] **AC27** (R31, R32). After a takeover koto recorded, with the ground
  recorded by a worker of the manager that was replaced, the new manager settles
  a `changes-scope` question that meets R28, and is refused one carrying each of
  `reserved-step`, `contradicts-answer` and `outward-facing`. The refusal is the
  one the replaced manager gets. A ground recorded by a session off the settling
  session's chain is refused and its entry named. A question with no reserved
  ground is settled after a takeover. A manager with no recorded takeover is
  refused, including after it links the worker to itself, and the refusal names
  its director. The director then closes that question citing the manager's
  recorded decision. With the director off the raiser's chain its close is
  refused, and one by a coordinator on that chain, citing the same entry, is
  accepted. `references/question-procedure.md` limits this to a question wholly
  inside that manager's lane, and says one that reaches outside stays open for
  the director to decide or take up.
- [ ] **AC28** (R33, R34). A test gives a coordinator a worker's refused merge. With the
  grant for that repository the coordinator is told to take the step and its report
  carries the refusal. With no grant, a grant that a line of the brief narrows, a step
  the gate table refuses, a grant for another repository, a grant for another step, a
  grant withdrawn since the start, a reading that fails, and its own attempt refused,
  the step goes up with the refusal quoted and isn't tried again. A coordinator nobody
  dispatched is told to take a step the workspace's settings permit it, and to hand the
  step up once a line in its run takes it away, or when the gate table refuses the step
  the settings permit. It sends its own refused step to the person who started it, and
  the check accepts it. A step that reaches a person this way is declared as a denied
  step. A step handed up in a report for want of authority is taken at the decided head,
  and is sent back when the head moved or a check isn't passing.
- [ ] **AC29** (R34). The rule, with its ban on another way and on another
  session at the same level, appears once in `references/brief-template.md` and
  once in `references/loop.md`. `scripts/render-brief_test.sh` finds the
  worker's half in a worker brief.
- [ ] **AC30** (R35). The milestone verdict step names the director as approver
  for a dispatched manager and the person who started it otherwise, and says the
  author never approves. With an approval at the current head and the merge
  grant, the manager is told to merge. With a moved head, or with only the
  author's own approval, it is told to get a new approval. Without the grant it
  is told to hand up the step.
- [ ] **AC31** (R36). `scripts/manager-role_test.sh` holds one phrase for each of the
  three rules in R36 and finds it in `references/loop.md`. A start whose authority
  reading succeeds never reaches the step that asks about merge and close. A start whose
  reading fails does.

**Constraints**

- [ ] **AC32** (R37). The design has one entry per change that names the check
  still deciding the step. `scripts/need-check_test.sh`,
  `scripts/posture-read_test.sh` and `scripts/land-merge_test.sh` pass, and no
  case in them that expected a refusal of a step now expects permission, is
  removed or is disabled.
- [ ] **AC33** (R38). The first pull request changes no file under `koto-templates/` but
  the recorded script digest. In an isolated run the command it names, run by the
  raiser, closes a question waiting on the director, one passed up, and one raised to
  the owner, and the record shows no owner answer each time. A run whose record holds
  the question goes on afterwards. `references/question-procedure.md` at the repository
  root holds the fixed reason, tells the director to message the manager, says the
  raiser withdraws, for returns limits this to the six decisions and forbids it for a
  person's matter, routes the message through the manager's own director when that is
  another session, says that for a worker's question the manager passes the instruction
  to the worker and sends it the decision, and says it wins over text that hasn't
  changed yet. The change adds no instruction to run `withdraw --moot`. The procedure
  says that a question wholly inside the manager's lane, whose only reserved ground is
  the scope ground, and whose raiser can't raise it again or which was refused for want
  of a recorded takeover, stays open for now and isn't passed up. A dispatched manager
  reports it to its director by message. One no session dispatched sends the question to
  nobody. Either way the manager's recorded decision stands and goes to the worker if
  it's still running. Any other question keeps today's route. `references/loop.md` names
  the director as approver of a dispatched manager's verdict and the person who started
  it otherwise.
- [ ] **AC34** (R39). `references/question-procedure.md` states the first route
  after the first change, and both, in that order, from the change that fixes
  #2835 on: which name the manager uses, what the reason says, and the three
  stops: outside the lane, unsure, and refused. An isolated run of the first
  route on a worker's `changes-scope` question ends with the manager's answer in
  effect, and so does one on a merge question that carried `reserved-step` and
  was raised again without it. An isolated run of the second closes it, and the
  history shows the manager's decision, then the withdrawal naming that entry,
  with no answer. The second is repeated for a worker dispatched under the
  manager's anchor. The text limits the second to the scope ground, keeps a
  question whose ground is true for a person, says where a question goes when
  another ground isn't true and the raiser can't raise it again, and says
  `reserved-step` isn't true of a merge or close the manager's grant covers
  unless a refusal only a person can lift stands against it, pointing to #2979.
  From that change on it also says who closes a question when no takeover is
  recorded and the manager's director isn't on the raiser's chain.
- [ ] **AC35** (R40). `references/loop.md` says a manager decides a returned question
  that arrives from its dispatcher's address or as the outcome of a question it raised,
  and records that decision citing the question. It keeps the message and the raiser's
  withdrawal for a session that took over from a director. When #2926 has merged by
  then, the same passage says a notice from any other address is reported and not
  decided on. An engine test shows the notice is sent from the dispatcher's address.
- [ ] **AC36** (R41). Each suite here that runs the real engine sources
  `scripts/lib/koto-test-guard.sh` at the repository root, which gives it a scratch home
  and clears the variables that choose a koto store or its bucket.
- [ ] **AC37** (R42). `scripts/state-decision_test.sh` has a case where the question an
  entry holds was closed with `withdraw --moot`. Recording the answer exits 0, and the
  entry reads settled and withdrawn, with the closing session and its reason. In a
  second case the question was closed as `settled-on-intent`, and the entry isn't
  recorded as withdrawn. An engine test takes a run from the first case through the step
  that records the answer to the step that picks what is next, and shows it isn't sent
  back. The first case and the engine test fail on the code before the fix. The second
  case passes before and after it. The plan puts this change second, and the return
  command at least one release after it.

### Where the issues' criteria are covered

| Issue and criterion | Covered by |
|---|---|
| #2977: a verdict that returns a question to its raiser | R9, R11, R13; AC6 |
| #2977: works on a passed-up or owner-addressed question, no false attempt | R9, R10; AC6, AC7, AC8 |
| #2977: Manager and Director lists | R1, R2, R3; AC1 |
| #2977: question procedure, before the grounds | R4; AC2 |
| #2977: refusal on raising or passing up a merge or close question | R16 to R20; AC14 to AC18 |
| #2977: coordinator brief names the decisions, no wait for clearance | R6; AC4 |
| #2977: brief points to the live authority reading | R7; AC4 |
| #2977: a test drives "may this merge?" through a director | AC6 |
| #2977: a credential still reaches the owner | R15, R21; AC13, AC19 |
| #2977, first comment: a merged unit closes with no owner question | R22, R24; AC20, AC22 |
| #2977, first comment: who first reads an unmerged result | R25; AC23 |
| #2977, scope comment: a manager settles a scope question inside its lane | R27, R28, R30, R39; AC25, AC34 |
| #2977, scope comment: a change outside the lane goes to the reviewer first | R29; AC26 |
| #2977, scope comment: the procedure says what the scope ground means | R4; AC2 |
| #2977, scope comment: questions already open settle the same way | R30; AC25 |
| #2971: an accepted result is processed for its own unit, fixed ahead of this work in its own pull request | R26; AC24 |
| #2834, in part: who approves and merges a verdict pull request | R35; AC30 |
| #2501: a dispatcher settles a question about its brief | R27 to R32; AC25 to AC27 |
| #2982: a reserved ground still holds after a takeover, fixed in #2990 | R32; AC27 |
| #2835: a question closed as moot stops the run that holds it | R42; AC37 |
| #2956: what a coordinator does with a refused step | R33, R34; AC28, AC29 |
| #2665, in part: reporting, review coverage and posture | R36; AC31 |

## Out of Scope

- New permissions, or a gate that lets more through. Decisions move only within
  authority sessions already hold.
- Merging past a failing check on anyone's decision.
- Tying a result to the worker that sent it (#2912), which is open. This document covers
  only what happens once that can't be done.
- The exit from a long coordinator run that can hang (#2976). If the design uses that
  exit, it names the issue as a dependency.
- The fix for #2982 itself. It merged in #2990, and the later change to `settle` builds
  on it.
- The wording and need of a wedged run's question (#2979). This document only says
  when `reserved-step` isn't true of a merge or close.
- The rest of #2834: letting a manager merge its own verdict without someone
  else's approval. That approval is a control and stays, so #2834 stays open.
- Accepting a result that can't be tied to its worker on a session's word. Only a
  verified person accepts one, as today.
- The rest of #2665. It asks that a manager's review leave out correctness, security and
  pragmatism. This document says what the review covers and not what it leaves out, so
  #2665 stays open.
- Changes to koto or niwa. Where one would help, the design names it.
- `/execute` and `/deliver` leaving a ready pull request unmerged without their
  merge flag. That is the caller's own choice, not a question to the owner.
- Going through the questions already in the owner's queue in bulk. Each can be
  returned one at a time.

## Known Limitations

- A scope question wholly inside the manager's lane, with no other true ground, can stay
  open when the worker that raised it has ended and no command lets the manager close
  it: before the fix of #2835, after a handover with no recorded takeover, or after a
  recorded takeover when it names no unit. It isn't passed up to a person. The manager's
  recorded decision stands meanwhile. The open question stays listed, and it can hold up
  removing the finished worker's instance.
- The check on the way up reads declarations. A session that asks about a merge in prose
  and declares that it asks for no tactical decision gets through, and the director's
  return is what catches it.
- `withdraw --moot` stays as it is, without the conditions a return has. A session on
  the raiser's chain can still close a question that way, under its own name.
- A question can't be returned when a manager passed it up with a reserved ground and
  koto's record doesn't put that manager on the raiser's chain, as after some takeovers.
  The director has its raiser withdraw it, and the manager decides. It passes the
  question up only when a person's matter is true of it. If the raiser has ended, the
  question can stay open.
- A session that took over from a director can't return a question with the command.
  Neither can a later run under the director's own anchor when koto recorded the
  director by its run. It asks the manager to withdraw it. If a worker raised the
  question and has ended, the manager answers it when it waits on the manager, or closes
  it by R39's second route where that applies. Otherwise the question can stay open.
- A run whose question koto settled on the owner's stated intent still can't leave the
  decision after the fix of #2835. The close carries the owner's words, so it needs its
  own reading, which is a follow-up and not part of this work.
- koto takes a recorded successor's refusal of a held result only when one newest run
  took over, and the old session's anchor is closed or its other runs have ended.
  Otherwise the unit waits for a person.
- A session that replaced a director with no takeover on koto's record can't refuse a
  held result. The unit waits for a verified person, or for its pull request to be
  merged.
- A held unit waits while a session above the manager can't be read, since it isn't
  taken for gone.
- A held unit waits while a director whose agent stopped still shows as running on
  koto's record. Nothing tells the manager that the director won't answer.
- A false statement of an outward-facing action, or of a change outside the lane, blocks
  a return while it stands. The raiser withdraws the question and raises it again
  without it. Only when it can't does the person read it.
- A return relies on the returning session's judgment that the matter is tactical. The
  record names that session, and the raiser and the owner can both still act on the
  question afterwards.
- A brief already sent keeps its old text, and its manager keeps waiting for
  clearance until its coordinator sends a new one. Overriding a sent brief from
  the skill's text would let general wording undo a limit someone set on purpose.
- Whether a change stays inside a lane is partly the manager's own statement. The
  other conditions limit where that statement counts, and the record keeps it.
- A run still on a release without the fix for #2835 can stop on a question closed
  as moot, by a return or by anything else. The gap of one release in R42 makes
  that rarer and doesn't rule it out.
- Until the return command ships, a returned question whose raiser has ended, with
  nothing continuing it, stays listed where it was. The lane's manager has already
  been told to decide.
- koto's own next step doesn't report a closed question to its raiser unless the
  closing was an answer. The notice of a return is shirabe's to deliver until koto
  does.
- Calling koto directly gets past rules that live in shirabe's commands. That's
  true of the present rules too.

## Decisions and Trade-offs

- **A return is not an answer.** A director can already settle a waiting question
  with the text "yours to decide", and koto delivers that to the raiser. We don't
  use it as the general form: the record would show an answer that chose
  something, and koto refuses it once the question waits on a person. One form
  that works at every level is easier to read and to count.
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
- **Pull requests a manager wrote itself still get another reader.** #2977 lists
  that rule among the causes. The rule makes someone other than the author review
  the work, which is a control rather than a question, so it stays. What changes
  is who that reader is: a director where there is one, not the owner.
- **Workers keep their present rule.** A worker's merge waits for its coordinator
  because reviewing it is the coordinator's job.
- **Every question to a person carries the declaration.** Asking for it only when
  a pull request is linked would miss order and assignment, and a session could
  avoid it by leaving the link out.
- **Only the manager that dispatched the worker sets the scope ground aside.** A
  session higher up doesn't know the lane as well, and can return the question.
