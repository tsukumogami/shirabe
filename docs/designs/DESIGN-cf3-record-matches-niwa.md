---
schema: design/v1
status: Planned
problem: |
  The coordinate skill's scripts decide a manager's active count, the worker
  paired with each holding and each holding's branch and pull request from the
  record alone. The worker join goes through a topic cut to 40 characters, copied
  in three scripts, and the cap count never reads niwa, so a worker removed with
  niwa keeps its slot and two long, alike topics match each other's workers.
  Branch and pull request are written only when a report links a pull request
  and nothing refreshes them in the loop.
decision: |
  Keep each worker's niwa dispatch_id, instance name, session name, Claude
  session id and workspace root beside its holding in record/holdings, taken at
  confirm from niwa dispatch --json or a text fallback. A new sourced library,
  worker-join.sh, pairs every holding with its worker by that identity (topic
  fallback only for holdings without one, reporting ambiguous rather than first
  match), reads niwa's listing once per root per script run under a shared
  20-second budget, and answers live, gone or unknown for every reader. At
  pick_facts the same library reads GitHub once per repository, carries live
  branch and pull request values into the pick facts, and writes the holding
  through state-holding.sh only on drift.
rationale: |
  The dispatch identity is the one value niwa returns at launch and lists for
  every instance that the 40-character cut can't collide, and keeping it on the
  holding covers both return paths and survives takeover without a schema
  change. One library makes the dozen readers agree and collapses three copies
  of the slug rule. A three-way liveness answer keeps the rule that only a good
  read frees a slot. Refreshing at the step that already reads the cap, with one
  list per repository and writes only on drift, keeps the cost low and the
  record writes rare, and none of it needs a template or niwa change.
upstream: docs/prds/PRD-cf3-record-matches-niwa.md
decision_provenance: inline-resolved
---

# DESIGN: The coordinator's record matches niwa and GitHub

## Status

Planned

## Context and Problem Statement

A `/coordinate` manager keeps a record in its koto session. Each unit it hands
out has a holding: a row in `record/holdings` with the unit, the worker's topic,
the return path (`message` or a request leg), the repository, the branch, the
verified head, the dispatch status and the pull request. Three questions are
answered from that row on every loop, all inside
`skills/coordinate/scripts/`, and none of them touches a template state.

**How many workers are active.** `pick-facts.sh` (at the `pick_facts` state,
reached once per loop) and `deferral-check.sh` (the check before a dispatch)
both call `lib_parked` in `state-common.sh`. It marks each row parked, merged or
stopped, and every row that is none of the three counts against the cap.
"Stopped" comes from `dc_topic_stopped` in `dispatch-common.sh`, which needs a
finished Claude job in Claude's jobs directory whose name matches the topic. A
worker removed with niwa leaves no job, so it is never stopped, and nothing in
the cap path reads niwa at all. That's the stall in shirabe#2664: about seven
and a half hours at the cap with no live worker behind the slot.

**Which worker is a holding's.** Every join goes from the topic to niwa's
dispatch name: lowercased, folded to `[a-z0-9_]`, cut to 40 characters, then
`-` and an 8-hex token. `dc_niwa_slug` and `dc_session_matches` do it in
`dispatch-common.sh`, `rd_slug` copies it in `reconcile-deps.sh`, and
`teardown-handoff.sh` builds its own instance regex from the slug. Topics can be
64 characters, so two that share their first 40 reduce to the same slug and each
matches the other's worker. `dc_find_session` returns whichever row niwa lists
first and says nothing about a second. About a dozen callers sit on this join:
the cap count, the dispatch check, the reconcile report's host and teardown
kinds, the handover classifier, the teardown refusals, the merged-and-finished
set at handover, the dispatch-failed retire, the rebrief worker-gone check and
the teardown inventory. The only moment the manager knows the worker's exact
identity is the confirm step in `dispatch-worker.sh`, and today it keeps the
harness id and dispatch id only in a leg key, and keeps nothing for a
message-path holding.

**What branch and pull request a holding has.** `holding-link.sh` is the only
writer of those two cells, at `report_link`, once a report names a pull request.
`lib_parked` reads each linked pull request's state with one `gh pr view` per
row, but nothing rewrites the cells during the loop. A pull request a worker
opened before reporting, or one it closed and replaced, doesn't reach the
progress table until a later report links it. A failed `gh pr view` today makes
`pick-facts.sh` exit with "a holding's pull request read failed".

The PRD this design answers asks for the following, restated here so the design
stands on its own:

- Keep, for every confirmed dispatch on either return path, the worker's niwa
  `dispatch_id`, instance name, session name, Claude session id and the
  workspace root it was dispatched from, and replace all five on a re-dispatch
  or rebind (PRD R1).
- Pair a holding with a niwa listing row when the row's `dispatch_id`, top level
  or in its `authority` record, or its instance name equals the kept one; with a
  Claude job by kept session name or Claude session id; and with a report by the
  sender's session name. Topics must never pair two holdings with one worker
  (R2).
- For a holding with no kept identity, match by the reduced topic plus `-` and an
  8-hex token against a row's session name and the part of its instance name
  after `+`, read from the manager's own workspace root. One match is live and
  its identity is stored; two or more is unknown with reason *ambiguous*; none
  on a good read is gone (R3).
