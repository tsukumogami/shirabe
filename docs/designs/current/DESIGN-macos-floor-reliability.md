---
schema: design/v1
status: Current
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
absorbed:
  - docs/briefs/BRIEF-macos-floor-reliability.md
  - docs/prds/PRD-macos-floor-reliability.md
decision_provenance: inline-resolved
---

# DESIGN: macos-floor-reliability

## Status

Current

Absorbed [BRIEF-macos-floor-reliability](docs/briefs/BRIEF-macos-floor-reliability.md); carried in Absorbed Brief.

Absorbed [PRD-macos-floor-reliability](docs/prds/PRD-macos-floor-reliability.md); carried in Absorbed PRD.

## Absorbed Brief

The maintainer chose a staged approach to macOS CI on 2026-12-01. Its first
stage keeps today's macOS legs and leans on the floor run and the
release-commit run to catch a macOS break, so a floor report has to be
believable before the later stages are decided on a week of floor data.
Today a red report has never meant a platform break, a run that skipped most
suites reads as current, and the release-commit run depends on the releaser
having read a paragraph.

The outcome is small. On an afternoon when GitHub never places some floor
jobs, the maintainer gets no comment about a break. When a suite really
fails, the existing floor issue names it. A person or agent session cutting
a release has the procedure itself run the floor, stop on a failed suite and
ask about an incomplete run. The suite list, the per-suite setup steps, the
schedule, the concurrency groups and the macOS legs on pull requests stay as
they are.

## Absorbed PRD

Each requirement answers a fault measured over the 90 days to 2026-12-01.

| Fault | Measurement |
|-------|-------------|
| F1 | Of the last 24 scheduled runs, 9 were red only because some jobs never got a runner and 0 were red for a failing suite. The floor's issue took 20 red reports: 14 lost runners, 6 a content check or setup failure, 0 platform breaks. |
| F2 | The watchdog accepts a run in which 15 of 19 suites never ran as a current verdict on main. Nothing retries a job that never got a runner. |
| F3 | No job timeout is set, so a hung suite would hold a macOS runner for the 360-minute default. The slowest suite takes 57 minutes at worst. |
| F4 | The release-commit run is a prose section of the release procedure. Nothing enforces it, and nothing says what to do when it is red for a lost runner. |

**R1.** Job timeout (F3). Each floor suite job has a timeout of 90 minutes.
A suite stopped by the timeout counts as failed.

**R2.** A verdict needs every suite (F1, F2). In a floor run each suite is
passed, failed or not run. A suite whose job never got a runner is not run.
A run is a verdict only when no suite is not run: green when every suite
passed, red when one failed. A not-run suite is never reported as a failure.
A run on main that ended `failure` and whose only fault is not-run suites is
retried once, re-running only those jobs; a run in which a suite failed is not
retried, and neither is a cancelled one. The watchdog
counts a run as the floor's current word on main only when it is a verdict.

**R3.** The report fires on a real failure (F1). The floor writes to its
existing tracking issue only when a suite failed or the suites could not be
listed. The report names each failed suite, and lists not-run suites apart,
as not run.

**R4.** The release-commit run is a declared release check (F4). The
release procedure's own list of checks runs the floor on the commit the
release is cut from and reads the result by R2's rules. A failed suite stops
the release and can't be overridden. A run that is still incomplete after
its one retry stops the release too, with no override: the tests stay in the
release.
A green verdict for the commit passes, including one that already exists.
In a dry run the check starts nothing and prints what it found.

Done means:

- The floor's suite job declares a 90-minute timeout at job level, and the
  check that compares the floor's setup steps with each suite's own workflow
  still passes (R1).
- Replayed against run 41874534268, in which jobs never got a runner in two
  attempts, the verdict script reports those suites as not run, reports no
  failed suite, and calls the run not a verdict (R2).
- A test shows the report step writes nothing for a run whose only
  non-passing suites are not run, and names the failed suite for a run with
  one (R2, R3).
