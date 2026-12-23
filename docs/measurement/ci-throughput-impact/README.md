# CI throughput: one week after

This page compares GitHub Actions in shirabe, koto, niwa and bunki over two
seven-day windows: before the CI throughput work (2026-11-24 to 2026-11-30)
and after it (2026-12-03 to 2026-12-09). It was produced on 2026-12-10 for
shirabe#2497; that day was still running, so the after window stops at the
end of 2026-12-09 and both windows hold seven full days. Every figure comes
from the GitHub REST API through the two scripts beside this page, and the
method section says how to run them again.

## What changed and what didn't

In shirabe, a pull-request push now starts fewer than half the jobs it did
(median 53 before, 25 after; 90th percentile 86 to 36), and the time from a
push to its last check finishing halved too (median 62 to 30 minutes, 90th
percentile 168 to 58). Jobs mostly stopped waiting for a runner: the median
queue time fell from 764 seconds to 2 in shirabe and from 480 to 2 in koto.
The longest waits shrank but didn't vanish; shirabe's 90th percentile is
still 601 seconds.

koto went from 33 jobs per push to 11. Its median push finished a little
sooner (27 to 23 minutes) and its 90th percentile much sooner (129 to 31),
though the after window holds only 13 koto pushes. niwa's job count stayed at
a median of 5; its macOS minutes per pull request went up (median 20 to 37),
all from `test.yml`, while it ran more than twice as many pull requests.
bunki had four pull-request pushes before and none after, so it has no after
figures to compare.

macOS use moved rather than ending. shirabe's pull-request macOS minutes fell
from 21,567 to 14,558, and the after window's are almost all
`check-skill-gate.yml` (14,251 minutes). The macOS floor on main dropped from
21 to 14 jobs per run and its median wall time from 130 to 57 minutes.

Four jobs still run past their limits. `macOS floor: coordinate` ran over 40
minutes in all 17 of its after-window runs (median 57). `static-checks` went
over 25 minutes 19 times out of 236 and `build-and-test` 10 times out of 187.
`macOS floor: rule-registry` went over 40 once in 17 runs, and its median
is now under 2 minutes.

The two newest pieces haven't been exercised yet. No shirabe pull-request head
pushed after the local sign-off skip merged carries a sign-off, so nothing was
skipped on one and no minutes were saved. After build-and-test-hosted's early
exit merged on 2026-12-07, one pull-request job of it ran, and it ran its
setup, so the early exit saved 0 minutes in this window. One job is too few
to say what the early exit will save.

These figures compare two weeks; they don't separate one change from
another. The move to the larger runner limits landed before the after window,
along with the job reductions, so the queue-time drop can't be split between
them from these numbers. The before window also includes the US Thanksgiving
holiday.

## Figures

Before is 2026-11-24 to 2026-11-30, after is 2026-12-03 to 2026-12-09, both
in UTC. Percentiles are nearest-rank.

### Jobs started per pull-request push

The first three columns leave out pushes with a cancelled run (see the
method); the last three count every push, to show what that rule changes.

| Repository | Window | Pushes counted | Median | 90th percentile | Every push: count | Every push: median | Every push: 90th percentile |
|---|---|---|---|---|---|---|---|
| shirabe | before | 193 | 53.0 | 86.0 | 337 | 54.0 | 89.0 |
| shirabe | after | 124 | 25.0 | 36.0 | 202 | 24.0 | 36.0 |
| koto | before | 100 | 33.0 | 39.0 | 103 | 33.0 | 39.0 |
| koto | after | 13 | 11.0 | 13.0 | 16 | 11.0 | 15.0 |
| niwa | before | 38 | 5.0 | 7.0 | 38 | 5.0 | 7.0 |
| niwa | after | 60 | 5.0 | 12.0 | 86 | 5.0 | 12.0 |
| bunki | before | 4 | 1.0 | 1.0 | 4 | 1.0 | 1.0 |
| bunki | after | 0 | no pull-request pushes | no pull-request pushes | 0 | | |

### Push to all checks finished (minutes)

