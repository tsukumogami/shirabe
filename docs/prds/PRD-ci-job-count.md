---
schema: prd/v1
status: Draft
problem: |
  One push to shirabe or koto creates more CI jobs than the organization's 20
  concurrent hosted-runner slots (5 macOS) can start, and superseded runs keep
  their slots. Contributors wait many times longer for a verdict than the checks
  take to run, and activity in one repository stalls the other.
goals: |
  One pull-request push fits inside the account's slots: at most 14 Linux jobs in
  shirabe and 10 in koto for a typical push, with every existing check still
  running. A newer push cancels the run it supersedes in shirabe, koto, niwa and
  bunki, and a failing job that runs several suites names the suite that failed.
upstream: docs/briefs/BRIEF-ci-job-count.md
---

# PRD: CI job count

## Status

Draft

## Problem Statement

A contributor who pushes to a pull request in shirabe or koto waits far longer
for CI than the checks take to run. The time goes to queueing. The
organization's repositories run on GitHub-hosted runners under the free plan,
which allows 20 concurrent jobs across the account, 5 of them macOS. One push
creates more jobs than that.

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
most 14 jobs on Linux runners in shirabe, whatever paths the change touches. A
ready (non-draft) pull request may start at most 4 further jobs on macOS
runners. A job counts when it starts on a runner; a job skipped by a condition
does not.

**R2. koto job budget.** A pull-request event on one head commit starts at
most 10 jobs in koto when the change touches no plugin or documentation path,
and at most 15 for any change.

**R3. Every check still runs.** Every command that a pull-request job runs
today still runs after the change, on every pull request on which it runs
today. A command may run on more pull requests than it does today; it may not
run on fewer.

**R4. Conditions are preserved.** A check that today skips draft pull requests
still runs on every ready pull request. A check that today runs on macOS for
ready pull requests still runs on macOS for ready pull requests. A check that
runs against a specific koto release still runs against that release.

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
with one of three results, `passed`, `failed` or `skipped`. `skipped` is used
only for a suite whose paths the change did not touch.

**R8. The job result is the suites' result.** A job that runs several suites
fails if and only if at least one of its suites, or its setup, fails.

**R9. Superseded pull-request runs are cancelled.** Every workflow in shirabe,
koto, niwa and bunki that a pull-request event triggers declares a concurrency
group such that a new run for the same workflow and the same pull request
cancels an older run that is queued or in progress.

**R10. Runs on a default branch are never cancelled.** No concurrency group
added or changed by this work cancels or displaces a run triggered by a push
to a default branch, a schedule or a manual dispatch. Each such run is alone
in its group. One exception is carried over unchanged: shirabe's
`macos-floor-watchdog.yml` deliberately serializes its non-pull-request runs
in one group, where a newer pending run replaces an older pending one.

**R11. Concurrency is declared by the caller.** A reusable workflow (one
triggered by `workflow_call`) declares no concurrency group. The workflow that
calls it does. shirabe's reusable workflows are consumed by other repositories
at `@main`, so a group declared inside one would take effect there on merge.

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
runs it, and the command or commands it ran. It also carries the count of jobs
started for at least one real pull-request run before and after.

### Non-functional

**R19. No job becomes the new bottleneck.** The median execution time of a
Linux job in shirabe, measured over the runs on the implementing pull request,
is at most 20 minutes, and of a macOS job at most 30. In koto no job other
than `tests`, which is unchanged at 17 to 20 minutes, exceeds 15 minutes.

**R20. Runner time doesn't grow.** The runner-minutes one push consumes are no
higher after the change than before, for a change touching the same paths.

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

- [ ] The implementing pull request in shirabe and the one in koto each list
      every former pull-request job, the job that absorbs it and its commands,
      and for each command a log line from a real run showing it executed.
- [ ] No command present in a pull-request job before the change is absent
      from every job after it, except duplicates named under R5.
- [ ] On a draft pull request in shirabe that touches paths in every former
      workflow's filter, the Actions API reports at most 14 started jobs for
      one `synchronize` event on one head commit, all on Linux.
- [ ] On the same pull request marked ready, the API reports at most 4 started
      macOS jobs for one event, and every macOS floor suite that ran before
      appears in one of their logs.
- [ ] On a pull request in koto that touches only `src/`, the API reports at
      most 10 started jobs for one `synchronize` event; on one that also
      touches `plugins/` and `docs/`, at most 15.
