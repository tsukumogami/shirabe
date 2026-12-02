---
schema: prd/v1
status: Draft
problem: |
  Pull requests merge without waiting on macOS, so the macOS floor run is the
  detector of macOS breaks on main and before a release. It gave a complete
  reading in 14 of its last 24 scheduled runs, none of its 20 red reports was
  a platform break, a run where 15 of 19 suites never ran counts as current,
  and the run on the release commit is prose that nothing enforces.
goals: |
  A floor reading is either complete or it is not a reading. A lost runner is
  retried and never reported as a break, a failing suite gets one issue that
  blocks a release and closes when the suite is green, main is read within
  hours of a merge, and a release can't be cut from a red or unread commit
  unless a person accepts an incomplete reading.
upstream: docs/briefs/BRIEF-macos-floor-reliability.md
---

# PRD: macos-floor-reliability

## Status

Draft

## Problem Statement

Pull requests in this repository merge without waiting for their macOS legs.
The control that catches a macOS break afterwards is the macOS floor: one
workflow that runs every macOS suite against main once a day, and against the
commit a release is cut from when the releaser dispatches it. The maintainer is
meant to learn about a break from the issue that run files, and a release is
meant to wait on a green run.

Measured over the 90 days to 2026-12-01, neither works as a signal. Each fault
below has a label, and each requirement names the fault it answers.

| Fault | Measurement |
|-------|-------------|
| F1 | Of the last 24 scheduled runs, 14 were green with every suite run, 9 were red only because some jobs never got a runner, 1 was cancelled, 0 were red for a failing suite. |
| F2 | The floor's issue received 20 red reports: 14 lost runners, 6 a content check or setup failure, 0 platform breaks. The report fires on anything but success, for every trigger. 6 of the 20 came from release-commit runs a releasing session was already watching. |
| F3 | The watchdog accepts a run in which 15 of 19 suites never ran as a current verdict on main. |
| F4 | Nothing retries a job that never got a runner. A manual retry made at once lost the same 3 jobs again within 15 to 31 minutes. |
| F5 | The schedule asks for 06:17 UTC; runs are created 5.3 to 12.8 hours later (median 9.2). Every lost runner was in a run created between 14:09 and 19:06 UTC. |
| F6 | No job timeout is set, so a hung job would hold a macOS runner for the 360-minute default. The slowest suite takes 57 minutes at worst. |
| F7 | Each floor run has its own concurrency group. A scheduled run and a release run together ask for 6 macOS jobs against the organization's 5; they overlapped on 4 days of the last 24. |
| F8 | One perpetual issue takes a comment per red attempt. It has no label, never closes on green, and carries no commit range. |
| F9 | The release-commit run happens about daily (26 in 24 days, median 93 minutes to a verdict) and is a prose section of the release procedure. 5 of the 26 were not green on the first attempt, none for a platform break. Nothing enforces it, and nothing says what to do when it is red for a lost runner. |
| F10 | Main is read once a day at an unpredictable hour, so a break can sit for a day and the suspect range is a day of merges. |

## Goals

- A maintainer can read the floor's state on main without opening Actions and
  believe it: an open floor issue means a named suite is failing on main now.
- A day when GitHub drops jobs produces no report of a break.
- A contributor whose merge breaks a suite on macOS learns within hours, with
  a short range of suspect commits.
- A release can't be published from a commit whose floor reading is red, and
  can't be published from one whose reading is incomplete unless a person
  accepts that.
- The floor stays on free hosted runners within the organization's five
  concurrent macOS jobs, alongside the macOS legs that stay on pull requests
  and pushes.

## User Stories

1. As the maintainer, when a merge breaks a suite on macOS, I want one issue
   named for that suite, with the run, the commit and the commits since the
   suite last passed, so that I know what broke and where to look, and I want
   it to close by itself when the suite passes again so that an open issue
   always means "red now".
2. As the maintainer, on an afternoon when GitHub never places some floor
   jobs, I want to hear nothing about a break, and to be told main has gone
   unread only when it has stayed unread long enough to matter, so that I
   stop learning to ignore the floor's reports.
3. As a person or agent session cutting a release, I want the release
   procedure itself to run the floor on the release commit and stop on a
   failing suite, so that the step can't be skipped, and I want an incomplete
   reading to stop the release and ask a person, so that a lost runner
   neither blocks a release forever nor passes silently.
4. As a contributor about to build on main, I want "no open floor issue and a
   recent complete run" to mean main is good on macOS, so that I don't have
   to inspect a run's job list to know whether it counted.
5. As a contributor whose merge broke a suite, I want to learn within hours
   and see a range of a few commits, so that I can fix it before a release
   trips over it.

## Requirements

### Functional

**What a reading is**