| Repository | Window | Pushes counted | Median | 90th percentile | Every push: count | Every push: median | Every push: 90th percentile |
|---|---|---|---|---|---|---|---|
| shirabe | before | 193 | 62.4 | 167.6 | 337 | 66.8 | 164.4 |
| shirabe | after | 124 | 30.0 | 57.9 | 197 | 28.9 | 62.5 |
| koto | before | 100 | 26.6 | 129.1 | 103 | 27.5 | 129.1 |
| koto | after | 13 | 22.9 | 30.9 | 16 | 23.6 | 30.9 |
| niwa | before | 38 | 11.2 | 29.4 | 38 | 11.2 | 29.4 |
| niwa | after | 60 | 12.5 | 15.2 | 86 | 12.1 | 15.3 |
| bunki | before | 4 | 0.2 | 0.2 | 4 | 0.2 | 0.2 |
| bunki | after | 0 | no pull-request pushes | no pull-request pushes | 0 | | |

### Queue time per started job (seconds)

| Repository | Window | Jobs | Median | 90th percentile | Max |
|---|---|---|---|---|---|
| shirabe | before | 19431 | 764 | 3067 | 16287 |
| shirabe | after | 5687 | 2 | 601 | 5462 |
| koto | before | 3924 | 480 | 3723 | 9022 |
| koto | after | 230 | 2 | 203 | 1405 |
| niwa | before | 260 | 3 | 451 | 1760 |
| niwa | after | 700 | 2 | 5 | 657 |
| bunki | before | 4 | 2 | 3 | 3 |
| bunki | after | 0 | no jobs | no jobs | no jobs |

### Runner minutes per pull request

| Repository | Window | Pull requests | Median | 90th percentile | Total | macOS median | macOS 90th percentile | macOS total |
|---|---|---|---|---|---|---|---|---|
| shirabe | before | 117 | 412.2 | 2187.9 | 85420 | 117.6 | 451.8 | 21567 |
| shirabe | after | 86 | 252.9 | 1270.8 | 40607 | 56.9 | 463.9 | 14558 |
| koto | before | 50 | 130.7 | 357.7 | 8132 | 0.0 | 0.0 | 0 |
| koto | after | 12 | 49.1 | 113.5 | 805 | 0.0 | 0.0 | 0 |
| niwa | before | 16 | 42.0 | 98.1 | 769 | 20.2 | 30.1 | 255 |
| niwa | after | 36 | 66.9 | 130.6 | 2201 | 36.8 | 46.0 | 1006 |
| bunki | before | 2 | 0.2 | 0.4 | 0 | 0.0 | 0.0 | 0 |
| bunki | after | 0 | no pull requests ran CI | | | | | |

### Pull-request macOS minutes by workflow (three largest)

| Repository | Window | Workflow | macOS minutes |
|---|---|---|---|
| shirabe | before | `check-skill-gate.yml` | 8029 |
| shirabe | before | `check-rule-registry.yml` | 6109 |
| shirabe | before | `check-work-on-scripts.yml` | 3419 |
| shirabe | after | `check-skill-gate.yml` | 14251 |
| shirabe | after | `check-coordinate-reconcile-scripts.yml` | 191 |
| shirabe | after | `check-work-on-scripts.yml` | 36 |
| niwa | before | `test.yml` | 255 |
| niwa | after | `test.yml` | 1006 |

### macOS floor runs on main

Only shirabe has a macOS floor workflow.

| Repository | Window | Runs | Conclusions | Jobs started per run (median) | macOS jobs per run (median) | Wall time median (min) | Wall time max (min) | macOS minutes total |
|---|---|---|---|---|---|---|---|---|
| shirabe | before | 20 | cancelled 1, failure 3, success 16 | 21.0 | 20.0 | 129.7 | 534.1 | 3606 |
| shirabe | after | 19 | cancelled 2, failure 1, startup_failure 1, success 15 | 14.0 | 13.0 | 57.0 | 182.8 | 3207 |

### Jobs over their time limits

