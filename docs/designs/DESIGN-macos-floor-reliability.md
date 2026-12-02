---
schema: design/v1
status: Draft
problem: |
  The macOS floor workflow reports per attempt from inside the run, treats a
  job GitHub never placed on a runner the same as a failing suite, has no
  retry, no job timeout and a concurrency group per run, and the release
  procedure's floor run is prose. Making its reading dependable needs logic
  that runs after a run ends and across runs, which the workflow can't do
  for itself.
upstream: docs/prds/PRD-macos-floor-reliability.md
---

# DESIGN: macos-floor-reliability

## Status

Draft

## Context and Problem Statement

`.github/workflows/macos-floor.yml` runs every macOS suite as one matrix job
per suite, three at a time, on a daily cron and on dispatch. Its last job,
`report`, runs inside the same run whenever anything was not a success and
comments on one perpetual issue. `scripts/macos-floor-watchdog.sh`, run every
four hours and on each push to main, takes the newest finished run titled
`macOS floor on main` as main's verdict and dispatches a replacement after 36
hours without one.

Four things the PRD requires can't be done from inside a run:

- **Telling a lost runner from a failing suite.** A job GitHub never placed
  ends `cancelled` with an empty runner name and no executed step (48 of 48
  measured), while the run itself ends `failure`. The in-run `report` job
  sees only "not success".
- **Retrying.** A run can't re-run its own jobs while it is in progress, and
  a retry made at once loses the same jobs, so something outside the run has
  to wait and then ask.
- **Reporting once per run.** A report made by a job of the run fires once
  per attempt.
- **Reading a commit across runs.** Whether main's head or a release commit
  has been read depends on every run for that commit, whoever started it.

The design also has to fit three constraints from the CI job-count work
(pull request #2316) that shares these files: the layout guard
`scripts/check-ci-layout.sh`, its rule that no concurrency group displaces a
scheduled or dispatched run, and its design's line that new workflows don't
use `workflow_run`.

Requirement numbers (R1 to R33) and fault numbers (F1 to F10) in this
document are the upstream PRD's. Each is restated where it is used, so the
text reads without the PRD open.

## Decision Drivers

- A never-placed job must be recognisable from the job's API record alone,
  with no log parsing.
- One classifier, used by the retry, the report, the watchdog and the
  release check, so the four can't disagree about what a reading is.
- No stored state: every decision is derived from the run, its jobs, the
  clock and the open issues, so a step that dies can be run again.
- Free hosted runners, the job token only, and no secret added.
- The undocumented parts of GitHub's behaviour (whether a re-run attempt
  fires `workflow_run`, whether queue time counts toward a job timeout, what
  conclusion a timed-out job records) must not be load-bearing.
- No edit to the floor's per-suite setup steps, their two guard scripts or
  the cancel-on-close workflow, and the smallest possible diff to
  `macos-floor.yml`, which the CI job-count work edits next.
- The release check runs on the maintainer's machine, which may be a Mac:
  `gh`, `git` and bash 3.2 constructs only.

## Considered Options

### Decision 1: Where the retry and the report run

Resolved inline.

A floor run that loses jobs has to be asked to run them again 30 to 60
minutes later, at most twice, and never when a suite failed (R5, R6). The
issue writes have to happen once per run, when no retry remains (R19). Both
need something that outlives one attempt of the run.

Key assumptions:

- `POST /repos/{owner}/{repo}/actions/runs/{run_id}/rerun-failed-jobs`
  re-runs jobs whose conclusion is `cancelled`. Seen once in this
  repository: attempt 2 of run 41874534268, started by hand with "Re-run
  failed jobs", held exactly the three jobs attempt 1 lost. The follower
  checks the new attempt's job list and stops with an error when the lost
  jobs aren't in it.
- The job token with `actions: write` may call that endpoint. GitHub's REST
  reference lists "Actions: write" as the fine-grained permission; it has
  not been called from a workflow in this repository, and the first lost
  job after merge is the proof (see Implementation Approach, Phase 5).

#### Chosen: a follower workflow that stays alive through the retries

A new workflow, `.github/workflows/macos-floor-follow.yml`, starts on
`workflow_run` (`completed`) of the floor workflow and on `workflow_dispatch`
with a run id. Its one Linux job runs `scripts/macos-floor-follow.sh`, which
classifies the run's jobs, and when a retry is due sleeps until 30 minutes
after the attempt ended, calls `rerun-failed-jobs`, polls the run every five
minutes until the new attempt ends, and repeats. When no retry remains it
writes the issues for a run on main and dispatches the watchdog.

`rerun-failed-jobs` is called only when no suite failed, so every job it
picks up is one that never got a runner. That is why a run in which one
suite failed and another was lost gets no retry: the same call would re-run
the failed suite, and re-running jobs one at a time doesn't work either,
since each per-job call starts a new attempt of the whole run and a second
is refused while the first is in progress.

Polling its own attempt means the follower doesn't depend on `workflow_run`
firing again for a re-run attempt, which GitHub doesn't document. If it does
fire, the extra follower run waits in a concurrency group keyed on the floor
run's id, starts after the first has finished, finds nothing left to do and
exits.

#### Alternatives Considered

- **Retry from the watchdog.** Its cron fires every four hours and can't
  hold a 30 to 60 minute delay; the scheduler is also the part of GitHub
  that runs hours late here.
