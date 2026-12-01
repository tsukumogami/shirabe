---
schema: design/v1
status: Proposed
problem: |
  The seat dashboard document shows each seat's holder, unit, workflow state
  and last koto write, but not what a seat running work-on, execute, deliver,
  scope or coordinate is doing now, what it has produced, what it is blocked
  on and who that waits for, or what comes next. The operator still asks a
  coordinator, whose progress view renders a pick fact written at one step
  only, so a run stuck at an escalation shows a frozen row with no signal.
  This design decides how those cells are derived from what the skills
  already record in koto, without any agent writing anything new for the
  view, and how a cell that may be stale says so.
decision: |
  The cells are new facts in the dashboard document's next revision, built by
  its one producer and redacted once. Each cell has one owning source: what a
  seat is doing now comes from its own log, and the next step and the need
  from the newest statement. Every value carries a mark: verified when a
  GitHub-reading gate or action stood behind it, recorded when the
  coordinator wrote it, claim otherwise. Staleness is read from the log's
  own order, so a snapshot the record has moved past says when it was taken
  and that it may be stale. A display table compiled into the producer, and
  tested both ways against the shipped templates, maps states and gates to
  shown names and hides internal steps. A per-template alias table turns each
  skill's pull request keys into one produced list. "Blocked on" and the
  count of open questions waiting on a person come from a new koto crate read
  of questions and stay blank, saying why, until that read ships. No
  template or script changes.
rationale: |
  Reading only what koto already holds keeps the constraint that agents
  write nothing new and their koto calls cost what they did, and the log's
  own order is the one clock that tells a frozen snapshot from a current one
  without a GitHub read. A compiled table with a two-way test catches a
  template change on the pull request that makes it, where a convention or a
  template field would drift or add work to the agent. Waiting on koto's own
  question read, rather than counting the coordinator's rows or scanning the
  store, keeps a passed-up question counted once and keeps the producer free
  of koto subprocesses. The cost is two blank cells until a koto release
  carries the read, and a revision of the document every client has to
  accept.
upstream: docs/prds/PRD-shirabe-dashboard-read.md
user_visible_surface: true
---

# DESIGN: Seat progress for the workflow skills

## Status

Proposed

## Context and Problem Statement

`docs/designs/DESIGN-shirabe-dashboard-read.md` fixes one producer in the
shirabe binary that prints the `shirabe-dashboard/v1` document: a seat
entry per seat, a progress table per coordinator, and a session section per
holder. Every value in it is a fact with a time and one of seven sources
(`docs/prds/PRD-shirabe-dashboard-read.md` R15, R34), and each fact carries a
reserved `mark` slot that this design fills (R20). That document tells the
operator who holds a seat and what state its workflow is in. It doesn't say
what the seat is doing in words the operator can act on, what it has
produced so far, what it is waiting for and from whom, or what it will do
next.

For seats running the five workflow skills (work-on, execute, deliver, scope
and coordinate), this design adds those cells. Each is derived from what the
skill and its scripts already give koto: the workflow state and its gates,
the context keys the scripts write, the evidence submitted at transitions,
and the question records koto keeps. No agent writes anything new for the
view, and no koto call an agent makes changes.

Five things are this design's to settle.

**The derivation rule.** Which source owns each cell (doing now, produced,
blocked on, next step, need) when the seat's own session, its dispatcher's
record and the gate captures disagree; which of three marks a value carries
(verified, recorded, claim); and how a value that may be behind says so. The
sources disagree in ordinary use: a worker finishes while its manager's Work
row still says what it should do next, and a holding's phase reads
`executing` long after the worker stopped. Where "Blocked on" takes its
addressee from belongs here too.

**The display mapping.** The six templates a seat runs (work-on, execute,
execute-coordinated, deliver, scope, coordinate) hold 225 states between
them. Many only record a value, route, or re-check GitHub within one tick,
and several are visited on every loop pass. The view must show real state
and gate names only, hide internal steps and repeat visits, and read each
gate as passed, not yet passed, or error, where koto's own `failed` covers
both "not yet" and "no".

**Pull request names.** The skills name their pull requests under different
keys: work-on `pr_url`, single-pr execute `home_pr`, coordinated execute
`pr` plus run records, deliver `pr` and `checked_pr`, scope `pr` and
`executed_pr`, and coordinate in its holdings rows. Some keys are cleared and
rewritten while the run waits on CI. The dashboard's produced list (R23) is
closed at `pr_url`, `home_pr` and `PLAN_DOC`.

**Whether a template records more, and how that stays free.** A template may
change only if the change adds no step and no koto call to the agent; a
script that already runs may record more. Whether any template takes that
room is open.

**Which recording gaps close here.** Ten open issues describe places where
the record can't answer one of these cells: tsukumogami/shirabe#1742,
tsukumogami/shirabe#1743, #1744, #1745, #1746, #1747, #515, #1670, #1753,
and tsukumogami/koto#665.
Each needs a disposition: closed by this design's rule, made moot by records
that already exist, partly overtaken, or left to other work.

**Never silently stale.** A unit's state in the view either matches the
record and GitHub at read time, or shows when it was computed and marks what
may be stale. The case that showed the need: the coordinate skill's progress
view renders `coord/pick.json`, which `pick-facts.sh` writes only at the
`pick_facts` state and which carries no time of its own. A run that raises a
decision writes its record and moves to `escalate_send`, where the question
tool holds the session until a person answers, so `pick_facts` doesn't run
again and the table freezes with nothing to say it is behind. shirabe reads
no GitHub before later work adds that read, so "verified" here means a gate
script recorded a GitHub check in koto.

**The addressee records already exist.** Since koto v0.42.0, built from the
decision escalation ladder (`docs/designs/DESIGN-decision-escalation-ladder.md`,
`docs/plans/PLAN-decision-escalation-ladder.md`), a question or need is one
`escalate` entry in the raiser's session with a typed recipient
(`session:<name>`, `anchor:<name>` or `person:<handle>`), a `need`
(`decision`, `credential` or `reserved-step`), a `label` and the `state` it
was raised from. A pass-up is a `readdress` entry held in the passer's
session, and an answer, settlement or withdrawal is an `answer` entry
(`answered`, `settled`, `withdrawn`) held in whichever session recorded it.
koto computes the addressee history, the entry in effect and whether a
question is open each time it reads, and `koto decisions open --person` and
`--at` print the result. shirabe's skills write these records from shirabe
0.59.0 on, and the installed koto is 0.44.1. What koto doesn't ship is a read
of them that the dashboard's producer is allowed to make.

## Decision Drivers

- **Agents write nothing new.** Every cell comes from records the skills
  already make. A template change is allowed only when it adds no step and no
  koto call to the agent.
- **Never silently stale.** A cell either matches the record and GitHub at
  read time or carries when it was computed and marks what may be stale.
- **One document, one producer.** The cells live in the dashboard document
  from its one producer, redacted once. A change this design needs to that
  document is a change to it, not a second producer.
- **Real names.** Every state and gate shown is a real one in the shipped
  template, through a display mapping that hides internal steps and repeat
  visits.
- **Addressee at every level.** "Blocked on" names who the need waits for:
  a worker's manager, a manager's seat above, a person only when the need is
  addressed to one.
- **Blanks are counted.** Where koto holds no answer the cell is null with a
  reason, so the view can count the blanks.
- **In-process reads only.** The producer reads koto through the
  `koto-session-reader` crate and starts no koto subprocess, so its cost
  follows the seats it shows and not the store (R27, R29).
- **Template changes fail in their own pull request.** A template that adds
  or renames a state or a pull request key must break a test in the same
  pull request, not a client later.

## Considered Options

### Decision 1: How each progress cell is derived, marked and dated

A seat's progress row has five cells: what it is doing now, what it has
produced, what it is blocked on and who that waits for, what comes next, and
a separate need. Three sources can answer them. The seat's own session holds
its current state, gate results, context keys, evidence and terminal result.
The record of the coordinator that dispatched it holds a holdings row (unit,
coarse phase, pull request link, verified head), a Work row (next step with
an `updated` time) and decision entries. Gate captures hold what a gate
script read from GitHub. The sources disagree in ordinary use: a worker
finishes while its manager's Work row still says what it should do; a
holding's phase reads `executing` long after the worker stopped to wait; a
question reaches the manager's record only after the manager processes the
worker's report, while koto's question record holds it in the worker's own
session at once.

Staleness has one known failure. `coord/pick.json` carries no time of its
own and is written only at `pick_facts`. A run that raises a decision goes
through `decision_raise` (writing `record/decisions`) to `escalate_send`,
where the question tool holds the session until the person answers, so the
table freezes. Several other spokes also return to `wait` without passing
`pick_facts`, some after writing the record and some without. The producer
has to tell these apart from the log alone: no GitHub read, no koto
subprocess, no new write.

Two facts about koto make that possible. Every log event carries a monotonic
`seq` and a UTC `timestamp`, and every context write is a `context_added`
event naming its key and writer, which the producer already reads to time
context values. And every coordinator record write goes through
`state-write-core.sh`, which ends by rewriting `record/meta`, so the latest
`context_added` for `record/meta` marks, by sequence, the last time the
record changed.

Key assumptions:

- koto writes a state's default-action keys after the state move into that
  state and before the move out, so the state a key was written in is the
  target of the last state move before its `context_added`. If koto reorders
  this, the "its state ran again" test needs the gate's visit number
  instead.
- Every coordinator record write ends with a `record/meta` write. A writer
  that skipped it would let a snapshot look current after a record change.
- On a local mirror, keys arrive by sync and their order follows the sync,
  so the stale test can miss a case; the document already says
  `store: local mirror`.
- Times are compared across sessions only for "the seat finished after it",
  and only between sessions of this host, which share one clock.
- A coordinator seat's next steps are per unit, in its progress table, so
  its own next-step cell reads "not applicable" rather than a blank.
- Which gates read GitHub, and which value each vouches for, is a closed
  per-template table kept with the display mapping.

#### Chosen: Per-cell owner, newest statement for next and need, staleness from the log's own order

*Where each cell comes from.*

- **Doing now.** Owned by the holder's own session, always. The cell is
  composed from the current shown step (Decision 2), the time since the
  holder arrived in it, its round, and the last gate reading in the current
  visit. A terminal holder reads as finished with its terminal's name and its
  result's `outcome` where the result has one. The dispatcher's holding phase
  is never used here: it is coarse and lags.
- **Produced.** The union of the holder's produced entries (the session
  section's pull requests and documents, whose keys Decision 3 settles) and
  the dispatcher's holding pull request link for this seat. No source drops a
  link another source names, and each link appears once.
- **Blocked on.** The entries come from koto's question records (Decision
  4): the open questions the seat raised or passed up, each read
  `Blocked on <addressee>` with `, passed up to <addressee now>` when the
  question has moved further up. A coordinator's `record/decisions` entry
  held by a question adds nothing here, since it is the coordinator's view of
  the same koto question. A waiting terminal that names a party rather than a
  question (single-pr execute's `ready_awaiting_merge` with `waiting` of the
  form `<url>:human`, coordinated execute's `paused_awaiting_merges` with
  `<url>:predecessor`) adds an entry naming that party. A worker that
  reported a question only in prose and kept working isn't blocked; its
  question shows in its manager's blocked pile instead.
- **Next step.** Two parties can say what comes next, and the newer
  statement wins. The holder's own terminal result offers one (scope and
  deliver `next`, execute and coordinated execute `resume`), timed by the
  `context_added` of that key; a running holder's keys don't count, since
  they name the command to run after the run ends. The dispatcher's Work row
  for the seat's holding (joined on the dispatch topic) offers the other,
  timed by its `updated`. On a tie the record wins. A root seat with no
  terminal next reads "not recorded"; a coordinator seat reads "not
  applicable".
- **Need.** Shown only when present, labelled "last accepted; may already be
  met". Candidates, newest wins: the seat's own open need from koto's
  question records; for a coordinator seat, its own `coord/need.json`; for a
  worker seat, its dispatcher's `coord/need.json` when the need's argument
  names this seat's holding pull request link. Absent reads "not recorded"
  and prints empty.

*How marks are assigned.* `mark` takes one of `verified`, `recorded`,
`claim` on every progress cell: the seat cells above, each produced entry's
facts, the step facts, and every cell of the progress table. Other facts
(seat reader fields, template, last write, times) keep `mark` null, meaning
no mark applies.