- A worker absent from a good listing of its kept workspace root is gone and
  frees its slot on the same step, with no record write (R4). A listing is good
  only when it exits zero within its deadline and prints a JSON array; anything
  else makes every holding judged from it unknown, with reason
  *listing-failed*, *listing-timeout*, *listing-invalid* or
  *workspace-unreadable*, and an unknown worker keeps its slot (R5). A holding
  still *dispatching* keeps its slot with reason *dispatching* (R6).
- The cap count, the dispatch check, the reconcile report, the handover
  classification, the teardown refusal and the merged-and-finished set all
  decide identity and liveness the same way (R7).
- At every step that reads the cap, read the open pull requests on each
  holding's branch and the linked pull request's state, and carry them into the
  pick facts and so the progress table; leave a merged holding's blank cell, show
  no pull request for a holding with no branch, and show a closed, unreplaced
  linked pull request as closed and still linked (R8).
- Write the holding only on drift, with a record entry naming the unit, field,
  old and new values and the reason: link an open pull request when none is
  linked, replace a closed linked one when exactly one other is open, and write
  only the entry when the linked one merged outside the run. Adopt only a pull
  request in one of the run's repositories, not from a fork, not linked by
  another holding, and with the holding's branch as its head; anything else, or
  more than one candidate, is a conflict shown in the facts and table with no
  entry (R9). A failed GitHub read keeps the stored values marked *stale* and
  changes no cell and no parked or merged standing (R10).
- The progress table names each worker by the session name niwa lists, shows its
  liveness and reason, and lists below it the workers niwa says this manager
  launched that no holding pairs with (R11). Restart and takeover apply the same
  reads before the first dispatch (R12).
- At most one niwa listing per kept workspace root, one open-pull-request
  listing per repository and one pull request read per linked pull request
  missing from those listings, per step, sharing a 20-second budget where each
  read's deadline is the smaller of 10 seconds and what's left (R13); delivered in
  scripts with no coordinate workflow state added, removed or re-routed (R14);
  and testable with the existing stand-ins for niwa, Claude and GitHub (R15).

## Decision Drivers

- **Fail closed.** Only a positive answer frees a slot or clears a cell. A failed,
  slow or malformed read must leave the manager where it was, and say why.
- **One join, everywhere.** The about-a-dozen callers have to agree on the same
  listing, so the identity match and the topic fallback live in one place and
  the three slug copies collapse into it.
- **No template change.** The coordinate templates stay as they are; scripts the
  states already run carry the behaviour (R14).
- **No niwa change.** niwa's `dispatch --detach --json` output and `list --json`
  rows already carry `dispatch_id`, `session_name`, `session_id`,
  `instance_name`, `workspace_root` and the `authority` record. A niwa that
  predates `--json` on dispatch must still work.
- **Record writes stay rare and checked.** Every record write goes through
  `state-holding.sh` and `state-write.sh`, which re-read and check provenance; a
  write on every step would cost a lock and a re-read each loop for nothing.
- **Bounded cost per step.** The loop runs every step, so the added reads must
  stay small (`niwa list --json` is 0.15 to 0.3 seconds; a repository's open pull
  requests about 0.9 seconds) and must never wait past the shared budget.
- **bash 3.2 and macOS.** The scripts run on macOS without GNU `timeout`; any
  deadline has to use the watcher pattern the scripts already have.
- **Testable offline.** `NIWA`, `DC_CLAUDE_CLI`, `DC_CLAUDE_HOME`, `testdata/gh`
  and `testdata/koto` already stand in for the outside world; new reads must go
  through them.

## Considered Options

### Decision 1: Where a holding's kept identity is stored

Resolved inline.

R1 asks for five values per holding, on both return paths, replaced on a
re-dispatch or rebind, and readable after a restart or takeover. Today the
harness id and dispatch id live only in a leg key, and a message-path holding
has no leg key at all.

Key assumptions:

- A takeover carries `record/holdings` whole, side fields included, as it
  already does for `pushed_head`.
- `state-holding.sh --read` and `--list` can print the side object the way they
  print `pushed_head`.

#### Chosen: A side object on the holding in `record/holdings`

Each holding in `record/holdings` gets an `identity` object beside the row's
columns: `dispatch_id`, `instance_name`, `session_name`, `session_id` and
`workspace_root`. It follows the path `pushed_head` already takes. It isn't a
Holdings column, so the rendered record, `state-schema.jq`'s columns and
`check_worker`'s rules don't change. `state-write-core.sh` carries it forward by
Worker on every whole-state write, and a new `state-holding.sh --identity FILE`
mode sets it alone under the record lock, the way `core_write_pushed` sets a
pushed head. A row file may carry it, so the dispatch path writes the row and
its identity in one write. Because it rides with the record, a restart or a
takeover sees it with no extra step.

#### Alternatives Considered

**Leg key fields.** Extend `dc_leg_field`'s allow-list with the three missing
values. Rejected: message-path holdings have no leg key, so half the holdings
would still keep nothing.

**A new Holdings column.** Rejected: it changes the record's schema and the
table a person reads, and puts five machine values in a human table.

**A per-topic session key such as `coord/identity/<topic>`.** Rejected: a second
store that retire, strand, rebind and takeover would each have to keep in step
with the row.

### Decision 2: How the confirm step captures the identity

Resolved inline.

The confirm step in `dispatch-worker.sh` is the one place the manager knows
the worker exactly. Today it parses `Dispatched session <id>` from niwa's text
output and re-reads the listing with the topic match to find the dispatch id.

Key assumptions:

