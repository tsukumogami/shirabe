---
schema: design/v1
status: Planned
problem: |
  A coordinator's context is cut by a compaction in place, a handover to a
  successor, the run finishing, or the session dying, and no shirabe code
  notices any of them. The only per-request figures that leave a session are
  the runtime's token totals, which carry no source class and mark no cut, so
  nothing in the telemetry backend can say what filled a context before a cut,
  why it was cut, or which sources grow from one cut to the next.
decision: |
  Each cut is sent by the first step that runs after it and owns its cause:
  informational cut capture gates in the coordinator's read states for a
  compaction, the successor's takeover for a handover, the closing states for
  a finish, and niwa's reap or a stale-run check for a crash. One script,
  `cut-capture.sh`, computes every cut not yet on the run's ledger from the
  transcript and the koto event log with a jq program and a rule table, and
  sends it as one content-free `coordinator-cut` event with flat fields
  through `scripts/emit-event.sh`. The ledger key and a stable cut id keep one
  record per cut.
rationale: |
  Owning each cut by its cause means the after figure exists when the record
  is sent, so no cut needs a second event. The ledger lives in the koto run,
  the one local store the fleet telemetry rules allow, and a takeover
  carries it into the successor's run at koto's fence, so the lineage keeps
  one ledger. The breakdown is a pure function of two files already
  on the host, so fixtures can pin every figure without a live lineage. A
  runtime compaction hook was rejected because it runs before the next turn
  and can't know the context after the cut, a detached waiter or host timer
  because it's the host job the telemetry rules retired, and a nested event
  shape because the sender takes only flat scalar fields.
upstream: docs/prds/PRD-coordinator-succession-context-breakdown.md
decision_provenance: inline-resolved
---

# DESIGN: Coordinator Succession Context Breakdown

## Status

Planned

## Context and Problem Statement