- A test shows the watchdog skips a completed run with a not-run suite when
  it looks for the floor's current run on main, asks once for a re-run of
  that run's failed jobs when no suite failed and the run is on its first
  attempt, and asks for none when a suite failed or the run was already
  retried (R2).
- The first floor run on main after merge that loses a job gets one re-run
  from the watchdog and no comment on the tracking issue, shown by linking
  the run (R2, R3).
- `.claude/shirabe-extensions/release.md` lists the floor check under its
  release checks, and tests show it exits 0 on a green verdict, and 1 on a
  failed suite and on a run still incomplete after its one retry (R4).
- The next release after merge shows the check's output in its record (R4).

Considered and left out as unneeded now; each can come back if a week of
floor runs shows a need:

- An issue per failing suite, with a label and the commits since the suite
  last passed. The existing tracking issue stays, and closing it stays with
  whoever fixes the floor.
- A new notice for a main that has gone unread. The watchdog's existing
  missing-run issue is unchanged.
- One concurrency group shared by every floor run. A scheduled run and a
  release run can still overlap and ask for more macOS jobs than are free (six
  against the five the account allowed when this was written); the retry
  covers a job lost that way.
- Starting floor runs from pushes to main, or more often than the daily
  schedule. The schedule and its lateness stay as they are.
- A bound on API requests, caps on how long anything waits, and limits on
  how many runs start in a day.
- A separate workflow to follow a run and retry it.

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

The requirements are the four in Absorbed PRD above (R1 to R4). This is a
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
run. A run that lost jobs does end `failure`: run 41874534268 did, on both
its attempts. After asking for a re-run the watchdog dispatches nothing in
that same pass, and on later passes the run is unfinished, which it already
treats as a reason to dispatch nothing else. A refused re-run call is
printed and changes neither the watchdog's exit status nor its other rules. A run is retried once because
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
that variable set. The floor check doesn't use that question: an incomplete
floor is not something a person can pass.

#### Chosen: a check script in that list

`scripts/release-floor-check.sh` joins the list and the prose section
`## The macOS floor run` is rewritten to describe it. The commit is the one
that section uses today: it fetches `origin/main` and takes its head's full
sha. It takes the newest dispatched run titled `macOS floor on <full sha>`,
or dispatches one with `ref=<full sha>` when there is none, waits for it by
polling, and reads it with the shared rule. It never dispatches a second run
for a commit that has one: a red run stays red until a person re-runs its
failed jobs, and the check then reads that run's newest attempt. That title is never `macOS floor on main`, so the
watchdog neither counts this run nor retries it, and the check does its own
one retry:

| Result | Exit |
|---|---|
| Every suite passed | 0 |
| A suite failed | 1, naming the suites; no variable changes this |
| The suites could not be listed, so no suite ran | 1 |
| Some suites not run, none failed, first attempt | re-runs the failed jobs once, waits, reads again |
| Still not run after the retry, or already past the first attempt | 1, listing the suites; no variable changes this |

A green run that already exists for the commit passes without a new run.
A call that fails, the verdict script's exit 2 included, exits 1: a check
that can't read the floor stops the release. With `RELEASE_DRY_RUN=1` it
starts nothing, prints the commit and what it found, and exits 0. The wait
has no cap of its own: each suite job is bounded by its timeout, and a
person watching a release can stop the check.

