---
schema: brief/v1
status: Draft
problem: |
  The run that reads every macOS suite on main gave a complete reading 14
  times in 24, and none of its 20 red reports was a platform break. A red
  report has stopped meaning anything, and the run on the release commit is
  a prose step nothing enforces.
outcome: |
  A maintainer reads the floor's state on main as fact: an open floor issue
  means a named suite fails on main now, a lost runner never reads as a
  break, and a release can't be cut from a red or unread commit unless a
  person accepts it.
motivating_context: |
  The maintainer chose a staged approach to macOS CI on 2026-12-01. Its
  first stage keeps today's macOS legs and leans on the scheduled floor and
  the release-commit run, so both have to be dependable before the later
  stages are decided on a week of floor data.
---

# BRIEF: macos-floor-reliability

## Status

Draft

## Problem Statement

Pull requests in this repository merge without waiting for their macOS legs.
The control that is supposed to catch a macOS break afterwards is the "macOS
floor": one workflow that runs every macOS suite against main once a day, and
against the commit a release is cut from when the releaser dispatches it. A
maintainer is meant to learn about a break from the issue that run files, and
a release is meant to wait on a green run.

Neither works as a signal today. Measured over the 90 days to 2026-12-01:

- Of the last 24 scheduled runs, 14 were green with every suite run, 9 were
  red only because GitHub never gave some of their jobs a runner, 1 was
  cancelled, and none was red for a failing suite. The floor gave a complete
  reading 58 percent of the time.
- The run's issue received 20 red reports. 14 were lost runners, 6 were a
  content check or a setup failure, and none was a platform break. 6 of the
  20 came from release-commit runs, which a releasing session was already
  watching. The report fires on anything but success, for every trigger.
- A run in which 15 of 19 suites never ran counts as a current verdict on
  main, so the floor can go unread for days while looking current.
- The schedule asks for 06:17 UTC and runs are created 5.3 to 12.8 hours
  later. Every lost runner was in a run created between 14:09 and 19:06 UTC.
- Nothing retries a job that never got a runner, nothing stops a hung job
  short of six hours, and a scheduled run and a release run can together ask
  for six macOS jobs when the organization has five.

The result for the maintainer is an issue that has taught its reader to
ignore it: one perpetual thread, a comment per red attempt, no way to tell a
lost runner from a broken suite except one word in a list, and no record of
which commits are suspect. The result for a release is weaker still. The
release-commit run already happens about daily and takes a median 93 minutes,
but it is a section of prose in the release procedure. A releasing session
that doesn't read that section publishes from a commit nobody read on macOS,
and one that does read it is told nothing about what to do when the run is
red for a lost runner. 5 of the last 26 release runs were not green on their
first attempt, and none of the 5 was a platform break.

## User Outcome

The maintainer can read the floor's state on main without opening Actions and
believe it. An open floor issue names one suite that is failing on main now
and the commits that could have broken it, and it closes when that suite is
green again. No open issue, with a recent complete run, means main is good on
macOS. A day when GitHub drops jobs produces no report of a break; the
maintainer hears about capacity only when it has kept main unread for long
enough to matter.

A contributor whose merge breaks a suite on macOS finds out within hours, not
at the next release, and the range of suspect commits is a handful.

Whoever cuts a release, a person or an agent session, can't publish from a
commit whose floor run is red, and can't publish from one whose run is
incomplete unless a person accepts that. The release doesn't depend on the
releaser having read a paragraph.

## User Journeys

<Phase 3 will name the concrete journeys that exercise the feature.>

## Scope Boundary

<Phase 3 will record what this feature holds in and pushes out.>
