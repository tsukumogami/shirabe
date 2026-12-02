---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: intent
split_rationale: |
  Hard Constraint. The changes land in four repositories (shirabe, koto, niwa,
  bunki), and one pull request can't span repositories. Inside shirabe the work
  also splits on Incremental Value: cancellation, per-suite reporting, the
  static and build jobs, and the gate, floor and macOS regrouping each cut jobs
  or queue time when merged alone.
tracking_level: none
upstream: docs/designs/DESIGN-ci-job-count.md
milestone: "CI job count"
issue_count: 16
---

# PLAN: CI job count

## Status

Active

## Scope Summary

Regroup shirabe's and koto's pull-request CI into few jobs that each run many
suites from a list, and put one concurrency block on every pull-request
workflow in shirabe, koto, niwa and bunki. A shirabe push goes from a median
of 69 jobs to 14 on Linux (16 at most); a koto push goes from 33 to 10 (15
at most). No check is removed.

The macOS part is staged, by a decision of the repository's owner made after
this plan was written. In the first stage, which is what this plan builds, a
ready pull request and a push to `main` start the macOS legs they start
today, plus one short macOS smoke job on the ready pull request. The single
four-slice macOS workflow, which would bring a ready pull request to 4 macOS
jobs, is held as Issue 16 until a second-stage decision made on a week of
data from the scheduled macOS floor. The scheduled floor and its watchdog
are repaired by separate work on the scheduled floor, outside this plan.

## Decomposition Strategy

**Horizontal decomposition.** The work restructures existing workflow files
and runners; there is no new end-to-end path to stub first. Each repository
is independent, and inside shirabe each unit leaves CI green and removes jobs
when merged alone.

Seven pull requests, one per group:

| Repository | Group | Issues | What merging it alone gives |
|---|---|---|---|
| tsukumogami/niwa | default | 1 | superseded runs cancelled |
| tsukumogami/bunki | default | 2 | superseded runs cancelled |
| tsukumogami/koto | default | 3, 4, 5 | 10 jobs per push instead of 33 |
| tsukumogami/shirabe | concurrency | 6 | the 39 workflows that never cancelled now do |
| tsukumogami/shirabe | runner | 7, 8 | failed suites named in a summary; a guard against dropped suites |
| tsukumogami/shirabe | static-build | 9, 10 | about sixty jobs become two |
| tsukumogami/shirabe | gate-floor-macos | 11, 12, 13, 14, 15, 16 | 14 Linux jobs; no more macOS jobs than before, plus one smoke job (Issue 16 is held and not built in the first stage) |

The order inside shirabe follows from the design's decisions. Cancellation
goes first because it is small and safe and frees slots by itself. The runner
library and the layout guard come before any workflow is deleted, because the
guard is what proves a deleted workflow's suites still run somewhere and it
needs the former path filters recorded while the files still exist. The
static and build jobs come before the skill gate change because the commands
that per-skill workflows run beside their suites have to move into those two
lists before the per-skill workflows can go. The macOS work comes last and
is split in three; the decision record names the parts 13a, 13b and 13c,
which are Issue 13, Issue 15 and Issue 16 here. Issue 13 moves the
scheduled macOS run onto the shared setup action in the same change as the guard that compares its setup, folds
its short suites into one job, and fixes the job that cancels a closed pull
request's macOS runs. Issue 15 adds the one macOS smoke job on ready pull
requests. Issue 16, the four-slice workflow that removes the `os` matrices
and macOS-only jobs from the files the earlier issues rewrite, is held: it
is not built in this plan's first stage. Until it is, the per-skill
workflows that Issue 11 cuts to macOS-only jobs stay as Issue 11 leaves
them, and a push to `main` runs the macOS legs it runs today.

The design's central bet is that the skill gate can be the one runner of
skill suites. Issue 11 tests it per skill. One difference is already known:
the coordinate workflow runs its suites through
`skills/coordinate/scripts/run-tests.sh`, which shadows `gh` and `koto` and
unsets tokens, while the gate runs each suite directly. Where the two can't be
made identical, that suite keeps a job of its own from the two spare under
the ceiling of 16.

The four repositories have no ordering between them. niwa's and koto's
callers of shirabe's reusable workflows declare their own concurrency, so
nothing in shirabe has to merge first.

## Issue Outlines

### Issue 1: ci(niwa): cancel superseded pull-request runs

**Repo**: tsukumogami/niwa

**Group**: default

**Goal**: Add the standard concurrency block to niwa's five pull-request workflows and change nothing else.

**Acceptance Criteria**:
- [ ] Each of the five files (`test.yml`, `lifecycle.yml`, `validate-docs.yml`, `validate-pr-body.yml`, `watch-live-egress.yml`) contains, at the top level, exactly `group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}` and `cancel-in-progress: ${{ github.event_name == 'pull_request' }}` (PRD R9).
- [ ] The pull request description includes the output of a command that lists every file in `.github/workflows/` whose triggers include `pull_request` or `pull_request_target` and whether it has a workflow-level `concurrency` block; the output shows five files, all with a block, and no file without one (PRD R9).
- [ ] The pull request description lists the `name:` of each of the five workflows, and all five are distinct, so no two files share a group (PRD R9).
- [ ] `grep -l workflow_call .github/workflows/*.yml` prints nothing, and `grep -l concurrency .github/workflows/*.yml` lists only the five files above, so `release.yml`, `prepare-release.yml` and `finalize.yml` have no block (PRD R11).
- [ ] For `test.yml` and `watch-live-egress.yml`, which also run on push to `main` or on dispatch, the group value for those events contains the run ID and the cancel expression evaluates to false, so no default-branch or dispatched run is cancelled (PRD R10).
- [ ] `git diff --stat` against the base branch shows changes only under `.github/workflows/` in those five files, and every added or removed line belongs to a `concurrency:` block; no job, trigger, `paths` filter, permission or step line changes (PRD R17).
- [ ] The job names reported on a pull request are unchanged from before the change, so `test` and the other required check names still report on the head commit and none is renamed or missing.
- [ ] On a test pull request, a second commit is pushed while a run of the first commit is queued or in progress; every first-commit run that hadn't completed ends with conclusion `cancelled` and the second commit's runs finish with a conclusion other than `cancelled` (PRD R9).
- [ ] While that happens, a run in progress for a different pull request in niwa is not cancelled (PRD R9).
- [ ] After merge, two pushes to `main` less than a minute apart both run `test.yml` to a conclusion other than `cancelled` (PRD R10).

**Dependencies**: None

### Issue 2: ci(bunki): cancel superseded pull-request runs

**Repo**: tsukumogami/bunki

**Group**: default

**Goal**: Add the standard concurrency block to bunki's one workflow, `.github/workflows/ci.yml`, and change nothing else.

**Acceptance Criteria**:
- [ ] `.github/workflows/ci.yml` has a top-level `concurrency` block whose group is `${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}` and whose `cancel-in-progress` is `${{ github.event_name == 'pull_request' }}` (PRD R9).
- [ ] The pull request description includes the output of a command that lists every workflow file in bunki whose triggers include `pull_request` or `pull_request_target` and whether it has a workflow-level `concurrency` block; no file lacks one (PRD R9).
- [ ] `git diff --stat` against the base branch lists only `.github/workflows/ci.yml`, and every added or removed line in the diff belongs to the `concurrency` block (PRD R17).
- [ ] The job IDs and names in `ci.yml` (`skeleton` and any others present) are identical before and after, with no job merged, split, renamed or removed (PRD R17).
- [ ] `ci.yml` has no `workflow_call` trigger and its triggers are unchanged (`pull_request` and `push` to `main`) (PRD R11).
- [ ] The group expression evaluates to a value containing `github.run_id` for a push to `main`, and `cancel-in-progress` evaluates to false for that event (PRD R10).
- [ ] With a second commit pushed to a pull request while the first commit's `CI` run is queued or in progress, the Actions API shows the first run with conclusion `cancelled` and the second run with a conclusion other than `cancelled` (PRD R9).
- [ ] While that happens, a `CI` run in progress for a different pull request in bunki is not cancelled (PRD R9).
- [ ] After merge, two pushes to `main` less than one minute apart both end with a conclusion other than `cancelled` (PRD R10).
- [ ] The `actionlint` step in the existing workflow passes on the modified `ci.yml`, and the `CI` check is green on the pull request.

**Dependencies**: None

### Issue 3: ci(koto): cancel superseded pull-request runs

**Repo**: tsukumogami/koto

**Group**: default

**Goal**: Add one workflow-level concurrency block to each of koto's eight pull-request workflows, and show that the required `validate` check still reports correctly after a push and after a same-commit re-trigger.

