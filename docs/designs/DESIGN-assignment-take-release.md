---
schema: design/v1
status: Draft
problem: |
  No shirabe skill reads or writes an issue's assignee. The manager's only
  take-check is a prose instruction to read an issue's timeline for closing
  pull requests, `/work-on` starts any issue it is handed, and nothing changes
  on GitHub when a session takes, finishes or drops a unit. The manager, the
  worker and `/work-on` each need one shared, scripted reading of a unit's
  issue against the session's login, a take that assigns before any work
  exists and is confirmed by a read-back, a hand-back on the clean endings,
  and a status that names units held elsewhere and those gone silent.
upstream: docs/prds/PRD-assignment-take-release.md
---

# DESIGN: Taking and releasing a unit by assignment

## Status

Draft

## Context and Problem Statement

A roadmap is driven by a manager session (`/coordinate`), which runs a koto
workflow (`skills/coordinate/koto-templates/coordinate.md`) and dispatches
worker sessions to milestones through `dispatch-worker.sh`. A worker, or a
person, runs `/work-on` on one issue, and `/execute` runs a plan's issues
through `/work-on`. Earlier work gives every roadmap and every milestone its
own GitHub issue, and makes each unit the manager picks carry that issue.

Today none of those paths reads an assignee. The manager's pick facts
(`skills/coordinate/scripts/pick-facts.sh`) read the roadmap's features,
their dependencies and the run's own holdings; the only check against other
actors is a paragraph in `skills/coordinate/references/loop.md` ("Before
Dispatching an Issue") telling the agent to read the issue's timeline for a
pull request that closes it. That read is prose, runs after the pick, and
sees only pushed work. `/work-on`'s input resolution (`skills/work-on/SKILL.md`,
Input Resolution and Handling Blocking Labels) reads labels and stops on a
blocking one; it has no decline path for a unit someone else holds.

The PRD asks for the assignee to become the one signal every actor reads, so
the technical problem has five parts:

- **One reading.** Every skill must reduce an issue to the same five states
  against its own login: `done` (closed, or a merged pull request closes it),
  `contested` (assigned to its login and to another account), `own` (assigned
  to its login only), `held` (assigned to others only) and `free` (no
  assignee). For an unassigned open issue, an open closing pull request by
  another account reads `held` by its author, one by its own login reads
  `free`, and closed unmerged ones are ignored; an assignee always decides
  before any pull request. The timeline read in `loop.md` has to become part
  of this reading so the manager makes one read per unit, not two. A failed
  read is never `free`.
- **A take that can't silently fail.** A take adds the session's login as
  assignee before any branch, file, dispatch or pull request exists, and
  makes no write when the unit is already `own`. GitHub drops an assignee who
  lacks access without an error, and two takers can both succeed, so a take is
  confirmed by reading the issue back: login missing means the take fails
  with a way forward; another account beside it means the session removes its
  own login and declines. This write is outward, so it can't be a hidden side
  effect of a read script.
- **Placement in three workflows.** The manager takes the roadmap's issue
  when it starts driving the roadmap and each milestone's issue before it
  launches a worker, scoping-ahead included; the worker runs under the
  manager's login, so the assignment already names it. `/work-on` handed an
  issue takes it before its branch. `/execute` reads each plan issue before
  its work starts, skips any that reads `held`, `contested` or `done`, and
  assigns none. A manager asked to drive a roadmap whose issue reads `held` or
  `contested` declines at start.
- **Hand-back and its absence.** Exactly three endings are clean and remove
  the session's own login: a manager run that ends without closing its
  roadmap; a manager dropping a milestone without redispatching it; a
  `/work-on` run ending blocked or abandoned before any pull request exists.
  Every other ending, a crash, a worker that can't continue, a redispatch,
  leaves the assignment, and the next session on the same login reads it as
  `own`. A landed unit keeps its assignment.
- **What the manager shows.** Its pick facts and its status list every
  milestone of its roadmap that reads `held` or `contested`, with the holder,
  the issue and time since last activity; the pick never chooses one; with
  nothing `free` or `own` left whose dependencies have landed, it reports that
  nothing is free and names the held ones. A `held` milestone is named silent
  once 168 hours have passed since the latest of the issue's update time and
  each open referencing pull request's update time. A `contested` one is
  never silent. Naming writes nothing.

The only GitHub writes are adding and removing the session's own login as an
assignee: no comment, label, body text or marker. The files involved are
shared with neighbouring milestones (the pick facts script, the workflow
template, the roadmap status script, `/work-on`'s pickup and pull-request
steps), so every change here adds and removes or renames nothing. A later
change will let several sets of sessions on one login tell their claims apart
by pull request behind a per-user setting; this design reads no such setting
and keeps the decision that turns an assignee list into `own` in one function.

## Decision Drivers

