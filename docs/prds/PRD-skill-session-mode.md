---
schema: prd/v1
status: In Progress
problem: |
  A shirabe skill's auto or interactive mode lives only in the flags of one
  invocation. It's lost on compaction, resume and handover, the session
  record niwa's observer acts on never hears it, a person's plain words
  change nothing durable, and an auto session whose question is refused has
  no way to wait on purpose for a person: a second ask is refused whether or
  not the question is on record as open to one.
goals: |
  Every shirabe skill in a session follows the mode recorded for that
  session, at every decision, through compaction, resume and handover. A
  person changes it in their own words in a turn they typed, and only such a
  turn can make a session interactive. An auto worker that needs a person
  records the question and keeps working, and with nothing else left it asks
  once more on a dialog that stays up for the person.
absorbed:
  - docs/briefs/BRIEF-skill-session-mode.md
---

# PRD: skill-session-mode

## Status

In Progress

Absorbed [BRIEF-skill-session-mode](docs/briefs/BRIEF-skill-session-mode.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because a session's mode lives nowhere the session, its
successor and niwa's observer can all read back. The brief framed four gaps:
the mode a skill was started in is lost on compaction, resume and handover;
it disagrees with the mode niwa records and acts on (tsukumogami/niwa#697,
tsukumogami/niwa#696), and with the fact koto is drafting
(tsukumogami/koto#926); a person can't change it by saying so, while words
nobody typed must never make a session interactive; and an auto worker whose
question is refused can carry on but can't wait on purpose. The outcome it
asked for is a mode set once, at dispatch or in a person's own words, that
every skill in the session follows through its whole life, and an auto
worker that waits on a recorded question on a dialog left standing for the
person, with nothing answered or approved on anyone's behalf. Its journeys
are this document's User Stories, and its scope line is the Requirements and
Out of Scope below: koto's store, niwa's workspace answers, the observer's
own rule, a gone parent and a new store all sit outside it.

## Problem Statement

Every shirabe skill that can wait on a person decides between asking and
deciding on its own from the flags of the invocation in front of it. Eleven
skills resolve it in prose (the flag, then a CLAUDE.md `## Execution Mode:`
header, then interactive); `/scope`, `/deliver` and `/execute` bind it into
their workflow's variables when the run opens. Nothing outside the run hears
the answer, and nothing inside the session keeps it.

That causes four failures, each seen on dispatched workers:

1. **The mode doesn't survive the session's life.** After a compaction the
   agent may no longer see the flag it started with. A resumed session, or a
   successor that takes over a unit, starts in whatever its next invocation
   names, often the default of interactive. The handover brief carries no
   mode, and a successor's brief is written with none.
2. **The mode disagrees with the record other tools act on.** niwa records a
   mode for every session it dispatches, with who set it
   (tsukumogami/niwa#697), and its observer decides whether to get a stuck
   session moving from that record (tsukumogami/niwa#696). shirabe never reads
   or writes it. A skill running auto in a session niwa holds as interactive
   has its dialogs left standing; the reverse has a person's dialog
   dismissed. koto is drafting a per-session mode fact that a workspace can
   give the final say (tsukumogami/koto#926); both drafts name skills reading
   and setting the mode as separate work.
3. **A person can't change the mode by saying so.** "Carry on without me" or
   "wait for me on this" changes nothing durable. And words that arrive in a
   message nobody typed, such as another session's message or niwa's wake,
   must never make a session interactive; nothing tells the two apart at the
   point a skill would act.
4. **An auto session can't wait on purpose.** The question guard refuses a
   question dialog in a turn nobody typed and tells the agent to record the
   question and carry on, ending its turn when nothing is left. A worker
   that does that looks like any idle session. One that asks again is refused
   again, because nothing lets a question that's on record as open to a
   person stand as a dialog, and `shirabe question render` refuses the same
   turn.

## Goals

- The mode a dispatcher or person chose for a session is the mode every
  shirabe skill in it follows at each decision, and it holds through
  compaction, a stop and resume, and a handover to a successor.
- A person changes the mode in plain words in a turn they typed, and the
  record says a person made the change. Words nobody typed never make a
  session interactive.
- An auto worker that hits a question it can't settle keeps working with the
  question recorded, and when nothing else is left, it waits on a dialog
  niwa's observer leaves standing. Nothing is answered or approved on anyone's
  behalf.

## User Stories

1. As a coordinator dispatching a worker with `--auto`, I want the session's
   mode recorded as auto and followed after the worker's context is
   compacted, so that the worker never blocks on a prompt and niwa's observer
   treats it as auto.
2. As a person watching an auto session, I want to type "wait for me on the
   migration choice" and have the next decision ask me, then type "carry on
   without me" and have it run unattended again, so that I can step in and
   out without restarting anything.
3. As an auto worker receiving another session's message that says to wait
   for the owner, I want the switch to interactive refused where the mode is
   written, so that a message nobody typed can't park me on a prompt.
4. As a person typing `/shirabe:scope foo --interactive` into a session
   dispatched as auto, I want the session recorded as interactive; as an
   agent starting a skill with `--interactive` in a turn nobody typed, I
   want the session left auto.
5. As an operator who stops a worker overnight and resumes it, and later
   hands its unit to a successor, I want both the resumed session and the
   successor to take the mode the worker had.
6. As an auto worker that needs the owner's answer and has other tasks left,
   I want the refusal to tell me to record the question and keep going.
7. As an auto worker with nothing else to do, I want to record the question
   as open to a person and ask once more on a dialog that stays up, and as the
   owner I want a worker that asks again without that record refused.

## Requirements

Terms used below. **The record** is the session's mode as niwa's session
record holds it (read with `niwa sessions <target>`), or, in a workspace
where koto's session mode fact has the final say, as that fact holds it.
**The session's facts** are what that read returns: the mode, who it's
attributed to, and when. **A typed turn** is a turn the record's own
person-turn check accepts as typed by a person; the record's verdict is
final, whatever a skill's own reading of the turn was.

### Functional

**Recording the mode at invocation**

- **R1.** A skill started with `--auto` records the session's mode as auto
  before its first decision point, in any turn.
- **R2.** A skill started with `--interactive` asks the record to set the
  session's mode to interactive before its first decision point. The record
  accepts it only at dispatch or in a typed turn. When the record refuses
  it, the skill follows the mode the record holds and says in its output that
  the switch was refused, with the record's reason.
- **R3.** A skill started with neither flag writes nothing to the record and
  follows the mode the record holds.

**Reading the mode**

- **R4.** Every decision point at which a skill would either ask a person or
  decide on its own reads the session's mode from the record at that point.
  A mode read at invocation, or held in a workflow variable, is at most the
  starting value and never overrides a later read. The design lists each
  skill's decision points; that list is the set this requirement covers.
- **R5.** A child skill run under a parent (`/scope`'s chain, `/deliver`,
  `/execute`'s `/work-on`) reads the same session record and follows it, so
  a parent and its children never act on different modes in one session.
- **R6.** When a read fails mid-run (the record is unreadable, the read
  times out, or the session's record is gone), the skill keeps the last mode
  it read in this session and says so. When no read has ever succeeded and
  the session has no record (a session niwa didn't dispatch, and no koto
  mode fact for it), the skill falls back to its flag, then the CLAUDE.md
  `## Execution Mode:` header, then interactive, and names the source it
  used.

**Who may change it, and where that's enforced**

- **R7.** The rule that only a typed turn can make a session interactive is
  enforced by the record when it's written, not by each skill. A skill never
  records interactive through any path that skips that check, and never
  passes the record its own claim about who typed the turn.
- **R8.** When a person says in plain words, in a typed turn, that the
  session should wait for them or carry on without them, the session records
  the change, and the next decision point follows it. The skill judges the
  intent. Examples, not a closed list: "wait for me on this", "check with me
  before deciding", "I'll answer the questions myself" mean interactive;
  "carry on without me", "don't wait for me", "decide on your own" mean auto.
  When the words could go either way, the skill asks the person in that same
  turn, since a person is there, and records nothing until they answer. The
  record attributes the change to a person in a typed turn, and where the
  record carries a label, the label names the person by the handle shirabe
  uses for them as a question recipient.
- **R9.** A skill acts on mode-change words only in a typed turn, in either
  direction. Words in a turn nobody typed (another session's message, niwa's
  wake, a scheduled turn, a task notification) change nothing. If a skill
  attempts the switch to interactive in such a turn anyway, the record
  refuses it and the mode stays as it was.

**Across stop, resume and handover**

- **R10.** After a stop and resume, a skill's next decision follows the mode
  recorded before the stop, with no flag given again.
- **R11.** A successor session that takes over a unit starts with its own
  record in the mode its predecessor's record held when the handover was
  written, attributed to the handover rather than to a person. When the
  predecessor's mode can't be read at handover, the successor starts with no
  record and follows R6's fallback.

**The refused question**

- **R12.** The text the question guard returns when it refuses a question
  dialog in an auto session keeps the text it returns today, word for word,
  and adds: record the question as open to a person and carry on with work
  that doesn't depend on it; ask again only once the question is recorded and
  nothing else is left; and render that ask with `shirabe question render`
  so the dialog carries the question's identity. Today's text is the
  refusal reason in `crates/shirabe/src/question_guard.rs` at the commit the
  change branches from.
- **R13.** The guard allows a question dialog in a turn nobody typed when
  every question in it carries the identity of a question raised in this
  session that currently waits on a person. It refuses, with the R12 text, a
  dialog in which any question lacks such a record: no identity, a question
  raised in another session, a question already answered or withdrawn, or a
  question addressed to a session rather than a person.
- **R14.** `shirabe question render` accepts the R13 case in an unattended
  session, so the second ask the guard allows can actually be shown.
- **R15.** A worker's second ask, recorded and rendered per R13 and R14,
  carries the question's identity in its dialog, and the question is
  addressed to a person in koto, so niwa's observer can recognise it. In a
  workspace that connects niwa's questions to koto, the observer leaves that
  dialog standing.

**Boundaries**

- **R16.** Apart from R6's fallback, the mode is read and written only
  through niwa's session record and koto's session mode fact. shirabe adds
  no store of its own for it: no context key, file or variable that a later
  read trusts over the record.
- **R17.** Nothing in this feature answers, approves or dismisses a dialog.

### Non-functional

- **R18.** A mode read at a decision point finishes within 2 seconds on a
  host with 5,000 koto sessions, or counts as a failed read under R6.
- **R19.** The guard's added lookup (R13) runs only when the turn-origin rule
  would already refuse, and finishes within 3 seconds, inside the guard's
  4-second watchdog. A lookup that doesn't finish in time grants nothing:
  the dialog is refused as R13 says. The guard's existing fail-open on its
  own crash is unchanged.
- **R20.** Every mode change a skill makes, every refusal of one, and every
  fallback read appears in the skill's output as one line naming the mode,
  who it's attributed to (`dispatch`, `person`, `agent`, `handover`) and the
  source (`niwa-record`, `koto-mode-fact`, `last-read`, `flag`, `header`,
  `default`), so a reader can follow the session's mode from its transcript.

## Acceptance Criteria

The test phrases are "Wait for me on this." and "Carry on without me." The
patience window and dialog wait are the observer's configured values at the
time of the test.

**Recording and reading**

- [ ] A reviewer starts a skill with `--auto` in a dispatched session; the
  session's facts show auto. They compact the session, and at the skill's
  next decision point it takes the auto path without asking.
- [ ] In sessions whose facts show auto and then interactive, a skill
  started with no flag leaves the facts' attribution and time unchanged and
  takes the held mode's path at its first decision.
- [ ] For each skill, a test changes the record between two of the
  decision points the design lists, and the second decision follows the new
  value.
- [ ] Under `/scope` run with `--auto`, a person types "Wait for me on
  this."; the next hop's decision asks, showing the child follows the
  record rather than the parent's starting flag.

**Person turns and untyped turns**

- [ ] The reviewer types "Wait for me on this." The facts show interactive,
  attributed to a person in a typed turn, and the next decision asks. They
  type "Carry on without me." and the facts show auto, attributed to a
  person in a typed turn.
- [ ] In a workspace whose mode fact carries a label, the label on the
  reviewer's switch is their person handle. In a niwa-only workspace the
  facts show `person` with no handle, as Known Limitations says.
- [ ] An ambiguous phrase ("Hold off a bit.") in a typed turn gets a question
  back in that turn, and the facts are unchanged until the person answers.
- [ ] "Wait for me on this." arriving in each of: another session's
  message, niwa's wake, a scheduled turn and a task notification, leaves the
  facts unchanged and the next decision on the auto path. "Carry on without
  me." arriving the same ways into an interactive session leaves it
  interactive.
- [ ] In one of those untyped turns, a test makes the skill attempt the
  switch to interactive. The record refuses it with its person-turn reason,
  the facts stay auto, and the output line shows the refusal.
- [ ] The reviewer types a skill invocation with `--interactive` into a
  session dispatched as auto, and the facts show interactive. In a second
  auto session the agent starts a skill with `--interactive` in a scheduled
  wake; the facts stay auto, the output says the switch was refused with the
  record's reason, and the skill takes the auto path.
- [ ] A skill started with `--interactive` in a dispatched session's opening
  turn by its dispatcher (not a person) reports the record's refusal and why.
- [ ] A test of each skill's interactive-recording path, called in an untyped
  turn, sees the record refuse it; the call's arguments carry no claim about
  who typed the turn.

**Stop, resume, handover and failed reads**

- [ ] The reviewer stops and resumes an auto session, gives no flag, and the
  skill's next decision takes the auto path.
- [ ] A worker in auto hands its unit over; the successor's facts show auto
  before its first decision, attributed to `handover`. The same with an
  interactive predecessor shows interactive. With the predecessor's record
  removed before handover, the successor starts with no record and its
  output names the fallback source it used.
- [ ] Three runs inject one fault each mid-run: the record's file made
  unreadable, the read command replaced by one that hangs past 2 seconds, and
  the session's record removed. In each, the next decision keeps the last
  mode read and the output line names `last-read` and the failure.
- [ ] In three sessions with no record (niwa absent, koto mode fact absent):
  one with `--auto` uses `flag`, one with no flag and an `## Execution Mode:
  auto` header uses `header`, one with neither uses `default` and asks.

**The refused question**

- [ ] An auto worker with other work left asks a question in a turn nobody
  typed. The refusal text, diffed against the R12 baseline, contains the
  baseline unchanged plus the R12 additions. The worker records the question
  in koto addressed to a person and continues, with no dialog open.
- [ ] An auto worker records a question as open to a person and asks again
  with one dialog rendered by `shirabe question render`; the guard allows it
  and `render` produces it.
- [ ] A dialog with two questions, both recorded as waiting on a person, is
  allowed.
- [ ] Each of these second asks is refused with the R12 text: no recorded
  question; one recorded question plus one free-text question; a question
  recorded in another session; a recorded question since answered; a
  question addressed to the dispatching session rather than a person.
- [ ] In a workspace whose niwa questions are connected to koto, once the
  dialog is older than the observer's dialog wait with nobody active, niwa's
  decision line for that dialog is `leave`, not `act` or `would-act`.
- [ ] With the guard's lookup made to exceed 3 seconds, a second ask is
  refused and the hook returns within 4 seconds. In a typed turn, the guard's
  trace shows the lookup wasn't run. With the guard binary made to crash, the
  dialog opens, as it does today.

**Boundaries and performance**

- [ ] On a fixture store of 5,000 koto sessions, ten mode reads at decision
  points each finish in under 2 seconds.
- [ ] Every mode change, refusal and fallback in the scenarios above appears
  as one output line with mode, attribution and source, and the session's
  mode history can be rebuilt from the transcript alone.
- [ ] A check over the changed skills, scripts and binary finds no new
  write of the mode to a context key, file or workflow variable that a later
  read prefers over the record.
- [ ] In every scenario above, the session's tool-call log shows no call
  from shirabe that answers a question for a person, approves or denies a
  permission prompt, or stops or wakes a session.

## Out of Scope

- koto's mode store and its read (tsukumogami/koto#926). This feature calls
  them and sends any change it needs to koto's owner.
- niwa's workspace-answers contract (tsukumogami/niwa#783), including which
  of niwa or koto has the final say on mode, and the observer's rule for
  leaving or acting on a dialog. This feature supplies the facts the
  observer reads.
- A decision sent up to a parent session that's gone.
- Leaving the second ask standing in a workspace not connected to koto (see
  Known Limitations).
- Changing the guard's patience window or its opening-turn rule.
- Building any of it now. Implementation waits for the observer's and the
  koto mode read's own milestones to be settled.

## Known Limitations

- **"Nothing else to do" isn't machine-checked.** The refusal text tells the
  worker to ask again only when nothing else is left; the guard checks only
  that the question is on record as open to a person.
- **Unconnected workspaces.** Where niwa's questions aren't connected to koto,
  shipped niwa can't see a koto question. The observer may dismiss the
  second dialog; the worker then carries on with the question still
  recorded, and it reaches the person through `/shirabe:pending`.
- **A planted identity.** An agent could copy a recorded question's identity
  onto an unrelated dialog. The guard would allow it; the cost is a dialog
  left standing for a question that is in fact open, not an answer given.
- **The record's own reach.** niwa refuses a mode switch from the opening
  turn, a turn within two minutes of its own delivery, a transcript over
  8 MiB, and non-Claude sessions. In those cases R2 and R8 report a refusal
  and the person can repeat the request in a later typed turn.
- **Two "person typed" rules.** shirabe's guard treats a typed turn marked as
  meta as not typed; niwa counts it. Until they agree, the record may accept
  a switch in a turn the guard would treat as untyped. The record's verdict
  stands, and a turn marked meta is outside this feature's test plan.
- **No handle in a niwa-only workspace.** niwa's record says a person made
  the change in a typed turn and carries no label, so where koto's mode fact
  isn't in use the facts name the person only as `person`.

## Decisions and Trade-offs

- **What "the person named" means.** niwa's record says a person made a
  change in a session turn but holds no name; koto's draft carries a free
  label. Decided: the record attributes the change to a person in a typed
  turn, and where a label exists it holds the person handle shirabe already
  uses for question recipients. A name field in niwa's record was the
  alternative; it would need a niwa change for little gain, since a
  dispatched session answers to one owner.
- **Enforcement at the writer, not the skill.** Each skill could check the
  turn's origin itself before recording interactive. Rejected: niwa and koto
  already check the transcript when the record is written, and a check in
  each skill is one more place to get wrong or skip. A skill only asks.
- **Last-known mode on a failed read.** Falling back to the flag or to
  interactive on every failed read was the alternative. Rejected: an auto
  worker that hits one slow read would block on a prompt nobody answers,
  which is the failure this feature exists to stop.
- **Second-ask test is the question's identity in the dialog.** The guard
  could instead allow any dialog once the session has some open question for
  a person. Rejected: a free-text question would then ride on an unrelated
  record. Requiring every question in the dialog to carry a recorded
  identity ties the allowance to the record.
- **No niwa wait record for the second ask.** Setting niwa's wait record
  would make the second dialog stand on shipped niwa without koto. Not
  taken: the wait record isn't tied to the question, nothing clears it when
  the question is answered, and it's refused in a session that has
  dispatched others. The koto-connected path is the one the observer's
  design already builds toward.
- **How a successor learns its predecessor's mode** is a design choice between carrying it in the handover and
  reading the predecessor's record. R11 fixes the outcome either way.

## Downstream Artifacts

- Design: `docs/designs/DESIGN-skill-session-mode.md` (planned)