**Acceptance Criteria**:
- [ ] Each of the eight workflow files named in Context has, at the top level, exactly this block: `group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}` and `cancel-in-progress: ${{ github.event_name == 'pull_request' }}` (PRD R9, R10).
- [ ] The pull request carries the output of a command that lists every file in `.github/workflows/` whose triggers include `pull_request` or `pull_request_target`, with a yes or no for a workflow-level `concurrency` block; every listed file shows yes (PRD R9).
- [ ] The pull request lists the `name:` of each of the eight workflows, and no two are equal, since the group is keyed on the name (PRD R9).
- [ ] No file with a `workflow_call` trigger contains a `concurrency` block, and no file gains one that did not have a pull-request trigger; `decider-live.yml` is unchanged (PRD R11).
- [ ] For `claude-code-conventions.yml`, which also runs on push, schedule and `workflow_dispatch`, the group value for those events contains `github.run_id` and the `cancel-in-progress` expression evaluates false for them (PRD R10).
- [ ] The diff touches only `concurrency` blocks in workflow files: no job, trigger, step or `if:` line changes, and `validate`'s `if: always()` and its `needs` list are unchanged (PRD R13).
- [ ] After a second commit is pushed to the pull request while a first-commit run is queued or in progress, the Actions API shows every first-commit workflow run that had not completed ending with conclusion `cancelled`, and the second commit's runs ending with a conclusion other than `cancelled` (PRD R9).
- [ ] While that happens, a run in progress for a different pull request in koto is not cancelled (PRD R9).
- [ ] `validate` reports a final result on the head commit under that exact name, from a workflow with no `paths` or `paths-ignore` filter, after a new push (PRD R12).
- [ ] After a draft-to-ready flip and after a ready-to-draft flip with no new commit, `validate` shows the newest run's result on the head commit once that run completes (PRD R12).
- [ ] After merge, two pushes to `main` less than one minute apart both finish with a conclusion other than `cancelled` for every workflow they trigger (PRD R10).
- [ ] Must deliver: the concurrency block in `.github/workflows/validate.yml` with `validate` still named `validate` and still `if: always()` (required by Issue 4)
- [ ] Must deliver: the recorded same-commit re-trigger result for `validate` (required by Issue 4)

**Dependencies**: None

### Issue 4: ci(koto): run validate.yml as seven jobs through a suite runner

**Repo**: tsukumogami/koto

**Group**: default

**Goal**: Add koto's serial suite runner and its three list files, and regroup `validate.yml` into `tests`, `static-checks`, `debug-suites`, `msrv`, `release-suites`, `cloud-integration` and `validate`.

**Acceptance Criteria**:
- [ ] `scripts/ci/run-suites.sh`, `scripts/ci/static-checks.list`, `scripts/ci/debug-suites.list` and `scripts/ci/release-suites.list` exist; `bash scripts/ci/run-suites.sh --list scripts/ci/static-checks.list` runs locally and prints a table of `suite`, `result`, `seconds`, and a list line with a missing field makes the runner exit 2 before any entry runs.
- [ ] `validate.yml` has exactly seven jobs named `tests`, `static-checks`, `debug-suites`, `msrv`, `release-suites`, `cloud-integration` and `validate`; `yq '.jobs | keys' .github/workflows/validate.yml` lists those seven and the `validate` job's reported check name is still `validate` (PRD R2, R12).
- [ ] The inventory table in the pull request has one row per former `validate.yml` job (all 28), naming the absorbing job and its command, and for each command a step name or log line from a real run of the new job; no command is missing except a named duplicate (PRD R3, R18).
- [ ] The `release-suites` log prints the exact version of each old release (v0.12.2, v0.14.1, v0.38.0) before the first suite that uses it, and `debug-suites` does the same for v0.23.0 before `pin-compat-v0-23`; each release installs to its own `$RUNNER_TEMP/koto-floor-<version>` directory with nothing added to PATH (PRD R3).
- [ ] `release-suites` builds once with `cargo build --release --locked -p koto -p koto-session-list`, and its log shows a single release build before the seven compatibility scripts, the session-list checks and the four cost tests.
- [ ] `bash-sh-reproduction` is last in `debug-suites.list` and `tsuku-distributed-install` last in `static-checks.list`. The four release-mode cost tests are flagged `alone` in `release-suites.list`, run one at a time after the other entries, and the pull request names them as the suites that run alone and says they assert wall-clock bounds (PRD R21).
- [ ] `check-artifacts` still runs only on ready pull requests: on a draft the `static-checks` summary lists it as `skipped` or the entry is absent from the log, and after the draft is marked ready with no new push it appears as `passed` (PRD R4). `validate.yml` keeps `ready_for_review` and `converted_to_draft` in its `pull_request` types and its `push` trigger on `main`.
- [ ] Reporting contract: a scratch commit breaking two entries of one multi-suite job gives a failed job, one `::error title=<suite>::` annotation per failed suite, a step summary listing both as `failed` and every other entry as `passed` or `skipped`, and log output from entries after the first failure; a scratch commit breaking the shared setup gives a failed job whose summary lists every entry `not run` and whose log shows no suite started (PRD R6, R7, R8).
- [ ] The `validate` job's `needs` lists the other six jobs, keeps `if: always()`, and its result check requires `success` from `tests`, `debug-suites` and `release-suites` and fails on `failure` from any other job; a scratch commit that fails the exported-function reproduction makes `validate` red (PRD R13).
- [ ] `cloud-integration` is byte-identical to its former definition (`git diff` shows no change inside that job), and `bash scripts/check-workflow-reservations.sh` prints no "uses secrets and changed" line. The diff adds no new `uses:` action and no `runs-on` other than `ubuntu-latest` (PRD R22).
- [ ] The pull request description has a `## Workflow changes` section below `---` that names `validate.yml`, says what its logic now does, and states "dropped from the validate job's needs" for the absorbed jobs together with the new `needs` and the unchanged secrets and permissions; running `scripts/check-workflow-reservations.sh` lists only those expected lines.
- [ ] On a koto pull request that touches only `src/`, the Actions API reports at most 10 started jobs for one `synchronize` event on one head commit, counting this workflow's seven jobs with the three jobs of shirabe's reusable workflows (`lifecycle / lifecycle`, `lifecycle / setup-script-copy`, `pr-body / pr-body`), which this plan leaves alone (PRD R2). The pull request states 33 as the before figure and the count for each of its own runs.
- [ ] The pull request lists, per job of `validate.yml`, the execution time of at least three completed runs and their median; no median exceeds 15 minutes except `tests`, whose commands are unchanged, and the non-cold runner-minutes of every run are at most the 74-minute before figure (PRD R19, R20).
- [ ] Must deliver: `scripts/ci/run-suites.sh` with its list format and reporting contract, plus the final names of the six check jobs and the former-job table for `validate.yml` (required by Issue 5)

**Dependencies**: Issue 3

### Issue 5: ci(koto): merge the plugin workflows' jobs and record the evidence

**Repo**: tsukumogami/koto

**Group**: default

**Goal**: Reduce `validate-plugins.yml` and `eval-plugins.yml` to one job each, update the documents that name koto's jobs, and put the former-job table, job counts, durations and failure-reporting proofs in the pull request.

**Acceptance Criteria**:
- [ ] `validate-plugins.yml` defines exactly one job, named `validate-plugins`, and `eval-plugins.yml` defines exactly one job, named `eval-plugins`; neither workflow gains or loses a `paths` filter or a trigger, and `grep -rn "template-compilation\|hook-smoke-test\|schema-validation\|eval-coverage\|no-hooks" .github .claude docs` finds no reference to a former job name as a live job (design documents that describe history may keep it only if reworded as former names) (PRD R3, R17).
- [ ] In a real run of the merged `validate-plugins` job, the log shows a step or group for each of template compilation, the hook smoke test (including the native-workflows session-start test) and schema validation, with one release build shared by compilation and the smoke test; every command from the three former jobs appears in the former-job table with the new step that runs it (PRD R3, R18).
- [ ] In a real run of the merged `eval-plugins` job, the log shows the eval-coverage check and the no-hooks check; a scratch commit that breaks one of them makes the job fail, and a scratch commit that breaks only the earlier-listed check still lets the later one run and log its result (PRD R6, R8).
- [ ] The pull request description carries a table with one row per former koto pull-request job (all 28 `validate.yml` check jobs, the three former `validate-plugins.yml` jobs and the two former `eval-plugins.yml` jobs): the job that now runs it, its command or commands, and a step name or log line from a real run showing it executed. Rows for workflows that also run on push, schedule or dispatch mark which commands ran on that event (PRD R3, R18; AC "former-job table").
- [ ] The table names each duplicate collapsed under R5 with both former job names, the runner image and tool versions, or states there are none; it also names the commands that run alone (the release-mode cost tests, which assert wall-clock bounds, are on the list) and the reason for each (PRD R5, R21).
- [ ] The description states the before count (33 started jobs per push) and the Actions API count for each of the pull request's own `synchronize` runs: at most 10 on a change touching only `src/`, and at most 15 on a change that also matches every path filter on `validate-plugins.yml`, `eval-plugins.yml`, `run-evals.yml`, `claude-code-conventions.yml` and `validate-docs.yml`, both with the pull request ready (PRD R2).
- [ ] The description lists, per job, the execution times of at least three completed runs and their median; no median exceeds 15 minutes for any job other than `tests`, and `tests` still runs the same commands as before (PRD R19).
- [ ] The description states the before figure of 74 runner-minutes and the runner-minutes of each of its own runs that is not cold (no dependency-cache restore step logs a miss); none of them is higher than 74 (PRD R20).
- [ ] Each pinned koto release (v0.12.2, v0.14.1, v0.23.0 and v0.38.0) has a log line in the absorbing job that prints that exact version before the suites that use it; the description quotes the four lines (PRD R4).
- [ ] The `validate` check reports a final result under that exact name on the head commit from a workflow with no `paths` or `paths-ignore` filter, and after a draft-to-ready flip and a ready-to-draft flip with no new commit the pull request shows the newest run's result; the description records both flips and the resulting check state (PRD R12).
- [ ] Failure-reporting scratch commits are recorded in the description with run links: one that fails two suites in one merged job (a failed job, one error annotation per failed suite, a summary listing both `failed` and the rest `passed` or `skipped`, and log output from suites after the first failure); one that breaks the shared build (a failed job, a setup-failure summary with every suite `not run`, no suite started); and one that fails the exported-function reproduction check and turns `validate` red. The last scratch commit is reverted before merge (PRD R6, R7, R13).
- [ ] On a passing run, each koto job that runs several suites ends green and its step summary lists every suite it is responsible for as `passed` or `skipped`, none missing (PRD R7, R8).
- [ ] `.claude/shirabe-extensions/work-on.md` and any comment in the workflows or scripts that names a removed koto job are updated to the new job names, and the pull request has a `## Workflow changes` section that the repository's `scripts/check-workflow-reservations.sh` check accepts; the description also says whether any branch protection or ruleset change is asked of the admin, or that there is none (PRD R23).
- [ ] No workflow file gains a `uses:` reference to an action koto didn't already use, no `runs-on` names a self-hosted or larger runner, and the diff touches no file outside koto's `.github/`, `scripts/ci/`, `.claude/shirabe-extensions/` and the documents that named the old jobs (PRD R22).

