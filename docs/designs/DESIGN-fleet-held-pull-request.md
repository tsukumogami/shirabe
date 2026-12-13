---
schema: design/v1
status: Draft
problem: |
  Every shirabe skill that opens a pull request decides ownership by reading a
  hidden run marker back from GitHub, and a coordinated plan's coordination pull
  request carries a rendered body that CI, the validator and a recovering run
  parse. None of it separates two fleets of one login before their first push,
  and all of it is tool content on GitHub. The toolkit needs one per-user,
  per-workspace setting under which a unit is held by an open pull request that
  closes its issue, opened at pickup and tracked in a local record per fleet,
  with every reader of the old body content moved onto that record.
upstream: docs/prds/PRD-fleet-held-pull-request.md
---

# DESIGN: Fleet-held pull request

## Status

Draft

## Context and Problem Statement

Assignment is becoming the way separate actors say who holds a roadmap or a
milestone: each has a GitHub issue, taking a unit assigns that issue to the
taker's login, and a session never starts a unit assigned to a different
account. That is complete between people. It isn't complete for one
contributor whose fleets all act as the same login. A fleet here is one
coordinating session and every session it dispatches, or one session working
on its own; its sessions may run on different machines and can't message
another fleet. To every fleet of that login, an issue assigned to the login
reads as its own.

The toolkit already tells its pull requests apart, but in a way this work has
to remove. Five mechanisms write or read tool content on GitHub today.

- **The run marker.** `skills/execute/scripts/run-id.sh` mints a per-run id,
  keeps it as the koto key `run_id`, and stamps `<!-- shirabe-run: <id> -->`
  into pull request bodies (`adopt-or-create-pr.sh`, `node-push.sh`,
  `record-coord-setup.sh`). `owned-pr.sh` reads it back and classifies each
  candidate as unmarked, mine, foreign or marked. Its callers are
  `coord-common.sh`, `node-push.sh`, `record-coord-setup.sh`,
  `adopt-or-create-pr.sh`, `record-merge-verdict.sh`, `build-output-end.sh`,
  `shared-rerun-record.sh`, work-on's `check-pr-output.sh --owned-pr` and
  `/scope`'s publish step, and `/scope`'s owned-PR evals exercise it. The id is
  per run, not per fleet.
- **The coordination body.** `scripts/lib/coordination-body.sh` encodes a
  declaration line (`> This is a **coordination PR**`), `topic= exit= outcome=
  intent= mode=`, `store=` and `run=` lines, a `## PR Index` and a
  `## Merge Order` block. `coord-render.sh` posts it; `coord-common.sh` refuses
  a coordination pull request without the declaration; a recovering
  coordinated run rebuilds its node list from the index; the validator checks
  it (`shirabe validate --coordination-body`, and `--merge-gate`, both in
  `crates/shirabe-validate/src/coordination.rs` and `merge_gate.rs`); and the
  reusable `lifecycle.yml` workflow runs a merge-last gate on any ready pull
  request whose body carries the declaration.
- **Scoping record lines.** `publish-scoping-pr.sh` writes `topic=`, `exit=`,
  `outcome=`, `intent=` and `mode=` lines when a repository opts into workflow
  content or the pull request is a coordination pull request.
- **Titles and fixed sentences.** `/scope` titles its pull request
  `docs(scope): <topic> (<exit>)`, `/execute` titles its draft `impl: <slug>`,
  and a node pull request's body says "Coordinated node `<node>` of `<slug>`".
  These read as a person's words and stay, with one exception below.
- **Nothing at pickup.** A unit is visible on GitHub only after its first push:
  `/scope` opens its pull request at exit, `/work-on` at the end of its work,
  and only `/execute` single-pr opens a draft early, after an empty start
  commit (`start-commit.sh`).