- **verified** when a gate whose check rests on a GitHub read (made by the
  gate's command, or by its own state's default action and sealed for the
  gate) passed on the value, in the visit that wrote it or a later one; or
  when the coordinator's sealed board check (`verify_board_verdict`, then
  `verified_confirm_verdict`) stands behind it, which is what a non-empty
  holding verified head means. A failed or errored GitHub gate leaves the
  mark where it was.
- **recorded** when the value comes from the coordinator's record, its
  working snapshot, or a sealed check that read no GitHub. A coordinator's
  own record rows, and a pass-up it recorded, are recorded.
- **claim** when the value is the session's own word: its state, evidence,
  context keys, terminal result, or a question it raised.
- A composed cell takes the weakest mark among its inputs (claim below
  recorded below verified). Doing now is a claim. A worker's "Blocked on the
  manager, passed up to the director" is a claim, since the raise is the
  worker's own; the manager's "Blocked on the director" is recorded. A pull
  request link the dispatcher verified reads verified even though the worker
  first named it, because a produced entry takes the strongest mark among
  the things that name its link (Decision 3).

In the progress table, the holding's unit, kind, phase, next and need are
recorded; head is verified whenever non-null; the pull request link is
verified when the sealed board check named it and recorded otherwise; the
blocked, standing and not-yet-assigned piles are recorded.

*The staleness line.* A fact presented as current carries a stale reason
when the log shows it is behind. The tests use `seq` inside one log and
`timestamp` only across sessions; a tie is never stale. There are three
reasons:

1. **record changed after it.** The fact comes from a working snapshot
   computed from the coordinator's record (`coord/pick.json`, the only one the
   document reads today), and the same log holds a `context_added` for
   `record/meta` with a higher `seq` than the snapshot's.
2. **its state ran again.** The fact comes from a key on a closed list kept
   in `stale.rs`, which this design sets to `coord/need.json` (the need
   `surface_check` writes); pull request keys are never on it. The log holds
   a state move into the state that writes the key with a higher
   `seq` than the key's write and no later write of the key: the state that
   computes it ran again and didn't recompute it (its action failed and the
   run sits at the fallback, or the check refused).
3. **seat finished after it.** The fact is a dispatcher's statement about a
   seat (a Work row next step), and the seat's holder reached a terminal
   state after the statement's recorded time.

A stale fact also carries `stale_as_of`, the time of the input that is
behind. For a direct fact that equals `recorded_at`. For a composed fact,
whose `recorded_at` is its newest input's time (R34), it is the oldest stale
input's time, so a fresh state can't hide an old snapshot inside a composed
line. A composed fact takes the first stale reason among its inputs.

Rationale: each cell answers a different question, so each gets the source
that actually knows the answer. What a seat is doing is in its own log,
written as it moves; nothing else is as fresh or as specific. What comes next
is a statement the worker or its manager makes, and the later one supersedes
the earlier, so newest-wins fits that cell and not doing now. Produced is
additive by nature, so a union with per-entry marks loses nothing a source
knows. The marks follow from where a value came from and what checked it, so
they need no judgment at read time. The staleness line compares a snapshot
against what it was computed from, not against the holder's last state move,
and that is the whole difference between a flag that fires on the escalation
freeze and one that fires on every coordinator at rest. Using `seq` inside a
log makes the test exact without trusting clocks, and every event and key it
reads is one the producer already reads.

#### Alternatives Considered

**Freshest source wins, stale against the holder's last state move.** Every
cell takes the newest value from any source, and a fact is flagged when the
holder moved after it. Rejected because `pick_facts` always moves to `pick`
right after writing `coord/pick.json`, so the flag would be on for every
coordinator at rest and mean nothing; it misses record writes made inside
one state; and newest-wins would let a manager's expectation overwrite what
the worker is actually doing.

**Own session only, the record only for the addressee.** Every cell from the
seat's own log. Rejected because work-on keeps no next step and execute and
deliver keep one only at the end, so the next-step cell would be blank for
nearly every running worker; the verified head lives only in the
dispatcher's holding row, so nothing could read verified from the sealed
board check; and the coordinator's need slot would be lost.

**Coordinator record first.** Cells from the holdings, Work and decisions
rows, the session filling gaps. Rejected because the phase is coarse and
never says waiting or finished, Work rows run hours to days old, questions
reach the record only after the manager reads the report, and root seats
have no record; a finished worker would read `executing`.

**Recompute from current state only, drop snapshots.** Never show a snapshot
or a past capture. Rejected because `coord/pick.json` can't be recomputed
without GitHub, so the not-yet-assigned pile would disappear; the
coordinator's need exists only as a snapshot; and every verified mark rests
on a past capture, so "verified" would vanish.

### Decision 2: The display mapping

The seat view shows what a seat is doing under the real name of the state
it's in and the gates that hold it. The six templates have 225 states between
them (work-on 55, execute 27, execute-coordinated 9, deliver 16, scope 44,
coordinate 74), many of which only record a value, route, re-check GitHub or
chain on within one tick. Some are visited many times in one run: work-on's
fix rounds and CI rechecks, coordinate's `wait`, `record`, `pick_facts`,
`pick` loop on every pass, scope's `fold` after each landed hop. koto writes a
gate's result as `passed`, `failed`, `timed_out`, `error` or `pending`, and an
ordinary command gate's "not yet" and "no" both come out `failed`.

Two facts shape the answer. koto already records more than the outcome on
every `gate_evaluated` event in the crate shirabe pins: the command's exit
code, a `reason` (`rule_failed`, `undecided`, `no_finding`, `timed_out`,
`spawn_failed`, `error`) and a `not_ready` flag set when the check prints
`::koto-not-ready::` or exits with a code the gate lists in
`not_ready_exit_codes`. And the session header names the template
(`template_name`, falling back to `template_source_file`), but the template's
source isn't in the store, and koto's source-state struct refuses unknown
keys, so a per-state label can't be added to a template without a koto
change.

Key assumptions:

- The six templates and the producer ship from the same repository and
  release, so a template change and its table rows land in one pull request.
- `cargo test --workspace` keeps running on every pull request with no path
  filter, as `.github/workflows/build-and-test.yml` does today.
- A session started from an older template may sit in a state the current
  table doesn't know. Showing it raw and marked is acceptable; keeping every
  past template's table isn't worth its cost.
- shirabe's exit convention holds for most gates (0 passed, 1 the check said
  no, 2 the check couldn't read or decide). Gates that break it get a row.

#### Chosen: A mapping table compiled into the producer, checked both ways against the shipped templates

*Where it lives.* One module, `crates/shirabe/src/dashboard/display.rs`,
holding one static table per template, keyed by the header's `template_name`.
Classes and policies are Rust enums, so a misspelled class doesn't compile.
The table holds no display labels: the real state or gate name is what the
view prints.

*A state row* holds the real `state`; its `class`, `shown` or `internal`;
for an internal row, `shown_as`, the real name of the shown state in the same
template that it counts as; `repeat`, `count` (re-entries are rounds, the
default) or `quiet` (re-entry is ordinary flow); and an optional `retired`
flag for a state the template no longer has, kept so sessions started on the
older template still read.