**Dependencies**: Issue 4

### Issue 6: ci(shirabe): put one concurrency block on every pull-request workflow

**Repo**: tsukumogami/shirabe

**Group**: concurrency

**Goal**: Give every shirabe workflow that runs on a pull request one identical run-ID concurrency block (the macOS floor watchdog is the one named exception), and add `scripts/check-ci-layout.sh` to enforce it along with unique workflow names.

**Acceptance Criteria**:
- [ ] The block below appears verbatim at the top level of every file in `.github/workflows/` whose triggers include `pull_request` or `pull_request_target`, except `macos-floor-watchdog.yml`; a command listing those files and whether each has a workflow-level `concurrency` block shows none without one, and its output is pasted in the pull request (PRD R9).
  ```yaml
  concurrency:
    group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}
    cancel-in-progress: ${{ github.event_name == 'pull_request' }}
  ```
- [ ] No file in `.github/workflows/` contains the string `github.sha` inside a `concurrency` block, and `grep -rn 'event.pull_request.number || github.sha' .github scripts` returns nothing (PRD R10).
- [ ] `macos-floor-watchdog.yml` keeps its group expression byte-identical (`${{ github.workflow }}-${{ github.event_name == 'pull_request' && github.ref || 'main' }}`) and its `cancel-in-progress` becomes `${{ github.event_name == 'pull_request' }}`, so the non-pull-request group still serializes runs and a newer pending run replaces an older one (PRD R10).
- [ ] No file whose triggers include `workflow_call` contains a `concurrency` block, and `check-ci-layout.sh` fails when a fixture file with both `workflow_call` and a concurrency block is present (PRD R11).
- [ ] `cancel-closed-pr-macos-runs.yml` carries the standard block, and every workflow that also runs on a push, schedule or dispatch evaluates `cancel-in-progress` to false for those events (PRD R10).
- [ ] `scripts/check-macos-floor-legs.sh` pins the run-ID text, and `scripts/check-macos-floor-legs_test.sh` passes; it fails if a workflow still uses the `github.sha` form.
- [ ] `scripts/check-ci-layout.sh` exists, is executable, exits 0 on the repository, and exits non-zero with the file name in its output for each of these cases in a test fixture: a pull-request workflow missing the block, a block with a changed expression, and two workflow files with the same `name:` (PRD R9). It names `macos-floor-watchdog.yml` as its only exception.
- [ ] A test file `scripts/check-ci-layout_test.sh` covers the passing case and every failing case above, and a workflow runs the guard and the test on every pull request with the same concurrency block and no `paths` filter. That workflow is temporary: Issue 9 moves the guard and its test into the `static-checks` list and deletes it.
- [ ] After pushing a second commit to the pull request while the first commit's runs are queued or in progress, every first-commit run that had not completed ends with conclusion `cancelled` and the second commit's runs end with a conclusion other than `cancelled`; the run IDs are listed in the pull request (PRD R9).
- [ ] While that happens, a run in progress for a different pull request in shirabe is not cancelled (PRD R9).
- [ ] `pr-body / pr-body` and `check-skill-requires` still report a result on the head commit of the pull request after the re-push, and the workflows that produce them still have no `paths` or `paths-ignore` filter (PRD R12).
- [ ] After merge, two pushes to `main` less than one minute apart both run to a conclusion other than `cancelled` (PRD R10).
- [ ] Must deliver: `scripts/check-ci-layout.sh` with its block-present check (watchdog as the named exception) and unique-names check, plus its test file, in a form item 8 can extend with further checks (required by Issue 8)

**Dependencies**: None

### Issue 7: feat(scripts): give the suite runners concurrency, per-suite reporting and path skipping

**Repo**: tsukumogami/shirabe

**Group**: runner

**Goal**: Write `scripts/lib/suite-run.sh`, move shirabe's four suite runners onto it, and add `run-suites.sh --list` and `--report-not-run`.

**Acceptance Criteria**:
- [ ] `scripts/lib/suite-run.sh` exists, is sourced (not executed) by `scripts/run-suites.sh`, `skills/coordinate/scripts/run-tests.sh`, `scripts/check-skill.sh` and `scripts/check-bash-floor.sh`, and `bash scripts/check-bash-floor.sh` still exits 0 with the library and its test in the checked set (PRD R7, R21).
- [ ] With `SUITE_JOBS=4`, the library's test runs a list of suites that each print several lines and shows each suite's output printed whole between its own `::group::<suite>` and `::endgroup::` lines, with no line from another suite inside the group; with `SUITE_JOBS` unset it runs one at a time in file order (PRD R21).
- [ ] A test list with two failing suites and one passing suite, run with `SUITE_JOBS=2`, exits 1, emits exactly one `::error title=<suite>::` line per failed suite naming that suite and its exit code, and still runs and reports the passing suite and any suite listed after the first failure (PRD R6).
- [ ] The step summary (a file named by `GITHUB_STEP_SUMMARY`, or stdout when unset) holds one table with columns `suite`, `result`, `seconds`, and a row for every suite on the list with a result of exactly `passed`, `failed`, `skipped` or `not run`; a test counts the rows against the entries and fails if one is missing (PRD R6, R7, R8).
- [ ] A suite whose output contains a `command not found` line fails even when its exit code is 0, as the existing runners do, and a suite that exits non-zero without it is also `failed` (PRD R6).
- [ ] A list entry flagged `alone` runs after the concurrent batch with nothing else running: the test shows an `alone` suite's start and end times do not overlap any other suite's when `SUITE_JOBS=4`, and `alone` entries run in file order (PRD R21).
- [ ] Path skipping: with `SUITE_BASE` set to a valid commit and a diff touching only some entries' globs, untouched entries appear as `skipped` and touched ones as `passed`; with `SUITE_BASE` unset, or an entry whose paths are `*`, the suite runs (PRD R8).
- [ ] Path skipping fails closed: with an unknown `SUITE_BASE`, or in a shallow clone where the diff cannot be computed, nothing is skipped; and a diff that touches the list file, `scripts/lib/suite-run.sh`, a runner, `scripts/ci/skill-paths.tsv`, a file under `.github/actions/` or a file under `.github/workflows/` also skips nothing (PRD R8).
- [ ] `SUITE_EVENT` leaves out entries not listed for that event, `SUITE_READY` other than `1` skips `ready-only` entries, and `SUITE_SLICE=i/n` still selects the same suites as before the change, checked against the existing `scripts/lib/suite-slice_test.sh` still passing (PRD R3, R21).
- [ ] `bash scripts/run-suites.sh --list <file>` reads the five-field `name | events | paths | flags | command` format, ignores blank and `#` lines, and exits 2 before running anything on a malformed line or a duplicate name; exit codes are 0 all passed or skipped, 1 a suite failed, 2 usage.
- [ ] `bash scripts/run-suites.sh --list <file> --report-not-run` runs no suite command, writes a summary with every suite of the list as `not run`, emits `::error title=setup::`, and exits 1; a test uses a list whose commands would create a marker file and asserts the marker is absent.
- [ ] Without `--list`, `scripts/run-suites.sh`, `run-tests.sh`, `check-skill.sh` and `check-bash-floor.sh` keep their existing arguments and behavior: each existing `*_test.sh` for them passes unchanged, and each runs the same set of suites as before (a count of suites run before and after, compared in the pull request) so none is silently dropped (PRD R3, R5).
- [ ] The new library test (`scripts/lib/suite-run_test.sh`) is itself run by shirabe's existing test runner and passes under `bash --version` 3.2 in the bash floor check, with no use of `mapfile`, `wait -n`, associative arrays or `${var,,}`.
- [ ] The pull request lists the suites that run `alone` and the reason for each, or states that none of shirabe's current lists needs the flag (PRD R21).
- [ ] Must deliver: `scripts/lib/suite-run.sh`, `run-suites.sh --list` and `run-suites.sh --list <file> --report-not-run` with the exit codes, list format and environment variables above (required by Issue 8).

**Dependencies**: None

### Issue 8: ci(shirabe): record former filters, guard the layout, and add composite setup actions

**Repo**: tsukumogami/shirabe

**Group**: runner

**Goal**: Record every shirabe pull-request job's events and path filter, extend the layout guard to check list coverage, paths and permissions against that record, and add the two local composite setup actions.

