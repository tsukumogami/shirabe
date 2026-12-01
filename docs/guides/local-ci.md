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

Prints the selected units, each one's class and whether this platform covers
it (`covered` or `not-covered`, where a run prints the outcome), and runs
none. It exits 0 and writes no record.

### `--shared-build <dir>`

Lets units share build output in an existing directory. Each unit sees the
path in `LOCAL_CI_SHARED_BUILD` and decides what to build there; the report
and the record say that it was used. It is the one place outside the
throwaway directory that a run writes, and the only thing that survives from
one unit to the next: everything else a unit leaves is removed before the
next one starts. Without the option the report says no shared build output
was used.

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
the tested commit.

A unit with `paths` runs when the change touches a path one of its globs
matches. A unit without `paths` always runs. Write a glob with `*` and `**`
only. One that holds `?`, `[`, `]` or `!` is refused as a map error: the
runner reads those characters as themselves and a hosted path filter reads
them as a wildcard, a set and an exclusion, so the unit could go unselected
here while its hosted job runs.

### A commit that changes a unit

When the tested commit changes a unit the default branch also declares, the
hosted run starts the changed command, and the default branch's definition no
longer stands for it. The runner doesn't run that unit under either
definition. Its line reads `not-run` and names each changed field with both
values:

```text
unit lint   neutral   not-run   0s  definition changed by the tested commit: run: default branch ["ci/lint.sh"], tested commit ["ci/lint.sh","strict"]
```

The run exits 16, and the record keeps the same fields under the unit's
`definition_changed`. The fields compared are `run`, `class`, `paths`,
`tools`, `env`, `container`, `tree_only`, `sliced_by`, `timeout_secs` and
`max_procs`; a changed `reason` alone changes nothing. Until the change is on
the default branch, the hosted run is what covers that unit. `--list` shows
such a unit as `changed`.

A commit that changes a unit's `paths` is selected by either side's globs. The
hosted path filter is read from the commit, so a commit that widens `paths` to
reach its own change starts the hosted job; the runner selects the unit for
the same change and reports it as changed, where the default branch's
narrower globs alone would have left it out of a green run.

### Which repository

The commit is merged with the default branch of the GitHub repository your
checkout pushes to: the `owner/name` that the push URL of the branch's remote
ends with (`origin` when the branch has none configured). That comes from
your checkout's git configuration, which a commit can't edit, so a commit
can't choose the branch it is tested against.

The map's `local_ci.repository` confirms it. The run stops with exit 2, naming
both, when the default branch's map or the tested commit's map names another
repository, and when neither names one. A checkout that pushes to a fork under
another name is refused the same way: run from a checkout whose remote is the
repository itself. A checkout with no remote can't be run from at all.

### Each unit starts fresh

Every unit starts as a hosted job does, from a fresh checkout on a fresh
machine. Before a unit runs, the runner checks the merge commit out again
over whatever the last unit edited, removes every untracked and ignored file,
and empties the unit's `HOME`, `TMPDIR` and configuration directories. It
also removes any branch or tag the last unit made and points `origin` back
at the repository. A unit never sees what an earlier one built or wrote, so
it can't pass only because of what another left behind. Two things are not
reset: the clean copy's own git configuration file, other than the URL of
`origin`, so a second remote or a setting a unit added there stays; and files
a unit writes outside the tree and its `HOME` and `TMPDIR`.

The runner's own git commands for this reset run in a repository the last
unit could write to, hooks and configuration included. They start with none
of your shell's variables and with hooks switched off, so a hook or a
configured command a unit left behind sees no more than the unit itself did.

The one exception is the `--shared-build` directory, which is outside the
tree and is never cleaned. A unit that fails without it fails on the hosted
run too.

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
nothing from it, and every unit gets the repository described here.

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
| `HOME`, `TMPDIR`, `XDG_CONFIG_HOME`, `GH_CONFIG_DIR` | directories inside the run's throwaway directory, emptied before each unit |
| `PATH` | the directory of each pinned tool, then the system directories of the platform |
| `RUSTUP_HOME`, `CARGO_HOME` | your own value when your shell sets one; otherwise the toolchain manager's default directory under your home when it exists; otherwise unset |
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
search path beyond the pinned tools' directories. The exception is the row
above for `RUSTUP_HOME` and `CARGO_HOME`, which carry your shell's values when
it sets them, so that a unit finds the toolchains you have installed.

### Tool pins

A unit's `tools` names entries of the map's `tools` section, each a pinned
`version` and a `probe` command that prints the installed version. Before the
unit runs, the runner starts the probe and compares: the version it prints
has to equal the pin exactly, so a pin of `1.7` is not met by `1.7.1`. A unit whose tool is
missing or at another version is not run, and its line names the tool, the
pinned version and what was found. The runner installs nothing and puts no
other version in the tool's place: install the pinned version yourself and put
it first on your search path.

A tool no unit lists is not pinned. bash, git, awk and every other program a
unit calls without naming it in `tools` run at whatever version your machine
has, which can differ from the hosted runner's. The report prints the bash
and git versions on the unit's search path, and the record keeps them as
`host_tools`, so a result can be read against them.

A tool entry may carry a `sha256`. The runner checks its shape and doesn't use
it yet.

`local_ci.setup` lists commands a hosted job runs to prepare itself. The
runner doesn't read it and doesn't run them.

### Containers

A unit that declares a `container` (an image named by digest) runs in a
disposable container from docker or podman, with the throwaway directory
mounted, not privileged and with no runtime socket. With neither runtime on
the search path the unit is not run.

