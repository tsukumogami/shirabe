---
schema: design/v1
status: Planned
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
  default branch under a clean-slate environment; koto uses it at a pinned
  commit. Each repository's map declares coverage units as script invocations
  with a platform class, and a drift check holds workflows and map together by
  script path. In koto only, the runner posts per-platform signoff statuses
  through the GitHub API, a deciding job turns them into two outputs behind a
  repository variable, coverable jobs skip on fixed class conditions, a scripted
  required check justifies every skip from the map, and a guard keeps releases
  off commits without a successful full run.
rationale: |
  Declaring units as argument arrays makes equality a mechanical comparison, so
  the drift check, the runner and the gate all read one declaration and nothing
  keeps a list of job names that the concurrent workflow consolidation could
  break. Bash on the supervisor's extracted code keeps about 7,000 lines of
  tests and the 3.2 floor. The gate keeps the paths that can grant a skip short
  (an event check, a variable no pull request can set, a status read) and puts
  the parser only where an error rejects a skip, so every failure falls toward
  the full hosted run. Workflow edits stay mechanical and late.
upstream: docs/prds/PRD-local-signoff.md
user_visible_surface: true
decision_provenance: inline-resolved
---

# DESIGN: Local signoff

## Status

Planned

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
check that fails when workflows and map disagree. The gate (R21 to R33) is for
koto only and merges last: per-platform `signoff/linux` and `signoff/macos`
statuses posted by the runner, a hosted job that decides whether a signoff is
valid, skip rules by platform class, one required check that is a GitHub
Actions job, dormancy until the maintainer acts, and answers to four risks
(a late signoff, a single shared account, a first full hosted run that happens
after merge, and workstation capacity).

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
  change, and the gate must change nothing until the maintainer acts.
- **D8. The existing verification step keeps working.** The `/work-on`
  verification state, its map schema (`shirabe-verification-map/v1`) and the
  `hosted` field's meaning are in use in three repositories.
- **D8a. One local run, not two (R12a, added after the runner's first pull
  request).** A separate runner beside an unchanged verification step makes a
  contributor who wants a signoff run the same checks twice, which moves the
  wait from hosted runners to the workstation. So the runner has to become
  the verification step's own way of running covered checks, in the test,
  then promote, then post order this design already uses: the workflow pushes
  the commit to a staging ref, verification runs once through the runner on
  the clean merged copy, and on a pass the commit is promoted and the signoff
  posted. This design does not yet say how the verification state calls the
  runner, how its result file maps onto the supervisor's verdict, or how it
  meets the rule that skips local verification when hosted twins cover a
  change; that decision is made, and this section replaced, before the issue
  that wires it in starts. It lands after coverage in a repository is
  complete, since the swap is safe only when the units include everything
  verification selects today.
- **D8b. Run by the workflow engine, surfaced only on failure (R12b).** The
  staging push, the runner call, the promotion and the post are actions and
  gates of the verification state that the engine runs itself, the way it
  starts and judges the supervisor today; none is an instruction an agent
  follows. A pass routes onward with nothing added to the agent's context. A
  failure routes to the state that already takes a verification failure,
  carrying the unit, its output or the refusal's reason. Because the workflow
  is then the only path that posts, a signoff cannot exist for a commit whose
  run did not happen, which is the answer to an agent posting without
  running.
- **D9. One workstation, many agents.** Several worktrees may run the local
  suite at once; a cold koto build costs about 86 seconds and 19 GB.

## Considered Options

### Decision 1: Runner form and distribution

Resolved inline.

The runner must be one standalone command with no workflow session and no
token (R1), run on Linux and macOS (R9, R36), reuse what the supervisor already
does well (D5), and be usable from koto although its code lives in shirabe.

Key assumptions:

- The supervisor's map loading, selection and bounded process-group execution
  can move into a sourced library without changing the supervisor's behaviour;
  its eight test suites are the check. A function that turns out to be tangled
  with session state stays where it is and the runner gets its own.
- shirabe stays a public repository that can be fetched anonymously at a
  commit id.

#### Chosen: A new bash entry point that sources code extracted from the supervisor; koto pins a shirabe commit

shirabe gains `scripts/local-ci.sh`, a foreground command with no session. The
supervisor's map parsing, selection and deadline-bounded execution move into a
library both `run-verification.sh` and `local-ci.sh` source. koto gets a thin
wrapper, also `scripts/local-ci.sh`, that reads a pinned shirabe commit id from
koto's map, uses the shirabe checkout named by `SHIRABE_LOCAL_CI_ROOT` when its
head equals the pin, and otherwise fetches that commit from GitHub into a
per-user cache. koto's hosted drift check gets the same commit with a second
checkout step.

Bash keeps the tested behaviour and the 3.2 floor, and a shared library avoids
a fork. A separate entry point leaves the supervisor's session-bound modes
untouched, so the existing verification step can't regress through a new flag
(D8). A commit id is a self-verifying pin: the fetched tree has that id or the
fetch fails, and the local run and the hosted drift check use the same one.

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

**Requiring the installed shirabe plugin in koto**: use the plugin's copy of
the runner. Rejected because an outside contributor has no plugin, and the
installed version floats, so the local run and the hosted drift check could
use different runner versions (D1).

**Vendoring the runner into koto**: copy the scripts. Rejected because two
copies drift, which is the failure this feature exists to remove.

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

### Decision 4: How koto's hosted workflow decides and applies a signoff

Delegated to /decision.

Four coupled things had to be fixed together: where the set of jobs a signoff
covers is computed and how jobs skip; how the gate stays dormant until the
maintainer enables it (R29); what order the local run, the push and the post
take and what a late signoff does (R30); and how the one required check
treats skipped, cancelled and failed jobs (R26). The validity test (R24), the
contexts (R22) and the class rules (R25) were settled before the decision.

