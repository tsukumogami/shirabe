---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-template-declared-waits.md
milestone: "Template-Declared Waits"
step_count: 5
---

# PLAN: Template-Declared Waits

## Status

Active

## Scope Summary

Put koto 0.56.0 `wait:` markers on the 26 markable waiting states across
shirabe's seven templates, classify every state in one TSV that a check holds
to the compiled templates, document the 14 states that can't carry a marker,
and raise the koto floor to 0.56.0. `/coordinate`'s compatibility table stays
at 15 because its fingerprint ignores `wait`. Everything lands in one pull
request, and no transition, gate or directive changes.

## Decomposition Strategy

Walking skeleton. Step 1 raises the floor, adds the classification file and
its check, and marks `/deliver`'s three waiting states, so one template's
markers compile at the floor koto and are held to their rows end to end, on
the real tree's seven templates. Each later step adds behaviour on a green
check, in the design's commit order: the other five templates, then
`/coordinate` with its fingerprint change, then the document of unmarkable
states, then the engine test that reads a recorded wait back from koto.

## Steps

### Step 1: /deliver's waiting states carry wait: markers that the check holds to the classification at koto 0.56.0

**Goal**: A `/deliver` run that stops on its `/scope` leg, its `/execute` leg or the author's confirmation now has koto record what it waits on, and a check compiles all seven templates with koto 0.56.0 and fails when any state's compiled `wait` disagrees with `references/template-waits.tsv`. The skeleton crosses the koto floor raise to 0.56.0 (the floor script, every restatement the consistency test reads, the Rust question client's minimum, the koto stand-in's default, the CI floor release with its sha256, the contract test's names, and the freshness job's `koto-version`), the classification file with every state of the seven templates in it, the check with its mutation controls on the entry-floor job, and `/deliver`'s three markers. It runs on the real tree's seven templates compiled by koto 0.56.0; a koto built from main stands in for 0.56.0 until the release is published.

**Acceptance Criteria**:

- [ ] `scripts/assert-koto-floor.sh --print-floor` prints `0.56.0`, and `scripts/assert-koto-floor.sh` exits non-zero, naming the floor, when the koto on PATH reports 0.55.0.
- [ ] `scripts/koto-minimum-consistency_test.sh` passes on the tree, and fails with a line naming `crates/shirabe/src/question/koto.rs` when `KOTO_MINIMUM` there is set back to 0.49.0 in a scratch copy; it likewise fails when the koto stand-in's default version, a `KOTO_RELEASES` entry in `.github/workflows/build-and-test.yml`, or a floor name in `scripts/skill-session-koto-contract_test.sh` reads a version other than the floor.
- [ ] `cargo test -p shirabe` passes with the question client refusing a koto older than 0.56.0 and accepting 0.56.0.
- [ ] `git grep -n '0\.49\.0' -- ':!docs' ':!CHANGELOG.md'` prints only the history sentence in `scripts/assert-koto-floor.sh`.
- [ ] `.github/workflows/check-templates.yml`'s freshness job passes `koto-version: v0.56.0` to koto's reusable workflow, and the floor release row in `.github/workflows/build-and-test.yml` carries the sha256 koto's v0.56.0 release publishes for the asset (filled only once the final release exists, never from a pre-release or a local build).
- [ ] With koto 0.56.0 on PATH, `scripts/check-template-waits.sh` exits 0 on the tree and prints no `check-template-waits:` line: every state of the seven templates has exactly one row in `references/template-waits.tsv`, `/deliver`'s `scope_run`, `execute_run` and `confirm` rows are `marked`, its `done_stopped` and `done` rows are `listed` with reason `terminal`, and every other row is `not-waiting`.
- [ ] `scripts/check-template-waits.sh --root <dir>` exits 1 with exactly one `check-template-waits: <rule>: <template> <state>` line on stderr for each of these mutated copies: `/deliver`'s `scope_run` marker removed (line names `skills/deliver/koto-templates/deliver.md scope_run`), a marker added to a `not-waiting` state, a state renamed in a template, a TSV row deleted, and a `next-instruction` item added to a row that isn't a person's reply.
- [ ] The check exits 2 when no koto is on PATH, when a template doesn't compile, or when the TSV can't be read.
- [ ] `scripts/check-template-waits_test.sh` passes, runs each mutation above and sees it fail, and runs on the entry-floor job: `bash scripts/run-suites.sh --list scripts/ci/entry-floor.list` lists and runs it under `scripts/ci/floor-koto.sh`.
- [ ] Compiling `skills/deliver/koto-templates/deliver.md` with koto 0.56.0 gives `.states.scope_run.wait` as one `session` item naming `scope-{{TOPIC}}`, `.states.execute_run.wait` as one `session` item naming `execute-{{TOPIC}}`, `.states.confirm.wait` as a single `next-instruction` item, no `children: true` and no `signal` anywhere, and no `wait` on `done_stopped` or `done`; each of those two terminal states carries the comment `# no wait: terminal (references/template-waits.md)` in the template source.
- [ ] `deliver.md`'s compiled JSON before and after the change, with `del(.states[].wait)` applied to both, is identical: no transition, gate, default action, evidence schema or directive text moved.
- [ ] The existing `/deliver` suites in the `entry-floor@deliver` entry pass on koto 0.56.0.