- With `--json`, the `niwa.dispatch/v1` document is what niwa prints on stdout.
- A rebind gets the new worker's identity from that worker's own confirm.

#### Chosen: `niwa dispatch --detach --json` when niwa offers it, with a text fallback

`probe_help` already reads `niwa dispatch --help` once per run to decide which
optional flags to pass. When the help lists `--json`, `launch_niwa` adds it and
the confirm step takes all five values from the document's `session` object
(`dispatch_id`, `session_id`, `session_name`, `instance_name`,
`workspace_root`). On an older niwa, the text output still prints the harness id
and the `session name:` line. One listing read matched on that exact session
name (never the slug) gives the `dispatch_id` and `instance_name`, and the
workspace root is the root the dispatch ran from. A value that can't be found is
left out, and the holding then falls back to R3's topic match for what's
missing. The leg key keeps its `harness_id` and `dispatch_id` as before, so
readers of the leg key see no change.

#### Alternatives Considered

**Keep the listing re-read as the only source.** Rejected: a second read per
dispatch, and without a session name it needs the topic match that causes the
collision.

**Require `--json` and refuse without it.** Rejected: it breaks managers on an
older niwa for nothing the fallback can't give.

### Decision 3: Where the shared join, the listing read and the budget live

Resolved inline.

About a dozen callers in a dozen scripts need the same answer from the same
listing (R7), the listing may be read at most once per kept workspace root per
step (R13), and the reads share one budget.

Key assumptions:

- Each reading state runs one entry script per visit, so a step's cache can be
  scoped to that visit.
- `rd_deadline` can move into a shared library without changing
  `reconcile-check.sh`'s behaviour.

#### Chosen: One sourced library, `worker-join.sh`

A new `skills/coordinate/scripts/worker-join.sh`, sourced by
`dispatch-common.sh` and `reconcile-deps.sh`, owns the identity match, the topic
fallback, the per-step listing cache and the budget. Every caller asks it.
A step is one run of one entry script. The first library call in a run opens
the step: it creates a private cache directory with `mktemp -d` (mode 0700),
records the budget's start, and removes the directory when the script exits.
No step is shared between two script runs, so no cache outlives the run that
read it. The listing for a root is read once per step, saved in that directory
with its outcome, and reused by every later question in the same run.
`pick-facts.sh` and `deferral-check.sh` are separate runs, so each reads the
listing once; their counts agree because they apply the same function to a
listing read moments apart, and the tests pin that with one stand-in listing. The deadline uses `rd_deadline`'s watcher, moved from
`reconcile-deps.sh` into the library, since macOS has no `timeout`.
`dc_niwa_slug` stays to pick the dispatch `--name` and to form the fallback
match; `rd_slug` and `teardown-handoff.sh`'s regex go away in favour of the
library's fallback.

#### Alternatives Considered

**Each caller reads niwa itself.** Rejected: several reads per step, and no
guarantee two callers see the same listing.

**A standalone script run once per question.** Rejected: the same agreement, but
each call parses the listing again, and sharing the budget across calls needs
the same cache file anyway.

**Put it all in `dispatch-common.sh`.** Rejected: that file is already 1,200
lines and `reconcile-deps.sh` doesn't source it.

### Decision 4: How the GitHub refresh reads and when it writes

Resolved inline.

R8 to R10 ask for the branch and pull request to be refreshed at every step that
reads the cap, written into the record only on drift, and kept as they are on a
failed read. `lib_parked` already makes one `gh pr view` per linked row at that
step.

Key assumptions:

- `state-write.sh` accepts a holding write made during the `pick_facts` visit,
  as it accepts reconcile's and `holding-link.sh`'s.
- The run's repositories are the holdings' Repo values together with the
  record's scope repositories, which is the set `holding-link.sh` checks today.

#### Chosen: A refresh inside `pick-facts.sh`, writing only on drift

`pick-facts.sh` calls `wj_pr_refresh`, which makes one `gh pr list --repo R
--state open` per repository of the run and one `gh pr view` per linked pull
request missing from those lists. It joins the results to each holding by its
stored branch and produces, per holding, the live pull request, its state and
draft flag, the open candidates on the branch and a verdict: `none` (no
branch), `same`, `link`, `replace`, `merged-outside`, `closed` (closed without a
merge and not replaced), `conflict` or `stale`. `lib_parked` takes parked
and merged from those facts instead of calling `gh` itself. The live values go
into `coord/pick.json` every step. Only `link` and `replace` write the holding,
through `state-holding.sh`, with the same checks `holding-link.sh` makes, and
each of those and `merged-outside` leaves one `state-entry.sh --kind entry`
naming the unit, the field, the old and new values and the reason. A failed or
late read gives `stale` for the holdings it covers, never an exit.

The refresh builds on the off-path exit (`off_path_facts`, `unit-prs.sh`,
`state-holding.sh --off-path`) and never closes a unit itself. It keeps the
merged pair out of its own writes: `merged-outside` leaves only its entry, and
the pick facts mark that holding, and a `closed` one whose worker reads gone,
with `route: off-path`, so the manager ticks the `off-path` event and the exit
writes the close, its entry and the teardown as it does today. It judges each
pull request record by `unit-prs.sh`'s shape (`UP_REC_JQ`) and branch check
(`up_branch_ok`), so the refresh and the exit read a pull request the same
way. `off-path-facts.sh`'s instance read moves onto `wj_liveness` with the
other readers: live reads `present`, gone reads `gone`, and unknown is the
check's existing can't-read refusal, never `gone`.