- **Keep a report job inside the floor run.** It fires once per attempt, and
  a job can't re-run the run it belongs to.
- **One follower run per attempt, with no polling.** Shorter runs, but it
  makes the second retry and the final report depend on `workflow_run`
  firing for attempt 2 and 3. Polling costs one Linux job slot for the life
  of a run that lost jobs (9 of the last 24), on runners that are free for a
  public repository.
- **Re-run each lost job by id** (`POST /actions/jobs/{job_id}/rerun`). Three
  lost jobs would take three attempts, and the retry limit of two would be
  spent on one loss.

### Decision 2: How floor runs share macOS runners

Resolved inline.

Two floor runs at once ask for six macOS jobs against a limit of five; the
overlaps of 11-09, 11-19, 11-24 and 11-26 each came from a scheduled run and
a release run in separate groups (F7). Floor runs must not overlap (R9), and
a release-commit run that is waiting must never be cancelled to make room
(R10).

Key assumptions:

- GitHub accepts `queue: max` in a workflow-level `concurrency` block for
  this repository. The workflow-syntax reference documents the key with two
  values, `single` (the default: one pending run, a newer one cancels it)
  and `max` (up to 100 pending runs, started in the order they began
  waiting, none cancelled), and names no plan limit. The same page says
  ordering isn't guaranteed, so nothing here relies on order; only on no
  pending run being cancelled.

#### Chosen: one group for every floor run, with a full queue

`macos-floor.yml` gets

```yaml
concurrency:
  group: macos-floor
  cancel-in-progress: false
  queue: max
```

so one floor run executes at a time and the floor never holds more than its
own `max-parallel: 3` macOS jobs. A run that arrives while another executes
waits; with `queue: max` a later arrival waits behind it instead of
cancelling it. A re-run attempt re-enters the same group and waits the same
way.

A second protection doesn't depend on the `queue` key. The watchdog is the
only thing that starts floor runs automatically, and it starts none while a
floor run is in flight (queued, running, or waiting for a retry). So the
only runs that can ever be pending behind another are ones a person or a
release started. If `queue: max` turned out not to behave as documented, a
waiting release run could be cancelled only by a second release run or a
manual dispatch arriving during the same wait, and the release check starts
its run again when it finds it cancelled (Decision 4).

The floor's own cron is removed in the same change (Decision 3), since a
scheduled run would be an automatic start the watchdog can't hold back.

This is the second named exception to the CI job-count work's rule that no
concurrency group displaces a run started by a schedule or a dispatch; the
watchdog's own group is the first. It is an exception in form, since
dispatched runs share a group, and not in effect: with `queue: max` and
`cancel-in-progress: false` no run in the group is cancelled.

#### Alternatives Considered

- **A group per run (today).** Nothing stops two runs asking for six jobs.
- **One group with the default single pending slot.** A second pending run
  cancels the first, so a release run's safety would rest on the watchdog's
  hold-back alone.
- **A separate group for release runs.** A release run and a main run would
  overlap again, which is the fault being fixed.
- **A job-level group on the matrix job.** The legs of one run would run one
  at a time: 202 minutes instead of about 70.
- **Holding release runs back in the release check instead.** The check
  would have to wait for a free group before dispatching, and a watchdog run
  starting in the gap would bring the collision back.

### Decision 3: Tying a run to its commit, and what starts main's runs

Resolved inline.

A run dispatched with `ref=main` checks out whatever main is when its first
job starts, which can be hours after it was created once runs queue, and the
API's `head_sha` is the commit at dispatch time. The watchdog reads only
runs titled `macOS floor on main`, so a release run on main's head doesn't
count for main, and a run in which 15 of 19 suites never ran counts as
a verdict (F3). The floor's cron created its runs 5.3 to 12.8 hours late
over 90 days (F5), every loss of capacity fell in the hours those late runs
landed in, and nothing GitHub documents says why.

Key assumptions:

- A person who dispatches the floor by hand with a branch name gets a run
  that counts for no commit and writes no issue. With no input at all, the
  run is named for the commit main had at dispatch.

#### Chosen: sha-named runs, read by commit, started by the watchdog alone

Every run that should count is dispatched with a full commit sha as its
`ref` input and is named `macOS floor on <sha>`, which is the name the
release procedure already uses. A commit's reading is the outcome of the
newest run with that name that has a final outcome, whoever started it (R2,
R3). `run-name` becomes `macOS floor on ${{ inputs.ref || github.sha }}` and
the input's default becomes empty, so a bare manual dispatch reads and names
the commit it was dispatched at.

`scripts/macos-floor-watchdog.sh` becomes the one automatic starter. On each
push to main, on its four-hourly cron, and when the follower dispatches it
after a floor run's final outcome, it starts a run for main's head when the
head has no complete reading, no floor run is in flight, and the last
automatic start was at least six hours ago by creation time (R12, R13). It
also starts one when main's newest complete reading is more than 24 hours
old (R14). The `schedule` trigger is removed from `macos-floor.yml`.

That answers why scheduled runs are created hours late: the cause is
unknown, GitHub documents only that scheduled runs may be delayed or dropped
under load, and it isn't something this repository can fix. The design stops
depending on it. A push to main and a floor run's completion are events
GitHub delivers at once; the watchdog's cron remains as the last resort for
a day with no merge, and when it is late the 36-hour missing-run issue (R17)
is what says so.

