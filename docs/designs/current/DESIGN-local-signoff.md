---
schema: design/v1
status: Current
problem: |
  The verification-map supervisor in shirabe runs a path-selected handful of
  commands in an agent's working tree under a workflow session, and koto's
  hosted checks live mostly as inline workflow steps under a floating compiler.
  Neither repository has a way to run, on a clean copy of a pushed commit merged
  with the default branch, the same scripts its hosted jobs run, nor a record of
  which hosted check each local command equals. Without that, a local result
  can't predict the hosted one, and a signoff status built on it would vouch for
  a different run.
decision: |
  shirabe gets a standalone bash runner, built on code extracted from the
  supervisor, that tests a pushed commit from a throwaway clone merged with the
  default branch under a clean-slate environment. shirabe's map declares
  coverage units as script invocations with a platform class, and a drift check
  holds workflows and map together by script path. The koto half of the plan,
  its equality layer and a signoff gate with a release guard, was not built.
rationale: |
  Declaring units as argument arrays makes equality a mechanical comparison, so
  the drift check and the runner read one declaration and nothing keeps a list
  of job names that the concurrent workflow consolidation could break. Bash on
  the supervisor's extracted code keeps about 7,000 lines of tests and the 3.2
  floor. Workflow edits stay mechanical and late.
upstream: docs/prds/PRD-local-signoff.md
user_visible_surface: true
decision_provenance: inline-resolved
---

# DESIGN: Local signoff

## Status

Current

## Implementation Record

The plan for this design had 18 issues; it was retired when the effort
closed and its outlines stay in the history of shirabe#2322. Issues 1 to 7
and 18 landed in shirabe as shirabe#2348 and
shirabe#2398: the extracted verification library, `scripts/local-ci.sh`, the
map's coverage sections, shirabe's entry scripts and the drift check. Two
later pull requests, outside the plan, put the runner's result to use in
shirabe's hosted CI. shirabe#2486 posts a status per passing unit when a
tested commit is pushed, and shirabe#2490 lets the static-checks and
build-and-test jobs skip the list entries those statuses sign off. The first
such statuses appeared on 2026-12-10.

Issues 8 to 17 were not pursued; the decision was made on 2026-12-10 from the
one-week impact report in
[docs/measurement/ci-throughput-impact/README.md](../../measurement/ci-throughput-impact/README.md)
(shirabe#2647). Issues 8 to 16 were koto's equality layer, shirabe's posting
support for the gate, and the signoff gate with its release guard in koto.
After the CI throughput work, koto's pull-request CI runs a median 11 jobs per
push (down from 33), finishes in a median 23 minutes, and waits a median 2
seconds for a runner. That leaves too little wait for the gate to cut to
justify the token, the drift rules and the release guard it adds. Issue 17,
running covered checks through the runner in `/work-on`'s verification state,
speeds the local loop rather than hosted CI, so it falls outside this effort.

The sections below describe what was built. The decisions and components for
koto's equality layer and the gate have been removed and are in the same
history.

## Context and Problem Statement

shirabe owns a verification map (`.claude/shirabe-extensions/verification-map.json`)
and a supervisor (`skills/work-on/scripts/run-verification.sh`, about 2,200
lines of bash with eight test suites). The supervisor reads the map from the
merge-base so a branch can't delete the check that would fail it, selects
commands by changed path, runs each in its own process group under a deadline,
and fails closed. koto consumes the same supervisor through its own map.

That machinery was built for a workflow's verification step, and four of its
properties stop it from answering "what would hosted CI say about this
commit":

- **Every mode needs a koto session** and several die without koto on the
  search path. There is no entry point a contributor can call from a plain
  checkout.
- **It runs in the working tree.** It ignores untracked files when checking
  for dirt, doesn't merge the default branch, and inherits the caller's
  environment, including the token, the real home directory and a
  group-writable file-creation mask. koto's green default branch gave 37 test
  failures from a clean clone under a scrubbed environment, from the mask and
  from the serial test runner `scripts/run-tests.sh` silently falls back to.
- **The maps are small and keyed on job names.** shirabe's map has 4 commands
  against about 80 hosted job definitions; koto's has 13 commands that fully
  reach about 5 of its 21 substitutable hosted checks. The one relation the
  map records between a command and a hosted job, the `hosted` field, runs the
  other way (a hosted job may stand in for a local command) and names the job
  by its display name, which the concurrent work on job count will change.
- **Much hosted logic has no script to call.** Twelve of koto's 21 checks and
  about ten shirabe jobs hold their logic in workflow YAML: dependency-tree
  bans, symbol bans on built binaries, a seven-times-repeated old-release
  install preamble, diff loops that call the validator, base selection, slice
  tables.

koto adds two more gaps. No file pins its Rust version: every job installs the
current stable, and the test runner and coverage tool versions exist only in
the workflow. And its one required check, the `validate` aggregator, accepts a
skipped or cancelled result for 24 of the 27 jobs it needs and doesn't list
`bash-sh-reproduction` at all, so any scheme that skips jobs has to rebuild
what "passed" means.

The requirements this design answers come from the PRD and fall into two
layers with a fixed order. The equality layer (R1 to R20) must merge first and
be useful alone: one standalone command that tests a pushed commit, from a
clean copy, merged with the default branch fetched from GitHub, with pinned
tools and a stated environment, calling the same entry scripts hosted jobs
call; a map that declares every coverage unit by script path with a platform
class (neutral, per-platform, linux-bound) and a reason; and a hosted drift
check that fails when workflows and map disagree. The gate (R21 to R33) was
for koto only and was to merge last. It wasn't built (see Implementation
Record), so this design covers the equality layer as shirabe built it.

