---
schema: design/v1
status: Proposed
problem: |
  The macOS floor workflow judges itself from inside the run and treats any
  job that didn't succeed as a failed suite, so a job that never got a
  runner is reported as a break. The watchdog takes any completed run as the
  floor's word on main, nothing retries a lost job, the suite job has no
  timeout, and the release-commit run is a paragraph of prose.
decision: |
  One script classifies each suite in a run as passed, failed or not run,
  and a run is a verdict only when none is not run. The floor's report job
  writes only on a failed suite, the watchdog counts only verdicts and asks
  once for a re-run of lost jobs, a release check script stops on a failed
  suite and asks a person about an incomplete run, and the suite job gets a
  90-minute timeout.
rationale: |
  Every measured fault comes from not telling a failed suite from one that
  never ran. Making that one distinction in the three places that judge a
  run fixes them without a new workflow, trigger, permission or concurrency
  group; the larger options were considered and left out as unneeded now.
upstream: docs/prds/PRD-macos-floor-reliability.md
decision_provenance: inline-resolved
---

# DESIGN: macos-floor-reliability

## Status

Proposed

## Context and Problem Statement

`macos-floor.yml` runs every macOS suite on main once a day and on a release
commit when dispatched. Its `report` job comments on the issue
`CI: the macOS floor run is red` whenever any suite job's conclusion isn't
`success`. In the 90 days to 2026-12-01 that issue took 20 reports and none
was a platform break: 14 were jobs GitHub never gave a runner (the job ends
`cancelled` with an empty `runner_name` and no step started). 9 of the last
24 scheduled runs were red for that reason alone.
`scripts/macos-floor-watchdog.sh` accepts any run that completed with
`success` or `failure` as current, including one where 15 of 19 suites never
ran (the floor has since grown to 20). The suite job has no
`timeout-minutes`, and the slowest suite takes 57
minutes at worst. The release procedure asks the releaser to dispatch the
floor on the release commit and watch it, and nothing checks that they did.

The requirements are the four in the upstream PRD (R1 to R4). This is a
short design on purpose: the floor caught no platform break of its own in
those 90 days, so the work is the smallest change that makes a run's report
believable.

## Decision Drivers

- One rule for what a suite's result is, used by the report, the watchdog
  and the release check, so the three can't disagree.
- No new workflow, trigger, permission or concurrency group if an existing
  one can do the job.
- A lost runner must never read as a failure, and a failure must never be
  retried into green.
- The release check has to fit the release skill's existing mechanism for
  declared checks.

## Considered Options

### Decision 1: What retries a suite that never got a runner

Resolved inline.

A job that never got a runner has to be asked for again, once, and only when
no suite failed. The call is `POST .../actions/runs/<id>/rerun-failed-jobs`,
which needs `actions: write` and re-runs the jobs that didn't succeed plus
the jobs that depend on them. A retry made by hand straight after one run
(41874534268) lost the same three jobs again within 31 minutes, so a retry
that comes a little later is no loss.

#### Chosen: the watchdog asks for the re-run

`scripts/macos-floor-watchdog.sh` already runs every four hours and on every
push to main, already lists the floor's runs, and its job already holds
`actions: write`. It gains one step: when the newest completed run titled
`macOS floor on main` ended `failure` on its first attempt, no suite in it
failed and at least one was not run, it calls `rerun-failed-jobs` for that
run. The re-run makes the run unfinished again, which the watchdog already
treats as a reason to dispatch nothing else. A run is retried once because
the rule reads `run_attempt`.

#### Alternatives Considered

- **A follower workflow on `workflow_run`.** It could retry sooner and at a
  chosen delay, but it is a new workflow with a write token on a trigger
  that matches workflows by name, and it needs its own guards. The watchdog
  can do the retry, so this is left out.
- **A retry step inside the floor run.** A run can't re-run its own jobs
  while it is still running.
- **Retry at once.** The measured immediate retry lost the same jobs.

### Decision 2: How the release enforces the floor

Resolved inline.

The release skill runs each command listed under `## Release checks` in
`.claude/shirabe-extensions/release.md`. It stops on a non-zero exit, and on
exit 5 with a last line `confirm: <NAME>=<value>` it asks a person, even in
a session that holds the release grant, then runs the command once more with
that variable set. It empties every `RELEASE_CONFIRMED_*` variable before a
check's first run.

#### Chosen: a check script in that list

`scripts/release-floor-check.sh` joins the list and the prose section
`## The macOS floor run` is rewritten to describe it. For `origin/main`'s
head it finds the dispatched run named `macOS floor on <sha>`, or dispatches
one, waits for it by polling, and reads it with the shared rule:

