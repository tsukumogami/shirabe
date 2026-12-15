---
schema: design/v1
status: Draft
problem: |
  Four suite launchers judge a suite by its exit code alone, or by a line
  pattern that can't tell a whole-suite skip from a per-case one, so a suite
  that skipped itself reads as passed; the eval runner exits 0 on a
  selection that ran no case and the evals-exist check counts cases that
  never run; and a case disabled inside a suite leaves no machine-readable
  trace. The fix has to add a skip result, a disabled-case count and a
  no-case exit across shared shell tooling without changing any skill.
upstream: docs/prds/PRD-shirabe-no-silent-skip.md
---

# DESIGN: shirabe-no-silent-skip

## Status

Draft

## Context and Problem Statement

shirabe runs about 450 shell test suites and a handful of Python ones through
four launchers, and none of them can see a suite that decided not to run.

- `scripts/lib/suite-run.sh` is the shared engine behind `scripts/run-suites.sh`
  and every CI list under `scripts/ci/`. Its `_sr_finish` records `failed` for
  a non-zero exit, a missing exit status or a `command not found` line, and
  `passed` otherwise. Its result vocabulary is `passed`, `failed`, `skipped`
  and `not run`, where `skipped` means the engine itself left the suite out
  (path skipping, `ready-only`). One hook, `SUITE_RUN_AFTER <name> <rc> <log>
  <cnf>`, can fail a suite after it ends.
- `scripts/check-skill.sh` step 4 launches each of a skill's suites itself,
  through the runner its row in `scripts/ci/skill-paths.tsv` names
  (coordinate's `run-tests.sh --suite`, `run-suites.sh` for work-on, plain
  `bash` for the rest), and judges by exit code.
- `scripts/check-bash-floor.sh` runs the bash-floor lists under
  `scripts/bash-floor/` in a Docker image with bash 3.2 and no koto, and on
  macOS, judging by exit code.
- `skills/coordinate/scripts/run-tests.sh` installs an `after_suite` hook that
  fails a suite whose log has a line starting with `SKIP`, except under
  `--suite` with `CI` unset.

About 210 suites skip themselves with `echo "SKIP: <reason>"; exit 0` (267
sites); about 85 more lines that start with `SKIP:` mark a single case and the
suite carries on. Some whole-suite skips print no SKIP at all: the work-on
`review-level-rules_engine_test.sh` ("koto is not installed; skipped"),
`coordinate-takeover-load_engine_test.sh` (a deliberate "0 passed, 0 failed"
on a koto without `--supersede`), and `scripts/ablation/ablation_test.py`
(`@unittest.skipUnless`). So the PRD's requirement that a whole-suite skip be
a signal every launcher recognises and a per-case line never matches (R1, R2)
can't be met by matching text that already exists; each whole-suite skip
site has to change, and a static check has to keep new ones from arriving
without the signal.

Each launcher must report such a suite as `self-skipped`, never `passed` and
never the engine's existing `skipped` (R3); fail the run when `CI` is set and
non-empty and the skip wasn't declared, and only report it when `CI` is unset
or empty (R4); and honour a declaration, kept in the repository with the
suite, the job or list and a reason, that marks a skip CI expects by design,
shown as `self-skipped (declared)`, with a declaration that has no reason
rejected and a declared suite that ran reported as stale without failing
(R5). The bash-floor legs, the entry-floor koto job that runs the takeover
load suite, and the CI-only load suite are the known deliberate skips.

