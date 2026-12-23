---
schema: design/v1
status: Draft
problem: |
  A coordinate manager records a unit as ended and has nothing that closes
  its worker's koto run. No worker workflow can end early on its manager's
  word, a cancel from outside the worker sends the manager to a hold only
  its owner can leave, the teardown pass's failures stay in the record and
  never reach a report, a refused stop fits none of the teardown step's
  answers, and the off-path exit never rewrites the phase of the unit it
  closed or refused.
upstream: docs/prds/PRD-cf2-close-worker-run-scoping.md
---

# DESIGN: Closing a Worker's Run After Its Unit Ends

## Status

Draft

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

**The record.** `off-path-facts.sh` and `state-holding.sh` record an
ending and never write the unit's phase, so a landed or refused unit keeps
reading as executing. The `wait` directive never mentions the off-path
route, and nothing tells a manager what to do with a plain instruction that
a unit is handled outside the run: the `handled` outcome needs a settled
koto judgment whose subject is exactly `unit:<topic>`.

Another change is in flight on the same files: the plan for steps that
survive load reworks how every command state waits, how scripts finish when
rerun, and which commands a manager runs by hand. This design's states and
scripts follow that plan's conventions and its work is ordered after it.

## Decision Drivers

- The worker closes first; the manager's cancel is for a worker that is
  stopped or gone, without asking, once the unit is ended (decided upstream).
- No forced removal, and no question to a person for a teardown that
  couldn't finish (decided upstream).
- shirabe's side only: koto's cancel and niwa's removal are used as they
  are today. Minimum versions are koto 0.59.1, which v0.76.0 already
  requires, and niwa 0.66.0.
- One close route for four worker templates, so a fifth workflow or a new
  state can't miss it, and an engine test can enforce it.
- The manager's template grows as little as possible: every new state costs
  a compatibility entry, a waits row, a diagram edit and an engine test, and
  the `wait` directive is near its byte ceiling.
- Deterministic steps go in scripts with unit tests; the template routes on
  their exit codes. A script finishes when rerun.
- A run started on an earlier release (0.75.0, 0.76.0) resumes on the one
  that carries this.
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

- The states keep the shape they have on main at v0.76.0. A template that
  changes before this is built changes the counts, not the approach.

#### Chosen: one `unit_ended` terminal, reached by a directed transition

Each worker template gains a terminal state `unit_ended` whose result
carries `outcome: unit-ended`, a word no other terminal uses. Each template
also declares a variable, `UNIT_ENDED`, that nothing ever sets. Every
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
request leg the result is promoted as a success with `outcome: unit-ended`.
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
  an instance with its status. The command exists in the minimum koto.
- Ten minutes is long enough for a live worker to take one turn. It is the
  time the removed-worker handoff already uses to call a run quiet.

#### Chosen: a `close_run` state before `teardown`, and the cancel inside the pass

A new manager state, `close_run`, sits between the retire route and
`teardown`. Its action is a new script, `worker-run-close.sh`, which reads
the unit's row, niwa's listing and koto's listing and seals one word for the
template to route on. When the worker is alive and has a run still going,
the manager sends one message and goes back to its hub, so other units move
meanwhile. A later visit finds the run closed or the time passed, and goes
on to `teardown`.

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

`leg-origin.sh --gate` gets two more exit codes. Code 6 is a cancellation not
made by the worker: the result's `result_final_state` is `cancelled`, its
outcome is `cancelled`, and the stamp isn't the worker's. It routes to
`leg_spent`, the route a leg with no usable result already takes. Code 5 is
the close the manager asked for: the outcome is `unit-ended` and the
manager's record shows the unit as ended. It routes to `close_run`. Every
other result is judged as before, so a claim of finished work that can't be
confirmed still goes to the owner.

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

#### Chosen: the recording scripts queue the report item, and an ended unit is off the cap

