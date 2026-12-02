---
status: Complete
question: |
  Can the shared release workflow reuse the check results already recorded on
  the exact commit being released, and re-run only what never ran green
  there, for every repository that releases through it? What is the smallest
  conventional change that does it?
timebox: "1 session, read-only: workflow files and the Actions API, no new runs"
---

# SPIKE: Release check reuse

## Status

Complete. Each claim below is graded: **measured** (read from the GitHub API
on 2026-12-02), **read** (verified by reading a workflow or script), or
**inferred**.

## Question

A release should be green on the commit it ships, and it shouldn't pay again
for checks that already passed on that commit. `release.yml` is shared, but
the checks are each repository's own. What does each repository's release
run or wait on today, what is already recorded on its release commits, and
what is the smallest way for the shared workflow to reuse those results?

## Context

shirabe, tsuku, niwa and koto cut releases through shirabe's
`.github/workflows/release.yml`. shirabe calls it at `@main`; tsuku, niwa and
koto pin it at v0.21.0 (read). All four dispatch with `ref=main`, a branch
name, and `/shirabe:release` passes `-f ref=main` too (read). bunki has its
own goreleaser tag workflow and no release yet (measured).

`release.yml` stamps, tags and publishes. It runs no tests and reads no check
(read). The release's CI gate lives in the skill: `head-ci.sh` reads
`actions/runs?head_sha=<sha>&event=push` for local HEAD. Each repository can
also declare release checks in `.claude/shirabe-extensions/release.md`. Only
shirabe declares any, and only one of them re-runs tests:
`scripts/release-floor-check.sh`, the macOS bash 3.2 floor (read).

## Approach

For each releasing repository we read every workflow under
`.github/workflows` down to the commands each job runs, by event. We then took
its last three releases and read the runs, check-runs and commit statuses
recorded on the commit each release was cut from, and on the tag commit.

## Findings

### Reuse is already the norm; the gate is the problem

Nothing re-runs tests at release except shirabe's floor (read). On the last
three shirabe releases the floor was always freshly dispatched. v0.61.0 took
35 suite jobs and 3h51m to get 20 suites green, and a scheduled floor then
re-ran 15 already-green suites on the same commit (measured). koto's and
niwa's source commits were already green before each release (measured).

The gate those releases passed through doesn't read the record reliably:

- tsuku v0.15.5 was released after a scheduled Tests run went red on its
  source commit, following an older green on the same commit. `head-ci.sh`
  reads push runs only, so it can't see either (measured).
- tsuku v0.15.6 was cut while Tests was red on its source commit (measured).
- tsuku v0.15.4's source commit had no Tests run at all, because path filters
  skipped it (measured).
- niwa v0.44.0 was published 33 minutes before its macOS test job started
  (measured). `head-ci.sh` treats a queued job as "go on" and a cancelled job
  as "not counted" (read).
- On tsuku's newest main commit, `actions/runs?head_sha=` returned 0 runs
  while `commits/<sha>/check-runs` listed 90 (measured). `head-ci.sh` reads an
  empty list as "no push run" and exits 0 (read).

No repository posts commit statuses. Every result on every commit is a
GitHub Actions check-run (measured).

### What the record looks like

| Repository | Release commit vs tag | Results on the release commit before release |
|---|---|---|
| shirabe | tag is a version-stamp commit on top of the source | push suites green; macOS floor never green before dispatch (measured) |
| tsuku | stamp commit on top of the source | mixed: red, newer-red-over-green, missing (measured) |
| niwa | no stamp script, tag is the source commit | Linux green; macOS green except v0.44.0, still queued (measured) |
| koto | stamp commit on top of the source | all push runs green on all three (measured) |
| bunki | no releases | newest main: one CI run, five jobs green (measured) |

Tag and stamp commits are new commits with no test result (measured). Reuse
has to key on the source commit the release was cut from.

Two details shape the read:

- A run that tests a commit through a workflow input, like the floor's
  `inputs.ref` dispatch, records its check-runs on main's tip at dispatch
  time, not on the commit it tested (read, measured on shirabe). Only a run
  whose own head is the release commit leaves a result on it.
- Check-run names can repeat across workflows on one commit. tsuku's
  "Matrix" appears in both Tests and Sandbox Tests (measured).

### "Release from any commit" isn't there yet

On shirabe main, `release.yml`'s `ref` is "Branch to release from". It checks
out the branch tip when the job starts and pushes the stamp commits back to
it (read). The commit the gate checks and the commit the job tags can differ
if main moves in between, as it did during v0.60.0, which ran two full floors
(measured). No step passes one exact commit through.

## Recommendation

**Go.** Add one read-only step to the shared `release.yml`, and have each
repository declare its required checks in its own caller.

### The shared step (shirabe `release.yml`)

Two new inputs:

- `sha`: the full commit being released.
- `required-checks`: newline-separated check-run names.

A first step, before checkout, reads `repos/<repo>/commits/<sha>/check-runs`
(paginated, all events) and takes, for each required name, the check-run
with the newest `started_at`. It refuses the release, naming each check,
unless every one is `completed` with conclusion `success`. Missing, pending,
cancelled, failed or skipped all refuse.

After checkout, the job refuses if `HEAD` isn't `sha`, so the tag lands on the
commit that was read.