**Acceptance Criteria**:
- [ ] A test re-derives every row of `scripts/ci/former-filters.tsv` (workflow, job, events, path globs, and the draft, macOS-on-ready and koto-pin conditions) from the workflow files at the merge base and fails on any field that differs, not only on a differing row count. A fixture row whose path filter is narrowed, replaced by `*` or missing an event makes it exit non-zero and name the row (PRD R3, R4). The test reads the workflow files from the commit the record names in its header (the merge base of this pull request), so it keeps working after later issues delete those files.
- [ ] `scripts/ci/former-filters.tsv` has one row for every job in every workflow file under `.github/workflows/` whose triggers include `pull_request`, recorded as it stands on the branch before any workflow is deleted. Each row gives the former workflow, the job, the events it runs on and its path filter (or `*`). A check run in the pull request prints the row count and the count of pull-request jobs found by scanning the workflow files, and the two are equal (PRD R3).
- [ ] Rows for jobs that also run on a push to the default branch, a schedule or a dispatch list those events, so a later list entry can be compared event by event (PRD R3).
- [ ] Rows for jobs that skip draft pull requests, run on macOS for ready pull requests only, or pin a koto release carry that condition in the record, so the merged jobs can be checked against it (PRD R4).
- [ ] `scripts/check-ci-layout.sh` exits 0 on the current tree and exits non-zero on a fixture in which a `scripts/` or skill `scripts/` suite is run by no list and not by the skill gate; the failure message names the suite (PRD R3, R16).
- [ ] The guard exits non-zero, naming the entry, on a fixture where a list entry's paths are narrower than the recorded filter of the workflow it came from, and exits 0 on a fixture with equal or wider paths (PRD R3).
- [ ] The guard exits non-zero on a fixture where a pull-request workflow job lacks an explicit `permissions: contents: read` (or declares a wider scope), and exits 0 when each merged job declares it. The `cancel` and `watchdog` workflows, which need write scopes, are excluded from that rule (PRD R23).
- [ ] The guard's test script (named like the repository's other `*_test.sh` files) runs under `bash` and passes, with one fixture per property above, plus a fixture that drops a suite from a list entry silently and one that renames a recorded job, each making the guard fail.
- [ ] The guard includes, and does not weaken, the concurrency-block check and the unique-workflow-name check from Issue 6: both still fail on their existing fixtures after this item's change (PRD R9).
- [ ] The guard reads list files through the format that Issue 7 defines (`name | events | paths | flags | command`), so a list file that `run-suites.sh --list` accepts is accepted by the guard, and a malformed line is reported as a usage error (PRD R3).
- [ ] `.github/actions/setup-suites/action.yml` and `.github/actions/setup-floor-koto/action.yml` exist as `composite` actions. `setup-suites` has an input for each of jq, yq (at the pinned version), the Rust toolchain, the cargo cache, the `shirabe` build, tsuku and the newest koto; `setup-floor-koto` installs the floor release and asserts its exact version (PRD R4).
- [ ] Both composite actions reference only third-party actions the repository already uses, pinned as they are pinned today, and pass inputs to scripts through `env:`; a grep of the two files for `uses:` shows no action absent from the existing workflows (PRD R22).
- [ ] The existing workflow guards (`check-macos-floor-setup.sh`, `check-macos-floor-legs.sh`, `check-tsuku-install-token.sh`, `check-suite-slices.sh`) and their tests still pass unchanged, and no existing workflow file other than ones the guard needs is modified, so the tree has no half-converted setup (PRD R16).
- [ ] `.claude/shirabe-extensions/verification-map.json` is not changed in this item, and its check against the workflow files still passes (PRD R15).
- [ ] Must deliver: `scripts/ci/former-filters.tsv` covering every pull-request job, and `scripts/check-ci-layout.sh` checking list coverage, paths and permissions against it, in place before any workflow file is deleted (required by Issue 9).
- [ ] Must deliver: the `setup-suites` and `setup-floor-koto` composite actions with the inputs listed above, ready for the new static-checks workflow to call (required by Issue 9).
- [ ] The guard's concurrency rule no longer asks a workflow triggered only by `pull_request_target` for the standard block, whose `cancel-in-progress` expression is false for that event, so runs would queue and a third arrival would silently displace the pending one. Either the cancel expression covers both events or `pull_request_target` is left out of the rule until such a workflow exists; a fixture per case shows the chosen behavior, and the comment above the block says what it does (PRD R9).
- [ ] The guard fails a pull-request workflow with a job-level `concurrency` block whose group equals the workflow-level group, a shape that deadlocks, and the macOS floor watchdog's own block still passes; one failing and one passing fixture (PRD R9).
- [ ] Malformed input (a multi-document YAML file, `jobs` given as a list) makes the guard exit 2 with a one-line message naming the file, not exit 1 with a traceback; a harness case for each (PRD R16).
- [ ] The comment above the concurrency block in `.github/workflows/cancel-closed-pr-macos-runs.yml` describes that workflow, which fires only on `closed`, and no longer speaks of a newer push superseding the run.
- [ ] The pull request states what was decided, and why, on two points: whether the `concurrency-sha` rule keeps banning `github.sha` in every workflow's concurrency block or only in those a pull request triggers, and how `.github/workflows/check-ci-layout.yml` gets `yq` without a download on every pull request (a tool the runner image already has, or a cached copy); the code matches the decision.
- [ ] `setup-suites` installs tsuku at most once per job and koto at most once per job, and makes one bounded retry of each install step when the first attempt fails, so a transient download error at setup does not fail the job; the action's file shows the retry and its bound, and nothing retries a suite (PRD R6, R22).

**Dependencies**: Issue 6, Issue 7

### Issue 9: ci(shirabe): run the checkout-only checks as one static-checks job

**Repo**: tsukumogami/shirabe

**Group**: static-build

**Goal**: Create `ci-static.yml` with one `static-checks` job that runs every checkout-only check from `scripts/ci/static-checks.list`, and delete the pull-request workflow files it absorbs.

**Acceptance Criteria**:
- [ ] `.github/workflows/ci-static.yml` exists with one job `static-checks` on `ubuntu-latest`, triggered on `pull_request` and on `push` to `main`, with `permissions: contents: read`, the standard concurrency block from the guard, and no use of `pull_request_target` or `workflow_run` (PRD R9, R22).
- [ ] `scripts/ci/static-checks.list` exists and `bash scripts/run-suites.sh --list scripts/ci/static-checks.list` runs it locally and exits 0 on a clean tree; every entry name is unique and matches the runner's allowed name pattern (PRD R3).
- [ ] The pull request carries a table with one row per absorbed job, naming the list entry that runs it, its command, and a step name or log line from a real run of `static-checks` showing it executed. The groups covered are: the one-script workflows, the template checks, the workflow guards, the review-shadow classes and suite, the eval pass-rate, scheduled-eval and release-eval checks, the ablation figure, fixture and public-content checks, the criteria checks, the rule registry (all four former slices) and the docker bash 3.2 floor (all four former jobs). Running `scripts/check-ci-layout.sh` reports no absorbed command missing from the list (PRD R3, R18).
- [ ] Each list entry's events and path globs are no narrower than the recorded filter of the workflow it came from in `scripts/ci/former-filters.tsv`, and the layout guard passes; any former job that also ran on a push to `main`, a schedule or a dispatch has that event on its entry, and `ci-static.yml` triggers on it (PRD R3, R4).
- [ ] The three checks from former workflows that guard the repository on every pull request with no path filter (`shipped-paths`, `check-status-words`, and the workflow guards) still run on every pull request, with no `paths` filter on `ci-static.yml`, including a pull request that touches only `docs/` (PRD R3, R12).
- [ ] On a scratch commit that makes two suites of `static-checks` fail, the job is red, the log has one `::error title=<suite>::` annotation for each failed suite, the step summary lists both as `failed` and every other entry as `passed` or `skipped`, and suites ordered after the first failure still print log output (PRD R6, R7, R8).
- [ ] On a scratch commit that breaks the shared setup of `static-checks`, the job is red, its summary lists every entry as `not run`, and the log shows no suite started (PRD R7).
- [ ] On a pull request touching only some suites' paths, the summary lists the untouched path-filtered entries as `skipped` and the touched ones as `passed`; on a passing run every entry appears in the summary as `passed` or `skipped`, none missing (PRD R7).
- [ ] Three completed runs of `static-checks` on one head commit report the same result for every entry, the median job duration is at most 25 minutes, and any entry flagged `alone` is named in the pull request with the reason (PRD R19, R21).
- [ ] The absorbed workflow files are deleted and `ls .github/workflows` no longer lists them; `check-skill-requires.yml`, `validate-pr-body.yml`, `validate-lifecycle.yml`, `validate-shirabe-docs.yml`, `check-skill-gate.yml`, `check-koto-entry-floor.yml` and `build-and-test.yml` are untouched except by the later items; the macOS floor guards still pass on the files that remain (PRD R12, R14, R16).
- [ ] `.claude/shirabe-extensions/verification-map.json` no longer names a deleted workflow: its `shipped-paths` and `check-status-words` entries point at `ci-static.yml` and `static-checks`, the test that checks the map against the workflow files passes, and every workflow and job it names exists (PRD R15).
- [ ] The guards that read the deleted files (`check-suite-slices.sh`, `check-macos-floor-legs.sh`, `check-macos-floor-setup.sh`, `check-bash-floor_test.sh` and any other that names them) pass on the new layout, and a fixture that breaks each property they enforce still makes the matching check fail (PRD R16).
- [ ] No workflow file gains a `uses:` reference to an action the repository did not already use, no `runs-on` names a self-hosted or larger runner, and the pull request states the started-job count for its own runs and that the repository's branch protection and ruleset settings are unchanged (PRD R22, R23).
- [ ] The pull request says that open pull requests must merge `main` after this lands, because the verification map changes.
- [ ] Must deliver: `ci-static.yml` and `static-checks.list` merged with the verification map entries for `shipped-paths` and `check-status-words` already moved, so the map change for `check-rustfmt` is the only one left (required by Issue 10).
- [ ] A list entry answers for a recorded job by carrying its name: the job's identifier when it is unique in `scripts/ci/former-filters.tsv`, else `<workflow file stem>/<job>`. The layout guard's `recorded-job` and `list-paths` rules pass on the new list with every absorbed job's row answered (PRD R3).
- [ ] The layout guard also compares each list entry's events, push paths and recorded conditions (draft-skip, macOS on ready only, koto pin) with the record, not only its pull-request paths: a fixture that drops the `push` event from an entry whose recorded job ran on push, and one that drops a recorded condition, each make the guard fail and name the entry (PRD R3, R4).
- [ ] `static-checks` does its setup through `.github/actions/setup-suites`, so tsuku and koto install at most once in the job with one retry each, and a `--report-not-run` step reports every entry as `not run` when setup fails (PRD R7).

