A full local `scripts/check-skill.sh coordinate` could reach its one-hour limit and be stopped with nothing to show for the time. This change makes it shorter, and prints each suite's and script case's time as it ends, so a run cut short still says where the time went. It changes tests and the test runner only.

- The runner picks its job count from the host: half the processors, at least 4 and at most 16, and no more than one per GiB of memory available. `CHECK_SKILL_JOBS` still overrides it.
- The script cases run side by side, up to the same job count. They ran one at a time before. A failed case is written to the log at once, so a stop still reports it as #3016 asks, even when an earlier case is still running.
- `successor-handover_engine_test.sh` was the longest suite, at 435 s in the before run. Its cases now sit in four suites that share one setup file. Side by side, the longest of them took 125 s.
- The `cost` rows, which set the launch order and balance the hosted slices, come from one survey of every suite.

Part of #2993.

## Time for a full run

| Code | Processors | Jobs | Suites | Script cases | Whole run | Load, mean / peak |
|---|---|---|---|---|---|---|
| Before (9d9f7d931) | 32 | 4 | 1786 s | 428 s | 2217 s | 3.8 / 5.8 |
| This change, on the same base | 32 | 16 | 555 s | 101 s | 658 s | 14.5 / 18.8 |
| This change, on the same base | 12 of 32 cores | 6 | 1145 s | 109 s | 1257 s | 6.2 / 7.6 |

All three were measured on 9d9f7d931, the last two with this pull request's runner changes on top. Main has moved since, and the runner changes were redone on #3016, so none of them times this head.

- The runs differ in job count as well as code. The drop measures the split, the runner changes and the extra jobs together, not the split alone.
- The old code finished inside the hour here, so these runs don't reproduce the timeout.
- 12 of 32 cores isn't a 12-core machine. A real one would also take 6 jobs, and about as long if its cores are as fast (inferred).
- Memory wasn't tested: every run had about 119 GiB available. A host with 31 GiB and 32 processors would still take 16 jobs while at least 16 GiB is available, so about the same time (inferred).
- No timing was taken on macOS.
- `coordinate-import-takeover_engine_test.sh` is now the longest suite, at about 390 s with 16 jobs. More jobs can't take the suites below that.

## Nothing dropped

Before: 180 suites and 19 script cases. After: 183 suites and 19 script cases. The three added are `successor-handover-discipline`, `successor-handover-scopes` and `successor-handover-end`; no name was removed.

The old hand-over suite printed 238 passing checks and 2 disabled cases. The four new ones print the same 240 lines:

| Suite | Cases | Passing checks |
|---|---|---|
| before: `successor-handover` | 1 to 17 | 238, and case 15 disabled twice |
| `successor-handover` | 1 to 6, 14, 15 | 77, and case 15 disabled twice |
| `successor-handover-discipline` | 7 to 9, 13 | 78 |
| `successor-handover-scopes` | 10 to 12, 16 | 58 |
| `successor-handover-end` | 17 | 25 |

## What is left on #2993

- No run yet on a host where the check reaches its limit today. The old code finished inside the hour on the machine used here.
- Most of the time left is spent in the coordinate scripts the suites run, not in test setup.

A run stopped at its limit is already recorded as timed out, with the suites that passed, failed, were running or never started (#1966; `run-verification_test.sh` covers it). The six runs that read as `failed` probably had a suite fail before the stop; that is inferred, since their logs weren't available. A failure in a suite still running at the stop can be missed, which is #3000.