That is the whole mechanism. The step never dispatches anything. A green
result on the commit is reused simply by being read, and a newer red always
wins over an older green. An empty `required-checks` keeps today's behaviour,
so repositories adopt it one at a time. It uses only the check-runs API and a
hosted runner.

`/shirabe:release` passes `sha=$(git rev-parse HEAD)` and keeps dispatching
`ref=main`. A refusal names the missing or red check, and the releaser runs
that workflow on main and dispatches again.

### Where each repository declares its required set

Each repository lists the names in the `required-checks:` input of its own
caller, `prepare-release.yml` (tsuku: `release-prepare.yml`). The list is
reviewed with the workflow, and CI reads it without parsing a document. Each
repository chooses its own list. The starting sets below cover what its CI
already runs on push to main, so the release requires at least what it has
been waiting on (inferred):

| Repository | Change | Starting required set |
|---|---|---|
| shirabe | pass `sha` and `required-checks` | Build and Test jobs, rustfmt, and the 20 `macOS floor: <suite>` jobs |
| tsuku | bump the pin from v0.21.0; pass both inputs; rename one of the two "Matrix" jobs so names are unique | the Tests jobs (unit, lint, functional, Linux integration) and the integration and sandbox jobs it runs on push |
| niwa | bump the pin; pass both inputs | `Test (ubuntu-latest)`, `Test (macos-latest)` |
| koto | bump the pin; pass both inputs | `validate` (the aggregate check-run) |
| bunki | none now: it doesn't use the shared workflow and has never released | would require its five CI jobs if it adopts it |

### shirabe#2424 folds in as the first instance

shirabe's floor is the one check a release runs when it's missing. The floor
check keeps that job, using the same rule as the shared step:

- It reads the 20 `macOS floor: <suite>` check-runs on the release commit,
  newest per suite.
- Every suite green: it passes without dispatching. This removes the
  scheduled-run and push-leg repeats measured above.
- Any suite red: it fails.
- Otherwise it dispatches `macos-floor.yml` with `ref=main`, and only when
  main's head is the release commit, so the run's results land on that
  commit and the shared step can see them. When main has moved on, it stops
  and says so.

One correction to #2424 as written: it would accept any floor run whose
`head_sha` is the release commit. A floor run dispatched with `inputs.ref`
tested another commit, so it must not count.

### Duplication: a separate per-repository list

These repeats don't touch the gate. Each fix below is that repository's own
change.

| Repository | Repetition (measured unless noted) | Cheapest fix | Saving |
|---|---|---|---|
| shirabe | Scheduled floor re-ran 15 green suites on v0.61.0's commit | First job of `macos-floor.yml` on schedule skips when every suite is green on `github.sha` | 15 macOS suite jobs on that commit |
| shirabe | `script-cases.py --all` ran at least 4 times in CI on one release commit, plus once more in the release eval check (CI runs inferred from the gate rules) | Eval check reads the floor's skill-gate result for the commit and only labels and stamps | 1 full run per release |
| shirabe | 5 push workflows re-run on the version-only advance commit each release | `paths-ignore` the two plugin JSON files on those push triggers | 5 runs per release |
| koto | `validate` and `benches` re-run on the dev and pin commits after each release | skip push runs on `chore(release):` commits by github-actions[bot] | v0.45.0: validate 18 + 40 min, benches 23 + 22 min |
| koto | Scheduled benches landed on a commit that already had a push run in 10 of 10 cases | skip-on-green first job, as for the floor | 10 of 10 scheduled runs |
| koto | Six cost tests run in both the coverage job and the release-suites job (read) | exclude them from the coverage job's nextest filter | 6 test binaries per run (not timed) |
| tsuku | The 9 `ci.linux` tool installs ran 3 to 5 times on one commit (Tests push and nightly, Scheduled Tests, Sandbox Tests) | Scheduled Tests and the nightly Tests skip when push Tests is green on `github.sha` | 2 to 4 repeats of 9 installs per commit |
| tsuku | Two recipe validators re-run on every tag push | `branches: [main]` on their push triggers | 2 runs per release |
| niwa | The 19 non-godog tests in `test/functional` run twice in every Test job (read; not timed) | `-run TestFeatures` in the `test-functional` target | 19 tests per job, both OSes |
| bunki | The fixture tests run twice per core leg, and the UI builds twice (read) | drop the named fixture step, or exclude it from `go test ./...` | not timed |

The PR-head run and the squash-merge run are on different commits whose
trees differ (measured on niwa and koto), so reuse under the exact-commit rule
can't remove that repeat.

### What stays unmeasured

- Total runner minutes the gate and the list would save across a month. Only
  the per-case figures above were measured.
- How often the runs-list lag that hid tsuku's 90 check-runs occurs. It was
  seen once, and the check-runs read the recommendation uses doesn't depend
  on it.
- Why macOS legs were cancelled on shirabe and niwa push runs. That decides
  whether a cancelled leg is a person's call or runner loss. The gate refuses
  either way.
- How often a path-filtered commit is released with a required check
  missing. Seen once in nine releases (tsuku v0.15.4); the gate refuses it.
- The starting required sets above are inferred from each repository's
  push triggers, not confirmed by its maintainers.
- What failed on tsuku `8c4b782` (v0.15.6) and koto's dev commit
  `4dc5e61`: flake or regression. Job logs weren't read.