The scripts that write the `Teardown held:`, `Teardown kept:` and `Teardown
defect:` entries already hold niwa's reason. Each now also calls
`report-item.sh add`, which addresses the item to the escalation target and
adds nothing for a repeat of the same kind, step and target.

`teardown` names `niwa stop <instance>` and gains a fourth answer,
`stop-refused`, with the refusal's message. It routes to `teardown_defect`,
which records the cause and queues the item.

The cap reads one definition, `lib_active`. It gains one condition: a row
whose phase says the unit has ended isn't active. That covers a kept
instance, a refused stop and a worker still listed, with no rule per case.

#### Alternatives Considered

**Tell the manager in prose to queue the item**: Rejected because the gap
today is that nothing calls the script.

**Ask the escalation target what to do**: Rejected because the next unit
would wait on the slowest reader.

**Free the slot when niwa stops listing the worker**: Rejected because a
kept instance would hold its slot for as long as it stays on disk.

### Decision 5: What the record shows, and closing a unit handled elsewhere

Resolved inline.

A row's phase has four values (scoping, scoping-ahead, executing, held), and
none of them says that the unit is over. Nothing reminds a manager
of the off-path route either. A `handled` closure needs a recorded decision, and today
someone has to record it by hand.

Key assumptions:

- The harness record tells a turn the owner typed from a message another
  session sent. The shared typed-turn check already relies on this for
  typed answers.

#### Chosen: four more phases, one script that names what is due, and a typed instruction recorded by the manager

The phase gains `landed`, `ended`, `kept` and `worker-gone`.
`state-holding.sh`, which already writes the row at a landing and at an
off-path ending, writes the phase in the same write. It also writes the row
for a refusal, which today changes nothing.

A new script, `unit-due.sh`, compares the rows with niwa's listing and the
units' pull requests and prints one line per unit that needs a visit:
`off-path <topic>` or `retire <topic>`. The `wait` directive runs it on each
visit and submits what it names. `pick-facts.sh` uses the same function, and
`merged-facts.sh` refuses the ordinary merge event for a unit it names.

For the owner's instruction, `shirabe question` gains a verb, `ruling`. It
uses the check `answer --typed` uses, that the session's latest turn is one
the owner typed, and records the judgment with the owner as decider and the
turn as evidence. The off-path check then requires that evidence of any
decision in the manager's own run that names a person. For the session above
the manager the rule stays as it is, and a script prints the one command
that session runs.

#### Alternatives Considered

**Parse the transcript in a coordinate script**: Rejected because it would
be a second reader of the harness record beside the one the CLI has and
tests.

**Let the manager record the decision on its own reading of who spoke**:
Rejected because a worker's message could then close a unit.

**Drop the decision requirement for `handled`**: Rejected because who
decided would then rest on prose.

**A new row column for the ending**: Rejected because the phase already
answers "where is this unit", and a new column touches every reader of the
table.

## Decision Outcome

**Chosen: one ending for every worker state, a `close_run` state with the
cancel inside the teardown pass, a leg check that reads content before
origin, failures queued by the scripts that see them, and a phase that says
a unit is over.**

### Summary

When a unit ends, the record says so in the row's phase, and `unit-due.sh`
names the unit for retirement. The manager enters `close_run`. If the worker
is alive and its run is going, the manager sends one fixed message: the unit
is over, write down what exists only in your head, then run
`end-unit-run.sh`. That script ends the worker's child runs and then its own
at `unit_ended`. The result reaches the manager's leg as `unit-ended`, the
leg check recognizes it, and the manager goes on to `teardown`.

If the worker is stopped or gone, or doesn't close within ten minutes,
`teardown` stops the session with `niwa stop` when it is still there. The
pass writes its archive, abandons the unit's request, cancels what koto
still lists as running in that instance, records each cancel, and then asks
niwa to remove the instance.

If the stop is refused, or niwa won't remove the instance, the script that
sees it writes niwa's reason to the record and queues one item for the next
report. The row reads `kept`, holds no slot, and the manager picks its next
unit. A cancellation that somebody else made is recorded and never held for
the owner.

