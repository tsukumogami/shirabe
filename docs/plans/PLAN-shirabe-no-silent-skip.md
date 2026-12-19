---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: intent
split_rationale: |
  Incremental Value. Three units each stop one kind of false pass on their
  own: the skip-signal group makes a self-skipped suite fail CI instead of
  passing, the disabled-cases group makes a disabled case visible and warns
  once its issue closes, and the eval-coverage group makes an empty eval
  selection say so and coverage count only cases that run. Each is reviewable and useful
  if the others never land, and the skip-signal migration alone touches
  about 212 files, which keeps it apart from the evals.json edits.
tracking_level: none
upstream: docs/designs/DESIGN-shirabe-no-silent-skip.md
milestone: "shirabe-no-silent-skip"
issue_count: 6
---

# PLAN: shirabe-no-silent-skip

## Status

Active

## Scope Summary

Make a self-skipped suite, an eval run that ran no case and an unrun eval
case impossible to read as a pass, and count disabled cases and warn when
their issue closes, by changing shirabe's test runners, eval tooling, tests,
CI and their docs only. No skill's SKILL.md, references, koto template or
the shirabe binary changes.

By maintainer decision, a red check must not be a wall: an agent has to be
able to proceed past a reported problem on its own judgment, leaving a
trace, without needing the owner, and the tooling doesn't grow gates with
no route around them. A skip or a newly surfaced gap is still reported,
not hidden. So an undeclared self-skip under `CI` still fails, with a
message naming the declaration that gets past it, while an eval run that
executed no case, an uncovered skill and a disabled case whose issue has
closed are warnings.

The work resolves #214, #202, #327, #258, #2561 and #1822, and item 3 of
#1626; the pull requests close the ones they resolve. #1242 and items 1 and 2
of #1626 are outside this plan's scope, and fixing the race in #2546 is out
of scope too: case 15 is disabled against it, not fixed.

## Decomposition Strategy

**Horizontal.** The design changes existing test tooling in phases with
stable interfaces between them (exit 87 with a `SUITE-SKIPPED:` line, the
result words `self-skipped` and `self-skipped (declared)`, the `DISABLED`
marker, the `description` grader and the no-case line), so each issue
builds one part fully. There is no new end-to-end flow to skeleton.

The issues follow the design's implementation phases. In the skip-signal
group the launchers land before the migration, so a migrated suite can only
read as failed, never as passed; issues 2 and 3 land in the same pull
request. The disabled-cases group builds on the launchers' counting and the
static rule. The eval-coverage group is independent of both. The docs
changes in CLAUDE.md and AGENTS.md ride with the issue whose behaviour they
describe: issue 3 for skips and declarations, issue 4 for the disabled
marker, issue 6 for the eval vocabulary.

## Issue Outlines

### Issue 1: test(handoff): pin the skip branch and the teardown read-only path

**Repo**: tsukumogami/shirabe

**Group**: skip-signal

