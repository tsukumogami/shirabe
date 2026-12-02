---
schema: prd/v1
status: In Progress
problem: |
  Pull requests merge without waiting on macOS, so the macOS floor run is the
  detector of macOS breaks on main and before a release. It gave a complete
  reading in 14 of its last 24 scheduled runs, none of its 20 red reports was
  a platform break, a run where 15 of 19 suites never ran counts as current,
  and the run on the release commit is prose that nothing enforces.
goals: |
  A floor reading is either complete or it is not a reading. A lost runner is
  retried and never reported as a break, a failing suite gets one issue that
  blocks a release and closes when the suite passes, a floor run starts
  within 12 hours of a merge, and a release can't be cut from a red or unread
  commit unless a person accepts an incomplete reading.
absorbed:
  - docs/briefs/BRIEF-macos-floor-reliability.md
---

# PRD: macos-floor-reliability

## Status

In Progress

Absorbed [BRIEF-macos-floor-reliability](docs/briefs/BRIEF-macos-floor-reliability.md); carried in Absorbed Brief.

## Absorbed Brief

The maintainer chose a staged approach to macOS CI on 2026-12-01. Its first
stage keeps today's macOS legs on pull requests and pushes and leans on the
floor run and the release-commit run to catch a macOS break, so both have to
be dependable before the later stages are decided on a week of floor data.
Today neither is: a red floor report has never meant a platform break, a
run that skipped most suites reads as current, and the release-commit run
depends on the releaser having read a paragraph.

The outcome is a floor whose state on main a maintainer can take as fact
without opening Actions. An open suite issue names a suite that failed the
last time it ran on main and the commits that could have broken it. A day
of lost runners produces no report of a break. A release can't be cut from
a red commit, or from an unread one unless a person accepts that.

Four situations exercise it: a suite breaks on main and gets one issue that
closes by itself on the next pass; GitHub drops jobs on a busy afternoon and
the maintainer hears nothing until main has gone unread for long enough to
matter; a person or an agent session cuts a release and the procedure
itself runs and waits on the floor; and a contributor about to build on
main reads "no open floor issue and a recent complete run" as the answer.
The boundary keeps the suite list, the per-suite setup steps and the macOS
legs on pull requests as they are, stays on free hosted runners, and
doesn't try to make GitHub's schedule punctual.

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
  believe it: an open suite issue means that suite failed the last time it
  ran on main.
- A day when GitHub drops jobs produces no report of a break.
- A floor run starts on a merged commit, or a later one, within 12 hours of
  the merge. A contributor whose merge breaks a suite learns from the issue
  that run files at its final outcome, with the range of commits since the
  suite last passed.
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
   it to close by itself when the suite next passes on main so that an open
   suite issue always means the suite failed the last time it ran.
2. As the maintainer, on an afternoon when GitHub never places some floor
   jobs, I want no issue and no comment about a break, and to be told main
   has gone unread only after 36 hours without a complete reading, so that I
   stop learning to ignore the floor's reports.
3. As a person or agent session cutting a release, I want the release
   procedure itself to run the floor on the release commit and stop on a
   failing suite, so that the step can't be skipped, and I want an incomplete
   reading to stop the release and ask a person, so that a lost runner
   neither blocks a release forever nor passes silently.
4. As a contributor about to build on main, I want "no open floor issue and a
   complete reading of main created in the last 24 hours" to mean main is
   good on macOS, so that I don't have to inspect a run's job list to know
   whether it counted.
5. As a contributor whose merge broke a suite, I want a floor run started on
   my commit or a later one within 12 hours of the merge, and an issue at
   that run's final outcome linking the commits since the suite last passed,
   so that I can fix it before a release trips over it.

## Requirements

All days and times in this document are UTC.

### Functional

**What a reading is**

- **R1** (F3). Each suite in a floor run has one of three results on the
  run's commit, decided by how its job ended:

  | How the suite's job ended | Result |
  |---------------------------|--------|
  | Ran on a runner and succeeded | `passed` |
  | Ran on a runner and ended in failure | `failed` |
  | Started on a runner and was stopped by the time ceiling (R8) | `failed` |
  | Was never given a runner, whatever conclusion GitHub records | `unread` |
  | Started on a runner and was cancelled for any reason other than the ceiling | `unread` |
  | Never started because the run ended or was cancelled first | `unread` |