- **R1** (F3). Each suite in a floor run has one of three results on the
  run's commit: `passed` (its job ran and succeeded), `failed` (its job ran
  on a runner and ended in failure), or `unread` (its job never ran on a
  runner, was cancelled, or the run ended before it started).
- **R2** (F3). A floor run is a **complete reading** of its commit only when
  no suite is `unread`. A complete reading is green when every suite passed
  and red when at least one failed. A run with any `unread` suite is not a
  reading of its commit, whatever its conclusion.
- **R3** (F9, F10). A complete reading counts for its commit whatever
  started the run: the schedule, the watchdog, a release, or a person.

**Lost runners**

- **R4** (F1, F2). An `unread` suite is never reported as a failure: it
  opens no suite issue, adds no comment to one, and never causes a
  `blocks-release` label.
- **R5** (F4). When a floor run ends with `unread` suites, those jobs and
  only those jobs are run again automatically, with no person involved. The
  retry is bounded: at most 2 automatic retries per run, and a retry does
  not start sooner than 30 minutes after the attempt that lost the jobs.
- **R6** (F2). A suite that `failed` is never re-run automatically.
- **R7** (F1). When the retries are used up and suites are still `unread`,
  the run stays not-a-reading (R2). Nothing is reported for it beyond R17.

**Runner use**

- **R8** (F6). Every floor job has a time ceiling of 90 minutes, after which
  it is stopped. A job stopped by the ceiling after it started on a runner
  is `failed`, not `unread`.
- **R9** (F7). Floor runs never run their suite jobs at the same time as
  another floor run's. The floor holds at most 3 of the 5 macOS slots at any
  moment.
- **R10** (F7, F9). A floor run requested for a release commit is never
  cancelled or displaced by another floor run. It waits behind at most one
  running floor run.
- **R11** (F7). A floor run on main that is cancelled or displaced before it
  reads every suite is not a reading (R2), and main's next reading is
  requested without a person asking, within the interval in R13.

**How often main is read**

- **R12** (F10, F5). When main's head has no complete reading and no floor
  run for it is queued or running, a floor run on main's head is started
  without a person asking. A merge to main is one of the events that
  triggers this check; the floor's own schedule is not the only one.
- **R13** (F10). Automatic starts for main are at least 6 hours apart, so at
  most 4 a day. A release-commit run does not count against this interval.
- **R14** (F5). Main's head gets a run at least once every 24 hours even
  with no merge, so a change in the hosted runner image is caught.

**Reporting**

- **R15** (F2, F8). A suite that `failed` in a run on a commit of main has
  exactly one open issue, titled with the suite's name. The issue carries a
  link to the run, the commit, and a link comparing the commit of that
  suite's last `passed` result on main with the failing commit. It carries
  the `blocks-release` label. A later failure of the same suite adds a
  comment to the same issue and opens no second one.
- **R16** (F8). A suite's issue is closed automatically, with a comment
  naming the run, when the suite `passed` in a later run on main. It is not
  closed by a run in which that suite is `unread`.
- **R17** (F1, F3). When main has had no complete reading for 36 hours, the
  existing "floor run is missing" issue is opened or updated, and says when
  the cause is unread suites. It closes on the next complete reading. This
  is the only way lost runners reach the maintainer.
- **R18** (F2). A failure of the floor before any suite runs (the step that
  derives the suite list) is reported as one issue of its own, distinct from
  suite issues, labelled `blocks-release`, and closed by the next run that
  starts its suites.
- **R19** (F2). Reports are made once per run, on its final outcome after
  any retries, and not once per attempt.
- **R20** (F2). A floor run on a commit that is not on main opens, comments
  on and closes no issue.
- **R21** (F8). After this lands, nothing writes to the perpetual issue
  titled `CI: the macOS floor run is red`.

**The release check**

- **R22** (F9). The floor reading of the release commit is one of the
  release procedure's declared checks, run by the release skill with its
  other checks, and no longer a prose step.
- **R23** (F9, R3). The check passes without starting a run when the release
  commit already has a complete green reading. Otherwise it uses a floor run
  already queued or running for that commit, or starts one, and waits for
  its final outcome, retries included.
- **R24** (F9). A red reading stops the release. No confirmation can
  override a failing suite.
- **R25** (F9). An incomplete outcome stops the release with a request for
  confirmation that names the unread suites. Only a person can confirm, and
  a session holding the release grant can't confirm on its own. With the
  confirmation the release goes on; without it the release stops.
- **R26** (F9). An open suite issue (R15) or floor-failure issue (R18) stops
  the release at its existing `blocks-release` precondition, before the
  check's wait begins.
- **R27** (F9). Under the release procedure's dry run the check starts no
  floor run. It reports the release commit's current reading, or that it has
  none.