After window, pull-request runs and floor runs on main.

| Job | Limit (min) | Jobs | Median (min) | 90th percentile (min) | Max (min) | Over the limit |
|---|---|---|---|---|---|---|
| build-and-test | 25 | 187 | 14.4 | 18.8 | 27.5 | 10 |
| static-checks | 25 | 236 | 16.7 | 24.8 | 26.9 | 19 |
| macOS floor: coordinate | 40 | 17 | 57.1 | 61.6 | 70.6 | 17 |
| macOS floor: rule-registry | 40 | 17 | 1.8 | 28.1 | 44.8 | 1 |

### shirabe: build-and-test-hosted's early exit

Counted only from shirabe#2627's merge at 2026-12-07T17:03:02Z, and kept out
of the window comparison above. The last row is for comparison: the same job
in the after window before the merge, when it always ran its setup.

| Set | Jobs | Median (min) | Total (min) |
|---|---|---|---|
| Skipped its setup (from the merge) | 0 | none | 0 |
| Ran its setup (from the merge) | 1 | 2.1 | 2.1 |
| Every run in the after window before the merge | 127 | 2.4 | 468.3 |

The one skip observed in CI was on shirabe#2628, a throwaway pull request
opened to show it. That pull request is excluded as a CI test (see below).

### shirabe: local sign-off

Counted from shirabe#2490's merge at 2026-12-03T21:44:42Z.

| Measure | Count |
|---|---|
| Pull-request heads read | 137 |
| Heads carrying any `local-ci/` sign-off status | 0 |
| Jobs that ended early on a sign-off | 0 |
| Minutes saved | 0 |

## Raw counts

| Repository | Window | Runs (all events) | PR runs kept | PR runs excluded as CI tests | PR runs skipped whole | Pushes | Pushes with a cancelled run | Later-event runs | Started PR jobs | Reruns (attempt > 1) | Run records without jobs |
|---|---|---|---|---|---|---|---|---|---|---|---|
| shirabe | before | 11832 | 10576 | 0 | 0 | 337 | 144 | 473 | 19431 | 94 | 0 |
| shirabe | after | 3753 | 2950 | 6 | 471 | 202 | 78 | 376 | 5687 | 332 | 0 |
| koto | before | 770 | 564 | 43 | 0 | 103 | 3 | 85 | 3924 | 4 | 0 |
| koto | after | 174 | 108 | 0 | 8 | 16 | 3 | 21 | 230 | 0 | 0 |
| niwa | before | 213 | 196 | 0 | 0 | 38 | 0 | 37 | 260 | 1 | 0 |
| niwa | after | 457 | 413 | 0 | 0 | 86 | 26 | 62 | 700 | 6 | 0 |
| bunki | before | 6 | 4 | 0 | 0 | 4 | 0 | 0 | 4 | 0 | 0 |
| bunki | after | 5 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |

## Method

**Windows.** Before is [2026-11-24T00:00Z, 2026-12-01T00:00Z) and after is
[2026-12-03T00:00Z, 2026-12-10T00:00Z), seven days each. A run belongs to the
window its `created_at` falls in; a push belongs to the window of its first
run.

**Queries.** `collect.py` makes these calls through `gh api` and caches every
response outside the repository:

```text
GET /repos/tsukumogami/<repo>/actions/runs?created=<from>..<to>&per_page=100
GET /repos/tsukumogami/<repo>/actions/runs/<id>/jobs?filter=all&per_page=100
GET /repos/tsukumogami/<repo>/pulls?state=all&sort=updated&direction=desc&per_page=100
GET /repos/tsukumogami/shirabe/commits/<sha>/statuses?per_page=100
```

The run listing is split into time slices small enough that none reaches the
API's 1000-result ceiling. Jobs are read for every pull-request run and every
non-pull-request run of `macos-floor.yml` on main. A run whose conclusion is
`skipped` started nothing and is counted as zero jobs without a read.
Statuses are read for each shirabe pull-request head pushed after
shirabe#2490 merged. `analyze.py` computes every table from the cache and
makes no API call.