#### Alternatives Considered

**Derive branch and pull request live and stop storing them.** Rejected: the
worker picks its own branch name, every worker shares one GitHub identity, and
after teardown the cells are the only trace. The blank cell after a confirmed
merge also carries meaning GitHub doesn't.

**Refresh at another state in its own script.** Rejected: it needs a template
change, or reads the same facts twice.

**Write the record every step.** Rejected: a lock, a re-read and a provenance
check per loop with nothing changed.

### Decision 5: How a report finds its holding

Resolved inline.

A report's holding is the one whose Worker equals the `unit` the event names,
which the manager fills in. Leg reports get their topic from the leg key and
were never ambiguous. A message arrives from a session name, and with two topics
sharing 40 characters the manager can't tell from that name which topic sent
it. R2 asks that a report pair by the sender's session name.

Key assumptions:

- The manager reads the sender's session name from the message it was handed.

#### Chosen: Resolve the sender with the kept session name

`state-holding.sh --by-session NAME` prints the Worker of the one holding whose
kept session name is `NAME` (exit 1 when none, which includes a holding with no
kept identity yet, and 3 when more than one). On exit 1 the manager names the
topic the report itself names, as it does today. The pick facts and the
progress table carry each holding's session name, and the coordinate skill's
loop reference tells the manager to name a message report's `unit` from that
lookup. `report-source.sh` then checks the named topic as it does today. No
template edge changes.

#### Alternatives Considered

**Add the sender to the report event's evidence and check it in
`report-source.sh`.** Stronger, because the gate rather than the manager would
pair the report, but it adds an evidence field and changes an edge's context
assignments in the coordinate template, which this work stays out of.

**Leave it to the topic in the report's text.** Rejected: that's the ambiguity
R2 removes.

### Decision 6: Gone is a read-time verdict, not a record write

Resolved inline.

R4 says a gone worker frees its slot without any record write. The choice was
whether to also mark the holding (for example `stranded`) when it's first seen
gone.

#### Chosen: Compute it each step and write nothing

Liveness is computed from the step's listing and lives only in that step's
facts. A worker that vanishes and comes back (niwa restores a tombstoned
instance) reads live again with no record to undo. Retiring or re-dispatching
the unit stays a manager decision, made through the paths that exist today.

#### Alternatives Considered

**Mark the holding stranded when it's first seen gone.** Rejected: a write on a
single read, which a recovered instance would then contradict, and it would
re-dispatch the unit without anyone deciding to.

### Decision 7: A leg resolved for a reason other than the worker's result

Resolved inline.

A holding's leg can resolve without the worker's result: koto writes a refused
`koto init` onto the leg (a worker resuming its topic from a new niwa instance
gets `origin-mismatch` because the old session is anchored in the previous
instance), and retiring a stalled `/execute` batch under `--koto-leg` promotes
the cancellation as a failure (shirabe#2759). The worker is still running, but
the record reads a failed unit and has no route to take its real result.
`dispatch-worker.sh --releg` already replaces a leg spent early, and
`reconcile-report.sh`'s `leg_spent_early` offers it, but only for a holding
with no linked pull request and with the worker found by the topic join.

#### Chosen: Offer the re-leg whenever the worker reads live by its identity

A leg resolved with a result its worker's session did not promote (or
abandoned) is spent early whenever `wj_liveness` reads the holding's worker
live, whether or not the holding links a pull request. `--releg` drops its
linked-pull-request refusal for that case and keeps the others (a promoted
result, a hand-made success, a leg still open or bound). A pull request linked
before the leg was spent stays linked, so the worker's real result reaches the
record on the new leg and the pull request on the refresh. Gone or unknown
offers nothing new: the manager retires or re-dispatches as today, or ticks
`off-path` for a pull request that ended outside the run.

#### Alternatives Considered

**Take the unit's result from its pull request alone and ignore the spent
leg.** Rejected: the leg also carries a waiting question and the worker's
report, which a pull request doesn't.

**Leave it to koto and `/execute`.** The koto and `/execute` fixes stop new
spent legs, and they stay with those projects, but legs already spent in running
records would still have no route.

### Decision 8: The topic a re-dispatch from failure checks

Resolved inline.