Four facts about GitHub shape the answer. A job-level `if:` can read `needs`
and `vars` but not the job's own id or its matrix. A job skipped by its own
condition and one skipped because a needed job failed both report `skipped`,
and a skipped job counts as passing for a required check, so only the
aggregator can tell a justified skip from an unjustified one. A decision made
by one job lives in its outputs for that attempt, and nothing wakes a run when
a status is posted later. No koto workflow triggers on a push to a branch that
has no pull request, so a commit can be on the remote without a hosted run
having started.

Five alternatives went through advocacy and cross-examination. All advocates
ended on the same switch, order and shape of required check; they split on the
skip signal.

Key assumptions:

- Moving a pull request's head branch to a commit that already exists in the
  repository starts a `synchronize` run. This follows from the event's
  definition and was not measured. If wrong, no run starts for the promoted
  head and the pull request visibly has no required check. The maintainer's
  procedure measures it on a real pull request.
- `!cancelled() && <expr>` lets a job run after a failed need, and an unset
  job output compares unequal to `'true'`. Both are documented and were not
  executed. If either is wrong a job skips that should have run, and the
  required check turns red because it accepts no skip the deciding job did
  not grant.
- Hosted jobs start a few seconds after their event, and the runner can post
  within seconds of the head matching. If the gap exceeds the wait, the
  signoff is late and the full run proceeds.

#### Chosen: A pure deciding job, class conditions, a variable switch, test-then-promote, and a scripted required check

*Deciding and skipping.* A new first job, `decide`, runs one entry script and
emits two outputs, `linux` and `macos`, each `true` or empty. An output is
`true` only when the event is a pull request, the switch is on, the author id
and head repository pass, the pull request changes none of the gate's own
paths, and that platform's signoff is valid under R24. Any error yields empty
outputs. Fork and non-maintainer pull requests are decided from the event with
no API call. The script never reads the map or the workflow to decide, so no
parser can grant a skip. Each job that runs a coverable unit gains
`needs: decide` and one of three fixed conditions chosen by the strictest
class of the units it runs. Jobs that never skip get neither line. No
condition names a job; the drift check compares each condition with the class
the map declares for the scripts the job runs.

*Dormancy.* One repository variable. One exact value turns the gate on; unset
or anything else leaves both outputs empty for every pull request, including
one with a valid signoff. Setting it is the last step of the maintainer's
procedure and unsetting it is the undo. No pull request can change it.

*Order.* Test, then promote, then post. The commit is first on the remote
under a ref that is not a pull request head: the branch before its pull
request opens, or a staging branch for a later commit. The runner tests it.
The commit then becomes the pull request head, which starts the hosted run,
and the runner waits for the head to match and posts in the same invocation.
`decide` covers the gap by re-reading statuses for a bounded window, 30
seconds by default and never more than 120, only with the switch on and only
for the maintainer's pull requests from the base repository. A signoff that
arrives after `decide` finished changes nothing in that attempt; it counts
only when the run is started again.

*The required check.* `validate` keeps `if: always()`, needs `decide` and
every other job, and hands the results to a fixture-tested entry script. It
passes only when `decide` succeeded and every job either succeeded or was
skipped with a justification: under a signoff, when every unit the job runs
has a class the reported platforms cover; or under a pre-existing condition on
a committed list whose predicate holds. A failure, a cancellation, an
unjustified skip, a failed `decide`, or an error while justifying a skip all
fail the check.

The order is forced by the constraints: the runner signs only a pushed commit
that is the pull request head, the wait is capped at 120 seconds, and a late
signoff may not cancel anything, so any order that pushes to the pull request
first delivers the signoff after the hosted run started, where it saves
nothing. The variable beats a committed flag because a pull request can't
change it, which matters when agents open pull requests as the maintainer's
account, and because turning the gate off doesn't require merging through a
gate that is misbehaving. Class conditions won the close call on what a wrong
skip takes: a condition a person wrote for too permissive a class and a reader
or map error that agrees with it, after the drift check has already compared
the two. The gate-paths rule exists because a local run can't prove that a
workflow or gate change works on hosted runners.

#### Alternatives Considered

**A derived skip list tested by each job's own id**: the deciding job reads
the map and the workflow and emits the ids of jobs that may skip. One source
of truth, and three of five advocates ended here. Rejected because a single
reader bug both grants and justifies a wrong skip, the deciding job then
depends on a YAML parser, and each condition must name its job, which a rename
breaks (D3).

**The map and a committed flag read from the default branch, with no wait**:
Rejected because its order never reaches the first hosted run, the flag can
only be turned off by a merge, and reading the base map doesn't stop a pull
request that edits the workflow.

**Hand-written conditions with an aggregator written in workflow YAML**: the
class conditions are kept. The YAML aggregator is rejected: about 29
hand-written lines keyed on job names, with no fixture tests.

**One matrix job driven by the map**: Rejected because it rewrites most of the
workflow while another effort edits it (D4), changes what runs for forks and
default-branch pushes while the gate is meant to be dormant, and lets a pull
request stop a unit by deleting it from the map.

**Push first, then have the runner restart the hosted run**: Rejected because
the restart must cancel a running run, which R30 forbids, a re-run after
completion saves nothing, and it needs an Actions write permission on a token
every agent shares.

**No switch**: Rejected because a valid signoff would skip jobs before the
maintainer's procedure is complete (R29).

**A pending status as a hint to wait**: it would spare unsigned pull requests
the wait. Rejected because the runner would post for runs that later fail,
against R23.

### Decision 5: Release protection

Resolved inline.

For a signed-off pull request the first full hosted run of the change is the
push to the default branch. koto's release workflow starts on any pushed
version tag and publishes without looking at that run. R32 requires that no
release publishes from a commit whose full hosted run on the default branch
has not concluded successfully.

Key assumptions:

- The release workflow's token can read check runs for the tagged commit.
- Version tags sit on default-branch commits, where the push run exists.

#### Chosen: A guard job at the head of koto's release workflow