**Definitions.**

- A push is one head commit of a pull request, from its `pull_request` runs.
  Runs at the same head created more than five minutes after its first run
  came from a later event on the pull request (marked ready for review, its
  body edited, reopened); they are left out of the two push figures and kept
  in queue time and runner minutes. The raw counts list them as later-event
  runs. Five minutes is a judgment, not a clean boundary: most runs a push
  starts are created within a minute of each other, but some came up to about
  five minutes later, and some runs fall between five and ten minutes after,
  where a slow push and an early later event can't be told apart. The cut is
  in `analyze.py` as `PUSH_EVENT_SPAN`.
- A job started when the API gives it a runner. Jobs skipped by a condition,
  and jobs cancelled before they got a runner, did not start.
- Push to all checks finished runs from the push's first run being created
  to the last started job of its first attempts completing.
- Queue time is a started job's `started_at` minus its `created_at`. For a job
  with `needs`, `created_at` is when its dependencies finished, so the figure
  is time spent waiting for a runner only.
- Runner minutes are each started job's `completed_at` minus `started_at`,
  unrounded, summed per pull request within the window. A pull request is
  identified by its head branch, since a run's pull-request link is gone once
  the branch is deleted, so two pull requests from one reused branch name in a
  window count as one. A job is macOS when a runner label contains `macos`.
- The floor's wall time runs from the run's latest attempt starting to its
  last job completing, so a run that was re-run shows the re-run's time.
  Its job counts read the latest attempt too, while its macOS minutes add up
  every attempt's jobs. Floor runs on main include scheduled, pushed and
  dispatched runs.
- An early exit is a successful build-and-test-hosted job whose step
  `Look for an entry to run` passed and whose `Run the suites` was skipped.
  A sign-off skip is a successful job whose step `Look for local sign-offs`
  passed and whose `Run the suites` was skipped. A sign-off is a commit
  status whose context starts with `local-ci/`; the heads read are every
  shirabe pull-request head pushed after the sign-off skip merged, the CI-test
  pull requests' heads included.
- These, and the over-limit table's job names, are matched by name. A renamed
  job or step would read as zero, or drop its row, rather than fail, so the
  two zero results above were checked by hand against the jobs' step lists:
  the names are present and the steps ran.

**Exclusions.**

- Pull requests opened only to test CI are left out entirely: those closed
  without merging whose branch starts with `tmp/`, `test/` or `demo/`, or
  whose title says throwaway or do not merge. That removes shirabe#2351 and
  shirabe#2628, and koto#750, koto#751, koto#762 and koto#858.
- A push with any cancelled run or job in its first attempt, superseded by a
  newer push or cancelled when its pull request closed, is left out of jobs
  per push and push to all checks finished, since it stopped early. Its
  started jobs still count in queue time and runner minutes.
- Re-runs (attempt 2 or later) are left out of the two push figures and kept
  in queue time and runner minutes. A re-run of failed jobs lists the jobs it
  kept under the new attempt with a new id but the same name, start and end;
  two jobs can't run the same name to the second at both ends, so each of
  those is counted once.

**Running it again.** The scripts need `gh` signed in with read access to the
four repositories. The windows and the merge times they count from are
constants at the top of the scripts, and the copies in both must match.
`collect.py`'s docstring describes the cache layout `analyze.py` reads.
`--counts` prints the raw counts table above. Runs, jobs and pull requests can change
after the fact (a re-run adds attempts, a deleted branch drops links), so a
later read may differ slightly.

```bash
python3 docs/measurement/ci-throughput-impact/collect.py <cache-dir>
python3 docs/measurement/ci-throughput-impact/collect.py --statuses <cache-dir>
python3 docs/measurement/ci-throughput-impact/analyze.py <cache-dir> --counts
python3 docs/measurement/ci-throughput-impact/analyze.py <cache-dir>
```

The collector takes about 15,000 calls for these windows. It's resumable and
leaves `RESERVE` calls of the hourly limit for other clients (2000 by
default), so a full read spans several hours.
