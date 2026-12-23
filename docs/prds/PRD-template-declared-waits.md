---
schema: prd/v1
status: Done
problem: |
  shirabe's workflow templates have about forty states where a run can stop
  waiting on something outside it: CI, sessions it started, a request leg, the
  owner's answer or next word. None records that wait, so every such stop reads
  as idle and unarmed. koto 0.56.0 can record it from a `wait:` marker on the
  template state, but shirabe's templates carry none and its koto minimum is 0.49.0.
goals: |
  Each of those states either records its wait through a `wait:` marker or
  appears, with its reason, on one documented list of states that can't. shirabe
  requires koto 0.56.0, and one test-enforced classification of every template
  state keeps markers, list and templates in agreement as the templates change.
absorbed:
  - docs/briefs/BRIEF-template-declared-waits.md
---

# PRD: Template-Declared Waits

## Status

Done

Absorbed [BRIEF-template-declared-waits](docs/briefs/BRIEF-template-declared-waits.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because a shirabe run that stops waiting on CI, on a worker
it dispatched, on a child session or on the owner's answer leaves no record of
that wait, so it reads exactly like a run that stopped with work left and
nothing coming. That costs most when the owner isn't watching: one person
running many sessions has to find the few stopped runs that need them, and a
stalled run nobody will wake holds work up until someone happens to look. koto
can now record the wait from the template itself, but shirabe's templates
don't use it and its declared koto minimum predates it. Some stops can't be
recorded at all, because they end at a terminal state or wait on something
only the agent knows, and nothing yet tells a reader that such a gap is
expected. This document's Problem Statement states that in full.

The outcome it asked for has three sides. The owner scanning stopped sessions
tells from koto alone which shirabe runs are parked on something that will
wake them and which are stuck, and stops opening sessions just to find out. A
program that checks stopped sessions gets a fact instead of a guess, and for
the stops that can't carry a record it finds the gap listed with its reason. A
contributor who adds a waiting stop with no record and no listed reason finds
out from a failing test before the change merges. The user stories below
follow those three people.

Its boundary carries into this document unchanged: the work records waits and
lists the gaps, raises the koto minimum, and adds the tests; it settles how a
template handles a target only the agent knows and whether the owner's
question dialogs are tagged. It leaves out waking or reporting stalled
sessions, how waits are displayed, changes to koto, skills that don't run on a
template, and any change to what a workflow does when it waits.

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
`paused_for_review`). Those stops will read as unarmed whatever the templates
do, and nothing tells a reader whether that's expected or a fault.

The forty-state count is approximate; the inventory under Requirements is the
authority.

## Goals

- The owner, and any program acting for them, reads from koto what a stopped
  shirabe run waits on and whether something will wake it, for every waiting
  state a template can describe, with no step by the agent.
- A waiting stop that can't be recorded is a known case: it's on one list, with
  its reason, that a reader can check.
- The coverage holds as the templates change: a state added to any of the seven
  templates fails a test until someone classifies it as marked, listed or not
  waiting.

## User Stories

**The owner checks on a fleet of sessions.** As the owner coming back to
several `/work-on` and `/execute` runs, I want the runs parked on CI or on
their spawned sessions to read as waiting on those things, so that I only open
the run that actually needs me.

**A stalled-session checker sweeps a coordinator.** As a program that checks
stopped sessions for faults, I want a `/coordinate` run in its `wait` state to
read as waiting with its watcher named as the signal, and a run that ended at
a terminal waiting state to be findable on shirabe's list of unmarkable stops,
so that I can tell an expected unarmed stop from a stalled one.

**A contributor adds a waiting state.** As a contributor adding a state where
`/execute` waits on a review, I want the test suite to fail until the state is
classified, and, if I classify it as waiting, until it carries a marker or
joins the list with a reason, so that coverage doesn't decay.

**An author answers a prompt.** As the author running `/scope` interactively,
I want the run that stopped on its chain proposal to read as waiting on my next
message, so that a watcher doesn't flag a run that's simply waiting for me.

**A maintainer raises the floor.** As the maintainer cutting the change, I want
every place that encodes shirabe's koto minimum to move to 0.56.0 together and
a check to fail on any I missed, so that the minimum doesn't disagree with
itself after the change.

## Requirements

### Functional