**Check**: With koto 0.56.0 (or a koto built from main standing in for it) on PATH, from the repo root:

1. `bash scripts/assert-koto-floor.sh --print-floor` prints `0.56.0`; put a stand-in that reports `koto 0.55.0` first on PATH and `bash scripts/assert-koto-floor.sh` exits non-zero.
2. `bash scripts/koto-minimum-consistency_test.sh` ends with `0 failed`; in a scratch copy of the repo with `KOTO_MINIMUM` in `crates/shirabe/src/question/koto.rs` set to 0.49.0, the same test exits 1 with a FAIL line naming that file.
3. `git grep -n '0\.49\.0' -- ':!docs' ':!CHANGELOG.md'` shows one line, in `scripts/assert-koto-floor.sh`.
4. `bash scripts/check-template-waits.sh; echo $?` prints `0` and nothing on stderr.
5. `bash scripts/check-template-waits_test.sh` passes; its output shows the copy with `scope_run`'s marker removed exiting 1 with `check-template-waits: <rule>: skills/deliver/koto-templates/deliver.md scope_run`, and the other mutations each exiting 1.
6. `jq -c '.states.scope_run.wait, .states.execute_run.wait, .states.confirm.wait, .states.done.wait' "$(koto template compile skills/deliver/koto-templates/deliver.md)"` prints the `scope-{{TOPIC}}` session item, the `execute-{{TOPIC}}` session item, the lone `next-instruction` item, and `null`.
7. `git show <base>:skills/deliver/koto-templates/deliver.md > "$T/base.md"`, compile it and the working copy with the same koto, and `diff <(jq -S 'del(.states[].wait)' base.json) <(jq -S 'del(.states[].wait)' new.json)` prints nothing.
8. `bash scripts/run-suites.sh --list scripts/ci/entry-floor.list` passes, including the template-waits suite and the `/deliver` suites.

**Dependencies**: None

**Files**: `scripts/assert-koto-floor.sh`, `scripts/koto-minimum-consistency_test.sh`, `crates/shirabe/src/question/koto.rs`, `.github/workflows/build-and-test.yml`, `.github/workflows/check-templates.yml`, `scripts/skill-session-koto-contract_test.sh`, `skills/work-on/scripts/probe-routes_test.sh`, `references/template-waits.tsv`, `scripts/check-template-waits.sh`, `scripts/check-template-waits_test.sh`, `scripts/ci/entry-floor.list`, `scripts/ci/entry-floor.costs`, `skills/deliver/koto-templates/deliver.md`

### Step 2: the other five templates' waiting states carry their markers and listed rows

**Goal**: When a /execute, coordinated /execute, /work-on, /scope or skill-session run stops on something outside the session, koto's record names what it is waiting on: the pull request's checks, the spawned children, the raised question, an event described in words, or the author's next reply. A run stopped on a terminal state, or in a skill-session `open` state, records no wait, and the reason is listed beside it. Step 1 left every row of these five templates `not-waiting` in `references/template-waits.tsv` (rows sorted by state name within each template), and `scripts/check-template-waits.sh` already enforces the rows; this step flips each template's rows in the same commit as its markers.

**Acceptance Criteria**:

- [ ] The work lands as five commits in this order: /execute, coordinated /execute, /work-on, /scope, skill-session. At each of those commits, `scripts/check-template-waits.sh` exits 0 with koto 0.56.0 on PATH and prints no `check-template-waits:` line.
- [ ] In compiled /execute, `spawn_and_await` has one `session` item with `children: true`. `plan_completion` and `merge_route` each have one `checks` item with `ref` `context:home_pr` and checks `["ci"]`. `done_waiting`, `paused_for_review`, `ready_awaiting_merge` and `done_blocked` have no `wait`, and each carries the comment `# no wait: terminal (references/template-waits.md)` in the template source.
- [ ] In compiled coordinated /execute, `coord_loop` has a single `event` item and no `signal`. `ready_awaiting_merge`, `paused_awaiting_merges` and `done_blocked` have no `wait` and carry the terminal comment.
- [ ] In compiled /work-on, `resume_waiting` has one `need` item naming `context:decide_question`. `ci_monitor` has one `checks` item with `ref` `context:pr_url` and checks `["ci"]`, and `hosted_record` has the same ref with checks `["hosted-of-record"]`. `verification`, `verification_ready` and `verification_plan` each have a single `event` item. `done_waiting`, `done_blocked` and `done` have no `wait` and carry the terminal comment.
- [ ] In compiled /scope, `chain_proposal`, `resume_stale`, `resume_malformed`, `resume_exit_set`, `resume_draft`, `resume_boundary` and `bail` each carry `next-instruction` as the marker's only item, and `done_waiting` has no `wait` and carries the terminal comment.
- [ ] Compiled skill-session has no `wait` on any state, and its `open` row in `references/template-waits.tsv` reads `listed` with reason `never-ticked` and agent option 4.
- [ ] Across the five compiled templates, `spawn_and_await` is the only state with `children: true`, no item carries a `signal`, and each `event` item's text equals the text in its TSV row.
- [ ] The TSV gives agent option 3 for `verification`, `verification_ready`, `verification_plan` and `coord_loop`, and 4 for `open`. No other row of these five templates has an option.
- [ ] `scripts/check-template-waits_test.sh` gains two mutation controls, each through its `mkcopy`/`edit`/`expect_one` helpers and each exiting 1 with exactly one finding line: the `ci_monitor` marker removed from /work-on (`check-template-waits: marker-mismatch: skills/work-on/koto-templates/work-on.md ci_monitor`), and a `next-instruction` item put on /work-on's `verification` with both the template and its TSV row changed to match (`check-template-waits: next-instruction: skills/work-on/koto-templates/work-on.md verification`).
- [ ] For each of the five templates, the compiled JSON at Step 1's head and at this step's head differ only in `.wait` once every state's `wait` is deleted. No transition, gate, default action, evidence schema or directive text changes.
- [ ] `koto template export --check` reports each of `execute.mermaid.md`, `execute-coordinated.mermaid.md`, `work-on.mermaid.md` and `scope.mermaid.md` current. `scripts/validate-template-mermaid.sh` exits 0, and the check-templates freshness job passes on the pull request.
- [ ] The existing suites in the `entry-floor@execute`, `entry-floor@work-on` and `entry-floor@scope` entries pass on koto 0.56.0. A tick that ends in a marked state whose target doesn't resolve yet (an unset context key) prints koto's warning on stderr; any suite helper that reads a tick's stdout as JSON with stderr merged into it (`2>&1`) keeps stderr apart instead, as Step 1 did for /deliver's `testdata/engine-lib.sh`.

**Check**: With koto 0.56.0 (or a koto built from main standing in for it) on PATH, from the repo root:

1. `scripts/check-template-waits.sh; echo $?` prints `0` with no `check-template-waits:` lines, at each of the five commits.
2. `bash scripts/check-template-waits_test.sh` ends with `0 failed`, its output showing both new mutation controls exiting 1 with the lines named above.
3. For `t` in each of the five template paths, `jq -S 'del(.states[].wait)' "$(koto template compile "$t")"` at Step 1's head and at this step's head, and `diff` prints nothing.
4. `jq -c '.states | to_entries[] | select(.value.wait) | [.key, .value.wait]' "$(koto template compile skills/work-on/koto-templates/work-on.md)"` shows exactly the six marked /work-on states, with `ci_monitor` showing `{"kind":"checks","ref":"context:pr_url","checks":["ci"]}`.
5. For each template with a companion diagram, `koto template export "$t" --format mermaid --output "${t%.md}.mermaid.md" --check` exits 0.
6. `bash scripts/run-suites.sh --list scripts/ci/entry-floor.list --only <entry>` passes for `entry-floor@template-waits`, `entry-floor@templates`, `entry-floor@execute`, `entry-floor@work-on` and `entry-floor@scope` (the shirabe binary built from the checkout first on PATH from outside it).

