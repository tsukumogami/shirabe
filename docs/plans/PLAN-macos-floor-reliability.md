---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-macos-floor-reliability.md
milestone: "macos-floor-reliability"
step_count: 3
---

# PLAN: macos-floor-reliability

## Status

Active

## Scope Summary

One script classifies each suite in a macOS floor run as passed, failed or
not run. The floor's report job, the watchdog and a new release check use
it, and the suite job gets a 90-minute timeout. Everything else the design
lists as considered and left out stays out.

## Decomposition Strategy

Walking skeleton, three steps, one pull request.

Step 1 crosses the whole path on one real input: the recorded job list of
run 41874534268, in which jobs never got a runner in two attempts, goes
through the verdict script to the report step, which writes nothing for it.
The verdict script comes first because the design puts the one rule for a
suite's result in one place, and the watchdog and the release check both
read its four lines. Step 2 puts the same verdict under the watchdog and
adds the one retry, which the design gives to the watchdog because its job
already lists the floor's runs and already holds `actions: write`; a
follower workflow would be a new workflow with a write token. Step 3 puts
the verdict under the release procedure's declared checks, the mechanism
that can ask a person about an incomplete run.

The design's fourth phase, real runs after merge, builds nothing and can't
happen inside the pull request, so it is not a step. It is evidence owed
after merge and is listed under Implementation Sequence.

## Steps

### Step 1: a floor run with lost runners reports no failure, and a failed suite is named

**Goal**: A recorded floor run's job list goes through the new verdict script, `scripts/macos-floor-verdict.sh`, to the floor's report step, so a run whose jobs never got a runner writes nothing to the tracking issue and a run with a failed suite names that suite. It runs on the recorded job list of run 41874534268, in which jobs never got a runner in two attempts, and the floor's suite job now stops after 90 minutes.

**Acceptance Criteria**:

- [ ] Run against a stub `gh` serving the recorded job list of run 41874534268, `scripts/macos-floor-verdict.sh 41874534268` exits 0 and prints exactly four lines, `verdict=none`, an empty `failed=`, `not_run=` listing the suites whose jobs never got a runner, and `attempt=2`; no suite that never got a runner appears under `failed=` in any case.
- [ ] The recorded green run prints `verdict=green` with empty `failed=` and `not_run=`, and the built case with one failed suite and no suite not run prints `verdict=red` with that suite under `failed=`.
- [ ] A suite whose job ended `timed_out`, or ended `cancelled` with a non-empty `runner_name` and at least 90 minutes between `started_at` and `completed_at`, is listed under `failed=`, and a run where it is the only non-passing suite prints `verdict=red`; the same `cancelled` job at 89 minutes, or with an empty `runner_name`, is listed under `not_run=`.
- [ ] The built case with a failed suite beside a lost one prints `verdict=none`, with the failed suite still under `failed=` and the lost one under `not_run=`; when the stub `gh` refuses a call, the script exits 2.
- [ ] `scripts/macos-floor-report.sh`, the script the `report` job now runs in place of its inline step, run against the stub `gh` on run 41874534268, writes no comment and files no issue; on the built failed-suite-beside-a-lost-one case it writes one comment that names the failed suite and lists the not-run suite apart, as not run.
- [ ] When the `suites` listing job did not succeed and no suite ran, the report script still writes its comment to the tracking issue, as the step does today; when the stub `gh` refuses the job-list call, the report script writes no comment, files no issue and exits non-zero.
- [ ] `macos-floor.yml`'s `floor` job reads back `timeout-minutes: 90` at job level, its `report` job's step runs `scripts/macos-floor-report.sh` with the job's permissions unchanged, `bash scripts/check-macos-floor-setup.sh` exits 0, and `bash scripts/check-ci-layout.sh` exits 0 with no exception added to it; a pull request that changes only the verdict script, the report script or their test starts `check-macos-floor-legs.yml`, which runs `bash scripts/macos-floor-verdict_test.sh`.

