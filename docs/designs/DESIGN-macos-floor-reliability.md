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

The design also has to fit three constraints from the CI job-count work that
shares these files: the layout guard `scripts/check-ci-layout.sh`, its rule
that no concurrency group displaces a scheduled or dispatched run, and its
design's line that new workflows don't use `workflow_run`.

## Decision Drivers

- A never-placed job must be recognisable from the job's API record alone,
  with no log parsing.
- One classifier, used by the retry, the report, the watchdog and the
  release check, so the four can't disagree about what a reading is.
- No stored state: every decision is derived from the run, its jobs and the
  open issues, so a step that dies can be run again.
- Free hosted runners, the job token only, and no secret added.
- The undocumented parts of GitHub's behaviour (whether a re-run attempt
  fires `workflow_run`, whether queue time counts toward a job timeout) must
  not be load-bearing.
- No edit to the floor's per-suite setup steps, their two guard scripts or
  the cancel-on-close workflow, and the smallest possible diff to
  `macos-floor.yml`, which the CI job-count work edits next.
- Scripts the release host runs must work under macOS's bash 3.2.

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
