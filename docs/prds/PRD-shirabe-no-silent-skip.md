---
schema: prd/v1
status: Done
problem: |
  shirabe's test results can report success when nothing was checked. A suite
  that skipped itself, an eval run that executed no case, and a skill whose
  every eval case is refused all read as a pass, and a case disabled inside a
  suite is counted nowhere, so a reviewer who trusts a green run can merge on
  a check that never ran.
goals: |
  A green run means something ran. Every runner that judges suites reports a
  self-skipped suite as something other than passed and fails CI on it unless
  the skip is declared, with the failure naming the declaration that gets an
  agent past it; the eval runner says when a selection ran no case and stops
  counting descriptions as coverage; an uncovered skill is warned about by
  name; and a disabled case is counted in the summary, with the issue it
  waits on named in the log and a warning once that issue closes.
absorbed:
  - docs/briefs/BRIEF-shirabe-no-silent-skip.md
---

# PRD: shirabe-no-silent-skip

## Status

Done

Absorbed [BRIEF-shirabe-no-silent-skip](docs/briefs/BRIEF-shirabe-no-silent-skip.md); carried in Absorbed Brief.

*Changed later (shirabe#3003): an uncovered skill no longer passes with a
warning. It fails `run-evals.sh` (for one skill, a `--scenario` selection or
`--all`), the manual eval workflow, the skill gate and `check-evals-exist.sh`.
A skill whose `evals.json` declares a `script_case_exemption` the runner
accepts is exempt, not uncovered, and passes. The release check still only
lists uncovered skills. `AGENTS.md` has the rule. The rest of this document is
as first agreed: wherever it says an uncovered skill warns or exits 0, in the
goals, R9, R10, R12, their acceptance criteria, the limitations and the
decisions, this note replaces it.*

## Absorbed Brief

The feature exists because a green run of shirabe's tests can mean "checked
and fine" or "checked nothing", and a reader can't tell which. The brief named
the four ways that happens: a suite that skipped itself, an eval run that
executed no case, a skill whose every eval case is refused, and a case
disabled inside a suite that nothing counts. This document's Problem
Statement states each in full, with the launchers, counts and issues behind
it.

The outcome it asked for is that whoever reads a green run can trust that
something ran: a skipped suite, an empty eval run and a skill with no runnable
case never read as a pass, the model-graded cases stop posing as tests without
the behaviour they describe being lost, and a disabled case shows in the
summary with the issue it waits on and turns the run red once that issue
closes. That is this document's Goals, as amended by a later maintainer
decision (Decisions and Trade-offs) that keeps an empty eval run, an
uncovered skill and a closed issue reported but makes each a warning
rather than a failure. Its four journeys (a contributor's pull request on
a runner missing a tool, a maintainer checking a skill's evals before a
release, a coordinate maintainer reading the coordinate suites'
summary, and the contributor who closes the issue a disabled case waits on)
are among the User Stories, which add the developer on their own host, the CI
maintainer declaring a deliberate skip, the agent declaring a skip it judges
expected, and the contributor adding a skill.

Its boundary kept the feature to test runners, eval tooling, tests and CI:
how launchers report a self-skipped suite in CI and on a developer's host,
how the eval runner and the evals-exist check treat a run or a skill with no
runnable case, what becomes of the refused model-graded cases, a sanctioned
marker for a disabled case with its count and closed-issue failure, the
hand-off check's unpinned skip branch (shirabe#1822), the teardown suite's
weak assertion (the third item of shirabe#1626), and the eval-harness issues
shirabe#214, #202, #258, #327 and #2561 as far as each still applies. It left
out fixing shirabe#2546, any change to what a skill does, the validator's
reporting, suite time bounds and environment leaks, shirabe#1242 and the
first two items of shirabe#1626, and running model-graded evals again.
Requirements and Out of Scope carry that boundary.

## Problem Statement

shirabe's maintainers and reviewers decide whether a change is safe by reading
test results: the CI checks on a pull request, the summary table a suite
runner writes, the exit code of the eval runner and the per-skill count the
evals-exist check prints. Each of those can report success when nothing was
checked, and none of them says so.

Suites. About 210 test files guard themselves with a line like `command -v jq
|| { echo "SKIP: jq not on PATH"; exit 0; }`. Four launchers judge suites:
the shared engine in `scripts/lib/suite-run.sh` (behind `scripts/run-suites.sh`
and every CI suite list), the per-skill gate's suite step in
`scripts/check-skill.sh`, the bash-floor legs in `scripts/check-bash-floor.sh`,
and the coordinate skill's `run-tests.sh`. Only the last one fails a suite
that printed a SKIP line. The other three judge by exit code alone, so a
runner image that lost a tool turns those suites into rows that say passed.
Some whole-suite skips don't print SKIP at all (a suite that prints "koto is
not installed; skipped", a load suite that reports "0 passed, 0 failed", and
Python unittest's `OK (skipped=N)`), and about 85 lines that start with
`SKIP:` mark a single case, not the whole suite, so matching the word alone
can't tell the two apart. `check-handoff.sh` treats a SKIP line as not
passing, but its test would still pass with that branch removed
(shirabe#1822).

Evals. Of the 782 cases in the skills' `evals.json` files, 743 are
model-graded cases that carry no `grader` key; the eval runner lists them as
refused and never runs them, and ten skills have no script-graded case at
all. `scripts/run-evals.sh brief` prints nineteen refused lines, then `script
cases: 0 of 0 passed`, and exits 0. The evals-exist check counts those
nineteen cases as the skill's coverage. A scheduled eval run on `main` once
reported success for weeks while grading nothing (shirabe#214). Most of the
eval runner's 2,359 lines are a model-graded path nothing can reach any more;
the defects filed against it (the grader's model following the host,
shirabe#2561; a quota-exhausted run leaving no exit-code trace, shirabe#258)
sit in that dead code, and its reachable remainder makes `run-evals.sh --list`
exit 3 on a host without the claude CLI.

Disabled cases. Case 15 of the coordinate successor-handover engine suite is
disabled while shirabe#2546, a race in the coordinator's reconcile pass, stays
open. The suite prints a lower-case "skip" line, chosen so no runner notices
it; the summary shows a clean pass, and nothing will notice when #2546 closes
and the case could run again.

Every one of these turns a broken check into a green one.

## Goals

- A reviewer can take a green check at its word: a suite that didn't run
  shows as something other than a pass, and an eval selection that executed
  nothing says so, without anyone opening a log.
- A reported problem is never a wall. Every failure this feature adds names
  the route an agent can take past it on its own judgment, leaving a trace
  in the repository, and the gaps it surfaces that don't need a decision
  are warnings.
- A maintainer running the eval tooling learns how many cases ran, and a skill
  whose only cases are descriptions is reported as uncovered. The
  descriptions stay in the repository.
- Someone who disables a case inside a suite has one sanctioned way to do it.
  The summary counts it, the log names it with the issue it waits on, and CI
  warns, naming the case and the issue, once that issue closes.

## User Stories

- As a reviewer of a contributor's pull request whose CI ran on an image
  missing a tool a suite needs, I want that suite's row to read
  `self-skipped` and the job to fail, so that I see which suite didn't run and
  why instead of a green check.
- As a developer running suites on my own machine without koto installed, I
  want the suites that skipped to show as `self-skipped` in the summary
  without the run failing, so that I can work on a change that doesn't need
  koto and still see what didn't run.
- As a CI maintainer whose bash-floor leg has no koto by design, I want to
  declare, with a reason, that the leg's engine suites skip there, so that the
  leg passes while its summary still shows those suites as declared skips.
- As an agent whose CI run fails on an undeclared skip, I want the failure
  message to name the declaration route, so that I can judge the skip
  expected and declare it with a reason myself, leaving that row as the
  trace, without waiting for the owner.
- As a maintainer checking a skill's evals before a release, I want a run for
  `brief` to say clearly that no case ran and why, and the release's
  all-skills check to name every uncovered skill, so that nobody reads
  "0 of 0 passed" as coverage.
- As a contributor adding a new skill with only model-graded cases, I want
  the shape check to make me mark them as descriptions and the evals-exist
  check to warn that the skill is uncovered, naming it, so that a new gap is
  in view and not an accident.
- As a coordinate maintainer reading the coordinate suites' results, I want
  the summary to count the disabled case and the log to name it with
  shirabe#2546, so that the gap is in view on every run.
- As the contributor who fixes the reconcile-pass race and closes
  shirabe#2546, I want the next CI run to warn naming the disabled case and
  the closed issue, so that I or the reviewer of my next change re-enables
  the case or records why it stays off.

## Requirements

### Functional

**Suites that skip themselves**

- **R1. A whole-suite skip is a signal, not a line of prose.** A suite that
  decides not to run its cases says so in one machine-readable way that every
  launcher can recognise. The signal carries a one-line reason. No per-case
  skip line and no disabled-case marker (R14) can match it. Its form (a
  reserved line, a reserved exit code, or both) is settled in the design.
- **R2. Every existing whole-suite skip uses the signal.** Every suite under
  `scripts/` and `skills/` that today exits 0 after deciding not to run its
  cases emits the R1 signal instead, including the forms that never print
  SKIP (the "koto is not installed; skipped" engine suite
  `review-level-rules_engine_test.sh`, the zero-case pass of
  `coordinate-takeover-load_engine_test.sh`, and the Python unittest skip in
  `scripts/ablation/ablation_test.py`). A per-case skip line stays as it is
  and never counts as a whole-suite skip. A static check, whose detection rule
  the design defines, fails on a suite file that has a whole-suite skip path
  without the signal.
- **R3. All four launchers report it.** The shared suite engine (and so
  `run-suites.sh` and every CI suite list), `check-skill.sh`'s suite step for
  every skill, `check-bash-floor.sh`, and coordinate's `run-tests.sh` report a
  suite that gave the R1 signal with the result word `self-skipped`, never
  `passed` and never `skipped`, which the engine keeps for a suite it didn't
  select. The summary each launcher prints shows the word and the suite's
  reason. Coordinate's `run-tests.sh` judges skips by the R1 signal like the
  others, in place of its current match on lines that start with `SKIP`.
- **R4. CI fails on a skip; a developer's host reports it.** When the `CI`
  environment variable is set to any non-empty value, a `self-skipped` suite
  that isn't declared (R5) makes the launcher exit non-zero. When `CI` is
  unset or empty, the launcher reports the skip in its summary and its exit
  code doesn't change because of it. This replaces coordinate's current
  exception, which applies only under `--suite`. The failure message names
  the route past it: add a row to `scripts/ci/declared-skips.tsv` with the
  expected reason and why the skip is expected. A runner started on one
  suite (`run-suites.sh <suite>`, `run-tests.sh --suite <file>`) doesn't
  judge the skip, whatever `CI` holds: it passes the skip signal up as its
  own exit code, and the launcher that started it applies this rule.
- **R5. Deliberate CI skips are declared and shown.** A skip that a CI job
  expects by design (for example a bash-floor leg whose image has no koto, or
  a suite that runs only on one job) is declared in the repository, naming
  the suite, the job or list it applies to, and a reason. The declaration's
  file and syntax are settled in the design; there is one form for all four
  launchers. A declaration with no reason is rejected by the launcher that
  reads it. A declared skip doesn't fail the job, and it shows in the summary
  as `self-skipped (declared)` with its reason. A declared suite that ran
  instead of skipping is reported in the summary as a stale declaration and
  doesn't fail the job. `CLAUDE.md` and `AGENTS.md` describe adding a
  declaration as the agent's own route past a red skip: an agent that judges
  a skip expected declares it, and the row is the trace.
- **R6. The hand-off check's skip handling is pinned.** `check-handoff.sh`'s
  test has a case that fails when the branch that reports a skipped route
  suite is removed, independently of the branch that reports a suite with no
  passing case (shirabe#1822).

**Eval runs that run nothing**

- **R7. Descriptions are declared as descriptions.** Each model-graded case
  declares that it is a description, not a runnable case. There were 743 when
  this was written and 755 when the change landed.
  Their text stays in the repository unchanged. The shape check rejects a case
  that declares neither a runnable grader nor the description marker, so a new
  case has to choose.
- **R8. The runner names descriptions and doesn't count them.** The eval
  runner lists descriptions under a word other than `REFUSED`, and they never
  count toward a run's case total, its pass count or its exit code. A case
  with a missing or unknown grader is still listed as `REFUSED`, and a
  script-graded case the containment rules refuse is still a failed case with
  the rule named. Each affects the exit code as it does today.
- **R9. A selection that ran no case says so.** When `run-evals.sh` runs one
  skill, or a `--scenario` selection, and no case runs, it prints a clear
  line saying no case ran, naming the skill and why (the selection holds only
  descriptions, or no script-graded case), and exits 0. A `--scenario` name
  that no case in the skill has is a usage error, exit 2. An empty run is
  advisory, not a failure:
  the manual eval workflow (`.github/workflows/run-evals.yml`) passes for
  such a skill and shows the line. The evals-exist check still doesn't count
  such a skill as covered (R12). The scheduled eval runner is already
  retired and isn't changed.
- **R10. An all-skills run warns about its uncovered skills.** A `--all` run
  prints a warning naming each skill that ran no case, on a line of its
  own, and the summary JSON the runner writes with `--summary-out` marks
  each such skill as uncovered in a per-skill field. Its exit code is
  decided by its cases as today: an uncovered skill alone doesn't make
  `--all` exit non-zero, and a failing case still does. `scripts/release-eval-check.sh` prints the
  uncovered skills next to its existing "model-graded cases: not run" line
  and doesn't stop the release on them.
- **R11. The per-skill gate's hand-off step keeps its exit.**
  `check-skill.sh`'s step that runs the hand-off cases touching a skill keeps
  exiting 0 when no case touches it, and prints that none does in place of
  "0 of 0 passed".
- **R12. The evals-exist check counts runnable cases only.** The check counts
  a skill's script-graded cases as its coverage and prints that count next to
  the skill's total number of cases. A skill with no script-graded case is
  uncovered. The
  check prints a warning naming each uncovered skill and doesn't fail on it.
  There's no committed list of uncovered skills to keep in step. Ten skills
  are uncovered today: brief, charter, comp, inflight, plan, prd,
  review-plan, strategy, vision and writing-style.
- **R13. The unreachable model-graded path is gone.** The eval runner keeps
  only what can run: the hand-off to the script-case runner, the `--withhold`
  hand-off to the ablation harness, and a `--list` that works without the
  claude CLI. Removed: `run_skill_evals` and every function only it or the
  other unreachable branches call, the `--validate`, `--list-changed` and
  `--prep-only` options, `scripts/lib/classify-eval-session.py`, the session
  transcripts under `scripts/run-evals/fixtures/`, the graded
  `run-evals-summary/v1` branch of `scripts/lib/eval-pass-rates.py`, and the
  tests and CI path entries that serve only those. The `--withhold` hand-off
  behaves exactly as before.

**Disabled cases**

- **R14. One sanctioned marker.** A case disabled inside a suite is marked by
  one machine-readable form that names the case and the issue it waits on, as
  `<owner>/<repo>#<n>` or `#<n>` for this repository; the owner has to be this
  repository's own, which R16's check enforces. The form is distinct
  from both the whole-suite signal and a per-case skip line: neither can be
  counted as a disabled case. Case 15 of the successor-handover engine suite
  uses it.
- **R15. Disabled cases are counted and shown.** Each launcher in R3 counts
  the disabled-case markers a suite printed, shows the number in the suite's
  row of its summary, and prints a log line for each naming the case and the
  issue. A disabled case
  doesn't fail the suite or the launcher. Markers a suite printed before it
  gave the skip signal are still counted.
- **R16. A closed issue is reported.** A check that runs in CI on every pull
  request and on every push to `main` finds every disabled-case marker in the
  committed suites, reads each named issue's state from GitHub with the
  workflow's own read token, and prints a warning for every named issue
  that's closed, naming the stale marker's suite and case and the issue; the
  step still passes. It fails, naming the marker, when a marker names no
  issue, one it can't parse, one that isn't written as a literal or one under
  another owner, and when any lookup of an issue's state
  doesn't succeed. With no markers it passes. The test suites themselves
  stay offline.

**Test gaps**

- **R17. The teardown no-seal assertion is direct.** The teardown-pass suite's
  check that the read-only path wrote nothing asserts that no seal call was
  made, from a record its stand-in keeps of the calls it received, in place
  of matching a bare seal word in the output (the third item of
  shirabe#1626).

### Non-functional

- **R18. Only test tooling changes.** The change touches test runners, eval
  tooling and data (`evals.json`, the shape and exist checks), tests, CI
  configuration and the docs that describe them. It doesn't change any
  skill's `SKILL.md`, references, koto template, or the shirabe binary a skill
  calls.
- **R19. No new tool on a developer's host.** A developer runs the suites with
  the tools they need today. The closed-issue check is the only part that
  needs `gh` and a token, and it gets its token in CI alone.
- **R20. The docs say what counts.** `CLAUDE.md`'s "Skill Evals" section and
  `AGENTS.md`'s eval sections describe descriptions, script-graded cases and
  coverage as they work after this change, and stop describing the removed
  model-graded harness as live. Their test-runner passages describe a
  declaration in `scripts/ci/declared-skips.tsv` as the agent's own route
  past a red skip (R5).

## Acceptance Criteria

Each criterion names the requirement it verifies. Criteria that mention the
skip signal, the disabled-case marker, the declaration or the no-case line
are checked against the form the design settles for each.

Suites:

- [ ] With `jq` removed from PATH and `CI=true`, a suite that needs `jq` run
  from a `run-suites.sh` list shows `self-skipped` in the summary table with
  its reason under it, `run-suites.sh` exits non-zero, and the failure
  message names `scripts/ci/declared-skips.tsv` as the route past it
  (R1, R3, R4).
- [ ] The same run with `CI` unset, and again with `CI=""`, shows the suite as
  `self-skipped` with its reason, and `run-suites.sh` exits 0 when every other
  suite passed (R4).
- [ ] With `jq` removed from PATH and `CI=true`, `check-skill.sh scope`
  reports the skipped suite as `self-skipped` and exits non-zero (R3, R4).
- [ ] A coordinate suite that gives the skip signal is reported
  `self-skipped` by `run-tests.sh`; with `CI=true` a whole run exits
  non-zero, and with `CI` unset it exits 0 when every other suite passed.
  With `--suite` the run passes the signal up as exit 87 either way, and
  `check-skill.sh` applies the rule (R3, R4).
- [ ] A bash-floor leg run through `check-bash-floor.sh` with `CI=true`
  reports an undeclared suite that gave the skip signal as `self-skipped` and
  exits non-zero; with the skip declared for that leg it exits 0 and shows
  `self-skipped (declared)` and the reason (R3, R4, R5).
- [ ] A suite that prints a per-case `SKIP:` line and then passes its other
  cases is reported as `passed` by all four launchers (R2, R3).
- [ ] `review-level-rules_engine_test.sh` and the ablation unittest run
  without koto, and `coordinate-takeover-load_engine_test.sh` on a koto
  without `--supersede`, each give the skip signal, and a launcher reports
  each as `self-skipped` (R2).
- [ ] The R2 static check passes on the committed tree, fails on a fixture
  suite that prints `SKIP: x not on PATH` and exits 0 without the signal,
  passes on a fixture suite that prints a per-case `SKIP:` line and runs its
  other cases, and fails on a fixture Python test that skips its whole class
  without the signal (R2).
- [ ] A skip declared for a CI job with a reason doesn't fail that job, and
  the summary shows `self-skipped (declared)` with the reason; the same skip
  without the declaration fails the job; a declaration with no reason is
  rejected with a message naming it; a declared suite that ran is shown as a
  stale declaration and the job's result is unchanged by it (R5).
- [ ] `CLAUDE.md` and `AGENTS.md` describe adding a row to
  `scripts/ci/declared-skips.tsv`, with the expected reason and why, as the
  agent's route past a red skip (R5, R20).
- [ ] With the skip branch of `check-handoff.sh` removed and the no-passing-case
  branch kept, `check-handoff_test.sh` fails (R6).

Evals:

- [ ] The shape check rejects an `evals.json` case that declares neither a
  runnable grader nor the description marker, and accepts every committed
  case (R7).
- [ ] The text of every model-graded case except the added description marker
  is byte-identical before and after the change (R7).
- [ ] `run-evals.sh brief` lists nineteen descriptions under a word other than
  `REFUSED`, prints a line saying no case ran that names `brief` and says it
  has only descriptions, and exits 0 (R8, R9).
- [ ] `run-evals.sh deliver --scenario <a description's name>` prints that no
  case ran, naming the skill and that the selection holds only descriptions,
  and exits 0; `run-evals.sh <unknown skill>`, and `--scenario` with a name no
  case has, exit 2 (R9).
- [ ] `run-evals.sh deliver` runs its script-graded cases, lists its
  descriptions without counting them in the total or the pass count, and
  exits 0 when those cases pass (R8).
- [ ] A fixture skill with one case whose grader is unknown prints it as
  `REFUSED` and the run's exit code is the one it gets today for that refusal
  (R8).
- [ ] Dispatching the manual eval workflow for `brief` passes the job, and its
  log shows the line saying no case ran (R9).
- [ ] `run-evals.sh --all --summary-out <file>` prints a warning naming each
  of the ten uncovered skills, the file marks each as uncovered and no other
  skill as uncovered, and the run exits 0 when every script-graded case
  passes; with one script-graded case made to fail, it exits non-zero (R10).
- [ ] `scripts/release-eval-check.sh`, run on the current tree, prints the
  ten uncovered skills next to "model-graded cases: not run" and doesn't stop
  on them (R10).
- [ ] `check-skill.sh brief` passes its hand-off step and prints that no case
  touches the skill, not "0 of 0 passed" (R11).
- [ ] `check-evals-exist.sh` on the current tree passes and prints, for each
  skill it requires evals of, its total case count and its script-graded
  count, with a warning naming each of the ten uncovered skills (R12).
- [ ] Adding a skill whose `evals.json` holds only descriptions makes
  `check-evals-exist.sh` print a warning naming the skill as uncovered, and
  the check still passes (R12).
- [ ] Adding a script-graded case to one of the ten uncovered skills removes
  its warning, with no other file to edit (R12).
- [ ] `run-evals.sh --list` exits 0 and lists the skills with evals on a PATH
  with no `claude` command (R13).
- [ ] The ablation hand-off test (`run-evals-unchanged`) passes;
  none of the items R13 names as removed exists in the tree, and `git grep`
  for `run_skill_evals`, `classify-eval-session`, `--list-changed`,
  `--prep-only` and `run-evals-summary/v1` finds no live reference outside
  docs and `scripts/ci/former-filters.tsv`, which record history, and the
  test that pins the removed options as refused (R13).

Disabled cases:

- [ ] Coordinate's suites' summary counts the successor-handover suite's
  disabled markers (two, one for each of case 15's two runs), the log names
  case 15 and shirabe#2546 for each, and the suite's result is unchanged by
  them (R14, R15).
- [ ] A fixture suite that prints two disabled-case markers, one as `#<n>` and
  one as `<owner>/<repo>#<n>`, is shown with a count of two in the summary of
  each of the four launchers, and both cases and issues in its log (R14, R15).
- [ ] A fixture suite that prints per-case `SKIP:` lines and the whole-suite
  signal is shown with zero disabled cases (R14).
- [ ] With a stand-in for GitHub that reports shirabe#2546 open, the
  closed-issue check passes with no warning; with one that reports it
  closed, the check prints a warning naming the suite, case 15 and the issue,
  and passes (R16).
- [ ] With two markers naming two closed issues, one in another repository of
  the same owner, the closed-issue check warns naming both and passes; with
  no markers in the
  tree it passes (R16).
- [ ] The closed-issue check fails naming the marker when a marker has no
  issue, an unparseable one, a computed one or another owner's, and fails
  when the stand-in for GitHub returns an error for a lookup (R16).
- [ ] The closed-issue check runs in CI on pull requests and on pushes to
  `main` (R16).

Test gaps, scope and docs:

- [ ] With the teardown check changed to make a seal call on its read-only
  path, the teardown-pass suite fails, whether or not the stand-in echoes the
  seal word (R17).
- [ ] The change's diff touches no `SKILL.md`, no file under a skill's
  `references/`, no koto template and no source of the shirabe binary (R18).
- [ ] Every suite in the CI lists runs on a PATH with no `gh` and no
  `GH_TOKEN` or `GITHUB_TOKEN` set without reaching GitHub (R16, R19).
- [ ] `CLAUDE.md`'s "Skill Evals" section and `AGENTS.md` use the words
  "description", "script-graded" and "uncovered" for the states this change
  defines, and neither file contains `grading.json`, `benchmark.json`,
  `with_skill/` or `EVAL_MODEL` (R20).

## Out of Scope

- Fixing the reconcile-pass race (shirabe#2546) or re-enabling the case it
  disables: product work in the coordinate skill, tracked on its own issue.
- Any change to what a skill does: its instructions, references, workflow
  templates or the shirabe binary a skill calls.
- Running model-graded evals again, on any path.
- Writing new script-graded cases so that uncovered skills become covered.
  The uncovered warnings make the gap visible; filling it is separate work.
- Counting or reporting per-case skip lines that carry no issue (for example
  "koto not on PATH -- the engine cases did not run").
- The validator reporting clean for checks it didn't run, time bounds on
  suites, and session-environment leaks into suites.
- The coordinate decision-answer gate (shirabe#1242) and the first two items
  of shirabe#1626, which concern what coordinate's scripts do.
- Editing the text of the two work-on descriptions behind shirabe#202 and
  the one behind shirabe#327. No gate grades them, so they no longer block
  anything.

## Known Limitations

- A per-case skip still reads as part of a pass. A suite whose engine cases
  all skip but whose other cases pass reports passed; only whole-suite skips
  and issue-backed disabled cases are surfaced.
- An issue can close without any change to the suite. The closed-issue check
  then warns on the next pull request or push to `main`, which may belong to
  someone working on something unrelated, and the warning stays until
  someone re-enables the case or changes the marker.
- The closed-issue check depends on GitHub answering. While GitHub can't
  answer, the check fails and blocks merges until it can. A marker that names
  an issue in a private repository the workflow's token can't read fails the
  same way, so markers name issues in public repositories.
- The four launchers' result words change for skipped suites, so anything
  outside shirabe that parses their summary tables for `passed` sees a new
  word.
- Ten skills stay uncovered after this change. The feature makes that visible
  rather than fixing it, and since an uncovered skill is a warning, a new one
  can merge with only the warning to show for it.

## Decisions and Trade-offs

- **Model-graded cases are kept as declared descriptions.** Deleting the 743
  cases would remove the only written account of what those skills promise
  and break the evals-exist check for ten skills; converting them all isn't
  feasible, since most grade agent prose with no deterministic equivalent.
  Keeping them as descriptions matches the project's accepted decision that
  graded cases stay in `evals.json` as descriptions and never run, and the
  brief's requirement that the behaviour they describe isn't lost.
- **A skip fails CI and is reported locally.** Failing locally too would block
  developers who don't install every tool from running unrelated suites;
  reporting only, everywhere, would leave CI green on a broken image. The
  coordinate runner already draws the line at the `CI` variable, so the shared
  launchers follow it.
- **Deliberate CI skips are declared, not exempted by pattern.** The
  bash-floor legs and a few CI-only suites skip by design. A visible
  declaration keeps them from failing their jobs while still showing them,
  where a silent exemption would recreate the problem this feature removes.
- **An all-skills eval run doesn't fail on uncovered skills.** Ten skills are
  uncovered today and would block every release if `--all` failed on them.
  Naming them in the output and the summary record gives the signal without
  that cost.
- **A red check is never a wall (maintainer decision).** Agents have to be
  able to proceed past a reported problem on their own judgment, leaving a
  trace, without needing the owner, and the tooling must not grow gates with
  no route around them. A skip or a newly surfaced gap is still reported,
  not hidden. So an undeclared self-skip still fails CI, but the failure
  names the route past it (a declaration row with its reason, which is the
  trace), and the docs describe that route as the agent's own. An eval run
  that executed no case, an uncovered skill and a disabled case whose issue
  has closed are warnings that name what they found, not failures. This
  replaced an earlier version in which a one-skill run with no case exited
  non-zero and the evals-exist check failed on any uncovered skill missing
  from a committed, shrinking list (or listed while covered); that list is
  dropped.
- **The model-graded harness is removed, not repaired.** Nothing can reach it,
  so fixing the grader's model (shirabe#2561) or quota handling (shirabe#258)
  inside it would be work on dead code. Removing it resolves both and the
  graded half of shirabe#214; the live half of #214, a run that grades nothing
  reporting success, is what R9 and R10 resolve.
- **The closed-issue check runs outside the suites and fails closed.** The
  runners withhold tokens and stub `gh` so suites stay offline, so the check
  lives in its own CI step with its own token. When it can't read an issue it
  fails, because a check that couldn't check isn't a pass. A closed issue it
  did read is a warning, per the decision above.
- **shirabe#202 and shirabe#327 close without text edits.** They reported
  model-graded expectations that couldn't pass and blocked the gate. With the
  cases declared as descriptions that no gate runs, nothing is blocked.
