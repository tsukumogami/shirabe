---
schema: design/v1
status: Draft
problem: |
  roadmap-issues.sh picks a repository per milestone from the `**Issue:**`
  line, checks visibility to decide whether to link or publish, and runs a
  leak check on public fields, while the coordinator's brief tells each
  worker to close the milestone issue from its own pull request. The result
  is milestone issues scattered across repositories, a roadmap issue that
  doesn't list them all, and milestone issues closed by work in repositories
  that don't own them. The script, its library, the validator, the
  coordinator's brief and the tests all have to move to one rule: every
  milestone issue lives in the roadmap's repository, under the roadmap issue.
upstream: docs/prds/PRD-tsc-milestone-issue-amendment.md
---

# DESIGN: Milestone issues live with their roadmap

## Status

Draft

## Context and Problem Statement

`skills/roadmap/scripts/roadmap-issues.sh ensure` gives a roadmap and each
of its unfinished milestones a GitHub issue. Today it chooses where each
milestone issue goes one milestone at a time. A bare `**Issue:** owner/repo`
line sends the issue to that repository, and no line sends it to the
roadmap's. Before creating, it reads both repositories' visibility
(`ri_visibility`) and branches three ways: a same-visibility pair is created
and linked as a sub-issue, a private roadmap's milestone in a public
repository of the same owner is published from the author's
`**Public title:**` and `**Public text:**` fields after a leak check
(`ri_leak_terms`, `ri_leak_run`) and never linked, and anything else is
refused (`owner`, `visibility`, `public-field-missing`, `leak:<rule>`). It
also refuses outright a roadmap in an internal repository. `check` re-runs
the visibility and leak checks on published milestones and prints
`leak-drift`. `link_repair`, which links a recorded issue nobody parents,
applies the same owner-and-visibility condition.

The coordinator carries the milestone issue to the worker.
`skills/coordinate/scripts/dispatch-worker.sh` copies a paired unit's
`issue` from pick's facts into the brief input, and
`skills/coordinate/scripts/render-brief.sh` renders it as a Goal line that
gives the worker `/work-on owner/repo#n` and tells it to put
`Closes owner/repo#n` in its pull request. When the work lands in another
repository, that pull request closes a milestone it doesn't own.

The validator (`crates/shirabe-validate`, FC21) accepts both `owner/repo`
and `owner/repo#n` on a milestone's `**Issue:**` line and parses the two
public fields to report a repeat.

The requirements this design answers:

- Every milestone issue `ensure` creates or adopts is in the roadmap's
  repository (`--repo`, else `gh repo view` from the roadmap's directory)
  for public, private and internal repositories alike, and is linked as a
  sub-issue of the roadmap issue with no visibility comparison. An adopted
  issue that already has a parent keeps it. A failed link still records the
  pointer, prints `failed link <TAG> <owner/repo#n> -- <command>` and exits
  4.
- The `**Issue:**` line only records `owner/repo#n`. Any other value (bare
  `owner/repo`, empty, `#n`, a URL) is treated as unpaired: `ensure`
  creates the issue in the roadmap's repository and rewrites the line, and
  the validator reports the value under FC21.
- The publish route, the leak check, `leak-drift`, the public fields and the
  refusals `owner`, `visibility`, `public-field-missing` and `leak:<rule>`
  are gone. `ambiguous` is the only refusal left.
- Adoption looks only in the roadmap's repository. A legacy
  `## Implementation Issues` entry elsewhere is reported `not-adopted`.
- Re-runs are idempotent once every unfinished milestone is paired and every
  roadmap-repository issue is linked. Link repair covers roadmap-repository
  issues only.
- A milestone already pointing at an issue in another repository keeps it:
  no move, no re-create, no rewrite, no link, but `check` and `sync` still
  hold its state to the milestone's status.
- A worker's brief names no milestone issue in any form: no reference, no
  `/work-on` on it, no `Closes`, `Fixes`, `Resolves` or `Part of`. The pick
  still requires a paired unit, and the unpaired refusal is unchanged.
- A milestone issue closes only through `sync` acting on a closing status
  on the default branch, or a pull request in the roadmap's repository. The
  merge-closed `awaiting-verdict` rule stays.
- `/roadmap` asks nothing about where work lands.
- `docs/prds/PRD-roadmap-milestone-issues.md` and
  `docs/designs/current/DESIGN-roadmap-milestone-issues.md` are amended in
  place in the same pull request.
- Nothing the code writes names a tool, a coordinator, a worker or a run,
  and no GitHub call reads any repository's visibility or touches another
  repository except to read or set a recorded issue's state.

## Decision Drivers

- **One placement rule.** Every new milestone issue goes to one place, so
  nothing in the roadmap or the run can send it elsewhere.
- **Remove, don't disable.** The visibility and leak code exists only for
  the cross-repository route. Code left behind with no caller is code a
  reader has to reason about.
- **Older roadmaps keep working.** Roadmaps already carry pointers to other
  repositories and bare `owner/repo` lines. Neither may make `ensure` fail
  or move an issue people watch.
- **Idempotence and repair stay as they are.** The adopt-before-create,
  record-then-link and repair-on-next-run behavior is what makes reruns
  safe; the change narrows it, it doesn't redesign it.
- **Fewer GitHub calls.** Dropping visibility reads removes calls and their
  failure modes; nothing new may be added for placement.
- **Tests pin behavior.** Every removed rule has tests and fixtures pinning
  it; they go or are rewritten, and the new rule gets its own.
- **One pull request.** Script, library, validator, coordinator, docs and
  tests change together so CI, including the lifecycle check, stays green.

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
