---
schema: design/v1
status: Current
problem: |
  shirabe's 59 pull-request workflows start a median of 69 jobs per push and
  koto's start 33, against an account-wide limit of 20 concurrent hosted jobs.
  Most jobs run one short script after their own setup, the heavy suites are
  sharded into parallel slices, and most workflows never cancel a superseded
  run. The workflows have to be regrouped into few jobs that each run many
  suites, without losing a check, a required check name, or the failing suite's
  name.
decision: |
  Group shirabe's pull-request jobs by the setup they need into 14 Linux jobs
  driven by suite list files, make the skill gate's four slices the one place
  a skill's script suites run, and stage the macOS legs: in the first stage
  they stay where they are and one short macOS smoke job is added on ready
  pull requests, while one macOS workflow of four slices is held for a
  second-stage decision. Regroup koto's validate.yml into seven
  jobs with one shared release build. Give all four of shirabe's runners
  in-job concurrency, per-suite log groups, error annotations and a summary
  table through one library, and put one concurrency block, keyed on workflow
  and pull-request number with a run-ID fallback, on every pull-request
  workflow in the four repositories.
rationale: |
  Merging alone doesn't fit the budget: with both copies of the skill suites
  shirabe needs 18 jobs under a 25-minute limit. Removing the duplicate and
  using the runner's cores, a measured 2x gain, brings it to 14 with two
  spare. Keeping the workflow files that guards and required checks read
  limits what has to be rewritten, list files make every former command
  traceable in one diff, and the run-ID fallback is the only form that can
  never displace a run outside a pull request.
upstream: docs/prds/PRD-ci-job-count.md
decision_provenance: inline-resolved
---

# DESIGN: CI job count

## Status

Current

## Context and Problem Statement

CI in shirabe and koto spends most of its wall-clock time queued. When this
was written, the account allowed 20 concurrent GitHub-hosted jobs, 5 of them
macOS, across every repository in the organization. Measured from the Actions
API on 2026-11-30, one shirabe push starts a median of 69 jobs (84 at most)
and one koto push 33; koto's jobs spent 938.7 hours queued against 80.1
executing over 3.8 days, and shirabe's 109.9 against 74.2 over 21 hours.

The macOS limit has risen since. On 2026-12-24, 47 to 49 macOS jobs ran at
once, which suggests a limit of about 50. Where this document counts against
5 macOS slots, it means the earlier limit.

The technical causes are four.

**One job per script.** shirabe has 59 pull-request workflows holding about
114 Linux jobs and 27 macOS legs. About 50 of the Linux jobs check out the
repository and run one script that takes 5 to 25 seconds. koto's
`validate.yml` has 28 check jobs. Twelve of them (seven compatibility checks
against old koto releases, the session-list checks and four release-mode cost
tests) each spend about three minutes compiling koto in release mode to run a
script or test that takes seconds: about 2,740 runner-seconds of jobs for
about 270 seconds of checking.

**Slices instead of cores.** shirabe's heaviest suites were split into
parallel matrix slices to cut wall-clock time: four for the coordinate
suites on the newest koto (twice, engine and offline), four for the same
engine suites on the floor koto release, four for the rule registry, four for
the skill gate and two for the work-on suites, each doubled on macOS. The
runners inside those jobs (`scripts/run-suites.sh` and
`skills/coordinate/scripts/run-tests.sh`) run suites one at a time on a
four-vCPU machine. Only `scripts/check-skill.sh` runs four at once.

**The same suites twice.** The skill gate runs the script suites of every
skill a change touches, on the newest koto, on Linux. Each skill's own
workflow (`check-coordinate-scripts.yml`, `check-work-on-scripts.yml`,
`check-execute-scripts.yml` and the smaller ones) runs the same suites on
the same koto and the same runner image. On one sampled commit the coordinate
suites cost 106 runner-minutes in their own workflow and about 50 more in the
skill gate.

**No cancellation.** Twenty of shirabe's 59 pull-request workflows cancel a
superseded run. The other 39, and every workflow in koto, niwa and bunki,
let it run to the end. The 9-job floor workflow, shirabe's largest consumer,
is among those that don't.

The requirements this design answers, stated here so the document stands
without its PRD:

- **Budgets (PRD R1, R2).** One pull-request event on one head commit starts
  at most 16 Linux jobs in shirabe, whatever paths the change touches. On
  macOS the budget is staged: in the first stage a ready pull request starts
  no more macOS jobs than before, plus one smoke job, and the ceiling of 4
  macOS jobs is held for the second stage. In koto it starts at most 10
  jobs when no path-filtered workflow matches and at most 15 for any change.
  A job counts when it starts on a runner.
- **Nothing lost (R3, R4, R5).** Every command a pull-request job runs today
  still runs on every pull request, and every other event, on which it runs
  today. Draft-only skips, macOS-on-ready legs and pinned koto releases are
  preserved. A command that runs twice on one commit under identical
  conditions may run once, if the pull request shows the conditions are
  identical.
- **Reporting (R6, R7, R8).** A job that runs several suites keeps running
  them after one fails, ends failed if any failed, names each failed suite in
  an error annotation, and writes a step summary listing every suite as
  `passed`, `failed`, `skipped` (its paths were not touched) or `not run`
  (setup failed first).
- **Cancellation (R9, R10, R11).** Every workflow with a pull-request trigger
  in the four repositories cancels the older run of the same workflow on the
  same pull request. Runs from a push to a default branch, a schedule or a
  dispatch are never cancelled or displaced; their group value includes the
  commit SHA or run ID. One exception is carried over unchanged: shirabe's
  `macos-floor-watchdog.yml` serializes its non-pull-request runs in one
  group on purpose. A reusable workflow declares no group; its caller does.
- **Contracts (R12 to R16).** shirabe's `pr-body / pr-body` and
  `check-skill-requires` and koto's `validate` keep reporting under those
  names from workflows with no path filter, including after a same-commit
  re-trigger. koto's `validate` depends on every job in its workflow. The job
  identifiers and inputs of shirabe's reusable `lifecycle.yml`, `pr-body.yml`
  and `validate-docs.yml` do not change. shirabe's hosted-verification map
  stays true, and the checks that guard shirabe's workflow files keep
  enforcing their properties on the new layout.
- **Limits (R17, R19 to R23).** niwa and bunki change only in concurrency. A
  shirabe Linux job's median execution time is at most 25 minutes and a
  macOS job's 40; a koto job's 15, except the unchanged `tests` job.
  Runner-minutes per push don't grow. Suites that need the runner to
  themselves run alone. No self-hosted or paid runner, no new third-party
  action, no branch-protection or ruleset change.

The system boundaries are the `.github/workflows/` directories of four
repositories, the suite runners and workflow guard scripts in shirabe, and
one small runner script in koto. No product code changes.

## Decision Drivers

- **Job count per push** is the quantity the cap acts on, and it has to come
  down by about a factor of five in shirabe and three in koto.
