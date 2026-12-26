# release extension: shirabe

shirabe's declarations for `/shirabe:release`, imported by
`skills/release/SKILL.md`. Designs: `docs/designs/current/DESIGN-skill-regression-detection.md` for the eval check, and `docs/designs/current/DESIGN-evals-at-release.md` for the release-checks hook.

## Release checks

- `scripts/release-eval-check.sh`
- `scripts/release-koto-reader.sh`
- `scripts/daily-script-cases.sh release --start`
- `scripts/release-floor-check.sh`
- `scripts/release-review-rules.sh`
- `scripts/daily-script-cases.sh release`

## Release assets

- `scripts/release-eval-check.sh --finalize`

## After release

Run in order once the release is published. The version check stops the
list before `niwa apply` when the update didn't land the new binary (tsuku
hasn't seen the release yet, say), so a workspace is never re-applied with the
old one.

`niwa apply` also re-adds the shirabe plugin marketplace at the new tag.
Sessions load shirabe from a marketplace pinned to a release tag, so they stay
on reviewed, released code, and a pinned ref doesn't move on a refresh: each
instance has to be registered at the newest stable tag again (niwa's form is
`tsukumogami/shirabe#v<version>`) and its install updated, which niwa does at
local scope for every instance it applies. The pin stays on a release tag;
never point the marketplace at a moving ref, which would pull unreleased main
into every session. The release deliberately runs no `claude plugin
marketplace add --scope user` of its own: a user-level declaration with
another source makes Claude Code refuse niwa's per-instance pins.

Claude Code can still refuse the pin, and niwa then only warns. The plugin
check after it reads `claude plugin list --json` and stops the release unless
every shirabe install a session in this workspace can load reports the
released version, naming each one that didn't move. It reads and writes
nothing else; to retry, fix the cause niwa warned about and run `niwa apply`
and the check again. niwa moves local-scope installs only, so a user-scope
install that lagged is updated by whoever owns it. A prerelease is never
pinned, so for one the check says so and passes without reading anything.

Each command starts in its own shell at the repository root, which is what
the check's relative path assumes.

- `tsuku update shirabe`: update the installed shirabe to the newest release.
  An `@v<version>` install would pin the recipe source's ref, leaving a second
  or pinned install that later updates skip.
- `test "$(shirabe --version)" = "shirabe v$RELEASE_VERSION"`: fail unless the
  binary on PATH reports the released version.
- `cd "${RELEASE_WORKSPACE_ROOT:?not in a niwa workspace}" && niwa apply`:
  re-apply every instance of the workspace this repository is in.
- `scripts/release-plugin-pin-check.sh`: fail unless every shirabe@shirabe
  install at user scope or under the workspace root reports the released
  version.

## The macOS floor run

Pull requests merge without waiting for their macOS legs, so a commit on
main may never have run every suite on the bash 3.2 floor. When a pull
request merges or closes, `cancel-closed-pr-macos-runs.yml` cancels its
macOS floor runs that are still queued or running, so a merged change's
own macOS result is often never reported. After the merge, three kinds of run
cover macOS: the skill gate's run on the push to main, for the suites of the
skills the merge touches; a floor workflow's own run on that push, when the
merge touches its files; and the `macos-floor.yml` run, once a day and on the
commit a release is cut from. Not every floor workflow starts a macOS job on a push;
for the suites of one that doesn't, the `macos-floor.yml` run covers macOS
after the merge, and so does the skill gate's run for a suite of a skill the
merge touches (`skills/<skill>/scripts/`). `check-coordinate-scripts.yml` and
`check-work-on-scripts.yml` start on a push only when their own setup changes,
because the skill gate runs their suites.

The `macos-floor.yml` run leaves some suite lists out. Those run on macOS only
in their own workflows, on the pushes to main that touch their files and, for
most of them, on ready pull requests. `NOT_DAILY` in
`scripts/check-macos-floor-setup.sh` names each list, when it runs and why it's
left out. The release neither reads nor waits for them, so a green floor says
nothing about those lists.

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
one's newest result through `scripts/signoff-read.sh`. The names come from
`scripts/macos-floor-verdict.sh --jobs`, which leaves out the unexpanded matrix
name an attempt that ended early left behind, once a later attempt set
that matrix up. A newer result on the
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

While it waits, the check asks GitHub only for the runs recorded on the
commit. Before it decides that the commit has none, it reads the workflow's
whole history once, and an answer that isn't a list of runs stops the release
rather than counting as none.

The check never dispatches while any dispatched floor run for another commit is
unfinished, as when main moved since an earlier pass: it waits for that run
first.