| Result | Exit |
|---|---|
| Every suite passed | 0 |
| A suite failed | 1, naming the suites; no variable changes this |
| Some suites not run, none failed, first attempt | re-runs the failed jobs once, waits, reads again |
| Still not run after the retry | 5, listing the suites, last line `confirm: RELEASE_CONFIRMED_FLOOR=<first 12 of sha>` |
| Same, with `RELEASE_CONFIRMED_FLOOR` naming this commit | 0 |

A green run that already exists for the commit passes without a new run.
With `RELEASE_DRY_RUN=1` it starts nothing and prints the commit and what it
found.

#### Alternatives Considered

- **A required status check on main.** Pull requests don't wait for macOS,
  and a release is cut from a commit, not a pull request.
- **A macOS gate inside `release.yml`.** A workflow job can't ask a person
  about an incomplete run.
- **Keep the prose.** Nothing enforces it, which is the fault.

## Decision Outcome

**Chosen: 1 (retry from the watchdog) + 2 (declared release check)**

### Summary

One small script, `scripts/macos-floor-verdict.sh`, turns a run's job list
into a result per suite: passed, failed or not run. A run is a verdict only
when no suite is not run. Three callers use it. The floor's own `report` job
writes to the existing tracking issue only when a suite failed, or when the
Linux job that lists the suites failed before any macOS job started. The
watchdog
counts a run as current only when it is a verdict, and asks once for a
re-run of a run whose only fault is suites that were not run. The release
check stops on a failed suite and asks a person about a run still incomplete
after its retry. The floor's suite job gains a 90-minute timeout.

### Rationale

Every fault measured comes from one missing distinction, between a suite
that failed and a suite that never ran. Putting that distinction in one
script and calling it from the three places that judge a run fixes the
report, the watchdog's verdict and the release gate without adding a
workflow, a trigger, a permission or a concurrency group.

## Solution Architecture

### Overview

```
macos-floor.yml (timeout added) --> report job --> tracking issue, never for a lost runner
        ^                               |
        | re-run once                   v
macos-floor-watchdog.sh  ---->  macos-floor-verdict.sh  <----  release-floor-check.sh
```

### Components

**`scripts/macos-floor-verdict.sh <run-id>` (new).** Read-only. It lists the
run's jobs for the latest attempt, every page, and gives each job named
`macOS floor: <suite>` one result:

| Result | Job record |
|---|---|
| passed | conclusion `success` |
| failed | conclusion `failure` or `timed_out`; or `cancelled` after getting a runner and running for at least the 90-minute timeout |
| not run | anything else: never given a runner, cancelled early, skipped or unfinished |

It prints `verdict=<green|red|none>`, `failed=<suites>`, `not_run=<suites>`
and `attempt=<n>`. `green` needs the `suites` job to have succeeded, at
least one suite, and every suite passed;
`red` needs no suite not run and at least one failed; anything else is
`none`, and a failed suite is still listed beside suites not run. A suite
name that isn't letters, digits, `.`, `_` or `-` is counted as not run and
not printed. Exit 2 when a call fails.

**`.github/workflows/macos-floor.yml` (changed).** Two edits, neither to a
setup step. The `floor` job gets `timeout-minutes: 90` at job level, which
`scripts/check-macos-floor-setup.sh` doesn't compare (R1). The `report` job
checks out the workflow's own commit with `persist-credentials: false`, runs
the verdict script on its own run, and writes to the tracking issue only
when `failed` isn't empty or the `suites` job didn't succeed. `suites` is
the Linux job that works out the suite list before any macOS job is asked
for, so it can't be lost to macOS capacity; when it fails no suite runs at
all, which is a real fault and is reported as it is today. The comment
names the failed suites and lists suites not run apart, as not run (R3). The
issue's title, the job's permissions and its trigger condition stay as they
are, and so do the schedule and the concurrency block.

**`scripts/macos-floor-watchdog.sh` (changed).** Two edits. When it looks
for the last completed run on main, a run that ended `failure` counts only
if the verdict script calls it `red`; a `success` run counts as before (R2).
And the retry of Decision 1. It considers only runs whose event is
`schedule` or `workflow_dispatch`. Its 36-hour rule, its one dispatch a day
and its missing-run issue are unchanged. In its pull-request dry run it
prints the re-run it would ask for and asks for nothing.

**`scripts/release-floor-check.sh` (new)** and the edit to
`.claude/shirabe-extensions/release.md`, as Decision 2 describes (R4).

**Tests.** The verdict script gets a test with a stub `gh` and recorded job
lists as fixtures: run 41874534268, a green run, and built cases for a
failed suite, a failed suite beside a lost one, and a job stopped at the
timeout. The watchdog's existing test gains cases for the new verdict rule
and the retry. Both run in `check-macos-floor-legs.yml`, where the
watchdog's test runs today. The release check's test joins
`scripts/bash-floor/release.list`.

### Key Interfaces