- **R2** (F3). A floor run is a **complete reading** of its commit only when
  no suite is `unread`. A complete reading is green when every suite passed
  and red when at least one failed. A run with any `unread` suite is not a
  reading of its commit, whatever its conclusion. A run's **final outcome**
  is its state once no automatic retry (R5) remains: complete green,
  complete red, or incomplete. A commit's reading is that of the newest
  floor run for it that has a final outcome.
- **R3** (F9, F10). A complete reading counts for its commit whatever
  started the run: the schedule, the watchdog, a release, or a person.

**Lost runners**

- **R4** (F1, F2). An `unread` suite is never reported as a failure: it
  opens no suite issue, adds no comment to one, and never causes a
  `blocks-release` label.
- **R5** (F4). When a floor run ends by itself with suites whose jobs were
  never given a runner, those jobs and only those jobs are run again
  automatically, with no person involved. A run gets at most 2 automatic
  retries, and each starts between 30 and 60 minutes after the attempt
  before it ended. A run that was cancelled as a whole, by a person or by
  another run, is not retried; R11 covers it. A run in which a suite also
  `failed` is not retried either: its final outcome is that attempt's, the
  failed suite is reported, and the unread suites wait for main's next run.
- **R6** (F2). A suite that `failed` is never re-run automatically.
- **R7** (F1). When the retries are used up and suites are still `unread`,
  the run's final outcome is incomplete. Nothing is reported for it beyond
  R17.

**Runner use**

- **R8** (F6). Every floor job has a time ceiling of 90 minutes, after which
  it is stopped.
- **R9** (F7). Floor runs never run their suite jobs at the same time as
  another floor run's, and at most 3 floor suite jobs run at any moment.
- **R10** (F7, F9). A floor run for a release commit is never displaced:
  no other floor run's creation cancels it or removes it from the queue.
  At most one other floor run executes suite jobs between its creation and
  its first suite job's start.
- **R11** (F7). A floor run on main that is cancelled or displaced before it
  reads every suite is not a reading (R2). Main's next run is started
  automatically at the first check (R12) at which R13 permits it.

**How often main is read**

- **R12** (F10, F5). A check runs on every merge to main, on every floor
  run's final outcome, and on a schedule of at least once every 4 hours. At
  each check, a floor run on main's head is started automatically when all
  of these hold: main's head has no complete reading; no floor run for that
  commit is in flight; no release-commit run is in flight; and R13 permits.
  A run is **in flight** when it is queued, running, or waiting for an
  automatic retry.
- **R13** (F10). Automatic starts for main are at least 6 hours apart,
  measured between the runs' creation times, so at most 4 a day. A release-commit run is not an automatic start and does not
  reset this interval.
- **R14** (F5). When main's newest complete reading was created more than 24
  hours ago, the check starts a run on main's head even if that commit
  already has a complete reading, so a change in the hosted runner image is
  caught. R13 and the in-flight conditions of R12 still apply.

**Reporting**

- **R15** (F2, F8). A suite that `failed` in a run on a commit of main has
  exactly one open issue, titled with the suite's name. The issue carries a
  link to the run, the commit, the `blocks-release` label, and a link
  comparing the commit of that suite's last `passed` result on main with the
  failing commit. When no earlier pass is on record, the issue says so in
  place of the comparison. A later failure of the same suite adds a comment
  to the same issue and opens no second one. A failed suite is reported
  whether or not the rest of its run is complete.
- **R16** (F8). A suite's issue is closed automatically, with a comment
  naming the run, when the suite `passed` in a later run on main. A run in
  which that suite is `unread` leaves the issue open.
- **R17** (F1, F3). When 36 hours have passed since main's newest complete
  reading was created, the existing "floor run is missing" issue is opened,
  or commented on if open. Its text says which of two causes applies: no
  floor run was started in that time, or runs were started and ended
  incomplete, in which case it links them. It closes on the next complete
  reading. This is the only way lost runners reach the maintainer.
- **R18** (F2). A failure of the floor before any suite job starts (the step
  that derives the suite list) is reported as one issue of its own, distinct
  from suite issues, labelled `blocks-release`, and closed by the next run
  on main whose suite jobs start.
- **R19** (F2). Issue writes are made once per run, on its final outcome,
  and not once per attempt. While a retry is still to come, nothing is
  written.