#### Alternatives Considered

- **Keep `macOS floor on main` as the verdict title.** It ties a reading to
  how the run was started and misreads a run that queued while main moved.
- **Keep the floor's cron as one more starter.** It bypasses the six-hour
  spacing, can add a fifth run to a day, and fires into the hours where jobs
  are lost.
- **Record readings in a file, a cache entry or an issue body.** That is
  state that can drift from the runs it describes; the run list is already
  the record.
- **Let each push to main dispatch directly.** 26 release merges in 24 days,
  plus ordinary merges, would start far more than four runs a day.

### Decision 4: How the release enforces the floor reading

Resolved inline.

The release procedure's floor run is three shell commands in prose, and a
maintainer who skips or misreads them ships (F9). The release skill already
has a mechanism for enforced checks: each command under `## Release checks`
in `.claude/shirabe-extensions/release.md` is run in order, any non-zero
exit stops the release, and exit 5 with a last line
`confirm: <NAME>=<value>` makes the skill ask a person and run the command
once more with that variable set. A session holding the release grant is
still asked. The skill's preconditions also stop on any open issue labelled
`blocks-release`.

Key assumptions:

- The release commit is `origin/main`'s head after a fetch, as the prose
  section being replaced says.

#### Chosen: a declared check script using the same classifier

`scripts/release-floor-check.sh` is added to `## Release checks`, and the
prose section `## The macOS floor run` is rewritten to describe it. The
script reads the release commit's floor state with the shared classifier and
acts on it:

| State of the release commit | What the check does | Exit |
|---|---|---|
| An open floor issue labelled `blocks-release` exists | names the issues; starts and waits for nothing (R26) | 1 |
| Complete, every suite passed | prints the run; starts nothing (R23) | 0 |
| Complete, a suite failed | names the suites and the run; starts nothing (R23, R24) | 1 |
| A run for the commit is in flight | waits for that run | by outcome |
| No run, or only incomplete ones | dispatches one run and waits | by outcome |
| After the wait: any suite failed | names the suites (R24) | 1 |
| After the wait: no suite failed, some unread | prints the unread suites and `confirm: RELEASE_CONFIRMED_FLOOR=<sha12>,<suite>,...` (R25) | 5 |
| After the wait: eight hours passed with no final outcome | treated as incomplete, every unfinished suite unread (R23) | 5 |

When the skill runs the command again with `RELEASE_CONFIRMED_FLOOR` set,
the script starts nothing: it reads the newest final run for the commit and
exits 0 only when no suite failed and the value names that commit and
exactly the suites still unread. A confirmation for another commit, or one
that leaves out a suite, exits 1. The value holds only hex digits, suite
names and commas, which is the character set the skill passes through.

So an incomplete reading at release time can be overridden only by a person
answering the release skill's question, for one commit and a named list of
suites, and a failed suite can't be overridden at all: there is no variable
for it, and the suite's `blocks-release` issue stops the next attempt at the
precondition.

Waiting polls the run once every two minutes: 47 requests for the median
93-minute run, plus one job listing per attempt and a handful at the start,
under the 150 the PRD allows (R29), where `gh run watch` at its default
interval spent about 1,900. The poll follows the run through its retries,
since a retry is a new attempt of the same run id. A run found cancelled as
a whole is no reading, and the check dispatches once more before giving up
as incomplete.

Under `RELEASE_DRY_RUN=1` the script starts and waits for nothing and prints
the commit and one state: in flight, else the reading (green, red or
incomplete), else no run (R27).

#### Alternatives Considered

- **A required status check on main.** Pull requests don't wait for macOS,
  and a release is cut from a commit, not from a pull request.
- **A macOS gate inside `release.yml`.** The skill's checks run before that
  workflow is dispatched, and a workflow job can't ask a person about an
  incomplete run.
- **Keep `gh run watch`.** About 1,900 API requests for one wait, and it
  ends at the first attempt, before any retry.
- **A confirmation that names only the commit.** A person could confirm
  three unread suites and have nineteen pass through on a later run.

## Decision Outcome

**Chosen: 1 (polling follower) + 2 (one queued group) + 3 (sha-named runs,
watchdog as the only starter) + 4 (declared release check)**

### Summary

The floor workflow keeps running the suites and stops judging itself. It
gains a 90-minute job ceiling and a shared, queued concurrency group, and
loses its cron, its `report` job and its issue-writing permission. A new
classifier script turns a run's job list into a per-suite table of
`passed`, `failed` and `unread`, and into one of three states: in flight,
waiting for a retry, or final with an outcome. Three callers use it. The
follower retries lost jobs and writes the issues once. The watchdog decides
when main's head needs a run and raises the missing-run issue. The release
check decides whether the release commit may ship.

A reading, the word this document uses for a verdict, is defined once: it is
the outcome of the newest floor run named for a commit that has reached a
final outcome, and it is complete only when no suite is unread. Complete
green lets a release through. Complete red, or any failed suite, stops it
and opens a `blocks-release` issue per suite. Incomplete is not a reading:
it is never reported as a failure, the watchdog starts another run when the
spacing allows, and at a release only a person can accept it.

### Rationale