**Superseded (#2487): the amendment below no longer holds.** Hosted macOS
capacity stopped being the constraint, so cancelling pull request runs cost
those runs and bought nothing, and the check no longer cancels or re-runs
them. It still waits for another commit's unfinished floor run before it
dispatches, and each wait keeps its five-hour cap, since a suite job's timeout
starts only once the job has a runner. The amendment stays as the record of
what was done and why.

**Amendment: making room on the runners.** A release floor once waited more
than seven hours behind pull request macOS jobs queued after it, so the check
also frees runners for its own run. Right before it dispatches, and on each
poll while the floor run or one of its jobs is queued, it cancels the
unfinished `pull_request` runs of the floor workflows. The selection is
`scripts/cancel-closed-pr-runs.sh`'s without the parts that name one pull
request: event `pull_request` only, head branch not main, head repository
this one, a floor workflow from `scripts/check-macos-floor-setup.sh
--workflows`, and never `macos-floor.yml`. Of those it cancels only a run
on its first attempt with a job that holds a macOS runner or waits for one:
a job with a macOS runner label that hasn't completed. A Linux-only run frees
no macOS runner and is left alone. GitHub has no job-level cancel, so the
run is cancelled whole. The first-attempt rule keeps a restored run from
being cancelled again: the restore's re-run is attempt 2, which GitHub keeps
on the run, so a later pass or a second invocation of the check reads it.
When the floor run finishes, and on
any other exit, it re-runs each run it cancelled. It skips one whose
workflow has a newer run on the same branch, since re-running the older
run would cancel the newer one through its cancel-in-progress group. Cancelling and
re-running only make room. A refused call there is a warning, as is a host
without the `yq` v4 and `python3` the workflow list needs, and none of them
changes an exit in the table. The check also never dispatches while any
dispatched floor run for another commit is unfinished; it waits for that run
first. No workflow, trigger, permission or concurrency block changes. Whether
the freed runners go to the floor's queued jobs stays unmeasured until the
first release after this lands.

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
run's jobs with the jobs endpoint's `filter=all`, every page, and keeps each
job name's entry from its highest `run_attempt` (what `filter=latest` lists,
a view GitHub answers with HTTP 502 often; a 5xx on any listing is retried
after 2, 5 and 10 seconds), so a job that
passed in an earlier attempt is still listed after a re-run, and gives
each job named `macOS floor: <suite>` one result:

| Result | Job record |
|---|---|
| passed | conclusion `success` |
| failed | conclusion `failure` with a non-empty `runner_name`, or `timed_out`; or `cancelled` with a non-empty `runner_name` and at least 90 minutes between `started_at` and `completed_at` |
| not run | anything else: never given a runner (empty `runner_name`, whether it ended `cancelled` or `failure`), cancelled before the timeout, skipped or unfinished |

A suite too long for one job runs in slices, one job per slice, named
`macOS floor: <suite> (<i>/<n>)`. The slices give the suite one result: failed
when any slice failed, passed when every slice from 1 to n is listed and
passed, and not run otherwise. The `suites` job names the sliced suites in a
notice, so one with no slice listed at all is not run too. The coordinate
suite runs this way, in four slices, and the work-on suite in five.

When the `suites` job fails or is cancelled, GitHub lists each matrix job that
needs it once, under its unexpanded name, such as
`macOS floor: ${{ matrix.suite }}`. A re-run lists the real jobs under other
names, so that entry stays. The script drops it only when a later attempt set
its matrix up: the listing has a job of the same matrix, under an expanded name,
from a higher attempt. The `floor` matrix and a suite's slices count as separate
matrices, and a job a re-run left alone, which GitHub lists again under the new
attempt with its old times, counts for the attempt it ran in. An entry that
isn't dropped leaves its matrix not run, even when an earlier attempt's jobs
passed; a slice that failed still fails its suite. The folded job isn't a
matrix, so a re-run's job has its name and replaces it.

The 90 minutes is the job's own timeout, so a job GitHub stops at the
timeout has run at least that long and there is no tolerance to choose. Not
run is the wide class on purpose: a job a person cancels at 80 minutes gave
no answer either, so it is not run.

It prints `verdict=<green|red|none>`, `failed=<suites>`, `not_run=<suites>`
and `attempt=<n>`. `green` needs the `suites` job to have succeeded, at
least one suite, and every suite passed;
`red` needs no suite not run and at least one failed; anything else is
`none`, and a failed suite is still listed beside suites not run. Such a
run is reported, because a suite failed, but it is not a verdict and is not
retried: the watchdog's existing rules start a fresh run when main has gone
too long without one. Exit 2 when a call fails.

