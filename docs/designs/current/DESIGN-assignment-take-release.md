---
schema: design/v1
status: Current
problem: |
  No shirabe skill reads or writes an issue's assignee. The manager's only
  take-check is a prose instruction to read an issue's timeline for closing
  pull requests, `/work-on` starts any issue it is handed, and nothing changes
  on GitHub when a session takes, finishes or drops a unit. The manager, the
  worker and `/work-on` each need one shared, scripted reading of a unit's
  issue against the session's login, a take that assigns before any work
  exists and is confirmed by a read-back, a hand-back on the clean endings,
  and a status that names units held elsewhere and those gone silent.
decision: |
  One classifier library (scripts/lib/claim-state.sh) reduces an issue to
  done, contested, own, held or free against the session's login, with its
  own_of function the only place an assignee list meets the login. A
  milestone with no assignee and no open closing pull request takes its
  roadmap issue's claim, so holding a roadmap holds its unclaimed milestones
  with no write on them. The manager's pick facts call it for every milestone from their existing
  GraphQL query; scripts/unit-claim.sh calls it for one issue. Every take is
  a fresh read, an agent-run gh issue edit naming the session's own login,
  and a read-only gate that reads the issue back. New states on existing
  edges take the roadmap after the start check and each milestone after the
  dispatch check, decline a held issue in work-on-open.sh before any session,
  take before /work-on's branch, and skip held plan issues in /execute. Clean
  hand-backs pass a release state; every other ending keeps the assignment.
  The before-dispatch timeline read is folded into the classifier.
rationale: |
  One function keeps three skills from drifting and gives the later per-user
  rule one place to change. Agent-run writes with read-back gates follow the
  repo's rule that outward writes are visible steps, and the read-back is the
  confirmation GitHub's silent drops and concurrent assignments require.
  Placing the take after every reason not to dispatch, and before any holding
  or branch, closes the window where a unit looks free while work exists.
  Additive fields and states leave the files neighbouring work also edits
  with nothing removed or renamed.
upstream: docs/prds/PRD-assignment-take-release.md
decision_provenance: inline-resolved
---

# DESIGN: Taking and releasing a unit by assignment

## Status

Current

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
  to its login only), `held` (assigned to others only) and `free` (nothing claims it). For a
  milestone with neither an assignee nor an open closing pull request, its
  roadmap issue's assignees decide, so holding a roadmap holds its unclaimed
  milestones. For an unassigned open issue, an open closing pull request by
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
  once 168 hours (the default; a Run `silent-hours` row sets another) have
  passed since the latest of the issue's update time and each open
  referencing pull request's update time. A `contested` one is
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
`dispatch`; a release state on the edges into `done_stopped` and another on
the reviewer hand-over into `done_handed_over`; a `release_milestone` state
the pick facts route to when a milestone the run took is put on hold with no
live worker.
In `/work-on`: `work-on-open.sh` reads the issue, with its GitHub parent as
the roadmap issue when the parent is in the same repository, and refuses a
held one before any session exists; a `take_issue` read and a `take_issue_write`
precede `setup_issue_backed`; a `release_issue` state precedes `done_blocked` when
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

`pick-facts.sh` adds `claim`, `holders`, `claim_via`, `pr_open`,
`last_activity`, `age_hours` and `silent` to each unit in `coord/pick.json`. `pick-slice.jq`
leaves `held`, `contested` and unreadable units out of the units the pick may choose and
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
against 168 hours unless the manager's record sets another threshold, from
timestamps GitHub stamps. Nothing in the
design writes anything other than the session's own login as an assignee.

## Solution Architecture

### Overview

A unit's claim is computed in one library and read in two ways. Writes are
always an agent-run `gh issue edit` naming the session's own login, followed
by a gate that reads the issue back. The manager, `/work-on` and `/execute`
each gain states placed on existing edges; no state, verdict word, evidence
field, pick-facts field or output line is removed or renamed.

```
            +-----------------------------+
            | scripts/lib/claim-state.sh  |  classify(), own_of()
            +-------------+---------------+
                          |
       +------------------+-------------------+
       |                                      |
 pick-facts.sh (batched GraphQL)       scripts/unit-claim.sh
   -> coord/pick.json claim fields       read | verify-take | verify-release
   -> pick-slice.jq held list            (one issue, read-only)
   -> progress-view.sh "Held elsewhere:"        |
                                    +-----------+------------+
                                    |           |            |
                           coordinate.md   work-on.md    execute.md
                           take_/release_  take_issue,   claim_check
                           states          release_issue
```