The four decisions lean on each other. Naming runs by sha is what lets a
release run count for main and lets the release check reuse a watchdog run,
which is where the macOS minutes are saved. Making the watchdog the only
automatic starter is what makes a shared group safe for a waiting release
run even if the `queue` key misbehaves. Keeping the retry in a follower that
polls, and deriving every state from the run list and the clock, means no
part depends on an event GitHub doesn't promise: when the follower dies, the
run becomes final by the passage of time, and the watchdog's next tick
writes what the follower didn't.

The cost is a follower job that can sit for hours, a floor that reads main
up to four times a day instead of once, and one file, `macos-floor.yml`,
edited by this work and then by the CI job-count work.

## Solution Architecture

### Overview

```
push to main ----------------+
watchdog cron (4-hourly) ----+--> macos-floor-watchdog.yml
follower, at final outcome --+        scripts/macos-floor-watchdog.sh
                                        | dispatch ref=<sha of main's head>
release check ---- dispatch ref=<sha>   v
        |                 +--> macos-floor.yml   (group macos-floor, queue max,
        |                 |      suites -> floor matrix, 90-minute ceiling)
        | poll            |             | workflow_run: completed
        v                 |             v
scripts/macos-floor-reading.sh <-- macos-floor-follow.yml
   (the classifier)              scripts/macos-floor-follow.sh
                                   wait 30 min -> rerun-failed-jobs -> poll
                                   final outcome -> issues -> dispatch watchdog
```

### Components

**`scripts/macos-floor-reading.sh` (new), the classifier.** Read-only. Two
forms: `run <run-id>` and `commit <sha>`.

A run is a floor run only when its own record says all of: `path` is
`.github/workflows/macos-floor.yml`, `event` is `workflow_dispatch`,
`head_repository.full_name` is this repository, and `head_branch` is the
default branch. Any other run, whatever it is named, is reported as
`state=not-floor` and no caller acts on it. A workflow's name and a run's
name can be set by a pull request or a branch; these four fields can't,
since only someone with write access can dispatch the default branch's copy
of the file. The classifier also checks every value it takes from the API
before using it: a run id is digits, the sha in a run's name is 40 hex
characters or the run counts for no commit, and a suite name must match
`^[A-Za-z0-9._-]{1,64}$` or its job is `unread` and its name is never
printed. Values reach `gh` as arguments and are compared in shell; none is
placed inside a `--jq` program or any other program string.

It lists the run's jobs with `filter=latest` and classifies each job named
`macOS floor: <suite>`:

| Suite state | Job record |
|---|---|
| `passed` | conclusion `success` |
| `failed` | conclusion `failure` or `timed_out`; or the job had a runner, ended `cancelled`, and ran for at least the 90-minute ceiling |
| `unread` | conclusion `cancelled` with an empty `runner_name` and no step started (never given a runner); or `cancelled` after starting, below the ceiling; or `skipped`; or not finished |

The ceiling rule uses the job's own `started_at` and `completed_at`, so it
holds whatever conclusion GitHub records for a job stopped by
`timeout-minutes`. A test asserts that the constant in the script equals the
`timeout-minutes` of the `floor` job.

From the table, the run's conclusion, its attempt number and the clock, it
derives one state:

| State | Rule |
|---|---|
| `running` | the run's status isn't `completed` |
| `retry-pending` | completed with conclusion `failure`; the `suites` job succeeded; no suite `failed`; at least one suite never given a runner; `run_attempt` below 3; and the attempt ended less than 60 minutes ago |
| `final` | anything else |

and for a final run one outcome:

| Outcome | Rule | A reading? |
|---|---|---|
| `green` | every suite `passed` | yes, complete |
| `red` | no suite `unread`, at least one `failed` | yes, complete |
| `incomplete` | at least one suite `unread`; lists the failed suites too, if any | no |
| `no-suites` | the `suites` job didn't succeed, so no suite job started | no |

A run cancelled as a whole (conclusion `cancelled`) is `final` and
`incomplete`. A run is in flight when it is `running` or `retry-pending`.
`commit <sha>` lists the runs of the workflow file, keeps the floor runs
named `macOS floor on <sha>`, newest first, and prints the in-flight run if there is one, else the newest final
run's outcome, else `none`.

The 60-minute limit in `retry-pending` is what makes the state a function of
the run and the clock alone. If no retry has started an hour after an
attempt ended, whatever the reason, the run is final and incomplete, and the
watchdog is free to start another.

**`scripts/macos-floor-follow.sh <run-id> [--dry-run]` (new).** Loops on the
classifier's state:

0. `not-floor`: exit at once, having called nothing that changes anything.
1. `running`: poll every five minutes.
2. `retry-pending`: sleep until 30 minutes after the attempt ended, read the
   state again, and if it is still `retry-pending` call
   `rerun-failed-jobs`. Then confirm the new attempt lists the lost jobs and
   only those; if not, stop with an error and write nothing.
3. `final`: if the run's sha is on main (the compare API reports main as
   ahead of or identical to it), sync the issues below. Then dispatch
   `macos-floor-watchdog.yml`. A run on any other commit writes nothing
   (R20).

Issue sync for a final run on main, each write carrying a hidden marker
`<!-- macos-floor: run=<id> suite=<name> -->` so repeating it is a no-op
(R19):

