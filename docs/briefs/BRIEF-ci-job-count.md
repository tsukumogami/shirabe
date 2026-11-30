---
schema: brief/v1
status: Accepted
problem: |
  One push to shirabe or koto creates more CI jobs than the organization's 20
  concurrent hosted-runner slots can start, and superseded runs keep their slots.
  Contributors wait many times longer for a verdict than the checks take to run,
  and a busy day in one repository stalls the other.
outcome: |
  A contributor who pushes to a pull request gets the same checks back in about
  the time the checks take to run. A newer push replaces the older run, and one
  repository's activity no longer decides how long the other one waits.
motivating_context: |
  Actions API measurements taken on 2026-11-30 show CI wall-clock time in shirabe
  and koto is dominated by queueing against the account-wide concurrency cap, not
  by how fast any job runs.
---

# BRIEF: CI job count

## Status

Accepted

## Problem Statement

A contributor who pushes to a pull request in shirabe or koto waits far longer
for CI than the checks take to run. The time goes to queueing. The
organization's repositories run on GitHub-hosted runners under the free plan,
which caps the whole account at 20 concurrent jobs (5 of them macOS), and a
single push creates more jobs than that cap can start at once.

Measurements from the Actions API on 2026-11-30 make the shape plain. Over a
3.8-day sample koto's jobs spent 938.7 hours queued against 80.1 hours
executing. The median job ran for 55 seconds after waiting 975 seconds for a
runner. The median push took 47.9 minutes to finish for 74 runner-minutes of
work whose longest single job is 18 minutes. Over a 21-hour sample shirabe
spent 109.9 hours queued against 74.2 executing, with a median push-to-done of
31 minutes. One shirabe push creates a median of 69 jobs (84 at most) across 32
workflows, and one koto push creates 33.

Two things make it worse. First, a run that a newer push has already
superseded keeps running and keeps its slots: only 21 of shirabe's 59
pull-request workflows cancel superseded runs, and none in koto, niwa or bunki
do. Second, the cap is shared, so the repositories are coupled. koto's median
queue was 15 seconds on a quiet shirabe day and over 20 minutes on busy ones,
with nothing about koto having changed.

The cost lands on everyone who waits for a verdict: a person iterating on a
review comment, and an agent session that holds a pull request open until its
checks finish. Each job is small, so the jobs themselves aren't the slow part.
The slow part is that there are too many of them for the slots available, and
that most of them pay toolchain setup and a cache restore before running a
short script.

## User Outcome

A contributor who pushes to a pull request in shirabe or koto gets a verdict in
roughly the time the checks take to run, because one push fits inside the
slots the account has. The verdict covers exactly the checks it covers today:
nothing is dropped, weakened or made optional to get there.

A contributor who pushes a fix while an earlier run is still going sees the
earlier run stop and the new one start, in all four repositories, instead of
the new run waiting behind work nobody will read.

A contributor in one repository stops paying for activity in another. A busy
afternoon in shirabe no longer turns a one-minute koto job into a twenty-minute
wait.

When a check fails, the contributor can still tell which suite failed without
reading a whole log, even though several suites now share a job. A maintainer
reviewing the change can see that every suite that ran before still runs.

## User Journeys

### A contributor pushes a commit and waits for the verdict

A contributor opens or updates a pull request in shirabe or koto. Today the
push fans out into dozens of jobs that take turns on the available runners,
and the verdict arrives long after the last check could have finished. After
this feature the push creates a small enough set of jobs to start together,
and the verdict arrives when the longest job ends.

### A contributor pushes a fix on top of a run in flight

A contributor notices a mistake and pushes again a minute later, in any of
shirabe, koto, niwa or bunki. Today the first run carries on to the end and
the second waits behind it. After this feature the first run on that pull
request is cancelled as soon as the second starts, and runs on the default
branch are never cancelled this way.

### A koto contributor pushes while shirabe is busy

A contributor working only in koto pushes during a stretch of heavy shirabe
activity. Today koto's short jobs sit in the shared queue behind shirabe's.
After this feature both repositories ask for few enough slots that one
repository's push leaves room for the other's.

### A contributor reads a failing check

A check fails on a pull request. Today each suite is its own job, so the job
name is the answer to "what failed". After this feature a job may run several
suites, and the contributor finds the failing suite named in the job's log and
in its step summary without scanning unrelated output.

### A maintainer confirms nothing was lost

A maintainer reviews a pull request that regroups jobs, and a repository admin
checks that the branch's required checks still report. The maintainer reads
which former jobs each new job absorbed and sees each suite's command still
runs. The admin sees `pr-body / pr-body` and `check-skill-requires` in shirabe
and `validate` in koto resolve on the pull request as before.

## Scope Boundary

### In scope

- How CI jobs are grouped in shirabe and koto, so that one push creates far
  fewer jobs than the account-wide concurrency cap.
- Cancellation of superseded pull-request runs in every pull-request-triggered
  workflow in shirabe, koto, niwa and bunki.
- How a consolidated job reports which of its suites failed.
- The evidence a regrouping pull request carries that no check or assertion
  was lost.
- Whether macOS legs can run in fewer jobs without losing platform signal.
- Continued reporting of the checks branch protection requires today.

### Out of scope

- Removing, weakening or making optional any check. The point is to keep the
  quality bar and change only grouping and scheduling.
- Any form of author-conditional CI, such as skipping suites based on who
  pushed or on a locally produced proof of a passing run. That is a separate
  concern with its own trust questions.
- Self-hosted runners and paid runner capacity. The work stays on free hosted
  runners with conventional mechanisms.
- Changes to branch protection or rulesets. If a required check has to be
  renamed, that is called out for the repository admin and not done here.
- Regrouping jobs in niwa and bunki. niwa creates 4 jobs per push and bunki
  one; they only need cancellation of superseded runs.
- tsuku's CI, which has a different structure and isn't the source of the
  queueing measured here.
- Moving a suite to run less often (only on ready pull requests, in a merge
  queue, or after merge). That changes when a failure is seen, so it isn't
  part of this feature unless a downstream document records it as an explicit
  decision with its cost.
