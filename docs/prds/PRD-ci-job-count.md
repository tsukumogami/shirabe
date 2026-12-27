---
schema: prd/v1
status: Done
problem: |
  One push to shirabe or koto creates more CI jobs than the organization's 20
  concurrent hosted-runner slots (5 macOS at the time) can start, and
  superseded runs keep their slots. Contributors wait many times longer for a verdict than the checks
  take to run, and activity in one repository stalls the other.
goals: |
  One pull-request push fits inside the account's slots: at most 16 Linux jobs in
  shirabe and 10 in koto for a typical push, with every existing check still
  running. A newer push cancels the run it supersedes in shirabe, koto, niwa and
  bunki, and a failing job that runs several suites names the suite that failed.
absorbed:
  - docs/briefs/BRIEF-ci-job-count.md
---

# PRD: CI job count

## Status

Done

Absorbed [BRIEF-ci-job-count](docs/briefs/BRIEF-ci-job-count.md); carried in Absorbed Brief.

Amended after acceptance, during design: R1 and R19 changed. Run data showed
that four suites at once on a hosted Linux runner finish in about half the
serial time, not a quarter, so the first figures (14 Linux jobs, 20 minutes
per Linux job, 30 per macOS job) could not all hold. R1 now allows 16 Linux
jobs, and R19 allows 25 minutes on Linux and 40 on macOS.

Amended after planning: the macOS part of R1 is staged, by a decision of the
repository's owner. In the first stage the macOS legs stay as they are on
ready pull requests and on pushes to the default branch, one short macOS
smoke job is added on ready pull requests, and the scheduled macOS floor is
repaired by separate work on the scheduled floor. The regrouping of the
macOS legs into 4 jobs is held until a second-stage decision, to be made on
a week of data from the scheduled floor. R1, its acceptance criterion and
the macOS decision under Decisions and Trade-offs say so; R3 and R4 are
unchanged and hold in both stages.

## Absorbed Brief

The feature exists because contributors to shirabe and koto wait far longer for
CI than the checks take to run, and the wait is queueing, not execution. The
brief framed the cause as a count problem: one push asks for more jobs than the
account's 20 concurrent hosted-runner slots, superseded runs keep the slots
they hold, and the shared cap couples the two repositories, so a busy day in
one stalls the other. The people who pay are everyone waiting on a verdict: a
person iterating on a review comment, and an agent session that holds a pull
request open until its checks finish. This document's Problem Statement gives
the measurements.

The outcome it asked for is a contributor who gets the same checks back in
about the time they take to run, whose newer push replaces the older run in
any of the four repositories, and who no longer pays for another repository's
activity. A failing check still says which suite failed, and a maintainer can
see that nothing was lost. Goals and User Stories carry those forward; the
brief's five paths (waiting on a verdict, pushing over a run in flight, pushing
to koto while shirabe is busy, reading a failure, confirming nothing was lost)
are the stories here.

The brief drew the boundary this document keeps. In: how jobs are grouped in
shirabe and koto, cancellation of superseded pull-request runs in all four
repositories, how a job running several suites reports a failure, the evidence
that no check was lost, the macOS legs, and the required checks. Out: removing
or weakening any check, author-conditional CI, self-hosted or paid runners,
branch protection and ruleset changes, regrouping in niwa and bunki, tsuku's
CI, and moving any suite to run less often unless a later document decides it
explicitly with its cost. Out of Scope and Decisions and Trade-offs record
each of those.

## Problem Statement

A contributor who pushes to a pull request in shirabe or koto waits far longer
for CI than the checks take to run. The time goes to queueing. The
organization's repositories ran on GitHub-hosted runners under the free plan,
which allowed 20 concurrent jobs across the account, 5 of them macOS. One push
creates more jobs than that.

The macOS limit has risen since. On 2026-12-24, 47 to 49 macOS jobs ran at
once, which suggests a limit of about 50. Where this document counts against
5 macOS slots, it means the earlier limit.