- For each `failed` suite: an open issue titled
  `macOS floor: <suite> is failing` and opened by `github-actions[bot]` gets
  a comment and, if it lost it, the label `blocks-release` again; otherwise
  a new one is opened with that label. An issue of the same title opened by
  anyone else is ignored. Either write carries the run link, the commit,
  and a compare link from the commit of the newest earlier run on main in
  which that suite passed, found by walking back at most ten runs, or a
  sentence saying no passing run was found (R15). This happens whether or
  not other suites were unread.
- For each `passed` suite with an open issue of that title: a comment naming
  the run, then close (R16). An `unread` suite leaves its issue alone.
- For `no-suites`: the same open-or-comment on
  `macOS floor: the run could not list its suites`, with `blocks-release`;
  a later main run whose suite jobs started closes it (R18).
- Nothing is written for an unread suite, and nothing for an `incomplete`
  run with no failed suite (R4, R7).
- Nothing reads or writes the old issue `CI: the macOS floor run is red`
  (R21).
- An issue or comment holds the suite name, the run link, the commit and the
  compare link, and nothing copied from a job's log or error text.

Open issues are listed, not searched, as the watchdog does today, because
the search index lags. `--dry-run` prints the table, the state, the jobs it
would re-run and each issue write it would make, and makes no call that
changes anything. That is the replay the PRD's acceptance criteria use, and
it runs from a laptop against any past run id as well as from the workflow.

**`.github/workflows/macos-floor-follow.yml` (new).** Triggers:
`workflow_run` (`workflows: [macOS floor]`, `types: [completed]`) and
`workflow_dispatch` with `run_id` and `dry_run` (default `true`).
Top-level `permissions: {}`; the one job, on `ubuntu-latest` with
`timeout-minutes: 350`, has `contents: read`, `actions: write` and
`issues: write`. Concurrency group
`macos-floor-follow-${{ github.event.workflow_run.id || inputs.run_id }}`,
`cancel-in-progress: false`. The job carries an `if:` that, for a
`workflow_run` event, requires the triggering run's `path`, `event`,
repository and `head_branch` to be those of a floor run, so a run that only
shares the floor's name starts no job and gets no token. The same `if:`
requires the follower's own ref to be the default branch, so a dispatch of a
branch's copy of the file starts no job either. It checks out the
default branch with `persist-credentials: false` and runs the script with
the run id passed through `env`; no other field of the event is used in an
expression or a command. The script checks the dispatched `run_id` is digits
and re-checks the run through the classifier.

**`.github/workflows/macos-floor.yml` (changed).** Five edits, none to a
setup step: the concurrency block of Decision 2; `timeout-minutes: 90` on
the `floor` job, at job level so `scripts/check-macos-floor-setup.sh`, which
compares step-level timeouts, sees no difference (R8); the `schedule`
trigger removed; `run-name` and the `ref` input default as in Decision 3;
and the `report` job and `TRACKING_TITLE` removed, which leaves the workflow
with `contents: read` only.

**`scripts/macos-floor-watchdog.sh` (changed).** Each tick:

1. Lists the newest 100 floor runs and, through the classifier, finds
   whether any is in flight, the reading of main's head, and main's newest
   complete reading.
2. Starts a run for main's head, by dispatching `macos-floor.yml` with
   `inputs[ref]=<sha>`, when no floor run is in flight, the last automatic
   start (a floor run whose `actor` is `github-actions[bot]`) was created at
   least six hours ago, and either the head has no complete reading or
   main's newest complete reading is more than 24 hours old (R11 to R14). A
   release run doesn't count toward the six hours, since a person's `gh`
   started it. A second, independent brake refuses a start when four
   automatic runs were already created in the last 24 hours, so a
   misclassification can't turn the watchdog, floor and follower into a loop
   that spends macOS minutes.
3. At 36 hours since main's newest complete reading, opens or comments on
   `CI: the macOS floor run is missing`, saying which of two causes applies:
   no run was started, or runs were started and ended incomplete, with links
   to them (R17). The next complete reading closes it.
4. As a backstop for a follower that never ran, performs the follower's
   issue sync for the newest final run on main when its outcome is more than
   30 minutes old. The markers make this a no-op when the follower already
   wrote.

`macos-floor-watchdog.yml` keeps its triggers and its concurrency block
byte for byte; its pull-request path filter gains the classifier script, so
a change to it runs the watchdog's dry run.

**`scripts/release-floor-check.sh` (new)** and the edit to
`.claude/shirabe-extensions/release.md`, as Decision 4 describes.

**Tests.** Each script gets a `*_test.sh` beside it that runs it against a
stub `gh` first on `PATH`, the way `scripts/macos-floor-watchdog_test.sh`
does, with the clock fixed by an environment variable. Fixtures under
`scripts/macos-floor-reading/fixtures/` are the recorded job lists of real
runs: 41874534268 (jobs lost in two attempts), a green run, a run a person
cancelled, plus built cases for a failed suite beside a lost one, a job
stopped at the ceiling, a failed `suites` job, a run with the floor's name
from another path, branch, event or repository, and a job whose suite name
holds characters outside the allowed set. The classifier, follower
and watchdog tests run on Linux in `check-macos-floor-legs.yml`, where the
watchdog's tests run today. The release check's test joins
`scripts/bash-floor/release.list`, so it also runs under bash 3.2, as the
other release check's test does.

### Key Interfaces

