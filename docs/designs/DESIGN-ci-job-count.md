---
schema: design/v1
status: Draft
problem: |
  shirabe's 59 pull-request workflows start a median of 69 jobs per push and
  koto's start 33, against an account-wide limit of 20 concurrent hosted jobs.
  Most jobs run one short script after their own setup, the heavy suites are
  sharded into parallel slices, and most workflows never cancel a superseded
  run. The workflows have to be regrouped into few jobs that each run many
  suites, without losing a check, a required check name, or the failing suite's
  name.
upstream: docs/prds/PRD-ci-job-count.md
---

# DESIGN: CI job count

## Status

Draft

## Context and Problem Statement

CI in shirabe and koto spends most of its wall-clock time queued. The account
allows 20 concurrent GitHub-hosted jobs, 5 of them macOS, across every
repository in the organization. Measured from the Actions API on 2026-11-30,
one shirabe push starts a median of 69 jobs (84 at most) and one koto push
33; koto's jobs spent 938.7 hours queued against 80.1 executing over 3.8
days, and shirabe's 109.9 against 74.2 over 21 hours.

The technical causes are three.

**One job per script.** shirabe has 59 pull-request workflows holding about
114 Linux jobs and 27 macOS legs. About 50 of the Linux jobs check out the
repository and run one script that takes 5 to 25 seconds. koto's
`validate.yml` has 28 check jobs. Twelve of them (seven compatibility checks
against old koto releases, the session-list checks and four release-mode cost
tests) each spend about three minutes compiling koto in release mode to run a
script or test that takes seconds: about 2,740 runner-seconds of jobs for
about 270 seconds of checking.

**Slices instead of cores.** shirabe's heaviest suites were split into
parallel matrix slices to cut wall-clock time: four for the coordinate
suites on the newest koto (twice, engine and offline), four for the same
engine suites on the floor koto release, four for the rule registry, four for
the skill gate and two for the work-on suites, each doubled on macOS. The
runners inside those jobs (`scripts/run-suites.sh` and
`skills/coordinate/scripts/run-tests.sh`) run suites one at a time on a
four-vCPU machine. Only `scripts/check-skill.sh` runs four at once.

**No cancellation.** Twenty of shirabe's 59 pull-request workflows cancel a
superseded run. The other 39, and every workflow in koto, niwa and bunki,
let it run to the end. The 9-job floor workflow, shirabe's largest consumer,
is among those that don't.

The requirements this design answers, stated here so the document stands
without its PRD:

- **Budgets (PRD R1, R2).** One pull-request event on one head commit starts
  at most 13 Linux jobs in shirabe when the change matches none of the path
  filters of `check-coordinate-scripts.yml`, at most 18 for any change, and
  at most 4 macOS jobs on a ready pull request. In koto it starts at most 10
  jobs when no path-filtered workflow matches and at most 15 for any change.
  A job counts when it starts on a runner.
- **Nothing lost (R3, R4, R5).** Every command a pull-request job runs today
  still runs on every pull request, and every other event, on which it runs
  today. Draft-only skips, macOS-on-ready legs and pinned koto releases are
  preserved. A command that runs twice on one commit under identical
  conditions may run once, if the pull request shows the conditions are
  identical.
- **Reporting (R6, R7, R8).** A job that runs several suites keeps running
  them after one fails, ends failed if any failed, names each failed suite in
  an error annotation, and writes a step summary listing every suite as
  `passed`, `failed`, `skipped` (its paths were not touched) or `not run`
  (setup failed first).
- **Cancellation (R9, R10, R11).** Every workflow with a pull-request trigger
  in the four repositories cancels the older run of the same workflow on the
  same pull request. Runs from a push to a default branch, a schedule or a
  dispatch are never cancelled or displaced; their group value includes the
  commit SHA or run ID. A reusable workflow declares no group; its caller
  does.
- **Contracts (R12 to R16).** shirabe's `pr-body / pr-body` and
  `check-skill-requires` and koto's `validate` keep reporting under those
  names from workflows with no path filter, including after a same-commit
  re-trigger. koto's `validate` depends on every job in its workflow. The job
  identifiers and inputs of shirabe's reusable `lifecycle.yml`, `pr-body.yml`
  and `validate-docs.yml` do not change. shirabe's hosted-verification map
  stays true, and the checks that guard shirabe's workflow files keep
  enforcing their properties on the new layout.
- **Limits (R17, R19 to R23).** niwa and bunki change only in concurrency. A
  shirabe Linux job's median execution time is at most 25 minutes and a
  macOS job's 30; a koto job's 15, except the unchanged `tests` job.
  Runner-minutes per push don't grow. Suites that need the runner to
  themselves run alone. No self-hosted or paid runner, no new third-party
  action, no branch-protection or ruleset change.

The system boundaries are the `.github/workflows/` directories of four
repositories, the suite runners and workflow guard scripts in shirabe, and
one small runner script in koto. No product code changes.

## Decision Drivers

- **Job count per push** is the quantity the cap acts on, and it has to come
  down by about a factor of five in shirabe and three in koto.
- **Job length is bounded too.** A job that holds a slot for an hour is worse
  for the queue than four that hold one for five minutes each. Merging has to
  come with using the runner's cores.
- **Measured concurrency gain is about 2x, not 4x.** On one commit the skill
  gate ran the coordinate suites four at a time in about 50 job-minutes where
  the serial slices took 106. Estimates in this design use a factor of two.
- **Every former command must be traceable** to the job that now runs it, by
  a reviewer reading one pull request.
- **Three check names are frozen** by settings this work can't touch, and
  three reusable workflows are consumed by other repositories at `@main`.
- **A dozen guard scripts and tests read shirabe's workflow files.** A layout
  that keeps the files they read is cheaper and safer than one that renames
  everything.
- **Path filters decide what runs today.** Merging two workflows unions their
  filters, which may only widen where a suite runs, never narrow it.
- **One PR per repository.** The repositories merge independently, so nothing
  in one may depend on an unmerged change in another.
- **The failing suite's name** was free when each suite was a job. It now has
  to be produced by the runner.
- **Local reproduction.** A contributor should be able to run what a job runs
  with one command.

## Considered Options

Not written yet: a later /design phase replaces this line.

## Decision Outcome

Not written yet: a later /design phase replaces this line.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