`dispatch-worker.sh` compares `brief_input.json`'s topic with the session's
`dispatch_topic`, which only `pick`'s edges write. A `redispatch` from `failure`
reaches `dispatch_check` with the failing unit, and `dispatch_check` seals that
unit in `coord/dispatch_check.json`, but `dispatch_topic` still names the last
unit `pick` dispatched, so the dispatch refuses (shirabe#2756).

#### Chosen: Read the topic `dispatch_check` sealed

`dispatch-worker.sh` takes its topic from the sealed `coord/dispatch_check.json`,
the value `record` already confirms against, and treats `dispatch_topic` only as
a cross-check on visits from `pick`. A script change, so no edge changes.

#### Alternatives Considered

**Write `dispatch_topic` on `failure`'s `redispatch` edge.** Rejected: a template
edit beside another change to the wait-state lines, for a value the sealed check
already holds.

## Decision Outcome

The manager keeps each worker's identity on its holding from the moment the
dispatch is confirmed (Decisions 1 and 2), and after that every question about a
worker goes through one library that pairs by identity against one listing per
step (Decision 3). Because pairing never involves the topic once an identity is
kept, two long, alike topics stop matching each other's workers, and because the
library reads niwa inside the cap path, a worker niwa no longer lists leaves the
count on the next step. A failed read is a third answer, unknown, which keeps
the slot and names its reason, so failing closed doesn't depend on each caller
remembering to.

The GitHub side follows the same shape at the same step (Decision 4): one read
per repository instead of one per row, live values in the pick facts every step,
and a checked record write only when GitHub disagrees with the record. Reports
pair through the same kept session name (Decision 5). Gone frees a slot without
being written down (Decision 6), so nothing has to be undone when a read was
wrong or an instance comes back.

Holdings dispatched before this change have no identity. They take R3's topic
fallback, which reports *ambiguous* instead of picking the first match, and the
first unique match stores the identity, so a running manager moves onto the new
join without a migration.

## Solution Architecture

### Overview

A new sourced library, `skills/coordinate/scripts/worker-join.sh`, answers three
questions for any holding: which listing row is its worker, is that worker live,
gone or unknown, and is its Claude job finished. It reads `niwa list --json` at
most once per kept workspace root per step and keeps the result in the step's
cache. A refresh function in the same library reads GitHub once per repository
per step. `dispatch-worker.sh` writes each holding's identity at confirm, and
`pick-facts.sh` carries liveness and the refreshed pull request values into
`coord/pick.json`, which the progress table renders.

### Components

- **`worker-join.sh`** (new, sourced): the step cache, the budget, the identity
  match, the topic fallback, the Claude job pairing and the pull request
  refresh. Sourced by `dispatch-common.sh` and `reconcile-deps.sh`, so every
  script that sources either has it.
- **`dispatch-worker.sh`**: `probe_help` detects `--json`; `launch_niwa` passes
  it; `keep_identity` builds the identity object for every holding (leg or
  message) from the JSON document or the fallback, writes it with the row
  through `state-holding.sh`, and keeps updating the leg key's `harness_id` and
  `dispatch_id` as today. `carry_identity` and the rebind path replace the
  identity with the new worker's. The "already live" check before a launch and
  the post-launch settle use `wj_liveness` instead of `dc_find_session`'s first
  match.
- **`state-holding.sh` / `state-write.sh` / `state-write-core.sh`**: a side
  `identity` object carried by Worker beside `pushed_head`; `--identity FILE`
  sets it alone (with `{}` clearing it); `--read` and `--list` print it;
  `--by-session NAME` resolves a sender to its Worker.
- **`state-common.sh` `lib_parked`**: takes the step's liveness and refresh
  facts. A row is parked or merged from the refresh facts as today's rules say;
  it is stopped when its paired Claude job is finished (by kept session name or
  session id, or by the fallback for a holding with no identity); and it gains
  `liveness`, `reason` and `session_name`. Active means not parked, not merged,
  not stopped and not gone. `lib_worker_finished` (the merged-and-finished set
  at handover) counts a gone worker as finished and pairs jobs the same way.
- **`pick-facts.sh`**: opens the step, runs the refresh, calls `lib_parked`,
  writes drift through `state-holding.sh` and `state-entry.sh`, stores any
  identity the fallback found, and adds `liveness`, `reason`, `session_name`,
  `branch`, live pull request fields, `pr_state`, `stale` and `conflict` to each
  holding in `coord/pick.json`, plus an `orphans` list. A failed GitHub read no
  longer exits.
- **`deferral-check.sh`**: reads the listing in its own step and counts active
  holdings the same way.
- **`reconcile-check.sh`**: host and teardown kinds call `wj_liveness` and
  `wj_jobs_finished` instead of `rd_slug` regexes, and read niwa through `NIWA`
  like the other scripts.
- **`handover-classify.sh`**: live maps to live, unknown to pending (with its
  existing 30-second re-read), gone to missing.
- **`teardown-handoff.sh` / `teardown-pass.sh` / `teardown-inventory.sh`**:
  removed mode refuses while the worker reads live or unknown, and proceeds only
  on gone with the kept instance's directory also absent on disk and no
  unfinished Claude job paired with the holding; the instance-path regex is replaced by the kept `instance_name`, or
  the fallback when there is none.
- **`state-holding.sh` retire, `rebrief-record.sh`**: the dispatch-failed retire
  and the worker-gone check use `wj_liveness`.
- **`progress-view.sh` and `pick-slice.jq`**: the Session column shows the
  listed session name, liveness and reason; the PR column shows the live pull
  request, `closed`, `stale` or `conflict: #a, #b`; orphans are listed below the
  table.
- **`off-path-facts.sh`**: the instance read uses `wj_liveness` instead of
  `dc_find_session`.
- **`dispatch-worker.sh --releg` and `reconcile-report.sh` `leg_spent_early`**:
  a leg spent early with the worker reading live is recoverable with or without a
  linked pull request (Decision 7).
- **`dispatch-worker.sh` topic**: taken from `coord/dispatch_check.json`
  (Decision 8).
- **`references/loop.md`**: a message report's `unit` comes from
  `state-holding.sh --by-session`; a holding marked `route: off-path` goes
  through the `off-path` event; a spent leg with a live worker is re-legged.
- **`.claude/shirabe-extensions/review-level-rules.tsv`**: a row for
  `worker-join.sh`, as `unit-prs.sh` has.

### Key Interfaces

The identity object, kept beside a holding in `record/holdings`:

```json
{"dispatch_id": "<uuid>", "instance_name": "<config>+<slug>-<8hex>",
 "session_name": "<slug>-<8hex>", "session_id": "<claude session id>",
 "workspace_root": "<absolute path>"}
```

Each field is checked against a fixed pattern before it is stored (UUID,
instance and session name shapes, the harness-id pattern `DC_RE_HARNESS_ID`, and
an absolute path with no newline), and a value that fails is left out.

Library functions (all return 0 on an answer, 2 on a read the caller must treat
as failed):

- The step: opened by the first library call in a script run (`mktemp -d`,
  mode 0700, removed by an exit trap), never shared with another run. Budget
  and per-read deadline come from `COORD_READ_BUDGET` (default 20) and
  `COORD_READ_DEADLINE` (default 10), in seconds. So `dispatch-worker.sh`,
  `rebrief-record.sh`, `teardown-inventory.sh` and every other caller get a step
  without opening one themselves.
- `wj_listing <root>`: prints the cached listing path and sets `WJ_OUTCOME` to
  `good`, `listing-failed`, `listing-timeout`, `listing-invalid` or
  `workspace-unreadable`. The first call per root in a step runs `"${NIWA:-niwa}"
  list --json` from that root under `rd_deadline` with the smaller of the
  per-read deadline and the budget left; a call with no budget left records
  `listing-timeout` without running anything. A root is unreadable when it
  isn't a directory, holds no `.niwa/` workspace marker, or isn't the manager's
  own workspace root: a kept root is only ever compared with the manager's root
  and never used as a working directory otherwise, which also keeps a stored
  path from steering the read.
- `wj_liveness <holding-json>`: prints `{liveness, reason, row}` by the rules of
  R2 to R6. With an identity, the root is its `workspace_root`, and a row pairs
  when `.dispatch_id`, `.authority.dispatch_id` or `.name` equals the kept
  value; a row matching on the top-level `dispatch_id` is preferred, and two or
  more rows pairing with one identity give *ambiguous*. With none, the root is
  the manager's own, and a row matches when its `.session_name`, or `.name`
  after the `+`, is the reduced topic plus `-` and eight lowercase hex digits.
  One match reads live and prints its row; the caller stores that row's identity
  only when the row has a top-level `dispatch_id` and `session_name` (both come
  from niwa's session mapping, outside the instance) and no parent field names
  a session other than this manager. More than one match gives *ambiguous*. A
  holding whose dispatch status is `dispatching` gives unknown with
  *dispatching* before any read.
- `wj_jobs_finished <holding-json>`: 0 when the paired Claude jobs on this host
  are all finished and at least one was seen, 1 otherwise, 2 on a failed read.
  Jobs pair by `.name` equal to the kept session name or `.sessionId` equal to
  the kept session id; with no identity, by the fallback name match, and more
  than one distinct session name among the matches counts as not finished.
- `wj_pr_refresh <holdings-json> <repos-json> <out>`: per holding, `{branch,
  pr, pr_state, is_draft, candidates, verdict, stale}`, with `verdict` one of
  `none` (no branch), `same`, `link`, `replace`, `merged-outside`, `closed`,
  `conflict` or `stale`. It skips holdings with no branch and merged holdings
  (their blank cell stays), makes one `gh pr list --repo R --state open --limit
  1000 --json
  number,url,state,isDraft,headRefName,headRefOid,isCrossRepository,headRepositoryOwner`
  per repository, and one `gh pr view --json state,isDraft,headRefName` for each
  linked pull request missing from those lists, all under the same budget. A
  GitHub read is good only when it exits zero within its deadline and prints a
  JSON array (an object for a view); a list that returns the full 1,000 rows is
  treated as incomplete. Any other read makes the holdings it covers *stale*.
  Because each list is per repository, a candidate's base repository is always
  the one the holding names.
- `wj_orphans <listing> <manager-ids>`: rows whose `authority.parent_dispatch_id`
  or `parent_session_id` equals the manager's own dispatch id or Claude session
  id and that pair with no holding.

New script modes: `state-holding.sh --session S --topic T --identity FILE` and
`state-holding.sh --session S --by-session NAME`.

### Data Flow

At dispatch, `dispatch-worker.sh` launches the worker, takes the identity from
niwa's JSON or the fallback, and writes the holding row and its identity
together through `state-holding.sh`, which goes through `state-write.sh`'s
checks.

At each `pick_facts` visit, `pick-facts.sh` opens the step, reads the record,
and calls `wj_pr_refresh` and then `lib_parked`. `lib_parked` asks `wj_liveness`
and `wj_jobs_finished` for each holding; the first question about a root reads
the listing into the step cache and the rest reuse it. For each holding the
refresh calls `link` or `replace`, `pick-facts.sh` checks the candidate the way
`holding-link.sh` does, writes the cells through `state-holding.sh` and adds an
entry; `merged-outside` adds only the entry. A fallback holding with one match
gets its identity written through `state-holding.sh --identity`. Then
`coord/pick.json` is written with the live values, `stale` and `conflict` marks,
liveness and orphans, and `active` counts holdings that are not parked, merged,
stopped or gone. `deferral-check.sh`, run before a dispatch in the same loop,
reads the listing in its own step and applies the same function, so its count
matches.

Reconcile at start or takeover, handover classification, the teardown checks
and the handover's merged-and-finished set each open their own step and ask the
same library, so for one listing and one holding they all give the same
liveness. No workflow state is added, removed or re-routed.

## Implementation Approach

The whole change fits one pull request from one branch. These phases are the
order of its commits; each leaves the tests passing.

### Phase 1: The library and its stand-ins

Write `worker-join.sh` with the step cache, the budget (moving `rd_deadline`
from `reconcile-deps.sh`), `wj_listing`, `wj_liveness` and `wj_jobs_finished`,
source it from `dispatch-common.sh` and `reconcile-deps.sh`,
and its own unit tests against the `NIWA`, `DC_CLAUDE_CLI` and `DC_CLAUDE_HOME`
stand-ins, including listings that fail, sleep, print a non-array, or come from
a root that isn't a workspace.

Deliverables:
- `skills/coordinate/scripts/worker-join.sh`
- `skills/coordinate/scripts/worker-join_test.sh`
- `dispatch-common.sh` and `reconcile-deps.sh` sourcing the library

### Phase 2: Keeping the identity

Add the side `identity` object to the write core and `state-holding.sh`
(`--identity`, `--by-session`, printed by `--read`/`--list`), then capture it in
`dispatch-worker.sh` from `--json` or the fallback, for both return paths, and
replace it on rebind. The "already live" check before a launch and the
post-launch settle move from `dc_find_session`'s first match to `wj_liveness`
here too.

Deliverables:
- `state-write-core.sh`, `state-write.sh`, `state-holding.sh` and their tests
- `dispatch-worker.sh` (`probe_help`, `launch_niwa`, `keep_identity`,
  `carry_identity`) and `dispatch-worker_test.sh` cases for leg, message and
  rebind
- the `testdata` niwa stand-in printing a `niwa.dispatch/v1` document when
  passed `--json`

### Phase 3: Liveness in the cap path

Make `lib_parked` and `lib_worker_finished` use the library, add liveness to
`coord/pick.json`, store fallback identities, and open steps in `pick-facts.sh`
and `deferral-check.sh`. Flip the `pick-facts_test.sh` case that says a topic
with no job seen counts as active: with a good listing that lacks the worker it
now reads gone, and with a failed listing it stays active as unknown.
`lib_parked` keeps its own `gh pr view` reads for parked and merged until Phase
5 replaces them.

Deliverables:
- `state-common.sh`, `pick-facts.sh`, `deferral-check.sh` and their tests,
  including the two-topics-sharing-40-characters cases

### Phase 4: The other readers

Move the remaining callers onto the library: `reconcile-check.sh` host and
teardown kinds (and its `NIWA` override), `handover-classify.sh`,
`teardown-handoff.sh`, `teardown-pass.sh`, `teardown-inventory.sh`,
`state-holding.sh` retire, `rebrief-record.sh` and `off-path-facts.sh`. Remove `rd_slug` and the
teardown regex. Add the agreement test: one listing and one holding, every
reader gives the same liveness.

Deliverables:
- the scripts above and their tests
- a cross-reader agreement test

### Phase 5: The GitHub refresh

Add `wj_pr_refresh`, have `lib_parked` take parked and merged from it, write
drift and entries from `pick-facts.sh`, and mark stale values instead of
exiting; mark `merged-outside`, and `closed` with a gone worker, `route: off-path`. Extend `testdata/gh` to answer `gh pr list --state open` per
repository, with forks, conflicts, merges and a sleep mode.

Deliverables:
- `worker-join.sh` (`wj_pr_refresh`), `state-common.sh`, `pick-facts.sh`
- `testdata/gh`
- tests for link, replace, merged-outside, closed, conflict, stale, no-branch
  and no-drift, the off-path route mark, the call-count and budget test, and a first-step test that
  `state-write.sh` takes a drift write during the `pick_facts` visit

### Phase 6: The table and the report lookup

Render the new fields and orphans in `progress-view.sh` and `pick-slice.jq`,
and tell the manager in `references/loop.md` to name a message report's unit
with `state-holding.sh --by-session`.

Deliverables:
- `progress-view.sh`, `pick-slice.jq`, their tests
- `skills/coordinate/references/loop.md`

### Phase 7: Spent legs and the re-dispatch topic

Widen `leg_spent_early` and `--releg` to a live worker with a linked pull
request (Decision 7), and take the dispatch topic from the sealed dispatch check
(Decision 8). Both are independent of the refresh; the re-leg needs
`wj_liveness`.

Deliverables:
- `dispatch-worker.sh`, `reconcile-report.sh` and their tests

### Sequencing with the wait-state work

A parallel change to the coordinate wait state lands first and also edits
`state-common.sh`, `board-record.sh`, `coordinate.compat.json` and the
structure-test lists. This design touches no template, so it changes neither
`coordinate.compat.json` nor those lists. Its `state-common.sh` edits are
confined to `lib_parked` and `lib_worker_finished`, so they rebase over that
change with little conflict.

### Related work outside this design

- A unit scoped alone whose scoping pull request merges last (shirabe#2755)
  needs a new template route from `scoping` to its execution, which R14 keeps
  out of this change; it belongs to its own change to the coordinate template.
- Retiring a stalled `/execute` batch under `--koto-leg` (shirabe#2759) is
  fixed in `/execute`: a leg resolves only on the run's own final result.
  Decision 7 covers legs already spent that way.
- koto writes a refused `koto init` (`origin-mismatch`) onto a leg already bound
  to a live session, and `koto session import` refuses a scope session that
  has critic child sessions (`import_source_has_children`), so a fresh worker
  can't take over a topic scoped in another instance. Both are koto's to fix;
  Decision 7 gives the record a route in the meantime.

## Security Considerations

The design adds no permission, dependency or binary: it calls the niwa, gh, koto
and claude binaries the skill already calls, found through the same overrides.
What changes is that more outside data reaches the record and the cap.

**Listing and GitHub values are untrusted.** A worker can edit files inside its
own instance, which may include its authority record, so a listing row could
claim another holding's `dispatch_id` or instance name. Every identity field is
checked against a fixed shape before it's stored (a UUID, the instance and
session name patterns, the harness-id pattern, an absolute path with no
newline or control character), and a value that fails is dropped. Stored values
are compared only as data, through `jq --arg`, never put into a regex, a
command line or `eval`. The top-level `dispatch_id`, which comes from niwa's
session mapping outside the instance, is checked first. A spoofed row can only
make a worker read live or *ambiguous*, which keeps a slot: the worst it can do
is the stall this feature reduces. Two rules keep a planted row from becoming
a kept identity: two or more rows pairing with one identity read *ambiguous*,
and the topic fallback stores a row's identity only when the row has a
top-level `dispatch_id` and `session_name` from niwa's mapping and no parent
field naming another session; otherwise the holding reads live and nothing is
stored. Every value shown to the manager or a person (session names, branch
names, pull request URLs, orphan rows) passes the same shape check with a
length cap before it reaches `coord/pick.json`, and the table escapes cells as
`progress-view.sh` already does. A kept `workspace_root` is compared with the
manager's own root and is never used as a working directory unless it is that
root; any other root reads *workspace-unreadable*. Orphans come from parent
fields a worker may be able to edit, so they are display only: they never
change the count, a record cell or a teardown.

**Adoption can't take a pull request the run doesn't own.** The refresh adopts
only what `holding-link.sh` would: a pull request in one of the run's
repositories, not from a fork (`isCrossRepository`), whose head is the holding's
branch, and not linked by another holding. More than one candidate is a
conflict, never an adoption. Each open listing is read per repository, so a
candidate's base repository is the one the holding names. The list call passes
`--limit 1000`, and a list that comes back full, or a read that fails, is late,
or isn't a JSON array, makes its holdings *stale*, so a truncated list can't
fake "exactly one other open". The adopted head is kept as the pushed head, as
`holding-link.sh` keeps it; it isn't required to equal the verified head,
because a pull request opened before the first report has no verified head yet.
The write goes through `state-write.sh`'s provenance and visibility checks, and
the land step still re-reads the pull request and checks its head before it
merges.

**Gone is the dangerous answer, so it needs a good read.** A false *gone* would
free a slot, letting the manager dispatch past its cap or let teardown proceed
on a live worker. Gone needs a listing that exited zero, printed a JSON array
within its deadline, and has no row pairing with the holding. Teardown needs
more: gone, the kept instance's directory absent on disk, and no unfinished
Claude job paired with the holding, so a listing that drops a live worker can't
by itself lead to teardown and lost work. Anything that makes niwa or GitHub
unreadable stops new dispatches instead, which is intended. The step cache is a
fresh `mktemp -d` directory (mode 0700) per script run, removed on exit, so no
earlier listing is ever reused.

The trust boundary is the user account. Workers run as the same user as the
manager and as each other, and `niwa list` reads instance state from disk, so a
worker that tampers with a sibling's instance files or with the workspace can
make that sibling drop out of the listing. That reads as gone for the sibling:
its slot frees and the manager may dispatch one unit more than its cap until the
next good read, but teardown still refuses while the instance directory or a
paired job remains. The same window opens without any tampering while niwa
recovers a removal, since the instance is briefly renamed to a tombstone. Both
are accepted: the cost is one extra unit's worth of parallel work, not a lost
worker.

**Data stays in the manager's session.** The kept identity (session id, instance
name, workspace path) sits in the manager's koto session beside values of the
same kind it already keeps. Drift entries use the `entry` kind, which is never
posted outside the session, and the table shows session names and liveness, not
paths or session ids. Telemetry is unchanged.

## Consequences

### Positive

- A worker removed with niwa frees its slot on the manager's next step, with
  nobody touching the record.
- Two topics that share any prefix are told apart everywhere, because no join
  uses the topic once an identity is kept.
- Every reader of liveness agrees, because they share one function and one
  listing per step, and three copies of the slug rule become one.
- The pull request reads per step go down: one list per repository replaces one
  view per linked row.
- A failed GitHub read no longer stops `pick_facts`; the table shows *stale*
  instead.

### Negative

- `pick_facts` now waits on niwa and GitHub, up to the 20-second budget when
  both are slow.
- While niwa or GitHub can't be read, the manager dispatches nothing into a slot
  it can't prove free.
- The report lookup relies on the manager calling `state-holding.sh
  --by-session`; the gate itself still checks only the topic it is given.
- A worker whose instance is listed but whose session has ended still reads
  live; that is the teardown work's concern.
- `pick-facts.sh` gains record writes on drift, which a check script didn't make
  before.

### Mitigations

- Both budget values can be set per run and in tests; the normal cost is about
  a quarter of a second for niwa and about a second per repository for GitHub.
- The table names the failing read and its reason, so a person can fix it; a
  read that recovers frees the slot on the next step.
- The progress table shows each row's session name, so a report named for the
  wrong unit is visible, and moving the check into the gate is left for a later
  change that may touch the template.
- Drift writes go through `state-holding.sh` and `state-write.sh` with the same
  checks `holding-link.sh` uses, and happen only when GitHub disagrees with the
  record.