The release workflow gains a first job that every build job needs. It runs an
entry script that requires the tagged commit to be reachable from the default
branch, lists the check runs on it, selects the required check's run reported
by GitHub Actions for a push event on that branch, waits a bounded time while
that run is in progress, and exits non-zero unless its conclusion is success. Publishing binaries is the one irreversible step, and
the guard sits in front of it whether the tag came from the release
preparation workflow or was pushed by hand. It costs nothing on the
pull-request path and edits the release workflow, not the pull-request
workflow the concurrent effort is changing (D4).

#### Alternatives Considered

**Check before the tag is created**: put the test in the release preparation
step. Rejected as the only control because a hand-pushed tag bypasses it, and
that step is a reusable workflow shirabe owns and other repositories use.

**One full hosted run before merge**: ignore signoffs once a pull request is
marked ready. Rejected because it puts the queue wait back on the merge path,
and the merged commit is still a new commit that only the push run tests.

**Notify on a red default branch**: Rejected because a notification doesn't
stop a release.

### Decision 6: How the runner posts the status

Resolved inline.

The signoff convention is a commit status named `signoff` or `signoff/<name>`,
and a small existing command-line extension, gh-signoff, posts it. That tool
refuses to post unless the working tree is clean and the head commit is
pushed, has a flag that skips both checks, never reads test output, and writes
a fixed description. R31 asks for a description and record a reader can
audit, and R23 lists refusals the runner must make itself.

#### Chosen: The runner posts through the GitHub API with `gh api`, keeping the convention's context names

The runner calls the commit-status endpoint through `gh api`, with context
`signoff/linux` or `signoff/macos`, state `success`, and a description of at
most 140 characters holding the runner version, platform, short commit ids of
the tested commit and the merged default-branch commit, the unit count and the
duration. `gh` holds the credential; the runner never reads it. Because the
context names follow the convention, tooling that reads signoff statuses still
shows them.

The tool's two checks look at the invoking checkout, which the runner doesn't
test, and the runner already makes stricter ones on the commit it did test.
Calling the API directly removes a pinned dependency whose only remaining
contribution would be the HTTP call, removes a force flag from the path, and
gives the description R31 needs.

#### Alternatives Considered

**Call gh-signoff, pinned to a release**: keeps a tested pushed-and-clean
check. Rejected because those checks apply to the wrong tree here, its
description can't carry the record, and its force flag would sit one argument
away from a post with no run behind it.

**A check run instead of a status**: richer output. Rejected because a check
run can only be created by a GitHub App, not by a user token.

### Decision 7: Unit setup, commands and pins that differ by platform, and suite lists

Resolved inline. Decided after the runner merged, from what the first coverage work and a read
of both repositories' workflows showed. The first version of the map assumed
one unit is one argument array that every platform runs, with nothing before
it. Four things break that assumption.

- A hosted job often does something before its check: builds the binary,
  installs a tool, installs an old release. A unit that runs alone has to do
  the same or it tests something else.
- Some checks run different commands on each platform. shirabe's bash 3.2
  floor runs `scripts/check-bash-floor.sh --backend system <suite>` on macOS,
  which stops on any machine whose system bash is not 3.2, and a different
  step on Linux.
- Tool pins are exact versions, and a macOS machine's versions differ from a
  Linux one's.
- koto's hosted jobs each run one script over a list file whose lines are the
  checks, so the workflow file alone does not say what a job runs.

#### Chosen: declare each of the four in the map, and have the drift check hold the hosted side to the declaration

*Setup.* A unit may carry `setup`, an array of argument arrays, each one a
direct invocation of a script in the repository. The runner runs them in order
in the unit's own clone, under the unit's environment, before the unit; a
setup command that fails leaves the unit not run, with the command named. The
drift check accepts a hosted step before a unit's step only when the steps
before it are exactly the unit's `setup`, in order, after the allowed
checkout and tool-setup actions; anything else before the unit is a finding.
`local_ci.setup`, reserved until now, is removed: setup belongs to a unit,
because two units in one repository rarely need the same preparation.

*Commands by platform.* A `per-platform` unit's `run` (and its `setup`) may be
an object with a `linux` and a `macos` key in place of one array. Each leg
runs its own array on its own platform, and the drift check matches each
hosted job to the array for that job's runner. A fourth class, `macos-bound`,
mirrors `linux-bound` for a check that exists only on macOS. A unit's class
must agree with the platforms its hosted jobs run on, as before, and a
matrix may carry a slice dimension when the unit declares `sliced_by`; a
runner written as one expression is read by evaluating it for the
pull-request event, and reported when it cannot be.

*Pins by platform.* A tool's `version` (and `probe`) may be an object with a
`linux` and a `macos` key. A unit is checked against the value for the
platform the run is on; a tool with no value for that platform leaves the
units that name it not run. The changed-definition comparison covers the
whole object.

*Suite lists.* `local_ci.suite_runners` declares each list runner a repository
uses: the script, the option that names a list file, the option that runs one
entry, and which field of a list line is the entry's name. Where a hosted step
is that script over a list file, the drift check reads the file and requires
one unit per entry whose `run` is the runner's single-entry invocation for
that entry; an entry with no unit, a unit naming an entry the list lacks, and
an unreadable line are findings. The reader holds no knowledge of any one
repository's runner.

#### Alternatives considered

- **Keep one array per unit and write a wrapper script per check that hides
  the platform difference and the setup.** Rejected: the wrapper becomes the
  check, the hosted job and the local run could then both call the wrapper and
  still differ inside it, and shirabe alone would gain dozens of files whose
  only content is a platform switch.
- **Run setup once per run from `local_ci.setup`.** Rejected: units run in
  separate fresh clones, so run-wide setup either repeats for every unit or
  leaks state between them, which the per-unit clone exists to prevent.