The design also has to live beside a concurrent effort that is editing the
same workflow files to reduce job count and add run cancellation. Everything
here is therefore stated against what a job runs (a script path and its
arguments), and the changes that edit workflow files are kept few, small and
late.

## Decision Drivers

- **D1. Equality is the product.** Any shortcut that makes the local run
  differ from the hosted one (a different command line, an uninstrumented
  build, a tool at another version) defeats the feature. Where equality can't
  be had, the unit is reported as not covered, never as passed.
- **D2. Fail toward the full hosted run.** Every failure of the signoff path
  (no status, a late status, a read error, a wrong creator, a fork, an expired
  token) must leave every hosted job running and the required check resolving
  on real results.
- **D3. Identity by script path, not job name.** Job ids and display names
  will change under the concurrent consolidation work. A script path and its
  arguments won't.
- **D4. Few, small, late workflow edits.** Runner, toolchain pin, entry
  scripts, map and drift-check script must be buildable without touching a
  workflow file; the workflow edits that remain are grouped at the end of each
  layer.
- **D5. Reuse the supervisor's tested parts.** Selection, the merge-base map
  read, process-group deadlines and fail-closed verdicts already exist with
  about 7,000 lines of tests. Forking them doubles maintenance; rewriting them
  in another language discards the tests.
- **D6. The bash 3.2 floor.** shirabe scripts run on macOS's system bash, and
  the runner must run on the maintainer's Mac.
- **D7. Maintainer-only settings stay with the maintainer.** No script or
  workflow here applies a ruleset, branch-protection, approval or token
  change.
- **D8. The existing verification step keeps working.** The `/work-on`
  verification state, its map schema (`shirabe-verification-map/v1`) and the
  `hosted` field's meaning are in use in three repositories.
- **D9. One workstation, many agents.** Several worktrees may run the local
  suite at once; a cold koto build costs about 86 seconds and 19 GB.

## Considered Options

### Decision 1: Runner form and distribution

Resolved inline.

The runner must be one standalone command with no workflow session and no
token (R1), run on Linux and macOS (R9, R36), and reuse what the supervisor
already does well (D5).

Key assumptions:

- The supervisor's map loading, selection and bounded process-group execution
  can move into a sourced library without changing the supervisor's behaviour;
  its eight test suites are the check. A function that turns out to be tangled
  with session state stays where it is and the runner gets its own.
- shirabe stays a public repository that can be fetched anonymously at a
  commit id.

#### Chosen: A new bash entry point that sources code extracted from the supervisor