**Dependencies**: Step 1

**Files**: `skills/execute/koto-templates/execute.md`, `skills/execute/koto-templates/execute-coordinated.md`, `skills/work-on/koto-templates/work-on.md`, `skills/scope/koto-templates/scope.md`, `koto-templates/skill-session.md`, `references/template-waits.tsv`, `scripts/check-template-waits_test.sh`, and any engine-suite helper under `skills/{execute,work-on,scope}/scripts/` that merges a tick's stderr into its JSON response

### Step 3: /coordinate's six waiting states carry markers while its compat table stays at 15

**Goal**: When a /coordinate run stops on something outside the session, koto's record names what it waits on: `wait` and `wait_leg` describe the wake in words with the `wait-watch` watcher signal, `origin_hold` names the raised question through its context key, and `record_conflict`, `reconcile` and `posture_ask` wait on a person's reply. `template-fingerprint.jq` leaves `wait` out of every state, so the marked template's fingerprint equals the unmarked one's, compat stays 15, and a coordinator run started before the change keeps resuming and importing. Steps 1 and 2 left every /coordinate row `not-waiting` in `references/template-waits.tsv`, and `scripts/check-template-waits.sh` already enforces the rows and allows the `wait-watch` signal only on `wait` and `wait_leg`; this step flips those six rows in the same commit as the markers and the fingerprint change.

**Acceptance Criteria**:

- [ ] The work lands as one commit. At it, `scripts/check-template-waits.sh` exits 0 with koto 0.56.0 on PATH and prints no `check-template-waits:` line.
- [ ] In compiled /coordinate, `wait` and `wait_leg` each have one `event` item carrying `signal` `{"kind":"watcher","name":"wait-watch"}`. `wait`'s text is `a worker's message, a request leg resolving, a tracked pull request's checks finishing, or a person's word`; `wait_leg`'s is a fixed sentence about the leg being watched that names no leg. Each text equals its TSV row.
- [ ] `origin_hold` has one `need` item naming `context:origin_question`. `record_conflict`, `reconcile` and `posture_ask` each carry `next-instruction` as the marker's only item.
- [ ] The TSV gives agent option 3 for `wait` and `wait_leg`, and no other /coordinate row has an option. No /coordinate row is `listed`.
- [ ] Across all seven compiled templates, `spawn_and_await` is still the only state with `children: true`, and `wait` and `wait_leg` are the only states whose items carry a `signal`.
- [ ] `skills/coordinate/scripts/template-fingerprint.jq` strips `wait` from every state alongside the text fields, and its header comment says why (a marker records what a state waits on and changes nothing a run does). The fingerprint of compiled `coordinate.md` at this step's head equals the one at Step 2's head, and `coordinate.compat.json` keeps `compat` 15 and its 15 fingerprints unchanged.
- [ ] `coordinate.compat.json`'s `gate_scripts` digest is re-recorded at compat 15 for the changed `.jq`, and `scripts/check-template-compat.sh` exits 0.
- [ ] Compiled /coordinate at Step 2's head and at this step's head differ only in `.wait` once every state's `wait` is deleted.
- [ ] `koto template export --check` reports `coordinate.mermaid.md` current, and `scripts/validate-template-mermaid.sh` exits 0.
- [ ] `scripts/check-template-compat_test.sh` passes on koto 0.56.0, and the /coordinate engine suites in the `entry-floor-coordinate@1` to `@4` entries pass in the pull request's hosted entry-floor job (they run about fifty minutes, so they aren't run locally). Any /coordinate suite helper that reads a tick's stdout as JSON with stderr merged into it (`2>&1`) keeps stderr apart, since a tick that ends in `origin_hold` before `origin_question` is set prints koto's unresolved-target warning on stderr.

**Check**: With koto 0.56.0 (or a koto built from main standing in for it) on PATH, from the repo root:

1. `scripts/check-template-waits.sh; echo $?` prints `0` with no `check-template-waits:` lines.
2. `jq -c '.states | to_entries[] | select(.value.wait) | [.key, .value.wait]' "$(koto template compile skills/coordinate/koto-templates/coordinate.md)"` shows exactly the six marked states, `wait` and `wait_leg` with the `wait-watch` signal.
3. `jq -S -c -f skills/coordinate/scripts/template-fingerprint.jq` on the compiled template, hashed with sha256, gives the same digest at Step 2's head and at this head, and that digest is in `coordinate.compat.json`'s fingerprints.
4. `scripts/check-template-compat.sh; echo $?` prints `0`, and `jq .compat skills/coordinate/koto-templates/coordinate.compat.json` prints `15`.
5. `jq -S 'del(.states[].wait)' "$(koto template compile skills/coordinate/koto-templates/coordinate.md)"` at Step 2's head and at this head, and `diff` prints nothing.
6. `koto template export skills/coordinate/koto-templates/coordinate.md --format mermaid --output skills/coordinate/koto-templates/coordinate.mermaid.md --check` exits 0.
7. `bash scripts/run-suites.sh --list scripts/ci/entry-floor.list --only <entry>` passes for `entry-floor@template-waits` (the shirabe binary built from the checkout first on PATH from outside it), and `bash scripts/check-template-compat_test.sh` ends with no failures.

**Dependencies**: Step 2

**Files**: `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/koto-templates/coordinate.compat.json`, `skills/coordinate/scripts/template-fingerprint.jq`, `references/template-waits.tsv`, and any /coordinate engine-suite helper under `skills/coordinate/scripts/` that merges a tick's stderr into its JSON response

### Step 4: the fourteen unmarkable states are documented and the check fails when the document drifts from the TSV

**Goal**: A contributor reading `references/template-waits.md` sees every state that waits on something but can't carry a marker, what it waits on, and why, and learns how to classify a state they add; `scripts/check-template-waits.sh` fails when that table and the `listed` rows of `references/template-waits.tsv` disagree. After Steps 1 to 3 the TSV has 26 `marked` rows and 14 `listed` ones: 13 terminal states (/deliver `done`, `done_stopped`; /execute `done_blocked`, `done_waiting`, `paused_for_review`, `ready_awaiting_merge`; coordinated /execute `done_blocked`, `paused_awaiting_merges`, `ready_awaiting_merge`; /work-on `done`, `done_blocked`, `done_waiting`; /scope `done_waiting`) and skill-session's `open` (`never-ticked`, agent option 4). No /coordinate row is `listed`. `references/template-waits.md` already exists (Step 2 started it with a short description, since the terminal comments cite it and /execute's terminal-retention suite fails a citation that resolves to no file); this step extends it rather than creating it.

**Acceptance Criteria**:

- [ ] `references/template-waits.md` keeps its opening description and adds a Markdown table with the header `| Template | State | Waits on | Reason |`: one row per `listed` TSV row (14), the template as its repository path, the state in backticks, a short phrase saying what the run waits on there, and the reason exactly `terminal` or `never-ticked`.
- [ ] The document has a section headed `Adding a state` that gives the waiting-state rule (a state is waiting when a run stops there for something outside the session), the agent-only order (the options 1 to 4 the PRD's R4 defines, with option 3 for an event described in words and option 4 for a state nobody ticks), and how to edit the TSV (one row per state, the six columns, `wait_json` as the compiled `.wait`, rows sorted by state within a template).
- [ ] The document says, in one sentence, that a `/coordinate` run started before the markers keeps resuming and importing because `template-fingerprint.jq` leaves `wait` out of the fingerprint.
- [ ] `scripts/check-template-waits.sh` reads the table in `references/template-waits.md` under `--root` by that header and fails, one `check-template-waits: <rule>: <template> <state>` line per finding, when a `listed` TSV row has no table row, a table row has no `listed` TSV row, or a row's reason differs from the TSV's. It exits 2 when the document can't be read or has no table under that header.
- [ ] With koto 0.56.0 on PATH, `scripts/check-template-waits.sh` exits 0 on the tree and prints no `check-template-waits:` line.
- [ ] `scripts/check-template-waits_test.sh` gains mutation controls through its `mkcopy`/`edit`/`expect_one` helpers, each exiting 1 with exactly one finding line: a `listed` row dropped from the document's table, a table row added for a state that isn't `listed`, and a table row's reason changed. It also gains an exit-2 control for a document with the table header removed. Every earlier control still passes.
- [ ] No template, TSV row or compat table changes in this step.

**Check**: With koto 0.56.0 (or a koto built from main standing in for it) on PATH, from the repo root:

1. `bash scripts/check-template-waits.sh; echo $?` prints `0` with nothing on stderr.
2. `grep -c '^| ' references/template-waits.md` counts the header, the separator and 14 rows; `grep -n '^## Adding a state' references/template-waits.md` finds the section.
3. `bash scripts/check-template-waits_test.sh` ends with `0 failed`; its output shows the copy with skill-session's `open` dropped from the document's table exiting 1 with `check-template-waits: <rule>: koto-templates/skill-session.md open`, the other two document mutations each exiting 1 with one line, and the copy without the table header exiting 2.
4. `bash scripts/run-suites.sh --list scripts/ci/entry-floor.list --only entry-floor@template-waits` passes (the shirabe binary built from the checkout first on PATH from outside it), and the /execute terminal-retention suite in `entry-floor@execute` still passes with the comments citing the document.

**Dependencies**: Step 3

**Files**: `references/template-waits.md`, `scripts/check-template-waits.sh`, `scripts/check-template-waits_test.sh`, and `.github/workflows/check-koto-entry-floor.yml` if its path filter doesn't already trigger on `references/template-waits.md`

### Step 5: an engine test reads a recorded wait back and sees none for an unresolved target

**Goal**: A reader of a session can trust that koto records the waits the templates declare: a scratch `/scope` session ticked into `chain_proposal` shows its `next-instruction` wait through `koto wait show`, and a scratch `/coordinate` session ticked into `origin_hold` with `origin_question` unset ticks cleanly and records no wait. Steps 1 to 4 put the 26 markers on the templates, classified every state in `references/template-waits.tsv`, documented the 14 `listed` states in `references/template-waits.md`, and made `scripts/check-template-waits.sh` hold the compiled templates and the document to the TSV; nothing yet reads a wait back from a live session. This step adds `scripts/template-waits_engine_test.sh` and registers it beside the other engine suites. It changes no template, TSV row, document table or compat table.

**Acceptance Criteria**:

- [ ] `scripts/template-waits_engine_test.sh` points `HOME` (and any koto session store it needs) at a temporary directory, as the existing engine suites do, and runs whichever koto is on PATH; without koto, or with a koto that has no `wait` subcommand, it skips itself through `scripts/lib/koto-test-guard.sh` rather than failing.
- [ ] One case opens a scratch session on `skills/scope/koto-templates/scope.md`, ticks it into `chain_proposal` using the template's own evidence and variables (no template copy edited), and asserts that `koto wait show` reports a wait whose items are exactly `[{"kind":"next-instruction"}]`.
- [ ] One case opens a scratch session on `skills/coordinate/koto-templates/coordinate.md`, ticks it into `origin_hold` with no `origin_question` context key, and asserts that the tick exits 0, the session's state is `origin_hold`, and `koto wait show` reports no wait in effect.
- [ ] Each case has a control that the assertion rejects: for `chain_proposal`, a template copy with the marker removed reports no wait; for `origin_hold`, setting `origin_question` before the tick makes a `need` wait on `context:origin_question` appear. Each control is a case of its own and must pass.
- [ ] The suite is registered in `scripts/ci/build-and-test.list` beside the other engine suites, with a path filter covering the two templates, `references/template-waits.tsv` and the test itself. If the job that runs that list installs a koto older than 0.56.0, it registers in `scripts/ci/entry-floor.list` instead, so the suite runs on the floor koto rather than skipping in CI.
- [ ] No template, TSV row, `references/template-waits.md` table or compat table changes in this step.

**Check**: With koto 0.56.0 (or a koto built from main standing in for it) on PATH, from the repo root:

1. `bash scripts/template-waits_engine_test.sh` ends with `0 failed`; its output shows the `chain_proposal` session's wait as one `next-instruction` item, the `origin_hold` tick exiting 0 with no wait, and both controls passing.
2. With only a koto that lacks `koto wait` on PATH, the suite exits with the skip code and says why.
3. `bash scripts/run-suites.sh --list scripts/ci/build-and-test.list --only <the new entry>` passes.
4. `bash scripts/check-template-waits.sh; echo $?` still prints `0` with nothing on stderr.

**Dependencies**: Step 4

**Files**: `scripts/template-waits_engine_test.sh`, `scripts/ci/build-and-test.list`

## Implementation Sequence

The steps run in order. Steps 4 and 5 both depend only on step 3 and touch
different files, so either can go first.
