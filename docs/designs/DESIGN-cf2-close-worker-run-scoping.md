---
schema: design/v1
status: Planned
problem: |
  A coordinate manager records a unit as ended and has nothing that closes
  its worker's koto run. No worker workflow can end early on its manager's
  word, a cancel from outside the worker sends the manager to a hold only
  its owner can leave, the teardown pass's failures stay in the record and
  never reach a report, a refused stop fits none of the teardown step's
  answers, and the off-path exit never rewrites the phase of the unit it
  closed or refused.
decision: |
  Every worker template gains one terminal, `unit_ended`, that a worker can
  reach from any state by a directed transition. The row's phase says when a
  unit is over, and one script names the units that need a visit. A new
  `close_run` state asks a live worker to end its own run and gives it ten
  minutes. The teardown pass then archives, cancels what is still running and
  asks niwa to remove the instance, and never with the flag that discards
  work. The leg check reads what a result says before who wrote it, so a
  cancellation never waits on the owner. A stop or a removal that can't
  finish is recorded with its reason, reported once and frees the slot. A
  unit whose worker is gone, or that the owner or the dispatching session
  says is over, closes with its pull request left open and named.
rationale: |
  The parts share one fact, that the unit has ended, and read it from one
  place, so the cap, the cancel, the leg check and the list of due units
  can't disagree. The order archive, cancel, removal sits inside one script
  that can be rerun. The cost is about 630 added conditions in the worker
  templates that do nothing in normal use. It was preferred over a new koto
  feature because it needs nothing koto hasn't released, and over
  the stop routes that exist because most states have none.
upstream: docs/prds/PRD-cf2-close-worker-run-scoping.md
decision_provenance: inline-resolved
---

# DESIGN: Closing a Worker's Run After Its Unit Ends

## Status

Planned

## Context and Problem Statement

The requirements in `docs/prds/PRD-cf2-close-worker-run-scoping.md` ask for
five behaviors from the coordinate skill once a unit is recorded as ended.
Each lands on a different part of the skill, and the parts were built at
different times with different assumptions.

**The worker's run.** A worker runs one of four workflows (`/work-on`,
`/scope`, `/execute`, `/deliver`). Each template defines its own terminal
states and each terminal's `result:` map carries an `outcome` word that
koto promotes to the request leg. None has a route that means "my manager
ended this unit". The stop evidence that exists is per state, most states
have none, and the common routes pass through `decide_first`, which needs a
recorded question attempt or ends at `done_waiting`. On the manager's side,
`classify_report` accepts three verdicts for a worker-promoted result
(done, blocked, needs a fix) and routes none of them to teardown.

**The manager's cancel.** `teardown-pass.sh run --cleanup` archives the
worker's koto sessions into its manifest and closes none. The skill's rule
in `SKILL.md` forbids a cancel verb on a session the run didn't open.
`koto cancel` takes no caller or reason, keeps the run's log unless given
`--cleanup`, and on a self-attached leg always promotes a failure result
with `outcome: cancelled` and `result_final_state: cancelled`, stamped with
the cancelling process.

**The leg check.** `wait_leg` runs `leg-origin.sh --gate`, which compares
the result's stamp with the worker's. A result stamped by any other session
exits 4 and routes to `origin_hold`, whose only exits are the owner's
accept or refuse. The gate doesn't look at what the result says, so a
cancellation is held like a claim of finished work.