shirabe gains `scripts/local-ci.sh`, a foreground command with no session. The
supervisor's map parsing, selection and deadline-bounded execution move into a
library both `run-verification.sh` and `local-ci.sh` source.

Bash keeps the tested behaviour and the 3.2 floor, and a shared library avoids
a fork. A separate entry point leaves the supervisor's session-bound modes
untouched, so the existing verification step can't regress through a new flag
(D8).

#### Alternatives Considered

**A sessionless mode inside `run-verification.sh`**: add a `--standalone` flag
to the supervisor. Rejected because every existing mode assumes a session
directory, a detached supervisor process and result reuse; threading "no
session" through them risks the existing step for a use that shares only the
middle of the pipeline.

**A subcommand of the `shirabe` binary**: typed and unit-testable. Rejected
because it rewrites selection and process control that already have about
7,000 lines of shell tests (D5), and the units it runs are shell scripts under
a bash floor either way.

### Decision 2: Coverage declarations and the drift check

Resolved inline.

Each repository must declare every coverage unit by script path and arguments
with a class and reason (R14), mark units whose result depends on more than
the tree (R15), account for every hosted job with no unit (R16), and pin the
tools units need (R5, R20). A hosted check must fail when workflows and
declarations disagree, matching on script paths and never job names (R19, D3).
The existing map is read by installed supervisors in three repositories.

Key assumptions:

- Installed supervisors ignore unknown top-level map fields, as the schema
  document says for `build_output`. A schema test pins this.
- Every hosted check step can be reduced to one invocation of a repository
  script, and so can setup that hosted needs and a workstation doesn't.

#### Chosen: New sections in the existing map under the same schema string, and a YAML-walking drift check with a single-invocation rule

`verification-map.json` gains four top-level sections the existing supervisor
ignores: `coverage`, `hosted_only`, `tools` and `local_ci`. `commands`,
`entries`, `default`, `always_required` and the `hosted` field are untouched
(R12). The drift check, `scripts/check-ci-coverage.sh` in shirabe, parses every
workflow with a pull-request trigger using the checksum-pinned yq the existing
YAML-walking checks use. In a job no `hosted_only` entry matches, every `run:`
step must be a single command whose first word is a repository script, and
that command must equal a unit's `run` or an entry in the map's setup list.
The check then verifies the reverse direction, each unit's class against the
job's runner platforms, each unit's `paths` against the workflow's path
filter, and the reasons.

A sibling section keeps coverage units apart from the workflow verification
step's commands, so that step keeps its selection and tests while the map
stays one file read from one place. Keeping the schema string means installed
supervisors keep parsing the file. The single-invocation rule turns "no inline
check logic" (R13) and "same command line" (R7) into one comparison of
argument arrays, which is what lets a renamed job pass and an edited command
fail.

#### Alternatives Considered

**Reuse the `hosted` field**: add class and reason to it. Rejected because it
records the opposite relation and is keyed on job display names, which the
consolidation work will change (D3).

**Bump the schema to v2**: make the new sections first-class. Rejected because
installed supervisors refuse an unknown schema string, which would break the
verification step of runs in flight in three repositories (D8).

**A separate coverage file**: for example a file beside the workflows. Viable;
rejected because the runner would read two files from the default-branch side
and "the map" would mean two things.

**Infer units from the workflows**: have the runner parse workflow YAML and
run whatever the jobs run. Rejected because a pull request could then drop a
check by editing the workflow, and class and reason would have nowhere to
live.

### Decision 3: Clean copy, environment and workstation capacity

Resolved inline.

The runner must test the committed content of one commit merged with the
default branch's current head from GitHub (R3, R4), in an environment that
doesn't inherit the caller's (R6), without changing the host (R11), and
without several worktrees exhausting one workstation (R34, D9). A no-hardlink
local clone takes about 0.1 seconds. `git merge-tree --write-tree` with
`git commit-tree` reproduces the merge commit a hosted pull-request run checks
out. `git archive` can't be used because several checks read repository
metadata. macOS has no `flock` command.

Key assumptions:

- Hosted runners use a file-creation mask of 022 and set `CI=true`. No covered
  unit needs `GITHUB_ACTIONS`; a unit that does declares it in its `env`.
