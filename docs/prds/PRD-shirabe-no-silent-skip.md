---
schema: prd/v1
status: Draft
problem: |
  shirabe's test results can report success when nothing was checked. A suite
  that skipped itself, an eval run that executed no case, and a skill whose
  every eval case is refused all read as a pass, and a case disabled inside a
  suite is counted nowhere, so a reviewer who trusts a green run can merge on
  a check that never ran.
goals: |
  A green run means something ran. Every runner that judges suites reports a
  self-skipped suite as something other than passed and fails CI on it unless
  the skip is declared; the eval runner says when a selection ran no case and
  stops counting descriptions as coverage; and a disabled case is counted in
  the summary with the issue it waits on, failing the run once that issue
  closes.
upstream: docs/briefs/BRIEF-shirabe-no-silent-skip.md
---

# PRD: shirabe-no-silent-skip

## Status

Draft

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

Evals. Of the 745 cases in the skills' `evals.json` files, 719 are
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

- A reviewer can take a green check at its word: a suite that didn't run, or
  an eval selection that executed nothing, shows as something other than a
  pass without anyone opening a log.
- A maintainer running the eval tooling learns how many cases ran, and a skill
  whose only cases are descriptions is reported as uncovered. The
  descriptions stay in the repository.
- Someone who disables a case inside a suite has one sanctioned way to do it.
  The summary counts it with the issue it waits on, and the run fails when
  that issue closes.

## User Stories

- As a reviewer of a contributor's pull request whose CI ran on an image
  missing a tool a suite needs, I want that suite's row to read skipped and
  the job to fail, so that I see which suite didn't run and why instead of a
  green check.
- As a developer running suites on my own machine without koto installed, I
  want the suites that skipped to show as skipped in the summary without the
  run failing, so that I can work on a change that doesn't need koto and
  still see what didn't run.
- As a maintainer checking a skill's evals before a release, I want a run for
  `brief` to say that no case ran and exit non-zero, and the release's
  all-skills check to name every uncovered skill, so that nobody reads
  "0 of 0 passed" as coverage.
- As a coordinate maintainer reading the coordinate suites' summary, I want it
  to show one disabled case naming shirabe#2546, so that the gap is in view on
  every run.
- As the contributor who fixes the reconcile-pass race and closes
  shirabe#2546, I want the next CI run to fail naming the disabled case and
  the closed issue, so that I or the reviewer of my next change re-enables
  the case or records why it stays off.

## Requirements

### Functional

**Suites that skip themselves**

- **R1. A whole-suite skip is a signal, not a line of prose.** A suite that
  decides not to run its cases says so in one machine-readable way that every
  launcher can recognise and that a per-case skip line never matches. The
  signal carries a one-line reason. Its form (a reserved line, a reserved exit
  code, or both) is settled in the design.
- **R2. Every existing whole-suite skip uses the signal.** Every suite under
  `scripts/` and `skills/` that today exits 0 after deciding not to run its
  cases emits the R1 signal instead, including the forms that never print
  SKIP (the "koto is not installed; skipped" engine suite, the load suite's
  zero-case pass, and the Python unittest skip in the ablation tests). A
  per-case skip line stays as it is and never counts as a whole-suite skip.
- **R3. All four launchers report it.** The shared suite engine (and so
  `run-suites.sh` and every CI suite list), `check-skill.sh`'s suite step for
  every skill, `check-bash-floor.sh`, and coordinate's `run-tests.sh` report a
  suite that gave the R1 signal with a result word that is neither `passed`
  nor the word the engine already uses for a suite it didn't select. The
  summary table shows that word and the suite's reason.
- **R4. CI fails on a skip; a developer's host reports it.** When the `CI`
  environment variable is set and non-empty, a skipped suite makes the
  launcher exit non-zero. When `CI` is unset or empty, the launcher reports
  the skip in its summary and its exit code doesn't change because of it.
  Coordinate's `run-tests.sh` keeps the behaviour it has today under this
  same rule.
- **R5. Deliberate CI skips are declared and shown.** A skip that a CI job
  expects by design (for example a bash-floor leg whose image has no koto, or
  a suite that runs only on one job) is declared next to the job's list entry
  or in the suite's own declaration, with a reason. A declared skip doesn't
  fail the job, and it still shows in the summary as skipped with its reason
  and a mark that it was declared. A skip that isn't declared fails the job
  under R4.
