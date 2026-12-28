# Running Hosted Checks Locally

`scripts/local-ci.sh` runs a repository's declared checks on one commit, on
your own machine, the way a hosted pull-request run does. It tests a commit,
never a working directory: it clones the repository into a throwaway
directory, fetches the default branch's current head from GitHub, merges the
two as a hosted pull-request run does, and runs each selected check from that
clean copy. It needs no workflow session, no token for a public repository and
no repository setting, and it posts nothing.

## Read this first

**The runner executes the tested commit's scripts as you, with network
access. It is not a sandbox.** Each check sees a stated set of variables and
none of your shell's but two toolchain directories, which keeps results
repeatable and keeps tokens out of a check's variables, but a check can still
read any file your user can read, by path. Run it only on your own commits, or on commits whose scripts you have
read.

**Your cargo configuration and credentials reach every unit.** `CARGO_HOME`
and `RUSTUP_HOME` point at your real directories, so a unit that runs cargo
reads your `config.toml` and any registry token stored in
`credentials.toml`, and can write to your registry cache. The runner does not
isolate them yet. The isolation still to come is a cargo home made for each
run that links only your registry cache and the toolchain's programs, and it
is planned with the first units that run cargo. Until then, if you keep a
publish token there, don't run commits you haven't read.

The runner refuses to run as root and never asks for more privilege.

## The command

```bash
scripts/local-ci.sh [--ref <branch>] [--commit <id> --unpushed]
                    [--unit <id>]... [--list]
                    [--shared-build <dir>] [--wait-secs <n>]
```

With no option it tests the pushed head of the branch you are on. It refuses
when the branch has no pushed head, and when your local head is another commit
than the pushed one: push first, or name what you mean with an option.

### `--ref <branch>`

Tests that branch's head on the remote. Your local head isn't compared with
it, so this works from any checkout of the repository.

### `--commit <id> --unpushed`

Tests a commit of your local repository that the remote may not have. The two
are given together, and the report says the commit is unpushed. Nobody else
can reproduce a run of an unpushed commit, so use it to try a change before
you push it and not as the record of a result.

### `--unit <id>`

Runs only the named unit, whatever the change's paths would select. Give it
more than once to run several. An id the map doesn't declare is a usage error.

### `--list`