- **Job length is bounded too.** A job that holds a slot for an hour is worse
  for the queue than four that hold one for five minutes each. Merging has to
  come with using the runner's cores.
- **Measured concurrency gain is about 2x, not 4x.** On one commit the skill
  gate ran the coordinate suites four at a time in about 50 job-minutes where
  the serial slices took 106. Estimates in this design use a factor of two.
- **Every former command must be traceable** to the job that now runs it, by
  a reviewer reading one pull request.
- **Three check names are frozen** by settings this work can't touch, and
  three reusable workflows are consumed by other repositories at `@main`.
- **A dozen guard scripts and tests read shirabe's workflow files.** A layout
  that keeps the files they read is cheaper and safer than one that renames
  everything.
- **Path filters decide what runs today.** Merging two workflows unions their
  filters, which may only widen where a suite runs, never narrow it.
- **One PR per repository.** The repositories merge independently, so nothing
  in one may depend on an unmerged change in another.
- **The failing suite's name** was free when each suite was a job. It now has
  to be produced by the runner.
- **Local reproduction.** A contributor should be able to run what a job runs
  with one command.

## Considered Options

### Decision 1: shirabe's job layout

Resolved inline.

shirabe has to go from about 114 Linux jobs to at most 16, with five of them
fixed: `pr-body / pr-body`, `check-skill-requires`, the two jobs of the
lifecycle reusable workflow, and `validate / validate-docs`. That leaves
eleven jobs for everything else. A coordinate change that left some paths
alone measured 341 runner-minutes over 72 jobs. Grouping by setup and running
four suites at a time (a measured 2x gain) brings that to thirteen jobs of
at most 25 minutes beside the fixed five: one for the static checks, one for
the build, one for execute and work-on, three for coordinate, two for the
floor, four suite slices and one checks job for the skill gate. Eighteen is
over the ceiling. Something besides merging has to give.

What gives is the duplicate. The skill gate and the per-skill workflows run
the same script suites on the same koto. If one of them runs those suites,
the serial total drops to about 290 minutes.

Key assumptions:

- A skill's suites run under the skill gate (`scripts/check-skill.sh` step 4)
  the same way its own workflow runs them: same commands, same koto release,
  same runner image. `check-skill.sh` says it invokes them "the way the CI
  workflows invoke them"; the implementing change has to show it per skill,
  and a suite where it doesn't hold stays in a job of its own.
- Four suites at once roughly halve wall-clock time on a four-vCPU runner.
- Suites are independent of each other: each builds its own temporary HOME,
  repository and store. The skill gate already runs them concurrently.

#### Chosen: group by setup, with the skill gate as the one runner of skill suites

Fourteen Linux jobs, in the workflow files listed. Estimated times assume
four suites at once and a 2x gain.

| # | Check name | Workflow file | Absorbs | Est. min |
|---|---|---|---|---|
| 1 | `pr-body / pr-body` | `validate-pr-body.yml` | unchanged | 1 |
| 2 | `check-skill-requires` | `check-skill-requires.yml` | unchanged | 1 |
| 3 | `lifecycle / lifecycle` | `validate-lifecycle.yml` | unchanged | 1 |
| 4 | `lifecycle / setup-script-copy` | `validate-lifecycle.yml` | unchanged | 1 |
| 5 | `validate / validate-docs` | `validate-shirabe-docs.yml` | unchanged; still filtered to `docs/**` and `crates/**` | 1 |
| 6 | `static-checks` | `ci-static.yml` (new) | every job that needs only a checkout, yq, python or docker: the one-script workflows (status words, emit event, shipped paths, sentinel, skill injection, inline evidence, mktemp guards, pipe readers, tick launches, directive invocations, duplicate rule list, fixture design leak, koto test guard, koto minimum, cost rows, coordination gate refs, tool diagnostic discards, evals exist); the template checks (interpolation, directives, init sites, decider declarations, template consistency); the workflow guards (macOS floor legs and setup, suite slices, release workflow inputs, eval workflows, tsuku install token); the review-shadow classes and suite; the eval pass-rate, scheduled-eval and release-eval checks; the ablation figure, fixture and public-content checks; the criteria checks; the rule registry (four former slices); and the docker bash 3.2 floor (four former jobs) | 21 |
| 7 | `build-and-test` | `build-and-test.yml` | its own suites and `cargo test`; `cargo fmt --check`; PLAN-doc validation; the tsuku recipe check and install; the design, plan and hop-complete suites; template compile and template compat; the koto-open, preflight and skill-session suites outside any skill; the koto contract suite (three koto releases, MinIO); the run-evals and eval-shape tests; the check-skill and skill-gate self-tests; the ablation tests; the recorded-baseline check | 14 |
| 8, 9 | `entry-floor (1)`, `entry-floor (2)` | `check-koto-entry-floor.yml` | the five per-skill floor legs and the four coordinate floor slices, as one list in two slices on the floor koto release | 19 each |
| 10 to 13 | `skill-gate-suites (ubuntu-latest, 1)` to `(…, 4)` | `check-skill-gate.yml` | the skill gate's suite slices, and with them the Linux jobs of every per-skill workflow: coordinate (engine and offline, eight slices), work-on (two slices), execute, scope, deliver, plan, comp, explore, release, reconcile, review packet, offload baseline | 20 each at most |
| 14 | `skill-gate (ubuntu-latest)` | `check-skill-gate.yml` | unchanged: the job of record, which needs the slices | 8 |

Since shirabe#3483 the checks that `skill-gate` ran after the slices are a job
of their own, `skill-gate-checks`, which runs beside them, and `skill-gate` only
closes the two. That is one Linux job more than the table counts. The slices,
four here, have since grown to eight.

The count is the same for every change, because slice matrices are fixed in
the workflow file. A pull request that edits the macOS watchdog or its script
also starts that workflow's dry-run job, the fifteenth. A change that touches one small skill still starts four
`skill-gate-suites` jobs; three of them find nothing to run and end in about
a minute. That is the price of a static matrix, and it is far below today's.

Three rules make the absorption safe.

*The gate selects what the old workflows selected.* Today the skill gate runs
a skill's suites when a path under `skills/<skill>/` changes, while that
skill's workflow also runs them for shared paths (`scripts/lib/**`, the
koto-open and preflight scripts and so on). Each skill gains a path list, the
former workflow's `pull_request.paths` verbatim, and the gate's suite part
selects a skill when any of those paths changed. The gate's checks part
keeps its narrower selection. Selection can only widen.

*Commands that weren't suites move by name.* A per-skill workflow sometimes
runs things beside the skill's suites (`check-pr-output_test.sh`,
`step-detail-check_test.sh`, `squash-message_test.sh`, the template compat
check). Each goes to `static-checks` or `build-and-test` according to what it
needs, as a named entry with the old workflow's paths.

*Identity is shown, not assumed.* For each skill the implementing pull
request shows the old workflow's commands and the gate's commands for the
same suites side by side, with the koto version each printed. Where they
differ (a restricted PATH, an extra environment variable), the gate's runner
is changed to match the stricter one, or the suite keeps its own job out of
the two spare.

