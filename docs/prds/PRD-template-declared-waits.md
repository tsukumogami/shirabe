---
schema: prd/v1
status: Draft
problem: |
  shirabe's workflow templates have more than thirty states where a run can end a
  turn waiting on something outside it: CI on a pull request, sessions it
  dispatched, a request leg, the owner's answer or next word. None of them
  records that wait, so every such stop reads as idle and unarmed. koto 0.56.0
  lets a template state declare its wait so koto records it on entry, but
  shirabe's templates don't use it and shirabe's koto minimum is 0.49.0.
goals: |
  Every shirabe template state where a run can stop waiting either records its
  wait through a `wait:` marker on every tick that ends there, or appears on one
  short documented list with the reason it can't. shirabe requires koto 0.56.0,
  and tests keep the markers, the list and the templates in agreement as the
  templates change.
upstream: docs/briefs/BRIEF-template-declared-waits.md
---

# PRD: Template-Declared Waits

## Status

Draft

## Problem Statement

shirabe's workflow skills run on seven koto templates: `/work-on`, `/execute`
(and its coordinated variant), `/coordinate`, `/deliver`, `/scope`, and the
shared key-store template skills open for their own state. Many of their states
are places where a run stops because it's waiting on something outside the
session. `/work-on` sits on CI after it opens a pull request. `/execute` waits
on the `/work-on` sessions it spawned and on its pull request's checks.
`/coordinate` waits on its dispatched workers, on request legs, and on the
owner's answer to a question it raised. `/deliver` waits on its `/scope` and
`/execute` legs. `/scope` and `/coordinate` stop on the author's reply to a
prompt.

koto now keeps a record of what a stopped session waits on: the items it's
stopped on, whether any of them will signal it (armed or unarmed), and which
of its open needs are holding it up. A session gets the record by declaring it,
either with a koto command the agent runs or by entering a template state that
carries a `wait:` marker. shirabe's directives never ask the agent to declare
anything, and its templates carry no markers, so the record is always empty. A
shirabe run parked on CI reads exactly like a run that stopped with work left
and nothing coming, and the tools that watch sessions for the owner can only
guess which is which.

Two things block the obvious fix. koto refuses `wait:` before 0.56.0, and
shirabe's declared minimum is 0.49.0, so a marked template wouldn't load for
someone running the minimum. And some waiting stops can't carry a marker at
all: koto refuses `wait:` on a terminal state, and several of shirabe's
waiting stops end at one (`done_waiting`, `ready_awaiting_merge`,
`paused_for_review`). Others wait on something only the agent knows at the
time, such as which node pull request in a coordinated plan is still running.
Those stops will read as unarmed whatever the templates do, and nothing tells a
reader whether that's expected or a fault.

## Goals

- The owner, and any program acting for them, reads from koto what a stopped
  shirabe run waits on and whether something will wake it, for every waiting
  state a template can describe, with no step by the agent.
- A waiting stop that can't be recorded is a known case: it's on one short
  list, with its reason, that a reader can check.
- The coverage holds as the templates change: a new waiting state without a
  marker or a list entry fails a test.

## User Stories

**The owner checks on a fleet of sessions.** As the owner coming back to
several `/work-on` and `/execute` runs, I want the runs parked on CI or on
their spawned sessions to read as waiting on those things, so that I only open
the run that actually needs me.

**A stalled-session checker sweeps a coordinator.** As a program that checks
stopped sessions for faults, I want a `/coordinate` run in its waiting hub to
read as waiting on its watcher, and a run that ended at a terminal waiting
state to be findable on shirabe's list of unmarkable stops, so that I can tell
an expected unarmed stop from a stalled one.

**A contributor adds a waiting state.** As a contributor adding a state where
`/execute` waits on a review, I want the test suite to fail until the state
carries a marker or joins the documented list with a reason, so that coverage
doesn't decay.

**An author answers a prompt.** As the author running `/scope` interactively,
I want the run that stopped on its chain proposal to read as waiting on my next
message, so that a watcher doesn't flag a run that's simply waiting for me.

## Requirements

### Functional

