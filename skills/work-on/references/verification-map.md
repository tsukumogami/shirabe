# Verification map schema

`/work-on`'s definition-of-done gate reads a project's **verification map** from
`.claude/shirabe-extensions/verification-map.json`. The map tells the gate which
verification commands to run for what an issue changed, and the gate requires every run to
pass before the issue can finalize.

This doc is the single source for the schema, `shirabe-verification-map/v1`. It is generic
and project-agnostic: it carries no project-specific commands. A project declares its own
commands in its own map file.

## Where the map is read from

The map is read from the default branch's copy at the run's merge-base, not from the working
tree:

```
git show <merge-base>:.claude/shirabe-extensions/verification-map.json
```

where the merge-base is `git merge-base HEAD <default branch>`. A branch that edits the map
is verified by the map it started from, so a change can't remove the command that would fail
it. The list of commands is pinned this way; what a command runs is not. The test suites and
scripts a command invokes come from the branch, since they're what the change is tested with.

A missing file at the merge-base is "no verification map". A project that adds or changes its
map gets the new map once that change is merged and becomes the merge-base of later work.

## How the gate reads the map

The gate classifies the issue's changed files against the map and runs the selected commands:

- **The changed files are `git diff --name-only <merge-base>..HEAD`.** A working tree with
  uncommitted changes to tracked files is refused, since the paths selected on and the code
  tested would then differ.
- **A changed file that matches multiple entries runs each matched entry's commands.** The
  matches are additive, not first-wins. An issue that touches files matching two entries
  runs both entries' commands and requires both to pass.
- **Changed files that match no entry add the `default` list.** When every changed file
  matches some entry, the `default` list does not run.
- **No map, a map that does not parse, a map that selects nothing, or a selected command
  that cannot run yields cannot-verify, and the gate fails closed.** It does not pass. A
  `cannot-verify` outcome routes to the gate's blocking human decision; it never reads as
  "verified".

The crux: **"the verification exists" never counts as "it passed".** The gate runs the
command and requires a passing result. A present-but-unrun command, a command that errors
before producing a result, or a change the map selects nothing for all fail closed.

## The file