Measurements from the Actions API on 2026-11-30:

- koto, over 3.8 days: 938.7 hours queued against 80.1 hours executing. The
  median job ran 55 seconds after queueing 975 seconds. The median push took
  47.9 minutes to finish for 74 runner-minutes of work whose longest job is 18
  minutes. One push creates 33 jobs.
- shirabe, over 21 hours: 109.9 hours queued against 74.2 executing, with a
  median push-to-done of 31 minutes. One push creates a median of 69 jobs (84
  at most) across 32 workflows. Six workflows account for 89% of execution
  time: the koto entry floor (25%), the coordinate scripts (19%), the skill
  gate (16%), the rule registry (12%), the work-on scripts (11%) and the
  execute scripts (6%).
- koto's median queue was 15 seconds on a quiet shirabe day and over 20
  minutes on busy ones. The repositories are coupled through the shared cap.

Three things produce the job count. shirabe has 59 pull-request workflows
holding about 111 distinct jobs, many of which run one short script, and four
of its heaviest workflows are sharded into parallel slices to cut wall-clock
time. koto's `validate.yml` has 28 check jobs, 24 of which set up a toolchain
and restore a cache, and 12 of which each compile koto in release mode to run
a script or test that takes seconds. And a run that a newer push has already
superseded keeps going: 21 of shirabe's 59 pull-request workflows carry a
concurrency block (20 of them cancel superseded runs), and none in koto, niwa
or bunki do.

Under a 20-slot cap, fewer and longer jobs finish sooner than many short ones.
The earlier work that split shirabe's suites into slices assumed the account
could absorb about 30 more jobs per pull request; the measurements show it
cannot.

## Goals

- A push to a pull request in shirabe or koto creates few enough jobs to start
  together, so the verdict arrives about when the longest job ends.
- The verdict covers exactly what it covers today. No check is removed,
  weakened or made optional.
- A newer push to a pull request stops the run it supersedes, in shirabe,
  koto, niwa and bunki, and no run on a default branch is ever cancelled that
  way.
- A contributor can tell which suite failed in a job that runs several,
  without scanning unrelated output.
- A maintainer can verify from the implementing pull request that every suite
  that ran before still runs.

## User Stories

- As a contributor to shirabe or koto, I want my push to produce a verdict in
  about the time the checks take, so that I can act on review comments without
  waiting half an hour for a queue.
- As a contributor who pushes a fix while an earlier run is in flight, in any
  of the four repositories, I want the earlier run cancelled, so that my new
  run doesn't wait behind work nobody will read.
- As a koto contributor, I want my short jobs to start promptly during a busy
  shirabe afternoon, so that another repository's activity doesn't decide how
  long I wait.
- As a contributor reading a failed check, I want the failing suite named in
  the job's log and in its step summary, so that a job running twenty suites
  is as easy to diagnose as twenty jobs were.
- As a maintainer reviewing a regrouping pull request, I want a list of the
  former jobs each new job absorbs with each suite's command, so that I can
  confirm nothing was lost.
- As a repository admin, I want the checks that branch protection requires to
  keep reporting under the same names, so that no settings change is needed
  to merge.

## Requirements

### Functional

**R1. shirabe job budget.** A pull-request event on one head commit starts at
most 16 jobs on Linux runners in shirabe, whatever paths the change touches.
On macOS runners the budget is staged. In the first stage a ready (non-draft)
pull request starts no more macOS jobs than it did before this work, plus
one: a short smoke job that builds and tests the binary and runs a few floor
suites with koto installed. The ceiling of 4 macOS jobs on a ready pull
request is the second stage's target and is held until the decision that
opens that stage. A job counts when it starts on a runner; a job skipped by
a condition does not.

**R2. koto job budget.** A pull-request event on one head commit starts at
most 10 jobs in koto when the change matches none of the path filters on
koto's path-filtered workflows (today `validate-plugins.yml`,
`eval-plugins.yml`, `run-evals.yml`, `claude-code-conventions.yml` and
`validate-docs.yml`), and at most 15 for any change. The same ceilings apply
to draft and ready pull requests; koto runs no macOS job on pull requests.