**Check**: Run `bash scripts/macos-floor-verdict_test.sh` and see it exit 0 with every case printed as `PASS`. In its output for run 41874534268, look for `verdict=none`, an empty `failed=`, the lost suites under `not_run=`, and the report script recording no comment and no new issue; for the built failed-suite case, look for the suite's name under `failed=` and one recorded comment that names it. Then run `bash scripts/check-macos-floor-setup.sh` and `bash scripts/check-ci-layout.sh`, each on its own, and see both exit 0.

**Dependencies**: None

**Files**: `scripts/macos-floor-verdict.sh`, `scripts/macos-floor-report.sh`, `scripts/macos-floor-verdict_test.sh` and its recorded job lists, `.github/workflows/macos-floor.yml`, `.github/workflows/check-macos-floor-legs.yml`

### Step 2: the watchdog counts only verdicts and asks once for a re-run of lost jobs

**Goal**: When the watchdog looks for the floor's current run on main, a completed run with a suite that was not run no longer counts as the floor's word. For the newest completed run titled `macOS floor on main` that ended `failure` on its first attempt with no failed suite and at least one not run, the watchdog asks once for a re-run of that run's failed jobs (`rerun-failed-jobs`), so jobs that never got a runner get one more try without anyone stepping in.

**Acceptance Criteria**:

- [ ] With a newest completed run that ended `failure` and that `scripts/macos-floor-verdict.sh` reports as `verdict=none`, the `Last completed floor run on main:` line names the older verdict run (or `none found`), not that run; with the same run reported as `verdict=red` the line names it, and a run that ended `success` is named and judged against the 36-hour rule exactly as it is today.
- [ ] For the newest completed run titled `macOS floor on main` that ended `failure` with `attempt=1`, an empty `failed=` and a non-empty `not_run=`, the stub `gh` records exactly one `POST` to `actions/runs/<id>/rerun-failed-jobs` for that run id, none for any other run, and no dispatch of a new floor run in that same pass, however old the run is.
- [ ] No `rerun-failed-jobs` call is recorded when the run's `failed=` names a suite, including when suites not run are listed beside it, and none is recorded when the run reports `attempt=2` or later.
- [ ] With `WATCHDOG_DRY_RUN=1` the lost-runner case prints a line naming the run and the re-run it would ask for, and the stub `gh` records no `POST` at all: no re-run, no dispatch, no issue write.
- [ ] When the `rerun-failed-jobs` call is refused, the run stays uncounted and is never reported as current, and the watchdog prints the refusal and goes on to its existing rules in the same run with the exit status those rules give; the existing test cases for the 36-hour rule, one dispatch a day, no dispatch while a floor run is queued or running, and the missing-run issue pass with their expected output unchanged.
- [ ] `bash scripts/check-ci-layout.sh` exits 0 with no new exception, and the watchdog workflow still starts on the same four events with the same job permissions (`actions: write`, `issues: write`) and the same concurrency block; a pull request that changes only `scripts/macos-floor-verdict.sh` starts the watchdog's dry run.

**Check**: Run `bash scripts/macos-floor-watchdog_test.sh` and see every case pass, the new ones by name: with the dry-run variable set, the lost-runner case prints the re-run it would ask for and asks for nothing; without it, the same case records one `rerun-failed-jobs` call; a run with a failed suite and a run already on attempt 2 get no re-run; a `failure` run with a not-run suite is skipped as main's current run; a `success` run still counts as before. Then run `bash scripts/check-ci-layout.sh` and see exit 0.

**Dependencies**: Step 1

**Files**: `scripts/macos-floor-watchdog.sh`, `scripts/macos-floor-watchdog_test.sh`, `.github/workflows/macos-floor-watchdog.yml`

### Step 3: the release stops on a failed floor suite and asks a person about an incomplete run

The release procedure's declared checks run the floor on the release commit, as the design's Decision 2 table and its R4 done-means line specify: exit 0 on a green verdict, 1 on a failed suite with or without a confirmation, 5 with a `confirm:` line on a run still incomplete after its one retry, and 0 when run again with that confirmation.