### Non-functional

- **R28** (cost). The floor's automatic runs for main use at most 4 runs a
  day: at most 808 macOS runner-minutes and 80 runner acquisitions a day
  before retries, against 202 minutes and 20 acquisitions for today's one
  scheduled run. The plan states the expected daily figure with the release
  run included.
- **R29** (API use). The release check's wait uses at most 150 API requests
  for a run of the measured median length (93 minutes).
- **R30** (CI layout). Every workflow this work adds or changes passes
  `scripts/check-ci-layout.sh`. Any new named exception in that guard, and
  any exception to the CI job-count work's rule that no concurrency group
  displaces a scheduled or dispatched run, is stated in the design with its
  reason.
- **R31** (ownership). This work doesn't edit the floor's per-suite setup
  steps, `scripts/check-macos-floor-setup.sh`,
  `scripts/check-macos-floor-legs.sh` or
  `.github/workflows/cancel-closed-pr-macos-runs.yml`.
- **R32** (runners). The floor runs on free GitHub-hosted runners only.
- **R33** (evidence). Each fault's fix is shown with real workflow runs in
  this repository, as the acceptance criteria below say, and not only by
  unit tests.

## Acceptance Criteria

Criteria marked *(observed)* are judged over the first 7 consecutive days
after the work is on main, from the run history. The rest are judged when
the work lands.

**Readings and lost runners**

- [ ] A unit test feeds the classifier a recorded job list in which a job has
  no runner and no executed step, and gets `unread`; a job that ran and
  failed gets `failed`; a job that ran and passed gets `passed`. (R1)
- [ ] Replaying, in dry-run mode, a real past run in which suites never got
  a runner reports "not a reading", lists the unread suites, and names no
  issue it would open. (R2, R4, R33)
- [ ] The watchdog's test suite has a case where the newest completed run on
  main has unread suites, and the watchdog does not treat it as main's
  reading. (R2, R17)
- [ ] *(observed)* Every floor run that ended an attempt with unread suites
  shows a second attempt that re-ran those jobs only, started at least 30
  minutes after the first ended, and no run shows more than 3 attempts
  started automatically. (R5)
- [ ] *(observed)* No job that ran and failed appears re-run in a later
  attempt started automatically. (R6)
- [ ] *(observed)* No issue was opened or commented on for a suite whose job
  never got a runner. (R4, R7)

**Runner use**

- [ ] The floor workflow's suite job declares a 90-minute timeout at job
  level, and `scripts/check-macos-floor-setup.sh` still passes. (R8, R31)
- [ ] *(observed)* No two floor runs have suite jobs whose started-to-
  completed intervals overlap. (R9)
- [ ] *(observed)* No release-commit floor run was cancelled while queued
  behind another floor run. (R10)
- [ ] A test of the dispatch logic shows a main run is not started while a
  release-commit run is queued or running. (R10, R11)

**How often main is read**

- [ ] The watchdog's test suite shows: a start when main's head has no
  complete reading and the last automatic start is 6 hours old or more; no
  start when it is newer than 6 hours; no start when a run for the head is
  queued or running; a start when the head's reading is older than 24 hours.
  (R12, R13, R14)
- [ ] *(observed)* Every commit that was main's head for 7 hours or more has
  a floor run started for it or for a later commit within 7 hours of its
  merge, and no day has more than 4 automatic starts. (R12, R13)
- [ ] *(observed)* On at least 6 of the 7 days main has a complete reading
  created that day. A day without one is explained in the plan's record by
  the run that shows why. (R14, F1)

**Reporting**

- [ ] Replaying, in dry-run mode, a recorded run in which one suite failed
  prints the issue it would open: titled with the suite name, with the run
  link, the commit, a compare link from the suite's last passing commit, and
  the `blocks-release` label. (R15)
- [ ] A test shows a second failure of the same suite comments on the open
  issue and opens none; a later pass closes it with a comment naming the
  run; a run where the suite is unread leaves it open. (R15, R16)
- [ ] A test shows a failure of the suite-list step opens the floor-failure
  issue and not a suite issue, and the next run that starts its suites
  closes it. (R18)
- [ ] A test shows a run on a commit that is not on main makes no issue
  write. (R20)
- [ ] *(observed)* If a suite failed on main during the week, exactly one
  issue exists for it, and it closed on the suite's next pass. If none
  failed, the week's record says so and the two replay criteria above stand
  as the evidence. (R15, R16, R19, R33)
- [ ] *(observed)* The perpetual issue received no comment after the work
  landed. (R21)
- [ ] The workflow no longer contains a step that writes to an issue titled
  `CI: the macOS floor run is red`. (R21)

**The release check**