- **R6. The hand-off check's skip handling is pinned.** `check-handoff.sh`'s
  test has a case that fails when the branch that reports a skipped route
  suite is removed, independently of the branch that reports a suite with no
  passing case (shirabe#1822).

**Eval runs that run nothing**

- **R7. Descriptions are declared as descriptions.** Each of the 719
  model-graded cases declares that it is a description, not a runnable case.
  Their text stays in the repository unchanged. The shape check rejects a case
  that declares neither a runnable grader nor the description marker, so a new
  case has to choose.
- **R8. The runner names descriptions and doesn't count them.** The eval
  runner lists descriptions under a word other than refused, and they never
  count toward a run's case total, its pass count or its exit code. A case the
  runner refuses for any other reason (an unknown grader, a containment
  refusal) stays a refusal.
- **R9. A selection that ran no case doesn't exit 0.** When `run-evals.sh`
  runs one skill, or a `--scenario` selection, and no case runs, it prints a
  line saying no case ran and exits with a non-zero code of its own, distinct
  from the code for a failing case and from the codes for usage and
  environment errors.
- **R10. An all-skills run names its uncovered skills.** A `--all` run prints
  each skill that ran no case by name on a line of its own, and the run's
  summary record marks each such skill as uncovered. Its exit code is decided
  by its cases as today: an uncovered skill alone doesn't make `--all` exit
  non-zero. The release's eval check prints the uncovered skills next to its
  existing "model-graded cases: not run" line and doesn't stop the release on
  them.
- **R11. The per-skill gate's hand-off step keeps its exit.**
  `check-skill.sh`'s step that runs the hand-off cases touching a skill keeps
  exiting 0 when no case touches it, and prints that none does in place of
  "0 of 0 passed".
- **R12. The evals-exist check counts runnable cases only.** The check counts
  a skill's script-graded cases as its coverage and prints its descriptions
  as a separate number. A skill with no script-graded case is uncovered. The
  check fails when a skill is uncovered and isn't on a committed list of known
  uncovered skills, and fails when a skill on that list has a script-graded
  case, so the list only shrinks. The list starts as the ten skills uncovered
  today: brief, charter, comp, inflight, plan, prd, review-plan, strategy,
  vision and writing-style.
- **R13. The unreachable model-graded path is gone.** The eval runner keeps
  only what can run: the hand-off to the script-case runner, the `--withhold`
  hand-off to the ablation harness, and a `--list` that works without the
  claude CLI. Code, tests and fixtures that serve only the model-graded path
  are removed, and the `--withhold` hand-off behaves exactly as before.

**Disabled cases**

- **R14. One sanctioned marker.** A case disabled inside a suite is marked by
  one machine-readable form that names the case and the issue it waits on, as
  `<owner>/<repo>#<n>` or `#<n>` for this repository. The form is distinct
  from both the whole-suite signal and a per-case skip line. Case 15 of the
  successor-handover engine suite uses it.
- **R15. Disabled cases are counted and shown.** Each launcher in R3 counts
  the disabled-case markers a suite printed and shows, in its summary, the
  number of disabled cases with the case and issue each names. A disabled case
  doesn't fail the suite or the launcher.
- **R16. A closed issue fails the run.** A check that runs in CI on every pull
  request and on every push to `main` finds every disabled-case marker in the
  committed suites, reads each named issue's state from GitHub, and fails when
  any named issue is closed, naming the suite, the case and the issue. It
  fails, naming the marker, when a marker names no issue or one it can't
  parse, and when it can't read an issue's state. The test suites themselves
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
  model-graded harness as live.

## Acceptance Criteria

Each criterion names the requirement it verifies.

- [ ] With `jq` removed from PATH and `CI=true`, a suite that needs `jq` run
  through `run-suites.sh` shows a result other than `passed` in the summary
  table, with its reason, and `run-suites.sh` exits non-zero (R1, R3, R4).
- [ ] The same run with `CI` unset shows the suite as skipped with its reason,
  and `run-suites.sh` exits 0 when every other suite passed (R4).
- [ ] With `jq` removed from PATH and `CI=true`, `check-skill.sh` for a skill
  whose suites have no runner of their own (for example `scope`) reports the
  skipped suite as not passed and exits non-zero (R3, R4).
- [ ] A bash-floor leg run through `check-bash-floor.sh` reports a suite that
  gave the skip signal as skipped, not passed (R3).
- [ ] A suite that prints a per-case `SKIP:` line and then passes its other
  cases is reported as passed by every launcher (R2).
- [ ] The engine suite that today prints "koto is not installed; skipped", the
  load suite's zero-case run on a koto without `--supersede`, and the
  ablation unittest run without koto each give the skip signal, and a launcher
  reports each as skipped (R2).
- [ ] A test fails if any `*_test.sh` or Python test under `scripts/` or
  `skills/` exits 0 after printing a line that starts with `SKIP` and running
  no case without giving the skip signal (R2).
- [ ] A skip declared for a CI job with a reason doesn't fail that job, and
  the summary shows it as skipped, declared, with the reason; the same skip
  without the declaration fails the job (R5).
- [ ] With the skip branch of `check-handoff.sh` removed and the no-passing-case
  branch kept, `check-handoff_test.sh` fails (R6).
- [ ] The shape check rejects an `evals.json` case that declares neither a
  runnable grader nor the description marker, and accepts all 745 committed
  cases (R7).
- [ ] The text of every model-graded case except the added description marker
  is byte-identical before and after the change (R7).
- [ ] `run-evals.sh brief` lists nineteen descriptions under a word other than
  REFUSED, prints a line saying no case ran, and exits with the no-case code,
  which is neither 0, the failing-case code, nor a usage or environment code
  (R8, R9).
- [ ] `run-evals.sh deliver --scenario <a description's name>` prints that no
  case ran and exits with the no-case code (R9).
- [ ] `run-evals.sh deliver` runs its script-graded cases, lists its
  descriptions without counting them, and exits 0 when those cases pass (R8).
- [ ] `run-evals.sh --all` prints each of the ten uncovered skills by name,
  its summary record marks each as uncovered, and it exits 0 when every
  script-graded case passes (R10).
- [ ] The release's eval check, run on the current tree, prints the uncovered
  skills next to "model-graded cases: not run" and doesn't stop on them (R10).
- [ ] `check-skill.sh brief` passes its hand-off step and prints that no case
  touches the skill, not "0 of 0 passed" (R11).
- [ ] `check-evals-exist.sh` on the current tree passes and prints, for each
  skill, its script-graded count and its description count, with the ten
  listed skills marked uncovered (R12).
- [ ] Adding a skill whose `evals.json` holds only descriptions, without
  adding it to the uncovered list, makes `check-evals-exist.sh` fail naming
  the skill (R12).
- [ ] Adding a script-graded case to a skill on the uncovered list, without
  removing the skill from the list, makes `check-evals-exist.sh` fail naming
  the skill (R12).
- [ ] `run-evals.sh --list` exits 0 and lists the skills with evals on a PATH
  with no `claude` command (R13).
- [ ] The ablation hand-off test (`run-evals-unchanged`) passes unchanged, and
  no file in the repository references a model-graded-only function, script
  or fixture that was removed (R13).
- [ ] Coordinate's suites' summary shows one disabled case naming case 15 and
  shirabe#2546, and the suite's result is unchanged by it (R14, R15).
- [ ] A suite that prints two disabled-case markers is shown with a count of
  two and both cases and issues in the summary of the shared runner,
  `check-skill.sh` and `run-tests.sh` (R15).
- [ ] With a stand-in for GitHub that reports shirabe#2546 open, the
  closed-issue check passes; with one that reports it closed, the check fails
  naming the suite, case 15 and the issue (R16).
- [ ] The closed-issue check fails naming the marker when a marker has no
  issue or an unparseable one, and fails when the stand-in for GitHub can't
  answer (R16).
- [ ] The closed-issue check runs in CI on pull requests and on pushes to
  `main`, and no test suite reaches a real `gh` (R16, R19).
- [ ] With the teardown check changed to make a seal call on its read-only
  path, the teardown-pass suite fails, whether or not the stand-in echoes the
  seal word (R17).
- [ ] The change's diff touches no `SKILL.md`, no file under a skill's
  `references/`, no koto template and no source of the shirabe binary (R18).
- [ ] `CLAUDE.md` and `AGENTS.md` describe descriptions, script-graded cases
  and coverage, and contain no instruction that depends on the removed
  model-graded harness (R20).

## Out of Scope

- Fixing the reconcile-pass race (shirabe#2546) or re-enabling the case it
  disables: product work in the coordinate skill, tracked on its own issue.
- Any change to what a skill does: its instructions, references, workflow
  templates or the shirabe binary a skill calls.
- Running model-graded evals again, on any path.
- Writing new script-graded cases so that uncovered skills become covered.
  The uncovered list makes the gap visible; filling it is separate work.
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
  then fails the next pull request or push to `main`, which may belong to
  someone working on something unrelated.
- The closed-issue check depends on GitHub answering. While GitHub can't
  answer, the check fails and blocks merges until it can.
- Ten skills stay uncovered after this change. The feature makes that visible
  rather than fixing it.

## Decisions and Trade-offs

- **Model-graded cases are kept as declared descriptions.** Deleting the 719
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
  that cost; a one-skill run, where the reader asked about that skill, does
  exit non-zero.
- **The evals-exist check uses a shrinking list.** Failing on every uncovered
  skill would block every pull request touching `skills/` until ten skills
  gain cases; reporting only would let new uncovered skills arrive unnoticed.
  The committed list holds today's gap and lets it only shrink.
- **The model-graded harness is removed, not repaired.** Nothing can reach it,
  so fixing the grader's model (shirabe#2561) or quota handling (shirabe#258)
  inside it would be work on dead code. Removing it resolves both and the
  graded half of shirabe#214; the live half of #214, a run that grades nothing
  reporting success, is what R9 and R10 resolve.
- **The closed-issue check runs outside the suites and fails closed.** The
  runners withhold tokens and stub `gh` so suites stay offline, so the check
  lives in its own CI step with its own token. When it can't read an issue it
  fails, because a check that couldn't check isn't a pass.
- **shirabe#202 and shirabe#327 close without text edits.** They reported
  model-graded expectations that couldn't pass and blocked the gate. With the
  cases declared as descriptions that no gate runs, nothing is blocked.