`macos-floor-reading.sh run <id>` prints, one per line and in this order,
`run=<id>`, `attempt=<n>`, `sha=<sha or empty>`, `state=<not-floor|running|retry-pending|final>`,
`outcome=<green|red|incomplete|no-suites>` (final only), `retry_at=<epoch>`
(retry-pending only), then `suite <name> <passed|failed|unread> <reason> <job-id>`
per suite. Reasons are `success`, `failure`, `ceiling`, `never-placed`,
`cancelled`, `skipped`, `unfinished`. `commit <sha>` prints
`commit=<sha>`, `floor=<in-flight|green|red|incomplete|none>` and `run=<id>`.
Exit 0 when it could classify, 2 when a call failed. Callers parse these
lines and nothing else.

Dispatch contract: a counting run is `macos-floor.yml` dispatched on the
default branch with `inputs.ref` set to a 40-character sha. Its name,
`macOS floor on <sha>`, says which commit it read, and counts only on a run
that passes the classifier's four provenance checks.

Issue contract: titles `macOS floor: <suite> is failing`,
`macOS floor: the run could not list its suites` and
`CI: the macOS floor run is missing`, each opened by `github-actions[bot]`;
the first two carry `blocks-release`. The release check's open-issue stop
matches the `macOS floor: ` prefix, that author and the label together.

Release contract: exit 0 pass, 1 stop, 5 with
`confirm: RELEASE_CONFIRMED_FLOOR=<first 12 of sha>,<unread suites, sorted>`.

### Data Flow

A merge to main triggers the watchdog. It finds the head unread and nothing
in flight, and if six hours have passed since its last start it dispatches a
run named for the head's sha. The run waits in the `macos-floor` group if
another is executing, then runs 20 suites three at a time. When the attempt
ends, `workflow_run` starts the follower. If every suite passed or any
failed, the run is final: the follower opens, comments on or closes the
suite issues and dispatches the watchdog, which decides whether main has
moved and another run is due. If jobs were lost and none failed, the
follower waits 30 minutes, asks for them again, and polls; after two retries
or an hour with no retry the run is final and incomplete, nothing is written
about it, and the watchdog starts a new run when the spacing allows. If main
goes 36 hours without a complete reading, the watchdog's issue says so and
why.

At a release, the check reads the same run list for `origin/main`'s head. If
the watchdog's run for that commit is already complete and green, the check
passes without spending a macOS minute. If one is in flight, it waits on it.
Otherwise it dispatches its own, which the group queues behind whatever is
executing, and reads the outcome.

How a red or incomplete run reaches the owner: a failed suite becomes an
issue labelled `blocks-release`, which notifies everyone watching the
repository and stops the next release at its precondition. An incomplete run
by itself tells nobody, on purpose; it becomes visible at 36 hours through
the missing-run issue, or sooner at a release, where the check stops and
asks.

### Layout guard and cross-unit rules

Checked against `scripts/check-ci-layout.sh` on main:

| Workflow | `concurrency-block` | `concurrency-sha` | `reusable-concurrency` | `unique-names` |
|---|---|---|---|---|
| `macos-floor.yml` | not asked: no pull-request trigger | passes: the group is a fixed string | not a called workflow | name unchanged |
| `macos-floor-follow.yml` | not asked: no pull-request trigger | passes: the group names a run id | not a called workflow | new name, `macOS floor follower` |
| `macos-floor-watchdog.yml` | block unchanged, still the named exception | unchanged | unchanged | unchanged |

No rule on main needs a new exception. Two things do need the coordinator's
word, because they touch rules the CI job-count work owns:

- **A permission exception for the follower.** Pull request #2349 adds a
  permissions rule to the guard with two exempt files, the cancel-on-close
  workflow and the watchdog. The follower holds `actions: write` and
  `issues: write` for the same reasons the watchdog does and would be a
  third. `macos-floor.yml` goes the other way and becomes read-only.
- **The shared group**, as the second named exception to that work's
  displacement rule (Decision 2).

The follower has no pull-request dry run. Its logic lives in scripts whose
tests run on every pull request that touches them, and the workflow file is
a checkout and one command. A pull-request trigger couldn't exercise
`workflow_run` anyway, would add a job to pull requests, and would need a
second concurrency exception in the guard like the watchdog's. The dry run
is the `workflow_dispatch` form with a past run id, or the script run by
hand.

On the job-count design's line that new or merged workflows never use
`workflow_run`: the line guards against a privileged run acting on
pull-request code or on a run a pull request shaped. `workflow_run` matches
the triggering workflow by name, and a pull request can add a workflow with
the floor's name, so the follower's safety rests on what it checks, not on
the floor having no pull-request trigger: its job doesn't start unless the
triggering run is the default branch's `macos-floor.yml`, dispatched in this
repository; it runs the default branch's copy of one script; it never checks
out the commit the floor run read; it downloads no artifact; and it takes
one integer from the event. Its token is the job token with the three scopes
named above and no secret. With those checks stated, that line should be
read as scoped to pull-request workflows, with the follower named as outside
it.

### Cost

One floor run is 20 macOS jobs and about 202 macOS minutes; the group holds
at most 3 of the 5 macOS slots at any moment, before and after.

