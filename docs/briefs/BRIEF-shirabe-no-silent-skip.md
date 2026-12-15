---
schema: brief/v1
status: Draft
problem: |
  A green run of shirabe's tests can mean "checked and fine" or "checked
  nothing", and a reader can't tell which. A suite that skipped itself, an
  eval run that executed no case, and a skill whose every eval case is refused
  all report a pass, and a case disabled inside a suite is counted nowhere.
outcome: |
  Whoever reads a green run can trust that something ran. A skipped suite, an
  empty eval run and a skill with no runnable case never read as a pass, and a
  disabled case shows in the summary with the issue it waits on, turning the
  run red once that issue closes.
---

## Status

Draft

## Problem Statement

shirabe's maintainers and reviewers decide whether a change is safe by reading
test results: the CI checks on a pull request, the summary table the suite
runner writes, the exit code of the eval runner, and the per-skill count the
evals-exist check prints. Each of those can report success when nothing was
checked, and none of them says so.

The shared suite runner, which every CI suite list and the per-skill gate go
through, counts a suite as passed when it exits 0. Over a hundred suites guard
themselves with a line like `command -v jq || { echo "SKIP: jq not on PATH";
exit 0; }`, so a runner image that lost a tool turns those suites into silent
passes. The coordinate skill's own runner already fails such a suite; the
shared one doesn't, and `check-handoff.sh` treats a SKIP line as not passing
without a test that pins it (shirabe#1822).

The eval runner has the same shape at a larger scale. Of the 745 cases in the
skills' `evals.json` files, 719 are model-graded cases the runner lists as
refused and never runs, and ten skills have no script-graded case at all.
`scripts/run-evals.sh brief` prints nineteen refused lines, then `script
cases: 0 of 0 passed`, and exits 0. The evals-exist check counts those
nineteen cases as the skill's coverage. The history here is long: a scheduled
eval run on `main` reported success for weeks while grading nothing
(shirabe#214), a quota-exhausted run left no trace an exit code could see
(shirabe#258), some model-graded expectations could never pass as written
(shirabe#202, shirabe#327), and the grader's model depended on the host
(shirabe#2561).

Finally, a case disabled inside a suite is invisible. Case 15 of the
coordinate successor-handover engine suite is disabled while
shirabe#2546, a real race in the coordinator's reconcile pass, stays open. The
suite prints a lower-case "skip" line that no runner counts, so the summary
shows a clean pass, and nothing will notice when #2546 is fixed and the case
could run again. A disabled case can outlive its reason indefinitely.

The cost isn't hypothetical. Every one of these turns a broken check into a
green one, and a reviewer who trusts green merges on it.

## User Outcome

A reviewer looking at a pull request's checks can take a green result at its
word: if a suite didn't run, or an eval run executed nothing, the result says
so in a way that isn't green. They don't need to open logs to find out whether
"passed" meant anything.

A maintainer running the eval tooling for one skill or for all of them learns
plainly how many cases ran, and a skill whose only cases are descriptions that
never execute is no longer reported as covered. The model-graded cases stop
posing as tests without the behaviour they describe being lost.

Someone who disables a case inside a suite has a sanctioned way to do it that
keeps the case on the books: the runner's summary shows how many cases are
disabled and which issue each one waits on, and when that issue closes the run
fails and points at the case to turn back on.

## User Journeys

### A contributor's pull request runs on a runner missing a tool

A contributor opens a pull request; CI runs the suites through the shared
runner on an image where one tool a suite depends on has gone missing. Today
that suite prints its skip line, exits 0 and shows as passed in the summary
table. With this feature the row reads skipped or failed, the job doesn't
report success, and the reviewer sees which suite didn't run and why.

### A maintainer checks a skill's evals before a release

A maintainer runs the eval runner for one skill, or the release's eval check
runs it for every skill. For a skill like `brief`, every case is model-graded
and refused. Today the run says `0 of 0 passed` and exits 0, and the
evals-exist check lists the skill as having nineteen evals. With this feature
the run states that no case ran, and neither the runner nor the evals-exist
check counts the skill as covered by cases that never execute.

### A coordinate maintainer reads the coordinate suites' summary

A maintainer reviewing a coordinate change reads the summary of the coordinate
engine suites. Today it shows every suite passed, with no mention that case 15
is disabled. With this feature the summary shows one disabled case naming
shirabe#2546, so the gap is in view on every run.

### The issue a disabled case waits on gets fixed

A contributor to the coordinate skill fixes the reconcile-pass race and closes
shirabe#2546. Today the disabled case stays disabled forever because nothing
connects it to the issue. With this feature the next CI run of the suite
fails, naming the case and the closed issue, so the contributor or the
maintainer reviewing their next change re-enables the case or records why it
stays off.

## Scope Boundary

**In scope:**

- How the shared suite runner reports a suite that skipped itself, in CI and
  on a developer's host.
- How the eval runner reports a run that executed no case, and how the
  evals-exist check treats a skill with no runnable case.
- What becomes of the model-graded cases the eval runner refuses.
- A sanctioned form for disabling a single case inside a suite, its count and
  issue in the runner's summary, and a failure when that issue is closed.
- The existing test gaps that let a skip read as a pass: the hand-off check's
  unpinned skip handling (shirabe#1822) and the teardown suite's assertion
  that can't fail (the third item of shirabe#1626).
- The eval-tooling defects behind false greens: the grader's model following
  the host (shirabe#2561), and the eval-harness issues shirabe#214, #202, #258
  and #327, to the extent that each still applies once graded cases no longer
  run.

**Out of scope:**

- Fixing the reconcile-pass race (shirabe#2546) or re-enabling the case it
  disables: that is product work in the coordinate skill, tracked on its own
  issue.
- Any change to what a skill does: its instructions, its references, its
  workflow templates or the shirabe binary a skill calls. This feature changes
  only test runners, eval tooling, tests and CI.
- The validator reporting clean for checks it didn't run: a separate unit of
  work with its own surface.
- Time bounds on suites and session-environment leaks into suites: later
  units.
- The coordinate decision-answer gate (shirabe#1242) and the first two items of
  shirabe#1626: they concern what coordinate's scripts do, not whether a test
  result can be trusted.
- Running model-graded evals again in CI: the project decided they don't run on
  any path, and this feature doesn't reopen that.

## Open Questions

- Whether the refused model-graded cases are deleted, converted to
  script-graded cases or kept as descriptive text that the runner doesn't
  count. The design settles it.
- Whether a suite skip on a developer's host fails the run or is reported
  without failing it. The design settles it.

None of these questions block the brief.
