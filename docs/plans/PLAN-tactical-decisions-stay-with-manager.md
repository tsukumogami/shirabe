---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: intent
split_rationale: |
  Hard Constraint. The return command closes a question in a way that stops runs on a
  release without the fix of #2835, and older releases can't read the declaration keys
  it relies on, so both have to be in a published release before it. The wording
  doesn't wait for that and has to be releasable alone. Every asker has to declare what
  it asks before the refusals start, in a release that holds the return, and the refusals
  wait for a release that holds the declarations. Eight of the nine pull requests also
  give a manager or a director something it can use by itself. Issue 3 is the exception,
  and exists because of the release that has to come between it and issue 4.
tracking_level: none
upstream: docs/designs/DESIGN-tactical-decisions-stay-with-manager.md
milestone: "Tactical decisions stay with the manager"
issue_count: 9
---

# PLAN: Tactical decisions stay with the manager

## Status

Active

## Scope Summary

A coordinator decides the review, merge, close, leave-open, order and assignment
questions of its own lane. A question about one of them never waits on a person, and a
director that receives one sends it back unanswered. A question that needs a person, such
as a credential, still gets there. No issue widens a grant or weakens a gate; the design
says why for each change.

The plan covers [#2977](https://github.com/tsukumogami/shirabe/issues/2977),
[#2835](https://github.com/tsukumogami/shirabe/issues/2835),
[#2501](https://github.com/tsukumogami/shirabe/issues/2501) and
[#2956](https://github.com/tsukumogami/shirabe/issues/2956). It does its part of
[#2834](https://github.com/tsukumogami/shirabe/issues/2834) and
[#2665](https://github.com/tsukumogami/shirabe/issues/2665), which stay open. The work
is in this repository only. [#2982](https://github.com/tsukumogami/shirabe/issues/2982),
where a manager that took a run over could answer a question reserved for a person, was
fixed separately and is on `main`.
[#2971](https://github.com/tsukumogami/shirabe/issues/2971), where a held result the
owner accepts is dropped, is fixed separately too, ahead of issue 6.

## Decomposition Strategy

**Walking skeleton.** Issue 1 crosses the whole path with text and today's commands: the
manager is told what it decides, and a merge question that still goes up comes back and
is closed. Each later issue replaces one part of that path with a command or a check, or
removes one place where a run asks a person by construction.

There are nine issues and each is its own pull request, because the constraints between
them are about releases and other work, not size:

| Group | Issue | What it gives when it lands alone |
|---|---|---|
| `wording` | 1 | Managers and directors have the rule and a way to send a question back today |
| `moot-fix` | 2 | A run whose question was closed as moot goes on, and a scope question no route could close can be closed |
| `declaration-readers` | 3 | Nothing a manager uses yet: a release that can read what issue 4 writes |
| `return` | 4 | A director returns a question with one command, and the manager's run says the decision is its own |
| `declarations-written` | 9 | A person sees what each question asks for and why it came to them |
| `person-check` | 5 | A merge question addressed to a person is refused, naming who decides |
| `held-results` | 6 | One result that can't be confirmed no longer stops a whole run |
| `scoped-settle` | 7 | A manager settles a scope question about its own brief |
| `workflow-text` | 8 | A refused step gets one answer, and no workflow text sends a lane decision up |

**Issue 3 is a building block, on purpose.** Joined to issue 4 it would be more useful,
but then a run on the release before could meet a question it can't read while a director
was already returning it. The release between them is what makes issue 4 safe.

## Issue Outlines

### Issue 1: docs(coordinate): a manager is told what it decides, and a merge question goes back to it

**Repo**: tsukumogami/shirabe

**Group**: wording

**Goal**: With text alone, a coordinator's brief and guidance make the six decisions its
own, and a question about one of them that still reaches a director or the owner leaves
every queue through the raiser's own withdrawal, with no answer recorded for the owner.
This issue is filed as [#2988](https://github.com/tsukumogami/shirabe/issues/2988) and is
built on its own, ahead of the rest of the plan, so that a release can carry it.

**Acceptance Criteria**:

- [ ] A coordinator brief rendered with the merge grant, with another grant and with
  none names the six decisions (review, merge, close, leave open, order of work, who
  does it) as the manager's, says any grant it names was read at dispatch, and names
  `niwa authority check`. It says that answer replaces the grant the brief names and
  nothing else: a line of the brief that narrows the grant, or the coordinator's word,
  still decides, as `loop.md` says today (AC4)
- [ ] None of the three contains "merge only after the coordinator's own message clears
  that pull request", and the two without the merge grant say to hand the step up with the
  decision made (AC4)
- [ ] A worker brief's authority line, with a grant and without, is the same text as
  before (AC5)
- [ ] The Manager list in `SKILL.md` says the manager makes those decisions and reports
  them afterwards, and that the only decision about its lane it brings its director is one
  that affects work outside it, with what it affects. A step it can't take, a result it
  can't confirm, approval of its own verdict, and a scope question it's refused, other
  than one the question procedure keeps open, still go up. The Director list says a
  director returns such a decision and is accountable for it (AC1)
- [ ] `references/question-procedure.md`, above the first ground it lists, states the six
  decisions, the six person's matters, and that a failing check is fixed and never asked
  about (AC2)
- [ ] The same file says `changes-scope` is only for an answer that changes something
  outside the manager's lane, has a worker name the unit its question is about, and says a
  cheap choice in an unattended run is decided provisionally and not raised (AC2)
- [ ] The same file says `reserved-step` isn't true of a merge or close the manager's
  grant covers unless a refusal only a person can lift stands against it, and points to
  #2979 (AC34)
- [ ] The same file names the three refusals only a person can lift: a GitHub rule that
  asks for a person's review or approval; a merge, close, release or teardown the gate
  table marks refused, or any of them while that table can't be read, whoever
  dispatched the session; and a refusal by the gate or the harness of a session no
  session dispatched
- [ ] The same file tells a director how to send a question back until a command exists:
  message the manager, through the manager's own director when that is another session, and
  the session that raised the question withdraws it with one fixed reason, which says a
  session returned it and the owner gave no answer. A manager whose worker raised it
  passes the instruction on and sends the worker its decision. Returns are limited to the
  six decisions and forbidden for a person's matter, and the text wins over text not yet
  changed (AC33)
- [ ] The same file gives the first route, only for a question wholly inside the
  manager's lane that carries a scope ground that isn't true, or that is about one of the
  six decisions and carries another reserved ground that isn't true. The raiser withdraws,
  records a new attempt with no reserved ground, since the old one can't be used again,
  and raises again to the manager. No ground is picked to pass a check. The text names
  the three stops: outside the lane, unsure, and refused. A question whose ground is true
  stays with a person (AC34)
- [ ] The same file says a question stays open for now, and isn't passed up, when it's
  wholly inside the manager's lane, its only reserved ground is the scope ground, and
  its raiser can't raise it again or it was refused for want of a recorded takeover. A
  dispatched manager reports it to its director by message, one no session dispatched
  sends it to nobody, and the manager's recorded decision stands and goes to the worker
  if it's still running. Any other question keeps today's route (AC33)
- [ ] `loop.md` names the director as approver of a dispatched manager's verdict, and
  otherwise the person who started the manager (AC33)
- [ ] An engine test raises a merge question three times: waiting on the director, passed
  up to the owner, and raised to the owner. Each time the withdrawal the text names, run
  by the raiser, takes the question out of every listing, the record shows no owner
  answer, and a run that held the question goes on (AC33)
- [ ] An engine test runs the first route on a worker's `changes-scope` question, and on a
  merge question that carried `reserved-step` and is raised again without it. Both end
  with the manager's answer in effect (AC34)
- [ ] The change adds no instruction to run `withdraw --moot`, and changes no file under
  `skills/coordinate/koto-templates/` but the script digest in `coordinate.compat.json`,
  regenerated after `main` is taken in (AC33)

**Validation**: `render-brief_test.sh`, `dispatch-worker_test.sh`,
`rule-coverage_test.sh`, `entry-ceiling_test.sh`, `manager-role_test.sh`,
`posture-read_test.sh`, `question-ladder_engine_test.sh` with the new cases,
`scripts/question-commands_test.sh`, and `thin-skill_test.sh`. Every suite that runs
koto sources `scripts/lib/koto-test-guard.sh`, which keeps it off the caller's koto
store and bucket. Hosted CI runs the rest, macOS included.

**Dependencies**: None

**Type**: code

**Complexity**: testable

**Files**: `references/question-procedure.md`, `skills/coordinate/SKILL.md`,
`skills/coordinate/evals/evals.json`,
`skills/coordinate/koto-templates/coordinate.compat.json`,
`skills/coordinate/references/brief-template.md`,
`skills/coordinate/references/loop.md`, `skills/coordinate/scripts/render-brief.sh`,
`skills/coordinate/scripts/render-brief_test.sh`,
`skills/coordinate/scripts/dispatch-worker_test.sh`,
`skills/coordinate/scripts/manager-role_test.sh`,
`skills/coordinate/scripts/posture-read_test.sh`,
`skills/coordinate/scripts/question-ladder_engine_test.sh`,
`skills/coordinate/scripts/rule-coverage_test.sh`,
`skills/coordinate/scripts/testdata/rule-coverage.tsv`

### Issue 2: fix(coordinate): a run whose question was closed as moot records that and goes on

**Repo**: tsukumogami/shirabe

**Group**: moot-fix

**Goal**: A coordinate run that holds a question someone closed with `withdraw --moot`
settles its entry as withdrawn and moves to the next thing, where today it goes round for
good.

**Acceptance Criteria**:

- [ ] When an entry's question is closed with no answer and `closed_by` has `kind:
  moot`, the step that records the answer takes the session, identity and reason from
  `closed_by`, exits 0, and the entry reads settled and withdrawn with that session and
  reason. It never reads as an answer of the owner's (AC37)
- [ ] A run in that position goes from `decision_answer` to `decision_next` and on to
  what is next, and isn't sent back to `decision_answer` (AC37)
- [ ] A question closed with no answer and any other kind, `settled-on-intent` included,
  isn't recorded as withdrawn. The step refuses it as it does today, names the kind, and
  writes nothing
- [ ] Both new cases, the script's exit and the loop, fail on the code before the fix
  (AC37)
- [ ] A question closed with an answer, and one withdrawn by its raiser, are recorded
  exactly as before
- [ ] A close that names no session or no reason is refused with what is missing, and
  nothing is written
- [ ] `references/question-procedure.md` states the second route after the first: the
  manager records its decision, then withdraws with `--moot` and a reason that names that
  entry and says the question was the manager's to decide. The route is only for a question
  wholly inside the lane whose raiser has stopped or can't raise it again. The manager uses
  whichever of its own two names dispatched the worker, never another session's (AC34)
- [ ] It says that a refusal is a stop: a dispatched manager takes it to its director, and
  one no session dispatched leaves the question open and sends it to nobody (AC34)
- [ ] The same text limits this route to the scope ground, keeps a question whose ground
  is true for a person, and says where a question goes when another ground isn't true and
  the raiser can't raise it again: to the manager's director, or to the person who started
  a manager no session dispatched (AC34)
- [ ] It says who closes such a question when no takeover is recorded and the manager's
  director isn't on the raiser's chain, and that the closer cites the manager's recorded
  decision and is held to the same limits: wholly inside the lane, and the scope ground
  only. This replaces issue 1's text that such a question stays open for now, except where
  the close is refused and nobody on the chain can close it (AC34)
- [ ] An engine test of the second route closes the question, and the history shows the
  manager's decision, then the withdrawal naming that entry, with no answer. It's repeated
  for a worker dispatched under the manager's anchor (AC34)
- [ ] `scripts/check-template-compat.sh` passes with `coordinate.compat.json` regenerated
  after `main` is taken in

**Validation**: `state-decision_test.sh`, `decisions-replay_engine_test.sh`,
`question-ladder_engine_test.sh` and `scripts/question-commands_test.sh`, with the new
cases. Every suite that runs koto sources `scripts/lib/koto-test-guard.sh`, which keeps
it off the caller's koto store and bucket. Hosted CI runs the rest, macOS included.

**Dependencies**: Issue 1

**Fixes**: tsukumogami/shirabe#2835

**Type**: code

**Complexity**: testable

**Files**: `skills/coordinate/scripts/state-decision.sh`,
`skills/coordinate/koto-templates/coordinate.compat.json`,
`skills/coordinate/scripts/state-decision_test.sh`,
`skills/coordinate/scripts/decisions-replay_engine_test.sh`,
`skills/coordinate/scripts/question-ladder_engine_test.sh`,
`references/question-procedure.md`

### Issue 3: feat(question): every question command reads a question that carries a declaration

**Repo**: tsukumogami/shirabe

**Group**: declaration-readers

**Goal**: Every `shirabe question` command can read, list and render a stored question
that says what it asks for, before any release writes one. Nobody can raise such a
question yet.

**Acceptance Criteria**:

- [ ] Stored content that carries `asks`, `matter`, `checks` and `unit`, written in that
  order after every key stored today, reads back. Storing what was read gives the same
  bytes and the same packet hash. The same holds with any one of the four alone.
- [ ] A question with none of the four stores the same bytes as before. The golden files
  under `crates/shirabe/tests/fixtures/question/` are unchanged and still pass.
- [ ] The reader takes only the listed values: `asks` is `review`, `merge`, `close`,
  `leave-open`, `order`, `assign` or `none`; `checks` is `read` or `not-read`;
  `matter` holds `kind` (`credential`, `denied-step`, `earlier-answer`,
  `outward-facing`, `outside-lane` or `own-review`), `states`, and optionally `refusal`
  with the quoted text; `unit` is a topic. A stored copy with another value,
  an extra key inside `matter`, or the keys in another order reads as unreadable.
- [ ] `shirabe question pending` lists a question that carries the keys in the same group
  as one that doesn't, and its entry shows the keys the question has together under one
  field, `declares`. They can't be listed at the top level, where a need's entry already
  has an `asks` of its own: the sentence that says what its check reads. The stored
  content keeps its four top-level keys. A question without them lists as before.
- [ ] `shirabe question render` presents an open question that carries the keys, with its
  question text and options as stored. It doesn't fail with `content_unreadable`.
- [ ] `answer`, `settle`, `pass-up` and `withdraw` each act on a question that carries the
  keys as they do on the same question without them. None refuses it or treats it
  differently because of a key.
- [ ] `shirabe question raise` still refuses content that has any one of the four, from a
  file and from standard input. The exit is non-zero, the message names the key, and
  no question and no content are stored.
- [ ] The present limits cover the new keys: stored content over 16 KiB is refused with
  them counted, and a secret shape inside one of them is refused without being
  printed.
- [ ] `docs/guides/question-commands.md` lists the four keys in the stored order and says
  that `raise` refuses them for now. It says a release older than this one can't read
  a question that carries them: it reports the question unreadable and leaves it open.
  It also says that the older release's `pending` lists such a question under
  `incomplete` with a ready-made command that withdraws it, and not to run that command:
  the question is whole, and a release that knows the keys reads it.
- [ ] That statement is checked once against a build from before this change: `render` on
  such a question fails with `content_unreadable`, and the question's history is the
  same afterwards, still open with no answer.
- [ ] The change touches no file under `skills/coordinate/`.

**Validation**: `cargo test -p shirabe` for the unit tests in `question/content.rs` and
the suites `question_content`, `question_render`, `question_pending_carried`,
`question_settle`, `question_pass_up`, `question_typed_answer` and `question_withdraw`,
with new test cases in them, and `scripts/question-commands_test.sh`. Hosted CI runs the
rest, macOS included.

**Dependencies**: Issue 2

**Type**: code

**Complexity**: testable

**Files**: no coordinate file. `crates/shirabe/src/question/content.rs`,
`crates/shirabe/src/question/mod.rs`, `crates/shirabe/tests/question_content.rs`,
`crates/shirabe/tests/question_render.rs`,
`crates/shirabe/tests/question_pending_carried.rs`,
`crates/shirabe/tests/question_settle.rs`, `crates/shirabe/tests/question_pass_up.rs`,
`crates/shirabe/tests/question_typed_answer.rs`,
`crates/shirabe/tests/question_withdraw.rs`, `docs/guides/question-commands.md`

### Issue 4: feat(question): a director returns a merge question and the manager's run says the decision is its own

**Repo**: tsukumogami/shirabe

**Group**: return

**Goal**: A director can send a question about one of the six decisions back to the lane
it came from with one command, without answering it. The manager's run then says the
decision is its own, and nobody has to withdraw the question by hand. Read the design's
Key Interfaces first: it has the syntax of `question return` and `question notice`. Its
`question/authority.rs` paragraph defines the three results of the authority reading,
`held`, `not-held` and `unavailable`.

**Acceptance Criteria**:

- [ ] `shirabe question raise` accepts `asks`, `matter`, `checks` and `unit` and stores
  them after the present keys. A value outside the listed ones is refused, the message
  names the key, and nothing is stored. A question with none of the four is accepted
  and stored as before.
- [ ] An engine test raises "may this merge?" from a manager, takes it through the
  director's `decision_verdict`, and submits `return`. The question is gone from the
  director's and the owner's listings, the manager's entry is back at
  `decision_verdict` with "returned: yours to decide" as evidence, the director's log
  says which decision it returned, and the director has no undecided attempt. (AC6)
- [ ] The same test ends the same way from a question passed up to the owner and from one
  raised straight to the owner, both opened with no declaration, and from a third that
  declares `asks: none`. The record shows a return, the returning session, that the
  lane decides, no chosen option and no answer. A lookup of the owner's earlier
  answers finds nothing. (AC7)
- [ ] A return of a manager's question is accepted from its director and from a session
  two levels up. It's refused, with the question's history unchanged, from the manager
  under either of its two names, when those names can't be read, from a session the same
  director dispatched, from a worker below the manager and from an unrelated session.
  It's refused the same way for a question already answered, withdrawn or returned, and
  when `--decision` is missing or isn't one of the six. (AC8)
- [ ] What decides a return from a new run under the director's anchor is how koto
  recorded the director, and that is read before the takeover refusal. With the anchor
  recorded, the return is accepted when it's given with the anchor's name, and the
  manager's run reads it as a return. With the director's run recorded, as `/coordinate`
  does for a manager, it's refused under either name, nothing is written, and the
  refusal says to ask the manager to withdraw. Engine tests in an isolated home, against
  the koto CI installs, cover both. If koto answers otherwise, the work stops and the
  design is corrected first. (AC8)
- [ ] A return is refused from a session that took over from the director: with the
  takeover on koto's record, with none, after a carry, and when the session only says it
  took over. The question's history is unchanged. The refusal says to ask the manager to
  withdraw its own question, or to have its worker withdraw one the worker raised.
  `decision_verdict` doesn't offer `return` to that director and names that message
  instead. (AC8)
- [ ] A manager that withdraws its own question after such a message, from its
  dispatcher's address or any other, has its entry settled as withdrawn, decides the
  matter and records its decision. For a worker's question whose raiser has ended, the
  text says the manager answers it when it waits on the manager, and otherwise uses the
  second route within its limits. (AC8)
- [ ] If koto answers that a close didn't count, the command exits non-zero, says the
  question wasn't returned and sends no notice. (AC8)
- [ ] The close's reason starts with "Returned to its lane by a session: <decision> is
  the decision of <manager>. The owner gave no answer." With the note "the owner
  answered: merge it", that text comes after it under `Note from <session>:`, and the
  owner's answer is empty. A run reads a moot as a return when its reason starts with
  that sentence, whoever closed the question. A moot whose reason starts any other way,
  or has the sentence only in a later part, settles the entry as withdrawn. (AC9)
- [ ] For a question waiting on the owner, a return, a withdrawal, a moot and a carry
  each leave the owner's answer empty and name the acting session. A verified owner
  answer recorded after each is the one in effect, and the raiser and the manager each
  get a notice of it. The notice is recorded once per answer, so one already cleared
  doesn't come back, and `docs/guides/question-commands.md` says that `question pending`
  can record it. `skills/coordinate/references/loop.md` says a step already taken is
  then reported to the director and not undone. (AC10)
- [ ] An owed notice is kept under the context key `record/owed-notices`, which a
  takeover and a carry keep and `state-keys.md` lists. When sending it fails, the
  listing and the board show it as owed and the run offers it again, until `shirabe
  question notice <identity> --in <session> --sent` clears it. A return from two levels
  up goes to the manager's own director, which is told to pass it on and records its own
  notice with `--owed-to <next>`. Each notice carries its real sender's name. With the
  raiser ended, the session continuing it gets the notice. With none, the manager does,
  and clears it. (AC11)
- [ ] A worker's question returned by a director names the manager as the one who decides,
  and both get a notice. The manager's run opens an entry for the decision, settles it
  and sends the worker the result. A return by that manager is refused, and the
  refusal says to settle it. (AC12)
- [ ] A return is refused for a question that states a denied step, an owner's earlier
  answer, an outward-facing action or scope outside the lane when that matter passes
  its check, and for one with a quoted refusal that only a person can lift, even when
  the reading permits the step. Each refusal names the matter and says to pass the
  question up. For a denied step whose authority reading fails, it says the reading
  must succeed first. A question that asks for review of the manager's own work or of
  an unconfirmed result is always refused, and the refusal says the director handles
  it. (AC13)
- [ ] A question with `need: reserved-step` and no `matter` counts as stating a denied
  step, with its `needed` text as the statement. Its return is refused when nobody on
  the chain may take the step or the reading fails. (AC13)
- [ ] A return is refused for any question with `need: credential`, whichever of the six
  `--decision` names, and for one that states a credential as its matter and doesn't ask
  for one of the six. The question stays in the owner's listing and its history is
  unchanged. A test covers a credential request and an access request, each raised to
  the owner and passed up to the owner. (AC13)
- [ ] A return is accepted for a merge question that states a missing credential or
  access as its matter, and when the stated matter fails its check: a step the chain may
  take, an answer that isn't the owner's, or a scope claim with no statement. A quoted
  refusal that needs no person doesn't block it. (AC13)
- [ ] The return reads every reserved ground on every counted attempt and pass-up of the
  question, not only the first. It's refused when any entry, first or later, carries
  `contradicts-answer` or `outward-facing` with nothing stated for it, and the refusal
  says to pass the question up, or to have the raiser withdraw it and raise it again
  without a ground that isn't true. A `reserved-step` ground, stated or not, refuses it
  when nobody on the chain may take the step or the reading fails. An entry that can't
  be read, or one with a reserved ground that can't be tied to the raiser or a session
  on its dispatcher chain, refuses it too. No flag sets a refusal aside. (AC13)
- [ ] The authority reading covers the asker and every coordinator above it, through
  `niwa authority check --json`. A timeout, a parent on another host, a missing
  directory, and `not-dispatched` for a session koto shows as dispatched each read as
  unavailable, and none of them as permission. (AC13)
- [ ] The gate table comes before the grant. A step whose operation it refuses, and any
  step while niwa answers that the table can't be read, reads as not held for every
  session, also when a grant names the step. A return of a merge question that states
  such a step is refused. (AC13)
- [ ] Before anything is built on it, a run of the installed niwa confirms that `niwa
  gate explain --json` shows the gate table's answer for a session nobody dispatched,
  since `niwa authority check` lists the table only for a dispatched one. If it doesn't,
  the work stops and the design is corrected first, and the need of such a session goes
  to the person, as it does today.
- [ ] A session nobody dispatched is read as `posture-read.sh` reads it today, narrowing
  rows included, with the gate table read ahead of that through `niwa gate explain
  --json`. With such a director and no grant below it, a return is accepted for a step
  the settings permit. It's refused once a row in its run takes the step away, when the
  settings permit the step and the table refuses it, and when the table can't be read.
  (AC13)
- [ ] The reading also takes the narrowing rows in force in the run record of each
  coordinator on the chain, through the same reader `posture-read.sh` uses. With a grant
  that names the merge and a row that takes it away, the step reads as not held for that
  session. With rows that can't be read, it reads as unavailable. If #2926 has merged,
  its rows for the parent's word count the same way. A return of a merge question that
  states such a step as denied is refused when no other session on the chain may take
  it. (AC13)
- [ ] `loop.md` says a manager decides a returned question that arrives from its
  dispatcher's address or as the outcome of a question it raised, and records that
  decision citing the question. If #2926 has merged by then, the same passage says a
  notice from any other address is reported and not decided on. An engine test shows the
  notice is sent from the dispatcher's address. `references/question-procedure.md` and
  `loop.md` name `shirabe question return` for a director on the raiser's chain. They
  keep the steps by message and withdrawal for a session that took over from one, and
  say that the manager may withdraw its own question on its own judgment, whichever
  address asked. The limit to the six decisions, the ban for a person's matter and the
  two routes for a wrong ground stay. (AC35)
- [ ] The `pending` skill offers the return for a question about one of the six
  decisions from a lane below, so a session no workflow drives can send it back. It
  names the command and `question notice`, and `skills/pending/requires.tsv` declares
  both.
- [ ] A return of a held result's question is refused although the question carries no
  declaration. It's known by the record of the run that raised it, an entry of
  `record/held-results` or an older `origin_question` that names it, or by the label
  `leg result origin`, which `origin-hold.sh` writes today. A test covers each, with a
  fixture for the record that issue 6 adds. `origin-hold.sh` isn't changed here, and
  issue 9 has it send the declaration. (AC13)

**Validation**: `cargo test -p shirabe` for `question_content`, `question_withdraw`,
`question_pass_up`, `question_precedent` and `question_pending_carried`, and new suites
for the return, the notice and the authority reading. Under
`skills/coordinate/scripts/`: `state-decision_test.sh`, `decision-next_test.sh`,
`progress-view_test.sh`, `rule-coverage_test.sh`,
`coordinate-template-structure_engine_test.sh`, and new test cases in
`question-ladder_engine_test.sh` and `decisions-replay_engine_test.sh`. Also
`skills/pending/scripts/pending_test.sh` and `thin-skill_test.sh`,
`scripts/question-commands_test.sh` and `scripts/check-template-compat.sh`. Every suite
that runs koto sources `scripts/lib/koto-test-guard.sh`, which keeps it off the caller's
koto store and bucket. `coordinate.compat.json` is regenerated after `main` is taken in.
Hosted CI runs the rest, macOS included.

**Dependencies**: Issue 1

**Type**: code

**Complexity**: critical

**Files**: `skills/coordinate/koto-templates/coordinate.md` (`decision_verdict`,
`decision_answer`, `decision_reply`, `decision_reply_send`),
`skills/coordinate/koto-templates/coordinate.decision_verdict.verdict.decider.jsonl`,
`skills/coordinate/koto-templates/coordinate.compat.json`,
`skills/coordinate/scripts/state-decision.sh`,
`skills/coordinate/scripts/decision-next.sh`,
`skills/coordinate/scripts/state-common.sh`,
`skills/coordinate/scripts/progress-view.sh`,
`skills/coordinate/scripts/decision-render.sh`, `skills/coordinate/requires.tsv`,
`skills/coordinate/koto-templates/coordinate.mermaid.md`,
`skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`,
the coordinate suites named above,
`skills/coordinate/scripts/testdata/rule-coverage.tsv`; then
`crates/shirabe/src/question/content.rs`, `crates/shirabe/src/question/mod.rs`, new
`crates/shirabe/src/question/tactical.rs` and
`crates/shirabe/src/question/authority.rs`, new suites under `crates/shirabe/tests/`,
`scripts/decider-declarations.tsv`, `references/question-procedure.md`,
`docs/guides/question-commands.md`, `skills/pending/SKILL.md`,
`skills/pending/requires.tsv`, `skills/pending/evals/evals.json`,
`skills/pending/scripts/pending_test.sh`

### Issue 5: feat(question): a merge question addressed to the owner is refused and the refusal names who decides

**Repo**: tsukumogami/shirabe

**Group**: person-check

**Goal**: The owner is no longer asked to review, merge, close, leave open, order or
assign a lane's work unless the question states something only a person can supply. A
session that asks anyway is told who decides, and a real request still gets through in
as many commands as today. Issue 9 comes first and has every asker declare, and a
published release has to hold it, so this issue only turns the refusals on.

**Acceptance Criteria**:

- [ ] `shirabe question raise` and `shirabe question pass-up` to a person refuse a
  question with no `asks` declaration, name the missing part, and leave the question's
  history unchanged. Both accept one that declares `none` and has a present ground,
  linked pull request or not. A credential request and an access request that link a
  pull request and declare nothing are accepted. (AC14)
- [ ] A merge question raised straight to a person is refused when it doesn't say
  whether the checks at the pull request's head were read. On a pass-up it's accepted
  and shown as "checks not read", and one that says they weren't read shows that in the
  listing. The owner's prompt and listing show the matter a question declares and what
  it states, the listing under `declares`. (AC14)
- [ ] Both commands refuse a question that declares each of the six decisions with no
  person's matter. The refusal names the lane's manager and says to decide it or hand up
  the step. A question whose prose names a credential but whose declaration is a merge
  with no matter is refused, and so is one that gives a missing credential or access as
  its reason. A merge question raised to a manager or a director is accepted. (AC15)
- [ ] Both commands accept a merge question that names a verified owner answer it would
  reverse, one that states what would change outside the lane, one that states an
  outward-facing action other than the merge or close itself, one for a step the
  authority reading denies the whole chain, one for a step the gate table refuses or for
  any step while that table can't be read, whatever a grant says, one that quotes a
  refusal only a person can lift, one that asks for review of an undispatched manager's
  own pull request, and a pass-up of an unconfirmed result by the director or by the
  live session above it that the manager raised to. (AC15)
- [ ] Both commands refuse a question naming an owner answer that doesn't exist, isn't
  the owner's or is no longer in effect, one that claims scope outside the lane without
  saying what changes, one for a step the chain may take with no refusal quoted or with
  one that needs no person, and a dispatched manager's request for review of its own
  work. (AC15)
- [ ] `pass-up --stuck-ground <ground>` with a tactical decision and no matter is
  accepted when no session is recorded as the manager's dispatcher, the question is a
  worker's, `settle` refuses it, and the named ground is recorded, reserved and not
  `changes-scope`. The listing shows the reason. The prompt says that the recorded
  ground looks wrong, that the worker can't raise the question again, and that no
  tactical decision is asked for. (AC15)
- [ ] The same pass-up is refused from a dispatched manager, for a question the manager
  raised itself, for one with no reserved ground, for one `settle` would accept, and for
  one whose only reserved ground is the scope ground, also when no takeover is recorded.
  (AC15)
- [ ] `need-check.sh` refuses to surface to a person a merge or close request whose
  authority reading shows that the session, or a coordinator one or two levels above,
  may take the step. It accepts one whose reading shows none may, one the gate table
  refuses, one where the only grant that names the step is narrowed by a row in that
  run's record, and one that quotes GitHub's refusal for want of a human review. For a
  session nobody dispatched, it refuses one for a step the settings permit. It accepts
  it once a row in that run takes the step away, when the settings permit the step and
  the gate table refuses it, and when that table can't be read. The read of the table
  for such a session stays inside `need-check.sh`'s present time limit. The refusal
  #2926 adds for a step the parent directed and a workspace gate refused stays beside
  this one, and both hold whichever of the two changes merges first. A step that refusal
  covers goes in the next report and is never accepted here. (AC16)
- [ ] When the reading fails for a denied step with no such refusal quoted,
  `need-check.sh`, `raise` and `pass-up` each refuse and name the session's dispatcher,
  or accept for the person when there is none. Both answers say the reading failed.
  `raise` and `pass-up` still accept a credential request and a question that declares
  no tactical decision while it fails. (AC16)
- [ ] `need-check.sh` refuses a merge request when the stubbed GitHub result for the
  pull request has a failing check, when it has one still running, and when it can't be
  read. Each refusal names the check, or says it couldn't be read. It never refuses for
  this reason when `board-verdict.sh` prints `verified` for the same head. When that
  prints `not-run`, the request about the job still reaches the person, as an access
  request. (AC17)
- [ ] An open merge request, and an open close request, whose recorded need names a step
  a session on the chain may take is left out of the owner's prompt and stays in every
  listing. The session is told to withdraw it if it raised it, or to return it if it
  may. When it may do neither, the request is shown. (AC18)
- [ ] The same request is shown when the reading fails, when the gate table refuses the
  step or can't be read, also for a session nobody dispatched whose settings permit it,
  when no session on the chain may take the step, and when it records any of these: a
  refusal only a person can lift, the stuck-ground reason from a manager nobody
  dispatched, an owner's answer it would reverse, an outward-facing action, a change
  outside the lane, or a review of an undispatched manager's own work or of an
  unconfirmed result. An open question on another subject with no declaration is in the
  prompt. (AC18)
- [ ] A credential request, an access request and a step the gate table denies each
  reach the owner's listing in no more commands than on `main` before the change. (AC19)
- [ ] The question about a held result, which declares `asks: none`, the matter
  `own-review` and the unit since issue 9, is accepted for a person from a manager
  nobody dispatched. It's accepted on a pass-up by the director, and on one by the live
  session above it that the manager raised the question to. It's refused when a
  dispatched manager raises it directly. The one exception is a manager with no live
  session above it on koto's record: its raise to the person is accepted. An engine test
  takes the second pass-up all the way: the director is gone, the manager raises the
  question to the session above it, that session passes it up, and the person's refusal
  releases the unit. (AC23)
- [ ] The check reads the chain itself. A session above the manager counts as gone only
  when it, the newest run that superseded it and the run that carried it have all ended.
  One that can't be read isn't taken for gone. Tests cover the manager's raise to the
  person refused with a superseded director whose successor is live and nobody above
  them, refused with a session above that can't be read, and accepted with all of them
  ended. (AC23)
- [ ] An engine test escalates a worker's question that declares nothing from a
  coordinator nobody dispatched to a person, with the declaration given on the command,
  and the pass-up lands. Without one the pass-up is refused, the entry isn't escalated
  and the missing part is named.
- [ ] Where the content and the pass-ups declare different matters, one that passes in
  any of them counts. `shirabe question check` prints the verdict `raise` would reach
  for the same content and writes nothing. (AC15)
- [ ] Before it withdraws anything, `retire-batch.sh` runs `shirabe question check` on
  each question it would carry, as it would be raised: with what its pass-ups declared,
  to the owner, from the old batch. When one would be refused, it exits non-zero, names
  that question and withdraws none. The batch and every question still open stay as they
  were. A test covers a question passed up with `--stuck-ground` and one whose stated
  matter no longer passes.

**Validation**: `cargo test -p shirabe` for the unit tests in `question/` and the suites
`question_content`, `question_pass_up`, `question_render`, `question_settle` and
`question_cli`, with every other suite issue 9 lists still passing;
`skills/coordinate/scripts/need-check_test.sh`, with no case that expected a refusal of
a step now expecting permission, removed or disabled; `need-raise_engine_test.sh`,
`question-ladder_engine_test.sh`, `state-decision_test.sh`, `origin-hold_test.sh`,
`skills/execute/scripts/retire-stalled_test.sh`, the decide-first suites under
`skills/work-on/scripts/`, `skills/execute/scripts/` and `skills/scope/scripts/`,
`coordinate-template-structure_engine_test.sh` and `board-verdict_test.sh` beside it;
`skills/pending/scripts/pending_test.sh`; `scripts/question-commands_test.sh`;
`scripts/check-template-compat.sh`; and `scripts/check-skill.sh --changed <skill>` for
each skill it changes. Every suite that runs koto sources
`scripts/lib/koto-test-guard.sh`, which keeps it off the caller's koto store and bucket.
Hosted CI runs the rest, macOS included.

**Dependencies**: Issue 9, Issue 6

**Type**: code

**Complexity**: critical

**Files**: `skills/coordinate/scripts/need-check.sh`,
`skills/coordinate/scripts/need-check_test.sh`,
`skills/coordinate/scripts/need-raise_engine_test.sh`,
`skills/coordinate/scripts/state-decision_test.sh`,
`skills/coordinate/scripts/origin-hold.sh`,
`skills/coordinate/scripts/origin-hold_test.sh`,
`skills/coordinate/scripts/question-ladder_engine_test.sh`,
`skills/coordinate/requires.tsv`, `skills/coordinate/koto-templates/coordinate.md`
(`surface_check`, `origin_hold`),
`skills/coordinate/koto-templates/coordinate.compat.json` (regenerated after `main` is
taken in), `skills/coordinate/references/loop.md`, `crates/shirabe/src/question/mod.rs`,
`crates/shirabe/src/question/ladder.rs`, `crates/shirabe/src/question/render.rs`,
`crates/shirabe/src/question/content.rs`, `crates/shirabe/src/question/tactical.rs`,
`crates/shirabe/src/question/authority.rs`, `crates/shirabe/tests/question_content.rs`,
`crates/shirabe/tests/question_pass_up.rs`, `crates/shirabe/tests/question_render.rs`,
`crates/shirabe/tests/question_settle.rs`, `crates/shirabe/tests/question_cli.rs`,
`skills/execute/scripts/retire-batch.sh`, `skills/execute/requires.tsv` (it declares
`shirabe question check`, which `retire-batch.sh` now calls),
`skills/execute/scripts/retire-stalled_test.sh`, `skills/pending/SKILL.md`,
`skills/pending/requires.tsv`, `references/question-procedure.md`,
`docs/guides/question-commands.md`

### Issue 6: fix(coordinate): a result that can't be tied to its worker holds its own unit and a merge closes it

**Repo**: tsukumogami/shirabe

**Group**: held-results

**Goal**: A coordinator keeps landing its other units while one result can't be tied to
its worker, and nobody is asked about a unit whose pull request GitHub shows merged.
When a person does accept a held result, it's processed for its own unit. That last part
is [#2971](https://github.com/tsukumogami/shirabe/issues/2971), which is fixed ahead of
this issue for the hold as it is today. This issue keeps it true once each unit has its
own record. A better way to tie a result to its worker is
[#2912](https://github.com/tsukumogami/shirabe/issues/2912)'s work, and this issue
covers only what happens when that can't be done.

**Acceptance Criteria**:

- [ ] `origin_hold` writes the unit's status, its leg when it came on one, the report's
  text and source, the time and the identity of every question about it to
  `record/held-results` under the unit's topic, then returns to `wait`. With one unit
  held, a second unit's ready pull request lands in the same run (AC22).
- [ ] At each look for reports with a held unit not yet read, `wait` takes a new event,
  `held`. `resume-route.sh` gives it exit code 32, and `resume_read` sends it to a new
  state, `held_read`, whose action `origin-hold.sh read` reads the held unit read
  longest ago. Every held unit is read once in a look before the run waits again (AC21,
  AC22).
- [ ] `held_read` has one edge per outcome: merged goes where the `merged` event goes
  today, accepted goes to `take_report` with the entry's topic, leg, text and source
  set, refused goes to `leg_spent` with `report_topic` set and the worker's report
  cleared, ask goes to `origin_hold` with the unit to ask about, and anything else goes
  back to `wait` with the time of the read stored. An engine test takes each edge, and
  takes the merged one on through `record` to the state after it. On `ask`,
  `origin-hold.sh enter` raises the question for the unit the edge names and doesn't
  pick one from `report_source`, `report_topic` or `wait_target`. A test has another
  worker's report in those keys and finds the question about the held unit.
- [ ] On `merged`, `held_read` hands over the unit and every pull request that belongs
  to it, and `merged-facts.sh` takes them from what that state sealed on this visit. It
  checks each one, and the unit goes on as merged only when all are. A holding with no
  pull request link isn't refused on this path, so a unit matched only by its branch
  closes. A `merged` event from `wait` is read as before (AC20).
- [ ] `record` gets the unit, its repository, and each pull request with its merged head
  from what `merged-facts.sh` sealed on this path. `state-confirm.sh` doesn't look for
  the unit in the latest arrival and doesn't refuse a holding with no link. For a merge
  recorded as `unconfirmed` it confirms only when there is a Side effects row for every
  one of those pull requests. Tests cover a unit matched only by its branch, a unit with
  two merged pull requests and one of the two rows missing, and another worker's arrival
  later in the log than the held unit's. A merge that came from `wait` is confirmed as
  before (AC20).
- [ ] `wait-target.sh select` passes over a held unit's leg and names it as held, and
  still picks another unit's leg.
- [ ] `record/held-results` is a new key, apart from the merge holds in `record/holds`,
  which stay unchanged. It isn't a section of the record. A takeover and a carry both
  keep it, and a test covers each.
- [ ] When a new held result replaces a unit's entry, the manager's run first withdraws
  each open question the old entry names, and no other, with a reason that names the new
  result. Then it writes the new entry. When a withdrawal fails, the old entry stays,
  the new result's text and source are kept until the new entry is written, and the next
  look tries again.
- [ ] The same leg read again leaves the entry and its question as they are. A message
  is held only when this host's store doesn't hold the leg's request, where
  `report-source.sh` exits 5. In that case a message with the same text also leaves them
  as they are, but only while the holding is on the same leg and the entry's answer
  hasn't been acted on. After a re-dispatch, or once an answer was acted on, a message
  held this way is always a new result. A test on a host without either leg's request
  accepts a held message, sends the unit out again on a new leg, sends the same text
  again, and finds it held with a new question.
- [ ] On a host that holds the leg's request, a message never starts or replaces an
  entry. `report-source.sh` still exits 1 for an open leg and 4 for a spent one, and
  each is handled as before the change.
- [ ] A run whose older record has `origin_hold` and `origin_question` set, with
  `origin_hold.answer` empty, is read as one held unit, with its status, its question
  and the report text in `worker_report` kept. One whose `origin_hold.answer` is set was
  settled and isn't held again. A test covers a settled hold with a takeover and
  without.
- [ ] A takeover of such a run keeps the hold. `coordinate-open.sh` carries
  `origin_hold`, `origin_question`, `worker_report`, `report_source` and `report_topic`,
  and a takeover test shows the new run holding the same unit with the same question and
  text. A run without those keys is taken over as before.
- [ ] With GitHub showing the unit's pull request merged, the unit closes and no question
  is raised: once with the link in the unit's record before the result arrived, and once
  with only the head matching the branch recorded at dispatch, in the unit's own
  repository. The record keeps the result marked unconfirmed, and the unit's evidence
  names the merge and not the result (AC20).
- [ ] The unit doesn't close when only the unconfirmed result names the pull request, when
  the head is a fork's, when the record didn't name the pull request and its head is
  another branch than the one dispatched, or when one of the unit's two pull requests is
  still open (AC20).
- [ ] The unit doesn't close when one of its pull requests was closed without merging, or
  was merged before the unit's current dispatch.
- [ ] When the merge is seen after the director passed the result up, and again after a
  person had it, the unit closes and the open question is withdrawn with a reason that
  names the merge (AC20).
- [ ] When the merge is seen after a person, or the director, refused the result and
  before the refusal is acted on, the unit closes on the merge and the record keeps the
  refusal. Once the refusal was acted on, the unit goes out again and a merge from
  before that dispatch closes nothing (AC20).
- [ ] With GitHub stubbed to fail, the unit stays held and no question is raised. The next
  look for reports reads GitHub again, and each report the manager sends names the unit
  and how long it has been held (AC21).
- [ ] With the pull request open, with none, and with one closed without merging, a
  dispatched manager sends one question about the held result to its director and raises
  nothing to the owner. A manager nobody dispatched raises it to the person who started it
  (AC23).
- [ ] The director's refusal releases the unit for a new attempt. Its pass-up reaches
  the owner with the director's reading attached. A verified person's refusal or accept
  is taken as today (AC23).
- [ ] A `refuse` settled by the manager itself, or by any session other than the one
  that dispatched it or one koto's takeover record shows superseded that one, with no
  verified person's answer behind it, reads as no answer, and the unit stays held. The
  superseded run has to be the coordinate run that dispatched the manager, the one its
  dispatched-by link names. When the link names an anchor, that run can be told only if
  the anchor held a single coordinate run. A successor of another run under the same
  anchor doesn't count, and neither does one when koto's record can't tell which run
  dispatched the manager.
- [ ] Engine tests replace the manager's director in three ways, against the koto CI
  installs. With a takeover on koto's record, the new run's `refuse` releases the unit
  and its `accept` is refused. This runs with the new run on the replaced run's anchor,
  on another anchor and on none. When the question waits on the old anchor and the new
  run is outside it, the `refuse` is taken only with one newest successor and with the
  old anchor closed or its other runs ended, and a case for each shows the refusal
  otherwise. With no takeover on record and the new run outside the dispatcher's anchor,
  the `refuse` is refused, nothing is written and the unit stays held. The same holds
  for a session that only claims it took over, in a message or in its own context. If
  koto answers otherwise, the work stops and the design is corrected first (AC23).
- [ ] The settle step gives the answer under the name the question waits on, read from
  koto's history: the session's anchor or its run when it's one of those, and its run
  otherwise. An engine test, with a real koto and no stand-in, covers a question
  addressed to the anchor and one addressed to the run, for the original director and
  for a successor on the same anchor. Given the wrong name, `settle` exits non-zero,
  writes nothing, names the one the question waits on and prints the command with it.
  When the question waits on another session, it says so and prints no command to run
  (AC23).
- [ ] Engine tests show who releases a held unit after a replacement with no takeover on
  record. In the first case the session the question waits on passes it up, and a
  verified person's refusal releases the unit. In the second that session is gone: the
  manager withdraws the question and raises it to a live session above it, which passes
  it up, and the person's refusal releases the unit. That case runs three times: with
  the gone session recorded by its run's name and cancelled, where `raise` finds the
  next one itself; with it ended and still named; and with it recorded as an anchor that
  is closed. In the last two the manager gives `--to`. In a third case, separate from
  those runs, koto shows no live session above the manager, which raises the question to
  the person. The manager's own refuse and accept still don't count there. If any case
  doesn't work, the work stops and the design is corrected first (AC23).
- [ ] The workflow text tells the manager to raise without `--to` first, and to pick a
  session by hand only when `raise` refuses or names one that has ended, whose question
  it withdraws first. No command checks a session picked by hand, so the text says how:
  follow `koto session origin` upward from its own run and take the first session that
  isn't gone, or the live run that took its place. A session above counts as gone only
  when it, the newest run that superseded it and the run that carried it have all ended,
  and one koto can't read isn't taken for gone. The manager raises to the person only
  when every session above is gone (AC23).
- [ ] An accept by the manager and one by the director are refused. `shirabe question
  settle` exits non-zero, writes nothing and says to pass the question up when an
  `accept` rests on no owner answer, or on an owner answer about anything but this same
  held result, an earlier one of the same unit included. A test accepts a unit's first
  held result, sends the unit out on a new leg, and finds the first accept refused for
  the second result. A settle that rests on a verified person's `accept` of this held
  result is taken (AC23).
- [ ] An `accept` written through koto directly, without that basis, is read by
  `origin-hold.sh` as no answer, and the unit stays held.
- [ ] `settle` takes a question for a held-result one when an entry of
  `record/held-results` in the run that raised it, or in the run koto records as having
  taken that one over, names it, or when `origin_question` does on an older record. A
  question with the label `leg result origin` and no such entry that can be read has its
  `accept` refused. A test settles an ordinary question that has an option called
  `accept` and finds it taken as today. None of this reads the matter `own-review`.
- [ ] After a valid accept, `take_report` runs with the topic, leg and report text from
  the unit's `record/held-results` entry, also when another worker's report has replaced
  `worker_report` since. `report_source` and the leg that `report-source.sh` checks come
  from the entry too, and `coord-log.sh unit` uses those before it looks at who reported
  last. The tests that came with the fix of #2971 still pass. The result is classified
  for its own unit when the log already holds another worker's progress message, when it
  holds another worker's report, and when the accepted result itself came by message
  (AC24).
- [ ] `origin-hold.sh` sends no `asks` in this issue, since an older binary would refuse
  the question and nobody would be asked. Issue 9 adds the declaration. If issue 4 has
  merged, a return of the question is refused by the entry that names it and by its
  label.

**Validation**: `skills/coordinate/scripts/origin-hold_test.sh`, `coord-log_test.sh`,
`merged-facts_test.sh`, `state-confirm_test.sh`, `report-facts_test.sh`,
`resume-route_test.sh`, `wait-target_test.sh`, `reconcile-report_test.sh`,
`coordinate-takeover_engine_test.sh`, `dispatch-worker_test.sh`,
`rule-coverage_test.sh`, `coordinate-template-structure_engine_test.sh` and
`dispatch-path_engine_test.sh`, `scripts/template-waits_engine_test.sh`, which today
expects the run to stop at `origin_hold`, and the Rust suite
`crates/shirabe/tests/question_settle.rs`. A new engine suite drives a real run through
the hold, the merge, the refusal and the accept. Every suite that runs koto sources
`scripts/lib/koto-test-guard.sh`, which keeps it off the caller's koto store and bucket.
Run `scripts/check-template-waits.sh` and `scripts/check-template-compat.sh`;
`coordinate.compat.json` is regenerated after `main` is taken in. Hosted CI runs the
rest, macOS included.

**Dependencies**: Issue 2

**Type**: code

**Complexity**: critical

**Files**: `skills/coordinate/koto-templates/coordinate.md` (`origin_hold`, `wait`,
`resume_read`, `held_read`, `merged_facts`, `record`, `leg_pick`, `leg_spent`,
`take_report`), `skills/coordinate/scripts/resume-route.sh`,
`skills/coordinate/scripts/resume-route_test.sh`,
`skills/coordinate/scripts/wait-target.sh`,
`skills/coordinate/scripts/wait-target_test.sh`,
`skills/coordinate/scripts/coordinate-open.sh`,
`skills/coordinate/scripts/coordinate-takeover_engine_test.sh`,
`skills/coordinate/scripts/dispatch-path_engine_test.sh`,
`skills/coordinate/scripts/reconcile-pass.sh`,
`skills/coordinate/scripts/reconcile-report.sh`,
`skills/coordinate/scripts/reconcile-report_test.sh`,
`skills/coordinate/check-skill.tsv`, `skills/coordinate/requires.tsv`,
`skills/coordinate/evals/evals.json`,
`skills/coordinate/koto-templates/coordinate.mermaid.md`,
`skills/coordinate/koto-templates/coordinate.compat.json`,
`skills/coordinate/scripts/origin-hold.sh`, `skills/coordinate/scripts/coord-log.sh`,
`skills/coordinate/scripts/merged-facts.sh`,
`skills/coordinate/scripts/merged-facts_test.sh`,
`skills/coordinate/scripts/state-confirm.sh`,
`skills/coordinate/scripts/state-confirm_test.sh`,
`skills/coordinate/scripts/report-facts.sh`,
`skills/coordinate/scripts/state-write-core.sh`,
`skills/coordinate/scripts/coordinate-template-structure_engine_test.sh`,
`skills/coordinate/scripts/report-source.sh` (it reads the present `origin_hold` key),
`skills/coordinate/references/state-keys.md`,
`skills/coordinate/scripts/origin-hold_test.sh`,
`skills/coordinate/scripts/coord-log_test.sh`,
`skills/coordinate/scripts/report-facts_test.sh`,
`skills/coordinate/scripts/testdata/rule-coverage.tsv`, a new engine suite under
`skills/coordinate/scripts/`, then `references/template-waits.tsv`,
`scripts/template-waits_engine_test.sh`, `crates/shirabe/src/question/ladder.rs`,
`crates/shirabe/tests/question_settle.rs`, `docs/guides/question-commands.md`

### Issue 7: feat(question): a manager settles a scope question about its own brief and a wider one is refused

**Repo**: tsukumogami/shirabe

**Group**: scoped-settle

**Goal**: A manager answers its own worker's scope question in its own name when the
change stays inside its lane, with no false attempt and no withdrawal. A change that
reaches outside is still refused to it, and the refusal says who reads it next.

**Acceptance Criteria**:

- [ ] `shirabe question settle <identity> --in <session> --inside-lane <unit> --touches
  <text>`, with the usual answer, settles a worker's `changes-scope` question that waits
  on this manager and names a unit `record/holdings` shows that worker holding. koto
  records the manager as the decider, and there's no undecided attempt by the manager and
  no withdrawal (AC25).
- [ ] The record keeps the worker's ground by its entry, the unit and what the change
  touches. The settle's reason begins `inside lane:`, so a later read doesn't take it for
  a ground (AC25).
- [ ] These settle the same way: a change to the brief the manager wrote, a deviation from
  a plan step's wording inside that step's files, a worker dispatched under the manager's
  anchor when koto's record joins it to the run, and a question raised before the change
  whose `waiting` entry names the unit (AC25).
- [ ] The settle is refused when the question doesn't wait on this session, when the
  session didn't dispatch the raiser, and when the raiser was dispatched under an anchor
  koto's record doesn't join to the manager's run (AC26).
- [ ] It's refused when any second ground is recorded on the chain, `outside-scope`
  included, and when an entry can't be read or can't be tied to this session. Every entry
  is read, not only the first one with a ground (AC26).
- [ ] It's refused when a session on the chain declared that the change reaches outside
  the lane. That refusal names the manager's reviewer as the next reader: its director, or
  the person who started a manager nobody dispatched (AC26).
- [ ] It's refused when the question names no unit, or names one the manager's record
  doesn't show the raiser holding, and the refusal says so. It's refused when `--touches`
  is missing (AC26).
- [ ] Each refusal exits non-zero, leaves the question's history unchanged, names the
  condition that failed, and names both routes for a question inside the lane: the
  raiser corrects the ground, or the manager withdraws it as moot (AC26).
- [ ] `docs/guides/question-commands.md` gives `changes-scope` the meaning the question
  procedure gives it, and says that a deviation from a plan step's wording inside that
  step's files isn't one.
- [ ] Without the two new options, `settle` still refuses a `changes-scope` question,
  and with or without them it refuses `reserved-step`, `contradicts-answer` and
  `outward-facing`.
- [ ] After a takeover koto recorded, the new manager settles a `changes-scope` question
  whose ground was recorded by a worker of the replaced manager, when the other
  conditions hold (AC27).
- [ ] The scoped settle keeps what #2990 gave the plain one, and doesn't redo it. It
  doesn't take over that settle's one exception: a ground recorded by a session above
  the settling one that is still in place, which the plain settle leaves to koto,
  refuses the scoped settle. After a recorded takeover each of the other three reserved
  grounds is refused with the refusal the replaced manager gets, a ground recorded off
  the settling session's chain is refused with its entry named, and a question with no
  reserved ground is settled (AC27).
- [ ] A dispatched manager with no recorded takeover is refused, also after it links the
  worker to itself, and the refusal names its director. The director then closes that
  question as moot, citing the manager's recorded decision. With the director off the
  raiser's chain its close is refused, and one by a coordinator on that chain, citing the
  same entry, is accepted (AC27).
- [ ] `references/question-procedure.md` limits that close to a question wholly inside
  the manager's lane whose only reserved ground is `changes-scope`, and says one that
  reaches outside stays open for the director to decide or take up. It says a manager
  nobody dispatched sends its stuck scope question to nobody (AC27).
- [ ] In a coordinate run, the settle step gives the manager the scoped form for a scope
  question inside its lane, and the entry then settles from koto's record with the
  manager as the decider.

**Validation**: the Rust suites `crates/shirabe/tests/question_settle.rs` and
`question_slow_reads.rs`, and under `skills/coordinate/scripts/`:
`state-decision_test.sh`, `question-ladder_engine_test.sh`,
`decisions-replay_engine_test.sh` and `coordinate-takeover_engine_test.sh`. New test
cases go in `question_settle.rs`, `state-decision_test.sh` and
`question-ladder_engine_test.sh`. Every suite that runs koto sources
`scripts/lib/koto-test-guard.sh`, which keeps it off the caller's koto store and bucket.
Run `scripts/check-template-compat.sh`; `coordinate.compat.json` is regenerated after
`main` is taken in. Hosted CI runs the rest, macOS included.

**Dependencies**: Issue 4

**Fixes**: tsukumogami/shirabe#2501

**Type**: code

**Complexity**: critical

**Files**: `skills/coordinate/koto-templates/coordinate.md` (`decision_verdict`, its
settle text), `skills/coordinate/koto-templates/coordinate.compat.json`,
`skills/coordinate/scripts/state-decision.sh`, `skills/coordinate/requires.tsv`,
`skills/coordinate/scripts/state-decision_test.sh`,
`skills/coordinate/scripts/question-ladder_engine_test.sh`, then
`references/question-procedure.md`, `crates/shirabe/src/question/mod.rs`,
`crates/shirabe/src/question/ladder.rs`, `crates/shirabe/tests/question_settle.rs`,
`docs/guides/question-commands.md`

### Issue 8: feat(coordinate): a refused step gets one answer and no workflow text sends a lane decision up

**Repo**: tsukumogami/shirabe

**Group**: workflow-text

**Goal**: A coordinator handed a step the gate refused someone below it is told to take
it once, pass it up or send it back. A manager reading any workflow text finds itself
named as the one who decides its lane, and its verdict pull request goes to its real
approver.

**Acceptance Criteria**:

- [ ] Given a worker's refused merge and a live grant that names that step for that
  repository, `refused-step.sh` prints `take`. The coordinator takes the step once,
  through its own gate and with no administrator or bypass option, and its next report
  quotes the worker's refusal. (AC28)
- [ ] It prints `up`, and the step goes up with the refusal quoted and isn't tried
  again, with no grant, a grant that a narrowing row in this run's record takes the step
  out of, a grant for another repository, a grant for another step, a grant withdrawn
  since the start, a reading that fails, and its own attempt refused. A refusal only a
  person can lift prints `up` too, a step the gate table refuses and any of its
  operations while it can't be read included, even when the grant names the step. (AC28)
- [ ] The step goes up to the coordinator's dispatcher. A coordinator nobody dispatched
  is read as `posture-read.sh` reads it today: `take` for a step the settings permit,
  and `up` once a narrowing row in its run takes the step away. The gate table is read
  for it as issue 4 reads it, so a step the settings permit and the table refuses prints
  `up`, and so does any step while the table can't be read. It sends its own refused
  step to the person who started it, and `need-check.sh` accepts it. A step that reaches
  a person this way is declared as a denied step. Where #2926's rule covers the step,
  because the parent directed it and a workspace gate refused it, the refusal goes in
  the next report, to the person when the session has no parent session, and no question
  is raised. (AC28)
- [ ] A step handed up in a report for want of authority is taken at the head the manager
  decided on, without deciding again. When the head has moved or a check isn't passing,
  `refused-step.sh` prints `back` and the step returns to the manager. (AC28)
- [ ] The refused-step rule, with its ban on trying another way and on handing the step
  to another session at the same level, appears once in `references/brief-template.md`
  and once in `references/loop.md`. (AC29)
- [ ] `render-brief_test.sh` finds the worker's half in a worker brief: report the
  refusal quoted, don't retry it, don't ask another session. (AC29)
- [ ] `milestone_verdict` and `milestone_reopen` name the director as approver for a
  dispatched manager and the person who started it otherwise, and say the author never
  approves. (AC30)
- [ ] With an approval at the current head and the merge grant, the manager is told to
  merge at that head without asking again. With a moved head, or with only the author's
  own approval, it's told to get a new approval. Without the grant it's told to hand up
  the step. (AC30)
- [ ] `manager-role_test.sh` holds one phrase for each of three rules and finds it in
  `references/loop.md`: a manager no session dispatched reports to the person who started
  it, a manager's review of a worker's pull request checks fit with the roadmap item and
  the lane's other work, and a manager tears down each finished worker. (AC31)
- [ ] A start whose authority reading succeeds never reaches `posture_ask`, the step
  that asks about merge and close. A start whose reading fails does, and asks as it does
  today. (AC31)
- [ ] A suite holds a list of phrases, taken from the text on `main` before the change,
  that send one of the six decisions above the manager. It has at least "Review comes
  before every merge", "A merge you may not take goes up with your own reading", "such as
  a merge your posture denies you" and "dispatch nothing new until the human has worked
  through the merge-order table". It fails when any of them is left in
  `references/loop.md`, `references/state-keys.md`, `koto-templates/coordinate.md`,
  `scripts/coordinate-open.wording.tsv` or `docs/guides/question-commands.md`. (AC3)
- [ ] The same suite holds, for each of those five files, a phrase that names the manager
  as the one who decides, and fails when one is missing. The guidance shown to a run
  resumed on an older template is read this way through `coordinate-open.wording.tsv`.
  (AC3)
- [ ] This change lands last. A read of those five files, beyond the listed phrases,
  finds no text that still sends one of the six decisions above the manager. A phrase it
  does find is reworded and added to the suite's first list. (AC3)

**Validation**: a new suite, `skills/coordinate/scripts/refused-step_test.sh`; a new
suite for the two phrase lists, `skills/coordinate/scripts/lane-decision-text_test.sh`;
new test cases in `render-brief_test.sh`, `manager-role_test.sh`,
`milestone-verdict_engine_test.sh` and `coordinate_1_engine_test.sh`; then
`need-check_test.sh`, `posture-read_test.sh` and `land-merge_test.sh`, with no case that
expected a refusal of a step now expecting permission, removed or disabled;
`roadmap-held_test.sh`, `rule-coverage_test.sh`,
`coordinate-open-guidance_engine_test.sh` and
`coordinate-template-structure_engine_test.sh`; `scripts/check-template-compat.sh`; and
`scripts/check-skill.sh --changed coordinate`. Every suite that runs koto sources
`scripts/lib/koto-test-guard.sh`, which keeps it off the caller's koto store and bucket.
Hosted CI runs the rest, macOS included.

**Dependencies**: Issue 5, Issue 6, Issue 7

**Fixes**: tsukumogami/shirabe#2956, tsukumogami/shirabe#2977

**Type**: code

**Complexity**: testable

**Files**: `skills/coordinate/koto-templates/coordinate.md` (`pick`, `decision_verdict`,
`decision_raise`, `land`, `milestone_verdict`, `milestone_reopen`, `posture_ask`,
`roadmap_close_step`), `skills/coordinate/scripts/refused-step.sh` (new),
`skills/coordinate/scripts/coordinate-open.wording.tsv`,
`skills/coordinate/scripts/land-merge.sh`,
`skills/coordinate/scripts/merge-order-entry.sh`,
`skills/coordinate/scripts/roadmap-held.sh`,
`skills/coordinate/scripts/render-brief.sh`, `skills/coordinate/references/loop.md`,
`skills/coordinate/references/brief-template.md`,
`skills/coordinate/references/state-keys.md`,
`skills/coordinate/koto-templates/coordinate.compat.json` (regenerated after `main` is
taken in), `skills/coordinate/check-skill.tsv`,
`skills/coordinate/scripts/testdata/rule-coverage.tsv`,
`skills/coordinate/scripts/refused-step_test.sh` (new),
`skills/coordinate/scripts/lane-decision-text_test.sh` (new),
`scripts/bash-floor/coordinate.list` (it gains both new suites, so they run on macOS),
`skills/coordinate/scripts/render-brief_test.sh`,
`skills/coordinate/scripts/manager-role_test.sh`,
`skills/coordinate/scripts/milestone-verdict_engine_test.sh`,
`skills/coordinate/scripts/coordinate_1_engine_test.sh`,
`docs/guides/question-commands.md`

### Issue 9: feat(question): every script and skill that asks a person says what it asks

**Repo**: tsukumogami/shirabe

**Group**: declarations-written

**Goal**: A person reading a question sees which decision it asks for, or that it asks
for none, and why it came to them, whichever script or skill raised it. Nothing is
refused for want of a declaration yet, so issue 5 can turn the refusals on without
catching an asker that hasn't been changed. It waits for a published release that holds
issue 4, because an older binary refuses `asks` as an unknown key. It follows issue 6
too, whose question about a held result it gives a declaration. It has the last number
and merges before issue 5, so that the other issues keep the numbers they're already
known by.

**Acceptance Criteria**:

- [ ] `shirabe question pass-up` takes `--asks`, `--matter`, `--states`, `--refusal` and
  `--checks`, and stores what was given as one `declares:` part of its reason. Free text
  that contains `;` or imitates that part adds no declaration and no ground. A pass-up
  with none of them is accepted as before, and so is a `raise` with no `asks`: this issue
  refuses nothing that is accepted today, apart from a value outside the listed ones.
- [ ] Once the content or any pass-up declares one of the six, a later `none` or a
  missing `--asks` doesn't remove it. In the listing, `declares` stays one object that
  holds what the question's own content declares. A pass-up with a different declaration
  is added beside it in `passed_up_declares`, a list whose entries each name the session
  that passed the question up. `passed_up` stays true or false as today.
- [ ] `need-raise.sh` fills in a denied step's declaration from what `need-check.sh`
  already verified. The number of commands it takes to reach the person is the same as on
  `main` before the change. (AC19)
- [ ] `state-decision.sh --escalate` takes the declaration options and passes them to
  `pass-up`, for queued entries too, and `decision_verdict` says when to give them. The
  script never fills in a declaration.
- [ ] The question `origin-hold.sh` raises about a held result, to the director or to a
  person, declares `asks: none` with the matter `own-review`, and names the unit.
  `raise` accepts it, and a return of it is still refused. A held result's question from
  before this change is still read as one.
- [ ] A teardown, transition or host need raised by `need-raise.sh` declares `asks:
  none`, and reaches the person in no more commands than on `main` before the change,
  also when the authority reading fails.
- [ ] `shirabe question provisional --review` stores `asks: none`, and its question
  still reaches the owner. This covers only the review of a decision already recorded as
  provisional, and never carries an undecided question.
- [ ] When `/execute` retires a stalled batch, each open question it carries keeps what
  its content and its pass-ups declared. One opened before this change, with no
  declaration, is raised again with `asks: none`, and the carry completes. The carry
  also keeps every reserved ground recorded on the question's attempts and pass-ups, so
  a return refused before it is refused after it. A merge question with no `checks` is
  carried as `not-read`.
- [ ] `/decision` writes `asks` in `question.json`: one of the six when the question
  asks for one, and otherwise `none`. `check-undecided.sh` refuses a file without it.
  `/design` and `/explore` raise that file unchanged. An undecided question from a run
  of each that nobody dispatched reaches the owner.
- [ ] Step 4 of `references/question-procedure.md` names `asks` among the parts of a
  question's content, for the skills that write their own: `/execute`, `/scope` and
  `/work-on`. The question fixtures in their suites declare it. A worker's brief says
  that a `reserved-step` need declares `asks`, and one that does, for a step the reading
  denies the whole chain, reaches the owner.
- [ ] Every directive in the coordinate template that has a session raise or pass up a
  question to a person names the declaration options, and so do the `pending` skill's
  `pass-up` line and "A Rule the Owner Types" in `skills/coordinate/references/loop.md`,
  whose question declares `asks: none`.

**Validation**: `cargo test -p shirabe` for the unit tests in `question/` and for every
suite that puts a question to a person, listed under Files;
`skills/coordinate/scripts/need-raise_engine_test.sh`, `state-decision_test.sh`,
`origin-hold_test.sh`, `question-ladder_engine_test.sh`, `render-brief_test.sh` and
`coordinate-template-structure_engine_test.sh`;
`skills/execute/scripts/retire-stalled_test.sh`;
`skills/decision/scripts/check-undecided_test.sh` and `undecided-result_test.sh`; the
decide-first suites under `skills/work-on/scripts/`, `skills/execute/scripts/` and
`skills/scope/scripts/`; `skills/pending/scripts/pending_test.sh` and
`question-lifecycle_engine_test.sh`; `scripts/question-commands_test.sh`;
`scripts/check-template-compat.sh`; and `scripts/check-skill.sh --changed <skill>` for
each skill it changes. Every suite that runs koto sources
`scripts/lib/koto-test-guard.sh`, which keeps it off the caller's koto store and bucket.
Hosted CI runs the rest, macOS included.

**Dependencies**: Issue 4, Issue 6

**Type**: code

**Complexity**: testable

**Files**: `skills/coordinate/koto-templates/coordinate.md` (`surface`,
`decision_verdict`, `finding_open`, `finding_ask`),
`skills/coordinate/koto-templates/coordinate.compat.json` (regenerated after `main` is
taken in), `skills/coordinate/scripts/need-raise.sh`,
`skills/coordinate/scripts/need-raise_engine_test.sh`,
`skills/coordinate/scripts/state-decision.sh`,
`skills/coordinate/scripts/state-decision_test.sh`,
`skills/coordinate/scripts/origin-hold.sh`,
`skills/coordinate/scripts/origin-hold_test.sh`,
`skills/coordinate/scripts/question-ladder_engine_test.sh`,
`skills/coordinate/scripts/testdata/engine-questions.sh`,
`skills/coordinate/scripts/render-brief.sh`,
`skills/coordinate/scripts/render-brief_test.sh`,
`skills/coordinate/scripts/testdata/brief-golden/`,
`skills/coordinate/references/brief-template.md`,
`skills/coordinate/references/loop.md`, `skills/coordinate/requires.tsv`,
`crates/shirabe/src/question/mod.rs`, `crates/shirabe/src/question/content.rs`,
`crates/shirabe/src/question/provisional.rs`, then under `crates/shirabe/tests/` the
suites that ask `person:owner`: `question_about.rs`, `question_cli.rs`,
`question_content.rs`, `question_fleet.rs`, `question_partial.rs`,
`question_pass_up.rs`, `question_pending_anchor.rs`, `question_provisional.rs`,
`question_raise_carried.rs`, `question_render.rs`, `question_session.rs`,
`question_settle.rs`, `question_slow_reads.rs`, `question_successor_lane.rs` and
`question_typed_answer.rs`; `skills/execute/scripts/retire-batch.sh`,
`skills/execute/scripts/retire-stalled_test.sh`,
`skills/decision/references/phases/phase-6-synthesis.md`,
`skills/decision/scripts/check-undecided.sh`,
`skills/decision/scripts/check-undecided_test.sh`, `skills/decision/scripts/testdata/`,
`skills/design/references/phases/phase-2-execution.md`,
`skills/explore/references/phases/phase-5-produce-decision.md`,
`references/decision-report-format.md`,
`skills/work-on/scripts/fixtures/decide-first/testlib.sh`, `skills/pending/SKILL.md`,
`skills/pending/requires.tsv`,
`skills/pending/scripts/question-lifecycle_engine_test.sh`,
`references/question-procedure.md`, `docs/guides/question-commands.md`. The coordinate
engine suites that ask `person:owner` take their questions from `engine-questions.sh` or
declare them in place.

### Gate: load-survival-first-issues

**Before**: Issue 2, Issue 4, Issue 5, Issue 6, Issue 7, Issue 8, Issue 9

**Condition**: issue 1 of the plan in tsukumogami/shirabe#2901 (a script cut part way finishes its work when it is run again) and issue 2 (a unit's path makes each outside read once) have both merged to main, or that plan has been withdrawn. The pull request #2901 itself merges last and isn't waited for.

### Gate: readers-released

**After**: Issue 2, Issue 3

**Before**: Issue 4

**Condition**: a published shirabe release contains both issue 2 and issue 3. Merging them isn't enough.

### Gate: return-released

**After**: Issue 4

**Before**: Issue 9

**Condition**: a published shirabe release contains issue 4. An older binary refuses `asks` as an unknown key, so an asker that declares would fail on it. The gate readers-released can't cover this: it's met before issue 4 exists.

### Gate: askers-released

**After**: Issue 9

**Before**: Issue 5

**Condition**: a published shirabe release contains issue 9. Merging it isn't enough.

### Gate: accepted-result-fixed

**Before**: Issue 6

**Condition**: the fix of tsukumogami/shirabe#2971 has merged to main.

## Dependency Graph

```mermaid
graph TD
    G0{{"#2901's first issues merged"}}
    G1{{"issues 2 and 3 in a release"}}
    G2{{"#2971 fixed"}}
    G3{{"issue 4 in a release"}}
    G4{{"issue 9 in a release"}}
    subgraph wording["wording"]
        I1["1: the rule, in text"]
    end
    subgraph moot_fix["moot-fix"]
        I2["2: a moot close is recorded"]
    end
    subgraph declaration_readers["declaration-readers"]
        I3["3: declarations can be read"]
    end
    subgraph return["return"]
        I4["4: a director returns a question"]
    end
    subgraph declarations_written["declarations-written"]
        I9["9: every asker declares"]
    end
    subgraph person_check["person-check"]
        I5["5: refused before a person"]
    end
    subgraph held_results["held-results"]
        I6["6: a held result holds its unit"]
    end
    subgraph scoped_settle["scoped-settle"]
        I7["7: settle inside the lane"]
    end
    subgraph workflow_text["workflow-text"]
        I8["8: refused steps and the rest"]
    end

    I1 --> I2
    I1 --> I4
    I2 --> I3
    I2 --> I6
    I2 --> G1
    I3 --> G1
    G1 --> I4
    I4 --> I9
    I4 --> G3
    G3 --> I9
    I9 --> I5
    I9 --> G4
    G4 --> I5
    I4 --> I7
    I5 --> I8
    I6 --> I5
    I6 --> I9
    I6 --> I8
    I7 --> I8
    G0 --> I2
    G0 --> I4
    G0 --> I5
    G0 --> I6
    G0 --> I7
    G0 --> I8
    G0 --> I9
    G2 --> I6

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4
    classDef needsDesign fill:#e1bee7
    classDef needsPrd fill:#b3e5fc
    classDef needsSpike fill:#ffcdd2
    classDef needsDecision fill:#d1c4e9
    classDef tracksDesign fill:#FFE0B2,stroke:#F57C00,color:#000
    classDef tracksPlan fill:#FFE0B2,stroke:#F57C00,color:#000

    class I1 ready
    class I2,I3,I4,I5,I6,I7,I8,I9 blocked
```

**Legend**: done (green), ready (blue), blocked (yellow), needsDesign (purple), needsPrd (light blue), needsSpike (red), needsDecision (lavender), tracksDesign and tracksPlan (orange)

## Implementation Sequence

### Order

| Issue | Waits for |
|---|---|
| 1 | nothing. It can be merged and released alone, and is being built as [#2988](https://github.com/tsukumogami/shirabe/issues/2988) |
| 2 | issue 1, and issues 1 and 2 of [#2901](https://github.com/tsukumogami/shirabe/pull/2901)'s plan. It's the second to merge |
| 3 | issue 2, so both can go in the same release. It touches no coordinate file and can be written at any time |
| 4 | a published release holding issues 2 and 3, and the same first issues |
| 9 | a published release holding issue 4, so the binary an asker runs accepts the declaration, and issue 6, whose question about a held result it gives one. It has the last number and comes before issue 5 |
| 5 | a published release holding issue 9, so every asker already declares, and issue 6, so a held result's question already goes to the director when the check starts |
| 6 | issue 2, the same first issues and the fix of [#2971](https://github.com/tsukumogami/shirabe/issues/2971). It doesn't wait for the release |
| 7 | issue 4 |
| 8 | issues 5, 6 and 7. It goes last, so it can check that no listed text still sends one of the six decisions above the manager |

The fix of [#2971](https://github.com/tsukumogami/shirabe/issues/2971) waits for nothing
in this plan, and not for the first issues of #2901's plan either. After an accept, the
run's log already says whether the held result came on a leg and which one, so the fix
is in how `coord-log.sh unit` reads it. It needs no template change and goes ahead of
issue 6, which takes it in.

Issue 6 can run beside issues 3, 4 and 7, and issue 7 beside issues 5 and 9. The
critical path is 1, 2, 3, a release, 4, a release, 9, a release, 5, then 8. Issue 6
isn't on it, but it has to merge before issue 9.

Until issue 2 is in, the text from issue 1 says plainly that a scope question no command
can close stays open. Until issue 4 is released, a question goes back by the raiser's
own withdrawal, which issue 1 describes. That stays the way back for a session that took
over from a director.

### Other open work on the same files

Each issue takes `main` in before it regenerates `coordinate.compat.json`, since most of
these change it too. None of them is a gate.

- [#2926](https://github.com/tsukumogami/shirabe/pull/2926) changes `SKILL.md`,
  `loop.md`, `need-check.sh` and the template. If it merges first, issues 1 and 5 build on
  it. Otherwise its branch takes this work in. Its refusal in `need-check.sh` stays beside
  the check issue 5 adds.
- [#2990](https://github.com/tsukumogami/shirabe/pull/2990), the fix of #2982, has merged.
  It changed `references/question-procedure.md`, `docs/guides/question-commands.md` and
  `question/ladder.rs`, which issues 1 to 5, 7 and 9 edit, so they start from a `main`
  that has it. A reserved ground holds after a takeover from then on, and no text has to
  tell a manager to read the grounds itself.
- [#2901](https://github.com/tsukumogami/shirabe/pull/2901)'s plan changes how every
  state that runs a command waits for a slow read. Its issue 7 changes `wait_leg` and
  `origin_hold` and expects `origin_hold`'s transitions as they are today, and its issue
  9 names that state in a test. Issue 6 here changes those transitions and adds
  `held_read`. Whichever merges second takes the other's version in: `held_read` then
  follows the same rule for a slow read, and that plan's text about `origin_hold` is
  read against the new edges.
- [#2978](https://github.com/tsukumogami/shirabe/pull/2978) scopes closing a finished
  worker's own run, and what a teardown cancels for a worker that stopped. It also sends
  a leg that another session's cancel resolved to `leg_spent`, where it goes to
  `origin_hold` today. Its plan and issue 6 here both change how a unit closes,
  `leg_spent` and the coordinate template. Whichever merges second keeps both: a leg
  that was cancelled never starts a held entry, and `leg_spent` keeps that plan's added
  answer.
- [#2995](https://github.com/tsukumogami/shirabe/pull/2995) makes `posture-read.sh` read
  only the narrowing rows of a run's record, so a long record is read inside the time
  limit. It changes `state-stored-set.sh`, `state-keys.md` and the compatibility record.
  Issues 4 and 8 read narrowing rows through that script and take its version as they
  find it on `main`.
- The work on [#2726](https://github.com/tsukumogami/shirabe/issues/2726) changes the
  coordinate skill or its compatibility record.
- [#2970](https://github.com/tsukumogami/shirabe/issues/2970) is one way a result comes
  to be untied: a launch whose record write fails part way keeps no identity for its
  worker. A coordinator that takes a run over copies the identities its predecessor
  kept, and can't supply one that was never kept. This plan adds nothing there.

### Tests and merging

Each issue names the suites its change touches, and those are what a developer runs
locally. Hosted CI runs the rest, macOS included, and nothing merges until every hosted
check is green. `SKILL.md` and several template directives sit within a few bytes of
their size ceilings, so an issue that adds text to one of them cuts text there too.

### Which criteria each issue meets

The numbers are the requirements document's acceptance criteria.

| Issue | Acceptance criteria |
|---|---|
| 1 | AC1, AC2, AC4, AC5, AC33, AC34 (the first route, and when `reserved-step` isn't true) |
| 2 | AC34 (the second route, and who closes), AC37 |
| 3 | none of its own: it's what AC6 to AC19 need from the release before |
| 4 | AC6 to AC13, AC35 |
| 5 | AC14 to AC19, AC23 (who may put a held result to a person) |
| 9 | none in full: AC14 to AC19 need every asker to declare first |
| 6 | AC20 to AC24 |
| 7 | AC25 to AC27 |
| 8 | AC3, AC28 to AC31 |

The design has AC32's entry for each change, and the suites it names run in issues 5 and
8. AC36, the test guard, holds for every engine test in every issue.