**`scripts/macos-floor-report.sh` (new).** The `report` job's step is inline
shell today and can't be run by a test, so its body moves into this script
unchanged apart from the rule. It runs the verdict script on its own run and
writes to the tracking issue only when `failed` isn't empty or the `suites`
job didn't succeed. `suites` is the Linux job that works out the suite list
before any macOS job is asked for, so it can't be lost to macOS capacity;
when it fails no suite runs at all, which is a real fault and is reported as
it is today. The comment names the failed suites and lists suites not run
apart, as not run (R3). The issue's title is unchanged. When the verdict
script exits 2, the report script writes nothing and exits non-zero, so the
`report` job itself shows as failed in the run, as today's step does when
its call fails; it never comments on a run it couldn't read.

**`.github/workflows/macos-floor.yml` (changed).** Two edits, neither to a
setup step. The `floor` job gets `timeout-minutes: 90` at job level, which
`scripts/check-macos-floor-setup.sh` doesn't compare (R1). The `report` job
checks out the workflow's own commit with `persist-credentials: false` and
runs the report script. Its permissions stay `actions: read` and
`issues: write`; the checkout needs no `contents` permission in a public
repository, as the watchdog's job already shows. Its trigger condition, the
schedule and the concurrency block stay as they are.

**`scripts/macos-floor-watchdog.sh` (changed).** Two edits. When it looks
for the last completed run on main, a run that ended `failure` or `cancelled`
counts only if the verdict script calls it `red`; a `success` run counts as
before, without a call, because a run ends `success` only when every suite job
passed (R2). `cancelled` is included because GitHub ends a job at its time limit
that way, and so its run. A cancelled run is never retried, even when it only
lost jobs: a person may have stopped it on purpose, and the dispatch rule
already replaces a floor run that is missing. When a run that finished under 36
hours ago can't be read, the pass tries twice more, after 15 and 45 seconds, so
a short failure at GitHub doesn't turn main red. If it still can't, it exits 1
and writes nothing, so an older run can't stand in for it; an older unreadable
run can't make the floor current whatever it says, and is skipped with a
warning.
And the retry of Decision 1. Which runs it looks at doesn't change: runs of
`macos-floor.yml` on main titled `macOS floor on main`. Its 36-hour rule,
its one dispatch a day and its missing-run issue are unchanged. In its
pull-request dry run it prints the re-run it would ask for and asks for
nothing.

**`scripts/release-floor-check.sh` (new)** and the edit to
`.claude/shirabe-extensions/release.md`, as Decision 2 describes (R4).

**Tests.** The verdict script gets a test with a stub `gh` and recorded job
lists as fixtures: run 41874534268, a green run, and built cases for a
failed suite, a failed suite beside a lost one, and a job stopped at the
timeout. The same test runs the report script against the stub and reads
what it would write. The watchdog's existing test gains cases for the new verdict rule
and the retry. Both run in `check-macos-floor-legs.yml`, where the
watchdog's test runs today. The release check's test joins
`scripts/bash-floor/release.list` and runs the real verdict script behind
the stub, which is what covers that script on the bash 3.2 floor.

### Key Interfaces

Callers read the verdict script's four lines. The release check also reads
`macos-floor-verdict.sh --jobs <run-id>`, the names of the floor jobs the
verdict counts, one per line, to look up each one's newest result on the
commit; it keeps no list of its own, so the two can't disagree about a leftover
name. The release contract is exit 0 pass, 1 stop.

### Data Flow

A scheduled run ends. If a suite failed, the `report` job comments on the
tracking issue with its name. If macOS jobs were only lost, nothing is written;
the watchdog's next run asks for them again, and after that attempt the run
is a verdict or it isn't, and the watchdog's existing rules decide whether
main has gone too long without one. At a release, the check runs the floor
on the release commit, retries lost jobs once, and stops on a failed suite
or a run still incomplete.