- The toolchain manager can be used from its real location while a unit's home
  directory is a throwaway.

#### Chosen: A throwaway local clone with a synthetic merge commit, a clean-slate environment, and directory-based slots

The runner clones the invoking repository into a run directory under the
user's cache directory, fetches the default branch from the GitHub URL (never
from the source clone), builds the merge tree, creates a merge commit whose
first parent is the default-branch head and whose second is the tested commit,
and checks it out detached. Each unit starts through `env -i` with a fixed set
and a mask of 022, and the report prints the set. Concurrency is bounded by
slot directories under the user's state directory, created atomically, one by
default; a run that finds every slot held by a live process waits up to
`--wait-secs` and then exits with the capacity code. Free disk is compared
with the map's threshold before cloning. A shared build directory is opt-in
and named in the report.

A plain clone works under any hook setup, leaves nothing registered in the
source repository when a run is killed, and costs a tenth of a second.
Fetching the default branch from GitHub is what makes the merge equal the
hosted one. A clean-slate environment with a printed set is the only "stated
environment" a reader can check. Directory creation is atomic on both
platforms; one slot by default makes a shared build directory safe and keeps
timing-sensitive tests honest.

#### Alternatives Considered

**A linked git worktree**: no object copy at all. Rejected because a killed
run leaves a worktree registered in the contributor's repository, hooks and
workspace tooling treat worktrees specially, and the saving over a 0.1 second
clone is nil.

**A `git archive` export**: the smallest copy. Rejected because checks read
history and the merge parents.

**A deny-list over the caller's environment**: remove known-bad variables.
Rejected because the 37-failure result came from facts nobody had listed; only
an allow-list is checkable (D1).

**koto's host suite pool as the queue**: an existing cross-worktree queue.
Rejected because it ties a standalone command to koto sessions and isn't
configured on the workstation.

**An unconditional shared build directory**: the fastest. Rejected as the
default because stale output from another toolchain or branch could change a
result; it stays an opt-in whose use is recorded.

## Decision Outcome

**Chosen: a standalone runner in shirabe, coverage declared in the map by script path, and a drift check**

### Summary

shirabe gets a command, `scripts/local-ci.sh`, that a contributor runs from a
checkout of shirabe. It resolves the pushed head of a ref from the
remote, clones that commit into a throwaway directory, merges it with the
default branch fetched from GitHub the way a hosted pull-request run does, and
runs every coverage unit the map declares for the change, each through `env -i`
with a printed variable set, a mask of 022, a throwaway home, and tool
versions checked against the map before the unit starts. A unit is an argument
array naming an entry script; the hosted workflow step runs the same array.
The runner prints one line per unit (passed, failed, not run, or not covered
on this platform) and exits non-zero if anything failed or could not be run.
It needs no session and no token, takes one machine-wide slot by default, and
checks free disk before cloning.

The map grows four sections. `coverage` lists units with a platform class and
a reason; `hosted_only` accounts for every hosted job without a unit, with a
reason from a fixed list; `tools` pins tool versions; `local_ci` holds
environment additions and the disk threshold. A drift check walks the
workflows and fails when a covered job runs anything but single invocations of
declared scripts, when a unit names a script no job runs, or when a class
disagrees with the job's platforms.

### Rationale

The pieces hold each other up. Declaring units as argument arrays is what
makes the drift check a mechanical comparison, and the drift check is what
lets the runner claim equality without a person re-reading workflows. Nothing
keeps a list of job names. Everything that edits a workflow file is a
mechanical change that can land after the concurrent rewrite: swap a step for
a script call.

The accepted costs are a cold build on every default local run and a refactor
of the supervisor before any new behaviour.

## Solution Architecture

### Overview

shirabe holds the runner, the reader and the drift check, plus its own entry
scripts and declarations. Workflow files change only to call scripts.

### Components