- **R20** (F2). A floor run on a commit that is not on main opens, comments
  on and closes no issue.
- **R21** (F8). After this lands, nothing writes to the perpetual issue
  titled `CI: the macOS floor run is red`.

**The release check**

- **R22** (F9). The floor reading of the release commit is one of the
  release procedure's declared checks, run by the release skill with its
  other checks, and no longer a prose step.
- **R23** (F9, R3). The check passes without starting a run when the release
  commit's reading (R2) is complete green, and stops under R24 without
  starting one when it is complete red. Otherwise it uses a floor run
  already in flight for that commit, or starts one, and waits for its final
  outcome, retries included. It waits at most 8 hours; a run with no final
  outcome by then is treated as an incomplete outcome (R25).
- **R24** (F9). A final outcome with any `failed` suite stops the release,
  whether or not other suites are `unread`. No confirmation overrides a
  failing suite.
- **R25** (F9). An incomplete final outcome with no `failed` suite stops the
  release with the release skill's confirmation request (exit code 5 and a
  final `confirm:` line), naming the unread suites. The check goes on only when the skill re-runs it with that
  confirmation set, which the skill does only on a person's answer; the
  check reads the confirmation from nowhere else.
- **R26** (F9). An open suite issue (R15) or floor-failure issue (R18) stops
  the release twice over: at the release skill's existing `blocks-release`
  precondition, and in the check itself, which exits without starting or
  waiting on a run when one is open.
- **R27** (F9). Under the release procedure's dry run the check starts no
  floor run and waits on none. It prints the release commit and one state:
  in flight when a run for the commit is in flight; otherwise the commit's
  reading (complete green, complete red or incomplete); otherwise no run.

### Non-functional

- **R28** (cost). Automatic starts for main number at most 4 in any day.
  Their first attempts use at most 808 macOS runner-minutes and 80 runner
  acquisitions a day, against 202 minutes and 20 acquisitions for today's
  one scheduled run. Retries and release-commit runs are counted separately,
  and the plan states the expected daily total of all three.
- **R29** (API use). The release check's wait uses at most 150 API requests
  for a run of the measured median length (93 minutes).
- **R30** (CI layout). Every workflow this work adds or changes passes
  `scripts/check-ci-layout.sh`. The design has a section listing each new
  named exception in that guard, and each exception to the CI job-count
  work's rule that no concurrency group displaces a scheduled or dispatched
  run, with its reason, or says there is none.
- **R31** (ownership). This work doesn't edit the floor's per-suite setup
  steps, `scripts/check-macos-floor-setup.sh`,
  `scripts/check-macos-floor-legs.sh` or
  `.github/workflows/cancel-closed-pr-macos-runs.yml`.
- **R32** (runners). The floor runs on free GitHub-hosted runners only.
- **R33** (evidence). Each fault's fix is shown with real workflow runs in
  this repository, as the acceptance criteria below say, and not only by
  unit tests.

## Acceptance Criteria

Criteria marked *(observed)* are judged from this repository's run and issue
history over the first 7 consecutive days after the work is on main. A
**replay** runs the new reporting and retry logic in a dry-run mode against a
named past run, real or recorded, and prints what it would do without doing
it. The **week's record** is the written summary of that observation, with
links to the runs it cites, which the plan's last item produces. The rest
are judged when the work lands.

**Readings and lost runners**

- [ ] A unit test gives the classifier one recorded job per row of R1's
  table and gets that row's result, including: a job with no runner recorded
  as cancelled, and one recorded as failed, are both `unread`; a job
  cancelled after starting is `unread`; a job stopped at the 90-minute
  ceiling is `failed`. (R1, R8)
- [ ] A replay of a real past run in which suites never got a runner prints
  "not a reading", lists the unread suites, lists exactly those jobs as the
  ones it would re-run, and names no issue it would open or comment on.
  (R2, R4, R5, R33)
- [ ] A replay of a recorded run in which one job ran and failed and another
  never got a runner lists no job it would re-run, and prints the issue it
  would open for the failed suite. (R5, R6, R15)
- [ ] A test shows no retry is started for a run that was cancelled as a
  whole, none after 2 retries, and none sooner than 30 minutes after the
  attempt ended. (R5)
- [ ] A test shows that a run with unread suites and no retry left makes no
  issue write, and that a run with a retry still to come makes none either.
  (R7, R19)