**R1. Waiting states.** A *waiting state* is a state whose directive tells the
agent to end its turn, or to tick again after more than a minute or on a
notification, while the run waits on something
outside the session: pull request checks, a koto session, a request leg, a
question raised to a person, a person's next reply, or an outside event. A
state whose directive has the agent act and tick again in the same turn
(default actions, chain-through states, in-turn sleeps of a minute or less, a
decider fallback the agent answers, a question asked through an in-turn prompt)
is not a waiting state. Applying that rule to the seven templates gives the
inventory below, which is the authority for this change: the marked states
are R3's, the listed states are R5's.

| Template | State | Waits on | Outcome |
|---|---|---|---|
| work-on | `resume_waiting` | answer to the predecessor run's question | marked: `need`, `context:decide_question` |
| work-on | `ci_monitor` | CI on the run's pull request | marked: `checks`, ref `context:pr_url` |
| work-on | `hosted_record` | hosted jobs of record on the pull request | marked: `checks`, ref `context:pr_url` |
| work-on | `verification` | the queued local verification suite | marked: `event` |
| work-on | `verification_ready` | this host's suite turn | marked: `event` |
| work-on | `verification_plan` | a fix to the verification map (its hold only) | marked: `event` |
| work-on | `done_waiting` | its raised question | listed: terminal |
| work-on | `done_blocked` | an outside blocker | listed: terminal |
| work-on | `done` | review and merge of its pull request | listed: terminal |
| execute | `spawn_and_await` | its spawned `/work-on` children | marked: `session`, `children: true` |
| execute | `plan_completion` | hosted CI on the shared pull request | marked: `checks`, ref `context:home_pr` |
| execute | `merge_route` | the pull request's checks or merge state | marked: `checks`, ref `context:home_pr` |
| execute | `done_waiting` | its raised questions | listed: terminal |
| execute | `paused_for_review` | the owner's review | listed: terminal |
| execute | `ready_awaiting_merge` | a person's merge | listed: terminal |
| execute | `done_blocked` | a person | listed: terminal |
| execute-coordinated | `coord_loop` | node pull requests' checks and dispatched `/work-on` sessions | marked: `event` |
| execute-coordinated | `ready_awaiting_merge` | a person's merge | listed: terminal |
| execute-coordinated | `paused_awaiting_merges` | predecessor pull requests merging | listed: terminal |
| execute-coordinated | `done_blocked` | a person | listed: terminal |
| coordinate | `wait` | workers, request legs, tracked checks, people | marked: `event`, watcher signal `wait-watch` |
| coordinate | `wait_leg` | one worker's request leg | marked: `event`, watcher signal `wait-watch` |
| coordinate | `origin_hold` | the owner's answer to its raised question | marked: `need`, `context:origin_question` |
| coordinate | `record_conflict` | a person resolving the record | marked: `next-instruction` |
| coordinate | `reconcile` | a person's go-ahead or role answer | marked: `next-instruction` |
| coordinate | `posture_ask` | a person's merge, close or teardown answer | marked: `next-instruction` |
| deliver | `scope_run` | the `scope-{{TOPIC}}` leg session | marked: `session`, `scope-{{TOPIC}}` |
| deliver | `execute_run` | the `execute-{{TOPIC}}` leg session | marked: `session`, `execute-{{TOPIC}}` |
| deliver | `confirm` | the author's proceed or stop | marked: `next-instruction` |
| deliver | `done_stopped` | a leg's questions, review or merges | listed: terminal |
| deliver | `done` | a person's merge, when not merged | listed: terminal |
| scope | `chain_proposal` | the author's reply | marked: `next-instruction` |
| scope | `resume_stale` | the author's reply | marked: `next-instruction` |
| scope | `resume_malformed` | the author's reply | marked: `next-instruction` |
| scope | `resume_exit_set` | the author's reply | marked: `next-instruction` |
| scope | `resume_draft` | the author's reply | marked: `next-instruction` |
| scope | `resume_boundary` | the author's reply | marked: `next-instruction` |
| scope | `bail` | the author's cancel or force choice | marked: `next-instruction` |
| scope | `done_waiting` | its raised question | listed: terminal |
| skill-session | `open` | whatever the skill using the store waits on | listed: never ticked while waiting |

The templates are `skills/work-on/koto-templates/work-on.md`,
`skills/execute/koto-templates/execute.md`,
`skills/execute/koto-templates/execute-coordinated.md`,
`skills/coordinate/koto-templates/coordinate.md`,
`skills/deliver/koto-templates/deliver.md`,
`skills/scope/koto-templates/scope.md` and `koto-templates/skill-session.md`.
Every other state in them is not a waiting state. If implementation finds that
a state's directive contradicts its row here, the implementer may reclassify
it, and must record the change and its reason in the change's description.