**Goal**: Make `scripts/check-handoff_test.sh` fail when the skip branch of `scripts/check-handoff.sh` is removed (shirabe#1822), and make `skills/coordinate/scripts/teardown-pass_test.sh` assert from its coord-log stand-in's call record that the read-only `check` path made no seal call (third item of shirabe#1626).

**Acceptance Criteria**:
- [ ] `scripts/check-handoff_test.sh` has a case, in the "route suites that check nothing" block next to the existing SKIP case, whose `stub_suite` route suite prints a `SKIP:` line and `Results: 1 passed, 0 failed` and exits 0, and which expects the check to fail with the skip reason (a needle containing `skipped: SKIP:`).
- [ ] With the `elif grep -q '^SKIP' "$out.plain"` branch removed from `scripts/check-handoff.sh` and the no-passing-case branch kept, `bash scripts/check-handoff_test.sh` exits non-zero, and the new case is the one that fails.
- [ ] With `scripts/check-handoff.sh` unchanged, `bash scripts/check-handoff_test.sh` passes, including the existing "a route suite that SKIPs and exits 0" and "a route suite that passes no case" cases.
- [ ] The `P3` coord-log stand-in in `skills/coordinate/scripts/teardown-pass_test.sh` appends one line per call (its subcommand and arguments) to a record file under `$C3`, keeps echoing the `--token` value as before, and `setup_confirm` resets that record for each case.
- [ ] `wrote_nothing` asserts from that record that no `seal` call was made, in place of (or in addition to) grepping `$KOUT` for `teardown-confirmed`/`teardown-incomplete`, and still asserts no context detail was stored.
- [ ] With `teardown-pass.sh`'s `check` path changed to call `"$DC_COORD_LOG" seal ...`, the teardown-pass suite fails both when the stand-in echoes the seal word and when it is changed to echo nothing.
- [ ] With `teardown-pass.sh` unchanged, `bash skills/coordinate/scripts/teardown-pass_test.sh` passes, and the confirm cases that do seal still pass.
- [ ] The diff touches only the two test files; no `SKILL.md`, no file under a skill's `references/`, no koto template, and neither `check-handoff.sh` nor `teardown-pass.sh`.
- [ ] Both suites still run under macOS bash 3.2 and offline (no `gh`, no token).

**Dependencies**: None

### Issue 2: feat(suite-run): report self-skipped suites in all four launchers

**Repo**: tsukumogami/shirabe

**Group**: skip-signal

**Goal**: Teach all four suite launchers to recognise a suite that skipped itself (exit 87 with a `SUITE-SKIPPED:` reason), report it as `self-skipped` or `self-skipped (declared)`, fail an undeclared skip under a non-empty `CI`, count `DISABLED` lines, and pass 87 up from single-suite runs, all through shared functions.

**Acceptance Criteria**:
`scripts/lib/suite-skip.sh` (new):

- [ ] Defines a constant for the skip code, 87, which is the only place the literal appears in shell code outside the verdict function and the launchers' own tests.
- [ ] `suite_skip "<reason>"` prints exactly one plain line `SUITE-SKIPPED: <reason>` and exits 87.
- [ ] `suite_skip` refuses (exits non-zero, not 87, with a message on stderr) when called with an empty reason or inside a subshell (`BASH_SUBSHELL` non-zero).
- [ ] `suite_skip_verdict <rc> <log>`: any `rc` other than 87 keeps today's meaning (0 passed, non-zero failed); on 87 it takes the last `SUITE-SKIPPED: ` line of the log after stripping ANSI colour codes, and yields `self-skipped` with that reason, or `failed` when no such line exists.
- [ ] `scripts/lib/koto-test-guard.sh` sources `suite-skip.sh`, so suites that already source the guard get `suite_skip` with no further edit.
- [ ] Works under bash 3.2 (`/bin/bash` on macOS) and bash 5.

`scripts/lib/suite-run.sh` (shared engine):

- [ ] `_sr_finish` calls `suite_skip_verdict` before its non-zero branch, so an exit 87 with a reason line is recorded as `self-skipped`, and an 87 without one as `failed`.
- [ ] `suite_run_declared <scope> <suite> <reason>` succeeds only when a row of `scripts/ci/declared-skips.tsv` matches the scope and suite and the printed reason starts with the row's expected reason; a declared suite that skips for a different reason is undeclared.
- [ ] A table row with an empty field, a column count other than four, or a scope that names no existing list (and isn't `check-skill:<skill>`) makes the launcher exit 2 with the offending row named.
- [ ] `suite_run_skip_policy` applies the `CI` rule: with `CI` set and non-empty, an undeclared `self-skipped` suite fails the run (launcher exits 1, as for a failed suite); with `CI` unset or empty it is reported and doesn't fail. A declared skip is reported as `self-skipped (declared)` and never fails.
- [ ] After the run, each declaration in the launcher's scope whose suite ran (didn't self-skip) gets a `stale declaration: <scope> <suite>` line; stale lines never change the result.
- [ ] `suite_run_disabled <log>` prints `<case-id>\t<issue-ref>` for each `^DISABLED <case-id>: <issue-ref> <reason>` line, counted whatever the suite's result (markers printed before a skip still count).
- [ ] The summary table gains the result words `self-skipped` and `self-skipped (declared)` (alongside `passed`, `failed`, `skipped`, `not run`), a `disabled` column, and a block of `stale declaration:` lines.
- [ ] Reasons and marker text are cleaned before they reach a summary or an `::error` annotation: control characters dropped, a leading `::` removed, Markdown table pipes escaped, text cut at 200 characters. A test feeds a reason containing `::error::`, a `|`, an escape sequence and 300 characters and checks the output.
- [ ] A fixture log that prints `SUITE-SKIPPED: x` from a suite that exits 0 still reads `passed`; one that exits 1 still reads `failed`.

`scripts/ci/declared-skips.tsv` (new):

- [ ] Committed with a header documenting the four tab-separated columns `<scope>\t<suite>\t<expected-reason>\t<why>` (scope: a CI list path, a bash-floor list path, or `check-skill:<skill>`; suite: the entry name for CI lists, the suite path otherwise) and no rows.

Launchers:

- [ ] `scripts/run-suites.sh`: uses the list path as the scope; in the suite form (`run-suites.sh <suite>`), exits 87 when its single suite self-skipped and nothing failed.
- [ ] `skills/coordinate/scripts/run-tests.sh`: the `^SKIP` grep in `after_suite` is removed in favour of the shared verdict and policy; `--suite <file>` exits 87 when that suite self-skipped and nothing failed. The existing "reported, not failed outside CI" behaviour for `--suite` is preserved by the shared `CI` rule rather than a local exception.
- [ ] `scripts/check-skill.sh` step 4: a nested runner or suite exiting 87 (including coordinate's `run-tests.sh --suite` and work-on's runner) reads as `self-skipped`; prints a `skip:` line naming the suite and reason, shows a `self-skipped` row in its table, uses `check-skill:<skill>` as the declaration scope, and fails an undeclared skip under non-empty `CI`.
- [ ] `check-skill.sh`'s `SHIRABE_SUITE_SUMMARY` JSON gains a `self_skipped` list, every selected suite still in exactly one list; its readers (`skills/work-on/scripts/run-verification.sh`, `verification-route.sh`, `check-verification.sh`, `verification-eligibility.sh`, and any reader under `skills/execute/`) accept the key, with their tests updated.
- [ ] `scripts/check-bash-floor.sh`: `run_harnesses` records `rc=$?` per harness and keeps each harness's output with stderr merged, on both the Docker and `/bin/bash` legs, and applies the shared verdict, declaration (bash-floor list path as scope) and `CI` policy to it.
- [ ] All four launchers count and show `DISABLED` lines through `suite_run_disabled`.

Tests:

- [ ] `scripts/lib/suite-run_test.sh` covers: verdict for 0, 1, 87 with reason, 87 without reason, 87 with a coloured reason line and with several `SUITE-SKIPPED:` lines (last wins); `suite_skip` refusals (empty reason, subshell); declared match, declared with a different reason, malformed rows (exit 2); `CI` unset, empty and non-empty; stale declarations; disabled counting on a passed, failed and self-skipped suite; text cleaning.
- [ ] `scripts/run-suites_test.sh`, `scripts/check-skill_test.sh`, `scripts/check-bash-floor_test.sh` and coordinate's runner test each cover an undeclared self-skip passing locally and failing under `CI=true`, a declared one passing under `CI=true` as `self-skipped (declared)`, and (where a single-suite form exists) the 87 pass-through.
- [ ] Each new behaviour test fails when the code it covers is reverted (for example, removing the 87 branch from `_sr_finish` makes a self-skip read as `failed`, not `passed`, and the test catches it).
- [ ] Existing CI lists produce the same results as before this change.
- [ ] `scripts/check-skill.sh --changed` passes for every skill whose scripts this issue touches.

Downstream deliverables:

- [ ] Must deliver: `scripts/lib/suite-skip.sh` with `suite_skip`, `suite_skip_verdict` and the 87 constant, sourced by `koto-test-guard.sh`, and the `declared-skips.tsv` format and reader that exits 2 on malformed rows (required by Issue 3, which migrates every whole-suite skip onto `suite_skip` and adds declaration rows).
- [ ] Must deliver: `suite_run_disabled` in `suite-run.sh`, the `disabled` column in every launcher's summary, and the shared text cleaning applied to marker text (required by Issue 4, which adds `case_disabled` and relies on launchers counting its output).

**Dependencies**: None

### Issue 3: refactor(tests): move every whole-suite skip onto suite_skip and guard it statically

**Repo**: tsukumogami/shirabe

**Group**: skip-signal

**Goal**: Move every whole-suite skip in shirabe onto `suite_skip` (exit 87 with a `SUITE-SKIPPED:` reason), guard that statically with a new `scripts/check-whole-suite-skip.sh`, reorder chained CI list entries so a suite that can skip comes last, and declare the skips CI expects.

**Acceptance Criteria**:
Migration:

- [ ] The suite migration is mechanical: in each migrated suite only the skip signal changes (the old print-and-exit becomes `suite_skip "<reason>"`, plus the source line it needs), with no reformatting, no timing or timeout change, and no environment change.
- [ ] No `*_test.sh`, `*_engine_test.sh` or testdata library in the tree ends a whole suite with a `SKIP`/`skipped` print followed by `exit 0` or a bare `exit`; each such site calls `suite_skip "<reason>"` instead (`git grep` for the old pattern returns only per-case skips and allowlisted runner-test fixtures).
- [ ] Every file that calls `suite_skip` sources `scripts/lib/suite-skip.sh`, directly or through `scripts/lib/koto-test-guard.sh` (which sources it); files that don't source `koto-test-guard.sh` gain an explicit source line.
- [ ] No `suite_skip` call sits inside `( )`, `$( )` or a pipeline.
- [ ] `review-level-rules_engine_test.sh` and `coordinate-takeover-load_engine_test.sh` exit 87 with a `SUITE-SKIPPED:` reason when their preconditions are missing, instead of passing with zero cases run.
- [ ] "Rest of suite" sites that already ran cases now emit a per-case skip and let the suite finish with its real result; sites that ran nothing call `suite_skip`.
- [ ] The two helper functions that exit on skip call `suite_skip` (so the exit happens in the suite's own shell, not a subshell).
- [ ] `scripts/ci/pinned-koto.sh` and `scripts/ci/floor-koto.sh` call `suite_skip` on a koto mismatch, and their 87 reaches the launcher through the `exec "$@"` / pipefail path; `scripts/ci/floor-koto_test.sh` (and any pinned-koto test) asserts exit 87 and the `SUITE-SKIPPED:` line.
- [ ] `skills/coordinate/scripts/testdata/coordinate-engine-lib.sh` calls `suite_skip`, and its callers exit 87 through it.
- [ ] `scripts/ablation/ablation_test.py` exits 87 with a `SUITE-SKIPPED: <reason>` line when every test that ran was skipped (koto absent), through a Python shim whose 87 constant a test keeps equal to the one in `suite-skip.sh`; with koto present it exits with unittest's normal code.
- [ ] Running a sample of migrated suites with their precondition removed (for example koto off PATH) through `scripts/run-suites.sh` reports `self-skipped` with the reason, and through `skills/coordinate/scripts/run-tests.sh --suite` and `scripts/check-skill.sh` reports the same.

Static rule:

- [ ] `scripts/check-whole-suite-skip.sh` exists, modelled on `scripts/check-koto-test-guard.sh` (skips comments, quoted strings and heredocs), runs under the bash 3.2 floor, and exits non-zero naming file and line for each of:
  - a `SKIP` or `skipped` print followed within three lines by `exit 0` or a bare `exit`;
  - a literal `87` exit or `SUITE-SKIPPED` text outside `scripts/lib/suite-skip.sh`, the verdict function and allowlisted runner tests;
  - `suite_skip` inside `( )`, `$( )` or a pipeline;
  - `suite_skip` in a file that does not source the lib (directly or via `koto-test-guard.sh`);
  - a whole-class Python skip (`skipUnless`/`skipIf` on a class) without the exit shim;
  - a list entry in `scripts/ci/*.list` or `scripts/bash-floor/*.list` where a suite that calls `suite_skip` is anywhere but last in an `&&` or `;` chain.
- [ ] `scripts/check-whole-suite-skip_test.sh` has one failing fixture per rule above and one passing fixture each for: a migrated suite, a per-case `SKIP:` line followed by more cases, a heredoc or comment containing the old pattern, and a chain with the skipping suite last. Removing any single rule from the checker makes at least one case fail.
- [ ] `scripts/check-whole-suite-skip.sh` passes on the whole tree after the migration.
- [ ] `scripts/ci/static-checks.list` gains a `check-whole-suite-skip` entry whose paths cover `**/*_test.sh`, `**/*_test.py`, `scripts/lib/suite-skip.sh`, `scripts/lib/koto-test-guard.sh`, `scripts/ci/*.list`, `scripts/bash-floor/*.list` and the checker and its test, and which runs the test and the checker.

Lists and declarations:

- [ ] Every chained entry the static rule flags in `scripts/ci/*.list` and `scripts/bash-floor/*.list` is reordered so the suite that can skip runs last, or split into separate entries where two suites in one chain can both skip; no suite is dropped from any list.
- [ ] `scripts/ci/declared-skips.tsv` gains one row per skip CI expects by design, each with scope, suite, an expected reason the suite's `SUITE-SKIPPED:` text actually starts with, and why it is expected (at least the bash-floor Docker leg's koto-dependent suites, the entry-floor takeover load suite, and the CI-only load suite, as the PR's CI run shows them).
- [ ] The PR's CI run, with `CI` set on every list, reports no undeclared `self-skipped` suite; every skip it reports reads `self-skipped (declared)`.
- [ ] The error message `suite_run_skip_policy` in `scripts/lib/suite-run.sh` prints when an undeclared skip fails under a non-empty `CI` names the route past it: add a row to `scripts/ci/declared-skips.tsv` with the expected reason and why the skip is expected. A test in `scripts/lib/suite-run_test.sh` checks the message names the file and both fields. (This lands here rather than in Issue 2, whose code is already reviewed.)

Docs:

- [ ] `CLAUDE.md` and `AGENTS.md` describe the whole-suite skip contract: a suite skips itself only through `suite_skip "<reason>"`, which exits 87; launchers report it as `self-skipped`; under a non-empty `CI` an undeclared skip fails; a deliberate CI skip is declared in `scripts/ci/declared-skips.tsv` with its expected reason; a suite that can skip comes last in a chained list entry; and `check-whole-suite-skip.sh` enforces this. Both describe adding such a row, with the expected reason and why, as the agent's own route past a red skip, taken on its own judgment without waiting for the owner, with the row as its trace. Neither file still tells contributors to skip with `echo "SKIP: ..."; exit 0`.

Downstream:

- [ ] Must deliver: `scripts/check-whole-suite-skip.sh` and its test structured so a further rule (refusing a `DISABLED` print outside `scripts/lib/case-disabled.sh`) can be added as one more rule with its own fixtures, and its `static-checks.list` entry, which Issue 4 extends (required by Issue 4).

**Dependencies**: Blocked by <<ISSUE:2>>

### Issue 4: feat(ci): count disabled cases and warn when their issue closes

**Repo**: tsukumogami/shirabe

**Group**: disabled-cases

**Goal**: Give a case disabled inside a suite one machine-readable marker that names an issue, count it in every launcher summary, and warn in CI, naming the stale marker and the issue, once that issue closes.

**Acceptance Criteria**:
Helper

- [ ] `scripts/lib/case-disabled.sh` defines `case_disabled <case-id> <issue-ref> <reason>`, which prints exactly one line `DISABLED <case-id>: <issue-ref> <reason>` on stdout and returns 0.
- [ ] A ref that isn't `#<n>` or `<owner>/<repo>#<n>` (same grammar as the closed-issue check below), or a missing case id or reason, makes `case_disabled` end the suite with exit 1 and a message naming the bad argument.
- [ ] The helper runs under the bash 3.2 floor and is covered by a test that pins the printed line, the accepted ref forms and each refusal.

Case 15

- [ ] `successor-handover_engine_test.sh` sources `scripts/lib/case-disabled.sh` and replaces `case15_skip` with `case_disabled 15 tsukumogami/shirabe#2546 "<reason>"` for both of its runs (`settle` and `unconfirmed`); the comment explaining the lower-case workaround is removed, and the comment citing shirabe#2546 stays.
- [ ] The suite still passes, case 15's body still doesn't run, and coordinate's runner (`run-tests.sh`) and `scripts/run-suites.sh` both show a disabled count for the suite via the counting added in Issue 2.

Static rule

- [ ] `scripts/check-whole-suite-skip.sh` fails on any print of a line starting with `DISABLED ` (echo, printf, heredoc to stdout) outside `scripts/lib/case-disabled.sh` and its allowlisted test fixtures, naming file and line; comments, quoted fixture text inside assertions, and heredocs are handled with the same skipping rules the check already uses.
- [ ] `scripts/check-whole-suite-skip_test.sh` gains cases for a stray `DISABLED` print (fails), the helper itself (passes) and a `case_disabled` call (passes).

Closed-issue check

- [ ] `scripts/check-disabled-cases.sh` reads every `case_disabled` call from tracked files (`git ls-files` / `git grep`), excluding the helper's own definition and its test fixtures.
- [ ] A call whose issue-ref argument isn't a literal (contains `$`, a command substitution or is unquoted-computed) fails the check with file and line named.
- [ ] The ref grammar is enforced exactly: `#<n>` or `<owner>/<repo>#<n>`; `<n>` is digits without a leading zero; owner and repo start with a letter or digit and are drawn from `[A-Za-z0-9._-]`; the owner must equal this repository's owner (taken from `GITHUB_REPOSITORY`, or the `origin` remote locally). A ref naming any other owner fails.
- [ ] Each lookup is `gh issue view --repo <owner>/<repo> --json state ... -- <n>`, with each part as its own argument; no `eval`, no shell string built from marker text.
- [ ] On a CLOSED issue the check prints a warning naming the stale marker (its case id), the ref, and the file and line that cite it, and still exits 0. It fails on a transferred or deleted issue, a rate-limit response, and any lookup that doesn't succeed, each naming the ref and the file and line that cite it; it passes with no calls at all.
- [ ] Ref and reason text the check echoes into `::error` annotations is cleaned like the launchers' text: control characters dropped, a leading `::` removed, cut at 200 characters.
- [ ] `scripts/check-disabled-cases_test.sh` drives the check through `scripts/lib/gh-issue-testlib.sh` (extending its `gh issue view` stand-in to answer `--json state` if needed) and covers: no calls (pass), open issue (pass, no warning), closed issue (pass, with a warning naming the case id and the issue), lookup failure (fail), rate limit (fail), non-literal ref (fail), each grammar violation including a leading-zero number, an option-looking part such as `--repo` or `-x`, and a foreign owner (fail). The test runs offline.
- [ ] The test is added to `scripts/ci/static-checks.list` so it runs in `ci-static.yml`'s static-checks step; the check itself is not in a list (it needs a token).

CI wiring

- [ ] `.github/workflows/ci-static.yml` gains `issues: read` in its permissions and a separate step running `bash scripts/check-disabled-cases.sh`, with `GH_TOKEN: ${{ github.token }}` set on that step alone. The step runs on pull requests and pushes to `main`, reports a closed issue as a warning and passes, and the workflow still never uses `pull_request_target`.
- [ ] The `proof-ci-static` caller job in `.github/workflows/build-and-test.yml` gains `issues: read`, so the called workflow still gets every permission it declares.
- [ ] `scripts/check-ci-layout.sh` adds `issues` to `MERGED_EXTRA_READ`, at `read` only (`issues: write` on a merged job still fails); `scripts/check-ci-layout_test.sh` gains cases for both, and `check-ci-layout.sh` passes against the updated workflows.

Docs

- [ ] `CLAUDE.md` and `AGENTS.md` describe the disabled-case marker: how to disable a case with `case_disabled`, the ref grammar and owner rule, that the marker is counted in every launcher summary, and that CI warns, naming the case and the issue, once the named issue closes, so re-enabling the case is the fix. They also tell reviewers to read changes to `case_disabled` calls as test-policy changes.

Downstream

- [ ] None: this issue has no downstream dependents.

**Dependencies**: Blocked by <<ISSUE:2>>, <<ISSUE:3>>

### Issue 5: feat(evals): declare description cases and report empty selections

**Repo**: tsukumogami/shirabe

**Group**: eval-coverage

**Goal**: Mark every unrun eval case as a declared `"grader": "description"`, make a selection that ran no case say so plainly while exiting 0, and warn by name about the skills with no script case.

**Acceptance Criteria**:
Descriptions:

- [ ] A one-off, text-preserving edit inserts `"grader": "description"` as the first member of every case object in `skills/*/evals/evals.json` that has no `grader`. Apart from the inserted line, each file's bytes are unchanged (no re-serialisation: indentation, key order, escapes and trailing newline stay as they were); a reviewer can confirm this with `git diff` showing only added lines.
- [ ] After the edit, no case in any `skills/*/evals/evals.json` lacks a `grader`.
- [ ] `scripts/lib/check-evals-shape.py` refuses a case whose `grader` is missing or is anything other than `"script"` or `"description"`, naming the case; `scripts/lib/check-evals-shape_test.py` covers the missing, unknown and both accepted values.
- [ ] Existing `"grader": "script"` requirements in the shape check (non-empty `run`, no graded-only keys, hand-off coverage) are unchanged.

The runner, `scripts/lib/script-cases.py`:

- [ ] A description case prints `DESCRIBED <id> <name>` and is never counted as run, passed, failed or refused.
- [ ] `REFUSED` is printed only for an unknown grader and for a containment refusal, never for a description.
- [ ] A `<skill>` selection, or a `<skill> --scenario <a,b,...>` selection, that runs no script case prints `no case ran: <skill>: <why>` (only descriptions, or no case matched the selection) in place of `0 of 0 passed`, and exits 0. A selection that ran at least one case keeps today's 0 (all passed) or 1 (a failure); usage, read and prerequisite errors keep 2 and 3. No new exit code is added.
- [ ] `--all` keeps its exit codes (0 or 1, plus the existing 2 and 3), prints `warning: uncovered: <skill>` for each skill with no script case, and adds `"uncovered": true|false` to every per-skill entry of its `script-cases-summary/v1` JSON.
- [ ] `--for <skill>` keeps exit 0 when nothing touches the skill and prints `script cases: no case touches <skill>`.
- [ ] The module docstring's output section documents `DESCRIBED`, the `no case ran:` line and `uncovered`; its exit-code section is unchanged.
- [ ] `scripts/run-evals.sh <skill>` prints the `no case ran:` line naming the skill and exits 0 for a skill with only description cases (it hands off to `script-cases.py` with `exec`, so this needs only a test).

Consumers:

- [ ] `scripts/lib/eval-pass-rates.py` accepts the `uncovered` key in a `script-cases-summary/v1` skill entry and refuses a non-boolean value; its graded `run-evals-summary/v1` branch is removed. `scripts/lib/eval-pass-rates_test.py` is updated to match.
- [ ] `scripts/release-eval-check.sh` prints `uncovered skills: <names>` (comma-separated, name order) on the line after `model-graded cases: not run`, and prints `uncovered skills: none` when there are none. Its "gamma" fixture in `scripts/release-eval-check_test.sh` (one case, no script case) is updated to a description case and the test asserts gamma appears in the uncovered line.
- [ ] `scripts/check-skill.sh` shows the case runner's `no case ran:` line naming the skill in place of `ok: script cases (0 of 0 passed)`, and doesn't fail on it. The two `ok: script cases (0 of 0 passed)` expectations in `scripts/check-skill_test.sh` are replaced to match.
- [ ] `scripts/eval-workflows_test.sh` pins that `.github/workflows/run-evals.yml` passes the job for a skill with only description cases and its log shows the `no case ran:` line, with no workflow change.

Coverage:

- [ ] `scripts/check-evals-exist.sh` counts `"grader": "script"` cases per skill, not every entry, and doesn't count a skill whose selection ran no case as covered. For each skill with no script case it prints `warning: uncovered: <skill>` and doesn't fail. On today's tree it passes with warnings for brief, charter, comp, inflight, plan, prd, review-plan, strategy, vision and writing-style.
- [ ] No committed list of uncovered skills is added, and no rule fails when a skill is missing from such a list or listed while covered.
- [ ] A test for `check-evals-exist.sh` covers an uncovered skill (warning naming it, exit 0), a skill that gained a script case (no warning), and a clean pass.

Whole tree:

- [ ] `scripts/check-skill.sh --changed <skill>` passes for each skill this change touches, and CI is green.
- [ ] Must deliver: every case that `script-cases.py` doesn't run carries `"grader": "description"`, and `script-cases.py` alone owns the 0/1 exit codes and the `no case ran:` line for a selection, so the model-graded path in `run-evals.sh` is unreachable and can be removed (required by Issue 6).

**Dependencies**: None

### Issue 6: chore(evals): remove the unreachable model-graded path

**Repo**: tsukumogami/shirabe

**Group**: eval-coverage

**Goal**: Cut `scripts/run-evals.sh` down to its argument parse, the `--withhold` hand-off, a `--list` that needs no claude CLI and the hand-off to `scripts/lib/script-cases.py`, remove the classifier and its transcripts with the tests and CI path entries that serve only them, and rewrite the eval passages of `CLAUDE.md` and `AGENTS.md` to describe what actually runs.

**Acceptance Criteria**:
Runner:

- [ ] `scripts/run-evals.sh` keeps, unchanged in behaviour: the `--withhold` loop that `exec`s `scripts/ablation/ablation.py run "$@"`; the argument parse (`<skill>`, `--all`, no argument meaning `--all`, `--scenario`, `--summary-out`, and `--runs`, `--release-subset` and `--no-baseline` accepted and ignored); and the `exec` of `script-cases.py`, whose exit code (0, 1, 2) is the runner's.
- [ ] `run-evals.sh --list` runs before any claude, koto or bash 4 check, exits 0 and lists every skill with `evals/evals.json` on a PATH that has no `claude` command; a test in `scripts/run-evals_test.sh` runs it on such a PATH.
- [ ] `--help` prints a usage that names only the surviving options, and the file header describes only them, with exit codes 0, 1, 2 and 3 (python3 or git missing).
- [ ] `--prep-only`, `--validate` and `--list-changed` are gone: each is rejected as an unknown option with exit 1, and a test pins that for all three.
- [ ] `scripts/ablation/run-evals-handoff_test.sh` (the `run-evals-unchanged` entry) passes with the file unmodified.
- [ ] Removed from `run-evals.sh`: `run_skill_evals`, `run_skill_evals_repeated`, `tally_run`, the `run-evals-summary/v1` writer, `CLASSIFY_SESSION`, the `claude -p` invocation and its permission-mode setup, the `command -v claude` check, `SHIRABE_PREFLIGHT_DISABLE`, and every function no surviving path calls. `grep -c '^[a-z_]*() {' scripts/run-evals.sh` reports only functions a surviving path calls.
- [ ] The script still runs under macOS `/bin/bash` 3.2 for every surviving path.

Removed files and tests:

- [ ] `scripts/lib/classify-eval-session.py` and the six `scripts/run-evals/fixtures/*.jsonl` transcripts are deleted.
- [ ] `scripts/run-evals/fixtures/bin/claude` stays only if a remaining test uses it; if nothing does, it and the `scripts/run-evals/fixtures/**` list globs go too.
- [ ] `scripts/run-evals_test.sh` loses its classifier group, its `--list-changed` selection group and its `--prep-only` and `--list-changed` argument cases; its header names the groups that remain; it passes.
- [ ] `scripts/scheduled-evals_test.py`, `scripts/eval-workflows_test.sh`, `scripts/release-eval-check_test.sh` and `scripts/lib/eval-pass-rates_test.py` still pass.

CI path lists:

- [ ] `scripts/lib/classify-eval-session.py`, `.github/workflows/check-run-evals.yml` and `.github/workflows/check-evals.yml` no longer appear in `scripts/ci/build-and-test.list`, `scripts/ci/static-checks.list` or `.claude/shirabe-extensions/verification-map.json`.
- [ ] `scripts/ci/former-filters.tsv` is unchanged and `scripts/check-former-filters.sh` passes.
- [ ] `check-ci-layout.sh`'s `list-paths` rule treats a recorded path with no glob characters that names no file in the tree as covered; a recorded path that still exists, and any recorded glob, keep today's rule. `scripts/check-ci-layout_test.sh` gains a case for each, and `scripts/check-ci-layout.sh` passes on the tree.
- [ ] `scripts/check-ci-coverage.sh` and the verification-map readers' tests pass with the trimmed `paths`.

Live references:

- [ ] `git grep -n -e run_skill_evals -e classify-eval-session -e list-changed -e prep-only -e run-evals-summary/v1` finds nothing outside `docs/` (which records history), `scripts/ci/former-filters.tsv`, and test fixtures that use those strings as data (`scripts/check-former-filters_test.sh`, `skills/work-on/scripts/ci-cancel-after-merge_test.sh`).
- [ ] The comment block about `scripts/run-evals.sh` in `scripts/check-bash-floor.sh` and the docstring of `scripts/scheduled-evals.py` no longer say the runner drives the claude CLI or point at `--prep-only`.

Docs:

- [ ] `CLAUDE.md`'s "Skill Evals" section and `AGENTS.md`'s "Eval Requirement", "Eval Structure" and "Running Evals" sections use "description" for a case marked `"grader": "description"`, "script-graded" for a `"grader": "script"` case, and "uncovered" for a skill with no script-graded case, and say descriptions never run, coverage counts script-graded cases only, and an uncovered skill gets a warning naming it, not a failure.
- [ ] `AGENTS.md`'s "Running Evals" describes the `no case ran:` line a selection that ran no case prints, exiting 0, and drops "0 of 0 included" and `--prep-only`.
- [ ] `AGENTS.md`'s workspace tree loses `workspace/iteration-N/` and everything under it, and "The preflight check during evals" is removed or rewritten to match what the runner does.
- [ ] The passage near the end of `AGENTS.md` that says "the model-graded scenarios cover the agent's side of that" refers to the descriptions instead.
- [ ] `grep -n -e grading.json -e benchmark.json -e with_skill/ -e EVAL_MODEL CLAUDE.md AGENTS.md` prints nothing.

**Dependencies**: Blocked by <<ISSUE:5>>

## Dependency Graph

```mermaid
graph LR
    I1["Issue 1: pin handoff skip and teardown path"]
    I2["Issue 2: launchers report self-skipped"]
    I3["Issue 3: migrate skips to suite_skip"]
    I4["Issue 4: count disabled cases, warn on closed issues"]
    I5["Issue 5: description cases, empty selections"]
    I6["Issue 6: remove the model-graded path"]

    I2 --> I3
    I2 --> I4
    I3 --> I4
    I5 --> I6

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4
    classDef needsDesign fill:#e1bee7
    classDef needsPrd fill:#b3e5fc
    classDef needsSpike fill:#ffcdd2
    classDef needsDecision fill:#d1c4e9
    classDef tracksDesign fill:#FFE0B2,stroke:#F57C00,color:#000
    classDef tracksPlan fill:#FFE0B2,stroke:#F57C00,color:#000

    class I1,I2,I5 ready
    class I3,I4,I6 blocked
```

**Legend**: done (green), ready (blue), blocked (yellow), needsDesign (purple), needsPrd (light blue), needsSpike (red), needsDecision (lavender), tracksDesign and tracksPlan (orange)

## Implementation Sequence

**Critical path:** Issue 2, Issue 3, Issue 4. That is three issues.

**Parallel work:** issues 1, 2 and 5 can start at once. Issue 3 follows
issue 2, and issue 4 follows both. Issue 6 follows issue 5 and runs
alongside the skip-signal chain.

**PRs, in merge order:** the skip-signal PR (issues 1 to 3) before the
disabled-cases PR (issue 4); the eval-coverage PR (issues 5 and 6) in any
order against either; and last the coordination PR that tracks the order.
The three groups edit some of the same files (`scripts/ci/static-checks.list`,
`check-skill.sh`, `run-evals_test.sh`, `check-ci-layout.sh`, CLAUDE.md and
AGENTS.md), so the second and third PRs to land rebase on the first. That
costs a rebase, not an ordering constraint.