**R3. Every check still runs.** Every command that a pull-request job runs
today still runs after the change, on every pull request on which it runs
today. A command may run on more pull requests than it does today; it may not
run on fewer. The same holds for the other events those workflows run on: a
command that runs today on a push to the default branch, on a schedule or on
a manual dispatch still runs on that event. That includes the macOS legs
that run today on a push to the default branch: the first stage leaves them
in place, and a later regrouping of the macOS legs has to keep them on that
event. One stated exception: the macOS legs of five suite lists (rule-registry, plan, deliver, offload-baseline and jev-withhold) stop running on pull requests and on pushes and run only in the
scheduled macOS floor; Decisions and Trade-offs records why.

**R4. Conditions are preserved.** A check that today skips draft pull requests
still runs on every ready pull request. A check that today runs on macOS for
ready pull requests still runs on macOS for ready pull requests. A check that
runs against a specific koto release still runs against that release. In the
first stage the macOS legs keep the jobs they run in today, so this holds
without any of them moving; the smoke job is added beside them and replaces
none. The five suite lists named under R3 are the exception: their macOS
legs leave ready pull requests for the scheduled floor.

**R5. Duplicates may run once.** A command that today runs more than once for
the same head commit under identical conditions (the same command, runner
image and tool versions) may run once. The implementing pull request names
each such case and states why the conditions are identical. Where identity
isn't shown, both runs stay.

**R6. Suites keep running after a failure.** When one suite fails in a job
that runs several, the remaining suites still run and the job ends failed. A
failure of the job's shared setup or build stops the job at once and is
reported as a setup failure, distinct from a suite failure.

**R7. A failing job names the suite.** A job that runs more than one suite
reports, for every run: an error annotation in the log naming each failed
suite, and a step summary listing every suite the job was responsible for
with one of four results: `passed`, `failed`, `skipped` or `not run`.
`skipped` is used only for a suite whose paths the change did not touch.
`not run` is used only when the job's setup failed before any suite started.

**R8. The job result is the suites' result.** A job that runs several suites
fails if and only if at least one of its suites, or its setup, fails.

**R9. Superseded pull-request runs are cancelled.** Every workflow in shirabe,
koto, niwa and bunki whose triggers include `pull_request` or
`pull_request_target` declares a workflow-level concurrency group such that a
new run for the same workflow and the same pull request cancels an older run
that is queued or in progress. A run for a different pull request, or for a
different workflow, is never in the same group.

**R10. Runs on a default branch are never cancelled.** No concurrency group
added or changed by this work cancels or displaces a run triggered by a push
to a default branch, a schedule or a manual dispatch. For those events the
group's value includes the run's commit SHA or its run ID, so runs for
different commits never share a group, and cancellation of in-progress runs is
off. One exception is carried over unchanged: shirabe's
`macos-floor-watchdog.yml` deliberately serializes its non-pull-request runs
in one group, where a newer pending run replaces an older pending one.

**R11. Concurrency is declared by the caller.** A reusable workflow (one
triggered by `workflow_call`) declares no concurrency group. The workflow that
calls it does. shirabe's reusable workflows are consumed by other repositories
at `@main`, so a group declared inside one would take effect there on merge.
No file with a `workflow_call` trigger has a pull-request trigger today, so R9
and R11 never apply to the same file, and no file may gain both.

**R12. Required checks keep reporting.** shirabe's `pr-body / pr-body` and
`check-skill-requires` and koto's `validate` report a final result on the head
commit of every pull request, under those exact names, from a workflow with no
path filter. That holds after a new push and after a re-trigger on the same
head commit (a body edit, a draft-to-ready flip or a ready-to-draft flip): the
result of the newest run is the one the pull request shows.