**Teardown outcomes.** The pass writes `Teardown held:` (with niwa's
detail), `Teardown kept:` (with the items, not niwa's reason) and
`Teardown defect:` entries. `report-item.sh` queues items for the next
report and has a `hook-stop` kind, but only `need-check.sh` calls it. The
`teardown` directive tells the manager to stop the session "by its id" and
names no command; its three answers are stopped, removed and kept. The cap
counts a row as active unless it is parked, merged, stopped or its worker
is gone (`lib_active` in `state-common.sh`), so a unit recorded as ended
whose worker is still listed keeps its slot.

The pass also forces one kind of removal. When every item niwa holds has a
reason, it asks again with `niwa cleanup --discard-unpushed`. One of the
reasons is that an untracked file or a stash is scratch, because the unit's
record names no deliverable for it. So a file niwa counts as unique is
deleted on the manager's guess.

**The record.** `off-path-facts.sh` and `state-holding.sh` record an
ending and never write the unit's phase, so a landed or refused unit keeps
reading as executing. The exit refuses every unit with an open pull request,
a gone worker's included, and a present worker's pushed and unmerged work.
The `wait` directive never mentions the off-path
route, and nothing tells a manager what to do with a plain instruction that
a unit is over or handled outside the run: the `handled` outcome needs a settled
koto judgment whose subject is exactly `unit:<topic>`.

Another change is in flight on the same files: the plan for steps that
survive load reworks how every command state waits, how scripts finish when
rerun, and which commands a manager runs by hand. This design's states and
scripts follow that plan's conventions. Its work is ordered after that
plan's, except the worker's side, which shares no file with it.

## Decision Drivers

- The worker closes first; the manager's cancel is for a worker that is
  stopped or gone, without asking, once the unit is ended (decided upstream).
- No forced removal, and no question to a person for a teardown that
  couldn't finish (decided upstream). What niwa counts as unique keeps its
  instance, and that rule is the boundary: "exists nowhere else" means that
  here and nothing wider.
- Ending a unit touches nothing on GitHub: open pull requests and pushed
  branches stay, and the record names them.
- shirabe's side only: koto's cancel and niwa's removal are used as they
  are today. Minimum versions are koto 0.59.2, one patch above what shirabe
  requires today, and niwa 0.66.0.
- One close route for the five templates of the four worker workflows, so a fifth workflow or a new
  state can't miss it, and an engine test can enforce it.
- The manager's template grows as little as possible: every new state costs
  a compatibility entry, a waits row, a diagram edit and an engine test, and
  the `wait` directive is near its byte ceiling.
- Deterministic steps go in scripts with unit tests; the template routes on
  their exit codes. A script finishes when rerun.
- It holds on koto 0.60.0 as well as on the minimum, since hosts upgrade at
  different times.
- A run started on an earlier release (0.75.0, 0.76.0, 0.76.1) resumes on the
  one that carries this.
- The origin hold keeps its job for results that claim work.

## Considered Options

### Decision 1: How a worker ends its own run

Resolved inline.

A worker told its unit is over may be at any state of its workflow. Together
the five worker templates (`/execute` has two) hold 129 states that aren't
terminal, and most have no edge a worker could take to stop. koto has no
template-wide exit: a run moves only along an edge the current state
declares, and that holds for a directed transition (`koto next --to`) too.
So the question is how to give every state an edge to one ending without
changing what any state does today.

koto also refuses a state whose conditional edges could both match. Two
edges must share a `when` key with values that can't both hold. Many worker
states have edges that read only a gate's result, so a new edge that reads
an evidence field shares nothing with them.

Key assumptions:

- The states keep the shape they have on main after v0.76.1. A template that
  changes before this is built changes the counts, not the approach.

#### Chosen: one `unit_ended` terminal, reached by a directed transition

Each worker template gains a terminal state `unit_ended` whose result
carries `outcome: unit-ended`, a word no other terminal uses. It is a failure
terminal, so a parent run that reads its children's success, as `/execute`
does with its issues, never takes one ended this way for finished work. koto
still lists the run as finished, not cancelled. Each template also declares a variable, `UNIT_ENDED`, that nothing ever sets. Every
non-terminal state gains an edge to `unit_ended` that requires the variable
to be set, and every existing conditional edge gains the opposite condition:

```yaml
transitions:
  - target: unit_ended
    when:
      vars.UNIT_ENDED:
        is_set: true
  - target: scrutiny
    when:
      implementation_status: complete
      vars.UNIT_ENDED:
        is_set: false
```

The new edge can never fire by itself. The worker takes it with
`koto next <run> --to unit_ended`, which needs the edge to be declared but
not its condition to hold. The edge depends on no gate, so a failing gate
doesn't block it, a non-overridable one included.

This was tried on copies of the five templates with koto 0.59.2, in an
isolated home. All five compiled, and a run started at each of the 129 states
reached `unit_ended` with the right outcome on the first call. On a bound
request leg the result is promoted as a failure with `outcome: unit-ended`.
A state whose only
edge is unconditional gets the condition on that edge. A state that mixes
conditional edges with an unconditional fallback keeps the fallback as it is.

The compiler enforces most of the rule afterwards: a conditional edge added
without the condition doesn't compile. A test covers the rest, a state added
with no edge to `unit_ended`.

#### Alternatives Considered

**An evidence field of its own (`unit_over: yes`) on every state**: the
worker submits it like any other answer. Rejected because koto refuses to
compile it. Tried on the same copies, all five templates failed on edges
that share no field.

**A new value in the field each state already routes on**: `unit_ended`
joins the state's own enum. Rejected because it fits 44 of the 95 states
that accept evidence with a single field and one more with several, and none
of `/deliver`'s three. The rest have an edge that reads only a gate.

**The stop routes that exist (`blocked`, `bail`, `decided_next: stop`)**:
Rejected because most states have none, they record a question attempt or end
waiting on one, and their outcome words already mean something else to the
manager.

**A koto feature that lets a template declare an exit from any state**: it
would replace about 630 added conditions with one line. Rejected for this change
because it would make the work wait on a koto release. It is worth
proposing, and the edges can be removed if it ships.

**The worker cancels its own run**: Rejected because koto would list the run
as cancelled, which is what the live case must not show.

### Decision 2: Where the close, the wait and the cancel live

Resolved inline.

Closing a run has a part only the agent can do, sending the worker a
message, and parts a script should do: listing which runs are still running,
telling whether the time allowed has passed, and cancelling. The cancel must
follow the archive and come before niwa is asked to remove the instance.

Key assumptions:

- `koto session list --execution-dir <instance>` lists every run anchored in
  an instance with its status: `running`, `terminal`, `cancelled`,
  `unreadable`, or `replaced` for a run an older koto closed that way, which
  counts as finished. It also lists the
  sessions koto keeps for its own bookkeeping, one `anchor` for each agent
  session, which never finish and are told apart only by a `kind` field. It leaves out
  a session whose directory or log header can't be read. koto 0.59.2 warns on
  stderr when it does, naming the session; 0.59.1 says nothing, so a run could
  go unseen with no trace. That is why the minimum is 0.59.2. It counts
  in `excluded_remote_only` the sessions it knows only from another host.
- Ten minutes is long enough for a live worker to take one turn.

#### Chosen: a `close_run` state before `teardown`, and the cancel inside the pass

A new manager state, `close_run`, sits between the retire route and
`teardown`. Its action is a new script, `worker-run-close.sh`, which reads
the unit's row, niwa's listing and koto's listing and seals one word for the
template to route on. When the worker is alive and has a run still going,
the manager sends one message and goes back to its hub, so other units move
meanwhile. The one watcher the manager already arms wakes it when the time
is up: `wait-watch.sh` ends its wait at the earliest close deadline in the
record when that comes before its own two-hour bound. No timer is added. That
visit finds the run closed or the time passed, and goes on to `teardown`.

The cancel is a step of `teardown-pass.sh`, between the archive and the ask.
The pass is the only place that knows its archive is whole, and the order
inside one script survives an interruption.

#### Alternatives Considered

**Put it all in the `teardown` directive's prose**: no new state. Rejected
because nothing would hold the order archive, then cancel, and the bound
would be the agent's own judgment.

**A cancel state after the pass**: Rejected because the pass asks niwa in
the same run, so the cancel would come after the removal it should clear.

**Cancel when the unit is recorded as ended**: Rejected because the archive
would no longer show the run as the worker left it.

**Wait inside `close_run` until the worker answers**: Rejected because one
slow worker would hold every other unit for up to ten minutes.

### Decision 3: Reading a leg that a cancellation resolved

Resolved inline.

`leg-origin.sh --gate` compares who wrote a result with who was dispatched,
and sends every mismatch to a hold only the owner can leave. A cancellation
fails that comparison whenever anyone but the worker made it, although it
claims no work that would need confirming.

Key assumptions:

- A unit's request holds only that unit's legs, so abandoning it costs
  nothing else. `dispatch-worker.sh` opens one request per unit.
- `koto cancel` writes nothing to a leg that is no longer open. Tried on
  koto 0.59.2: after the abandon, the cancel succeeds and the leg stays
  abandoned with no result.

#### Chosen: the gate reads what the result says before who wrote it

`leg-origin.sh --gate` gets two more exit codes, for results that claim no
finished work. Code 5 is the close the manager asked for: the outcome is
`unit-ended` and the record shows the unit as ended. It routes to
`close_run`. Code 6 is a run that stopped with nothing to verify: a
cancellation not made by the worker (`result_final_state` and outcome
`cancelled`, and a stamp that isn't the worker's or can't be compared), or a
`unit-ended` result
for a unit that is still open. It routes to `leg_spent`, the route a leg with
no usable result already takes, with an entry in the record and an item in
the next report. Every other result is judged as before, so a claim of
finished work that can't be confirmed still goes to the owner.

A record that kept no harness id has nothing to compare a stamp with. Today
that alone gives code 3, unchecked, and the owner is asked. Codes 5 and 6 are
decided from the result's content first, so it no longer matters for them: a
`cancelled` result gives 6 and the entry says its origin wasn't checked, and a
`unit-ended` result gives 5 for an ended unit and 6 for an open one. Code 3 is
left for a result that claims work.

For the manager's own cancel, the pass abandons the unit's request first.
Retiring a unit already does that, only later. The leg is then closed when
koto cancels the run, and there is no result to misread.

`leg_spent` today offers two moves: replace the leg, or surface it. A
stopped worker whose run someone else cancelled fits neither without asking
a person. It gains a third, `left`, which changes nothing and lets the next
read of niwa decide.

#### Alternatives Considered

**Exempt only a cancel stamped by the manager's own session**: Rejected
because a cancel by a third session would still stop the whole run, which is
the case #2912 reports.

**A hold that asks the escalation target instead of the owner**: Rejected
because it still makes every unit wait on an answer about a result with no
work in it.

**Rely on abandoning the request alone**: Rejected because it covers only
the cancels this manager makes.

### Decision 4: A stop or a removal that can't finish

Resolved inline.

Each failure has to leave the teardown step, keep niwa's or the hook's own
words, reach the next report once, and stop holding a slot.

Key assumptions:

- A workspace that lets a manager dispatch a worker lets it run
  `niwa stop` on that worker. niwa's own rule allows it for a session's
  dispatch subtree. A hook that refuses is the case this decision handles.

#### Chosen: what niwa holds stays, the recording scripts queue the report item, and an ended unit is off the cap

The forced ask goes. `account_and_discard` and its scratch rule leave
`teardown-pass.sh`, and `--discard-unpushed` with the arguments that served
it leaves `teardown-ask.sh`. A held answer still gets one round of acts,
since the acts only save work or let go of it: they push commits, commit and
push changed tracked files and the files the unit's record names, try a
release, or stop the unit's own session. When one of them did something, niwa
is asked once more. When none could, as for a stash or a file nobody
recorded (the act's exit 1), the pass ends `kept` at once, where today it ends
as a defect. The act's exit 13, a lineage that doesn't match, stays a defect,
and so does its exit 2, an answer or a workspace root it can't read. Its exit 5, a clone that can't be read, stays a pass to try again.
Whatever niwa holds after that is kept and reported. With no forced ask there is nothing left to bundle or to
account for, so the archive's `bundles/` and `coord/teardown_judgment.json`
are no longer written.

A normal merged worker doesn't need the forced ask. niwa's scan lets a
branch go when merging it into some commit of the default branch since the
fork changes nothing, which is what a squash merge looks like. Tried on this
repository's last 100 merged pull requests, that test held at the merge
commit for all 100. A release (`niwa release add`) isn't an alternative:
niwa takes one only from a person's shell outside every instance, so a
dispatched manager's is refused. The act that tries one stays, for a manager
a person started from such a shell, and nothing here counts on it.

These things still go when an instance is removed, each for a stated reason:

| What goes | Why it is safe |
|---|---|
| commits whose changes are on the default branch | niwa compared the content with GitHub's current default branch |
| commits on a branch GitHub has now, with an open pull request or none | niwa read the branch from GitHub, and nothing there is about to delete it |
| commits a release names | a person made the release. niwa checked that a merged pull request's head holds them, unless the person recorded it as unchecked |
| the job files: `state.json`, `timeline.jsonl` and the job's `tmp/` | the pass copied them to the archive first and checked its manifest. A file written anywhere else in the job's directory isn't copied, and goes with the job unless niwa counts it as unique (below). The transcript and the koto sessions stay where they are, and are archived too |
| build trees in the job's `tmp/` (cargo targets, `node_modules`) | they can be built again, and the archive's `SKIPPED` lists each |

A commit on a branch whose pull request was closed unmerged isn't in the
table. niwa holds it, so the instance stays.

niwa gives every path it finds one class, and its removal rule keeps the
instance for a unique one. niwa's scan, which the first question and `niwa
cleanup` both run, also holds it for any untracked file in a clone that git
doesn't ignore, whatever its class. The rest goes without anyone having shown
it exists elsewhere, because niwa's rule doesn't count it as unique:

- files that match niwa's list of leftovers (`*~`, `*.swp`, `*.swo`, `.#*`,
  `.DS_Store`, `__pycache__/`, `.pytest_cache/`) or the patterns the workspace
  declares disposable, outside every clone, and inside one when git ignores
  them;
- files git ignores, by the repository's rules or by the clone's own
  `info/exclude`, unless the workspace sets `ignored_files = "unique"` or niwa
  can't read the workspace's settings;
- build trees in a clone that git ignores: a directory the workspace declares
  as one, or one with a `CACHEDIR.TAG`, whatever `ignored_files` says;
- files niwa's own setup generated that nobody has changed since, and the ones
  niwa takes as its own by name or place, such as its entries under `.niwa/`;
- every file in the job's directory, in `tmp/` or not, unless the workspace
  sets `job_scratch = "unique"`, a handoff brief may be in it, or niwa can't
  read the workspace's settings. `state.json` and `timeline.jsonl` at its top
  go in any case, as Claude Code's own. The pass has archived those two and
  `tmp/`, so what is lost is a file written elsewhere in that directory;
- commits only a reflog still reaches, as after an amend or a reset. niwa
  doesn't judge these, so they have no class.

A path a person released with `niwa discard` still holds the instance here,
since `niwa cleanup` doesn't read that record.

A pattern the workspace lists as unique wins over the class a path would
otherwise get. It has to match the path niwa looks at, and niwa takes some
directories whole, its own under `.niwa/` among them: with `notes/` ignored in
a clone, or disposable outside one, `notes/` or `notes/**` keeps it and
`notes/plan.md` doesn't. No pattern
keeps a commit only a reflog reaches. A tracked file
with changes, a stash, and a read of a clone that fails each keep the instance.

**A file niwa was told to keep holds the instance here.** niwa's keep record,
`.niwa/keep.json`, names files a reap has to move to niwa's kept set before it
removes the instance. The teardown removes with `niwa cleanup`, which moves
nothing, so a named file would go with the instance. The pass's first question
to niwa on each ask is `niwa reap --verdict-only --json`, which removes
nothing and lists each path with its class under `units[0].paths`. Today
`teardown-ask.sh` reads only the checks in that answer. It now reads one class
too. When the answer is `removed` and any path has the class `kept`, the
answer is taken as `held`. `niwa cleanup` isn't run, on the first ask or the
second, and no act touches the file.

`.niwa/keep.json` counts as such a path. niwa gives it that class only when it
can be read and names at least one file, and it can be the only sign there is.
A named file gets no line of its own when niwa takes the directory around it
whole: an ignored directory or a build tree in a clone, or a disposable
directory outside the clones. A rule that left the record itself out would
lose that file. There is one held item for each path of the class, and the one
for `.niwa/keep.json` says that it names files niwa has to move first and that
some may not be listed. niwa puts a directory whose files all share a class on one line,
and that line counts the same. When `paths` is missing beside `removed`, or
has a shape the script doesn't read, the answer is one that couldn't be
checked. That takes in an entry that isn't an object, one without a string `path` or
`class`, and a class outside the eight niwa has today, so a renamed `kept`
never reads as nothing kept.

The pass then ends `kept`, like any held instance. Nothing is forced. niwa's
own reap clears it by moving the file and removing the instance, after which
niwa stops listing it, or a person settles the record. The reap takes a stopped
worker's instance only once it carries a retire mark, from the workspace's
`[session.over]` command or a person's `niwa retire`, and the report item says so. An instance whose named
files are all tracked, or moved already, is held too, until that reap. The
other classes stay unread, since they wouldn't change what the manager does.

These are niwa's rules, and a change to them belongs there. The brief is where
a worker is told to commit what matters.

The scripts that write the `Teardown held:`, `Teardown kept:` and `Teardown
defect:` entries already hold niwa's reason, and each entry now carries it.
The report item is queued only once an outcome is final. A `Teardown held:`
entry isn't: it is written at the first ask, before the pass tries to clear
what niwa named, so it queues nothing. Each final outcome has one place that
queues it:

- `teardown-pass.sh`, for a pass that ends `kept`, which goes back to
  `record`;
- `teardown-defect.sh`, for everything else, since every defect and every
  refused stop ends at `teardown_defect`.

A defect can have two entries today, the pass's own and the state's. The pass
queues nothing for its own. When the pass recorded a cause on this visit,
`teardown-defect.sh` takes that cause and niwa's reason from
`coord/teardown_defect/<instance>.json`, and otherwise uses the cause it
works out itself. Its own entry and the item are both keyed by the cause it
used, so a second, different defect gets its own. That file holds a key and a
fingerprint today. It gains the reason and the visit's sealed handoff
verdict, which `teardown-defect.sh` can read too, so it can tell this
visit's cause from an old one. Both are written on every visit that records
or meets a defect, also when the same defect is already on the record and no new
entry is made. Today the script returns before it writes in that case, which
would leave an earlier visit's verdict there, and `teardown-defect.sh` would
take this visit's cause for an old one. The pass also writes the file for a clone it
couldn't read three times. When several dispatches fail in one pass, the item
names the first, and the record has an entry for each. `report-item.sh add` addresses
the item to the escalation target, and adds nothing for a repeat of the same
kind, step and target.

`teardown` names `niwa stop <instance>` and gains a fourth answer,
`stop-refused`, and a `why` field for the refusal's message. It routes to
`teardown_defect`, which records the cause and queues the item. The existing
`kept` answer, for a worker the manager leaves in place, now needs a `why`
too and takes the same route, so a worker left running is reported instead of
dropped.

The cap reads one definition, `lib_active`. It gains one condition: a row
whose unit has ended isn't active. That covers a kept instance, a refused
stop and a worker still listed, with no rule per case. After a refused stop
a live worker can therefore exist beyond the cap. The requirements ask for
that, and the report item tells the session above.

#### Alternatives Considered

**Tell the manager in prose to queue the item**: Rejected because the gap
today is that nothing calls the script.

**Ask the escalation target what to do**: Rejected because the next unit
would wait on the slowest reader.

**Free the slot when niwa stops listing the worker**: Rejected because a
kept instance would hold its slot for as long as it stays on disk.

**Keep the forced ask for commits, and drop only the scratch rule**: Rejected
because `--discard-unpushed` is one yes for whatever niwa's scan finds at
that moment. A file that appeared after the accounting would go with the
commits.

**Copy an untracked file into the archive and then discard it**: Rejected
because the requirements keep the instance, and because the copy would make
the archive the only home of work nobody has looked at.

### Decision 5: What the record shows, and closing a unit handled elsewhere

Resolved inline.

A row's phase has four values (scoping, scoping-ahead, executing, held), and
none of them says that the unit is over. Nothing reminds a manager
of the off-path route either. A `handled` closure needs a recorded decision, and today
someone has to record it by hand. And the exit's refusal of an open pull
request leaves a removed worker's unit, or one the owner calls over, open
until somebody visits GitHub.

Key assumptions:

- The harness record tells a turn the owner typed from a message another
  session sent. The shared typed-turn check already relies on this for
  typed answers.

#### Chosen: four more phases, one script that names what is due, and a typed instruction recorded by the manager

The phase gains `landed`, `ended`, `kept` and `worker-gone`.
`state-holding.sh`, which already writes the row at a landing and at an
off-path ending, writes the phase in the same write. It also writes the row
for a refusal, which today changes nothing.

The exit closes a unit with work left open in two cases. In the first niwa
no longer lists the worker, and the outcome is `ended`, or `landed` when a
pull request that finishes the unit had merged. In the second the
event cites a decision by the owner or the dispatching session, and the
outcome is `handled`, whether or not the worker is still there. The facts,
the entry and one report item name each open pull request and each unmerged
branch. A listed worker that nobody spoke about keeps today's refusals.

The off-path event also gains one optional field, `claim`, with the single
value `landed`, for a manager told that a unit landed. A claim can be wrong,
so it only narrows: with it, the exit closes the unit as landed or not at
all.

A new script, `unit-due.sh`, compares the rows with niwa's listing and the
units' pull requests and prints one line per unit whose situation has
changed since the manager last acted on it: `off-path <topic>` or `retire
<topic>`. The `wait` directive runs it on each visit and submits what it
names. `pick-facts.sh` uses the same function, and
`merged-facts.sh` refuses the ordinary merge event for a unit whose facts
are that a pull request was merged outside the merge step. It tests the
facts, not whether the line was printed, so the refusal holds on later visits
too.

For the owner's instruction, `shirabe question` gains a verb, `ruling`. It
uses the check `answer --typed` uses, that the session's latest turn is one
the owner typed. It also requires that turn to name the unit, by its topic
or by the URL or number of its issue or pull request when no other unit shares
it, and to be later than the unit's latest dispatch. It then records the judgment
with the owner as decider and the turn as evidence.

The off-path check today takes a decision from any session outside the
manager's run, and any that names a person. It is narrowed to two sources. A
decision that names a person counts, wherever it was recorded, only when it
carries a typed turn as its evidence. As today, it also has to point at this
unit and be recorded after the unit was sent out. All of that is read from
the recorded decision. A
decision a session made counts only when that session dispatched the manager,
or is the run that took over from the one that did. The requirements
rule out a closure on any other session's word. For the session above
the manager the rule stays as it is, and a script prints the one command
that session runs.

#### Alternatives Considered

**Parse the transcript in a coordinate script**: Rejected because it would
be a second reader of the harness record beside the one the CLI has and
tests.

**Let the manager record the decision on its own reading of who spoke**:
Rejected because a worker's message could then close a unit.

**Read the cited turn again when a decision is used**: Rejected because
these checks prevent mistakes, not bad faith, and `ruling` has already made
them on a turn that doesn't change afterwards.

**Drop the decision requirement for `handled`**: Rejected because who
decided would then rest on prose.

**A new row column for the ending**: Rejected because the phase already
answers "where is this unit", and a new column touches every reader of the
table.

**Keep the refusal, and only mark the row as worker gone**: Rejected because
the outcome asked for is a unit that reads as ended after one prompt, and
nobody in the run would ever settle the pull request.

**Close the pull request when its unit ends**: Rejected because it decides
something about work the manager was told nothing about.

## Decision Outcome

**Chosen: one ending for every worker state, a `close_run` state with the
cancel inside the teardown pass, a leg check that reads content before
origin, failures queued by the scripts that see them, and a phase that says
a unit is over.**

### Summary

When a unit ends, the record says so in the row's phase, and `unit-due.sh`
names the unit for retirement. The manager enters `close_run`. If the worker
is alive and its run is going, the manager sends one fixed message: the unit
is over. The worker's brief says what to do then: write down what exists only
in its head, then run `end-unit-run.sh`. That script ends the worker's child runs and then its own
at `unit_ended`. The result reaches the manager's leg as `unit-ended`, the
leg check recognizes it, and the manager goes on to `teardown`.

If the worker is stopped or gone, or doesn't close within ten minutes,
`teardown` stops the session with `niwa stop` when it is still there. The
pass writes its archive, abandons the unit's request, cancels what koto
still lists as running in that instance, records each cancel, and then asks
niwa to remove the instance.

If the stop is refused, or niwa won't remove the instance, the script that
sees it writes niwa's reason to the record and queues one item for the next
report. The ended unit's row reads `kept`, holds no slot, and the manager picks its next
unit. What niwa named as existing only there is still there. A
cancellation that somebody else made is recorded and never held for the
owner.

A unit can end while its pull request is open. The pull request and its
branch stay as they are, and the record and the next report name them.

### Rationale

The parts share one fact, that the unit has ended, and keep it in one
place. The cap, the cancel, the leg check and the due list share one test
of the row, `lib_ended`, so they can't disagree about which units are over. The order
that matters most, archive then cancel then removal, lives inside one script
that can be rerun.

The cost is spread over the worker templates: about 630 added conditions that
do nothing in normal use. It buys an ending that works from every state on
a released koto, with the compiler refusing most ways of
forgetting it.

## Solution Architecture

### Overview

The change has a worker side and a manager side. They meet at two
contracts: the close message the manager sends, and the outcome word the
worker's run puts on its leg.

```
unit ends -> row phase landed/ended -> unit-due.sh: "retire <topic>"
                                              |
                                          close_run
             worker alive, run going  /       |        \  nothing left to ask
        message, back to wait (<= 10 min)     |         \
   worker: end-unit-run.sh -> unit_ended      |          v
        leg result unit-ended ----------------+----> teardown (niwa stop)
                                                         |
                         teardown_handoff -> destroy: teardown-pass.sh
                           archive -> abandon request -> cancel -> ask niwa
                                                         |
                              removed: row leaves   refused: entry + report
                                                    item, phase kept, slot free
```

### Components

**Worker side**

- `skills/{work-on,scope,execute,deliver}/koto-templates/*.md`: the
  `UNIT_ENDED` variable, the `unit_ended` terminal, one edge per
  non-terminal state and the opposite condition on every other conditional
  edge. The five `.mermaid.md` diagrams are regenerated.
- `scripts/end-unit-run.sh` (new, shared): ends a run and its children. The
  worker runs it once.
- `scripts/unit-ended-edges_test.sh` (new): compiles each worker template,
  and fails naming the template and state when a non-terminal state has no
  edge to `unit_ended`. It then starts a run at each state and ends it.
- `skills/coordinate/references/brief-template.md` and `render-brief.sh`:
  the steps a worker takes when the close message arrives, with the script's
  path filled in at dispatch.

**Manager side** (under `skills/coordinate/`)

- `koto-templates/coordinate.md`: the `close_run` state, two edges out of
  `wait_leg`, `left` on `leg_spent`, `stop-refused` on `teardown`, off-path
  refusals routed through `record`, and the amended passage on moving another
  session's run. `coordinate.compat.json` is extended, so a run started on an
  earlier release resumes.
- `scripts/worker-run-close.sh` (new): reads for `close_run`, and prints the
  message.
- `scripts/unit-due.sh` (new): names the units that need a visit.
- `scripts/unit-handled.sh` (new): the handled-outside instruction and the
  reply to it, closed or refused.
- `scripts/teardown-pass.sh`: the cancel step, the archive of a worker with
  no Claude Code job, and no forced ask. `scripts/archive-common.sh`: the
  name of that archive. `scripts/teardown-locate.sh`
  and `scripts/teardown-handoff.sh`: every dispatch of the unit, a
  removed worker whose run was recently active, and a unit with work left
  open.
- `scripts/wait-watch.sh`: the times something falls due.
- `scripts/coord-verdict.sh`: codes for `close_run`'s five words, for
  `not-landed` and for `unit-waits`.
- `scripts/leg-origin.sh`, `scripts/wait-target.sh`: reading a cancelled leg
  and a closed one, and skipping an ended unit's abandoned leg.
- `scripts/teardown-ask.sh`, `scripts/teardown-pass.sh`,
  `scripts/teardown-defect.sh`: niwa's reason on every entry. The pass queues
  the report item for `kept`, and `teardown-defect.sh` queues every other.
  `teardown-ask.sh` also holds an instance with a file niwa was told to keep.
- `scripts/state-holding.sh`, `scripts/state-common.sh`,
  `scripts/state-schema.jq`, `scripts/progress-view.sh`,
  `scripts/reconcile-report.sh`: the four phases,
  `lib_ended`, the cap, and how they read. The last keeps a phase list of its
  own and reads one it doesn't know as `executing`, not verified.
  `scripts/reconcile-pass.sh`: phases for rows written by an earlier release.
  `scripts/quiet-check.sh`: skips a row for which `lib_ended` is true.
  `scripts/state-confirm.sh`, `scripts/state-stored-set.sh`: `phase_before`.
- `scripts/dispatch-worker.sh`: a replacement's phase, the
  identity it replaces kept, and the PLAN a worker was given, for
  which `scripts/state-schema.jq` gains an identity shape.
  `scripts/state-write-core.sh`: an identity write that names no PLAN keeps
  the one there. `scripts/dispatch-common.sh`: the PLAN of a row of an earlier release, from its leg key.
  `scripts/state-open.sh`: the PLAN settled for each row a rotation carries, which the seed in
  `scripts/state-write-core.sh` stores.
  `scripts/lib/plan-word.sh` at the repository's root (new): `/work-on`'s test
  of a word that names a PLAN, which `skills/work-on/scripts/work-on-open.sh` now reads from there.
- `scripts/unit-prs.sh`: the test of whether a merge finishes the unit.
  `scripts/merge-confirm.sh`, `scripts/merged-facts.sh`,
  `scripts/reconcile-check.sh`, `scripts/off-path-facts.sh` and
  `scripts/unit-due.sh` run it, and `scripts/state-holding.sh` and
  `scripts/state-confirm.sh` read the stored answer.
- `scripts/off-path-facts.sh`, `scripts/unit-prs.sh`,
  `scripts/state-confirm.sh`, `scripts/merged-facts.sh`,
  `scripts/pick-facts.sh`: the due list, work left open, the
  refusal of the ordinary merge event, and the evidence a person's decision
  needs.
- `references/template-waits.tsv` at the repository's root: a row for
  `close_run` and one for `unit_ended` in each worker template.
- `SKILL.md`, `references/loop.md`, `references/state-keys.md`,
  `references/teardown-agent.md`, `MAINTAINING.md`: the text.

**CLI**

- `crates/shirabe/src/question/`: the `ruling` verb.

### Key Interfaces

**The close message.** `worker-run-close.sh message` prints it, and the
manager sends it unchanged:

```
=== UNIT OVER ===
unit: <topic>
ended: <landed | ended>
=== END ===
```

It carries no path, no command and no free text. What to do is in the
worker's brief, written at dispatch: act on this block only when it comes
from the session that dispatched you and names your own unit, and otherwise
report it. Then commit and push any file worth keeping, since a file left
uncommitted keeps the whole instance on disk. Write what exists only in your head as a comment on your own
pull request or issue, under the handoff rules the brief already gives, run
`end-unit-run.sh` on your own run, and reply with the comment's link and the
script's last line. Raise no question and start nothing else.

**`end-unit-run.sh --session <run>`.** Lists the running sessions below the
run from koto's own output, deepest first. It never builds a child's name:
from koto 0.60.0 a child of a reused parent name gets a suffix. It closes a skill session with `skill-session.sh close
<name> abandoned`, and ends a workflow run by recording a decision that
names `unit_ended`, then `koto next <name> --no-cleanup --to unit_ended`.
The given run goes last. It is safe to rerun: a session already finished or
cancelled is skipped. It refuses a run anchored outside the instance it is
started in.

| Exit | Meaning | Last line |
|---|---|---|
| 0 | every run is at an end state | `unit-ended <run>` |
| 3 | a run has no such ending (a template from an earlier release) | `cannot-end <run>: <why>` |
| 1 | koto refused | `cannot-end <run>: <koto's message>` |

**`worker-run-close.sh`.** `check --session <s>` is `close_run`'s action. It
takes the unit from `teardown_topic`, or from `report_topic` when the
manager came from a leg, and then writes it to `teardown_topic`, which the
teardown scripts read. The edges from `close_run` to `record` clear it, as
the teardown states' own edges do. It seals one word:

| Word | When | Next |
|---|---|---|
| `close-refused` | the unit has ended, the worker is alive, and an open pull request of the unit isn't named in its latest off-path entry, or the unit's open pull requests couldn't be read for the third time in a row | `teardown_defect`, as a refused seal goes |
| `close-none` | no run is running, the worker isn't alive, or the unit isn't ended | `teardown` |
| `close-owed` | worker alive, a run running, no message yet | stay for `sent` or `unreachable` |
| `close-waiting` | message sent, under ten minutes ago; or the unit's open pull requests can't be read, first and second time in a row | `record`, then `wait` |
| `close-late` | ten minutes passed, or the worker can't close | `teardown` |

`close-refused` is tested first, on every visit, so a live worker that has opened another pull
request is neither asked to end its run nor stopped, and one opened after the ask still stops the
stop. The list is the one the seal and the pass read ("Work left open, later on", below). A unit
that landed on the listed path has no closing entry, so any open one refuses. The word is sealed
with its cause, the pull request's number, and `teardown-defect.sh`, which gets no handoff verdict
from here, takes the cause from it. When the list
can't be read nothing is asked: the word is `close-waiting`, with no ask for `record` to look for,
and it counts as a check the pass couldn't make, so the unit is named again ten minutes
later and the third time in a row ends as `close-refused`, with that cause. The count is a field of its
own, `lists`, in `coord/teardown_retry/<instance>.json`, apart from niwa's count there and from the pass's. A visit that
reads the list sets it back to zero, and nothing else does. So after the third, a `retire` that still can't read the
list refuses at once, and adds no second entry or item. The one report item says that the
unit's open pull requests can't be read, so its worker wasn't asked to close its run or
stopped, gives the reason `up_unit_prs` leaves in `UP_WHY`, and says to submit `retire` once they can be read.
When the reason is the row's own Pull request, Branch or Repo cell, waiting doesn't help, and the item
says to correct that cell first.

A unit that isn't ended passes through as it does today, with nothing asked
and nothing cancelled, until the cancel step: with a run still going, that
step ends the pass there. For a worker with no request leg, `check` reads the
close from koto's listing.

`message --session <s>` writes `Close asked: <unit>; <dispatch>; <time>` to
the record, then prints the block. A rerun for the same dispatch prints the
same block and adds no entry.
`cannot --session <s> --topic <t> --reason-file <f>` records the worker's
answer that it can't. The manager runs it on a reply whose last line begins
`cannot-end` and whose sender is the worker it asked, then submits `retire`.
The same line from anyone else is ignored. `unreachable` records that the message
couldn't be delivered. Every ask gets one answer entry. A
`close-none` that follows an ask appends `Run closed: <unit>; <dispatch>`.
`close-late` appends `Close not made: <unit>; <dispatch>; <no answer within
10 minutes | the worker said it can't: its reason | not reachable>`, so the
record names which it was.

**The bound.** `wait-watch.sh` ends its wait with `cause=bound` at the
earliest time something falls due, when that comes before its own two hours.
Two things fall due: an ask with no answer entry, ten minutes after it was
made, and a teardown niwa couldn't check, ten minutes after the attempt, while the
row reads `landed` or `ended`. On
that visit `unit-due.sh` names the unit. Acting on it writes the answer or a
new attempt, so a time in the past never ends a second wait. `loop.md` states
the ten minutes beside the two-hour bound.

**`unit-due.sh`.** Runs only at `wait`, so it never sees a replacement half
sent. Prints a unit only when acting would change something:

| Row | Line | Silent when |
|---|---|---|
| worker gone, unit open, and the row isn't one of a failed or stranded dispatch, which has its own route | `off-path <topic>` | the last `Unit waits:` entry names the same facts |
| pull request merged, that merge finishes the unit (below), and either it was made outside the merge step or the merge step confirmed it before it finished the unit | `off-path <topic>` | the phase already says it ended, or the last `Unit waits:` entry names the same facts |
| unit open, no request leg, its run at `unit_ended` | `early <topic>` | the entry for that run is written |
| unit open and at `executing`, its worker listed, a merge on the row made after the last dispatch, and its PLAN still on the default branch | `plan-stays <topic> <path>` | the `Plan stays:` entry for that merge is written |
| `landed` or `ended` | `retire <topic>` | an ask or an attempt is less than ten minutes old, or a stopped worker still reads as running |
| `kept` | `retire <topic>` | nothing in the next table has changed since the last attempt; with no attempt on file, as after a rotation, it is named once |

**Does this merge finish the unit.** One test answers it for every merge, by
hand or by the merge step, and everything that writes `landed` asks it first:
the listed landing, the off-path exit and the reconcile. It judges by the
unit's own plan, which is known from its dispatch, and never by what files the
merged pull request holds: only the first pull request of a plan adds the
PLAN. This is every kind of unit against each merge it can see:

| Unit | Merge | Finishes it | Phase after a landing or a reconcile |
|---|---|---|---|
| `/work-on` on an issue or a task | its pull request | yes | `landed` |
| `/deliver` or `/execute`, `single-pr` plan | its pull request, which deletes the PLAN | yes | `landed` |
| the same | one merged with the PLAN still in it: the scoping merged early, or the work merged partway | no; part of the plan isn't built | `executing` |
| scoping sent out alone | the scoping's | no, but its worker has nothing more to do | `landed`, with the follow-up row |
| scoping ahead of its execution | the scoping's | no | `scoping-ahead` |
| the same unit once its execution is sent | the scoping's, still on the row | no | `executing` |
| the same unit once its execution is sent | the execution's | as its plan's rows here say | as those rows say |
| `multi-pr` plan, under `/deliver` | the scoping's, after which its run hands the rest off | no | `executing` |
| `multi-pr` plan, under `/work-on <PLAN>`, or a `/deliver` worker told to go on | any but the last, or one made before the PLAN itself merged | no | `executing` |
| `multi-pr` plan | the last, with the PLAN gone from the default branch | yes | `landed` |
| `multi-pr` plan | the last, with the PLAN still there | can't be told from a middle one | `executing`, and `landed` at the reconcile after the PLAN goes |
| coordinated plan | one of its nodes | no | `executing` |
| coordinated plan | the coordination pull request, which merges last | yes | `landed` |
| `/coordinate` | any | no; its run says when it is over | unchanged |
| `/release` | any, a fix made on the way included | no; its leg's result says when it is over | unchanged |
| any other entry point, which lands one document | its pull request | yes | `landed` |
| any, in a run that took over | any | as above, since a takeover carries the identities and the leg keys, and the logs before it are read | as above |
| any, carried over a discipline rotation | any | as above, by the PLAN the carry settled (below) and the day it was dispatched | as above |
| sent out again | one made before the last dispatch | no | `executing` |
| sent out again | the earlier worker's, made later | as above when the new row has its branch or links it; no reader ties it to the unit otherwise | as above, or unchanged |
| closed off-path, then withdrawn | the one it was closed on | not asked again by the reconcile | the phase from before the closing |
| any | one the test can't read | not known | unchanged |

Off the listed path the same answers hold, with one difference: when niwa no
longer lists the worker, or a decision is cited, a unit whose merge doesn't
finish it closes as `ended` and never as `landed`. In detail, a merge finishes its
unit for every worker, still running or not, except for these:

- a scoping: one that waits for its execution (phase `scoping-ahead`), or one
  sent out alone (phase `scoping`). The second has one difference. Its merge,
  by hand too, stays on the ordinary merge event, because that is what records
  its execution as a follow-up, and there and at the reconcile its row reads
  `landed` with that follow-up row, since its worker has nothing more to do;
- a merge made before the unit's last dispatch, the sending of its execution
  included. `dispatch-worker.sh` keeps the scoping's merged pair on the row
  when it sends the execution, so a row at `executing` can hold the merge of
  the scoping before it. The time is the later of two in the manager's log:
  the latest `dispatch` evidence naming the unit, which `unit-prs.sh` reads
  already, and the latest answer in which `dispatch_check` passed its topic
  (the captured `ok <topic>`, which carries a time). The check
  counts because the row is rewritten before the worker is messaged and
  `dispatched: sent` is submitted, so a run cut off in between leaves only the
  check. A pick the check refused doesn't count. A run that took over and has
  neither looks in the logs of the runs
  before it, walked as `merged-facts.sh` walks them for a verified head, and
  takes the newest that has one. An earlier run whose log is gone ends the
  walk, and so does a discipline rotation, which that walk doesn't cross. Any other failed read of a log is a failed read here.
  When none has either, the
  unit was dispatched before this run started, so a merge after that start is
  later than the dispatch. Only for an earlier merge does the day in the row's
  `dispatched` field decide, and on an `/execute` row a merge on that same day
  then doesn't count as finishing the unit;
- a unit whose PLAN is on the default branch, whatever its `execution_mode`
  and whichever of its pull requests merged. A finished plan is deleted, so one
  that is still there has work to come or nobody has closed it yet;
- a unit whose PLAN isn't on the default branch yet: an open pull request
  carries it, or the merged one is a node of a coordinated plan whose
  coordination pull request, which holds the PLAN and merges last, hasn't
  merged;
- a `/coordinate` or a `/release` unit, which no merge finishes. It ends as it does today: its
  leg's result, or its worker's report, brings the manager to it, and the manager retires it.

**Where the unit's PLAN is.** The dispatch settles it. For a `/deliver`, an
`/execute` or a `/work-on` row `dispatch-worker.sh` keeps the answer as a sixth value of
the worker's identity beside the row: the PLAN's path, `none`, or `unknown`. `/deliver <topic>` always writes
`docs/plans/PLAN-<topic>.md`. `/execute` is given the PLAN. `/work-on` is given one for a
`multi-pr` plan, and `none` is the answer for an issue or a task. The script writes the
value in the same write as the row when it dispatches or sends an execution. A re-brief leaves it alone, and so do the other writes
that replace an identity (the one that confirms the launch, a handover's and
`pick-facts.sh`'s): an identity that doesn't name the value keeps the one there. A takeover copies it.

What `/work-on` is given is a PLAN only by its own test, `plan_among` in
`work-on-open.sh`: a word whose file name is `PLAN-*.md`, or a `.md` file whose
frontmatter says `schema: plan/v1` or `plan/v2`. Its two halves, the file name and the
frontmatter of a text handed to it, move to a file both
scripts read, and each script fetches the text its own way. `/work-on` refuses a leg when any word it is given passes, so
`dispatch_leg` opens none then. The unit's PLAN is the argument only when that is
the one word there is. For a sentence that names one nobody can say whether the worker
will build the whole plan, so the answer is `unknown`, as it is for a `/deliver` opened with a
description. The unit's PLAN then can't be determined, and no leg key is asked: an older
dispatch's key could give the wrong answer. The worker
starts from what is pushed, so the frontmatter of a relative path is read from the default
branch of the row's repository, one GitHub read, only for a `.md` word with
another name. A file that isn't there is no PLAN, which is also the answer for a
URL. A read that fails refuses the dispatch.

The value is a path relative to the
repository, with no `./`, no `..` and no leading `/`. An absolute path is
resolved against the checkout that holds the file (`git rev-parse
--show-toplevel` from its directory), whose `origin` must be the row's repository.
The script refuses to dispatch on any PLAN it can't bring into that form, a URL to a
`PLAN-*.md` file included, and names the form to give. A shape
the record drops would read as an answer never given.

**A discipline rotation.** `state-open.sh --carry` starts a new record from the old run's.
It takes every row, live workers included, but neither the identities nor
the leg keys, and that stays so. What it adds is the one answer: for each `/deliver`, `/execute`
and `/work-on` row it settles the PLAN from the old run, by the kept value or else by
the leg key as below, with the old run's own identities, and keeps it beside the new
row, `unknown` when it can't be determined. All of them are settled before the record is written. The
first time a leg key can't be read, or holds something that isn't a leg key, the carry stops with
exit 2 and no record. It notes the key in `coord/carry_unread.json`, outside the
record, so the seed is still accepted later, and its message says to run the step again. If the rerun
can't read that key either, the carry goes on without it, so one bad key can't
hold a rotation for good. Nobody can tell whose key it was. So a row keeps its answer only when it has a
kept one, or when the key its return path names can be read. Every other row that needs a leg key gets
`unknown`. Such a unit doesn't land by itself: the reconcile
report names it, as it does any unit whose PLAN can't be determined. A listing of the keys that fails, or
a note that can't be written or
read, ends in exit 2 each time, since koto is then failing for more than one key. The write that seeds the new record stores the answers with the rows. Today
that write drops whatever a row has beside it and can set one row's identity; for a seed it now takes one for
each row. The answers can't wait for a write after it: main refuses to seed a record whose seed
had finished, so a carry stopped in between could never be run again. A
unit that an earlier release
already carried over a rotation has no answer, and that isn't repaired: the
reconcile report names it, and it closes when its worker is gone or a decision is cited.

A rotation also leaves behind the old run's off-path entries, `coord/unit_dispatches/` and
`coord/teardown_retry/`, and
this work doesn't carry them. A unit that had ended keeps its phase. What its entry named as left
open is no longer known, so an open pull request refuses its teardown, and so does an unmerged
branch when nothing of the unit has merged. The report item names either one (below). An
earlier worker of a unit sent out twice is found only through a leg, which stayed behind too, so
nothing of it is cancelled. That worker may still be alive: it isn't asked to close its run, no
teardown of the unit looks at it, and its instance stays until a person removes it or its session. A `kept` row with no attempt on file is named once, and that visit's
attempt is then on file. `--retire` asks for no entry of a row that has ended (below).

The owner's word about a unit stays in the old run too. If the unit wasn't closed on it before the rotation,
a decision recorded there doesn't close it in the new one. The new run's log holds no
dispatch of the unit, so the check on the decision's time uses the new run's start
instead, as it does today, and the decision is older than that. `ruling` uses the same time and refuses
the old turn too, so the owner says it again. A unit already
closed needs nothing.

A row of an earlier release has no such value. It has the key of its request leg in the manager's run
(`legs/<request>/<leg>`), which keeps the topic or the PLAN's slug the leg was
opened with. It is the leg the row's return path names, or for a row that a
re-brief moved to the message path the one it was moved off, which
`dc_rebriefed_leg` finds whatever day that was. That function finds nothing
for a row `reconcile-legs.sh` moved, after an import that left the worker's
request on another host, nor for a leg no session ever bound. Then it is the
topic's newest leg key of the row's own entry point. For `/work-on` that key
also has to hold the harness id or the dispatch id of the row's identity. Without one
the PLAN can't be determined,
since an older issue's leg could belong to a unit an earlier release sent out
again on a PLAN. For `/deliver` and `/execute`, one an earlier release sent out
included, the path is `docs/plans/PLAN-<topic or slug>.md`, in the row's
repository. For
`/work-on` such a leg means an issue or a task. A takeover copies every leg
key. The lookup is a function beside `dc_rebriefed_leg` in `dispatch-common.sh`.
A row with neither the value nor a leg can't have its PLAN determined, nor can a `/deliver`
one opened with a description in place of a topic slug, nor one that holds `unknown`, which is never taken
for a path. One case is read wrong:
a PLAN an earlier release sent out under another name or from another
folder. For `/work-on`, one not named `PLAN-*.md` has a leg like an issue's. For `/execute`
the leg key holds only a slug, and the path made from it names no file, which reads
as a PLAN that is gone. A unit running on one during the upgrade lands at
its first merge, and its worker, which may still be building, is asked to close its run
and stopped if it doesn't.

**A PLAN that stays.** Someone can merge a pull request before its worker had
finished. After a scoping merged early `/execute` builds on a new pull request.
After a merge partway its run ends, and what is left waits for the manager. The last pull request of
a `multi-pr` plan often merges with the PLAN still there too: `/work-on` deletes
it only when every issue of the plan is closed, and the last pull request closes the last issue by
merging. So the unit stays open while its worker is listed. It lands once the
PLAN is deleted, and `reconcile-report.sh` names the row and the PLAN until then.
A reconcile runs only when a run opens, takes over or moves, so
`unit-due.sh` says it too, once for each such merge.
When the worker is gone, or a decision is cited, it closes as `ended` with the
PLAN named as still to come. That can
call finished work `ended`. The other way round, a worker still building would be asked to
close its run.

The phase is tested first, or the one it replaced (`phase_before`, below),
then the time. After those, a row with no PLAN of its own needs nothing more
read. For a row with one, a Verified head or not, the script reads the PLAN
from the default branch, at the commit the merge was compared with
(`base_commit` in GitHub's answer to that comparison, which `bl_merge_compare` in `board-lib.sh`
now writes to a file when a caller names one; the word it prints stays as it is). An answer from before the merge
can't then read as a PLAN that is gone.
`lib_link_merge_frees` doesn't decide this. It says when a slot may be
freed, and says yes for a verified `/deliver` row whose plan still has pull
requests waiting for a person. When the PLAN is there, more is to come.
When GitHub says that it isn't there,
the script looks in two places. The first is the worker's koto runs, where
one from the template `execute-coordinated.md` says that the plan is coordinated (the test
`unit-cost.sh` uses) and names its coordination pull request. The second is
one listing of the open pull requests of each of the run's repositories, with
their bodies and files: one that carries the PLAN, or a coordination one that lists the
merged one in its body, says that more is to come. Either place is enough. A row can link such a node when its
Branch cell was empty at the worker's first report. A row that a rotation
carried has no identity to find the worker's runs by until `pick-facts.sh` stores one
it finds. Without one the listing alone
decides, and that is no failed read: until a coordinated plan is finished, its coordination pull request
is open and is in that list. The listing asks for 1,000 pull requests, and one that comes
back that long may be cut short. GitHub gives at most 100 files with each, beside the true count
(`changedFiles`); where the two differ, that pull request's files are read page by page, up to
the 3,000 GitHub serves. A read that fails, or a list still short after
that, makes the row unreadable, never finished. When neither place says that more is to come,
the PLAN is read once more, at the head the default branch has by then, since the pull request
that carries it can merge between the first read and the listing. A
missing file is an answer only when the branch itself could be read. While the
unit waits, `merged-facts.sh` behaves as today. The unit is named once the
PLAN is gone or the coordination pull request has merged, when its worker is
gone, or when someone says it is over.

A row that holds the merged pair has an empty pull request cell, and its
branch cell can be empty too. The test then finds the merged pull request by
the row's Verified head, in GitHub's list of pull requests for that commit. A
match is a merged one whose own head is that commit, since the list can also
hold a pull request stacked on it. No match, or more than one, is an answer and not a
failed read: the merge can't be told, so it never counts as finishing the unit. GitHub documents that list for a commit that isn't on the default
branch, which is what a squash merge leaves, and doesn't say what it holds once the
branch is deleted. No script here uses it today, so the first step of the work
is to ask it about a real pull request that was squash-merged and whose branch
is gone. If the answer leaves the pull request out, a row with an empty cell can't be finished
this way, and this paragraph is settled again before anything is built on it.
For such a row the off-path exit, and the two reads that check it again
at the write and at `record`, add the pull request found this way to the ones
they find by cell and branch.

The test is a function in `unit-prs.sh`. In the merge step `merge-confirm.sh`
and `merged-facts.sh` run it once the merge is confirmed, inside the time they
have, and store the answer, with the row's phase as they read it, under the
visit's seal in `coord/unit_finish.json`.
`state-holding.sh` reads that when it clears the row's pull request cell. It
writes `landed` only when the answer is that the merge finishes the unit, or
for a scoping sent out alone. Otherwise it leaves the phase as it is and
writes the merged pair as today. `state-confirm.sh` expects at `record`
`landed` when the answer calls for it and the stored phase otherwise, so a row
that had already landed isn't held when another of its pull requests merges. A test that fails or runs out of time is stored as
unreadable. It never changes whether the merge itself is confirmed, and the
phase stays. The second line of the table names such a unit once the test says
its merge finished it.

Besides a unit whose PLAN stayed, one whose PLAN can't be determined and one whose
last answer was unreadable, three finished ones can keep an open phase with nothing in that table to name
them: one whose merge matches no pull request, or several, by its Verified
head; an `/execute` one merged on its dispatch day before a takeover or a rotation, with no
dispatch in any log; and one whose merge is older than a passed
`dispatch_check` that sent nothing in the end. No work is lost, and the row
holds no slot. `reconcile-report.sh` names each of the six on a line of its own, with
the reason. Each closes when its worker is gone or a decision is cited, but for the unreadable one,
which waits until the read works.

So the worker of a `scoping-ahead` unit can still be sent its execution, which
`dispatch-worker.sh` does only at that phase. A live worker with more pull
requests to open isn't asked to close its run. Such a row counts against the
cap as today: not while it holds the merged pair, and again once its next pull
request is linked.

When niwa's listing can't be read it says so and names no unit. A pull
request it can't read costs only that row's second line of the table: a gone
worker is still named, the exit refuses as `unreadable`, and the row reads
`worker-gone`. When the last `Unit waits:` entry names a failed read, the
script makes that read again on each visit and names the unit once it
succeeds.

An instruction comes first. When the turn that woke the manager says
something about a unit, the manager submits that before what this script
names, so a claim that a gone worker's unit landed is judged as a claim.

On `early` the script has written the same entry and report item as leg code
6. It is a notice with no event to submit: the manager decides on a
replacement as it does for a worker that went quiet. `plan-stays` is a notice too.
The script has written `Plan stays: <unit>; #<n>; <path>`, so it says it once for each merge, with no
report item. The manager leaves the PLAN alone while the worker is still building it, as between two
pull requests of a `multi-pr` plan. Once the worker says it has finished, the manager sees to it
that the PLAN goes or the rest is built. The manager may still submit `retire` itself for any row, for instance
after fixing what a defect named.

**What each teardown outcome leaves.** For a unit that has ended:

| Outcome | Row | Report item | Named again when |
|---|---|---|---|
| done | removed | none | never |
| live (a job is shown to be running) | phase unchanged | none | the job has finished |
| niwa or the pass couldn't check, first and second time | phase unchanged | none | ten minutes later |
| niwa or the pass couldn't check, third time | `kept` | one | niwa stops listing the instance |
| niwa keeps the instance | `kept` | one | niwa stops listing the instance |
| an open pull request that the unit's closing entry doesn't name, met before the ask, at the seal or in the pass | `kept` | one: the pull request's number, and to merge or close it and then submit `retire` | niwa stops listing the instance |
| an unmerged branch that the entry doesn't name, with nothing of the unit merged, met at the seal or in the pass | `kept` | one: the branch, that its commits are on no other branch the manager knows of, and to merge it, or delete it on the owner's word, and then submit `retire`; or to leave it, and the row stays, holding no slot | niwa stops listing the instance |
| any other defect | `kept` | one | niwa stops listing the instance |
| stop refused | `kept` | one | the worker goes from alive to not alive |
| the manager answers `kept` at `teardown` | `kept` | one, with its reason | the worker goes from alive to not alive |

"Stops listing" is a change since the last attempt, not a state. A worker
that was already gone at the last attempt, whose pass ended in a defect,
isn't named again: its row holds no slot, and it waits for the manager to
submit `retire` once what the defect named is fixed. For a removed worker the
report item therefore names the file or read to fix, and says that `retire`
comes next.

Two files in the run's context are keyed by the instance's name, made safe
for a key, and not by the unit. `coord/teardown_retry/<instance>.json` is
`teardown-ask.sh`'s count of answers niwa couldn't give.
`coord/teardown_unchecked/<instance>.json` is `teardown-pass.sh`'s own count
of passes that couldn't read what a clone holds. The cancel step's failed
reads count there too. Both stay, each with its own
limit of three, and "third time" in the table above means either one, or the count of
lists `worker-run-close.sh` couldn't read. Every
check the pass itself couldn't make is one cause, `could-not-check:unchecked`,
as today, because only a count is stored and not which check failed. When a
later pass fails on a different read, no entry and no item is
added, and only the pass's output names that read
([#3063](https://github.com/tsukumogami/shirabe/issues/3063)). The
retry file also gains the time of the last attempt and of the last stop, and
whether the worker was alive, and its instance listed, at the last attempt.
Every writer changes its own fields and keeps the rest; today
`teardown-ask.sh` writes the file whole, and leaves it alone when a defect it
already recorded comes back. Both the attempt here and the verdict in the
defect file are written in that case too.
`teardown-ask.sh`, `teardown-pass.sh` and `worker-run-close.sh` (for a list of pull requests it
couldn't read) write the time of the attempt,
`teardown-handoff.sh` the time of the stop when it seals a stopped worker, and
`teardown-defect.sh` the attempt for a refused stop and for the manager's own
`kept`, which reach neither of the first two. Whichever writes the attempt
writes whether the worker was alive and its instance listed. `unit-due.sh` goes from a unit to its
files through the instance names of the unit's dispatches, below, and takes
the latest attempt among them. For a dispatch with no instance name kept it
uses the last part of the instance's path, as the pass does.

**A unit sent out more than once.** One teardown covers every dispatch this
run made for the unit. The holding row keeps one identity, the latest
worker's: its dispatch id, session id and name, instance name and workspace
root.
`dispatch-worker.sh` overwrites it today when it sends a replacement. It now
first appends the old one to `coord/unit_dispatches/<topic>.json`. A unit
sent out again before the upgrade has no such file. Its earlier dispatches on
a request leg are found by the dispatch id each leg key
(`legs/<request>/<leg>`) keeps, as long as niwa still lists the instance. An
earlier one that reported by message left no identity, so nothing of it is
cancelled. `teardown-locate.sh` prints one
line per dispatch that still has an instance or a running run, and the
sealed verdict lists them. `close_run` asks each live worker, one per visit
to the state, before it goes on. The pass takes the dispatches in order,
earliest first: archive, cancel, ask niwa. Only the latest worker owes a
handoff comment. A dispatch that doesn't finish
doesn't stop the pass, which goes on to the next. The pass says done when
every dispatch is done, and otherwise gives the first outcome that isn't. `teardown` stops each worker
that is still alive before it submits `stopped`. A rerun skips the ones already
done. The row is retired once, after the whole pass, so the check that holds
`destroyed` until the row is gone stays as it is.

**The cancel step of `teardown-pass.sh`.** It takes the runs koto lists as
running whose anchor is the instance's path or below it, compared by whole
path components. A row with a `kind` is koto's own bookkeeping and no run: it
is skipped here, by `worker-run-close.sh`, by `unit-due.sh` and wherever this
document asks if a run is running or a session was found. It acts only when all of these hold, read just before the
first cancel:

| Fact | Where it is read |
|---|---|
| this run dispatched that worker | the identity on the unit's holding row, or in `coord/unit_dispatches/<topic>.json`, or a leg key's dispatch id as above. While niwa lists the instance, its dispatch id must be the kept one |
| the unit has ended | `lib_ended` on the row, read again |
| the worker's session isn't running | Claude Code's job list and each job's `state.json`, in two reads: `wj_jobs_clear` in `worker-join.sh` for the jobs paired with that worker, and the pass's own look through the same list for any job whose directory is in the instance |
| the archive is complete | `archive_check`: the `MANIFEST` matches `MANIFEST.sha256`, and every file in it is there at its recorded size |
| the archive holds this run | the `MANIFEST` has a line for the run's own copy, under `koto/<run>/` |

`archive_check` alone proves only that the files the manifest lists are there.
An archive that never copied the run passes it. So the last fact is read for
each run: one with no copy in the manifest isn't cancelled and gets a `Run not
cancelled:` entry that says the archive doesn't hold it. The pass still
cancels the others. Then that dispatch's part ends as a check that couldn't be
made, and niwa isn't asked: if it were, the instance could go and the run
would read `running` for good. The next pass copies the koto sessions again
before it cancels, so it normally finds the copy. The entry is written once
for a run, however many passes meet it.

A job state that can't be read is unknown, never clear. Today
`wj_jobs_clear` reads one as clear: it finds the job files with a `grep` whose
errors are dropped, and it returns 0 when there is no jobs directory. Now it
returns 2 when the jobs directory is missing or can't be listed, and when a
`state.json` that may be this worker's can't be read, which is found by
reading each file, not by its mode. Whose it may be is told
without its contents. A job's directory is named after the first characters of
its session id, and `claude agents --json --all` gives each job's session id,
name and directory. The file may be this worker's when:

- the directory's name is the verdict's job id, which the pass hands in, or
  starts the kept session id, which is all the handoff seal and the reconcile
  check have;
- the list gives that job the worker's session name, or, with no name kept, one
  that matches the topic;
- the list puts that job's working directory inside the instance.

Any other unreadable file is taken as another job's. The pass names it in its
output and goes on, so one damaged file never stops the cancels of every unit.
A file whose job isn't in the list at all is treated that way too. That
assumes Claude Code lists every job that has a process. The pass's second read
assumes it already and no test here shows it. niwa makes a check of its own
for a running session before it removes an instance, but that comes after the
runs are cancelled, and a removed worker never reaches it. If the assumption is
wrong, a run is cancelled under a job still going: its position is lost, and
its files, branch and log stay. The list is read only when a job pairs or a file can't be read, and
when it is needed and can't be read, the answer is 2.

`wj_jobs_clear` also returns 1 for two different things today: a job that is
running, and one it can't place. Now 1 means that one of the worker's jobs has
a live process, whatever else can't be read, and everything it can't tell is
2: a state it doesn't know, two session names matching the topic, or a file
that reads `working` with no process, as a crash leaves. Read as running, that
last one would come back as `live` on every pass and never be reported. The
pass's own look at a listed worker's job keeps its reading of `working`, since
the handoff seal has just refused that state as a defect.

The scan is shared with `wj_jobs_finished`, whose callers treat 1 and 2 alike
and whose answers stay as they are but for one. A worker with one finished job
and another whose file can't be read counts as finished today, and no longer
does until the file can be read.

For a removed worker the handoff seal calls `wj_jobs_clear` before the pass
does. Today it refuses on 1, which makes a running job a defect, and stops
with a failed read on 2, which leaves `teardown_handoff` with no way out but a
tick that reads the same again. Now it seals the unit as ready on either and
skips its later looks for a job, and the pass decides, since the pass has
`live` and the count of three. The seal's own read of Claude Code's list, which
it makes for a removed worker with no job paired, is treated the same: when it
fails, the seal is ready and the pass decides. Nothing is removed on that path, and the pass
cancels nothing until it has read the jobs itself. The seal used to be what
showed that no job was running before the row could leave, so for a removed
worker the pass's `check`, which `--retire` runs while the row still stands, now asks
for a 0 from `wj_jobs_clear` too. `confirm` doesn't call it: it runs once the row and
the identity on it are gone, and by topic alone the finished jobs of a unit
sent out twice can't be told apart. Its own look at Claude Code's list stays. The reconcile check reports a 1 as not confirmed and a 2 as not verified,
as today, and goes on.

niwa's listing isn't a source for the third. Its rows say an instance
exists. Two fields say something about whether the session runs, and neither
settles it. `keep_alive` is true when the worker was dispatched with a
keep-alive and its Claude Code job entry still exists. So its absence says
nothing, and its presence says there is a job entry, not that a session is
running. The `unit` object's `stopped_since` is what the last removal pass
recorded, not a reading made now, and a row no pass has reached has no such
object. `state` tells only an instance half made, being made or half removed.
A listed instance is therefore no sign of a live worker. There is no log of dispatches to read for the first either; the kept
identity is the only trace.

When one of the first four facts doesn't hold, nothing is cancelled, niwa
isn't asked, and that dispatch's part of the pass ends in one of three ways:

- a job shown to be running ends it as `live`, so the phase is unchanged and
  nothing is queued. That holds wherever `run --cleanup` finds one, the checks
  at the start of the pass included, which refuse today for a removed worker.
  A job that is only listed for the instance, when the verdict says there is
  none, still refuses, since the verdict is out of date;
- a read of the cancel step that failed (the jobs, the list of them, koto's
  session listing as a whole) is a check that couldn't be made. For a removed
  worker so is a 2 from `wj_jobs_clear` at the start of the pass, and so is a
  failed read of Claude Code's list there. It counts
  in `coord/teardown_unchecked/<instance>.json`: tried again ten minutes later,
  and a defect the third time. A removed worker's verdict has `-` for the
  instance's name, so every file kept per instance, the retry and the defect
  files among them, is then keyed by the last part of its path. The other
  reads at the start of the pass refuse as they do today;
- a fact that is false or missing (another worker's identity, a unit still
  open, an archive that doesn't match its manifest) is a defect at once.

In all three niwa gave no reason, so the entry and the report item give the
pass's own: the fact, and the file or command that failed.

A failed session listing does so whatever else is
known. A fact does so only when there is a run to cancel. A missing
dispatch id is the case that matters: the
first fact can't hold without one. When koto lists no running run in the
instance, there is nothing to cancel, so the id isn't asked for and that
dispatch goes on to the archive and to niwa. When a run is still going,
nothing is cancelled and that dispatch's part ends there. What koto lists
without a usable status doesn't:

- a run listed as `unreadable`, or a session left out because its directory or
  log header can't be read, isn't cancelled. The first gets a `Run not cancelled:` entry
  with its name. The second has no known directory, so koto's warning
  (0.59.2 and later) goes in the pass's output and no entry claims it;
- sessions counted in `excluded_remote_only` belong to other hosts and have
  no known directory. The count goes in the pass's output and nothing is
  cancelled.

The pass goes on to niwa in each case. If niwa then holds the instance over
such a run, that is a removal that didn't finish, kept and reported.

**The plain form is out of scope.** `teardown-pass.sh run` without `--cleanup`
still removes the instance with `niwa destroy <instance>`. The template never runs that form; it
is kept for the suites. It gets no cancel step, and nothing here adds
a force to it, so a removal niwa refuses there stays refused.

**A worker with no Claude Code job.** The pass archives nothing for one
today, so the fourth fact could never hold and its run would stay running.
It now archives the koto sessions anchored in the instance, the same way as
for any worker, into `<topic>-nojob-<instance>` with a `MANIFEST`, its digest
and a README that says Claude Code listed no job, so no transcript was looked for. The
instance name and path come from the kept identity, so this covers a worker
removed by hand as well. When koto lists no session there, no archive is made
and there is nothing to cancel. `confirm` looks for the archive under this
name when the verdict says `job -`, and accepts none only when no koto
session was found.

When the facts hold, the step goes children first:

1. abandon the unit's request, if it is open (koto exits 2 on one already
   closed, so the step reads its state first, and so does the abandon that
   `state-holding.sh --retire` makes later);
2. `koto cancel <run>`, never with `--cleanup`;
3. append `Run cancelled: <run>; by this manager; <reason>` to the record.

Nothing here removes a session. From koto 0.60.0 `koto session cleanup`
refuses a session that still holds an answered question or decisions it
couldn't pass up. The cancel and the worker's own ending both leave the
session in place, so neither meets that refusal. If niwa keeps an instance
because koto still needs one of its sessions, that is a removal that didn't
finish, and it is recorded and reported like any other.

The step runs on the ordinary path, before niwa is asked, and on the path of
a worker removed before the teardown, after its archive of what survived and
before its row leaves the record on that same visit. On that second path
`teardown-handoff.sh` refuses today when a run of the worker had an event in
the last ten minutes, even one that has finished. For an ended unit that
rule no longer applies: finished runs are skipped as cancelled ones are, and
a running one is left to the cancel step's own checks.

The reason is one of `worker gone`, `worker stopped`, `no close within 10
minutes`, `worker could not end it`, `worker not reachable`. When koto refuses, the
entry is `Run not cancelled: <run>; <koto's message>`, written once, unless the
run turns out to be over already (below). The pass cancels the other runs.
Then, if koto still reads the refused run as going, that dispatch's part ends
as a check that couldn't be made, with niwa not asked, as for a run the
archive lacks: after the third pass the row reads `kept` and the report names
the run. If koto can't read or locate it, it is treated like a run listed as
unreadable, and niwa is asked. For a removed worker there is no instance left
to hold, so the entry is all: the pass finishes and the row leaves.

**A second pass over the same archive.** A pass that runs again reuses a
whole archive and copies the koto sessions over the old copies, so today the
copy taken before the cancel would be replaced by one that shows it. The pass
now leaves an archived copy alone when koto lists that run as cancelled. That
also lets a rerun repair a cut between the cancel and its entry. The pass
stores a mark for the run in `coord/cancelling/<run>`, with the reason and
the time, just before
`koto cancel`, and removes it when koto refuses. A run that is cancelled now
and has neither a `Run cancelled:` nor a `Run cancelled elsewhere:` entry
naming it gets one:

- with a mark, `Run cancelled:` with the stored reason, whatever the archive
  shows;
- with no mark and archived as running, `Run cancelled elsewhere:`.

koto exits 2 both for a run already cancelled and for one that has finished,
and it refuses a run that was cancelled and then rewound, which it lists as
running. So after a refusal the pass reads the run's status again. A run that
reads `cancelled` gets `Run cancelled elsewhere:`, one that has finished gets no
entry, and any other gets `Run not cancelled:` with koto's message, and the
pass goes on as said above. A cancel by someone else that falls between
the mark and a cut would be put down to this manager. koto's log names no
caller, so that narrow case is accepted.

**`leg-origin.sh --gate` exit codes.** 0 confirmed, 2 unreadable, 3
unchecked and 4 not confirmed keep their meaning. New: 5, a `unit-ended`
result for an ended unit; 6, a cancellation the worker's session didn't make
or, with no harness id kept, one that can't be shown to be the worker's,
or a `unit-ended` result for a unit still open. Both are read before the
stamp decides anything, and before a missing harness id gives 3. On 6 the
manager appends `Run cancelled elsewhere:
<unit>; run <run>; origin not the worker` (`origin not checked` when no
harness id was kept) or `Run ended early: <unit>`, queues one
report item, and leaves the row as it was.

**The quiet check.** `quiet-check.sh` skips a row today only when it holds a
verified head and no open pull request. A unit closed as `ended` or `handled`
seldom does, and neither does the same row once it reads `kept`. It would be
swept as a silent worker: a status message first, then the `failure` state,
whose two ways on send the work out again or raise a decision about a unit
that is over. So the check also skips every row for which `lib_ended` is true.
Asking such a worker to close its run has its own ten-minute bound. A
`worker-gone` row is still swept, as it is today: its unit is open, and sending
a replacement is one of its two ways on.

**Row phases.**

| Phase | Written when | Unit ended | Counts against the cap |
|---|---|---|---|
| `landed` | the listed landing, off-path `landed` or the reconcile, when the merge finishes the unit; also the ordinary landing of a scoping sent out alone | yes | no |
| `ended` | off-path `ended` or `handled` | yes | no |
| `kept` | a stop or a removal didn't finish for a row that read `landed` or `ended` | yes | no |
| `worker-gone` | the worker is gone and the exit refused | no | no, as today |

`lib_ended` is true for the first three and nothing else, and a refusal never
changes a row for which it is true. When a teardown of
a unit still open doesn't finish, the entry and the report item are written,
the phase stays, and the unit counts against the cap by today's rules. How the unit ended stays readable from its merged pair
or its off-path entry after the row reads `kept`.

Two checks look for the phase `scoping` by name after a landing: the one at
`record` that asks for the follow-up row (`state-confirm.sh`), and the one
that keeps that row when the holding is written again (`state-stored-set.sh`).
Neither looks for `scoping-ahead`, whose worker is normally still there to be
sent the execution. Both now take it as well for a unit the off-path exit
closed as `ended`.
A new phase over the old would switch both off, and `worker-gone` over
`scoping` or `scoping-ahead` would hide a scoping from the test of what a
merge finishes. So a write of `landed`, `ended`, `kept` or `worker-gone` that
replaces `scoping` or `scoping-ahead` keeps the old one on the row as
`phase_before`, and a later one of the four leaves it there. Sending a scoping
its execution moves the row to `executing` as today and keeps no
`phase_before`. The two checks, that test and the follow-up write
read it as they read the phase.

**The exit's outcomes, in order.** The new order of `off-path-facts.sh`:

| Outcome | When |
|---|---|
| `unknown-topic`, `unreadable`, `bad-decision` | as today. `unreadable` also when niwa's listing can't be read, which today holds the run there, and when a branch whose state the outcome needs can't be. A row whose PLAN can't be determined isn't one of these, and nor is one whose merge matches no pull request, or several, by its Verified head, since no later read would settle either: the merge counts as one that doesn't finish the unit |
| `not-landed` (new) | the event claims `landed`, and a pull request is open, none merged onto the default branch, or the one that merged doesn't finish the unit. Also without a claim in that last case, when the worker is listed and no decision is cited |
| `open-pr` | a pull request is open, the worker is listed and no decision is cited |
| `landed` | a pull request that finishes the unit merged onto the default branch. Another can still be open here, when the worker is gone or a decision is cited; it is stored as left open, and the decision with it |
| `unmerged-work` | as today, and only when no decision is cited |
| `handled` | a decision is cited |
| `ended` | none of the above |

`landed`, `handled` and `ended` store what is left open: each open pull
request with its number, whether it is a draft and its head, and each branch
of the unit with unmerged commits and its head. When a merge didn't finish the
unit, they also store what was still to come: `execution not sent`, the
PLAN's path, or the coordination pull request's number. So a gone worker's half-done unit reads `ended` and not
`landed`, and its report item says what nobody is doing. For a row at phase
`scoping` or `scoping-ahead` that closes as `ended` after its pull request
merged, the same write
adds the follow-up Work row that the ordinary merge
event adds for `scoping`, and `state-confirm.sh` looks for it, so the next pick
doesn't scope the unit again. A `scoping-ahead` unit needs it as much: the
worker that would have been sent the execution is gone. The next
pick lists the unit with `follow_up` set. While the feature it waits for hasn't
landed it reads as blocked, and the pick leaves it alone; once that has
landed, the pick dispatches its execution to a new worker. One closed as
`handled` gets no such row, since a person said the unit is over. The entry gains a last field,
`left open: <...>|none`, which holds all of this. An entry from an earlier release has no such field
and reads as `none`. `state-holding.sh --off-path` queues the report item in
the same write.

Two kinds of refusal write a `Unit waits:` entry: one for a worker niwa no
longer lists, and one after a hand merge with the worker still listed. Those
are stored under the visit's key seal too, which today only a close is, and
`state-confirm.sh` at `record` holds until the entry stands, and the
`worker-gone` phase where that applies. Every other refusal goes straight back
to `wait`, as today, with nothing to confirm: `unknown-topic`, one for a unit
already ended, an unreadable niwa listing, and those for a listed worker with
no hand merge. So that one word never needs two routes, a refusal that writes
an entry comes out as the one new word `unit-waits`, which leads to `record`,
with the word from the table stored beside it as the reason. The other words
keep the edges they have today. Like every refusal edge out of
`off_path_facts`, the one for `unit-waits` clears `teardown_topic`, so no
teardown takes a unit that is still open. `state-confirm.sh` takes the unit
from the sealed facts for it and answers `confirmed`.

**The write of the ending, and work left open.** `state-holding.sh
--off-path` and `state-confirm.sh` read GitHub again and compare the word
`up_outcome` gives with the one stored. That word is `open-pr` whenever
anything is open, so today neither could take an ending with work left open.
`up_outcome` and `up_base_word` in `unit-prs.sh` now also take the instance,
the decision and the claim from the sealed facts and give the same word
`off-path-facts.sh` gave. The two compare against `coord/off_path_facts.json`,
since the entry isn't written yet. The answer of the test above, whether the
merge finishes the unit, is one of those sealed facts, so an `ended` after such
a merge isn't read as a change.

A row that already holds the merged pair counts as written only when its phase
is right too. Otherwise the phase is written along with the entry. The sealed
`prior` keeps the row's `phase` and `phase_before`, and `--withdraw`, which
takes an off-path write back when GitHub changed before `record`, restores both
with the cells. To tell whether anything was written it compares the phase as
well as the cells, since an `ended`, a `handled` or a `landed` over a row that
already held the merged pair changes only the phase. A write cut off before its
entry is taken back too. `prior` also says whether the row had its follow-up
row, so `--withdraw` takes back only one that write added, and the queued report
item with it. One gap stays: `--withdraw` puts the row back before it appends
its entry, and when another manager takes over between the two, the reconcile
finds only the closing entry and closes the unit again. When a new pull request was what
changed, `close_run`, the seal of the handoff
and the pass each refuse on it, since the entry doesn't name it (below), so
the worker isn't asked or stopped, no run is cancelled and no instance removed. For another change, such as
new commits on a branch that had merged, the worker is asked to close its run, and stopped if
it doesn't. Then the run is cancelled, and niwa still
keeps what isn't pushed.

**Work left open, later on.** Four checks run after the entry stands: `close_run`, before it asks a
live worker, `state-holding.sh --retire`, `teardown-handoff.sh` when it seals, and `teardown-pass.sh` when it reads the
branch again. Today the last two compare the branch only when no pull request of the
unit has merged. With one merged they list no open one, so a worker that opened
another would lose its run. Both now list the unit's open pull requests in every
case, and the pass does so before its first cancel. All find them as the exit
does (`up_unit_prs`), by the linked cell and the row's branch, so one opened from another
branch isn't seen. The repository they give it is the linked pull request's when the row
has one, as the seal does today, which can differ from the row's own. Each of the four accepts what the unit's latest off-path entry
names, by pull request number or branch name and not by head, since the
pass's own act may push the worker's last commits there. The latest entry counts only when it is later
than the unit's last dispatch, the bound the reconcile uses. An older one speaks of an
earlier worker, and the unit then has no entry.

**When `--retire` lets a row go.** It asks `teardown-pass.sh check` first, as today, and nothing
below applies until that confirms the teardown, which it doesn't while the
worker or its instance is listed. Main then takes one of three ways, by what the check said:

- a unit removed outside the run: it reads the unit's pull requests and refuses an open one;
- a unit of which nothing merged: it reads none;
- any other: a row that holds the merged pair goes with no read of GitHub. A row without it needs an
  off-path entry that closed the unit, and is refused over an open pull request or any merge onto
  the default branch. A unit whose left-open pull request was merged, just as the report item
  asks, could never go.

So for a row for which `lib_ended` is true there is one rule in all three. For a row that holds the merged
pair, and for a unit of which nothing merged, it is stricter than main: an open pull
request the entry doesn't name now refuses the row, and it stays while GitHub can't be read. The rule reads the unit's
pull requests, refuses an open one that the latest entry doesn't name, and otherwise lets the row go, with
or without an entry in this run and whatever merged. The retiring entry names each
pull request that merged or closed since the off-path entry, or every one when this run has no
entry. It also names a branch that holds commits no merged pull request took (`up_branch_ahead`),
since the seal and the pass don't compare the branch once something merged. A row with no branch
skips that read. A read of GitHub that fails
retires nothing. Main's refusal of a report row that links a pull request comes first and stays.
Any other row goes by main's rules.

When it retires a row with such an entry, main first abandons the request of a unit whose return path is a
leg, and the entry says how that went. koto refuses to abandon a request already closed. More rows get an entry now, so `--retire` reads the request's state first and
abandons only an open one. A state that can't be read doesn't hold the row: the entry says the release wasn't checked
and gives the command, as main does when an abandon fails. For an ended row with no off-path entry the reason given to koto is
that the unit had ended and its teardown was confirmed. The entry of a unit that was removed outside the run
still says so.

**The handoff comment.** A stopped worker still owes one. For a unit with
work left open the link may be on its open pull request, not only its issue.
When the worker can't write it, the manager does, under the brief's rules for
what such a comment may say. A unit with neither an issue nor a pull request
has no place for one: the verdict says `handoff none`, as for a removed
worker, and the record's entry stands in for it. `teardown-handoff.sh` and
the pass's own reading of the verdict refuse both today.

**An instance removed after the stop.** The verdict is sealed as stopped at
`teardown_handoff`, and someone may remove the instance before `destroy`.
Today the pass then refuses, because niwa no longer lists it or Claude Code no
longer has its job. It now reads both listings, takes the worker as removed,
archives what survived, cancels a run still going and ends as done, so the
manager answers `destroyed`. That is the order #2843 reports, whose own last
answer, `handed_over`, the step no longer takes. A worker removed before
`teardown` with no koto session and no transcript left is confirmed too: its
instance path comes from the kept identity (the workspace root and the
instance name), where today the check refuses for want of a path.

A row an earlier release wrote may still read `executing` after a landing.
Each reconcile, the first after the upgrade included, asks of a row that
holds the merged pair and hasn't ended whether that merge finishes the unit.
The pull request is found by the Verified head, as above.
If it does, or the row is a scoping sent out alone, the row gets `landed`. If
it doesn't, or the read fails or the pass's time runs out, the phase stays and
the next reconcile asks again. The reconcile also reads the unit's latest
off-path entry, when that is later than its last dispatch. A closing one gives
the row the phase it calls for. `withdrawn` gives none, although the closing
entry it took back still stands before it, and a merge older than it isn't asked
about either: the row keeps its phase until the exit or a later merge settles
it.

A dispatch of a replacement sets the phase it is dispatched at, as today
(`scoping`, `scoping-ahead` or `executing`), and clears `phase_before`. A
`worker-gone` row
comes with one entry: `Unit waits: <unit>; worker gone, <niwa's reason>;
<each failed read, or each open pull request a claim met>; settle it or send a
replacement`. The same facts read twice add no second entry. When the exit
refuses for a unit whose worker is still there, the phase stays as it was. If
that is after one of two pull
requests was merged by hand, the same entry says
`merged outside the merge step` in place of the worker's part, with each open
pull request and unmerged branch.

**Report items.** `report-item.sh add --kind teardown-kept --step teardown
--target <unit and cause>`, for a refused stop too: a `hook-stop` item takes
only a GitHub link as its target, and a worker's instance has none. The
message holds the unit, the worker, the step and niwa's or the hook's words,
made one line, stripped of control and format characters and cut to 500
characters before the call, since the script
refuses a longer or many-lined message for this kind.
Code 6 uses `--kind run-stopped --step wait-leg`, with a hyphen because the
script refuses an underscore in a kind or a step. Work left open uses
`--kind work-left-open --step off-path`, with the unit as its target and the
pull requests and branches in its message. An item is queued only when
its record entry is first written, so one already delivered isn't sent again.

**`shirabe question ruling --in <session> --unit <topic>`.** Refuses with
exit 9 unless the session's latest turn is one the owner typed after the
opening turn, and that turn
names the unit, as a whole word: its topic, or the URL or `#<n>` of its issue or
pull request. `owner/repo#n` counts as the URL. A URL or a number counts only
when this unit alone has it, since two units can share an issue. A turn that
gives only a shared one is refused, and the refusal says to name the unit by its
topic. A number that is both the issue and the pull request of this one unit is
accepted. The turn also has to be later than the unit's latest dispatch, so the turn that asked for the work
can't close it. That time comes from where the off-path check takes it today:
the latest `dispatch` evidence naming the unit in the log of the manager's run, which `--in` names, or that
run's own start for a carried unit, which has none there. When neither gives
a time, `ruling` refuses. It also refuses a turn whose text is over the 4096
bytes koto takes as a reason, and never cuts it short. Each refusal records nothing and says
which of these failed. One turn can close the units it names and no other. When it
names none, the manager's reply says how to name it. Otherwise it records a
settled judgment with `--by person:owner`, `--surface terminal`,
the pointer `unit:<topic>`, the typed text as the reason, and
`--evidence typed-turn:<harness session>/<turn>`, and prints `<session>
<id>`, the form an off-path event cites.

`unit-prs.sh` judges a cited decision from what koto recorded, and doesn't
read the harness record. It keeps today's refusals, among them those of a
decision whose pointer isn't `unit:<topic>` and of one recorded no later than the
unit's latest dispatch, and adds two. A decision that names a person and
carries no typed turn as evidence is refused, and so is one by a
session that neither dispatched the manager nor took over from the one that
did. Both new refusals come out of the exit as the word it has today for a
decision it can't take, `bad-decision`, with `not-typed` or `not-dispatcher`
stored beside it as the reason, so no new word needs a route.

**`unit-handled.sh`.** `owner --topic <t>` runs `ruling` and prints the
citation. It serves both ways of saying it, that a unit is over and that it
is handled outside the run. On a `shirabe` without that verb it closes nothing and names the
version that has it. `dispatcher --topic <t>` prints the one `koto decisions record`
command for the session above, with the pointer filled in. `other --topic
<t> --from <sender>` appends `Instruction not taken:` with the sender, and
closes nothing. An instruction that a unit landed needs no citation: the
manager submits the off-path event with `claim: landed`, and GitHub decides.
`reply` reads `coord/off_path_facts.json` and prints the
answer the manager gives whoever asked. For a unit closed as handled it says
so, naming the unit, what was left open, and quoting the words it acted on. It reads those from the reason of the cited
decision itself, which `ruling` fills with the typed text, and quotes them in full. The facts
`unit-prs.sh` writes hold a shortened copy, which the reply doesn't use. For a unit that turned out to have landed
it says that, and names what is left open. For a refusal it
appends `Instruction waits: <unit>; from <owner or session>; <what is
missing>` and prints each missing thing with what to do about it. For
the reason `not-landed` that is each open pull request by number, that nothing
merged, or what is still to come (the execution not sent, the PLAN's path or
the coordination pull request's number), and the two ways on: merge it, or say
the unit is over. It goes by the stored reason, also when the word is
`unit-waits`.

### Data Flow

The row's phase is written only by `state-holding.sh` and `dispatch-worker.sh`.
The teardown scripts call the first with `--kept <topic>` when a stop or a
removal didn't finish (it does nothing when the row is already gone), and the reconcile calls it for an earlier release's
rows. Every other part reads it. The unit's topic travels in `teardown_topic`, as
it does today, and is cleared on each edge that leaves the teardown states.
Text from niwa, koto, hooks and workers is stored as quoted data, cut to a
length and stripped of control characters by the helpers the scripts
already use.

The amended rule in `SKILL.md` keeps its first sentence and adds the
exception: the teardown pass cancels, without the removing form, the runs in
the instance of a worker this run dispatched, once the record shows its unit
ended and the archive is written. The copies in the skills that dispatch no
worker don't change.

## Implementation Approach

Phase 1 touches nothing the load-survival plan touches and can start at
once. That plan is the one [#2901](https://github.com/tsukumogami/shirabe/pull/2901)
holds. Phases 2 and 3 start after its first two issues have merged,
since the first changes seven of the same scripts. Phases 4, 5 and 7 change
the teardown states and the scripts it later wraps, so they start after the
rest of its code has merged, and `close_run` follows the pattern then on
main. Phase 2 also takes the forced ask out of two of those scripts. That
only removes code and one read, so it doesn't wait. Phase 6 follows phase 2.

The forced ask goes in Phase 2, ahead of the rest of what changes at the
teardown. Phase 2 lets a gone worker's unit end with its work left open and
Phase 6 lets the owner's word end one, so more instances reach the teardown
after each. With the scratch rule still there, a file niwa counts as unique
could be discarded in the time between. The hold on an instance with a file
niwa was told to keep goes in with it, for the same reason: today's removal
takes such a file with it. Neither needs anything the later
phases add: a held instance ends `kept`, as an outcome the pass has today. The
phase `kept` and the report item follow in Phase 5.

Phases 2 to 5 go out in one release, or the lines of `unit-due.sh` that name a
teardown wait for the later ones, as the plan has them do. Otherwise a teardown that
doesn't finish would be named on every visit.

### Phase 1: The worker's ending

Independent of the manager. An unused ending changes nothing for a run in progress.

Deliverables:
- the five worker templates and their diagrams
- `scripts/end-unit-run.sh` and its test
- `scripts/unit-ended-edges_test.sh`, with the bound-leg case

### Phase 2: The record says a unit is over

Everything on the manager's side reads the phase, so it comes next.

Deliverables:
- the forced ask, its accounting and its scratch rule removed, and an instance
  with a file niwa was told to keep held, before
  anything here lets more units end
- the test of whether a merge finishes the unit, asked by every writer of
  `landed`
- the four phases as values in the schema, the progress view and the
  reconcile report, and
  `state-holding.sh` writing `landed`, `ended` and `worker-gone`
- `lib_ended`, `lib_active`, and the phases of an earlier release's rows
- the identity a replacement overwrites, kept, and the unit's PLAN, through a re-brief,
  a handover, a takeover and a rotation
- a gone worker's unit ending with its work left open, and the later checks
  that accept it
- off-path refusals routed through `record`, with `Unit waits:`
- `unit-due.sh`, and its use in `wait`, `pick-facts.sh` and `merged-facts.sh`

### Phase 3: Reading the leg

Depends on Phase 2 for `lib_ended`. Resolves #2912.

Deliverables:
- `leg-origin.sh` code 6, its `wait_leg` edge and report item, `left` on
  `leg_spent`, and the same reading for a worker with no leg
- `wait-target.sh` skipping an ended unit's abandoned leg

### Phase 4: Closing and cancelling

Depends on Phases 1 to 3.

Deliverables:
- `close_run` and `worker-run-close.sh`, with `leg-origin.sh` code 5 and its
  edge
- the due times in `wait-watch.sh`
- the `cancelling` mark
- the cancel step in `teardown-pass.sh`, the archive of a worker with no
  Claude Code job, the removed-worker rule, and one
  pass over every dispatch of a unit
- the close message in the brief, and the amended rule and passage

### Phase 5: Failures that reach the report

Depends on Phase 2.

Deliverables:
- `niwa stop` named at `teardown`, `stop-refused`, and the scripts that write
  `kept`
- niwa's reason in every entry of `teardown-ask.sh`, `teardown-pass.sh` and
  `teardown-defect.sh`, and the report item for the final outcomes, with
  tests that a hold the pass clears queues none and a pass that ends in a
  defect queues one

### Phase 6: Units handled outside the run

Depends on Phase 2.

Deliverables:
- `shirabe question ruling`
- `unit-handled.sh`, and the evidence rule in `unit-prs.sh`
- `handled` with work left open and a listed worker, and the reply to a claim
  that a unit landed (the claim itself is in Phase 2)

### Phase 7: The whole path

Depends on Phases 4 to 6, since the owner's word is how two of its workers'
units end.

Deliverables:
- an engine test from an ended unit to an empty instance, for a live worker,
  a stopped one and a gone one, with stand-ins for niwa and GitHub
- a run started on the previous release resuming at `teardown`

Each phase updates the skill text for what it changes. Tests run koto in a
temporary home with the session backend and bucket settings cleared.

## Security Considerations

The change gives a manager a power it was refused before, cancelling runs it
didn't open, and gives a worker a message that ends its work. Both act on
local koto sessions of the same user. Nothing here downloads or executes
external content, adds a dependency, or sends data to a new service.

**Cancelling the wrong run.** A cancel can't be undone. The cancel step
takes no run name from any message, report or agent. It works from koto's
own listing and the five facts Key Interfaces lists, read just before the
first cancel, and a fact it can't read cancels nothing. The removing
form is never used, so the log survives a mistake. A run a person or another
session opened by hand inside that instance is cancelled too, even when niwa
then keeps the instance. The requirements ask for every run of the instance,
and the record names each one.

**Ending a unit too early.** What the record calls ended now leads to a
cancel. A unit ends in one of three ways: a landing GitHub confirms, a
decision from the owner or the dispatching session, or the off-path `ended`
outcome. The last needs no decision. It needs a worker niwa no longer lists,
or a listed one with no open pull request and no unmerged
work, and the manager's stated reason, which is never a message from a worker
or a sibling. A manager can use it for a
live worker that has pushed nothing, and that is accepted: the unit is the
manager's own to end, a worker whose run is still going is told first and
has ten minutes, and what
a cancel takes away is the run's position, while the branch, the log and the
archive stay. The removal after it takes no file, stash or commit that niwa
counts as unique, because niwa holds the instance for one and nothing
overrides niwa. What goes without counting as unique is listed under Decision 4. A worker dispatched by an earlier release has no closing
steps in its brief, and is asked for its handoff comment as it is today. A
`worker-gone` row isn't an ended unit, and nothing of it is cancelled.

A listing in which niwa wrongly leaves out a live worker would end that unit.
Its pull request and branch stay, the entry and the report name them, and the
manager can send the unit out again.

**A pull request that outlives its unit.** A unit recorded as ended can still
merge. No check in the run reads that as a landing afterwards. The report
item is what tells the session above, and the pull request keeps every rule
of its repository, so nothing lands because of this.

**A close message from the wrong session.** Another session could send a worker the `UNIT
OVER` block. The block holds a unit and one of two words. The script's path,
the place of the comment and the steps come from the brief, so the message
sets none of them, and the script refuses a run outside its own instance.
Whether the sender is the dispatcher is the worker's judgment of an address,
not an enforced boundary. A worker that acts on such a message ends its run early: its
branch, pull request and log stay, the result is a failure that no parent
takes for finished work, and for a unit still open the manager records it,
reports it and can send the unit out again, from the leg or, for a worker
with none, from koto's listing.

**A worker that ends itself.** The edge to `unit_ended` lets a worker leave
any state, past gates that otherwise can't be overridden. It can't be used
to claim work. The result is a failure, it carries no pull request or head,
and it never reaches verification or a landing. Abandoning a run was already
possible by stopping. This makes it visible.

**Another session's result or cancellation on a leg.** Codes 5 and 6 let two kinds of
result past the owner's hold. Neither claims finished work, and neither can
land, merge or close anything: code 5 needs the manager's own record to say
the unit ended, and code 6 leads to a fresh read of niwa. Code 6 also puts an
item in the next report, so a run stopped by someone else isn't lost in the
record. A result that claims work keeps the hold.

**Mistaking someone's message for the owner's word.** `ruling` takes only a
turn the owner typed after the session's opening turn, so a dispatch
brief, a wake-up or another session's message never passes. The turn has to
name the unit, so a "yes" typed about something else closes nothing. It also
has to be later than the unit's latest dispatch, so the turn that asked for
the work is never taken for one that ends it. A decision that names a person and carries no typed turn is refused. A
session's own decision counts only from the dispatcher or the run that took
over from it. Whether the words ask for a closure ("handled elsewhere") or not ("don't close it
yet") is the manager's reading, and no script can settle it. The entry
quotes the words, and the reply quotes them back with the unit it closed, so
the owner sees a wrong reading at once. A unit closed by mistake keeps
everything it has on GitHub, the report names what was left open, and a live
worker gets ten minutes' notice. The exit can't see commits that were never
pushed. For those the protection is niwa's own refusal to remove the
instance, which the pass never overrides.

**Text from outside in the record and reports.** niwa's reasons, hook
messages, koto's errors and the owner's words are quoted. They pass through
the existing cleaning helpers (control characters removed, length cut, except
that the reply to a closure keeps the owner's words whole),
travel in files or standard input and not on a command line, and are
printed as data. The one exception is `ruling`: koto's `decisions record`
takes a reason only as an argument, so the owner's words are on that command
line while it runs. A report item or an instruction may repeat a path or a
branch name from the instance. Reports go only to the escalation target. A
handoff comment can be public. The brief's rules for it apply (no private
repository, path, session or secret), and the existing check looks for
session names. The rest is the worker's care, as it is today.

**Residual risk.** Four limits are accepted. A worker whose session is alive
but missing from Claude Code's job list would have its run cancelled. Today a
run with an event in the last ten minutes would refuse the removed-worker
path, and for ended units that guard goes, because the requirements ask for
the row to leave on the same visit. It needs an ended unit and a finished
archive, so what is lost is the tail of a run whose unit is over. A worker decides by itself whether a close message is
genuine. A decision in the owner's name that was recorded without `ruling` is
taken with the typed turn it cites, and nothing compares the two. And what niwa doesn't count as unique (leftovers
and ignored files, inside the clones too, and commits only a reflog reaches)
goes with the instance.

## Consequences

### Positive

- A finished unit leaves no run that reads as running, and its instance can
  be removed without a person.
- One slow or refused removal no longer stops the next unit, and the session
  above hears of it once.
- A cancellation by anyone stops being a question for the owner.
- No teardown overrides niwa when it holds an instance for something it counts
  as unique.
- The record can be read without asking the manager what happened.

### Negative

- The worker templates gain about 630 conditions and 129 edges that do
  nothing in normal use, and their diagrams gain as many arrows.
- A live worker's unit takes up to ten more minutes to tear down.
- A worker started on an earlier release has no `unit_ended` state, so its
  run is cancelled instead of closed.
- The manager can now cancel runs it didn't open.
- After a refused stop, a live worker can exist beyond the cap.
- More instances stay on disk: every one with a stray file, a stash, or a
  branch whose pull request was closed unmerged, and those niwa holds for
  the reasons in [niwa#1628](https://github.com/tsukumogami/niwa/issues/1628).
- A unit whose worker vanished ends even when its pull request was verified
  and only waiting to merge.
- More units close off the listed path, so more rests on the confirmation of
  such a close staying quick on a long record. It timed out on several hundred
  entries until
  [#2976](https://github.com/tsukumogami/shirabe/issues/2976) was fixed on
  main.
- An owner's instruction has to name the unit; one that doesn't gets a reply
  instead of a closure.
- A decision by a session other than the dispatcher, or the run that took
  over from it, no longer closes a unit,
  which today's check allows.
- `unit-due.sh` adds a read of niwa and GitHub to each visit to `wait`.

### Mitigations

- The compiler refuses most omissions and a test catches the rest. The
  diagrams can leave out the edges to `unit_ended` and say so in one line.
- The wait is spent at the hub, so other units go on.
- The older worker's case ends by itself once those workers finish.
- The cancel is limited by the five facts in Key Interfaces, all checked
  inside the script just before it acts.
- `unit-due.sh` reads niwa once per visit and GitHub only for rows with an
  open pull request, through the step's read cache.
