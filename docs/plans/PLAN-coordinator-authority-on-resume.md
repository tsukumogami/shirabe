---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-coordinator-authority-on-resume.md
milestone: "Coordinator authority on resume"
step_count: 6
---

# PLAN: Coordinator authority on resume

## Status

Active

## Scope Summary

The coordinate skill already reads its authority fresh at each merge, close
and release: shirabe#2806 landed that per-step read through `posture-read.sh`,
in both directions, with the fallback to the settings reading when niwa's
answer isn't usable, and shirabe#2810 took the niwa lookup out of
`merge-exec.sh`. This plan builds only what main still lacks.
`posture-read.sh` learns the answer's gate operations and held-since times,
so a step the gate table denies is handed over naming the table before it's
tried. A new `authority-refresh.sh` records every read the run makes into a
baseline, `coord/authority_read.json`, and an append-only
`record/authority.jsonl` dated with niwa's own times, and the progress view
shows it. A resume passes through a new `resume_read` state that reads once.
`need-check.sh` routes held steps from the baseline, and `dispatch-worker.sh`
reads fresh before a dispatch that passes authority. No new reader is added:
every read goes through `posture-read.sh`'s lookup.

The plan lands as one pull request. niwa#1020 (the in-place authority
change, its retask, the since-when times and the gate operations under each
point) and niwa#1004 have landed. Every step is tested against a test double
of `niwa authority check`, so no step needs a live niwa change to show its
behaviour.

## Decomposition Strategy

Reader first, then the places that use it. Step 1 widens the one reader so
every later step has the gate operations and held-since times in the detail
it already writes, and closes the gate-table gap on the steps that read
today. Step 2 adds the writer that records those reads, which steps 3, 4 and
5 each rely on: the resume read records through it, routing reads the
baseline it keeps, and the dispatch read records through it. Steps 3, 4 and 5
don't depend on each other. Step 6 brings the skill's prose in line. Each
step adds the skill's script cases for what it adds.

## Steps

### Step 1: a step the gate table denies is handed over naming the table, and the read carries held-since times

**Goal**: `posture-read.sh` reads the gate operations and since-when members
niwa's answer now carries. A merge, close or release whose gate operation
the answer marks refused, or whose answer says `gate_table: unreadable`, reads
`deny` with source `gate-table`, ahead of the grant's own answer, and is
handed over naming the table without the command running. The merge
hand-off carries the read's `why` and `source`. The detail's `grant_check`
carries the held-since times the later steps record.

**Acceptance Criteria**:
- [ ] With the double holding `merge-pr` and its `merge-pr` point listing
  `pr-merge` as `refused: true` with a `source` and `reason`,
  `posture-read.sh --no-seal` prints `merge:deny`, the detail's merge step
  has source `gate-table` and a `why` naming `pr-merge` and the table entry,
  and the land check prints `deny <pr> <sha>` with the merge command never
  invoked.
- [ ] The merge-order block `merge-order-entry.sh` words for that merge names
  the gate table and the table entry; for a merge held by the grant it names
  what the grant holds and `needs merge-pr`; for one held by a deny rule it
  names the rule.
- [ ] With the double's `close-issue` point listing `issue-close` refused and
  `pr-close` not, `--operation issue-close` prints `close:deny` naming the
  deny, `--operation pr-close` prints the grant's `close:permit`, and the
  read without `--operation` prints `close:permit` with `issue-close` listed
  in `grant_check.gate_denies`.
- [ ] An answer with `gate_table: unreadable` reads `deny` with source
  `gate-table` for merge, close and release.
- [ ] A held authority's `since` and `since_at_or_before`, and the level's
  `level_since` and `level_since_at_or_before`, appear in the detail's
  `grant_check.held` and beside `level`; `grant_check.grant` is still the
  list of names.
- [ ] An answer whose `since` isn't an RFC 3339 time, whose `refused` isn't a
  boolean, or whose `gate_table` is outside niwa's set is a failed lookup:
  every step reads the settings reading and the detail carries `grant lookup
  skipped: niwa error`.
- [ ] A search over `skills/coordinate/` finds `niwa authority` run only by
  `posture-read.sh` and `state-stored-set.sh`, and no file that opens niwa's
  own record file, `.niwa/authority.json`.
- [ ] The existing posture-read, land-check, land-merge and board-lib suites
  pass.

**Check**: Run `scripts/check-skill.sh --changed coordinate` and see the
gate-table merge, partial close, unreadable table and malformed-member cases
pass; quote the merge-order block the gate-table case prints and the
double's log showing no `gh pr merge` call.