The eval tooling has the same shape. `scripts/run-evals.sh` hands every
selection to `scripts/lib/script-cases.py`, which runs cases whose `grader`
is `"script"` and prints `REFUSED <id> <name>: graded cases don't run` for the
719 that carry no `grader` key. It exits 0 when every case it ran passed, so
`0 of 0` is exit 0. Three consumers rely on that: `check-skill.sh`'s `--for`
step (the hand-off cases touching a skill), `scripts/release-eval-check.sh`
through `scripts/lib/eval-pass-rates.py`, which says a skill that ran no case
"is not a failure", and `check-evals-exist.sh`, which counts every entry as
coverage on every pull request touching `skills/`. The PRD asks that the 719
cases declare themselves descriptions, with their text unchanged, and that
the shape check reject a case declaring neither (R7); that the runner list
them under a word other than `REFUSED` and never count them, while a real
refusal stays `REFUSED` (R8); that a one-skill or `--scenario` selection that
ran nothing exit with a code of its own, and the manual eval workflow fail on
it (R9); that `--all` name each uncovered skill on its own line and mark it
in the `--summary-out` JSON without changing its exit, and that the release
check print the names beside "model-graded cases: not run" (R10); that the
`--for` step keep exiting 0 and say no case touches the skill (R11); that the
evals-exist check count only script-graded cases and fail on an uncovered
skill missing from a committed list, or a listed skill that has a script
case, starting from the ten uncovered today (R12); and that the unreachable
model-graded path in `run-evals.sh`, `classify-eval-session.py`, its
transcripts and the graded branch of `eval-pass-rates.py` go, keeping the
`--withhold` hand-off exact and making `--list` work without the claude CLI
(R13).

Disabled cases have no form at all. The one instance, case 15 of
`skills/coordinate/scripts/successor-handover_engine_test.sh`, prints `skip 15
<step>: skipped: shirabe#2546` in lower case so that coordinate's `^SKIP` rule
doesn't fail the suite. The PRD asks for one marker naming the case and an
issue as `<owner>/<repo>#<n>` or `#<n>`, distinct from the skip signal and a
per-case line (R14); a per-suite count with each case and issue in every
launcher's summary, never failing the suite, and still counted when the suite
later skipped (R15); and a CI check on pull requests and pushes to `main`
that reads each named issue with the workflow's own token, fails on every
closed one, on a marker with no or an unparseable issue, and on any lookup
that doesn't succeed, and passes with no markers, while the suites stay
offline (R16).

Two test gaps close with it: `check-handoff_test.sh` must fail when the
skip branch of `check-handoff.sh` is removed and the no-passing-case branch
kept (R6, shirabe#1822), and the teardown-pass suite must assert from its
stand-in's call record that the read-only path made no seal call (R17, the
third item of shirabe#1626).

Everything here is test tooling: runners, eval tooling and `evals.json` data,
tests, CI and the docs that describe them, and no skill's `SKILL.md`,
references, koto template or the shirabe binary (R18). A developer needs no
new tool, and only the closed-issue check needs `gh` and a token, in CI (R19).
`CLAUDE.md` and `AGENTS.md` must describe descriptions, script-graded cases
and coverage as they work afterwards (R20).

## Decision Drivers

- **No false pass from nested output.** Many suites test a runner and print
  their fixtures' logs. A signal a fixture can print by accident would mark
  the outer suite skipped or count a disabled case that isn't there; a signal
  that survives only from the suite's own process is preferred.
- **Survives the wrappers.** List commands run under `bash -o pipefail -c` and
  sometimes behind wrappers (`scripts/ci/pinned-koto.sh floor ...`); the
  signal must reach the launcher through them.
- **One mechanism in four launchers.** The shared engine, `check-skill.sh`,
  `check-bash-floor.sh` and `run-tests.sh` should read the signal, the
  declarations and the disabled markers through shared code, not four copies.
- **Mechanical migration.** About 210 files change. The edit at each site
  must be small and checkable by a static rule, and the bash 3.2 floor applies
  to everything that runs on the floor legs.
- **Suites stay offline.** The runners strip tokens and stub `gh`; nothing in
  a suite or launcher may reach GitHub.
- **Consumers of today's exit codes keep working.** `check-skill.sh`,
  `release-eval-check.sh`, `eval-pass-rates.py` and their pinned tests read
  the eval runner's 0/1/2/3 codes; new states need codes they can tell apart
  without reinterpreting old ones.
- **Text-preserving data edits.** The 719 cases live in 1.1 MB of hand-laid
  JSON; marking them must not reformat the files.
- **Small CI surface.** No new workflow where an existing one can carry a
  step, and no scheduled job.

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