### Layout guard and other work

No workflow is added and no trigger, permission or concurrency block
changes, so `scripts/check-ci-layout.sh` needs no new exception and nothing
here needs a decision from the CI job-count work (pull request #2316 in
this repository, `docs(scope): ci-job-count`). That work also edits
`macos-floor.yml` (its setup steps) and owns
`scripts/check-macos-floor-setup.sh` and `scripts/check-macos-floor-legs.sh`;
this design touches neither script and no setup step.

## Implementation Approach

One pull request's worth of work, in this order: the verdict script first,
because the watchdog and the release check both call it.

### Phase 1: The verdict script and the report

`scripts/macos-floor-verdict.sh` and `scripts/macos-floor-report.sh`, their
test and fixtures; the timeout and the `report` job in `macos-floor.yml`;
the test step and path filter in `check-macos-floor-legs.yml`.

### Phase 2: The watchdog

The verdict rule and the retry in `scripts/macos-floor-watchdog.sh`, its
test, and the path filter and comments in `macos-floor-watchdog.yml`.

### Phase 3: The release check

`scripts/release-floor-check.sh`, its test, `release.md`,
`scripts/bash-floor/release.list` and the path filter in
`check-release-scripts.yml`.

### Phase 4: Real runs

After merge, the session or person that merged the pull request links, in a
comment on it, the first floor run that loses a job, showing one re-run and
no comment, and the first release's check output.

## Security Considerations

The scripts read run and job metadata that is already public and add no
dependency, download or secret. Three points matter.

The watchdog's job already holds `actions: write`; it gains one write call,
`rerun-failed-jobs`, made only for a run of `macos-floor.yml` on main.
That workflow starts only on its schedule and on a dispatch, so a pull
request, a fork's included, can't create a run of it and can't get a run of
its own re-run or counted as a verdict.

The `report` job keeps the permissions it has today and now checks out the
workflow's own commit to run one script, without persisting credentials.
Suite names come from the workflow's own matrix, as they do in today's
comment; nothing from a job's log is copied anywhere.

No variable passes the check: only a green run for the commit does. The
check's dispatch and re-run
use the releaser's own `gh` login, and it counts only runs of
`macos-floor.yml` whose event is `workflow_dispatch`. The same login cancels
and re-runs other people's pull request runs of the floor workflows during a
release. It touches only `pull_request` runs from this repository, off main,
never a fork's, and gives back each one it cancelled unless a newer run has
replaced it.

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
- A scheduled run and a release run can still overlap. When this was written
  that asked for six macOS jobs against a limit of five. Since December 2026
  one run has at most eight macOS jobs running at once, and two at once ask
  for 16 of about 50.
- During a release, open pull requests lose their running floor jobs and
  start them again from the beginning once the floor is done.
- The job token's right to call `rerun-failed-jobs` from the watchdog is
  taken from GitHub's reference until the first lost job after merge.
- GitHub records a job stopped by `timeout-minutes` as `cancelled`, and its
  `started_at` to `completed_at` covers the whole limit: the one such job read
  ran 45 minutes and 32 seconds on a 45-minute limit (koto run 50674883714).
  None of the four cancelled floor runs on main, read on 2026-12-25, held such
  a job. A job that reads short is called not run, never green, and its run
  isn't counted.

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
lost jobs only. A release that finds a green run for its commit starts
none.

These figures predate the coordinate slices, which add three jobs and an
expected ten or so macOS minutes to each run, and the work-on slices, which add
four jobs and a few minutes of setup.

### Considered and left out

Left out as unneeded now, and listed in Absorbed PRD: an issue per failing suite
with a label and a commit range, a new staleness notice, one shared
concurrency group, runs started by pushes to main, bounds on API requests,
waits and starts, and a follower workflow. A week of real runs after merge
is the evidence for bringing any of them back.