**R13. koto's aggregator covers every job.** koto's `validate` job depends on
every other job in `validate.yml` and fails when any of them fails. A suite
that today must succeed outright for `validate` to pass (`tests`, the
stability tests and the session-list checks) keeps that rule in the job that
absorbs it. The exported-function reproduction check, which today is outside
the aggregator, comes under it.

**R14. Reusable workflow contracts are unchanged.** The job identifiers and
inputs of shirabe's `lifecycle.yml`, `pr-body.yml` and `validate-docs.yml` do
not change, so the check names other repositories see (`lifecycle /
lifecycle`, `lifecycle / setup-script-copy`, `pr-body / pr-body`) stay as they
are.

**R15. The verification map stays true.** Every workflow and job that
shirabe's hosted-verification map names exists under that name after the
change, or the map is updated in the same change and a pull request opened
before the change can still be verified.

**R16. The workflow guards keep their properties.** shirabe's checks over its
own workflow files are updated to the new layout in the same change and still
enforce what they enforce today: a macOS job runs its suites only through the
bash-floor runner; every suite a Linux job runs for a floor list is in that
list; every suite in a sliced list runs in exactly one slice; every workflow
with a macOS leg cancels superseded pull-request runs; every `tsuku install`
step has a token in scope; and the scheduled macOS run sets up each suite the
way the pull-request job does.

**R17. niwa and bunki change only in concurrency.** No job in niwa or bunki is
merged, split, renamed or removed.

**R18. Evidence in the implementing pull request.** Each pull request that
regroups jobs carries a table with one row per former job: the job that now
runs it, and the command or commands it ran. It also states the started-job
count per push before the change (the measured medians: 69 for shirabe, 33
for koto) and the count for each of its own pull-request runs.

### Non-functional

**R19. No job becomes the new bottleneck.** For each job, take the median
execution time (start to completion, queue time excluded) over at least three
completed runs of that job on the implementing pull request. In shirabe that
median is at most 25 minutes for a Linux job and at most 40 for a macOS job.
The macOS limit is looser because shirabe's pull requests don't wait on their
macOS legs to merge, so a macOS job's length costs a slot but not a verdict.
In koto it is at most 15 minutes for every job other than `tests`, which is
unchanged and runs 17 to 20 minutes today.

**R20. Runner time doesn't grow.** The runner-minutes one push consumes (the
sum of execution time over its started jobs) are at most the before figure.
For koto the before figure is 74 runner-minutes. For shirabe it is the sum
for the most recent earlier pull-request run whose started jobs cover the
same former workflows, and the implementing pull request names that run. A
run is cold, and excluded on both sides, when a dependency-cache restore step
in any of its jobs logs no cache hit.

**R21. In-job concurrency doesn't change results.** A job may run independent
suites at the same time. A suite whose result depends on running alone (a
wall-clock bound, a fixed port, a shared directory) runs alone, and the
implementing pull request names each such suite.

**R22. Free hosted runners and built-in mechanisms only.** The work uses
GitHub-hosted runners on the free plan, workflow syntax, and scripts in the
repositories. It adds no self-hosted runner, no paid capacity and no new
third-party action.

**R23. No settings change.** The work changes no branch protection rule and
no ruleset. If any requirement cannot be met without one, the pull request
says which setting and why, for the repository admin to decide, and makes no
such change.

**R24. Earlier limits are superseded.** This PRD replaces four requirements of
`docs/prds/PRD-shirabe-ci-suite-split.md`: separate parallel floor jobs per
skill (its R1), at least two slices per coordinate list (R2), a job name per
list and slice (R7), and the 15-minute and 25-minute per-job limits (R8). Its
other requirements stand, except that its ban on editing the workflow guards'
rule code (R14) gives way to R16 here.

## Acceptance Criteria

Job inventory and preservation (R3, R4, R5, R18):

- [ ] The implementing pull request in shirabe and the one in koto each carry
      a table with one row per former pull-request job: the job that absorbs
      it, its commands, and for each command a step name or log line from a
      real run of the new job showing it executed.
