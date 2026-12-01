---
schema: prd/v1
status: Draft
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
upstream: docs/briefs/BRIEF-local-signoff.md
---

# PRD: Local signoff

## Status

Draft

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

## Requirements

Terms used below. A **coverage unit** is one hosted pull-request check that a
local run can stand in for, identified by the script it runs and the arguments
that select a distinct suite. The **map** is each repository's declaration of
its coverage units. The **runner** is the local command. The **equality layer**
is R1 to R20; the **gate** is R21 to R33 and applies to koto only.

### The runner

- **R1. One standalone command.** A contributor in a checkout of koto or
  shirabe runs one command that exits zero when every coverage unit it ran
  passed and non-zero otherwise. It needs no workflow session, no token for a
  public repository, and no repository setting. The runner's code lives in
  shirabe, extends the existing verification-map supervisor, and koto uses the
  same runner.
- **R2. It tests a commit, never a working directory.** By default the runner
  resolves the current branch's pushed head from the remote and tests that
  commit. It refuses to run, with a message saying why, when the branch has no
  pushed head or the local head differs from the pushed head. On request it
  tests a named local commit that is not pushed; that run's report says the
  commit is unpushed, and no signoff can be posted from it.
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
  mask hosted runners use. The invoking shell's other variables don't reach a
  unit. The report states the environment used.
- **R7. Same scripts.** The runner runs each unit by calling the entry script
  the hosted job calls, with the same arguments.
- **R8. Same selection.** For a given change the runner runs every coverage
  unit whose hosted job would run for that pull request. It reads the map from
  the default-branch side of the merge, so a change can't remove the
  declaration of the check that would fail it.
- **R9. Platform-aware.** The runner runs on Linux and on macOS. On each it
  runs the units whose platform class (R14) it can cover there, and its report
  lists every selected unit it did not cover on this platform and why.
- **R10. Report.** The report lists, per unit, one of passed, failed, or not
  run with a reason, and the unit's duration. It ends with the total wall time.
- **R11. No side effects.** A run without the posting option (R22) posts
  nothing to GitHub. A run changes nothing on the host outside its throwaway
  directory and any shared build output the contributor configured, and removes
  the throwaway directory when it finishes or is interrupted.
- **R12. Existing users of the map are unaffected.** The verification step of
  the existing workflows keeps its behaviour, and the map's existing `hosted`
  field keeps its meaning (a hosted job may stand in for a local command).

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
  coverage unit is declared hosted-only with a reason, so each hosted job is
  either covered or accounted for.
- **R17. koto coverage.** koto's map declares all 21 hosted checks that a local
  run can stand in for today: tests, stability tests, format, lint, the decider
  checks, the reader write guard and version checks, the forge-neutrality and
  inline-evidence checks, the session-list check, the dependency audit, the
  minimum-toolchain build, the pinned-release compatibility check, the shell
  reproduction check and the seven old-release compatibility checks. The eight
  remaining jobs are declared hosted-only.
- **R18. shirabe coverage.** shirabe's map declares every hosted pull-request
  check that needs no pull-request state, secret or write token, and declares
  the rest hosted-only.
- **R19. Drift check.** A hosted check in each repository fails, naming the job
  or script, when any of these holds:
  1. a hosted pull-request job runs a script that no coverage unit names, and
     the job is not declared hosted-only;
  2. a coverage unit names a script that no hosted pull-request job runs;
  3. a unit's class disagrees with its hosted job's platforms: the job has a
     macOS leg and the unit is not per-platform, or the unit is per-platform
     and the job lacks a Linux or a macOS leg;
  4. a unit is declared neutral with no reason;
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
  declared hosted-only are never skipped by a signoff.
- **R26. One required check, and it is a GitHub Actions job.** The check that
  branch protection requires is a hosted job, never a signoff status. It passes
  only when the job that decides validity succeeded and every pull-request job
  either succeeded, or was skipped and is covered by a valid signoff under R25,
  or was skipped by a condition that exists today and is listed by name. A
  cancelled job fails it. Every pull-request job is among the jobs it checks.
- **R27. No signoff means the full hosted run.** A pull request from a fork,
  and any pull request without a valid signoff, runs every hosted job that runs
  today, and the required check gives the result it gives today.
- **R28. The default branch always gets a full hosted run.** No job is skipped
  on a push to the default branch.
- **R29. Dormant until the maintainer enables it.** After the gate merges and
  before the maintainer completes the procedure in R33, every hosted job runs
  for every pull request, including one that carries a valid signoff.
- **R30. A late signoff is safe.** If no valid signoff exists when the hosted
  job decides, the full hosted run proceeds. A signoff posted afterwards never
  cancels or skips a job already started and never leaves the required check
  pending; it takes effect only if the hosted run is started again. Any wait
  the hosted job makes for a signoff has a stated upper bound and applies only
  to the maintainer's pull requests from the base repository. After posting,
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
  runs execute at once on one machine; a run beyond the limit waits or exits
  with a distinct code, and posts nothing. A run checks free disk space before
  it starts and refuses with a distinct message when there is too little.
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
      from the pushed head, the runner exits non-zero before running any unit
      and prints the reason. With the unpushed-commit option it runs, and the
      report says the commit is unpushed. (R2)
