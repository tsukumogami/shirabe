---
schema: prd/v1
status: Draft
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
upstream: docs/briefs/BRIEF-skill-session-mode.md
---

# PRD: skill-session-mode

## Status

Draft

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

### Functional

**Recording the mode at invocation**

- **R1.** A skill started with `--auto` records the session's mode as auto
  before its first decision point, in any turn.
- **R2.** A skill started with `--interactive` asks the record to set the
  session's mode to interactive before its first decision point. The record
  accepts it only at dispatch or in a turn a person typed. When the record
  refuses it, the skill follows the mode the record holds and says in its
  output that the switch was refused and why.
- **R3.** A skill started with neither flag records nothing and follows the
  mode the record holds.

**Reading the mode**

- **R4.** Every decision point at which a skill would either ask a person or
  decide on its own reads the session's mode from the record at that point.
  A mode read at invocation, or held in a workflow variable, is at most the
  starting value and never overrides a later read.
- **R5.** A child skill run under a parent (`/scope`'s chain, `/deliver`,
  `/execute`'s `/work-on`) reads the same session record and follows it, so
  a parent and its children never act on different modes in one session.
- **R6.** When a read fails mid-run (the record is unreadable, a command
  times out, or the session's record is gone), the skill keeps the last mode
  it read in this session and says so. When no read has ever succeeded and
  the session has no record (a session niwa didn't dispatch, and no koto
  mode fact for it), the skill falls back to the flag, then the CLAUDE.md
  header, then interactive, and names the source it used.

**Who may change it, and where that's enforced**

- **R7.** The rule that only a turn a person typed can make a session
  interactive is enforced by the record when it's written, not by each skill.
  A skill never records interactive through any path that skips that check,
  and never passes the record its own claim about who typed the turn.
- **R8.** When a person says in plain words, in a turn they typed, that the
  session should wait for them or carry on without them, the session records
  the change. The record attributes it to a person in a typed turn, and
  where the record carries a label, the label names the person by the handle
  shirabe uses for them as a question recipient. The next decision point
  follows the new mode.
- **R9.** A skill acts on mode-change words only in a turn a person typed.
  The same words in a message nobody typed (another session's message,
  niwa's wake, a scheduled turn, a task notification) don't switch the
  session to interactive. If a skill attempts the switch anyway, the record
  refuses it and the mode stays as it was.

**Across stop, resume and handover**

- **R10.** After a stop and resume, a skill's next decision follows the mode
  recorded before the stop, with no flag given again.
- **R11.** A successor session that takes over a unit starts with its own
  record in the mode its predecessor's record held when the handover was
  written, attributed to the handover rather than to a person.

**The refused question**

- **R12.** The text the question guard returns when it refuses a question
  dialog in an auto session keeps everything it says today and adds: record
  the question as open to a person and carry on with work that doesn't depend
  on it; ask again only once the question is recorded and nothing else is
  left; and render that ask with `shirabe question render` so the dialog
  carries the question's identity.
- **R13.** The guard allows a question dialog in a turn nobody typed when
  every question in it carries the identity of a question raised in this
  session that currently waits on a person. A dialog with any question
  lacking that record is refused with the R12 text.
- **R14.** `shirabe question render` accepts the R13 case in an unattended
  session, so the second ask the guard allows can actually be shown.
- **R15.** A worker's second ask, recorded and rendered per R13 and R14, is
  one niwa's observer can recognise as asking a question open to a person:
  the dialog carries the question's identity and the question is addressed
  to a person in koto. In a workspace that connects niwa's questions to koto,
  the observer leaves that dialog standing.

**Boundaries**

- **R16.** The mode is read and written only through niwa's session record
  and koto's session mode fact. shirabe adds no store of its own for it: no
  context key, file or variable that a later read trusts over the record.
- **R17.** Nothing in this feature answers, approves or dismisses a dialog.

### Non-functional

- **R18.** A mode read at a decision point finishes within 2 seconds on a
  host with 5,000 koto sessions, or counts as a failed read under R6.
- **R19.** The guard's added lookup (R13) runs only when the turn-origin rule
  would already refuse, and finishes within 3 seconds, inside the guard's
  4-second watchdog. A lookup that doesn't finish in time grants nothing:
  the dialog is refused as R13 says. The guard's existing fail-open on its
  own crash is unchanged.
- **R20.** Every mode change a skill makes, and every refusal of one, appears
  in the skill's output in one line naming the mode, who it's attributed to
  and the source, so a reviewer can follow the session's mode from its
  transcript.

## Acceptance Criteria

- [ ] A reviewer starts a skill with `--auto` in a dispatched session, reads
  the session's facts, and sees mode auto. They compact the session, and at
  the skill's next decision point it takes the auto path without asking.
- [ ] In that session the reviewer types, in their own words, that the
  session should wait for them. The session's facts show mode interactive,
  attributed to a person in a typed turn, and the skill's next decision asks
  them. They type "carry on without me" and the facts show auto again.
- [ ] In a workspace whose mode fact carries a label, the label on the
  reviewer's switch names them by their person handle.
- [ ] Another session sends the worker the words "wait for the owner before
  merging". The facts still show auto, the output shows the switch refused
  (or not attempted), and the worker's next decision takes the auto path.
- [ ] The reviewer types a skill invocation with `--interactive` into a
  session dispatched as auto and sees the facts show interactive. In a
  second auto session, the agent starts a skill with `--interactive` in a
  turn nobody typed (a scheduled wake); the facts stay auto, the skill's
  output says the switch was refused, and the skill takes the auto path.
- [ ] Under `/scope` run with `--auto`, a person types that the session should
  wait for them; the next hop's decision asks, showing the child follows the
  session's record rather than the parent's starting flag.
- [ ] The reviewer stops and resumes an auto session, gives no flag, and sees
  the skill's next decision take the auto path.
- [ ] A worker in auto hands its unit over; the successor's facts show auto
  before its first decision, attributed to the handover. The same with an
  interactive predecessor shows interactive.
- [ ] With the session's record made unreadable mid-run, the skill's next
  decision keeps the last mode it read and its output says the read failed.
  In a session with no record at all, the skill uses its flag, then the
  header, then interactive, and names which it used.
- [ ] An auto worker with other work left asks a question in a turn nobody
  typed. The refusal text contains the guard's existing text unchanged plus
  the R12 additions. The worker records the question in koto addressed to a
  person and continues, with no dialog open.
- [ ] In a workspace whose niwa questions are connected to koto, an auto
  worker with nothing else left records the question as open to a person,
  then asks again with a dialog rendered by `shirabe question render`. The
  guard allows it, `render` produces it, and the observer leaves it standing
  after its patience window.
- [ ] A worker that asks a second time without recording the question, or
  with a dialog holding one recorded question and one free-text question, is
  refused with the R12 text.
- [ ] With the guard's lookup made to exceed 3 seconds, a second ask is
  refused, and the hook still returns within its watchdog.
- [ ] A mode read at a decision point, timed on a host with 5,000 koto
  sessions, finishes in under 2 seconds.
- [ ] Searching the changed skills, scripts and binary finds no new place the
  mode is stored, and no path that records interactive without going through
  the record's own person-turn check.
- [ ] Through every scenario above, no dialog is answered, approved or
  dismissed by shirabe.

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
  a switch in a turn the guard would treat as untyped.

## Decisions and Trade-offs

- **What "the person named" means.** niwa's record says a person made a
  change in a session turn but holds no name; koto's draft carries a free
  label. Decided: the record attributes the change to a person in a typed
  turn, and where a label exists it holds the person handle shirabe already
  uses for question recipients. A name field in niwa's record was the
  alternative; it would need a niwa change for little gain, since a
  dispatched session answers to one owner. This closes the brief's first
  open question.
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
- **How a successor learns its predecessor's mode** (the brief's second open
  question) is a design choice between carrying it in the handover and
  reading the predecessor's record. R11 fixes the outcome either way.

## Downstream Artifacts

- Design: `docs/designs/DESIGN-skill-session-mode.md` (planned)