A call that fails stops the release with exit 1: a failed `git fetch` when
the check would dispatch, a refused `gh` call for the floor run or the
commit's results, or a run the verdict script can't read.
Each wait for a run stops after five hours (`RELEASE_FLOOR_MAX_WAIT_SECONDS`,
18000 by default), since a suite job's 90-minute timeout starts only once it
has a runner, and a run left queued, whatever holds it, would otherwise
hold the release without end. The check prints the run's status every 10
minutes while it waits. At the cap it exits 1 and names the run: run the check
again to keep waiting for the same run, or raise the cap. A person watching
the release can still stop the check. With `RELEASE_DRY_RUN=1` the check
starts nothing: it prints the commit and the run it found with its verdict,
or that it found none, and exits 0.

The check needs `git`, `jq` and a logged-in `gh` on the release host; the
dispatch and the re-run are the releaser's own.

A run with a failed suite also files an issue titled "CI: the macOS floor run
is red", or comments on the open one, naming the suites that failed. The same
workflow runs on main every day, so its latest scheduled run says whether the
floor was already red before the release started. When no run named "macOS
floor on main" (the scheduled run, or a dispatch with `ref=main`) has finished
green or red for 36 hours, `macos-floor-watchdog.yml` files an issue titled
"CI: the macOS floor run is missing" and dispatches one; an open one means the
floor's state on main is unknown. A release run on a commit doesn't close it,
and the watchdog neither counts nor re-runs it.

## The daily Linux run of the script cases

`daily-script-cases.yml` runs every skill's script cases on Linux against main
once a day, with the newest koto `.tsuku.toml` resolves to. A red run on main
files an issue titled "CI: the daily Linux script cases run is red", or
comments on the open one, naming the run, the commit and the failed cases. When
no run on main has finished for 36 hours, `daily-script-cases-watch.yml` files
"CI: the daily Linux script cases run is missing". Read those two for main's
state before a release.

That watch's job, `daily-script-cases-watch`, also runs on every push to main,
so the release's look at main's CI reads it. The job is red only when it can't
read or write GitHub, never because the cases are red or the daily run is
missing. A red one on the commit still holds the release until the job is
re-run and passes.

The release reads its own commit. `scripts/daily-script-cases.sh release` takes
the newest run that tested exactly the release commit, `RELEASE_COMMIT` or
`HEAD`: main's run on that commit, or a run titled `Daily script cases at commit
<full sha>`. Only a run started on main counts, and a run of any other commit
never does. The job refuses a commit that isn't a full sha and a checkout that
isn't at it, so a green run so titled tested that commit, whatever commit GitHub
recorded the run on.

| The run | The check |
|---------|-----------|
| Every case passed | exits 0 |
| A case failed, the setup failed or the job hit its time limit | exits 1 and links the run |
| The job never got a runner, or was cancelled early | exits 1; re-run its failed jobs on GitHub, then the check |
| Queued or running | waits, two hours at most (`DAILY_CASES_MAX_WAIT_SECONDS`), then exits 1; run the check again to keep waiting |
| None for this commit | starts one for the commit and waits for it, also when main has moved on |
| Can't be read, or can't be started | exits 1 |

Like a red floor, a red run holds the release. Re-running that run green lifts
it, and so does a green run started later for the same commit, or moving the
release to a fixed commit. Re-running an older run doesn't, and no variable
passes it.

The check runs twice. `release --start`, just before the floor's check, starts
the run when the commit has none and doesn't wait, so the 25 minutes it takes
pass while the floor runs; it exits 1 at once on a run that is already red, and
on a finished one that never got a runner or was cancelled early. The last check
reads the result. If the start step was skipped there is nothing to do by hand:
the last check starts the run itself, and the release waits those minutes then.
Neither starts a second run beside one that is queued, running or finished for
the commit.

Both start a run with the releaser's own `gh` login, and only if that login may
start workflows. No job of either workflow can start one: their tokens have no
`actions: write`. With `RELEASE_DRY_RUN=1` they start nothing, print the run
they found, or that there is none, and exit 0 whatever its result. They still
exit 1 when GitHub can't be read or the release commit isn't a full sha.

## The koto session reader

The shirabe binary compiles in koto's read-only session reader,
`koto-session-reader`, from a koto release pinned in
`crates/shirabe/Cargo.toml` by the commit its tag points at (`rev`), with the
tag named in a comment beside it. The `scripts/release-koto-reader.sh` check
fails unless that rev is exactly the commit `scripts/koto-release-tags.txt`
records for the tag the comment names, and `Cargo.lock` resolves the
dependency to that same commit; a branch, an untagged commit or a comment
naming another tag is refused. It then prints one line naming that koto
release:

```text
koto session reader: koto v<X.Y.Z> (<commit>)
```

The release notes carry that line, so a shirabe release says which koto
release its reader comes from. Moving the pin is a change to
`crates/shirabe/Cargo.toml`, `Cargo.lock` and `scripts/koto-release-tags.txt`
in a pull request, the new row checked against koto's published tag, never a
step of the release.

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
