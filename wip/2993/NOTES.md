# Notes for #2993: a full local coordinate check inside the hour

Working notes and figures. This branch never becomes a pull request; the notes stay out of the change itself.

## Branches

- `perf/2993-coordinate-suite-hour`: the change. It holds new tests for the runner (they fail until the runner edits land), the hand-over suite split into four, and the refreshed cost rows.
- `perf/2993-check-skill-runner` (this one): the runner edits in `scripts/check-skill.sh` and `scripts/lib/script-cases.py`, on top of the test commit. They wait for #3016, which edits the same file. 296 checks of `scripts/check-skill_test.sh` pass with them.

## The redo on #3016, tried 2026-12-23

`scratch/2993-on-3016-not-for-pr` (8e9c7851b, never a pull request) is the change branch, #3016 at 612591b06 and the runner edits. Git reported no conflict. Two things still broke and are fixed there:

- Script cases now run side by side, and a `FAIL` line waits for the cases before it. A case that failed behind a running one was lost at a stop. `script-cases.py` now writes a failing case's `script case ended: ...: fail` line to the log at once, and `report_stopped_check` in `check-skill.sh` names it `FAIL: script case:`, with the reason once that is there.
- #3016's own stop test counted on one case at a time. It now waits for the failure and runs two jobs, and there is a new test for a failure behind a running case.

`scripts/check-skill_test.sh`: 304 passed, 0 failed. Without the `script-cases.py` line both stop tests fail. `check-pipe-readers.sh` passes.

Once #3016 is on main:

1. Look at what changed in it since 612591b06.
2. Take main into the change branch. Take `scripts/check-skill.sh`, `scripts/check-skill_test.sh` and `scripts/lib/script-cases.py` from the scratch branch, if main holds nothing newer in them. Don't merge the scratch branch.
3. Keep `jobs -rp`: plain `jobs -r` prints several lines per job, and the pool then runs one suite at a time.
4. Run `check-skill_test.sh`, `skill-gate_test.sh`, `release-eval-check_test.sh`, `eval-workflows_test.sh`, `run-evals_test.sh` and `check-pipe-readers.sh`. Check there is no `wip/` file or mention.

`proof.sh <commit>` is the proof run for a host that reaches the limit, macOS included. It was tried on Linux with a stand-in for cargo and the brief skill, not on macOS.

## Files here

- `t1/times.tsv`: the survey before the split, one row per suite or `skill:case`: name, exit code, wall, user and system seconds, one-minute load at the start. 32 cores, 123 GiB, several suites at a time, loads 2 to 51.
- `t2/times.tsv`: the four hand-over suites after the split, run together. They supersede the `t1` row for `successor-handover_engine_test.sh`.
- `list.before`: the 180 suites and 19 script cases before the change.
- `time1.sh`, `case1.sh`: time one suite or one script case. `fullrun.sh`: one whole check, each line stamped with the seconds since the start.
- `odd.py`: rows that waited far longer than they worked. `estimate.py`: simulates the pool. `costs.py`: rewrites the cost rows from every `t<n>/times.tsv`, later folders winning.
- `retakes.list`: the suites to time again.
- `pr-body.md`: the pull request text, final figures blank.

The survey is good for ordering the rows. Don't compare its times with a run on different hardware.

## Results, 2026-12-23, 20:51Z to 22:02Z (measured, nothing else heavy running)

Records in `runs/<name>/`. Same tools and the same shirabe binary in all three; each passed, with 19 of 19 script cases.

| run | commit | cores | jobs | suites | script cases | whole | load mean / peak |
|---|---|---|---|---|---|---|---|
| before | 9d9f7d931 | 32 | 4 | 1786 s | 428 s | 2217 s | 3.8 / 5.8 |
| change-only | 6439fdefe | 32 | 16 | 555 s | 101 s | 658 s | 14.5 / 18.8 |
| change-12 | 6439fdefe | 12 of the 32 | 6 | 1145 s | 109 s | 1257 s | 6.2 / 7.6 |

- The old code finished inside the hour, so the timeout was not reproduced. The pull request says so.
- before to change-only measures the split, the runner edits and four times the jobs together, not the split alone. Always give both job counts.
- change-12 was held with `taskset -c 0-11` (one thread per core); memory was not held down. It is not a 12-core machine.
- All three totals hold for 6439fdefe, which includes the runner edits. A pull request without them can't claim 658 s or 1257 s.
- The hand-over suite took 435 s before; its four parts took 86, 103, 123 and 125 s side by side (`t3/times.tsv`). `coordinate-import-takeover_engine_test.sh` is now the longest suite: 366, 388 and 363 s in the three runs. It sets the floor for the suites step.
- The rest of `retakes.list` wasn't timed again: the before run gives quiet times for it. The cost rows were refreshed at ab46372e8 from `t1` to `t4`; `t4` is `state-entry_test.sh`, which main changed after the survey (7 s to 17 s).
- No other suite needs splitting: the hour is met with room to spare.
- Still to take: the after run, at the finished change.

## The before run

It is done; these are the steps it used. Nothing else heavy may run beside it, and it can take an hour or more, so start it in the background.