### Components

**`scripts/lib/claim-state.sh`** (new). Sourced, no I/O. `classify` takes a
JSON object (issue `state`, `assignees` logins, `closing` pull requests with
`state`, `merged`, `author`, `updatedAt`, `referencing` open pull requests
with `updatedAt`, issue `updatedAt`, and `parent`, the milestone's roadmap
issue as `{state, assignees}` or `null`) and the login, and prints one JSON
object: `claim` (`done|contested|own|held|free`), `holders` (logins other
than the session's, in assignee order, or the closing pull request's
author, or the roadmap issue's assignees), `claim_via`
(`assignee|pr|roadmap|closed|merged-pr|none`), `pr_open` (`true` when an
open pull request closes the issue),
`last_activity` (the latest of the issue's and each open referencing pull
request's `updatedAt`), `age_hours` and `silent` (`true` only for `held`
through an assignee or a pull request, with `age_hours` at or over the
silence threshold, 168 by default; a milestone
held through its roadmap is waiting its turn and is never silent). The rules run in the PRD's order: closed or a
merged closing pull request is `done`; then the assignee list decides through
`own_of`; only an empty assignee list consults open closing pull requests,
where another author is `held` (or `contested`, below) and the session's own login is `free`; closed
unmerged pull requests are ignored. Only an issue with neither an assignee
nor an open closing pull request consults `parent`: an open parent's
assignee list goes through the same `own_of`, so the milestone reads `own`,
`held` or `contested` with `claim_via: roadmap`; a closed or unassigned
parent, or none, leaves it `free`. This is how holding a roadmap holds every
milestone in it that has no claim of its own, with no write on the
milestone, and why a milestone claimed before its roadmap was taken keeps
its own claim. `own_of` is the one function that
compares an assignee list with the login, and it is the seam the later
per-user rule refines. It also holds `RE_LOGIN` and the scrubber, moved from
`skills/coordinate/scripts/state-common.sh`, which keeps sourcing them.

**`scripts/unit-claim.sh`** (new). Read-only. Three modes over one issue:

```
unit-claim.sh read           --issue <owner/repo#n> [--parent <owner/repo#n> | --issue-parent] [--login L] [--allow-repos R1,R2]
unit-claim.sh verify-take    --issue <owner/repo#n> [--login L] [--allow-repos R1,R2]
unit-claim.sh verify-release --issue <owner/repo#n> [--login L] [--allow-repos R1,R2]
```

`--login` defaults to `gh api user --jq .login`, checked against `RE_LOGIN`.
`SHIRABE_TEST_LOGIN` is a test setting, not a feature: when it is set and no
`--login` is given, the reads take it as the session's login in place of `gh
api user`, so a walkthrough with one account can play the second. An
invalid value reads unreadable. Writes still go out under the token's
account, so `verify-take` and `verify-release`, which check a write, ignore
it. The manager's pick facts take it the same way.
`--allow-repos` is a comma-separated list of `owner/repo`; an issue outside
it exits 2. The manager passes the roadmap's own repository and the
repositories its units already name. `/work-on` and `/execute` pass nothing:
the issue they were handed is the one they read. Without the flag no
repository check runs.
`--parent` names the milestone's roadmap issue, which the manager takes from
the roadmap's file; the same GraphQL query reads its `state` and
`assignees` under a second alias, so the read stays one call.
`--issue-parent` is the open path's form: `/work-on`, given only an issue
number, has no roadmap file, so the same query reads the issue's sub-issue
`parent` on GitHub and takes it as the roadmap issue when it is in the
issue's own repository; a parent in another repository, or none, reads the
issue alone. It is the rule the held read uses for its parent, applied to the
open path, and the two take the same answer from the same field.
`--issue-parent` with `--parent` is a usage error. `/execute` passes neither.
A milestone in a repository whose roadmap issue is not its GitHub parent
still can't see an inherited hold on the open path (a stated gap, below). `--allow-repos` covers the `--parent` issue's repository
too, so a roadmap file naming a parent outside the allowed set exits 2. The
verify modes take no parent: they ask only whether the login is in the
issue's own assignee list, so a milestone write GitHub silently dropped
reads as login missing (exit 13) even under a roadmap the login holds, and
never as confirmed through the roadmap.
Every mode prints `key=value` lines on stdout: `issue=`, `login=`, `claim=`,
`holders=` (comma-separated), `via=`, `last_activity=`, `age_hours=`,
`silent=`, `pr_open=`, `parent=`, `verdict=` (the word the manager's verdict table routes on,
below), and on a refusal or failure `reason=` and `next=`, the way forward.
`read` prints `verdict=take-free` for `free` and for `own` through the
roadmap (the manager still writes the milestone's visible assignment), and
`verdict=take-own` only when the login is in the issue's own assignee list.
Exit codes, which `/work-on`'s and `/execute`'s gates route on directly:

| Mode | 0 | 10 | 11 | 12 | 13 | 2 | 64 |
|------|---|----|----|----|----|---|----|
| `read` | `free` or `own` | `held` | `contested` | `done` | | read failed | usage |
| `verify-take` | `own` confirmed | another account beside the login | | | login missing | read failed | usage |
| `verify-release` | login absent | | | | login still present | read failed | usage |

Exit 2 covers a network error, a rate limit, a permission error, an
unreadable login, a truncated list (a `pageInfo.hasNextPage` on assignees or
pull requests) and an issue outside `--allow-repos`, each with its own `reason=` and `next=`. A failed read never
prints `claim=free`, and `unreadable` is never one of the five claims: it is
the marker for "no reading", printed as `claim=unreadable`, and every caller
leaves such a unit alone.

An open pull request that closes an unassigned issue keeps the unit from
being taken whenever another account wrote it (one by the session's own login
reads `free`): when a session can't be sure a unit is free,
it leaves it alone and a person decides. GitHub's `authorAssociation` sorts
the two cases. An author who is `OWNER`, `MEMBER` or `COLLABORATOR` makes the
unit `held` by that author. Any other author, a fork's pull request saying
"Fixes #n" included, makes it `contested`, shown on the `Held elsewhere:`
line with the author so a person decides; it is never taken, never
commented on, and, like every `contested` unit, never named silent. A pull
request whose author is a deleted account (a null author) reads the same
way, as `contested` by `ghost`.

The verify modes absorb GitHub's read-after-write lag: they read up to three
times, two seconds apart, and decide only on a read that shows the write or
on the third read. `verify-take` reports another account (exit 10) as soon as
any read shows one.

**`skills/coordinate/scripts/pick-facts.sh`** (changed). Its query reads the
roadmap's own issue (`state`, `assignees`) once and passes it as every
milestone's `parent`. Its GraphQL query
for each unit's issue gains `assignees`, `state`, `updatedAt`,
`closedByPullRequestsReferences(includeClosedPrs: true)` and the open
pull requests among its cross-referenced timeline items. It calls `classify`
per unit and adds the claim fields to each unit in `coord/pick.json`.
A read failing for a unit sets that unit's `claim` to `unreadable`, with
the reason, and the slice leaves it alone like `held`. The pick facts also
read the session key `coord/takes.json` (below): a unit this run saw crowded
twice is listed as `raced` and not offered again in this run.

**`skills/coordinate/scripts/pick-slice.jq`** (changed). Units whose `claim`
is `held`, `contested` or `unreadable` leave the choosable list and go to a
new `held` array with holder, issue, age, `silent`, `claim_via` and
`pr_open`. A unit that reads `own` through the roadmap stays choosable, like
`free`.

**`skills/coordinate/scripts/progress-view.sh`** (changed). One line above
the table, beside `Paused:`:
`Held elsewhere: #12 by @alice (3d); #14 by @bob, silent (9d); #15 contested by @me and @carol; #16 by @dave with the roadmap, no pull request`.
A milestone held through its roadmap is shown that way; one with an open
closing pull request of its own is in work or handed to someone, and is
shown by its assignee or author as before.

**`skills/coordinate/scripts/coord-verdict.sh`** (changed). New verdict
words on unused codes:

| Word | Code | State | Routes to |
|------|------|-------|-----------|
| `take-free` | 23 | `take_roadmap`, `take_milestone` | the write state; also a milestone that reads `own` only through its roadmap, whose assignment is written to show the work |
| `take-own` | 24 | both | `start_posture` or `dispatch`, no write; only an issue already assigned to the login |
| `take-held` | 27 | both | `done_declined` (roadmap) or `pick_facts` (milestone) |
| `take-done` | 28 | both | `start_posture` (roadmap: the close path runs as today and starts no unit's work) or `pick_facts` |
| `nothing-free` | 33 | `pick_facts` | `wait` |
| `take-confirmed` | 29 | the write states | `start_posture` or `dispatch` |
| `take-crowded` | 56 | the write states | `release_roadmap_declined` (roadmap), whose `released` goes to `done_declined`, or `release_milestone` then `pick_facts` (milestone) |
| `take-dropped` | 57 | the write states, on `verify-take` exit 13 (login missing) | `done_declined` (roadmap) or `wait` (milestone), with the `next=` line in the capture |
| `release-owed` | 34 | `pick_facts` | `release_milestone`, then `pick_facts` |
| `released` | 58 | the release states | the state's one terminal (below) |
| `release-pending` | 59 | the release states | itself, after a re-run |

A word listed for "both" states routes per state: koto transitions belong to
the state they leave, so `take-own` from `take_roadmap` goes to
`start_posture` and from `take_milestone` to `dispatch`, with no evidence
field choosing between them. Every manager state routes through
`coord-verdict.sh` like every existing gate: `unit-claim.sh` prints `verdict=<word>`, and the gate maps it. A read
that fails (`unit-claim.sh` exit 2) makes `coord-verdict.sh` exit 2, the
existing "the read failed, fix the cause and tick again" fallback every
manager read state already carries, with the `next=` line in the captured
output. No state treats a failed read as any claim.

**`skills/coordinate/koto-templates/coordinate.md`** (changed). New states:

- `take_roadmap`: `default_action` runs `unit-claim.sh read` on the roadmap's
  issue; reached from `start` on `active` (20). `discipline` (21) still goes
  straight to `start_posture`: a discipline has no roadmap issue.
- `take_roadmap_write`: the directive names the `--add-assignee` command; the
  gate runs `verify-take`.
- `take_milestone`, `take_milestone_write`: the same pair for the unit
  `dispatch_check` passed, reached on `ok` (40), leading to `dispatch`. The
  milestone read is a fresh read of the one issue with `--parent` set to the
  roadmap's issue: the pick's listing can be minutes old, and the take is
  what makes a stale pick safe. The milestone's assignment is a visible one:
  the roadmap's assignment already carries the claim on the milestone, and
  this one shows a person opening the issue that it is in work. Its write
  and read-back still run, and fail the same way, so the dispatch never runs
  on a milestone the read-back shows crowded.
- `release_roadmap_stopped` and `release_roadmap_handed_over`: one release
  state per terminal, so each routes `released` to exactly one target. The
  directive names `--remove-assignee`; the gate runs `verify-release`. The
  edges into `done_stopped` target the first and the `handed_over` edge into
  `done_handed_over` the second, and each goes on to its terminal with the
  same `context_assignments`. A third, `release_roadmap_declined`, is where a
  crowded roadmap take goes: it removes the run's own login, and `released`
  goes to `done_declined` naming the other account. The `closed` edges into `done` don't.
- `release_milestone`: the same pair for a milestone the manager drops. A
  milestone dropped before its pull request opened is torn down with its
  handoff comment on its issue: `teardown-handoff.sh` takes a unit named by
  its milestone tag (`Milestone 1`) to the issue the pick facts list for that
  tag, in the holding's repository, and refuses a handoff comment that names
  the worker's topic, its job, session or dispatch id, or the manager's
  session, since text on GitHub identifies no tool or run.
  `pick-facts.sh` emits `release-owed` when a unit this run took (it is in
  `coord/takes.json`) is still assigned to the login, has no live holding, and stands paused in
  the record's Standing section. The `failure` state is not a hand-back: its
  `redispatch` arm keeps the assignment for the new worker and its
  `escalate` arm raises a decision while the unit stays held. A unit
  assigned to the login with no holding and no pause, which is what a crash
  leaves, is not released either: it is listed for redispatch. Once released,
  the milestone reads `own` through the roadmap again, which is choosable
  and not owed: the run's claim on it goes on through the roadmap until the
  roadmap's own release.
- Each take and release appends to the session key `coord/takes.json`
  (issue, `took|adopted|crowded|released`, time). The release states act
  only on an issue this run took or adopted as `own` at a take state, so a
  run that never reached a take releases nothing.
- `done_declined`: a failure terminal, like `done_not_active`, with outcome
  `held` and the holder and way forward in `failure_reason`.

The bullet at the template's "Before dispatching an issue" line and the
"Before Dispatching an Issue" section of `references/loop.md` are rewritten
to say the take states and the claim fields do this read.

**`skills/work-on/scripts/work-on-open.sh`** (changed). For an issue input
(not a plan-backed child), before `koto init`, it runs `unit-claim.sh read`.
`held` and `contested` print `refused=held`, `holder=`, `issue=` and
`next=` and exit 2, its existing refusal code; `done` prints
`refused=done`. Nothing is created. A read failure prints `refused=unreadable`
with `reason=` and `next=`.

**`skills/work-on/koto-templates/work-on.md`** (changed). `take_issue` sits on
the edge into `setup_issue_backed`, before the branch. Its `default_action`
runs `unit-claim.sh read` again (the issue may have changed since
`work-on-open.sh` read it): exit 0 with `claim=own` goes on to
`setup_issue_backed` with no write; exit 0 with `claim=free` goes to
`take_issue_write`; exits 10 to 12 go to `done_blocked` with the holder and
`next=` in its reason, which is safe because nothing exists yet; exit 2 is the
fallback that re-runs the read. `take_issue_write`'s directive names the
`--add-assignee` command and its gate runs `verify-take`: 0 goes on, 10 goes
to `release_issue` and then `done_blocked` naming the other account, 13 goes
to `done_blocked` with the permission `next=`. `release_issue` sits on the edges into `done_blocked`
and the abandon terminal, taken only when this run made the assignment
itself (the session key `work/took_issue`, written when
`take_issue_write`'s add-assignee write runs, before `verify-take`, so a
crowded take is released too) and no pull request exists for the issue (`owned-pr.sh`
finds none); its gate runs `verify-release`. A run that read `own` at
`take_issue`, such as a manager's worker on a milestone the manager took,
never reaches it: the assignment is the manager's to keep or release. Edges
into `done` and `done_waiting` are untouched.

**`skills/execute/scripts/claim-check.sh`** (new). Runs `unit-claim.sh
read` for each issue in a list and writes the session key
`exec/claims.json`: one entry per issue with its claim, holders and `next=`.
Exit 0 when every read decided, 2 when any failed. It makes no write.

**`skills/execute/koto-templates/execute.md`** (changed). `claim_check`
before `spawn_and_await` runs `claim-check.sh` over the issues the next spawn
would start. `spawn_and_await` reads `exec/claims.json` and leaves out any
issue that reads `held`, `contested`, `done` or `unreadable`; the run's
report names each one with its holder and `next=`. Nothing is assigned.

### Key Interfaces

The claim fields in `coord/pick.json`, per unit, all new:

```json
{"claim": "held", "holders": ["alice"], "claim_via": "assignee", "pr_open": false,
 "last_activity": "2026-12-01T10:00:00Z", "age_hours": 290, "silent": true}
```

The way-forward lines every refusal and failure prints, as `next=`:

| Case | `next=` |
|------|---------|
| held by an assignee | `ask @<holder> to unassign <issue>, or reassign it on GitHub, then re-run` |
| held by a pull request | `<issue> has open pull request <pr> by @<author>; close it or assign the issue, then re-run` |
| contested by assignees | `unassign one of @<a>, @<b> on <issue>, then re-run` |
| contested by a pull request | `<issue> has open pull request <pr> by @<author>, not a collaborator; a person closes it or assigns the issue, then re-run` |
| truncated list | `<issue> has more assignees or pull requests than one read returns; resolve it on GitHub, then re-run` |
| outside the allowed repositories | `<issue> is not in a repository the roadmap names; fix the roadmap's reference, then re-run` |
| raced | `<issue> was crowded twice this run; check its assignees on GitHub, then re-run` |
| done | `<issue> is closed or merged; pick another unit` |
| login missing after take | `@<login> lacks access or the token lacks Issues write on <repo>: add @<login> as a collaborator, or grant the token Issues read and write, then re-run` |
| network | `re-run once GitHub is reachable: <the same command>` |
| rate limit | `re-run after <reset time>: <the same command>` |
| permission | `run gh auth status and grant repo scope, then re-run` |
| unreadable login | `run gh auth login, then re-run` |
| release still present | `re-run the release; if it persists, unassign @<login> on <issue> by hand` |

### Data Flow

A manager starting on a roadmap: `start` (active) reads nothing new;
`take_roadmap` reads the roadmap's issue. `free` goes to the write, the
agent runs `gh issue edit --add-assignee`, the gate reads back, and
`take-confirmed` goes to `start_posture`. `own` skips the write. `held` ends
at `done_declined` naming the holder. Each pick then reads every milestone
in one query; held ones are listed, never chosen. A chosen unit passes
`dispatch_check`, then `take_milestone` reads that one issue again, writes,
verifies, and only then `dispatch-worker.sh` writes the holding and launches
the worker. A race shows up at `verify-take` as `take-crowded`: the manager
removes its own login through `release_milestone` and goes back to
`pick_facts`, where the unit now reads `held`.

A crash leaves both assignments. The next manager on the same login finds
the record, `take_roadmap` reads `own` and makes no write, reconcile finds
the stranded holding as it does today, and the pick facts list each unit
assigned to its login (`claim_via: assignee`) with no live holding as the
coordinator's own to redispatch; its `take_milestone` reads `own` and writes
nothing. The roadmap's other unassigned milestones read `own` through the
roadmap and wait for their pick as before.

A second account's manager on the same roadmap reads the roadmap's issue
`held` and declines. A second account's `/work-on` handed a milestone issue
directly reads the issue's GitHub parent: a milestone that is a sub-issue of
the held roadmap issue reads `held` through the roadmap and is declined with
the roadmap issue named. A milestone with no parent in its own repository
sees `free` unless it is assigned or has an open closing pull request; that
is the stated gap.

`/work-on 42` on an issue assigned to another account stops in
`work-on-open.sh` with `refused=held` and the holder, before any session,
branch or commit. On a free issue the run goes through `take_issue` before
its branch.

### How each outcome is seen

| Outcome | Seen as | Test |
|---------|---------|------|
| A manager takes a roadmap and dispatches one milestone; both issues end assigned | stubbed `gh` records two `--add-assignee <login>` writes, the read-backs show one assignee each, the holding is written after the second | coordinate engine test, two-account stub |
| A milestone a second account assigned by hand is passed over however long it sits | `pick.json` shows `claim: held`, the slice's `held` list names it, repeated picks never reach `take_milestone` for it, including at `age_hours: 720` | `pick-facts_test.sh`, `pick-slice` test |
| A session asked to work another account's issue declines and names the assignee | `work-on-open.sh` prints `refused=held`, `holder=<account>`, `next=`; no session exists afterwards; `gh` stub records no write | `work-on-open_test.sh` |
| A clean hand-back leaves the issue unassigned and another session can take it | `release_roadmap_stopped` and `release_issue` (blocked, no PR) leave the read-back without the login; a second run's `read` returns `free` and its take confirms | coordinate and work-on engine tests |
| A roadmap held by a second account holds its unassigned milestones | `pick.json` shows `claim: held`, `claim_via: roadmap`, `pr_open: false` for each; none is picked; none is named silent at `age_hours: 720`; the stub records no write | `claim-state` and `pick-facts` tests |
| A milestone assigned elsewhere, untouched past 168 hours, is named silent without being touched | `progress-view.sh` prints `silent` for it at 168 hours and not at 167; the stub records no write of any kind | `claim-state` and `progress-view` tests |

## Implementation Approach

The work is four parts by component, landed in shirabe in one pull request.
Each part names the files it edits; the PLAN orders them by behaviour, so the
reading lands with its first caller rather than on its own.

### Step 1: The reading

Adds `scripts/lib/claim-state.sh` and `scripts/unit-claim.sh` with their
tests (`scripts/lib/claim-state_test.sh`, `scripts/unit-claim_test.sh`),
gives `classify` its `parent` input and `unit-claim.sh` its `--parent`
flag, moves `RE_LOGIN` and the scrubber from
`skills/coordinate/scripts/state-common.sh` to the library (coordinate keeps
sourcing them), declares `unit-claim.sh` in the `requires.tsv` of each skill that calls it
(`skills/work-on/`, `skills/coordinate/`, `skills/execute/`) and lists the
tests in `scripts/ci/static-checks.list`. Teaches
`scripts/lib/gh-issue-testlib.sh` to answer the assignee and closing-pull-
request reads and the assignee writes, and to log each `gh` call, so later
steps' suites can assert "no write but the session's own login". No skill
calls the script yet. Depends on nothing.

### Step 2: The manager

Edits `skills/coordinate/scripts/pick-facts.sh` (which reads the
roadmap's issue once and passes it as each milestone's parent), `pick-slice.jq`,
`progress-view.sh`, `coord-verdict.sh`, `skills/coordinate/koto-templates/coordinate.md`
(new take, release and `done_declined` states and the rewritten
before-dispatch bullet), `skills/coordinate/references/loop.md` (the
"Before Dispatching an Issue" section) and their tests
(`pick-facts_test.sh`, `progress-view_test.sh`, a new
`take-release_engine_test.sh`), with script cases in
`skills/coordinate/evals/evals.json`. It sits on the earlier milestone's
change to `pick-facts.sh` (the unit's issue reference) and to the template;
`roadmap-status.sh` is not edited by this design. Depends on Step 1.

### Step 3: `/work-on`

Edits `skills/work-on/scripts/work-on-open.sh` (the decline),
`skills/work-on/koto-templates/work-on.md` (`take_issue`, `release_issue`),
`skills/work-on/SKILL.md` (Input Resolution names the decline and the take)
and their tests (`work-on-open_test.sh` and the engine suite), plus
`skills/work-on/evals/evals.json`. It sits on the earlier milestone's change
that has `/work-on` create an issue for a free-form task: that issue is taken
here like any other. Depends on Step 1.

### Step 4: `/execute`

Edits `skills/execute/koto-templates/execute.md` (`claim_check`), adds
`skills/execute/scripts/claim-check.sh` (the per-issue loop over
`unit-claim.sh read`, writing `exec/claims.json`) with its test, and
`skills/execute/evals/evals.json`. Depends on Step 1.

Steps 2, 3 and 4 are independent of each other once Step 1 is in place.

### Assumptions about earlier work

- The roadmap records its own issue and each milestone's issue, and each unit
  in `coord/pick.json` carries its issue as `owner/repo#n`. A unit with no
  issue isn't dispatched, so `take_milestone` always has an issue to read.
- A milestone's pull request references its issue in a form that doesn't
  close it. To recheck against the earlier milestone's pull request before
  the manager part (Step 2 here, the PLAN's Steps 3 and 4) starts: the later per-user rule counts a claim only while a pull
  request that closes the issue is open, so this design doesn't depend on
  either form. The silence clock reads every open referencing pull request
  through the cross-referenced timeline items, which covers both, and the
  classifier reads closing references; if milestone pull requests turn out to
  close their issues, an open one by the session's own login on an unassigned
  issue already reads `free`, and nothing else changes.
- A public milestone issue whose roadmap lives in a private repository is
  not linked to the roadmap's issue on GitHub, as the earlier
  roadmap-milestone-issues work leaves it. So the manager takes the parent
  from the roadmap's file, and a session given only a milestone's issue
  number takes it from the GitHub sub-issue parent where one exists in the
  same repository. Where none exists it can't see a hold it inherits, and
  this design accepts that gap rather than reading a link that isn't there.
- `/work-on` handed a free-form task creates an issue for it first, so every
  `/work-on` run has an issue to take.
- Earlier work assigns nothing: every assignee write in the product is this
  design's.

If an earlier milestone lands one of these differently, the manager part or the `/work-on` part
reads its actual shape; the classifier does not change.

### The seam for the later per-user rule

`own_of` in `scripts/lib/claim-state.sh` takes the assignee list and the
login and returns whether the unit is the session's own. The later rule,
which counts a claim on one login only while a pull request that closes the
issue is open, refines `own_of` behind a setting; with the setting off,
`own_of` is exactly this design's. No caller compares logins itself.

## Security Considerations

**Data read from GitHub.** Logins, issue states, timestamps and pull-request
fields come from GitHub and can be set by anyone who can open a pull request
or edit an issue. The classifier reads them as data only: logins are checked
against `RE_LOGIN` before they reach an output line or a directive, other
strings pass through the existing scrubber, and no field is evaluated or
interpolated into a shell command except the login, the repository and the
issue number, each matched against a fixed pattern first. A pull-request title
or issue body is never read.

**Permission scope.** The only write is `gh issue edit --add-assignee` or
`--remove-assignee` with the session's own login. It needs triage or write
access on the repository and, for a fine-grained token, Issues write, which a
token scoped to contents alone lacks; the read-back catches that case as a
missing login and the `next=` line names both causes. No new scope, token or
identity is introduced. The session never adds or removes
another account: `verify-take` reacting to a crowded issue removes only its
own login, and a release does the same, so a bug in this feature can't
unassign a teammate.

**Supply chain.** No new dependency: `gh`, `jq` and bash, already declared.

**Data exposure.** The write puts the session's login on a public issue,
which is the purpose of the feature and what any GitHub user's self-assignment
shows. No tool name, run id, session id, fleet name, comment, label or marker
is written. Status lines naming holders repeat what the issue shows. Command
output prints no token or settings content.

**Denial of work.** Any open pull request that closes an unassigned issue
keeps a unit from being taken, so an outsider's fork pull request saying
"Fixes #n" can hold a milestone or a roadmap back. That is the accepted cost
of failing toward not working: the unit is shown as `contested` with the
author's login for a person to resolve (close the pull request, or assign the
issue), and the session never takes it or comments on it.
The issue repository is checked against the repositories the roadmap already
names, so a roadmap edit can't point a take at an unrelated repository.
Truncated lists and missing fields read as unreadable, never as `free`.

**Racing takers.** Two managers on different logins that race both back off.
The run records each crowded take in `coord/takes.json`; a unit crowded twice
in one run isn't offered again by it and is listed as raced for a person, so
two managers can't cycle assignments on one issue.

**Releasing on a shared login.** A release removes the session's login, and
two sessions on one login look identical. Releases run only on an issue the
run took or adopted at its own take state, which keeps a run from releasing
units it never touched, but two concurrent runs on one login on the same
roadmap can still release each other's claim. That is the one-login
limitation the PRD states and the later per-user rule addresses.

**Residual risk.** An assignee is a convention: a person or tool that ignores
it can still start a held unit, and anyone with triage permission can unassign
the session. An open closing pull request, from anyone, holds a unit back
until a person acts, with no timeout, by design. Bot and app logins (ending in
`[bot]`) match `RE_LOGIN`; if one doesn't, the read fails closed and the
feature is unavailable rather than wrong.

## Consequences

### Positive

- Anyone on GitHub sees who holds a roadmap or a milestone, with nothing to
  install.
- The before-dispatch check becomes a script with a test instead of a prose
  instruction, and it runs on every pick.
- A teammate's hand claim is honoured indefinitely; a quiet one is visible.

### Negative

- Two sessions on one login still look identical until the later per-user
  rule.
- A take adds two GitHub calls (write and read-back) and one fresh read per
  dispatch.
- Several new states in two long templates raise their structure-test and
  mermaid maintenance.
- A unit that is slow by nature is named silent after a week while its holder
  is still on it.
- A session given only a milestone's issue number can't see a hold the
  milestone inherits from its roadmap, since the parent comes from the
  roadmap's file; only the manager sees it.

### Mitigations

- The one-login limitation is stated in the PRD and the status names
  `contested` units, so a person sees a collision rather than duplicate work.
- The extra calls are per take, not per pick; the pick's listing stays one
  query.
- New states sit on existing edges and keep every old target reachable, and
  each gets an engine test.
- Naming a unit silent writes nothing, so the cost of a false silent is a
  status line.

### Left open

- A manager's own worker that holds a milestone and reports nothing. The
  silence rule covers units held by other accounts; a milestone assigned to
  the manager's own login reads `own`, is never named silent, and this
  design adds nothing that tells the manager its live worker has gone quiet
  (for example, one waiting on a helper that never reports). What the
  manager sees then is whatever its existing holding and reconcile show.
  Taking over a silent claim stays out of scope, and no mechanism is added
  here.