**Dependencies**: None

**Files**: `skills/coordinate/scripts/posture-read.sh`,
`skills/coordinate/scripts/posture-read_test.sh`,
`skills/coordinate/scripts/land-check.sh`,
`skills/coordinate/scripts/land-check_test.sh`,
`skills/coordinate/scripts/merge-order-entry.sh`,
`skills/coordinate/scripts/coordinate-report_test.sh`,
`skills/coordinate/koto-templates/coordinate.md`,
`skills/coordinate/koto-templates/coordinate.compat.json`

### Step 2: every read is recorded with niwa's held-since times, and the progress view shows them

**Goal**: A new `authority-refresh.sh` keeps the baseline
`coord/authority_read.json` and appends `start`, `gained`, `lost`, `moved`
and `unreadable` entries to a new record section, `record/authority.jsonl`,
from every read the run makes: the start read (recorded on the start's
reconcile pass, once the record is found), the land check's and the land
step's reads, and the close and release reads. Recording a read another
script made costs no read. The progress view prints what the run holds and
since when, and says when the latest read failed. `need-check.sh`'s fresh
read at each reserved step, which main gained after this plan was written, is
recorded in Step 4, not here.

**Acceptance Criteria**:
- [ ] After a start whose double answer holds `close-issue` and `merge-pr`
  at level `supervised`, `record/authority.jsonl` holds one `start` entry
  per authority and one for the level, each with the double's `since` or
  `level_since`, and `coord/authority_read.json` holds that read as
  `accepted`.
- [ ] A recorded read that adds `cut-release` appends one `gained` entry
  carrying the double's `since`, not the read's time; one that drops
  `merge-pr` appends one `lost` entry with only `read_at`; one that moves the
  level appends one `moved` entry with `level_since`; one with a newer
  `since` for a held authority appends one `gained`; a read that matches the
  baseline appends nothing.
- [ ] A failed lookup appends one `unreadable` entry naming how it failed,
  a second failure in a row appends none, `accepted` is unchanged, and
  `latest` reads `failed`.
- [ ] A well-formed answer that isn't `bound`, or a lookup that never ran,
  appends nothing.
- [ ] `authority-refresh.sh --from-detail` makes no `niwa authority check`
  call, counted by the double; a merge still makes two calls in all and a
  close one.
- [ ] `progress-view.sh --session` prints an `Authority:` line per held
  authority and one for the level with the baseline's held-since time,
  "or earlier" for an at-or-before time and `unknown` for a missing one, and
  an `Authority: latest read failed` line naming the failure when `latest`
  failed.
- [ ] `record/authority.jsonl` is written only by `authority-refresh.sh`: a
  record write from any other writer that changes it is refused, and a
  takeover's successor carries it.