| Path | Role |
|---|---|
| `skills/work-on/scripts/verification-lib.sh` | Extracted from the supervisor: map loading and validation, path selection, running one argument array in its own process group under a deadline. Sourced by `run-verification.sh` and the runner. |
| `scripts/local-ci.sh` | The runner's entry point. |
| `scripts/local-ci/tree.sh` | Resolve the ref, clone, fetch the default branch from GitHub, build and check out the merge commit. |
| `scripts/local-ci/env.sh` | Build the `env -i` argument list and print it. |
| `scripts/local-ci/slots.sh` | Slot directories, stale-slot reclaim, the disk check, cleanup traps. |
| `scripts/local-ci/tools.sh` | Compare each tool a unit needs with the map's pin. |
| `scripts/ci-coverage-lib.sh` | The reader: workflows plus map in, a table of jobs, their steps, platforms, conditions and matched units out. |
| `scripts/check-ci-coverage.sh` | The drift check, with fixtures under `scripts/check-ci-coverage/`. |
| `scripts/ci/*.sh` | Entry scripts for the shirabe checks that are inline today. |
| `.claude/shirabe-extensions/verification-map.json` | The new sections for shirabe's units. |
| `docs/guides/local-ci.md` | How to run it, the environment, exit codes, limits and defaults. |

### Key Interfaces

**The runner's command line**

```
scripts/local-ci.sh [--ref <branch>] [--commit <id> --unpushed]
                    [--unit <id>]... [--list]
                    [--shared-build <dir>] [--wait-secs <n>]
```

With no arguments it tests the pushed head of the current branch and refuses
(code 11) when the local head differs from it. `--ref` names another branch on
the remote; the runner
then tests that branch's remote head and makes no comparison with the local
head. `--commit --unpushed` tests a local commit. `--unit` restricts the run
to named units. `--list` prints the selected units, their classes and whether
this platform covers them, and runs nothing. The runner refuses as root and
never calls `sudo`.

Exit codes, each with a message naming the cause. The `--post` option and the
codes this design gave it were never built; codes 16 and 17 now mean a changed
unit definition and a drift-check finding, and `docs/guides/local-ci.md` holds
the current list.

| Code | Meaning |
|---|---|
| 0 | Every selected unit passed or is not covered on this platform |
| 1 | A unit failed |
| 2 | Usage error, or no usable map |
| 10 | The branch has no pushed head |
| 11 | The local head differs from the pushed head |
| 12 | The commit conflicts with the default branch |
| 13 | A unit was not run (a pinned tool is missing or at another version, or a container unit has no runtime) |
| 14 | No slot became free within the wait |
| 15 | Free disk is below the threshold |

**Map sections**

```json
{
  "coverage": [
    {"id": "fmt",
     "run": ["scripts/ci/fmt.sh"],
     "class": "neutral",
     "reason": "Compares source text with the pinned formatter's output; no compiled or OS-specific input.",
     "tools": ["rustfmt"]},
    {"id": "tests",
     "run": ["scripts/ci/tests.sh"],
     "class": "linux-bound",
     "reason": "Compiled suite with platform-conditional code and /proc reads.",
     "tools": ["cargo-nextest", "cargo-llvm-cov"],
     "timeout_secs": 3600},
    {"id": "audit",
     "run": ["scripts/ci/audit.sh"],
     "class": "neutral",
     "reason": "Compares the lockfile with an advisory database.",
     "tree_only": false}
  ],
  "hosted_only": [
    {"match": {"run": ["scripts/ci/retention-cost.sh"]}, "reason": "runner-timing"},
    {"match": {"uses": "tsukumogami/shirabe/.github/workflows/pr-body.yml"}, "reason": "pr-state"},
    {"match": {"workflow": ".github/workflows/validate.yml", "job": "validate"}, "reason": "required-check"}
  ],
  "tools": {
    "rustc": {"version": "<pinned>", "probe": ["rustc", "--version"]},
    "cargo-nextest": {"version": "0.9.150", "probe": ["cargo", "nextest", "--version"],
                      "sha256": "<digest of the downloaded archive>"}
  },
  "local_ci": {
    "repository": "tsukumogami/shirabe",
    "min_free_gb": 25,
    "setup": [["scripts/ci/install-tools.sh"]]
  }
}
```

