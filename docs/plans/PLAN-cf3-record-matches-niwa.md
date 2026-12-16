---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-cf3-record-matches-niwa.md
milestone: "The coordinator's record matches niwa and GitHub"
step_count: 8
---

# PLAN: The coordinator's record matches niwa and GitHub

## Status

Active

## Scope Summary

The coordinate skill's scripts keep each worker's niwa identity beside its
holding and pair holdings with workers through one sourced library,
`worker-join.sh`. It reads niwa once per workspace root per script run under a
shared budget and answers live, gone or unknown, so a worker removed with niwa
frees its cap slot and two topics with a long shared prefix are told apart. At
`pick_facts` the same library refreshes each holding's branch and pull request
from GitHub, writes the record only on drift, and marks a unit whose pull
request ended outside the run for the existing off-path exit rather than closing
it itself.

The plan also gives the record a route when a holding's leg resolved for a
reason other than the worker's result (a refused `koto init`, a retired
`/execute` batch), and fixes a redispatch from `failure` that checked the brief
against the previous pick's topic (shirabe#2756). Some related work stays
outside it. A unit scoped alone whose scoping pull request merges last
(shirabe#2755) needs a new template route and belongs to its own change to the
coordinate template. The `/execute` fix that stops a retired batch resolving its
leg is shirabe#2759 itself; step 7 covers legs already spent that way. koto's
refusal written onto a leg already bound to a live session, and its import
refusal for a scope session with critic children, belong in koto.

No coordinate template, `coordinate.compat.json` or structure-test list changes.
The parallel wait-state change, which lands first, also edits `state-common.sh`;
this plan's edits there stay in `lib_parked` and `lib_worker_finished`.

## Decomposition Strategy

Walking skeleton. Step 1 dispatches one unit through the niwa stand-in, keeps
the identity niwa returns on its holding, and has `pick_facts` and the dispatch
check read the listing through the new library: when the worker leaves the
listing its slot frees, and when the listing can't be read the slot stays taken.
Step 2 widens the pairing (topic fallback, text capture, message path, rebind).
Later steps move finished-job pairing and the remaining readers onto the
library, add the GitHub refresh and its off-path routing, render the result,
re-leg a spent leg whose worker is live, and fix the redispatch topic.

## Steps

### Step 1: a worker removed with niwa frees its cap slot at the next pick_facts

**Goal**: The leg-path dispatch takes the worker's identity from `niwa dispatch --detach --json` and keeps it on the holding. `pick_facts` and `deferral-check` read `niwa list --json` once each, through the new sourced library `worker-join.sh`, and count the holding active only while its worker reads live or unknown. The skeleton crosses dispatch, record, listing read and cap count, and it runs on one unit dispatched against the testdata niwa stand-in.

**Acceptance Criteria**:

- [ ] When one unit is dispatched on the leg path through `dispatch-worker.sh` with the niwa stand-in printing a `niwa.dispatch/v1` document for `--json`, `state-holding.sh --read` prints that holding's `identity` with the worker's `dispatch_id`, `instance_name`, `session_name`, `session_id` and `workspace_root`. The leg key's `harness_id` and `dispatch_id` keep being updated the way they are today.
- [ ] If the stand-in's JSON document has an identity field that fails its shape check (a non-UUID `dispatch_id`, a session name that isn't `<slug>-<8hex>`, a relative `workspace_root` or one with a newline), `--read` prints the identity without that field and keeps the others. `state-holding.sh --identity` given `{}` prints an empty identity and leaves every other cell of the row unchanged.
- [ ] With the dispatched worker's row in a good listing, `pick-facts.sh` writes `coord/pick.json` with that holding at `liveness: "live"`, and `active` includes it.
- [ ] When the listing exits zero and prints a JSON array with no row pairing with the holding, `coord/pick.json` shows the holding at `liveness: "gone"`, and `active` is one lower than in the live run. There is no retire, no record write and no message to the worker.
- [ ] When the listing exits non-zero, sleeps past `COORD_READ_DEADLINE`, or prints something other than a JSON array, the holding reads `liveness: "unknown"` with `reason` set to `listing-failed`, `listing-timeout` or `listing-invalid`, and `active` matches the live run. With `COORD_READ_BUDGET` used up before the read, it reads `listing-timeout`, and the stand-in's call log shows no `list` call.
- [ ] The `pick-facts_test.sh` case "a topic with no job seen on this host still counts as active" splits in two. With a good listing that lacks the worker, the holding reads gone and leaves `active`. With a failed listing, it stays active as unknown. Each `pick-facts.sh` run shows exactly one `list --json` call per workspace root in the stand-in's log.
- [ ] For each of the live, gone and failed listings, `deferral-check.sh` writes `coord/dispatch_check.json` with the same `active` count that `pick-facts.sh` put in `coord/pick.json`.
- [ ] The skeleton case in `pick-facts_test.sh`, "skeleton: a worker removed with niwa frees its slot", runs on one input. It dispatches one unit through `dispatch-worker.sh` on the leg path with `--json` against the niwa stand-in. It then runs `pick-facts.sh` and `deferral-check.sh` against three listings. With the worker listed, the holding reads live and is counted in `active`. With the worker missing, it reads gone and `active` is one lower. With a failing listing, it reads unknown with reason `listing-failed` and `active` is unchanged. For each listing, `coord/dispatch_check.json` has the same `active` as `coord/pick.json`.