**Check**: Run `scripts/check-skill.sh --changed coordinate` and see the
start, gained, lost, moved, newer-since, unreadable and no-change cases
pass; quote the entries the gained case writes and the `Authority:` lines
the progress view prints for it.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/authority-refresh.sh`,
`skills/coordinate/scripts/authority-refresh_test.sh`,
`skills/coordinate/scripts/state-write-core.sh`,
`skills/coordinate/scripts/state-read.sh`,
`skills/coordinate/scripts/state-write_test.sh`,
`skills/coordinate/scripts/reconcile-pass.sh`,
`skills/coordinate/scripts/reconcile-pass_test.sh`,
`skills/coordinate/scripts/land-check.sh`,
`skills/coordinate/scripts/land-merge.sh`,
`skills/coordinate/scripts/land-merge_test.sh`,
`skills/coordinate/scripts/progress-view.sh`,
`skills/coordinate/scripts/progress-view_test.sh`,
`skills/coordinate/koto-templates/coordinate.md`

### Step 3: every resume reads once and records it

**Goal**: A new `resume_read` state sits between `wait` and every handler.
Each `wait` event edge targets it, carrying the event as `resume_event` and
the event's `unit`; its action runs `authority-refresh.sh --session S`, which
makes one read and records it; its edges route to the handler each event
reaches today, with the same conditions and gates. The run's place is
unchanged across a resume. The new state changes the template's structure, so
`coordinate.compat.json` takes a new fingerprint at a raised `compat` and a
re-recorded `gate_scripts` digest (`scripts/check-template-compat.sh --print`),
and `check-template-compat.sh --base-table` against main's table passes.

**Acceptance Criteria**:
- [ ] Every edge of `wait` targets `resume_read`, and for every `wait` edge
  `resume_read` has one edge to that edge's old target with the same
  conditions, gates and a `resume_event` match; the template structure test
  fails if one is missing.
- [ ] A resume (a `report` event) with no change in the double makes one
  `niwa authority check` call and appends no authority entry, and the run
  reaches the report handler as before.
- [ ] A resume after the double gains `merge-pr` appends one `gained` entry
  with the double's `since`, and the next merge the run reaches is taken.
- [ ] A `report` event whose text says the manager gained `merge-pr`, with
  no change in the double, appends no entry and leaves the next merge with
  a person.
- [ ] A `failure` event with an empty `unit` doesn't reach the `failure`
  handler's unit edge from `resume_read`, as it doesn't from `wait` today.
- [ ] The run's units, legs, record rows and review rounds read the same
  before and after a resume; only the baseline and authority entries
  changed.
- [ ] An idle tick at `wait` makes no read.

**Check**: Run `scripts/check-skill.sh --changed coordinate` and see the
edge-set, no-change, gain, forged-message and place-kept cases pass; quote
the double's call count for the no-change resume.

**Dependencies**: Step 2

**Files**: `skills/coordinate/koto-templates/coordinate.md`,
`skills/coordinate/koto-templates/coordinate.compat.json`,
`skills/coordinate/scripts/coordinate-template-structure_engine_test.sh`,
`skills/coordinate/scripts/authority-resume_engine_test.sh`

### Step 4: a held step is routed from the latest read, and a run with no baseline says so

**Goal**: `need-check.sh` records the fresh read it already makes at each
reserved step (`posture-read.sh --no-seal --detail`, under
`NEED_POSTURE_SECONDS`) with `authority-refresh.sh --from-detail`, so the
close and release reads that main moved into `surface_check` reach
`record/authority.jsonl` at no extra read. When that fresh read fails, times
out or leaves no detail, it routes from `coord/authority_read.json` instead
of the start read in `coord/posture.json`. A step the run can't take goes to
the dispatcher when the latest read is `bound`, by the `reports-to` row or
to a person naming the failed or skipped lookup when it didn't answer, and to
a person when the answer isn't `bound`. A run in flight with no baseline
routes the step to a person and names the missing baseline.

**Acceptance Criteria**:
- [ ] A reserved close whose fresh read in the double holds `close-issue`
  appends the read to `record/authority.jsonl` through `authority-refresh.sh
  --from-detail` (a `gained` entry when the baseline lacked it, none when it
  matches), and the double counts one `niwa authority check` call for the
  whole step.
- [ ] With the fresh read failing and a baseline whose `latest` is `bound`
  and whose `accepted` names a parent instance, a reserved merge is routed
  to that dispatcher, while `coord/posture.json` still holds a start read
  that wasn't bound.
- [ ] With `latest` failed, the step goes to the `reports-to` row's name
  when the record has one, else to a person with "(the grant lookup
  failed)" in the cell.
- [ ] With `latest` answered and not `bound`, the step is reserved for a
  person, as a root coordinator's.
- [ ] With no `coord/authority_read.json`, the step is reserved for a
  person and the cell says no authority baseline is recorded yet.
- [ ] A teardown, a forced transition and a host change stay reserved for a
  person, as today.

**Check**: Run `scripts/check-skill.sh --changed coordinate` and see the
recorded-fresh-read, bound, failed, not-bound and missing-baseline cases
pass; quote the cell each one prints and the call count for the recorded
read.

**Dependencies**: Step 2

**Files**: `skills/coordinate/scripts/need-check.sh`,
`skills/coordinate/scripts/need-check_test.sh`,
`skills/coordinate/scripts/authority-refresh.sh` (header: name
`need-check.sh` as the close and release reads' recorder)

### Step 5: a dispatch passes only the authority a fresh read shows

**Goal**: `dispatch-worker.sh` makes one read through `posture-read.sh
--no-seal --detail` before any dispatch whose `grant` is a non-empty list or
`own`, and records it with `authority-refresh.sh --from-detail`. `own`
resolves from that read, not the stored start read. A named authority a
`bound` read doesn't show, or any authority on a failed read, is refused
before launch. A dispatch with no grant reads nothing.

**Acceptance Criteria**:
- [ ] A successor dispatched with `grant: own` after the double gained
  `merge-pr` is launched with `--grant merge-pr`, while
  `coord/posture.json` still lacks it, and the worker's own `niwa authority
  check` in the double shows `merge-pr` held.
- [ ] A successor dispatched with `grant: own` after the double lost
  `merge-pr` is launched without it, and the double's dispatch doesn't exit
  11.
- [ ] A dispatch naming `merge-pr` under a `bound` read that doesn't hold it
  is refused before launch, naming `merge-pr`, with nothing written.
- [ ] A dispatch passing `own` or a named grant while the double times out
  is refused before launch, naming the failed read; the read is recorded as
  `unreadable`.
- [ ] A dispatch passing no authority makes no `niwa authority check` call,
  and one passing authority makes exactly one.
- [ ] `dispatch-worker.sh` no longer reads `coord/posture.json`, and its
  comment that niwa never changes a running session's grant is gone.

**Check**: Run `scripts/check-skill.sh --changed coordinate` and see the
gained, lost, named-not-held, failed-read and no-grant cases pass; quote the
launch arguments the gained case passes.

**Dependencies**: Step 2

**Files**: `skills/coordinate/scripts/dispatch-worker.sh`,
`skills/coordinate/scripts/dispatch-worker_test.sh`,
`skills/coordinate/references/brief-template.md`

### Step 6: the skill's prose describes the resume read, the gate-table deny and the record

**Goal**: The skill's own documents say what the run now does: it reads on
every resume (through `resume_read`), names a gate-table deny before a step,
records what it holds and since when, routes a held step from the baseline
`coord/authority_read.json`, reads fresh before an authority-passing dispatch
(`dispatch-worker.sh`, recorded with `authority-refresh.sh --from-detail`),
and falls back to the settings reading on an unreadable read while saying so.

**Acceptance Criteria**:
- [ ] `references/state-keys.md` documents `coord/authority_read.json`,
  `record/authority.jsonl` with each entry kind, and `resume_event` and
  `resume_unit`, and names `authority-refresh.sh` as the entries' only
  writer, with `resume_read` in `coordinate.md`, `reconcile-pass.sh`,
  `land-check.sh`, `land-merge.sh`, `need-check.sh` and `dispatch-worker.sh`
  as the callers that hand it a read.
- [ ] `references/loop.md`'s account of the wait says a resume passes
  through `resume_read`, which reads once, that an idle tick at `wait` reads
  nothing, and that the notice is never parsed.
- [ ] `SKILL.md` says a step the gate table denies is handed over naming the
  table, that a failed read falls back to the settings reading and shows in
  the progress view, and that a dispatch passing `own` or a named grant reads
  fresh first and is refused before launch on a failed read or on a named
  authority a bound read lacks.
- [ ] The prose says a dispatch with no grant, or a niwa without `--grant`,
  makes no fresh read and records no entry.
- [ ] `coordinate.md`'s dispatch directive says what the run does when
  `dispatch-worker.sh` refuses a dispatch for a failed read or for a named
  authority the read lacks. If that change moves the template's structure or
  its gate scripts digest, `coordinate.compat.json` is re-recorded and
  `scripts/check-template-compat.sh --base-table` against main's table holds.
- [ ] No document under `skills/coordinate/` still says `need-check.sh` or
  `dispatch-worker.sh` reads the grant from `coord/posture.json`, or that
  niwa never changes a running session's grant.
- [ ] A search of `skills/coordinate/` finds no table of grants, levels or
  deciders beyond the step-to-grant and step-to-operation mappings, and no
  instruction to read `.niwa/authority.json`.

**Check**: Run `scripts/check-skill.sh --changed coordinate` and see it
pass (or, if it hits its time limit with every suite run and none failing,
take the hosted-of-record route). Quote the `rg` searches for
`coord/posture.json` and `never changes` under `skills/coordinate/references/`
and `SKILL.md` coming back with no hit about the grant. SKILL.md's "it never
changes it", about a successor's role, and `teardown-agent.md`'s "never
changes its exit code" are not about the grant.

**Dependencies**: Step 3, Step 4, Step 5

**Files**: `skills/coordinate/SKILL.md`,
`skills/coordinate/references/loop.md`,
`skills/coordinate/references/state-keys.md`,
`skills/coordinate/koto-templates/coordinate.md` (the dispatch directive only),
`skills/coordinate/koto-templates/coordinate.compat.json` (only if the
template change moves it)

## Implementation Sequence

Step 1 comes first and step 2 builds on it. Steps 3, 4 and 5 each need only
step 2 and can run in any order. Step 6 comes last.