The runner reads `local_ci.repository` from the invoking checkout only to
find the default branch. Once that branch is fetched it reads the whole
`local_ci` section, `tools` and the existing units from the default-branch
side, and stops with code 2 if the repository named there differs. `env`
entries may not set a reserved name (`PATH`, `HOME`, `TMPDIR`, `BASH_ENV`,
`ENV`, or any name starting with `LD_` or `DYLD_`). A tool that an install
script downloads carries a checksum, and the install script fails without a
match.

A unit's `class` is one of `neutral`, `per-platform`, `linux-bound`; absent
means `linux-bound`. `tree_only` defaults to true. `paths` mirrors the hosted
workflow's path filter and is absent when the workflow has none. `sliced_by`
names an environment variable hosted jobs use to split one unit across several
jobs; the runner runs the unit whole. `container` names an image by digest for
a unit that needs root; the runner starts that unit in a disposable container
with the run directory mounted, with fixed flags (not privileged, no runtime
socket mounted, removed on exit), and reports it as not run when no container
runtime is present. The hosted job for such a unit runs the same script in the
same image, so neither side needs `sudo`. `local_ci.repository` names the repository whose default
branch the runner merges with. The fixed reasons for `hosted_only` are
`pr-state`, `secret`, `write-token`, `runner-timing`, `clean-install` and
`required-check` (R16).

**The environment a unit sees**

`CI=true`; `HOME`, `TMPDIR`, `XDG_CONFIG_HOME` and `GH_CONFIG_DIR` inside the
run directory; `PATH` built from the
system directories plus the toolchain directories resolved before the
environment is cleared; the toolchain manager's home variables; `LANG` and
`LC_ALL` set to `C.UTF-8`; `TERM=dumb`; then `local_ci.env`, then the unit's
`env`. Nothing else, and no token. The mask is 022. The report's first lines
print the set (R6).

**The report and the record**

One line per unit: id, class, outcome, duration, and the reason for a not-run
or not-covered outcome. Then the tested commit id, the default-branch commit
id, the platform, the runner commit, whether a shared build directory was
used, and the total wall time (R4, R10, R34). The same data is written as JSON
under the user's state directory, one file per run.

**The drift check's rules**

For each workflow with a pull-request trigger and each job in it:

1. A job matched by a `hosted_only` entry is accounted for and not examined
   further.
2. In any other job, every `run:` step is one command whose first word is a
   repository script, equal to a unit's `run` or to a `local_ci.setup` entry.
   Anything else, including a multi-line step, fails naming the job and step
   (R13, R19 items 1 and 5).
3. Every unit's `run` appears in at least one job (R19 item 2).
4. A job with a macOS runner runs only `per-platform` units, and a
   `per-platform` unit has a job on each platform (item 3).
5. A `neutral` unit has a non-empty reason, and a `hosted_only` reason is on
   the fixed list (item 4).
6. A unit's `paths` equals the workflow's pull-request path filter.

The check's own workflow triggers on changes to any workflow file, the map and
any script a unit or setup entry names.

### Data Flow

1. The contributor pushes a branch and runs `scripts/local-ci.sh`.
2. The runner checks the disk threshold, takes a slot, and resolves the pushed
   head with a remote read. It stops with code 10 or 11 if there is none or
   the local head differs.
3. It clones, fetches the default branch from GitHub, builds the merge commit
   and checks it out. It reads the map from the default-branch side and adds
   units the change itself adds (R8).
4. It selects units by the change's paths, sorts out which this platform
   covers, checks tools, and runs each unit under the stated environment.
5. It prints the report, writes the record, removes the run directory, and
   releases the slot.

### Workstation capacity

One slot per machine by default, a bounded wait, a disk threshold checked
before cloning, cleanup on exit and interrupt, and reclaim of a dead run's slot
and directory at the next start (R34). A shared build directory is opt-in and
recorded. A run that can't get capacity exits with code 14 or 15.

## Implementation Approach

The order is fixed by R35 and by D4: everything that doesn't edit a workflow
file comes first, and the workflow edits are grouped. Phases 1 and 2 touch no
workflow file. Phase 3 holds every workflow edit.

### Phase 1: The runner and the declarations (shirabe, no workflow edits)