**Dependencies**: Issue 8

### Issue 10: ci(shirabe): fold the binary and newest-koto suites into build-and-test

**Repo**: tsukumogami/shirabe

**Group**: static-build

**Goal**: Widen `build-and-test.yml` and its list so one job runs the format check, PLAN-doc validation, the tsuku recipe checks, and every non-skill suite that needs the `shirabe` binary or the newest koto, and update the hosted-verification map to name the merged jobs.

**Acceptance Criteria**:
- [ ] `scripts/ci/build-and-test.list` exists and holds one entry per former command: `cargo test`, `cargo fmt --all --check`, PLAN-doc validation, the tsuku recipe strict-validate and install check, the design, plan and hop-complete suites, template compile and compat, the koto-open, preflight and skill-session suites outside any skill, the koto contract suite, the run-evals and eval-shape tests, the check-skill and skill-gate self-tests, the ablation tests, and the recorded-baseline check; `bash scripts/run-suites.sh --list scripts/ci/build-and-test.list` runs locally and lists each by name in its summary table (PRD R3, R7).
- [ ] The pull request carries a table with one row per former job absorbed here, naming the entry that now runs it, its command, and a log group or step-summary line from a real run of `build-and-test` showing it executed; no command from those jobs is missing from `build-and-test` or `static-checks`, except duplicates the pull request names with both former job names, the runner image and tool versions (PRD R3, R5, R18).
- [ ] Each entry carries the events and path globs of its former workflow, and for every absorbed workflow that also ran on push to main, schedule or dispatch, the entry's events still include that event; `check-ci-layout.sh` passes, so no entry's paths are narrower than the recorded former filter (PRD R3, R16).
- [ ] The contract suite still runs against each of the three koto releases it pinned before, and the job log prints each exact version before the suites that use it, with the pinned versions and checksum verification unchanged (PRD R4).
- [ ] On a pull request that touches a path only some entries watch, the step summary lists the untouched entries `skipped` and the touched ones `passed`; on a passing full run every entry appears as `passed` or `skipped` with none missing (PRD R7, R8).
- [ ] A scratch commit that breaks two suites in the job produces a failed job, one error annotation per failed suite naming it, a summary listing both `failed`, and log output from suites after the first failure; a scratch commit that breaks the `cargo build` step produces a failed job whose summary lists every entry `not run` (PRD R6, R7, R8).
- [ ] Any suite in the list that binds a fixed port, writes a shared directory or asserts a wall-clock bound is flagged `alone`, and the pull request names each such suite and why; three completed runs on one head commit report the same result for every suite (PRD R21).
- [ ] `.claude/shirabe-extensions/verification-map.json` `always_required` names `ci-static.yml` / `static-checks` and `build-and-test.yml` / `build-and-test`, the `check-skill` hosted entry is unchanged, and the test that checks the map against the workflow files passes, so every workflow and job the map names exists (PRD R15).
- [ ] The absorbed workflow files (including `check-rustfmt.yml`, `check-plan-docs.yml` and `validate-tsuku-recipe.yml`, where each exists) are deleted, and `git grep` finds no remaining reference to a deleted file or its job name in guards, scripts or comments (PRD R16).
- [ ] `build-and-test` still reports under that name on every pull request and push to main, declares `permissions: contents: read`, takes the token only for the `tsuku install` step, and the edited workflow adds no `uses:` action the repository didn't already use and no non-`ubuntu-latest` runner (PRD R22).
- [ ] The Actions API reports the job's median execution time is at most 25 minutes over at least three completed runs, and its runner-minutes plus those of the jobs it absorbed do not exceed the before figure (PRD R19, R20).
- [ ] The pull request has a section on settings changes saying there is none, and says open pull requests need to merge main to be verified against the updated map (PRD R15, R23).
- [ ] Must deliver: `build-and-test` as the job that builds `shirabe` and holds every non-skill suite, with the verification map already updated, so no later skill-gate change has to touch the map (required by Issue 11).
- [ ] Must deliver: `scripts/ci/build-and-test.list` with the commands of the former per-skill workflows that were not skill suites moved by name, such as the template compat check (required by Issue 11).
- [ ] Must deliver: the setup of the floor koto release left untouched and `build-and-test`'s composite-action setup in place, so the floor workflow can be rewritten independently (required by Issue 12).
- [ ] List entries follow the naming the static list set: an entry answers for a recorded job by carrying its name (the job id when unique in the record, else `<workflow file stem>/<job>`), and a job split into parts is named `<job>@<part>`. A Python entry that imports from the tree sets `PYTHONDONTWRITEBYTECODE` (PRD R3).
- [ ] Moving a job the record holds with a koto pin or a macOS leg (the contract and ablation jobs) extends the layout guard's `list-conditions` rule so the entry is checked against the recorded condition instead of refused, with a fixture that drops the pin and fails (PRD R4, R16).
- [ ] `build-and-test` does its setup through `.github/actions/setup-suites` (one tsuku install and one koto install per job, one retry each) and reports every entry as `not run` when setup fails (PRD R7).

**Dependencies**: Issue 9

### Issue 11: ci(shirabe): make the skill gate the one runner of skill suites

**Repo**: tsukumogami/shirabe

**Group**: gate-floor-macos

**Goal**: Make the skill gate's four `skill-gate-suites` slices the only place a skill's script suites run on Linux, by adding a per-skill path table the gate selects on, proving per skill that the gate runs what the skill's own workflow ran, and deleting the per-skill workflows' Linux jobs.

**Acceptance Criteria**:
- [ ] `scripts/ci/skill-paths.tsv` exists with one row per skill that has a per-skill workflow, and each row's globs equal that workflow's `pull_request.paths` list as it stood before this change (for example `skills/coordinate/**`, `scripts/koto-open.sh`, `scripts/lib/**` for coordinate). A test or check compares the table against the recorded former filters and fails when a row is narrower (PRD R3).
- [ ] The gate's suite part selects a skill when any changed path matches that skill's row, while its checks part keeps today's narrower `skills/<skill>/` selection: `SKILL_GATE_BASE=<sha> SKILL_GATE_PART=suites bash scripts/skill-gate.sh --list` on a change touching only `scripts/lib/` lists the suites of every skill whose row contains a `scripts/lib/**` glob, and the same command with `SKILL_GATE_PART=checks` does not (PRD R3).
- [ ] The implementing pull request carries a per-skill identity table: for each deleted Linux job, the old workflow's commands beside the gate's commands for the same suites, the runner image, and the koto version each printed in a real run. Every skill where the two differ either shows the gate's runner changed to match the stricter one (restricted PATH, shadowed `gh` and `koto`, unset tokens, `GITHUB_TOKEN`) or keeps that suite in a job of its own (PRD R5).
- [ ] No per-skill suite is dropped: for each of the 12 per-skill workflows, the set of suites its Linux job ran appears in the gate's `--list` output on a change touching a path from its former filter, and the PR shows the diff of the two sets as empty or as named R5 duplicates. The coordinate engine and offline suites, all eight former slices, are covered (PRD R3).
- [ ] Commands the per-skill workflows ran besides the skill's suites (`check-pr-output_test.sh`, `step-detail-check_test.sh`, `squash-message_test.sh`, the template compat check) are not deleted with the workflow: each is a named entry in the `static-checks` or `build-and-test` list with the old workflow's paths, or the PR names the earlier item that already moved it (PRD R3).
- [ ] On a shirabe pull request that touches a single skill's scripts, every suite the former workflows would have run appears in a started `skill-gate-suites` job's log, and the job summary lists the untouched skills' suites as `skipped` rather than omitting them (PRD R3, R7).
- [ ] The Linux jobs of the per-skill workflows are gone: the Actions API shows no job from those workflows on a draft pull request touching every former path, and the macOS legs they carried still run on the ready pull request and on every other event they ran on, as macOS-only jobs in the same per-skill workflows. Those jobs stay as this item leaves them through the plan's first stage; only the held Issue 16 would move them, so no macOS floor suite is lost (PRD R3, R4).
- [ ] On a draft pull request touching every former filter's paths, the Actions API reports `skill-gate-suites` slices 1 to 4 and `skill-gate (ubuntu-latest)` as started, and the check name `skill-gate (ubuntu-latest)` is unchanged; the Linux job total for the head commit is 14, or the pull request names each job above 14, the suite that needed it and why, with the total at most 16 (PRD R1, R12, R15).
- [ ] The gate's slices still run every suite exactly once: `scripts/check-suite-slices.sh` passes on the new workflow, and a fixture that drops a suite from one slice makes it fail (PRD R16).
- [ ] For three completed runs on one head commit, each `skill-gate-suites` job reports the same result for every suite, and the median execution time of each slice is at most 25 minutes; the PR lists the times (PRD R19, R21).
- [ ] `.claude/shirabe-extensions/verification-map.json` still names only workflows and jobs that exist, and the test that checks the map against the workflow files passes, since `skill-gate (ubuntu-latest)` and the per-skill entries it lists are touched by this change (PRD R15).
- [ ] The guards that read the deleted jobs (`scripts/check-macos-floor-legs.sh`, `scripts/check-suite-slices.sh`, `scripts/check-macos-floor-setup.sh`) pass on the new layout, and no suite that appears in a `scripts/bash-floor/*.list` falls out of every list or the gate (PRD R16).
- [ ] Must deliver: `scripts/ci/skill-paths.tsv` with each former workflow's path globs verbatim, and a statement of which per-skill workflows still hold macOS legs, so the floor lists can take those globs (required by Issue 16; Issue 13 and Issue 15 read the statement to leave those legs untouched).
- [ ] Must deliver: `check-skill-gate.yml` with its Linux job set final (four `skill-gate-suites` slices plus `skill-gate (ubuntu-latest)`) and no `ready_for_review` dependency for Linux suites (required by Issue 16).
- [ ] Must deliver: the floor guards (`scripts/check-macos-floor-legs.sh`, `scripts/check-suite-slices.sh`) accept a job that runs on macOS alone (`runs-on: macos-latest`, no `os` in its matrix) under a job-level draft condition, with the trigger types that let a draft-to-ready flip start it, and still fail such a job with any other condition or none; one passing and one failing fixture per guard (PRD R16; required by Issue 15).
- [ ] `scripts/check-skill.sh` starts each skill suite through the suite runner library's `suite_run_direct`, so a suite the gate runs gets the default SIGINT and SIGQUIT a direct run has. Its own background launcher no longer hands suites ignored signals, and a test fails without it (PRD R5).
- [ ] The five entries that `scripts/ci/build-and-test.list` runs while their former jobs still exist for their macOS matrices (`test-plan-scripts`, `test-koto-open`, `test-preflight-scripts`, `test-skill-session`, `test-check-skill`), and the rule-registry suites that `static-checks.list` runs beside `check-rule-registry.yml`'s Linux legs, are named in the pull request as running twice until the macOS item removes the Linux legs, or this item removes the Linux leg where no guard pins it (PRD R5).