- **Have the drift check understand koto's list runner directly.** Rejected:
  it puts one repository's file format in shared code and breaks when that
  repository changes it; a declared runner form is checked like any other
  map field.

#### Consequences

The map grows three shapes (`setup`, per-platform objects, `suite_runners`)
and one class. Every one is validated in `scripts/local-ci/units.sh`, compared
when deciding whether a definition changed, and documented in the schema
reference. A unit with setup costs that setup on every run of the unit, since
nothing is shared between clones but the shared build directory.

## Decision Outcome

**Chosen: a standalone runner in shirabe, coverage declared in the map by script path, a drift check, and a koto gate built from a deciding job, class conditions and a scripted required check**

### Summary

shirabe gets a command, `scripts/local-ci.sh`, that a contributor runs from a
checkout of shirabe or koto. It resolves the pushed head of a ref from the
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
environment additions, the disk threshold and, in koto, the pinned shirabe
commit. A drift check walks the workflows and fails when a covered job runs
anything but single invocations of declared scripts, when a unit names a
script no job runs, or when a class disagrees with the job's platforms. koto
gets a toolchain file and entry scripts for the twelve checks that are inline
today, and its 21 substitutable checks become units.

The gate comes last and only in koto. The runner, asked to post, waits until
the commit it tested is the pull request's head and writes `signoff/linux` or
`signoff/macos` through the GitHub API. In the workflow a `decide` job turns
the event, a repository variable, a small committed configuration file and the
commit statuses into two outputs; coverable jobs skip on one of three fixed
conditions; and the `validate` job passes only when every job succeeded or was
skipped with a justification its script can derive. With the variable unset,
which is the state the gate merges in, `decide` emits nothing and every job
runs. A guard at the head of the release workflow refuses a tag whose commit
has no successful full run.

### Rationale

The pieces hold each other up. Declaring units as argument arrays is what
makes the drift check a mechanical comparison, and the drift check is what
lets the runner claim equality without a person re-reading workflows. The same
declarations give the gate its classes, so the hosted side never keeps a list
of job names: jobs carry a class condition, and the required check derives
what a skip may cover from the map through the reader the drift check uses.
Keeping the deciding script free of any parser, and putting the switch where
no pull request can reach it, means the paths that can grant a skip are short
and the paths that only reject one are the long ones. Everything that edits a
workflow file is a mechanical change that can land after the concurrent
rewrite: swap a step for a script call, add two lines to a job, shorten the
aggregator.

The accepted costs are a cold build on every default local run, a refactor of
the supervisor before any new behaviour, a few seconds of delay on koto's
coverable jobs, and a class that appears in both the map and the workflow.

## Solution Architecture

### Overview

Two repositories, three kinds of file. shirabe holds the runner, the reader
and the drift check, plus its own entry scripts and declarations. koto holds a
wrapper, its entry scripts and declarations, a toolchain file, and the gate's
scripts and configuration. Workflow files in both change only to call scripts
and, in koto, to carry the gate's conditions.

### Components

**In shirabe**

| Path | Role |
|---|---|
| `skills/work-on/scripts/verification-lib.sh` | Extracted from the supervisor: map loading and validation, path selection, running one argument array in its own process group under a deadline. Sourced by `run-verification.sh` and the runner. |
| `scripts/local-ci.sh` | The runner's entry point. |
| `scripts/local-ci/tree.sh` | Resolve the ref, clone, fetch the default branch from GitHub, build and check out the merge commit. |
| `scripts/local-ci/env.sh` | Build the `env -i` argument list and print it. |
| `scripts/local-ci/slots.sh` | Slot directories, stale-slot reclaim, the disk check, cleanup traps. |
| `scripts/local-ci/tools.sh` | Compare each tool a unit needs with the map's pin. |
| `scripts/local-ci/post.sh` | The status post, the wait for the pull request head, the local record. Built with the gate. |
| `scripts/ci-coverage-lib.sh` | The reader: workflows plus map in, a table of jobs, their steps, platforms, conditions and matched units out. |
| `scripts/check-ci-coverage.sh` | The drift check, with fixtures under `scripts/check-ci-coverage/`. |
| `scripts/ci/*.sh` | Entry scripts for the shirabe checks that are inline today. |
| `.claude/shirabe-extensions/verification-map.json` | The new sections for shirabe's units. |
| `docs/guides/local-ci.md` | How to run it, the environment, exit codes, limits and defaults. |

**In koto**

| Path | Role |
|---|---|
| `rust-toolchain.toml` | The pinned Rust version with the format and lint components. |
| `scripts/local-ci.sh` | Wrapper: find or fetch shirabe at the pinned commit and run its runner. |
| `scripts/ci/*.sh` | Twelve entry scripts, one per check whose logic is inline or mixed today, plus one install script for old releases that takes the version, installer commit and checksum as arguments and replaces the preamble seven jobs repeat. |
| `.claude/shirabe-extensions/verification-map.json` | 21 units, hosted-only entries, tool pins, the runner pin. |
| `.github/signoff-gate.json` | Gate configuration: maintainer account id, wait length, gate paths, the list of pre-existing skip conditions, and `dormant_must_succeed`, the jobs today's required check requires to succeed, used only while the gate is dormant. |
| `scripts/ci/signoff-decide.sh` | The deciding script, with fixtures. |
| `scripts/ci/required-check.sh` | The required-check script, with fixtures. |
| `scripts/ci/release-guard.sh` | The release guard, with fixtures. |
| `docs/guides/signoff-gate.md` | What a signoff attests, how to use it, and the maintainer's procedure. |

### Key Interfaces

**The runner's command line**

```
scripts/local-ci.sh [--ref <branch>] [--commit <id> --unpushed]
                    [--unit <id>]... [--list]
                    [--shared-build <dir>] [--wait-secs <n>]
                    [--post [--pr <number>] [--head-wait-secs <n>]]
```