A container unit does not start through `env -i`. The container runtime
starts it, and the runner hands the runtime each variable of the table as an
environment flag, except `PATH`, `RUSTUP_HOME` and `CARGO_HOME`. The unit
therefore has the image's own search path and toolchain, and nothing of the
host's.

The container runs as your user and group, not as the image's root, so the
files it writes in the throwaway directory are yours and the run removes
them. Under podman the runner also keeps your user id inside the container. A
unit that needs root inside its container can't have it this way. If a unit
still leaves files the run can't remove, the run says so and leaves the
directory, which you remove yourself.

## Exit codes

| Code | Meaning |
|------|---------|
| 0 | every selected unit passed or is not covered on this platform; also a run that selected no unit. The record's `outcome` tells the three apart |
| 1 | a unit failed; also when another unit of the same run was not run, so a run with both a failed and a not-run unit exits 1 |
| 2 | usage error, or no usable map; also a run that can't be set up (started as root, a directory of the runner's that is a symbolic link or another user's, a git too old to build the merge, a remote or URL that doesn't answer, a commit with no history in common with the default branch) |
| 10 | the branch has no pushed head |
| 11 | the local head differs from the pushed head |
| 12 | the commit conflicts with the default branch |
| 13 | a unit was not run (a pinned tool is missing or at another version, a container unit has no runtime, its program can't be started, or the tree, `HOME` and `TMPDIR` could not be made fresh for it) |
| 14 | no slot became free within the wait |
| 15 | free disk is below the threshold |
| 16 | a unit was not run because the tested commit changes its definition; also when another unit was not run for a reason of exit 13 |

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
record say which figure the run was held to and where it came from: the
default branch's map, the tested commit's map, the runner's default, or your
working copy.

A unit's own deadline is its `timeout_secs`, 1800 seconds when it names none.

## Where a run writes

| What | Where |
|------|-------|
| The throwaway directory | `${XDG_CACHE_HOME:-$HOME/.cache}/shirabe/local-ci/runs`, removed when the run ends |
| Slots and run records | `${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/local-ci` |

All of them are mode 0700. A directory there that is a symbolic link or
another user's is refused, and no other place is used instead. What a killed
run left is removed at the next start. Your home directory and the checkout
you started the run from are not written to.

## The report and the record

A report prints the environment set; the bash and git versions, the runner's
own commit and the free-disk threshold; then the tested commit, the
repository, the default branch's commit and the URL it was fetched from, the
merge commit and the platform; then one line per unit:

```text
unit check-sentinel                   neutral      passed          1s
unit check-no-duplicate-rule-list     neutral      passed          2s
```

The runner's own commit is the commit of the checkout `scripts/local-ci.sh`
was started from, and the line says when that checkout has uncommitted
changes. A run made by an edited runner is not a run of the committed one.

Each line has the unit's id, class, outcome (`passed`, `failed`, `not-run`,
`not-covered`) and duration. A `failed`, `not-run` or `not-covered` line ends
with the reason; a failed unit's is its exit status, or that it timed out or
was stopped for starting too many processes. After the units come whether
shared build output was used, the record's path and the total wall time. The
last 200 lines a failed unit printed go to standard error.

Two variables exist for the runner's own tests, and a report says so when
either is set: `LOCAL_CI_GITHUB_URL` replaces `https://github.com` in the URL
the default branch is fetched from, and `LOCAL_CI_PLATFORM` replaces the
platform the machine reports. A run made under either is not a result for the
real repository or platform.

Each run that finishes writes one JSON record, mode 0600. It holds:

- the three commits: the tested one, the default branch's and the merge
  commit the units ran on;
- `repository`, and `default_url`, the URL the default branch was fetched
  from, with `github_url_overridden`;
- `platform`, with `platform_override` and `platform_uname` (what the machine
  reports) so an overridden platform can be told from a real one;
- `selection`: `{"mode": "paths"}` when the change's paths chose the units,
  or `{"mode": "named", "units": [...]}` with the ids given to `--unit`;
- `outcome`, the run in one word: `passed`, `failed`, `incomplete` (a unit
  was not run), `no-units` (the change selected none) or `not-covered` (no
  selected unit is covered on this platform). The last two exit 0 and are not
  a pass: read `outcome`, not the exit code, before treating a record as
  coverage;
- `runner`: the runner's own `commit` and `uncommitted_changes`, both null
  when it isn't run from a git checkout;
- the variable names, `locale`, the tool versions found, and `host_tools`,
  the bash and git versions no unit pins;
- `min_free_gb`: the threshold in `gb` and where it came `from`;
- one line per unit: `id` as the map writes it, `platform` for a leg of a
  `per-platform` unit (the `<id>@<platform>` form is the report's only),
  `class`, `outcome`, `duration_secs`, `reason`, and `definition_changed`,
  null unless the tested commit changes the unit;
- the shared-build flag, the exit code and the total time.

It holds no unit output. Records are not pruned, and `--list` writes none.

## shirabe's seed units

shirabe's map declares two units, for hosted checks whose step is one call
of a script, written as the unit's `run` is:

| Unit | Runs | Class |
|------|------|-------|
| `check-sentinel` | `scripts/check-sentinel.sh` | `neutral` |
| `check-no-duplicate-rule-list` | `scripts/check-no-duplicate-rule-list.sh` | `neutral` |

It pins `jq` at 1.7 and `python3` at 3.12.3, the versions the hosted Linux
runner has. The other hosted checks have no unit yet, so a green local run
says these two pass and nothing about the rest. A check whose hosted step
starts its script through `bash` has no unit until the step calls the script
directly, since a unit has to be the same command as its step.

`scripts/check-ci-coverage.sh` compares the units with the workflows and lists
every place they disagree. Its rules are in
`skills/work-on/references/verification-map.md`.