Prints the selected units and each one's class, and runs none. Where a run
prints the outcome, the line says `covered`, `not-covered` (this platform
can't cover the unit or the leg) or `changed` (the tested commit changes the
unit's definition, so a run would not start it). It writes no record and
exits 0. The one exception is a selected unit whose definition could not be
read at all: `--list` can call it neither covered nor changed, so it says
which unit and exits 2, where a run would report the unit as not run.

### `--shared-build <dir>`

Lets units share build output in an existing directory. Each unit sees the
path in `LOCAL_CI_SHARED_BUILD` and decides what to build there; the report
and the record say that it was used. It is the one place outside the
throwaway directory that a run writes, and the only thing that survives from
one unit to the next: everything else a unit leaves is removed when the unit
ends. Without the option the report says no shared build output was used.

### `--wait-secs <n>`

How long to wait for a slot when the machine is already running its limit of
runs. The default is 900 seconds. `--wait-secs 0` doesn't wait.

### `--help`

`-h` or `--help` prints the runner's own reference and exits.

## What it runs

The checks are the units of the `coverage` section of
`.claude/shirabe-extensions/verification-map.json`. Each unit is an id, a
`run` argument array started from the root of the clean copy with no shell, a
class, and optionally the paths it applies to, the tools it needs, variables
of its own and a container image.
`skills/work-on/references/verification-map.md` has every field.

The units are those the default branch's map declares, together with any the
tested commit adds. A unit both sides declare is taken from the default
branch's side, so a commit can't remove or weaken the check that would fail
it. The map's `tools` and `local_ci` sections are read from the default
branch's side in the same way, and what that side doesn't have yet comes from
the tested commit. A commit that changes a pin or `local_ci.env` doesn't get
its units run under the old one: see
[A commit that changes a unit](#a-commit-that-changes-a-unit).

A unit with `paths` runs when the change touches a path one of its globs
matches. A unit without `paths` always runs. Write a glob with `*` and `**`
only. One that holds `?`, `[`, `]` or `!` is refused as a map error: the
runner reads those characters as themselves and a hosted path filter reads
them as a wildcard, a set and an exclusion, so the unit could go unselected
here while its hosted job runs.

### A commit that changes a unit

When the tested commit changes a unit, the hosted run starts the changed
unit, and the default branch's definition no longer stands for it. The runner
doesn't run that unit under either definition. Its line reads `not-run` and
names each changed field with both values:

```text
unit lint   neutral   not-run   0s  definition changed by the tested commit: run: default branch ["ci/lint.sh"], tested commit ["ci/lint.sh","strict"]
```

The run exits 16, and the record keeps the same fields under the unit's
`definition_changed`. Until the change is on the default branch, the hosted
run is what covers that unit. `--list` shows such a unit as `changed`.

`/work-on` reads that record unit by unit. The units that passed stay
passed, one that failed stays failed, and the changed one is recorded as
`definition-changed`, which is neither. At exit 16 a unit without a line in
the record, or a record that can't be read, never counts as passed. (At exit 1
or 13 with no readable record, every unit runs in the working tree instead,
with the command the map has at the merge-base, except a unit whose suite list
entry has another command on the branch, or whose list can't be read: that one
isn't run, and is recorded as `definition-changed`.) The run may then rest
the changed unit, and only that one, on its hosted job at the same commit,
for one of two changes, never both in one pull request:

- the unit's `paths` gained entries and nothing else about the check changed;
- the command of the unit's suite list entry changed, and nothing else about
  the check but, if at all, the unit's `reason`.

A commit that takes a path away, changes the unit's `run` or any other field,
or removes the unit gets no such leave, and neither does one that changes the
hosted job's workflow. The job has to have passed, and its log has to show
that it ran the unit.

When a later attempt gets no answer from the runner, a unit that an earlier one
found changed runs in the working tree, unless its suite list entry has another
command there. A pass is recorded as `definition-changed` too, and no hosted job
settles that record: the runner has to answer in a later attempt ("A unit the
commit changes" in `skills/work-on/references/verification-map.md`).

A changed command isn't run on this machine at all, so one that fails shows
only in that job. The job starts the entry through the same suite list, as the
branch has it, so it runs the same changed command, and a failed job settles
nothing.

For a changed command, know what that green job says: it ran the branch's own
command. A command that always passes is green there too, and nothing here
tells such a command from a renamed script or one more suite in a chain. So
the pull request has to open with the old and the new command, in lines
`skills/work-on/scripts/verification-route.sh` writes from the two commits,
and without them there the check isn't settled. The reviewer who reads both
commands is the check.

An empty `run`, or a `!` in `paths`, is a map error, which exits 2, and
`/work-on` then runs the unit in the working tree with the command the map has
at the merge-base. The hosted job starts the suite list's command as the branch
has it, so a unit whose entry has another command there, or whose list can't be
read, isn't run: it is recorded as `definition-changed`, and no hosted job can
settle it. The conditions are listed in
`skills/work-on/references/verification-map.md` (A unit the commit changes).

What is compared is the unit as it would run on each side: here, under the
default branch's map, and on a hosted run, under the tested commit's own.
That is more than the unit's own entry:

- every key of the unit except `reason`, whatever the key is. No list of
  names is kept, and a key the runner doesn't know is carried through as the
  map writes it, so a field the map gains later, or a misspelt one, is
  compared too. The reserved fields `tree_only` and `sliced_by` count: the
  runner reads nothing from them, and a commit that changes one has still
  changed the unit;
- `env`, compared as the unit's effective environment: the map's
  `local_ci.env` with the unit's own `env` over it. A commit that changes
  `local_ci.env` changes every unit;
- `tool_pins`, the pinned `version`, the `probe` and, where the map declares
  one, the `sha256` of each tool the unit names. A commit that changes any of
  the three changes every unit that names the tool;
- `suite list command`, for a unit that runs an entry of a suite list: the
  command on the entry's line, read from each side's list. The unit's `run`
  only names the entry, so this is where a commit would change what the check
  does. The entry's events, paths and flags aren't compared here; the drift
  check holds those to the unit. A list a side doesn't have gives none of its
  entries a command there. A list that is a symbolic link is read where the
  link leads. Every unit of a list counts as changed when either side's list
  can't be read: the suite runner would refuse it, its link leads out of the
  commit or to nothing, or the unit names it by an absolute path or by one with
  an empty, `.` or `..` part after any leading `./`. A list inside a submodule
  isn't seen at all, so keep suite lists in the repository itself. `/work-on`
  can't rest a unit of a linked list on its hosted job.

A unit the commit adds is compared too, since it would run here under the
default branch's `local_ci.env` and pins; the command of its entry isn't,
since the default branch declares no such unit. A changed `reason` alone
changes nothing.

A unit the commit removes from the map is changed too. The hosted run of the
commit starts no such unit, so the default branch's definition doesn't stand
for it, and the commit can't take the unit out of the run either. Its line
reads `not-run` with `removed by the tested commit`, and the run exits 16.

A unit may not itself set `changed`, `tested_paths` or `tool_pins`: the
runner keeps those names for what it works out, and a map that sets one is
refused.

### A read that fails

The runner reads each selected unit's fields together, by one checked read
each time they are needed, and checks each one's type as it does. When that
read fails (a full disk, a `jq` that is killed) the unit is not run and the
run exits 13. Nothing of such a unit is known, its id and class included, so
its line and its record entry carry the id `selected-unit-N`, where N is its
place in the selection, and the class `unknown`. A unit is never started
with a field missing: without its `env` it could pass where the hosted job
fails, without its `tools` it would skip the pin check, and without its
`container` it would run on your machine. The count of selected units is read
the same way, and a run that can't read it stops with exit 2.

### The drift check

A unit that passes here stands for a hosted job only while that job runs what
the unit declares. A commit can edit a workflow step and leave the map alone,
and nothing about the units would show it. So every run in which a unit is
declared first runs `scripts/check-ci-coverage.sh` on a clone of the merge
commit: the tested tree's workflows against the tested tree's map. It runs
whether or not the change selects a unit. A commit can edit a unit's hosted
step and widen the workflow's own path filter to reach that edit, which
selects no unit here while the hosted run starts the edited step.

The check's code and its list of allowed actions come from the checkout the
runner is started from, never from the tree under test. Started from the
checkout of the commit under test, they are that commit's, and only the
recorded runner commit shows it: run the runner from a checkout of the
default branch when the commit touches the check.

```text
local-ci: drift check: the hosted workflows and the map agree
```

A finding is printed on standard error, the units still run, and the run
exits 17 with the outcome `workflows-disagree`. `--list` makes no drift check,
and neither does a run in which no unit is declared, by the merged map or by
the default branch's.

Three things are findings, and each fails the run:

- a declared unit's disagreement: a finding that names a unit or a unit's
  job. A job is a unit's when one of its steps runs the unit, or names the
  unit's script without being its `run`: through `bash` or `sh`, behind a
  longer path, or with other arguments. So a commit that adds an argument to
  a unit's step, or puts `bash` in front of it, and leaves the map alone is
  a finding that names the unit, even when another job still runs the unit
  as declared;
- a unit the default branch's map declares and the tested commit's map does
  not. The runner hands the check the default branch's map, so a commit
  can't take a unit out of what is declared and leave its hosted job not
  covered;
- a `hosted_only` entry whose reason is off the fixed list.

A map that can't be read, or that breaks a field rule, is no finding: the
check can't be made, and the run is incomplete, exit 13 (or exit 2 when the
runner itself refuses the map first).

Everything else is only listed. A hosted job that is no unit's is not
covered: a local run doesn't stand for it, and it fails nothing, so a
repository can declare a few units and leave its other jobs as they are. The
report counts what the check found in such jobs, and
`scripts/check-ci-coverage.sh`, run by hand, lists each line with
`not covered:` before its rule and still exits 0:

```text
local-ci: drift check: 361 not covered: found in hosted jobs that run no unit, which this run does not stand for and which fail nothing; scripts/check-ci-coverage.sh lists them
```

A unit counts as run only by a job of a workflow a pull request itself
starts, one with a `pull_request` or `pull_request_target` trigger. A workflow
only the merge queue starts is read, and a unit that runs nowhere else is a
finding.

The check reads the workflows with [mikefarah `yq`](https://github.com/mikefarah/yq)
v4, which has to be on your search path; the units themselves don't need it.
Without it the check is not made. The units still run, and a run whose units
all pass is then `incomplete`, exit 13, not a pass, since nothing has said
the hosted jobs run what the units declare. A unit that fails still makes
the run exit 1, and a unit the commit changes still makes it exit 16: both
come before 13 in [the exit codes](#exit-codes). The report says why the
check was not made:

```text
local-ci: drift check: not run: it exited 2: ci-coverage: yq (mikefarah v4) is not on PATH
```

Another program of the same name, such as the Python `yq` that wraps `jq`,
reads a workflow differently and is refused the same way; the line then
quotes the version that program reports. Install mikefarah `yq` v4
ahead of it on your search path and run again. The record holds the same
reason in `drift_check.reason`, with `drift_check.outcome` `not-run`. Any
other reason the check could not be made, such as a workflow that can't be
read, ends the same way.

Besides the command each step runs, the check holds a job that runs a unit to
what the runner does around a unit, which is a fresh clone, the pinned tools
and the unit's own setup:

- the `run:` steps before the unit's step are the unit's `setup`, the same
  commands in the same order. A step there that the unit doesn't declare, a
  setup command the job leaves out, and a setup command anywhere but before
  its unit are findings;
- a job runs one unit. A second unit in the same job starts from what the
  first left, and here each starts fresh. The entries of a suite list are
  the exception: one job runs them all, and here they share a tree (see
  "Units of one hosted job share its tree");
- in the unit's job, a `uses:` step is `actions/checkout` or
  `actions/setup-<tool>`, with a short list of `with` keys, or, before the
  unit only, `actions/cache` of paths under `${{ runner.temp }}`, which hold
  tools and never content of the tree. A checkout given `ref`, `submodules`
  or `lfs`, an action that installs a tool under another name, one that
  generates code, and a cache of any other path (a cargo `target` directory,
  say) are findings. A `uses:` step after the unit's is held to the same
  list: it changes nothing the unit sees, and when it fails, the hosted job
  fails where the local run passed.
  `skills/work-on/references/verification-map.md` has the list and the
  reason for each entry. A setup action there asks for exactly the map's
  pin of its tool (`python-version: '3.15.2'`, not `3.12` or `3.x`, which
  install whichever release is newest), since the local run provisions the
  pin itself;
- a local action is a finding, since the check doesn't read its steps, with
  one exception: `./.github/actions/setup-suites` before the unit, given no
  input but `jq` and `yq`. With `yq` it installs yq at the version its
  `action.yml` names, and the map has to pin yq at that version, with a
  `linux-x86_64` download whose sha256 is the action's `YQ_SHA256`. The
  action's macOS digest, `YQ_SHA256_DARWIN_ARM64`, is held to the pin's
  `darwin-arm64` download the same way, and one without the other is a
  finding; the check reads them all from the tree under test. jq is not pinned by that action: on the
  hosted runner it comes from the runner image or apt, as any unpinned tool
  does, and a unit that needs it names the map's `jq` pin. The action may
  also be given `rust`, `cargo-cache` and `koto`, each only for a unit that
  lists it in its `suites_inputs`. With `rust` the build uses the channel
  `rust-toolchain.toml` names, so the map pins `rustc` at that channel, and
  the unit names `rustc`. Any other input (`shirabe`, `tsuku`) makes it a
  local action like any other.

A commit that changes a unit's `paths` is selected by either side's globs. The
hosted path filter is read from the commit, so a commit that widens `paths` to
reach its own change starts the hosted job; the runner selects the unit for
the same change and reports it as changed, where the default branch's
narrower globs alone would have left it out of a green run.

### A unit of a suite-list entry

Many hosted checks are entries of a suite list (`scripts/ci/*.list`), which
one job runs with `bash scripts/run-suites.sh --list <file>`. A unit can stand
for one such entry: its `run` is `scripts/run-suites.sh` given the list and
the entry's name in its one-entry form, written without `bash`.
`skills/work-on/references/verification-map.md` has the exact array. Here the
runner starts that command in the unit's clone, so the entry's line is read
from the tested tree and runs whatever its events and paths say. A commit that
changes the line's command changes the unit, which is then run under neither
command (see [A commit that changes a unit](#a-commit-that-changes-a-unit)).
An edit to a script the command starts is tested like any other.

The drift check finds the entry's hosted step as the step of a pull-request
job that runs the list, reads the list with the same library the runner
uses, and holds the unit to it:

- the list is run by such a job, the runner reads it, it holds the entry, and
  the entry runs on pull requests (`pr` among its events);
- the unit's `paths` are the entry's: its globs with each `*` written `**`,
  because the list runner's `*` crosses `/` and a unit's does not, then the
  list itself and the runner's own files, a change to which makes the hosted
  job run every entry. An entry whose paths are `*` always runs, and its unit
  has no `paths`. The workflow that runs the list has no path filter of its
  own. A finding prints the list the unit has to declare;
- the list's job is held to the same rules as any unit's job: its env, its
  shell, its container and services, its setup actions and the list of
  actions above. Two things in the list step's env are set aside: the
  runner's own variables (`SUITE_JOBS` and the rest), which never reach an
  entry, and a value written as a `${{ }}` expression, which a local run has
  no value for. An entry that reads one of those runs here without it, and
  its unit's `reason` says what the command does then. A value written for
  `SUITE_EVENT` other than `pr`, for `SUITE_READY` other than `1`, and any
  `SUITE_SLICE` are findings, since each would keep the entry from running
  on a pull request. A unit that names `yq` needs the suites setup action
  with `yq` on in the job;
- the `run:` steps before the list's step are held as the steps before a
  unit's are: in order, each is one of the unit's `setup` commands or a step
  its `list_setup` declares, the step's run text and its own env as the
  workflow writes them. `list_setup` is for steps that prepare the runner
  and can't be a script call, such as a git identity or the base for path
  skipping. This runner runs none of them, so an entry that needs what one
  sets fails here rather than passing;
- the job's steps after the list's step are listed as not covered, as is
  each pull-request entry no unit names.

shirabe's 12 static-checks units each declare that job's four preparation
steps in `list_setup`: the merge with a new base branch, which changes nothing
unless the pull request was just moved to one, the look for local sign-offs
(see "How a sign-off is used in hosted CI"), the git identity and the base for
path skipping. The
Rust tests are two units of `scripts/ci/build-and-test.list`, split by test
name so that together they run every test of the workspace once. The
`cargo-test` unit, the `build-and-test@cargo-test` entry, runs every test
whose name does not contain `host_shell_` and is `neutral`: those tests pass
on Linux and macOS alike. The `cargo-test-host-shell` unit, the
`build-and-test@cargo-test-host-shell` entry, runs the five whose names do,
the tests that depend on the host's shell, and is `linux-bound`. Each
declares the build-and-test job's four steps: the look for local sign-offs,
the release build, then the same two. Their ids are the ids of `/work-on`'s
`cargo-test` and `cargo-test-host-shell` commands, so those commands run
through this runner.

The entries that need what only a hosted setup step provides (tsuku, niwa,
the pinned koto releases, MinIO, the latest released shirabe, a copy of the
binary outside the checkout) are in `scripts/ci/build-and-test-hosted.list`,
which the workflow's `build-and-test-hosted` job runs. No unit can stand for
them, and keeping them out of `build-and-test.list` keeps their setup out of
the job a local run can skip. That job's first step, `scripts/suite-select.sh`,
selects the list's entries as the runner would; when path skipping leaves none
of them, the job skips its setup and its suites, and anything the step can't
decide runs the job as before.

When the runner reports such a unit not run here (a platform its class
doesn't cover, a tool off its pin that could not be provisioned, no
container runtime), `/work-on` runs
the command in the working tree instead, as it did before units went
through the runner, but without your GitHub sign-in: the variables `gh` takes
a token from, `GH_HOST`, `BASH_ENV` and `ENV` are unset for that command, and
`GH_CONFIG_DIR` is an empty directory. (`gh auth token` and
`gh auth git-credential` can still read a token from the system keyring.) The
run's log and the verdict name the command and why it fell back. The exception is a command marked `"signoff_only": true`
in the map: it exists only so its unit can be signed off locally, and a host
that can't sign it off would spend local time on it without saving the
hosted run. `/work-on` skips such a command: it runs nothing, its record's
outcome is `skipped-no-signoff`, which the verdict counts as neither a
failure nor a pass, and the run's log says so in one line. The exception is
a check that failed or timed out when it last ran at the same commit and
merge-base: the skip is held, and the verdict doesn't pass until the check's
hosted job does, or a new commit is verified. A runner that is
missing, refuses the call or leaves no readable record still sends the
command to the working tree, flag or not, unless the branch changes the
command of its suite list entry or that list can't be read. shirabe's map
marks the seven
default commands that exist only for sign-off this way: `pre-action-hook`,
`question-guard`, `shirabe-pre-commit`, `handoff-brief`,
`question-commands`, `pending` and `check-rustfmt`.

Most other entries of that list are units too, with the cargo units' env,
setup-suites inputs and `list_setup`. An entry no unit names runs only in the
hosted job. Most of those, `test-skill-session` among them, have no unit because
they pass without koto and leave out their koto cases, and a unit's `PATH`
has a koto only where one of its directories happens to hold one: a local
sign-off could make the hosted job skip cases nobody ran. Two,
`template-waits-engine` and `review-level-engine-class`, can't pass without koto at all.
[The map's README](../../.claude/shirabe-extensions/README.md#suite-list-entries-whose-koto-cases-need-the-hosted-job)
names them all.

Units that also name the same tools (`jq` and `rustc`) share one tree with
the cargo units when a run selects them. The four that pin `yq` or `python3`
as well (`check-template-compat`, `test-koto-open-release`, `test-run-evals`
and `test-evals-shape`) get a tree of their own; none of them reads the
release binary. The ones that read `target/release/shirabe` start with the job's own release
build of the binary: the job's release step has already built it there,
so the hosted run finds the build current, and since this runner runs none
of the job's steps, the first such unit in the shared tree builds the binary
for the rest. A unit is `neutral` only where the macOS floor run
(`macos-floor.yml`) passes the entry's suites with no case skipped that the
hosted entry runs, or where the entry runs no shell suite and nothing it
runs reads the host; each unit's `reason` names the floor runs it rests on.
The rest are `linux-bound`.

### Which repository

The commit is merged with the default branch of the GitHub repository your
checkout pushes to: the `owner/name` that the push URL of the branch's remote
ends with (`origin` when the branch has none configured). That comes from
your checkout's git configuration, which a commit can't edit, so a commit
can't choose the branch it is tested against.

The default branch is fetched under your git configuration, so that a
credential helper or a proxy can reach a private repository. A
`url.<base>.insteadOf` rewrite there can also send the read to another
server, a stale mirror included, and the run then passes against an old
default branch. The report says when a rewrite answered, and the record
holds the URL that did in `default_url_effective`, with
`default_url_rewritten` true:

```text
local-ci: a URL rewrite in your git configuration answered for https://github.com/acme/widget.git: the default branch was read from https://mirror.example/acme/widget.git
```

That line is a report, not a check. Anything that trusts a result compares
the record's `default_commit` with the real default branch itself.

The map's `local_ci.repository` confirms it. The run stops with exit 2, naming
both, when the default branch's map or the tested commit's map names another
repository, and when neither names one. A checkout that pushes to a fork under
another name is refused the same way: run from a checkout whose remote is the
repository itself. A checkout with no remote can't be run from at all.

### Each unit starts fresh

Every unit starts as a hosted job does, from a fresh checkout on a fresh
machine; units that one hosted job runs share its tree, as described in the
next section. The runner builds the merge once, in a repository of its own that
no unit is given, and keeps it read-only. For each unit it makes a new
directory, clones that repository into it without sharing a file with it,
checks the merge commit out, and makes an empty `HOME`, `TMPDIR` and
configuration directories beside the tree. When the unit ends, the whole
directory is removed.

So nothing a unit does to its copy reaches the next one. That covers the
files of the tree, and it covers the repository behind them: a hook, a
setting in its configuration file (a second remote, a work tree set
elsewhere, a configured command), attributes and exclude files, a sparse
checkout, a skip-worktree flag on a file, a branch or a tag, and a submodule
the unit initialised. The first unit's tree is made the same way as every
other, so each one is exactly what the preparation gives. The runner's own
git commands never run in a repository a unit has written to.

Two things are outside this. Files a unit writes outside the directory it is
given are not undone: a unit runs as you. And the `--shared-build` directory
is never cleaned, since sharing is what it is for. A unit that fails without
it fails on the hosted run too.

A fresh clone for each unit copies the repository's history each time, so a
run of many units on a large repository spends time and disk on it.

### Units of one hosted job share its tree

Units that stand for entries of one suite list are the exception. The hosted
job that runs a list runs every entry in its one checkout, one after another,
with one `HOME` and one runner temp directory, after running its setup once.
Giving each of those units a fresh clone here would make each pay a cold
build the hosted job pays once: a Rust workspace whose tests are split into
two entries of one list builds twice, and a second clone at another path
rebuilds even with a shared cargo target directory, since cargo keys the
workspace's crates by path and modification time.

So the runner runs such units the way the job does. Units of the same list
file (each a unit whose `run` is that list's one-entry form, described under
"A unit of a suite-list entry") whose hosted job runs on the same platform
and whose other fields all agree form a group. The fields compared are every
field but `id`, `run`, `paths`, `reason`, `timeout_secs` and `class`: `env`,
`tools`, `setup`, `list_setup`, `container`, `max_procs` and any other key.
The class is replaced by the platform of the job: Linux for a `neutral` or
`linux-bound` unit, since the drift check allows a job on macOS only
`per-platform` units, and the run's platform for a `per-platform` unit's leg.
So on Linux a `neutral` and a `linux-bound` unit of one list share a tree, as
they share the hosted Linux job. The drift check is what ties a list file to
the job that runs it, and holds that job to each unit's env, setup and
`list_setup`, so units that disagree on any of those can't be the same job's
and run apart.

A group's units run one after another, in the order they were selected, at
the place of the group's first unit, in one directory: the tree, `HOME` and
`TMPDIR` are all three shared, as the job shares its checkout, home and
runner temp between steps. The group's setup runs once, before the first of
its units. When the setup fails, no unit of the group starts and each says
why, as the hosted job stops before the list. A unit that fails or times out
doesn't stop the next one, as a failing entry doesn't stop the list. Each
unit keeps its own line, outcome and record entry; its record entry's
`shared_tree_with` names the unit the directory was made for, and the report
prints a line on standard error when a unit is given another's directory:

```text
local-ci: running cargo-test-host-shell in the tree, HOME and TMPDIR of cargo-test, which its hosted job shares between them
```

Every other unit, a unit of another list included, still gets a directory of
its own. `--list` prints the units in the map's order.

### The git state a unit sees

The clean copy is a git repository, set up as a hosted checkout is and not as
yours is:

- `origin` is the URL the default branch was fetched from, not your checkout
  or your remote;
- the one ref is `origin/<default branch>`, at the commit the run merged, so
  a script that diffs against `origin/main` reads the same commit as the
  merge and never a stale local branch;
- `HEAD` is the merge commit, detached;
- none of your branches, tags or other remotes are there.

One difference remains. The copy holds the whole history of both commits,
where a hosted checkout at its default depth holds the merge commit alone. A
unit that reads history passes here, and its hosted job passes only when its
workflow fetches that history.

A unit's `tree_only` field is reserved: the runner checks its shape and reads
nothing from it, and every unit gets the repository described here. A commit
that changes the field has still changed the unit's definition.

## Not covered on this platform

A unit's class says which platform's run counts for it:

| Class | Covered by |
|-------|------------|
| `neutral` | a run on any platform |
| `linux-bound`, and a unit with no class | a run on Linux only |
| `per-platform` | one leg per platform, printed as `<id>@linux` and `<id>@macos`; a run covers the leg of the platform it ran on |

A unit or leg this platform can't cover is printed with the outcome
`not-covered` and the reason. It isn't a failure and doesn't change the exit
code: a run where every selected unit passed or is not covered exits 0. The
other platform's run, local or hosted, is what covers it.

## The environment a unit sees

Every unit but a container unit starts through `env -i`, so it sees these
variables and no others:

| Variable | Value |
|----------|-------|
| `CI` | `true` |
| `TERM` | `dumb` |
| `TZ` | `UTC`, the hosted runner's time zone, whatever your machine's is |
| `LANG`, `LC_ALL` | `C.UTF-8` where `locale -a` lists it; `C` on a host that has no `C.UTF-8`, an older macOS for example. The report prints the one used and the record keeps it as `locale` |
| `HOME`, `TMPDIR`, `XDG_CONFIG_HOME`, `GH_CONFIG_DIR` | directories inside the unit's own directory, made empty for each unit |
| `PATH` | the directory of each tool this run provisioned that the unit names, then the directory of each pinned tool as your search path holds it, then the system directories of the platform |
| `RUSTUP_HOME`, `CARGO_HOME` | your own value when your shell sets one; otherwise the toolchain manager's default directory under your home when it exists; otherwise unset |
| `CARGO_BUILD_JOBS` | your own value when your shell sets it to a whole number from 1 to 9999; otherwise unset, with a line on stderr when it held something else |
| `LOCAL_CI_SHARED_BUILD` | the `--shared-build` directory, only when the option is given |
| the map's `local_ci.env` | as written |
| the unit's own `env` | as written, after `local_ci.env` |

The file-creation mask is 022. The declaration is in
`scripts/local-ci/env.sh`, and the first lines of every report print the
resulting set, so a report shows what its units ran with.

A map's `local_ci.env` and a unit's `env` may add any variable except `PATH`,
`HOME`, `TMPDIR`, `BASH_ENV`, `ENV` and any name starting `LD_` or `DYLD_`; a
map that sets one of those is refused before any unit starts. `GH_CONFIG_DIR`,
`XDG_CONFIG_HOME` and `CI` are not reserved, so a map can set them, and a
value given there replaces the one in the table.

Nothing else from your shell reaches a unit: not a token variable, not your
search path beyond the directories of the tools the default branch pins and
those of the tools the run provisioned. The exception is the row
above for `RUSTUP_HOME` and `CARGO_HOME`, which carry your shell's values when
it sets them, so that a unit finds the toolchains you have installed, and the
row for `CARGO_BUILD_JOBS`, so that a host's limit on parallel compile jobs
holds inside each unit's build too.

### Tool pins

A unit's `tools` names entries of the map's `tools` section, each a pinned
`version` and a `probe` command that prints the installed version. Before the
first unit runs, the runner starts the probe of every tool a unit it is about
to start names, once each, and compares: the version it prints has to equal
the pin exactly, so a pin of `1.7` is not met by `1.7.1`, nor by macOS's own
`jq-1.7.1-apple`: on such a Mac the runner downloads the pinned jq, as below,
and there is nothing to install by hand.

A tool that is missing or at another version is provisioned, the way the
hosted job's setup installs it, when its pin gives a route for your machine
in `provision`:

- a download for your platform, keyed `linux-x86_64`, `darwin-arm64` or
  `darwin-x86_64` (read from `uname`, never from `LOCAL_CI_PLATFORM`): an
  https URL and the sha256 the file must have, and for an archive the
  directory inside it that holds the programs (`bin`);
- for `rustc`, rustup: the runner runs `rustup toolchain install <version>`
  with the minimal profile, using the rustup on the unit's search path or in
  `CARGO_HOME/bin`, under the same toolchain homes a unit gets.

A download is fetched once into
`${XDG_CACHE_HOME:-$HOME/.cache}/shirabe/local-ci/tools/<tool>-<version>-<platform>`
and kept there only when its sha256 is the pinned one, so a second run
downloads nothing. Every run copies the cached file into its throwaway
directory, hashes the copy again and unpacks that copy, so a cached file that
no longer matches is refused rather than used; it is not downloaded over
either, and the reason says to remove it. The provisioned copy is then probed
with its directory first on the search path and has to print exactly the
pin. That directory goes first on the search path of every unit that names
the tool, ahead of your own copy, which never stands in for the pin.

When the pin can't be provisioned, the unit is not run, and its line names
the tool, the pinned version, what your machine has and why provisioning
failed: no download for your platform, a download that failed, a digest
other than the pinned one, a provisioned copy whose probe prints another
version, no rustup, or a cache directory that is a symbolic link or another
user's. A tool whose pin has no `provision` at all is not run as before:
install the pinned version yourself and put it first on your search path.

The report prints a line for each tool it probed, saying whether the pin was
found on your machine or provisioned, the URL (or the rustup command) it came
from, and whether a cached download was used; the record keeps the same in
`tools`.

A probe's program is a name found on the unit's search path, or an absolute
path. A path inside the tree, such as `ci/version.sh`, is refused when the map
is read, on the default branch's side and on the tested commit's: it would be
the commit's own script answering for the tool. A probe starts in the file
system's root and not in the tree, so an argument written as a relative path
(`bash ci/version.sh`) reaches no script of the commit either: the probe
fails, and the unit is not run.

The pins a run checks are the default branch's. A commit that changes a pin
is not tested under the old one: every unit that names the tool is reported
as changed, as [above](#a-commit-that-changes-a-unit). A provision route is
not part of the pin: it changes how this run obtains the version, not the
version, so a commit that adds or edits one changes no unit. Routes are read
from the default branch's map only, as its units, pins and `local_ci` are: a
route picks the binary that answers for a pinned tool, and a route chosen by
the commit under test would let it pick what judges it. So a route the tested
commit adds or edits is not used. Until it is on the default branch, a tool
off its pin stays not run as before, and the hosted run covers the unit.

The search path is built from the default branch's tools too. Each pinned
tool's directory goes ahead of the system directories, with everything else
that directory holds, so a tool only the tested commit adds puts no directory
there: it would change which `git` or `awk` an unchanged unit finds. A unit
that names such a tool finds it only when it is already in a directory on the
path, and is otherwise not run until the tool is on the default branch. When
the default branch has no map at all, the commit's own tools are used.

A tool no unit lists is not pinned. bash, git, awk and every other program a
unit calls without naming it in `tools` run at whatever version your machine
has, which can differ from the hosted runner's. The report prints the bash
and git versions on the unit's search path, and the record keeps them as
`host_tools`, so a result can be read against them.

A tool entry may carry a `sha256`. The runner checks its shape and compares
it between the two sides, and doesn't use it for anything else yet; a
download's digest is the one in its `provision` route.

A unit's `setup` lists what its hosted job runs before it: a build, an
install script. Each entry is one call of a script in the repository with its
arguments. The runner starts them in order in the unit's own clone, under the
unit's environment, before the unit, so what they leave is there for that unit
and for no other (units of one hosted job share theirs and run it once; see
"Units of one hosted job share its tree"). A setup command that fails leaves
the unit not run, with the command named, and the run exits 13. A unit with
setup pays for it on every run. A map-wide `local_ci.setup` is refused: setup belongs to a unit.

For a container unit, each setup command and the unit itself run in separate
containers from the same image. Only what setup writes into the unit's own
directory (its tree, `HOME` and `TMPDIR`) is there for the unit: a package
installed into the image's own file system is gone when that container ends.

### Containers

A unit that declares a `container` (an image named by digest) runs in a
disposable container from docker or podman, not privileged and with no
runtime socket. The one directory mounted is the unit's own, with its tree,
`HOME` and `TMPDIR`; the runner's part of the throwaway directory is not
mounted. With neither runtime on the search path the unit is not run.

A container unit does not start through `env -i`. The container runtime
starts it, and the runner hands the runtime each variable of the table as an
environment flag, except `PATH`, `RUSTUP_HOME` and `CARGO_HOME`. The unit
therefore has the image's own search path and toolchain, and nothing of the
host's.

The container runs as your user and group, not as the image's root, so the
files it writes in its directory are yours and the runner removes them. Under
podman that runs rootless, which podman itself reports, the runner also keeps
your user id inside the container; under podman run as root it doesn't ask
for that. A unit that needs root inside its container can't have it this way.
If a unit still leaves files the runner can't remove, the next unit is not
run, the message names the directory, and you remove it as an administrator
before running again.

## Exit codes

| Code | Meaning |
|------|---------|
| 0 | every selected unit passed or is not covered on this platform; also a run that selected no unit. The record's `outcome` tells the three apart |
| 1 | a unit failed; also when another unit of the same run was not run, so a run with both a failed and a not-run unit exits 1 |
| 2 | usage error, or no usable map; also `--list` when a selected unit's definition could not be read; also a run that can't be set up (started as root, a directory of the runner's that is a symbolic link or another user's, a git too old to build the merge, a remote or URL that doesn't answer, a commit with no history in common with the default branch) |
| 10 | the branch has no pushed head |
| 11 | the local head differs from the pushed head |
| 12 | the commit conflicts with the default branch |
| 13 | a unit was not run (a pinned tool is missing or at another version and could not be provisioned, a container unit has no runtime, its program can't be started, a setup command of its own failed or could not start, its own tree, `HOME` and `TMPDIR` could not be made, or its fields or its `env` could not be read); also when the drift check could not be made. In both cases only when no unit failed (1), none was changed (16) and the drift check has no finding (17) |
| 14 | no slot became free within the wait |
| 15 | free disk is below the threshold |
| 16 | a unit was not run because the tested commit changes its definition or removes it from the map; also when another unit was not run for a reason of exit 13 |
| 17 | the drift check has a finding: the tested tree's hosted workflows and its map disagree, and no unit failed or was changed |

Interrupted by SIGINT or SIGTERM, the runner stops the running unit and
everything the unit started, removes the throwaway directory, gives its slot
back, writes no record, and ends with the shell's status for the signal.

## Defaults and limits

| Setting | Default | Change it with |
|---------|---------|----------------|
| Runs at once on one machine | 1 slot | `LOCAL_CI_SLOTS` in your shell |
| Wait for a slot | 900 seconds, then exit 14 | `--wait-secs <n>` |
| Free disk a run needs | 5 GB, or exit 15 | `local_ci.min_free_gb` in the map |

The three defaults are defined in `scripts/local-ci/slots.sh`. The free-disk
figure is read from the invoking checkout before anything is cloned and
checked again after the fetch against the `local_ci` section the run uses
(the default branch's, or the tested commit's when the default branch has
none), so a commit can't lower it. A section that names no figure stands for
the 5 GB default there too, not for none. shirabe's map sets `min_free_gb`
to 5.

The first figure is your working copy's, uncommitted edits included. It can
only raise the committed figure, never lower it, and the report and the
record say which figure the run was held to and where it came from, as one
of four words: `default-branch` (the default branch's map), `tested-commit`
(the tested commit's map), `runner-default` or `working-copy`.

A unit's own deadline is its `timeout_secs`, 1800 seconds when it names none.

## Where a run writes

| What | Where |
|------|-------|
| The throwaway directory | `${XDG_CACHE_HOME:-$HOME/.cache}/shirabe/local-ci/runs`, removed when the run ends |
| Provisioned tools' downloads | `${XDG_CACHE_HOME:-$HOME/.cache}/shirabe/local-ci/tools`, one directory per tool, version and platform, kept between runs |
| Slots and run records | `${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/local-ci` |

All of them are mode 0700. A directory there that is a symbolic link or
another user's is refused, and no other place is used instead. What a killed
run left is removed at the next start. Your home directory and the checkout
you started the run from are not written to.

A run's throwaway directory has three parts:

| Part | Holds | Who is given it |
|------|-------|-----------------|
| `unit` | the tree, `HOME` and `TMPDIR` of the unit that is running, made before it and removed after it (for a group of units one hosted job runs, made before the first and removed after the last) | the unit: its variables point there, and a container mounts it |
| `runner` | the repository every tree is cloned from, kept read-only; each unit's log; the tool probes' output | the runner only: no unit's variable points there and no container mounts it |
| `provisioned` | the tools this run provisioned, each unpacked or installed from a copy of its cached download hashed again for this run | a unit that names one of them: that tool's directory is first on its search path |

What the runner decides from is not read back from a file a unit ran beside.
Every tool is probed before the first unit starts. A probe's output is
written under `runner` and read once, as soon as the probe ends; the answer
goes straight into the runner's own memory and is never written to a file,
as each unit's line for the record isn't. A unit that
writes a probe answer or a unit line into the throwaway directory changes no
result. This keeps one unit from answering for another by accident or by a
path it was handed; it is not a lock, since a unit runs as you and can write
wherever you can.

Probing once has a limit of its own. The answer is the tool's version when
the run started, so a unit that replaces a pinned tool on your search path
changes what later units run without changing what the record says they ran.

Your git configuration doesn't reach the tree. Both clones, and every git
command the runner runs in the repository it made or in a unit's tree, run
with the global and the system configuration off, so a `core.autocrlf` or a
filter of yours changes no file a unit sees. What git takes from outside
those two files is off as well: your attributes and excludes files
(`$XDG_CONFIG_HOME/git/attributes` or `$HOME/.config/git/attributes`, where an
`eol` or `filter` attribute rewrites files as `core.autocrlf` does), the
system's attributes file, and configuration handed over in the environment
(`GIT_CONFIG_COUNT` with its keys and values, and `GIT_CONFIG_PARAMETERS`).

Two kinds of git command do run under your configuration. The first reads
your own checkout and the runner's: which branch you are on, which remote it
pushes to, the commit ids, whether the runner's own files have uncommitted
changes. Those read what is already there and write nothing.

The second is the reads of a remote. There
are four: the `git ls-remote` that reads the pushed head of the tested
branch, the `git ls-remote` that reads the default branch's name, the
`git fetch` of the default branch's head, and with `--ref` the `git fetch` of
the tested branch. They are the only commands that talk to a server, and
they reach it the way your own `git fetch` does: through your credential
helper, your `url.<base>.insteadOf` rewrites, your proxy and your
certificates. Without those a private repository, or one you reach over SSH,
could not be read at all, and the runner would need a token of its own, which
it never takes.

None of the four can change what is tested. They write objects and one ref
into a repository with no work tree, so no file is checked out and no
line-ending, filter or attributes setting has anything to act on. An object
is named by its content, the commits are then read back by id, and the report
and the record give those ids (`commit`, `default_commit`, `merge_commit`).
What your configuration does decide is which server answers for the URL the
report prints: a rewrite of yours is followed, as it is when you push.

### What a record is evidence of

A record is evidence of what an honest run did. It is not evidence against a
hostile author. The repository every tree is cloned from and the directory
the records are kept in are both writable by the same user the units run as:
read-only permissions on the first stop a stray write and nothing more, and a
unit, or whoever starts the run, can write a record by hand. Nothing in a
record is signed.

So a later gate that accepts a record doesn't rely on the record resisting
tampering. It relies on who is involved: the signoff's creator and the pull
request's author are the maintainer, who has no one to deceive but
themselves. A record for a commit someone else wrote, or one someone else
handed you, proves nothing about that commit.

## The report and the record

A report prints the environment set; the bash and git versions, the runner's
own commit and the free-disk threshold; then the tested commit, the
repository, the default branch's commit and the URL it was fetched from, the
merge commit and the platform; what the drift check found; then one line per
unit:

```text
unit check-sentinel                   neutral      passed          1s
unit check-no-duplicate-rule-list     neutral      passed          2s
```

The runner's own commit is the commit of the checkout `scripts/local-ci.sh`
was started from, and the line says when the runner's own files there have
uncommitted changes: `scripts/local-ci.sh`, `scripts/local-ci/`,
`skills/work-on/scripts/verification-lib.sh`, and the drift check's
`scripts/check-ci-coverage.sh` and `scripts/ci-coverage-lib.sh`, which decide
exit 17. A run made by an edited runner
is not a run of the committed one; an edit elsewhere in that checkout changes
nothing the runner does and is not counted.

Each line has the unit's id, class, outcome (`passed`, `failed`, `not-run`,
`not-covered`) and duration. A `failed`, `not-run` or `not-covered` line ends
with the reason; a failed unit's is its exit status, or that it timed out or
was stopped for starting too many processes. After the units come whether
shared build output was used, the record's path and the total wall time. The
last 200 lines a failed unit printed go to standard error.

Three variables exist for the runner's own tests, and a report says so when
one is set: `LOCAL_CI_GITHUB_URL` replaces `https://github.com` in the URL
the default branch is fetched from, `LOCAL_CI_PLATFORM` replaces the
platform the machine reports, and `LOCAL_CI_DRIFT_CHECK` names a program to
run in place of the drift check. A run made under any of them is not a result
for the real repository, platform or workflows, and the record says which
were set (`github_url_overridden`, `platform_override`,
`drift_check.program_overridden`).

Two more exist for the tests of provisioning: `LOCAL_CI_PROVISION_FILE_URLS=1`
lets a route's URL be a `file://` one as well as https, and `LOCAL_CI_RUSTUP`
names a program to run as rustup. A tool provisioned under either says so in
its report line and its record entry, which name the URL or the program run.

Each run that finishes writes one JSON record, mode 0600. These are all of
its fields:

| Field | Holds |
|-------|-------|
| `schema` | `shirabe-local-ci-record/v1` |
| `started_at`, `total_secs` | when the run started, in UTC, and how long it took |
| `outcome` | the run in one word; see below |
| `exit_code` | the code the run exited with, decided by the same rule as `outcome` |
| `commit`, `commit_pushed` | the tested commit, and whether it was read from the remote |
| `default_branch`, `default_commit` | the default branch's name and the head that was fetched |
| `merge_commit` | the merge of the two, which the units ran on |
| `maps` | `default_branch` and `merge_commit`: the map file of each of those two commits as git names it (a blob id), null for a side with no map. Two records with the same pair were produced with the same unit definitions, pins and `local_ci` section |
| `repository`, `default_url`, `github_url_overridden` | the repository, the URL its default branch was asked from, and whether `LOCAL_CI_GITHUB_URL` replaced the real one |
| `default_url_effective`, `default_url_rewritten` | the URL git read after any `insteadOf` rewrite of your configuration, and whether it differs from `default_url` |
| `platform`, `platform_override`, `platform_uname` | the platform the run answers for, the override when one was set (else null), and what the machine reports |
| `selection` | `{"mode": "paths"}` when the change's paths chose the units, or `{"mode": "named", "units": [...]}` with the ids given to `--unit` |
| `units_not_selected` | the ids of the declared units this run did not select |
| `runner` | the runner's own `commit` and `uncommitted_changes` (its own files only), both null when it isn't run from a git checkout |
| `env_names`, `locale` | the names of the variables every unit got, never their values, and the locale used |
| `min_free_gb` | the threshold in `gb`, and `from`: `default-branch`, `tested-commit`, `runner-default` or `working-copy` |
| `host_tools` | the `bash` and `git` versions no unit pins, null for one that is not on the unit's search path |
| `tools` | for each tool that was probed: `pinned`, the pinned version; `source`, `host` or `provisioned` when the pin was met, null when it was not; `found`, the version the units ran with (your machine's when the pin was not met) or null; `why`, the reason your machine's probe found none, else null; `host_found`, the version on your machine or null; `provisioned_from`, the URL or rustup command provisioning used, null when none was tried; `provision_cached`, true when a cached download was used, false when this run downloaded it, null otherwise; `provision_why`, why provisioning failed, else null |
| `drift_check` | `outcome`: `agree`, `findings`, `not-run`, or `not-needed` for a run in which no unit is declared; `findings`, each finding as the check printed it; `reason`, why it was not run, else null; `program_overridden`, true when `LOCAL_CI_DRIFT_CHECK` replaced the check |
| `units` | one entry per unit line; see below |
| `shared_build` | `used`, and the directory's `path` or null |

`outcome` and `exit_code` come from one rule, read from the top:

| `outcome` | `exit_code` | When |
|-----------|-------------|------|
| `failed` | 1 | a unit failed |
| `definition-changed` | 16 | no unit failed, and the tested commit changes the definition of a selected unit or removes it from the map |
| `workflows-disagree` | 17 | neither of those, and the drift check has a finding |
| `incomplete` | 13 | none of those, and a unit was not run for another reason or the drift check could not be made |
| `no-units` | 0 | the change selected no unit |
| `not-covered` | 0 | no selected unit is covered on this platform |
| `passed` | 0 | every unit that this platform covers ran and passed |

Three outcomes exit 0 and only `passed` is a pass: read `outcome`, not the
exit code, before treating a record as coverage.

Each entry of `units` has `id` as the map writes it, or `selected-unit-N`
with the class `unknown` for a unit whose fields could not be read; `platform`, the
platform the line answers for, which is never null (the leg of a
`per-platform` unit, `linux` for a `linux-bound` unit wherever the run was,
and the run's platform for a `neutral` one; the `<id>@<platform>` form is the
report's only); `class`; `outcome`; `duration_secs`, null for a line that is
not covered; `reason`, null for a unit that passed, and otherwise a sentence
that stands without the report beside it; `definition_changed`, null
unless the tested commit changes the unit, and then each changed field with
both values; and `shared_tree_with`, the id of the unit whose tree, `HOME` and
`TMPDIR` this one was given because one hosted job runs both, null for a unit
given its own. The entries are in the order the units ran, which puts a
group's units together.

It holds no unit output. Records are not pruned, and `--list` writes none.

## How a sign-off is published

A run posts nothing itself. Its result reaches GitHub when you push the
commit it tested, through the git `pre-push` hook `shirabe install-hooks`
installs beside the pre-commit one (an existing `pre-push` hook of another
origin is left alone and reported, as for pre-commit). The hook runs no test,
never blocks or fails a push and prints nothing. What it has to say goes to
`.git/shirabe/local-ci-post.log` (under the repository's git directory),
which it cuts back to its last 500 lines once it passes 256 KiB.

For each commit a push sends, the hook looks for a record of exactly that
commit in the two places records are kept: the runner's records directory
(see "Where a run writes") and the copy a verification run keeps beside its
result, `verification/<name>/<commit>/local-ci.json` under the same state
directory. A record counts when its drift check agreed (`agree`), no test
variable was set, it names the repository the push goes to, and a unit
passed; the latest such record is used. When there is none, nothing happens.
When there is one, the hook starts the poster, `shirabe-local-ci-post` in the
hooks directory (the source is `scripts/local-ci-post.sh`), detached from the
push, and returns at once.

The poster does nothing unless `gh` and `jq` are on your search path, the gh
login is authenticated, and GitHub says it can push to the repository the
record names (the `permissions.push` field of `gh api repos/<owner>/<repo>`). It waits
up to 60 seconds for the commit to reach GitHub, then posts one commit status
per unit the record shows `passed`:

| Field | Value |
|-------|-------|
| context | `local-ci/<unit id>@<platform>`, the platform `linux` or `macos`: the one the unit's record entry answers for, which for a passed unit is the host the run ran on |
| state | `success` |
| description | `def=<map blob> base=<default commit>`, both full hexadecimal object ids, separated by one space |

`base` is the record's `default_commit`, the default branch's commit the run
merged. `def` is the record's `maps.default_branch`, the blob id of the
verification map on that commit, from which every passed unit's definition
was read. The description is at most 138 characters, inside GitHub's limit of
140, and a reader can split it on the space and the first `=` of each part.
A record whose default branch had no map gets no status.

A unit that failed, was not run, is not covered on this platform, or whose
definition the tested commit changes gets nothing: only a pass is signed
off. A status with the same context and description already on the commit is
not posted again, so pushing the same commit twice posts once. Every failure
(gh missing, no push access, the commit not on GitHub within the wait, an API
error) is written to the log and nothing is retried.

A sign-off belongs to one commit. Amend or rebase it and the new commit has
no record, so nothing is posted for it until a run tests it.

The statuses are for GitHub's view of the commit. `skills/work-on/scripts/pr-checks.sh`,
which /work-on reads a pull request's checks through, leaves every
`local-ci/*` row out of its list.

## How a sign-off is used in hosted CI

On a pull request, the jobs that run a suite list (`static-checks` in
`ci-static.yml` and `build-and-test` in `build-and-test.yml`) skip an entry
when a local sign-off on the pull request's head commit stands for it. A push
to the default branch skips nothing this way.

### When a sign-off counts

`scripts/signoff-check.sh` makes the decision, entry by entry. An entry is
skipped only when every unit whose `run` is that entry's one-entry form has a
valid sign-off. A sign-off is valid when all of these hold:

- The newest result named `local-ci/<unit id>@<platform>` on the head commit,
  counting both commit statuses and check runs, is a status in state
  `success`. An older success under a newer failure or pending status doesn't
  count, and neither does a check run of that name.
- An account of type User posted it. GitHub only lets an account that can
  push to the repository post a status, and a status a Bot or an App posted
  (a workflow's own token, say) is never accepted.
- The platform fits the unit's class. A `linux-bound` unit (or one with no
  class) needs `@linux`. A `per-platform` unit needs the platform of the job,
  which is Linux for both jobs today. A `neutral` unit is satisfied by
  either `@linux` or `@macos`.
- The description is exactly `def=<hex> base=<hex>`.
- `def` is the blob of the verification map at `base`, and the unit the
  pull request's tree declares is the same as the one that map declares.
- `base` is an ancestor of the commit the hosted run merged the pull request
  with (the merge commit's first parent), and no commit from `base` to that
  commit touches anything the unit depends on: the unit's `paths`, or the
  entry's paths when the unit has none (an entry whose paths are `*` is
  refused on any change at all), the verification map, the suite list, the
  suite runner and the files it protects (its library, `.github/actions/`
  and `.github/workflows/` among them), the local runner, the drift check, or
  the sign-off scripts themselves. A merge on the default branch counts by
  everything it brought onto it.

The check fetches `base` if the checkout doesn't have it. Both jobs check out
the whole history, so it normally does, and a base that can't be fetched
means the entry runs.

A pull request that itself changes a file that decides or performs the skip
skips nothing at all, at the start of the job and in the runner alike: the
sign-off scripts, the verification map, the local runner with its poster and
pre-push hook, the drift check, every suite list, and everything the suite
runner already protects for path skipping (its library and runners,
`.github/workflows/` and `.github/actions/`). The changed paths are the
files of the diff from the merged-with commit's merge base with the head to
the head (`<merged-with commit>...<head>`), and each entry's line names the
file. When that diff can't be computed, nothing is skipped either.

Two kinds of entry are never skipped: the drift check's own entry
(`check-ci-coverage`), and any entry no unit names. So only the entries of
`static-checks.list` and `build-and-test.list` that shirabe's units stand
for can be skipped. `build-and-test-hosted.list` has no unit, and its job
reads no sign-off.

### It never waits

The check reads what is on the head commit when the job reaches it, once,
and decides. A sign-off posted a minute later is not seen by that run. The
job doesn't wait for a local run to finish, and a local run never holds up a
hosted one.

Anything unexpected means the entry runs: no token, an API error, a
description that doesn't parse, a base that isn't there, a map that can't be
read. The check fails closed and the job runs as it would without it.

`build-and-test` grants its token `statuses: read` and `checks: read` for
the read. `static-checks` holds `contents: read` and nothing more, which
`scripts/check-ci-layout.sh` requires of a job that runs a suite list in
place of several former jobs; where GitHub refuses that token the read,
nothing is skipped there.

### At the start of the job

The first step after the checkout, `Look for local sign-offs`, runs
`scripts/signoff-decide.sh` on the job's list before any setup. It selects
the entries the runner would run (the same event and path skipping) and asks
the check about each one. When every one of them is signed off, it says so
and every later setup step and the runner step are skipped, so the job ends
in seconds. In `static-checks` the drift check's entry is always left, so the
whole job can't end early there; when the drift check is all that is left,
only the Python setup it doesn't need is skipped, and the runner skips the
signed-off entries one by one. Otherwise the job runs as before, and the
runner asks the check again before it starts the suites.

### Reading the job log

Each decision is one line of the log, from the start-of-job step and again
from the runner:

```text
signoff: skip check-sentinel: signed off locally (local-ci/check-sentinel@linux)
signoff: run check-cost-rows: scripts/check-cost-rows.sh changed on the default branch since 3f1c...
signoff: run check-ci-coverage: the drift check is never skipped
signoff: run check-evals: no unit names this entry
signoff: run check-sentinel: the pull request changes scripts/signoff-check.sh, which decides or performs the skip
```

The runner then marks each skipped entry `skipped` in its table and prints
why:

```text
run-suites: skipped check-sentinel (signed off locally (local-ci/check-sentinel@linux))
```

When the check can't be made at all, the runner says that nothing was
skipped and why, for example `run-suites: sign-off: nothing is skipped:
SUITE_SIGNOFF_TOKEN is not set`, and runs everything.

### The runner's switch

`scripts/run-suites.sh` skips signed-off entries only when `SUITE_SIGNOFF=1`,
which the two jobs set on a pull request. It also needs `SUITE_SIGNOFF_SHA`
(the head commit), `SUITE_SIGNOFF_BASE` (the merged-with commit, which the
start-of-job step writes to the job's environment), `SUITE_SIGNOFF_REPO` and
`SUITE_SIGNOFF_TOKEN`. The token goes to the check alone, and no suite is
started with any of these variables. Unset, or with one of them missing, the
runner runs everything as it always has.

`scripts/signoff-read.sh` is the reader underneath: given a repository, a
commit and a list of names, it prints the newest status or check run of each
name on exactly that commit. Its header has the output format. The release
gate reads the same way: `/shirabe:release`'s `release.yml` refuses a release
unless each check its caller names in `required-checks` has a green check
run as its newest result on the release commit, read through this script by
`skills/release/scripts/required-checks.sh`. There a local sign-off status
doesn't count: only a check run passes. A check the commit lacks is run by
the release itself (`skills/release/scripts/required-checks-run.sh`), and
its result counts only when it records on the release commit.

## Seeing a change verified once

A change should be verified once: by hosted CI, by this machine, or split
between them, never by both. `scripts/verified-once.sh` reads what happened
at a pull request's head and says which:

```bash
scripts/verified-once.sh --pr 123
scripts/verified-once.sh --pr 123 --repo tsukumogami/koto --json
scripts/verified-once.sh --report --since 2026-11-24 --repo tsukumogami/shirabe --repo tsukumogami/koto
```

It needs read access and nothing else. Every GitHub call is a
`gh api --method GET`, and its suite fails if the script makes any other
call, so it posts nothing and can't make a job skip. Without `--repo` it
reads the repository of the checkout you run it in.

`--pr` judges the pull request's final head and exits 0 when the head was
verified once, or when the plan recorded that nothing verifies it; 1 for a
double run or a missed check; 2 when it can't tell. The first line is the
verdict:

- `once: hosted`: every check ran once in hosted CI. A job that failed and
  was run again counts as a retry, not a second run; a job a later attempt
  carried over counts once; a skipped job doesn't count. A repository with
  no map, no records and no sign-off gets this verdict from GitHub alone.
- `once: local (signoff/macos)` or `once: split`: a sign-off covered the
  skipped jobs (or one leg of a job, for `split`) and the rest ran hosted.
- `once: local-only`: no hosted run, and this machine's records say the
  change was verified here. `none`: the plan recorded that nothing verifies
  the change. Either one, read only from the pull request body because this
  machine holds nothing for the head, carries `(self-attested)`.
- `double: <cause>`: a check ran twice. The cause is one of
  `hosted-rerun` (a passed job ran again), `local-unsigned` (a unit ran
  here, nothing was posted, and its hosted job ran it too), `local-rerun`,
  `hand-started` (a suite started outside local-ci, the supervisor or CI),
  `both-sides-route`, `late-signoff` or `signoff-invalid`.
- `missed: <why>`: a skip the ledger doesn't justify, a sign-off no local
  record backs, or a head nothing verified.
- `unclassifiable: <why>`: a read failed, a run is still going, or a
  sign-off is posted with no ledger to read.

The hosted side is read from GitHub: every attempt of every pull-request run
at the head, with each job counted on the platform it ran on. The local side
is read from this machine, under `${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/`:
the local-ci records at the head, the plan log and the suite-run log. A local
unit is paired with the hosted job its plan placed it on, on the same platform,
or on any platform for a `neutral` unit. Run on another machine, the checker
sees GitHub only, and the lines starting `source:` say which local sources it
didn't find.

Some of what the checker reads isn't written yet: the `signoff/<platform>`
status, the aggregator's `run-once ledger` annotation, a record's `pr` and
`caller` fields, and the suite-run log. The verdicts that rest on them
(`once: local`, `once: split`, the unjustified skip, `late-signoff`,
`signoff-invalid`, `local-unsigned`, `local-rerun` and `hand-started`) are
exercised against the fixtures in `scripts/verified-once/fixtures/` until
they are.

### The plan log

Each time `run-verification.sh --plan` decides where a head is verified, it
appends the decision to `${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/verification-plans/<YYYY-MM-DD>.jsonl`,
one file per UTC day, and each result written for a head adds the outcome of
every command it ran. The koto session ends and takes its record with it;
the log stays on this machine, and the checker reads it to tell a head
verified here from one nothing verified. It is never published.

### The report

`--report --since <date>` judges every head of every pull request in the
window, per repository: the head of each pull-request run created in it and
the final head of each pull request updated in it. It prints the verdict
counts and causes, hosted jobs and minutes by platform, and two figures for
how long a head waits on hosted CI: the median time from a head's first
hosted run to its last job's end, and the median of that time's excess over
the head's longest job. Both are taken over busy days, the UTC days whose
count of heads with hosted runs is at or above the median count of the
window's days that had any, and printed for all days beside them. `--json`
prints the same as one object. Neither form prints a path on this machine.

## shirabe's seed units

shirabe's map declares ten units, each an entry of
`scripts/ci/static-checks.list`, the list the `static-checks` job runs. All
are `neutral`:

| Unit | Tools |
|------|-------|
| `check-sentinel` | `jq` |
| `check-no-duplicate-rule-list` | `python3` |
| `check-cost-rows` | none |
| `shipped-paths` | `python3` |
| `interpolation` | none |
| `directives` | none |
| `init-sites` | `python3` |
| `decider-declarations` | `jq`, `yq` |
| `check-tool-diagnostic-discards` | none |
| `check-status-words` | none |

It pins `jq` at 1.7, `python3` at 3.15.2 and `yq` at 4.47.1, the versions the
hosted job has. Each pin carries downloads for Linux x86-64 and both macOS
architectures: jq's release binaries, yq's (the Linux and the macOS arm64
ones are the files the suites setup action installs, and the drift check
holds the checksums equal for both) and python-build-standalone's
`install_only` build of CPython 3.15.2.
So a workstation with another `yq` or `python3` provisions the pinned one
and runs these units instead of leaving them not run. `rustc` is pinned at
1.95.0 with a rustup route. `shipped-paths` scans the lines a pull request
adds. The scan of its description is the `public-text` job of
`validate-pr-body.yml`, which every edit to the text starts, and has no unit;
that job scans the added lines too, and reads no sign-off. The other hosted checks have no unit yet, so a
green local run says these pass and nothing about the rest.

`scripts/check-ci-coverage.sh` compares the units with the workflows and lists
every place they disagree. Its rules are in
`skills/work-on/references/verification-map.md`.