**Check**: Run `bash skills/coordinate/scripts/pick-facts_test.sh` from the repo root. It uses only the `testdata` stand-ins, with `NIWA` pointed at the niwa stand-in, and needs no network. It must exit with status 0, and its output must include the pass line for "skeleton: a worker removed with niwa frees its slot", which the report quotes.

**Dependencies**: None

**Files**: `skills/coordinate/scripts/worker-join.sh`, `skills/coordinate/scripts/worker-join_test.sh`, `skills/coordinate/scripts/dispatch-common.sh`, `skills/coordinate/scripts/reconcile-deps.sh`, `skills/coordinate/scripts/dispatch-worker.sh`, `skills/coordinate/scripts/dispatch-worker_test.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/state-holding_test.sh`, `skills/coordinate/scripts/state-write.sh`, `skills/coordinate/scripts/state-write-core.sh`, `skills/coordinate/scripts/state-common.sh`, `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/pick-facts_test.sh`, `skills/coordinate/scripts/deferral-check.sh`, `skills/coordinate/scripts/deferral-check_test.sh`, `skills/coordinate/scripts/testdata/`

### Step 2: two topics sharing 40 characters each pair with their own worker, on every return path

**Goal**: A holding with no kept identity pairs only with a listing row whose session name, or instance name after the `+`, is its full reduced topic plus `-` and eight lowercase hex digits, and reads unknown with reason *ambiguous* when more than one row matches. Every way a holding gets a worker keeps or replaces its identity: the leg path, the message return path, a rebind, and an older niwa without `--json`, where one listing read on the exact `session name:` value fills in the rest. A fallback holding with exactly one safe match has that row's identity stored at pick time. Two or more rows pairing with one identity read *ambiguous*. The "already live" check before a launch and the settle after it ask worker-join's liveness instead of taking `dc_find_session`'s first match.

Step 1 already gave `wj_liveness` the full-topic match and the *ambiguous* answer for a holding with no kept identity, so this step adds what it left out: storing the identity of a unique safe match, *ambiguous* for a kept identity two rows pair with, and the identity on every return path. Any script that newly reads liveness here opens the step first with `wj_open <dir>` in its main shell; called before that, `wj_listing` and `wj_liveness` answer `listing-failed` without running niwa.

**Acceptance Criteria**:

- [ ] With the niwa stand-in listing live workers for two holdings whose topics share their first 40 characters and differ after, and neither holding has a kept identity, `coord/pick.json` shows each holding live with its own session name, and both holdings count as active.
- [ ] A holding with no kept identity and two listing rows matching its full topic shows liveness `unknown` with reason `ambiguous` in `coord/pick.json`, still counts as active, and has no identity stored afterwards.
- [ ] A holding with no kept identity and exactly one matching row that carries a top-level `dispatch_id` and `session_name` and no parent field naming another session reads live, and `state-holding.sh --read` then prints that row's `dispatch_id` and `session_name` under `identity`. The same row with a parent field naming a different session, or without a top-level `dispatch_id`, also reads live, but no identity is printed afterwards.
- [ ] A holding with a kept identity and two listing rows pairing with it (by `dispatch_id`, `authority.dispatch_id` or `name`) shows liveness `unknown` with reason `ambiguous`.
- [ ] Against a niwa stand-in whose `dispatch --help` doesn't list `--json`, a leg-path dispatch keeps the harness id from `Dispatched session` and the session name from the `session name:` line. The `dispatch_id` and `instance_name` come from the listing row with exactly that session name, not from a row matching only the topic prefix. A value the stand-in doesn't provide is missing from `identity`, with no empty string stored in its place.
- [ ] A confirmed dispatch on the message return path, with `--json` and with the text fallback, leaves the holding with the same five identity values as a leg-path dispatch. A rebind of that holding replaces the kept `dispatch_id`, `session_name` and `session_id` with the new worker's, and none of the old values remain.
- [ ] When another holding's worker shares its first 40 characters with the topic being dispatched, `dispatch-worker.sh` launches the new worker and doesn't report it as already live. When the listing has two rows pairing with the topic, it refuses to launch and reports the topic as ambiguous. After the launch, the settle records the new worker's row, not the earlier sibling's.
- [ ] `pick-facts.sh` and `deferral-check.sh` run against one stand-in listing give the same active count for the shared-prefix and ambiguous cases.