| Per day | Before | After, at the limit |
|---|---|---|
| Automatic runs on main | 1 (202 min, 20 acquisitions) | at most 4 (808 min, 80 acquisitions) |
| Release-commit runs | about 1.1 (222 min, 22 acquisitions) | at most the same; none when the head already has a complete green reading |
| Retries | none automatic | at most 2 per run, lost jobs only; at the measured rate (9 runs in 24 lost jobs, about 3 each) about 5 acquisitions |
| Floor total | about 424 min, 42 acquisitions | at most about 1,030 min, 102 acquisitions, plus retries |
| All macOS load | about 3,000 min, 280 acquisitions (42% of 7,200 slot-minutes) | about 3,600 min, 340 acquisitions (50%) |

The automatic figure is a ceiling the six-hour spacing enforces, not an
estimate: a day with no merge after the last reading starts one run, for the
24-hour refresh.

### What niwa's push-to-main macOS leg lacks

niwa is outside this work; this note records what the same reasoning finds
there. Its one macOS job runs the whole suite on the merge commit about 1.2
times a day, so it needs no schedule and no watchdog. It lacks three things
the floor has after this design. A red or never-placed push leg tells
nobody: no issue is opened, and a job lost to capacity leaves that commit
unread with no retry. There is no reading by commit, so nothing can say
whether the commit being tagged was ever read on a Mac. And the release has
no macOS gate: `release.yml` builds the darwin binaries on Linux, so either
it gains a macOS job the build job needs, or the release procedure requires
a green macOS job on the tagged commit.

## Implementation Approach

Each phase is one pull request to main and leaves the floor working. Nothing
is switched on before the thing it depends on exists.

### Phase 1: The classifier

The script, its fixtures and its test, wired into
`check-macos-floor-legs.yml`. Nothing calls it yet. This goes first because
every later phase depends on its states, and because its fixtures are the
replay evidence for the faults measured so far.

Deliverables:
- `scripts/macos-floor-reading.sh`, `scripts/macos-floor-reading_test.sh`,
  `scripts/macos-floor-reading/fixtures/`
- `.github/workflows/check-macos-floor-legs.yml` (path filter, test step)
- `scripts/check-bash-floor.sh` (the header's list of scripts kept off the
  floor)

### Phase 2: The follower, in dry run only

The follow script, its test and the follower workflow with only the
`workflow_dispatch` trigger. It can replay any past run and writes nothing.
The replays of the measured runs are recorded in the pull request.

Deliverables:
- `scripts/macos-floor-follow.sh`, `scripts/macos-floor-follow_test.sh`
- `.github/workflows/macos-floor-follow.yml`
- `scripts/check-ci-layout.sh` permission exemption, if pull request #2349
  has merged by then

### Phase 3: Switch the floor over

One change, because the pieces are only correct together: the floor's
ceiling, group, name and removed cron and report job; the follower's
`workflow_run` trigger; and the watchdog's new rules. Before it merges, a
proof run on the branch (dispatched with the branch as the workflow ref)
shows `queue: max` accepted and a suite stopped at a lowered ceiling. A
branch run is not a floor run to the classifier, so the stopped job's API
record is saved as a fixture, and the classifier's test shows it `failed`.

Deliverables:
- `.github/workflows/macos-floor.yml`
- `.github/workflows/macos-floor-follow.yml` (trigger)
- `scripts/macos-floor-watchdog.sh`, `scripts/macos-floor-watchdog_test.sh`
- `.github/workflows/macos-floor-watchdog.yml` (path filter and comments
  only)

### Phase 4: The release check

Deliverables:
- `scripts/release-floor-check.sh`, `scripts/release-floor-check_test.sh`
- `.claude/shirabe-extensions/release.md`
- `scripts/bash-floor/release.list`,
  `.github/workflows/check-release-scripts.yml` (path filter)

### Phase 5: A week of real runs

Seven days after Phase 3 merges, a written record of every floor run in the
week against the PRD's observed criteria: each run's outcome, each retry and
when it started, each issue opened and closed, the automatic starts per day,
the macOS minutes and acquisitions, and whether the job token's re-run call
and `queue: max` behaved as assumed. It also proposes closing the old
perpetual issue, which is a maintainer's action.

Deliverables:
- the record, posted where the plan says

## Security Considerations

The repository is public, and the design adds a workflow that holds a write
token and a script whose answer decides whether a release ships. Four things
matter.

**A run that only looks like the floor.** `workflow_run` matches a workflow
by name, and a pull request, a fork's included, can add a workflow named
`macOS floor` whose run is named for main's head. Without a check, that run
would start the follower, which could then open `blocks-release` issues on
forged failures, or leave a forged green run for the release check to
accept. The classifier therefore accepts a run only on four fields of the
run's own record that a pull request can't set: the workflow file's path,
the `workflow_dispatch` event, this repository as the head repository, and
the default branch as the head branch. The follower's job carries the same
test as an `if:`, so a look-alike run starts no job and is issued no token.
The watchdog and the release check list runs through the workflow file and
the classifier, never by title alone. What remains is a person with write
access, who can dispatch the real workflow on any commit: a run on a commit
that isn't on main writes no issue, and a run on main's head is the floor
doing its job.

**Values taken from the API.** Run ids, the sha in a run's name, and suite
names taken from job names are data, not trusted text. Each is checked
against a fixed pattern before use (digits; 40 hex characters; letters,
digits, `.`, `_` and `-`), is passed to `gh` as an argument or compared in
shell, and is never placed in a program string or evaluated. A suite name outside the
pattern is never printed, so it can't break out of an issue's hidden marker
or put text into the `confirm:` line the release skill reads. Nothing from a
job's log or error message is copied into an issue.