## Implementation Sequence

The steps run in order, in one pull request. Steps 2 and 3 both depend only
on step 1 and edit different files, so step 3 could be built beside step 2.
A step plan details its first two steps only, so step 3 is an outline here
and its criteria are written when its turn comes. They aren't open: the
design's Decision 2 fixes the commit, the run's title, the exit codes, the
`confirm:` line and the dry run, and its files are in the table below.

### Files this plan edits

The CI job-count work (pull request #2316 in this repository,
`docs(scope): ci-job-count`) edits the floor's setup steps and owns the two
floor checks. The last column marks where the two meet.

| File | Step | Change | Also edited by the CI job-count work |
|------|------|--------|--------------------------------------|
| `scripts/macos-floor-verdict.sh` | 1 | new | no |
| `scripts/macos-floor-report.sh` | 1 | new: the `report` job's inline step, moved | no |
| `scripts/macos-floor-verdict_test.sh` and its recorded job lists | 1 | new | no |
| `.github/workflows/macos-floor.yml` | 1 | job-level timeout on `floor`; the `report` job runs the report script | yes: its setup steps, which this plan doesn't touch |
| `.github/workflows/check-macos-floor-legs.yml` | 1 | one test step and its path filter | yes, if that work changes the same workflow; this plan adds lines and removes none |
| `scripts/macos-floor-watchdog.sh` | 2 | verdict rule, one retry | no |
| `scripts/macos-floor-watchdog_test.sh` | 2 | new cases | no |
| `.github/workflows/macos-floor-watchdog.yml` | 2 | path filter and comments | no |
| `scripts/release-floor-check.sh` and its test | 3 | new | no |
| `.claude/shirabe-extensions/release.md` | 3 | the check joins `## Release checks`; the floor section is rewritten | no |
| `scripts/bash-floor/release.list` | 3 | one entry | no |
| `.github/workflows/check-release-scripts.yml` | 3 | path filter | no |

This plan edits neither `scripts/check-macos-floor-setup.sh` nor
`scripts/check-macos-floor-legs.sh`, and no setup step. Whichever of the two
pull requests lands second rebases `macos-floor.yml`; the edits are in
different jobs' keys, so the merge is mechanical.

Every changed workflow is run through `scripts/check-ci-layout.sh` in steps
1 and 2 and again for step 3's path filter. No workflow, trigger, permission
or concurrency block is added, so the guard needs no exception.

### Cost before and after

Before: one scheduled run a day of 20 macOS jobs, about 202 macOS minutes,
plus a release-commit run about daily at about 222 minutes. After: the same,
plus the retry, which runs at most once per run and only for lost jobs. A
release that finds a green run for its commit starts none. The 90-minute timeout caps a hung suite that would otherwise
hold a runner for 360 minutes.

### How each requirement is shown fixed

| Requirement | In the pull request | After merge, with real runs |
|-------------|---------------------|-----------------------------|
| R1, job timeout | step 1: `timeout-minutes: 90` read back, the setup check passes | none needed |
| R2, a verdict needs every suite | steps 1 and 2: run 41874534268 replayed as not a verdict; the watchdog's test | link the first floor run on main that loses a job, showing one re-run from the watchdog |
| R3, the report fires on a real failure | step 1: no comment for the lost-runner run, the failed suite named | the same linked run shows no comment on the tracking issue |
| R4, declared release check | step 3: exits 0, 1 and 5 under test | the next release's record shows the check's output |

The after-merge evidence is owed by the session or person that merges the
pull request, as a comment on it. Two
things stay unconfirmed until then, as the design says: whether the job
token may call `rerun-failed-jobs` from the watchdog, and whether GitHub
records a job stopped by `timeout-minutes` as `cancelled` or `timed_out`.
The verdict rule covers both conclusions, and a refused re-run leaves the
run incomplete, never green.
