---
schema: brief/v1
status: Accepted
problem: |
  A test run on a contributor's own machine can't predict what hosted CI will
  say about a pushed commit in koto or shirabe, so deterministic failures are
  found on hosted runners, behind a queue, and no local result is good enough
  to let the maintainer's own pull request skip a hosted job.
outcome: |
  A contributor runs one command and learns what hosted CI would say about the
  pushed commit. In koto, the maintainer's own pull request that passed that run
  skips the hosted jobs the run stands in for, and every other pull request gets
  the full hosted run it gets today.
motivating_context: |
  Hosted CI queues form when several pushes arrive close together, and most
  pushes in both repositories come from one maintainer working through coding
  agents. A local run that could be trusted would take the repeat failures out
  of that queue, and the `signoff` commit-status convention offers a way to let
  such a run stand in for hosted jobs.
---

# BRIEF: Local signoff

## Status

Accepted

## Problem Statement

One maintainer authors nearly every pull request in koto and shirabe, mostly
through coding agents, and each push waits on hosted CI. A full shirabe push
takes 39 to 46 minutes at the median although its longest job takes 20; koto
takes 21 minutes on a quiet day and 40 to 46 on a day shirabe is busy. The
queue forms in bursts, when several pushes land close together.

Much of what waits in that queue didn't need a hosted runner to be found. In a
sample of 31 shirabe pushes, 17 had a failed job, and 13 of those came from one
branch repeating the same deterministic failures. A run on the contributor's
machine would have caught them, if such a run could be trusted to say what
hosted CI will say. Today it can't, for four reasons:

- **It runs a small part of what hosted CI runs.** Each repository keeps a list
  of local check commands. koto's reaches about 5 of the 21 hosted Linux checks
  that need no secret. shirabe's holds 4 commands against about 80 hosted job
  definitions, and several hosted jobs keep their logic inline in workflow
  files, where no local command can call it.
- **It builds with a different compiler.** koto's hosted jobs use whatever the
  current stable Rust is, and a workstation has whatever it last installed.
  Formatting and lint results depend on the version, so there is no fixed
  result for a local run to match.
- **It tests a different tree.** Hosted CI tests the pushed commit merged with
  the default branch, from a clean checkout. A local run tests the working
  directory, with its uncommitted files and without the merge.
- **It runs in a different environment.** koto's default branch, green on
  hosted CI, gave 37 test failures when run from a fresh clone with a scrubbed
  environment and the plain test runner. The causes were ordinary workstation
  facts: file-permission defaults and a missing test runner that hosted CI
  installs. Tests in both repositories also branch on whether they think they
  are in CI.

Because the local result can't be trusted, it also can't stand in for anything.
Projects such as spiceai/spiceai and taranis-ai/taranis-ai let a maintainer post
a `signoff` commit status after a local run, and taranis-ai's hosted suites skip
for a commit that carries one. Doing so here today would lower the bar:
the status would vouch for a run that doesn't equal the one it replaces.

## User Outcome

A contributor, whether the maintainer, a coding agent or an outside
contributor with a clone, runs one command before or after pushing and learns
what hosted CI would say about that commit. A deterministic failure is fixed on
the workstation and never reaches the hosted queue. The command is useful by
itself: nothing has to be posted anywhere, and no repository setting has to
change, for it to pay off.

A maintainer of either repository can tell when the local run and the hosted
run have drifted apart, because a hosted check fails when a hosted job runs
something the local run doesn't reach, or the other way round. The equality is
kept, not assumed.

In koto, the maintainer whose pull request passed the local run on a given
platform records that with a signoff for that platform, and the hosted jobs the
run stands in for are skipped for that commit. The maintainer merges without
waiting for them. Everyone else sees no change: a pull request from a fork, and
any pull request without a valid signoff, gets every hosted job it gets today,
and nothing changes for anyone until the maintainer chooses to change koto's
branch protection.

## User Journeys

### An agent about to push a koto change

A coding agent has finished a change in a koto worktree and is about to push.
It runs the local run. The run tests a clean copy of the commit merged with the
current default branch, with the compiler and tools hosted CI uses, and reports
one lint failure. The agent fixes it and pushes a commit that hosted CI then
passes. No hosted minutes went to the failure, and no status was posted.

### The maintainer on Linux signs off a koto pull request

The maintainer has a koto pull request open from the base repository. On the
Linux workstation the local run passes for the pushed head, and the maintainer
posts the Linux signoff. Hosted CI skips the Linux jobs that run stands in for,
still runs the jobs no local run can stand in for, and the one required check
goes green. The maintainer merges without waiting for the skipped suites.