**The follower's token.** Top-level `permissions: {}`; the one job has
`contents: read`, `actions: write` and `issues: write`, and no secret.
`actions: write` could cancel or re-run any run and dispatch any workflow,
so the script calls exactly two write endpoints on Actions:
`rerun-failed-jobs` on a run the classifier has accepted, and a dispatch of
`macos-floor-watchdog.yml`. Its test's stub `gh` fails on any other write
call, so a later change that adds one fails the suite. The job's `if:` also
refuses a dispatch from any ref but the default branch. It runs the default branch's copy of the script,
checked out with `persist-credentials: false`, never checks out the commit
the floor read, and downloads no artifact. Only the run id is taken from the
event, through `env`. A dispatch of the follower with `dry_run` off lets a
person with write access repeat the issue writes for a past run; the markers
make that a no-op. The watchdog's cap of four automatic starts in 24 hours
bounds what a fault in the watchdog, floor and follower cycle can spend.
Existing issues are matched on title and on `github-actions[bot]` as their
author, so an issue someone else opens with a floor title is neither
commented on, closed, nor allowed to stand in for the labelled one.

**The release confirmation.** `RELEASE_CONFIRMED_FLOOR` is a check that a
person looked, not an authorization boundary: anyone with a shell on the
release host can set a variable. What it can let through is narrow. The
release skill clears every `RELEASE_CONFIRMED_*` variable before the first
run of a check, and the script reads the run again and passes only when the
value names this commit and exactly the suites still unread, with no suite
failed. A failed suite has no confirmation at all. The script dispatches
only `macos-floor.yml` on the default branch with `origin/main`'s sha, using
the maintainer's own `gh` login.

No new dependency, download or secret is added. The scripts use `gh` with
its built-in `--jq`, `git` and bash, as the watchdog does, and the follower uses the same
`actions/checkout` reference as the sibling workflows. Everything read and
written (run and job metadata, commit ids, links) is already public.

The suite-name pattern is matched against the whole name, so a name holding
a newline fails it. The exact form of a run's `path` field is taken from the
recorded fixtures of real runs in Phase 1, not assumed; a mismatch there
would make every run `not-floor`, which stops the floor from being read but
lets nothing through.

Residual risk: a maintainer with write access can still spend macOS minutes
by dispatching the floor by hand, as today, and can dispatch it on an older
commit of main whose failing suite would open a `blocks-release` issue,
which delays a release and nothing more. A job can fail between the
follower's read and its re-run call and be re-run with the lost ones; the
follower's check of the new attempt's job list catches that and stops before
reporting. And until the first lost job
after merge, the job token's right to call `rerun-failed-jobs` is assumed
from GitHub's reference. A refusal there leaves a run incomplete, which is
the safe direction.

## Consequences

### Positive

- A lost runner is never reported as a failing suite, and a failing suite is
  never retried into green.
- Main's head is read within about six hours of a merge instead of once a
  day at an hour GitHub picks, and no start depends on the scheduler being
  on time.
- A release can't ship past a failed suite, and can pass an incomplete run
  only on a person's answer naming the unread suites.
- A release reuses a green reading of the same commit, so a release cut soon
  after a floor run costs no macOS minutes.
- Floor runs can no longer take more than three of the five macOS slots.
- Every state is derived from the run list, so any step can be run again and
  the replay of a past run is the same code as production.

### Negative

- The floor can use up to four times the macOS minutes it uses today for
  main's runs, taking total macOS load from 42% to about 50% of the
  slot-minutes.
- A follower job can occupy a Linux job slot for up to 350 minutes while it
  waits on retries.
- A run with one failed suite and lost jobs gets no retry, so the lost
  suites stay unread until main's next run.
- Three assumptions are proved only after merge: the job token's re-run
  call, `rerun-failed-jobs` picking up never-placed jobs every time, and
  `queue: max`.
- Runs wait behind each other. A release run dispatched while another floor
  run executes can wait up to that run's drain time before it starts.
- `macos-floor.yml` is edited here and then again by the CI job-count work,
  whose plan also says the floor still triggers on its schedule, which this
  design removes.
- A person dispatching the floor with a branch name gets a run that counts
  for nothing.

### Mitigations

- The six-hour spacing is a constant in the watchdog; the week's record
  gives the measured minutes, and the spacing can be widened without
  touching anything else.
- The follower's wait is on free Linux runners, and it ends early whenever
  the run reaches a final outcome.
- The failed suite in a mixed run is reported and blocks a release; no
  platform failure was measured in 90 days, so the case is rare.
- Each unproved assumption has a fallback that fails safe: a refused re-run
  call leaves the run incomplete, never green; a re-run that picks up the
  wrong jobs stops the follower before it reports; without a working
  `queue: max` the watchdog's hold-back and the release check's second
  dispatch still protect a release run. Phase 3's proof run and Phase 5's
  record check each one.
- The eight-hour cap on the release check's wait bounds the queueing.
- The overlap with the CI job-count work is a stated order: this work's
  Phase 3 lands first and that work's floor item rebases on it, with its
  schedule line amended to say the watchdog's schedule.
- The `ref` input's description says to pass a full sha for a run that
  should count.