The workflow files that remain are the ones other things read:
`check-skill-gate.yml`, `check-koto-entry-floor.yml`, `build-and-test.yml`,
the four fixed workflows, `macos-floor-watchdog.yml`,
`cancel-closed-pr-macos-runs.yml` and the non-pull-request workflows. About
45 workflow files are deleted once the macOS legs have moved too. In the
first stage of Decision 5 they have not: a per-skill workflow that carries a
macOS leg stays, cut to a macOS-only job, so the count of deleted files is
lower until the second stage. The three jobs the hosted-verification map
names as always required (`shipped-paths`, `check-status-words`,
`check-rustfmt`) become entries of `static-checks` and `build-and-test`, and
the map is updated to name those jobs.

#### Alternatives Considered

**Group by setup and leave the skill gate alone.** Merge the light jobs and
unslice the per-skill workflows, but keep both copies of the skill suites.
Rejected because the arithmetic doesn't close: it needs 18 jobs under a
25-minute limit, over the ceiling of 16, and the duplicate suite runs would
keep costing about 100 runner-minutes on a coordinate change.

**One workflow with a change-detection job.** A single `ci.yml` whose first
job computes which groups a change touches, and whose other jobs carry a
job-level condition on its outputs. Skipped jobs take no slot, so a small
change would start very few jobs. Rejected because it puts every suite behind
one job's output parsing, because a job skipped by condition reports success
(a wrong filter silently passes), and because all of shirabe's guards read
per-workflow path filters and would need rewriting at once.

**Keep the 59 workflows and only remove the slices.** The smallest diff.
Rejected because about 80 jobs remain.

**Drop the per-skill workflows' Linux jobs and keep the gate's selection as
it is.** Simpler than widening the gate's selection. Rejected because a
change to a shared library would no longer run the suites of the skills that
use it, which is a check lost on some pull requests.

### Decision 2: how a multi-suite job runs and reports

Resolved inline.

A job that runs forty suites has to do four things a job per suite did for
free: keep going after a failure, say which suite failed where a person
looks first, say which suites it skipped and why, and tell a broken setup
from a broken suite. It also has to use the runner's cores, or merging jobs
only moves the queue inside the job.

shirabe already has four runners with overlapping rules: `run-suites.sh`
(serial, runs everything, fails on a non-zero exit or a `command not found`
line), `run-tests.sh` (the same rules for coordinate), `check-skill.sh` (four
at once, per-suite failure excerpts) and `check-bash-floor.sh` (the bash 3.2
floor, serial). None writes a step summary.

Key assumptions:

- GitHub shows at most 20 step summaries per job, so a job with more suites
  than that can't use one workflow step per suite.
- A suite that asserts a wall-clock bound, binds a fixed port or writes a
  shared directory is rare and can be listed.

#### Chosen: one shared runner library, suite lists with paths, concurrency in the runner

A sourced library, `scripts/lib/suite-run.sh`, holds the rules once and the
four runners call it:

- **Concurrency.** `SUITE_JOBS=<n>` runs up to n suites at once, each with
  its output captured to its own file and printed whole when it ends, so logs
  don't interleave. The default is 1 off CI; workflows set 4 on Linux and 3
  on macOS. A suite marked `alone` runs after the concurrent batch, with
  nothing else running.
- **Log.** Each suite's output is wrapped in `::group::<suite>` and
  `::endgroup::`. A failed suite gets `::error title=<suite>::` with its exit
  code; its output stays in its log group.
- **Summary.** When `GITHUB_STEP_SUMMARY` is set, the runner appends one
  table: suite, result (`passed`, `failed`, `skipped`), seconds. Off CI it
  prints the same table to stdout.
- **Exit status.** Zero only when no suite failed. The existing rule that a
  `command not found` line fails a suite stays.
- **Skipping.** A suite list entry may carry path globs. With
  `SUITE_BASE=<commit>` set, the runner skips an entry none of whose globs
  match `git diff --name-only <base>...HEAD`, and reports it `skipped`.
  Without a base, or with no globs on the entry, the suite runs. Skipping
  fails closed: if the diff can't be computed (a shallow clone, an unknown
  base), nothing is skipped, and if the change touches a list file, the
  runner library, a runner, the skill path table, a composite action or a
  workflow file, nothing is skipped either.

A job's suites are a list file, `scripts/ci/<job>.list`, one entry per line:
a name, the events it applies to, optional path globs, optional flags
(`alone`, `ready-only`), and the command. Entries run in file order when
`SUITE_JOBS` is 1, and `alone` entries always run in file order. `run-suites.sh --list <file>` runs
it. The list is what a reviewer diffs against the former workflows, and
`bash scripts/run-suites.sh --list scripts/ci/static-checks.list` is the
local reproduction.

Setup failure is reported by the workflow, not the runner. Setup steps come
before the runner step. A last step with `if: failure()` checks whether the
runner step ran; if it didn't, it calls `run-suites.sh --list <file>
--report-not-run`, which writes the summary with every suite `not run` and an
`::error title=setup::` annotation.

Shared setup moves into two local composite actions,
`.github/actions/setup-suites` (jq, yq at the pinned version, the Rust
toolchain, the cargo cache, the `shirabe` build, tsuku and the newest koto,
each behind an input) and `.github/actions/setup-floor-koto` (the floor
release and its exact-version assertion). Local composite actions are
workflow syntax, not third-party actions.

#### Alternatives Considered

**One workflow step per suite with `if: ${{ !cancelled() }}`.** The UI names
the failed step with no script at all. Rejected because of the 20-summary
display limit, because steps run serially, and because the suite list would
live in YAML where no local command can run it.

**GNU parallel or `xargs -P` around the existing runners.** Less code.
Rejected because interleaved output defeats per-suite log groups, exit codes
are lost without wrapping, and macOS's stock tools differ.

**Keep serial runners and rely on more jobs.** No concurrency risk. Rejected
because serial jobs at these suite lengths need about 23 jobs of 15 minutes
on a coordinate change, which is the situation being fixed.

**Fail fast.** Frees the slot sooner. Rejected because it hides later
failures, so fixing a pull request can take several pushes.

### Decision 3: the concurrency expression and where it lives

Resolved inline.

Every pull-request workflow in four repositories needs a group that cancels
the older run of the same workflow on the same pull request and never
touches a run on a default branch. Twenty shirabe workflows already carry a
block, and `scripts/check-macos-floor-legs.sh` pins its text:

```yaml
concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.sha }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
```

Key assumptions:

- A group holds one running and one pending run; a third arrival cancels the
  pending one even when `cancel-in-progress` is false. So a non-pull-request
  run must not share a group with any other run it shouldn't displace.
- Inside a reusable workflow `github.workflow` is the caller's name, so the
  same block in caller and callee yields one group.
- The newest check run of a given name is the one a pull request shows on a
  commit. GitHub's documentation doesn't say so; acceptance tests it.

#### Chosen: one block everywhere, keyed on the run ID off pull requests

```yaml
concurrency:
  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
