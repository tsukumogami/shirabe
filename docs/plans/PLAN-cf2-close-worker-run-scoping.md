---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: intent
split_rationale: |
  Incremental Value. The first pull request makes the record say when a unit
  is over and stops a cancelled run from waiting on the owner. The second
  closes or cancels a finished unit's run, removes its instance, and reports a
  removal that can't finish. The third lets the owner's word close a unit
  handled elsewhere. A manager gains from each one alone.
tracking_level: none
upstream: docs/designs/DESIGN-cf2-close-worker-run-scoping.md
milestone: "Closing a Worker's Run After Its Unit Ends"
issue_count: 10
---

# PLAN: Closing a Worker's Run After Its Unit Ends

## Status

Active

## Scope Summary

When a unit ends, its worker's koto run ends too: the worker closes it when it is
alive, and the manager cancels it when the worker is stopped or gone. A stop or a
removal that can't finish is recorded with its reason, reported once, and frees the
slot. The record says by itself when a unit is over or its worker is gone, and a unit
handled outside the run closes on the owner's typed word.

The work is in this repository only. Nothing waits on a change in niwa or koto.

## Decomposition Strategy

**Horizontal, cut along the DESIGN's own phases.** Everything on the manager's side
reads one fact, that the unit has ended, and the DESIGN puts that fact in the row's
phase. So the phase comes first and every later issue reads it. A walking skeleton
would have to stub the phase, the worker's ending and the teardown pass at once to
cross them, and each exists today in a form that works. The last issue of the second
pull request runs the whole path instead.

There are three pull requests:

| Group | Issues | What a manager gains when it lands alone |
|---|---|---|
| `record-truth` | 1, 2, 3 | The record and the progress view stop saying `executing` for a landed, ended or abandoned unit, a gone worker's unit reaches the off-path exit on one prompt, and a cancelled leg no longer waits on the owner |
| `close-and-report` | 4 to 8 | A finished unit leaves no running run and no instance, or one line in the next report saying why it did |
| `handled-outside` | 9, 10 | The owner types that a unit is handled elsewhere and it closes, with nobody recording a decision by hand |

**Where this departs from the DESIGN's phases.** The DESIGN wants its phases 2 to 5 in
one release, because `unit-due.sh` would otherwise name a teardown that can't finish on
every visit. Here the lines of `unit-due.sh` that name a teardown (`retire`) move from
the DESIGN's phase 2 to issue 6, in the same pull request as the `kept` phase that
silences them. The first pull request holds only the `off-path` lines, which go quiet
once the record holds the same facts. So any release cut between the pull requests is
sound, and nobody has to hold one back.

The worker's ending (issue 4) could be built first, since it touches nothing else.
It isn't a pull request of its own, because an ending nothing asks for is of no use to
anyone.

## Issue Outlines

### Issue 1: feat(coordinate): a unit's row says when the unit is over

**Repo**: tsukumogami/shirabe

**Group**: record-truth

**Goal**: The row of a unit that landed, or that the off-path exit closed, says so in
its phase, and such a unit no longer counts against the cap. Every later issue on the
manager's side reads this.

**Acceptance Criteria**:

- [ ] After a landing on the listed path, and after an off-path landing, the row reads
  `landed`. After an off-path `ended` or `handled` it reads `ended`. The phase is
  written in the same write as the landing or the ending, so no reader sees one
  without the other
- [ ] A landed or ended unit never appears as executing, in the progress view or in the
  pick facts
- [ ] `lib_ended` is true for `landed`, `ended` and `kept`, and false for `worker-gone`
  and every older phase. `lib_active` is false whenever `lib_ended` is true, also when
  niwa still lists the worker
- [ ] With a cap of one, one ended unit whose worker is still listed, and one ready
  unit, the pick facts say a slot is free
- [ ] A row written by v0.76.0 that reads `executing` but holds the merged pair, or
  whose unit has an off-path closing entry later than its last dispatch, gets its phase
  on the first reconcile. One dispatched again after that entry keeps `executing`
- [ ] Dispatching a replacement for a unit sets its phase to `executing`
- [ ] The schema takes all four new phases (`landed`, `ended`, `kept`, `worker-gone`) and
  refuses one it doesn't list. The progress view has words for each, and the state-key
  reference describes each. Issue 2 is the first to write `worker-gone`, and issue 5 the
  first to write `kept`