The technical problem has four parts. A setting has to reach every session of
one user in one workspace, on every machine, and nobody else's. A record has to
follow a fleet across its machines and outlive any one run, and become the only
basis for "this pull request is ours". Every skill that takes a unit has to
open a plain draft pull request closing the unit's issue before work is pushed,
read GitHub's closing links, and settle a race with no message between fleets.
And every reader of the old body content, including two reusable CI workflows
other repositories call at `@main` and the Rust validator, has to move onto the
record or live GitHub state without breaking a caller.

The PRD's requirements this design answers, restated where they bind:

- The setting is one per-user, per-workspace switch with values `on` and `off`
  (unset or empty is `off`; anything else stops with a named way forward), kept
  out of the shared workspace configuration. With it off, taking, checking and
  releasing are exactly what assignment alone gives and nothing opens at pickup.
- With it on, an issue is held by this fleet when one of its open closing pull
  requests targeting the default branch is in the fleet's record as held; held
  by someone else when it has such a pull request not in the record, whoever
  authored it; free when it has none and is unassigned or assigned to the
  fleet's login. An issue assigned to another account is never taken. A closing
  pull request by the fleet's own login that isn't in the record is reported as
  one the fleet can't tell is its own.
- Taking opens a draft pull request closing the issue before any work is pushed,
  records it before acting on the claim, re-reads the links right after opening
  and again before the first work push, and withdraws in favour of a lower
  number. The early pull request has the issue's title, a body saying it closes
  the issue and that the description comes with the work, and one empty commit.
  Releasing closes it unmerged; merging marks it merged.
- A unit delivered from scoping to merge, or a plan executed whole, holds one
  pull request for its life. A plan across repositories holds one pull request,
  opened at pickup, that closes the unit's issue and merges after the plan's
  other pull requests; it is the plan's coordination pull request. A plan worked
  by independent sessions keeps one pull request per issue.
- Nothing the toolkit writes to a title, body or comment names a tool, fleet,
  run or session: no HTML comment, no `shirabe`, `koto` or `niwa`, no run,
  session or fleet id, no `store=`, `run=`, `topic=`, `exit=`, `intent=` or
  `mode=` line, no declaration, PR index or merge-order block. This holds with
  the setting off too.
- The record holds repository, number, issue, branch and a state of held,
  withdrawn, released or merged, outside GitHub, readable by every session of
  the fleet on any machine. With the setting on, a pull request missing from it
  is never ours. A pre-change pull request is ours only when the run that
  opened it still has its old run identity, which adopts it once.
- Every new check is one script with documented exits, `key=value` output and a
  `next=` line on every refusal. A change to what the reusable workflows read
  lands in two stages, and no `@main` caller fails at either.

## Decision Drivers

- **No new GitHub surface.** Plain issues, pull requests, closing keywords,
  draft state and assignees only. No App, label, bot comment or marker; the
  failure direction is "doesn't work", never "works by reading tool text".
- **Setting off is today minus tool content.** The off path keeps today's
  behaviour with assignment; the only change is that bodies lose tool content,
  which both paths share so there is one body shape to read.
- **The record is the only ownership signal with the setting on.** Anything on
  GitHub can be copied by anyone, so nothing read from GitHub may promote a pull
  request to "ours".
- **Reuse before adding.** The coordination pull request mechanism
  (`--coordination-pr` verified at setup, `coordination-pr-mismatch`, merged
  last, opened by `/scope`) is reused, not paralleled. The empty start commit
  precedent is reused for the early pull request.
- **Scripts, not judgement.** The happy path runs as scripts with fixed outputs,
  in keeping with how shirabe's koto templates already gate on script exits.
- **`@main` callers never break.** Reusable workflows change in an order that
  keeps every calling repository's checks passing at each step.
- **Shared files change narrowly.** `pick-facts.sh`,
  `koto-templates/coordinate.md` and `roadmap-status.sh` are shared with the
  earlier milestones, as are work-on's pickup and pull-request gates; each edit
  sits on a named earlier change and stays small.
- **Released-plugin reality.** Sessions run the released plugin, so a reader
  must accept both old and new shapes until the old shape is gone from every
  open pull request.
- **Builds only after the issue and assignment work ships.** Each assumption
  about that work is named so it can be checked when it lands.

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