Callers read the verdict script's four lines and nothing else. The release
contract is exit 0 pass, 1 stop, 5 with the `confirm:` line.

### Data Flow

A scheduled run ends. If a suite failed, the `report` job comments on the
tracking issue with its name. If macOS jobs were only lost, nothing is written;
the watchdog's next run asks for them again, and after that attempt the run
is a verdict or it isn't, and the watchdog's existing rules decide whether
main has gone too long without one. At a release, the check runs the floor
on the release commit, retries lost jobs once, stops on a failed suite, and
asks a person when the run is still incomplete.

### Layout guard and other work

No workflow is added and no trigger, permission or concurrency block
changes, so `scripts/check-ci-layout.sh` needs no new exception and nothing
here needs a decision from the CI job-count work. That work also edits
`macos-floor.yml` (its setup steps) and owns
`scripts/check-macos-floor-setup.sh` and `scripts/check-macos-floor-legs.sh`;
this design touches neither script and no setup step.

## Implementation Approach

One pull request's worth of work, in this order: the verdict script first,
because the watchdog and the release check both call it.

### Phase 1: The verdict script and the report

`scripts/macos-floor-verdict.sh`, its test and fixtures; the timeout and the
`report` job in `macos-floor.yml`; the test step and path filter in
`check-macos-floor-legs.yml`.

### Phase 2: The watchdog

The verdict rule and the retry in `scripts/macos-floor-watchdog.sh`, its
test, and the path filter and comments in `macos-floor-watchdog.yml`.

### Phase 3: The release check

`scripts/release-floor-check.sh`, its test, `release.md`,
`scripts/bash-floor/release.list` and the path filter in
`check-release-scripts.yml`.

### Phase 4: Real runs

After merge, link the first floor run that loses a job, showing one re-run
and no comment, and the first release's check output.

## Security Considerations

The scripts read run and job metadata that is already public and add no
dependency, download or secret. Three points matter.

The watchdog's job already holds `actions: write`; it gains one write call,
`rerun-failed-jobs`, made only for a run of `macos-floor.yml` on main whose
event is `schedule` or `workflow_dispatch`. A pull request, a fork's
included, can't create a run with either event in this repository, so it
can't get a run of its own re-run or counted as a verdict.

The `report` job keeps the permissions it has today and now checks out the
workflow's own commit to run one script, without persisting credentials.
Suite names come from job names and are matched against a fixed pattern
before they are printed into an issue or a `confirm:` line; nothing from a
job's log is copied anywhere.

`RELEASE_CONFIRMED_FLOOR` is a check that a person looked, not an
authorization boundary: anyone with a shell on the release host can set a
variable. It can only pass a run with no failed suite, for the one commit it
names. A failed suite has no confirmation. The check's dispatch and re-run
use the releaser's own `gh` login, and it counts only runs of
`macos-floor.yml` whose event is `workflow_dispatch`.

## Consequences

### Positive

- A red report means a suite failed.
- A run with unread suites no longer counts as the floor's word on main, and
  lost jobs get one more try.
- A release can't ship past a failed suite, and passes an incomplete run
  only on a person's answer.
- Nothing new runs: no workflow, trigger, permission or group is added.

### Negative

- The retry waits for the watchdog's next run, up to four hours.
- A scheduled run and a release run can still overlap and ask for six macOS
  jobs against five.
- The job token's right to call `rerun-failed-jobs` from the watchdog is
  taken from GitHub's reference until the first lost job after merge.
- Whether GitHub records a job stopped by `timeout-minutes` as `cancelled`
  or `timed_out` isn't confirmed.

### Mitigations

- A later retry is no worse than an early one: the one immediate retry
  measured lost the same jobs. A retried run's own `report` job runs again
  and reads the new attempt.
- A job lost to an overlap is what the retry is for.
- A refused re-run call leaves the run incomplete, never green, and the
  watchdog's existing rules still dispatch a fresh run.
- The timeout rule covers both conclusions.

### Cost

The schedule doesn't change: one run a day of 20 macOS jobs, about 202
macOS minutes, three at a time, plus the release-commit run about daily at
about 222 minutes. The only addition is the retry: at most once per run,
lost jobs only. At the measured rate (9 of 24 runs lost about 3 jobs each)
that is about one extra macOS job a day. A release that finds a green run
for its commit starts none.

### Considered and left out

Left out as unneeded now, and listed in the PRD: an issue per failing suite
with a label and a commit range, a new staleness notice, one shared
concurrency group, runs started by pushes to main, bounds on API requests,
waits and starts, and a follower workflow. A week of real runs after merge
is the evidence for bringing any of them back.

### A note on niwa

niwa is outside this work. Its one macOS job runs on each merge commit, so
it needs no schedule, but a red or never-placed leg there tells nobody and
its release has no macOS gate. The same distinction would apply.
