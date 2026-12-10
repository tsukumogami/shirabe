---
schema: prd/v1
status: Done
problem: |
  A test run on a contributor's machine can't predict what hosted CI will say
  about a pushed commit in koto or shirabe. The local check lists reach a small
  part of the hosted jobs, koto's compiler version floats, nothing tests a clean
  copy of the commit merged with the default branch, and the environment
  differs. Deterministic failures are found on hosted runners, behind a queue,
  and no local result can stand in for a hosted job.
goals: |
  One command tells a contributor what hosted CI would say about a commit, and a
  hosted check keeps that equality from drifting. In koto, the maintainer's own
  pull request that passed the local run on a platform skips the hosted jobs
  that run covers, while fork pull requests and unsigned pull requests get every
  hosted job they get today.
absorbed:
  - docs/briefs/BRIEF-local-signoff.md
---

# PRD: Local signoff

## Status

Done

Absorbed [BRIEF-local-signoff](docs/briefs/BRIEF-local-signoff.md); carried in Absorbed Brief.

Amended during design: R25 now sends a pull request that changes the gate's
own files to the full hosted run, and R26, R27 and R29 say that the stricter
required check applies only once the gate is enabled.

Closed partly delivered. shirabe's equality layer shipped (shirabe#2348 and
shirabe#2398). koto's equality layer and the koto signoff gate (R21 to R33)
were not built: after the CI throughput work koto's pull-request CI waits a
median 2 seconds for a runner, too little for a gate to cut (see
[the impact report](../measurement/ci-throughput-impact/README.md) and the
design's Implementation Record).

## Absorbed Brief

The feature exists because a test run on a contributor's machine can't be
trusted to say what hosted CI will say about a commit in koto or shirabe, so
failures a workstation could have found wait in the hosted queue, and no local
result is good enough to stand in for a hosted job. The brief traced that to
four gaps: the local run reaches a small part of what hosted CI runs, builds
with a different compiler, tests a different tree, and runs in a different
environment. This document's Problem Statement states them in full, with the
measurements.

The outcome it asked for is a contributor who runs one command and learns what
hosted CI would say, an equality that a hosted check keeps from drifting, and,
in koto only, a maintainer whose passed local run on a platform lets the hosted
jobs it covers be skipped while everyone else sees no change. Those are the
Goals. Its six journeys (an agent about to push, the maintainer signing off on
Linux, the maintainer on a Mac, an outside contributor with a fork, a
contributor adding a hosted check, the maintainer turning the gate on) are the
first six User Stories; three more were added for the risks the gate brings.

Its boundary fixed the order (the local run and its coverage first and usable
alone, the koto gate last), gave every covered check a platform class, and kept
out a gate for shirabe, macOS signoffs for shirabe's and niwa's macOS jobs, any
change in niwa, containerized Linux runs on macOS, applying repository
settings, and the work on job count and run cancellation. Those are this
document's Requirements and Out of Scope, which also carry the wait-time
thresholds for the later shirabe decision.

## Problem Statement

One maintainer authors nearly every pull request in koto and shirabe, mostly
through coding agents, and each push waits on hosted CI. A full shirabe push
takes 39 to 46 minutes at the median although its longest job takes 20. koto
takes 21 minutes on a quiet day and 40 to 46 on a day shirabe is busy. The queue
forms in bursts, when several pushes land close together.

Much of what waits didn't need a hosted runner to be found. In a sample of 31
shirabe pushes, 17 had a failed job, and 13 of those came from one branch
repeating the same deterministic failures. A run on the contributor's machine
would have caught them if it could be trusted to say what hosted CI will say.
It can't, for four reasons:

- **Coverage.** koto's local check list fully reaches about 5 of the 21 hosted
  Linux checks that need no secret. shirabe's holds 4 commands against about 80
  hosted job definitions. Twelve of koto's 21 checks and about ten shirabe jobs
  keep logic inline in workflow files, where no local command can call it.
- **Compiler.** koto's hosted jobs install the current stable Rust and the
  repository pins no version. Formatting and lint results depend on the version.
- **Tree.** Hosted CI tests the pushed commit merged with the default branch,
  from a clean checkout. A local run tests the working directory.
- **Environment.** koto's default branch, green on hosted CI, gave 37 test
  failures from a fresh clone with a scrubbed environment. The causes were a
  group-writable file-permission default and the serial test runner that koto's
  test script falls back to, without saying so, when the hosted one is absent.

Because the local result can't be trusted, it can't stand in for a hosted job
either. A `signoff` commit status posted after a local run, as spiceai/spiceai
and taranis-ai/taranis-ai use, would today vouch for a run that doesn't equal
the one it replaces.

Letting a local result stand in for hosted jobs also brings risks the feature
has to answer, not only note. The status can arrive after hosted CI has started.
The maintainer and every agent post through one token as one account, so the
status is the account's own word. For a signed-off change the first full hosted
run happens after merge, and koto's release path doesn't check that the default
branch is green. Several agent worktrees may run the local suite at once on a
workstation where one cold koto build costs about 86 seconds and 19 GB.

## Goals

- A contributor (the maintainer, a coding agent, or an outside contributor with
  a clone) runs one command and learns what hosted CI would say about a commit.
  The command is useful alone: it posts nothing and needs no repository setting.
- The equality between the local run and the hosted run is kept by a hosted
  check, not assumed.
- In koto, the maintainer's own pull request that passed the local run on a
  platform carries a signoff for that platform, and the hosted jobs that run
  covers are skipped for that commit.
- Nothing changes for anyone else. A fork pull request and any pull request
  without a valid signoff get every hosted job they get today, and nothing
  changes for anyone until the maintainer completes a written procedure.

## User Stories

- As a coding agent about to push a koto or shirabe change, I want to run the
  checks hosted CI would run, on a clean copy of my commit merged with the
  default branch, so that I fix a deterministic failure before it reaches the
  hosted queue.
- As the maintainer on a Linux workstation with a koto pull request open from
  the base repository, I want to record a passed local run as a Linux signoff,
  so that the hosted Linux jobs it covers are skipped and I merge without
  waiting for them.
- As the maintainer working from a Mac, I want a passed local run there to
  cover only the checks that prove the same thing on any operating system, so
  that nothing is accepted for Linux on the Mac's word.
- As an outside contributor with a fork pull request, I want every hosted job
  to run exactly as it does today, so that the gate costs me nothing and gives
  me nothing to forge.
- As a contributor adding a hosted check, I want a hosted check to fail and
  name my job when the local run doesn't reach it, so that the local run still
  equals the hosted one after my change.
- As the maintainer, I want a written procedure for the settings only I can
  change, each with a way to verify and undo it, so that the gate stays dormant
  until I turn it on and I can confirm it on a real pull request.
- As the maintainer who posted a signoff a moment after pushing, I want a late
  signoff to leave the hosted run intact and the required check resolving, so
  that the worst case is the full hosted run I would have had anyway.
- As the maintainer cutting a koto release, I want the release to refuse a
  commit whose full hosted run hasn't passed, so that a signed-off change that
  breaks the default branch can't ship.
- As one of several agents sharing a workstation, I want the local run to wait
  its turn or refuse cleanly when the machine is full, so that parallel runs
  don't exhaust the disk or distort each other's results.

## Requirements

Terms used below. A **coverage unit** is one hosted pull-request check that a
local run can stand in for, identified by the script it runs and the arguments
that select a distinct suite. The **map** is each repository's declaration of
its coverage units. The **runner** is the local command. The **equality layer**
is R1 to R20; the **gate** is R21 to R33 and applies to koto only.

### The runner

- **R1. One standalone command.** A contributor in a checkout of koto or
  shirabe runs one command. Each selected unit ends in one of four outcomes:
  *passed*, *failed*, *not run* (it could not be started, for example because
  a pinned tool is missing), or *not covered on this platform* (its platform
  class says this machine can't stand in for it). The command exits zero when
  every selected unit either passed or is not covered on this platform, and
  non-zero when any unit failed or was not run. It needs no workflow session,
  no token for a public repository, and no repository setting. The runner's
  code lives in shirabe, extends the existing verification-map supervisor, and
  koto uses the same runner.
- **R2. It tests a commit, never a working directory.** By default the runner
  resolves the current branch's pushed head from the remote and tests that
  commit. It refuses to run when the branch has no pushed head or the local
  head differs from the pushed head. On request it tests a named local commit
  that is not pushed; that run's report says the commit is unpushed, and no
  signoff can be posted from it. Each refusal in R2, R4, R23 and R34 has its
  own documented exit code and a message naming the cause.
- **R3. Clean copy.** The runner tests a fresh copy holding only the committed
  content of the commit. Uncommitted changes, untracked files and build output
  in the invoking checkout have no effect on the result.
- **R4. Merged with the default branch.** The runner fetches the default
  branch's current head from GitHub at run time and tests the commit merged
  with it, as a hosted pull-request run does. A merge conflict fails the run
  with a message naming it. The report records both commit ids.
- **R5. Pinned tools, no silent substitutes.** Each repository pins the version
  of every tool its coverage units need. Before running a unit the runner
  checks each tool that unit needs; when one is missing or at another version,
  the unit is reported as not run, naming the tool, the pinned version and the
  version found, and the run fails. No unit falls back to a different tool.
- **R6. Stated environment.** Each unit runs with only an allow-listed set of
  environment variables, the CI indicator variables set as hosted runners set
  them, a throwaway home directory, a fixed search path, and the file-creation
  mask hosted runners use (022). The invoking shell's other variables don't
  reach a unit. The allow-list, the search path and the mask are declared in
  one documented place the runner reads, and the report states the environment
  used.
- **R7. Same scripts.** The runner runs each unit by calling the entry script
  the hosted job calls, with the same arguments.
- **R8. Same selection.** For a given change the runner runs every coverage
  unit whose hosted job would run for that pull request. It takes the units
  declared on the default-branch side of the merge together with any the
  change adds, so a change can't remove the declaration of the check that
  would fail it, and a unit the change adds runs too. A unit declared on both
  sides keeps the class the default branch gives it.
- **R9. Platform-aware.** The runner runs on Linux and on macOS. On each it
  runs the units whose platform class (R14) it can cover there, and its report
  lists every selected unit it did not cover on this platform and why.
- **R10. Report.** The report lists, per unit, its outcome from R1, the reason
  for a *not run* or *not covered* outcome, and the unit's duration. It ends
  with the total wall time.
- **R11. No side effects.** A run without the posting option (R22) posts
  nothing to GitHub. A run changes nothing on the host outside its throwaway
  directory and any shared build output the contributor configured, and removes
  the throwaway directory when it finishes or is interrupted.
- **R12. Existing users of the map are unaffected until they opt in.** The
  verification step of the existing workflows keeps its behaviour for every
  repository that has not taken the step in R12a, and the map's existing
  `hosted` field keeps its meaning (a hosted job may stand in for a local
  command).
- **R12a. One local run, not two.** The maintainer's requirement, added after
  the first pull request of this work: a local run that backs a signoff must be
  the run the contributor's workflow already makes, never a second one beside
  it. Where a repository's coverage units include every command its
  verification step would select for a change, the verification step runs
  those checks once, through the runner, on the clean merged copy of the
  commit, and that one run is both the workflow's verdict and the evidence a
  signoff rests on. A command with no coverage unit still runs as it does
  today. No check runs twice on the workstation for one commit, shown by a run
  whose record lists each check once. A commit is run once per pull request:
  its result is stored against the commit and reused by every later step that
  reaches the same commit, and only a new commit on top starts a new run. The added cost over today's
  verification is bounded to the clean copy and its build: with a shared
  build directory configured, a koto run's extra time is measured and stated
  before the step is turned on there. The existing rule that lets the
  verification step skip a local run when hosted jobs cover the same commands
  is reconciled with this one, so a change is never left with neither a local
  run nor a hosted one.
- **R12b. The workflow does it, not the agent.** Also the maintainer's
  requirement: nothing in R12a depends on an agent carrying out instructions.
  The workflow engine itself pushes the commit to the staging ref, runs the
  runner, promotes the commit and posts the signoff, as it already starts and
  judges the verification run today. On success none of it reaches the
  agent's context. The agent is brought in only when a step fails: a failed
  check (with the unit and its output), a refusal (a conflict with the default
  branch, a missing or mismatched pinned tool, no free slot, low disk), or a
  post that did not land, each with what to do next. A signoff that cannot be
  posted is recorded with its reason and the change gets the full hosted run;
  no agent chooses to skip or to post one. No instruction file tells an agent
  to run the runner or post a status by hand as part of the workflow, shown by
  a workflow run that reaches a posted signoff with no agent-submitted
  evidence between the commit and the post.

### Coverage and drift

- **R13. One entry script per coverage unit.** Every coverage unit's logic is
  in a script in its repository that both the hosted workflow step and the
  runner call. No coverage unit keeps check logic inline in a workflow file.
- **R14. Platform class per unit, with a reason.** Every coverage unit declares
  one class and a stated reason:
  - *neutral*: the check proves the same thing on any operating system;
  - *per-platform*: hosted CI runs it on both Linux and macOS, and each leg is
    covered only by a run on its own platform;
  - *linux-bound*: the check needs Linux or proves something specific to it.

  A unit with no declared class is treated as linux-bound. A unit that combines
  checks of different classes takes the strictest of them. That hosted CI runs a
  check only on Linux is not accepted as the reason for neutral.
- **R15. Tree-only declaration.** A coverage unit whose result depends on
  anything besides the tested tree and the pinned tools, such as a vulnerability
  database that changes daily, is declared as such in the map.
- **R16. Hosted-only declaration.** Every hosted pull-request job that has no
  coverage unit is declared hosted-only with one reason from a fixed list: it
  reads pull-request state; it needs a secret; it needs a write token; its
  bounds are tied to the hosted runner's timing; it checks a clean install; or
  it is the required check itself. Each hosted job is thereby either covered or
  accounted for.
- **R17. koto coverage.** koto's map declares the 21 checks of its main
  pull-request workflow that a local run can stand in for. Named by the job
  ids they have at the time of writing (the map itself names scripts), they
  are: `tests`, `stability-tests`, `fmt`, `clippy`, `decider-checks`,
  `reader-write-guard`, `reader-version`, `poll-forge-neutral`,
  `inline-evidence`, `session-list`, `audit`, `msrv`, `pin-compat-v0-23`,
  `bash-sh-reproduction`, `decider-compat-v0-12-2`,
  `failure-reporting-compat-v0-14-1`, `ci-wait-stale-keys-compat-v0-14-1`,
  `decider-checks-compat-v0-14-1`, `value-routing-compat-v0-14-1`,
  `check-lifecycle-compat-v0-14-1` and `pool-compat-v0-38-0`. The same
  workflow's eight other jobs are declared hosted-only: `check-artifacts`,
  `retention-cost`, `attempts-cost`, `precedent-cost`, `pool-tick-cost`,
  `cloud-integration`, `tsuku-distributed-install` and `validate`. Every job in
  koto's other pull-request workflows is declared either as a coverage unit or
  as hosted-only.
- **R18. shirabe coverage.** shirabe's map declares a coverage unit for every
  hosted pull-request check to which none of R16's reasons applies, and
  declares the rest hosted-only.
- **R19. Drift check.** A hosted check in each repository fails, naming the job
  or script, when any of these holds:
  1. a hosted pull-request job runs a script that no coverage unit names, and
     the job is not declared hosted-only;
  2. a coverage unit names a script that no hosted pull-request job runs;
  3. a unit's class disagrees with its hosted job's platforms: the job has a
     macOS leg and the unit is not per-platform, or the unit is per-platform
     and the job lacks a Linux or a macOS leg;
  4. a unit is declared neutral with no reason, or a job is declared
     hosted-only with a reason outside R16's list;
  5. a pull-request job step holds check logic inline where R13 requires an
     entry script.

  The check runs on every pull request that changes a workflow file, the map or
  an entry script. It matches on script paths and arguments, never on job names
  or job display names.
- **R20. koto toolchain and test runner.** koto pins its Rust version in a
  toolchain file that hosted jobs and local runs both obey, and pins the
  versions of its test runner and coverage tool in the repository, not only in a
  workflow file. Hosted jobs stop installing a floating stable compiler; the
  minimum-toolchain check keeps its own declared version. The test unit runs
  locally with the same runner and the same instrumentation as hosted.

### The koto gate

- **R21. Token check first.** Before any gate change is built, the token used
  locally is shown able to write a commit status in koto: a real post, under a
  context that is not a signoff context, on a throwaway commit or branch, read
  back to confirm its creator. The result is recorded (response, creator
  account, commit, time; never the token). If the post is refused, gate work
  stops until the maintainer fixes the token, and the equality layer is
  unaffected.
- **R22. Posting is explicit and per platform.** The runner posts a signoff
  only when asked. It posts `signoff/linux` from Linux and `signoff/macos` from
  macOS, and refuses to post a context for a platform it is not running on.
- **R23. When the runner refuses to post.** It posts nothing when any unit it
  ran failed, when a unit it selected for this platform was not run, when the
  commit it tested is no longer the pull request's pushed head, or when the run
  was of an unpushed commit (R2).
- **R24. Validity is decided by a hosted job.** A hosted job reads commit
  statuses for the pull request's head commit from the base repository. It
  treats a platform's signoff as valid only when all of these hold: the newest
  status with that platform's context is a success; its creator is the
  configured maintainer account, compared by account id; the pull request's
  author is that account; the head repository is the base repository. Anything
  else, including a failure to read the statuses, means no valid signoff.
- **R25. What a valid signoff covers.** With a valid `signoff/linux`, neutral
  and linux-bound units are skipped on hosted runners. With only a valid
  `signoff/macos`, neutral units are skipped. A per-platform unit's leg is
  skipped only by its own platform's signoff. Units declared under R15 and jobs
  declared hosted-only are never skipped by a signoff. A pull request that
  changes the gate's own files (a workflow file, the map, or a script or
  configuration file the gate reads) gets the full hosted run whatever signoff
  it carries, because a local run can't show that such a change works on
  hosted runners.
- **R26. One required check, and it is a GitHub Actions job.** The check that
  branch protection requires is a hosted job, never a signoff status. It passes
  only when the job that decides validity succeeded and every pull-request job
  either succeeded, or was skipped and is covered by a valid signoff under R25,
  or was skipped by a condition that exists today and is on a list of such
  conditions committed in the repository, which the fixture tests read. A
  cancelled job fails it. Every pull-request job is among the jobs it checks.
  These rules apply once the gate is enabled; before that, R29 holds.
- **R27. No signoff means the full hosted run.** A pull request from a fork,
  and any pull request without a valid signoff, runs every hosted job that runs
  today, and the required check gives the result it gives today for every run
  in which each job ended in success or failure. Once the gate is enabled, a
  run with a cancelled job, or a job skipped for a reason not on R26's list,
  fails the check where today it passes. A run cancelled because a newer push
  superseded it is on a commit that is no longer the pull request's head, so
  its failed check blocks nothing.
- **R28. The default branch always gets a full hosted run.** No job is skipped
  on a push to the default branch.
- **R29. Dormant until the maintainer enables it.** After the gate merges and
  before the maintainer completes the procedure in R33, every hosted job runs
  for every pull request, including one that carries a valid signoff, and the
  required check gives exactly the result it gives today for every run,
  including runs with cancelled or skipped jobs and for the job today's check
  does not read. The stricter rules of R26 and R27 take effect with the same
  enabling step as the skips.
- **R30. A late signoff is safe.** If no valid signoff exists when the hosted
  job decides, the full hosted run proceeds. A signoff posted afterwards never
  cancels or skips a job already started and never leaves the required check
  pending; it takes effect only if the hosted run is started again. Whether
  the hosted job waits for a signoff at all is the design's choice; if it does,
  the wait is at most 120 seconds and applies only to the maintainer's pull
  requests from the base repository. After posting,
  the runner says whether the hosted run had already been decided for that
  commit.
- **R31. The signoff is self-attested, and the record says so.** The
  documentation states that a signoff attests only that the holder of the
  maintainer's token reported a passed local run, and that the maintainer and
  every agent post as one account and can't be told apart. For each decision
  the hosted job writes, in the run's summary, the status creator, its time and
  description, and which units it let skip. For each post the runner keeps a
  local record of the commit, the default-branch commit it merged with, the
  platform, the tool versions, the units run and their durations.
- **R32. No release from an unproven commit.** koto's release path does not
  publish from a commit whose full hosted run on the default branch has not
  concluded successfully.
- **R33. The maintainer's procedure.** A document in koto lists every step only
  the maintainer can take: the token's status-write permission; the
  branch-protection or ruleset change that requires the R26 check as reported
  by GitHub Actions; the resolution of koto's two jobs that report under one
  check name; the fork-run approval setting, moved to all outside contributors;
  and the step that enables the gate. Each step gives the exact change, a way
  to verify it and a way to undo it. No script or workflow in this feature
  applies any of them.

### Non-functional

- **R34. Bounded use of the workstation.** At most a configured number of local
  runs execute at once on one machine, one by default. A run beyond the limit
  waits for a slot up to a configurable time, then exits with its own exit
  code, and posts nothing. Before it starts, a run compares free disk space
  with a threshold each repository declares (25 GB for koto) and refuses when
  there is less. The limit, the wait and the threshold are documented with
  their defaults.
  Shared build output or a cache may speed a run up; the report says when one
  was used, and no result is accepted because of a cache alone.
- **R35. Order of delivery.** The equality layer (R1 to R20) merges first and
  works with no gate change present. The gate (R21 to R33) merges last.
- **R36. Portable scripts.** Runner code and entry scripts in shirabe pass the
  repository's bash 3.2 floor check.

## Acceptance Criteria

### Equality layer

- [ ] In a koto checkout and in a shirabe checkout, with no workflow session
      and no token in the environment, the runner command runs to completion
      and exits zero on a commit whose hosted run is green. (R1)
- [ ] On a branch with no pushed head, and on a branch whose local head differs
      from the pushed head, the runner exits before running any unit, each case
      with its own documented exit code and a message naming the cause. With
      the unpushed-commit option it runs, and the report says the commit is
      unpushed. (R2)
- [ ] With an uncommitted edit that would break a check and an untracked file
      in the invoking checkout, the runner's result for the pushed head is
      unchanged. (R3)
- [ ] The report shows the tested commit id and the default-branch commit id it
      merged with, and the latter equals the default branch's head on GitHub at
      run time. A commit that conflicts with the default branch fails with its
      own documented exit code and a message naming the conflict. (R4)
- [ ] With the pinned test runner removed from the search path, the koto test
      unit is reported as not run, naming the tool, the pinned version and what
      was found, and the run exits non-zero. No serial fallback runs. (R5)
- [ ] A variable exported in the invoking shell that is not on the allow-list
      is absent inside a unit, and a unit observes the CI indicator, a home
      directory inside the throwaway directory and a file-creation mask of 022.
      The report lists the environment, and its values match the documented
      declaration. (R6)
- [ ] For every coverage unit, the command line the runner executes is the
      entry script and arguments the hosted workflow step executes. For koto's
      test unit that one script runs the pinned test runner with coverage
      instrumentation and every feature enabled. (R7, R13, R20)
- [ ] For a change touching only one area with a path filter, the units the
      runner selects are the units whose hosted jobs run on that pull request.
      A commit that deletes a unit's map entry still has that unit run, and a
      commit that adds a unit has the new unit run. (R8)
- [ ] On Linux the runner runs neutral units, linux-bound units and the Linux
      leg of per-platform units, and lists each macOS leg as not covered on
      this platform. On macOS it runs neutral units and the macOS leg of
      per-platform units, lists each linux-bound unit and each Linux leg as not
      covered, and exits zero when everything it ran passed. (R1, R9)
- [ ] The report has one line per unit with its outcome and duration, a reason
      on every not-run and not-covered line, and a total wall time. (R10)
- [ ] After a run with no posting option, the commit has no new status. After a
      completed run and after an interrupted run, the throwaway directory is
      gone, and a listing of the contributor's home directory and of the
      invoking checkout taken before the run equals one taken after, apart from
      configured shared build output. (R11)
- [ ] The existing verification-map tests pass unchanged, and a map using the
      `hosted` field behaves as before. (R12)
- [ ] No pull-request job that has a coverage unit holds check logic inline;
      the drift check fails on a fixture that reintroduces an inline step.
      (R13, R19)
- [ ] Every unit in both maps has a class and a reason. A fixture unit with no
      class is treated as linux-bound by the runner and by the hosted job. A
      unit that combines a lint with a neutral script check is declared
      linux-bound. Every neutral unit's reason says what the check inspects and
      why the operating system can't change its result, and none gives the
      hosted job's platform as the reason. (R14)
- [ ] koto's dependency audit is declared as depending on more than the tested
      tree. The pull request that completes shirabe's coverage lists the
      shirabe units so declared, or states that a review of every unit found
      none. (R15)
- [ ] Every pull-request job in koto and shirabe is either named by a coverage
      unit's script or declared hosted-only with a reason from R16's list.
      (R16, R17, R18)
- [ ] koto's map holds one unit for each of the 21 job ids listed in R17, and
      the eight jobs R17 lists as hosted-only are declared so. (R17)
- [ ] The drift check fails, naming the offender, on each of these fixtures: a
      job running an undeclared script; a unit naming a script no job runs; a
      unit declared neutral whose job has a macOS leg; a per-platform unit
      whose job has no macOS leg; a per-platform unit whose job has no Linux
      leg; a neutral unit with no reason; a hosted-only job with a reason
      outside R16's list; an inline check step. It passes when a job is renamed
      and its script is unchanged. (R19)
- [ ] A pull request that changes only a workflow file, one that changes only
      the map, and one that changes only an entry script each start the drift
      check. (R19)
- [ ] koto has a toolchain file; no pull-request job other than the
      minimum-toolchain check installs a compiler version from outside it; the
      test runner and coverage tool versions are read from the repository by
      both the workflow and the runner. (R20)
- [ ] The pull request that completes the equality layer in each repository
      links one real runner run that passes on a commit where hosted CI is
      green and one that fails on a commit where hosted CI is red, failing on
      the unit whose hosted job failed. The red commit may be a deliberately
      broken commit on a throwaway branch; the pull request names the unit
      expected to fail. (R1 to R20)
- [ ] From a fresh clone of koto's default branch, the runner's test unit
      passes; the earlier result of 37 failing tests does not reproduce. (R5,
      R6, R20)
- [ ] The equality layer's pull requests are merged, and the runner works, in a
      repository state that has no gate change. (R35)
- [ ] The bash floor check passes for the runner and every new shirabe entry
      script. (R36)

### Gate

- [ ] A record exists of a status posted with the local token under a
      non-signoff context on a throwaway branch in koto, read back with the
      expected creator, dated before the first gate change. (R21)
- [ ] Without the posting option no status is posted. On Linux the runner posts
      `signoff/linux`; asked for `signoff/macos` on Linux it refuses and posts
      nothing. (R22)
- [ ] The runner posts nothing after a run with a failed unit, after a run in
      which a selected unit was not run, after the branch has moved past the
      tested commit, and after a run of an unpushed commit. (R23)
- [ ] The validity logic, exercised with fixtures, reports no valid signoff for
      each of: newest status failed; an older success followed by a newer
      pending or failed status; status created by another account; status
      created by an account with the maintainer's login and a different
      account id; pull request authored by another account; head repository
      differs from base; status read fails. It reports a valid signoff when all
      conditions hold. (R24)
- [ ] With the gate enabled, a maintainer pull request carrying only a valid
      `signoff/macos` skips the neutral units and runs every linux-bound unit;
      one carrying a valid `signoff/linux` skips neutral and linux-bound units;
      in both, the dependency audit and every hosted-only job run. A signed
      pull request that changes a workflow file, the map or a gate script runs
      every job. A fixture
      with a per-platform unit shows its Linux leg skipped only under
      `signoff/linux` and its macOS leg only under `signoff/macos`. (R25)
- [ ] The required-check logic, exercised with fixtures, fails for: a skipped
      job with no valid signoff; a skipped job outside the covered set; a job
      skipped by a condition not on the committed list; a cancelled job; a
      failed validity job. It passes for all jobs succeeded, for covered jobs
      skipped under a valid signoff, and for a job skipped by a condition on
      the committed list. Every pull-request job appears in its list. (R26)
- [ ] A real fork pull request shows every hosted job running with the gate
      merged; when no fork pull request can be opened, a dry run stands in: the
      validity logic run against a recorded fork pull-request event reports no
      valid signoff and an empty skip set, and the workflow's job conditions
      evaluated with that output select every job. A real maintainer pull
      request with no signoff shows every job running. Both are linked from the
      gate's pull request. (R27)
- [ ] A push to the default branch of a signed-off change runs every job. (R28)
- [ ] With the gate merged and the enabling step not taken, a maintainer pull
      request carrying a valid signoff runs every job. (R29)
- [ ] A signoff posted after the hosted run was decided leaves that run's jobs
      running and the required check resolving on their results; a restarted
      run picks the signoff up. With no signoff ever posted, the hosted job
      decides for the full run within 120 seconds of starting, and on a fork
      pull request it decides without waiting. (R30)
- [ ] The hosted run's summary shows the creator, time, description and the
      skipped units; the runner's local record for a post holds the fields in
      R31; the documentation carries the self-attestation statement. (R31)
- [ ] A release attempted from a commit whose default-branch hosted run failed,
      or has not finished, publishes nothing; one from a commit whose run
      succeeded publishes. (R32)
- [ ] The procedure document lists the five steps in R33, each with an exact
      change, a verification and an undo, and no workflow or script in the
      change set edits a ruleset, branch protection, an approval setting or a
      token. (R33)
- [ ] With the default limit of one, a second concurrent run waits; with the
      wait set to zero it exits with its documented code and posts nothing.
      With the disk threshold set above the free space, the run refuses before
      cloning, with its documented code. A run that used shared build output
      says so in its report. The limit, wait and threshold defaults are in the
      runner's documentation. (R34)

## Out of Scope

- A signoff gate for shirabe. shirabe gets the equality layer and nothing that
  skips a hosted job. Extending the gate is a later decision for the
  maintainer against measured waits: with a busy-day median queue excess under
  5 minutes over the longest job, a signoff isn't worth its trust change
  anywhere; from 5 to 15 minutes it is worth it for koto only; a koto median of
  40 minutes or more, or a shirabe median of 45 or more, justifies shirabe.
- macOS signoffs standing in for shirabe's or niwa's macOS jobs. The same later
  decision owns them.
- Any change in niwa.
- Running Linux suites in a container on macOS.
- Applying the settings in R33. The feature writes each change out; the
  maintainer makes it.
- Local equivalents for hosted-only jobs: checks of pull-request state,
  integrations that need a secret, tests bound to the hosted runner's timing,
  clean-install checks and jobs that need a write token.
- Reducing or consolidating hosted jobs and cancelling superseded runs. A
  separate effort owns those; this feature is stated against what a job runs so
  that it holds whatever the job layout becomes.
- Self-hosted runners, remote build caches or attestations as proof that a run
  happened, and merge queues.
- Pull-request triggers that run with the base repository's privileges.
- tsuku's CI.

## Known Limitations

- The signoff is self-attested. It proves that the token holder said a local
  run passed, not that one did. The control is the same as before the gate:
  the maintainer decides what merges.
- An outside contributor can still make a hosted check pass by editing the
  workflow in their own pull request, because a pull-request workflow is read
  from the pull request. Every repository gating on such workflows has this
  surface today; review before merge and the approval setting in R33 are the
  controls.
- A macOS signoff covers little in koto today. Five of the 21 units are
  candidates for neutral and none is per-platform, since no koto pull-request
  job runs on macOS.
- The local run merges with the default branch as it stood when the run began.
  A hosted run has the same property, and R28 catches what a later merge
  breaks.
- Local wall time is unmeasured. A cold koto build takes about 86 seconds and
  19 GB before any test runs. R10 makes each run report its time so the first
  real runs settle whether the local run is worth using for a given change.
- The gate can't be shown end to end before the maintainer applies R33. Until
  then the evidence is fixtures plus real runs with the gate dormant.

## Decisions and Trade-offs

- **Hosted-only is a declaration of its own, not a fourth platform class.**
  The three classes answer "which platform's run covers this". A job that reads
  the pull request's body has no local run on any platform. Folding it into
  linux-bound would let a Linux signoff skip it. Alternative considered:
  leaving such jobs out of the map; rejected because the drift check could then
  not tell a forgotten job from a deliberate one.
- **The local test unit runs instrumented.** koto's hosted tests run under
  coverage instrumentation with every feature on. A local run without it tests
  different binaries. Alternative: a faster uninstrumented local twin; rejected
  because the feature's claim is equality.
- **A unit whose result depends on more than the tree is never skipped.** The
  dependency audit can pass at noon and fail at midnight on the same commit. A
  signoff for it would go stale without any signal.
- **A mixed unit takes the strictest class.** Two koto units pair a lint, which
  sees only the host's conditional code, with a script check that is neutral.
  Splitting them is allowed and not required.
- **The gate is dormant by an explicit maintainer step.** A workflow can't read
  branch protection with a pull-request token, so "nothing changes until branch
  protection changes" needs a switch the maintainer flips as part of the same
  procedure. How the switch is carried is the design's choice.
- **The runner may test an unpushed commit, but can't sign it off.** An agent
  about to push benefits from the run; a status can only sit on a pushed
  commit, and the signoff must name the commit the pull request shows.
- **Release protection is stated as an outcome.** Either a guard on the release
  path or a full hosted run before merge would close the exposure. R32 fixes
  what must be true and leaves the mechanism to the design.
- **The existing `hosted` field is left alone.** It means the reverse relation
  (a hosted job standing in for a local command). Whether the new declarations
  share its structure is the design's choice; its meaning doesn't change.