With no arguments it tests the pushed head of the current branch and refuses
(code 11) when the local head differs from it. `--ref` names another branch on
the remote, which is how a commit on a staging branch is tested; the runner
then tests that branch's remote head and makes no comparison with the local
head. `--commit --unpushed` tests a local commit and can't be combined with
`--post`. `--unit` restricts the run to named units and also can't be combined
with `--post`: a post needs the full selection. `--list` prints the selected
units, their classes and whether this platform covers them, and runs nothing.

`--post` waits, after a green run, for the tested commit to be the head of a
pull request from the base repository: the one `--pr` names, or otherwise any
open pull request the commit-to-pull-request lookup returns for that commit.
`--head-wait-secs` bounds the wait and defaults to 600. The runner posts only
for a repository whose default-branch side of the merge holds the gate
configuration file, which koto gains with the gate and shirabe never has; a
pull request that adds the file doesn't enable posting for itself. The runner
refuses as root and never calls `sudo`.

Exit codes, each with a message naming the cause:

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
| 16 | The post was refused (R23) |
| 17 | The post failed at the API |
| 18 | The tested commit did not become a pull request head within the wait; nothing was posted |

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
    "repository": "tsukumogami/koto",
    "runner": {"repo": "tsukumogami/shirabe", "commit": "<40-hex id>"},
    "min_free_gb": 25,
    "env": {"KOTO_DECIDER": "off"},
    "setup": [["scripts/ci/install-tools.sh"]],
    "required_check": {"workflow": ".github/workflows/validate.yml", "job": "validate"}
  }
}
```

`required_check` is added with the gate, in Phase 4, not before: until the
required check lists every job and one job reports under its name, rule 7 of
the drift check would fail.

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
branch the runner merges with and, when posting, the repository the status is
written to. The fixed reasons for `hosted_only` are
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
under the user's state directory, one file per run, which is the local record
R31 asks for when the run posts.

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
7. Where `local_ci.required_check` is set, every job in that workflow is in
   the required check's `needs`, and exactly one job across the repository's
   pull-request workflows reports under the required check's name.
8. Where the gate configuration file exists, each job's `if:` and `needs` are
   exactly the fixed lines for the strictest class of the units it runs, and
   jobs that run only never-skip units have neither.

The check's own workflow triggers on changes to any workflow file, the map and
any script a unit or setup entry names. In koto it runs from the pinned
shirabe commit.

**The gate's conditions**

```yaml
# linux-bound units, and the Linux leg of a per-platform unit
needs: decide
if: ${{ !cancelled() && needs.decide.outputs.linux != 'true' }}

# neutral units
needs: decide
if: ${{ !cancelled() && needs.decide.outputs.linux != 'true' && needs.decide.outputs.macos != 'true' }}

