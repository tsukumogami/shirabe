---
schema: design/v1
status: Current
problem: |
  A coordinate run reads its authority through `posture-read.sh` at start
  and again at each merge, close and release (shirabe#2806), but not when it
  resumes. It ignores the gate operations niwa's answer marks refused and the
  held-since times it carries, keeps no record of what it holds, routes a
  held step from the start read in `need-check.sh`, and builds a
  successor's `grant: own` from that read in `dispatch-worker.sh`. niwa#1020
  changes a running session's grant and level in place and retasks it, so a
  manager now resumes holding authority its run doesn't know about, or
  without authority its routing and dispatch still think it has.
decision: |
  A new `resume_read` state sits between `wait` and every handler: it reads
  once per resume through `posture-read.sh` and routes to the handler the
  event would have reached. A new `authority-refresh.sh` records every read
  the run makes (start, resume, step and dispatch) into a baseline,
  `coord/authority_read.json`, and an append-only record key,
  `record/authority.jsonl`, dated with niwa's `since` and `level_since`.
  `posture-read.sh` reads the answer's gate operations and names a
  gate-table deny before a step is tried. `need-check.sh` routes from the
  baseline, and `dispatch-worker.sh` reads fresh before a dispatch that
  passes authority. An unreadable read keeps shirabe#2806's fallback to the
  settings reading and is recorded and reported.
rationale: |
  The retask notice can be late, merged or lost, so the run reads niwa's
  answer itself at every resume rather than keying on or parsing the
  notice. shirabe#2806 already reads fresh at each finishing step, so this
  design adds only what main lacks and keeps `posture-read.sh` as the one
  place that validates an answer the run acts on. Routing resumes through
  one state keeps the run's place and costs one bounded read per resume.
  Recording from the detail every read already writes costs no extra read.
upstream: docs/prds/PRD-coordinator-authority-on-resume.md
decision_provenance: inline-resolved
---

# DESIGN: Coordinator authority on resume

## Status

Current

## Context and Problem Statement

The coordinate skill reads authority through `posture-read.sh`. It calls
`niwa authority check --json --session <id> -C <instance> --point merge-pr
--point close-issue --point cut-release` with a three-second bound, checks
the answer against niwa's vocabularies and the session it asked about, and
folds it with the workspace's permission settings into a per-step verdict
(`permit`, `confirm`, `deny` or `unread`, each with a `why` and a `source` of
`grant`, `record` or `workspace`). At `start_posture` it seals a `POSTURE`
token and stores the detail in context key `coord/posture.json`.

shirabe#2806 made that read grant-first and fresh at each finishing step:

- **Land and merge.** `land-check.sh` and `land-merge.sh` call
  `bl_merge_posture` (`scripts/board-lib.sh`), which runs `posture-read.sh
  --no-seal --detail` and takes the fresh read in both directions. The start
  capture counts only for a fresh `unread` on the `posture_ask` path.
- **Close and release.** The close, release and teardown directives tell the
  agent to run `posture-read.sh --no-seal` at the step and act on it.
- **Fallback.** Any answer other than a usable `bound` one reads the
  workspace's settings, as a run did before grants existed, and stamps the
  detail `grant lookup skipped: <reason>`. A `record-unusable` answer still
  denies merge and release.
- **Teardown.** `posture-read.sh --teardown-of <dispatch id>` adds the
  own-worker teardown rule; teardown otherwise reads the settings and the
  session's launch mode.

shirabe#2810 removed the niwa lookup from `skills/execute/scripts/merge-exec.sh`;
niwa's workspace hook decides the `gh pr merge` call itself.

That leaves five places that don't follow a change niwa#1020 makes:

- **Resume.** No edge out of `wait` reads authority. The `wait` hub routes
  each event straight to its handler.
- **The record.** Each step's read decides and is thrown away. niwa's answer
  now carries `since` for each held authority and `level_since` for the
  level, and the run records neither.
- **The gate table.** niwa's answer lists, under each point, the gate
  operations the authority covers and marks each one the workspace's `[gate]`
  table denies `refused: true`, or says `gate_table: unreadable`.
  `posture-read.sh` doesn't read those members, so a held `merge-pr` reads
  `permit` and the merge is tried and refused at the gate. The merge's
  hand-off text, worded by `merge-order-entry.sh`, doesn't carry the read's
  `why` either: it says "the workspace reserves the merge for you" whatever
  held it.
- **Routing.** `need-check.sh` reads the stored `coord/posture.json`
  `.grant_check` to decide whether a held step goes to the dispatcher's
  instance, the run's `reports-to`, or a person.
- **Dispatch.** `dispatch-worker.sh` resolves `grant: own` (a successor
  carrying the run's grant) from the stored `grant_check`, on the comment's
  assumption that "niwa never changes a running session's grant". niwa
  refuses a grant wider than the dispatcher's live one (exit 11), so a stale
  wide grant fails the dispatch instead of passing silently, but a stale
  narrow one passes less than the manager now holds.

The PRD sets what the run must do. Its requirements that shirabe#2806 meets
(each finishing step reads, a fresh answer widens and narrows, workspace
rules win, record rows only narrow) stay as they are on main. This design
answers the rest:

- Every resume reads once, whether or not a notice came, and the run never
  tries to recognise a notice (R1). The notice and every other message are
  never a source of authority (R2).
- A gate-table deny of a step's gate operation hands the step over before
  the command, and every merge, close and release hand-off names the cause
  its read gives (R7).
- The run records what it holds and since when, from every read it makes,
  dated with niwa's own change times, shown in the progress view and never
  read back to decide anything (R8).
- A held step is routed from the latest read, and a run with no baseline
  routes it to a person naming that (R5).
- A dispatch that passes authority reads first and passes only what that
  read shows (R10). An unreadable read falls back to the settings reading at
  a step, as main does, is recorded and reported, and refuses an
  authority-passing dispatch (R11).
- The run keeps its units, legs, rows and review rounds through all of this
  (R12). Every read this feature adds goes through `posture-read.sh` (R13),
  at most one per resume, one per close, release or authority-passing
  dispatch and two per merge (R14), and the skill keeps no grant model of
  its own (R15).

## Decision Drivers

- **The notice is a wake-up, not data.** It can arrive late, arrive twice
  (several changes while busy), or never arrive, and its text isn't a stable
  format. Anything that keys on it misses changes; anything that parses it
  trusts a message.
- **Build only what main lacks.** shirabe#2806 settled the per-step read, the
  grant-first fold and the fallback. Nothing here reopens them.
- **One place validates an answer.** Every answer the run acts on is checked
  by `posture-read.sh` today. New reads should reuse that check, not copy it.
- **Keep the run's place.** The run carries units, legs, review rounds and
  record rows that a restart or re-reconcile would disturb.
- **koto's shape.** States act on entry (`default_action`), route on gates
  and evidence, and a `wait` edge must never let a gate match beside an
  event's edge. The design has to fit that, using patterns the template
  already uses.
- **Cost.** Each read is a process start and up to three seconds. A resume
  and each step can afford one; a loop of reads cannot.
- **Public repo.** Nothing here may name private material.

## Considered Options

### Decision 1: How a resume re-enters the authority read

Resolved inline.

Today no edge out of `wait` reads authority. R1 needs a read on every resume,
before the next finishing step or dispatch, without recognising the notice,
and R12 needs the run to keep its place.

**Chosen: a `resume_read` state between `wait` and every handler.** Each of
`wait`'s event edges targets `resume_read` instead of its handler, carrying
the event in a `context_assignments` entry (`resume_event: <event>`).
`resume_read`'s default action runs `authority-refresh.sh --session <S>`,
which makes one read through `posture-read.sh --no-seal --detail` and
records it (Decision 4), and exits 0 whatever the read returned (an
unreadable read is a result, not a failure of the state). Its transitions
route on a `context-matches` gate over `resume_event`, one edge per event,
to the same handler the event reaches today. This is the pattern
`leg_pick` already uses to route on what its action wrote. Some of `wait`'s
edges route on more than the event: `end` on `vars.DISCIPLINE` and the
`successor_kept` gate, `landed` and `failure` on `vars.ROADMAP`, and
`failure` on `evidence.unit`. Each `resume_read` edge repeats its `wait`
edge's conditions and declares the same gates, adding the `resume_event`
match; `wait` also carries the event's evidence fields its handler routes on
(`unit`) as context assignments, and the `resume_read` edge tests the
carried `unit` with a `context-matches` gate on `\S`, as `report_present`
does. Every `wait` edge writes that key, empty when its event has no unit,
so a stale value can't satisfy the `failure` edge. The context assignments
`wait`'s edges already make (`worker_report`, `report_topic`,
`teardown_topic` and the rest) stay on the `wait` edges, so each handler
reads what it reads today. A missing counterpart edge would strand the run
at `resume_read`, which has no evidence to retry with, so the template
structure test compares the two edge sets.

*Alternative: re-enter `start_posture`.* Routing resumes back through
`start_posture` would reuse the sealed read, but `start_posture` leads into
`record_find` and `reconcile`, so every resume would re-run the start path.
That breaks R12 (the run keeps its place) and makes each resume cost a
reconcile. Rejected.

*Alternative: an `authority` event the agent ticks when it sees a notice.*
This keys the read on the notice, which R1 rules out: a lost notice means no
read, and a missed recognition means the same. Rejected.

*Alternative: add the read to each handler's first action.* Every handler
already starts with a read, so the refresh could be appended to each. That is
twenty places to keep in step, and a handler revisited for reasons other than
a resume would read again, breaking R14's one read per resume. Rejected.

### Decision 2: How a step names a gate-table deny and every hand-off its cause

Resolved inline.

R7 asks that a step whose gate operation niwa's answer marks refused, or
whose answer says `gate_table: unreadable`, is handed over naming the deny
and never attempted, and that every hand-off names its cause.

**Chosen: `posture-read.sh` reads the gate members and folds a deny in the
grant's place; the merge hand-off carries the read's `why`.** Under a bound
answer, for each step the reader looks under the step's point for its gate
operation: `pr-merge` for merge, `release-create` for release, and for close
both `issue-close` and `pr-close`. A `refused: true` mark on that operation,
or `gate_table: unreadable` anywhere in the answer, makes the grant side of
the step `deny` with source `gate-table` and a `why` built from niwa's own
words: `gate table denies pr-merge: <source>, <reason>`, or `the gate table
is unreadable; the gate refuses every operation`. It stands where the
grant's answer stands in the fold #2806 built, and ahead of it: a point niwa
answers refused also answers `decider: person`, and the reader names the
table, since that is what the owner would have to change. A workspace deny
or ask rule and a narrowing row narrow it exactly as they narrow a grant
answer today. A close's two operations can differ (a point with only some
operations denied isn't refused), so `posture-read.sh` gains `--operation
issue-close|pr-close`: with it, the close verdict reads that operation
alone; without it, close is `deny` only when both are refused, and the
detail lists any one refused in `grant_check.gate_denies`. `need-check.sh`,
which reads the posture for every close the run is asked to take, passes
`--operation` for the kind its target's link names, and refuses a target that
doesn't say its kind while the table denies one of the two. The roadmap close
passes none: it ends the run's own record and runs no gated command. A deny
from the table goes to a person, with the read's `why` in the need's cell.

The merge's hand-off is worded by `merge-order-entry.sh` from the land
check's detail. `land-check.sh` adds the fresh read's merge `why` and
`source` to that detail, and `merge-order-entry.sh` words a `deny` or
`confirm` block from them ("ready; held by the gate table: gate table
denies pr-merge: ..."; "ready; held by the grant: the grant holds
close-issue; needs merge-pr"; "ready; held by a workspace rule: deny
Bash(gh pr merge:*)"), keeping its existing note when the lookup was skipped
or failed. The close and release directives tell the agent to quote the
read's `why` and `source` when it hands the step over.

A step held by more than one input names the one the fold keeps, as on main:
the stricter verdict, with the grant side (now including the gate table) on
a tie. The PRD asks for the cause the step's read gives, not every input.

*Alternative: let the gate refuse it.* The command fails at niwa's hook and
the run surfaces the failure. The owner then learns about the table from an
error after the fact, and the run has spent a merge attempt on it.
Rejected.

*Alternative: read a partial close deny as a close deny.* Simpler, with no
new flag, but it would hand over every pull request close in a workspace
whose table denies only `issue-close`. Rejected.

*Alternative: name every input that held a step.* Clearer when a rule and
the grant both hold a merge, but it reworks the fold #2806 just settled for
a case the owner can already read from the detail. Rejected for now.

### Decision 3: Which reader the new reads use

Resolved inline.

The resume read, the dispatch read and the record all need an answer the
run can trust. R13 asks for one way to read.

**Chosen: no new reader; every new read is `posture-read.sh --no-seal
--detail`.** On main, `posture-read.sh`'s lookup is already what every
finishing step reads through: it finds niwa, bounds the call, checks the
schema, the vocabularies and the session id, and writes the outcome to its
detail's `grant_check`. This design widens that check to the since-when and
gate members and carries them into `grant_check` (Decision 4), and then
`authority-refresh.sh`, `dispatch-worker.sh` and the step scripts all take
the detail it writes. The only other `niwa authority check` call under
`skills/coordinate/` is `state-stored-set.sh --rules`, which reports
`session_allows` beside a row and decides nothing; it stays.
`merge-exec.sh` makes none since shirabe#2810.

*Alternative: build `authority-read.sh` now, as
`DESIGN-coordinator-authority-settled-steps.md` plans.* It would move the
lookup out of `posture-read.sh` into a script of its own. That was worth it
when this design also had to thread an answer through `merge-exec.sh`;
with that gone, every caller already reads through `posture-read.sh`, so a
second script would move code without changing what any read decides. When
the settled-steps work builds it, `posture-read.sh`'s lookup moves into it
and every caller here follows unchanged. Rejected for this feature.

*Alternative: let `authority-refresh.sh` call niwa itself.* One script
fewer in the chain, but it would need its own copy of the validation, and a
second validator is how two reads come to disagree. Rejected.

### Decision 4: Where the authority entries live and how "since when" is computed

Resolved inline.

R8 needs entries from every read, a held-since per authority that resets on
a regain, a progress view that shows it, and no reader that decides from
it. niwa's check answer carries `since` for each held authority and
`level_since` for the level: the newest change that added the authority or
moved the level, or the dispatch time. Either can be marked at-or-before
when niwa's kept history was trimmed, or left out when niwa can't date it.

**Chosen: one writer, `authority-refresh.sh`, fed every read's detail; a
baseline in context and an append-only record key, dated with niwa's
times.** `posture-read.sh` carries the new members into its detail's
`grant_check` beside the names it carries today: `held: [{authority, since?,
since_at_or_before?}]`, `level_since`, `level_since_at_or_before`,
`gate_table` and `gate_denies`. `grant` stays the list of names, so
`dispatch-worker.sh` and the rest read it as before.

`authority-refresh.sh` has two forms. `--session S` makes one read (the
resume read). `--session S --from-detail F` records a read another script
already made and makes none: `land-check.sh` and `land-merge.sh` pass the
detail `bl_merge_posture` copies out, the close and release directives pass
the detail of the read they run, `dispatch-worker.sh` passes its dispatch
read's, and `reconcile-pass.sh` passes `coord/posture.json` on the start's
pass, once the run's record is found, which records the start read. Each
form compares the read with `coord/authority_read.json` and appends to
`record/authority.jsonl`.

Each entry line is `{read_at, kind, authority|level, since?,
since_at_or_before?}` or `{read_at, kind: "unreadable", how}`, with `kind`
one of `start`, `gained`, `lost`, `moved` or `unreadable`, `read_at` the time
the read returned and `since` niwa's held-since time for a `start`, `gained`
or `moved` entry. The first accepted read a run records, with no baseline
yet, writes `start` entries. After that the writer compares the new accepted
read with the baseline's accepted read and appends one line per difference:
an authority newly held, or held with a newer `since` (a removal and re-add
between two reads), is `gained`; one no longer held is `lost`; a new level
or a newer `level_since` is `moved`. A `lost` entry has no `since`, because
the answer doesn't date a removal, so its only time is `read_at`. A failed
lookup appends `unreadable` with the reader's `why` as `how`, unless the
baseline's latest read already failed. A well-formed answer that isn't
`bound`, or a lookup that never ran, appends nothing.

`progress-view.sh`, given `--session`, prints one `Authority:` line per held
authority and one for the level from the baseline's accepted read, with "or
earlier" for an at-or-before time and `unknown` when niwa gave none, and an
`Authority: latest read failed at <time> (<how>)` line when the latest read
failed. Every report that carries the progress table then says so (R11).

The entries live under `record/` so a takeover's carry keeps the history.
`record/authority.jsonl` is a record section owned by `authority-refresh.sh`
through `state-write-core.sh`'s one-writer-per-key rule (an
`AUTHORITY_WRITER=1` writer, as `HOLDS_WRITER=1` owns the Holds section),
and `state-read.sh` reads it into the record. `coord/authority_read.json` is
not carried, and the successor's own start read begins afresh.

A change made at 10:00 to a manager that resumes at 14:00 is recorded with
`since` 10:00 and `read_at` 14:00, so a reader sees both when it happened
and when the run first acted on it.

*Alternative: record only the start and resume reads.* Two writers instead
of one fed by every read, but a failed read at a step would leave no entry,
and a gain first seen at a merge would be dated only at the next resume.
Rejected.

*Alternative: stamp the run's own read time as held-since.* It records a
change made while the manager was busy at the time it was first read, which
can be hours late. Rejected now that the answer dates it.

*Alternative: read the change history from `niwa authority show --json`.*
That would date removals too, but it is a second command reading niwa's
stored record, and R13 limits the run to `niwa authority check`. Rejected.

*Alternative: keep the entries in `coord/` beside the baseline.* Simpler to
write, but a takeover would drop the history, and the record is where a
reader looks for what the run did. Rejected.

### Decision 5: An unreadable read, routing and dispatch

Resolved inline.

R11 keeps shirabe#2806's fallback for steps; R5 routes from the latest read;
R10 and R11 make an authority-passing dispatch wait for an accepted read.

**Chosen: steps fall back as on main; routing and dispatch read the
baseline and a fresh read.** At a finishing step an unreadable read changes
nothing in `posture-read.sh`: the step reads the settings, the detail
carries `grant lookup skipped: niwa error`, and the merge hand-off already
carries "the coordinator's grant lookup failed". This design adds the
`unreadable` entry and the progress-view line (Decision 4), and leaves the
baseline's accepted read as it was.

`need-check.sh` reads `coord/authority_read.json` instead of
`coord/posture.json`, mapping its `latest` outcome onto the routing it does
today: a `bound` latest read routes the step to the dispatcher (its
`parent.instance` from the accepted read); a failed or skipped one takes the
`reports-to` row, else a person, with "(the grant lookup failed)" or
"(... was skipped)" in the cell as now; a well-formed answer that isn't
`bound` is a root coordinator's, and the step goes to a person. With no
`coord/authority_read.json` at all, a run in flight from before this change
that hasn't read since, the step goes to a person and the cell says "no
authority baseline recorded yet".

`dispatch-worker.sh` makes one read, `posture-read.sh --no-seal --detail`,
before any dispatch whose `grant` is a non-empty list or `own`, and records
it. `own` resolves from that read's `grant_check.grant` when it is `bound`,
and to no named authority when the answer is well formed but not `bound` or
niwa isn't found, as today. Under a `bound` read, a named list naming an
authority the read doesn't show is refused before launch, naming the
authority; niwa would refuse it anyway (exit 11), and refusing first names
the cause. A failed lookup refuses the dispatch before launch, naming the
failed read, and the run dispatches again at its next pass. A dispatch with
no grant reads nothing. The "niwa never changes a running session's grant"
comment and the read of `coord/posture.json` go.

*Alternative: hold every finishing step on an unreadable read.* An earlier
draft of this design did that, so a failed read could never become a step
on stale wider authority. shirabe#2806 settled the other way: the settings
reading is what a run did before grants existed, niwa's gate still decides
the command, and holding everything turns a niwa hiccup into a stalled run.
Rejected; the record and the report make the fallback visible instead.

*Alternative: dispatch on the baseline when the fresh read fails.* That
passes a grant the run can't currently see, which is the failure R10
exists to stop. Rejected.

## Decision Outcome

A resume passes through one new state, `resume_read`, which reads niwa's
answer once through `posture-read.sh` and routes to the handler the event
would have reached. Every read the run makes, at start, on resume, at each
finishing step and before an authority-passing dispatch, is recorded by
`authority-refresh.sh` into a baseline and an append-only record of what the
run holds and since when, dated with niwa's own times, and the progress view
shows it. `posture-read.sh` reads the answer's gate operations, so a step the
workspace's gate table denies is handed over naming the table before the
command runs, and the merge hand-off carries the read's cause. Routing reads
the baseline, and a successor's grant comes from a fresh read.

The per-step fresh read, the grant-first fold, the fallback to the settings
reading and the end of the merge command's own lookup are already on main
(shirabe#2806, shirabe#2810), and this design builds on them unchanged.
None of the new reads trusts a stored read to widen anything.

## Solution Architecture

Paths are under `skills/coordinate/` unless named otherwise.

### Components

| Component | Kind | Change |
|-----------|------|--------|
| `scripts/posture-read.sh` | changed | The lookup's check accepts the since-when members (an RFC 3339 time, a boolean at-or-before mark), each point's `operations` (`operation` in niwa's set, `refused` a boolean, `source` and `reason` strings) and `gate_table` (a closed value), and treats a malformed one as a failed lookup. `grant_check` gains `held`, `level_since`, `level_since_at_or_before`, `gate_table` and `gate_denies`. A refused gate operation or an unreadable gate table makes the step `deny`, source `gate-table`, in the grant's place. New `--operation issue-close\|pr-close` for close. |
| `scripts/authority-refresh.sh` | new | The one writer of the baseline and the entries. `--session S` makes one read through `posture-read.sh --no-seal --detail`; `--from-detail F` records a read already made. Writes `coord/authority_read.json` (`accepted`, `latest`) and appends to `record/authority.jsonl`. Exits 0 whatever the read returned; non-zero only when it can't write. |
| `scripts/land-check.sh` | changed | Adds the fresh read's merge `why` and `source` to its detail; records the read with `authority-refresh.sh --from-detail`. |
| `scripts/land-merge.sh` | changed | Records its pre-command read the same way. |
| `scripts/merge-order-entry.sh` | changed | Words a `deny` or `confirm` merge block from the detail's `why` and `source`. |
| `scripts/state-write-core.sh`, `scripts/state-read.sh` | changed | `record/authority.jsonl` as a record section with one writer (`AUTHORITY_WRITER=1`), append-only, read into the record and carried on takeover. |
| `scripts/reconcile-pass.sh` | changed | On the start's pass, records `coord/posture.json` with `authority-refresh.sh --from-detail`. |
| `scripts/need-check.sh` | changed | Routes from `coord/authority_read.json` (Decision 5) instead of `coord/posture.json`; no baseline routes to a person, naming it. |
| `scripts/dispatch-worker.sh` | changed | Reads before a dispatch whose `grant` is a non-empty list or `own`; resolves `own` from that read; refuses a named authority a bound read doesn't show and any authority-passing dispatch on a failed read; records the read. |
| `scripts/progress-view.sh` | changed | With `--session`, prints `Authority:` lines from `coord/authority_read.json`, and the latest failed read. |
| `koto-templates/coordinate.md` | changed | New `resume_read` state; every `wait` edge retargeted through it; the close directive runs the read with `--operation`; the close and release directives record the read and quote its `why` in a hand-off. |
| `koto-templates/coordinate.compat.json` | changed | A new compat entry for the new state, and the gate-script digest. |
| `SKILL.md`, `references/loop.md`, `references/state-keys.md` | changed | Describe the resume read, the gate-table deny, the baseline, the entries and `resume_event`. |

### The resume path

```
wait --(event E)--> resume_read [authority-refresh.sh --session S]
                       |  context: resume_event = E
                       +--(resume_event matches E)--> handler(E)   # unchanged target
```

`authority-refresh.sh` never fails the state on a read: an unreadable read
is written as data and the run continues to the handler, whose next step
reads again and falls back as main does. `resume_read` has no evidence of
its own, so an idle tick at `wait` still appends nothing; the read happens
only when an event leaves `wait`.

### A finishing step

```
merge:   land-check / land-merge --> bl_merge_posture --> posture-read.sh --no-seal --detail
close:   need-check.sh --> posture-read.sh --no-seal --detail --operation issue-close|pr-close
release: directive --> posture-read.sh --no-seal --detail
           grant side  <- the answer: held, decider, author exclusion,
                          and the step's gate operation (gate-table deny first)
           workspace   <- deny/ask rules naming the step's command
           rows        <- narrowing rows that hold the step
           fallback    <- the settings reading when the answer isn't usable (main)
         --> authority-refresh.sh --from-detail     (records; no read)
```

`permit` proceeds. Anything else is handed over to whoever `need-check.sh`
names from the baseline, with the read's `why` and `source` in the hand-off.
A merge makes two reads, the land check's and the land step's;
`merge-exec.sh` makes none. Close and release make one each. niwa's gate
still decides at the command itself, so a change landing between the read
and the command fails safe.

### Data

`coord/authority_read.json` (context key, not carried on takeover):
`{accepted: {read_at, state, held: [{authority, since?,
since_at_or_before?}], level, level_since?, level_since_at_or_before?,
gate_table?, parent?}, latest: {read_at, lookup: answered|failed|skipped,
state?, how?}}`. `accepted` is the last accepted read and the baseline the
entries diff against; any other read changes only `latest`. `need-check.sh`
and `progress-view.sh` read it; no step decides from it.

`record/authority.jsonl` (record key, carried on takeover): one JSON object
per line, `{"read_at": "<RFC 3339>", "kind": "start|gained|lost",
"authority": "<name>", "since": "<RFC 3339>"}` (no `since` on `lost`, and
`since_at_or_before: true` when niwa marks it) or `{"read_at", "kind":
"start"|"moved", "level": "<name>", "since"}` or `{"read_at", "kind":
"unreadable", "how": "<reason>"}`. A `since` niwa left out is left out here
too. Only `authority-refresh.sh` appends; no gate, router or step reads it.

`coord/posture.json` stays as the start read for the start report, the
reconcile seal and `posture_ask`; after this change nothing routes or
dispatches from it.

## Implementation Approach

niwa#1020 (the in-place change, the retask, the since-when members and the
gate operations under each point), niwa#1004, shirabe#2806 and shirabe#2810
have landed. The work lands as one pull request in six steps, each keeping
the run working and adding the coordinate skill's script cases for what it
adds, so `scripts/check-skill.sh --changed coordinate` passes after each.

1. **Gate operations and held-since in the read.** Widen `posture-read.sh`'s
   check and detail; fold a gate-table deny; add `--operation`; carry the
   merge's `why` through `land-check.sh` into `merge-order-entry.sh`'s
   hand-off; point the close directive at `--operation`. Tests with a double
   of `niwa authority check`: a refused `pr-merge` hands the merge over
   without the merge command running and names the table entry; a partial
   close deny holds only the denied operation; `gate_table: unreadable`
   holds every step; a malformed since-when member falls back as a failed
   lookup; a grep test that only `posture-read.sh` and `state-stored-set.sh`
   run `niwa authority` and no file opens `.niwa/authority.json`.
2. **The baseline and the entries.** Add `authority-refresh.sh`, the
   `record/authority.jsonl` section, and the recording calls from the start
   pass, the land check, the land step and the close and release
   directives; print the `Authority:` lines. Tests: `start` entries with
   niwa's times; a gain, a loss, a level move and a newer `since`; an
   unreadable read writes one entry and keeps the baseline; recording makes
   no read.
3. **Resume read.** Add `resume_read` and retarget `wait`'s edges. Tests: a
   resume with no change writes nothing and makes one read; a resume after
   a grant writes one `gained` carrying the double's `since`; a forged
   message with no change in the double changes nothing; the run's units
   and legs are unchanged across a resume; the edge-set comparison.
4. **Routing from the baseline.** `need-check.sh` reads
   `coord/authority_read.json`. Tests: bound routes to the dispatcher;
   failed routes by `reports-to` or to a person naming the failure; no
   baseline routes to a person naming it.
5. **Dispatch read.** Read before an authority-passing dispatch, resolve
   `own` from it, refuse a named authority the read doesn't show and any
   authority on a failed read. Tests: a successor dispatched after
   `merge-pr` was added carries it; after a removal it doesn't; a dispatch
   with no grant makes no read.
6. **Docs.** `SKILL.md`, `references/loop.md` and `references/state-keys.md`
   describe the resume read, the gate-table deny, the baseline and the
   entries.

## Security Considerations

**What the run may do is decided only by niwa's answer and the workspace's
rules.** The notice, a retask's text, a worker's report and a person's message
can't widen anything: no code path takes a grant, level or role from message
text (R2), and a test feeds a forged notice with no change in the double to
prove it. A record row can hold a step but never take one (R9).

**Widening needs a fresh accepted read.** Since shirabe#2806 a step widens
only on the read made at that step, which is the gate's own answer
(niwa#1004). This design adds no path that widens: the baseline and the
entries feed routing and the progress view, never a step, and a dispatch
passes only what a fresh accepted read shows.

**An unreadable read falls back to the settings, as on main.** A timeout, a
schema mismatch, an unknown value or an answer about another session reads
the workspace's settings for that step, the reading a run used before grants
existed, and `record-unusable` still denies merge and release. The fallback
can let the run try a step its grant wouldn't cover; niwa's gate decides the
command itself (shirabe#2810 relies on the same), so such a step is refused
at the gate rather than taken. What this design adds is that the fallback is
never silent: an `unreadable` entry and a progress-view line say the run is
reading its settings. A dispatch that would pass authority on a failed read
is refused, so the run never passes on a grant it can't see.

**No record files, no credentials.** The run never opens niwa's authority
record (R13); the grep test enforces it. The reader passes only the session
id, the instance root and point names to niwa, and stores only the validated
answer. The authority entries hold authority names, a level name, times and
a failure reason, nothing a reader could use to act. Authority and level
names reach the record or a `niwa dispatch --grant` argument only after the
reader's check against its closed value set, and a gate-table `source` or
`reason` reaches a hand-off only as text, after a string check, so no
unchecked value from niwa's output is run or passed on.

**Workspace rules the answer can't see, and the gate table it can.** niwa's
check doesn't see Claude Code deny or ask rules; the run reads them itself
(R6). It does report the gate table's fixed denies, per operation, so the run
hands a denied step to a person naming the deny rather than trying it. A
point with only some operations denied isn't refused as a whole, so the run
checks the operation its command runs, not just the point. An unreadable
gate table is read as denying everything, as the gate itself treats it.

## Consequences

### Positive

- A manager whose grant or level changed reads it on its next resume, and
  its record says what it holds and since when, with niwa's own times.
- A merge, close or release the workspace's gate table denies is handed
  over naming the table, without a refused attempt.
- Held steps route, and successors are dispatched, from what the run holds
  now rather than what it held at start.
- A run reading its settings because niwa couldn't answer says so.
- Every answer the run acts on is still validated in one place,
  `posture-read.sh`.

### Negative

- Each resume costs one niwa call, up to three seconds, even when nothing
  changed. Most resumes are minutes apart, so this is small, but a burst of
  events pays it on each.
- A `lost` entry is dated by the run's read, since the answer doesn't date a
  removal.
- A grant added and removed between two reads leaves no entry.
- A step held by both a workspace rule and the grant names only the one the
  fold keeps.
- The settled-steps work will still have to move `posture-read.sh`'s lookup
  into its shared reader.

### Mitigations

- The read is bounded, and an idle tick at `wait` makes none.
- Every entry carries both niwa's time (where it gives one) and the read
  time, so a `lost` entry's read time is never mistaken for a change time.
- The step detail still carries the full grant check, so an owner who wants
  every input can read it there.
- Every new read calls `posture-read.sh` by its interface, so moving its
  lookup into a shared reader changes one script, not the callers.