### The maintainer on macOS opens a koto pull request

The maintainer is working from the Mac. The local run passes there and posts
the macOS signoff. Hosted CI skips only the checks that prove the same thing on
any operating system, such as formatting and document validation, and runs
every check that needs Linux. Nothing is accepted for Linux on the Mac's word.

### An outside contributor opens a fork pull request

A contributor forks koto and opens a pull request. They cannot post a signoff
in the base repository, and a status in their fork doesn't count. Every hosted
job runs, exactly as it does today, and the contributor notices no difference.
They can still run the local run on their own machine to find failures early.

### A contributor adds a hosted check

A contributor adds a new check to a shirabe or koto workflow and doesn't add it
to the local run. A hosted check fails on their pull request and names the job
the local run doesn't reach. They add the check to the local run, with a stated
platform class, and the pull request passes. The local run still equals the
hosted one after the change.

### The maintainer turns the gate on

The koto gate has merged and changed nothing: every job still runs for every
pull request. The maintainer reads a written procedure, applies the
branch-protection change it spells out, and confirms on a real pull request
that a signed-off commit skips the covered jobs while a commit without a
signoff runs them all.

## Scope Boundary

**In scope:**

- A local run, for koto and for shirabe, that tests what hosted CI tests: the
  pushed commit, merged with the current default branch, from a clean copy,
  with the same compiler and tools, in a stated environment, running the same
  checks.
- Fixing koto's compiler version and test runner so a local run and a hosted
  run use the same ones.
- Local coverage of every koto check a local run can stand in for (21 today)
  and of the shirabe checks, tied to what each check runs, so a renamed or
  merged hosted job doesn't break the tie.
- A hosted check that fails when the hosted jobs and the local run disagree
  about what is covered.
- A platform class for every covered check, declared with a reason: the same
  proof on any operating system, one proof per operating system, or a proof
  that needs Linux. A check with no declared class is treated as needing Linux.
- For koto only: recording a passed local run as a signoff, one for Linux and
  one for macOS, each posted only from its own platform, and letting hosted CI
  skip the checks a valid signoff covers. A macOS signoff covers only the
  checks that prove the same thing on any operating system.
- Hosted CI unchanged for a pull request from a fork and for any pull request
  without a valid signoff, and a full hosted run on every push to the default
  branch.
- A written procedure for the changes only the maintainer can make: branch
  protection, the approval setting for fork-triggered runs, and the permission
  of the token that posts signoffs.
- An answer to four risks the gate brings: the signoff arriving after hosted CI
  has already started; every agent and the maintainer posting as one account;
  the first full hosted run of a signed-off change happening after merge, with
  koto releases not checking that the default branch is green; and several
  local runs competing for one workstation.
- Delivery in a fixed order: the local run and its coverage first, usable alone
  on the day they merge, and the koto gate last.

**Out of scope:**

- A signoff gate for shirabe. shirabe gets the local run and nothing that skips
  a hosted job. Extending the gate there is a later decision for the
  maintainer, against measured waits: with a busy-day median queue excess under
  5 minutes over the longest job, a signoff isn't worth its trust change
  anywhere; from 5 to 15 minutes it is worth it for koto only; a koto median of
  40 minutes or more, or a shirabe median of 45 or more, justifies shirabe.
- macOS signoffs standing in for shirabe's or niwa's macOS jobs. The same later
  decision owns them.
- Any change in niwa. Its one Linux job is shorter than its macOS job and it
  requires no status check, so a signoff there would gate nothing and save no
  wall-clock time.
- Running Linux suites in a container on macOS. A Mac covers only what proves
  the same thing on any operating system.
- Applying the branch-protection, ruleset, fork-approval or token changes. The
  feature writes out each change; the maintainer makes it.
- Hosted jobs no local run can stand in for: checks of pull-request state,
  integrations that need a secret, tests bound to the hosted runner's timing,
  clean-install checks and jobs that need a write token. They stay hosted for
  everyone.
- Reducing or consolidating hosted jobs and cancelling superseded runs. A
  separate effort owns those, and this feature is designed so that it holds
  whatever the job layout becomes.
- Self-hosted runners, remote build caches or attestations as the proof that a
  run happened, and merge queues.
- Pull-request triggers that run with the base repository's privileges.
- tsuku's CI.

## References

- `skills/work-on/references/verification-map.md`: the local check list this
  feature extends, and its supervisor.
- `docs/briefs/BRIEF-verification-cap-route.md`: the earlier feature that let a
  hosted result stand in for a local one, the reverse direction of this one.