### Rationale

The parts share one fact, that the unit has ended, and keep it in one
place. The cap, the cancel, the leg check and the due list all read the
row's phase, so they can't disagree about which units are over. The order
that matters most, archive then cancel then removal, lives inside one script
that can be rerun.

The cost is spread over the worker templates: about 630 added conditions that
do nothing in normal use. It buys an ending that works from every state on
the koto already required, with the compiler refusing most ways of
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
  what a worker does when the close message arrives.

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
  reply to a refusal.
- `scripts/teardown-pass.sh`: the cancel step.
- `scripts/leg-origin.sh`, `scripts/wait-target.sh`: reading a cancelled leg
  and a closed one, and skipping an ended unit's abandoned leg.
- `scripts/teardown-ask.sh`, `scripts/teardown-defect.sh`: niwa's reason on
  every entry, and the report item.
- `scripts/state-holding.sh`, `scripts/state-common.sh`,
  `scripts/state-schema.jq`, `scripts/progress-view.sh`: the four phases,
  the cap, and how they read.
- `scripts/off-path-facts.sh`, `scripts/unit-prs.sh`,
  `scripts/merged-facts.sh`, `scripts/pick-facts.sh`: the due list, the
  refusal of the ordinary merge event, and the evidence a person's decision
  needs.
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
ended: <landed | ended | handled>, <reason from the record>
do, in order:
1. Write what exists only in your head as a comment on <pull request or issue>.
2. Run: <plugin root>/scripts/end-unit-run.sh --session <your run>
3. Reply with the comment's link and the script's last line.
Raise no question and start nothing else.
=== END ===
```

The brief says to act on this block only when it comes from the session that
dispatched the worker, and to report it otherwise.

**`end-unit-run.sh --session <run>`.** Lists the running sessions below the
run, deepest first. It closes a skill session with `skill-session.sh close
<name> abandoned`, and ends a workflow run by recording a decision that
names `unit_ended`, then `koto next <name> --no-cleanup --to unit_ended`.
The given run goes last. It is safe to rerun: a session already finished or
cancelled is skipped.

| Exit | Meaning | Last line |
|---|---|---|
| 0 | every run is at an end state | `unit-ended <run>` |
| 3 | a run has no such ending (a template from an earlier release) | `cannot-end <run>: <why>` |
| 1 | koto refused | `cannot-end <run>: <koto's message>` |

**`worker-run-close.sh`.** `check --session <s>` is `close_run`'s action. It
takes the unit from `teardown_topic`, or from `report_topic` when the
manager came from a leg, and seals one word:

| Word | When | Next |
|---|---|---|
| `close-none` | no run is running, the worker isn't alive, or the unit isn't ended | `teardown` |
| `close-owed` | worker alive, a run running, no message yet | stay for `sent` or `unreachable` |
| `close-waiting` | message sent, under ten minutes ago | `record`, then `wait` |
| `close-late` | ten minutes passed, or the worker answered it can't | `teardown` |

A unit that isn't ended passes through as it does today, with nothing asked
and nothing cancelled. `message --session <s>` writes a `Close asked:` entry
with the time, then prints the block. A rerun prints the same block and adds
no entry. `unreachable` goes to `teardown` like `close-late`. For a worker
with no request leg, `check` reads the close from koto's listing.

**The cancel step of `teardown-pass.sh`.** It runs with `--cleanup`, once
the archive's `MANIFEST` is complete, and only when the row's phase says the
unit ended. It takes the runs koto lists as running under the instance's
path. It also takes those of an earlier worker this manager dispatched for
the unit, when this run holds that worker's archive. For each, children
first:

1. abandon the unit's request, if it is open (koto exits 2 on one already
   closed, so the step reads its state first, and so does the abandon that
   `state-holding.sh --retire` makes later);
2. `koto cancel <run>`, never with `--cleanup`;
3. append `Run cancelled: <run>; by this manager; <reason>` to the record.