```

at the top level of every workflow file with a `pull_request` trigger in
shirabe, koto, niwa and bunki, including the callers of reusable workflows
and the two required-check workflows. Files with a `workflow_call` trigger
get none.

The run ID replaces the commit SHA as the fallback. With the SHA, a push run
and a scheduled or dispatched run of one workflow on the same commit share a
group, and a third would displace the pending second. koto's
`claude-code-conventions.yml` has all three triggers. The run ID can't
collide. shirabe's twenty existing blocks change with the rest, and the
guard's pinned string changes with them, so the four repositories read the
same.

The group is keyed on the workflow's `name:`, so two files with the same name
would cancel each other. shirabe's guard gains a check that names are unique
and that every pull-request workflow carries the block verbatim, with
`macos-floor-watchdog.yml` as its one named exception; in the other three
repositories the pull request lists the names.

Two shirabe workflows are special. `macos-floor-watchdog.yml` keeps its
shared group for non-pull-request runs, where a newer pending watchdog
deliberately replaces an older one, and gains cancellation for its
pull-request dry run only: `cancel-in-progress: ${{ github.event_name ==
'pull_request' }}` on its existing group expression.
`cancel-closed-pr-macos-runs.yml`, which runs on `closed`, gets the standard
block.

koto's `validate` aggregator keeps `if: always()`. In a cancelled run it
still runs and reports failure, because the jobs it needs didn't succeed.
That mark lands on the old commit after a push, or is replaced by the newer
run's result after a same-commit re-trigger.

#### Alternatives Considered

**Keep `github.sha` as the fallback.** No change to shirabe's twenty blocks
or its guard. Rejected because same-commit non-pull-request runs can displace
each other, which the requirement rules out, and two conventions across four
repositories is worse than one edit.

**`group: ${{ github.workflow }}-${{ github.ref }}`.** The form most often
copied. Rejected because every push to main shares one group, so a third
push cancels the pending second.

**`github.head_ref || github.run_id` with cancellation always on.** The
documentation's own example. Rejected because the head ref is a bare branch
name, so two forks' `patch-1` branches would cancel each other.

**Let koto's aggregator skip on cancellation.** Avoids a red mark on a
superseded run. Rejected because a skipped required check counts as passing.

### Decision 4: koto's layout

Resolved inline.

koto's `validate.yml` has 28 check jobs and an aggregator. Measured over
three pull-request runs, they sum to about 74 runner-minutes; `tests` takes
17 to 20 and nothing else exceeds 6.5. Twelve jobs spend about 2,740 seconds
on release builds for about 270 seconds of checks. The required check is the
aggregator, `validate`.

Key assumptions:

- The compatibility scripts take two binary paths and work in a scratch
  directory with a private HOME, and the pinned installer puts an old koto
  wherever `KOTO_INSTALL_DIR` says with nothing on PATH. Three old releases
  can sit side by side in one job.
- `cargo build --release` and `cargo test --release` don't share koto's
  library build today, so a merged release job budgets two release compiles.
- The cost tests assert wall-clock bounds and must not share the CPU.

#### Chosen: seven jobs in `validate.yml`, one each in the plugin workflows

| # | Job | Absorbs | Est. min |
|---|---|---|---|
| 1 | `tests` | unchanged | 17 to 20 |
| 2 | `static-checks` | `check-artifacts` (ready pull requests only), `fmt`, `clippy`, `reader-write-guard`, `decider-checks`, `reader-version`, `audit`, `poll-forge-neutral`, `inline-evidence`, `tsuku-distributed-install` (last, since on push it puts a released koto on PATH) | 2 |
| 3 | `debug-suites` | `stability-tests`, `pin-compat-v0-23`, `bash-sh-reproduction` (last, since it relinks `/bin/sh`, with its test binary built before the relink as today) | 2 |
| 4 | `msrv` | unchanged; a different toolchain | 1 |
| 5 | `release-suites` | the seven compatibility jobs (v0.12.2, five on v0.14.1, v0.38.0), `session-list`, and the four cost jobs | 10 |
| 6 | `cloud-integration` | unchanged, byte for byte: it holds the secrets and a draft condition | 3 |
| 7 | `validate` | the aggregator, same name, needing all six | under 1 |

With `lifecycle / lifecycle`, `lifecycle / setup-script-copy` and
`pr-body / pr-body` from shirabe's reusable workflows, a typical push starts
10 jobs. `validate-plugins.yml` goes from four jobs to one named
`validate-plugins` (one release build for template compilation and the hook
smoke test, then schema validation), and `eval-plugins.yml` from three to one
named `eval-plugins`. With `run-evals`, `claude-code-conventions` and the
documentation validator, a push that matches every path filter starts 15.

`release-suites` installs the three old releases into
`$RUNNER_TEMP/koto-floor-<version>`, builds once with `cargo build --release
--locked -p koto -p koto-session-list`, runs the seven compatibility scripts
and their self-tests with `KOTO_FLOOR_BIN` set per entry, runs the
session-list symbol and dependency checks, then runs the release test
binaries one at a time, the cost tests flagged `alone`. The build gains
`--locked`, which the compatibility jobs lacked; that is a tightening.

The aggregator's rule is carried over: it fails on `failure` from any job
and requires `success` from `tests`, `debug-suites` (which holds the
stability tests) and `release-suites` (which holds the session-list checks).
`bash-sh-reproduction`, which today is in no `needs` list, comes under the
aggregator by being in `debug-suites`.

Jobs 2, 3 and 5 run their entries through a small runner, `scripts/ci/run-
suites.sh`, with the same contract as shirabe's: a list file per job, a log
group and an error annotation per entry, one summary table, every entry run
after a failure, `not run` reported by a trailing `if: failure()` step. It is
serial; koto's merged jobs are short and its cost tests need the machine. It
is koto's own file, not a copy fetched from shirabe, so neither repository
waits on the other.

#### Alternatives Considered

**Split `release-suites` into a compatibility job and a release-test job.**
Two jobs of five to six minutes. Rejected because it costs a job and a second
three-minute release build for no gain on the critical path, which is `tests`
at 18 minutes.

**Fold `msrv` into `debug-suites` with `cargo +1.88`.** One job fewer.
Rejected because a second toolchain in one job needs its own target
directory and cache key, and the job it saves isn't needed to meet the
budget.

**Share one build across jobs through an artifact.** Keeps one job per check.
Rejected because every consumer is still a job holding a slot.

**Split `tests`.** It is the longest job. Rejected because it isn't part of
the job-count problem, its coverage build can't be shared, and the
requirements leave it unchanged.

### Decision 5: shirabe's macOS legs

Resolved inline.

On a ready pull request, 20 jobs across 19 workflows add a `macos-latest`
leg, 27 legs with slices, against an account limit, at the time, of 5
concurrent macOS jobs. Twelve macOS jobs were observed queued for 24 minutes
and then cancelled unstarted. None of 51 sampled macOS jobs failed. The legs give two
signals nothing on Linux gives together: `/bin/bash` 3.2 and a BSD userland.
Every leg runs `scripts/check-bash-floor.sh --backend system <suite>` over a
list in `scripts/bash-floor/`. shirabe's pull requests merge without waiting
on these legs, and a daily `macos-floor.yml` run covers main.

Key assumptions:

- `check-bash-floor.sh` already accepts several suite names in one call.
- macOS runners have three vCPUs; three suites at once is assumed to gain
  about 1.7x.
- On one sampled ready pull request the macOS legs summed to 127 serial
  minutes without the coordinate suites.

The second and third assumptions did not hold up. The 1.7x gain was never
measured, and a later measurement puts the macOS legs at about 236 serial
minutes without the coordinate suite, against the 127 of the one sample.
That is why the choice below is staged.

#### Chosen: two stages; keep the legs and add one smoke job now, hold the four-slice workflow

The repository's owner decided the macOS footprint in stages, after this
design was first written with the four-slice workflow as its choice.

**First stage (built now).**

Amended during the build: the default branch has since made it policy that
pull requests start no macOS job except the skill-gate slice, and that macOS
is checked after merge and before every release (#2417). The `macos-smoke`
job described below was built and then dropped for that reason, and no
`macos-floor-pr.yml` ships. Its hooks list and smoke floor list run on
macOS with koto in `macos-floor.yml`, the scheduled floor and the floor a
release must pass. The per-skill macOS legs follow the default branch's
policy rather than the draft condition below.

- Today's macOS legs on pull requests and on pushes stay as they are. The
  per-skill workflows that Decision 1 cuts down keep their macOS legs as
  macOS-only jobs under a job-level draft condition, which the floor guards
  are changed to accept, and they stay that way through this stage. Nothing
  about when a macOS suite runs changes: ready pull requests, and pushes to
  main where a leg runs on them today.
- One job is added. A new workflow, `macos-floor-pr.yml`, triggers on
  `opened`, `synchronize`, `reopened` and `ready_for_review` and has one
  job, `macos-smoke`, with a job-level condition that the pull request is
  not a draft. It installs tsuku and koto, builds `shirabe`, and calls
  `check-bash-floor.sh --backend system`
  on the hooks list and on a smoke floor list that names the scripts of the
  skill-session and koto-open suites. Those two suites run on macOS today
  with no koto on the host, so their engine cases skip; the smoke job is
  where they run with koto. A script may sit in two floor lists: the runner
  reads each list by itself, and the legs guard takes the union. The smoke
  list is a suite of its own because the setup guard allows one suite in
  two jobs only when their setups match, and here they differ by design.
- `macos-floor.yml`, the scheduled run, moves onto
  `.github/actions/setup-suites`, which replaces the per-suite copied setup
  steps that `check-macos-floor-setup.sh` compares today, and its suites
  that take under two minutes run in one job. The guard is rewritten in the
  same change. Because the scheduled run's matrix is derived from every
  macOS floor call, the smoke suite and the hooks suite join it.
- `cancel-closed-pr-macos-runs.yml` reads the macOS workflow list from that
  script and finds the new file with the per-skill ones. It is also changed
  to cancel only runs created before the close event; today a pull request
  closed and at once reopened can lose the new round's macOS jobs.
- The repair of the scheduled floor and its watchdog is separate work on the
  scheduled floor, outside this design. The move onto the composite waits
  for that work's first part.

That is one more macOS job on a ready pull request than today and none more
on a draft. The macOS queue is not shortened in this stage. The smoke job's
duration is to be measured; its limit is the 40 minutes of every macOS job.

**Second stage (held).** Whether the legs are regrouped, and into what, is
decided on a week of data from the repaired scheduled floor. The candidate
this design carries is the four-slice workflow below; a smaller macOS-only
subset is the other. Nothing of it is built in the first stage.

`macos-floor-pr.yml` would trigger, as above, on the four pull-request
types, on the union of the paths the floor lists name, and also on a push
to main. Its job `macos-floor` would have a job-level condition that a pull
request is not a draft, a `slice: [1, 2, 3, 4]` matrix, and one call:
`check-bash-floor.sh --backend system` with every floor suite named, sliced
by the existing cost-balanced selector over the union. Each floor list gains
the path globs of the workflow it used to belong to, and the runner skips a
list none of whose paths changed. The skill gate's macOS runs (suites and
checks) are floor lists like the others.

The push trigger was missing from this design's first text, which gave the
workflow pull-request triggers only. Most macOS legs also run on a push to
main today, and the coordinate legs run on macOS on pushes only, so a
workflow with no push trigger would have taken those runs away, against the
requirement that every command still runs on each event it runs on today.
The second stage has to state, per suite, what a push to main runs on
macOS, and it has to be no less than today.

That would be 4 macOS jobs on a ready pull request and none on a draft,
where the condition skips the job before it takes a runner. The sizing is
the open problem. At 127 to roughly 190 serial minutes and a 1.7x gain,
each slice was estimated at 19 to 28 minutes, under the 40-minute limit.
With about 236 serial minutes measured before the coordinate suite is
added, the same assumed gain gives about 35 minutes a slice with no margin,
and the gain itself is unmeasured. It has to be measured, and the slice
count derived from it, before this stage is built.

Because the macOS legs would then leave the other workflows, those
workflows' `os` matrices, macOS-only jobs and their `ready_for_review`
triggers would go too. In the first stage they stay. A workflow may drop
`ready_for_review` only when none of its list entries is `ready-only`; no
shirabe Linux suite is conditional on draft state today, and the layout
guard keeps the two in step. Marking a pull
request ready then starts the macOS workflow and the workflows that have a
draft condition of their own, and no longer reruns every Linux suite on the
same commit. `check-skill-gate.yml` keeps a one-element `os:
[ubuntu-latest]` matrix so `skill-gate (ubuntu-latest)` keeps its name.
All of that paragraph belongs to the second stage. In both stages
`macos-floor.yml` and `macos-floor-pr.yml` share their setup through
`.github/actions/setup-suites`.

#### Alternatives Considered

**Move macOS legs to push-to-main and the daily run.** Zero macOS jobs on
pull requests; `check-coordinate-scripts.yml` already does this. Rejected
because it changes when a bash 3.2 or BSD regression is seen, from before
merge to after, and the requirements keep every macOS suite on ready pull
requests. The staged decision does not adopt it either: the first stage
keeps every leg where it is.

**Build the four-slice workflow now.** This design's first choice, and the
second stage's candidate above. Not built now because its sizing rested on
an unmeasured gain and one sample that a later measurement nearly doubled,
and because its first text dropped the macOS runs on pushes to main.

**Keep the legs in their workflows with fewer slices.** No new workflow.
Rejected because twelve workflows with one macOS leg each is already twelve
jobs.

**Run the floor suites in the docker bash 3.2 image on Linux.** No macOS
slots at all. Rejected because the image has GNU tools; it catches bash 3.2
regressions and misses BSD ones.

**Two macOS slices.** Leaves three slots for other repositories. Rejected
because 190 serial minutes at 1.7x is 56 minutes a slice.

## Decision Outcome

**Chosen: 1 (group by setup, skill gate as the one runner) + 2 (shared runner
library) + 3 (one block, run-ID fallback) + 4 (seven koto jobs) + 5 (macOS
in two stages: legs kept and one smoke job now, the four-slice workflow
held)**

### Summary

shirabe goes from 59 pull-request workflows to about a dozen, and from a
median of 69 jobs per push to 14 on Linux. On macOS a ready pull request
starts, in the first stage, the legs it starts today plus one smoke job; the
workflow count stays above a dozen until the second stage, because the
per-skill workflows that carry a macOS leg remain as macOS-only jobs. Five
jobs stay exactly as they are because their names are
contracts. One new job, `static-checks`, runs every check that needs only a
checkout, about sixty former jobs, from a list file. `build-and-test` grows
to hold everything that needs the `shirabe` binary or the newest koto and
isn't a skill's suite. The floor workflow drops from nine jobs to two. The
skill gate's four suite slices become the only place a skill's script suites
run on the newest koto on Linux; the per-skill workflows that ran the same
suites a second time lose their Linux jobs, and the gate's selection widens
to the paths those workflows watched so no change runs fewer suites than
before. The macOS legs stay in their workflows for the first stage, on
ready pull requests and on pushes to main as today, and one `macos-smoke`
job joins them on ready pull requests. Whether they later leave their
nineteen workflows for one, sliced four ways and skipped on drafts, is the
held second-stage decision.

The runners change to make that safe. A shared library gives all four of
shirabe's runners concurrent execution with per-suite captured output, a log
group and an error annotation per suite, a summary table with `passed`,
`failed` and `skipped`, and path-based skipping against a base commit. Every
suite runs after a failure and the job fails at the end. A trailing step
reports `not run` when setup broke before the runner started. Suites that
need the machine to themselves are flagged in the list and run after the
concurrent batch.

koto goes from 33 jobs per push to 10. `validate.yml` keeps `tests`, `msrv`
and `cloud-integration` as they are, merges ten small checks into
`static-checks`, three debug-profile suites into `debug-suites`, and the
twelve release-build jobs into one `release-suites` job that builds once and
runs the compatibility scripts against three old releases installed side by
side. The `validate` aggregator keeps its name and its strictness.

All four repositories get the same concurrency block on every pull-request
workflow, keyed on the workflow name and the pull-request number, falling
back to the run ID so that no run outside a pull request ever shares a
group. Reusable workflows get none. niwa and bunki get nothing else.

### Rationale

The decisions lean on each other. The job budget only closes because the
skill gate's duplicate goes (Decision 1), and merged jobs only stay under 25
minutes because the runners use the cores (Decision 2). Moving macOS into
its own workflow (Decision 5, second stage) is what would let the Linux
workflows drop their `ready_for_review` rerun and their `os` matrices; while
that stage is held, a workflow that still carries a macOS leg keeps both.
The concurrency block is uniform either way (Decision 3). koto needs none of the
concurrency machinery, because its problem is twelve copies of one build,
so it gets a serial runner with the same reporting contract (Decision 4).

The trade accepted throughout is isolation for throughput. A suite that
misbehaves can now disturb its neighbours in a job, and a job's failure
needs one more click to find the suite. The reporting contract and the
`alone` flag are there to keep that trade small, and the acceptance tests
exercise both.

## Solution Architecture

### Overview

Three kinds of change, in four repositories:

1. A concurrency block on every pull-request workflow (all four).
2. Fewer, larger jobs driven by suite lists (shirabe and koto).
3. Runner and guard changes that make larger jobs safe to read and safe to
   change (shirabe, and a small runner in koto).

### Components

**shirabe**

```
.github/actions/setup-suites/action.yml        local composite: jq, yq, rust, cache, shirabe build, tsuku, koto
.github/actions/setup-floor-koto/action.yml    local composite: floor koto release, exact-version assert
.github/workflows/ci-static.yml                job static-checks
.github/workflows/build-and-test.yml           job build-and-test (widened)
.github/workflows/check-koto-entry-floor.yml   job entry-floor, slice [1, 2]
.github/workflows/check-skill-gate.yml         jobs skill-gate-suites (slice [1..4]), skill-gate
                                               (since shirabe#3483 also skill-gate-checks, beside the slices)
.github/workflows/macos-floor-pr.yml           first stage: job macos-smoke, ready pull requests only
                                               (second stage, held: job macos-floor, slice [1..4], also on push to main)
.github/workflows/check-*-scripts.yml and the other per-skill files with a macOS leg
                                               first stage: kept as macOS-only jobs, events unchanged
.github/workflows/macos-floor.yml              schedule and dispatch; setup through the composite; short suites in one job
.github/workflows/macos-floor-watchdog.yml     cancellation for its pull-request dry run only
.github/workflows/cancel-closed-pr-macos-runs.yml  standard concurrency block; cancels only runs created before the close
.github/workflows/validate-pr-body.yml         unchanged but for concurrency
.github/workflows/check-skill-requires.yml     unchanged but for concurrency
.github/workflows/validate-lifecycle.yml       unchanged but for concurrency
.github/workflows/validate-shirabe-docs.yml    unchanged but for concurrency
scripts/lib/suite-run.sh                       concurrency, capture, groups, annotations, summary, skip
scripts/run-suites.sh                          gains --list and --report-not-run; calls the library
skills/coordinate/scripts/run-tests.sh         calls the library
scripts/check-skill.sh                         step 4 calls the library for reporting
scripts/check-bash-floor.sh                    calls the library; lists gain paths
scripts/skill-gate.sh                          suite part selects by each skill's path list
scripts/ci/static-checks.list                  one entry per former job's command
scripts/ci/build-and-test.list
scripts/ci/entry-floor.list
scripts/ci/skill-paths.tsv                     skill -> former workflow path globs
scripts/bash-floor/*.list                      first stage: one new smoke list; the others unchanged
                                               (second stage, held: gain paths; `workflow:` lines name the new file)
scripts/ci/former-filters.tsv                  recorded: former workflow and job -> events, path filter
scripts/check-ci-layout.sh                     new guard: concurrency block, unique names, permissions,
                                               list coverage, paths no narrower than former-filters.tsv
.claude/shirabe-extensions/verification-map.json  always_required names the two merged jobs
```

**koto**

```
.github/workflows/validate.yml                 seven jobs
.github/workflows/validate-plugins.yml         one job
.github/workflows/eval-plugins.yml             one job
(every pull-request workflow)                  concurrency block
scripts/ci/run-suites.sh                       serial runner, same reporting contract
scripts/ci/static-checks.list, debug-suites.list, release-suites.list
scripts/check-workflow-reservations.sh         unchanged; the change is reported under its rules
.claude/shirabe-extensions/work-on.md          job names updated
```

**niwa, bunki**: the concurrency block in five and one workflow files.

### Key Interfaces

**Suite list entry** (`scripts/ci/*.list`, both repositories). One line per
entry, fields separated by ` | `:

```
<name> | <events> | <paths> | <flags> | <command>
```

- `name`: unique in the file; what the summary and annotations print. For an
  absorbed job, the former job's identifier, so the reviewer's table is a
  join on this field.
- `events`: a comma-separated subset of `pr`, `push`, `schedule` and
  `dispatch`; the events the former job ran on.
- `paths`: comma-separated globs from the former workflow's filter, or `*`.
- `flags`: `-`, or any of `alone`, `ready-only`.
- `command`: run with `bash -c` from the repository root.

Blank lines and lines starting with `#` are ignored. A malformed line is a
usage error (exit 2) before anything runs.

**Runner environment** (shirabe; koto's serial runner reads `SUITE_EVENT`,
`SUITE_READY` and `GITHUB_STEP_SUMMARY` only, and always runs entries in file
order):

| Variable | Meaning |
|---|---|
| `SUITE_JOBS` | suites at once; default 1 |
| `SUITE_BASE` | 40-hex commit to diff against for path skipping; unset runs everything |
| `SUITE_EVENT` | `pr`, `push`, `schedule` or `dispatch`; entries for other events are left out |
| `SUITE_READY` | `1` on a ready pull request; `ready-only` entries are skipped otherwise |
| `SUITE_SLICE` | `i/n`, unchanged |
| `GITHUB_STEP_SUMMARY` | when set, the summary table is appended there |

Exit codes: 0 all passed or skipped; 1 a suite failed; 2 usage or a list the
runner refuses.

**Summary table**: columns `suite`, `result`, `seconds`; results are exactly
`passed`, `failed`, `skipped`, `not run`.

**Concurrency block**: the block chosen under Decision 3 (the one with
`github.run_id`), byte for byte.

**Verification map**: `always_required` names `ci-static.yml` /
`static-checks` and `build-and-test.yml` / `build-and-test`; the `check-skill`
hosted entry is unchanged.

### Data Flow

On a pull-request event each remaining workflow starts if its path filter
matches. The workflow passes the base commit (the first parent of the merge
commit, as the skill gate computes it today) as `SUITE_BASE`, the event as
`SUITE_EVENT`, and the draft state as `SUITE_READY`. Setup steps run. The
runner reads its list, drops entries for other events, marks entries whose
paths didn't change `skipped`, runs the rest up to `SUITE_JOBS` at a time,
then the `alone` entries, prints each suite's captured output in a group,
writes annotations and the summary, and exits. If a setup step failed, the
trailing step writes the `not run` summary. A newer event for the same pull
request and workflow cancels the run through its concurrency group.

On a push to main the same lists run with `SUITE_EVENT=push`, the previous
commit as base, and no cancellation. Scheduled and dispatched runs set
`SUITE_EVENT` accordingly and no base, so nothing is skipped. A push to main
also runs the macOS legs it runs today, from the workflows that hold them;
the smoke job does not run on a push.

Workflows that still have a draft-conditional entry (koto's `validate.yml`)
keep `ready_for_review` and `converted_to_draft` among their trigger types,
so a `ready-only` entry runs when a draft is marked ready with no new push.

## Implementation Approach

The repositories are independent; nothing in one waits on another. The
phases below are an order of work, not a list of pull requests. How they map
to pull requests is the plan's call, with one constraint: within shirabe each
phase leaves CI green, so a phase can merge alone.

### Phase 1: concurrency everywhere

Add the block to every pull-request workflow in niwa, bunki, koto and
shirabe; switch shirabe's twenty existing blocks and the guard's pinned
string to the run-ID fallback; adjust the watchdog. This is safe to land
first and by itself removes superseded runs.

Deliverables:
- concurrency blocks in four repositories
- shirabe guard: every pull-request workflow carries the block; names unique

### Phase 2: shirabe runner library, layout guard and composites

Write `scripts/lib/suite-run.sh` and move the four runners onto it, with
tests for concurrency, capture, annotations, summary, `alone`, skipping and
`--report-not-run`. Record every pull-request job's events and path filter
in `scripts/ci/former-filters.tsv` while the workflows still exist, and
write `check-ci-layout.sh` against it. The guard has to be in place before
any workflow is deleted. Add the two composite actions; workflows adopt them
as Phases 3 and 4 rewrite them, so no guard that compares setup steps sees a
half-converted state.

Deliverables:
- `scripts/lib/suite-run.sh` and its test
- `run-suites.sh --list`, `--report-not-run`
- `scripts/ci/former-filters.tsv`, `scripts/check-ci-layout.sh` and its test
- `.github/actions/setup-suites`, `.github/actions/setup-floor-koto`

### Phase 3: shirabe static and build jobs

Write `static-checks.list` and `build-and-test.list` from the former
workflows, create `ci-static.yml`, widen `build-and-test.yml`, delete the
absorbed workflow files, update the verification map and the guards that
read the deleted files.

Deliverables:
- `ci-static.yml`, the two lists, about 40 workflow files removed
- updated guards and verification map

### Phase 4: shirabe skill gate, floor and macOS

Four steps built now, each of which leaves CI green, and one held. First,
add `skill-paths.tsv` and the gate's wider suite selection, show identity
per skill, delete the per-skill workflows' Linux jobs, and change the floor
guards to accept the macOS-only jobs that are left. Second, write
`entry-floor.list` and reduce the floor workflow to two slices. Third, once
the first part of the separate work on the scheduled floor is in, move
`macos-floor.yml` onto the composite, fold its short suites into one job,
rewrite `check-macos-floor-setup.sh` in the same commit, and make the
cancel-on-close job leave runs created after the close alone. Fourth,
create `macos-floor-pr.yml` with the `macos-smoke` job and its floor list.

Held for the second-stage decision: turn `macos-floor-pr.yml` into the
four-slice workflow, with its push-to-main runs stated, remove the `os`
matrices, the macOS-only jobs and the `ready_for_review` triggers they
needed, and update the floor guards in the same commit.

Deliverables:
- `check-skill-gate.yml`, `scripts/ci/skill-paths.tsv`
- `check-koto-entry-floor.yml`, `scripts/ci/entry-floor.list`
- `macos-floor.yml` on the composite; the cancel-on-close fix
- `macos-floor-pr.yml` with `macos-smoke`; one smoke floor list
- updated `check-suite-slices.sh`, `check-macos-floor-legs.sh`,
  `check-macos-floor-setup.sh`, `check-bash-floor_test.sh`
- held: per-skill workflows removed; floor lists with paths

### Phase 5: koto regrouping

Write koto's runner and lists, regroup `validate.yml`,
`validate-plugins.yml` and `eval-plugins.yml`, update `work-on.md` and the
comments that name jobs, and carry the `## Workflow changes` section koto's
own rules ask for.

Deliverables:
- `validate.yml` with seven jobs; the two plugin workflows with one each
- `scripts/ci/run-suites.sh` and three lists

### Phase 6: evidence

On each regrouping pull request: the former-job table, job counts and
durations from real runs, the failure-reporting scratch commits, the
required-check re-trigger tests, and the note on the earlier suite-split PRD.

Deliverables:
- pull request descriptions carrying the evidence the PRD asks for
- note in `docs/prds/PRD-shirabe-ci-suite-split.md`

## Security Considerations

The design adds no privilege boundary. Pull-request code already runs in
these jobs, and a fork's pull request gets a read-only token and no secrets.
What changes is concentration: fewer jobs, each holding more suites, with
list files deciding what runs. Five rules follow.

**Triggers.** Every new or merged workflow uses `pull_request`, never
`pull_request_target`, `workflow_run` or a comment trigger with a head
checkout. Event values such as the base commit and the draft flag reach
scripts through `env:`, not through expression text inside a `run:` block.

**Permissions and secrets.** A merged job gets the narrowest permissions any
member had, and no job that needs a write scope or a secret is merged with
jobs that don't. In shirabe, `cancel` (`actions: write`) and `watchdog`
(`actions: write`, `issues: write`) stay in their own workflows and don't use
the shared setup action; the watchdog's pull-request run stays a dry run. In koto,
`cloud-integration`, the one job with secrets, stays byte-identical, and
koto's own check flags any change to a job that mentions secrets. Every merged job
declares `permissions: contents: read` explicitly, and the layout guard
checks it, so a pull request from a branch of the repository gets no wider
token than a fork's. The token is passed to the setup steps that need it
(`tsuku install`) and to the runner step only in a job whose suites call the
API, which the pull request names.

**List files decide what runs.** A list entry's events, paths and flags can
turn a suite off, and a skipped suite doesn't fail the job. The lists, the
runner library and the skill path table are therefore reviewed like workflow
files. The layout guard fails when a suite under `scripts/` or a skill's
`scripts/` is run by no list and not by the skill gate, and when an entry's
paths are narrower than the filter of the workflow it came from, which the
guard holds as recorded data. Path skipping fails closed, and a change to any
file that decides what runs turns skipping off for that run. A pull request
can still edit a list, or the guard, to drop a suite on itself, exactly as it
could edit a workflow file before; the diff shows it, and the required checks
aren't driven by lists.

**Supply chain.** The two composite actions are local to the repository and
keep every third-party action they call pinned as it is pinned today; inputs
reach their scripts through `env:`. No new third-party action is added. The
old koto releases, yq and MinIO stay at their pinned versions with the
checksum verification the current jobs do. The reusable workflows other
repositories consume at `@main` keep their inputs, job identifiers and
permissions, so this change alters nothing in those repositories' trust.

**Output handling.** Step summaries and annotations on a public repository
are public. The runner writes suite names, results and timings to the
summary, and puts a failed suite's last lines only in the log group, where
they already appear today. It stops captured suite output from issuing
workflow commands by wrapping each suite's output in a `::stop-commands::`
pair with a fresh random token, and it escapes `%`, newlines and `:` in the
suite name it writes into an annotation or a group title, and `|` in the
summary table. Suite names come from list files and match
`^[A-Za-z0-9._() /-]+$`; the runner refuses any other. A job that holds a secret
uses no excerpt at all.

Cancellation needs no further guard. A pull-request author can cancel only
runs of their own pull request, which they could already do by pushing; runs
on a default branch, a schedule or a dispatch are never in a group a pull
request can reach, since groups are keyed on unique workflow names and the
pull-request number; and a cancelled required check blocks until the newer
run reports.

**Residual risk.** Three things are accepted. Suites in one job are no
longer isolated from each other: one can write the job's environment files,
change a tool on PATH or use `sudo`, and so affect suites that run after it.
That was possible within a job before and now reaches more suites; it is
code under review in a public repository with a read-only token. Review of
the list files is by convention, since this work may not add a ruleset or a
code-owner requirement. And the layout guard runs from the pull request's
own tree, so it catches a suite dropped by accident, not one dropped on
purpose.

## Consequences

### Positive

- One push starts 14 Linux jobs in shirabe instead of a median of 69, and 10
  in koto instead of 33.
- Runner-minutes fall: koto from about 74 to about 37 per push, and
  shirabe's coordinate-touching push from 341 to roughly 150 job-minutes,
  because duplicate suite runs and about forty job setups go away.
- A superseded run frees its slots at once in all four repositories.
- Marking a pull request ready no longer reruns every Linux suite, once the
  second stage removes the macOS legs from the Linux workflows. In the first
  stage a workflow that holds both still reruns on that event.
- Every job that runs several suites reports the same way, and its list is
  one file a contributor can run locally.
- `bash-sh-reproduction` in koto starts blocking merges when it fails.
- The scheduled macOS floor shares its setup with the pull-request jobs
  through one composite action, and a pull request closed and reopened no
  longer loses its new macOS jobs.
- The skill-session and koto-open suites run on macOS with koto installed
  for the first time, in the smoke job.

### Negative

- The macOS queue is unchanged in the first stage, plus one smoke job: a
  ready pull request still asks for more macOS jobs than the 5 slots of the
  time. The drop from 27 legs to 4 jobs is the held second stage's, if that
  is what the decision picks.
- A failing suite is one click further away: the job is red, and the suite
  is in the summary.
- Suites share a machine. A suite that leaks state, or that is sensitive to
  load, can fail its neighbours or itself.
- Four `skill-gate-suites` slices start on every matching push even when
  three have nothing to run.
- The lists duplicate knowledge that used to be in workflow YAML, and the
  guards have to learn to read them.
- shirabe's change is large: about 45 workflow files removed and a dozen
  guards edited.
- The verification route now waits on the whole `static-checks` and
  `build-and-test` jobs where it waited on three small ones.
- Open pull requests keep failing verification against the old map until
  they merge main.
- koto's first runs after the change start with cold caches.
- Estimated job times rest on a 2x concurrency gain measured once.

### Mitigations

- The summary table and error annotations name the suite, and acceptance
  includes scratch commits that prove it for one failure, two failures and a
  setup failure.
- The `alone` flag takes a load-sensitive suite out of the concurrent batch,
  and acceptance requires three runs on one commit to agree per suite.
- Two spare jobs under the ceiling of 16 absorb a group that has to split.
  If a job's median passes its limit, the slice count of that job goes up by
  one from the spare; if the spare is gone, the work stops and the budget
  goes back to the PRD.
- A new guard, `check-ci-layout.sh`, checks that every `*_test.sh` under
  `scripts/` and `skills/*/scripts/` is run by some list or by the skill
  gate, so a suite can't fall out of CI when a workflow is deleted.
- Phase 1 lands first and is small, so the cancellation benefit doesn't wait
  on the regrouping.
- The pull request that merges the map change says that open pull requests
  need to merge main.