Run everything from a checkout of shirabe with a clean tree. `BENCH_DIR` has to be short, and nothing at or above it may be writable by other users (check with `ls -ld`), or `cut-capture_engine_test.sh` stops at once. `/tmp` won't do.

```bash
export BENCH_DIR="$HOME/bench"
mkdir -m 700 "$BENCH_DIR"
git fetch origin
git archive origin/perf/2993-check-skill-runner wip/2993 | tar -x -C "$BENCH_DIR" --strip-components=2

# The code before the change: main as the change branch last took it in.
git merge-base origin/main origin/perf/2993-coordinate-suite-hour    # 9d9f7d931 so far
git checkout --detach 9d9f7d931

# One binary, built once and given to both runs.
cargo build --release --locked -p shirabe
mkdir -p "$BENCH_DIR/bench"
cp target/release/shirabe "$BENCH_DIR/bench/shirabe"

# A one-minute try of the setup, then the run itself.
bash "$BENCH_DIR/fullrun.sh" "$BENCH_DIR/try" brief
bash "$BENCH_DIR/fullrun.sh" "$BENCH_DIR/before"
```

`fullrun.sh` unsets `CHECK_SKILL_JOBS`, so the runner uses its own job count: 4 before the change, 16 after it on 32 cores. It sets `TMPDIR` to a new folder under `$BENCH_DIR/q` and `SHIRABE_BIN` to the binary above. It starts `check-skill.sh` directly, so both reach every suite. `before/info` then holds the commit, cores, memory, tool versions, load at the start and end, exit code and wall seconds; `before/load` the load every 30 s; `before/log` the stamped output. The script cases start after the last suite's line.

Both runs need the same tools installed: compare the `tool` lines of the two `info` files. cargo-nextest was not installed at 2026-12-23 19:27Z and was first seen at 19:35Z, version 0.9.154 (9849ad241), so the survey was taken without it; a full run taken without it says so beside its figure. No shirabe test run on main calls it (found only in a design doc, a reference doc and one test's sample text).

## The retakes

Straight after it, on the same quiet host, four at a time, from the change branch:

```bash
git checkout --detach origin/perf/2993-coordinate-suite-hour
sed 's|^|skills/coordinate/scripts/|' "$BENCH_DIR/retakes.list" |
    xargs -P4 -I{} bash "$BENCH_DIR/time1.sh" "$BENCH_DIR/t3" {}
bash "$BENCH_DIR/case1.sh" "$BENCH_DIR/t3" coordinate handoff-deliver-dispatch-path
python3 "$BENCH_DIR/costs.py"
bash scripts/check-cost-rows.sh
```

- On different hardware, don't mix scales: time all 183 suites with `time1.sh` and use only those rows.
- The survey's longest suites by wall time are `coordinate-import-takeover_engine_test.sh` (454 s at load 44) and `handover-deadline_engine_test.sh` (358 s at load 2). The longer one after the retake sets the floor for the suites step; name it in the pull request.
- #3022 makes a record carry cheaper. Whichever of the two merges second takes main in and times `state-carry_test.sh` again.

## Telling this change from the merges in between

The final head will also hold whatever main merged since 9d9f7d931 (#3016 and #2996 among others). So take a third run, straight after the before run in the same quiet slot:

```bash
git checkout --detach origin/perf/2993-check-skill-runner    # the split, cost rows and runner edits on 9d9f7d931
bash "$BENCH_DIR/fullrun.sh" "$BENCH_DIR/change-only"
```

- before to change-only: this change's effect, both on the same base.
- change-only to after: what the merges changed, plus any difference from redoing the runner edits on #3016.
- Expected cost about 12 minutes at 16 jobs (simulated). A second before run on the new base would cost about 49 minutes (simulated) and isn't needed unless change-only to after differs by more than the pull request can explain.
- To find which suites moved, compare `suites.md` in the three folders: the runner's table of each suite's seconds. The before run prints its table only at the end, so a run cut short has none.

This branch's code differs from the change branch only in `scripts/check-skill.sh` and `scripts/lib/script-cases.py`. `scripts/check-skill_test.sh` passed 296 of 296 on it.

## The after run

Once the runner edits are on the change branch: check it out, then `bash "$BENCH_DIR/fullrun.sh" "$BENCH_DIR/after"`, on the same machine with the same `BENCH_DIR` and binary. Main has changed `crates/` since 9d9f7d931 (c1e41ecf8), so build again and say in the pull request that the binary differs.

## Estimates (simulated from the survey, not measured)

| jobs | suites | script cases |
|---|---|---|
| 4 | 2331 s | 591 s one by one |
| 6 | 1554 s | 148 s |
| 8 | 1165 s | 139 s |
| 16 | 583 s | 126 s |

A clean release build of shirabe took 31 s on 4 jobs. No coordinate suite compiles anything.

## Holding to

- The pull request says `Part of #2993` until the final code passes on a host where the old code reaches the limit, or the issue's first item is changed. The coordinator is arranging that. The stopped-run item is already met on main (#1966).
- Tests and the runner only: nothing a skill runs changes.
- Another suite is split only if the before run shows the hour isn't safely met.