**Check**: Run `bash skills/coordinate/scripts/dispatch-worker_test.sh`, `bash skills/coordinate/scripts/pick-facts_test.sh` and `bash skills/coordinate/scripts/worker-join_test.sh` from the repository root, using only the `testdata` stand-ins for niwa, gh and claude: no network and nothing downloaded and run. In the output, the shared-40-character case should show each holding's own session name in `coord/pick.json`, the duplicate-match case should show `unknown` with reason `ambiguous`, and the rebind case should show the kept `dispatch_id` replaced by the new worker's. All three scripts exit 0.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/dispatch-worker.sh`, `skills/coordinate/scripts/dispatch-worker_test.sh`, `skills/coordinate/scripts/worker-join.sh`, `skills/coordinate/scripts/worker-join_test.sh`, `skills/coordinate/scripts/dispatch-common.sh`, `skills/coordinate/scripts/state-common.sh`, `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/pick-facts_test.sh`, `skills/coordinate/scripts/deferral-check.sh`, `skills/coordinate/scripts/deferral-check_test.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/testdata/`

### Step 3: a holding whose paired Claude job finished reads stopped and leaves the cap count

**Goal**: A holding is stopped when the Claude jobs on this host that pair with it are all finished and at least one was seen, and pairing goes by the holding's worker, not by a topic-prefix grep. worker-join.sh gains `wj_jobs_finished <holding-json>`: 0 finished, 1 not, 2 a failed read. A job pairs when its state file's `.name` equals the kept `session_name` or its `.sessionId` equals the kept `session_id`; a holding with no kept identity (or one holding neither value) falls back to the full-topic match (`<reduced topic>-<8 hex>`, niwa's 40-character slug cut included), and more than one distinct session name among those matches counts as not finished. `lib_parked` asks `wj_jobs_finished` for the `stopped` mark in place of `dc_topic_stopped`, and active means not parked, not merged, not stopped and not gone. `lib_worker_finished` (the merged-and-finished set at handover) counts a gone worker as finished and pairs message-path jobs the same way; a leg-bound row keeps its leg-disposition read.

Step 2 left every return path keeping `session_name` and `session_id` beside the holding (the `--json` document, the text fallback, the message path and a handover's replacement), and `lib_parked` already opens the step and reads each holding's liveness with the other holdings' identities passed as claimed. This step reuses that open step and adds no second listing read. A sibling identity that holds only a session name claims no listing row (claims need a dispatch id or instance name); job pairing by kept session name does not depend on that.

**Acceptance Criteria**:

- [ ] A holding whose kept `session_name` names a job whose state reads `done`, `stopped` or `failed`, and no unfinished job pairs with it, shows `stopped: true` in `coord/pick.json` and leaves the active count; the same holding with a `working` job is not stopped and counts active.
- [ ] Pairing by the kept identity ignores a finished job whose name only shares the topic's slug prefix: two holdings whose topics share their first 40 characters, each with its own kept `session_name`, are stopped or not by their own job alone.
- [ ] A job paired by its `.sessionId` equal to the kept `session_id` (its `.name` differing) decides the holding's stopped mark.
- [ ] A holding with no kept identity pairs jobs by the full-topic match; when two finished jobs with different session names match, it is not stopped and still counts active.
- [ ] A failed read of Claude's agent listing (`claude agents --json --all` through the testdata stand-in) leaves the holding not stopped, never stopped.
- [ ] At handover, `lib_worker_finished` counts a message-path holding whose worker reads gone in niwa's listing as finished, and one whose paired job is finished as finished; a leg-bound row still reads its leg's disposition.
- [ ] `pick-facts.sh` and `deferral-check.sh` give the same active count for the stopped, shared-prefix and ambiguous cases above.

**Check**: Run `bash skills/coordinate/scripts/worker-join_test.sh`, `bash skills/coordinate/scripts/pick-facts_test.sh`, `bash skills/coordinate/scripts/deferral-check_test.sh` and `bash skills/coordinate/scripts/state-handover_test.sh` from the repository root, using only the `testdata` stand-ins for niwa, gh and claude: no network and nothing downloaded and run. All exit 0. If a gate script changes, re-record the coordinate template's `gate_scripts` digest with `scripts/check-template-compat.sh --print` at the same compat number when the exit meanings are unchanged.

**Dependencies**: Step 2

**Files**: `skills/coordinate/scripts/worker-join.sh`, `skills/coordinate/scripts/worker-join_test.sh`, `skills/coordinate/scripts/state-common.sh`, `skills/coordinate/scripts/dispatch-common.sh`, `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/pick-facts_test.sh`, `skills/coordinate/scripts/deferral-check.sh`, `skills/coordinate/scripts/deferral-check_test.sh`, `skills/coordinate/scripts/state-handover.sh`, `skills/coordinate/scripts/state-handover_test.sh`, `skills/coordinate/scripts/testdata/`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 4: reconcile, handover, teardown, retire, rebrief and the off-path check give the same liveness as the cap count

**Goal**: Every reader that decides whether a worker is still there asks worker-join.sh, the library the cap count already uses, instead of its own topic match. Today `reconcile-check.sh` decides its host and teardown kinds with `rd_slug` regexes and `dc_topic_stopped`, and `handover-classify.sh`, `teardown-inventory.sh`, `rebrief-record.sh` and `off-path-facts.sh` each call `dc_find_session` on the topic. After this step:

- `reconcile-check.sh` host and teardown kinds call `wj_liveness` and `wj_jobs_finished` on the unit's holding, and read niwa through `NIWA` like the other scripts.
- `handover-classify.sh` maps live to live, unknown to pending (keeping its existing re-read after `NIWA_REREAD_SECONDS`), and gone to missing.
- `teardown-handoff.sh`, `teardown-pass.sh` and `teardown-inventory.sh` refuse removed mode while the worker reads live or unknown, and proceed only on gone with the kept instance's directory absent on disk and no unfinished Claude job paired with the holding (`wj_jobs_finished` 2 refuses). The instance-path regex is replaced by the kept `instance_name`, or the full-topic fallback when there is none. The teardown pass's own sequence is unchanged; only its liveness read moves.
- `state-holding.sh`'s dispatch-failed retire and `rebrief-record.sh`'s worker-gone check use `wj_liveness`; a listing that can't be read refuses rather than reading gone.
- `off-path-facts.sh` reads the instance through `wj_liveness`: live is present, gone is gone, unknown is its existing can't-read refusal.
- `rd_slug`, `dc_topic_stopped` and the teardown instance regex are removed once nothing calls them, with their doc lines.

Each script that newly reads liveness opens the step with `wj_open <dir>` in its main shell. Step 3 left `wj_jobs_finished <holding-json>` (0 finished, 1 not, 2 failed read), `lib_worker_finished` and `lib_parked` on the library; this step adds no new pairing rule.

**Acceptance Criteria**:

- [ ] An agreement test (in `worker-join_test.sh` or its own `_test.sh`) runs one stand-in listing and one holding through `pick-facts.sh`, `reconcile-check.sh`, `handover-classify.sh`, `off-path-facts.sh` and the teardown inventory, for a live, a gone and an unreadable listing, and each reader's answer maps to the same liveness.
- [ ] For a holding whose kept `session_name` names a finished job while another holding sharing its first 40 topic characters has a working job, `reconcile-check.sh`, `pick-facts.sh` and the handover all read the first stopped and the second live.
- [ ] A holding with no kept identity whose topic matches two workers' finished jobs reads not stopped in `reconcile-check.sh`, as in `pick-facts.sh`.
- [ ] `handover-classify.sh` prints live, pending or missing for a live, unknown or gone worker, and an unknown read is re-read once before it answers pending.
- [ ] `teardown-pass.sh`, `teardown-handoff.sh` and `teardown-inventory.sh` refuse when the worker reads live or unknown, when the kept instance's directory still exists, or when a paired job is unfinished or the agents read fails; they proceed when the worker is gone, the directory is absent and every paired job is finished.
- [ ] `state-holding.sh`'s dispatch-failed retire and `rebrief-record.sh` treat a gone worker as gone and refuse on a failed listing read.
- [ ] `off-path-facts.sh` reports present, gone or its can't-read refusal exactly as `wj_liveness` reads the same listing.
- [ ] `git grep -n 'rd_slug\|dc_topic_stopped' skills/coordinate/scripts` finds no definition or caller.

**Check**: Run `bash skills/coordinate/scripts/worker-join_test.sh`, `reconcile-check_test.sh`, `handover-classify_test.sh`, `off-path-facts_test.sh`, `teardown-pass_test.sh`, `teardown-handoff_test.sh`, `teardown-inventory_test.sh`, `state-holding_test.sh`, `rebrief-record_test.sh`, `pick-facts_test.sh` and `state-handover_test.sh` from the repository root (each that exists), using only the `testdata` stand-ins for niwa, gh and claude: no network and nothing downloaded and run. All exit 0. If a gate script changes, re-record the coordinate template's `gate_scripts` digest with `scripts/check-template-compat.sh --print` at the same compat number when the exit meanings are unchanged.

**Dependencies**: Step 3

**Files**: `skills/coordinate/scripts/reconcile-check.sh`, `skills/coordinate/scripts/reconcile-deps.sh`, `skills/coordinate/scripts/handover-classify.sh`, `skills/coordinate/scripts/teardown-handoff.sh`, `skills/coordinate/scripts/teardown-pass.sh`, `skills/coordinate/scripts/teardown-inventory.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/rebrief-record.sh`, `skills/coordinate/scripts/off-path-facts.sh`, `skills/coordinate/scripts/dispatch-common.sh`, `skills/coordinate/scripts/worker-join.sh`, their `_test.sh` files, `skills/coordinate/scripts/testdata/`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 5: pick_facts shows each holding's live branch and pull request, records drift, and routes ended units to the off-path exit

**Goal**: `pick-facts.sh` refreshes every holding against GitHub once per `pick_facts` visit and writes the record only on drift. A new `wj_pr_refresh <holdings-json> <repos-json> <out>` in `worker-join.sh` makes one `gh pr list --repo R --state open --limit 1000 --json number,url,state,isDraft,headRefName,headRefOid,isCrossRepository,headRepositoryOwner` per repository the holdings name, plus one `gh pr view --json state,isDraft,headRefName` for each linked pull request missing from those lists, all under the read budget worker-join.sh already applies to niwa (`COORD_READ_BUDGET`/`COORD_READ_DEADLINE`). Per holding it gives `{branch, pr, pr_state, is_draft, candidates, verdict, stale}`, with `verdict` one of `none` (no branch), `same`, `link`, `replace`, `merged-outside`, `closed`, `conflict` or `stale`; candidates are judged by `unit-prs.sh`'s record shape, a fork's pull request is never a candidate, and holdings with no branch or already merged are skipped. `lib_parked` (state-common.sh) takes parked and merged from the refresh, and still takes stopped and gone from `wj_jobs_finished` and `wj_liveness` as step 4 left them, so `active` counts holdings that are not parked, merged, stopped or gone. Only `link` and `replace` write the holding's Pull request cell, through `state-holding.sh` after the same candidate check `holding-link.sh` makes, each with one `state-entry.sh --kind entry` naming unit, field, old and new value; `merged-outside` writes only its entry. `merged-outside`, and `closed` when `wj_liveness` reads the worker gone, are marked `route: off-path` in `coord/pick.json` and never closed or retired here; `closed` with a live or unknown worker carries no route. A failed, late, non-array or full-1,000-row read makes the holdings it covers `stale`, keeping the stored values, and never exits. `coord/pick.json` carries the live branch, pull request, `pr_state`, `is_draft`, `stale`, `conflict` and `route` beside the liveness fields step 4 settled. `deferral-check.sh` reaches the same `active` count from the same functions.

**Acceptance Criteria**:
- [ ] Tests cover each verdict: `link` (a holding with no Pull request cell and one open same-repo pull request from its branch), `replace` (the linked one closed and exactly one other open), `merged-outside`, `closed`, `conflict` (two open candidates), `stale`, a no-branch holding (`none`) and a no-drift visit that writes nothing to the record.
- [ ] `link` and `replace` each write the cell through `state-holding.sh` and add exactly one entry; `merged-outside` adds only its entry; `same`, `closed`, `conflict`, `stale` and `none` write nothing.
- [ ] `merged-outside`, and `closed` with a worker `wj_liveness` reads gone, carry `route: off-path` in `coord/pick.json`; `closed` with a live or unknown worker does not; no holding is closed or retired by the visit.
- [ ] A failed `gh pr list`, one past its deadline, one printing a non-array, and one returning 1,000 rows each mark the covered holdings `stale` with their stored values, and `pick-facts.sh` exits 0.
- [ ] A call-count test: N holdings across R repositories make exactly R list calls plus one view per linked pull request missing from the lists, and the reads stop at the budget.
- [ ] A first-step test: `state-write.sh` accepts a drift write made during the `pick_facts` visit.
- [ ] `pick-facts.sh` and `deferral-check.sh` report the same `active` count on the same record, listing and GitHub answers, and `reader-agreement_test.sh` still passes.

**Check**: Run `bash skills/coordinate/scripts/worker-join_test.sh`, `pick-facts_test.sh`, `deferral-check_test.sh`, `reader-agreement_test.sh`, `state-holding_test.sh`, `state-common_test.sh`, `unit-prs_test.sh` and `holding-link_test.sh` from the repository root (each that exists), using only the `testdata` stand-ins for niwa, gh and claude: no network and nothing downloaded and run. All exit 0. `bash scripts/check-tool-diagnostic-discards.sh` and `bash scripts/check-cost-rows.sh` exit 0 (a new discard gets its record in its own commit; a new suite gets a cost row in `skills/coordinate/check-skill.tsv` and a line in `scripts/bash-floor/coordinate.list`). If a gate script changes, re-record the coordinate template's `gate_scripts` digest with `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --print` at the same compat number when the exit meanings are unchanged.

**Dependencies**: Step 4

**Files**: `skills/coordinate/scripts/worker-join.sh`, `skills/coordinate/scripts/state-common.sh`, `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/deferral-check.sh`, `skills/coordinate/scripts/unit-prs.sh` (read only unless its record-shape check must be shared), their `_test.sh` files, `skills/coordinate/scripts/testdata/gh` (answer `gh pr list --state open` per repository, with forks, conflicts, merges, a 1,000-row list and a sleep mode), `skills/coordinate/check-skill.tsv`, `references/tool-diagnostic-discards.md`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 6: the progress table shows session, liveness and live pull request, and a report names its unit by sender

**Goal**: The progress table shows what niwa and GitHub report for each holding, and lists the manager's workers that no holding names. The manager resolves a message report's unit from its sender's session name.

- `worker-join.sh` gains `wj_orphans <listing> <manager-ids>`: the listing rows whose `authority.parent_dispatch_id` or `parent_session_id` equals the manager's own dispatch id or Claude session id and that pair with no holding. `pick-facts.sh` writes them as an `orphans` list in `coord/pick.json`, from the listing it already read (no second read). A listing that isn't good gives no orphans list rather than an empty one.
- `state-holding.sh --session S --by-session NAME` prints the Worker of the one holding whose kept `session_name` is `NAME`: exit 0 with the Worker, 1 when none (including a holding with no kept identity), 3 when more than one. `NAME` is compared as data, never as a pattern.
- `progress-view.sh` and `pick-slice.jq` render, per holding, the kept session name, the liveness and its reason, and the pull request column as the live pull request, `closed`, `stale` (the stored value, marked unread) or `conflict: #a, #b`, from the fields step 5 put in `coord/pick.json` (`liveness`, `reason`, `branch`, `pr_state`, `is_draft`, `stale`, `conflict`, `route`). Orphans are listed below the table. Pick facts written before these fields existed still render as they did.
- `skills/coordinate/references/loop.md` tells the manager to name a message report's `unit` with `state-holding.sh --by-session` on the sender's session name, falling back to the topic the report names on exit 1, and to send a holding whose pick facts carry `route: off-path` through the `off-path` event it already documents, never closing or retiring it at pick. No template edge changes.