# the macOS leg of a per-platform unit
needs: decide
if: ${{ !cancelled() && needs.decide.outputs.macos != 'true' }}
```

Units with `tree_only: false` and hosted-only jobs carry neither line (R25).

**The deciding script**

Inputs: the event payload, the event name, the variable's value, the gate
configuration file, and a read-only token for the status list. Outputs: `linux`
and `macos`. The job checks out the merge commit with its first parent and
runs the script and configuration as they are in that first parent, the
default-branch side, so a pull request's own edits to them take no part in its
decision; the required check does the same with its script, the configuration
and the map. In order: not a pull-request event, emit nothing. Variable not
the enabling value, emit nothing. Author id differs from the configured id or
head repository differs from the base, emit nothing. The pull request's diff
against the merge commit's first parent touches a gate path, emit nothing.
Otherwise read the status list for the head commit, 100 per page, and for each
platform context take the newest entry: `true` when its state is success and
its creator id is the configured id. Re-read every few seconds until a
platform is valid or the configured wait, at most 120 seconds, has passed.
Every decision and its reason go to the run summary, with the status's
creator, time and description (R24, R30, R31).

**The required-check script**

Inputs: the `needs` results as JSON, the event name, the draft flag, the two
outputs of `decide`, the workflow file, the map, the gate configuration. It
has two modes, chosen by the same `SIGNOFF_GATE` variable `decide` reads.

With the variable at any value other than `enabled`, the script applies the
rule koto's required check applies today, unchanged: the jobs today's check
requires to succeed (named in the gate configuration as `dormant_must_succeed`)
must succeed, no other job it reads today may have failed, and a job today's
check does not read is not judged. A skipped or cancelled job passes wherever
it passes today. Merging the gate therefore changes no result of the required
check (R29). This matters beyond the letter of R29: a separate effort is
adding cancellation of superseded runs to koto's workflows, so cancelled jobs
will become routine, and a dormant gate must not turn them red.

With the variable at `enabled`, the strict rule applies. It
fails if `decide` did not succeed. For each job: success passes; failure or
cancelled fails; skipped passes only when justified. A cancelled job in a
superseded run fails that run's check, which is on a commit that is no longer
the pull request's head and so gates nothing; a job cancelled by hand on the
head commit is settled by re-running it. A skip is justified under
a signoff when the reader finds that no unit the job runs is declared
`tree_only: false` and every one has a class the reported platforms cover, and under a pre-existing
condition when the job's `if:` text equals an entry on the configured list and
that entry's predicate holds for this event. Any error from the reader while a
skip needs justifying fails the check (R26, R27, R28).

### Data Flow

**A local run with nothing posted**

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

**A signed-off koto pull request**

1. The agent or maintainer pushes the commit to a branch that has no open
   pull request, or to a staging branch when the pull request already exists.
   No workflow starts.
2. `scripts/local-ci.sh --ref <that branch> --post` runs the units. All pass.
   The runner releases its slot and waits for the pull request's head to equal
   the tested commit.
3. The pull request is opened, or its branch is fast-forwarded to the tested
   commit. The hosted run starts. `decide` begins re-reading statuses.
4. The runner sees the head match, posts the status, writes the record, reads
   the run and job endpoints and reports whether `decide` had already
   finished.
5. `decide` finds the valid signoff and emits `linux=true`. Linux-bound and
   neutral jobs skip. The audit and the hosted-only jobs run.
6. `validate` justifies each skip from the map and passes.
7. After merge, the push to the default branch runs every job. A later release
   tag on that commit passes the guard only if that run succeeded.

### Answers to the four gate risks

These are requirements with a mechanism, not notes.

**The push-then-post race (R30).** The runner tests the commit before it
becomes a pull request head, so the post follows the start of the hosted run
by seconds, and `decide` re-reads for 30 seconds by default (120 at most, 0 to
read once), only for the maintainer's base-repository pull requests with the
switch on. If no valid signoff appears, `decide` emits nothing and the full
run proceeds. The decision is in job outputs, so a later status changes
nothing in that attempt and the required check resolves on real results.
Nothing automated restarts or cancels a run. A plain push to an open pull
request followed by a local run stays safe; it earns no skip on that run.

**One token, one account (R31).** The gate does not try to tell agents from
the maintainer, and the documentation says so in these terms: a signoff
attests that a holder of the maintainer's token reported a passed local run on
that platform for that commit, and nothing more. What the design adds is a
record on both sides (the run summary and the local JSON record), a runner
with no post-without-run flag, and two rules that limit what a mistaken or
misbehaving agent can gain: the switch is a repository variable no pull
request can set, and a pull request that touches the gate's own paths gets
the full hosted run whatever it carries.

**The first full run happens after merge (R32).** The push run on the default
branch always runs everything (R28), the required check on that run accepts
no skip, and the release guard refuses to publish from a commit whose push
run has not concluded successfully.

**Workstation capacity (R34).** One slot per machine by default, a bounded
wait, a disk threshold checked before cloning (25 GB for koto), cleanup on
exit and interrupt, and reclaim of a dead run's slot and directory at the
next start. A shared build directory is opt-in and recorded. A run that can't
get capacity posts nothing and exits with code 14 or 15.

### The maintainer's procedure

Nothing in this design applies these. They are written out here because the
exact changes are part of what the maintainer approves with the design;
`docs/guides/signoff-gate.md` in koto carries the same steps with a
verification and an undo for each (R33). In order:

1. **Token.** On the fine-grained token used locally, set repository
   permission "Commit statuses" to "Read and write" for tsukumogami/koto.
   Recommended instead: create a separate fine-grained token with only that
   permission on that repository and give it to the post step alone. This
   step comes before Phase 4 of the implementation; the others come after it.
   Verify with the probe post (Implementation Approach, Phase 4). Undo by
   setting it back to "Read-only".
2. **Duplicate check name.** Merge the change that renames the `validate` job
   in koto's documentation workflow, so one job reports under that name. This
   is a pull request, listed here because step 3 depends on it.
3. **Required check.** Create a repository ruleset on `refs/heads/main` with
   the rules `deletion`, `non_fast_forward` and `required_status_checks`
   requiring context `validate` with integration id 15368 (GitHub Actions),
   strict policy off, and organization admins as a bypass actor in
   pull-request mode. Then delete the classic branch protection. Verify by
   reading the ruleset back, by confirming an open pull request shows
   `validate` as required, and by posting a commit status named `validate` on
   a test pull request and seeing that the merge stays blocked. Undo by
   deleting the ruleset and restoring classic protection with the single
   required context `validate`.
4. **Fork-run approval.** In the repository's Actions settings, set approval
   for fork pull request workflows to "Require approval for all external
   contributors". Undo by setting it back to first-time contributors.
5. **Enable.** Set the repository variable `SIGNOFF_GATE` to `enabled`. Verify
   on a real pull request: promote a tested commit, see `decide` report the
   signoff and the covered jobs skip; then open an unsigned pull request and
   see every job run. Undo by deleting the variable.
6. **Recommended: version tags.** Add a tag ruleset that limits who may create
   version tags, which closes the ways around the release guard.

## Implementation Approach

The order is fixed by R35 and by D4: everything that doesn't edit a workflow
file comes first within each layer, and the workflow edits are grouped. Phases
1 and 2 touch no workflow file. Phase 3 holds every workflow edit of the
equality layer. Phase 4 touches none until its last step.

### Phase 1: The runner and the declarations (shirabe, no workflow edits)

Extract `verification-lib.sh` from the supervisor with its tests unchanged.
Build the runner on it: tree preparation, environment, slots, tool checks,
report and record. Add the map sections to the schema document and a schema
test that an installed supervisor ignores them. Build the reader and the drift
check with fixtures for rules 1 to 6; rules 7 and 8 belong to Phase 4. The runner is usable at the end of this
phase against any repository whose map declares units.

Deliverables:
- `skills/work-on/scripts/verification-lib.sh`, `scripts/local-ci.sh`,
  `scripts/local-ci/{tree,env,slots,tools}.sh` and their tests
- `scripts/ci-coverage-lib.sh`, `scripts/check-ci-coverage.sh`, fixtures
- `skills/work-on/references/verification-map.md` updated
- `docs/guides/local-ci.md`

### Phase 2: Entry scripts and coverage (both repositories, no workflow edits)

In shirabe, write entry scripts for the checks that are inline today and
declare every unit and hosted-only job in the map. In koto, write the twelve
entry scripts and the install script, the wrapper, the tool pins (the Rust version among them) and
the map with its 21 units, the hosted-only entries and the runner pin, without
`required_check`. At the end of this phase the runner
runs every unit locally in both repositories, and the drift check, run by
hand, reports exactly the workflow steps that don't yet call the scripts.

Deliverables:
- shirabe `scripts/ci/*.sh`, map sections
- koto `scripts/ci/*.sh`, `scripts/local-ci.sh`, map sections

### Phase 3: Workflow edits for the equality layer

One change per repository. In shirabe: the affected jobs call their entry
scripts, and a new workflow runs the drift check. In koto: jobs call their
entry scripts, `rust-toolchain.toml` lands, tool versions are read from the
map, and a job runs the drift check from the pinned shirabe commit. The
toolchain file lands here, not earlier, because once it exists the
minimum-toolchain job must name its own toolchain explicitly, which is a
workflow edit. A test holds the file's version equal to the map's `rustc`
pin, which Phase 2 already checks local runs against. Each change carries the evidence R1 to R20 ask for: a real
runner run that passes on a commit whose hosted run is green, one that fails
on a deliberately broken commit on the unit whose hosted job fails, and, in
koto, a clean-clone test run that no longer shows the 37 failures.

Deliverables:
- shirabe: edits to the workflows with inline logic, one new workflow
- koto: `rust-toolchain.toml`, edits to the pull-request workflows

### Phase 4: The gate (koto, plus the runner's post)

First the token check: `scripts/local-ci/post.sh` gets a probe mode that
posts a status under a context outside `signoff/` on a throwaway branch in
koto, reads it back without credentials, records the response, creator, commit
and time, and deletes the branch (R21). The probe needs step 1 of the
maintainer's procedure, the token permission, which is therefore asked of the
maintainer before this phase and not with the rest of the procedure. If the
post is refused, the phase stops there. Then, with no workflow edit: the post
and head-wait in the runner, the gate configuration, the deciding script, the
required-check script and the release guard, each with fixtures, and the
drift check's rules 7 and 8 with theirs. Then one change with every remaining
workflow edit: the `decide` job, the two lines on each coverable job, the
scripted `validate` with every job in its needs, the renamed documentation
job, the guard in the release workflow, and `required_check` in the map,
which turns rule 7 on. That change carries a real unsigned maintainer pull
request and a fork pull request (or the dry run R27 defines) showing every job
running. Last, the guide with the maintainer's procedure.

Deliverables:
- shirabe `scripts/local-ci/post.sh` and tests
- koto `.github/signoff-gate.json`, `scripts/ci/signoff-decide.sh`,
  `scripts/ci/required-check.sh`, `scripts/ci/release-guard.sh`, fixtures
- koto: one edit to the pull-request workflow, one to the documentation
  workflow, one to the release workflow
- koto `docs/guides/signoff-gate.md`

## Security Considerations

### What a signoff attests

A `signoff/<platform>` status says that someone holding the maintainer's token
reported a passed local run on that platform for that commit. It doesn't prove
the run happened. The runner has no flag to post without running, but anything
holding the token can call the status API directly, and the design doesn't try
to tell a coding agent from the maintainer. The controls that limit the damage
are all downstream of the claim: the push run on the default branch runs every
job and accepts no skip; the release guard refuses to publish from a commit
whose push run hasn't succeeded; the audit and every job with no skip
condition always run on the pull request; and a pull request that touches a
gate path gets the full hosted run whatever statuses it carries. The remaining
exposure is that a wrong claim can hide a failure on a pull request until the
push run. That is accepted, because the alternative is the full hosted wait on
every change.

### Running a commit's scripts locally

The runner executes the tested commit's scripts as the invoking user, with
network access. The clean environment keeps results reproducible and keeps
credentials out of a unit's variables, with `gh`'s and the desktop's
configuration directories pointed into the throwaway home. It isn't a
sandbox. A unit runs as the same user, so it can read files in the real home
directory by absolute path, the `gh` credential store among them, and it can
write to the toolchain manager's directories, where a planted binary would
outlive the run. The token that posts signoffs is therefore only as safe as
the commits the runner is pointed at. The guide says to run it on your own
commits and on commits whose scripts you have read, and the maintainer's
procedure recommends a separate fine-grained token, limited to commit-status
write on koto, for the post step. The clone is made with hooks and templates
disabled and without submodules. After each unit the runner kills the unit's
process group; a process that deliberately leaves the group is outside that
guarantee. The runner
refuses to run as root and never calls `sudo`. A unit that needs root, such as
the shell reproduction check, declares a container image by digest and the
runner starts it in a disposable container; without a container runtime the
unit is reported as not run. The default branch is fetched over HTTPS from the
repository the map names, never from the source clone and never from a fork's
remote.

### Fetching the shared runner

koto's wrapper fetches shirabe at the commit id in koto's map from a fixed
URL, checks that the fetched head equals the pin, and re-checks the per-user
cache on every run (owner, mode 0700, and a working tree whose content hashes
to the pinned commit's tree, ignored files and hooks included). `SHIRABE_LOCAL_CI_ROOT` is
honoured only for a clean checkout at the pin. Because GitHub resolves commit
ids across a fork network, the wrapper also requires the pin to be an ancestor
of shirabe's default branch. A pin change is a trust decision about every
shirabe change between the two commits and is reviewed with that diff. The
hosted drift check and required check use the same pin.

### Hosted jobs, permissions and untrusted input

The gate runs only on `pull_request` events. Fork pull requests get a
read-only token and no secrets, and their author id and head repository come
from the event with no API call, so a fork run gets no skip whatever the
switch says. Each new job sets its own
`permissions`: `decide` reads contents, pull requests and statuses; `validate`
reads contents; the release guard reads contents, checks and actions. None has
a write scope. Event fields reach scripts through environment variables, never
interpolated into shell lines. Author and repository are compared by numeric
id, and a missing head repository counts as a fork. The status description is
treated as data: length-limited, stripped of control characters, and never
echoed in a form that can emit workflow commands. The changed-file list comes
from `git diff --name-only --no-renames` against the merge commit's first
parent, and `decide` emits nothing if it can't get the whole list.

### What a pull request can change about its own gate

A pull request from the base repository supplies its own workflow file, so
the gate-paths rule defends against mistakes and script-only changes, not
against an author who edits the workflow. That is true of every `pull_request`
workflow. `decide` and the required check run the copies of their scripts,
configuration and map from the merge commit's first parent, so a pull request
can't alter them in the change that relies on them. The boundaries that hold
are the maintainer's review of workflow, map and gate-script diffs; approval
for all outside contributors on fork runs, so a fork's workflow change is read
before it runs; the push run on the default branch, which uses the merged
workflow and runs everything; and the ruleset that requires `validate` from
GitHub Actions by integration id, so a commit status named `validate` can't
satisfy it. The drift check asserts that exactly one job reports the required
name.

### Release protection and its limit

The release guard requires the tagged commit to be reachable from the default
branch, finds the push-event run for that commit on that branch, and reads the
required check's conclusion from it. A tag on a pull request head can't pass
on the strength of that pull request's skipped run. The guard lives in the
release workflow at the tagged commit, so a tag on a commit from before the
guard merged, or on a commit that edits the workflow, runs without it. It
protects against mistakes and hand-pushed tags on ordinary commits; a tag
ruleset limiting who may create version tags is the control against the rest,
and the maintainer's procedure recommends it. The guard fails closed: a
default-branch run that was cancelled or never started leaves the commit
unreleasable until that run is started again, and the guide says so.

### Data the runner reads, writes and publishes

Units see an allow-listed environment and no token. The runner never reads the
token; `gh` holds it. Records and reports are written mode 0600 in a 0700
directory and hold commit ids, variable names, outcomes and durations, not
unit output. Printed URLs have any embedded credentials removed. The status
description is public and has a fixed format holding only the runner version,
platform, short commit ids, unit count and duration.

### Workstation state

Slots, caches and run directories live under per-user paths created 0700, are
refused if owned by another user or reached through a symbolic link, and never
fall back to a shared temporary directory. A slot records a process id and
start time, and stale-run cleanup deletes only a path under the runner's own
runs directory that holds the runner's marker file.

### Residual risks accepted

These are for the maintainer to accept when approving the gate, not only to
read.

- A holder of the maintainer's token can assert a signoff without a run and
  can edit workflows in the same pull request. With one maintainer, no review
  rule can require a second person; the maintainer's own review and the push
  run are the controls.
- Units have network access on the workstation, can read the real home
  directory including the credential that posts signoffs, and can write to
  the toolchain directories. A dedicated minimal token for the post step
  narrows what a leak gives away; it doesn't close the path.
- A signoff has no age limit. It covers the merge with the default branch as
  it stood, so a conflict in meaning that arrives later fails the push run,
  not the pull request. A hosted run on a branch that isn't required to be up
  to date has the same exposure today.
- A tag on a commit that predates the guard, or one pushed by a token holder
  who also edits the workflow, bypasses the release guard unless a tag
  ruleset restricts who may create version tags.

## Consequences

### Positive

- A contributor in either repository can learn the hosted verdict for a commit
  from one command, with no session, token or setting, the day Phase 3 merges.
- Equality is checked by a machine. A hosted job that starts running
  something the map doesn't declare fails the drift check on the pull request
  that introduces it, by script path, whatever the job is called.
- koto compiles, formats and lints with one pinned toolchain everywhere, and
  its tests no longer pass or fail depending on which runner happens to be
  installed.
- The hosted workflows lose their inline shell, so every check can be run and
  debugged by hand.
- Once the gate is enabled, koto's required check stops accepting skipped and
  cancelled jobs for 24 of its 27 jobs, and covers the job it was missing.
  Until then it gives today's results.
- The gate adds no job-name list anywhere, so the concurrent consolidation can
  rename and merge jobs freely.

### Negative

- A default local run of koto is a cold build: about 86 seconds and 19 GB
  before the first test, and one run at a time per machine.
- The supervisor is refactored before any new behaviour exists, and a slip
  there would affect the verification step in three repositories.
- shirabe's map grows from about 20 lines to several hundred, and every new
  hosted check needs a map entry in the same pull request.
- A unit's class is written in two places in koto, the map and the job's
  condition.
- Every coverable koto job waits for `decide`: a few seconds always, and up to
  the configured wait on the maintainer's own unsigned pull requests once the
  gate is on.
- The required-check script carries two rules, today's and the strict one,
  and the dormant rule names three jobs in the gate configuration. That list
  has to follow a rename of those jobs until the gate is enabled; the drift
  check fails when a name on it matches no job.
- koto's hosted drift check and required check depend on fetching shirabe at
  a pinned commit, and the pin has to be bumped by hand.
- The signoff saves hosted time only when the commit is tested before it
  becomes the pull request head, which asks agents to push to a staging ref
  first.
- A pull request that touches a workflow, the map or a gate script never
  benefits from a signoff.
- Two assumptions about GitHub's behaviour (a `synchronize` run when a branch
  moves to an existing commit, and the `!cancelled()` condition form) are
  documented but unmeasured.

### Mitigations

- Cold builds: `--shared-build` for contributors who accept it, recorded in
  the report; the report's timings show whether a local run pays for a given
  change.
- Refactor risk: the extraction lands alone, with the supervisor's eight test
  suites unchanged and passing as its acceptance.
- Map size and upkeep: the drift check names the missing entry, and `--list`
  shows what a change will run.
- Class in two places: the drift check compares them on every pull request
  that touches either.
- The wait: 30 seconds by default, configurable down to zero, never applied
  to forks or other authors, and jobs that never skip don't depend on
  `decide`.
- Stricter required check: it applies only once the gate is enabled; a pull
  request whose jobs all ran passes as before, and the change is called out in
  the guide's enable step.
- The pin: a fetch that doesn't produce the pinned commit fails loudly, and a
  reader error can only reject a skip.
- Staging refs: the guide documents the order, the runner's `--ref` and
  `--post` make it one command, and the plain push-then-run order stays safe.
- Unmeasured assumptions: both fail toward a red or missing required check,
  never a wrong skip, and step 5 of the maintainer's procedure measures them
  on a real pull request before anyone relies on the gate.
