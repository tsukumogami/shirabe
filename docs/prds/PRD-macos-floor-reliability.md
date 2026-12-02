---
schema: prd/v1
status: In Progress
problem: |
  Pull requests merge without waiting on macOS, so the macOS floor run is
  what catches a macOS break on main and before a release. It reports a job
  that never got a runner as a break, counts a run in which most suites
  never ran as a verdict, has no job timeout, and the run on the release
  commit is prose that nothing enforces.
goals: |
  A floor run is a verdict only when every suite ran. A suite that never got
  a runner is retried once and never reported as a failure, the report fires
  only for a suite that really failed, and a release can't be cut past a
  failed suite, or past an incomplete run unless a person accepts it.
absorbed:
  - docs/briefs/BRIEF-macos-floor-reliability.md
---

# PRD: macos-floor-reliability

## Status

In Progress

Absorbed [BRIEF-macos-floor-reliability](docs/briefs/BRIEF-macos-floor-reliability.md); carried in Absorbed Brief.

## Absorbed Brief

The maintainer chose a staged approach to macOS CI on 2026-12-01. Its first
stage keeps today's macOS legs and leans on the floor run and the
release-commit run to catch a macOS break, so a floor report has to be
believable before the later stages are decided on a week of floor data.
Today it isn't: a red report has never meant a platform break, a run that
skipped most suites reads as current, and the release-commit run depends on
the releaser having read a paragraph.

The outcome is small: a red report means a suite failed, a day of lost
runners produces no report of a break, and a release can't be cut from a
commit with a failed suite, or from an unread one unless a person accepts
that. The suite list, the per-suite setup steps, the schedule, the
concurrency groups and the macOS legs on pull requests stay as they are.

## Problem Statement

The macOS floor is one workflow that runs every macOS suite against main
once a day, and against the commit a release is cut from when the releaser
dispatches it. Measured over the 90 days to 2026-12-01:

| Fault | Measurement |
|-------|-------------|
| F1 | Of the last 24 scheduled runs, 9 were red only because some jobs never got a runner and 0 were red for a failing suite. The floor's issue took 20 red reports: 14 lost runners, 6 a content check or setup failure, 0 platform breaks. |
| F2 | The watchdog accepts a run in which 15 of 19 suites never ran as a current verdict on main. Nothing retries a job that never got a runner. |
| F3 | No job timeout is set, so a hung suite would hold a macOS runner for the 360-minute default. The slowest suite takes 57 minutes at worst. |
| F4 | The release-commit run is a prose section of the release procedure. Nothing enforces it, and nothing says what to do when it is red for a lost runner. |

The scheduled floor caught no platform break of its own in those 90 days.
Its one real fault is that it reports lost runners as breaks and gives an
incomplete reading, so this work is the smallest change that makes a run
trustworthy.

## Goals

- A red floor report means a suite failed.
- A run in which a suite never ran is not taken as the floor's word on a
  commit, by the watchdog or by a release.
- A release stops on a failed suite and asks a person about an incomplete
  run.

## User Stories

1. As the maintainer, on an afternoon when GitHub never places some floor
   jobs, I want no comment about a break, so that I stop learning to ignore
   the floor's reports.
2. As the maintainer, when a suite really fails on macOS, I want the
   existing floor issue to name that suite and the run.
3. As a person or agent session cutting a release, I want the release
   procedure itself to run the floor on the release commit, stop on a failed
   suite and ask a person about an incomplete run, so that the step can't be
   skipped or misread.

## Requirements

**R1. Job timeout (F3).** Each floor suite job has a timeout of 90 minutes.
A suite stopped by the timeout counts as failed.

**R2. A verdict needs every suite (F1, F2).** In a floor run each suite is
passed, failed or not run. A suite whose job never got a runner is not run.
A run is a verdict only when no suite is not run: green when every suite
passed, red when one failed. A not-run suite is never reported as a failure.
A run on main whose only fault is not-run suites is retried once, re-running
only those jobs; a run in which a suite failed is not retried. The watchdog
counts a run as the floor's current word on main only when it is a verdict.

**R3. The report fires on a real failure (F1).** The floor writes to its
existing tracking issue only when a suite failed or the suites could not be
listed. The report names each failed suite, and lists not-run suites apart,
as not run.

**R4. The release-commit run is a declared release check (F4).** The
release procedure's own list of checks runs the floor on the commit the
release is cut from and reads the result by R2's rules. A failed suite stops
the release and can't be overridden. A run that is still incomplete after
its one retry stops the release until a person confirms it for that commit.
A green verdict for the commit passes, including one that already exists.
In a dry run the check starts nothing and prints what it found.

## Acceptance Criteria

- [ ] The floor's suite job declares a 90-minute timeout at job level, and
  the check that compares the floor's setup steps with each suite's own
  workflow still passes (R1).
- [ ] Replayed against run 41874534268, in which jobs never got a runner in
  two attempts, the classifier reports those suites as not run, reports no
  failed suite, and calls the run not a verdict (R2).
- [ ] A test shows the report step writes nothing for a run whose only
  non-passing suites are not run, and names the failed suite for a run with
  one (R2, R3).
- [ ] A test shows the watchdog skips a completed run with a not-run suite
  when it looks for the floor's current run on main, asks once for a re-run
  of that run's failed jobs when no suite failed and the run is on its first
  attempt, and asks for none when a suite failed or the run was already
  retried (R2).
- [ ] The first floor run on main after merge that loses a job gets one
  re-run from the watchdog and no comment on the tracking issue, shown by
  linking the run (R2, R3).
- [ ] `.claude/shirabe-extensions/release.md` lists the floor check under
  its release checks, and tests show it exits 0 on a green verdict, 1 on a
  failed suite with or without a confirmation, and 5 with a `confirm:` line
  on an incomplete run, then 0 when run again with that confirmation (R4).
- [ ] The next release after merge shows the check's output in its record
  (R4).

## Out of Scope

Considered and left out as unneeded now. Each can come back if a week of
floor runs shows a need:

- An issue per failing suite, with a label and the commits since the suite
  last passed. The existing tracking issue stays, and closing it stays with
  whoever fixes the floor.
- A new notice for a main that has gone unread. The watchdog's existing
  missing-run issue is unchanged.
- One concurrency group shared by every floor run. A scheduled run and a
  release run can still overlap and ask for six macOS jobs against five; the
  retry covers a job lost that way.
- Starting floor runs from pushes to main, or more often than the daily
  schedule. The schedule and its lateness stay as they are.
- A bound on API requests, caps on how long anything waits, and limits on
  how many runs start in a day.
- A separate workflow to follow a run and retry it. The watchdog already
  runs every four hours and on every push to main with the permission the
  re-run call needs.

## Decisions and Trade-offs

- **The retry comes from the watchdog, not a new workflow.** It already
  holds the permission and already reads the floor's runs. The cost is that
  the retry waits for the watchdog's next run, up to four hours.
- **A run with a failed suite is not retried.** The failure is already a
  verdict worth reporting, and re-running failed jobs would re-run the
  failing suite too.
- **The tracking issue stays one issue.** No platform break was reported in
  90 days, so per-suite issues would organise reports that don't exist yet.
- **An incomplete release run needs a person, not a rule.** How often that
  happens after a retry isn't measured, so nothing automatic decides it.