Extract `verification-lib.sh` from the supervisor with its tests unchanged.
Build the runner on it: tree preparation, environment, slots, tool checks,
report and record. Add the map sections to the schema document and a schema
test that an installed supervisor ignores them. Build the reader and the drift
check with fixtures for rules 1 to 6. The runner is usable at the end of this
phase against any repository whose map declares units.

Deliverables:
- `skills/work-on/scripts/verification-lib.sh`, `scripts/local-ci.sh`,
  `scripts/local-ci/{tree,env,slots,tools}.sh` and their tests
- `scripts/ci-coverage-lib.sh`, `scripts/check-ci-coverage.sh`, fixtures
- `skills/work-on/references/verification-map.md` updated
- `docs/guides/local-ci.md`

### Phase 2: Entry scripts and coverage (no workflow edits)

Write entry scripts for the checks that are inline today and declare every
unit and hosted-only job in the map. At the end of this phase the runner runs
every unit locally, and the drift check, run by hand, reports exactly the
workflow steps that don't yet call the scripts.

Deliverables:
- `scripts/ci/*.sh`, map sections

### Phase 3: Workflow edits for the equality layer

One change: the affected jobs call their entry scripts, and a workflow runs
the drift check. The change carries the evidence R1 to R20 ask for: a real
runner run that passes on a commit whose hosted run is green, and one that
fails on a deliberately broken commit on the unit whose hosted job fails.

Deliverables:
- edits to the workflows with inline logic, and the drift check's workflow

## Security Considerations

### Running a commit's scripts locally

The runner executes the tested commit's scripts as the invoking user, with
network access. The clean environment keeps results reproducible and keeps
credentials out of a unit's variables, with `gh`'s and the desktop's
configuration directories pointed into the throwaway home. It isn't a
sandbox. A unit runs as the same user, so it can read files in the real home
directory by absolute path, the `gh` credential store among them, and it can
write to the toolchain manager's directories, where a planted binary would
outlive the run. The caller's credentials are therefore only as safe as the
commits the runner is pointed at, and the guide says to run it on your own
commits and on commits whose scripts you have read. The clone is made with hooks and templates
disabled and without submodules. After each unit the runner kills the unit's
process group; a process that deliberately leaves the group is outside that
guarantee. The runner
refuses to run as root and never calls `sudo`. A unit that needs root, such as
the shell reproduction check, declares a container image by digest and the
runner starts it in a disposable container; without a container runtime the
unit is reported as not run. The default branch is fetched over HTTPS from the
repository the map names, never from the source clone and never from a fork's
remote.

### Data the runner reads, writes and publishes

Units see an allow-listed environment and no token. The runner never reads the
token; `gh` holds it. Records and reports are written mode 0600 in a 0700
directory and hold commit ids, variable names, outcomes and durations, not
unit output. Printed URLs have any embedded credentials removed.

### Workstation state

Slots, caches and run directories live under per-user paths created 0700, are
refused if owned by another user or reached through a symbolic link, and never
fall back to a shared temporary directory. A slot records a process id and
start time, and stale-run cleanup deletes only a path under the runner's own
runs directory that holds the runner's marker file.

### Residual risks accepted

- Units have network access on the workstation, can read the real home
  directory including the caller's credentials, and can write to the
  toolchain directories. Running only commits whose scripts you trust is the
  control; the clean environment doesn't close the path.

## Consequences

### Positive

- A contributor can learn the hosted verdict for a commit from one command,
  with no session, token or setting.
- Equality is checked by a machine. A hosted job that starts running
  something the map doesn't declare fails the drift check on the pull request
  that introduces it, by script path, whatever the job is called.
- The hosted workflows lose their inline shell, so every check can be run and
  debugged by hand.

### Negative

- The supervisor is refactored before any new behaviour exists, and a slip
  there would affect the verification step in three repositories.
- shirabe's map grows from about 20 lines to several hundred, and every new
  hosted check needs a map entry in the same pull request.

### Mitigations

- Refactor risk: the extraction lands alone, with the supervisor's eight test
  suites unchanged and passing as its acceptance.
- Map size and upkeep: the drift check names the missing entry, and `--list`
  shows what a change will run.