- **One reading, one place.** The five-state reading and the `own` decision
  live in one script every skill calls, so the manager, `/work-on` and
  `/execute` can't drift apart, and the later per-user rule edits one
  function.
- **Deterministic happy path.** Reading the login, reading a unit, assigning,
  reading back and unassigning are scripts with documented output lines and
  exit codes and a test per exit code. No step needs agent judgement when
  everything works.
- **Outward writes are visible steps.** An assignee write changes a public
  object. Following the convention in
  `skills/scope/scripts/publish-scoping-pr.sh`, the write runs as an
  agent-run step whose result a read-only gate confirms, never as a side
  effect of a read or a `default_action`.
- **Fail toward not working.** Any read that can't decide (network, rate
  limit, permission, unreadable login) leaves the unit alone and prints a
  way forward: a command to re-run or a person action.
- **Additive changes to shared files.** No existing state, verdict word,
  pick-facts field, evidence field or output line in the shared files is
  removed or renamed. New verdicts take unused codes in the manager's verdict
  table (`skills/coordinate/scripts/coord-verdict.sh`).
- **Testable without GitHub.** Every new `gh` call is answered by the
  stubbed `gh` the suites already use, so a two-account scenario, a race and
  each failure run under `run-tests.sh`. The shared `gh` stub for `/work-on`'s
  engine suites (`scripts/lib/gh-issue-testlib.sh`) answers only
  `gh issue view --json labels,body` today and must learn the new calls.
- **One read per unit per pick.** The pick facts already query GitHub in one
  pass; folding assignees and closing pull requests into that pass keeps the
  pick within today's call budget for a roadmap of a few dozen milestones.

## Considered Options

### Decision 1: Where the reading lives

Resolved inline.

Three skills need the same five-state reading, and the PRD requires that the
comparison of an assignee list with the session's login happen in one
function, so a later per-user rule can refine it without touching callers.
The manager reads every milestone at once in its pick facts, which already
make one GitHub GraphQL query; `/work-on` and `/execute` read one issue at a
time.

Key assumptions:

- Each unit the manager picks carries its issue as `owner/repo#n`, and the
  roadmap records its own issue (earlier work).
- The login pattern `RE_LOGIN` and the output scrubber now in
  `skills/coordinate/scripts/state-common.sh` can move to `scripts/lib/`
  with coordinate re-sourcing them unchanged.
- GitHub's GraphQL issue node gives assignees, state, `updatedAt`,
  `closedByPullRequestsReferences` (state, merged, author, `updatedAt`) and
  cross-referenced timeline items, so one query answers the whole reading.

#### Chosen: one classifier library and one script

`scripts/lib/claim-state.sh` holds the classifier: given an issue's state,
assignees, closing pull requests and the login, it prints the claim, the
holders and how they were found. Its `own_of` function is the only place an
assignee list meets the login. `scripts/unit-claim.sh` wraps it with the
GitHub read for one issue and the read-backs (Decision 2). The manager's
`pick-facts.sh` sources the library and feeds it the fields it adds to its
existing GraphQL query, so the pick makes no extra call per unit.

#### Alternatives Considered

- **A copy of the reading in each skill.** Three classifiers drift, and the
  later per-user rule would have three places to change.
- **The reading inside `pick-facts.sh` only.** `/work-on` and `/execute`
  have no batched read and would write their own.
- **A `shirabe claim` subcommand in the Go binary.** Every caller is a bash
  script run under stubbed `gh` in the suites; a binary would gate the
  feature on a release and test differently from everything around it.

### Decision 2: How the assignee write runs and is confirmed

Resolved inline.

An assignee write changes a public object, GitHub drops an assignee who
lacks access with no error, and two accounts assigning at once both succeed.
The PRD asks for a take confirmed by reading back, and for a race to make
both takers back off.

Key assumptions:

- A koto command gate may call `gh` read-only, as existing gates do.
- A directive can name the repository, number and login the preceding read
  captured, so the agent runs one fixed command.

#### Chosen: an agent-run write, confirmed by a read-only gate

