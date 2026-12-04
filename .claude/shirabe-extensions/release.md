# release extension: shirabe

shirabe's declarations for `/shirabe:release`, imported by
`skills/release/SKILL.md`. Designs: `docs/designs/current/DESIGN-skill-regression-detection.md` for the eval check, and `docs/designs/current/DESIGN-evals-at-release.md` for the release-checks hook.

## Release checks

- `scripts/release-eval-check.sh`
- `scripts/release-koto-reader.sh`
- `scripts/release-floor-check.sh`
- `scripts/release-review-rules.sh`

## Release assets

- `scripts/release-eval-check.sh --finalize`

## After release

Run in order once the release is published. The version check stops the
list before `niwa apply` when the update didn't land the new binary (tsuku
hasn't seen the release yet, say), so a workspace is never re-applied with the
old one; `niwa apply` also moves the workspace's Claude plugins to the new
release.

- `tsuku update shirabe`: update the installed shirabe to the newest release.
  An `@v<version>` install would pin the recipe source's ref, leaving a second
  or pinned install that later updates skip.
- `test "$(shirabe --version)" = "shirabe v$RELEASE_VERSION"`: fail unless the
  binary on PATH reports the released version.
- `cd "${RELEASE_WORKSPACE_ROOT:?not in a niwa workspace}" && niwa apply`:
  re-apply every instance of the workspace this repository is in.

## The macOS floor run

Pull requests merge without waiting for their macOS legs, so a commit on
main may never have run every suite on the bash 3.2 floor. When a pull
request merges or closes, `cancel-closed-pr-macos-runs.yml` cancels its
macOS floor runs that are still queued or running, so a merged change's
own macOS result is often never reported. The `macos-floor.yml` run is the
only macOS check after merge.

The `scripts/release-floor-check.sh` check puts a green floor on the commit
the release is cut from, where the release workflow's required-checks gate
reads it. When `/release` got `--commit`, that is the full sha in
`RELEASE_COMMIT`; otherwise it is `HEAD`. The check reads the newest run of
`macos-floor.yml` recorded on that commit (its `head_sha`) that tested it: a
scheduled run, or a dispatch titled `macOS floor on <full sha>`. A dispatch
titled for `main` or for another sha never counts, whatever commit it is
recorded on. When the commit has no such run, the check dispatches one with
`ref=<full sha>`, but only while the commit is `origin/main`'s head after a
fetch: a dispatch records its jobs on main's head at that moment, so for any
other commit its results would never reach the release commit. On a commit
behind main's head with no run, the check exits 1 and dispatches nothing;
release main's head, or wait for a scheduled run on the commit. It never
dispatches a second run for a commit that has one. It waits for the run and
reads it by the rule the floor's own report uses,
`scripts/macos-floor-verdict.sh`: each suite passed, failed, or was not run
because its job never got a runner.

A green verdict is then confirmed the way the release workflow will read it:
the run's `macOS floor*` job names go through
`skills/release/scripts/required-checks.sh` on the commit, which reads each
one's newest result through `scripts/signoff-read.sh`. A newer result on the
commit that isn't green, such as a later run that failed, replaces the run's
own, and the check exits 1 naming the job.

| The run | The check |
|---------|-----------|
| Every suite passed, and every floor job's newest result on the commit is green | exits 0; a green run already on record for the commit passes without a new one |
| Every suite passed, but a floor job's newest result on the commit isn't green | exits 1 and names the job |
| A suite failed | exits 1 and names each failed suite; no variable changes this |
| The suites could not be listed, so no suite ran | exits 1 |
| Suites not run, none failed, on the run's first attempt | asks GitHub once to re-run the run's failed jobs, waits, and reads the run again |
| Suites still not run after that re-run, or the run was already on a later attempt | exits 1 and lists them |

No variable passes an incomplete or a red floor: the tests stay in the
release. A run stays incomplete or red until a person re-runs its failed jobs
on GitHub, and the check, run again, then reads that run's newest attempt.

The floor shares the hosted macOS runners with every open pull request, and
pull request jobs, even ones queued after it, can take them first. So just
before it
dispatches, and on each poll while the floor run or one of its jobs is
queued, the check cancels the unfinished `pull_request` runs of the floor
workflows that hold a macOS runner or wait for one, picked the way
`scripts/cancel-closed-pr-runs.sh` picks them: never a push, schedule or
dispatch run, never a run on main, never a fork's, and never
`macos-floor.yml`. It reads each run's jobs and cancels the run only when one
of them has a macOS runner label and hasn't completed; a Linux-only run, or
one whose macOS jobs finished or were skipped, keeps running. GitHub can't
cancel a single job, so a run that holds one is cancelled whole. A run past
its first attempt is never cancelled: the check's own re-run makes it attempt
2, which GitHub keeps on the run, so a later pass or a second invocation of
the check in the same release leaves a restored run alone. When the floor is done it re-runs each run it
cancelled, unless a newer run of that workflow on that branch exists, and it
does so on any exit, a failed one or a person stopping the check included. A
refused cancel or re-run is a warning and never changes the check's exit. It
also never dispatches while any dispatched floor run for another commit is
unfinished, as when main moved since an earlier pass: it waits for that run
first.

