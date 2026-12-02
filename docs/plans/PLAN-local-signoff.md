---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: intent
split_rationale: |
  Hard Constraint. The work lands in two repositories in a forced order: koto
  pins a shirabe commit that must already be on shirabe's default branch, the
  equality layer must merge and work before any gate change (R35), and the
  runner's posting support in shirabe must land between koto's equality layer
  and koto's gate, so neither repository can be one pull request without a
  cycle in the merge order.
tracking_level: none
upstream: docs/designs/DESIGN-local-signoff.md
milestone: "Local signoff"
issue_count: 18
---

# PLAN: Local signoff

## Status

Active

## Scope Summary

A standalone local runner in shirabe that tests a pushed commit the way hosted
CI does, coverage declared by script path with platform classes and a drift
check in shirabe and koto, then a signoff gate with a release guard in koto
only. shirabe gets no gate and niwa gets no change.

## Decomposition Strategy

**Horizontal decomposition.** The design fixes a layer order and makes the
map's new sections the interface between layers, so each issue builds one
layer on the one before it.

The order follows three decisions the design made:

- **The runner is built on code extracted from the supervisor** (Decision 1),
  so Issue 1 is a refactor that changes nothing and lands before any new
  behaviour. The runner then arrives in two issues (the tested tree and
  selection, then the environment, tool pins and workstation bounds) because
  the second is where equality with hosted runs is won or lost and deserves
  its own review.
- **Coverage is declared in the map by script path and checked by a
  single-invocation rule** (Decision 2). That lets every entry script and
  every declaration land without touching a workflow file, and reduces the
  workflow change in each repository to swapping steps for script calls.
  Three issues edit files under `.github/workflows`, and each is the last
  code issue of its group: **Issue 7** (shirabe), **Issue 10** (koto) and
  **Issue 16** (koto). Another effort is editing the same workflow files, so
  these three are kept small, come late, and are rebased on the default
  branch's current workflow files immediately before they are marked ready.
  No other issue edits a workflow file.
- **The gate's order is test, then promote, then post, behind a token that
  must first be shown to work** (Decision 4 and R21). Issue 11 runs the token
  check before any gate change is built, and Issues 12 to 16 don't start if
  it is refused.

The work is five pull request groups. The equality layer is `shirabe/runner`
(Issues 1 to 5), `shirabe/coverage` (6 and 7) and `koto/equality` (8 to 10);
it is usable the day `shirabe/runner` merges and complete when the other two
do, with no status involved. The gate is `shirabe/gate-support` (11 to 13)
and `koto/gate` (14 to 16), and it merges dormant. Each repository has more
than one group because the landing order alternates between them: koto's
equality layer needs the runner on shirabe's default branch, and koto's gate
needs the runner's post, which must not exist before the equality layer has
merged in both repositories. Of the five groups, `shirabe/gate-support` is
the one that is thin alone (a posting command no hosted job reads yet); it is
separate only because the order requires it.

Nothing in any issue changes a ruleset, branch protection, a fork-approval
setting, a repository variable or a token. Those steps are the maintainer's,
written out in the design and in the guide Issue 16 delivers.

## Issue Outlines

### Issue 1: refactor(work-on): extract the supervisor's map and execution code into a shared library

**Repo**: tsukumogami/shirabe

**Group**: runner

**Goal**: Move map loading and validation, path selection and deadline-bounded process-group execution out of `skills/work-on/scripts/run-verification.sh` into a new `skills/work-on/scripts/verification-lib.sh` that the supervisor sources, with the supervisor's behaviour unchanged.

**Acceptance Criteria**:

- [ ] `skills/work-on/scripts/verification-lib.sh` exists and `run-verification.sh` sources it; the map-validation `jq` program (the one that requires `.schema == "shirabe-verification-map/v1"`) and the process-group execution code no longer appear in `run-verification.sh`. Check with `grep` on both files. (R12)
- [ ] These eight suites under `skills/work-on/scripts` pass with no edit to any of them, shown by an empty `git diff` for their paths and exit code 0 from each: `run-verification_test.sh`, `verification-plan_test.sh`, `verification-pool_test.sh`, `verification-deferral_test.sh`, `verification-hosted-coverage_test.sh`, `verification-stale-run_engine_test.sh`, `verification-route_test.sh`, `verification-map-schema_test.sh`. (R12)
- [ ] The map schema string is still `shirabe-verification-map/v1`: `git grep` finds no `shirabe-verification-map/v2`, and a map with any other schema string is still refused with the same message and exit code as before the change. (R12)
- [ ] A map whose existing `hosted` field names a job still lets that job stand in for a local command, and `verification-hosted-coverage_test.sh` passes unchanged to show it. (R12)
- [ ] Sourcing `verification-lib.sh` alone in a fresh `bash -c` shell, with no supervisor variables set, exits 0 and prints nothing to stdout or stderr. (R12)
- [ ] The library exposes a map loader that validates, a path selector and a function that runs one argument array in its own process group under a deadline, and a new test calls each by name from a script that sources only the library. (R12)
- [ ] A new test runs a command through the library's execution function that spawns a child and sleeps past a 1 second deadline: the function returns a nonzero timeout status within a few seconds and neither the command nor its child is still alive afterwards. (R12)
- [ ] The same execution function, given an argument array containing spaces and a shell metacharacter, runs it as exactly those arguments with no shell expansion, shown by a test that echoes its argument count. (R12)
- [ ] The library has no dependency on a work-on session directory, a `koto` call or a result file, shown by a test that sources it in an empty directory outside any git repository and loads and validates a map there. (R12)
- [ ] `verification-lib.sh` and the edited `run-verification.sh` pass `scripts/check-bash-floor.sh` (R36).
- [ ] The change set edits no file under `.github/workflows`.

**Dependencies**: None

### Issue 2: feat(local-ci): run declared units on a clean merged copy of a pushed commit

**Repo**: tsukumogami/shirabe

**Group**: runner

**Goal**: Deliver `scripts/local-ci.sh` and `scripts/local-ci/tree.sh`, a sessionless command that clones a pushed commit, merges it with the default branch fetched from GitHub, selects the declared coverage units, runs them, and reports one outcome per unit with the documented exit code. The runner sources `skills/work-on/scripts/verification-lib.sh`, the library Issue 1 extracted, and uses its functions without copying them: `verification_map_load` and `verification_map_validate` to read the map, `verification_map_select` for path selection, and `verification_exec` to run each unit's argument array in its own process group under a deadline (results in `VL_STATUS`, `VL_TIMED_OUT`, `VL_RUNAWAY` and `VL_DURATION_SECS`; return 124 on a timeout, 125 on a runaway), with `verification_exec_stop` in its signal trap.

**Acceptance Criteria**:

- [ ] In a fixture repository whose remote is a local bare repository and whose map declares two passing units, `scripts/local-ci.sh` with no arguments, no koto session and no token variable set exits 0 and prints one line per unit with outcome `passed`. Replacing one unit's script with `exit 1` makes the run exit 1 and print `failed` on that unit's line only. (R1)
- [ ] A unit whose class is `linux-bound` or `per-platform` on a macOS-simulated platform, and a `per-platform` macOS leg on Linux, is reported as not covered on this platform with a reason on its line and does not change the exit code; a fixture where every selected unit passes or is not covered exits 0. The platform is overridable in the test so both cases run on one host. (R1, R9)
- [ ] On a branch with no pushed head the runner exits 10 before running any unit; on a branch whose local head differs from the pushed head it exits 11 before running any unit. Each message names the cause, and `--commit <id> --unpushed` on the same branch runs and prints a report line stating the commit is unpushed. (R2)
- [ ] `--ref <branch>` tests that remote branch's head and makes no comparison with the local head: with the local branch checked out at a different commit, the report shows the remote head's id and the exit is not 11. (R2)
- [ ] With an uncommitted edit that breaks a unit and an untracked file in the invoking checkout, the result for the pushed head is the same as in a clean checkout, and the unit runs from a different directory than the invoking checkout. (R3)
- [ ] The report prints the tested commit id and the default-branch commit id, and the second equals the head of the default branch in the fixture remote at run time (the fixture advances the remote between two runs and the second report shows the new id). The default branch is fetched from the repository URL the map names, not from the source clone. (R4)
- [ ] A fixture commit that conflicts with the default branch makes the runner exit 12 with a message naming the conflict, and no unit runs. A fixture commit that merges cleanly runs its units against the merge commit, whose first parent is the default-branch head and whose second parent is the tested commit. (R4)
- [ ] For every unit in a fixture map, the argument array the runner executes equals the unit's `run` array exactly (checked by a unit script that records `"$@"` and its own path, including an argument containing a space). (R7)
- [ ] Selection: a change touching only a path covered by one unit's `paths` runs that unit and not a unit whose `paths` excludes it. A commit that deletes a unit's map entry still runs that unit, and a commit that adds a unit runs the added unit. A unit declared on both sides with different classes uses the default-branch side's class. (R8)
- [ ] `--list` prints the selected units, each class and whether this platform covers it, runs no unit, and exits 0. `--unit <id>` runs only the named unit, and an unknown id exits 2 with a message naming it. A run with no usable map or no `coverage` section exits 2. (R1, R10)
- [ ] The report has one line per unit with id, class, outcome and duration, a reason on every not-run and not-covered line, and ends with the total wall time. (R10)
- [ ] The existing `skills/work-on/scripts/run-verification.sh` test suites pass unchanged, and `scripts/check-bash-floor.sh` passes for `scripts/local-ci.sh`, `scripts/local-ci/tree.sh` and their tests. The new tests are listed in a `scripts/bash-floor/` suite list with their cost rows, as Issue 1's suite is. Where the floor check's Docker backend can't run a case on the workstation because it mounts the checkout read-only, the new suites are still run under bash 3.2 directly and the hosted floor legs are the full check. (R12, R36)
- [ ] The change set edits no file under `.github/workflows`.
- [ ] One linked real run of `scripts/local-ci.sh` in a shirabe checkout against GitHub exits 0 on a pushed commit whose hosted run is green, with no token variable in the environment; it is the only test that uses the network. (R1)

**Dependencies**: Blocked by <<ISSUE:1>>

### Issue 3: feat(local-ci): stated environment, tool pins, containers and workstation bounds

**Repo**: tsukumogami/shirabe

**Group**: runner

**Goal**: Make every unit the runner starts run under a stated, allow-listed environment with checked tool pins, optional container isolation and bounded workstation use, and make the runner's own state handling safe, leaving no trace outside its throwaway directory. This builds on `scripts/local-ci.sh` and `scripts/local-ci/tree.sh` as Issue 2 left them: the runner already takes `--ref`, `--commit --unpushed`, `--unit` and `--list`, exits 0, 1, 2, 10, 11, 12 or 13 (130 or 143 when interrupted), keeps its run directory under `$XDG_CACHE_HOME/shirabe/local-ci/runs`, clones with hooks and templates off, refuses a default-branch map that names another repository, takes a unit declared on both sides of the merge whole from the default branch, and prints per-platform units as `<id>@linux` and `<id>@macos` lines. Tests override the platform with `LOCAL_CI_PLATFORM` and the remote with `LOCAL_CI_GITHUB_URL`. Still to add here: the `env -i` allow-list, tool pins, containers, slots, the disk check, the JSON record, the refusal to run as root, and the unit row's reason, tools, env and container fields. New suites go in `scripts/bash-floor/work-on.list` beside Issue 2's.

**Acceptance Criteria**:

- [ ] With a variable such as `LOCAL_CI_PROBE=1` and a token variable exported in the invoking shell, a fixture unit that prints its environment shows neither. It shows `CI=true`, a `HOME`, `TMPDIR`, `XDG_CONFIG_HOME` and `GH_CONFIG_DIR` inside the run directory, `LANG` and `LC_ALL` equal to `C.UTF-8`, `TERM=dumb`, and a `umask` output of `0022`. (R6)
- [ ] The allow-list, the search path rules, the mask and the CI indicator are declared in one place that `env.sh` reads, and the first lines of the report print the resulting variable set. A test compares the printed set with that declaration, and a `local_ci.env` entry and a unit `env` entry both appear in the set when present. (R6)
- [ ] A map whose `local_ci.env` or unit `env` sets `PATH`, `HOME`, `TMPDIR`, `BASH_ENV`, `ENV`, `LD_PRELOAD` or `DYLD_INSERT_LIBRARIES` is rejected with exit code 2 and a message naming the variable, before any unit starts. (R6)
- [ ] With a pinned tool removed from the search path, the unit that needs it is reported as not run with a line naming the tool, the pinned version and what was found, the run exits 13, and no other tool is substituted. The same holds when the tool is present at another version (the line shows both versions). A fixture with every pin satisfied exits 0. (R5)
- [ ] A fixture unit that declares a `container` image runs through the container runtime with the fixed flags (not privileged, no runtime socket mounted, removed on exit), and with no container runtime on the search path it is reported as not run with the reason and the run exits 13. (R5)
- [ ] After a completed run and after a run interrupted with SIGINT and with SIGTERM, the throwaway run directory is gone, and a listing of the real home directory and of the invoking checkout taken before equals one taken after. A run without `--post` makes no GitHub API call (a stub `gh` on the search path records none). (R11)
- [ ] With the default limit of one slot held by a live process, a second run started with `--wait-secs 0` exits 14, names the cause and runs no unit. A second run started with a short wait while the first finishes obtains the slot and completes. A slot whose recorded process is dead is reclaimed at the next start. (R34)
- [ ] With `local_ci.min_free_gb` set above the free space (or a test override that fakes low free space), the run exits 15 before any clone is made, and the message names the threshold and the free space. (R34)
- [ ] `--shared-build <dir>` is accepted, the report and the JSON record state that shared build output was used and its path, and a run without the flag states that none was used. The slot limit, the default wait, and the threshold defaults are each defined in one place that the guide can cite. (R34)
- [ ] Each run writes one JSON record under the user's state directory holding the tested commit, the default-branch commit, the platform, the tool versions found, the outcome and duration of each unit, the shared-build flag and the total time. The file mode is 0600 and its directory is 0700, and the record holds no unit output. (R10, R34)
- [ ] The runner started as root (fixture using a stubbed user id) exits non-zero with a message naming the refusal before any directory is created, and no script in the change calls `sudo` (a grep over the new files finds none). (R11)
- [ ] Slot, cache and run directories are created with mode 0700 and are refused with a clear exit when owned by another user or reached through a symbolic link, with no fallback to a shared temporary directory. Stale-run cleanup removes only a directory under the runner's own runs directory that holds the runner's marker file, and a fixture directory with no marker, or outside that path, is left untouched. (R11, R34)
- [ ] The clone is made with hooks and templates disabled and without submodules: a fixture repository with a `post-checkout` hook and a template hook produces no hook side effect. The runner reads `local_ci`, `tools` and units from the default-branch side, and a map there naming a repository other than the one the invoking checkout declared exits 2 with a message naming both. (R4, R11)
- [ ] The new scripts and their tests pass the repository's bash 3.2 floor check (`scripts/check-bash-floor.sh`), and the change set edits no file under `.github/workflows`. (R36)

**Dependencies**: Blocked by <<ISSUE:2>>

### Issue 4: feat(ci): coverage reader and drift check for rules 1 to 6

**Repo**: tsukumogami/shirabe

**Group**: runner

**Goal**: Add `scripts/ci-coverage-lib.sh` (the reader) and `scripts/check-ci-coverage.sh` (the drift check for rules 1 to 6) with one fixture per failing case, document the map's `coverage`, `hosted_only`, `tools` and `local_ci` sections in `skills/work-on/references/verification-map.md`, and add a schema test that the installed supervisor ignores the new sections. The reader and the documentation describe the sections as the runner from Issues 2 and 3 already reads them: unit fields `id`, `run`, `class`, `reason`, `tools`, `env`, `container`, `tree_only`, `sliced_by`, `paths` and `timeout_secs` as `scripts/local-ci.sh` validates them, the `tools` section as `scripts/local-ci/tools.sh` probes it, and `local_ci.env` and `local_ci.min_free_gb`. Where the reader needs the map loaded or validated it calls `skills/work-on/scripts/verification-lib.sh`, and it shares the runner's field validation instead of restating it. New suites are listed in `scripts/bash-floor/work-on.list` with cost rows.

**Acceptance Criteria**:

- [ ] `skills/work-on/references/verification-map.md` documents the four new top-level sections: `coverage` (units with `id`, `run`, `class`, `reason`, and the optional `tools`, `tree_only`, `paths`, `sliced_by`, `container`, `env`, `timeout_secs`), `hosted_only` (`match` plus `reason`), `tools` and `local_ci`. It lists the three classes, states that an absent class means `linux-bound`, and lists the six fixed hosted-only reasons (`pr-state`, `secret`, `write-token`, `runner-timing`, `clean-install`, `required-check`). (R14, R15, R16)
- [ ] The same document states that `hosted` keeps its meaning (a hosted job may stand in for a local command, named by display name) and that the schema string stays `shirabe-verification-map/v1`. (R12)
- [ ] A schema test loads a map carrying all four new sections through the supervisor's existing map parse and shows the same selection and verdict as the same map without them. A second case holds a map using the `hosted` field and shows it behaves as before. The existing verification-map test suites pass unchanged. (R12)
- [ ] `scripts/check-ci-coverage.sh` exits 0 on a passing fixture where a covered job is renamed and its script and arguments are unchanged, and on a fixture where a `hosted_only`-matched job holds arbitrary inline steps. (R16, R19)
- [ ] Each of these fixtures makes the check exit non-zero with a message naming the offending job or script: a job running a script no unit names and no `hosted_only` entry accounts for; a unit naming a script no pull-request job runs; a `neutral` unit whose job has a macOS leg; a `per-platform` unit whose job has no macOS leg; a `per-platform` unit whose job has no Linux leg; a `neutral` unit with an empty or missing reason; a `hosted_only` entry whose reason is not one of the six fixed ones; an inline step (a multi-line `run:` block, and a single command whose first word is not a repository script). (R13, R14, R16, R19)
- [ ] A fixture unit with no `class` is read as `linux-bound`: the reader's output shows that class, and the same unit on a job with a macOS leg fails the class rule. A `neutral` reason that only restates the job's platform, if the check can detect it, is not required; the check only enforces a non-empty reason. (R14)
- [ ] Rule 6 has a failing fixture where a unit's `paths` differs from the workflow's pull-request path filter and a passing fixture where they are equal, and a passing fixture where both are absent. (R19)
- [ ] The check matches on script path and argument array, never on job id or display name: a fixture that changes a command's arguments while keeping the job's name fails, and the renamed-job fixture passes. (R19)
- [ ] `scripts/ci-coverage-lib.sh` can be sourced without running anything and, given workflows and a map, prints a table of jobs, steps, runner platforms, conditions and matched units. The workflow parse uses the checksum-pinned yq the existing YAML-walking checks use, and the library fails closed (non-zero exit, message on stderr) on a malformed map or workflow. (R19)
- [ ] The reader and the check have a test script alongside them, with fixtures under `scripts/check-ci-coverage/`, that runs every case above and passes. (R19)
- [ ] Both new scripts and the new test script pass `scripts/check-bash-floor.sh` (bash 3.2). (R36)
- [ ] The change set edits no file under `.github/workflows`. No workflow that runs the drift check is added here. (R19)

**Dependencies**: Blocked by <<ISSUE:2>>

### Issue 5: docs(local-ci): guide, and seed coverage for shirabe checks that already call a script

**Repo**: tsukumogami/shirabe

**Group**: runner

**Goal**: Publish `docs/guides/local-ci.md` and declare coverage units, tool pins and `local_ci` settings in shirabe's map for the hosted checks whose jobs already run a single script, so the runner is usable in shirabe the day the runner group merges. What Issues 1 to 4 left for this one to build on and to close: the runner is `scripts/local-ci.sh` with `scripts/local-ci/tree.sh`, `env.sh`, `tools.sh`, `slots.sh` and `units.sh`; the drift check is `scripts/check-ci-coverage.sh` over `scripts/ci-coverage-lib.sh`; the runner's options are `--ref`, `--commit --unpushed`, `--unit`, `--list`, `--shared-build` and `--wait-secs`, and its exit codes 0, 1, 2, 10 to 15 (130 or 143 when interrupted); slots and run records live under `$XDG_STATE_HOME/shirabe/local-ci`. The guide also says which variables a map may set through `local_ci.env` beyond the fixed set (`GH_CONFIG_DIR`, `XDG_CONFIG_HOME` and `CI` are not reserved), that `local_ci.setup` is not read and a tool's `sha256` is validated but not yet used, and that a container unit under a rootful runtime can leave files the run cannot remove. Before this issue is done, every repository lint the group's files fall under passes on the branch, including `scripts/check-koto-test-guard.sh`, which reports `skills/work-on/scripts/verification-lib_test.sh` as Issue 1 left it; fixing that finding belongs to this issue. The two criteria below that link a runner run on a pushed commit whose hosted run is green are met after the group's branch is pushed: this issue records the exact commands and their output on the unpushed head (`--commit <id> --unpushed`), and the pushed-commit runs are added to the pull request once its hosted run is green.

**Acceptance Criteria**:

- [ ] `docs/guides/local-ci.md` exists and documents, each in its own section, exactly what `scripts/local-ci.sh --help` lists when this group merges: the command and each option the runner accepts; the exact variable set a unit sees, the mask 022 and `CI=true`; every exit code the runner can return (0, 1, 2, 10, 11, 12, 13, 14, 15) with its meaning as the design's table states it; the defaults and limits (one slot, the `--wait-secs` wait, the disk threshold); and the not-covered-on-this-platform outcome. A script check that extracts the exit codes from `scripts/local-ci.sh` finds none missing from the guide and none in the guide that the runner lacks. (R1, R6, R34)
- [ ] The guide carries a plain warning that the runner executes the tested commit's scripts as the invoking user with network access, is not a sandbox, and should be run only on your own commits or on commits whose scripts you have read. The warning appears before the first command example. (R6)
- [ ] The guide documents no option or exit code the runner lacks at merge: it does not mention `--post`, `--pr`, `--head-wait-secs`, a 600 second head wait or exit codes 16 to 18, which a later issue adds to this same guide. Comparing the options named in the guide with the options printed by `scripts/local-ci.sh --help` shows the same set. (R1)
- [ ] `.claude/shirabe-extensions/verification-map.json` gains `coverage`, `tools` and `local_ci` sections with a unit for the single-script jobs named above (at minimum the scripts `scripts/check-no-duplicate-rule-list.sh`, `scripts/check-sentinel.sh`, `scripts/check-status-words_test.sh` and `scripts/check-status-words.sh`), each `run` array equal to the command its workflow step runs, with the `paths` equal to the workflow's pull-request path filter (absent where the workflow has none). `commands`, `entries`, `default`, `always_required` and every `hosted` field are unchanged. The existing verification-map tests pass unchanged. (R7, R12, R18)
- [ ] Every seed unit declares a `class` and a `reason`; each reason says what the check inspects and why the operating system cannot change its result (or the unit is declared `linux-bound`), and none gives the hosted job's platform as its reason. `tools` pins every tool the seed units call (at least `jq` and `python3`, each with a probe command), and `local_ci` carries `repository` set to `tsukumogami/shirabe` and a `min_free_gb` value that the guide states. Each pinned version equals the version the corresponding hosted job installs or reports, shown by a linked hosted job log line for each pin in the pull request. (R5, R14, R34)
- [ ] The pull request links one real runner run of `scripts/local-ci.sh` in shirabe, made with no token variable in the environment (the run's printed environment shows none), on a commit whose hosted run is green; the run's report lists each seed unit as passed and exits 0. The linked report shows the tested commit id and the default-branch commit id. (R1, R4, R10)
- [ ] The same pull request links a runner run on a throwaway commit that breaks one seed unit (for example a file under `.claude-plugin/` with a non-sentinel version), naming the unit expected to fail; the run exits 1 and the report marks exactly that unit failed. (R1, R7)
- [ ] The pull request shows the output of `scripts/check-ci-coverage.sh` run by hand on the branch. The criterion for it is: no finding names a seed unit's script, a seed unit's job, a seed unit's class, reason or paths. Findings that name a job no seed unit covers (an undeclared script, or an inline step in a job not yet converted) are expected until Issues 6 and 7 and do not fail this criterion; any finding that names a seed unit or a seed job does. The pull request lists each finding and marks it as expected or as a failure, and the count of failures is zero. (R16, R18, R19)
- [ ] A negative check on the declarations: changing one seed unit's `run` array so it no longer matches its workflow step makes the drift check, run by hand, report a finding that names that unit or job, and the pull request shows that output. (R19)
- [ ] Every script this issue adds or edits, and any test it adds, passes `scripts/check-bash-floor.sh` (the repository's bash 3.2 floor check); if the issue adds no script, the pull request says so. (R36)
- [ ] The change set edits no file under `.github/workflows`. (R35)
- [ ] The group works in a repository state with no gate change: nothing in the map, the guide or the pull request refers to a `signoff` status, `decide` job or `SIGNOFF_GATE` variable as present. (R35)

**Dependencies**: Blocked by <<ISSUE:3>>, <<ISSUE:4>>

### Issue 6: feat(ci): entry scripts for shirabe's inline checks and full map coverage

**Repo**: tsukumogami/shirabe

**Group**: coverage

**Goal**: Move the check logic that lives inline in shirabe's pull-request workflow YAML into `scripts/ci/*.sh`, and declare every shirabe coverage unit and hosted-only job in the verification map with classes and reasons, without editing a workflow file. The forms the last four criteria below need are settled in the design's Decision 7 and are built here as it states them: a unit's `setup` (an array of direct script invocations run in the unit's clone before it, replacing the reserved `local_ci.setup`), a `per-platform` unit's `run` and `setup` given per platform, a `macos-bound` class, a tool's `version` and `probe` given per platform, and `local_ci.suite_runners`. This issue builds on the runner as Issue 18 left it: every unit read is one checked read that fails closed; the drift check runs on the merged tree in every run that selects a unit and a finding exits 17, so the units declared here must agree with the workflows as they stand, or the affected hosted jobs stay undeclared until Issue 7 changes their steps; a unit's search path comes from the default branch's tools; a probe may not be a tree-relative script; only the checkout and tool-setup actions are allowed before a unit in its job, and Decision 7's setup extends that rule; the runner needs mikefarah yq v4. Because the drift check now gates a run, the units that can be declared before Issue 7 are those whose hosted step already is a direct script call; the rest are declared in Issue 7 together with their step change, and this issue lists which is which.

**Acceptance Criteria**:

- [ ] `scripts/ci/` holds an entry script for each shirabe pull-request check whose logic is inline in workflow YAML today, including at least the diff-and-validate loops in `validate-docs.yml` and `check-plan-docs.yml`, the template-compile loop in `validate-templates.yml`, the base selection those jobs share, and the grouped steps of `check-execute-scripts.yml`. Each script, run in a clean checkout with the same inputs, gives the same pass or fail and the same exit status as the inline step it replaces; the pull request shows one comparison per script, naming the inline step and the result of each. (R13)
- [ ] A fixture or test case for the template-compile script shows it exits non-zero when one template fails to compile and the others succeed (the inline loop's `failed=1` behaviour), and exits zero when all compile. (R13)
- [ ] A fixture or test case for each diff-loop script shows it exits zero with no files changed (the inline "no doc files changed" path) and non-zero when `shirabe validate` fails on one changed file. (R13)
- [ ] The workflow files are untouched: the change set edits no file under `.github/workflows`. (R13)
- [ ] Every substitutable shirabe pull-request check is declared as one `coverage` unit in `.claude/shirabe-extensions/verification-map.json` with a `class` of `neutral`, `per-platform` or `linux-bound` and a non-empty `reason`. Checks hosted CI runs on both Linux and macOS (for example the `check-execute-scripts.yml` and `macos-floor.yml` legs) are `per-platform`. A unit sliced across several hosted jobs is declared once and carries `sliced_by`. (R14, R18)
- [ ] Every `neutral` unit's reason says what the check inspects and why the operating system cannot change its result; no reason gives the hosted job's platform as the reason, and a unit that combines a lint with a neutral script check is declared `linux-bound`. A reviewer reading the map finds no `neutral` unit that runs compiled or OS-specific code. (R14)
- [ ] The pull request states the R15 review of shirabe's units: it lists every unit declared `tree_only: false`, or states that a review of every unit found none, and each unit declared that way has the reason in the map. (R15)
- [ ] Every other shirabe pull-request job (for example the callers of `pr-body.yml` and `lifecycle.yml`, which read pull-request state) has a `hosted_only` entry whose `reason` is one of `pr-state`, `secret`, `write-token`, `runner-timing`, `clean-install` or `required-check`. A scripted listing of all pull-request workflow jobs shows each one named by a unit's script or by a `hosted_only` entry. (R16, R18)
- [ ] `scripts/local-ci.sh --list` in shirabe names every declared unit with its class and whether the current platform covers it, and a full `scripts/local-ci.sh` run on a pushed commit runs every declared unit locally; the pull request links one such run with its report. (R14, R18)
- [ ] `scripts/check-ci-coverage.sh`, run by hand on the branch, reports only workflow steps that do not yet call the entry scripts (rule 2 findings). It reports no unit naming a script that no job runs that is not explained by those same unswapped steps, no class disagreement, no missing reason and no `hosted_only` entry with a reason outside the fixed list; the pull request pastes its output. (R19, R13)
- [ ] `scripts/check-bash-floor.sh` passes for every new script under `scripts/ci/`, each is listed wherever the floor check requires, and each has a shebang and a `_test.sh` or fixture beside it where the repository's convention calls for one. (R36)
- [ ] The existing verification-map tests pass unchanged, and the map's `commands`, `entries`, `default`, `always_required` and `hosted` fields are left as they were. (R12)
- [ ] The runner executes the setup a unit declares, and the drift check matches it: a unit may name setup invocations (each one script with arguments, declared in the map) that the runner runs in the unit's own clone before the unit, under the unit's environment, with a setup failure reported as the unit not run. The drift check then accepts a hosted step before a unit's step only when it is that unit's declared setup, in the same order, and reports any other step. Tests show a unit whose check fails without its setup passing with it, and a hosted job with an undeclared earlier step reported. shirabe's own units that need a build or an installed tool before they run use this. (R7, R19)
- [ ] Tool pins can differ by platform. A pin is an exact version, and the versions a macOS machine carries differ from the Linux ones, so a `tools` entry may give a value per platform, a unit's tool is checked against the value for the platform the run is on, and a tool with no value for that platform leaves the units that name it not run with a message. The changed-definition comparison covers the per-platform values. A per-platform unit's macOS leg can then be run on a Mac and report locally, with no status posted. Tests use the platform override to show both sides on one host; the pull request says plainly whether any run was made on a real Mac. (R5, R9)
- [ ] A check whose two platform legs run different commands can be declared. shirabe's floor legs are the case: the macOS leg runs `scripts/check-bash-floor.sh --backend system <suite>`, which stops with an error on a machine whose system bash is not 3.2, and the Linux twin is a different step, so one argument array can never have both legs; those jobs also carry a slice dimension in their matrix and an OS written as one expression. Before the units are declared, the design settles the form and the requirement on classes and the drift rule on class and matrix are amended to match: either a unit may give a run array per platform, or a `macos-bound` class is added beside `linux-bound`, or both legs are made one invocation. Whichever is chosen, the drift check accepts shirabe's real floor jobs and still reports a unit whose declared platforms disagree with its job's. The scheduled floor workflow has no pull-request trigger, so it is outside what the drift check requires a unit for; the criterion above that names it is read that way. (R14, R19)
- [ ] The drift check reads suite lists. Where a hosted step is one invocation of a declared list runner over a list file (the form another repository's workflows use, one entry per check), the reader expands the list file and requires one unit per entry, each naming the runner's single-entry invocation, and reports an entry with no unit, a unit naming an entry the list does not hold, and a list file with a line it cannot read. The list-runner form (which script, which options, the list file's line format) is declared in the map, not built into the reader. Fixtures for each finding. (R19)

**Dependencies**: Blocked by <<ISSUE:18>>

### Issue 7: ci: call entry scripts from shirabe's workflows and run the drift check

**Repo**: tsukumogami/shirabe

**Group**: coverage

**Goal**: Edits workflow files (files under .github/workflows in shirabe). Replace the inline check steps in shirabe's pull-request workflows with single entry-script invocations, add the workflow that runs `scripts/check-ci-coverage.sh`, and attach the green and red runner runs the equality layer requires.

**Acceptance Criteria**:

- [ ] This is one of the three issues in the plan that edit files under `.github/workflows`; the edits are limited to replacing inline steps with single entry-script invocations in the shirabe workflows that the previous issue wrote scripts for, and to one new workflow that runs `scripts/check-ci-coverage.sh`. (R13, R19)
- [ ] The change is rebased on the default branch's current workflow files immediately before it is marked ready, because another effort is editing the same files. (R13)
- [ ] The scheduled macOS floor keeps finding its suites. `scripts/check-macos-floor-setup.sh --suites` discovers what the scheduled floor runs by reading literal `--backend system` calls in the pull-request workflows, so replacing those steps with entry-script calls would leave it with nothing to run. Either the floor steps keep the form it reads, or the discovery is changed in the same commit to read the new form; `scripts/check-macos-floor-setup.sh --suites` prints the same suite names before and after the change, shown in the pull request, and the checks that lint the workflow YAML (`check-macos-floor-legs`, `check-suite-slices`, `check-ci-layout`) pass. (R13)
- [ ] `scripts/check-ci-coverage.sh`, run on the result against the repository's map and workflows, exits 0 with no finding. (R19)
- [ ] In every edited job, each `run:` step is one command whose first word is a repository script equal to a unit's `run` or a `local_ci.setup` entry; no multi-line shell block remains in a job that has a coverage unit. Reintroducing one inline step into an edited job on a scratch copy makes the drift check exit non-zero and name that job and step. (R13, R19)
- [ ] For every coverage unit, the command line the runner executes (script path and arguments) is equal to the command line of the matching workflow step, shown by a listing in the pull request that pairs each unit's `run` with the step it replaced; no unit differs in script or arguments. (R7, R13)
- [ ] The new workflow starts on a pull request that changes only a workflow file, on one that changes only the map, and on one that changes only a script a unit or setup entry names: its trigger paths include one entry for each of those three kinds, and the pull request links a run, or a trigger-path listing checked against the workflow, for each kind. (R19)
- [ ] Renaming a job on a scratch copy while leaving its script unchanged leaves the drift check at exit 0; the check matches on script paths and arguments, not job names or display names. (R19)
- [ ] The pull request links one real runner run that passes on a commit whose hosted run is green, with the hosted run linked beside it. (R1 to R20)
- [ ] The pull request names, before the red run is made, the unit expected to fail, and links one real runner run that fails on a deliberately broken commit on a throwaway branch, failing on that unit, with the hosted job of the same commit linked and failing on the same unit. (R1 to R20)
- [ ] The runner works and the drift check passes with the change merged and no gate change present: the change set adds no `required_check` entry, no `.github/signoff-gate.json` and no `decide` job. (R35)
- [ ] The bash floor check, `scripts/check-bash-floor.sh`, passes for every shirabe script this issue touches or adds. (R36)
- [ ] The change set touches no ruleset, branch protection, fork-approval setting, repository variable or token. (R35)

**Dependencies**: Blocked by <<ISSUE:6>>

### Issue 8: feat(ci): koto entry scripts, tool pins and the old-release install script

**Repo**: tsukumogami/koto

**Group**: equality

**Goal**: Add thirteen scripts under `scripts/ci/` in koto (twelve check scripts, one per check whose logic is inline or mixed in `.github/workflows/validate.yml` today, plus one install script for old releases) and a tools section that pins the toolchain and tool versions with checksums, without editing any workflow file. **Against koto's current layout this issue is read as follows, and its criteria below are rewritten to match before it starts.** koto's checks are now entries in `scripts/ci/static-checks.list`, `debug-suites.list`, `release-suites.list` and the two plugin lists, run by `scripts/ci/run-suites.sh --list <file>`; 33 entries exist, 19 of them a single command and the rest shell chains. So no new per-check script is written for a check that is already a list entry. What this issue adds instead: an `--entry <name>` option to `scripts/ci/run-suites.sh` that runs exactly one entry of a list, the way the full run would, so one entry is one invocation a unit can name; setup scripts under `scripts/ci/` for what the workflow's job steps do before the suite runner today (installing the old koto releases, which needs a directory the hosted job takes from its runner; the release build; the variables entries read, such as the new binary's path), so a hosted job and the local runner call the same setup; scripts for the two jobs that are still inline shell (`msrv`, and the PR half of the tsuku install job if it is kept); and the tools section with a `rust-toolchain.toml`-backed toolchain pin and pins for nextest, llvm-cov, yq, jq and cargo-audit, which float or are unpinned today. The guard that pins list entries (`scripts/ci/run-suites_test.sh` and `scripts/check-workflow-reservations.sh`) is updated in the same change for anything it pins. Entries that depend on an earlier entry (the one that pre-builds release test binaries for the next five, and the one that relinks `/bin/sh` and must run last) are recorded as such, since a unit that runs alone must do its own setup.

**Acceptance Criteria**:

- [ ] The change set edits no file under `.github/workflows`, and `scripts/run-tests.sh` is byte-identical to its state on the default branch. (R7, R20)
- [ ] `scripts/ci/` holds exactly these thirteen executable files, each passing `bash -n`: `tests.sh`, `stability-tests.sh`, `fmt.sh`, `clippy.sh`, `decider-tree-bans.sh`, `reader-lint.sh`, `reader-version.sh`, `session-list.sh`, `audit.sh`, `msrv.sh`, `pin-compat-v0-23.sh`, `bash-sh-reproduction.sh` (twelve check scripts) and `install-koto-release.sh` (the install script). The change adds no second script for the forge-neutrality, inline-evidence, decider-purity, reader read-only or the seven compatibility checks, and the existing scripts named in Context are present and unchanged. (R7)
- [ ] For each of the twelve check scripts, the command lines it runs match the corresponding `validate.yml` steps line for line (same cargo subcommand, flags, package list and arguments; `tests.sh` also holds the doctest line; `reader-lint.sh` holds the `cargo clippy -p koto-session-reader --all-targets --locked -- -D warnings` line; `session-list.sh` holds the release build, the crate-ban check, the symbol-ban check and the `--ignored` test run). A reviewer placing the two side by side finds no difference beyond shell variable substitution for workflow expressions. (R7)
- [ ] `tests.sh` runs `cargo llvm-cov nextest --locked --all-features --profile ci -p koto -p koto-session-reader -p koto-session-list --lcov --output-path lcov.info`. With `cargo-nextest` hidden from the search path it exits non-zero, names the tool, and runs no `cargo test` fallback (a grep of the script finds no serial fallback branch). (R5, R7, R13, R20)
- [ ] The tools section pins the Rust version, the test runner, the coverage tool, the audit tool and `yq`, each with an exact version. Every pinned tool that is downloaded, and every installer script it uses, carries a SHA-256 checksum. (R5, R20)
- [ ] A fixture run of each checksum-verified download or install path with a deliberately altered checksum exits non-zero before anything is installed or executed, and the output names the file and both checksums. (R5)
- [ ] `install-koto-release.sh` takes the release version, the installer commit and the installer checksum as arguments, in that order. With a missing argument it exits non-zero with a usage message; with a wrong checksum it exits non-zero without running the downloaded installer; with no `sha256sum` on the path it exits non-zero naming it. (R7)
- [ ] `install-koto-release.sh` reproduces the preamble of the seven old-release jobs: it fetches `install.sh` at the given commit, verifies the checksum, installs the given version to a chosen directory with `--no-modify-path`, and fails when the installed binary does not report the requested version. A fixture binary reporting a different version makes it exit non-zero. (R7)
- [ ] `pin-compat-v0-23.sh` fetches the v0.23.0 binary, checks it against `tests/fixtures/koto-v0.23.0.sha256`, and exits non-zero on a mismatch; a fixture with an edited checksum file fails. (R5, R7)
- [ ] `bash-sh-reproduction.sh` never calls `sudo` (a grep finds none) and relinks `/bin/sh` to bash only when it runs as root. Run as an ordinary user it exits non-zero with a message naming the requirement and leaves `/bin/sh` unchanged. The script's header states that a container or other disposable environment is the caller's job: the hosted job, when the workflow issue wires it, runs this same script as root inside the container image the map's container field names, so hosted and local runs use the same script the same way. (R7)
- [ ] `msrv.sh` reads `rust-version` from `Cargo.toml` and exits non-zero when none is declared or when the active toolchain differs from it, keeping its own declared version rather than the pinned Rust version. (R7, R20)
- [ ] `decider-tree-bans.sh` and `session-list.sh` each fail on a planted banned crate or banned symbol in a fixture, and each fail when the ban pattern matches nothing in koto's own tree, as the inline steps do today. (R7)
- [ ] `reader-version.sh` exits non-zero on a fixture where `koto` and `koto-session-reader` report different versions and on a fixture where the reader declares a path dependency, then runs `cargo package -p koto-session-reader --locked`. (R7)

**Dependencies**: Blocked by <<ISSUE:5>>

### Issue 9: feat(ci): koto wrapper, runner pin and map coverage for the 21 units

**Repo**: tsukumogami/koto

**Group**: equality

**Goal**: Add koto's `scripts/local-ci.sh` wrapper, which runs shirabe's runner at a pinned commit after verifying it, and declare in koto's map the 21 coverage units, the eight hosted-only jobs, every job of koto's other pull-request workflows, and the `local_ci` section. **Against koto's current layout**, a unit is a list entry, declared as the one invocation `scripts/ci/run-suites.sh --list <file> --entry <name>` with the setup it needs, plus one unit each for the `tests` and `msrv` jobs; the count of units follows the lists (33 entries today) and is no longer 21. Classes are declared per entry from what the entry does: the cargo and shell-suite entries are linux-bound, the entries that only read files are neutral, and these are hosted-only with a stated reason: the four wall-clock cost entries (the hosted runner is the reference machine), the draft-gated artifact check (pull-request state), the advisory-database audit (its result changes with time, not with the commit), the cloud integration job (secrets), and the tsuku install job. koto's map already has commands that overlap list entries under other names and command text; each is either pointed at the entry's invocation or left as a supervisor-only command with a note, so one check is never declared twice with different text. The drift check needs to read list files to do its job here, which is a change to shirabe's reader: it is specified in this issue and built in shirabe before this issue's map can be checked.

**Acceptance Criteria**:

- [ ] `scripts/local-ci.sh` in koto reads `local_ci.runner.commit` (a 40-hex id) from the map and execs shirabe's `scripts/local-ci.sh` from a checkout at that commit, passing its arguments through. `scripts/local-ci.sh --list` in a fresh clone exits 0 and prints 21 selected units with their classes and platform coverage, and no other output path runs a unit. (R1, R17)
- [ ] A fixture test with `SHIRABE_LOCAL_CI_ROOT` set to a clean checkout at the pin uses that checkout and does not touch the network or the cache. The same variable pointing at a checkout at another commit, at a checkout with an uncommitted edit, at one with an untracked or ignored file, or at one with a modified hook, makes the wrapper exit non-zero with a message naming the cause and run nothing from it. (R1, R3)
- [ ] With no usable `SHIRABE_LOCAL_CI_ROOT` the wrapper fetches the pinned commit from the fixed `https://github.com/tsukumogami/shirabe` URL into a per-user cache directory. A fixture where the fetched head differs from the pin makes the wrapper exit non-zero before running anything. (R1)
- [ ] A fixture where the pin is not an ancestor of shirabe's default branch (a commit reachable only through a fork network) makes the wrapper refuse and run nothing; a pin that is an ancestor passes the check. (R1)
- [ ] On every run the wrapper re-checks the cache: a cache directory owned by another user, one with a mode other than 0700, and one whose working tree differs from the pinned commit's tree (an edited tracked file, an added ignored file, or a changed hook) each make the wrapper refuse with a message naming which check failed; an untouched cache passes. (R1)
- [ ] The wrapper's negative cases are covered by a test script in koto that runs without network access and fails if any one of the refusals above is removed. (R1)
- [ ] The map's `coverage` section holds exactly 21 units, one for each job id in PRD R17, each naming its entry script and arguments in `run`, and each with a `class` and a non-empty `reason`. A script check over the map exits non-zero if the count differs or a unit lacks either field. (R14, R17)
- [ ] The units `fmt`, `reader-version`, `poll-forge-neutral`, `inline-evidence` and `audit` are the only candidates declared `neutral`; the other 16 are `linux-bound`. The two units that pair a lint with a neutral script check (`clippy` with its script check and any other such pairing present in the job) are declared `linux-bound`. No unit is declared `per-platform`. (R14)
- [ ] Each neutral unit's `reason` states what the check inspects and why the operating system cannot change its result, and none gives the hosted job's platform as the reason; a reviewer reading the five reasons can name the input for each. (R14)
- [ ] The `audit` unit is declared `tree_only: false` in the map. (R15)
- [ ] The `bash-sh-reproduction` unit declares a `container` image identified by a sha256 digest, not by a tag; a check over the map fails if the image reference has no digest. (R17)
- [ ] The map's `hosted_only` section lists `check-artifacts`, `retention-cost`, `attempts-cost`, `precedent-cost`, `pool-tick-cost`, `cloud-integration`, `tsuku-distributed-install` and `validate`, each with one reason from the fixed list (`pr-state`, `secret`, `write-token`, `runner-timing`, `clean-install`, `required-check`); `validate` carries `required-check`. Every job in koto's other pull-request workflows under `.github/workflows` is either named by a unit's script or declared hosted-only, and a script check enumerating those workflows' jobs exits 0. (R16, R17)
- [ ] The `local_ci` section holds `repository` set to `tsukumogami/koto`, `runner.repo` and `runner.commit` for shirabe, `min_free_gb` set to 25 and an `env` object whose names include no reserved name (`PATH`, `HOME`, `TMPDIR`, `BASH_ENV`, `ENV`, `LD_*`, `DYLD_*`). It has no `required_check` key. (R34, R35)
- [ ] From a fresh clone on Linux, the runner at the pinned commit runs all 21 units and exits 0 on a commit whose hosted run is green; on macOS it runs only the five neutral units and lists the other 16 as not covered on this platform. (R1, R9)
- [ ] The existing verification-map entries and `hosted` fields are unchanged in the diff, and the existing verification-map tests pass unchanged. The change set edits no file under `.github/workflows`. (R12)

**Dependencies**: Blocked by <<ISSUE:8>>, <<ISSUE:6>>

### Issue 10: ci: pin koto's toolchain, call entry scripts from its workflows and run the drift check

**Repo**: tsukumogami/koto

**Group**: equality

**Goal**: Edits workflow files (files under .github/workflows in koto). Pin koto's Rust toolchain, make each covered pull-request job a single call to its entry script or a declared setup script, and run the drift check from the pinned shirabe commit, so the equality layer is complete in koto. **Against koto's current layout**, the workflow edit is smaller than first planned: the list jobs already make one call to the suite runner, so the edits are the toolchain pin (no job floats on stable), each job's setup steps replaced by a call to the setup script Issue 8 adds, tool versions read from the map, and the drift-check job. The edit follows the layout guard on koto's default branch (the workflow-level concurrency block, no job-level concurrency) and updates the list-entry pins where it changes one. Since this issue edits koto's CI anyway, it also closes one small gap in the existing guard: `scripts/check-workflow-reservations.sh` and its test are extended to read the two plugin workflow files, so dropping the step that runs a plugin list is reported, with a test case seen failing first.

**Acceptance Criteria**:

- [ ] This is one of the three issues in the plan that edit files under `.github/workflows`; the edits are limited to: each covered job's steps becoming single invocations of its entry script or a declared setup script, the minimum-toolchain job naming its own toolchain explicitly, tool versions read from the map, and one job that checks out shirabe at the pinned commit and runs the drift check. The diff of `.github/workflows` shows no other change. (R7, R13)
- [ ] The change is rebased on the default branch's current workflow files immediately before it is marked ready, since another effort is editing the same files. (R13)
- [ ] `rust-toolchain.toml` exists at the repository root with a pinned version and the format and lint components. A test fails when the file's version differs from the `rustc` pin in the map's tools section; a fixture that changes either value makes it fail, and the committed state makes it pass. (R20)
- [ ] After the change no pull-request job other than the minimum-toolchain job installs a compiler version from outside `rust-toolchain.toml`: a search of the pull-request workflows finds no `dtolnay/rust-toolchain@stable` step in them. The minimum-toolchain job sets its toolchain explicitly to the version `Cargo.toml` declares and still fails its active-toolchain check when the wrong compiler is active. (R20)
- [ ] The test runner and coverage tool versions used by the workflows are read from the map's tools section, and the same values are the ones the runner checks; changing a pin in the map changes both, and no version literal for either tool remains in a pull-request workflow. (R5, R20)
- [ ] For each of the 21 covered units, the hosted job's steps are single commands whose first word is the unit's entry script or a declared setup script, with the same arguments the runner executes. The test unit's one script runs the pinned test runner with coverage instrumentation and every feature enabled. (R7, R13, R20)
- [ ] The drift check, run by hand from the pinned shirabe commit on the change, reports no finding. A fixture copy of one workflow that reintroduces an inline check step makes it fail, naming the job and step. (R13, R19)
- [ ] A new job in koto's pull-request workflows checks out shirabe at the commit id pinned in the map and runs the drift check; it runs on a pull request that changes only a workflow file, only the map, or only an entry script. It matches on script paths and arguments, so renaming a job with its script unchanged leaves it passing. (R19)
- [ ] The pull request links one real runner run that passes on a commit whose hosted run is green, and one that fails on a deliberately broken commit on a throwaway branch, failing on the unit whose hosted job fails; the pull request names the unit expected to fail before the red run. (R1 to R20)
- [ ] The pull request links a run of the test unit from a fresh clone of the default branch, with the invoking shell's variables scrubbed, that passes; the earlier result of 37 failing tests does not reproduce. (R5, R6, R20)
- [ ] With the pinned test runner removed from the search path, the test unit is reported as not run, naming the tool, the pinned version and what was found, and the run exits 13 with no serial fallback running. (R5)
- [ ] The change adds no gate job, no job condition that reads a signoff, and no `required_check` entry in the map; with the change merged every pull-request job runs as before. (R35)

**Dependencies**: Blocked by <<ISSUE:9>>

### Issue 11: feat(local-ci): status probe, and the token check against koto

**Repo**: tsukumogami/shirabe

**Group**: gate-support

**Goal**: Add `scripts/local-ci/post.sh` with a probe mode only, run it once against tsukumogami/koto, and put the record in the pull request, so the plan knows before any gate change is built whether the local token can write a commit status as the expected account.

**Acceptance Criteria**:

- [ ] `scripts/local-ci/post.sh` run with the probe option and no other posting option posts exactly one commit status through `gh api`, under a context that does not start with `signoff/`, on a newly created throwaway branch of the repository the map names (not the source clone, not a fork). A unit test with a stubbed `gh` asserts the single status call and the context prefix; a second case asserts that a context starting with `signoff/` is refused before any call is made. (R21)
- [ ] After the post, the probe reads the status back with a `gh api` call made with no credentials (the token variables unset in that call's environment) and checks the creator's account id against the expected account. A stubbed-`gh` test asserts the read-back call runs with no token in its environment. (R21)
- [ ] When the read-back creator id differs from the expected account id, the probe exits non-zero, writes a record marked refused, and states in its output that the creator was not the expected account. A stubbed fixture with a different creator id must produce this result. (R21)
- [ ] When the post returns 403 or 404, the probe exits non-zero, writes a record marked refused with the response code, and prints the exact permission to fix: repository permission "Commit statuses" set to "Read and write" for tsukumogami/koto. Separate stubbed fixtures for 403 and 404 each produce this result, and neither fixture reaches the read-back step. (R21)
- [ ] The probe deletes the throwaway branch on success, on refusal after the branch was created, and when interrupted. A stubbed-`gh` test asserts the branch-delete call in each of the three cases, and that no delete call is made when the branch was never created. (R21)
- [ ] The record contains the response code, the creator login, the creator id and type, the commit, the context and the time, and nothing else from the token's environment. A test checks every one of those fields is present for the success fixture. (R21)
- [ ] Canary test: the stubbed run sets the token variable to a unique canary value, and the test asserts the canary appears nowhere in the probe's standard output, standard error, the written record, or the stubbed `gh`'s logged arguments, in the success fixture and in each refusal fixture. A deliberately leaking variant of the stub makes the same test fail, showing the check can fail. (R21)
- [ ] The probe has no option that posts a context beginning with `signoff/`; running `scripts/local-ci/post.sh` without the probe option exits non-zero with a usage message and makes no `gh` call. The exit codes 16, 17 and 18 are left unused here. (R21, R22)
- [ ] The probe was run once against tsukumogami/koto with the maintainer's token, and the pull request description contains the record: response code, creator login, creator id and type, commit, context and time, with no token value. The record shows the creator id equal to the expected account and a time earlier than the first gate change in the plan. (R21)
- [ ] If the real run is refused (403 or 404) or the creator id is not the expected account, this issue stops there: the pull request records the refusal and the exact permission to fix, states that the dependent gate issues (12 to 16) do not start until the maintainer fixes the token, and states that the equality layer is unaffected. The issue is not closed as done in that case. (R21)
- [ ] After the real run, the throwaway branch no longer exists in tsukumogami/koto (`gh api repos/tsukumogami/koto/git/ref/heads/<branch>` returns 404), and no `signoff/` status exists on any commit the probe touched. (R21)
- [ ] The change set edits no file under `.github/workflows`, and it changes no ruleset, branch protection, repository variable or token; the token permission is stated, not applied. (R21)
- [ ] `scripts/check-bash-floor.sh` passes for `scripts/local-ci/post.sh`, and the unit tests run with the repository's existing test entry point and pass on Linux. (R36)

**Dependencies**: Blocked by <<ISSUE:7>>, <<ISSUE:10>>, <<ISSUE:17>>

### Issue 12: feat(local-ci): post a platform signoff after a green run

**Repo**: tsukumogami/shirabe

**Group**: gate-support

**Goal**: Add `--post`, `--pr` and `--head-wait-secs` to the runner so that a green full run waits for the tested commit to be a pull request head, posts `signoff/linux` or `signoff/macos` through `gh api` with a fixed description, writes the local record, and reports whether the hosted decision was already made. This issue also adds the promote and post steps to the `/work-on` verification state that Issue 17 wired to the runner, run by the workflow engine and never by an agent's instruction (R12b). Before any code, the design states: exactly what the staging ref is, who can push to it and when it is deleted; evidence that a push to it starts no hosted workflow run in shirabe or koto, read from every workflow's triggers, push filters and concurrency groups; what promotion is in git terms (the pull request branch is moved to exactly the tested commit) and that it refuses when the branch moved in between; and that the post uses the result Issue 17 stored for that commit, so posting never starts a second run. In the verification record a failed post and a runner refusal are distinct outcomes, each with its reason, and each leaves the change to the full hosted run; a pass with no covered unit is recorded as no coverage and posts nothing. A commit already posted for is not posted for again. The post reads the stored result's own account of what it is evidence of: the default-branch commit it was merged with goes into what is posted, and a result produced under a different map, runner or tool pins than the ones in force at posting is treated as covering only the units it ran, never as a signoff for units added or changed since.

**Acceptance Criteria**:

- [ ] On Linux, a fixture run where every selected unit passes, the tested commit is the head of a pull request from the base repository, and the stubbed `gh` accepts the call, exits 0 and the stub records exactly one `POST` to the commit-status endpoint for the tested commit with `state=success` and `context=signoff/linux`. Without `--post`, the same fully green run records no `gh` call to the status endpoint, and no flag combination posts without running the units. (R11, R22)
- [ ] The context is chosen by the platform the runner is on and no option selects another: on Linux the one status call carries `signoff/linux`, on a stubbed macOS platform it carries `signoff/macos`, and a fixture that forces the other platform's context through the internal post function exits 16 with a message naming the platform mismatch and no status call in the stub. (R22)
- [ ] A run with `--post` in which a unit failed keeps exit code 1, and one in which a selected unit was not run keeps exit code 13; in both the stub records no status call and the output says nothing was posted. Each of these fixtures, where the run itself is green or never starts, exits 16 with a message naming the cause and no status call in the stub: the pull request's head moved past the tested commit before the post; `--commit <id> --unpushed --post`; `--unit <id> --post`, which is refused before any unit runs. (R23)
- [ ] The runner posts only for a repository whose default-branch side of the merge holds `.github/signoff-gate.json`. Fixture with the file on the default-branch side: the post proceeds. Fixture without it: `--post` exits 16 naming that the gate configuration file is missing on the default branch, and the stub records no status call. Fixture where the pull request itself adds the file and the default-branch side lacks it: `--post` exits 16 and the stub records no status call. (R22, R23)
- [ ] The description sent to the API is at most 140 characters and contains the runner version, the platform, the short ids of the tested commit and of the merged default-branch commit, the unit count and the duration. A fixture with long values (a long version string, a duration over an hour) still produces at most 140 characters and keeps the commit ids. (R31)
- [ ] With the stub reporting no pull request for the commit, `--post --head-wait-secs 2` exits 18 after about 2 seconds with nothing posted; with `--pr <n>` naming a pull request whose head is another commit, or a pull request from a fork, it also exits 18. With the default, the wait bound is 600 seconds (read from the usage text or the parsed default). (R22, R23)
- [ ] The slot is released before the head wait: in a fixture where the wait runs for several seconds, a second runner started during that wait obtains the slot (it does not exit 14). (R34)
- [ ] When the stub returns an HTTP error for the status call, the runner exits 17, writes a message naming the API failure, and does not report the post as done. (R22)
- [ ] After a successful post the runner writes a record file with the tested commit, the default-branch commit, the platform, the tool versions, and each unit with its duration, and a failed or refused post leaves no record claiming a post. (R31)
- [ ] After posting, the runner prints whether the hosted decision for that commit was already made, derived from read-only run and job endpoints on the stub: one fixture where the deciding job had finished before the post (output says decided, so the signoff takes effect only on a restarted run) and one where it had not (output says not yet decided). Neither case calls a write endpoint beyond the one status post. (R30)
- [ ] `--post` is added to the usage text with `--pr` and `--head-wait-secs`, and the exit codes 16, 17 and 18 are in the runner's documented exit-code table with the meanings from the design; no existing code (0, 1, 2, 10 to 15) changes meaning. (R2, R22, R23)
- [ ] `docs/guides/local-ci.md` documents `--post`, `--pr`, `--head-wait-secs` with its 600 second default, and exit codes 16, 17 and 18, and the guide's option list still equals the runner's `--help` output (a check comparing the two passes, and fails on a fixture where one flag is dropped from the guide). (R1, R22, R23)
- [ ] The new and changed shirabe scripts pass `scripts/check-bash-floor.sh` (the bash 3.2 floor check). (R36)
- [ ] The change set edits no file under `.github/workflows`. (R35)

**Dependencies**: Blocked by <<ISSUE:11>>

### Issue 13: feat(ci): drift-check rules for the required check and the gate's conditions

**Repo**: tsukumogami/shirabe

**Group**: gate-support

**Goal**: Add rules 7 and 8 of the drift check, with fixtures, and expose from the coverage reader the units each job runs with their class and `tree_only` value.

**Acceptance Criteria**:

- [ ] Rule 7, failing fixture: a workflow whose `local_ci.required_check` names job `validate`, with another job in that workflow missing from `validate`'s `needs`, makes the check exit non-zero and print the name of the missing job. A fixture where every job is in `needs` passes this rule. (R19, R26)
- [ ] Rule 7, failing fixture: two jobs across the repository's pull-request workflows (one in the required check's workflow, one in another pull-request workflow) both report under the required check's name; the check exits non-zero and names both jobs. A fixture with exactly one such job passes. A job's reporting name is its `name:` when set and its id otherwise. (R19, R26)
- [ ] Rule 8, failing fixture: a job that runs only linux-bound units and carries the neutral condition (`!cancelled() && needs.decide.outputs.linux != 'true' && needs.decide.outputs.macos != 'true'`) fails, naming the job and the expected condition. (R25)
- [ ] Rule 8, failing fixture: a job that runs only neutral units and carries the linux-bound condition (`!cancelled() && needs.decide.outputs.linux != 'true'`) fails, naming the job and the expected condition. A job that runs both a neutral and a linux-bound unit must carry the linux-bound condition, and a fixture with the neutral condition on such a job fails. (R25)
- [ ] Rule 8, failing fixtures: a job that runs a coverable unit and has no `if:` or no `needs: decide` fails; a job that runs only an audit unit declared `tree_only: false` and carries a condition fails; a job matched by a `hosted_only` entry that carries a condition fails. (R25)
- [ ] Rule 8, failing fixture: a job whose `if:` differs from the fixed text by one altered token (for example `!= 'false'` in place of `!= 'true'`, or a missing `!cancelled() &&`) fails. The comparison is on exact text after YAML parsing, so a fixture that only changes whitespace between `${{` and the expression is decided by a stated, tested rule. (R25)
- [ ] Rule 8 uses exactly these three fixed lines, each with `needs: decide`: linux-bound units and the Linux leg of a per-platform unit get `${{ !cancelled() && needs.decide.outputs.linux != 'true' }}`; neutral units get `${{ !cancelled() && needs.decide.outputs.linux != 'true' && needs.decide.outputs.macos != 'true' }}`; the macOS leg of a per-platform unit gets `${{ !cancelled() && needs.decide.outputs.macos != 'true' }}`. A fixture with a per-platform unit whose Linux and macOS legs are separate jobs passes with the Linux and macOS conditions respectively, and fails if the two conditions are swapped. (R25)
- [ ] Passing fixture: a job whose id and display name were changed, running the same script with the correct class condition and `needs: decide`, passes rules 7 and 8, so matching stays by script path and never by job name. (R19, R25)
- [ ] Inert states: run against a fixture repository whose map has no `local_ci.required_check` and which has no `.github/signoff-gate.json`, the check reports no rule 7 or rule 8 finding, even when the fixture's jobs have no conditions and no `decide` job. Setting only `required_check`, or only adding the gate configuration file, turns on only the matching rule. The shirabe repository's own checkout, once its map and workflows are checked, reports no rule 7 or 8 finding. (R19, R35)
- [ ] The reader exposes a documented function that takes a job and returns the units it runs, each with `id`, `class` and `tree_only` (default true, class default `linux-bound`). A test checks it for a job running one neutral unit, a job running a unit declared `tree_only: false`, a job running no unit (hosted-only), and a job with a macOS runner running a per-platform unit. (R25, R26)
- [ ] The fixture suite for rules 7 and 8 runs under the repository's existing test runner and exits 0 only when every failing fixture is rejected for the named rule and the passing fixture is accepted; removing the rule 7 or rule 8 code makes it exit non-zero. (R19)
- [ ] The new and changed shirabe scripts pass `scripts/check-bash-floor.sh`. (R36)
- [ ] The change set edits no file under `.github/workflows`, and adds no `required_check` entry to shirabe's map. (R35)

**Dependencies**: Blocked by <<ISSUE:11>>

### Issue 14: feat(ci): gate configuration, deciding script and required-check script

**Repo**: tsukumogami/koto

**Group**: gate

**Goal**: Add `.github/signoff-gate.json`, `scripts/ci/signoff-decide.sh` and `scripts/ci/required-check.sh` to koto, each with fixture tests covering every validity, coverage and required-check case, without editing a workflow file.

**Acceptance Criteria**:

- [ ] `.github/signoff-gate.json` parses as JSON and holds the maintainer's numeric account id, the wait in seconds (default 30), the list of gate paths (the workflow files, the map, the configuration file, and the scripts the gate reads), and the list of pre-existing skip conditions, each entry holding the exact `if:` text and a predicate over the event. A fixture test fails when any of these keys is missing or has the wrong type. (R24, R25, R26)
- [ ] Validity fixtures for `signoff-decide.sh`, each run with the variable set to `enabled`, give empty outputs for: newest status failed; an older success followed by a newer pending status; an older success followed by a newer failed status; a success created by another account; a success created by an account with the maintainer's login and a different account id; a pull request authored by another account; a head repository that differs from the base; a missing head repository; and a status read that fails. A fixture where every condition holds gives the output for that platform set to `true`. (R24)
- [ ] Ids are compared as numbers, not text: a fixture whose creator id is the configured id written with a leading zero or as a string of another form is handled by the numeric rule, and one that differs only in a trailing digit gives empty outputs. (R24)
- [ ] Coverage fixtures: a valid `signoff/macos` alone gives `macos=true` and an empty `linux`; a valid `signoff/linux` gives `linux=true`; a per-platform fixture with both contexts valid gives both outputs and with one valid gives only that one. A pull request that changes a file on the gate-paths list (a workflow file, the map, the configuration, a gate script) gets empty outputs even with both signoffs valid. (R25)
- [ ] The changed-file list comes from `git diff --name-only --no-renames` against the first parent of the merge commit; a fixture where the diff command fails or returns a truncated list gives empty outputs, and a fixture with a rename into a gate path from a non-gate path is treated as touching the gate path. (R25)
- [ ] Dormancy and event fixtures: with `SIGNOFF_GATE` unset, empty, `Enabled`, `true` or any value other than `enabled`, the outputs are empty even with a valid signoff. A push event emits nothing. A fork event and an other-author event are decided with no API call, shown by a fixture whose API stub records calls and records none. (R27, R28, R29)
- [ ] Wait fixtures: with no signoff the script reads statuses repeatedly and decides within the configured wait; the default is 30, a configured value above 120 is capped at 120, and 0 reads once. A fork event and an other-author event return without any wait. A signoff that appears during the wait is picked up, and one that never appears gives empty outputs at the end of the wait. (R30)
- [ ] The run summary written by the deciding script shows, for each decision, the status creator, its time and its description, and the units let skip. The description is cut to a fixed maximum length and stripped of control characters, and a fixture whose description contains a newline and a workflow-command sequence produces a summary with neither. (R31)
- [ ] Event fields reach both scripts only through environment variables: a test greps the two scripts and finds no interpolation of an event field into a command line, and a fixture whose pull request title or branch name holds shell metacharacters runs without effect. (R24)
- [ ] Dormant-mode fixtures for `required-check.sh`: with `SIGNOFF_GATE` unset, empty, or any value other than `enabled`, the script gives the result koto's required check gives today for every fixture, including a run with a cancelled job, a run with a skipped job among the jobs today's check only requires not to fail, a skipped job among those named in `dormant_must_succeed` (fails, as today), and a failed job that today's check does not read (passes, as today). A table-driven test compares the script's dormant result with the current inline rule over every combination of success, failure, skipped and cancelled for one job of each kind. The drift check fails when a name in `dormant_must_succeed` matches no job. (R29)
- [ ] The fixtures in the next two items run with `SIGNOFF_GATE=enabled`. Fixtures for `required-check.sh` fail for each of: a skipped job with no valid signoff; a skipped job outside the covered set; a job skipped by a condition not on the committed list; a cancelled job; a failed `decide`; and a reader error while a skip needs justifying. A unit with `tree_only: false` whose job is skipped also fails. (R26, R27)
- [ ] Fixtures for `required-check.sh` pass for: all jobs succeeded; covered jobs skipped under a valid signoff; a job skipped by a listed condition whose predicate holds for the event; a job skipped by a listed condition whose predicate does not hold fails. On a push event no skip passes. (R26, R27, R28)
- [ ] The script loads its own copy, the configuration and the map from the first parent of the merge commit, so a fixture where the pull request's own configuration differs from the first parent's is decided by the first parent's. The script keeps no list of job names of its own: it judges exactly the jobs in the needs results it is given, compares them with the jobs the reader finds in the workflow file, and fails on a fixture where the workflow has a job the needs results lack. (R26, R27)
- [ ] The scripts pass `bash -n` and `shellcheck` if the repository runs it, the fixture tests run in the repository's existing test command, and the change set edits no file under `.github/workflows`. (R26, R35)

**Dependencies**: Blocked by <<ISSUE:12>>, <<ISSUE:13>>

### Issue 15: feat(ci): release guard script

**Repo**: tsukumogami/koto

**Group**: gate

**Goal**: Add `scripts/ci/release-guard.sh` to koto, with fixture tests that use a stubbed `gh`, so a release can be refused unless the tagged commit's push run of the required check on the default branch concluded successfully.

**Acceptance Criteria**:

- [ ] With a stubbed `gh` reporting the tagged commit as reachable from the default branch and a completed push-event run of the required check from GitHub Actions with conclusion `success`, the script exits 0. (R32)
- [ ] With the same setup but conclusion `failure`, the script exits non-zero and its output states the conclusion it found. (R32)
- [ ] With conclusion `cancelled`, the script exits non-zero; a cancelled run is never treated as passing. (R32)
- [ ] With the matching run still `in_progress` for longer than the wait bound, the script stops waiting and exits non-zero. The fixture sets the bound through a documented environment variable or option so the case finishes in seconds. (R32)
- [ ] With the matching run `in_progress` at first and `success` on a later poll within the bound, the script exits 0. (R32)
- [ ] The wait bound has a documented default and is stated in the script's header comment; the script never waits without a bound. (R32)
- [ ] With no run of the required check for the commit, the script exits non-zero with a message that names the missing run (the check name, the commit and the push event on the default branch). It does not report success or a generic error. (R32)
- [ ] With a tag on a commit that is not reachable from the default branch, the script exits non-zero even when a successful pull-request-event run of the required check exists for that commit. (R32)
- [ ] With a successful check named like the required check that is not reported by GitHub Actions (for example a commit status or an app other than GitHub Actions), the script ignores it, and with no genuine run present it fails as in the missing-run case. (R32)
- [ ] When the stubbed `gh` returns an error or unparseable output, the script exits non-zero (it fails closed). (R32)
- [ ] The script calls `gh` only for read operations (no POST, PATCH, PUT or DELETE and no `gh release`), needs no more than read access to contents, checks and actions, and no fixture output or normal output contains the value of `GH_TOKEN`. (R32)
- [ ] The fixture test script runs on its own with no network and no real `gh`, exits 0 when every case passes and 1 otherwise, and flipping any one fixture's expected result makes it exit 1. (R32)
- [ ] The change set edits no file under `.github/workflows`. (R32)

**Dependencies**: Blocked by <<ISSUE:12>>

### Issue 16: ci: wire the dormant gate into koto's workflows and publish the maintainer's guide

**Repo**: tsukumogami/koto

**Group**: gate

**Goal**: Edits workflow files (files under .github/workflows in koto). In one change to koto, add the `decide` job, the fixed conditions on each coverable job, the scripted `validate` with every job in its needs, the renamed documentation job, the release guard job and `required_check` in the map, bump the runner pin, and publish `docs/guides/signoff-gate.md` with the maintainer's procedure, all with the gate dormant.

**Acceptance Criteria**:

- [ ] This is one of the three issues in the plan that edit files under `.github/workflows`; the edits are limited to: the `decide` job, `needs: decide` and the fixed condition for its class on each coverable job, `validate`'s needs and steps, the renamed job in the documentation workflow, the guard job in the release workflow, and explicit per-job permissions on the new jobs. The diff of `.github/workflows` shows no other change. (R25, R26, R32, R33)
- [ ] The change is rebased on the default branch's current workflow files immediately before it is marked ready, since another effort is editing the same files. (R35)
- [ ] The drift check, run by hand from the bumped pin on the change, reports no finding with rules 7 and 8 active. Each of these fixture copies of the workflow makes it fail, naming the job: a job missing from `validate`'s needs (including `bash-sh-reproduction`); a coverable job with a condition of a more permissive class than its units; a coverable job with no `needs: decide`; an audit or hosted-only job given either line. `validate` lists `bash-sh-reproduction` in its needs in the committed state. (R19, R25, R26)
- [ ] `validate` keeps `if: always()`, needs `decide` and every other job in the workflow, and its only step is one call to the required-check script with the needs results, the event name, the draft flag, `decide`'s two outputs, the workflow file, the map and the gate configuration; no inline result comparison remains. (R26)
- [ ] The `decide` job, the `validate` job and the release guard job each set their own `permissions`, and none of them, in any workflow, grants a write scope. `decide` reads contents, pull requests and statuses; `validate` reads contents; the guard reads contents, checks and actions. (R26, R32)
- [ ] `decide` and `validate` run the deciding script, the required-check script, the gate configuration and the map from the merge commit's first parent, not from the pull request's own tree. A fixture or workflow read shows the checkout step and the paths used, and a pull request edit to those files takes no part in its own decision. (R25, R26)
- [ ] After the change, exactly one job across koto's pull-request workflows reports under the name `validate`: the documentation workflow's job has a different name, and the drift check's rule 7 passes. The release workflow's `build` jobs need the new guard job, and the guard runs before any publishing step. (R26, R32)
- [ ] The map has `required_check` set to `validate`, and the runner pin names a shirabe commit that is on shirabe's default branch and contains drift rules 7 and 8 and the post; the wrapper's ancestor check and the hosted drift check both pass on it. (R19, R22, R26)
- [ ] The required check is dormant too: with `SIGNOFF_GATE` unset, `validate` gives today's result for a run with a cancelled job and for a failure of `bash-sh-reproduction`, shown by the dormant-mode fixtures run against the committed workflow and configuration. (R29)
- [ ] The gate is dormant: the change sets no repository variable and no other setting. With `SIGNOFF_GATE` unset, running the deciding script on a recorded maintainer pull-request event that carries a valid signoff status emits empty outputs for both platforms, and the job conditions evaluated with that output select every job. A real maintainer pull request on the change, carrying a valid signoff, shows every job running. (R29)
- [ ] The pull request links a real unsigned maintainer pull request whose hosted run shows every job running. It also links either a real fork pull request showing every job running, or, when none can be opened, the dry run: the validity logic run against a recorded fork event reports no valid signoff and an empty skip set, and the job conditions evaluated with that output select every job. (R27)
- [ ] The pull request links a push to the default branch where every job ran, or states that the push-run condition is checked by the fixture that gives an empty skip set for a push event, and the required check on a push accepts no skip. (R28)
- [ ] `docs/guides/signoff-gate.md` exists and contains: the self-attestation statement that a signoff attests only that a holder of the maintainer's token reported a passed local run on that platform for that commit, and that the maintainer and every agent post as one account and cannot be told apart; the test-then-promote order with the staging branch; what happens to a late signoff (it changes nothing in the attempt already decided and counts only when the run is started again); and the stricter required check, stating that it takes effect only with the enable step. (R29, R30, R31)
- [ ] The guide's maintainer's procedure lists the token step ("Commit statuses" set to "Read and write" for tsukumogami/koto, with the separate token recommended), the duplicate check name, the ruleset on `refs/heads/main` with rules `deletion`, `non_fast_forward` and `required_status_checks` requiring context `validate` with integration id 15368, strict policy off, and the bypass actor, the fork-run approval for all outside contributors, the `SIGNOFF_GATE` variable set to `enabled`, and the recommended tag ruleset. Each step has an exact change, a verification and an undo, and the guide lists the design's residual risks for the maintainer to accept. (R33)
- [ ] No script or workflow in the change set applies any of those settings: a search of the change for ruleset, branch protection, fork-approval, variable and token writes (`gh api` calls with a write method, `gh variable set`, `gh secret`) finds none. The guide states that the enable step's verification on a real pull request is what demonstrates R25 and R30, and nothing in the change set waits on it. (R33)

**Dependencies**: Blocked by <<ISSUE:14>>, <<ISSUE:15>>

### Issue 17: feat(work-on): run covered checks once, through the runner, in the verification state

**Repo**: tsukumogami/shirabe

**Group**: verify-step

**Goal**: Make the runner the `/work-on` verification state's way of running covered checks, run by the workflow engine itself, so a contributor's one local run is both the workflow's verdict and the evidence a later signoff rests on, and no check runs twice on the workstation. This is its own pull request: it changes what `/work-on` does on every run for every user of the skill, so it is reviewable and revertable alone. It posts no status; Issue 12 builds the post on this step.

**Acceptance Criteria**:

- [ ] The design's decision for this step is written before any code: how the verification state calls the runner, how the runner's record maps onto the verdict the later states read, that this step runs the runner on the local commit with no push of any kind (the staging ref and the promotion belong to Issue 12), how a stored result is reused, and how the rule that lets verification skip a local run when hosted jobs cover the same commands is reconciled so a change is never left with neither a local run nor a hosted one. The design's section on the one-run requirement is replaced by that decision in this change. (R12a, R12b)
- [ ] With no covered unit selected for a change, the verification state behaves exactly as today: every existing verification and work-on suite passes unchanged, and a run on a repository whose map has no `coverage` section executes the same commands, in the same tree, with the same result file as before. (R12)
- [ ] A check that has a coverage unit runs once, through the runner, on the clean merged copy of the commit, and not in the working tree. Its outcome reaches the verification record in the shape the later states already read (the per-command results, the verdict, the head it was run at), so no later state changes. A command with no coverage unit still runs as it does today, in the same verification run. (R12a)
- [ ] The dual run is shown gone with a before and after count on one fixture change that selects at least two covered checks and one uncovered command: before, each covered check's command is started twice across the verification step and a runner run; after, the record lists each check once and the count of commands started equals the number of checks. (R12a)
- [ ] The workflow engine performs the step itself: the runner call is an action or gate of the template's verification state, and the template's tests show a run going from a committed change to a passed verification with no agent-submitted evidence in between. No instruction in the skill's prose tells an agent to run the runner by hand as part of the workflow. (R12b)
- [ ] On a pass nothing is added to what the agent is shown. On a failed unit the run takes the path a verification failure takes today, carrying the unit's id and the tail of its output. (R12b)
- [ ] A runner refusal is its own outcome in the verification record and never a pass: a conflict with the default branch, a missing or mismatched pinned tool, no free slot, low disk, and a unit whose definition the commit changed each stop the run in the verification state with the runner's reason, and none falls back to the working-tree run as a pass. Each has a template test. (R12a, R12b)
- [ ] A commit is run once. The result is stored against the tested commit and the set of checks selected, and any later entry to the verification state at the same commit (a resumed session, a rewind, a later work item or fix round that added no commit, a second workflow run on the same pull request) reuses it and starts no check, shown by a template test that enters the state twice at one head and counts one run. A new commit on top is a new run. The default branch moving does not by itself start one, as it does not re-run a hosted pull-request run; the record says which default-branch commit the result was merged with. The commit alone decides whether a run starts. What a stored result is evidence of is narrower: it records the units it ran, the map's content at the default-branch commit it merged with, the runner's own commit and the tool pins it checked, and it covers those units only. A unit the default branch's map gained afterwards, or any unit after the runner or a pin changed, is not covered by it, and a test shows a stored result read against a later map reporting the added unit as not covered. (R12a)
- [ ] A pass adds nothing to the agent's context, and it is still recorded: the verification record a later state or a person reads shows which checks ran, through which path (the runner or the working tree), on which commit, merged with which default-branch commit, and each outcome. A run in which no covered unit was selected is recorded as no coverage, never as a covered pass. (R12b)
- [ ] The pull request states how the change reaches a user (a shirabe release carrying the template and scripts) and what happens with the koto versions the skill supports: the template's new state works on the skill's koto floor, or the skill's preflight refuses an older koto with a message naming the version needed, shown by the floor suite. (R12a)
- [ ] The extra time over today's verification is measured on shirabe for one change and stated in the pull request; the koto figure, with a shared build directory, is measured before koto's map turns the step on, and this change turns it on for no repository but shirabe. (R12a)
- [ ] The skill's evals and the template's suites are updated for the new state behaviour, the definition-of-done check for the work-on skill passes, and the new and edited scripts pass the bash 3.2 floor check. (R36)
- [ ] The change set edits no file under `.github/workflows`, posts no commit status and reads no signoff. (R35)

**Dependencies**: Blocked by <<ISSUE:7>>, <<ISSUE:18>>

### Issue 18: fix(local-ci): close the ways a local run can read green where a hosted run would not

**Repo**: tsukumogami/shirabe

**Group**: coverage

**Goal**: Close the eight gaps a review of the merged runner reproduced, before any coverage is added on top of it and before a run counts for anything (Issue 17). This is the first work of the coverage group: Issue 6 starts after it. Each gap gets a test that is seen failing before its fix.

**Acceptance Criteria**:

- [ ] Per-unit reads fail closed. Every field the runner reads for a unit (its argument array, timeout, process bound, container, env, tools, class and the changed decision) comes from one checked read that asserts each field's type; any failure of that read marks the unit not run, never run with a field missing. The count of selected units is validated as a number, and a failed read of it stops the run with a non-zero exit instead of running no unit and exiting 0. Tests force each read to fail, including through a full temporary directory on bash 3.2, and show: a unit that fails under its env does not pass, a unit pinned at a version not installed does not pass, a container unit does not run on the host, and a failing neutral unit is not reported as not covered. (R1, R7)
- [ ] Steps around a unit are not ignored. Until the runner executes `local_ci.setup`, the drift check reports any step that runs before a unit's step in the same job, and reports a job that runs more than one unit, so a hosted job whose earlier step changes the tree its unit sees cannot be declared as covered. Fixtures for both. (R19)
- [ ] A workflow-only edit cannot pass. The drift check runs on the merged tree as part of every runner run that selects at least one unit (as an always-selected unit, or as a step before a pass counts), so a commit that changes a hosted step and leaves the map alone does not exit 0. A fixture commit that edits only a workflow step shows the run not passing and naming the finding. (R7, R19)
- [ ] A tool only the tested commit adds does not change what an unchanged unit runs with. A unit's search path is built from the default branch's tools, or every unit is marked changed when the tools section differs; a fixture where the commit adds a tool whose directory holds a program named like a system one (for example `git`) shows the unchanged unit either running with the default path or reported as changed, and never passing silently under the added directory. (R5, R7)
- [ ] A tool's probe cannot be a script from the tested tree. A probe whose program is a tree-relative path is refused in validation with a message, on both sides, and the cached read-back of probe answers from files is removed so nothing a probe or unit writes can answer for a tool. (R5)
- [ ] The drift check allows only a listed set of `uses:` steps, and of `with:` keys on them, in a job that runs a unit: a tool-installing action not on the list, a checkout with `ref`, `submodules` or `lfs`, and any other action before the unit are findings. The list and its reasons are in the schema reference. Fixtures for each. (R19)
- [ ] The caller's git configuration does not reach the tested tree. The runner's own git calls and both clones run with the global and system configuration off; a fixture with `core.autocrlf` set in the caller's global configuration shows a script in the tested tree with unchanged line endings. (R6)
- [ ] The guide and the schema reference say what a run record is and is not: it is evidence of what an honest run did, the pristine source and the record directory are writable by the same user the units run as, so a record is not evidence against a hostile author, and the later gate relies on the signoff's creator and the pull request's author being the maintainer, not on the record resisting tampering. (R31)
- [ ] An unknown key on a unit and a tool's `sha256` are compared, not dropped, when deciding whether a definition changed; and the guide's sentence about which fields are compared matches the code. (R7)
- [ ] Every runner, drift-check and supervisor suite passes at the head, the new and edited suites pass under bash 3.2, and the change set edits no file under `.github/workflows`. (R36)

**Dependencies**: Blocked by <<ISSUE:5>>

## Dependency Graph

```mermaid
graph TD
    subgraph SR["shirabe / runner"]
        I1["Issue 1: extract supervisor library"]
        I2["Issue 2: runner core"]
        I3["Issue 3: environment, pins, bounds"]
        I4["Issue 4: reader and drift check"]
        I5["Issue 5: guide and seed coverage"]
    end
    subgraph SC["shirabe / coverage"]
        I18["Issue 18: close the runner's known gaps"]
        I6["Issue 6: entry scripts and full coverage"]
        I7["Issue 7: workflow edits (shirabe)"]
    end
    subgraph KE["koto / equality"]
        I8["Issue 8: entry scripts and tool pins"]
        I9["Issue 9: wrapper, pin and coverage"]
        I10["Issue 10: toolchain and workflow edits (koto)"]
    end
    subgraph SV["shirabe / verify-step"]
        I17["Issue 17: runner as the verification step"]
    end
    subgraph SG["shirabe / gate-support"]
        I11["Issue 11: status probe and token check"]
        I12["Issue 12: post a signoff"]
        I13["Issue 13: drift rules 7 and 8"]
    end
    subgraph KG["koto / gate"]
        I14["Issue 14: gate config and scripts"]
        I15["Issue 15: release guard script"]
        I16["Issue 16: gate workflow edits and guide"]
    end
    I1 --> I2
    I2 --> I3
    I2 --> I4
    I3 --> I5
    I4 --> I5
    I5 --> I18
    I18 --> I6
    I6 --> I7
    I5 --> I8
    I8 --> I9
    I6 --> I9
    I9 --> I10
    I7 --> I17
    I17 --> I11
    I10 --> I11
    I11 --> I12
    I11 --> I13
    I12 --> I14
    I13 --> I14
    I12 --> I15
    I14 --> I16
    I15 --> I16

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4

    class I1 ready
    class I2,I3,I4,I5,I6,I7,I8,I9,I10,I11,I12,I13,I14,I15,I16,I17,I18 blocked
```

**Legend**: Green = done, Blue = ready, Yellow = blocked

## Implementation Sequence

**Critical path**: Issue 1, 2, 3, 5, 8, 9, 10, 11, 12, 14, 16 (eleven issues).

**Pull request groups in merge order**:

1. `shirabe/runner` (Issues 1 to 5). No workflow edits. The runner is usable
   in shirabe when this merges.
2. `shirabe/coverage` (Issue 18, then Issues 6 and 7, worked in that order
   whatever their numbers), then `koto/equality` (Issues 8 to 10). The two
   were planned in parallel; koto's list-entry layout means its map can only
   be checked by a drift check that reads suite lists and a runner that runs
   declared setup, both of which Issue 6 adds in shirabe, so koto's group now
   starts after `shirabe/coverage` has merged. `shirabe/verify-step` and
   `koto/equality` can then run in parallel.
   Issue 18 closes the gaps a review of the merged runner found, so no
   coverage is added on a runner that can read green where a hosted run would
   not, and Issue 17 cannot start before it. Each ends with its one workflow-editing issue and carries the
   equality evidence: a real runner run passing on a commit whose hosted run
   is green and one failing on a deliberately broken commit, and for koto the
   clean-clone test run that no longer shows 37 failures.
3. `shirabe/verify-step` (Issue 17). No workflow edits. Its own pull request,
   after `shirabe/coverage` has merged: the runner becomes the verification
   state's way of running covered checks, once, run by the workflow engine.
4. `shirabe/gate-support` (Issues 11 to 13). No workflow edits. Merges only
   after `koto/equality` and `shirabe/verify-step` have merged, so the post is
   built on the wired step, and stops at Issue 11 if the token check is
   refused.
5. `koto/gate` (Issues 14 to 16). Ends with the last workflow-editing issue
   and merges with the gate dormant.

**Merges gate the order.** Merging is the maintainer's step. Each group's
branch is cut from the default branch once the groups it waits on have merged,
so the work pauses five times for a merge: after `shirabe/runner`, after the
two groups in step 2, after `shirabe/verify-step`, after
`shirabe/gate-support`, and after `koto/gate`. A
group is built, reviewed and green before it is offered for merge, and the two
groups in step 2 are offered together, so each pause asks for as few merges as
the order allows. The token check in Issue 11 needs the maintainer to have
granted the permission, and nothing else from outside the plan.

**koto's workflow layout changed after this plan was written.** koto's main
pull-request workflow is now six jobs and the aggregator (`tests`,
`static-checks`, `debug-suites`, `msrv`, `release-suites`,
`cloud-integration`, `validate`). The individual checks are entries in
`scripts/ci/static-checks.list`, `debug-suites.list` and `release-suites.list`,
run by `scripts/ci/run-suites.sh`; the two plugin workflows are one job each
with their own list; the aggregator requires exact success from five jobs; and
`scripts/check-workflow-reservations.sh` with `run-suites_test.sh` pins the
list entries. Issues 8 to 10 and 14 to 16 are detailed against that layout
before they start: a coverage unit in koto is a list entry, not a job, so the
drift check has to read the list files a job runs, an entry script per unit
may already exist as a list entry, and a job that holds entries of more than
one platform class can't be skipped by a job-level condition alone. How a
signoff skips entries inside a shared job (a condition on the whole job using
its most restrictive class, or the suite runner reading which classes are
covered) is decided in the design before Issue 14, and the design is amended
then. What a read of koto's default branch found, for that decision: every
list job mixes classes (the static list is mostly neutral with a draft-gated
and a time-varying entry; the debug list has one neutral and two linux-bound
entries; the release list has seven compatibility entries, one linux-bound
entry and four cost entries), so a job-level condition fits only the `tests`
and `msrv` jobs and the two small plugin workflows; the suite runner has no
way to skip an entry and exits 2 when nothing is left to run; the aggregator
requires exact success from five jobs, so a skipped job turns it red until its
result check is rewritten; and the pinning of entry names, order and events
per list (not command text) is enforced on every pull request, because
`scripts/ci/run-suites_test.sh` and `scripts/check-workflow-reservations_test.sh`
are themselves entries of the static list and cover the two plugin lists as
well. So a change here that adds or renames an entry, or adds an option to the
suite runner, updates the pinned names in the same commit or the static job
goes red. What no hosted job does is run `scripts/check-workflow-reservations.sh`
itself, and that script does not read the two plugin workflow files, so a
change that drops the step running a plugin list fails nothing.

**Parallel work**: Issues 3 and 4 after Issue 2; the shirabe coverage chain
and the koto equality chain after Issue 5; Issues 12 and 13 after Issue 11;
Issues 14 and 15 after Issue 12 (Issue 14 also waits for Issue 13).

**Before `shirabe/gate-support` starts**, the maintainer grants the local
token the commit-status permission on koto (step 1 of the maintainer's
procedure in the design). Every other maintainer step follows Issue 16.

**After Issue 16**, the gate changes nothing until the maintainer completes
the procedure in the guide. Extending the gate to shirabe, or adding macOS
signoffs for shirabe's or niwa's macOS jobs, is not part of this plan; the
requirements record it as a later decision against measured waits.