**R1. Waiting states are identified.** A state is a *waiting state* when its
directive or details tell the agent that a turn can end in it while the run
waits on something outside the session: CI or another check on a pull request,
a koto session (a child, a dispatched worker, a leg's session), a request leg,
a question raised to a person, a person's next reply, or an outside event a
watcher reports. A state the agent normally settles within the same turn
(a default action, a chain-through state, a brief in-turn sleep, a decider
fallback the agent answers) is not a waiting state. The set covers every state
in `skills/work-on/koto-templates/work-on.md`,
`skills/execute/koto-templates/execute.md`,
`skills/execute/koto-templates/execute-coordinated.md`,
`skills/coordinate/koto-templates/coordinate.md`,
`skills/deliver/koto-templates/deliver.md`,
`skills/scope/koto-templates/scope.md`, and `koto-templates/skill-session.md`,
terminal states included.

**R2. Every waiting state is either marked or listed.** Each waiting state
either carries a `wait:` marker (R3) or appears on the unmarkable list (R5).
None is both, and none is neither.

**R3. Markers say what the state waits on.** A marker's items name what the
state's directive waits on, using the kind that fits: `checks` for pull request
checks, `session` for koto sessions (`children: true` only where the waited-on
sessions are koto children of this one), `need` for a question this run raised,
`next-instruction` for a person's next reply, and `event` for an outside event.
A marker carries a `signal` only where shirabe actually starts or relies on
something that will wake the session (for example `/coordinate`'s background
watcher); it never names a signal nothing provides.

**R4. Targets the template can't see.** Where the target of a wait is known
only to the agent, the template follows this order and records which option it
took for each such state:

1. Use a session variable or a context key that already holds the value at the
   time the state is entered.
2. Where the run already learns the value in an earlier step and writing it to
   a context key there is a one-line addition to that step's directive or
   script, write it there and read it with `context:<key>`.
3. Otherwise mark the state with an `event` item that describes the wait in
   words, so the stop is recorded and reads as unarmed (or armed, when a real
   signal exists) instead of reading as nothing.
4. List the state as unmarkable only when no item would be truthful.

A marker never uses `next-instruction` as a stand-in for a target the agent
knows, since it tells readers the owner's message is what ends the wait.

**R5. The unmarkable list.** One document under `references/` lists every
waiting state that carries no marker. Each entry names the template, the state,
what the run waits on there, and the reason it can't be marked, drawn from a
closed set: the state is terminal (koto refuses `wait:` on it); the run never
ends a tick in the state, so a marker would never be recorded; or no item can
describe the wait truthfully. The document also says, in a few sentences, how a
contributor decides between a marker and a list entry for a new state. The list
is short: it holds only states that fit one of those reasons.

**R6. shirabe requires koto 0.56.0.** `FLOOR` in `scripts/assert-koto-floor.sh`
is 0.56.0, with a history sentence saying what 0.56.0 brings (the template
`wait:` field). Every restatement `scripts/koto-minimum-consistency_test.sh`
checks agrees, and so does every other place that encodes the minimum and that
the consistency test doesn't read: the floor release's recorded download
checksum, the koto contract suite's per-release setup, the Rust question
client's minimum and its tests, the koto stand-in fixture's default version, and
any test that asserts the floor's value.

**R7. Template checks run a koto that understands `wait:`.** Every CI job that
compiles or exports shirabe's templates runs koto 0.56.0 or later, including the
mermaid freshness job that calls koto's reusable workflow.

**R8. `/coordinate`'s compatibility table.** Where a marker changes
`/coordinate`'s template fingerprint, `coordinate.compat.json` records the new
structure as its compatibility rules require, so the template-compat check
passes. A coordinator run started before the change either still resumes, or
the change says plainly that it doesn't and why.

**R9. Tests pin the markers and the list.**
- Each of the seven templates compiles with koto 0.56.0.
- A test asserts, for each marked state, the marker's item kinds and targets.
- A test asserts that every state on the unmarkable list exists in its template
  and carries no `wait:`, and that every state carrying `wait:` is a state the
  test expects to be marked, so a marker added or removed without updating the
  expectation fails.
- Each test includes a control: a deliberately altered copy that the test must
  fail, so a test that matches nothing can't pass.

**R10. Workflows behave as before.** Transitions, gates, evidence schemas and
default actions are unchanged. Directive changes are limited to what R4 option 2
needs. A run that never stops in a waiting state does exactly what it did
before.

### Non-functional

**R11. One change.** Markers, the unmarkable list, the floor raise and the
tests land in one pull request, since a marked template doesn't compile on the
old minimum and a raised floor with no markers adopts nothing.

**R12. Public-repo content.** Committed docs, comments and commit messages
name no private repository, internal milestone code or tool-attribution line.

## Acceptance Criteria

- [ ] A table of waiting states exists (in the R5 document or the test that
      reads it) covering all seven templates, and every state in it is either
      marked or on the unmarkable list, never both (R1, R2).
- [ ] `/work-on`'s CI-monitoring state records a `checks` wait on the run's pull
      request when a `koto next` ends there (R3).
- [ ] `/execute`'s state that waits on its spawned `/work-on` sessions records a
      `session` wait with `children: true` (R3).
- [ ] `/deliver`'s scope and execute leg states record `session` waits naming
      the leg sessions (R3).
- [ ] `/coordinate`'s waiting hub records a wait whose signal names the watcher
      the hub starts, and its owner-question hold records a `need` wait on the
      question's identity (R3).
- [ ] `/scope`'s chain-proposal prompt records a `next-instruction` wait (R3).
- [ ] No marker names a signal kind or watcher that nothing in shirabe starts
      or relies on (R3).
- [ ] Every waiting state whose target is agent-only has its R4 option recorded
      in the R5 document or a template comment, and no such state uses
      `next-instruction` for a target the agent knows (R4).
- [ ] The R5 document lists each unmarkable state with template, state, what
      it waits on and one reason from the closed set, and includes the
      marker-or-list guidance for contributors (R5).
- [ ] Every waiting terminal state (for example each template's
      `done_waiting`) is on the unmarkable list with reason "terminal" (R5).
- [ ] `scripts/assert-koto-floor.sh --print-floor` prints 0.56.0 and
      `scripts/koto-minimum-consistency_test.sh` passes (R6).
- [ ] No file outside `docs/designs/`, `docs/prds/` and `docs/plans/` still
      states 0.49.0 as shirabe's minimum, and the floor checksum row, contract
      suite, Rust minimum and stand-in default all name 0.56.0 (R6).
- [ ] The template freshness job and every template-compile job run koto 0.56.0
      or later (R7).
- [ ] The template-compat check passes for `coordinate.md` (R8).
- [ ] All seven templates compile with koto 0.56.0 in a test (R9).
- [ ] Adding a `wait:` to an unlisted, unexpected state, removing one from a
      marked state, or adding a `wait:` to a listed state each makes the new
      tests fail, and each test's control copy fails as designed (R9).
- [ ] Each template's compiled transitions, gates and evidence schemas match
      their pre-change form apart from the `wait` fields (R10).
- [ ] The work lands as one pull request (R11).

## Out of Scope

- Waking stalled sessions, or noticing and reporting them. Those are readers of
  the record, built elsewhere.
- How the owner's window or any other tool displays waits.
- Changes to koto. This work uses what koto 0.56.0 ships.
- Restructuring a workflow so a wait that now ends at a terminal state ends at a
  non-terminal one. That changes what the run does when it stops; the terminal
  waits go on the list instead.
- Putting the question's dialog tag into shirabe's owner prompts and declaring
  the wait right before the dialog (see Decisions and Trade-offs).
- Skills that don't run on a koto template.

## Known Limitations

- koto 0.56.0 must be published before this change can pass CI: the floor job
  installs the floor release by number and checks its recorded checksum, and
  the suites install the newest koto 0.x and assert the floor.
- A marker on a person-prompt state is recorded on every tick that ends there,
  including ticks an `--auto` run settles itself in the same turn. The wait
  lasts only until the agent's next tool call, so a reader sees it briefly.
- A wait whose target is an unset context key records nothing for that tick
  (koto warns and moves on). `/deliver`'s leg states hit this on the first tick
  of a fresh run, before the leg's session exists; later ticks record normally.
- `event` items carry no check koto can run, so a state marked with one reads
  armed only when a real signal is named, and unarmed otherwise. That's the
  honest reading for those states.
- Terminal waiting states stay unarmed. The list makes them a known case but
  doesn't make them armed.

## Decisions and Trade-offs

**Question dialog tagging is out of scope.** koto's design suggests shirabe's
question-asking paths put the question's `[need <identity>]` tag into the
owner's dialog and declare the wait right before opening it. That's a change to
the `shirabe question` binary and to the question procedure every skill
follows, not to the templates. It also has an unsettled dependency: koto's
answer check compares the dialog's header and question text byte for byte, so
the tag can only ride in an option description, and whether a watcher reads
the description is not yet decided on koto's side. Folding it in would double
this change's surface and tie it to an open question. It's left for separate
work. Alternative considered: include it, so the owner-question waits bind to
their dialogs now; rejected for the reasons above.

**Agent-only targets follow a preference order (R4).** Considered: listing
every agent-only state as unmarkable; always using a generic `event` item;
always capturing the value into a context key earlier. Listing would leave the
busiest waits (`/coordinate`'s hub, the coordinated plan loop) reading as
nothing. Forcing a context-key capture everywhere would change several
directives and scripts, against R10. The order keeps directive changes to the
cases where they're nearly free and still records something for every stop
that has a truthful description.

**Person prompts get `next-instruction` markers.** The author prompts in
`/scope` and `/coordinate` are real turn-ending waits in interactive runs. The
cost is a brief false wait on ticks an unattended run settles in-turn, which
the agent's next tool call ends. Leaving them unmarked would make the most
common interactive stop read as unarmed.

**Terminal waits are listed, not restructured.** Moving a terminal wait onto a
non-terminal state would mean the run no longer ends where it does today,
which the brief rules out. The list states the gap instead.

**The conversion order is the design's to settle.** All templates ship in one
pull request, so order affects only how the work is built and reviewed, not
what lands.