- [ ] *(observed)* Every floor run that ended an attempt with jobs that
  never got a runner, had no failed suite and was not cancelled as a whole,
  shows a next attempt
  that re-ran those jobs only, started 30 to 60 minutes after the attempt
  ended; no run shows more than 2 automatic retries. If no run lost a job in
  the week, the week's record says so and the replay criteria above stand.
  (R5)
- [ ] *(observed)* No job that ran and failed appears re-run in an attempt
  started automatically. (R6)
- [ ] *(observed)* No issue was opened or commented on for a suite whose job
  never got a runner. (R4, R7)

**Runner use**

- [ ] The floor workflow's suite job declares a 90-minute timeout at job
  level, and `scripts/check-macos-floor-setup.sh` still passes. (R8, R31)
- [ ] *(observed)* No two floor runs have suite jobs whose started-to-
  completed intervals overlap, and at no moment are more than 3 floor suite
  jobs running. (R9)
- [ ] *(observed)* No release-commit floor run was cancelled while queued,
  and for each one at most one other floor run executed suite jobs between
  its creation and its first suite job's start. (R10)
- [ ] A test of the check shows no main run is started while a
  release-commit run is in flight. (R10, R12)
- [ ] A test of the check shows that when main's newest run was cancelled,
  it is not counted as a reading and a run is started once 6 hours have
  passed since the last automatic start. (R11)

**How often main is read**

- [ ] A test of the check shows each of these: a start when main's head has
  no complete reading and the last automatic start is 6 hours old or more;
  no start when it is newer than 6 hours; no start when a run for the head
  is queued, running or waiting for a retry; no start when the head already
  has a complete reading newer than 24 hours, including one from a
  release-commit run; a start when main's newest complete reading is older
  than 24 hours; and a release-commit run 1 hour old not delaying a start
  that the last automatic start, 6 hours old, permits. (R3, R12, R13, R14)
- [ ] The workflow that runs the check triggers on pushes to main, on the
  completion of the floor workflow or of its retry and report workflow, and
  on a schedule with a period of 4 hours or less. (R12)
- [ ] *(observed)* For every merge to main in the week, a floor run for that
  commit or a later one was created within 12 hours of the merge, and no day
  has more than 4 automatic starts. (R12, R13)
- [ ] *(observed)* On at least 6 of the 7 days, main has a complete reading
  created that day. (R14, F1)

**Reporting**

- [ ] A replay of a recorded run in which one suite failed prints the issue
  it would open: titled with the suite name, with the run link, the commit,
  the `blocks-release` label, and a compare link from the suite's last
  passing commit. With no earlier pass recorded, it prints the sentence that
  replaces the compare link. (R15)
- [ ] A test shows: a second failure of the same suite comments on the open
  issue and opens none; a failed suite is reported when another suite in the
  same run is unread; a later pass closes the issue with a comment naming
  the run; a run where the suite is unread leaves it open. (R15, R16)
- [ ] A test of the check shows the missing-floor issue is opened when
  main's newest complete reading is older than 36 hours, with text naming
  "no run started" when none was created and linking the incomplete runs
  when some were; that it is commented on, not duplicated, when already
  open; and that it is closed on the next complete reading. (R2, R17)
- [ ] A test shows a failure of the suite-list step opens the floor-failure
  issue with the `blocks-release` label and no suite issue, and that the
  next run on main whose suite jobs start closes it. (R18)
- [ ] A test shows a run on a commit that is not on main makes no issue
  write. (R20)
- [ ] *(observed)* If a suite failed on main during the week, exactly one
  issue exists for it and it closed on the suite's next pass. If none
  failed, the week's record says so and the replay criteria above stand.
  (R15, R16, R19, R33)
- [ ] *(observed)* The perpetual issue received no comment after the work
  landed. (R21)
- [ ] No workflow or script contains a step that writes to an issue titled
  `CI: the macOS floor run is red`. (R21)

**The release check**

- [ ] `.claude/shirabe-extensions/release.md` lists the floor check under
  `## Release checks`, and the prose section telling the releaser to
  dispatch and watch the run by hand is gone. (R22)