- [ ] With an uncommitted edit that would break a check and an untracked file
      in the invoking checkout, the runner's result for the pushed head is
      unchanged. (R3)
- [ ] The report shows the tested commit id and the default-branch commit id it
      merged with, and the latter equals the default branch's head on GitHub at
      run time. A commit that conflicts with the default branch fails with a
      message naming the conflict. (R4)
- [ ] With the pinned test runner removed from the search path, the koto test
      unit is reported as not run, naming the tool, the pinned version and what
      was found, and the run exits non-zero. No serial fallback runs. (R5)
- [ ] A variable exported in the invoking shell that is not on the allow-list
      is absent inside a unit, and a unit observes the CI indicator, a home
      directory inside the throwaway directory and the hosted file-creation
      mask. The report lists the environment. (R6)
- [ ] For every coverage unit, the command line the runner executes is the
      entry script and arguments the hosted workflow step executes. (R7, R13)
- [ ] For a change touching only one area with a path filter, the units the
      runner selects are the units whose hosted jobs run on that pull request.
      A commit that deletes a unit's map entry still has that unit run. (R8)
- [ ] On macOS the runner runs neutral units and the macOS leg of per-platform
      units, and lists each linux-bound unit as not covered on this platform.
      (R9)
- [ ] The report has one line per unit with its outcome and duration, and a
      total wall time. (R10)
- [ ] After a run with no posting option, the commit has no new status. After a
      completed run and after an interrupted run, the throwaway directory is
      gone. (R11)
- [ ] The existing verification-map tests pass unchanged, and a map using the
      `hosted` field behaves as before. (R12)
- [ ] No pull-request job that has a coverage unit holds check logic inline;
      the drift check fails on a fixture that reintroduces an inline step.
      (R13, R19)
- [ ] Every unit in both maps has a class and a reason. A fixture unit with no
      class is treated as linux-bound by the runner and by the hosted job. A
      unit that combines a lint with a neutral script check is declared
      linux-bound. (R14)
- [ ] koto's dependency audit is declared as depending on more than the tested
      tree. (R15)
- [ ] Every pull-request job in koto and shirabe is either named by a coverage
      unit's script or declared hosted-only with a reason. (R16, R17, R18)
- [ ] koto's map holds the 21 units listed in R17. (R17)
- [ ] The drift check fails, naming the offender, on each of five fixtures: a
      job running an undeclared script; a unit naming a script no job runs; a
      unit declared neutral whose job has a macOS leg; a neutral unit with no
      reason; an inline check step. It passes when a job is renamed and its
      script is unchanged. (R19)
- [ ] koto has a toolchain file; no pull-request job other than the
      minimum-toolchain check installs a compiler version from outside it; the
      test runner and coverage tool versions are read from the repository by
      both the workflow and the runner. (R20)
- [ ] The pull request that completes the equality layer in each repository
      links one real runner run that passes on a commit where hosted CI is
      green and one that fails on a commit where hosted CI is red, failing on
      the same unit. (R1 to R20)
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
      each of: newest status failed; status created by another account; pull
      request authored by another account; head repository differs from base;
      status read fails. It reports a valid signoff when all conditions hold.
      (R24)
- [ ] With the gate enabled, a maintainer pull request carrying only a valid
      `signoff/macos` skips the neutral units and runs every linux-bound unit;
      one carrying a valid `signoff/linux` skips neutral and linux-bound units;
      in both, the dependency audit and every hosted-only job run. (R25)
- [ ] The required-check logic, exercised with fixtures, fails for: a skipped
      job with no valid signoff; a skipped job outside the covered set; a
      cancelled job; a failed validity job. It passes for all jobs succeeded,
      and for covered jobs skipped under a valid signoff. Every pull-request
      job appears in its list. (R26)
- [ ] A real fork pull request, or a documented dry run when no fork pull
      request can be opened, shows every hosted job running with the gate
      merged. A real maintainer pull request with no signoff shows the same.
      Both are linked from the gate's pull request. (R27)
- [ ] A push to the default branch of a signed-off change runs every job. (R28)
- [ ] With the gate merged and the enabling step not taken, a maintainer pull
      request carrying a valid signoff runs every job. (R29)
- [ ] A signoff posted after the hosted run was decided leaves that run's jobs
      running and the required check resolving on their results; a restarted
      run picks the signoff up. The documented wait has an upper bound, and a
      fork pull request's run does not wait. (R30)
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
- [ ] With the concurrency limit set to one, a second concurrent run waits or
      exits with the documented code and posts nothing. With the disk threshold
      set above the free space, the run refuses before cloning. A run that used
      shared build output says so in its report. (R34)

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