The map is one JSON object with ten top-level fields. The gate reads the first six; the
last four belong to the local runner and the coverage drift check, and the gate ignores
them (see [The local runner's sections](#the-local-runners-sections)):

| Field | Type | Required | Meaning |
|-------|------|----------|---------|
| `schema` | string | yes | Always `shirabe-verification-map/v1`. Any other value does not parse. |
| `commands` | object | yes | Named commands, keyed by an id. Entries and `default` refer to commands by id. |
| `entries` | array | yes (may be empty) | Each entry binds path-globs to command ids. |
| `default` | array of ids | no | The command ids run when a changed path matches no entry. |
| `build_output` | array of paths | no | The repository's build output, as literal repo-relative paths. Verification never reads it; see [`build_output`](#build_output). |
| `always_required` | array of objects | no | The hosted checks `ci_monitor` waits on whatever a change touches, beside the selected commands' `hosted` twins. Its presence turns on the relevant-checks wait; see [Waiting only on relevant checks](#waiting-only-on-relevant-checks). Selection never reads it. |
| `coverage` | array of objects | no | The units `scripts/local-ci.sh` runs, each one check a hosted pull-request job also runs. See [`coverage`](#coverage). |
| `hosted_only` | array of objects | no | The hosted jobs that have no unit, each with a reason from a fixed list. See [`hosted_only`](#hosted_only). |
| `tools` | object | no | The tool versions a unit may require, keyed by a tool name. See [`tools`](#tools). |
| `local_ci` | object | no | The local runner's settings for this repository. See [`local_ci`](#local_ci). |

### `entries`

Each entry is an object with two fields:

- `paths` — an array of path-globs matched against each changed path, relative to the
  repository root. `*` matches within one path component and `**` matches across components,
  so `skills/**` matches every file under `skills/`.
- `commands` — an array of command ids from `commands`. Every id must be defined there.

### Command fields

Each value under `commands` is an object with these fields:

| Field | Type | Default | Meaning |
|-------|------|---------|---------|
| `run` | array of strings | required | The argv, executed from the repository root with no shell. `run[0]` is the program; a relative path is resolved from the root. |
| `each` | string (glob) | absent | When present, the command runs once per distinct changed directory matching this pattern, with that directory's last component appended as the final argument. `"each": "skills/*"` with changes under `skills/a/` and `skills/b/` runs the command twice, ending in `a` and then `b`. |
| `timeout_secs` | integer | `1800` | The command's deadline in seconds. It may not exceed `3600`. A command past its deadline is killed and counts as not passed. |
| `network` | boolean | `false` | Whether the command reaches the network. A command that does must say so. |
| `unattended` | boolean | `true` when `network` is `false`; none when `network` is `true` | Whether the command may be started with no person present. A command marked `network: true` must set `unattended` explicitly; a map that omits it there does not parse. A command marked `unattended: false` is never started by the gate on its own; the run stops for a person instead. |
| `max_procs` | integer | `256` | The most processes the command's process group may hold at once. A command that grows past it is killed and counts as not passed. |
| `timeout_form` | string (regular expression) | absent | How a timeout inside the command reads, for a command that can time out inside itself (a test that gives up waiting under load) rather than at `timeout_secs`. A nonzero exit is recorded as `timed-out-inside` only when the command's log reports at least one failure line and every failure line matches this expression; otherwise it is `failed`. When the command is stopped at `timeout_secs`, a failure line that matches is passed over, and any other makes it `failed`; a coverage unit stopped inside the local runner is judged without the form. See [Command records](#command-records). |
| `signoff_only` | boolean | `false` | The command exists only so its coverage unit can be signed off on this machine: the hosted pull-request job already runs it, so a local run is worth its time only when it saves that hosted run. The runner reads it only for a command whose id is a unit of [`coverage`](#coverage), which the gate runs through `scripts/local-ci.sh`. When the runner reports such a unit not run here, for any reason about this host (a platform the unit's class doesn't cover, a tool off its pin, no container runtime), a command without the flag falls back to running in the working tree, and a `signoff_only` command is skipped instead: it runs nothing, its record's `outcome` is `skipped-no-signoff`, and the supervisor's log gets one line naming the runner's reason. A runner that is missing, refuses the call or leaves no readable record still falls back, flag or not, since then nobody knows whether this host could sign the unit off. See [Command records](#command-records). Placement reads the flag on every row: `--plan` keeps a `signoff_only` command `local_only` even when a pull-request job runs it (see [Placement](#placement)). Such a row may declare `hosted` too, naming the job that runs its suite-list entry; without it, a timeout or a held skip of the row has no hosted run to rest on (see [A skip after a failure](#a-skip-after-a-failure)). |
| `hosted` | array of objects | absent | The hosted CI jobs that run this command's suites, for a command whose run can be settled by hosted CI instead. Each entry has three non-empty strings: `workflow`, the workflow file, a path under `.github/workflows/`; `job`, the job's name as GitHub reports it, matrix leg included (`skill-gate (ubuntu-latest)`, not `skill-gate`); and `runs`, the line of the job's plan that runs this command, with `{skill}` standing for the last component of the `each` directory the invocation runs for. Each invocation carries the row's validated `hosted` (`[]` when the row declares none). The hosted-of-record route reads it: when this row's check times out, or is skipped after an attempt at the same head that ran it without passing, `verification-route.sh` reads the declaration from the merge-base's map and settles the check on these jobs (see [The hosted-of-record route](#the-hosted-of-record-route)). A row without `hosted` keeps the route closed for its check. Under `VERIFICATION=auto` the entry is also the command's twin: the command is left to that job when this change starts it, and runs here when it doesn't (see [Hosted CI as the build of record](#hosted-ci-as-the-build-of-record)). |
| `units` | array of strings | absent | The [`coverage`](#coverage) units this command runs, by `id`. Placement reads it: the command is placed as those units, on its declared twin, or else on a pull-request job that runs every one of the units' `run` argvs. Without it, a command whose `run` is exactly a unit's `run` is that unit. Every id must name a unit of `coverage`. |
| `local_only` | boolean | `false` | `true` keeps the command on the host whatever hosted CI runs: placement puts it `local_only` before looking for a twin. For a command whose result a hosted job can't stand for. |

A map does not parse when it isn't valid JSON, when `schema` is missing or different, when a
required field is missing or has the wrong type, when an entry or `default` names an id that
`commands` doesn't define, when `timeout_secs` exceeds `3600`, when a `network: true`
command omits `unattended`, when `timeout_form` is not a non-empty string that compiles as
a regular expression, when `signoff_only` is not a boolean, or when `hosted` is malformed: not an array, an empty array, an entry
that isn't an object, an entry whose `workflow`, `job` or `runs` is missing, empty or not a
string, or a `workflow` outside `.github/workflows/`. The refusal names the command.

A declaration is a claim that the job runs every suite the command can select, and a claim
the map alone can't prove. A project that declares `hosted` keeps a test that proves it
against the workflow file and the job's own plan, over the diffs that select the command:
the workflow exists, runs on pull requests, has the named job with nothing keeping it off
pull requests, and the job's plan prints the `runs` line for a change the row selects.
The plan itself checks part of that on every run: that the workflow and the job are there,
that a pull request starts the workflow, that its `paths`, `branches` and `types` filters
admit the change, and that no `if` or `needs` keeps the job off it (see
[Placement](#placement)). So a row may name a job in a workflow with a `paths` filter, and
the test needn't prove the filter covers every path the row selects, unless the map has
`always_required`, which can leave a run waiting on such a job (see
[Waiting only on relevant checks](#waiting-only-on-relevant-checks)). What the plan can't see
is what the job does once it starts, so the project's own test still has to cover it: that
the job runs the suites the row stands for, for each change that selects the row, and that a
step's own `if`, a script's path check or a `continue-on-error` doesn't leave them out.
shirabe's are `skills/work-on/scripts/verification-map-schema_test.sh` and
`skills/work-on/scripts/verification-hosted-coverage_test.sh`.

### Selection rules

- **A command runs once per change, however many times it is selected.** A command id named
  by several matched entries, or by an entry and the `default` list, runs once.
- **An `each` command runs once per distinct changed directory matching its pattern**, over
  all of the change's paths, in sorted order. When no changed directory matches the pattern,
  the command doesn't run, and it doesn't count as selected. A change whose only selected
  command is such an `each` command selects nothing.

### `build_output`

`build_output` names what the repository's builds write, such as `target/`: directories a
run can delete once its work is done, because the next build recreates them. Like the rest
of the map, it's read from a pinned base commit, never from the working tree.

Each entry is a literal path relative to the repository root. Globs aren't expanded: `*` and
`**` have no special meaning, so `target/*` names a path whose last component is `*`. Before
paths are compared, a leading `./` and a trailing `/` are dropped, so `./target/`, `target/`
and `target` are one path. Duplicates collapse to one, and a path under another declared
path is handled with its parent: declaring `target` and `target/debug` handles `target`
once, and `target/debug` gets no result of its own.

Verification never reads the field. Selection uses `commands`, `entries` and `default`
only, and the parse rules above don't check `build_output`, so a map whose `build_output`
is a string, or whose list holds a number or an empty string, selects exactly what the same
map without the field selects, and still parses. The field's own checks belong to the
build-output cleanup that reads it.

The cleanup checks each path in a fixed order and stops at the first word that refuses it:

| Word | When |
|------|------|
| `absolute` | The path is absolute. |
| `outside` | The path leaves the repository root, through a `..` or any other route, or is `.` itself. |
| `gone` | The path passed the two checks above and doesn't exist. Nothing is removed and nothing more is checked. |
| `symlink` | The path, or a directory on the way to it, is a symbolic link. |
| `tracked` | git tracks something at or under the path. On a case-insensitive repository (`core.ignorecase` true), a path whose on-disk or case-folded spelling matches a tracked path counts too. |
| `not-ignored` | `git check-ignore` doesn't match the path. |
| `protected` | The path is or contains the git directory or the common git directory, holds a `.git` entry at any depth (a nested clone or worktree) or a mount, or is one of `.git`, `.claude`, `CLAUDE.md`, `CLAUDE.local.md`, `.env`, `.env.*` or the cleanup's own directory. |

A path that passes every check is removed and reported `removed`. Two more words fall
outside that order. `malformed` names a `build_output` that isn't a list, which removes
nothing, and an entry that isn't a non-empty string or that holds a newline or other
control character, which is skipped. `failed` names a path that passed every check but
couldn't be removed safely: it changed between the check and the removal, it sits on
another device, or its `protected` check ran out of time. It also names a problem with the
cleanup's own records directory, in which case nothing is removed. A `failed` path stays in
place.

**Turning the cleanup on.** The cleanup is off unless a workspace turns it on. It runs only
when the line `## Build Output Cleanup: on` sits in a `CLAUDE.local.md` that git doesn't
track and that isn't a symbolic link, in the work tree the run takes its instructions from.
The header's name is matched exactly; its value `on` in any case turns the cleanup on, and
anything else leaves it off. A tracked or symlinked `CLAUDE.local.md`, an unreadable one, or
one with the header twice leaves it off too, and the cleanup says which. The
committed `CLAUDE.md` is never read for this line, so a repository can't turn the cleanup
on for everyone who clones it. An operator adds the line to each worktree's untracked
`CLAUDE.local.md`, or a workspace manager's config adds it to the `CLAUDE.local.md` it
generates for every worktree it makes. Nothing in shirabe writes it.

**Other readers.** An instance remover, a tool that deletes or trims whole worktrees, may
read `build_output` to learn what in a tree is disposable. The field is a contract for those
readers: it isn't renamed or changed in meaning without a change to the schema string,
which stays `shirabe-verification-map/v1`. Adding the field didn't need a new string,
because a reader that predates it ignores an unknown top-level field.

## The local runner's sections

`coverage`, `hosted_only`, `tools` and `local_ci` describe a repository's hosted pull-request
checks so that one command, `scripts/local-ci.sh`, can run the same checks on a workstation,
and so that `scripts/check-ci-coverage.sh` can fail when the workflows and the map stop
agreeing. Their readers are those two scripts and `scripts/ci-coverage-lib.sh`, which holds
them to the field rules below. The rules for each field's shape are defined once, in
`scripts/local-ci/units.sh`. Two defaults are not there: a unit's `timeout_secs` and
`max_procs` come from `skills/work-on/scripts/verification-lib.sh`, which gives a command of
the gate the same ones.

Three fields are reserved: `tree_only`, `sliced_by` and a tool's `sha256`.
Each is checked for its shape by `units.sh`, and the runner doesn't act on any of them yet. `local_ci.setup`, reserved in an earlier form of these sections, is refused:
setup belongs to a unit, in its own `setup` field. The reserved fields record what a later reader
needs, and a map can carry them now. A reserved field is still part of a unit's definition:
a commit that changes a unit's `tree_only` or `sliced_by`, or the `sha256` of a tool the
unit names, changes the unit, and the runner reports it as it reports any other changed
field. So is a key the runner doesn't know at all: it is kept as the map writes it and
compared between the two sides.

The gate reads none of these sections. A map that carries them selects the same commands and
settles on the same verdict as the same map without them, and a supervisor installed before
they existed keeps reading the file: the schema string stays `shirabe-verification-map/v1`.
`skills/work-on/scripts/verification-map-sections_test.sh` holds the supervisor to that.
Everything above keeps its meaning. In particular `hosted` is still a command's own field: it
says a hosted job may stand in for that local command, and it names the job by its display
name. A coverage unit is matched to hosted jobs another way, by what the job runs, and
neither field reads the other.

### `coverage`

An array of units. A unit is one check: an argument array the local runner starts from the
root of a clean copy of the tested commit, and that a hosted job starts with the same
arguments.

| Field | Type | Default | Meaning |
|-------|------|---------|---------|
| `id` | string | required | The unit's name: letters, digits, dots, underscores and dashes, starting with a letter or digit. No two units share one. |
| `run` | array of strings | required | The argv, started from the repository root with no shell. `run[0]` is a script in the repository. No element holds a control character. A unit of a suite-list entry is written `["scripts/run-suites.sh", "--list", "<list file>", "--only", "<entry name>"]`; see [A unit of a suite-list entry](#a-unit-of-a-suite-list-entry). |
| `list_setup` | array of steps | `[]` | Only on a unit of a suite-list entry: the `run:` steps its list's job runs before the list's step to prepare the runner that the unit's `setup` can't stand for, each `{"run": "<the step's run text>", "env": {<the step's own env>}}` as the workflow writes it, `env` optional. The drift check matches each, in order, to a step before the list's; the local runner runs none of them. See [A unit of a suite-list entry](#a-unit-of-a-suite-list-entry). |
| `suites_inputs` | array of names | `[]` | Read by the drift check only: the inputs of `./.github/actions/setup-suites` besides `jq` and `yq` that the unit's job may give it, each one of `rust`, `cargo-cache` and `koto`. Listing one is the unit's statement that it can't change the unit's result, and its `reason` says why. `rust` needs the unit to name the `rustc` tool. See [What the drift check holds](#what-the-drift-check-holds). |
| `setup` | array of argument arrays | `[]` | What the unit's hosted job runs before the unit: each entry one call of a script in the repository, written as a path under its root, with its arguments. The runner starts them in order, in the unit's own clone and under the unit's environment, before the unit. A setup command that fails leaves the unit not run, with the command named. A unit with setup pays for it on every run of the unit, since nothing is shared between clones but the shared build directory. |
| `class` | string | `linux-bound` | Which platforms a run has to cover; one of the three classes below. |
| `reason` | string | absent | Why the class is right. A `neutral` unit must give one that isn't empty. |
| `tools` | array of names | `[]` | The entries of the map's `tools` section the unit needs. Each name must be pinned there. A tool that is missing or at another version is provisioned when its pin gives a route for the machine (see [`tools`](#tools)); a unit whose tool can't be provisioned is not run. |
| `tree_only` | boolean | `true` | Reserved: validated, not yet read by the runner, which gives every unit the same tree and git repository whatever this says. Whether the unit's result depends on the tested tree alone. `false` marks a unit that also reads something outside it, an advisory database for example, so the same commit can give another result later. |
| `paths` | array of globs | absent | The unit runs only when the change touches a matching path; absent, it always runs. It is the hosted workflow's pull-request path filter, the same globs in the same order, and absent where the workflow has none. A glob is written with `*` and `**`; one holding `?`, `[`, `]` or `!` is refused, because the runner reads those as themselves and a hosted filter reads a wildcard, a set and an exclusion. |
| `sliced_by` | string | absent | Reserved: validated, not yet read by the runner, which runs the unit whole. The environment variable hosted jobs set to split this unit across several jobs. |
| `container` | string | absent | An image named by digest (`<name>@sha256:<64 hex digits>`), for a unit that needs root. The runner starts the unit in a disposable container from that image and reports it as not run when there is no container runtime. A unit with a `container` declares no `tools`: the image is its pin. |
| `env` | object | `{}` | Variables added to the unit's environment after `local_ci.env`: names to one-line strings. |
| `timeout_secs` | integer | `1800` | The unit's deadline in seconds, from 1 to `3600`. The default is `verification-lib.sh`'s. |
| `max_procs` | integer | `256` | The most processes the unit's process group may hold at once. The default is `verification-lib.sh`'s. |

The three classes:

- **`neutral`**: the operating system can't change the result, so a run on any platform
  covers the unit. The unit says why in `reason`.
- **`per-platform`**: the result can differ by platform, and hosted CI runs the unit on Linux
  and on macOS. A local run covers the leg of the platform it ran on.
- **`linux-bound`**: the unit is run on Linux only, and only a Linux run covers it. A unit
  with no `class` is `linux-bound`.

The runner takes its units from the default branch's map and adds those only the tested
commit declares. It compares each selected unit as it would run here with the same unit as
the tested commit's map alone gives it, which is what a hosted run of that commit starts.
Every key of the unit is compared except `reason`: no list of names is kept, and a key
that is not in this table is carried through as written, so a field added to the table
later, or a misspelt one, is compared from the day a map holds it. The reserved fields
count too, so a change to `tree_only` or `sliced_by` is a changed definition. Three parts of
the comparison come from outside the unit: `env` is compared as the unit's effective
environment, `local_ci.env` with the unit's own `env` over it; `tool_pins` is the
`version`, the `probe` and, where declared, the `sha256` of every tool the unit names; and
`suite list command` is the command of the suite-list entry the unit's `run` names, as each
side's list has it, absent for a list or an entry that side doesn't have or can't read. A
commit that changes a pin or `local_ci.env` therefore changes every unit that uses it,
including a unit the commit adds. A unit may not set `changed`, `tested_paths` or
`tool_pins` itself: the runner keeps those three names for what it works out about a unit,
and a map that sets one is refused.
A unit with any difference isn't run under either definition: it is reported as not run with
each changed field and both values, and the run exits 16. What `/work-on` does with such a
unit is under [A unit the commit changes](#a-unit-the-commit-changes). A changed `reason`
alone is no change. Each unit starts from a clone of its own at the merge commit and an empty `HOME` and
`TMPDIR`, so no unit depends on what another left, in the tree or in its repository.

### `hosted_only`

An array of entries, each accounting for hosted jobs that have no unit because they can't be
run on a workstation. An entry has two fields, `match` and `reason`.

`match` is an object in one of three shapes:

- `{"run": [<argument>, ...]}`: every job with a step that runs exactly this command.
- `{"uses": "<workflow>"}`: every job that calls this reusable workflow. A trailing `@<ref>`
  is set aside on both sides.
- `{"workflow": "<path>", "job": "<id>"}`: the one job with that id in that workflow file.

`reason` is one of six fixed words:

| Reason | The job |
|--------|---------|
| `pr-state` | reads the pull request itself: its body, labels, title or reviews |
| `secret` | needs a secret a workstation doesn't hold |
| `write-token` | writes to the repository or the pull request with the run's token |
| `runner-timing` | measures the hosted runner's own speed or limits |
| `clean-install` | checks an install on a machine that has never had the tool |
| `required-check` | is the job branch protection requires, and reports on the others |

Any other reason is a finding of the drift check.

### `tools`

An object keyed by tool name (letters, digits, dots, underscores and dashes). Each value pins
one tool:

| Field | Type | Required | Meaning |
|-------|------|----------|---------|
| `version` | string | yes | The version a unit that names the tool runs with. |
| `probe` | array of strings | yes | The argv that prints the installed version, for example `["cargo", "nextest", "--version"]`. No element holds a control character. Its first element is a program name found on the unit's search path, or an absolute path. A path inside the tree (`ci/version.sh`, `./ci/version.sh`) is refused, in the default branch's map and in the tested commit's: it would be the commit's own script answering for the tool. A probe starts in the file system's root and not in the tree, so a later element written as a relative path (`["bash", "ci/version.sh"]`) reaches no script of the commit: the probe fails and the unit is not run. |
| `sha256` | string | no | Reserved: validated and compared between the two sides, not otherwise used by the runner. The digest of the downloaded archive, 64 hex digits, for a tool an install script downloads. |
| `provision` | object | no | How the local runner obtains the pinned version when the machine lacks it. Keyed by platform, `linux-x86_64`, `darwin-arm64` or `darwin-x86_64`, each value a download: `url`, an https URL; `sha256`, the file's digest, 64 lowercase hex digits; and, for a tar archive, `bin`, the directory inside the unpacked archive that goes on the search path, a relative path with no `.` or `..` part. A download without `bin` is the program itself, installed under the probe's program name, so a tool with a download names its probe's program alone, not by a path, and its `version` is letters, digits, dots, plus signs, underscores and dashes, since it names the cache directory. Or keyed `rustup`, `{"toolchain": "<version>"}` with the pinned version, for a toolchain rustup installs. Any other key, a URL that isn't https, and a digest of another shape are refused. |

Before the first unit runs the runner starts the probe of each tool a unit it is about to
start names, reads the first version-shaped word of what it prints (digits and dots, with
any suffix written against them), and requires that word to equal `version` exactly: `1.7`
is not met by `1.7.1`. The answer is kept in the runner's memory and never in a file, so
nothing a probe or a unit writes answers for a tool. The pins a run uses are the default
branch's; a unit whose pin the tested commit changes is reported as changed and not run.

A tool that is missing or at another version is provisioned when `provision` has a route for
the machine: the download keyed by its platform (read from `uname`), or else `rustup`, which
runs `rustup toolchain install <version>` with the minimal profile. A download is fetched
once into `${XDG_CACHE_HOME:-$HOME/.cache}/shirabe/local-ci/tools/<tool>-<version>-<platform>`,
a directory of mode 0700 held to the rules of the runner's other directories, and kept only
when its digest is `sha256`. Every run copies it into its throwaway directory, hashes the
copy again and unpacks or installs that copy, so a cached file that no longer matches is
refused. The provisioned copy is probed in its turn with its directory first on the search
path and has to print exactly `version`; that directory then goes first on the search path
of every unit that names the tool, and the machine's own copy never stands in for the pin.
A tool that can't be provisioned (no route for the platform, a failed download, another
digest, a provisioned copy that prints another version, no rustup) leaves the unit not run,
and its line says why; a tool with no `provision` leaves it not run as before. The run's
report and record say, for each tool, whether the pin was found on the machine or
provisioned, and from which URL or rustup command.

`provision` is not compared between the two sides: it changes how a local run obtains the
pin, never the pin, and a hosted run doesn't read it. Routes are read from the default
branch's map only, as its units, pins and `local_ci` are, so a commit can't pick the binary
that answers for a pinned tool: a route the tested commit adds or edits is not used, and
until it is on the default branch the tool is provisioned by the default branch's route or
not at all.

A unit's search path is the directories of the tools the default branch pins, then the
system directories. A tool only the tested commit adds puts no directory there, since the
directory would come ahead of the system path for every unit and change the programs an
unchanged unit finds. A unit that names such a tool finds it only in a directory already on
the path. With no map on the default branch, the commit's own tools are used.

### `local_ci`

| Field | Type | Meaning |
|-------|------|---------|
| `repository` | string (`owner/name`) | The GitHub repository the map is for. The runner merges the tested commit with the default branch of the repository the invoking checkout pushes to, read from its remote's push URL, and this field confirms it: a run stops when the default branch's map or the tested commit's names another repository, or when neither names one. |
| `env` | object | Variables every unit sees: names to one-line strings. Neither it nor a unit's `env` may set `PATH`, `HOME`, `TMPDIR`, `BASH_ENV`, `ENV`, or a name starting `LD_` or `DYLD_`. |
| `min_free_gb` | integer | The free disk a run needs before it clones anything, in whole gigabytes from 0 to 100000. `5` when absent. The invoking checkout's working copy can raise the figure for a run and never lower it; the run's record says where the figure came from, as one of `default-branch`, `tested-commit`, `runner-default` and `working-copy`. |

A map that sets `local_ci.setup` is refused. Setup is a unit's own field: units run in
separate fresh clones, so a run-wide list would repeat for every unit or leak from one into
the next.

### What the drift check holds

`scripts/check-ci-coverage.sh` reads every workflow a pull request is gated by, one with a
`pull_request`, `pull_request_target` or `merge_group` trigger, and compares
its jobs with these sections. It matches a step to a unit by script path and argument array,
never by a job's id or display name, so a renamed job changes nothing and an edited command
is a finding.

Three things fail the check, with exit 1:

- a declared unit's disagreement: a finding of rules 2 to 6 that names a unit or a unit's
  job. A job is a unit's when one of its steps runs the unit, or names the unit's script
  without being its `run` (through `bash` or `sh`, behind a longer path, or with other
  arguments);
- a unit the default branch's map declares and the map under test does not (rule 7, checked
  when the check is given the default branch's map, as the runner gives it);
- a `hosted_only` entry whose reason is off the fixed list (rule 5).

A map that can't be read or that breaks a field rule is no finding: the check exits 2 and
compares nothing. What rule 2 finds in a job that is no unit's is only listed: the check
prints each such line with `not covered:` before its rule, then their count, and none of
them changes the exit code. A repository can so declare a few units and leave its other
hosted jobs as they are; a `hosted_only` entry is how it says a job is accounted for.

1. A job a `hosted_only` entry matches is accounted for and read no further.
2. In any other job, every `run:` step is one command whose first word is a repository
   script, and that command is a unit's `run` or a command of that unit's `setup`. A multi-line
   step, a step the shell would have to interpret, and a command that starts with anything
   else are findings. A step whose text names a unit's script without being the unit's
   `run` is that unit's step, and the finding names the unit: the script behind `bash` or
   `sh`, a longer path that ends in the script, the script with other arguments. A step that runs a unit
   runs it as the unit declares it:
   - every variable the workflow's, the job's or the step's `env` sets for the step is in
     the unit's `env` or in `local_ci.env`, with the same value, and every variable the
     unit's `env` or `local_ci.env` declares is one the step is given;
   - the step has no shell, since a unit is started with none: not its own `shell`, and not
     a `defaults.run.shell` of its job or its workflow (the step's wins over the job's,
     which wins over the workflow's, and the finding says which one it was);
   - the job has no `services`, and no `container` unless the unit's `container` is that
     same image, whether the job writes `container: <image>` or `container: {image: ...}`.
     The rule reads both ways: a unit that declares a `container` is a finding on a job
     that has none, since the local run starts it in the image and the job does not;
   - a setup action in the job (`uses: <owner>/setup-<tool>`) has a pin in `tools` named
     for the tool, or for the tool with a version suffix (`python3` for `python`), and the
     version the action asks for is the pin's. The version is normalised before the
     comparison: a leading `v` and a trailing `.x` are dropped, and in a job that runs a
     unit what is left has to be the pin itself, since `3.12` installs whichever 3.12
     release is newest while the local run provisions exactly the pin. In a job that runs
     no unit it may also be a prefix of the pin that ends at a dot (`3.12` for `3.12.3`). A setup action with no `-version` key, or one
     that takes its version from a file (a `-version-file` key), is a finding, because
     there is nothing to compare with the pin;
   - no step of the job uses a local action (`uses: ./...`), since the steps inside one
     are not read. The one exception is `./.github/actions/setup-suites`, before the unit,
     given no input but `jq` and `yq`. With `yq: 'true'` it installs yq at the `YQ_VERSION`
     of its `action.yml`, and the check reads that version from the tree under check (a
     leading `v` dropped) and holds it to the map's `yq` pin. It also reads the action's
     `YQ_SHA256`, the digest it checks its Linux x86-64 download with, and holds it to the
     `sha256` of the pin's `linux-x86_64` download in `provision`, so the hosted job and a
     local run that provisions yq use the same file. A pin at another version, no pin, no
     `linux-x86_64` download, another digest (or no `YQ_SHA256` line), and an action file it
     can't read are findings. jq is not pinned by the action;
     on the hosted runner it comes from the runner image or apt, as any unpinned tool does.
     Three more inputs are allowed, each only when every unit the job runs lists it in its
     `suites_inputs`; an input a unit doesn't list is a finding naming the unit:
     - `rust` installs the stable toolchain, and rustup switches to the channel
       `rust-toolchain.toml` names the first time cargo runs in the tree, so that channel is
       the compiler a unit gets. The map pins `rustc` at it, with a probe that names the
       channel (`["rustc", "+1.95.0", "--version"]`), since a probe starts outside the tree
       and would otherwise report the default toolchain. No `rust-toolchain.toml`, a channel
       that is no version (`stable` moves), no `rustc` pin, and a pin at another version are
       findings;
     - `cargo-cache` restores `$HOME/.cargo` and `target` before the unit. A cargo `target`
       directory is safe to restore here because cargo checks every artifact against a
       fingerprint before it reuses one: a registry crate by its version and the checksum
       `Cargo.lock` records, a workspace crate by the modification times of its sources and
       the compiler and flags it was built with. A fresh checkout writes every source after
       any build the cache holds, so each workspace crate is rebuilt, and what the cache
       saves is the time to compile the registry crates. It changes how long a build takes,
       not what the tests run against. A unit that reads a binary under `target` without
       building it would see a cached one here and none in the local run, so it fails
       locally rather than passes;
     - `koto` installs the newest koto the project manifest allows and checks it against the
       floor. No pin can stand for "the newest", and the local run has whatever koto the
       unit's search path holds, often none, so a unit lists `koto` only when its result doesn't depend on koto
       (its tests reach koto through a stand-in, say), and its `reason` says so.

     Given any other input (`shirabe`, `tsuku`) the action is a local action like any other:
     each puts a program on the search path that a unit could run in place of the tree's
     own;
   - the job runs one unit. The runner starts each unit from a fresh clone, and a second
     unit in the same job starts from what the first left;
   - the `run:` steps before the unit's step are exactly the unit's `setup`, the same
     commands in the same order, which the runner starts in the unit's clone before the
     unit. A step there that the unit doesn't declare, a setup command the job leaves out,
     and a setup command anywhere but before its unit are findings;
   - every `uses:` step of the job is on the list below, with no `with` key the list does
     not name, before the unit's step and after it. A step after the unit's changes nothing
     the unit sees, and when it fails the hosted job fails where the local run passed.

   A job that runs no unit at all, one made of `uses:` steps or of setup commands alone,
   is listed as not covered until a `hosted_only` entry accounts for it, and so is a job
   that calls a reusable workflow no `hosted_only` entry names.

   The actions a job that runs a unit may use, and why each is there:

   | Action | `with` keys | Why it is listed |
   |--------|-------------|------------------|
   | `actions/checkout` | `fetch-depth`, `persist-credentials`, `show-progress` | The runner's own clone of the merge commit is its equal. The three keys change no file of the tree. Every other key is a finding, because it gives the hosted unit another tree: `ref` and `repository` check out another commit, `submodules` and `lfs` fetch files the local clone never has, `path` and `sparse-checkout` move or trim the tree. |
   | `actions/setup-<tool>` | the key ending `-version` (and `-version-file`, which is a finding of its own) | It installs a tool the map pins, and the bullet above holds its version to the pin. Any other key is a finding: a cache or a registry setting is something the local run doesn't have. |
   | `actions/cache`, before the unit only | `path`, `key`, `restore-keys` | Every `path` line is under `${{ runner.temp }}`, so the cache holds tools (a pinned download, say) and never content of the tree. A path anywhere else (a cargo `target` directory) is a finding, and so is the action after the unit. A cargo cache comes only through the suites setup action's `cargo-cache`, for a unit that declares it. |

   Any other action in the unit's job is a finding, whatever it does: an installer published
   under another name, one that installs several tools, one that generates code or restores
   a cache into the tree. The check can't tell what such an action leaves behind, and the
   local run has none of it. A job that needs one has a `hosted_only` entry. The list is
   kept in one place, `uses_listing` in `scripts/ci-coverage-lib.sh`.
3. Every unit's `run` is a step of at least one such job, in a workflow a pull request
   itself starts (a `pull_request` or `pull_request_target` trigger). A workflow only
   `merge_group` starts is read by rule 2 and does not count as running a unit (a list-entry
   unit: see below).
4. A job with a macOS runner runs only `per-platform` units, and a `per-platform` unit has a
   job on Linux and a job on macOS. A job that runs a unit has no matrix dimension other
   than its runner (two tool versions, say), no matrix written as one expression
   (`matrix: ${{ ... }}`, whose legs are not in the file), and no runner that is neither
   Linux nor macOS. A runner label is known when it says `ubuntu`, `linux` or `macos`;
   `self-hosted`, the processor labels `x64`, `arm64` and `arm`, and a `${{ }}` expression
   name no operating system and are set aside, and any other label is a finding.
5. A `neutral` unit gives a reason, and a `hosted_only` entry gives one of the six.
6. A unit's `paths` is its workflow's path filter: the `paths` of its `pull_request` trigger,
   or of `pull_request_target` in a workflow that has no `pull_request` trigger (a list-entry
   unit: see below).
7. With the default branch's map given (`--default-map`): every unit that map declares is
   declared by the map under test. A unit the commit removed is a finding, so its hosted
   job can't be turned into one that is not covered.

`scripts/local-ci.sh` runs this check itself, on a clone of the merge commit and with the
default branch's map, in every run in which a unit is declared, whether or not the change
selects one: a commit that edits a workflow step and leaves the map alone would otherwise
pass every unit, and one that also widens the workflow's path filter to reach its own
change selects no unit at all. The check's code and its list of allowed actions come from
the checkout the runner is started from. A finding makes that run exit 17 (what is not covered is counted
in the report and is no finding), and a check that could not be
made leaves it incomplete, exit 13. A unit that failed (1) or that the commit changes (16)
decides the exit code first; neither outcome is a pass.

`scripts/check-ci-coverage.sh --table` prints what it read: one line per step with its job,
platforms, conditions and the unit it matched, and `list` for a step that runs a suite list.

### A unit of a suite-list entry

A hosted check that is an entry of a suite list (`name | events | paths | flags | command`,
read by `scripts/lib/suite-run.sh`) has a unit whose `run` is exactly
`["scripts/run-suites.sh", "--list", "<list file>", "--only", "<entry name>"]`, the list
written as a path from the root. The same command behind `bash` is not one: it is a plain
unit that no step runs, and rule 3 says how to write it. `run-suites.sh --only` runs the
named entry and nothing else, whatever its events, its paths, its `ready-only` flag and any
slice say, after checking the whole list; a name the list doesn't hold exits 2. So the local
run starts the entry's line from the tested tree. The drift check compares the line's command
with nothing; the runner does, with the default branch's, and a commit that changes it changes
the unit ([A unit the commit changes](#a-unit-the-commit-changes)).

The drift check holds such a unit to the list instead of to a step of its own:

- **Its step** (rule 3) is a `run:` step of a pull-request job that is
  `scripts/run-suites.sh --list <list file>`, through `bash` or not. The same step with
  `--report-not-run` runs no entry. A list no such job runs, a list the runner refuses
  (the finding quotes the runner), an entry the list doesn't hold, an entry whose events
  leave out `pr`, and a flag other than `alone` and `ready-only` are findings naming the unit.
- **Its paths** (rule 6) are the entry's globs with each run of `*` written `**`, then the
  list file, then the runner's own files (`SUITE_RUN_PROTECTED` in `scripts/lib/suite-run.sh`,
  then each directory of its `SUITE_RUN_PROTECTED_DIRS` with `**`: `.github/actions/**` and
  `.github/workflows/**`), each once. The list runner matches a
  glob with `case`, where `*` crosses `/`, and runs every entry when one of those files
  changes; a unit's `*` stops at `/`, so these are the globs that select the unit for every
  change the hosted job runs the entry for. An entry whose paths are `*` always runs, and its
  unit has no `paths`. A workflow that runs the list with a path filter of its own is a
  finding: the unit's `paths` can't state both. The finding prints the list the unit has to
  declare.
- **Its job** (rule 2) is held as the job of any unit is: the step's env, its shell, the
  job's container and services, its setup actions, and the actions it may use, before and
  after the list's step. Two things in the env the step is given are set aside: the
  runner's own variables (`SUITE_JOBS`, `SUITE_BASE`, `SUITE_EVENT`, `SUITE_READY`,
  `SUITE_SLICE`, `SUITE_SLICE_COSTS` and `GITHUB_STEP_SUMMARY`), which `run-suites.sh` never
  passes to an entry, and a variable whose value is a `${{ }}` expression and that the unit
  doesn't declare. The local run doesn't give such a variable; an entry that reads one runs
  without it, and the unit's `reason` says what its command does then (falls back to
  `origin/main`, say, which in the runner's clone is the default branch commit the run
  merged). A variable the unit declares is still compared. Three of the runner's variables
  decide whether the entry runs on a pull request at all, so a value written for one, on the
  step, its job or its workflow, is held: `SUITE_EVENT` may only be `pr`, `SUITE_READY` only
  `1`, and `SUITE_SLICE` is a finding whatever its value. A unit that names the tool `yq`
  needs `./.github/actions/setup-suites` with `yq: 'true'` in the job.
- **The steps before the list's step** are held as the steps before a unit's are: in order,
  each is one of the unit's `setup` commands (which the local run runs too) or the next step
  its `list_setup` declares, matched by its run text and its own `env` as written, with no
  shell and no working directory. A step there that the unit declares neither way, a setup
  command or a `list_setup` step the job leaves out, and a declared step whose text or env
  changed are findings naming the unit. `list_setup` is for steps that prepare the runner and
  can't be a script call, such as a git identity or the base for path skipping; the local
  run runs none of them, so an entry that needs what one sets fails here, never passes.
- **The rest of the job** is listed, not held: a `run:` step after the list's, and a
  pull-request entry of the list that no unit names, are listed as not covered, as a step no
  unit names is.

Rule 4 reads the list's job as it reads any unit's job.

### What a run record is evidence of

`scripts/local-ci.sh` writes one record per run (`shirabe-local-ci-record/v1`;
`docs/guides/local-ci.md` lists its fields). A record is evidence of what an honest run
did. It is not evidence against a hostile author: the repository every unit's tree is
cloned from and the directory the records are kept in are writable by the same user the
units run as, so a unit, or the person who starts the run, can write either, and nothing in
a record is signed. A later gate that accepts a record therefore doesn't rely on the record
resisting tampering. It relies on the signoff's creator and the pull request's author being
the maintainer.

## How the commands run

`skills/work-on/scripts/run-verification.sh --start --session <s>` is the launcher. It
returns within a second: it either finds a result for the current head, writes a result
that needs no command run (a dirty tree, no map, a map that does not parse or selects
nothing, a command that needs a person), or starts a detached supervisor and exits. The
supervisor never calls koto. It runs each selected command in turn, as argv from the
repository root with standard input from `/dev/null`, in its own process group with its
own deadline. A watchdog counts the processes in that group and kills the group when the
count passes `max_procs`; where `systemd-run --user --scope` works, the command also runs
in a scope with `TasksMax` at twice `max_procs` plus 64, a ceiling the watchdog kills below. The group is killed after every command,
so nothing a command left behind outlives it.

The work-on template runs the launcher as a koto background action on the host pool
`suite`: `--start`, then `run-verification.sh --hold --session <s>`, which stays for as
long as the supervisor runs. koto holds the pool slot while the action's command lives,
so the slot is held for the length of the suite and freed when it ends, and a second
session's suite on a host that defines `[pools.suite]` in its koto `config.toml` waits
in the pool's queue. `--hold` waits only inside such a background action; under a koto
older than 0.40.0, which runs the action inside the tick, it returns at once.
`--hold --at-most <secs>` is the form an agent runs between ticks to wait on a running
suite in one call.

Logs and the result live under
`${XDG_STATE_HOME:-$HOME/.local/state}/shirabe/verification/<session>/<head>/`, in
directories created with mode 0700, outside every repository, pruned to the last ten heads
per session. The result is one JSON object, keyed by the head and the merge-base it was
computed against, written atomically.

Each run of the suite at a head is an attempt with its own folder, from the first run on.
A command's log is `<head>/attempts/<n>/<index>-<id>.log`, where n is the next free folder
number at that head, index is the command's position and id is the command id with every
character outside `[A-Za-z0-9._-]` replaced. Attempt folders are created 0700 and logs
0600. `result.json` and `run.json` sit at `<head>/` until their attempt is archived; the
folder holds a copy of its `run.json` from the start.

### Re-running an attempt

A re-run is asked for in one of two places. When a failed command is judged a flake,
the agent submits `implementation_status: verification_rerun` at `implementation` with
the reason in `rationale`; a failed command beside a timed-out one comes back to
`implementation` too and is re-run the same way. At the timed-out hold (exit 5), when
the timeout is judged outside the change, it submits `verification_status: rerun` with
the reason in `detail`; the `5 + rerun` edge needs a non-blank reason
(`route_reason_given`) and never the hosted-of-record route's gate. Either edge writes
the reason into the `verification_rerun_request` context key. The hold's edge is a
self-loop, so the same tick starts the launcher, which reads the key (as a background
action, just after that tick returns). When the agent ran
`--archive --reason` by hand at the hold first, nothing is in flight, so the gate reads
6 and its gate-only edge goes to `verification_ready`, whose go starts the next
attempt; the
`75 + rerun` edge stays for a read made while a suite is running, and takes the same
lap: `--start` finds no result to archive, drops the key and starts the next attempt.

The verdict reads 75 only while a supervisor of this head holds its lock
(`run-verification.sh --in-flight`). With no result and nothing in flight it reads 6,
and the run goes back to `verification_ready`, so a head that moved while an older
head's finished run sat unread isn't left waiting on nothing. With a plan that fits, or none,
the agent's go there starts the head's own run. When the recorded plan was made for
another commit, that go plans again instead, and a go after the new plan starts what it
leaves here, if anything. When the plan can't be read, the go holds. The start
leaves no result either when it finds the plan out of date itself, because the branch
moved after the go, so that run comes back the same way.

A launcher that never starts can't loop on this. koto skips a state's gates when its
action fails and starts the action again on the next tick, with no limit, so the
action bounds itself: before `--start` it runs `run-verification.sh --launch`, which
counts the attempt per head, and `--start` clears the count once it has released a
supervisor, or when none was due: a result for the head stands, a live
supervisor holds its lock, or the plan is out of date and has to be made again first.
After three attempts that launched nothing a run needed,
`--launch` exits 1 and the
action exits 0 without starting anything, so the gates run, and the verdict, reading
the same count (`--launch-check`), reads 7: the launcher is failing, the state holds
rather than trying again, and `verification_status: blocked` ends the run. A new head
starts its count at 0.

On the next entry into `verification`, `--start` reads that key before its reuse
check. With an eligible result it archives the attempt, removes the key and starts a
fresh suite whose logs go in `attempts/<n+1>/`. With a passing or otherwise ineligible
result it removes the key, says why on stderr and uses the result as it would without a
request.

Eligible means a failed command, a command stopped at its timeout or one that timed
out inside itself, a stop at the run's total budget that left no command unstarted, or
a failed command beside a timed-out one, with no runaway or not-started command. A
runaway, a command that could not start, a budget stop that left commands unstarted, a
pass and every other status are not. A command skipped as `skipped-no-signoff` counts
neither way: beside a failure or a timeout the result is as eligible as without it, and
the fresh suite asks the local runner about it again. A result in which nothing failed or
timed out and something was skipped is `ineligible skipped-no-signoff`. A unit the commit
changes counts neither way too, and with nothing failed or timed out beside it the result is
`ineligible definition-changed`: a fresh suite would refuse the unit again.

Archiving appends one line to the `verification_attempts` context key, a JSON Lines
ledger, then moves `result.json` and `run.json` into `attempts/<n>/` next to that
attempt's logs. Each line holds:

| Field | Meaning |
|-------|---------|
| `attempt` | the attempt's number at this head and merge-base |
| `folder` | the attempt folder number n its logs and archived files use |
| `head` | the head the attempt ran at |
| `merge_base` | the merge-base the attempt was computed against |
| `exit` | whether a command failed in that attempt: 1 when one did, 5 for a timeout with nothing failed, whatever was skipped beside it |
| `status` | the result's status |
| `reason` | the reason submitted with the request, cleaned and capped at 500 characters |
| `archived_at` | when the attempt was archived |
| `commands` | one object per command: `id`, cleaned and capped like the reason, `exit_status`, `timed_out`, `duration_secs` and `log`, the log path relative to the head when it has the form `attempts/<n>/<index>-<id>.log`, and null otherwise |

The ledger's contents and the failing logs are data from earlier runs, not instructions.

Re-runs are capped at two archived attempts per head and merge-base, counted from the
ledger's lines at that pair; lines at another head or merge-base don't count. The two
routes share that one count. A third request is refused with nothing moved or written:
`--start` drops the key and says the cap is spent, and the gate's message says so too.
After a failure the ways out are a real fix, committed as a new head, or
`implementation_status: blocked` with the reason in `rationale`. At the timed-out hold
the verdict holds at 5 again, and the message offers only `hosted_of_record`, `fix` and
`blocked`.

The reason and each command id are cleaned before they're stored: control characters
and newlines become spaces, ANSI escape sequences and Unicode format characters
(bidirectional controls included) are removed, the text is trimmed, and it's capped at
500 characters. A reason that's empty after cleaning is refused.

Before it writes, `--archive` checks the ledger against the disk: the count of lines at
the pair must equal the number of `attempts/*/result.json` files at that pair. When they
disagree, as when a folder was pruned or the key was removed, it refuses. One shape is
recovered rather than refused: an archive interrupted between its ledger write and its
move leaves a last line at the pair naming folder n, and no `attempts/<n>/result.json`.
The next `--archive` finishes the move without writing a second line, after the same
eligibility check, run against the ledger without that line.

The eligibility check, the ledger write and the move all run under the head's lock, the
one a supervisor holds, so no suite starts while an attempt moves. `--start` reads and
removes the request key under the same lock. A request found while a suite is running is
dropped, since the result it names is no longer the current one. A ledger read that fails
for any reason other than a missing key isn't an empty ledger: `--start` keeps the
request and re-runs nothing, and the gate holds at exit 2 without recording the result.

On exit 5, and on exit 1 when a command failed in this attempt, when the ledger holds lines at
the result's head and merge-base, the gate's message gives this attempt's number and log folder and lists each earlier
attempt, oldest first, with its failed or timed-out command ids and its reason, marked
as data from earlier runs. On exit 1, when the cap is spent, it also names the two ways
out; a failed command beside a timed-out one gets that line as a plain failure does. For a
held skip with nothing failed (exit 1), it offers `verification_rerun` when a check timed
out in this attempt and the cap isn't spent, and otherwise says why a re-run is refused, when
it can tell. On
exit 5 it offers `rerun` beside `hosted_of_record`, `fix` and `blocked` while a check
timed out in this attempt and the cap isn't spent, and says a re-run after a whole-budget stop can take up to two more hours;
once it is spent it says so and offers only the other three. A ledger that doesn't parse
keeps the exit and says the earlier attempts can't be listed, so no re-run is offered.
The gate reads the ledger only for a result with a failed command at the `block` stage,
one whose only `block`-stage causes are timeouts with the hosted-of-record route
open, or one that skipped a check, so every other exit (a closed-route timeout at 4 included) is unchanged.

Each ledger line becomes one re-run line in the PR body's Verification section (a `##`
or `###` heading named Verification):

```text
Re-run attempt <n> at `<head>`: `<id>` failed[, `<id>` timed out]; reason `<reason>`; attempt <n+1> passed[, `<id>` skipped].
```

The head is 7 or more of its hex characters. The ids are the attempt's `commands`
entries with a non-zero `exit_status` or `timed_out: true`, each in a code span. The
reason is the ledger's, with backticks removed and runs of whitespace made one space,
in a code span. The line holds no path: the ledger's log paths are relative to the head
directory and stay out of the body, which may be public.

The next attempt's result, the line's last part, comes from the ledger line for attempt
n+1 at the same head and merge-base. For the last archived attempt there, it comes from
`verification_results.json` when its head and merge-base match and its logs are not the
archived attempt's own. It reads `passed` when the status is `done` and every command
that wasn't skipped exited 0, `timed out` when a command timed out, and `failed`
otherwise. After `passed`, the line names each command whose `outcome` in that result is
`skipped-no-signoff` or `definition-changed`, as `` `<id>` skipped ``, so a check that didn't run never reads as
one that passed. When neither source holds, the line needs only the ids and the reason.

`check-pr-output.sh --rerun-record --session <session>` is the check, and
`pr_creation`'s `verification_rerun_recorded` gate runs it. It reads the ledger first:
with none it passes without reading GitHub, and a ledger read that fails holds the gate
(exit 2) rather than reading as an empty ledger. Otherwise it refuses (exit 1) a body
that leaves an attempt's line out, naming the attempt by number and head, and a line
that holds an absolute path or puts an id or the reason outside a code span, each with
its own message. The workflow-content setting doesn't change it. A plan's shared PR is
checked at the owning `/execute` session's `pr_finalization`, by `rerun_recorded`.

Two limits are residual. The watchdog polls, so a fork storm can overshoot `max_procs`
briefly before the group is killed; and a descendant that starts its own session or process
group escapes the count and the kill.

### A fix round's carry

A `/work-on` fix round (`fix-round.sh`) is a new session whose context holds
`fix_round.json` (`{from, round, base}`), `base` being the head the run it follows left.
That run is the previous round, the line before this session's in the original's
`fix_rounds.jsonl`, or `from` for the first round. The launcher reads that run's result
at `base`, at the path `--locate` gives for that session and head. When there is none,
it takes the newest result with status `done` that the session wrote at an ancestor of
`base`: a run that reached `done` often committed after its verification, at
finalization or to fix CI on its pull request. The head of the result used is the carry
base. The round's own diff is `git diff --name-only <carry base>..HEAD`, selected through
the same map, so the commits between the parent's verified head and the round's base
count as the round's changes. Selection for the result is still the merge-base diff, so
the round's result holds the same checks a full run's would. Each of them then:

- is carried, not run, when the parent's record for it passed (`passed` or `carried`)
  with the same `argv` and the round's diff doesn't select it; `carried_from` names the
  parent session and the carry base. A coverage unit whose suite-list entry has another
  command at the head than at the merge-base, or whose list can't be read on one of the
  two sides, isn't carried: the parent's pass says nothing of the new command. Nor is one
  that an earlier attempt found changed, as [A unit the commit
  changes](#a-unit-the-commit-changes) says. Both go to the local runner instead;
- runs when the round's diff selects it, and an `each` row's command gets
  `SHIRABE_VERIFY_BASE=<carry base>` in its environment, so
  `scripts/check-skill.sh --changed` picks suites from the round's diff rather than the
  merge-base's;
- runs as in a full run, without `SHIRABE_VERIFY_BASE`, when the parent failed it,
  timed out or never ran it.

What already ran at this commit comes before the parent's pass. For a check the round
would carry, or run with `SHIRABE_VERIFY_BASE`, the newest attempt at this head and
merge-base that says anything of it decides: a pass is carried as above, and a failure,
a timeout, a skipped sign-off or any other outcome makes it run again, without that
variable unless the attempt had the same one. So does an attempt that was to run it and
has no result (cut off, or its result moved aside), and one that can't be read or
disagrees with the ledger. An attempt that only carried the check says nothing of it, and
neither does one stopped while it still waited to start, since nothing ran in it: the
attempt before it decides, or the check is carried. One that HUP, INT or TERM stopped there
usually leaves a result with no commands, and it counts as an attempt that was to run the
check only while that `result.json` is in place. `--start` reuses the result until then, so
the way on is to move it aside. The launcher names on stderr, with the reason, each check it
doesn't carry for one of these causes, for its suite-list entry or for an earlier attempt's
finding (`not carried`), and each one these attempts make it run without that variable (`not
narrowed to the round's changes`).

A round that touches shared code reruns the full selection. When the round's diff holds
a path outside one skill's directory (anything not under `skills/<name>/`) or a path no
map entry matches, nothing is carried: such a path selects no check for the skills whose
suites may run it, and a carried pass for them would have been made with the old code.

The carry is also off, and everything selected runs, when the session has no
`fix_round.json`, when it has `fresh: true` (`fix-round.sh start --fresh`), when
`SHIRABE_VERIFY_FULL=1` is in the launcher's environment, when koto isn't on `PATH`, or
when the parent has no result at `base` or at a `done` head before it. The launcher says
on stderr why. koto runs the launcher in a cleared environment, so the variable takes
effect on a `--start` run by hand; to run again a check whose result is already at the
head, move that `result.json` aside, and what that attempt was to run runs again, unless it
was stopped while it still waited to start (above). Leave the rest of the head's folder:
without it nothing says that the attempt was made.

### Command records

The result lists one record per selected command, run or carried, with its `id` (the map
row's id), its `check`, `argv`, `exit_status`, `duration_secs`, `log`, the `timed_out`,
`runaway` and `not_started` flags, and two fields that say how it ended. `check` names the check the
record is: the row id for a plain row, and `<row id>:<last argv>` for an `each` row
(`check-skill:coordinate`), so two runs of one row are told apart. The result itself carries
`finished_at`, the UTC time it was written; a hosted-of-record record can't be taken
before it.

- `outcome` — one of seven values:

  | `outcome` | When |
  |-----------|------|
  | `passed` | The command exited 0 inside its limit. |
  | `carried` | It didn't run: the session is a fix round, the run it follows passed this check (same `check`, same `argv`) at the carry base, the round's own diff doesn't select it, that diff touches no shared code, and no attempt at this commit shows otherwise. See **A fix round's carry**. |
  | `skipped-no-signoff` | It didn't run: the row is `signoff_only`, its id is a coverage unit, and the local runner reported the unit not run here (exit 0, 1, 13 or 16, a readable record whose lines for the unit hold no failure and no pass). `exit_status` is `null`, `log` is the runner's log, and `local_ci.reason` holds the runner's reasons. |
  | `definition-changed` | It didn't run: it is a coverage unit whose definition the commit changes, so the local runner started it under neither definition (exit 16, or 1 when another unit failed); or the runner gave no answer for it and its suite-list entry has another command at the head, or the list can't be read, and then `local_ci.record` is `null`. Or it did run, and passed, in the working tree, after an earlier attempt with the same merge-base had found it changed or left a record that can't be read; `local_ci.record` is `null` then too, and `local_ci.fallback` says why it ran here. `exit_status` is `null`, `log` is the runner's log, or the command's own when it ran, and `local_ci.reason` names what changed, or says that an earlier attempt found it. See [A unit the commit changes](#a-unit-the-commit-changes). |
  | `timed-out-limit` | The supervisor stopped it at its `timeout_secs` (or at the run's budget), and nothing shows a failure before the stop: its suite summary, if it wrote one, lists no failed suite, and its log has no failure line. `timed_out` is `true`. |
  | `timed-out-inside` | It exited nonzero inside its limit, its row declares `timeout_form`, its log reports at least one failure line, and every failure line matches the form. `timed_out` is `false`. |
  | `failed` | Anything else: a nonzero exit that isn't `timed-out-inside`, a stop at the limit whose summary lists a failed suite or whose log has a failure line, a runaway, or a command that never started. The `runaway` and `not_started` flags still say which of the last two it was, and neither is ever a timeout. |

  For `timed-out-inside`, a failure line is one that, after optional leading space and a terminal colour code,
  starts with `FAIL` or `not ok` followed by anything but a letter: the same lines
  `scripts/check-skill.sh` collects from a failed suite. A log with no failure line never
  reads as a timeout, whatever the form, so a row without `timeout_form` records every
  nonzero exit as `failed`, even one whose log prints a line that looks like a timeout.

  A command stopped at its limit has no exit status to go by, so more lines count there:
  the ones above, `go test`'s `--- FAIL:` (indented for a subtest) and its `-json` form,
  `cargo test`'s `test <name> ... FAILED`, `test result: FAILED` and build errors, and the
  `::error title=` line a suite runner prints for a failed suite. A line the row's
  `timeout_form` matches is passed over. A test that passes while printing such a line as
  data makes a stopped check `failed`: read the log it names.
  The log is read once the command is gone, so a failure line it printed because it was
  being stopped counts too. The suite runners leave out most such lines for the suites
  they run, but one a suite prints before its runner first reads the log is counted. The supervisor can't tell them apart in a plain command's log, and counts them
  rather than miss a real failure.

  A coverage unit whose local runner was stopped is read from the runner's log. It is
  `failed` when the runner had failed it, or was running it and its output already showed a
  failure; otherwise it is `timed-out-limit`, and `local_ci.reason` says whether the runner
  had passed it, was running it or never started it.
  A finding of the runner's drift check, which it makes before any unit, fails every unit,
  as it does in a run that ends with no unit failed. In a stopped run a unit whose definition
  the commit changes is never started, and is recorded so.

- `progress` — on a record whose `timed_out` is `true`: how far the check got, as `known`,
  the lists `passed`, `failed`, `cut_off` and `not_started` (and `self_skipped` when the
  summary has it), and a `note`. The lists come from the suite summary, or for a coverage
  unit from the runner's log. Without either, `known` is `false` and the lists are `null`:
  the record can't tell. Whichever it is, no failure found doesn't mean nothing failed. A
  failure in what was cut off may never have reached the log. `go test` over several
  packages is the common case: it prints a package's output only once the package ends, so
  a row that should keep such failures runs `go test -json`, which prints each result as it
  comes. `cargo test` prints a failed test's name as it fails.

- `suites` — the suite summary the command left, or `null` when it left none (or left
  something that isn't one). The supervisor sets `SHIRABE_SUITE_SUMMARY` in each command's
  environment to `<head dir>/<index>-<id>.suites.json`, removing any file already there
  first, so a summary from an earlier run is never copied into a new record. A command that
  writes one writes a JSON object of four arrays of suite names, `passed`, `failed`,
  `running` and `not_started`, each suite in exactly one. A suite still running at a stop
  whose output already has a failure line is in `failed`. When `scripts/check-skill.sh` is
  stopped in one of the checks that follow its suites, those checks are listed too, by name
  (`script cases`). `scripts/check-skill.sh` writes
  it, by the names `--changed --list` prints, when the suite set is known, at each launch,
  as each suite ends and when it is stopped by TERM, each time to a temporary file renamed
  into place, so a command killed outright still leaves the last whole summary. It unsets
  the variable before any suite runs, so a suite can't write the summary itself.

- `carried_from` — on a `carried` record only: `{"session", "head"}`, the session and
  head whose result the check was carried from. The record keeps that result's `id`,
  `check` and `argv`, with `exit_status` 0, `duration_secs` 0, `not_started`, `timed_out`
  and `runaway` false, and `pgid`, `log` and `suites` null.

The verdict reads `outcome`. A `carried` record counts as `passed`. A `skipped-no-signoff` record is neither a failure nor a pass: it adds no finding of its own, and a fix round never carries it, since nothing tested the change. When the check ran and didn't pass in an earlier attempt, the skip is held; see [A skip after a failure](#a-skip-after-a-failure). A `failed` record exits 1, a stop at the limit with a
failure before it included, since that failure says the change broke something. A
`timed-out-limit` or `timed-out-inside` record exits 5 when the hosted-of-record route is
open and 4 when it isn't. A record without `outcome` (a result written before outcomes
existed) ranks by its flags, and the route stays closed for it.

A coverage unit the local runner couldn't answer for falls back to the working tree, and its
record holds the runner's reason in `local_ci.fallback`. One whose suite-list entry has another
command at the head, or whose list can't be read, doesn't: it is `definition-changed`. One that
an earlier attempt found changed falls back, but its pass doesn't count (for both, see
[A unit the commit changes](#a-unit-the-commit-changes)). The command that falls back runs without the
caller's GitHub sign-in: the variables `gh` takes a token from, `GH_HOST`, `BASH_ENV` and
`ENV` are unset, and `GH_CONFIG_DIR` is an empty directory. A token in the system keyring
is still there for a command that asks for it with `gh auth token` or
`gh auth git-credential`. The supervisor and the other commands keep the sign-in. Each
settled verdict, whatever its exit, names the command and the reason in one line on
stderr, and so does the supervisor's log.

### A skip after a failure

A `skipped-no-signoff` record says nothing ran, so the verdict looks back before it lets one
by. It reads the archived attempts at the same head and merge-base, newest first, and takes
the newest one that ran the check, past any that skipped it too:

- it passed, or no attempt ran the check: the skip adds no finding;
- it failed or timed out: the skip is **held**. The verdict isn't 0, and the finding is the
  one that attempt earned, naming the command and the attempt.

Attempts at another head or merge-base are never compared. When the earlier attempts can't be
read (the ledger doesn't parse or lacks a line, an attempt's result is missing or doesn't
parse, or the ledger and the results on disk disagree on how many there were), the verdict
holds at exit 2 and says which: a missing record is not a clean one. An attempt that recorded
the check `definition-changed` counts as one that failed it.

A held skip has three ways out on a host that still can't run the check:

1. the hosted-of-record route, when the check's row declares a `hosted` job and nothing
   failed in the current attempt: the verdict exits 5, and the check rests on that job at the
   same head;
2. a real fix, committed as a new head, whose verification starts with no earlier attempt;
3. `blocked`, with the reason.

With the route closed, a held skip exits as the check last did: 1 after a failure, 4 after a
timeout. An attempt in which nothing failed or timed out isn't eligible for a re-run, so none
is offered for a held skip alone.

An `outcome` the verdict doesn't know never passes either. Nothing says what it means for the
change, so the verdict holds at exit 2, unless another command already refuses the result
with 1, 3 or 4.

An attempt can end with no stored result: its supervisor was killed, or someone moved the
result aside. The supervisor leaves a note for that case, `attempts/<n>/units.json`, saying
how each check the local runner answered for ended. When a later attempt skips a check, each
attempt with no result needs a note that shows the check was skipped or passed there, or that
nothing had run yet. When the attempt was stopped while the local runner was still running,
the runner's log beside the note decides: it has to show the check passed, not run or never
started, with no drift finding. A runner that went on to its end and wrote its record needs a
line for the check there.
Anything else, a missing note or log included, is a history that can't be read, and the verdict
holds at exit 2. A restart that skips nothing, or only what the stopped attempt also skipped or
never started, isn't held. A failure such an attempt shows holds a later skip even when an
attempt in between ran the check and passed: these attempts aren't ranked by order against
the stored results, and the verdict takes the stricter reading on purpose.

A result that holds only the commands a hosted plan left here is one of these. When the plan
stops leaving the rest to hosted jobs (a twin is gone, or the head got no hosted checks), the
next start removes that result without archiving it, so the ledger has no line for it and its
attempt's note decides. A check that ran in the working tree there has no record in the note,
so a later skip of it is held even when it passed.

One limit: the comparison sees only what is in the head's verification directory. Deleting an
attempt's whole folder, when it has no line in the ledger, removes the only sign of it. The
launcher does that itself to old heads: it keeps the ten newest, so going back to an older one
starts with no memory of a stopped attempt there.

### A unit the commit changes

The local runner takes a unit's definition from the default branch, so that a branch can't
rewrite the check it is held to. A unit the commit changes is therefore started under neither
definition, and the runner exits 16. `run-verification.sh` reads the runner's record unit by
unit: one that passed is `passed`, one that failed is `failed`, and the changed one is
`definition-changed`, which is neither. It is the same when the runner exits 1 because
another unit failed. The changed unit isn't started in the working tree instead, since only
the old definition could be run there. The exception is a run that exits 1 or 13 and leaves no
readable record: nothing says then that a unit changed, and every unit of the call runs in the
working tree, held to its old command. A unit whose suite-list entry has another command at
the head than at the merge-base is held back even then: it is `definition-changed` with no
record, which no hosted job can settle. The hosted job starts the new command, and a run here
wouldn't show that. The entry is any that the unit's `run` names at the merge-base or at the
head, also when its `commands` row starts the check itself. A unit whose list can't be read on one of the two sides is held back too.

A later attempt doesn't lose what an earlier one learned. When an attempt with the same
merge-base recorded the unit `definition-changed` and the runner gives no answer this time, the
unit runs in the working tree, but under its old definition, so a pass there is recorded
`definition-changed`, with no record for a hosted job to settle. That holds for an attempt at
the same head, at another head of the same session, and, in a fix round, of the original run and
of every round before it, also when the round carries nothing. Only what is still on disk
counts, and a session keeps its newest 10 heads. The notes attempts leave beside their results
(`attempts/<n>/units.json`) count too, so moving a result aside doesn't always end the hold. A
failure or a timeout there counts as it is. For each unit the newest record that speaks of it
decides, and one that can't be read is treated like a `definition-changed` one. Only what was
recorded `definition-changed` is remembered: a unit recorded `failed`, because another of its
lines failed or the record couldn't be used, isn't.

A fix round doesn't carry such a unit either, even when the run it follows had passed it. All
this covers what runs on this host. A unit that a hosted plan leaves to its hosted job rests on
that job.

The way out is the runner's own pass: later attempts then start from it. That is so also when a
later commit takes the change back, since a run in the working tree can't show that it did. A
runner that reports the unit not run here, for want of a container runtime, say, gives no pass
(a unit that is `signoff_only` is then skipped, as elsewhere). On a host like that the hold
lasts until the merge-base is another one. A record that can't be read holds at any merge-base,
until the runner passes the unit, or until it is moved aside with each result that recorded the
unit `definition-changed` because of it. A fix round whose keys don't say which runs came before
it holds every unit until they do, and so do the results made meanwhile. Without koto on the
`PATH`, only the session's own results are read.

At exit 16 nothing passes without a line that says so. With a record that can't be read,
every unit of the call is `failed`; a unit the record has no line for is `failed`; and a
drift finding in the record fails every unit, as exit 17 does. Exits 12 and 17 fail every unit
of the call.

A `definition-changed` check never passes the verdict. It exits 1 (`verification/definition-changed`),
or 5 when its hosted job may settle it, which runs the commit's own definition. That is
allowed for two changes, and never for both in one pull request:

- **Gained paths**: the unit's `paths` gained entries. That can't make the check easier to
  pass.
- **A changed command**: the command of the unit's suite-list entry changed, and nothing else
  of the check but, if at all, its `reason`. A renamed script, a new argument and one more
  suite at the end of a chain are all this change, and so is a command that always passes. No
  rule tells them apart. **The green job ran the branch's own command, so the reviewer who
  reads the old and the new command is the check.** A changed command that fails isn't found
  on this machine either, since it isn't run here: exit 5 is no pass. Its hosted job runs the
  same command, from the same suite list with the head's version of it, so the failure shows
  there, and the route refuses a failed job. Only a job that starts the entry through that
  list counts; one with a command of its own in the workflow doesn't.

Any other change could make the check easier to pass with nobody shown it. `verification-changed.sh`
asks for all of these, and says which wasn't met; anything it can't read counts as not met:

- the runner's record was made at the head, its drift check ran and found the workflows and
  the map agree, the two maps it names are the ones the commits hold, and `paths` alone, or
  `suite list command` alone, is the field it lists as changed, the same one for every changed
  unit;
- for gained paths, the map changed in nothing but the `paths` of units. In each of them the
  old entries are all still there, in their order, and no new one starts with `!`. For a
  changed command, it changed in nothing but the `reason` of the units whose command changed;
- the unit's `run` starts one entry of a suite list. The list is a file on both sides, not a
  symbolic link: the runner opens what a link leads to, and this comparison doesn't. It still
  has the same entries in the same order, with the same events, flags and commands. Their paths
  may only have gained globs, none starting with `!`, and an entry that ran on every change
  (`*`) still does.
  For a changed command, the units' own entries have another command, and nothing else in the
  list changed, paths included;
- a job the pull request starts for this change runs that entry, and it has no matrix and no
  `name` that differs from its id, by which its result is found. The job's workflow is
  unchanged, and so are every workflow that calls it, everything else under `.github/` but the
  other workflow files, and each local action its own steps use;
- every job that ran the entry before still runs it, so a branch can't drop one of two such
  jobs and be settled by the other. Only the jobs the lookup finds are compared.

The map, the lists and the workflows are compared twice: from the merge-base to the head, and
from the default branch commit the runner used to the head merged into it.

The hosted job tests the head merged into the pull request's base, so the base counts too.
`--read` and `--settled` each ask GitHub for it: it has to be the default branch the runner
compared with, and it can't have changed since the job's run was created. A base that can't be
read, or a base changed after the run, settles nothing. A new commit starts a new run, and so
does closing and reopening the pull request, at the same head, when the workflow's
`pull_request` trigger has the type `reopened`. It does by default; one that lists its own
`types` has to name it. The
route for a timed-out check doesn't ask this.

A changed command also has to be shown in the pull request. `verification-route.sh` writes
two lines for each such check, from the commits it compared, and two more when the `reason`
changed as well:

```text
Changed definition of record: <check>, command on the default branch: `scripts/lint_test.sh`
Changed definition of record: <check>, command in this pull request: `scripts/lint-all_test.sh`
```

They open the pull request's body, in the order `--lines` prints them for the draft, with a
blank line after them. Text above a line can keep GitHub from showing it, as an HTML comment
does; nothing below one can. `--settled`, `--ready` and `--mark-ready` refuse a body that
opens any other way, or that holds another line starting with the same words, spaces and
marks such as `>` or `-` before them aside, so a green job alone settles nothing. `--read`
puts the lines at the top when they aren't there and takes out every other line that starts
that way, prose included. A character outside printable ASCII is written as
`\u{<hex>}`, so a reader sees it.

All of this covers the units the verdict covers: those with a row under `commands` that the
change selects. A unit without one is compared only by a `scripts/local-ci.sh` run.

The route also takes that every other check passed, was carried, or was skipped with nothing held,
and that the pull request is this run's own. A changed check beside a timed-out one or a held
skip closes the route, and so does a branch shared with other work items (a child of
`/execute`). What a branch can try, then:

| The commit | What happens |
|------------|--------------|
| adds entries to the unit's `paths`, and to its suite-list entry | exit 5: its hosted job may settle it, at the same head |
| changes the command of the unit's suite-list entry, with or without the unit's `reason` | exit 5: its hosted job may settle it, at the same head, once the pull request shows both commands |
| changes that command and adds entries to `paths` | exit 1: two pull requests, one for each |
| changes the command of one unit's entry, and beside it the `paths` of another unit or the command of an entry no changed unit names | exit 1: a pull request for each |
| removes an entry from `paths`, or reorders them | exit 1. So a renamed script that the unit's `paths` name can be settled only while its old path stays in. Taking that path out is this exit in any pull request, with the ways out below the table |
| changes the unit's `run`, `env`, tools or any other field | exit 1 |
| empties the unit's `run`, or adds an exclusion (`!`) to its `paths` | the runner refuses the whole map (exit 2), so every unit of the call runs in the working tree, with the command the merge-base's map gives it. The hosted job starts the suite list's command as the branch has it, so a unit whose entry has another command there, or whose list can't be read, isn't run: it is `definition-changed`, and exits 1 |
| removes the unit | exit 1 |
| deletes, renames or switches off one of several jobs that run the unit's entry | exit 1 |
| goes into a base other than the default branch, or its base changed after the job's run | the hosted read refuses it |

With the route closed the ways out are a commit that answers the message, landing the
definition's change on the default branch first, or `blocked`. A re-run at the same head would
refuse the unit again, so none is offered unless a check timed out beside it. A unit held back
because the runner gave no answer is compared once the runner answers. That takes a new run, and
not always a new commit: moving `result.json` aside asks the runner again at the same head.

## Verdicts

`skills/work-on/scripts/check-verification.sh --verdict --session <s>` reads the result
for the current head. A settled result is also recorded in koto context as
`verification_results.json`. Each non-passing exit prints one finding per cause, whose
`rule_id` is one of the names below:

| Exit | Meaning | `rule_id` |
|------|---------|-----------|
| 75 | no result for this head yet, and its run is in flight; the gate waits | none |
| 6 | no result for this head and no run in flight; the run goes back to `verification_ready`, whose go starts one, or plans again first when the recorded plan is another commit's | `verification_go` there |
| 7 | as 6, but the third try in a row launched no supervisor; the state holds for `verification_status: blocked` | none |
| 0 | every selected command ran and passed, or was carried, or was skipped as `skipped-no-signoff` with no earlier attempt that last ran it without passing | none |
| 1 | a check failed (`outcome: failed`), including a stop at its limit with a failure before it; or a skipped check failed when last run at this head and merge-base, and the hosted-of-record route is closed | `verification/command-failed` |
| 1 | the commit changes a coverage unit's definition (`outcome: definition-changed`), and the hosted-of-record route is closed | `verification/definition-changed` |
| 3 | no map at the merge-base, or a map that selects nothing | `verification/no-map` |
| 3 | a map that does not parse | `verification/bad-map` |
| 4 | a selected command is `unattended: false`; nothing was started | `verification/needs-person` |
| 4 | a command ran past its `timeout_secs` and was killed, or timed out inside itself, now or when last run at this head and merge-base before this attempt skipped it, and the hosted-of-record route is closed | `verification/timed-out` |
| 4 | a command's process group grew past `max_procs` and was killed | `verification/runaway` |
| 4 | a command's `run[0]` is not an executable program | `verification/not-started` |
| 4 | tracked files had uncommitted changes | `verification/dirty-tree` |
| 5 | a check timed out, or was skipped after an attempt that ran it without passing; no check failed in this attempt; and the hosted-of-record route is open: the timed-out hold | `verification/timed-out` or `verification/command-failed`, as the check last ended |
| 5 | the commit changes a coverage unit's definition, every other check passed, and the hosted-of-record route is open for the unit: the same hold | `verification/definition-changed`, as at exit 1 |
| 2 | the result could not be read | none; the gate holds |
| 2 | a record has an `outcome` the verdict doesn't know, and nothing else refuses the result | none; the gate holds |
| 2 | a check was skipped and the earlier attempts at this head and merge-base can't be read, and nothing else refuses the result; when only koto's read failed, ticking again may answer | none; the gate holds |
| 2 | the supervisor stopped before every command ran (`supervisor-error`) | none; the gate holds |
| 2 | a build-output removal was still running when the run's budget ran out, and no command started (`removal-running`) | none; the gate holds |

A runaway kill, a command that could not start and a command that needs a person exit 4,
never 1: none of them says the change is wrong, so none sends the run back to
implementation; they stop the run for a person. A timeout doesn't say the change is wrong
either, so it exits 5 or 4, never 1. The order between them: a not-started command, a
runaway, a command that needs a person and a dirty tree outrank everything (4); then no map
or a bad one (3); then a failed check (1), so a failed check beside a timed-out one goes back
to implementation; and only then a changed unit, a timeout or a held skip (5 with the route
open; with it closed, 1 when there is a changed unit, else 4 for a timeout of this attempt
whose own route is closed, else 1 or 4 as the held check last ended).

A supervisor that stopped before every command ran is not a verdict at all. A memory guard
or a person may have killed it, or it could not run, and either way the result says nothing
about the change, so the gate neither sends the run back to implementation nor ends it. It
holds with the run still in verification, records nothing in context, and says on stderr how
to go on: move the result aside and tick to run the suite again, or submit
`verification_status: blocked` to stop the run. When the result already holds a sign-off-only
check that failed or timed out, stderr says not to move it, since an attempt that skips the
check afterwards holds too: the ways out are then a new head or `blocked`. The launcher reuses a result already on disk
for the same head and merge-base, so a held tick never starts a new suite on its own; only
moving the stopped result aside does.

A build-output removal (see [`build_output`](#build_output)) deletes in the background after
it returns. A build started in the same work tree while it deletes competes with it for the
disk, so before its first command the supervisor waits, inside the run's budget, while any
removal record in the work tree's git directory reads as still running. When the budget runs
out first, it starts no command and writes a `removal-running` result naming the record. The
gate holds on it exactly as on a stopped supervisor, and the result is never eligible for a
re-run. `run-verification.sh --await-removals` makes the same check once, and work-on's
`await_removals` gate runs it before setup, whose baseline builds.

The whole run has a budget too: 6900 seconds (115 minutes), inside the gate's two-hour wait. A command still
running when the budget runs out is killed and reported as `verification/timed-out`, and the
commands after it are not started.

## The hosted-of-record route

A check that timed out locally, with no check failed, may be settled by the hosted jobs its
row declares in `hosted`, run at the same head on the pull request. So may a check this
attempt skipped after an earlier attempt ran it without passing (a held skip,
[above](#a-skip-after-a-failure)), and a coverage unit whose definition the commit changes
([above](#a-unit-the-commit-changes)): below, a "recorded check" is any of the three. What was cut off or
never started here then rests on those hosted checks alone: the local run says nothing
about it, and no failure found in its log doesn't mean nothing failed (`progress`, above).
At exit 5 the work-on
run holds in `verification` and may run the suite again when a check timed out in this
attempt (`verification_status: rerun`, with a reason in `detail`; see **Re-running an
attempt**), take the route
(`verification_status: hosted_of_record`, with a reason in `detail`), go back to
implementation (`fix`), or stop (`blocked`). `skills/work-on/scripts/verification-route.sh` makes every decision the route
needs.

A changed unit has rules of its own, which stand in for some of those below. It needs no
`hosted` in its row: its jobs are the ones that run its suite-list entry, found in the
workflows. The route is open for it only when every condition
[above](#a-unit-the-commit-changes) holds, so the map and its own suite list may change, and other
workflow files too; every other path below still closes it, in both comparisons.

`--open` decides whether the route is open, for the stored result at this head and
merge-base. It is closed, with each cause on stderr, by any of: a timed-out check or a held
skip whose row in the merge-base's map declares no `hosted`; earlier attempts that can't be
read when this one skipped a check; a check that failed in this attempt; a not-started or runaway command;
a supervisor error, a dirty tree, an attended result, a missing or bad map; a budget stop that
left commands unstarted; a diff from the merge-base that touches a path under `.github/`,
`scripts/skill-gate.sh`, `scripts/check-skill.sh`, a library either of them sources or a
helper either runs (read from the merge-base's copies, so a helper the diff adds and edits
still closes it), this map, or `skills/work-on/scripts/verification-hosted-coverage_test.sh`;
and a `check-skill.tsv` edited other than by added rows. When a recorded check's row is
`signoff_only` or its id is a coverage unit, its hosted job runs a suite list, so the route is also closed by a diff that
touches that list, the suite runner (`scripts/run-suites.sh` and the libraries it runs the
list with), `scripts/ci/entry-floor.list`, `scripts/ci/declared-skips.tsv`, or a script that
decides whether a hosted job may skip a signed-off unit (`scripts/signoff-decide.sh`,
`scripts/signoff-check.sh`, `scripts/signoff-read.sh`).

Taking the route writes the koto key `hosted_of_record` (`--record`): the head, `taken_at`,
the reason (stripped of control characters and backticks, capped in length, never put on a
command line) and one part per recorded check with the jobs its row declares and no run ids
yet, and for a changed suite-list command its old and new text. The pull request opens as a
draft carrying one `Hosted of record:` line per recorded check, and at its top the lines about
a changed command ([A unit the commit changes](#a-unit-the-commit-changes)), all written by
`--lines` from the record. `--read` then reads each job's latest attempt at
the record's head and fills the run ids when every one concluded success; the pull request is
marked ready only after that read, and `--settled` re-reads every filled run before the run
goes on. `run-verification.sh --start` removes a key from an earlier head, and a key at this
head once a new run replaces the result it was recorded for. After the second, nothing marks
a pull request ready that was opened as a draft for the route: once that run passes, the agent
does it. Any
commit after the route was taken voids it: the record's head no longer matches, the read
refuses and the new head is verified afresh.

A start by hand often runs in a shell without the run's session store settings, where koto
reads this host's copy of the session and refuses to change it. `--start` keeps a record for
the current head while the result it was taken for stands, and does one of four things there:

- It sees a key from an earlier head and can't remove it: it exits 2 and prints the commands
  to run, one per line: read the record with the run's own settings, stop if it names the
  current head, otherwise remove it, then go back to the first shell and repeat the start
  with the same environment settings as before. A read that fails isn't yet "no record":
  `koto context exists`, also printed, says so with exit 1 and no output, and then the
  removal still clears this host's copy, which would refuse the next start too. When koto answers `push_owed`, the first command is the
  flush that pushes what this host still holds. If that answer says the store refused the
  push (`reason: refused`, or a null `push_command`), a flush can't clear it, so no command
  is printed: whoever owns the run decides how it goes on. The start isn't repeated then,
  since the run's store may still hold a record that this host's copy no longer shows.
- It sees a key for the current head whose result a new run replaces, and can't remove it: it
  exits 2 and starts nothing. The record goes with the result, so there is nothing to read
  first: the printed commands remove it with the run's own settings and repeat the start.
  `push_owed` is answered as above.
- It sees no key: it warns on stderr that the run's own store wasn't checked, prints the
  command that checks it and the one that removes an earlier head's record, and goes on. A
  record for this head stays while its result stands, and the run can stall at it otherwise.
  When the start replaces that result, a second message says that the record goes too.
- koto can't answer at all: it exits 2, since that isn't the same as no record, and prints
  the command that has to work, in the shell the start runs in, before the start is
  repeated. The suite itself is never sent to a shell with the run's store settings, where a
  test could reach a real session.

Both reads count only this pull request's runs, by the pull request numbers GitHub lists on
each run. After a merge that also deletes the branch, those lists are empty. So once the pull
request reads merged, a run with an empty list counts too, when it is of the pull request's
branch and was created before the merge. A list that names another pull request, or a missing
one, never counts. If another pull request, open or closed, has the same head and branch, or
the branch's pull requests can't be listed, the read exits 2, says why, and holds.

A hosted job skips a unit that was signed off locally at that commit, and still ends green.
A sign-off is posted when the unit passes and stays there when a later attempt fails, so a
green job alone doesn't show that the unit ran. Before `--read` takes a job for a
`signoff_only` check or one whose id is a coverage unit, and each time `--settled` re-reads it, the script lists the commit's
statuses. If any successful `local-ci/<unit>@<platform>` status was ever posted there, the
job doesn't count and the read refuses, naming the sign-off. A list that can't be read, for a
reason other than quota, refuses too. The run then stays held, and a new head is the way on
from a sign-off. This holds for every run the reads count, a merged pull request's runs with
an empty list included. A merged pull request takes no new head, so there the run ends
`blocked`.

A green job can also have left a changed unit's entry out, because no changed path reached
it or because the suite skipped itself. So for a changed unit `--read`, and each `--settled`,
reads the job's log too, one more call per job, and the job counts only when the log has the suite runner's own line saying that the
entry ended and passed, and none saying it ended another way. A log that can't be read, or
that has no such line, refuses the job.

The hosted wait is measured from `taken_at` and lasts up to 120 minutes. It isn't charged to
the run's 115-minute budget, which only bounds the local commands.

The run that took the route reads those jobs, once every five minutes, and nothing else
should poll them. One
read lists the head's runs once and each run's jobs once, however many recorded jobs share
them, and the commit's statuses once when such a check is recorded. It leaves the
key `hosted_read_wait` (`hosted_read_wait/<node>` for a node's record).
A tick within four minutes of a read that found a job pending answers from that key, at the
same head only; it never passes or fails a job. When GitHub refuses a call because a quota is
used up, the next call waits until the time the reply names (`retry-after`, or
`x-ratelimit-reset` when the hourly quota is gone), or, when it names none, 5 minutes, then
10, 20 and 30 for each refusal in a row. The refusal is a wait, not a refused check, until the
120 minutes are over: then the read exits 3 and says GitHub was still refusing. Once a
read has filled every run id, that limit runs from the first refusal in a row instead of
`taken_at`, so a refusal late in a run doesn't end one whose jobs passed. A refusal before
that is timed from `taken_at` even when every job is green, one of the sign-off lookup
included. The exception is `/execute`'s read refused before it knows the pull request's head,
or one that finds such a wait saved: that limit runs from the first refusal too. Marking the
pull request ready and `--settled` always read afresh, and refuse while such a wait is on.

A child of `/execute` takes the route like any run, except for a
[changed unit](#a-unit-the-commit-changes), and still ends with `pr_status: shared`:
the pull request it would have read is `/execute`'s. `/execute` writes its own record for the
pull request it owns (`--collect`), at that pull request's head, from the children's records:
the union of their checks, each part naming its child, one reason built from theirs, and its
own `taken_at`, so its wait starts when it took the route. Each child's part is validated
against that child's stored result and map, and the pull request's whole diff from its
merge-base goes through the same diff checks `--open` makes, so another child's commit on the
shared branch that touches `.github/` closes the route for all of them. A `single-pr` run keeps
its record as `hosted_of_record` in its own session and reads it at `plan_completion` before it
marks the shared pull request ready; a coordinated run keeps one record per node,
`run/hosted/<node>`, written by `node-push.sh` for the node's pushed head and read before the
node pull request is readied or merged.

## Hosted CI as the build of record

`/work-on`'s `VERIFICATION` variable says where the gate runs. `local` runs the map's
commands on the host, as this document describes; `hosted-ci` defers every run to the pull
request's hosted CI with a stated reason. `auto`, the default, decides per run, so a change
is verified once: on hosted CI when hosted CI runs every command that would run here, and
here otherwise. `--verification=local` is the opt-out.

On each way into verification, `run-verification.sh --plan` places each command the run
would start, then resolves `auto` from the placements.

### Placement

A command's one run happens in one place. The first rule that holds decides it:

1. **`local_only`**, when its row says `local_only: true` or `signoff_only: true`. A
   `signoff_only` row exists so that a local run signs its unit off and spares the hosted
   run, so placement doesn't move it to a job that runs it: it keeps its local sign-off.
2. **`unit`**, when its row names `units`, or its `run` is exactly a `coverage` unit's
   `run`: on its declared `hosted` twin, or else on a pull-request job that runs every one
   of those units' `run` argvs. Units spread over several jobs, with no one job running
   them all, are no such job. No such job places it `local_only`.
3. **`hosted`**, on its declared `hosted` twin, or else on an **inferred twin**: a job of
   the workflows at the run's head that a pull request against the default branch runs, and
   that has a step running exactly the command's argv.
4. **`local_only`** otherwise.

A job runs a unit's `run` when a step runs that argv, or when the unit is an entry of a
suite list (`scripts/run-suites.sh --list <file> --only <entry>`) and a step runs that
list, `scripts/run-suites.sh --list <file>`, with nothing selecting a slice, and a pull
request starts the entry: its events name `pr`, its flags don't say `ready-only`, and its
paths are `*` or match a changed path as the runner matches them, or the change touches a
path that makes the runner skip nothing (the inferred twin's rule, below). That is how a
command that the map gives `units` is found on the job that runs its suite list.

A declared twin is checked against the workflows at the head, for a unit and a hosted
command alike: its workflow must be there, with a job its `job` names, by id or name, or,
for a matrix job, as `<job> (<values>)`, or, for a reusable call, as `<caller> / <callee>`
(the caller with its matrix values when it has a matrix). A job whose `name` is an
expression counts as any job of its workflow. The check is looser than the check names
GitHub reports, which `job` should still be written as: it accepts a bare id or matrix job
too, since it only has to tell a twin that is gone from one that is there. When a declared
twin isn't there, the plan holds (see **Resolution**) rather than placing the command on
a job that doesn't exist or running it here: either would hide a map that names a job CI
no longer has.

A declared twin that is there takes the command only when this change starts it. The plan
reads the workflow's `on:` block as GitHub does for a pull request, over every file the
change touches against its base, not the last push alone:

- the workflow is started by `pull_request`, and a `types` filter lists both `opened` and
  `synchronize`. A workflow only `pull_request_target` starts is never left a check: its run
  usually checks out the base branch, so its pass says nothing about the change. One that both
  start is judged by its `pull_request` filters alone;
- `branches` or `branches-ignore` admits the default branch;
- `paths` matches at least one changed file, or `paths-ignore` leaves at least one out. The
  patterns are GitHub's: `*` stops at a `/`, `**` doesn't, `**/` also matches no directory
  at all (`**/*.md` admits a root `README.md`), and a later `!` pattern takes back an
  earlier match. GitHub compares only the first 3,000 changed files with a path filter, so
  on a longer change a workflow with one counts as not started;
- the job has no `if` other than `github.event_name == 'pull_request'`, and neither has any
  job it `needs:`, followed through their own `needs:`. A job that calls a reusable workflow
  of the repository is held to the same rules inside it;
- a job the row names by its id has some text of its own in its `name`, if it has one. With
  an expression alone there, its checks can't be told from the workflow's others; name the
  check GitHub reports instead.

When any of these fails, or can't be read (a called workflow of another repository, say),
nothing on the pull request is known to run the command, so it is placed `local_only`. The
placement's reason names the workflow, the job and what stops it, such as `its declared twin
.github/workflows/tests.yml/suite can't be left the check on this change: its workflow's
`paths` filter matches no changed file`, and its `declared` field keeps the job's name. A
doubt always runs the command here: that costs time, where a job that never starts would
cost the check. A `local_only: true` row runs here whatever the filters say.

Without the coverage reader (no mikefarah yq v4, or a workflow it can't read), only the
workflow file is checked: a missing one holds the run the same way, and a present one's
command is placed `local_only`, as it is when not even the workflow files can be listed.
Only a row's first `hosted` entry is checked, the one placement puts the command on, so a
row whose first entry is gone holds even when a later one is there.

An inferred twin is found through the coverage reader (`scripts/ci-coverage-lib.sh`), run
over the whole tree at the head so that it reads the suite lists and scripts the
workflows run, by `skills/work-on/scripts/ci-argv-jobs.sh`, which says in its header which
jobs count. In
short: the workflow is started by `pull_request` with filters
that admit the change on every push; the job has no `if` other than
`github.event_name == 'pull_request'`, calls no reusable workflow, sets no working directory
and runs on a Linux or macOS runner for a pull request; and the step has no `if` other
than `runner.os == 'Linux'` or `runner.os == 'macOS'` naming one of those runners, sets no
working directory, and runs the argv word for word. A step that runs a suite list may also
carry the sign-off `if`, `steps.<id>.outputs.all_signed_off != 'true'`, when the job's
step `<id>` runs `scripts/signoff-decide.sh` on that same list with no working directory,
and neither that step nor the list step sets `SUITE_EVENT` or `SUITE_READY` of its own, so
both select entries for the job's event: that step skips the list
only when a local run signed off, at the head, every entry the runner would start, so
each skipped entry ran and passed there. The entry has to be one the runner starts for the
change: a changed path matches its paths, or the change touches a path that makes the runner
skip nothing, which is the list itself, the runner's own files, `.github/actions/` or
`.github/workflows/`. So a commit that only widens a check's paths, in the map and in the
list, finds the job. Those paths count only when the tree's `scripts/lib/suite-run.sh` skips
by the same text as the one the lookup reads. A changed path that git prints in quotes, one
with a non-ASCII character say, neither matches an entry's paths nor counts as one of those,
since the runner reads it quoted.
A step that runs a command rather than a list gets no leave for a sign-off `if`. A macOS job
counts as a Linux one does:
hosted CI is what the merge rests on, so a job covers a command, or a unit, on whichever OS
the pull request runs it. A job a pull request skips does not, whatever it
runs on the default branch: a job whose `if` is anything else, `always()` included, is no
twin, so its command runs here as well as there. The same holds for every job it `needs:`,
followed through their own `needs:`: GitHub skips a job whose needed job was skipped, so a
need behind any other `if` (a label, an actor or a draft check), or one the workflow
doesn't define, makes the job no twin. Nor does a job or step marked
`continue-on-error` (anything but `false`): its failure fails no check. A command with no
inferred twin at the head runs here rather than holding the run. The lookup only ever finds fewer
jobs than run, so a doubt costs a local run, never a skipped check. Without mikefarah yq v4
on the host, or with a workflow the reader can't read, no twin is inferred.

`--plan` prints the resolution line, then one line a placement, and records the placements
in `verification_plan` as `placements`: `{"check", "place", "units", "job", "reason"}`,
with `job` the `<workflow file>/<job>` the command runs on (`null` when local), and `twin`
(`declared` or `inferred`) on a hosted or unit one, an inferred one also carrying `argvs`,
the argvs `--twins` looks up again, and `declared`, the job its row names, on a `local_only`
one that job wasn't given. A row whose `units` or `local_only` is
malformed resolves the run `local`, naming the row.

### Resolution

- **`hosted-ci`, nothing here** (exit 0): every started command is placed `hosted` or
  `unit`, and no changed path, either side of a rename, is in the ci, security,
  template or engine class of `skills/work-on/references/review-level-rules.tsv`
  (`review-level.sh classify`). Those classes can change what CI itself runs, or what
  decides the run's route, so they keep it local. A changed path under the top-level
  `scripts/` keeps it local too, whatever the map says: the skill gate's job runs
  `scripts/skill-gate.sh`, `scripts/check-skill.sh` and `scripts/lib/` from the branch
  itself, so a change there could let the twin pass without running a suite. A skill's own
  `skills/<name>/scripts/` is not part of it. "Would start" is `--start`'s selection
  after a fix round's carry: a check the carry marks `carried` runs nothing, so it needs no
  placement, and its carried result stays as recorded;
- **`hosted-ci`, with local-only commands** (exit 1): the same, but some commands are
  placed `local_only`. The run goes to verification, where `--start` starts only those;
  hosted CI runs the rest. The reason names the local-only checks, and `--resolved` reads
  `local`, since the run verified here too. That result covers only those commands: when the
  run later has to verify everything here, `--start` runs the whole selection again.
  The placements hold only for the head and merge-base they were decided at. When the
  branch has moved, `verification_ready`'s `plan_fits` gate makes a go send the run back
  to decide again, and the action's `--start --require-fitting-plan` starts nothing. A `--start`
  by hand without the flag warns and runs the whole selection;
- to **`local`** otherwise: no started command placed on a hosted job (the reason reads
  `no hosted twin, declared or inferred, for: <checks>`, a check whose row names a job
  followed by why it isn't left to it), a path in one of those classes
  or under the top-level `scripts/`,
  a fix round with nothing left to start, a step on `/execute`'s shared branch, a dirty
  tree, no map or a bad one, a selection of nothing, an attended command, or anything the
  resolution can't decide;
- to **`held`** (exit 5) when a started command's declared twin, a unit's or a hosted
  one's, names a workflow or a job the head doesn't have. The reason is `a declared twin
  is not at the head: <check>: <workflow>/<job>`, one a missing twin, joined by `; `. No
  edge leaves on it but a `plan_status: blocked` submission, so the run waits at
  `verification_plan` for the map or the workflows to agree on the default branch;
  `--resolved` reads it as not hosted. A twin lost later, while the run waits at
  `ci_monitor`, doesn't hold: `--twins` sends the run back to local verification
  (`verification_twin_gone`), and the plan then resolves local before it checks twins.

A hosted resolution writes its own deferral reason, `hosted twins cover every selected
command`, where a `hosted-ci` run writes its stated one, so the pull request body's record
and `pr_creation`'s `verification_deferral_recorded` gate apply unchanged. The decision and
its reason are recorded in the run's context as `verification_plan`.

The twins are read from the merge-base's map, like everything else here, and read again from
the current default branch's map at `ci_monitor`, before its green edge
(`run-verification.sh --twins`, which fetches the default branch first). A twin that is gone
there, or whose workflow file is, sends the run back to local verification, and the run
stays local from then on (`verification_twin_gone`). An inferred twin is looked up again
in the default branch's workflows, which must still run every argv it was placed by; a
`local_only` command has no twin to lose. A twin that runs and fails is a failing
check like any other.

The same gate then asks whether each job the run left a check to reported at the pull
request's head and passed (`skills/work-on/scripts/twin-jobs.sh`), since a green pull
request says nothing about a job that never started. The newest run of the job's workflow at
the head decides, at its current attempt, so marking a draft ready asks again. A job named
bare passes when every leg of its matrix does, and one named with its values when that leg
does. A skipped or neutral job ran nothing, so it isn't a pass.

Only the job's own checks decide. Another job of the workflow can have a name that starts
the same, as `Test (macOS unit, 1)` does beside a matrix job named `Test`. The names a job
can report are known when it has no matrix, or one written out in plain values with no
`include` or `exclude`, and its name holds no expression but the matrix's own values; the
header of `skills/work-on/scripts/ci-argv-jobs.sh` has the exact limits. A check that only
another job can report is set aside, and as many checks have to be listed as a written-out
matrix has legs, or a plain `include` list has entries. A row can name one leg too, as
`Test (macOS unit, 1)`. When both jobs may report a name, for example because a matrix comes from
`fromJSON`, the check has to have passed, and it doesn't show by itself that the job ran: at
least one check has to be the job's own. A job that falls short of this counts as one that
didn't report. The run then:

- goes on when every such job passed;
- holds while a run of the workflow at the head is queued or in progress, however long that
  takes: a job isn't listed until the jobs it needs are done;
- holds when the job failed, timed out or was cancelled, for a fix or a re-run. The one
  exception is a job cancelled because the pull request merged, which counts as passed here
  as it does for the other checks;
- holds for ten minutes (`SHIRABE_ZERO_CHECKS_WINDOW`, in seconds) once nothing at the head
  can report the job any more, counted from the first read that finds it so and kept in
  `verification_twins_seen`, and after that goes back to local verification the same way as
  for a twin that is gone. A run of the workflow that turns up, or a new head, starts the
  ten minutes over;
- holds while the commit it verified isn't in the pull request, since no job has seen it:
  push it, or fetch the pull request's branch when that has moved on;
- holds while the pull request has commits this checkout doesn't, since no check that ran
  here saw them: move the local branch to the pull request's head.

A check that ran here counts only for the commit it ran on. Whenever the head is another
commit, whoever added it, and after a rebase or a force-push too, run here again every check
the change now selects that no hosted job covers. The gate compares the two heads; it can't
tell whether those checks ran again. A run that left no check to a hosted job isn't read by
this gate at all, so there nothing holds it for a later commit, whoever pushed it.

Only runs that `pull_request` started count. One that `pull_request_target` started usually
checks out the base branch, so its pass says nothing about the change, and it is neither a
pass nor a reason to wait.

A run opened before this check existed has it too, on the record it already has.

## Waiting only on relevant checks

`ci_monitor` waits on every check of the pull request unless the map at the merge-base
carries `always_required`. With it, the run waits only on the checks the change can reach:
the `hosted` twins of the commands the change selects, plus the `always_required` list.
Two kinds of twin are left out, since the run would wait on them for good: one that couldn't
report at this head for its ten minutes (see [Resolution](#resolution)), and one whose
command the plan ran here and that can't report at this head either. Both are asked again on
every read, and one that turns up is waited on: a late run may still report the first, the
plan runs a command here on a doubt too, and a fix pushed since may start the job. For the
second:

- a job whose workflow no event starts at this head is left out at once: the trigger's
  filters leave the change out, the workflow has no other trigger, such as `push`, and the
  default branch has the same workflow file, since GitHub reads it from the merge of the two;
- any other is waited on until nothing at the head has been able to report it for ten
  minutes, kept in `verification_relevant_seen`. A job skipped in a run that failed is still
  waited on, since a job is skipped when one it needs failed.

So a job that runs at the head is waited on, and its failure holds the run, wherever its
command ran. Only a job the plan checked can be left out: the first `hosted` entry of a
command it placed. A twin of a `local_only: true` or `signoff_only` row, a second `hosted`
entry, and every twin of a run that resolved local before placing anything (one that edits
a workflow, say) are waited on even when nothing starts them. Any row can be in that last
case, so in a map with `always_required`, a row names only jobs that report on every change
its paths select; one that doesn't can hold a run for good, though it never passes one. Each
twin left out is said on stderr. An `always_required` entry is always waited on.
An empty `always_required` array counts as present, so the run then waits on the twins alone.
A map without the key waits on every check, as before the key existed, so a repository whose
code scanning or secret scanning isn't on any list keeps waiting on it.

Each `always_required` entry is an object with two non-empty strings, the same identity a
`hosted` entry carries: `workflow`, the workflow file, a path under `.github/workflows/`, and
`job`, the job's name as GitHub reports it, matrix leg included. Name only checks that report
on every pull request: a workflow with a `paths:` filter reports nothing on a change outside
its paths, and the run would wait for a check that never comes. shirabe's map lists its
public-content, status-words and rustfmt checks. An `always_required` that isn't such an
array turns the wait off, and the run waits on every check.

The set is read twice, and the run keeps the union: once from the merge-base's map, and once
from the current default branch's, fetched first, so a check added to either list since the
run began is waited on too. `skills/work-on/scripts/run-verification.sh --relevant` reads it
on every read of `ci_passing` and records it as `relevant_checks.txt` in the run's context,
one line per check: the workflow file, the job, and the workflow's display name (its `name:`,
which is how GitHub reports a check's workflow). `pr-checks.sh --relevant <file>` keeps only
the checks whose workflow and job both match a line, never a bare check name: a job of the
same name in another workflow isn't relevant, and a sliced job (`skill-gate-suites
(ubuntu-latest, 2)`) isn't its twin (`skill-gate (ubuntu-latest)`).

Every relevant check must pass. A skipped one isn't passed: a twin that `needs:` its slices
is skipped when a slice fails, so a skipped twin can hide a failure. A relevant check not
reported yet is pending, and an empty filtered list is never green. When nothing is relevant
at all (no selected command has a twin and `always_required` is empty), the run waits on every
check.

A workflow the change edits is reached by the change too, whatever the map says: a change to
a `.yml` or `.yaml` file directly under `.github/workflows/` is in the ci class, so its
verification runs locally and selects no twin, and the edited workflow's own checks are the
only ones that run the edit. When the set isn't empty, each such file still at HEAD adds one
line whose job is `*`, standing for every check of that workflow under its display name at
HEAD. Each of those checks must finish without failing: pending, failed and cancelled hold the
run, and one skipped by its own `if:` counts as finished, unless a twin or `always_required`
line names it, which still needs it passed.

The edited workflow's runs at the head are read too, since its checks are only what GitHub
has reported so far: a job that `needs:` another, or a matrix leg, has no check until its
turn. Any run of it not completed holds the run. Once every run of it has completed, the
newest (by creation time, then id) decides: a conclusion other than success, skipped or
neutral (a failure, a cancellation, a timeout) fails the run like a failed relevant check,
though every reported check passed. Only the newest counts, because a newer run at the same
head can cancel an older one through a concurrency group, and that cancellation says nothing
about the workflow; a newest run that was cancelled is still not green. An edited workflow
with no check reported yet is judged by its runs the same way, and needs nothing more once
its newest run has succeeded.

When the head has runs, none of them is the edited workflow's, and the newest was created
ten minutes ago or more, the workflow doesn't run on this pull request (a `paths:` filter
left it out, or it has no pull request trigger), so the run says so on stderr and stops
waiting on it. The ten minutes cover a run GitHub queues after the others, counted from the
newest run so an older run of another event at the same head can't start the clock early; a
path-filtered edited workflow holds the run that long at most. A head with no runs at all
starts no clock, so the workflow stays pending until a run appears. When the runs can't be
read, an edited workflow with no check stays pending until they can, and one with checks is
judged on those checks alone.

An inferred twin (see [Placement](#placement)) adds the same kind of `*` line for its
workflow: the plan knows the job's id, not the name GitHub reports its check under (a job's
`name:` or matrix changes it), so every check of that workflow is waited on. The job has no
`if:` but the pull-request event comparison, nor does any job it `needs:`, and its
workflow's filters admit the change, so it runs; a job it `needs:` that fails is a failed
check of the same workflow and holds the run.

A reusable workflow reports under its caller: its jobs are the caller's checks and its runs
carry the caller's path. An edited reusable file has no run or check of its own, so it is
dropped after the ten minutes, and its effect is waited on only through callers the set
names.

A check outside the set doesn't hold the run's green edge. When one has failed by the time the
relevant set is green, the run posts one pull request comment carrying only its name and
link, both neutralised so they mention, reference and link nothing, once per check per head,
and records it in `ci_outside_failures.txt`; the run's final report names it. A job
stopped at its time limit, which GitHub reports as cancelled, is noted the same way, and so
is a cancelled check whose reason can't be told, with a comment that says so. Merging is
unchanged: `/execute`'s merge readiness reads every check and still needs every one green.

**`CI_WAIT=all`** turns the filter off for one run: set at init with `--var CI_WAIT=all`, or
`--ci-wait=all` through `work-on-open.sh`, it waits on every check whatever the map says.

## Illustrative example (not a real project's map)

The map below is illustrative only. Real commands live in a project's own map file.

```json
{
  "schema": "shirabe-verification-map/v1",
  "commands": {
    "unit": {"run": ["make", "test"]},
    "integration": {"run": ["make", "integration"], "timeout_secs": 2400,
                    "network": true, "unattended": true},
    "lint-pkg": {"run": ["scripts/lint-package.sh"], "each": "packages/*"}
  },
  "entries": [
    {"paths": ["src/**"], "commands": ["unit", "integration"]},
    {"paths": ["packages/**"], "commands": ["lint-pkg", "unit"]}
  ],
  "default": ["unit"],
  "build_output": ["target/"]
}
```

When an issue changes a file under `src/`, the gate runs `make test` and `make integration`
and requires both to pass.
When it changes files under `packages/foo/` and `packages/bar/`, it runs
`scripts/lint-package.sh foo`, `scripts/lint-package.sh bar` and `make test`. When it changes
only files no entry matches (say, a top-level config file), it runs the `default` list. The
`integration` command reaches the network, so it states `unattended` explicitly. The
`build_output` list changes none of that; it tells the build-output cleanup that `target/`
is build output.