*A gate row* exists only where the default reading is wrong. It holds a
`role`, `check` (the default, shown with a reading) or `route` (the gate only
picks the way out and the view doesn't list it), and `codes`, exit codes
mapped to a reading for codes that break the default. A gate is a route gate
when its result only selects an arm: a context-matches gate on a verdict key
or a capture, or a context-exists gate whose arms take both of its values.
One template-wide rule covers coordinate: every check gate there runs
`coord-verdict.sh`, so codes 10 and up are routed verdicts, 4 reads not yet
passed (`waiting` and `land-blocked` hold by design), and 1, 3 and 64 read
error.

*The rule for internal steps.* A state is shown when the seat can rest there
for a reason the operator acts on or waits for: it ends the run; it waits on
someone outside the session (a person's answer or approval, a child or
worker, or CI and GitHub); or the agent does the unit's own work there
(writes a document, code, tests, a review verdict or a pull request, or makes
the judgment that picks the route). Every other state is internal: a script
or koto finishes it within the tick when it succeeds, or the agent's only
possible submission there is an acknowledgement or an escape (`override`,
`blocked`) with its detail. An internal state's `shown_as` is the step whose
result it records or checks, or, for a start-up or pass-through state, the
step it leads into.

*The step.* The current state is the target of the session's last
`transitioned`, `directed_transition` or `rewound` event. The step is that
state's name when it's shown, else its `shown_as`. When the session is held
in an internal state because one of its gates didn't pass, the step names the
shown step and the gate list carries that internal state's gates.

*Repeat visits.* An arrival is a transition into a state that maps to the
step from a state that maps to a different step, or a self-loop on the same
state; moving between an internal state and the step it maps to isn't an
arrival. A `count` step shows "round n" from its second arrival on; a `quiet`
step never shows a round. Time in step runs from the first arrival of the
current stay. Gate rechecks inside one visit collapse by reading only the
latest `gate_evaluated` per gate since the last arrival into the current
state. So work-on's `implementation`, then reviews, then `implementation`
again reads "implementation, round 2"; execute's `ci_monitor`, which fixes
CI inside one visit, shows one step with no round; coordinate's `record` and
`pick_facts` are internal (shown as `pick`) and `wait` and `pick` are quiet,
so a loop pass shows as `wait` or `pick` with no counter; scope's `fold` is
quiet, so its up to three visits show as one step.

*How a gate reads.* The view lists the gates of the state the session rests
in, except route gates, each from its latest `gate_evaluated` in the current
visit. The first rule that matches decides:

1. outcome `passed`: passed;
2. outcome `pending`, or koto's `not_ready` flag: not yet passed;
3. the gate's row lists this exit code: that reading;
4. outcome `error` or `timed_out`, koto's reason `undecided`,
   `spawn_failed`, `error` or `timed_out`, or exit -1 (koto killed the
   command): error;
5. a request-leg gate whose disposition is `open`: not yet passed; one whose
   disposition is `missing`, or whose output carries an error: error; a
   children-complete gate that didn't pass: not yet passed;
6. any other `failed`: not yet passed.

An error carries koto's reason word or the exit code as its detail. The word
"failed" never appears. Under these rules work-on's `ci_passing` exiting 1
(checks running, or red) reads not yet passed, a scope document gate with
findings reads not yet passed until fixed, and a gate whose script couldn't
reach GitHub (exit 2) reads error.

*How a template change is caught.* A crate test,
`display_map_matches_templates`, parses every `skills/*/koto-templates/*.md`
except `*.mermaid.md` and fails, naming the template and state or gate, when
a template state has no row or a row names a state the template lacks
(unless the row is `retired` and the state is gone); when an internal row's
`shown_as` isn't a shown state of the same template; when a terminal state,
a state with a request-leg, children-complete or polling gate, or one with
`materialize_children`, is internal; when a gate row names a gate the state
doesn't have; and when an arm routes on a gate exit code other than 0, 1, 2
or -1 together with agent evidence (a code the session can rest on) and the
gate is neither `route` nor given a reading for that code. Because CI runs
the crate tests on every pull request, a template pull request that adds a
state or a routed code fails in that pull request until its row is written.

*An unmapped state.* A state the table doesn't know, and any state of a
template the table doesn't hold, is shown under koto's real name and marked
"no display mapping". It is never hidden, because hiding it could hide a real
wait. Its gates are all listed and read by the default rules, and rounds
count per state.

Rationale: the table is the only option where every name shown is checked
against the template that defines it, before merge, without asking koto or
any agent for anything new. Labels in the templates fail on the read path,
not the write path. Deriving the class from the graph disagreed with a hand
reading on about 30 of 225 states and can't say what a gate's exit code
means, so structure serves only as the test's sanity check. The gate reading
needs no new recording, because koto already logs the exit code, a reason and
a not-ready flag on every evaluation. The cost is 225 state rows and a few
dozen gate rows that a template author keeps current, and the test makes that
upkeep impossible to forget.

#### Alternatives Considered

**Labels declared in the templates.** A per-state field, a top-level
frontmatter block, or scope's `# phase:` comments. Each adds no agent step or
call, so the template rule would allow it. Rejected because the producer
can't read any of them from the store: a per-state field needs a koto change
plus a read of koto's compiled-template cache, which sits outside the session
files the read seam opens; the top-level block and the comments vanish at
compile; and the comments exist only in scope, in five coarse values.

**Deriving from the `.mermaid.md` graphs or the template's structure.** A
rule over gate-only exits and waiting gate types. Rejected because a trial
misclassified about 30 of 225 states (it calls execute's CI and merge wait
loop internal and the pass-through escalations shown) and carries no meaning
for exit codes. It survives as the mechanical half of the test.

**Raw state names with a naming heuristic.** Hide names matching patterns
such as `*_record`, `*_check`, `*_facts`, `*_route`. Rejected because it
fails the "no internal step appears" check both ways: coordinate's
`decision_take` and `leg_pick` would show, while execute's `merge_route` and
`worktree_discipline_check` would hide. It also gives no basis for
collapsing repeat visits or reading gate codes.

### Decision 3: Pull request name reconciliation

The five skills record a pull request under different keys, written in
different ways. work-on writes `pr_url` from the agent's evidence on the
`created` edges of `pr_creation`. Single-pr execute writes `home_pr` only
from scripts: `adopt-or-create-pr.sh` at `orchestrator_setup`, then
`record-merge-verdict.sh` as the `merge_readiness` default action, which
removes `home_pr` first and writes it back only when its owned pull request
lookup and verdict succeed. Because `merge_readiness` is re-entered on every
`pending:checks` loop, the key disappears and returns while the run waits on
CI. Coordinated execute writes `pr` only at `coord_verdict` (cleared first),
while `run/setup` holds the coordination pull request as a number beside the
`home_repo` key for the whole run, and `run/node/<node>` and
`run/follow-up/<node>/<n>` hold the node and follow-up pull requests the run
opened. deliver holds `pr` two ways (a copy of a child leg's result, then the
`deliver-probe.sh` re-check that clears and rewrites it) plus `checked_pr`,
which only the probe writes. scope writes `pr` from `record-scope-exit.sh` at
the `cleanup_*` states and `republish_record`, and `executed_pr` from
`record-executed-report.sh` at `executed_report`. coordinate has no pull
request key of its own; its holdings rows carry `pull_request` and
`verified_head`.

Three names often taken for pull request keys aren't. `expected_head` is the
head the execute run pushed, the run's own word. The verified head a
standalone execute run records is the sha inside a `merge_verdict` of the
form `mergeable:<method>:<sha>`, which `merge-verdict.sh` prints only after
checking the expected head against the pull request's live head. And work-on
children under execute submit `pr_status: shared` and record no `pr_url`, so
no pull request flows from a work-on child up to execute.

Key assumptions:

- The read seam gives, for the session's own log, each `context_added` event
  (its key, writer and `seq`, from which the writing state follows), each
  `context_removed` event, and `default_action_executed` with its state and
  exit code. The dashboard design's seam already reads events and each
  context value's writer and time.
- "A gate script checked it against GitHub" covers a GitHub-reading script
  that koto runs as a state's default action, when the state's gates route on
  the verdict that action wrote (deliver's probe, execute's merge verdict,
  scope's exit and executed records, coordinated execute's verdict).
- koto's writer record can't tell a script's `koto context add` from one the
  agent types in the same state, so a verified write means a write made in
  the state whose GitHub-reading action or gate owns the key.

#### Chosen: A per-template alias table in the producer, own record only, marked by write

The producer carries one table, per template name, of the keys that name the
session's own pull requests. Each row records the key's form, whether it is
a home key (the run's main pull request) or a secondary one, which writes
count as verified, and which state's own action clears it before rewriting.
`pr_url` and `home_pr` keep their meaning, so nothing R23 lists today
changes. Every link is put in one canonical form,
`https://github.com/<owner>/<repo>/pull/<n>` (owner and repository compared
without case), whether it came as a URL, as `[#n](URL)` from a holding row,
or as a number beside a repository. The parse is strict: the scheme is
`https`, the host is exactly `github.com` after lowercasing with no port and
no user information, the path is exactly `/<owner>/<repo>/pull/<digits>`, and
query and fragment are dropped, and leading zeros in the number are dropped
so `pull/07` and `pull/7` join. A value that doesn't parse is never joined on
and is unreadable
"key fails its schema" for the cells it feeds, as R14 already says, and an
empty value names no pull request.

*The session section's `pull_requests`.* A session lists exactly the links
its own record names under its template's rows, home and secondary alike.
Several keys naming one link give one entry, sourced from the most recently
written key under R23's rule. Keys outside the table add nothing: leg-payload
copies of `pr_state`, execute's `waiting`, run recovery notes, CI notes and
roadmap side effects stay out. `verified_head` keeps R23's source, the
dispatcher's holding row for the same link, and gains a second one for
single-pr execute: the sha in the session's own `merge_verdict` when it
reads `mergeable:<method>:<sha>`, used only when no holding row gives one.
`merged` stays null with "waits on later work".

*The seat's current pull request.* A new seat fact, `current_pull_request`,
holds one link, filled in this order:

1. the holder's entry whose source is a home key, the most recently written
   one when there are several. For coordinated execute that is `pr` after
   the verdict and the `run/setup` coordination pull request before it; node
   and follow-up pull requests are listed but never current;
2. when the holder's home key is in its clear window and no other home key
   names a link, the fact is unreadable with "record pending";
3. when the holder's record names no pull request, the dispatcher's holding
   row link for this seat;
4. otherwise null with "not recorded".

A coordinator's seat reads "not applicable", since its pull requests are its
progress-table rows.

*The clear window.* A home key is in its clear window when it is absent now,
the log shows an earlier write of it, the last event naming it is a removal
made in the state the table names for that key, and the session still stands
in that state. That is the in-flight read of execute's CI-wait loop, deliver's
probe and scope's executed report. The producer reports "record pending"
(R14's reason, applied to a cell) for `current_pull_request` and the
session's `pull_requests` fact, so the document isn't complete and the next
read shows the link again. Once the session leaves that state with the key
still absent, its record names no pull request and the cell falls through to
the dispatcher's holding row, or reads "not recorded".

*Child to parent.* A parent learns a child's pull request only through its
own record. deliver gets its topic pull request from the leg copy and then
its own probe. A worker learns of its holding's link from its dispatcher's
holding row, which R23 already reads. The producer never opens a child
session to fill a parent's cell, so double listing can't arise inside one
entry. A link that shows both in a coordinator's progress-table row and in
its worker's section is deliberate: R33's row and R23's entry are joined by
that link.

*Marks.* Each write gets the mark the table gives it: verified for a write in
a verified state, claim otherwise (any `transition` write from evidence or a
leg, `pr_url`, `run/setup`, `run/node`, `run/follow-up`, an `override`
path). An entry or cell takes the strongest mark among the things that name
its link: verified when its source write is verified or the dispatcher's
sealed board check named the link, recorded when the dispatcher's holding row
names it, claim otherwise.

*Documents.* Three keys join R23's document list, each a claim since nothing
reads GitHub for a path: scope `plan_path` (kind `plan`, relation
`produced`), deliver `plan_path` (the copy of its scope leg's, kind `plan`,
relation `produced`), and scope `forced_artifact` (kind `brief`, `prd` or
`design` from the path its gate pattern allows, relation `produced`).
`PLAN_DOC` stays `worked_from`, and coordinated execute's `plan_abs` names
the same plan by absolute path and stays out. A full scope run's PRD and
design paths aren't under any key today (they exist only in the
agent-written state record and the `exit_artifacts` evidence string), so
they don't join.

Rationale: the table is the only option that gives every skill a linked pull
request at all three test points from records that already exist: work-on
from `pr_creation`, execute from `orchestrator_setup`, coordinated execute
from `coord_setup`, deliver from `scoped_check`, scope from its cleanup
state. It extends R23 the way R23 asks, by confirming keys, and keeps the
closed-list guarantee. Marks come from koto's own write record, so the
GitHub-checking scripts earn verified and an agent's evidence stays a claim.
The clear window is read from the log rather than patched in the scripts,
which keeps the end states the scripts promise.

#### Alternatives Considered

**Rename the keys in the templates to one name.** Every template writes its
pull request as, say, `pr_url`. Rejected because it touches five templates
and seven scripts, and result names can't change anyway (koto hands a leg
`pr`, and deliver's edges read `payload.pr`). It settles neither the mark
nor the clear window, and old sessions would still need an alias table.

**Read only R23's existing keys.** Rejected because deliver, scope and
coordinated execute would never show a pull request, failing the "finished
with a pull request" point for three of five skills, and execute's CI-wait
loop would read "no pull request" whenever the verdict script is mid-write.

**Read terminal result fields only.** Rejected because a running seat,
waiting on CI or a person, would show nothing; results are resolved strings
with no writer, so they can't be marked; and coordinate's result has no pull
request field.

**Scan every context key for a value that parses as a link.** Rejected
because it picks up `waiting`, leg copies, CI notes and roadmap side effects,
lists links twice, can't be marked, and breaks R23's closed list.

**Close the clear window in the scripts.** Have `record-merge-verdict.sh`
and `deliver-probe.sh` remove the key on their failure paths instead of
first. Rejected because either the end states stay the same and the change
only removes a window the producer already detects, or they change and a
blocked result starts naming a pull request from a failed read, which those
scripts' headers forbid.

**Fill a parent's cell from its open child session.** Rejected because the
read opens only sessions in the tree, and deliver already holds the topic
pull request from `scoped_check` on.

### Decision 4: Blocked on, the addressee and the open-question count

Every record the "Blocked on" cell and the count of open questions waiting
on a person need already exists in koto releases since v0.42.0: a question is
one `escalate` in the raiser's session with a typed recipient, a `need`, a
`label` and the `state` it was raised from; a pass-up is a `readdress` entry
in the passer's session; an answer, a settlement or a withdrawal is an
`answer` entry held in whichever session recorded it, which for a person's
answer can be any session on the host. Nothing records "closed": koto
computes the addressee history, which entries count, the entry in effect and
whether the question is open each time it reads, and the escalation ladder
made that computation koto's alone, so the session, the command line and a
status view can't disagree.

The producer reads koto only in-process through `koto-session-reader`. That
crate can read one context-key file by exact key, but it can't list a
session's questions, can't find a pass-up or an answer (their keys sit in
other sessions under ids nobody else knows), and has none of koto's
resolution or the host-local check that tells a verified person's answer from
a remote one. `koto decisions open --person/--at` records nothing but is a
koto subprocess that scans every local session, which the dashboard's read
rules exclude.

Key assumptions:

- koto accepts a questions read in `koto-session-reader` that applies its own
  resolution in-process. If it won't, the cells stay "waits on later work"
  and the choice between a revised read rule and a port comes back.
- The count covers the questions raised by the sessions the document reads
  (the seat view's tree, the listing's seats), not every session on the host.
  A question can only be passed up a raiser's dispatcher chain, so every
  question waiting on a seat's chain is raised inside that seat's tree.
- shirabe addresses people only as `person:owner`, so any `person:`
  addressee counts.

#### Chosen: A koto crate read of questions; the cells and the count wait on it

*The read.* koto adds a questions read to `koto-session-reader`, called once
per holder session the producer already reads. It returns, for the session
(and the sessions it continues), each question it raised and each question it
passed up (found from the `readdress` entries in its own session), with the
fields given under Key Interfaces, and it finds pass-ups and answers through
a lookup keyed by the question, never a sweep of the store. No koto issue
tracks this read; this design names it as a koto change the cells wait on.

*The cell.* For each open question, every seat that appears in its history
other than as the current addressee is blocked by it. The raiser's seat reads
"Blocked on" the first addressee; a seat that passed it up reads "Blocked on"
the addressee after it; and when the current addressee is further up, the
cell adds "passed up to" the current one. So a worker whose question its
manager holds reads "Blocked on <manager>"; once the manager passes it to the
director it reads "Blocked on <manager>, passed up to <director>" and the
manager reads "Blocked on <director>". A queued escalation not yet passed up
in koto leaves koto's addressee on the manager, and the cells say so. A
`session:` or `anchor:` addressee is shown as the seat whose holder chain
holds that name, else as the name itself; a `person:` addressee reads "a
person". Each open question is one entry in the seat's `blocked_on` list,
oldest first. The entry's mark follows who wrote what it rests on: a claim
for the raiser's entry, recorded for a passer's.

*The count.* The number of distinct question identities, among those the
document's sessions raised, that are open with a `person:` current addressee.
A pass-up never copies the question, so a question passed up to a person
counts once, and a question its manager answered is closed and never counts.

*The coordinator's rows.* A `record/decisions` entry whose source is
`question <identity>` is the coordinator's view of that koto question. It
adds nothing to the count or to "Blocked on", and two coordinators' entries
for the same identity collapse to it. Its progress-table row stays where R33
puts it, and its next cell takes koto's current addressee once the read
exists, the recorded `target` until then. An entry held by no question (an
older or report-line entry) appears only in the progress table, as recorded,
and isn't counted. `coord/need.json` isn't counted either: it is one
overwritten slot with no end, shown only as the need cell.

*Needs.* A credential need is raised through `shirabe question raise` as an
`escalate` with `need: credential`, and shirabe sends every need to
`person:owner`, so it is open for a person and counted. The ladder has no
teardown kind; a teardown is `reserved-step teardown`. The read takes the
addressee the record holds and never infers it from the kind, so a teardown
need recorded to the director reads "Blocked on <director>" and stays out of
the count.

Rationale: the ladder fixed that only koto says what is open, and the
dashboard fixed that the producer reads koto only in-process and at a cost
that follows the tree. A crate read in koto is the one option that honours
both: the rule stays koto's, the read writes nothing, and with a lookup keyed
by question the cost follows the questions shown rather than the store. It
also handles the case that forces the design, a person answering from an
unrelated session, which any reader limited to the seat tree gets wrong. The
price is that the cells are blank until a koto release, and R21 already has
the honest blank for that. Deduplicating on the koto identity makes "counts
once" a property of the data rather than a rule shirabe enforces.

#### Alternatives Considered

**Revise the read rule to allow `koto decisions open --at/--person`.** Runs
koto's rule as a subprocess on 0.44.1 today. Rejected because every call
scans every local session, so the view's cost grows with the store and
multiplies per seat, and a subprocess hides its reads from `change_token`;
the dashboard design already rejected koto verbs on the same grounds.

**Reimplement koto's openness in shirabe over crate file reads.** Port the
addressee, counted and in-effect rules. Rejected because it duplicates the
rule the ladder made koto's alone, needs directory listings the read rules
don't name, needs a whole-store sweep to find an answer recorded in any
session, and can't check the host-local note that makes a person's answer
verified.

**Only the coordinator's `record/decisions` rows.** Blocked on from
`target`, the count from escalated rows targeting a person. Rejected because
a worker's own wait and a session with no coordinator are invisible, `target`
comes from a session variable that goes stale (tsukumogami/shirabe#1742),
rows lag koto after an answer, and it reports what a coordinator wrote rather
than who holds the question now.

**The crate read, with the coordinator's rows filling the cells before it.**
Shows something sooner. Rejected because it puts two definitions of open in
one document and an undercounted figure where R21's blank belongs.

### Decision 5: Templates recording more, and which recording gaps close here

The design's rule allows a template change only when it adds no agent step
and no koto call; a script that already runs may record more, which read
strictly means more fields in a write it already makes. Ten open issues
describe places where the record can't answer a cell. Most were filed before
the ladder shipped. Since koto v0.42.0 and shirabe 0.59.0, a worker raises a
question or need on the record (`shirabe question raise`), addressed by
default to the session that dispatched it and a need always to a person; a
coordinator passes a question up as a koto `readdress`; and an answer is a
koto `answer` entry. Every escalation in a coordinator's record is now held by
a question identity before it can be passed up. So several gaps are no longer
recording gaps for the view, only reading problems, and reading is Decision
4's.

Key assumptions:

- The read seam returns each context value with the `created_at` of the
  `context_added` event that set it, as the dashboard design specifies. If it
  didn't, `coord/pick.json` would need a computed-at stamp inside the write
  `pick-facts.sh` already makes.
- Decision 4's read lands. If it never does, the ladder's records exist but
  the cells built on them stay "waits on later work"; no template change
  would fix that, since the gap is in reading, not recording.
- Workers follow their brief and raise questions and needs on the record. A
  worker that only writes a question into a message leaves nothing in koto,
  and its row shows no block.

#### Chosen: Read-only over the ladder and the record

No template, script or skill text changes for the view, and no skill records
anything new at any transition. Each cell takes its value from a record that
already exists. The snapshot time of `coord/pick.json`, `coord/need.json`
and every other check-written key is the key's own `context_added` time, so
`pick-facts.sh` needs no stamp. A worker's wait, its addressee, when it was
raised and when it ended come from the worker's own ladder records, and its
stop from the terminal it reached. A next step's author is the seat's
coordinator: `state-stored-set.sh` is the only writer of Work rows
(`roadmap-status.sh` adds only `verdict-owed` and `rework` rows), both run in
the coordinator's own session, and each row carries `updated`. The
coordinated execute loop's next action stays unrecorded during the loop:
`coordinated-next.sh` writes nothing to koto, and keeping its line would be a
new koto write on every turn. Until that run stops, its next cell is "not
recorded"; at a terminal the stored `resume` command fills it. The gaps'
dispositions are in Solution Architecture.

Rationale: the rule leaves room only for extra fields in writes scripts
already make, and every candidate for that room is redundant or impossible.
A computed-at stamp copies a time the read seam already returns. A
structured need addressee copies a closed four-shape cell from its one
writer. A stored pass-up addressee copies koto's `readdress`. The fields that
would actually help (a need's worker and end) aren't in `need-check.sh`'s
input, and keeping the coordinated loop's line is a new write. Meanwhile the
ladder already records the worker-side wait that several issues asked for,
with the true addressee. What remains are routing changes, which change what
agents do and are already claimed by the coordinator-authority and
blocked-kinds work (`docs/designs/DESIGN-coordinate-blocked-kinds.md`).

#### Alternatives Considered

**Minimal free recording.** Stamps and fields inside writes `pick-facts.sh`,
`need-check.sh` and `state-decision.sh` already make, plus keeping
`coordinated-next.sh`'s line. Rejected because each field duplicates a fact
already recorded and would give a second source that can disagree, the
coordinated loop's line isn't free (that script makes no koto write today),
and the fields that would close a gap can't ride an existing write.

**Close the write-side gaps here.** Commit the later plan to fixes for every
listed issue. Rejected because a need's end and a worker's wait record are
new agent writes; tsukumogami/shirabe#515 and #1746 change what agents
submit and whom they address; and #1742, #1744 and #1746 change routing,
where #1744's fallback and #1746's teardown routing contradict the
coordinator-authority work. A read design would end up owning coordination
behaviour.

**Read-side substitution.** Keep templates unchanged but rewrite addressees in
the view: the reports-to row in place of the stored target, a bound lane's
teardown and reserved steps sent to its parent, a skipped bound check read
as bound. Rejected because since the ladder an escalation goes where koto
records it, so the substitute names a seat the question never reached; the
reports-to row is free text, not a seat name; and the view would disagree
with what the coordinator actually did.

## Decision Outcome

The five choices fit together around one rule: every cell is read from what
the skills already record, through the reads the dashboard producer already
makes, plus one koto read that doesn't exist yet. Decision 2 turns a
session's last state move and its gate events into a shown step with real
names. Decision 3 turns its context keys into pull request and document
entries with a mark per write. Decision 4 turns koto's question records into
"Blocked on" entries and one count. Decision 1 composes those, together with
the dispatcher's record, into the seat's cells, marks each one, and flags the
ones the log shows are behind. Decision 5 keeps the whole thing read-only, so
no template, script or skill text changes and agents' koto calls stay as they
are.

Each of the five items this design set out to settle is settled.

**The derivation rule.** Each cell has an owner. Doing now belongs to the
holder's own log; produced is the union of the holder's keys and the
dispatcher's holding link; Blocked on comes from koto's question records;
next step and need are the newer of the holder's terminal statement and the
dispatcher's record. Every progress value carries one of three marks:
verified when a GitHub-reading gate or action in koto stands behind it,
recorded when the coordinator wrote it, claim when it is the session's own
word, with a composed value taking the weakest of its inputs. A value the
log shows is behind carries one of three stale reasons and the time it is
behind from.

**The display mapping.** A table per template, compiled into the producer in
`dashboard/display.rs` and tested both ways against the shipped templates,
classes every state as shown or internal, collapses repeat visits into
rounds, and reads every gate as passed, not yet passed or error from what
koto already logs. A state is shown when the seat can rest there for a
reason the operator acts on; everything else is internal and counts as the
shown step it belongs to.

**Pull request names.** A per-template alias table names the keys that hold
each session's own pull requests, puts every link in one canonical form,
marks each by the state its write was made in, reads a cleared-and-rewritten
key as "record pending" rather than "no pull request", and picks one current
pull request per seat. The keys join R23's closed list as an additive
revision.

**Whether a template records more.** None does. Every candidate field either
copies a time or a value koto already holds or needs a new write, and a copy
would be a second source that can disagree with the first. The rule's room
for free recording stays unused; a later change that needs it must still add
no step or call.

**Which recording gaps close here.** tsukumogami/shirabe#1753 closes by this
design's rule; #1745 is moot through the ladder's records; #1742 and #1747
are overtaken in part; #1743 is moot for needs raised on the record; and
#1744, #1746, #515, #1670 and tsukumogami/koto#665 are left to other work. The
table in Solution Architecture gives each one's disposition and what its
cell shows meanwhile.

Two smaller questions the decisions left open are settled here as well. The
blank count and the count of unmapped steps are computed by a client from the
document, as R21 intends: a seat counts as blank for the next step when
`next_step` is null with "not recorded" or "waits on later work" ("not
applicable" on a coordinator seat is excluded), and for the need when a seat
whose doing-now or Blocked-on cell shows a wait has a null `need`; unmapped
steps are the `step_mapping` values other than `mapped`. The reference page
states both rules, and no count field is added for them. And before the
questions read exists, `blocked_on` is null with "waits on later work" for
every seat, including a seat whose only wait is a merge wait that names no
question, because a list that can't include its question entries would read
as complete when it isn't. The merge wait still shows in the doing-now cell
as the terminal it reached.

Cross-validation of the five decisions settled three seams between them, and
the architecture below follows these settlements:

- **One new source.** Decision 1 needs no new source for the cells it
  composes, while Decision 4's facts come from a read none of the seven
  sources describes. R15's closed source list gains one value, `koto's
  question read`, for facts built from koto's question records (the
  Blocked-on entries, a need taken from them, the count, and the blocked
  pile's addressee once the read exists). Every other new fact uses the
  existing seven.
- **`state` keeps the real state.** In the dashboard document `koto_state`
  means koto's own state name only for facts that predate the record (R13),
  and the state is shown under its real name (R7). So the existing `state`
  fact keeps the real state name, unchanged, and the display mapping adds a
  separate `step` fact holding the shown step, with `step_round`,
  `step_since`, `step_mapping` and `gates` beside it. `koto_state` keeps its
  meaning.
- **"Record pending" on a cell.** R14 defines "record pending" for a whole
  session's record. Decision 3 uses it for one pull request cell while a key
  is cleared and being rewritten, so R14 changes to let the reason apply to
  a cell as well as a row, in the same revision.

## Solution Architecture

### Overview

The cells are more work inside the dashboard producer's existing pipeline,
not a new pipeline. For each seat the producer already reads the holder's
header, events and context keys, and, for a worker, its dispatcher's record.
This design adds four steps between those reads and the redaction: map the
holder's state and gates through the display table; build the produced
entries through the alias table; read the holder's questions; and compose,
mark and date the seat's cells. The document gains the new facts as one
additive revision of `shirabe-dashboard/v1`. Nothing in the pipeline writes,
starts a koto process or reaches the network, and no agent, skill or
template is asked for anything new.

### Components

These extend the module tree in `docs/designs/DESIGN-shirabe-dashboard-read.md`
(Solution Architecture, Components).

| Path in `crates/shirabe/src/` | Role |
|---|---|
| `koto_store.rs` | The read seam gains `questions(session)`, the crate questions read, returning `ReadError::Missing` naming it until the crate pin carries it. `CtxValue` gains the `seq` of the `context_added` event that set it. |
| `dashboard/display.rs` | The display table per template (state rows, gate rows, the coordinate verdict-code rule), the step derivation (current state, step, arrival, round, since) and the gate reading rule. Holds the `display_map_matches_templates` test. |
| `dashboard/produced.rs` | The alias table per template, link canonicalisation, the clear window, `current_pull_request`, the document keys, and the per-write marks for produced entries. Replaces the fixed three-key read in `assemble.rs`. |
| `dashboard/marks.rs` | The mark rule and the closed per-template table of GitHub-reading gates and default actions and the values each vouches for. |
| `dashboard/stale.rs` | The three stale reasons, `stale_as_of`, and the closed table of record-derived snapshots (`coord/pick.json` today). |
| `dashboard/questions.rs` | Blocked-on entries from the questions read, the addressee-to-seat mapping, the seat's own open need, and the count of open questions waiting on a person. |
| `dashboard/progress.rs` | Composes `doing_now`, `blocked_on`, `next_step` and `need` per seat and the marks of the progress table's cells. |
| `dashboard/schema.rs` | The raised `SCHEMA_REVISION` and the new closed lists: marks, stale reasons, the eighth source, step mappings, gate readings, document kinds. |
| `dashboard/model.rs` | The new seat facts, the fact object's two new keys, gate and blocked-on entries, and the count. |
| `dashboard/assemble.rs` | Calls the modules above in the order Data Flow gives. |
| `dashboard/render_human.rs` | Prints the step line, the Blocked-on line, the need label, marks under `--sources`, and the stale suffix. |

Outside the crate: the reference page the dashboard design plans,
`docs/guides/dashboard-document.md`, gains every new field, list value and
rule below, so the page tests keep code and page in step; and the fixtures
under `crates/shirabe/tests/fixtures/dashboard/` gain one session per skill
at each test point, the escalation freeze, and the director teardown record.

### Key Interfaces

#### The document revision

Every change below is a change to the dashboard document from its one
producer, all in one additive revision under R18: `schema_revision` rises by
one, no field is removed, renamed or retyped, and no existing field's meaning
changes except where a requirement is named as changed.

**The fact object (R34, changed).** Every fact gains two keys after `mark`,
making ten:

- `stale`: null, or one of the closed list `record changed after it`,
  `its state ran again`, `seat finished after it`;
- `stale_as_of`: a UTC time, null exactly when `stale` is null.

`mark` (R20) is filled: null, or one of the closed list `verified`,
`recorded`, `claim`. Null means no mark applies (seat reader fields, the
template, last write, times). R33's sentence that each table cell's mark
stays null is superseded: progress-table cells carry marks as Decision 1
gives them.

**Sources (R15 and R34, changed).** The closed list gains an eighth value,
`koto's question read`.

**Absent and unreadable reasons (R21, R14, changed).** No new absent reason.
R14's `record pending` may mark a single cell (a pull request cell in its
home key's clear window) as well as a row.

**Seat entry (R7, R20, changed).** Every seat entry gains these facts:

| Fact | Value | Source | Mark |
|---|---|---|---|
| `step` | the shown step's real name, or koto's state name when unmapped | composed by shirabe | claim |
| `step_round` | the arrival count in the current stay, 1 on the first; null "not applicable" for a quiet step | composed by shirabe | claim |
| `step_since` | UTC time of the first arrival of the current stay | the session's own log | claim |
| `step_mapping` | `mapped`, `unmapped state` or `unmapped template` | composed by shirabe | null |
| `gates` | a list of gate entries (below) | the session's own log | per entry |
| `doing_now` | `{step, round, since, gate, terminal, outcome}` (below) | composed by shirabe | claim |
| `blocked_on` | a list of blocked entries (below), oldest first; null "waits on later work" until the questions read exists | koto's question read | weakest entry |
| `next_step` | the next step's text | the coordinator's record, or a session context key with its koto writer | recorded or claim |
| `need` | `{kind, argument, addressee}` | koto's question read, or a sealed check in the coordinator's log | claim or recorded |
| `current_pull_request` | one canonical link | a session context key with its koto writer, or the coordinator's record | by Decision 3 |

`state` (R7) is unchanged: the real state name. `koto_state` keeps R13's
meaning. `step`'s `recorded_at` is the arrival event's time.

A gate entry holds the plain fields `state` and `gate`, the fact `reading`
(`passed`, `not yet passed` or `error`, timed by its `gate_evaluated` event),
and the plain field `detail` (koto's reason word or the exit code for an
error, null otherwise). Route gates aren't listed.

`doing_now`'s value is an object: `step` (as the `step` fact), `round` (an
integer or null), `since` (a UTC time), `gate` (the last gate entry read in
the current visit, or null), `terminal` (true when the holder is terminal),
and `outcome` (the terminal result's `outcome` value, or null). The value
holds no age; the print computes "for <age>" from `since` and `read_at`, so
two documents of an unchanged record stay byte-identical once `read_at` is
removed (R10).

A blocked entry holds the plain fields `kind` (`question` or `merge`) and,
for a question, `identity` (`<raiser session id>/<decision id>`), `need`
(`decision`, `credential` or `reserved-step`) and `label`; and the facts
`waits_on` (the addressee after this seat in the question's history, or the
party a merge wait names), `passed_up_to` (the current addressee when it is
further up than `waits_on`, else null "not applicable") and `raised_at`. An
addressee value is `{kind, name}` with `kind` one of `seat`, `session` or
`person`; a person's `name` is null and prints as "a person". Seat and
session names are `Named` values, so `--public` redaction finds them like any
other name.

A need's `kind` is `credential`, `reserved-step` or `access`, its `argument`
is the recorded argument, and its `addressee` is an addressee value, taken
from koto's recipient for a need on the record, or from the closed wording
`need-check.sh` writes ("reserved for a person", "for dispatcher <instance>",
"for the dispatcher"; a credential or access need is a person's).

**Seat-list and seat-view bodies (R19, R20, changed).** Each gains one fact,
`open_questions_to_person`: the count of distinct open question identities
raised by the document's sessions whose current addressee is a `person:`
recipient. Source koto's question read; null with "waits on later work"
until that read exists; never a partial count.

**Produced (R23, changed).** The produced keys become a per-template list:

| Template | Key and form | Role | Verified when written | Cleared by its own action at |
|---|---|---|---|---|
| work-on | `pr_url` (URL) | home | never | none |
| execute | `home_pr` (URL) | home | at `merge_readiness`; at `orchestrator_setup` when `setup_owned_pr` passed after the write in the same visit | `merge_readiness` |
| execute-coordinated | `pr` (URL) | home | at `coord_verdict` | `coord_verdict` |
| execute-coordinated | `run/setup` field `coordination_pr` with the `home_repo` key | home | never | none |
| execute-coordinated | `run/node/<node>` fields `repo`, `pr` | secondary | never | none |
| execute-coordinated | `run/follow-up/<node>/<n>` fields `repo`, `pr`, skipped when `removed` is true | secondary | never | none |
| deliver | `checked_pr` (URL) | home | at `scoped_check`, `executed_check`, `merged_check` | those three states |
| deliver | `pr` (URL) | home | at those three states; a leg copy is a claim | those three states |
| scope | `pr` (URL; empty names none) | home | at `cleanup_full_run`, `cleanup_re_evaluation`, `cleanup_abandonment`, `republish_record` | none |
| scope | `executed_pr` (URL) | home | at `executed_report` | `executed_report` |
| any | `PLAN_DOC` variable | worked from | never | none |
| scope | `plan_path` | produced, kind `plan` | never | none |
| deliver | `plan_path` | produced, kind `plan` | never | none |
| scope | `forced_artifact` | produced, kind `brief`, `prd` or `design` | never | none |

"Verified when written" says whether the write itself counts as verified.
A link written as a claim still becomes verified when a GitHub-reading gate
in the marks table (work-on's `ci_passing`, for one) passes on it in a later
visit, or when a sealed board check names it.

The document `kind` list grows from `plan` to `plan`, `brief`, `prd`,
`design`, and `relation` `produced` is now used. `verified_head` gains the
single-pr execute `merge_verdict` source. coordinate contributes no key.

**Progress table (R10, R33, changed).** Every cell carries its mark. A
blocked-pile row held by a question takes its next cell's addressee from
koto's current addressee once the questions read exists (source koto's
question read), and the recorded `target` until then. A not-yet-assigned row
from `coord/pick.json` carries `stale` and `stale_as_of` when the record
changed after the snapshot.

**Named reads (R27, R29, changed).** R27 names the questions read among the
allowed reads, and R29's timing covers it.

The human print shows a stale fact's value followed by "as of <age>, may be
stale: <reason>", the age computed from `stale_as_of` and `read_at`; a need
followed by "last accepted; may already be met"; a step as its name, "round
n" from 2, and "for <age>"; each listed gate as its name and reading, never
the word "failed"; and a blocked entry as "Blocked on <addressee>" with ",
passed up to <addressee>" when present. Marks print only under `--sources`.

#### The read seam additions

```rust
trait StoreReader {
    // ... the dashboard design's methods, unchanged ...
    fn questions(&self, session: &str) -> Result<Questions, ReadError>; // crate questions read
}

struct CtxValue { bytes: Vec<u8>, created_at: Time, writer: Option<String>, seq: u64 }
```

`Questions` is what the crate read must return for one session and the
sessions it continues:

- every question the session raised, and every question it passed up (found
  from the `readdress` entries in its own session);
- per question: the identity (`<raiser session id>/<decision id>`), the
  raiser's name and id, `need`, `label`, the raised `state` and time;
- the recipient as raised, typed, with an untyped legacy recipient flagged;
- the addressee history in order, one element per counted pass-up, each with
  the session that recorded it and its time; and the current addressee;
- `open`, and when closed the entry in effect: outcome (`answered`,
  `settled` or `withdrawn`), decider kind (session or person), the deciding
  session, its time, and its reading (`verified` here or remote);
- every aimed entry it couldn't read, reported rather than taken as closed;
- the files it read, so the ledger and `change_token` cover them.

It finds pass-ups and answers through a lookup keyed by the question, never a
sweep of the store, and returns missing on a store where that lookup can't be
bounded. The producer passes no recipient or rule of its own; open, counted
and in effect are koto's answers.

#### Per-skill cells at the three test points

Each table gives, for one skill's session at three test points, the
koto state (and the shown step when they differ), the gates the view lists,
and where each cell comes from. Doing now is always the shown step with its
round, its time and the last gate reading in the visit, or the finished
terminal; the column says what it reads. Blocked on is given as it reads once
the questions read exists; until then it is null with "waits on later work"
at every point. Route gates aren't listed. Where a cell has no source at a
point, the cell says the absent reason. A worker's next step from its
dispatcher's Work row and its need from its dispatcher's `coord/need.json`
apply to every worker row and are named once per table.

**work-on** (`skills/work-on/koto-templates/work-on.md`). A worker's next
step is its dispatcher's Work row (recorded); work-on keeps no next key, so a
root seat reads "not recorded". Its need is its own open need from the
questions read, or its dispatcher's `coord/need.json` when the argument names
its pull request link.

| Point | koto state | Gates listed | Doing now | Produced | Blocked on |
|---|---|---|---|---|---|
| Just started | `entry` | none (`continues_waiting` is a route gate) | `entry`, since `workflow_initialized` | `PLAN_DOC` as worked from on a plan-backed run; current pull request from the dispatcher's holding row, else "not recorded" | empty list |
| Waiting on a person | `done_waiting`, reached through `decide_first` and `waiting_record` (`question_recorded`); or held at `deferral_approval` | `answer_cited` not yet passed, at `deferral_approval` | finished `done_waiting`; or `deferral_approval` with `answer_cited` | as above | the question its result names from `decide_question`: "Blocked on" the dispatching seat, or "a person" for a run with no `dispatched-by` link |
| Waiting on CI | `ci_monitor`; or `hosted_record` | `ci_passing` (exit 1 reads not yet passed), `merge_state_clean`, `probe_value_absent`; `hosted_read` pending reads not yet passed | `ci_monitor`, round n after a `failing_fixed` self-loop | `pr_url`, written on `pr_creation`'s `created` edges from evidence: a claim, verified once the dispatcher's sealed board check names the link | empty list |
| Finished with a pull request | `done`, after `ci_pass_counting` | none at a terminal | finished `done` | `pr_url`, the result's `pr`; verified head from the dispatcher's holding row | empty list |

**execute, single-pr** (`skills/execute/koto-templates/execute.md`). Next
step: the terminal result's `resume` against the dispatcher's Work row,
newer wins. Need as for work-on.

| Point | koto state | Gates listed | Doing now | Produced | Blocked on |
|---|---|---|---|---|---|
| Just started | `write_set_record` (shown as `orchestrator_setup`), then `orchestrator_setup` | `setup_owned_pr` | `orchestrator_setup` | `home_pr` from `adopt-or-create-pr.sh`, verified once `setup_owned_pr` passed after the write; `PLAN_DOC` as worked from | empty list |
| Waiting on CI | `ci_monitor`, then `merge_route` with `merge_verdict` `pending:checks`, looping through `merge_readiness` (shown as `merge_route`) | `owned_ci_passing`, `owned_merge_state_clean`, `monitor_owned_pr`, `owned_pr_merged`, `ci_fix_tests_judged` at `ci_monitor`; none at `merge_route`, whose `verdict_*` gates are route gates | `ci_monitor`; then `merge_route` with no round, since the step is quiet | `home_pr`; "record pending" while `merge_readiness` has removed it and not yet rewritten it | empty list |
| Waiting on a person | `done_waiting` (through `decide_first`, `park_own`, `spawn_and_await`, `waiting_record`) | none at a terminal | finished `done_waiting` | `home_pr` | one entry per question in `waiting_questions` |
| Finished with a pull request | `ready_awaiting_merge` or `merged` | none at a terminal | finished, with the result's `outcome` | `home_pr`, verified when written at `merge_readiness`; verified head from `merge_verdict` `mergeable:<method>:<sha>` when no holding row gives one | at `ready_awaiting_merge`, a merge entry from `waiting` (`<url>:human`): "Blocked on a person" to merge that link; at `merged`, empty |

**execute, coordinated** (`skills/execute/koto-templates/execute-coordinated.md`).
Next step: "not recorded" while the run loops, since `coordinated-next.sh`
writes nothing to koto; at a terminal, the result's `resume` against the
dispatcher's Work row. Need as for work-on.

| Point | koto state | Gates listed | Doing now | Produced | Blocked on |
|---|---|---|---|---|---|
| Just started | `coord_setup` | `repos_recorded`, `home_repo_recorded`, `coord_branch_recorded` | `coord_setup` | the coordination pull request from `run/setup` and `home_repo` (claim) | empty list |
| Waiting on nodes or CI | `coord_loop` | none (the state has no gates) | `coord_loop`, quiet | the coordination pull request; each `run/node/<node>` and live `run/follow-up/<node>/<n>` pull request, listed and never current | empty list |
| Waiting on a person | `paused_awaiting_merges` | none at a terminal | finished, outcome `paused-awaiting-merges` | as above, with `pr` from `coord_verdict` once written | one merge entry per `<url>:predecessor` in `waiting` |
| Finished with a pull request | `ready_awaiting_merge` or `merged`, after `coord_verdict` | none at a terminal | finished, with the result's `outcome` | `pr`, verified when written at `coord_verdict`; node pull requests as secondary entries | at `ready_awaiting_merge`, a merge entry for each `<url>:human`; at `merged`, empty |

**deliver** (`skills/deliver/koto-templates/deliver.md`). deliver records no
`dispatched-by` link; its children answer request legs, and the producer
doesn't open them. Next step: the terminal result's `next` (for example
`/deliver <topic>` at `done_stopped`) against a Work row when a coordinator
dispatched it. Need as for work-on.

| Point | koto state | Gates listed | Doing now | Produced | Blocked on |
|---|---|---|---|---|---|
| Just started | `open_request` (shown as `scope_run`), then `scope_run` | `scope_leg`, `scope_intent`, disposition `open` reads not yet passed | `scope_run`, waiting on its scope leg | none yet; current pull request "not recorded" | empty list |
| Waiting on a child or on CI | `execute_run` (CI runs inside the execute child) | `exec_leg`, `open` reads not yet passed | `execute_run` | `checked_pr` and `pr` written by `deliver-probe.sh` at `scoped_check`, verified; `plan_path` as produced, a claim | empty list |
| Waiting on a person | `confirm` on an interactive run; or `done_stopped` with `outcome: waiting` | `mode_auto` not yet passed at `confirm` | `confirm`; or finished `done_stopped`, outcome `waiting` | as above | at `done_stopped`, one entry per question its `question` key names; at `confirm`, empty (the run is interactive and holds for evidence) |
| Finished with a pull request | `done` with outcome `merged` or `ready-awaiting-merge`, after `merged_check` or `executed_check` | none at a terminal | finished, with the result's `outcome` | `checked_pr` and `pr`, verified when written at `merged_check` or `executed_check` (`merged_confirmed`, `merged_pr`, `executed_merged`, `executed_open`, `executed_pr`); a leg copy on the `ready-awaiting-merge` arm stays a claim | empty list |

**scope** (`skills/scope/koto-templates/scope.md`). Next step: the
terminal result's `next` against a Work row. Need as for work-on. scope never
waits on CI, so that point doesn't apply to it.

| Point | koto state | Gates listed | Doing now | Produced | Blocked on |
|---|---|---|---|---|---|
| Just started | `intake`, `branch_check`, `resume_route`, `setup` (all shown as `discovery`), then `discovery` | `intake_ok`, `on_named_non_default_branch`, `resume_hop_set` while held in those states; none at `discovery` | `discovery` | none; current pull request "not recorded" | empty list |
| Waiting on a person | `chain_proposal` on an interactive run; or `done_waiting`, through `decide_first` and `waiting_record` (`question_recorded`) | none (`chain_proposal` has no gates) | `chain_proposal`; or finished `done_waiting` | `plan_path` once a plan hop landed and `resume_route` or a cleanup state recorded it | at `done_waiting`, the question its result names from `decide_question` |
| Waiting on CI | not applicable | | | | |
| Finished with a pull request | `done_full_run` after `publish_full_run` and `cleanup_full_run`; or `done_executed` after `executed_report` | none at a terminal (`published` and `exit_recorded` were read on the way) | finished, with the result's `outcome` | `pr`, verified when written at `cleanup_full_run`; `executed_pr`, verified when written at `executed_report`; `plan_path` and `forced_artifact` as produced | empty list |

**coordinate** (`skills/coordinate/koto-templates/coordinate.md`). A
coordinator's next step is "not applicable": its next steps are per unit, in
its progress table. Its current pull request is "not applicable" for the
same reason. Its need is its own `coord/need.json`, recorded, written at
`surface_check` when `need_verdict` accepts it.

| Point | koto state | Gates listed | Doing now | Progress table | Blocked on |
|---|---|---|---|---|---|
| Just started | `start`, `start_posture`, `record_find`, `record_open`, `reconcile_pass` (all shown as `reconcile`), then `reconcile`; `posture_ask` when the posture was unread | `reconcile_report`, `reconcile_handover` (`reconcile_posture` is a route gate) | `reconcile` | holdings, Work and decisions rows from the record, recorded; no not-yet-assigned pile, since `coord/pick.json` doesn't exist yet | empty list |
| Waiting on a person | `escalate_send`, held by the question tool; or `wait` after `surface_check` accepted a need | none (both states have no gates) | `escalate_send`, or `wait` (quiet) | the blocked pile from `record/decisions`, current at read time; not-yet-assigned rows from `coord/pick.json`, stale "record changed after it" when the escalation wrote the record after the snapshot | one entry per question it passed up and no longer holds: "Blocked on" the seat above, recorded |
| Waiting on CI | `wait`, after `verify_board` read `pending` | none at `wait`; `verify_board_verdict` was read at `verify_board` | `wait` (quiet) | the holding's row as recorded; head "not verified" until the board passes | empty list |
| Finished with a pull request (a unit) | `land`, `goal_fit`, then `land_merge` or `surface`; `merge_confirm` after a merge | `goal_fit_land` is a route gate; `land_verdict` and `merge_confirm_verdict` are read in their internal states | the shown step (`goal_fit`, `land_merge`, `surface`) | the holding's pull request link, verified once `verify_board_verdict` sealed it; head verified | empty list |

#### Marks and staleness, worked through

A value's mark follows where it came from and what checked it. The rule, in
order:

1. **verified** when a GitHub-reading gate or default action passed on the
   value in the visit that wrote it or a later one, or the coordinator's
   sealed board check stands behind it. The per-template table in
   `marks.rs` lists those gates and actions: work-on's `closing_keyword`,
   `pr_body_conformant`, `ci_passing`, `merge_state_clean`; execute's
   `setup_owned_pr`, `final_owned_pr`, `ready_owned_pr`, `owned_ci_passing`
   and the `merge_readiness` action; coordinated execute's `coord_verdict`
   action; deliver's three probe states; scope's `published` and its
   `cleanup_*`, `republish_record` and `executed_report` actions; and
   coordinate's `verify_board_verdict` and `verified_confirm_verdict`.
2. **recorded** when the value comes from a coordinator's record, its working
   snapshot, a sealed check that read no GitHub, or a pass-up it recorded.
3. **claim** otherwise: the session's own state, evidence, keys, terminal
   result or raise.
4. A composed value takes the weakest of its inputs; a produced entry takes
   the strongest of the things that name its link.

The staleness rule, worked through the frozen pick. A coordinator passes
`pick_facts`, whose `pick-facts.sh` writes `coord/pick.json`; say its
`context_added` has `seq` 100. It moves to `pick`, chooses
`await_decision`, and reaches `decision_raise`, where `state-decision.sh`
writes `record/decisions` and `state-write-core.sh` ends the write with
`record/meta` at `seq` 120. The run renders the escalation and sits at
`escalate_send`, where the question tool holds it until the person answers;
`pick_facts` doesn't run again. A read now gives:

- every not-yet-assigned row from `coord/pick.json`: `stale` "record changed
  after it", because `record/meta`'s 120 is above the snapshot's 100, with
  `stale_as_of` the snapshot's `context_added` time. The print reads each as
  "as of 3h, may be stale: record changed after it";
- the blocked pile, read from `record/decisions` itself, current at read time
  and not stale, with its next cell "Blocked on" the recorded `target` until
  the questions read exists and koto's current addressee after;
- the coordinator's `doing_now`: `escalate_send`, for the time since it
  arrived, a claim, not stale;
- its `blocked_on`: "Blocked on" the seat above, recorded, once the read
  exists; null "waits on later work" before.

Two contrasting cases. A pass `pick_facts`, `pick`, `wait` writes no record
after the snapshot, so nothing is flagged, and the rows show the snapshot's
time as their age, which is the "shows when it was computed" half of the
rule. `surface_check` accepted and then `wait` writes only `coord/` keys, so
`coord/pick.json` still matches the record and nothing is flagged. The second
reason, "its state ran again", fires on a key from its closed list whose
writing state was re-entered and didn't rewrite it: a later `surface_check` that refused a
need leaves the earlier `coord/need.json` in place, and the need cell reads
as of that write, may be stale. The third, "seat finished after it", fires
when a worker reached `done` after its dispatcher's Work row was last
`updated`: the next-step cell keeps the row's text and says it may be stale.
No pull request key is on the second reason's list, so a pull request fact
never goes stale under this rule: it is a dated statement
("verified at head X"), and `merged` stays null until the GitHub read lands.

#### Blocked on and the count

The addressee is read at every level from koto's records, never inferred:

- **A worker on its manager.** A worker's question is raised with the default
  recipient, the session its `dispatched-by` link names. Its row reads
  "Blocked on <manager's seat>", a claim. The manager's count is unchanged.
- **A question the manager answers.** The manager records a session `answer`
  from the current addressee, koto reads the question closed, and the
  worker's entry leaves its list. The count of open questions waiting on a
  person never included it.
- **A manager on the seat above.** A manager passes a second worker's
  question up with `shirabe question pass-up` (a koto `readdress`). The
  worker's row reads "Blocked on <manager's seat>, passed up to <seat above>",
  still a claim; the manager's row reads "Blocked on <seat above>", recorded.
  If the seat above passes it to a person, the count rises by one: one
  identity, however many seats it passed through.
- **A person only when addressed.** A `person:` addressee reads "a person"
  and is the only kind the count includes.
- **Record rows citing a question add nothing.** A `record/decisions` entry
  whose source is `question <identity>` is shown in the progress table and
  joined to koto's question by identity; it is neither a second Blocked-on
  entry nor a second count.
- **Credential needs.** `shirabe question raise` sends every need to
  `person:owner`, so a lane's credential need reads "Blocked on a person" and
  counts.
- **Teardown needs.** The read uses the addressee the record holds. In
  today's released skills a teardown need goes to a person on both paths:
  `shirabe question raise` refuses a need addressed elsewhere, and
  `need-check.sh` keeps a teardown "reserved for a person" even on a bound
  coordinator. So the case this design must cover, a lane under a director whose
  credential need is addressed to a person and whose teardown need is
  addressed to the director, can't come from a live lane today. It is checked
  on a recorded fixture: an `escalate` with `need=credential` and recipient
  `person:owner` beside one with `need=reserved-step` and recipient
  `session:<director>`, which koto accepts. The first reads "Blocked on a
  person" and counts; the second reads "Blocked on <director's seat>" and
  doesn't. A live lane produces that record once tsukumogami/shirabe#1746 or
  the coordinator-authority work routes a teardown to a director, and the
  read needs nothing more then. The fixture checks the derivation rule now;
  the check that a live lane reads the same way is made once such a lane
  exists, and isn't claimed by this design.
- **koto#833.** koto refuses a person's reply to a need as unverified
  (tsukumogami/koto#833), so a need addressed to a person stays open after
  the reply until its raiser withdraws it. The count follows koto: such a
  need keeps counting, its entry's `raised_at` shows its age, and the
  reference page names the case. shirabe adds no workaround, since a refused
  reply leaves nothing to read.

#### The koto calls this design depends on

No koto subprocess is added. No koto call any agent makes changes, and no
template, script or skill text changes for this design.

| Read | Made as | Exists today | What the cells show until it does |
|---|---|---|---|
| Session headers (`template_name`), logs, events (`transitioned`, `directed_transition`, `rewound`, `gate_evaluated` with its outcome, exit code, `reason` and `not_ready`, `context_added` and `context_removed` with their writer, `default_action_executed`), context-key files with writer and time | `koto-session-reader` crate | Yes; shirabe pins the crate at koto v0.42.0, and the installed koto is 0.44.1 | Nothing needed: the step, gates, doing now, produced entries and marks, next step, the coordinator's need and the staleness reasons all run on it |
| The coordinator's record and snapshots (`record/meta`, `record/holdings`, `record/work`, `record/decisions`, `coord/pick.json`, `coord/need.json`) | crate context-key file reads, as the dashboard design already makes | Yes | Nothing needed |
| Question records: `escalate` with typed recipient, `need`, `label`, `state`; `readdress`; `answer` (`answered`, `settled`, `withdrawn`) | written by koto and shirabe's skills | Yes, since koto v0.42.0 (shirabe 0.59.0 skills write them); 0.44.1 installed | They exist, but nothing the producer may call reads them |
| The questions read: a session's raised and passed-up questions with koto's addressee history, current addressee, open state and entry in effect | crate call | No; in no koto release, and no koto issue tracks it yet; it must return what Key Interfaces lists | `blocked_on`, the "passed up to" part, a need taken from a question, and `open_questions_to_person` are null "waits on later work"; the blocked pile's next cell shows the recorded `target` |
| A question-keyed lookup of answers and pass-ups | inside the questions read | No; tsukumogami/koto#841 proposes indexing aimed entries by target for koto's own `show` and `list`, which is the index such a lookup would use, not the read itself | As above |
| `koto decisions open --person`, `--at`, `koto decisions history` | not called | Yes, since koto v0.42.0 | Each is a subprocess that scans every local session |
| `koto next`'s `questions` array | not called | Yes, since koto v0.42.0 | `koto next` is a tick, a write |
| `session names`, `session chain`, `session reports` | crate calls | As in the dashboard design (tsukumogami/koto#662, #666) | As in the dashboard design |

The records' floor stays koto 0.42.0, the one shirabe already holds. The
Blocked-on cells' floor is the first koto release whose crate carries the
questions read with a bounded lookup, a release later than 0.44.1 that
doesn't exist yet. Moving shirabe's crate pin there turns those cells on,
independently of the chain and reports walks' floor.

#### Recording gaps

| Issue | Disposition | What the cell shows meanwhile |
|---|---|---|
| tsukumogami/shirabe#1742 (an escalation's addressee from a stale variable) | Overtaken in part: moot for the view through the ladder's records; left open for its routing and decider ask | The addressee koto recorded for the pass-up, which is where the question went. An older entry escalated without an identity shows its stored `target`, recorded. The view never substitutes the reports-to row. |
| tsukumogami/shirabe#1743 (one overwritten need slot) | Moot for needs a worker raises on the record (per worker, addressed, timed, open or closed in koto); left to other work for needs a coordinator surfaces itself | A coordinator-surfaced need shows on the coordinator's row as the last one accepted, with the key's time, "may already be met", recorded. It reaches a worker's row only when its argument names the worker's pull request link; otherwise no worker carries it. |
| tsukumogami/shirabe#1744 (the bound check that never runs) | Left to the coordinator-authority work, which replaces the bound-check wording | The addressee `need-check.sh` stored, recorded. The view doesn't fall back to the reports-to row. |
| tsukumogami/shirabe#1745 (no worker-side record of a wait) | Moot through the ladder: the wait, its addressee, its raise time and its end are in the worker's own session, including before the coordinator reads the report | "Blocked on" the addressee koto names, from the worker's own record. A worker that ended at `done_blocked` isn't waiting: its row reads finished, with `failure_reason` as a claim. |
| tsukumogami/shirabe#1746 (teardown always to a person) | Left to other work: a routing change that conflicts with the coordinator-authority work and `docs/designs/DESIGN-coordinate-blocked-kinds.md` | A lane's teardown need reads addressed to a person, as recorded; it counts when it was raised on the record and not when it exists only as `coord/need.json`. The director case is checked on a recorded fixture. |
| tsukumogami/shirabe#1747 (work-on's gate halt names "the human") | Overtaken in part: the gate halt raises its question with the default recipient, the dispatcher for a dispatched run; the wording stays for its own fix | "Blocked on" the dispatching seat at `deferral_approval` or `done_waiting`, from koto's record. |
| tsukumogami/shirabe#515 (no exit for a block the coordinator resolves itself) | Left to other work: a new routing outcome in the coordinate template | Whatever the coordinator recorded. A self-resolved block it surfaced as a need shows as that need, "may already be met". |
| tsukumogami/shirabe#1670 (one blocked kind in the progress view) | Left to its own design, `docs/designs/DESIGN-coordinate-blocked-kinds.md`, whose criteria concern `progress-view.sh`, not this view | The view never uses `progress-view.sh`'s kinds; it reads "Blocked on" plus the recorded or koto addressee. Lane, fix and release waits that exist only as render-time flags read "not recorded". |
| tsukumogami/shirabe#1753 (no author on a Work row's next step) | Closed by this design's rule: the author is the seat's coordinator, since only `state-stored-set.sh` and `roadmap-status.sh` write Work rows and both run in its session; a missing row is a counted blank, not a new obligation | The next step with its `updated` time, marked recorded. A live holding with no Work row reads "not recorded", counted among the blanks. |
| tsukumogami/koto#665 (no wait primitive in koto) | Not needed by this view, since the ladder records a wait with addressee, reason and times for questions and needs; left to koto for its own listing | As for #1745. |

#### First-cut display rows

Internal states and the shown step each counts as. Every state not listed is
shown. Every coordinate shown step is quiet; elsewhere the quiet steps are
deliver's `scope_run` and `execute_run`, execute's `spawn_and_await` and
`merge_route`, coordinated execute's `coord_loop`, and scope's `fold`.

| Template | Internal state | Shown as |
|---|---|---|
| work-on | `staleness_check` | `analysis` |
| work-on | `offload_canary`, `offload_arm_withheld`, `offload_arm_preloaded`, `probe_draw`, `probe_arm_near`, `probe_arm_far`, `probe_arm_far_redeliver`, `fix_determination`, `changed_paths_record`, `issue_type_routing`, `review_level_check` | `implementation` |
| work-on | `verification_plan`, `verification_deferred`, `verification_hosted`, `pass_counting` | `verification` |
| work-on | `waiting_record` | `decide_first` |
| work-on | `pr_precheck`, `probe_near` | `pr_creation` |
| work-on | `check_exit` | `finalization` |
| work-on | `ci_pass_counting` | `ci_monitor` |
| work-on | `cascade_entry` | `cascade_run` |
| deliver | `open_request`, `scope_absent`, `scoped_check` | `scope_run` |
| deliver | `isolation_check`, `mode_route`, `execute_returned`, `execute_absent`, `execute_lost`, `executed_check`, `merged_check` | `execute_run` |
| execute | `write_set_record`, `settled_branch_record` | `orchestrator_setup` |
| execute | `drift_facts`, `worktree_sync`, `park_own` | `spawn_and_await` |
| execute | `escalate_upstream_drift` | `worktree_discipline_check` |
| execute | `escalate_parked`, `waiting_record` | `done_waiting` |
| execute | `escalate_dirty_merge_state` | `ci_monitor` |
| execute | `merge_readiness` | `merge_route` |
| execute | `merge_confirm`, `escalate` | `merge_attempt` |
| execute-coordinated | `coord_verdict`, `coord_merge_confirm` | `coord_loop` |
| scope | `intake`, `branch_check`, `resume_route`, `setup` | `discovery` |
| scope | `hop_select` | `chain_proposal` |
| scope | `check_exit` | `exit_abandonment` |
| scope | `waiting_record` | `decide_first` |
| scope | `republish_record` | `republish` |
| scope | `executed_report` | `done_executed` |
| coordinate | `start`, `start_posture`, `record_find`, `record_open`, `reconcile_pass` | `reconcile` |
| coordinate | `pick_facts`, `record` | `pick` |
| coordinate | `dispatch_check`, `deferral_dispose` | `dispatch` |
| coordinate | `ask_up`, `merged_facts`, `quiet_check`, `status_message` | `wait` |
| coordinate | `leg_pick` | `wait_leg` |
| coordinate | `take_report`, `report_facts`, `report_link`, `report_questions` | `classify_report` |
| coordinate | `decision_next`, `decision_carry`, `decision_take`, `decision_open`, `decision_raise`, `decision_answer`, `decision_evidence`, `decision_apply`, `decision_withdraw`, `decision_withdraw_send`, `decision_reply`, `decision_reply_send`, `decision_redirect`, `decision_redirect_send` | `decision_verdict` |
| coordinate | `escalate` | `escalate_send` |
| coordinate | `rebrief_record` | `rebrief` |
| coordinate | `verify_board`, `verified_confirm` | `verify` |
| coordinate | `land` | `goal_fit` |
| coordinate | `merge_confirm` | `land_merge` |
| coordinate | `surface_check` | `surface` |
| coordinate | `teardown_inventory`, `teardown_handoff` | `teardown` |
| coordinate | `teardown_confirm` | `destroy` |
| coordinate | `roadmap_close`, `roadmap_blocked` | `roadmap_close_step` |

First-cut gate rows. Route gates: work-on `continues_waiting`, `decide_from`,
`kind_route`, `level_route`, `light_level`, `code_route`, `is_root`,
`verification_route_plan`, `verification_route`, `hosted_settled`,
`hosted_twins`; execute `decide_from` and the six `verdict_*` gates on
`merge_route`; scope `decide_from`, `ladder`, `pointer`, `sel_brief`,
`sel_prd`, `sel_design`, `sel_plan`, `first_open`, `plan_present`,
`design_present`; deliver `plan_mode`, `mode_auto` is a check; coordinate
`goal_fit_land`, `reconcile_posture`, `report_pr`, `leg_target`. Code
readings: `attempt_recorded` (work-on, execute, scope) exit 3 reads not yet
passed (a question is open); execute `parked_state` exits 3 and 4 read not
yet passed; scope `plan_filing` exit 3 reads passed (it files with
permission); coordinate's check gates follow the template-wide verdict-code
rule. The test lists any routed code still without a reading (work-on's
`probe_ack`, `tests_still_counted` and `verification_verdict` among them), so
the first build settles each against its script's header.

### Data Flow

For one seat, after the dashboard design's reads have found its holder and,
for a worker, its dispatcher's record, the producer derives the cells in this
order:

1. **Template.** Read `template_name` from the holder's header and pick the
   display table and alias table, or none for a template neither holds.
2. **Step and gates.** From the holder's events, take the current state from
   the last `transitioned`, `directed_transition` or `rewound` event; keep the
   `state` fact as that name; map it to `step` and `step_mapping`; find the
   arrivals of the current stay for `step_round` and `step_since`; read the
   latest `gate_evaluated` per non-route gate since the last arrival into the
   current state into `gates`.
3. **Terminal.** If the holder is terminal, read its result's `outcome` and,
   for the next-step candidate, its `next` or `resume` key with that key's
   `context_added` time.
4. **Produced.** For each alias-table row, read the key's value and its
   `context_added` (writer, `seq`, time); find the writing state as the target
   of the last state move before that `seq`; give the write its mark; detect a
   clear window from the `context_removed` events and the current state;
   canonicalise links and merge entries by link; join the dispatcher's
   holding row for `verified_head` and its sealed board check; pick
   `current_pull_request`.
5. **Dispatcher's statements.** From the dispatcher's record, take the Work
   row joined on the dispatch topic (its `next` and `updated`) and the
   dispatcher's `coord/need.json` when its argument names this seat's pull
   request link.
6. **Questions.** Call the questions read for the holder. Before the floor it
   returns missing and `blocked_on` is null "waits on later work". After it,
   build one blocked entry per open question the holder raised or passed up
   and no longer holds, map each addressee to a seat, add a merge entry for a
   waiting terminal's `waiting` value, and take the holder's own open need.
7. **Compose.** Build `doing_now` from the step, round, since, last gate and
   terminal; pick `next_step` and `need` as the newer candidate; for a
   coordinator seat, build its progress table, its own need from
   `coord/need.json`, and "not applicable" for its next step and current pull
   request.
8. **Marks and staleness.** Give each cell its mark (composed cells the
   weakest input); test each fact against the three stale reasons using
   `record/meta`'s latest `seq`, re-entries of check states, and the
   holder's terminal time; set `stale_as_of`.

After every seat, the producer counts `open_questions_to_person` over the
distinct identities the questions reads returned, then continues with the
dashboard design's steps: recheck the ledger (which now holds the questions
reads' files), compute `change_token`, set `complete`, redact, and print.

## Implementation Approach

The work builds on the dashboard design's own phases: its document and
reference page, its read seam, and its session document come first, and the
seat view and progress table follow its crate floor. Within this design, the
first four phases run on today's koto; only the last waits.

### Phase 1: The document revision and its page

The new facts, keys, closed lists and the eighth source, with the revision
raised, built and tested from in-memory documents with no store. The
`blocked_on` fact and the count exist from the start, null with "waits on
later work", so clients see the final shape at once. The koto change for
the questions read is the long-lead item: it is asked of koto before this
phase starts, since no koto issue tracks it yet.

Deliverables:
- `dashboard/schema.rs` and `dashboard/model.rs` changes; `render_human.rs`
  for the step line, the Blocked-on line, the need label and the stale suffix
- `koto_store.rs`: `CtxValue.seq`, and the seam's `questions` returning
  `ReadError::Missing` naming the read, which Phases 3 to 5 build on
- `docs/guides/dashboard-document.md` rows for every new field, value and
  rule, including the blank and unmapped counts and the koto#833 case, and
  the warning that next step and need text are the cells most likely to
  refer to private work
- Page tests and goldens updated for the new revision

### Phase 2: The display table and its two-way test

The table for all six templates from the first-cut rows, the step derivation
and the gate reading, with the test that parses every template. Runs on
today's koto. Ships before the derivation so the step facts and the test
guard template pull requests from then on.

Deliverables:
- `dashboard/display.rs` with `display_map_matches_templates`
- Fixtures per template exercising rounds, quiet steps, an internal hold and
  an unmapped state

### Phase 3: The alias table and the produced extension

The per-template keys, canonical links, the clear window, `current_pull_request`,
the document keys and the `merge_verdict` head. Runs on today's koto.

Deliverables:
- `dashboard/produced.rs`, replacing the three-key read in `assemble.rs`
- `dashboard/marks.rs` with the per-template table of GitHub-reading gates
  and actions, which the per-write marks of produced entries need
- Hostile-link tests: lookalike hosts, a port, user information, percent
  encoding, a non-numeric number
- A fixture per template at the "finished with a pull request" point, plus
  execute's CI-wait clear window and deliver's probe rewrite

### Phase 4: Derivation, marks and staleness

`doing_now`, `next_step`, `need`, the marks on every progress cell and the
three stale reasons, with `blocked_on` and the count still "waits on later
work". Runs on today's koto. The coordinator cells (progress-table marks,
the frozen-pick staleness) need the seat view, so they land once the
dashboard design's crate floor is in place, and the session document gets
its cells before that.

Deliverables:
- `dashboard/progress.rs`, `dashboard/stale.rs` (with the closed key list
  for "its state ran again"), and the marks on every progress cell from
  `dashboard/marks.rs`
- Fixtures of each skill at the three points; the escalation freeze; a Work
  row older than its worker's terminal; a refused re-entry of `surface_check`
- A hostile-visibility fixture: a withheld session's dispatch topic matching
  a public seat's Work row, and a withheld session's need matched by link to
  a public seat. Neither value appears under `--public`, and each mark stays
  at its writer's level
- A blank-fraction report over a two-week sample of live seats, computed by a
  client from documents
- Under `--public`, a credential need's argument is withheld whatever it
  says, and the new free-text cells pass the public free-text check

### Phase 5: The questions read behind the koto floor

Waits on a koto release whose crate carries the questions read with a
bounded lookup. Before it, the seam's `questions` returns `ReadError::Missing`
and the cells keep their honest blank; the stand-in reader answers from
fixtures, so this phase's code and tests can land first. Once the release
exists, the crate pin moves to it (pinned by commit with the lockfile
committed), and the cells turn on.

Deliverables:
- The crate call behind `koto_store.rs` `questions`, the stand-in's fixture
  answers, and `dashboard/questions.rs`
- Fixtures: a question its manager answers; a question passed up to the seat
  above; one passed on to a person; the credential-and-teardown lane record
  with the teardown addressed to the director; an owner-addressed need after
  a refused reply
- R29's timing rerun with the questions read in the tree
- In a public document the count of open questions waiting on a person
  covers only questions raised by public rows, and the question files enter
  the change token through the same public partition
- A symlink fixture and a FIFO fixture where the questions read looks: the
  command returns within its timeout, reads nothing through the link and
  reports a fixed-word reason. Passing them gates the pin move, and a gap
  they find goes to koto as an issue before the pin move merges
- A private need matched by link to a public seat doesn't appear under
  `--public`

## Security Considerations

This design adds cells to the dashboard commands and keeps the threat model
of `docs/designs/DESIGN-shirabe-dashboard-read.md`: every value read from the
store is untrusted text written by agents, the commands are read-only with no
network, no GitHub call and no koto subprocess, and redaction runs once, by
type, before anything prints.

**External input.** The new reads are per-template context keys named in a
closed table compiled into the producer, the coordinator's record, and, once
koto ships it, question records. No value from any of them is used to build a
path; session names keep the single-path-component check, and an unknown key
never adds a row. Pull request links are parsed as strings only, by the
strict canonical form in Decision 3: scheme `https`, host exactly
`github.com` after lowercasing with no port or user information, path
exactly `/<owner>/<repo>/pull/<digits>`, query and fragment dropped. A link
that doesn't parse shows as unreadable instead of raw and is never joined
on. Values that join one session's text to another seat's row (the
dispatcher's need matched by pull request link, the Work row matched by
dispatch topic) never raise a mark above what their own writer earned, and
they are redacted and partitioned by the visibility of the session they
came from, not the row they land in: a value from a withheld session is
left out of a public document. An agent that writes another seat's link
or topic can attach a claim to that seat's row, but only as a claim, marked
so. The new key reads and the questions read count against the inherited
per-item and per-command caps (256 MiB in all), and the questions read
considers at most a fixed number of questions per session; past that the
cell is unreadable with a named reason. The questions read runs inside the koto crate and opens files
there, so a symlink or a FIFO planted in the store could be followed or
block. The pin move that brings it in is gated on a symlink fixture and a
FIFO fixture where the read looks: the command must return within its
timeout, read nothing through the link and report a fixed-word reason. The
read must be a lookup keyed by question and never a sweep of the store, it
must return missing where it can't be bounded, and it isn't called at all
while the crate pin is below the koto floor. A gap the fixtures find goes to
koto as an issue before the pin move merges and stays stated here until it's
fixed. Planting a file needs write access to
the operator's own store. The reasons the read reports for entries it
couldn't open are fixed words with no path or content.

**Output.** Every new field (next step, need argument, question label,
addressee names, step and gate details) goes through the same
control-character, escape-sequence, bidirectional and in-cell newline
stripping as the rest of the document, before truncation. Clients render
every string as text and treat it as data, never as instructions.

**Permission scope.** Unchanged: read access to the operator's koto store and
shirabe's config directory. The store-snapshot test gains the new fixtures (a
question passed up, a question addressed to a person, a need after a refused
reply) and must show the store identical before and after each command. The
questions read has no side effects.

**Dependencies.** No new crate. The koto reader crate moves to the first
release that carries the questions read, pinned by commit as well as tag,
with the lockfile committed and locked CI builds. The pin move is reviewed as
a change to what shirabe trusts, including the new questions code and what it
opens. koto decides which questions are open and in effect; shirabe applies
no rule of its own, so a count is only as right as that release. The fixture
reader used before the release is compiled for tests only.

**Data exposure.** The full document is for the operator's own host. Under
`--public`, the new free-text cells (next step, need argument, question
label) are typed as free text and pass the same normalised check as other
free text, and the argument of a credential need is withheld in a public
document whatever it says. A person addressee prints as "a person" with no
name, and seat and session names in an addressee are redacted like any other
name, so a withheld seat's name can't show up in a public row. The count of
open questions waiting on a person counts only questions raised by public
rows in a public document, and the files the questions read opens enter the
change token through the same public partition, so a public reader can't
learn that private work exists. The free-text check is best effort, not
proof: a cell can refer to a private repository without naming it, and the
reference page says that next step and need text are the cells most likely to
carry such references and are only as safe as what agents wrote.

## Consequences

### Positive

- The operator reads what each seat is doing, what it has produced, what it
  waits on and from whom, and what comes next, from records that already
  exist, with no agent writing anything for the view and no koto call an
  agent makes changing.
- Every progress value says how far to trust it: verified, recorded or claim,
  from where it came and what checked it, with no judgment at read time.
- A frozen snapshot now says it is behind and since when. The escalation case
  that froze the coordinator's table reads correctly without touching the
  coordinate template.
- Only real state and gate names reach the view, and a template change that
  adds a state, a routed exit code or a pull request key breaks a test in its
  own pull request.
- "Not yet passed" and "error" are told apart from what koto already logs,
  and the word "failed" never appears for a gate that is only waiting.
- Every skill shows a linked pull request from the moment its record names
  one, and a key being rewritten reads "record pending" rather than "no pull
  request".
- "Blocked on" follows koto's one rule for open, so the view, the command
  line and the session can't disagree, and a question passed up through
  several seats counts once.
- shirabe#1753 closes; shirabe#1745 and koto#665 aren't needed for the view.

### Negative

- The Blocked-on cells and the count are blank until koto ships a crate
  questions read that no koto issue tracks yet, and its bounded lookup
  depends on an index like the one koto#841 proposes.
- The producer carries four closed tables (display, alias, GitHub-reading
  gates, record-derived snapshots) that must follow five skills' templates.
  The display test catches a missing state row, but a bookkeeping state marked
  shown, a new GitHub-reading gate left out of the mark table, or a renamed
  pull request key under-marks or drops a value rather than failing.
- The document takes another revision: two new keys on every fact, ten new
  seat facts, a count, an eighth source, new document kinds and a filled
  `mark`. Every client that checks the fact shape has to accept ten keys.
- A worker that reports a question only in prose and keeps working doesn't
  read blocked from its own row.
- The director teardown case can't be shown on a live seat until
  shirabe#1746 or the coordinator-authority work lands; it is checked on a
  fixture.
- A need addressed to a person keeps counting after the person replies,
  until koto#833 lands or its raiser withdraws it.
- Some cells stay blank or "may already be met" for as long as the gaps left
  to other work stay open: coordinator-surfaced needs with no worker, lane
  and release waits, live holdings with no Work row, and the coordinated
  execute loop's next action.
- Before the floor, a seat whose only wait is a merge wait shows it only in
  its doing-now cell, because `blocked_on` is null for every seat.

### Mitigations

- The questions read is named here with what it must return, so it can be
  filed in koto; until it lands the cells carry R21's "waits on later work",
  which a client counts, and no partial count is shown.
- The tables are plain data reviewed beside the template change, the display
  test runs on every pull request, the per-template fixtures fail when a key
  stops being written, and a template's structure serves as the test's
  sanity check on the table's judgment.
- The revision is additive under R18, so a reader that ignores unknown
  fields keeps working, and the page tests turn a missed field or list value
  into a failing test.
- The ladder's brief has workers raise on the record; a prose-only question
  still shows in the manager's blocked pile.
- The teardown read needs no change when a live lane starts recording the
  director as addressee, and the fixture pins that behaviour now.
- The reference page names the koto#833 case, and each counted need shows
  its age since the raise.
- The blank counts over live seats show how much each open gap still costs,
  so the issues can be prioritised on numbers.
- The doing-now cell names the waiting terminal (`ready_awaiting_merge`,
  `paused_awaiting_merges`), so a merge wait is legible before the floor.