**Dependencies**: Issue 10

### Issue 12: ci(shirabe): run the koto floor suites in two slices

**Repo**: tsukumogami/shirabe

**Group**: gate-floor-macos

**Goal**: Replace the nine jobs of `check-koto-entry-floor.yml` with one `entry-floor` job driven by `scripts/ci/entry-floor.list` and run in two slices on the floor koto release.

**Acceptance Criteria**:
- [ ] `scripts/ci/entry-floor.list` exists and `bash scripts/run-suites.sh --list scripts/ci/entry-floor.list` runs it locally; every command of the former legs is an entry: the compile of the six shipped templates, `scripts/check-koto-release.sh`, `scripts/run-suites_test.sh`, the shared entry and preflight suites, the scope, execute, deliver and work-on koto-backed suites, and `skills/coordinate/scripts/run-tests.sh --engine` (PRD R3).
- [ ] The pull request carries a table with one row per former job (`entry-floor` legs shared, scope, execute, deliver, work-on, and `entry-floor-coordinate` slices 1 to 4), the list entry that absorbs it, and a step name or log line from a real run showing it executed (PRD R3, R18).
- [ ] `.github/workflows/check-koto-entry-floor.yml` has one job, `entry-floor`, with `slice: [1, 2]`, so a pull request starts exactly 2 jobs from this workflow; the Actions API count for one `synchronize` event on a commit touching a path in its filter is 2 (PRD R1).
- [ ] The slices together run every list entry exactly once: across the two jobs' summaries, each entry appears as `passed` once and no entry is `skipped` or missing, including the four coordinate engine slices now run as part of the one list (PRD R3, R7).
- [ ] The job installs the floor release through the setup-floor-koto composite action or equivalent steps, and a log line before the first suite prints the exact version read from `scripts/assert-koto-floor.sh --print-floor` and asserts `koto version` equals it; a run where koto on PATH differs from the floor exits non-zero (PRD R5).
- [ ] The workflow's `pull_request.paths` list is no narrower than the former filter (every glob in it is kept, including `skills/plan/scripts/**`, `references/**`, `scripts/lib/**`, `crates/**` and `.tsuku.toml`), and `check-koto-entry-floor.yml` itself is still listed (PRD R3).
- [ ] The workflow declares `permissions: contents: read`, carries the standard concurrency block with the `github.run_id` fallback, and has no `os` matrix or macOS leg (PRD R9, R10).
- [ ] On one completed run the pull request gives each slice's duration, and neither exceeds 25 minutes (PRD R19).
- [ ] The macOS legs of five suite lists are removed from pull requests and from pushes: rule-registry, plan, deliver, offload-baseline and jev-withhold (`check-rule-registry.yml`, `check-plan-scripts.yml`, `check-deliver-scripts.yml`, `check-offload-baseline.yml` and the `withhold` job of `check-jev-criteria.yml`). The pull request names the macOS-sensitive code the five lists' suites exercise (the PRD lists what the read found); the legs are removed regardless. Each removed list is still in the scheduled floor's matrix (`scripts/check-macos-floor-setup.sh --suites` prints it), its Linux suites still run from a list entry or the skill gate, and the floor guards and the layout guard pass with a fixture that fails when a removed list also leaves the scheduled floor. `test-pr-workflow-content` keeps its macOS leg (the PRD's decision on five suite lists; it amends R3 and R4 for those lists only).
- [ ] The suites that need the machine to themselves, if any, are flagged `alone` in the list and named with the reason in the pull request, or the pull request states there are none (PRD R21).
- [ ] `bash scripts/check-suite-slices.sh`, `bash scripts/koto-minimum-consistency_test.sh` and `bash scripts/check-ci-layout.sh` (if present on the branch) exit 0 on the new layout; `check-suite-slices.sh` no longer names `entry-floor-coordinate` and instead checks the `entry-floor` slice matrix (PRD R16).
- [ ] Must deliver: `scripts/ci/entry-floor.list` and the `entry-floor` job in `check-koto-entry-floor.yml` with its `slice: [1, 2]` matrix, with floor setup in a step sequence that the macOS workflow can share (required by Issue 16).

**Dependencies**: Issue 10

### Issue 13: ci(shirabe): move the scheduled macOS floor onto the shared setup and fix cancel-on-close

**Repo**: tsukumogami/shirabe

**Group**: gate-floor-macos

**Goal**: Move `macos-floor.yml` (the scheduled run) onto `.github/actions/setup-suites`, fold its suites that take under two minutes into one job, rewrite `scripts/check-macos-floor-setup.sh` to match, and make the job that cancels a closed pull request's macOS runs cancel only runs created before the close event. It leaves every macOS leg on pull requests and pushes as it is. Besides Issue 11, it waits on the first part of the separate work on the scheduled floor, which is outside this plan and has to be on `main` first.

**Acceptance Criteria**:
- [ ] The first part of the separate work on the scheduled floor is merged to `main` before this change is, and the pull request names the commit. This change keeps what that work put in `macos-floor.yml` and the watchdog; its diff to those files is limited to the setup steps, the folded job and what the fold needs.
- [ ] `macos-floor.yml` sets up through `.github/actions/setup-suites` and its `on:` block is unchanged, so it still runs on its schedule and dispatch events (PRD R3, R16).
- [ ] The floor suites whose run takes under two minutes in the scheduled run are run by one job, and every other suite keeps a job of its own. Which suites those are is measured, not assumed: the pull request lists each floor suite with its execution time from at least three completed scheduled or dispatched runs and marks the ones folded (PRD R19).
- [ ] Every suite that `scripts/check-macos-floor-setup.sh --suites` prints runs in exactly one job of a dispatched run of `macos-floor.yml` on this branch, and the folded job's log and summary name each suite it ran and its result, so a failing suite in the folded job is still named (PRD R3, R7).
- [ ] `bash scripts/check-macos-floor-setup.sh` is rewritten for the composite setup and the folded job and exits 0. It still fails when the scheduled run sets up a suite differently from the pull-request job that runs it, and when a floor suite is run by no job of the scheduled run: one fixture for each, plus its existing test file updated and passing. `--suites` and `--workflows` keep their output format (PRD R16).
- [ ] No macOS leg on a pull request or a push changes in this item: the diff touches no `os` matrix, no macOS-only job, no draft condition and no `pull_request` trigger types in any workflow other than `macos-floor.yml` and `cancel-closed-pr-macos-runs.yml` (PRD R3, R4).
- [ ] `scripts/cancel-closed-pr-runs.sh` cancels only runs created before the pull request's close time, which the workflow passes from the event through `env:`. Its test harness gains two cases: a run created before the close is cancelled, and a run created after it (a pull request closed and at once reopened) is left alone. The existing guards in that script (pull-request runs of this pull request only, never `main`, never `macos-floor.yml`) still pass their cases (PRD R4).
- [ ] `cancel-closed-pr-macos-runs.yml` still triggers on `closed` only, still carries the standard concurrency block, and its permissions are unchanged (PRD R9).
- [ ] `bash scripts/check-macos-floor-legs.sh`, `bash scripts/check-suite-slices.sh`, `bash scripts/check-bash-floor_test.sh` and `bash scripts/check-ci-layout.sh` exit 0 on the new layout (PRD R16).
- [ ] No workflow file touched by this change gains a `uses:` reference to an action the repository did not already use, and none names a self-hosted or larger runner (PRD R22).
- [ ] Must deliver: `macos-floor.yml` on `setup-suites` with the rewritten `check-macos-floor-setup.sh`, so a new pull-request floor job's setup is compared against the composite and not against copied steps (required by Issue 15).

**Dependencies**: Issue 11

### Issue 14: docs(shirabe): record the evidence and note the superseded suite-split requirements

**Repo**: tsukumogami/shirabe

**Group**: gate-floor-macos

**Goal**: Put shirabe's whole-change evidence in the pull request (former-job table, job counts, durations, runner-minutes, failure-reporting proofs, required-check re-trigger tests, unchanged settings) and add the supersession note under the Status heading of `docs/prds/PRD-shirabe-ci-suite-split.md`.

**Acceptance Criteria**:
- [ ] The pull request description carries a table with one row per former shirabe pull-request job across all four groups (concurrency, runner, static-build, gate-floor-macos): the job that now runs it, its commands, and for each command a step name or log line from a real run of the new job showing it executed (PRD R18). A former job with no row, or a row with no log reference, fails the criterion.
- [ ] Every duplicate that now runs once (for example a skill's suites in its own workflow and in the skill gate) is named with both former job names, the runner image and the tool versions of each, and no other absent command exists (PRD R3, R5). The table marks which commands ran on a push, a schedule or a dispatch and that the new workflow still triggers on that event.
- [ ] The description states the before count of 69 started jobs and, for a draft pull request touching a path in every former workflow's filter, the Actions API count for one `synchronize` event on one head commit: at most 16, all Linux, with the run's URL. It states whether the planned 14 holds and names any job above 14. On the same pull request marked ready, at most 16 Linux, and no more macOS jobs than before, plus one: the description states the macOS job count of the earlier ready pull-request run it compares with, names that run, and shows its own count is at most that figure plus the `macos-smoke` job (PRD R1).
- [ ] Per job, the description lists the execution times of at least three completed runs and their median: no shirabe Linux job above 25 minutes and no macOS job above 40, `macos-smoke` included (PRD R19).
- [ ] The description states the before runner-minutes figure with the earlier run it came from (the most recent pull-request run whose started jobs cover the same former workflows) and the runner-minutes of each of its own non-cold runs, none higher; cold runs (a cache restore logging no hit) are excluded on both sides (PRD R20). It also lists the suites that run `alone` and why (PRD R21).
- [ ] The description links scratch commits that show failure reporting on a multi-suite job: two failing suites give a red job, one error annotation per failed suite, a summary listing both as `failed` and the rest as `passed` or `skipped`, and log output from suites after the first failure; a broken shared build gives a red job whose summary lists every suite `not run` with no suite started; a passing run lists every suite as `passed` or `skipped` with none missing (PRD R6, R7, R8). The scratch commits are not part of the merged diff.
- [ ] The description records the required-check re-trigger tests: after a draft-to-ready flip and a ready-to-draft flip with no new commit, and after two body edits under ten seconds apart, `pr-body / pr-body` and `check-skill-requires` show the newest run's result and end green on the head commit (PRD R12). Their workflows still have no `paths` or `paths-ignore` filter.
- [ ] A section of the description states that the branch protection and ruleset settings were read from the settings API before and after and are identical, or names any change it asks the admin to consider (PRD R23). The diff adds no new `uses:` action reference and no self-hosted or larger `runs-on` value (PRD R22).
- [ ] `docs/prds/PRD-shirabe-ci-suite-split.md` has a note in its `## Status` section, after the status word, that names the requirements `docs/prds/PRD-ci-job-count.md` supersedes: R1 (separate parallel floor jobs per skill), R2 (at least two slices per coordinate list), R7 (a job name per list and slice) and R8 (the 15 and 25 minute limits), and that R14 gives way to R16 of the job-count PRD; `grep -n "PRD-ci-job-count" docs/prds/PRD-shirabe-ci-suite-split.md` matches it (PRD R24).
- [ ] The note is the only content change to that file: its other requirements are untouched, the first non-blank line under `## Status` is still the bare status word with the note in a paragraph after it, and `shirabe validate docs/prds/PRD-shirabe-ci-suite-split.md` exits 0. This item's own commit touches that file and nothing under `.github/`, `scripts/` or `skills/`; the scratch commits are reverted, so they add nothing to the pull request's net diff.
- [ ] The workflow guard checks and the verification-map test still pass on the branch (the same commands CI runs, exit 0), and the table's job names match jobs that exist in the merged layout (14 Linux started jobs, or at most 16 Linux with each job above 14 named; on macOS the legs that ran before, plus `macos-smoke`).
- [ ] The description says that the macOS part is at its first stage: the per-skill macOS legs are where Issue 11 left them, on ready pull requests and on pushes to `main`; the four-slice workflow (Issue 16) is held and not part of this pull request; and the ceiling of 4 macOS jobs is not claimed (PRD R1, R3, R4).

**Dependencies**: Issue 13, Issue 15

### Issue 15: ci(shirabe): add one macOS smoke job on ready pull requests

**Repo**: tsukumogami/shirabe

**Group**: gate-floor-macos

**Goal**: Add one job, `macos-smoke`, in a new `.github/workflows/macos-floor-pr.yml`, on ready pull requests only: it installs tsuku and koto, builds `shirabe`, and runs `scripts/check-bash-floor.sh --backend system` on the hooks list and on a smoke floor list that holds the skill-session and koto-open suites. It runs no `cargo test`: that runs on Linux, and the scheduled and release floors cover macOS, which keeps the one macOS job a ready pull request adds short. Every other macOS leg stays as it is.

**Acceptance Criteria**:
- [ ] `.github/workflows/macos-floor-pr.yml` exists, triggers on `pull_request` with types `opened`, `synchronize`, `reopened` and `ready_for_review`, carries the standard concurrency block verbatim, and has one job, `macos-smoke`, with `runs-on: macos-latest`, no `os` in a matrix, `permissions: contents: read`, and the job-level draft condition the floor guards accept (PRD R9, R16, R22).
- [ ] On a draft pull request the Actions API reports no started job from this workflow and `macos-smoke` appears as skipped; after the pull request is marked ready with no new commit, it reports exactly one. The ready pull request's started macOS job count is no more than the count of the earlier ready pull-request run the description names, plus one (PRD R1, R4).
- [ ] The job sets up through `.github/actions/setup-suites` (tsuku, the newest koto, the `shirabe` build), then runs `scripts/check-bash-floor.sh --backend system` on `hooks` and on the smoke suite, and no `cargo test`. A real run's log shows the koto version, the `/bin/bash` version line the floor runner prints, and the engine cases of the skill-session and koto-open scripts running with koto on the host, where the per-skill macOS legs skip them (PRD R16).
- [ ] The smoke floor list is a new file under `scripts/bash-floor/` whose `workflow:` line names `macos-floor-pr.yml` and whose scripts are those of `scripts/bash-floor/skill-session.list` and `scripts/bash-floor/koto-open.list`. A test script may be named in more than one floor list: `check-bash-floor.sh` reads each list by itself, and `check-macos-floor-legs.sh` takes the union of the lists as its set of floor scripts. The two existing lists and the legs that run them are unchanged, so their setup without koto is still what `check-macos-floor-setup.sh` compares for those suites, and the smoke suite's setup with koto is compared under its own name (PRD R3, R16).
- [ ] `bash scripts/check-macos-floor-legs.sh`, `bash scripts/check-macos-floor-setup.sh`, `bash scripts/check-suite-slices.sh`, `bash scripts/check-ci-layout.sh` and `bash scripts/check-bash-floor_test.sh` exit 0 on the new layout. The last one requires a workflow that runs a suite on the macOS floor to name that suite's list in its path filter; the workflow names both lists there, or the pull request says how that rule was changed for a workflow with no path filter and shows a fixture for it. A fixture of `macos-smoke` with no draft condition, and one that runs a floor script outside `check-bash-floor.sh --backend system`, each make the matching guard fail (PRD R16).
- [ ] `scripts/check-macos-floor-setup.sh --suites` lists `hooks` and the smoke suite, so the scheduled floor's matrix includes them, and a dispatched run of `macos-floor.yml` on this branch runs both with the setup `macos-smoke` gives them (PRD R16).
- [ ] `scripts/check-macos-floor-setup.sh --workflows` lists `macos-floor-pr.yml`, so `cancel-closed-pr-macos-runs.yml` finds the file and cancels a closed pull request's unfinished `macos-smoke` run (PRD R9).
- [ ] The per-skill macOS legs are untouched: on the ready pull request every macOS floor suite that ran on macOS before appears in the log of a macOS job, and no workflow's `push` trigger or macOS job changes, so a push to `main` runs on macOS what it ran before (PRD R3, R4).
- [ ] On this pull request, with the first-stage layout in place, a draft-to-ready flip and a ready-to-draft flip with no new commit each leave `pr-body / pr-body` and `check-skill-requires` showing the newest run's result on the head commit (PRD R12).
- [ ] The median execution time of `macos-smoke` over at least three completed runs on the ready pull request is under 40 minutes, and the pull request lists the times (PRD R19).
- [ ] No workflow file touched by this change gains a `uses:` reference to an action the repository did not already use, and none names a self-hosted or larger runner (PRD R22).
- [ ] Must deliver: the started macOS and Linux job counts per event for a draft and for the ready pull request, and the `macos-smoke` durations, from real runs on this pull request (required by Issue 14).

**Dependencies**: Issue 13

### Issue 16: ci(shirabe): move the macOS legs into one four-slice workflow (held)

**Repo**: tsukumogami/shirabe

**Group**: gate-floor-macos

**Goal**: Held: this item is not built in this plan's first stage. It is released only by the second-stage decision of the repository's owner, made on a week of data from the scheduled macOS floor, on whether the macOS legs become this four-slice workflow or a smaller macOS-only subset. If released as written, it turns `macos-floor-pr.yml` into the one four-slice macOS workflow for ready pull requests and for pushes to `main`, removes the `os` matrices, the macOS-only jobs and the `ready_for_review` triggers they needed, and updates the floor guards in the same change. Its sizing is not settled: four slices were sized at 19 to 28 minutes each from one sampled pull request (127 serial minutes) and an assumed 1.7x gain from running three suites at once, while a later measurement puts the macOS legs at about 236 serial minutes without the coordinate suite. The gain has to be measured, and the slice count re-derived from it, before this item is built.

**Acceptance Criteria**:
- [ ] The second-stage decision is recorded in `docs/designs/DESIGN-ci-job-count.md` (Decision 5) before any of this item is built, with the measured gain from running three suites at once on a macOS runner, the serial minutes it was measured on, and the slice count that follows; if that count is not 4, the figures in the criteria below change with it (PRD R1, R19).
- [ ] On this pull request, with the final layout in place, a draft-to-ready flip and a ready-to-draft flip with no new commit, and two body edits under ten seconds apart, each leave `pr-body / pr-body` and `check-skill-requires` showing the newest run's result on the head commit (PRD R12).
- [ ] `.github/workflows/macos-floor-pr.yml` triggers on `pull_request` with types `opened`, `synchronize`, `reopened` and `ready_for_review`, and on `push` to `main`, has one job named `macos-floor` with a `slice: [1, 2, 3, 4]` matrix, and carries the standard concurrency block verbatim, whose cancel expression is false for the push (PRD R3, R9, R10, R16).
- [ ] A push to `main` runs on macOS what it runs today. Every floor suite whose former job the record `scripts/ci/former-filters.tsv` lists with the `push` event runs in a `macos-floor` slice on a push to `main` that touches its former path filter, and the coordinate suites, which ran on macOS on pushes only and on no pull request, still run on the push and still do not run on a pull request. A suite whose former job had no `push` event need not run there. The pull request lists, per suite, the events it ran on before and runs on after, and a merge to `main` during review shows the slices starting (PRD R3).
- [ ] On a draft pull request that touches a floor list path, the Actions API reports zero started macOS jobs for the event, and `macos-floor` appears as skipped. After the same pull request is marked ready, the API reports exactly 4 started `macos-floor` jobs (and `macos-smoke` if the second-stage decision keeps it) and 14 started Linux jobs for that event; any Linux job above 14 is named with the suite that needed it, and the total is at most 16 (PRD R1, R4).
- [ ] Every suite named in a file under `scripts/bash-floor/` that ran on macOS on ready pull requests before this change appears in the log of one of the four `macos-floor` slices on the ready pull request, and each suite appears in exactly one slice. The pull request lists the suites against the slices (PRD R3, R4, R16).
- [ ] Each of the four slices' median execution time on the ready pull request is at most 40 minutes, and the pull request lists the four durations (PRD R19).
- [ ] Each `scripts/bash-floor/*.list` carries the path globs of the workflow it used to belong to, and its `workflow:` line names `macos-floor-pr.yml`. A scratch pull request that touches only one list's paths runs that list's suites and skips the others, and a change to a list file, the runner library or a workflow file skips nothing (PRD R3).
- [ ] No workflow under `.github/workflows/` other than `macos-floor-pr.yml` and `macos-floor.yml` contains a `macos-latest` leg or an `os` matrix that lists it. `check-skill-gate.yml` still produces a job named `skill-gate (ubuntu-latest)` from a one-element `os: [ubuntu-latest]` matrix, and the skill gate's own macOS suites and checks run as floor lists in the new workflow (PRD R4, R12).
- [ ] No Linux workflow keeps `ready_for_review` among its trigger types unless one of its list entries is `ready-only` or it carries a draft condition of its own. `bash scripts/check-ci-layout.sh` exits 0 on the new layout and exits non-zero on a fixture that keeps the trigger with no `ready-only` entry, and on a fixture that drops it while an entry is `ready-only` (PRD R16).
- [ ] `macos-floor.yml` still sets up through `.github/actions/setup-suites` and still triggers on its schedule and dispatch events, and `bash scripts/check-macos-floor-setup.sh` exits 0 confirming it sets up each suite the way `macos-floor-pr.yml` does. A fixture that changes one setup step in one of the two workflows makes the script exit non-zero (PRD R3, R16).
- [ ] `bash scripts/check-macos-floor-legs.sh`, `bash scripts/check-suite-slices.sh` and `bash scripts/check-bash-floor_test.sh` exit 0 on the new layout. A fixture per property makes the matching check fail: a macOS job running a suite outside `check-bash-floor.sh --backend system`, a floor-list suite missing from its Linux list, a suite in no slice or in two slices, and a macOS workflow with no concurrency block (PRD R16).
- [ ] `cancel-closed-pr-macos-runs.yml` reads the macOS workflow list from `scripts/check-macos-floor-setup.sh` and finds `macos-floor-pr.yml`, never cancels a push run or a run of `macos-floor.yml`, and still carries the standard concurrency block (PRD R9, R10).
- [ ] No workflow file touched by this change gains a `uses:` reference to an action the repository did not already use, none names a self-hosted or larger runner, and every job added or merged declares `permissions: contents: read` (PRD R22).
- [ ] The pull request states the started macOS and Linux job counts per event for a draft, for the ready pull request and for a push to `main`, and describes the macOS floor suites that moved, with their former workflow names (PRD R18).

**Dependencies**: Issue 11, Issue 12, Issue 15

## Dependency Graph

```mermaid
graph TD
    subgraph Niwa["niwa"]
        I1["1: cancel superseded runs"]
    end
    subgraph Bunki["bunki"]
        I2["2: cancel superseded runs"]
    end
    subgraph Koto["koto"]
        I3["3: cancel superseded runs"]
        I4["4: validate.yml as seven jobs"]
        I5["5: plugin workflows, evidence"]
    end
    subgraph Shirabe["shirabe"]
        I6["6: concurrency block everywhere"]
        I7["7: runner library"]
        I8["8: former filters, guard, composites"]
        I9["9: static-checks job"]
        I10["10: build-and-test widened"]
        I11["11: skill gate runs skill suites"]
        I12["12: floor in two slices"]
        I13["13: scheduled floor on shared setup, cancel-on-close"]
        I14["14: evidence and PRD note"]
        I15["15: macOS smoke job"]
        I16["16: four-slice macOS workflow (held)"]
    end

    I3 --> I4
    I4 --> I5
    I6 --> I8
    I7 --> I8
    I8 --> I9
    I9 --> I10
    I10 --> I11
    I10 --> I12
    I11 --> I13
    I13 --> I15
    I13 --> I14
    I15 --> I14
    I11 --> I16
    I12 --> I16
    I15 --> I16

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4
    classDef needsDesign fill:#e1bee7
    classDef needsPrd fill:#b3e5fc
    classDef needsSpike fill:#ffcdd2
    classDef needsDecision fill:#d1c4e9
    classDef tracksDesign fill:#FFE0B2,stroke:#F57C00,color:#000
    classDef tracksPlan fill:#FFE0B2,stroke:#F57C00,color:#000

    class I1,I2,I3,I6,I7 ready
    class I4,I5,I8,I9,I10,I11,I12,I13,I14,I15 blocked
    class I16 needsDecision
```

**Legend**: Green = done, Blue = ready, Yellow = blocked, Purple = needs-design, Lavender = needs-decision (held), Orange = tracks-design/tracks-plan

Issue 13 also waits on something the graph can't show: the first part of the
separate work on the scheduled floor, outside this plan, has to be on `main`
first. Issue 16 is held, not merely blocked: its dependencies landing does
not start it; the second-stage decision does.

## Implementation Sequence

**Critical path:** Issue 7, 8, 9, 10, 11, 13, 15, 14 (eight issues, all in
shirabe). Issue 16 is held and is on no path of the first stage.

**Start at once, in parallel:** Issues 1, 2, 3, 6 and 7. They sit in four
repositories and two shirabe groups, and none waits on another.

**Merge order.** niwa, bunki and koto merge whenever they are ready. In
shirabe the four groups merge in order: concurrency, runner, static-build,
gate-floor-macos. Issues 11 and 12 can be worked in parallel once Issue 10 is
in. Issue 13 follows Issue 11 and the first part of the separate work on the
scheduled floor, which is outside this plan and does not wait on it. Issue
15 follows Issue 13, and Issue 14 closes the first stage after both. Issue
16 waits on the second-stage decision, which is made on a week of data from
the scheduled floor; nothing in the first stage waits on it.

**Where the risk is.** Issue 11 carries the design's main assumption, and
Issues 7 and 9 carry the estimate that four suites at once halve a job's
time. Each of those issues measures its jobs on real runs. Issue 16 carries
a separate, unmeasured estimate, that three suites at once on a macOS runner
gain about 1.7x; that gain is to be measured before Issue 16 is built, which
is one reason it is held. If a median passes
its limit, the job's slice count goes up by one from the two spare jobs; if
the spare is gone, the work stops and the budget goes back to the
requirements.

**Settings.** No issue changes branch protection or a ruleset. The required
checks keep their names: `pr-body / pr-body` and `check-skill-requires` in
shirabe, `validate` in koto.