The reason is one of `worker gone`, `worker stopped`, `no close within 10
minutes`, `worker could not end it`. A rerun that finds a run cancelled and
archived as running, with no entry, writes the entry. When koto refuses, the
entry is `Run not cancelled: <run>; <koto's message>` and the pass goes on.

**`leg-origin.sh --gate` exit codes.** 0 confirmed, 2 unreadable, 3
unchecked and 4 not confirmed keep their meaning. New: 5, a `unit-ended`
result for a unit the record shows as ended; 6, a cancellation the worker's
session didn't make. A `unit-ended` result for a unit that is still open is
judged by its stamp, as any result is. On 6 the manager appends `Run
cancelled elsewhere: <unit>; origin not the worker` and leaves the row as it
was.

**Row phases.**

| Phase | Written when | Counts against the cap |
|---|---|---|
| `landed` | the listed landing, or off-path `landed` | no |
| `ended` | off-path `ended` or `handled` | no |
| `kept` | a stop or a removal didn't finish | no |
| `worker-gone` | the worker is gone and the exit refused | no, as today |

A dispatch of a replacement sets `executing` again. A `worker-gone` row
comes with one entry: `Unit waits: <unit>; worker gone, <niwa's reason>;
<each open pull request or branch>; settle it or send a replacement`. The
same refusal read twice adds no second entry.

**Report items.** `report-item.sh add --kind teardown-kept --step teardown
--target <unit and cause>`, or `--kind hook-stop` for a refused stop. The
message holds the unit, the worker, the step and niwa's or the hook's words.

**`shirabe question ruling --in <session> --unit <topic>`.** Refuses with
exit 9 unless the session's latest turn is one the owner typed. Otherwise it
records a settled judgment with `--by person:owner`, `--surface terminal`,
the pointer `unit:<topic>`, the typed text as the reason, and
`--evidence typed-turn:<harness session>/<turn>`, and prints `<session>
<id>`, the form an off-path event cites.

**`unit-handled.sh`.** `owner --topic <t>` runs `ruling` and prints the
citation. `dispatcher --topic <t>` prints the one `koto decisions record`
command for the session above, with the pointer filled in. `other --topic
<t> --from <sender>` appends `Instruction not taken:` with the sender, and
closes nothing. `reply` reads `coord/off_path_facts.json` and prints each
missing thing with what to do about it.

### Data Flow

The row's phase is written only by `state-holding.sh` and `dispatch-worker.sh`.
Every other part reads it. The unit's topic travels in `teardown_topic`, as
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

The work starts after the first two issues of the load-survival plan have
merged, since the first changes seven of the same scripts. Where that plan
later wraps every command state, `close_run` follows the pattern then on
main.

### Phase 1: The worker's ending

Independent of the manager and of the load-survival plan, so it can land
first. An unused ending changes nothing for a run in progress.

Deliverables:
- the five worker templates and their diagrams
- `scripts/end-unit-run.sh` and its test
- `scripts/unit-ended-edges_test.sh`, with the bound-leg case

### Phase 2: The record says a unit is over

Everything on the manager's side reads the phase, so it comes next.

Deliverables:
- the four phases in the schema, `state-holding.sh` and the progress view
- `lib_active`
- off-path refusals routed through `record`, with `Unit waits:`
- `unit-due.sh`, and its use in `wait`, `pick-facts.sh` and `merged-facts.sh`

### Phase 3: Reading the leg

Depends on Phase 2 for "the unit is ended". Resolves #2912.

Deliverables:
- `leg-origin.sh` codes 5 and 6, the `wait_leg` edges, `left` on `leg_spent`
- `wait-target.sh` skipping an ended unit's abandoned leg

### Phase 4: Closing and cancelling

Depends on Phases 1 to 3.

Deliverables:
- `close_run` and `worker-run-close.sh`
- the cancel step in `teardown-pass.sh`
- the close message in the brief, and the amended rule and passage