**Acceptance Criteria**:

- [ ] `progress-view_test.sh` covers a live, a gone and an unknown holding with their reasons; a holding whose cell was linked this visit; `pr_state` OPEN, draft, MERGED and CLOSED; a stale holding shown as unread rather than as a state; a conflict naming its candidates; a `route: off-path` holding; and an orphans list rendered below the table.
- [ ] Pick facts without the new fields render as before.
- [ ] `wj_orphans` returns a row whose `authority.parent_dispatch_id` matches the manager's dispatch id, and one whose `parent_session_id` matches its session id, when no holding pairs with them; it leaves out a row a holding pairs with and a row with another parent.
- [ ] `state-holding.sh --by-session` exits 0 with the Worker for one match, 1 for none or a holding with no kept identity, and 3 for two holdings keeping the same session name; a name holding regex characters matches only itself.
- [ ] `loop.md` names `state-holding.sh --by-session` as how a message report's unit is resolved and the `off-path` event as where a `route: off-path` holding goes.

**Check**: Run `bash skills/coordinate/scripts/progress-view_test.sh`, `pick-facts_test.sh`, `worker-join_test.sh`, `state-holding_test.sh` and `reader-agreement_test.sh` from the repository root with only the `testdata` stand-ins, no network; all exit 0. `bash scripts/check-tool-diagnostic-discards.sh` and `bash scripts/check-cost-rows.sh` exit 0, and `scripts/check-skill.sh --changed coordinate` passes for the Markdown change. If a gate script changes, re-record the coordinate template's `gate_scripts` digest with `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --print` at the current compat number when exit meanings are unchanged.