- [ ] `.claude/shirabe-extensions/release.md` lists the floor check under
  `## Release checks`, and the prose section telling the releaser to
  dispatch and watch the run by hand is gone. (R22)
- [ ] The check's test suite, run against recorded API answers, shows: exit
  0 with no dispatch when the commit has a complete green reading; reuse of
  a queued or running run for the commit; a dispatch when there is none; a
  non-zero exit other than 5 on a red reading, with and without a
  confirmation set; exit 5 with a final `confirm:` line naming the unread
  suites on an incomplete outcome; exit 0 on the same outcome when the
  confirmation is set to the offered value; no dispatch under
  `RELEASE_DRY_RUN`. (R23, R24, R25, R27)
- [ ] The first release cut after the work lands shows, in its record, the
  check's output naming the floor run it waited on or reused. (R22, R33)
- [ ] A suite issue or floor-failure issue opened by this work carries
  `blocks-release`, shown by the dry-run replay output. (R26)
- [ ] The check's test counts the API requests made for a simulated
  93-minute wait and the count is 150 or fewer. (R29)

**Constraints**

- [ ] `scripts/check-ci-layout.sh` passes on the branch, and the pull
  request's description lists every guard exception added, or says none.
  (R30)
- [ ] The diff touches none of the four paths named in R31. (R31)
- [ ] Every job the work adds declares a GitHub-hosted `runs-on`. (R32)
- [ ] The plan's record states the floor's macOS runner-minutes and
  acquisitions per day over the observed week, and they are at or under
  R28's bounds. (R28)

## Out of Scope

- A macOS smoke job on pull requests, moving the floor onto the shared setup
  action, and folding its short suites into one job. The CI job-count work
  (documents on pull request #2316) lands those after this.
- Regrouping or removing the macOS legs that run on pull requests and on
  pushes to main. That choice waits on a week of data from the repaired
  floor.
- The floor's per-suite setup steps, the two scripts that guard them, and
  the workflow that cancels a closed pull request's macOS runs (R31).
- Which suites the floor runs. The list stays derived from the workflows.
- Self-hosted runners or paid capacity.
- Making GitHub's schedule punctual. R12 makes the floor independent of when
  the schedule fires.
- macOS runs in other repositories. niwa's push-to-main macOS leg has the
  same gaps (nothing reports a red or unplaced run, and no release gate);
  the design notes them as follow-up.

## Known Limitations

- Retrying can't create capacity. On an afternoon when the hosted pool
  places no macOS jobs for hours, the run stays unread and the reading of
  main waits for the next automatic start. R17 bounds how long that stays
  silent.
- The worst-case delay between a breaking merge and its issue is about 6
  hours of interval plus the run's length, and a few commits can share a
  suspect range.
- A release cut on a day of lost runners needs a person to confirm an
  incomplete reading. An unattended release stops there.
- The 7-day observation may contain no failing suite, since none failed for
  a platform reason in the 90 days measured. The reporting path is then
  shown by replay and tests only.
- R8's timeout answers a fault that has not been observed: no floor job has
  hung. The 90-minute value comes from the slowest suite's measured 57
  minutes.

## Decisions and Trade-offs

- **A reading is per suite, and a run is a reading only when complete.**
  The alternative, treating any finished run as a verdict, is today's
  behaviour and the cause of F3. A stricter alternative, discarding a run's
  failed suites when other suites are unread, would hide a real break
  behind a lost runner, so a failed suite is reported whether or not the run
  is complete.
- **Lost runners reach the maintainer only through staleness (R17).** A
  report per incomplete run would recreate F2's noise: 14 of 20 reports. The
  36-hour threshold is the watchdog's existing one.
- **Retry twice, not sooner than 30 minutes.** An immediate retry lost the
  same jobs within 15 to 31 minutes (F4), and losses cluster in a six-hour
  window (F5). Two retries keep a run's worst-case life under the 6-hour
  interval between automatic starts.
- **Six hours between automatic starts.** Four runs a day bound the cost at
  four times today's (R28) and the exposure at about seven hours. A start on
  every merge would exceed the five macOS slots on a busy day.
- **A red reading can't be confirmed past; an incomplete one can.** A
  failing suite is a fact about the commit. An unread suite is a fact about
  GitHub's runners, and the release-commit runs that were not green on first
  attempt (5 of 26) were all of that kind. The release skill already sends
  a confirmation to a person, never to a session.
- **A complete reading counts whatever started it (R3).** The release run
  and main's run read the same commit about once a day; counting either
  removes a duplicate run of about 200 runner-minutes.
- **The suite-list failure gets its own issue (R18).** It is deterministic
  and blocks every reading, so waiting 36 hours for the staleness notice
  would hide a broken floor.