The workflow directive names one command for the agent to run,
`gh issue edit <n> --repo <owner/repo> --add-assignee <login>` (or
`--remove-assignee`). The state's command gate runs `unit-claim.sh
verify-take` or `verify-release`, which reads the issue back and exits with
a code the transitions route on. A unit that already reads `own` routes past
the write state, so it is taken with no write.

#### Alternatives Considered

- **The write as a `default_action`.** A hidden outward write, against the
  convention in `skills/scope/scripts/publish-scoping-pr.sh`; a fallback
  re-run could write twice.
- **The write inside the read script.** A read with a side effect: a test or
  a dry reader would assign.
- **Trusting `gh`'s exit code with no read-back.** GitHub returns success for
  a dropped assignee and for both racers.

### Decision 3: Where take, decline and hand-back attach

Resolved inline.

The manager's workflow and `/work-on`'s are koto templates with many
existing states, verdict words and tests. The PRD forbids removing or
renaming any of them, and asks for the take after every reason not to
dispatch has been checked but before any branch, file, holding or worker
exists.

Key assumptions:

- Scoping-ahead dispatches pass through `dispatch_check` like execution
  dispatches, so one take state covers both.
- `/work-on` children that a plan spawns don't run `work-on-open.sh`;
  `/execute`'s own check covers them and they assign nothing.
- If earlier work adds its own state on the `dispatch_check` to `dispatch`
  edge, the take sits after it.

#### Chosen: new states inserted on existing edges

In the manager: a `take_roadmap` read and a `take_roadmap_write` between
`start` (verdict `active`) and `start_posture`; a `take_milestone` read and a
`take_milestone_write` between `dispatch_check` (verdict `ok`) and
`dispatch`; a `release_roadmap` state on the edges into `done_stopped` and
the reviewer hand-over into `done_handed_over`; a `release_milestone` state
on the edges where a dispatched milestone is dropped without a redispatch.
In `/work-on`: `work-on-open.sh` reads the issue and refuses a held one
before any session exists; a `take_issue` state precedes
`setup_issue_backed`; a `release_issue` state precedes `done_blocked` when
no pull request exists. In `/execute`: a `claim_check` state reads the plan's
issues before `spawn_and_await` starts any.

#### Alternatives Considered

- **Taking inside `dispatch-worker.sh`.** An outward write hidden in the
  launch script, and a failed take would leave a half-written holding.
- **Taking at the pick.** A deferral, the cap or a pause found afterwards
  would leave an assigned unit with no worker.
- **Taking in `/work-on` at the first commit or at pull-request creation.**
  Leaves the window, between local work starting and GitHub showing it, that
  the feature closes.

### Decision 4: How held and silent milestones reach the pick and the status

Resolved inline.

The PRD asks the pick facts and the status a person reads to list every
milestone held elsewhere, with holder, issue and time since last activity,
to mark silent ones, and to report when nothing is free.

Key assumptions:

- The pick decider and `pick-slice.jq` read named fields and ignore fields
  they don't know.
- "Waiting to be assigned" in `loop.md` and `assigned?` in `pick.json` use
  "assigned" for the record's Standing rows, so new names say "claim" and
  "holder" to avoid the clash.

#### Chosen: additive fields on each unit, shown like `Paused:`

`pick-facts.sh` adds `claim`, `holders`, `claim_via`, `last_activity`,
`age_hours` and `silent` to each unit in `coord/pick.json`. `pick-slice.jq`
leaves `held` and `contested` units out of the units the pick may choose and
carries them in a new `held` list. When the slice has no unit left that is
`free` or `own` with its dependencies landed and no live holding, the pick
facts verdict is the new `nothing-free`. `progress-view.sh` prints a
`Held elsewhere:` line above its table, placed like the existing `Paused:`
line, naming each one.

#### Alternatives Considered

- **A separate held-check script on the status path.** A second read per
  unit.
- **Writing held units into the roadmap's Status column through
  `roadmap-status.sh`.** Writes a roadmap file, landed as a pull request, for
  a fact GitHub already shows.
- **Listing only silent units.** Hides the healthy claim that explains why
  nothing is moving.

## Decision Outcome

The four decisions make one shape. There is one reading
(`scripts/lib/claim-state.sh`), reached in two ways: the manager's pick facts
call it for every milestone from their existing query, and `unit-claim.sh`
calls it for one issue. Every take, in every skill, is the same three steps:
a fresh read of that one issue, an agent-run `gh issue edit` naming the
session's own login, and a read-only gate that reads the issue back. The
three steps live in new workflow states placed on existing edges. The manager
takes its roadmap's issue after its start check and each milestone's issue
after its dispatch check, so scoping ahead takes too. `/work-on` declines a
held issue in `work-on-open.sh` before any session exists, and takes before
its branch. `/execute` reads its plan's issues before spawning any and skips
the held ones. Clean hand-backs pass through a release state with the same
write-then-read-back pair; every other ending leaves the assignment for the
next session on the same login to read as `own`.

The before-dispatch timeline read in `skills/coordinate/references/loop.md`
is folded in, not kept beside the reading and not dropped. Its job, catching
pushed work on an unassigned issue and a merged pull request that already
closed it, is now the classifier's second rule (an open closing pull request
by another account reads `held`; a merged one reads `done`), fed from the
same query. The paragraph in `loop.md` and the bullet in the template that
cites it are rewritten to point at the claim fields, so the agent makes no
separate timeline read.

The manager shows what it doesn't hold through new fields in its pick facts
and one `Held elsewhere:` line in its status. Silence is computed at the read
against a fixed 168 hours, from timestamps GitHub stamps. Nothing in the
design writes anything other than the session's own login as an assignee.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