- [ ] No command present in a pull-request job before the change is absent
      from every job after it, except duplicates the pull request names under
      R5 with both former job names, the runner image and the tool versions
      of each.
- [ ] For each workflow that also ran on a push to the default branch, a
      schedule or a dispatch, the table marks which commands ran on that
      event, and the new workflow's triggers still include that event for
      those commands.
- [ ] On a draft pull request, every check that skipped drafts before is
      absent from the started jobs or reported `skipped`; after the pull
      request is marked ready, each of them appears in a started job's log.
- [ ] On the ready shirabe pull request, every macOS floor suite that ran on
      macOS before appears in the log of a macOS job, and the macOS smoke job
      appears as one further started job. On a push to the default branch,
      every macOS leg that ran on that event before still runs.
- [ ] For each koto release a job pinned before (in shirabe the floor release
      and the contract releases; in koto v0.12.2, v0.14.1, v0.23.0 and
      v0.38.0), a log line in the absorbing job prints that exact version
      before the suites that use it.
- [ ] On a shirabe pull request that touches a single skill's scripts, every
      suite that the former workflows would have run for that change appears
      in a started job's log.

Job budgets (R1, R2, R19, R20):

- [ ] On a draft pull request in shirabe that touches at least one path in
      every former workflow's filter, the Actions API reports at most 16
      started jobs for one `synchronize` event on one head commit, all on
      Linux.
- [ ] On the same pull request marked ready, the API reports at most 16
      started Linux jobs for one event, and no more started macOS jobs than
      the earlier ready pull-request run the pull request names for
      comparison, plus one. (First stage. The second stage's figure is at
      most 4 started macOS jobs, and is not tested until that stage is
      built.)
- [ ] On a pull request in koto that touches only `src/`, the API reports at
      most 10 started jobs for one `synchronize` event; on one that also
      matches every path filter R2 lists, at most 15. Both hold with the pull
      request ready.
- [ ] Each implementing pull request states the started-job count per push
      before the change (69 for shirabe, 33 for koto) and the count for each
      of its own runs.
- [ ] Each implementing pull request lists, per job, the execution times of
      at least three completed runs and their median. No median exceeds 25
      minutes for a shirabe Linux job, 40 for a shirabe macOS job, or 15 for
      a koto job other than `tests`.
- [ ] Each implementing pull request states the before figure R20 defines and
      the runner-minutes of every one of its own runs that is not cold by
      R20's definition, and none of them is higher. koto's `tests` job runs
      the same commands as before.

Failure reporting (R6, R7, R8, R21):

- [ ] A scratch commit that makes two suites fail in one job running several
      produces: a failed job; one error annotation per failed suite, naming
      it; a step summary listing both as `failed` and every other suite of
      the job as `passed` or `skipped`; and log output from suites that come
      after the first failure.
- [ ] A scratch commit that breaks the shared build of such a job produces a
      failed job whose summary reports a setup failure, lists every suite as
      `not run`, and whose log shows no suite started.
- [ ] On a passing run, each job that runs several suites ends green and its
      step summary lists every suite it is responsible for as `passed` or
      `skipped`, with none missing.
- [ ] On a pull request that touches the paths of only some of a job's
      suites, the summary lists the untouched suites as `skipped` and the
      touched ones as `passed`.
- [ ] Each implementing pull request lists the suites that run alone under
      R21 and the reason for each. koto's release-mode cost tests, which
      assert wall-clock bounds, are on koto's list.
- [ ] For each job that runs suites at the same time, three completed runs on
      one head commit report the same result for every suite.

Concurrency (R9, R10, R11, R17):

- [ ] Each of the four pull requests includes the output of a command that
      lists every workflow file whose triggers include `pull_request` or
      `pull_request_target` and whether it has a workflow-level `concurrency`
      block. No file lacks one. In shirabe a check in the repository enforces
      this on every pull request.