**Dependencies**: Step 5

**Files**: `skills/coordinate/scripts/worker-join.sh`, `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/state-holding.sh`, `skills/coordinate/scripts/progress-view.sh`, `skills/coordinate/scripts/pick-slice.jq`, their `_test.sh` files, `skills/coordinate/scripts/testdata/`, `skills/coordinate/references/loop.md`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 7: a leg spent early while its worker reads live can be re-legged even with a linked pull request

**Goal**: A holding's leg can resolve without its worker's result: koto writes a refused `koto init` onto the leg (a worker resuming its topic from a new niwa instance gets `origin-mismatch`), and retiring a stalled `/execute` batch under `--koto-leg` promotes the cancellation as a failure (shirabe#2759). Today `reconcile-report.sh`'s `leg_spent_early` offers `replace_leg`, and `dispatch-worker.sh --releg` accepts it, only for a holding with no linked pull request and a worker the topic join found. After this step, a leg resolved with a result its worker's session did not promote (or abandoned) is spent early whenever `wj_liveness` reads the holding's worker live, whether or not the holding links a pull request. `--releg` drops its linked-pull-request refusal for that case and keeps its other refusals: a promoted result, a hand-made success, a leg still open or bound. A pull request linked before the leg was spent stays linked. A worker that reads gone or unknown gets no `replace_leg` offer: the manager retires, re-dispatches or ticks `off-path` as it does today. Each script that newly reads liveness opens the step with `wj_open <dir>` in its main shell.

**Acceptance Criteria**:

- [ ] A holding with a linked pull request whose leg was resolved by a refused `koto init` (source `refused`) and whose worker reads live is offered `replace_leg` by `reconcile-report.sh`, and `dispatch-worker.sh --releg` replaces the leg and keeps the Pull request cell unchanged.
- [ ] The same with a leg resolved by a retired batch's cancellation promoted as a failure (a result the worker's session did not promote).
- [ ] With the worker reading gone, or unknown (a failed listing), neither case is offered `replace_leg`, and `--releg` refuses.
- [ ] `--releg` still refuses a leg holding the worker's own promoted result, a hand-made success, and a leg still open or bound, with or without a linked pull request.
- [ ] A holding with no linked pull request behaves as before for every case above.