**Dependencies**: None

**Type**: code

**Files**: `skills/coordinate/scripts/state-schema.jq`, `skills/coordinate/scripts/state-common.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/dispatch-worker.sh`, `skills/coordinate/scripts/progress-view.sh`, `skills/coordinate/scripts/reconcile-pass.sh`, `skills/coordinate/references/state-keys.md`

### Issue 2: feat(coordinate): a gone worker's unit reaches the off-path exit on one prompt

**Repo**: tsukumogami/shirabe

**Group**: record-truth

**Goal**: The manager finds out by its own reads that a unit left the listed path, runs
the exit for it, and writes down what the exit refused, with nobody naming the unit or
explaining what happened. Covers
[#2957](https://github.com/tsukumogami/shirabe/issues/2957) and
[#2958](https://github.com/tsukumogami/shirabe/issues/2958).

**Acceptance Criteria**:

- [ ] `unit-due.sh` prints `off-path <topic>` for an open unit whose worker niwa no
  longer lists, and for a unit whose pull request was merged outside the merge step.
  It prints no `off-path` line when the last `Unit waits:` entry names the same facts,
  and none for a unit whose phase already says it ended
- [ ] The `wait` directive runs it on each visit and submits the off-path event it
  names. An engine test starts from one neutral prompt that names no unit and ends with
  the unit closed, its record saying the worker wasn't listed
- [ ] When the exit refuses and niwa no longer lists the worker, the row reads
  `worker-gone` and one entry gives niwa's reason, each open pull request by number, each
  branch with unmerged work, each read that failed, and the two ways on: settle it or
  send a replacement. A second prompt with the same facts adds no entry; a changed fact
  adds one
- [ ] When the exit refuses and the worker is still listed, the phase stays as it was and
  the entry says `merged outside the merge step` and nothing about the worker being gone.
  Shown with a live worker, one pull request merged by hand and a second still open: the
  unit is named once, not on every visit
- [ ] A `worker-gone` unit is still open: `lib_ended` is false for it, and it doesn't
  count against the cap, as today
- [ ] `merged-facts.sh` refuses the ordinary merge event for a unit with a pull request
  merged outside the merge step, and says which event to submit. It still refuses on a
  second visit, once the unit has its `Unit waits:` entry and is no longer named. After a pull request merged by hand and one prompt,
  the log holds the off-path event and no ordinary merge event before it, and the row
  reads `landed`
- [ ] A listing or a pull request that can't be read makes `unit-due.sh` say so and name
  no unit
- [ ] Counted through stubs, one visit to `wait` adds one niwa listing and a GitHub read
  only for rows with an open pull request
- [ ] The loop reference says what each line means, and a script-graded eval covers a
  gone worker with an open pull request

**Dependencies**: Blocked by <<ISSUE:1>>

**Type**: code

**Files**: `skills/coordinate/scripts/unit-due.sh`, `skills/coordinate/scripts/off-path-facts.sh`, `skills/coordinate/scripts/merged-facts.sh`, `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`

### Issue 3: fix(coordinate): a leg resolved by someone else's cancel doesn't wait on the owner

**Repo**: tsukumogami/shirabe

**Group**: record-truth

**Goal**: The leg check reads what a result says before who wrote it. A cancellation
the worker didn't make claims no work, so it goes down the route a leg with no usable
result already takes. Resolves
[#2912](https://github.com/tsukumogami/shirabe/issues/2912).

**Acceptance Criteria**:

- [ ] `leg-origin.sh --gate` exits 6 for a result whose outcome and final state are
  `cancelled` and whose stamp isn't the worker's, for an open unit and for an ended one
- [ ] A cancellation the worker made itself, and codes 0, 2, 3 and 4, are judged as they
  are today. A result that claims finished work under another session's stamp still
  exits 4 and reaches the owner's hold
- [ ] In an engine test with two workers on legs, a real `koto cancel` of one worker's
  run from a third session, then one tick, leaves a log with no visit to `origin_hold`
  and no question. The record holds one `Run cancelled elsewhere:` entry, the report
  queue holds one item, and the other worker is still among the pick facts
- [ ] `leg_spent` takes a third answer, `left`, that changes no row and starts nothing,
  and goes back to `record`. The next read of niwa decides what happens to the unit
- [ ] The same leg read twice adds no second entry and no second item
- [ ] The entry and the item say the run was cancelled by a session that isn't the
  worker, and name no session
- [ ] The loop reference lists code 6 beside the others
- [ ] After the last merge of main the compatibility number is main's plus one, and a
  manager run opened on v0.76.0 resumes at its waiting state
- [ ] A search of this pull request's files, commit messages, title and body finds no name, link or
  path of a private repository, no real session's name and no person's name

**Dependencies**: Blocked by <<ISSUE:1>>

**Type**: code

**Files**: `skills/coordinate/scripts/leg-origin.sh`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`

### Issue 4: feat: a worker's run can end from any state when its unit is over

**Repo**: tsukumogami/shirabe

**Group**: close-and-report

**Goal**: One command ends a worker's run and every run below it, from whatever state
each is in, at an end state koto lists as finished and no parent takes for success.

**Acceptance Criteria**:

- [ ] Each of the five worker templates (`work-on`, `scope`, `execute`,
  `execute-coordinated`, `deliver`) has a terminal `unit_ended` whose result carries
  `outcome: unit-ended` and is a failure, and no other terminal uses that word
- [ ] A test starts a run at every non-terminal state of each template and ends it with
  one directed transition, a state held by a failing gate that can't be overridden
  included. It fails naming the template and the state when a state has no such edge,
  shown with a fixture that adds one
- [ ] No run reaches `unit_ended` by itself: the five templates' existing suites pass
  with no change to an expected route
- [ ] On a bound request leg the promoted result reads `outcome: unit-ended` and is a
  failure
- [ ] `end-unit-run.sh --session <run>` ends the runs below the given one first, deepest
  first, then the run, and prints `unit-ended <run>`. It reads the children's names from
  koto's output, shown with a child whose name carries a suffix
- [ ] A child that is a skill's own session, on none of the five templates, is closed
  with `skill-session.sh close <name> abandoned` and doesn't make the script say
  `cannot-end`. Shown with a scope run that has a live brief session below it
- [ ] Before each directed transition the run holds a recorded decision that names
  `unit_ended`
- [ ] Run again after a cut at any point, it ends what is left and exits 0. A run
  already finished or cancelled is left as it is
- [ ] For a run on a template without the ending it exits 3 with
  `cannot-end <run>: <why>`, and when koto refuses it exits 1 with koto's message
- [ ] It refuses a run anchored outside the instance it is started in, and it never
  removes a session or raises a question
- [ ] The five diagrams are regenerated, or leave the new edges out and say so in one
  line
- [ ] A run started on v0.76.0 of each template still resumes

**Dependencies**: None

**Type**: code

**Files**: `scripts/end-unit-run.sh`, `scripts/unit-ended-edges_test.sh`, `skills/work-on/koto-templates/work-on.md`, `skills/scope/koto-templates/scope.md`, `skills/execute/koto-templates/execute.md`, `skills/execute/koto-templates/execute-coordinated.md`, `skills/deliver/koto-templates/deliver.md`

### Issue 5: feat(coordinate): a stop or a removal that can't finish is kept, reported once and frees its slot

**Repo**: tsukumogami/shirabe

**Group**: close-and-report

**Goal**: Whatever stops a teardown, the manager keeps niwa's or the hook's words,
tells the session above once, and dispatches its next unit. Covers the shirabe side of
[#2824](https://github.com/tsukumogami/shirabe/issues/2824).

**Acceptance Criteria**:

- [ ] `teardown` names `niwa stop <instance>`, and no harness command, as the way to
  stop a worker. It takes a fourth answer, `stop-refused`, and both that and `kept`
  need a reason. Each goes to `teardown_defect`
- [ ] Every `Teardown held:`, `Teardown kept:` and `Teardown defect:` entry carries the
  reason and detail of each blocker niwa named, or the hook's message, as quoted data
  with control characters removed and its length cut
- [ ] For an ended unit, the row reads `kept` after each of: niwa keeps the instance;
  niwa couldn't check on three passes in a row; a pass that ends in a defect; a refused
  stop; the manager's own `kept`. `lib_ended` is true for it and it doesn't count
  against the cap
- [ ] After the first and the second pass niwa couldn't check, and after a pass that finds
  the job still running, the phase is unchanged and no item is queued
- [ ] `coord/teardown_retry/<unit>.json` holds, besides the count, the time of the last
  attempt, the time of the last stop, and whether the worker was alive at the last
  attempt. After a refused stop, and after the manager's own `kept`, the attempt and the
  alive mark are there too, though neither the pass nor the ask ran
- [ ] For a unit still open the same final outcomes write the entry and the item and leave the
  phase and the cap as they are
- [ ] Each outcome that leaves `kept` puts one item in the report queue through the real
  `report-item.sh`, naming the unit, the worker, the step and the reason. A hook message
  of several lines and a niwa reason over 500 characters are each queued as one line, cut
  to the limit, with control and format characters removed. Two more prompts before the report add none, and an
  item already delivered isn't sent again. A second, different defect gets its own
- [ ] A hold the pass clears on its second ask queues nothing, and a pass that ends in a
  defect with two entries queues one item
- [ ] With a second unit ready, an engine test shows it dispatched after each outcome,
  with no question and no hold in the log, for a manager another session dispatched and
  for one a person started
- [ ] No path forces a removal niwa refused or deletes anything niwa named: a stub niwa
  that fails the test on a forced removal is never called with one
- [ ] The teardown agent's charter, the loop reference and `MAINTAINING.md` say what each
  outcome leaves behind, and the loop reference gives the command that stops a worker

**Dependencies**: Blocked by <<ISSUE:1>>

**Type**: code

**Files**: `skills/coordinate/scripts/teardown-ask.sh`, `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/scripts/teardown-handoff.sh`, `skills/coordinate/scripts/teardown-defect.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/references/teardown-agent.md`, `skills/coordinate/references/loop.md`, `skills/coordinate/MAINTAINING.md`

### Issue 6: feat(coordinate): a live worker is asked to close its run, and has ten minutes

**Repo**: tsukumogami/shirabe

**Group**: close-and-report

**Goal**: Before a finished unit's worker is stopped, the manager tells it the unit is
over. The worker ends its own run, and the manager goes on when it has, when it says it
can't, or when ten minutes are up.

**Acceptance Criteria**:

- [ ] `unit-due.sh` prints `retire <topic>` for a row that reads `landed` or `ended`,
  and for a `kept` row only when what the DESIGN's outcome table names has changed. It
  is quiet for ten minutes after an ask or an attempt, and while a worker stopped
  meanwhile still reads as running
- [ ] `close_run` sits between the retire route and `teardown`. An engine test for each
  of its four words shows where it goes: nothing to close, ask now, still waiting, too
  late. A unit that isn't ended passes through with nothing asked
- [ ] For a unit sent out twice whose two workers are both alive, each is asked, one per
  visit, before `teardown` is reached, and the record holds an ask and an answer for each.
  What `teardown-locate.sh` prints for a unit sent out once is unchanged, so the handoff
  check reads it as before
- [ ] `worker-run-close.sh message` prints the `=== UNIT OVER ===` block with the unit
  and `landed` or `ended`, and nothing else. A rerun for the same dispatch prints the
  same block and adds no second entry
- [ ] The rendered brief says to act on that block only when it comes from the session
  that dispatched the worker and names its own unit. It says to commit and push first,
  write what only the worker knows on its own pull request or issue, run
  `end-unit-run.sh` by the path the brief gives, and reply with the comment's link and the
  script's last line. It says to raise no question and start nothing else
- [ ] After `unit-ended` on a leg, the log shows the unit going from the leg to
  `close_run` and `teardown`, with no visit to verification, a re-brief, the
  blocked-worker route or the origin hold (`leg-origin.sh` code 5)
- [ ] A `unit-ended` result for a unit still open is recorded as `Run ended early:`,
  reported once, and leaves the unit open
- [ ] A worker with no leg is read from koto's listing. When its run is at `unit_ended` and
  the unit is still open, `unit-due.sh` prints `early <topic>` once, having written the
  same entry and item. Shown by an engine test that starts from `wait`
- [ ] With the clock set by the test, `wait-watch.sh` ends its wait with `cause=bound`
  when an ask turns ten minutes old, and when a teardown niwa couldn't check does. A
  time already acted on never ends a second wait
- [ ] The record says how each ask ended: the run closed, no answer within 10 minutes,
  the worker said it can't and why, or not reachable. A `cannot-end` line from any
  session but the worker asked is ignored
- [ ] `/deliver`, `/execute`, `/scope` and `/work-on` workers with child runs open each
  end with every one of them `terminal`, and no question of theirs is open
- [ ] The loop reference states the ten minutes, and the state-key reference lists the
  entries and the outcome word. A script-graded eval covers the close message

**Dependencies**: Blocked by <<ISSUE:2>>, <<ISSUE:3>>, <<ISSUE:4>>, <<ISSUE:5>>

**Type**: code

**Files**: `skills/coordinate/scripts/worker-run-close.sh`, `skills/coordinate/scripts/teardown-locate.sh`, `skills/coordinate/scripts/unit-due.sh`, `skills/coordinate/scripts/leg-origin.sh`, `skills/coordinate/scripts/wait-watch.sh`, `skills/coordinate/scripts/render-brief.sh`, `skills/coordinate/references/brief-template.md`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`

### Issue 7: feat(coordinate): the teardown cancels what a stopped or gone worker left running

**Repo**: tsukumogami/shirabe

**Group**: close-and-report

**Goal**: Once the archive is written, the pass cancels each run still going in an ended
unit's instance and records it, so niwa can remove the instance with no person involved.
Covers [#2843](https://github.com/tsukumogami/shirabe/issues/2843).

**Acceptance Criteria**:

- [ ] For a stopped worker whose unit ended, koto lists its run as `cancelled` afterwards
  and prints its log. The archive's copy holds no cancel event, and the archive comes
  before the cancel in the manager's log
- [ ] The cancel is refused, with nothing cancelled, when any one of these fails or can't
  be read, each shown by its own case: this run dispatched the worker; the unit has
  ended; niwa lists no live session and Claude Code no live job; the archive's manifest
  is complete
- [ ] Only runs anchored at the instance's path or below it are taken. A case with a
  sibling directory whose name starts with the instance's name cancels nothing there
- [ ] Children go first, and the unit's request is abandoned before the first cancel, so
  no leg is left with a result from it. `wait-target.sh` skips that leg
- [ ] Each cancelled run has one `Run cancelled:` entry with the manager as the one who
  did it and the reason that fits, one case for each: `worker gone`, `worker stopped`,
  `no close within 10 minutes`, `worker could not end it`, `worker not reachable`. A rerun after a cut between the cancel and
  the entry writes the entry once
- [ ] When koto refuses, the entry gives koto's message and the pass goes on. With one
  run finished and one still going in the same instance, only the second is cancelled
- [ ] Retiring the unit afterwards doesn't abandon its request a second time
- [ ] A worker removed before the teardown leaves the record on that same visit, with
  the archive of what survived, also when its run had an event in the last ten minutes.
  For a unit still open that recent event refuses the removal, as it does today
- [ ] A unit sent out twice has both workers torn down by one pass, each for the runs in
  its own instance. Both are stopped first when both are alive, and the handoff check
  asks a comment of the latest only. One that can't finish
  doesn't stop the other, and the row leaves only when both are done
- [ ] No script, directive or reference under `skills/coordinate/` uses the removing form
  of koto's cancel or removes a session, checked by a search in the suite. The fixtures pass on koto 0.59.2
  and 0.60.0
- [ ] `SKILL.md`'s rule, the loop reference and the template's passage each state the
  exception and keep the rest. The copies in the scope and deliver skills are unchanged
- [ ] `skills/coordinate/requires.tsv` gives niwa 0.66.0 as the version a teardown needs,
  with the reason

**Dependencies**: Blocked by <<ISSUE:6>>

**Type**: code

**Files**: `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/scripts/teardown-locate.sh`, `skills/coordinate/scripts/teardown-handoff.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/wait-target.sh`, `skills/coordinate/SKILL.md`, `skills/coordinate/requires.tsv`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/teardown-agent.md`, `skills/coordinate/references/state-keys.md`

### Issue 8: test(coordinate): one ended unit goes from its last prompt to an empty instance

**Repo**: tsukumogami/shirabe

**Group**: close-and-report

**Goal**: The real templates and the real koto take an ended unit from one prompt to its
instance gone, for a worker that is alive, one that is stopped and one that is gone. This
is what shows the parts agree before anything ships.

**Acceptance Criteria**:

- [ ] Three engine tests, with stand-ins for niwa, GitHub and Claude Code, each start
  from an ended unit and one prompt. Each ends with no running run in the instance, the
  removal asked for once, the row gone, and the manager at its waiting state
- [ ] After all three in one record, koto lists the live worker's run as finished, and as
  cancelled only the runs of the stopped worker and the gone one
- [ ] A fourth, with a stop the hook refuses, ends with the run still `running`, the row
  `kept`, one report item, and the second unit dispatched
- [ ] A fifth, with a live worker that never answers, shows the stop and the cancel after
  the bound, with the clock set by the test, and the record saying why
- [ ] A manager run opened on v0.76.0 with a unit at `teardown` resumes on this branch
  and finishes that teardown. After the last merge of main the compatibility number is
  main's plus one
- [ ] Every test runs koto in a temporary home with the session backend and bucket
  settings cleared, and passes with niwa absent from the host
- [ ] `scripts/check-skill.sh --changed coordinate` passes, and a test exists for each of:
  a stop the hook refuses, an instance niwa can't check, a teardown defect, a run already
  cancelled, two runs in one instance, a worker that can't end its run, and a worker with
  no leg
- [ ] A search of this pull request's files, commit messages, title and body finds no name, link or
  path of a private repository, no real session's name and no person's name

**Dependencies**: Blocked by <<ISSUE:7>>

**Type**: code

**Files**: `skills/coordinate/scripts/unit-close_engine_test.sh`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Issue 9: feat(question): the owner's typed word about a unit is recorded as a ruling

**Repo**: tsukumogami/shirabe

**Group**: handled-outside

**Goal**: One command turns what the owner just typed into a settled decision that names
the unit and points at the turn, and a second form checks such a decision later. No
session can make one from a message the owner didn't type.

**Acceptance Criteria**:

- [ ] `shirabe question ruling --in <session> --unit <topic>` prints `<session> <id>`
  when the session's latest turn was typed by the owner and names the unit as a whole
  word: its topic, the URL of its issue or pull request, or `#<n>` when one row alone has
  that number. The decision holds the owner as decider, the pointer `unit:<topic>`, the
  typed text and the turn
- [ ] It exits 9 and records nothing for a message another session sent, a wake-up, the
  session's opening turn, a turn that names no unit or another one, and a number two rows
  share. Each refusal says which it was
- [ ] `ruling --verify` answers yes only when the cited turn is typed and isn't the
  opening one, its session is in the manager run's `sessions` list, it is later than the
  unit's latest dispatch, and it names the unit. Otherwise it names the first that fails.
  A missing or unreadable list refuses every turn
- [ ] Both forms use the typed-turn check `answer --typed` uses, not a second reader of
  the harness record
- [ ] `docs/guides/question-commands.md` describes both forms and their exit codes, and
  `skills/coordinate/requires.tsv` declares them

**Dependencies**: None

**Type**: code

**Files**: `crates/shirabe/src/question/mod.rs`, `crates/shirabe/src/question/ruling.rs`, `docs/guides/question-commands.md`, `skills/coordinate/requires.tsv`

### Issue 10: feat(coordinate): a unit handled outside the run closes on the owner's word

**Repo**: tsukumogami/shirabe

**Group**: handled-outside

**Goal**: The owner, or the session that dispatched the manager, says a unit is handled
elsewhere and the manager closes it or says exactly what is in the way. Covers
[#2959](https://github.com/tsukumogami/shirabe/issues/2959).

**Acceptance Criteria**:

- [ ] After the owner types that a unit with no open pull request is handled, with a
  reason, the row reads `ended` and the record holds the reason, the owner as the one who
  decided, and a typed turn as the route. The log holds no directed transition, and the
  owner ran no command
- [ ] For a unit whose pull request is open, or whose branch holds unmerged work, or for
  which a read failed, the unit stays open, and its phase is unchanged while its worker
  is still listed. The manager's reply names each such thing
  and what to do about it, and the record holds one `Instruction waits:` entry
- [ ] The reply to a closure names the unit and quotes the words it acted on, taken from
  the cited turn
- [ ] When the dispatching session asks, the reply holds one `koto decisions record`
  command with the unit filled in. After that session runs it, one more prompt closes the
  unit and the record names that session
- [ ] The same words from a worker or a sibling close nothing and are recorded as
  `Instruction not taken:` with the sender
- [ ] `unit-prs.sh` refuses, as `not-typed`, a decision that names a person and fails
  `ruling --verify`, wherever it was recorded, and as `not-dispatcher` one by a session
  that neither dispatched the manager nor took over from the one that did. A manager's
  own judgment closes nothing
- [ ] With a `shirabe` that has no `ruling`, `unit-handled.sh` closes nothing and names
  the version that has it
- [ ] After the last merge of main the compatibility number is main's plus one, and a
  manager run opened on v0.76.0 resumes at its waiting state
- [ ] A search of this pull request's files, commit messages, title and body finds no name, link or
  path of a private repository, no real session's name and no person's name
- [ ] The loop and state-key references describe the route, and a script-graded eval
  covers a typed closure and a refused one

**Dependencies**: Blocked by <<ISSUE:2>>, <<ISSUE:9>>

**Type**: code

**Files**: `skills/coordinate/scripts/unit-handled.sh`, `skills/coordinate/scripts/unit-prs.sh`, `skills/coordinate/scripts/off-path-facts.sh`, `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/references/loop.md`, `skills/coordinate/references/state-keys.md`

### Gate: load-survival-landed

**Before**: Issue 1

**Condition**: every pull request of the plan drafted in tsukumogami/shirabe#2901 has merged to main, or that plan has been withdrawn.

## Dependency Graph

```mermaid
graph TD
    G0{{"load-survival plan merged"}}
    subgraph record_truth["record-truth"]
        I1["1: the row says a unit is over"]
        I2["2: gone worker, one prompt"]
        I3["3: cancelled leg not held"]
    end
    subgraph close_and_report["close-and-report"]
        I4["4: a run ends from any state"]
        I5["5: kept, reported once, slot free"]
        I6["6: live worker asked to close"]
        I7["7: the pass cancels what is left"]
        I8["8: whole path"]
    end
    subgraph handled_outside["handled-outside"]
        I9["9: typed ruling"]
        I10["10: closed on the owner's word"]
    end

    G0 --> I1
    I1 --> I2
    I1 --> I3
    I1 --> I5
    I2 --> I6
    I3 --> I6
    I4 --> I6
    I5 --> I6
    I6 --> I7
    I7 --> I8
    I2 --> I10
    I9 --> I10

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4
    classDef needsDesign fill:#e1bee7
    classDef needsPrd fill:#b3e5fc
    classDef needsSpike fill:#ffcdd2
    classDef needsDecision fill:#d1c4e9
    classDef tracksDesign fill:#FFE0B2,stroke:#F57C00,color:#000
    classDef tracksPlan fill:#FFE0B2,stroke:#F57C00,color:#000

    class I4,I9 ready
    class I1,I2,I3,I5,I6,I7,I8,I10 blocked
```

**Legend**: done (green), ready (blue), blocked (yellow), needsDesign (purple), needsPrd (light blue), needsSpike (red), needsDecision (lavender), tracksDesign and tracksPlan (orange)

## Implementation Sequence

### Order

`record-truth` first: issue 1, then 2 and 3 in either order. Then `close-and-report`
and `handled-outside`, which don't need each other. Both change the coordinate template,
its references and `requires.tsv`, so whichever merges second takes main in and moves the compatibility
number again. The critical path is 1, 2, 6, 7, 8, with 3 and 5 beside 2.

Issues 4 and 9 touch nothing the load-survival plan touches, and need nothing from the
others. They can be written at any time, though each merges with its group.

### After the load-survival plan

[#2901](https://github.com/tsukumogami/shirabe/pull/2901) holds a plan, in
`docs/plans/PLAN-cf4-steps-survive-load.md` on its branch, that changes the same skill.
This plan goes after it. Its issues touch these files too:

| Its issue | Shared with this plan | Issues here |
|---|---|---|
| 1, scripts can be run again | `dispatch-worker.sh`, `pick-facts.sh`, `teardown-defect.sh`, `state-holding.sh` | 1, 2, 5, 7 |
| 2, each outside read once | `pick-facts.sh`, `dispatch-worker.sh`, `teardown-handoff.sh`, and the suites that count a step's reads | 1, 2, 5, 7 |
| 4, quiet check through the runner | `coordinate.md` and its compatibility number | 2, 3, 5, 6, 7, 8, 10 |
| 6, no 30-second budgets | `reconcile-pass.sh`, `state-common.sh`, `teardown-pass.sh`, `teardown-handoff.sh` | 1, 5, 7 |
| 7, every state waits for a slow read | `wait_leg`, `off_path_facts`, `merged_facts`, `pick_facts` and the four teardown states in `coordinate.md`, and `MAINTAINING.md` | 2, 3, 5, 6, 7, 10 |
| 8, manager commands return in time | the start of each script the manager runs, the teardown ones included, and the teardown agent's text | 1, 2, 5, 6, 7, 10 |

Its issues 3, 5 and 9 share no file with this plan, but 3 and 5 build the runner that 7
and 8 use, and all of 3 to 9 land in one pull request.

The DESIGN needs only that plan's first two issues merged before work on the manager's
side starts. This plan waits for all of them. The runner changes how every command state
is written, and a state or script added before it would be converted by one side or the
other. If the wait turns out long, `record-truth` is the part that could go ahead after
the first two, since it adds no state and one script that only reads. That is a change to the
gate above, not to the issues.

Once the runner is on main, `close_run` is written as the other command states are, the
new scripts the manager runs (`worker-run-close.sh`, `unit-handled.sh`, `unit-due.sh`)
hand themselves over the same way, and their reads get rows in that plan's read
inventory. The suites it adds fail otherwise, so this needs no check of its own.

### Other open pull requests

[#2926](https://github.com/tsukumogami/shirabe/pull/2926) changes the coordinate
template, the schema, `reconcile-pass.sh` and `report-item.sh`.
[#2889](https://github.com/tsukumogami/shirabe/pull/2889) and
[#2965](https://github.com/tsukumogami/shirabe/pull/2965) change the work-on template,
and the first also changes execute's. None of them blocks this work. Whichever lands
later merges main, and a conditional edge one of them adds to a worker template needs
issue 4's condition, which koto's compiler asks for.

### Keeping the second pull request readable

Most of its lines are mechanical. Issue 4 adds one edge to each of 129 states and one
condition to about 630 existing edges, so it goes in commits of its own, one per
template, that hold nothing else. A reviewer reads the pattern once and lets the test
speak for the rest. Issues 5, 6, 7 and 8 follow in that order, one commit or more each,
with the coordinate suites green after each.

### Which criteria each issue meets

The numbers are the requirements document's acceptance criteria. The sandbox checks among
them need a real manager with real workers on a release that has the work, so they are
run after each release. The tests named above stand in for them before the merge.

| Issue | Acceptance criteria |
|---|---|
| 1 | AC25 (the row), AC30 (landed unit) |
| 2 | AC23, AC24, AC25 |
| 3 | AC8, AC9, AC31 (no private names) |
| 4 | AC10, AC11 (the ending itself), AC30 (states that can't end) |
| 5 | AC15 to AC21, AC30 (refused stop, unable to check, defect) |
| 6 | AC10 to AC13, AC30 (can't end, no leg), AC31 |
| 7 | AC1 to AC7a, AC13, AC22, AC30 (already cancelled, two runs), AC31 |
| 8 | AC14, AC29, AC30 (the list as a whole), AC31 (no private names) |
| 9 | AC26 (the record of the turn) |
| 10 | AC26, AC27, AC28, AC30 (sibling, own judgment, unmerged work), AC31 (no private names) |