- [ ] The check's test suite, run against recorded API answers, shows each
  of these:
  - exit 0 with no dispatch when the commit has a complete green reading,
    including one from a run the watchdog started (R3, R23);
  - reuse of a run in flight for the commit, and a dispatch when there is
    none (R23);
  - a wait that continues through a retry to the final outcome (R23);
  - a non-zero exit other than 5 on a final outcome with a failed suite,
    with the confirmation unset and set, and also when other suites are
    unread (R24);
  - exit 5 with a final `confirm:` line naming the unread suites on an
    incomplete outcome with no failed suite, and exit 0 on the same outcome
    when the confirmation variable holds the offered value (R25);
  - a non-zero exit other than 5, with no dispatch and no wait, when an open
    issue labelled `blocks-release` was opened by the floor (R26);
  - exit as for an incomplete outcome when the run has no final outcome
    after 8 hours, and a stop with no dispatch when the commit's reading is
    complete red (R23);
  - under `RELEASE_DRY_RUN`, no dispatch, no wait, and output naming the
    commit and the right state in one case per state in R27, including a
    run in flight after an earlier incomplete one (R27).
- [ ] The check reads its confirmation only from the `RELEASE_CONFIRMED_*`
  variable it names in its `confirm:` line, and the release extension file
  tells no session to set it. (R25)
- [ ] The first release cut after the work lands shows, in its record, the
  check's output naming the floor run it waited on or reused. (R22, R33)
- [ ] The check's test counts the API requests made for a simulated
  93-minute wait and the count is 150 or fewer. (R29)

**Constraints**

- [ ] `scripts/check-ci-layout.sh` passes on the branch, and the design's
  exceptions section matches the guard's exception lists in the diff. (R30)
- [ ] The diff touches none of the four paths named in R31. (R31)
- [ ] Every job the work adds declares a GitHub-hosted `runs-on`. (R32)
- [ ] *(observed)* The week's record states, per day, the macOS
  runner-minutes and acquisitions of three groups: first attempts of
  automatic main starts, retries, and release-commit runs. The first group
  is at or under 808 minutes and 80 acquisitions on every day. (R28)
- [ ] The plan states the expected macOS runner-minutes and acquisitions a
  day for each of the three groups and their total. (R28)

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
  its own schedule fires.
- macOS runs in other repositories. niwa's push-to-main macOS leg has the
  same gaps (nothing reports a red or unplaced run, and no release gate);
  the design notes them as follow-up.

## Known Limitations

- Retrying can't create capacity. On an afternoon when the hosted pool
  places no macOS jobs for hours, the run stays incomplete and the reading
  of main waits for the next automatic start. R17 bounds how long that stays
  silent.
- The 12-hour bound is on a run starting, not on the issue. The issue
  follows at the run's final outcome: 67 to 77 minutes later for a run that
  loses no jobs, and up to about 6 hours later when both retries are used.
  The start itself can take up to the 6-hour interval while merges keep
  arriving, and longer in a quiet period, when the next check comes from a
  schedule that GitHub may fire late (F5). Several commits can share a
  suspect range.
- A job that loses its runner part-way and is recorded by GitHub as a
  failure is classified `failed`, since nothing in the job's record tells it
  from a failing test. It gets a suite issue that closes on the next pass.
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
- **Retry twice, 30 to 60 minutes apart.** An immediate retry lost the same
  jobs within 15 to 31 minutes (F4), and losses cluster in a six-hour window
  (F5). A floor run drains in 67 to 77 minutes as measured, so three
  attempts with two waits of up to 60 minutes end in about 351 minutes,
  inside the 6-hour interval between automatic starts. Attempts that run to
  the 90-minute ceiling would overrun it by half an hour, which R12's
  in-flight condition absorbs: no new start is made for that commit.
- **Six hours between automatic starts.** Four runs a day bound the cost at
  four times today's (R28). A start on every merge would exceed the five
  macOS slots on a busy day.
- **A failing suite can't be confirmed past; an incomplete reading can.** A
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
- **A run with a failed suite is not retried (R5).** GitHub re-runs several
  jobs in one attempt only through its "failed jobs" call, which would also
  re-run the suite that failed, and R6 forbids that. Such a run is rare: no
  suite failed for a platform reason in the 90 days measured. The failed
  suite is reported and blocks a release, and the next run on main reads the
  rest.
- **A whole-run cancellation is not retried (R5).** A person who cancels a
  run means it, and a displaced run is replaced through R11 by a run on
  main's newer head, which is the commit worth reading.