**Check**: Run `bash skills/coordinate/scripts/dispatch-worker_test.sh`, `reconcile-report_test.sh` (or the suite that covers `reconcile-report.sh`), `worker-join_test.sh` and `reader-agreement_test.sh` from the repository root with only the `testdata` stand-ins, no network; all exit 0. `bash scripts/check-tool-diagnostic-discards.sh` and `bash scripts/check-cost-rows.sh` exit 0. If a gate script changes, re-record the coordinate template's `gate_scripts` digest with `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --print` at the current compat number when exit meanings are unchanged.

**Dependencies**: Step 6

**Files**: `skills/coordinate/scripts/dispatch-worker.sh`, `skills/coordinate/scripts/dispatch-worker_test.sh`, `skills/coordinate/scripts/reconcile-report.sh`, its test, `skills/coordinate/scripts/dispatch-common.sh`, `skills/coordinate/scripts/testdata/`, `skills/coordinate/koto-templates/coordinate.compat.json`

### Step 8: a redispatch from failure dispatches the failing unit, not the last unit pick chose

**Goal**: `dispatch-worker.sh` takes the topic it dispatches from the sealed `coord/dispatch_check.json` (the `topic` that `deferral-check.sh` wrote into its detail when `dispatch_check` passed), not from the `dispatch_topic` context key. `dispatch_topic` is written fresh only on the edge from `pick` into `dispatch_check`, so a redispatch reached from `failure` still carries the topic of the last unit pick chose; today `read_inputs` compares `brief_input.json`'s topic with that stale value and refuses the failing unit's brief as naming another topic (shirabe#2756). After this step the brief's topic is checked against the sealed topic, and `dispatch_topic` is no longer what the dispatch compares against. The script doesn't try to tell a visit from `pick` from one from `failure`: on a visit from `pick`, `dispatch_check` seals the topic pick just wrote, so the sealed topic is `dispatch_topic` there, and the one check covers both visits. No template edge or state changes. `--rebrief` and `--releg` keep reading `report_topic` as today. A sealed detail that is missing, unreadable, not a passing verdict, or names an invalid topic refuses with exit 2 before anything is dispatched, as a missing `dispatch_topic` does now. Step 7's `--releg` changes stay as they are.

**Acceptance Criteria**:

- [ ] A redispatch from `failure` whose `brief_input.json` names the failing unit, with `dispatch_topic` still naming the unit pick last chose, dispatches the failing unit's topic and exits 0.
- [ ] A dispatch from `pick` behaves as before: `dispatch_topic` equal to the sealed topic and to the brief's topic dispatches; a brief naming another topic still refuses with exit 2.
- [ ] A missing or unreadable `coord/dispatch_check.json`, one whose verdict did not pass, and one naming an invalid topic each refuse with exit 2 and dispatch nothing.
- [ ] `--rebrief` and `--releg` still take their topic from `report_topic`, and every `--releg` case step 7 added still passes.

**Check**: Run `bash skills/coordinate/scripts/dispatch-worker_test.sh`, `deferral-check_test.sh` and `reader-agreement_test.sh` from the repository root with only the `testdata` stand-ins, no network; all exit 0. The six failures in `dispatch-worker_test.sh`'s section "a handover replaces the kept identity", which fail on the commit before step 7 too, are fixed in this step (in the script or the test, whichever is wrong against step 2's entry), so the suite exits 0. `bash scripts/check-tool-diagnostic-discards.sh` and `bash scripts/check-cost-rows.sh` exit 0. If a gate script changes, re-record the coordinate template's `gate_scripts` digest with `scripts/check-template-compat.sh --template skills/coordinate/koto-templates/coordinate.md --print` at the current compat number when exit meanings are unchanged.

**Dependencies**: Step 7

**Files**: `skills/coordinate/scripts/dispatch-worker.sh`, `skills/coordinate/scripts/dispatch-worker_test.sh`, `skills/coordinate/scripts/testdata/`, `skills/coordinate/koto-templates/coordinate.compat.json`

## Implementation Sequence

The steps run in order in one pull request. Step 3 and step 7 need only step 1
and step 2 respectively, and step 8 needs nothing, so each could run beside the
step before it; step 8 sits last so the identity work in `dispatch-worker.sh`
lands first.