### Phase 5: Failures that reach the report

Depends on Phase 2.

Deliverables:
- `niwa stop` named at `teardown`, and `stop-refused`
- niwa's reason and the report item in `teardown-ask.sh`,
  `teardown-pass.sh` and `teardown-defect.sh`

### Phase 6: Units handled outside the run

Depends on Phase 2.

Deliverables:
- `shirabe question ruling`
- `unit-handled.sh`, and the evidence rule in `unit-prs.sh`

### Phase 7: The whole path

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
own listing under the instance's path, compared by whole path components,
and requires all of: a dispatch of that worker in this manager's log, a row
phase that says the unit ended, niwa's listing not showing the worker alive,
and a complete archive. A missing or unreadable fact cancels nothing. The
removing form is never used, so the log survives a mistake.

**A forged close message.** Another session could send a worker the `UNIT
OVER` block. The brief tells the worker to act on it only from the session
that dispatched it, and to report any other. The message names one fixed
script and the worker's own run, so following it can't run arbitrary text.
The check is the worker's judgment of a sender address, not an enforced
boundary. The damage is bounded: the worker's branch and pull request stay,
its log stays, and a `unit-ended` result for a unit still open is
judged by its stamp instead of being taken as a close.

**A forged result or cancellation on a leg.** Codes 5 and 6 let two kinds of
result past the owner's hold. Neither claims finished work, and neither can
land, merge or close anything: code 5 needs the manager's own record to say
the unit ended, and code 6 only leads to a fresh read of niwa. A result that
claims work keeps the hold.

**A forged owner instruction.** Closing a unit as handled on the owner's word
is worth forging. `ruling` accepts only the latest turn of the session's own
harness record, labelled as typed and after the opening turn, so a dispatch
brief, a wake-up or another session's message never passes. The off-path
check also refuses a decision in the manager's own run that names a person
without that evidence. The exit still refuses a unit with an open pull
request or unmerged work. A manager that writes koto's store or the harness
record directly could defeat this. All of these processes run as one user,
so the evidence is attribution, not proof, as the leg check already states.

**Text from outside in the record and reports.** niwa's reasons, hook
messages, koto's errors and the owner's words are quoted. They pass through
the existing cleaning helpers (control characters removed, length cut),
travel in files or standard input and never on a command line, and are
printed as data. A report item or an instruction may repeat a path or a
branch name from the instance. Reports go only to the escalation target. A
handoff comment is public, and the existing check for session names in it
still applies.

**Residual risk.** A worker alive but missing from niwa's listing after an
outage could be read as gone and have its run cancelled. It needs an ended
unit and a finished archive, so what is lost is the tail of a run
whose unit is over. The existing rule that a worker whose run moved in the
last ten minutes isn't over applies before the cancel, too.

## Consequences

### Positive

- A finished unit leaves no run that reads as running, and its instance can
  be removed without a person.
- One slow or refused removal no longer stops the next unit, and the session
  above hears of it once.
- A cancellation by anyone stops being a question for the owner.
- The record can be read without asking the manager what happened.

### Negative

- The worker templates gain about 630 conditions and 129 edges that do
  nothing in normal use, and their diagrams gain as many arrows.
- A live worker's unit takes up to ten more minutes to tear down.
- A worker started on an earlier release has no `unit_ended` state, so its
  run is cancelled instead of closed.
- The manager can now cancel runs it didn't open.
- `unit-due.sh` adds a read of niwa and GitHub to each visit to `wait`.

### Mitigations

- The compiler refuses most omissions and a test catches the rest. The
  diagrams can leave out the edges to `unit_ended` and say so in one line.
- The wait is spent at the hub, so other units go on.
- The older worker's case ends by itself once those workers finish.
- The cancel is limited by the instance's path, the row's phase and the
  archive, all checked inside the script.
- `unit-due.sh` reads niwa once per visit and GitHub only for rows with an
  open pull request, through the step's read cache.