- [ ] In each of the four repositories, a second commit is pushed to a pull
      request while at least one of the first commit's workflow runs is
      queued or in progress. Every first-commit workflow run that had not
      completed at that moment ends with run conclusion `cancelled`, and the
      second commit's runs reach a conclusion other than `cancelled`. A job
      with an `always()` condition inside a cancelled run, such as koto's
      `validate`, may report its own result.
- [ ] While that happens, a run in progress for a different pull request in
      the same repository is not cancelled.
- [ ] No file whose triggers include `workflow_call` contains a `concurrency`
      block.
- [ ] In every workflow that also runs on a push to the default branch, a
      schedule or a dispatch, the group expression's value for those events
      contains `github.sha` or `github.run_id`, and the `cancel-in-progress`
      expression is false for them. The non-pull-request group of
      `macos-floor-watchdog.yml` is byte-identical before and after.
- [ ] After each merge, two pushes to the default branch less than one minute
      apart both run to a conclusion other than `cancelled`.
- [ ] The diff in niwa and in bunki touches only `concurrency` blocks in
      workflow files.

Required checks and contracts (R12, R13, R14, R15, R16, R22, R23, R24):

- [ ] `pr-body / pr-body` and `check-skill-requires` report on the head commit
      of the shirabe pull request, and `validate` on the koto one. The
      workflows that produce them have no `paths` or `paths-ignore` filter.
- [ ] After a draft-to-ready flip, and after a ready-to-draft flip, with no
      new commit, each of the three required checks shows the newest run's
      result on the head commit of its pull request once that run completes.
- [ ] After two body edits less than ten seconds apart on the shirabe pull
      request, `pr-body / pr-body` and `check-skill-requires` both end green
      on the head commit.
- [ ] koto's `validate` job lists every other job of `validate.yml` in its
      dependencies. Its result check requires `success` from the jobs that
      absorb `tests`, the stability tests and the session-list checks, and
      fails on `failure` from any job.
- [ ] A scratch commit that makes the exported-function reproduction check
      fail turns `validate` red.
- [ ] The job identifiers and inputs in `lifecycle.yml`, `pr-body.yml` and
      `validate-docs.yml` are byte-identical before and after.
- [ ] The test that checks `.claude/shirabe-extensions/verification-map.json`
      against the workflow files passes, and every workflow and job the map
      names exists.
- [ ] shirabe's workflow guard checks pass on the new layout, and for each
      property R16 lists, a fixture that breaks it makes the matching check
      fail.
- [ ] No workflow file gains a `uses:` reference to an action the repository
      didn't already use, and no `runs-on` value names a self-hosted or
      larger runner.
- [ ] The branch protection and ruleset settings of the four repositories,
      read from the settings API before and after, are identical. Each
      implementing pull request has a section naming any settings change it
      asks the admin to consider, or saying there is none.
- [ ] `docs/prds/PRD-shirabe-ci-suite-split.md` carries a note under its
      Status heading naming the requirements this PRD supersedes.

## Out of Scope

- Removing, weakening or making optional any check. The quality bar stays
  where it is; only grouping and scheduling change.
- Any author-conditional CI: skipping suites based on who pushed, or on a
  proof of a passing run produced elsewhere. That is a separate concern.
- Self-hosted runners and paid runner capacity.
- Changes to branch protection or rulesets, including enabling a merge queue.
- Regrouping jobs in niwa and bunki. niwa starts 4 jobs on a typical push (up
  to 7 when every path filter matches) and bunki one six-second job.
- tsuku's CI, which has a different structure.
- Moving any suite to run less often: only on ready pull requests where it
  runs on drafts today, only in a merge queue, or only after merge. See
  Decisions and Trade-offs.
- Changing what any check asserts, including koto's distributed-install step,
  whose pull-request form validates nothing today.
- Regrouping the jobs inside shirabe's reusable workflows, which other
  repositories consume.
- koto's `benches.yml`, which runs on push and schedule only.

## Known Limitations

