---
schema: brief/v1
status: Draft
problem: |
  A test run on a contributor's own machine can't predict what hosted CI will
  say about a pushed commit in koto or shirabe, so deterministic failures are
  found on hosted runners, behind a queue, and no local result is good enough
  to let the maintainer's own pull request skip a hosted job.
outcome: |
  A contributor runs one command and learns what hosted CI would say about the
  pushed commit. In koto, the maintainer's own pull request that passed that run
  skips the hosted jobs the run stands in for, and every other pull request gets
  the full hosted run it gets today.
motivating_context: |
  Hosted CI queues form when several pushes arrive close together, and most
  pushes in both repositories come from one maintainer working through coding
  agents. A local run that could be trusted would take the repeat failures out
  of that queue, and the `signoff` commit-status convention offers a way to let
  such a run stand in for hosted jobs.
---

# BRIEF: Local signoff

## Status

Draft

## Problem Statement

One maintainer authors nearly every pull request in koto and shirabe, mostly
through coding agents, and each push waits on hosted CI. A full shirabe push
takes 39 to 46 minutes at the median although its longest job takes 20; koto
takes 21 minutes on a quiet day and 40 to 46 on a day shirabe is busy. The
queue forms in bursts, when several pushes land close together.

Much of what waits in that queue didn't need a hosted runner to be found. In a
sample of 31 shirabe pushes, 17 had a failed job, and 13 of those came from one
branch repeating the same deterministic failures. A run on the contributor's
machine would have caught them, if such a run could be trusted to say what
hosted CI will say. Today it can't, for four reasons:

- **It runs a small part of what hosted CI runs.** Each repository keeps a list
  of local check commands. koto's reaches about 5 of the 21 hosted Linux checks
  that need no secret. shirabe's holds 4 commands against about 80 hosted job
  definitions, and several hosted jobs keep their logic inline in workflow
  files, where no local command can call it.
- **It builds with a different compiler.** koto's hosted jobs use whatever the
  current stable Rust is, and a workstation has whatever it last installed.
  Formatting and lint results depend on the version, so there is no fixed
  result for a local run to match.
- **It tests a different tree.** Hosted CI tests the pushed commit merged with
  the default branch, from a clean checkout. A local run tests the working
  directory, with its uncommitted files and without the merge.
- **It runs in a different environment.** koto's default branch, green on
  hosted CI, gave 37 test failures when run from a fresh clone with a scrubbed
  environment and the plain test runner. The causes were ordinary workstation
  facts: file-permission defaults and a missing test runner that hosted CI
  installs. Tests in both repositories also branch on whether they think they
  are in CI.

Because the local result can't be trusted, it also can't stand in for anything.
Other projects let a maintainer post a `signoff` commit status after a local run
and skip hosted suites for that commit. Doing so here today would lower the bar:
the status would vouch for a run that doesn't equal the one it replaces.

## User Outcome

A contributor, whether the maintainer, a coding agent or an outside
contributor with a clone, runs one command before or after pushing and learns
what hosted CI would say about that commit. A deterministic failure is fixed on
the workstation and never reaches the hosted queue. The command is useful by
itself: nothing has to be posted anywhere, and no repository setting has to
change, for it to pay off.

A maintainer of either repository can tell when the local run and the hosted
run have drifted apart, because a hosted check fails when a hosted job runs
something the local run doesn't reach, or the other way round. The equality is
kept, not assumed.

In koto, the maintainer whose pull request passed the local run on a given
platform records that with a signoff for that platform, and the hosted jobs the
run stands in for are skipped for that commit. The maintainer merges without
waiting for them. Everyone else sees no change: a pull request from a fork, and
any pull request without a valid signoff, gets every hosted job it gets today,
and nothing changes for anyone until the maintainer chooses to change koto's
branch protection.

## User Journeys

<Phase 3 will name the concrete journeys that exercise the feature.>

## Scope Boundary

<Phase 3 will record what this feature holds in and pushes out.>
