---
schema: design/v1
status: Draft
problem: |
  The verification-map supervisor in shirabe runs a path-selected handful of
  commands in an agent's working tree under a workflow session, and koto's
  hosted checks live mostly as inline workflow steps under a floating compiler.
  Neither repository has a way to run, on a clean copy of a pushed commit merged
  with the default branch, the same scripts its hosted jobs run, nor a record of
  which hosted check each local command equals. Without that, a local result
  can't predict the hosted one, and a signoff status built on it would vouch for
  a different run.
upstream: docs/prds/PRD-local-signoff.md
---

# DESIGN: Local signoff

## Status

Draft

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
- **D9. One workstation, many agents.** Several worktrees may run the local
  suite at once; a cold koto build costs about 86 seconds and 19 GB.

## Considered Options

Not written yet: a later /design phase replaces this line.

## Decision Outcome

Not written yet: a later /design phase replaces this line.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