- The job budgets in R1 depend on suites running concurrently inside a job.
  shirabe's skill gate already runs four suites at once; the coordinate,
  rule-registry and work-on runners run theirs one at a time today. If too
  many suites turn out to need exclusive use of the runner, a group has to
  split, and R1's ceilings leave room for only a few such splits.
- A ready pull request can start 16 Linux jobs, and in the first stage as
  many macOS jobs as it starts today plus one, against the 5
  concurrent macOS slots of the time. The macOS queue this PRD set out to
  shorten is therefore not shortened in the first stage; it gets one job longer. The design plans for
  14 Linux jobs now, and for 4 macOS jobs only in the held second stage, at
  which point 16 and 4 would be the whole cap and a second push anywhere in
  the organization would wait for the first jobs to finish.
- The budgets bound one push. A shirabe push and a koto push at the same
  moment can together start up to 26 Linux jobs, six over the cap, and
  several pull requests active at once will still queue. What changes is the
  size of the queue: about a fifth of today's jobs per push. No requirement
  here promises a queue time, because that depends on load a pull request
  can't control.
- A consolidated workflow triggers on the union of its members' path filters,
  so some suites run on pull requests where they didn't before. That is more
  checking for more runner time, bounded by R20 for comparable changes.
- A superseded run's required check can show red or cancelled until the newer
  run reports. On a new push that mark is on an old commit. On a same-commit
  re-trigger it is on the head commit for the length of the newer run.
- GitHub's documentation doesn't state that the newest check run of a given
  name wins on a commit. The behaviour is observed, and two acceptance
  criteria test it directly.
- Marking a pull request ready starts a new run of every job, as it does
  today, because the macOS legs join at that point. The Linux jobs repeat on
  the same commit.
- Job renames in koto change its dependency-cache keys, so the implementing
  pull request and pull requests opened before the first default-branch run
  after merge start with cold caches.
- The 20-job limit and the 5-macOS limit of the time are listed by plan in
  GitHub's documentation.
  That they are shared across the organization's repositories is inferred
  from the measurements, not quoted.

## Decisions and Trade-offs