**R2. One classification covers every state.** A tab-separated file,
`references/template-waits.tsv`, has one row per state of the seven templates,
terminal states included, keyed by the pair (template path, state name); state
names repeat across templates, so the pair is the key. Its columns are:
template path, state, category (`marked`, `listed` or `not-waiting`), the
marker's items as compact JSON exactly as the compiled template holds them
(empty unless `marked`), the R5 reason (empty unless `listed`), and the R4
option (empty unless the state is one of R4's agent-only states). No
(template, state) pair is missing from the file and none appears twice.

**R3. Markers say what the state waits on.** Each `marked` state carries a
`wait:` marker whose items match R1's row: `checks` items name the pull request
through the context key that holds its URL; their check list is `["*"]`, every check on the pull request,
because the real check names are known only at run time. Such a wait ends once
at least one check is listed and none is still queued or running, whatever the
conclusions, or once the pull request is merged or closed. The key holds the
pull request's exact URL, which `pr_creation` checks for `pr_url` and `/execute`
for `home_pr`. `session` items name sessions, with `children: true` only on
`spawn_and_await`, the one state whose waited-on sessions are koto children of
its own session. `need` items name the context key holding the raised
question's identity. `next-instruction` is the marker's only item. `event`
items carry one sentence naming what ends the wait (for `wait_leg`, a fixed
sentence about the leg being watched; it doesn't name the leg, since koto
expanding capture variables in wait targets isn't confirmed). The only signal
any marker names is the `watcher` signal `wait-watch`, on `/coordinate`'s
`wait` and `wait_leg`, because `wait-watch.sh` is the only waking mechanism a
shirabe template starts.

**R4. Targets only the agent knows.** Seven states wait on a target only the
agent knows (a background task's id, a runtime list of pull requests or
sessions, a harness task): `/work-on`'s `verification`, `verification_ready`
and `verification_plan`, `/execute`'s coordinated `coord_loop`, `/coordinate`'s
`wait` and `wait_leg`, and the `skill-session` `open` state. Each takes the
first option below that applies, and R2's file records which one. Applying the
order gives option 3 for the first six and option 4 for `open`; no state needs
option 2. A state added later that waits on an agent-only target follows the
same order.

1. Use a session variable or a context key that already holds the value when
   the state is entered.
2. Where an earlier step already learns the value, add one `koto context add`
   call (or one argument to a script that writes the key) to that step, and read
   it with `context:<key>`.
3. Otherwise mark the state with an `event` item that describes the wait in
   words.
4. List the state as unmarkable only when the wait has no outside event at all
   to describe (for example, the session is never ticked while the wait lasts).

No marker uses `next-instruction` for a target the agent knows, since it tells
readers the owner's next message is what ends the wait. `next-instruction`
appears only on states whose row in R1 says a person's reply.

**R5. The unmarkable list.** `references/template-waits.md` lists every
`listed` state: template, state, what the run waits on there, and one reason
from a closed set. *Terminal*: koto refuses `wait:` on a terminal state. *Never
ticked while waiting*: the run doesn't tick the session during the wait, so a
marker would be recorded at most at its start and ended by the next tool call.
The document has a section headed "Adding a state" that tells a contributor
how to classify a new state (R1's rule, R4's order and R2's file). It also says
how `/coordinate` runs started before the change behave (R8).

**R6. shirabe requires koto 0.56.0.** `FLOOR` in `scripts/assert-koto-floor.sh`
is 0.56.0, and its history paragraph gets a sentence saying 0.56.0 brings the
template `wait:` field. Everything `scripts/koto-minimum-consistency_test.sh`
compares agrees. These also move to 0.56.0: the Rust question client's minimum
(`KOTO_MINIMUM`) and the tests that pin it, the koto stand-in fixture's default
version, the floor release in `.github/workflows/build-and-test.yml` and its
recorded download checksum, the floor names in
`scripts/skill-session-koto-contract_test.sh`, and the floor assertion in
`skills/work-on/scripts/probe-routes_test.sh`. After the change, a search for
the literal `0.49.0` outside `docs/` and `CHANGELOG.md` finds only the
history paragraph in `assert-koto-floor.sh`.

**R7. Template checks run koto 0.56.0.** Every CI job that compiles or exports
the templates installs a koto at or above 0.56.0. The mermaid freshness job
passes `koto-version: v0.56.0` to koto's reusable workflow explicitly rather
than relying on its default.

**R8. Coordinator runs keep resuming.** A `/coordinate` run started before the
change resumes on the changed template. `/coordinate` is the only template with
a compatibility table (`coordinate.compat.json`, checked by
`scripts/check-template-compat.sh`), and its fingerprint today includes every
state field except description, directive and details text, so a marker would
change it and lock older runs out. A marker records a wait and changes nothing
a run does, so `template-fingerprint.jq` leaves the `wait` field out too: the
marked template's fingerprint equals the unmarked one's, the compat number
stays 15, and only the `gate_scripts` digest is re-recorded if the changed
`.jq` file is among the scripts it covers. R5's document says so in one
sentence.

**R9. Tests.**
- Each of the seven templates compiles with koto 0.56.0.
- A test compiles each template and compares its states with R2's file: a state
  missing from the file, or a file row naming a state that doesn't exist,
  fails.
- For each `marked` row, the compiled state's `wait` has the kinds and targets
  the row gives; for each `listed` or `not-waiting` row, the compiled state has
  no `wait`.
- A test checks that `next-instruction` appears only on rows R1 gives a
  person's reply, and that any `signal` is the `wait-watch` watcher on
  `/coordinate`.
- A test checks that every `listed` row appears in R5's document with its
  reason, and that the document lists nothing else.
- One koto-backed test ticks a scratch session into a marked state (for
  example `/scope`'s `chain_proposal` or `/deliver`'s `confirm`) and reads the
  wait koto recorded, and one ticks `/coordinate`'s `origin_hold` with
  `origin_question` unset and checks that the tick succeeds and records no
  wait.
- Each test has a control: a copy of a template or of R2's file with one
  change (a marker added to a `not-waiting` state, a marker removed from a
  `marked` state, a state renamed, a row deleted) that the test must reject.

**R10. Workflows behave as before.** Transitions, gates, default actions and
evidence schemas are unchanged. Directive text changes only where R4 option 2
adds its one write. Waits are recorded where there were none, which is the
point; nothing else a run does changes.

### Non-functional

**R11. One change.** Markers, R2's file, R5's document, the floor raise and the
tests land in one pull request, since a marked template doesn't compile on the
old minimum and a raised floor with no markers adopts nothing.

**R12. Public-repo content.** Committed docs, comments and commit messages
name no private repository, internal milestone code or tool-attribution line.

## Acceptance Criteria

- [ ] `references/template-waits.tsv` exists and has exactly one row for every
      state of the seven templates; the test that compares them passes, and its
      control (one state renamed in a template copy) fails (R1, R2, R9).
- [ ] The file's `marked` and `listed` rows match R1's inventory, or the change
      description records each reclassification and its reason; the counts in
      the criteria below follow any such recorded reclassification (R1).
- [ ] Each of the 26 `marked` states in R1 compiles with a `wait` whose kinds
      and targets match its row, and the 14 `listed` and every `not-waiting`
      state compile with none; the controls (a marker removed, a marker added to
      a `not-waiting` state) fail (R3, R9).
- [ ] `spawn_and_await` is the only state with `children: true` (R3).
- [ ] The only `signal` in any compiled template is `{kind: watcher, name:
      wait-watch}`, on `/coordinate`'s `wait` and `wait_leg` (R3).
- [ ] `next-instruction` appears only on the eleven person-reply rows of R1, as its
      marker's only item (R3, R4).
- [ ] `ci_monitor` and `hosted_record` take their `ref` from `context:pr_url`,
      and `plan_completion` and `merge_route` from `context:home_pr` (R3).
- [ ] `resume_waiting` and `origin_hold` name their question through
      `context:decide_question` and `context:origin_question` (R3).
- [ ] R2's file gives option 3 for `verification`, `verification_ready`,
      `verification_plan`, `coord_loop`, `wait` and `wait_leg`, option 4 for
      `skill-session`'s `open`, and no option on any other row (R4).
- [ ] Each compiled `event` item's text equals the text in its R2 row, and
      `checks` items name `["*"]` (R3, R9).
- [ ] The koto-backed test reads a recorded wait for the marked state it ticks
      into, and the unset-`origin_question` tick exits 0 with no wait recorded
      (R9).
- [ ] `references/template-waits.md` lists the 14 `listed` states, each with
      template, state, what it waits on and one reason from R5's set, has an
      "Adding a state" section, and states what happens to a `/coordinate` run
      started before the change; the test comparing it with R2's file passes
      (R5, R8, R9).
- [ ] `scripts/assert-koto-floor.sh --print-floor` prints `0.56.0`,
      `scripts/koto-minimum-consistency_test.sh` passes, and
      `scripts/assert-koto-floor.sh` exits non-zero when the koto on PATH
      reports 0.55.0 (R6).
- [ ] `git grep -n '0\.49\.0' -- ':!docs' ':!CHANGELOG.md'` shows only the
      history paragraph in `scripts/assert-koto-floor.sh` (R6).
- [ ] `.github/workflows/build-and-test.yml` records a sha256 for the koto
      v0.56.0 release asset equal to the published asset's, and the floor job
      that installs it passes in the pull request's CI (R6).
- [ ] Each workflow under `.github/workflows/` that compiles or exports a
      template installs koto 0.56.0 or later, and the freshness job passes
      `koto-version: v0.56.0` (R7).
- [ ] The template-compat check passes for `coordinate.md`, `compat` is still 15,
      and the fingerprint computed for the marked template equals the one the
      table lists at 15 (R8).
- [ ] All seven templates compile with koto 0.56.0 in a test (R9).
- [ ] For each template, the compiled JSON at the base commit and after the
      change, with every state's `wait` field removed, differ only in
      directive text of states named as R4 option 2 rows (R10).
- [ ] The change's added lines and commit messages contain no `Co-Authored-By`
      line and no "Generated with" line, checked with `git log` and `git diff`
      against the base; a reviewer confirms they name no private repository or
      internal milestone code (R12).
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
- Waits inside skills that don't run on one of the seven templates, including a
  skill's own waits while it holds a `skill-session` store.

## Known Limitations

- koto 0.56.0 must be published before this change can pass CI: the floor job
  installs the floor release by number and checks its recorded checksum.
- A marker on a person-prompt state is recorded on every tick that ends there,
  including ticks an `--auto` run settles itself in the same turn. The wait
  lasts only until the agent's next tool call.
- A wait whose target is unset records nothing for that tick; koto warns on
  stderr and the tick otherwise proceeds. `/deliver`'s `scope_run` and
  `execute_run` hit this on the first tick of a fresh run, before the leg's
  session exists, `origin_hold` before its first question, and
  `resume_waiting` once its question is answered or withdrawn; later ticks
  record normally where the target becomes valid. A marked state records its
  wait on every tick that ends there and whose targets resolve.
- `event` items carry no check koto can run, so a state marked with one reads
  armed only when a real signal is named, and unarmed otherwise.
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
the description isn't settled on koto's side. Folding it in would roughly
double this change's surface and tie it to an open question. Alternative
considered: include it, so owner-question waits bind to their dialogs now;
rejected for those reasons.

**Agent-only targets follow a preference order (R4).** Considered: listing
every agent-only state as unmarkable; always using a generic `event` item;
always capturing the value into a context key earlier. Listing would leave the
busiest waits (`/coordinate`'s `wait` state, the coordinated plan loop) reading
as nothing. Forcing a capture everywhere would change several directives and
scripts, against R10. The order keeps directive changes to near-free cases and
still records something for every stop that has an outside event to describe.

**Person prompts get `next-instruction` markers.** The author prompts in
`/scope`, `/coordinate` and `/deliver` are real turn-ending waits in
interactive runs. The cost is a brief false wait on ticks an unattended run
settles in-turn, which the agent's next tool call ends. `reconcile` is marked
on the same terms although most visits pass in-turn, so that the rule has no
exceptions.

**In-turn question states aren't waiting states.** `decide_first` (in
`/work-on`, `/execute` and `/scope`) and `/work-on`'s `deferral_approval`
either prompt in the same turn or submit and chain to `done_waiting`, which is
listed. Marking them would record a wait on a tick the agent always continues
from.

**Terminal waits are listed, not restructured.** Moving a terminal wait onto a
non-terminal state would mean the run no longer ends where it does today,
which R10 rules out.

**The inventory is fixed here, with an escape.** Reviewers asked for a closed
set they can check. The table in R1 is that set; an implementer who finds a
directive contradicting its row reclassifies it in the open rather than
silently.

**The conversion order is the design's to settle.** All templates ship in one
pull request, so order affects only how the work is built and reviewed.