- [ ] Each implementing pull request states the median started-job count per
      push for its repository before the change (69 for shirabe, 33 for koto)
      and the count observed on its own runs.
- [ ] In every workflow file in shirabe, koto, niwa and bunki with a
      `pull_request` trigger, a workflow-level `concurrency` block is present,
      and a script or a listed manual check confirms it for each file.
- [ ] Pushing two commits to one pull request in quick succession, in each of
      the four repositories, leaves the first commit's runs `cancelled` and
      the second commit's runs completed.
- [ ] No file with a `workflow_call` trigger and no other trigger contains a
      `concurrency` block.
- [ ] For every workflow that also runs on a push to the default branch, a
      schedule or a dispatch, the concurrency group expression evaluates to a
      value unique to that run or commit for those events, and
      `cancel-in-progress` evaluates to false for them. The one exception is
      `macos-floor-watchdog.yml`, whose non-pull-request group is unchanged.
- [ ] After merging, two pushes to a default branch within one minute both
      complete; neither run is cancelled.
- [ ] `pr-body / pr-body` and `check-skill-requires` report on the head commit
      of the shirabe pull request, and `validate` on the koto one, with the
      names unchanged in the repository's required-check settings.
- [ ] After a draft-to-ready flip on the koto pull request with no new commit,
      `validate` ends green on the head commit once the newest run completes.
- [ ] After two body edits in quick succession on the shirabe pull request,
      `pr-body / pr-body` ends green on the head commit.
- [ ] A commit pushed to a scratch pull request that makes one suite fail in a
      job running several suites produces: a failed job; an error annotation
      naming that suite; a step summary listing that suite as `failed` and the
      job's other suites as `passed` or `skipped`; and log output showing the
      suites after it ran.
- [ ] A commit that breaks the shared build of such a job produces a failed
      job whose summary reports a setup failure and lists no suite as
      `failed`.
- [ ] koto's `validate` job lists every other job of `validate.yml` in its
      dependencies, and a failing exported-function reproduction check on a
      scratch commit turns `validate` red.
- [ ] The job identifiers and inputs in `lifecycle.yml`, `pr-body.yml` and
      `validate-docs.yml` are byte-identical before and after.
- [ ] Every workflow and job named in shirabe's hosted-verification map
      resolves to an existing job after the change.
- [ ] shirabe's workflow guard checks pass on the new layout, and each one
      still fails on a fixture that breaks the property R16 lists for it.
- [ ] The diff in niwa and in bunki touches only `concurrency` blocks in
      workflow files.
- [ ] On the implementing pull requests, no Linux job in shirabe has a median
      execution time over 20 minutes, no macOS job over 30, and no koto job
      other than `tests` over 15.
- [ ] Runner-minutes summed over the jobs of one push are no higher than the
      before figure stated in the pull request for a comparable push.
- [ ] No workflow file gains a `uses:` reference to an action that the
      repository didn't already use, and no `runs-on` value names a
      self-hosted or larger runner.
- [ ] No branch protection rule or ruleset differs before and after, as read
      from the repository settings API.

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
  split, and R1's ceiling of 14 leaves room for only a few such splits.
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
- The 20-job and 5-macOS limits are listed by plan in GitHub's documentation.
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

**14 Linux jobs for shirabe, not fewer.** Five jobs are fixed by contracts
this work must not change: two required checks, two jobs of the lifecycle
reusable workflow, and the documentation validator. The coordinate suites are
about 106 serial runner-minutes on the newest koto and 76 on the floor
release, which don't fit one job each under R19 even four at a time. A lower
ceiling would force a job past 20 minutes.

**macOS legs stay on ready pull requests, in fewer jobs.** None of 51 sampled
macOS jobs failed in shirabe, and 27 macOS legs against a cap of 5 is the
tightest queue in the system. Moving them to push-to-main plus the existing
daily floor run would remove that queue, at the cost of seeing a BSD-userland
or bash 3.2 regression after merge instead of before. One shirabe workflow
already works that way. This PRD does not adopt it: R4 keeps every macOS
suite on ready pull requests, and R1 caps them at 4 jobs.

**No merge queue.** GitHub's documentation says merge queues are available in
any public repository owned by an organization, which covers these
repositories on the free plan. Using one requires a ruleset change and a
`merge_group` trigger on every required workflow, and it moves failures from
the pull request to the queue. Both are outside this work.

**No suite moves to a later stage.** Running a suite only on ready pull
requests, only in a queue or only after merge would cut jobs further. Each
changes when a failure is seen. None is adopted.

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