**A job-count ceiling paired with a duration ceiling.** A count alone can be
met by one two-hour job, which holds a slot longer than the queue it removed.
A duration limit alone is what the earlier suite split optimized, and it
produced the job count measured here. R1, R2 and R19 bind both. Alternatives
considered: a runner-minute budget only (doesn't bound concurrency), or a
push-to-done target (depends on other repositories' load, so a pull request
can't prove it).

**16 Linux jobs for shirabe, not fewer.** Five jobs are fixed by contracts
this work must not change: two required checks, two jobs of the lifecycle
reusable workflow, and the documentation validator. The rest is bounded by
arithmetic. A push that touches every path carries about 290 serial
runner-minutes of suites once the suites that run twice under identical
conditions run once. On one sampled commit, shirabe's skill gate ran the
coordinate suites four at a time in about 50 job-minutes where the serial
jobs took 106, so in-job concurrency buys roughly a factor of two. Half of
290 minutes in jobs of at most 25 minutes needs nine jobs with allowance for
imbalance, which with the fixed five is 14. The ceiling of 16 leaves two
spare for a suite that has to run alone or a group that has to split. A
20-minute limit would need more jobs than that.

**macOS legs stay on ready pull requests; fewer jobs is a second stage.**
None of 51 sampled macOS jobs failed in shirabe, and 27 macOS legs against a
cap of 5 was the tightest queue in the system. Moving them to push-to-main
plus the existing daily floor run would remove that queue, at the cost of
seeing a BSD-userland or bash 3.2 regression after merge instead of before.
One shirabe workflow already works that way. This PRD does not adopt it: R4
keeps every macOS suite on ready pull requests. Because merges don't wait on
them, R19 lets a macOS job run up to 40 minutes.

How many jobs those legs run in is decided in two stages, by the repository's
owner. The first stage, which is what this work delivers, keeps today's
macOS legs on pull requests and on pushes exactly as they are, adds one
short macOS smoke job on ready pull requests, and leaves the repair of the
scheduled macOS floor to separate work on the scheduled floor. The second
stage decides whether the legs are regrouped into 4 jobs, as R1 first
required, or into a smaller macOS-only subset; that decision waits for a
week of data from the repaired scheduled floor. It was staged because the
sizing behind 4 jobs rested on one sampled pull request and an unmeasured
gain from running suites at once on a macOS runner, and a later measurement
of the macOS legs came out well above the sample. The cost of the first
stage is that the macOS queue is not shortened yet.

**No merge queue.** GitHub's documentation says merge queues are available in
any public repository owned by an organization, which covers these
repositories on the free plan. Using one requires a ruleset change and a
`merge_group` trigger on every required workflow, and it moves failures from
the pull request to the queue. Both are outside this work.

**No suite moves to a later stage, with one exception on macOS.** Running a
suite only on ready pull requests, only in a queue or only after merge would
cut jobs further. Each changes when a failure is seen. None is adopted on
Linux.

**Five suite lists leave macOS on pull requests and pushes.** The macOS legs
exist to catch what only macOS shows: bash 3.2 and a BSD userland. Five
lists lose those legs on pull requests and on pushes to the default branch:
rule-registry, plan, deliver, offload-baseline and jev-withhold. Their macOS
legs come to eight jobs counting slices, and rule-registry alone takes about
44 macOS minutes. The same suites keep running on Linux on every pull request
and push, and on macOS in the scheduled floor run and in the floor run a
release must pass. A macOS regression in them would now be seen there, or in
daily use on a Mac, up to a day after merge instead of before it. This amends
R3 and R4 for those five lists only.

Reading the five lists' suites found code that does behave differently on
macOS, and the legs are removed anyway. In rule-registry, deliver and
jev-withhold the suites and the scripts they run resolve scratch directories
and the work tree's top with `cd -P` and `pwd -P`. On macOS, `/tmp` and
`TMPDIR` are behind a symlink, so those paths differ from Linux. The plan
suites reach the same resolution only through the shared koto test guard they
source. offload-baseline's suite falls back from `sha256sum` to `shasum -a 256`,
and only macOS takes that branch. The repository's owner accepted catching a
break in these places on the scheduled and release floors rather than before
merge, to shorten the macOS queue now: 27 legs against the 5 macOS slots of
the time was the tightest queue in the system.

**Run every suite, fail at the end.** Separate jobs don't stop each other
today, so one push shows every failing suite. Stopping a merged job at its
first failure would free the slot sooner but could take several pushes to
surface every failure, each a full run against the shared cap. Setup and
build failures are the exception, since every suite after them would fail for
the same reason.

**Identical duplicates may collapse; nothing else may.** shirabe runs some
suites twice on one commit under the same conditions, for example the
coordinate suites in both their own workflow and the skill gate on the same
koto release. Running them once loses no assertion. R5 allows it only where
the pull request shows the conditions are identical, and the default is to
keep both.

**The exported-function check joins koto's aggregator.** It runs today but its
failure doesn't fail `validate`. Folding it into a job the aggregator depends
on makes a failure block a merge. That raises the bar slightly and is stated
here so it isn't a surprise.

**koto's aggregator keeps running on cancelled runs.** Its `always()`
condition makes it report failure for a run cancelled mid-flight. The
alternative, letting it be skipped, would report success, because a skipped
required check counts as passing. A transient red on a superseded run is the
safer of the two.

**One concurrency convention.** Twenty shirabe workflows already use a group
keyed on the workflow and the pull-request number, falling back to a
per-commit value, with cancellation enabled only for pull-request events, and
a guard check enforces that text. A group keyed on the branch ref would let a
third push to main displace a pending second one; a group keyed on the branch
name collides across forks. The design picks the exact expression; R9 and R10
state the properties it must have.

**niwa's count.** niwa starts 4 jobs on a typical push and up to 7 when every
path filter matches. Either figure is far under the cap, so niwa gets
cancellation only.