A call that fails stops the release with exit 1: a failed `git fetch` when
the check would dispatch, a refused `gh` call for the floor run or the
commit's results, or a run the verdict script can't read.
Each wait for a run stops after five hours (`RELEASE_FLOOR_MAX_WAIT_SECONDS`,
18000 by default), since a suite job's 90-minute timeout starts only once it
has a runner, and a run queued behind pull request macOS jobs would otherwise
hold the release without end. The check prints the run's status every 10
minutes while it waits. At the cap it exits 1 and names the run: run the check
again to keep waiting for the same run, or raise the cap. A person watching
the release can still stop the check. With `RELEASE_DRY_RUN=1` the check
starts nothing: it prints the commit and the run it found with its verdict,
or that it found none, and exits 0.

The check needs `git`, `jq` and a logged-in `gh` on the release host; the
dispatch, the re-runs and the cancels are the releaser's own. Listing the
floor workflows also needs mikefarah `yq` v4 and `python3`; without them the
check warns and cancels nothing.

A run with a failed suite also files an issue titled "CI: the macOS floor run
is red", or comments on the open one, naming the suites that failed. The same
workflow runs on main every day, so its latest scheduled run says whether the
floor was already red before the release started. When no run named "macOS
floor on main" (the scheduled run, or a dispatch with `ref=main`) has finished
green or red for 36 hours, `macos-floor-watchdog.yml` files an issue titled
"CI: the macOS floor run is missing" and dispatches one; an open one means the
floor's state on main is unknown. A release run on a commit doesn't close it,
and the watchdog neither counts nor re-runs it.

## The koto session reader

The shirabe binary compiles in koto's read-only session reader,
`koto-session-reader`, from the koto release tag pinned in
`crates/shirabe/Cargo.toml`. The `scripts/release-koto-reader.sh` check fails
unless that pin is a release tag and `Cargo.lock` resolves it to the same
tag, then prints one line naming that koto release:

```text
koto session reader: koto v<X.Y.Z> (<commit>)
```

The release notes carry that line, so a shirabe release says which koto
release its reader comes from. Moving the pin is a change to
`crates/shirabe/Cargo.toml` and `Cargo.lock` in a pull request, never a step
of the release.

## The review-level rules

The shipped review-level rules, `skills/work-on/references/review-level-rules.tsv`,
name no engine class. The scripts shirabe's own koto templates run are listed
in shirabe's local file, `.claude/shirabe-extensions/review-level-rules.tsv`,
which `review-level.sh` reads at the default-branch tip and appends to the
shipped file, and the local file's `rule full class:engine` keeps the full
panel set on a change to any of them. A release cut from a tree that lost the
local file, or lost lines from it, would let such a change take a light
review.

The `scripts/release-review-rules.sh` check reads both files as committed at
`HEAD`, never the working tree. It fails unless the local file is committed,
`review-level.sh rules --check` accepts it, it holds `rule full class:engine`
and at least one `class engine` line, and it holds every `class engine` line,
and the `class template` line for `skills/execute/references/step-agent-handoff.md`,
that the shipped file had at `RELEASE_LAST_TAG` and no longer has. Each missing
line is named on stderr. On success it prints one line:

```text
review-level rules: <n> engine lines in .claude/shirabe-extensions/review-level-rules.tsv
```

It writes nothing, so it runs the same under `RELEASE_DRY_RUN=1`. A line that
moves from the shipped file to the local file is a pull request's change,
never a step of the release.

The release that first carries the widened light cap (`docs`, `test`,
`executable` and the `other` fallback class) also carries
`review-level.sh report --summary`, which reads the light share and the
blocking rate the widened cap is judged by. Don't cut a release whose range
holds the cap's change without the report's: the first tag that contains one
contains the other.

## About the eval check

The check runs every skill's `grader: script` cases once, through
`scripts/lib/script-cases.py --all`. Every skill that keeps an
`evals/evals.json` runs, not only the skills changed since the last release
tag: the cases cost seconds, and a change to a shared file or to a hand-off target can break
a skill whose own files didn't change. No model-graded case runs. Those
scenarios stay in each skill's `evals.json`, where they describe its
behaviour, and nothing runs them. The runner's output passes through, and the
check then prints the two lines the release notes carry, along with the names
of any skills a person confirmed:

```text
script cases: <P> of <N> passed
model-graded cases: not run
```

Each failing case is labelled against the skill's newest script-measured
record, read from the `eval-pass-rates.json` asset of the last tag's release
and up to nine releases before it. It's `regressed` when the case passed there
or the skill's pass rate fell below that record's, `still failing` when the
case failed there too, and `failing, no baseline` when the case is new or no
earlier release measured the skill this way. The baseline picks the label and
never the exit. Any failing case exits 5, whatever its label, with the output
ending in a `confirm: RELEASE_CONFIRMED_DROPS=<a,b>` line that names every
skill with one, and the check keeps exiting 5 until `RELEASE_CONFIRMED_DROPS`
names them all. The re-run after a person confirms compares the saved results
again and runs no case. When koto is missing, the runner can't run or a
download fails, the check exits 1 with a message ending `run the check again`.

The `--finalize` item stamps the record with the confirmed version and names
it for upload as the release asset `eval-pass-rates.json`. If that command or
its upload fails, the next release falls back to older records, and the skills
this release measured have no baseline newer than those: retry the upload
before the release is published.

The release host needs `koto`, which the hand-off cases attach sessions with,
`python3`, `git` and `gh`. The check runs under macOS's `/bin/bash` 3.2 and
calls no model. It prints the host it runs on before any case runs.