A coordinator run by `/shirabe:coordinate` is a chain of koto runs that
several agent sessions drive in turn. The first session opens the first run.
A successor dispatched with `dispatch-worker.sh --successor` takes it over by
opening a new run that continues it through koto's fence (`koto init
--continues <run> --supersede`, which carries the record across), and the
older session's next write to the old run is refused with
`session_superseded`. Between those
handovers the runtime may compact a session in place, the run may finish at
`rotation_end` or the teardown terminals, or the session may die and leave the
run where it stood. Each of those is a cut: the end of one session's context.

None of the four is visible to shirabe today. The coordinate template has no
state that marks a coordinator's own handover, compaction happens inside the
runtime between two of the coordinator's turns, and a killed session runs
nothing at all. The one place that sees a removed session is niwa's
`[session.on_reap]` step, which shirabe already serves with
`skills/coordinate/scripts/unit-removed.sh record`, inside a 10-second limit
and after the instance is gone. Its old end-of-life capture was retired
because detached sweeps piled up on the host, and the fleet-cost design that
replaced it set the rules every new event follows: telemetry is sent inline by
a script that already runs, the koto session is the only local storage,
nothing runs on the host to collect it, and `scripts/emit-event.sh` is the
only file allowed to run the shared sender (`check-event-sender-names.sh`
fails the build otherwise).

The data needed is all in two places on the host. The session's transcript
(the runtime's JSONL) has every main-thread request with its token totals, the
tool calls and results that entered the context, and a `compact_boundary`
record at each compaction; `scripts/context-size.sh` already reads its totals
and boundaries. The koto run's event log has every state entry with its time,
which says when the session ticked, when it waited and when it reached the
loop. The runtime's own telemetry has neither per-item sizes nor cut markers,
so the breakdown has to be computed on the host from these two sources and
leave as content-free numbers and labels.

The requirements are in
`docs/prds/PRD-coordinator-succession-context-breakdown.md`, and this design
answers them by number: one record per cut (R1), with identity (R2), one
cause in a fixed order (R3), timing and sizes (R4), a breakdown by source
class (R5) that reaches its coverage floor (R6), the largest items (R7), idle
wait-tick re-reads (R8) and a read-in end this design defines (R9), all
readable off the host (R10, R13) and joinable on session and time (R12). A
crash still gets a record (R11). A script computes it with no model call and
no coordinator turn (R14, R15), it carries no content (R16), it arrives within
the stated delay (R17), and a failure adds at most five seconds and blocks
nothing (R18).

## Decision Drivers

- **Fit the sender contract as it is.** Events go through
  `scripts/emit-event.sh`, one scope with an allow-listed set of kinds and
  fields; every field is a scalar `id`, `name`, `pr`, `bool` or `int`, with no
  arrays, floats or free text. The sender stamps the sending session's id and
  the send time, which for a capture run by a successor or a removal step are
  not the cut's, so the cut's own session and time travel as fields.
- **No host job.** No detached process, timer or sweep daemon. Capture rides
  steps that already run: a koto state action inside a tick the coordinator
  already makes, a runtime hook, or the on-reap step.
- **The koto session is the only local store.** Anything capture must
  remember (which cuts it sent) lives in the coordinator run's koto context.
  A takeover's fence carries it into the successor's run, so every session of
  the lineage reads and writes one copy.
- **Bounded time.** Every capture call runs under one deadline that keeps it
  inside the 5-second budget, and gives up quietly rather than blocking a
  tick, a hook or a reap.
- **The after figure arrives later than the cut.** The context after a
  compaction is only known at the compacted session's next turn, and after a
  handover at the successor's first. The trigger that sends a record has to
  run once that turn exists.
- **Transcripts are large.** A coordinator transcript can run to tens of
  megabytes, so the pass that finds pending cuts must be cheap and the full
  breakdown must run only when a cut is actually pending.
- **Testable with fixtures.** The breakdown is a pure function of a transcript
  and an event log, so it can be checked against saved fixtures without a
  live lineage, and the same input always gives the same record.

## Considered Options

### Decision 1: Which step captures each cut, and how a cut stays one record

Resolved inline.

Four kinds of cut end a coordinator's context, and no single step sees all of
them. A chosen handover is visible to the coordinate workflow; a compaction
happens inside the runtime between two turns; a finish is a workflow state; a
crash runs nothing, so only something outside the dead session can notice it.
Each record also needs the context at the first turn after its cut, which
doesn't exist when the cut happens. The step that sends a record therefore has
to run after that turn, and when two steps can see the same cut the backend
must still end up with one record.

Key assumptions:

- A koto command gate runs inside the tick that evaluates it, with the
  session's environment, so it knows the agent session id and adds no turn.
- A successor runs on the same host as its predecessor, so it can read the
  predecessor's transcript while its own takeover runs.
- A pre-check that counts `compact_boundary` lines and compares them with the
  ledger takes well under 100 ms on a large transcript, so it can run on every
  pass through the loop's read states.

#### Chosen: cause-owned capture with a ledger and a stable cut id

One script, `skills/coordinate/scripts/cut-capture.sh`, sends every record. It
runs from the one step that owns each cause, always after the cut's after-turn
exists:

- **Compaction**: the compacted session's next pass through the loop's read
  states, `pick_facts` and `take_report`, through an informational gate
  `cut_capture_loop` that always exits 0 and that no transition reads. The `wait`
  hub stays as it is, with no action and no gate, so an idle tick still
  appends nothing to the log.
- **Handover**: the successor's `reconcile_pass`, in the new run the takeover
  opened, the first state a takeover reaches once its record is found. By then the successor has taken several
  turns, so its first turn's context is known, and the predecessor's
  transcript is still on the host.
- **Finish**: `rotation_end` and `roadmap_close_step`, the states a run passes
  through on its way to a closing terminal.
- **Crash**: the on-reap step niwa already runs, `unit-removed.sh record`,
  which calls the capture for a coordinator session it removes. A session
  that's never removed is found by a stale-run check inside other
  coordinators' `pick_facts` gate: at most once every ten minutes per
  coordinator (the time of its last check kept in that coordinator's own run
  context, so a host with several live coordinators checks a little more
  often, never less), it
  lists coordinate runs in the local koto store that aren't terminal, haven't
  been taken over, and whose driving session's transcript has had no turn for
  100 minutes. That leaves the ten-minute check interval and the send inside
  R17's two hours.

Every capture reads the run's ledger, key `telemetry/cuts-sent` in the
coordinator run's koto context, and sends only cuts not on it. A takeover
carries the ledger into the successor's run at the fence (Decision 5), so a
lineage has one ledger however many runs it spans. A cut's id is
`<agent session id>:<n>`, where `n` is the cut's position among that session's
cuts (`1` for its first compaction, and so on, with the session's end taking
the next number). The id is a field on the record, so if a race between two
owners still sends a cut twice, a reader counts distinct cut ids and the
duplicate adds nothing. Ownership by cause keeps that race to two cases: a
reap that lands while a successor's takeover is capturing the same handover,
and a stale-run check that runs just as the session is reaped.

#### Alternatives Considered

**A runtime hook as the compaction sender.** A `PreCompact` or
`SessionStart` hook matched on `compact` fires at the moment of the cut, with
no turn of its own. Rejected because neither can know the context at the next
turn: `PreCompact` runs before the compaction and `SessionStart` before the
first request after it. Sending without the after figure would need a second
event to carry it, which makes one cut two records.

**A runtime `Stop` hook on every turn.** It would catch a compaction at the
first turn after it, wherever the session is in its loop. Rejected because the
plugin's hooks run in every session that loads shirabe, workers included, so
each turn of every session would pay for a check that matters only to
coordinators.

**A detached waiter or a host timer.** Rejected because it's a host job, the
thing the fleet-cost design retired after its sweeps piled up, and it would
outlive the step that started it.

**Capture in the predecessor at `dispatch-worker.sh --successor`.** Rejected
because the successor hasn't taken a turn yet, so the after figure is missing,
and because the predecessor's context is still growing when it dispatches.

**One batch at the end of the run.** Rejected because a killed session never
reaches the end, and a run that's taken over many times would hold its cuts
until the last session finished.

### Decision 2: How a cut's context is split into classes and items

Resolved inline.

The runtime reports, for each request, the tokens it read: new input, cache
reads and cache writes. It doesn't report what those tokens were. The
breakdown has to come from the transcript, which holds every item that entered
the context, and the koto event log, which says when the session reached each
state. It must be a pure function of those two inputs, sum exactly to the
measured context, and land at least 90% of it in named classes.

Key assumptions:

- An item's share of its turn's growth in bytes is close enough to its share
  in tokens that classes built from it reach the 90% floor.
- The run's event log holds every state entry with its time, so read-in end
  can be fixed to a state entry.

#### Chosen: byte-apportioned growth, a fixed rule table, read-in end at the first loop entry

A turn is one main-thread request, a unique `message.id` on an assistant entry
that isn't a sidechain. Its context is `input_tokens` plus
`cache_read_input_tokens` plus `cache_creation_input_tokens`, the sum
`scripts/context-size.sh` already reads. The items that enter between turn
`k-1` and turn `k` (tool results, the coordinator's own reply text and tool
inputs from turn `k-1`, messages, hook output, user and system lines) share the
growth from `k-1` to `k` in proportion to their byte length. Rounding goes to
the largest item, so the shares sum to the growth exactly. When the growth is
zero or negative, which happens when the cache is rebuilt, the items get zero
and the difference goes to `unattributed`.

Each item lands in one class by the first matching row of a fixed rule table,
`cut-classes.tsv`, checked in beside the capture:

| Class | Matches |
|---|---|
| `read-in`, part `skill-file` | before read-in end: the Skill tool's result, and any read of a file under a plugin's `skills/` or `references/` directory |
| `read-in`, part `brief-and-rules` | before read-in end: the session's first user line, reads of a dispatch brief, a handover note, `CLAUDE.md` or a rules file |
| `read-in`, part `record-copy` | before read-in end: reads of the coordination record (`coord-log.sh`, `state-*.sh`, `koto context get` on the run) |
| `koto-directive` | the result of a `koto next` or `koto status` call |
| `peer-message` | a message delivered from another session |
| `record-read` | after read-in end, the record reads that `record-copy` matches before it |
| `pr-and-doc-read` | a `gh` call, and a read of a file under `docs/` or of any Markdown file in the repository |
| `hook-and-system` | hook output, system reminders, and runtime notices |
| `own-writing` | the coordinator's own reply text and the inputs of its tool calls |
| `other` | an item no row matches |

A tool call that reads several kinds of thing is classed by its target: the
path it reads, the program it runs, or the session it messages. `read-in`'s
fourth part, `harness-baseline`, is the context at the session's first turn,
with no items. After a compaction in place, `read-in` holds one part,
`compaction-carry`, equal to the context at the interval's first turn, and the
four other parts are zero.

Read-in ends at the first turn after the session's first entry into
`pick_facts` or `wait` in the event log, whichever comes first. A fresh start
and a takeover both reach one of them once they've read their brief, the
record and the state they continue, so the point means the same thing for
every session and role. The context at that turn, and the read-in parts at it,
go on the record of the session's first interval.

The idle-wait figures come from the transcript, not the event log, because the
`wait` hub writes nothing on an idle tick. A tick is a `koto next` call on the
run's session; an idle wait tick is one whose result reports state `wait`
both before and after the call. Its re-read is the context of every turn from
that tick to the next tick, summed.

#### Alternatives Considered

**Counting each item with a tokenizer.** Rejected because it adds a model
dependency to a script that must stay deterministic and cheap, and it still
wouldn't match what the runtime counted, since caching changes what a request
reads.

**Bytes only, with no apportioning.** Rejected because byte totals don't sum
to the measured context, so the classes couldn't meet the requirement that
they add up to it.

**Read-in end at a fixed turn count or a fixed share of the window.**
Rejected because a director reads far more than a manager before its loop
starts, so a fixed count would cut one role's read-in short and pad the other.

### Decision 3: The record on the wire

Resolved inline.

The record travels through the shared sender, which accepts one scope's
allow-listed kinds and fields, every field a scalar, and stamps the sending
session and the send time itself. Capture often runs in a session other than
the one whose cut it reports, and later than the cut, so the stamps alone
can't identify the cut.

Key assumptions:

- The sender's allow-list rows for the new scope are added outside this
  repository from the names this design gives, the same way as for
  `unit-cost`.
- About seventy fields fit in one event.

#### Chosen: scope `coordinator-cut`, one kind `cut`, flat scalar fields

Each cut is one event of kind `cut` under scope `coordinator-cut`, sent with
`scripts/emit-event.sh`. Each class, each read-in part and each of the ten
largest items is its own scalar field (the table is under Key Interfaces).
The lineage key is the koto session id of the lineage's first run, the run
koto's continues links lead back to. The opener walks those links once when
it opens or continues a run and stores the id in `record/meta.lineage`, which
every later run carries (Decision 5), and the id is a UUID koto mints, with no
instance or session name in it. The cut's own session and time are fields, `cut.session` and `cut.at`,
so a record is joined to the planned succession event and compaction figure
on them, not on the sender's stamps.

#### Alternatives Considered

**Several kinds per cut** (a timing event, a breakdown event, an items
event). Rejected because one cut would become three events a reader must join
before it can read anything, and a partial send would leave a cut half
recorded.

**One field holding the breakdown as JSON.** Rejected because the sender has
no free-text or nested shape and would drop it.

**The niwa dispatch id or the session's instance name as lineage key.**
Rejected because each successor gets its own dispatch and instance, and the
requirement forbids instance and session names in the key.

### Decision 4: What a capture does when it runs out of time

Resolved inline.

Each capture runs under a deadline so a handover, compaction or teardown
waits at most 5 seconds more for it. A long transcript can take longer than
that to break down.

#### Chosen: send nothing, record nothing, and let the next trigger retry

When the deadline passes, the capture stops, sends nothing and leaves the
ledger unchanged. The next pass through the loop's read states, the reap, or
the stale-run check tries the same cut again. The pre-check that decides
whether anything is pending stays outside the breakdown and well under the
deadline.

#### Alternatives Considered

**Send a partial record with the timing and no breakdown.** Rejected because
the retry would then send a second record for the same cut, with the
breakdown, and the reader would have to pick one.

**Raise the deadline.** Rejected because the requirement caps the added time
at 5 seconds, and the reap step's own limit is 10.

### Decision 5: One ledger, one lineage key and the session list across takeovers

Delegated to /decision. Resolved during implementation, when the takeover capture met the code.

The first draft of this design assumed a successor keeps driving the same
koto run. It doesn't. `coordinate-open.sh` takes a run over with `koto init
<new> --continues <old> --supersede`, carrying `record/`, `legs/` and a few
named keys, so the successor works in a new run that starts with no
`telemetry/` key, and a lineage key read from the current run's header
changes at every takeover. The successor also needs the predecessor's agent
session to find its transcript. koto records none that a capture can use: in
koto 0.44.1 the `transitioned` and `workflow_initialized` events carry no
actor, and `session_superseded`, in the predecessor's log, names the
successor. `record/meta`'s `driver` is written only at a takeover, so the
first session of a lineage, and a crash restart by a new session, are
recorded nowhere.

Key assumptions:

- `koto init --carry telemetry/` is a no-op when the predecessor holds no
  `telemetry/` key, as `--carry legs/` already is for a run with no legs.

#### Chosen: carry `telemetry/` at the fence, lineage from the chain start, sessions recorded by the opener

- **One ledger.** The takeover's `koto init` adds `--carry telemetry/`. The
  successor's run holds the predecessor's ledger as it stood at the fence,
  and koto refuses every later write to the fenced run, so the successor
  reads and writes one ledger.
- **Lineage.** `cut.lineage` is the koto session id of the lineage's first
  run. The opener resolves it once, when it opens or continues a run: it
  takes the run that `coord-log.sh chain-start --id`'s walk over koto's own
  continues links ends at, and stores that run's header id as `lineage` in
  `record/meta`. The fence and a carry copy `record/` whole, so every later
  run of the lineage holds the same value without walking again. The capture
  reads `record/meta.lineage` and never walks the chain itself, which keeps
  the walk out of the five-second budget. A run with no stored value (one
  opened before this change) uses its own header id, as a one-run lineage
  does. The value is written by the opener, the same writer whose `driver`
  the gate already trusts, never by the capture.
- **Sessions.** `coordinate-open.sh` appends the caller's Claude session id
  (`CLAUDE_CODE_SESSION_ID`, checked against the `id` shape) to a `sessions`
  list in `record/meta` on every start: creation, resume and takeover. It
  appends once per start and never twice for one start run again after a
  crash. The fence carries `record/meta` whole, so the successor's list is
  the predecessor's plus its own entry. `driver` and the rule that decides a
  resume from a takeover are unchanged.
- **The predecessor's session.** The takeover capture takes the last entry
  of the predecessor run's `record/meta.sessions` that differs from the
  caller.
- **Older runs.** A run opened before the list existed has none. Its
  takeover finds no predecessor session and sends no handover; its
  compactions are still sent by its own loop gate.
- **Restarts.** A restarted session's earlier interval is found the same
  way. Sending it belongs to the reap and the stale-run check.
- **A carried run starts with an empty ledger.** A carry (`core_carry`)
  copies `record/` and `legs/` but not `telemetry/`, so a run carried from
  an earlier one starts with no ledger. The first capture that finds no
  ledger in a run whose `record/meta.sessions` holds an entry from before
  the run opened says so in plain words: it writes `telemetry/ledger-note`
  once, reading "This run's cut ledger started empty when it was carried
  from an earlier run; cuts sent before then are not listed here." The gate
  still prints nothing.

#### Alternatives Considered

**A `telemetry/lineage` key and two ledgers.** The takeover gate would pass
the lineage on in a new key and read both runs' ledgers. Rejected because
the key is one a worker can write, every capture would have to merge two
ledgers for good, and its fallback for the predecessor's session rested on
an actor stamp koto doesn't write.

**Defer the takeover capture.** Rejected because it loses the successor
field, the handover cause and every taken-over session's last interval,
and the work it defers is the same work.

**Record `driver` at creation.** It would cover the first session.
Rejected because it changes how a crash restart by a new session is told
apart from a takeover.

**A session key under `telemetry/` written by the capture.** Rejected
because a capture-written key is one a worker can write too.

### Decision 6: How a context-limit cut is recognized

Delegated to /decision. Resolved during implementation.

The PRD gives a cut the cause `context-limit` when the runtime's
context-limit notice came shortly before it, and the first draft of this
design matched that notice with patterns in `cut-classes.tsv`. A read-only
sample taken on 2026-12-01 across 479 local transcripts, recording field
names and enumerated values only, found no such entry. It held 209
`compact_boundary` entries, and every one carried `compactMetadata.trigger`:
`auto` 206 times and `manual` 3 times. The sample describes what the runtime
wrote then. Claude Code promises none of it.

Key assumptions:

- `trigger` keeps the values `auto` and `manual`. If it changes, a new value
  falls to `compaction`, the safe side, and reads undercount forced cuts
  until the rule is updated.

#### Chosen: the compaction trigger decides

A compaction cut is `context-limit` when its `compact_boundary` has
`compactMetadata.trigger` exactly `auto`. `manual`, a missing trigger or any
other value gives `compaction`. A handover is always `handover`, since the
coordinator chooses it. A finish and a crash keep their causes. The cause
order is finish, crash, context-limit, compaction, handover. There is no
notice window and no notice pattern.

#### Alternatives Considered

**Drop `context-limit`.** Every compaction would be `compaction`. Rejected
because it loses the split between a cut forced on the coordinator and one
it chose, which is what the cause is for, and `cut.cause` would repeat
`cut.form`.

**A margin on the compaction's `preTokens`.** Rejected because the context
window isn't in anything the capture reads, and it would restate `trigger ==
auto` with a threshold to tune.

## Decision Outcome

Every cut is sent by the first step that runs after it and owns its cause:
the loop's read states for a compaction, the successor's takeover for a
handover, the closing states for a finish, and the reap or a stale-run check
for a crash. Each runs the same capture, which reads the run's ledger, works
out every cut not yet sent from the transcript and the event log, and sends
each as one `coordinator-cut` event with flat fields. The ledger and the
stable cut id together keep one record per cut.

The pieces fit because each answers a different constraint. Ownership by
cause means the after figure exists when the record is sent, so no cut needs
a second event to finish it. The ledger lives in the koto run, the one store
the fleet design allows, and every session of the lineage shares it because a
takeover carries it into the successor's run at koto's fence, after which
koto refuses writes to the old run. The breakdown is a pure function of two
files already on the host, so the same inputs always give the same record and
fixtures can test it without a live lineage. Flat scalar fields are the only
shape the sender takes, and naming the cut's own session and time keeps the
record joinable when it's sent late or by someone else.

## Solution Architecture

### Overview

A capture script runs inside steps that already happen: a koto gate in the
coordinator's own ticks, the successor's takeover, the closing states, and
niwa's on-reap step. It finds the run's transcripts, works out which cuts
aren't on the run's ledger yet and whose after-turn exists, computes each
one's record with a jq program and a rule table, sends it through
`scripts/emit-event.sh`, and adds its id to the ledger. Nothing else changes
in the coordinator's loop, and nothing is kept on the host except three keys
in the coordinator run's koto context: the ledger, the stale-run check's last
time and the retry record (Key Interfaces). A takeover carries all three into
the successor's run. The opener adds one list to the record it already
writes: the Claude sessions that have started the run.

### Components

- **`skills/coordinate/scripts/cut-capture.sh`**, the entry point, with three
  modes:
  - `cut-capture.sh gate --session <koto session>`: run by the cut capture
    gates. `--session` is the coordinator's koto session name, which the
    gate's template variable already holds; the agent session driving it is
    `CLAUDE_CODE_SESSION_ID`, checked as Key Interfaces says. Sends the pending compaction cuts of the session driving the run (in
    `pick_facts`, `take_report`), the handover cut of the run it continues,
    found through koto's continues link, with that run's unsent compactions
    (in `reconcile_pass`), or its finish (in `rotation_end`,
    `roadmap_close_step`). In `pick_facts` it also runs the stale-run check
    when ten minutes have passed since the last one. Always exits 0 and
    prints nothing a transition reads.
  - `cut-capture.sh reap`: run by `unit-removed.sh record` with niwa's
    `NIWA_SESSION_ID`. When the removed session drove a coordinate run that
    isn't terminal and wasn't taken over, sends its last interval as a
    `crash`, plus any compaction cut it hadn't sent.
  - `cut-capture.sh compute --transcript <file> --events <file> --capture
    <loop|takeover|close|reap|stale> [--after <transcript>] [--lineage <id>]`:
    prints the records for a saved transcript and event log as NDJSON and
    sends nothing. `--capture` names the step the records are computed for,
    which sets `cut.capture` and decides `finish` and `crash` in the cause
    order; `--after` is the successor's transcript on a handover; `--lineage`
    is the chain start's koto session id, which the other modes pass, and
    without it the event log header's own id stands in. Tests and the
    determinism check use it; the other modes call it.
- **`skills/coordinate/scripts/cut-breakdown.jq`**: the pure computation.
  Input: the transcript's entries and the run's event log. Output: one object
  per cut with every field in the table below.
- **`skills/coordinate/scripts/cut-classes.tsv`**: the rule table from
  Decision 2, one row per match rule (class, part, item kind, pattern on the
  tool name, the target or the origin), in the order they're tried. It also
  holds the list of known programs a command label may name and the deny
  patterns for secret-looking file names.
- **`skills/coordinate/koto-templates/coordinate.md`**: an informational
  command gate on `pick_facts` and `take_report` (`cut_capture_loop`),
  `reconcile_pass` (`cut_capture_takeover`), and `rotation_end` and
  `roadmap_close_step` (`cut_capture_close`). Each capture has its own gate
  name because `scripts/validate-template-mermaid.sh` holds one gate name to
  one command within a template. `wait` is left alone.
- **`skills/coordinate/scripts/coordinate-open.sh`**: the takeover's `koto
  init` adds `--carry telemetry/`, every start appends the caller's Claude
  session id to `record/meta.sessions`, and an open or continue with no
  stored lineage resolves it once with `coord-log.sh chain-start --id` and
  writes `record/meta.lineage` (Decision 5).
- **`skills/coordinate/scripts/unit-removed.sh`**: `record` calls
  `cut-capture.sh reap` after its existing checks, under the same
  deadline as every other caller, and still exits 0.
- **`scripts/emit-event.sh`**: the scope `coordinator-cut`, the kind `cut`
  and the field table below added to `ee_kind_ok` and `ee_shape`, and, for
  this scope, a refusal to run a sender file that isn't owned by the user or
  is writable by group or others.
  `check-event-sender-names.sh` keeps passing because the capture calls the
  helper and never the sender.

### Key Interfaces

**Finding the transcripts.** The session driving the run is the gate's
`CLAUDE_CODE_SESSION_ID`, used only when it equals the `driver` the opener
recorded in the run's `record/meta` at its takeover, or the run records none
(a run no takeover has touched); any other value sends nothing. Earlier
sessions of the lineage come from `record/meta.sessions`, the list
`coordinate-open.sh` appends the caller's Claude session id to on every
start (creation, resume and takeover), once per start, and which the fence
carries into the successor's run. koto writes no driver-change event to read
instead: in koto 0.44.1 `transitioned` and `workflow_initialized` carry no
actor, and `session_superseded`'s actor is the successor. On a takeover the
predecessor's session is the last entry of the predecessor run's list that
differs from the caller. A run opened before the list existed has none, so
its takeover sends no handover. Each session's transcript is the one
file named `<session id>.jsonl` under `$HOME/.claude/projects/`; a missing
file means no breakdown for that session's cuts, never a failure.

**From a removed session to its run.** niwa's `NIWA_SESSION_ID` in the reap
step is the agent session id the runtime names its transcript by, the same
id the opener records as a run's driver and in its session list. `reap` lists the local koto store's
coordinate runs (`koto workflows`, then `koto status` on each) and keeps the
one whose recorded driver is that id and that isn't terminal or taken over.
Its role comes from that run's record and its ledger from that run's context.
No match means the removed session drove no coordinator, and nothing is sent.

**The stale-run check.** It uses the same listing, keeps the runs whose
header execution directory is inside the checking coordinator's own
workspace root, and treats a run as stale when its recorded driver's
transcript has had no turn for 100 minutes. It reads that run's ledger and
writes it after a send, as `reap` does.

**The ledger.** Key `telemetry/cuts-sent` in the coordinator run's koto
context, one line per sent cut holding its id and its `cut.at`, rewritten
whole with `koto context add` after a send returns. A takeover's `koto init`
carries the `telemetry/` prefix, so the successor's run starts with the
predecessor's ledger as it stood at the fence, and koto refuses any later
write to the fenced run; the lineage reads and writes one ledger. The newest `cut.at` tells
the next capture where in the transcript to start reading. The stale-run
check keeps its last run time in key `telemetry/stale-check` of the
coordinator that ran it. Key `telemetry/cut-retries` holds one line per cut
that overran its deadline: its id and the number of tries so far. A cut is
tried again on each later pass until it has had three tries, then it's
dropped from the retries and never sent.

**Cause.** Per cut, from the transcript and the event log, in this order:
`finish` when the cut is a closing state's capture; `crash` when the capture
is a reap or a stale-run check; `context-limit` for a `compact_boundary`
whose `compactMetadata.trigger` is exactly `auto`; `compaction` for any other
`compact_boundary` (`manual`, a missing trigger or an unknown value);
`handover` for a takeover, always. The trigger rule rests on a read-only
sample taken on 2026-12-01 across 479 local transcripts, recording field
names and enumerated values only: 209 `compact_boundary` entries, `auto` 206
times and `manual` 3 times, and no entry that was a context-limit notice. It
describes what the runtime wrote then, and Claude Code promises none of it.

**Lineage.** `cut.lineage` is `record/meta.lineage`: the koto session id of
the run `coord-log.sh chain-start --id`'s walk over koto's continues links
ends at, the first run of the lineage. The opener resolves it once when it
opens or continues a run and stores it; the capture only reads it. Without a
stored value the run's own header id stands in. A one-run lineage starts at
itself.

**Labels.** Every label is made by one algorithm, tried in this order, and
the Security Considerations rely on it:

1. A tool result's path is resolved (`~`, `..` and relative parts, against
   the entry's working directory). The repository set is every clone the
   workspace lists, each with its visibility. A clone is public only when it
   is listed under the workspace's exact public heading and doesn't declare
   itself private; a clone whose visibility can't be read, or that sits under
   any other or malformed heading, counts as private.
2. A path inside a private clone is `private-repo/<file name>`.
3. A path inside a public clone is its clone-relative path. A path outside
   every clone is `<kind>/<file name>`, the kind the first that matches of
   `plugin-file` (under the runtime's plugin directory), `temp-file` (under
   the system temporary directory or a job's `tmp`, which sits under
   `$HOME/.claude`), `runtime-file` (elsewhere under `$HOME/.claude`),
   `koto-store` (under `$HOME/.koto`), `brief-file` (a niwa dispatch brief),
   `home-file` (anything else under `$HOME`) and `system-file` (anything
   else). A path that names no file of its own, such as a clone's root,
   `$HOME`, the temporary directory or one of the runtime's base directories,
   is labelled by its kind alone (`public-repo`, `private-repo`, or the kind
   above), and so is a direct child of the runtime's projects directory,
   whose name encodes a host path.
4. In every path label the file name is cut at 64 characters, and a name
   matching a deny pattern in `cut-classes.tsv` (`.env*`, keys, certificates,
   credential and token files) is replaced by `redacted`. Every path part a
   label keeps is also replaced by `redacted` when one of its alphanumeric
   tokens equals the account name (the base name of `$HOME`) or a private
   clone's name.
5. A command is labelled by its program when the program is on the known
   list in `cut-classes.tsv`, and `command/other` otherwise.
6. A tool with no rule (web fetches, searches, agent calls, MCP tools) is its
   tool name. A pull request is `pr/<number>`, a message is the sending
   session's id from the delivery envelope (or `unknown`), and hook output is
   the hook's event name.
7. The result is mapped to the sender's `name` alphabet and cut at 128
   characters, so no home-directory path, file content or command argument
   can reach it.

**The event.** Scope `coordinator-cut`, kind `cut`. Every field is optional on
the wire; a value the capture doesn't have is left out and the reader treats
it as absent. That is how a crash or a finish marks its after figure absent.

| Field | Shape | Meaning |
|---|---|---|
| `cut.id` | id | `<agent session id>:<n>`, the count key |
| `cut.lineage` | id | the koto session id of the lineage's first run |
| `cut.role` | name | `director` or `manager`, from the record's Run `role` row |
| `cut.session` | id | the agent session the cut ends |
| `cut.successor` | id | the successor's agent session, on a handover |
| `cut.cause` | name | `finish`, `crash`, `context-limit` (an automatic compaction), `compaction` or `handover` |
| `cut.form` | name | `compaction`, `handover`, `finish` or `end`, what the cut was whatever its cause |
| `cut.at` | int | Unix seconds of the interval's last turn |
| `cut.started_at` | int | Unix seconds of the interval's first turn |
| `cut.wall_s` | int | seconds from the interval's start to its last turn |
| `cut.ticks` | int | `koto next` calls in the interval |
| `cut.turns` | int | turns in the interval |
| `cut.context_before` | int | context at the interval's last turn |
| `cut.context_after` | int | context at the first turn after the cut; absent for a finish or a crash |
| `cut.readin_total` | int | context at read-in end, on a session's first interval |
| `cut.readin.harness_baseline`, `.skill_file`, `.brief_and_rules`, `.record_copy`, `.compaction_carry` | int | the `read-in` parts at the interval's last turn |
| `cut.readin_end.harness_baseline`, `.skill_file`, `.brief_and_rules`, `.record_copy` | int | the same parts at read-in end |
| `cut.class.read_in`, `.koto_directive`, `.peer_message`, `.record_read`, `.pr_and_doc_read`, `.hook_and_system`, `.own_writing`, `.other` | int | the classes, summing with `.unattributed` to `cut.context_before` |
| `cut.class.unattributed` | signed int | the growth of turns whose growth is zero or negative, so it falls below zero after a cache rebuild and the classes still sum exactly |
| `cut.item1.class` to `cut.item10.class` | name | each largest item's class |
| `cut.item1.label` to `cut.item10.label` | name | its label |
| `cut.item1.tokens` to `cut.item10.tokens` | int | its apportioned tokens |
| `cut.idle_ticks` | int | idle wait ticks in the interval |
| `cut.idle_reread` | int | tokens re-read on idle wait ticks |
| `cut.idle_share_ppm` | int | that sum's share of the interval's total, in parts per million, since the sender takes no floats |
| `cut.breakdown` | bool | false when the transcript was gone and only timing and cause were sent |
| `cut.capture` | name | which step sent it: `loop`, `takeover`, `close`, `reap` or `stale` |

### Data Flow

1. A cut happens: the runtime compacts, a successor takes over, the run
   reaches a closing state, or the session dies.
2. The owning step runs `cut-capture.sh` under a 5-second deadline. The
   pre-check reads the ledger and counts the transcript's cuts; when nothing
   is pending it returns at once.
3. For a pending cut, `compute` reads the transcript and the event log
   through `cut-breakdown.jq` and `cut-classes.tsv` and builds the fields.
4. `emit-event.sh event --scope coordinator-cut --kind cut <fields>` sends it
   under its own 3-second bound, ignoring the result.
5. The cut id is added to `telemetry/cuts-sent`.
6. A reader on any machine queries the backend by `cut.lineage` and a time
   window. Cuts by cause is a count of distinct `cut.id` per `cut.cause`; the
   median time between cuts comes from consecutive `cut.at` values; a class
   across cuts is `cut.class.<class>` in `cut.at` order; read-in by part per
   role is the median of each `cut.readin_end.*` field grouped by `cut.role`.

## Implementation Approach

### Phase 1: The computation, offline

`cut-breakdown.jq`, `cut-classes.tsv` and `cut-capture.sh compute`, with
fixtures built from saved transcripts and event logs: a fresh session, a
takeover, an automatic, a manual and an untagged compaction, a kill with and without its
transcript, idle and event-bearing wait ticks, a file with a marker string
and a home-directory read, and one fixture per label rule: a symbolic-link
escape, a `..` path, a file in a private sibling clone, a `.env` file, a name
over 64 characters, a command with an environment assignment and an MCP
tool. This phase sends nothing and changes no
template, so it can land and be checked against hand-computed figures first.

Deliverables:
- `skills/coordinate/scripts/cut-breakdown.jq`
- `skills/coordinate/scripts/cut-classes.tsv`
- `skills/coordinate/scripts/cut-capture.sh` (`compute` mode)
- `skills/coordinate/scripts/cut-capture_test.sh` and its fixtures

### Phase 2: The sender's scope

The `coordinator-cut` scope, its kind and its fields in
`scripts/emit-event.sh`, with its tests. The allow-list rows the sender needs
are added outside this repository from the table above.

Deliverables:
- `scripts/emit-event.sh`, `scripts/emit-event_test.sh`

### Phase 3: The triggers

The `gate` and `reap` modes with the ledger and the stale-run check; the
cut capture gates in the coordinate template; the takeover's ledger carry
and the session list in `coordinate-open.sh`; the call from
`unit-removed.sh record`. Depends on phases 1 and 2; its live sends also
wait on the allow-list rows Phase 2 names, which land outside this
repository, though its engine tests don't.

Deliverables:
- `skills/coordinate/scripts/cut-capture.sh` (`gate`, `reap` modes)
- `skills/coordinate/koto-templates/coordinate.md` and its compiled outputs
- `skills/coordinate/scripts/coordinate-open.sh`
- `skills/coordinate/scripts/unit-removed.sh`
- engine tests driving each trigger and the 5-second bound

### Phase 4: The reads

The backend queries a maintainer runs for a lineage's day, one cut's
breakdown, read-in by part per role, and the before-and-after comparison,
written down beside the field table so a reader on another machine can run
them. Depends on phase 3 for live data to check them against.

Deliverables:
- a reference page under `skills/coordinate/references/` with the queries

## Security Considerations

**What is read and what leaves.** The capture reads the session's transcript
and the koto run's event log and context on the host, as the user, inside
steps that already run. The transcript holds everything the session saw,
including message text, file contents and command output, and none of that
leaves. A record carries integers (sizes, counts, times), names from closed
lists (class, cause, form, role, capture), session ids, the first run's koto
session id as the lineage key (an opaque UUID koto mints, not a name anyone picks), and up to
ten item labels. Everything goes through `scripts/emit-event.sh`, so the
host's consent, the off switch, the date gate and the sender's discovery
checks apply unchanged, and the sender runs under `env -i`.

**Labels are built from rules, never from text.** The sender's shapes bound a
label's alphabet and length, not its meaning, so the content-free guarantee
rests on the one label algorithm in Key Interfaces:

- A path is resolved before any test, so a symbolic link, `~` or `..` that
  escapes a clone counts as outside it.
- The repository set is the workspace's own list of clones, so a coordinator
  in a public clone that reads a file in a private sibling clone sends
  `private-repo/<file name>`, and a clone whose visibility can't be read is
  treated as private.
- The 64-character cap and the secret-name deny list apply to every path
  label, inside a clone or outside, so a `.env` file in a public clone is
  sent as `<path>/redacted`, not by name.
- A command is labelled by its program only when the program is on the known
  list, and as `command/other` otherwise, so an environment assignment or an
  argument can't reach a label.
- A tool with no rule is labelled by its tool name alone, never by an
  argument, and a message by the sender's session id or `unknown`.
- The helper checks every closed-list field against its list and drops a
  value that isn't on it. A label is stored in the backend as data; any
  reader that renders it treats it as text, never as markup or a query.

**Inputs the capture doesn't trust.** Transcript text can hold anything a
worker, a fetched page or a file put there. Values reach jq only as arguments
and the sender only as separate arguments, never as program text. A cut and
its cause are read from a `compact_boundary` entry's own type and metadata,
so a file that quotes one changes no cause and creates no cut. A session id,
from the environment, the reap step or the record, must match the sender's
`id` shape before it's used in a path, and must be a session the opener
recorded for the run being captured: the gate uses `CLAUDE_CODE_SESSION_ID`
only when it equals the run's recorded driver (the loop and close captures
also accept a run that records none; the takeover capture requires the
recorded driver, since with none nobody is proven the successor), the
takeover capture takes the predecessor's session only from the predecessor
run's `record/meta.sessions`, and `reap` acts only on an id recorded as
the driver of a non-terminal coordinate run in this workspace. A forged id
therefore can't point the capture at another session's transcript. The
transcript is opened once, and the regular-file check (not a symbolic link)
and the session-id check both run on that open file, so a swap between check
and read changes nothing. Earlier sessions
of a lineage come from the opener's `record/meta.sessions`, and the lineage
key from koto's own continues links, never from a `telemetry/` key a capture
or a worker writes. Ledger lines are checked against a strict shape and
ignored when they don't match. The gates print nothing, so a capture can't put
text into the coordinator's context.

**Reach.** The capture could read any transcript under
`$HOME/.claude/projects/`, but it opens only the files it names by validated
id for the run it serves. The stale-run check looks only at non-terminal
coordinate runs whose execution directory is inside the checking
coordinator's own workspace root, and writes only its own key and the
ledger of a run it sends for. The reap
step evaluates nothing from the transcript, and the sender still gets only the
allow-listed environment.

**Time and failure.** Every capture runs under one deadline, enforced by a
watcher that kills the whole process group as the sender helper does. The
capture starts in a process group of its own, so the kill reaches only its
own children and never the gate or the reap step that called it, and a
slow jq or a stuck read leaves nothing running. A failure sends nothing and
never blocks the step. A cut whose breakdown keeps overrunning is retried on later
passes through `telemetry/cut-retries` and given up after three tries, so one large transcript doesn't slow every pass for
the rest of the run.

**Residual risks.** These are the ones the maintainer accepts by taking the
design, each in one line:

- A planted sender: these events carry more than the unit-cost events
  (file-name labels and session ids), so the helper refuses, for this scope,
  a sender file that isn't owned by the user or is writable by group or
  others. A sender planted by the user's own account still receives them.
- A public file's name: a clone-relative path in a public clone is sent as
  it stands, and a sensitive name the deny list misses is disclosed. The
  requirements allow path and file-name labels, and sending is gated on the
  host's consent.
- A tampered ledger: the ledger and retry keys sit in a koto context that
  another session on the host can write. A forged line can suppress or delay
  a record, never expose content or forge one, since every record is
  computed from the transcript and the event log.
- Activity timing: sizes and times show how large things were and when a
  session was active.

## Consequences

### Positive

- Every kind of cut gets a record without the coordinator doing anything:
  the gates run inside ticks it already makes, and the reap and the stale-run
  check run outside it.
- The breakdown is a pure function of two files, so a fixture pins every
  figure and the same transcript always gives the same record.
- The ledger and the cut id keep one record per cut with no new local store
  and no host job.
- A change to one read shows as a change in one class and one or two of the
  largest items, which is what lets a reviewer confirm a change moved only
  what it meant to.

### Negative

- A compaction's record waits for the session's next pass through
  `pick_facts` or `take_report`. A coordinator that compacts and then sits in
  `wait` with no event for longer than 15 minutes sends late. R17 names this
  case and lets its record wait for that pass.
- The stale-run check needs some coordinator on the host to be running its
  loop. A host where the only coordinator died and nothing reaps it has no
  one to send its crash until a coordinator there runs again, which R17 also
  names.
- Per-item tokens are byte-apportioned estimates. Their sum is exact; a
  single item's figure isn't.
- The rule table has to keep up with how coordinators read. A new kind of
  read lands in `other` until a row names it.
- A capture that keeps hitting its deadline on one very large transcript
  never sends that cut.
- The gates add one evaluation to five states, and a line to the event log
  each time they run.
- A run opened before the opener kept its session list sends no handover
  when it's taken over.
- A run carried from an earlier one (a restart through `core_carry`) starts
  with an empty cut ledger, because the carry copies no `telemetry/` key.
  The first capture there writes a plain-words note saying so, and a reader
  can't tell from that run's ledger which earlier cuts were sent.
- The `context-limit` cause is trigger-only. It rests on one field,
  `compactMetadata.trigger`, that the runtime writes but doesn't document,
  sampled on one date. Nothing marks a handover as forced, so a coordinator
  that hands over because its context is full is counted as `handover`.
- `roadmap_close_step` has no other gate, and koto refuses a state none of
  whose gates a transition routes on, unless the template is compiled with
  `--allow-legacy-gates`. That flag would make the capture a pass/block
  gate, so a failed capture would block the close. So its close capture is
  read by transitions on every exit code the gate can end with, each with the
  same target. In the four other states that carry the capture, another gate
  is routed, so the capture there is read by no transition. (This rule is
  inferred from compiling the template with and without those transitions
  under koto 0.44.1.) koto 0.44.1 matches a gate's exit code by exact
  equality and has no catch-all: an unconditional transition is held while
  a gate fails, and a transition on the step alone would match beside the
  code-reading ones and be ambiguous. So the codes are listed. The script
  runs its capture in a subshell and always exits 0. koto (`src/action.rs`)
  records -1 for a gate that timed out, couldn't be waited on or couldn't be
  spawned, and records a process with no exit code, one killed by a signal,
  as 1 (`status.code().unwrap_or(1)`). The gate runs under `/bin/sh -c`,
  which exits 126 or 127 when the script can't start and 128+n when the
  script is killed by signal n (measured with dash: 143 for SIGTERM). So
  each step is read on 0, -1, 1, 126, 127, 137 (SIGKILL, the OOM killer)
  and 143 (SIGTERM): fourteen transitions. Any other signal (129 HUP, 130
  INT, 134 ABRT, 139 SEGV) still leaves the close waiting until koto has a
  catch-all match. Every listed code advances the close exactly as a pass
  does, so the step's own evidence has to carry any failure; the capture
  records none.

### Mitigations

- Late compaction records: the wait hub wakes on every event, and a
  compaction happens while the session is busy, so the next read state is
  normally minutes away. The engine tests measure it, and if it proves too
  slow a gate on one more state the loop passes fixes it without a new
  mechanism.
- No coordinator left on the host: niwa's reap still sends the crash once the
  instance is removed, and the record carries `cut.capture`, so a reader can
  see which path a lineage's crashes came from.
- Estimates: the record says how a figure was made (the method is fixed in
  this design), and the coverage floor is checked on every record by the
  tests, so a drift in class shares shows as a failing fixture.
- Rule-table drift: the share in `other` is a field on every record, so a
  rise in it is visible in the backend before it breaks the floor.
- Deadline misses: the pre-check and the breakdown are timed separately in
  the tests against the largest transcripts kept as fixtures, and the
  breakdown reads only from the ledger's newest `cut.at` on, not the whole
  file.
- The trigger field: a missing or unknown value gives `compaction`, so a
  change in what the runtime writes undercounts forced cuts and never
  invents one.
- Gate cost: the gate's pre-check returns in well under 100 ms when nothing
  is pending, and beyond the gate's own evaluation line the capture writes
  nothing to koto unless it sends.
- A partial ledger line: koto replaces a key's value in place and reads it
  back unchecked, so a write cut short (a full disk, a power loss) can leave
  the cut ledger's last line without its newline. The capture ends that
  line before appending, so a partial last line causes no resend.
