---
schema: design/v1
status: Draft
problem: |
  A work-on change that verifies locally today runs its suites twice: once
  on the workstation through the verification map, and again on the pull
  request's hosted jobs, which start on every push whatever the local run
  found. Hosted capacity is not spare either: the organization currently has
  2 GitHub-hosted macOS runners, while one workstation carries at least twice
  that load. Nothing records a local pass in a form CI can trust, so neither
  side can stand down for the other, and the route rules that send a change
  local were written for a world where the hosted run always follows.
---

# DESIGN: A change's tests run once

## Status

Draft

## Context and Problem Statement

`/work-on` verifies a change in one of two places. `VERIFICATION=auto`, the
default since `DESIGN-lighter-work-on-runs.md` (Q5), asks
`skills/work-on/scripts/run-verification.sh --plan` where to go: hosted CI
when every command the change selects has a `hosted` twin in the merge-base's
verification map and no changed path is in the ci, security, template or
engine class (`PLAN_RISKY_CLASSES`) or under the top-level `scripts/`
(`PLAN_PLANNER_PREFIX`), and the local `verification` state otherwise. The
local state runs the map's commands on the workstation under koto's host
pool `suite`.

The two routes are not alternatives in practice. A local run is followed by
the pull request's hosted jobs, which start on every push and run the same
suites again. So a change that took the local route paid for its suites
twice, and the hosted half of that bill lands on the scarcest runners the
organization has.

The figures from one workstation's route records on 2026-12-01 show how
lopsided the split is. Of 48 route decisions, 2 resolved to hosted CI. 20
were forced local by the path rules, and only 3 of those had a hosted twin
for every selected command, so the rules were the binding cause in 3 cases
and missing twins in the rest. Hosted twins declared on the default
branches: koto 0 of 15 commands, niwa 0 of 12, tsuku 0 of 38, shirabe 1 of 4.
A six-day replay puts suite queueing at about 5.8 hours with one local suite
slot and about 0.3 hours with two. Durations cut both ways: niwa's suite
takes about 25 minutes locally and 12 hosted, while one shirabe workflow
change took about 7 minutes locally against 17 and then 29 minutes hosted.
An October overload on the same workstation (load 37 to 43) had mixed
causes, not two suites alone.

Hosted CI is not free capacity. The organization currently has 2
GitHub-hosted macOS runners shared by every repository, and the
workstation carries at least twice that load. Making hosted CI the build of
record everywhere would move the queue from the workstation to those two
runners, not remove it.

Three pieces of work in flight already build most of what a run-once rule
needs, and this design builds on them rather than beside them:

- A standalone local runner, `scripts/local-ci.sh` (pull request #2348),
  that tests a pushed commit on a throwaway clone merged with the default
  branch, under a stated environment, and runs the coverage units the
  verification map declares. It posts nothing yet. Its design, which also
  specifies a `signoff/<platform>` commit status the runner posts and a
  hosted gate that skips covered jobs on a valid signoff, is in the
  local-signoff coordination pull request (#2322).
- One suite-running library, `scripts/lib/suite-run.sh` (pull request #2349),
  sourced by shirabe's four suite runners, with list files that say which
  suites a change reaches, and a layout guard over the regrouped jobs.
- The CI regrouping those serve (pull request #2316, its PRD, design and
  plan), which folds shirabe's pull-request jobs into a few Linux jobs and
  one macOS workflow on ready pull requests.

One more fact shapes the host side. A GitHub Actions self-hosted runner is
registered to the organization on the same workstation that runs local
suites, with the labels `self-hosted`, `private`, `macOS` and `ARM64`, in a
runner group that public repositories cannot use. It takes no slot in koto's
`suite` pool, and neither does a suite someone starts by hand outside koto.
Read from the workflows of the five code repositories on 2026-12-01, no
public repository's job can land on it: every macOS job there names a
GitHub-hosted label (`macos-latest`, `macos-15`, `macos-15-intel`), and the
reusable workflows that accept a `runs-on` input (`lifecycle.yml`,
`validate-docs.yml`, `pr-body.yml` in this repository) are called with
Linux labels. The only job that reached it in the month before, 30 runs in
its diagnostic logs, is one advisory archive check of a private repository,
run weekly and on changes to its own paths. A "hosted" macOS job is
therefore GitHub-hosted for every public repository today, but nothing in
the tools keeps it that way, and a job that does land on the runner loads
the same host as the local suites while counting against no pool.

This design settles how a change's suites run exactly once: locally with a
signoff CI accepts where the workstation has room, hosted otherwise, and
never both. It says how a local pass is recorded so CI treats the commit as
verified and what stays hosted-only; how `/work-on`'s route chooses between
the two; what the existing path rules mean when local is the default rather
than the exception; how the local suite pool, the local runner's slots and
the self-hosted runner share one host; and how a reviewer, in a fresh
repository with the released tools, sees a change verified once.

## Decision Drivers

- **Run once.** For one head of one pull request, each check's suite runs in
  one place. A local pass that CI accepts means the hosted job it covers
  does not run; a hosted route means no local suite starts.
- **Hosted macOS is the scarce resource.** The organization currently has 2
  GitHub-hosted macOS runners. Any route that sends macOS work to them by
  default has to show it fits.
- **Fail toward running the check.** Any failure of the signoff path (no
  status, a late one, a read error, a fork, a change to the gate itself)
  leaves the hosted job running. A check is never silently skipped.
- **Build on what is in flight.** Use #2348's runner, its coverage units and
  its slots, #2322's signoff status and gate, and #2349's suite runner. Add
  no second signoff, local CI runner or suite runner; where this design
  needs more, it says so as a requirement on them or as a small addition of
  its own.
- **One host budget.** Every heavy job on the workstation counts against one
  limit: a koto verification suite, a local CI run, a self-hosted runner job
  and a suite started by hand.
- **Lands in the product.** Each rule ships as a skill, script, template,
  default or document every adopter receives, and its evidence holds in a
  freshly set-up repository with the released tools.
- **Safety rules mean something specific.** A rule that keeps a change off
  one route has to name the failure the other route would miss.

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
