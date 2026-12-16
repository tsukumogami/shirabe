---
schema: design/v1
status: Planned
problem: |
  With the one-login setting on, a claim counts only while a pull request
  closing the unit's issue is open, and the coordinator opens no such pull
  request for the roadmap it drives. Its start reads only the roadmap's
  status and this host's sessions, its roadmap edits are short-lived pull
  requests that close nothing, and its close-out writes nothing on GitHub.
  The coordinator needs a take step, a held pull request kept current for
  weeks, a close-out that ends in that pull request merging, and a hand-back
  that ends it, all built from the per-unit held pull request's parts.
decision: |
  The roadmap's held pull request is the per-unit held pull request opened
  at roadmap level. It opens empty when a manager takes the roadmap, is
  refreshed by GitHub merging the default branch into it after each
  confirmed roadmap edit, gets the roadmap's move to Done at close-out, and
  merges last under a merge grant once the roadmap at the default branch's
  head shows every milestone closed and every milestone's held pull request,
  beside it in the same repository, has merged. Each milestone's done edit
  rides that milestone's held pull request; reopens keep their own pull
  requests. One new script, roadmap-held.sh (take, check, refresh,
  close-out, hand-back), composes the per-unit and assignment scripts and is
  called from narrow additions to the coordinator's template.
rationale: |
  An empty diff can't conflict and keeps milestone progress on the default
  branch, while the Done move is the one roadmap edit that is only correct at
  the end, so carrying it makes the merge record the roadmap's end and close
  its issue. GitHub's update-branch merges without a clone or a force push,
  pinned to the expected head. A separate script keeps the shared files this
  effort's other milestones edit to added states and calls, and reusing the
  per-unit scripts keeps one mechanism.
upstream: docs/prds/PRD-roadmap-held-pull-request.md
decision_provenance: inline-resolved
---

# DESIGN: a manager holds its roadmap through one pull request

## Status

Planned

## Context and Problem Statement

A manager is a `/coordinate` session at roadmap scope. Today its start runs
`start-check.sh`, which only checks that the roadmap on the default branch
reads `status: Active`; it then finds its record among this host's koto
sessions and job files. Nothing it does is visible on GitHub until it opens
its first roadmap edit, and those edits (`roadmap-status.sh`, on
`coordinate/roadmap-status-*`, `-verdict-*` and `-reopen-*` branches) are
one pull request each that merges when reviewed and closes no issue. Its
close-out (`roadmap_close`, `closeout-read.sh`) reads blockers and ends the
run; "closing writes nothing on GitHub", and the roadmap's own move to Done
has been left to the author.

The earlier work this design rests on changes three things. Roadmaps and
milestones get issues. Assignment becomes the claim: a manager taking a
roadmap assigns the roadmap's issue, and a clean hand-back unassigns it.
And with the one-login setting on, the per-unit held pull request work
makes a claim count only while a pull request closing the issue is open,
gives each fleet a record of the pull requests it opened (held, withdrawn,
released, merged, keyed by issue), opens an early draft pull request with
an empty commit when a unit is taken, settles two openers by number (the
lower number keeps the unit), and turns the plan's coordination pull
request into that held pull request, merging after the plan's other pull
requests.

Milestones are already held that way. A milestone's issue lives in the
repository that holds the roadmap, as a GitHub sub-issue of the roadmap's
issue. With the setting on, taking a milestone opens a draft pull request in
that repository which closes the milestone's issue, touches only that
milestone's section of the roadmap until the end, then carries the
milestone's done edit and merges when the milestone is done. A milestone
with no claim of its own reads its parent's: the per-unit reading follows
the issue's parent and reports the roadmap's held pull request as the claim.

What's missing is the roadmap level. The requirements this design answers:

- With the setting on, taking a roadmap assigns its issue and opens one
  draft pull request in the roadmap's repository that closes it, listed as
  held in the fleet's record, before any dispatch; a failure part way
  through is finished by running the take again (PRD R2).
- A closing pull request the record doesn't list means the roadmap is held
  elsewhere: decline, print its URL, write nothing (R3). One the record
  lists is resumed, which is how a successor in the same fleet inherits it
  (R4). Two takers settle by number, re-read right after opening and before
  the first dispatch (R5). An unreadable record, a failed read or an issue
  assigned to another account all count as not this fleet's (R6, R16).
- The held pull request carries the per-unit early content and nothing that
  names a tool, fleet, run or session, and its diff stays empty until
  close-out (R7).
- Milestone status keeps changing only through checked verdicts: a
  milestone's done edit lands when its held pull request merges, and
  reopens and drops land as their own pull requests. The roadmap's held
  pull request carries none of them and touches only the roadmap's own
  status (R8).
- After each confirmed merge of a milestone's held pull request or a roadmap
  edit, and before close-out, the default branch is merged into the held
  branch, never rebased or force-pushed (R9).
- Close-out, once every milestone closes, no milestone's held pull request
  is open and no edit is pending, commits the
  roadmap's own move to Done on the held branch, marks it ready, and merges
  it through the capstone's merge-last step under a recorded merge grant,
  else leaves it ready for whoever merges roadmap changes (R10). A ready
  pull request that stops qualifying goes back to draft (R12). The held pull
  request is never ready without the Done commit on its branch: it stays a
  draft from the take until close-out has committed the move to Done, and
  `check` returns it to draft before it writes the revert. A ready held pull
  request is therefore always a finished one, so shirabe's lifecycle check,
  which reads a ready pull request carrying a plan as finished work, never
  sees one still in flight.
- The manager reads the held pull request before each dispatch, after each
  confirmed edit and at close-out, and stops if it was closed, merged early
  or no longer closes the issue (R11).
- A clean hand-back, refused while a verdict is owed or an edit is pending,
  closes the held pull request without a comment, marks it released, and
  unassigns the issue, in that order, resumable (R13); the next manager
  needs only GitHub (R14).
- One mechanism: every pull request open, read, withdrawal, release and
  merge goes through the per-unit work's scripts (R15). Each step is a
  script with documented exits, `key=value` output and a `next=` line on
  failure (R17). Nothing else is written to GitHub (R18).
- With the setting off nothing changes, and a manager that sees the setting
  change mid-roadmap stops and says so (R1).

## Decision Drivers

- **Reuse, not a second mechanism.** Opening, reading, withdrawing,
  releasing and merging a held pull request already exist in the per-unit
  work; the roadmap adds a gate input and call sites, nothing parallel.
- **Narrow shared-file changes.** `koto-templates/coordinate.md`,
  `pick-facts.sh` and `roadmap-status.sh` are edited by every milestone of
  this effort. This change adds states and calls; it removes or renames no
  state, evidence field, script output line or pick-facts field, and it
  sits on the take and hand-back states the assignment work adds.
- **Progress stays on the default branch.** The milestones' held pull
  requests and the reopen edits keep their flow; the roadmap's held pull
  request must not delay them, and it shares their repository.
- **Deterministic on the happy path.** Each step a script whose exit code a
  template gate routes on, with no agent judgement unless something fails.
- **Fail toward not working.** Anything unknown is someone else's.
- **Nothing names the toolkit on GitHub.** No body lines, markers or
  comments, so the gate can't read GitHub text: it reads the record and the
  roadmap file.
- **No local clone needed.** The coordinator works through the GitHub API
  for roadmap edits today; the held branch should be kept the same way.

## Considered Options

### Decision 1: what the held pull request carries, and when

Resolved inline.

The held pull request is opened by the per-unit opener with its early
content (title from the issue, a body saying it closes the issue, one empty
commit). The question is what it carries afterwards. This was resolved
inline.

**Chosen: nothing until close-out, then the roadmap's own move to Done.**
The diff stays empty while milestones land, so it can't conflict and its
checks run on an unchanged tree; at close-out one commit moves the roadmap
from Active to Done, which is the one edit that is only correct when every
milestone closes. Merging it records the roadmap's end and closes its issue
in one place, reviewed like any other roadmap edit.

**Alternatives considered:**

- *Carry the Done move from the start.* Rejected: the roadmap's own
  validation flags a roadmap at Done while a milestone is open, so the held
  pull request's checks would fail for the roadmap's whole life and it
  would never read as mergeable.
- *Carry every milestone's done edit.* Rejected: each milestone's own held
  pull request already carries it and merges when that milestone is done;
  moving it here would hold milestone progress back until the end, which R8
  forbids.
- *Stay empty and merge empty.* Rejected: the roadmap's end would be
  recorded nowhere, and the roadmap's status would still need a separate
  edit after the issue closed.

### Decision 2: how the held branch is kept current

Resolved inline.

The held branch must be mergeable over weeks while milestones' held pull
requests and reopen edits land on the default branch.

**Chosen: GitHub's update-branch call, pinned to the expected head.** After
each confirmed merge of a milestone's held pull request or a roadmap edit,
and once more before the close-out commit, the
manager asks GitHub to merge the default branch into the held branch
(`PUT /repos/{owner}/{repo}/pulls/{number}/update-branch` with
`expected_head_sha`). It's a merge, never a rebase, needs no clone, and a
head that moved under it is refused (422) rather than overwritten. The call
is asynchronous; the refresh step polls the pull request's head until it
moves or a bounded wait runs out, and a timeout is a way-forward line, not a
failure that stops the roadmap.

**Alternatives considered:**

- *Merge locally and push.* Rejected: the coordinator holds no clone of the
  roadmap's repository today, and a push from a stale clone is the route to
  the force push R9 rules out.
- *Refresh only at close-out.* Rejected: an empty diff never conflicts, but
  a repository that requires branches to be up to date reports the pull
  request as behind the whole time, which reads as not mergeable to a
  reviewer following progress; refreshing after each edit costs one check
  run per edit and keeps it current.
- *`gh pr update-branch --rebase`.* Rejected: it rewrites the branch on
  GitHub's side, and a rebase drops an empty commit.

### Decision 3: where the steps live

Resolved inline.

The take, the reads, the refresh, the close-out and the hand-back need a
home.

**Chosen: one new coordinator script, `roadmap-held.sh`, with one
subcommand per step, called from narrow template additions.** Its
subcommands are `take`, `check`, `refresh`, `close-out` and `hand-back`.
Each composes the per-unit scripts (setting read, record read and write,
opener, closing-pull-request read, withdraw, release, merge-last step) and
the assignment scripts, and adds only the roadmap-specific parts: locating
the roadmap's issue and repository, the milestone predicate, and the Done
commit. The template gains a `roadmap_held_take` state after the assignment
work's `take_roadmap_write`, a held check in `dispatch_check` and after
`roadmap_status`'s confirm, a `roadmap_held_close` state between
`roadmap_close` and `roadmap_close_step`, and a hand-back gate in
`teardown_handoff` before the assignment work's release.

**Alternatives considered:**

- *Fold the steps into `roadmap-status.sh` and `closeout-read.sh`.*
  Rejected: both are shared with the other milestones of this effort, and
  growing them widens every concurrent change; `closeout-read.sh` is a
  read whose output other states route on, and adding writes to it changes
  its contract.
- *Prose steps the agent runs.* Rejected: R17 needs scripts whose exits a
  gate routes on.

### Decision 4: how close-out decides and writes the Done move

Resolved inline.

Close-out must know every milestone closes and every milestone's held pull
request has merged, and must write one file change onto the held branch.

**Chosen: close-out runs after `closeout-read.sh` reads ready, re-reads
milestone statuses from the roadmap at the default branch's head, and
writes the Done move through the contents API.** `closeout-read.sh`'s ready
already means no verdict owed, no feature open, no side effect pending; the
close-out repeats the milestone check against the file at the default
branch's head (the same reading `roadmap-status.sh` uses: Done or Dropped on
v2 and v3, Verified or Dropped on v4) so the predicate is the roadmap's own,
not the record's, and lists the roadmap issue's sub-issues and reads each
one's closing pull requests through the per-unit reader (`held-read.sh`),
so there is one reader of closing pull requests, and a milestone whose held pull request hasn't merged
holds the roadmap open even when the file already reads it closed. It then refreshes the branch, reads the roadmap file at
the held branch's head, applies `shirabe transition`'s Active-to-Done change
to that content, and writes it with one contents-API `PUT` carrying the
file's blob sha, so a concurrent change is refused rather than overwritten.
The merge-last step then runs with that predicate as its "merged after
everything else" condition: every milestone's held pull request in the same
repository has merged before the roadmap's does.

**Alternatives considered:**

- *Trust the record's verdict list.* Rejected: the record can be stale or
  missing for a successor, and the roadmap file is what reviewers read.
- *Open a separate Done edit through `roadmap-status.sh`.* Rejected: it
  would land the roadmap's end on a pull request that closes nothing and
  leave the held pull request merging empty.

## Decision Outcome

The roadmap's held pull request is the per-unit held pull request opened at
roadmap level: opened empty at take, refreshed by merging the default branch
into it after each confirmed merge, given the roadmap's move to Done
at close-out, and merged last through the capstone's merge-last step once
the roadmap file at the default branch's head shows every milestone closed
and every milestone's held pull request has merged. It sits in the roadmap's
repository beside the milestones' held pull requests: each of those closes
one milestone's sub-issue, carries that milestone's done edit and merges
when the milestone is done; the roadmap's closes the parent issue, carries
only the roadmap's own move to Done, and merges after all of them. Reopens
keep their own pull requests. All of it runs from one new script,
`roadmap-held.sh`, whose subcommands compose the per-unit and assignment
scripts, called from five narrow additions to the coordinator's template.

This answers the three questions the work was framed around. The held pull
request contains nothing until the last milestone closes, then the
roadmap's status line moving to Done. It stays mergeable because its diff
is empty and GitHub merges the default branch into it after each edit. And
the next manager inherits: in the same fleet, the held pull request itself,
through the fleet's record; after a clean hand-back, nothing but GitHub
state, since the pull request is closed and released and the issue is
unassigned.

## Solution Architecture

### Overview

```
start ──> take_roadmap ──> take_roadmap_write ──> roadmap_held_take ──> start_posture ──> ... loop ...
              │                                     │
              │  (setting off: assignment only)     ├─ before dispatch:   roadmap-held.sh check
              │                                     ├─ after roadmap_status confirm:
              │                                     │                      roadmap-held.sh check + refresh
              │                                     ├─ roadmap_close (closeout-read ready)
              │                                     │   └─ roadmap_held_close: roadmap-held.sh close-out
              │                                     │       └─ roadmap_close_step
              │                                     └─ teardown_handoff:  roadmap-held.sh hand-back
```

### Components

**`skills/coordinate/scripts/roadmap-held.sh`** (new). Every subcommand
takes `--session <s>`, reads the roadmap path from the session's start
capture and the fleet's record through the per-unit record script, and
reads the setting first. Subcommands:

- `take`: setting off runs the assignment take alone and prints
  `held=off`. Otherwise it locates the roadmap's issue and repository from
  the roadmap file and reads the issue. An assignee other than the login
  declines. A closing pull request the record lists as held resumes
  (`held=resumed pr=<url>`); any other closing pull request declines
  (`held=elsewhere pr=<url>`). Otherwise it checks that the assignment
  take landed (the login is the issue's assignee; the template's
  `take_roadmap_write` wrote it, so `take` never writes it again), then runs
  the per-unit opener, and the race read: a lower-numbered foreign closing pull
  request makes it call the per-unit withdraw and decline. Success prints
  `held=taken pr=<url>`.
- `check`: reads the held pull request and the setting. When the run has
  recorded no dispatch yet, it repeats the race read first (the second race
  read). When the held branch carries the Done move (the roadmap file at
  the held branch's head reads Done, which a completed revert undoes; the
  pull request ready, or a draft left by an interrupted return) and the roadmap at the
  default branch's head no longer has every milestone closed, or a required
  check failed on the Done commit, it returns the pull request to draft first and
  then writes the revert commit, and prints `held=back-to-draft`; a failure
  between the two leaves a draft still carrying Done, which the next `check`
  finishes; that is a success, and
  the run keeps going. When the second race read finds a lower-numbered
  foreign closing pull request, it withdraws its own through the per-unit
  withdraw and exits 3. Otherwise it prints `held=ok`. `check` is not a pure
  read: the revert, the return to draft and the withdraw are its only
  writes, and each is one the run would otherwise make on the next tick.
- `refresh`: calls update-branch with the expected head and waits, bounded,
  for the head to move. Prints `refreshed=<sha>`. Each failure has its own
  way forward and none stops the roadmap's progress edits, which land on the
  default branch through their own pull requests either way: a timeout
  exits 11 (`next=` re-run refresh on the next confirm); a head that moved
  (422), which only someone else's push to the held branch causes, and a
  merge conflict, which an empty diff can't produce, both exit 4 with
  `next=` naming the pull request for a person to restore, and the
  template runs `check` next, which reports a closed or unlinked pull
  request as 6 or 8; a permission
  refusal (403 or 404) exits 2 with `next=` naming the access the login
  needs. No failure is retried by rebasing or force-pushing, and close-out
  refuses until a refresh lands.
- `close-out [--merge-grant]`: refuses while any milestone at the default
  branch's head doesn't close, any sub-issue of the roadmap's issue is open
  (naming its open closing pull request, a milestone's held pull request
  not yet merged, when it has one; a Dropped milestone's issue is closed as
  not planned by the milestone issue work's sync, whose run `next=` names
  when it is still open), an edit is pending, or the last refresh
  didn't land (it runs one and needs it to succeed). Then it writes the Done
  move, skipping the write when the roadmap file at the held branch's head
  already reads Done, checks the diff is exactly that move, marks the pull request ready,
  and with the grant re-checks the milestones and the diff and calls the
  per-unit merge-last step pinned to the head it checked; the roadmap has no
  other pull requests in that step's merge-after set, so the milestone check
  run just before it is the roadmap's whole merge-last condition. Without
  the grant, or when the coordinator can't merge on the roadmap's
  repository (a merge refused for permission, a repository that allows only
  rebase merges, a branch rule it can't satisfy), it exits 10
  (`held=ready-waiting`; a merge prints `held=merged`) and leaves the pull request ready for a person,
  naming the reason in `next=`. The roadmap issue still agrees: it stays
  open and assigned while the pull request is open, and the person's merge
  closes it; until then the roadmap file reads Done only on the held
  branch, so the default branch, the issue and the pull request all say the
  roadmap is finishing, not finished.
- `hand-back`: refuses while the manager's record shows a verdict owed or
  an edit pending, read from the record as `closeout-read.sh` reads them;
  otherwise calls the per-unit release (close without comment, mark
  released) and the assignment release, skipping any step already done, and
  lists milestones still in flight, printing `held=released` and
  `in_flight=<n>`. With the setting off it still closes and releases any
  held pull request the record lists, then runs the assignment release. A
  pull request already closed, merged or no longer closing the issue counts
  as released, so `hand-back` never exits 3 or 6 to 9. It touches no
  milestone issue and no milestone's held pull request: delegated milestones
  keep their own held pull requests and assignees and stay with their
  delegates, and the claims milestones inherited from the roadmap lapse
  because the held pull request they read through is closed.

Exit codes, shared by every subcommand: 0 success; 2 a read failed, nothing
written, and the unit is treated as not this fleet's until a read succeeds;
3 declined, held elsewhere or ownership can't be shown; 4 refused, each
blocker listed, or a state a person must restore (a moved head or a conflict on
the held branch); 5 a write failed part way, run it again to finish; 6 the
held pull request was closed; 7 it was merged before close-out; 8 it no
longer closes the roadmap's issue; 9 the setting changed; 10 ready and
waiting for whoever merges roadmap changes; 11 refresh still pending. Every
non-zero exit prints `next=`.

**Template additions** (`skills/coordinate/koto-templates/coordinate.md`),
each a state or gate that routes on the exits above with no catch-all.
Each follows the template's existing gate pattern: the default action
captures `roadmap-held.sh`'s output, and a gate runs `coord-verdict.sh` over
the capture, which maps the script's exits into a verdict range of their own
so they never collide with another state's codes. The new verdict codes join
the template's registries (`coord-verdict.sh`'s table and the shape tests
that read it). The routes below name the script's exits for readability:

- `roadmap_held_take`, a new state between the assignment work's
  `take_roadmap_write` and `start_posture`, entered at roadmap scope only.
  `take_roadmap`'s take-own route, which today goes straight to
  `start_posture`, is retargeted here too, so a successor on the same login
  resumes or checks the held pull request; take-done keeps its route, since a
  roadmap already Done has nothing to hold.
  Its default action runs `take`; 0 goes on, 3 goes to the assignment
  work's `done_declined` terminal through its `release_roadmap_declined`
  release, 2 and 5 retry with the action's `next=`, and 4 and 6 to 9 also
  end the run through `release_roadmap_declined` to `done_declined`, with
  the exit named, since the run hasn't reached the dispatch loop that
  `roadmap_blocked` waits in. `take` never exits 10 or 11.
- A gate in `dispatch_check` running `check`: 0 goes on; 3 goes to
  `done_declined`; 4 and 6 to 9 go to `roadmap_blocked` with the exit
  named; 2 and 5 hold the dispatch and retry.
- After `roadmap_status`'s confirm, `check` with the same routes, then
  `refresh`: 0 and 11 go on (11 with a note); 2 and 4 go to
  `roadmap_blocked`, while the next edit still lands on the default branch.
  This one confirm covers both kinds of merge: `roadmap-status.sh` puts a
  milestone's done edit on that milestone's held pull request and its
  `--confirm` runs after that pull request merges, just as it runs after a
  reopen or drop edit merges, so every merge that changes the roadmap on the
  default branch passes through it.
- `roadmap_held_close`, a new state between `roadmap_close`'s ready route
  and `roadmap_close_step`. Its default action runs `close-out` with the
  merge grant when the run holds one; 0 and 10 go to `roadmap_close_step`;
  2, 5 and 11 retry the state; 4 and 6 to 9 go to `roadmap_blocked`.
  `close-out` never exits 3.
- In `teardown_handoff`, a gate running `hand-back` before the assignment
  work's `release_roadmap_handed_over`: 0 goes on; 4 stays in the state
  with the blockers; 2 and 5 retry.

The milestone take (`take_milestone`) gains nothing here: the per-unit
reading it already runs follows the milestone issue's parent, so a
milestone with no claim of its own reads as held by the roadmap's held pull
request without a gate of this work's.

`roadmap_close`, `roadmap_close_step`, `dispatch_check` and the others keep
every state, evidence field and exit they have; the new routes are
additions, and the one existing route that moves is `take_roadmap`'s
take-own route, retargeted to `roadmap_held_take`.

**What the held pull request carries on GitHub.** Its title, body, head
branch and commit messages come from the per-unit opener's early content,
and this design adds no line of its own to any of them: no declaration, no
`key=value` line, no index, no marker. The two commits this design writes
itself carry fixed plain messages: `Mark the roadmap done` for the Done move
and `Return the roadmap to active` for the revert. Whatever the per-unit work puts in
place of the coordination pull request's rendered body, and however it
names branches, the roadmap's held pull request takes unchanged.

**Beside the milestones' held pull requests.** Every pull request in this
picture lives in the roadmap's repository, so their numbers are one total
order and the race rule compares like with like. The milestones' held pull
requests and the roadmap's never edit the same lines: a milestone's touches
only its own section of the roadmap file, and the roadmap's touches only the
frontmatter `status` and the `## Status` line, so update-branch never meets a
conflict between them. The merge order is fixed: a milestone's work merges
in its work repositories, then that milestone's held pull request merges
with its done edit and closes its sub-issue, and once every sub-issue is
closed the roadmap's held pull request merges and closes the parent. Work
pull requests in the work repositories close no milestone or roadmap issue.

**Reference updates.** `references/landing-milestone-roadmap.md` says the
milestones' held pull requests keep merging while the roadmap's is open,
and that the roadmap's merges after them;
`references/loop.md` "Handing over" names the hand-back and says a
successor in the same fleet inherits the held pull request;
`skills/roadmap/references/roadmap-format.md` "The roadmap's own Done" says
that with the setting on the move to Done lands on the held pull request.

### Key Interfaces

The script's interface is its stdout `key=value` lines and exit codes, as
above. Its inputs are the session (for the record, the merge grant and the
roadmap path) and GitHub. It relies on these interfaces from earlier work:

- the roadmap's issue number, readable from the roadmap file, and its
  milestone issues as GitHub sub-issues of it in the same repository
  (milestone issue work, `skills/roadmap/scripts/roadmap-issues.sh`); both
  read plain files and GitHub state, never a marker;
- the unit reading and the take and release states (`take_roadmap`,
  `take_roadmap_write`, `take_milestone`, `release_roadmap_declined`,
  `release_roadmap_handed_over`) of the assignment work;
- the setting read, the record read and write keyed by issue, the opener,
  the closing-pull-request read (including its parent-following milestone
  reading), the withdraw and release steps, and the merge-last step
  (per-unit held pull request work), which that work names
  `held-setting.sh`, `held-read.sh`, `held-open.sh`, `held-withdraw.sh`,
  `held-release.sh` and `held-own.sh`; the assignment work's take and
  release run through `unit-claim.sh`.

Opening, withdrawing, releasing and merging go only through those scripts.
`roadmap-held.sh`'s own GitHub writes are the narrow roadmap additions: the
update-branch call, the Done and revert contents writes, and marking the
held pull request ready or back to draft. None of them opens, closes or
merges a pull request.

### Data Flow

The roadmap file on the default branch is the source of milestone state;
the fleet's record is the source of ownership; GitHub is the source of the
pull request's and issue's state. `roadmap-held.sh` writes only to GitHub
through the per-unit and assignment scripts, plus update-branch, the
ready and draft flips, and the Done and revert
commits on the held branch, and to the record through the per-unit record
script.

## Implementation Approach

### Phase 1: the script and its tests

Add `roadmap-held.sh` with `take`, `check` and `hand-back`, and
`roadmap-held_test.sh` running them against a gh stub that records calls.
These depend only on the earlier work's scripts.

### Phase 2: refresh and close-out

Add `refresh` and `close-out`, and the return to draft in `check`, with
tests for the update-branch call and its timeout, the Done commit, the merge
with and without a grant, and the revert. These run against the gh stub;
the return to draft is exercised end to end only once Phase 3 wires the
template.

Add close-out's sub-issue read with tests for a milestone whose held pull
request is still open, every milestone's merged, and a hand-back that leaves
milestones' held pull requests open.

### Phase 3: template wiring and references

Add the template states and gates, an engine test for the new routes, and
the three reference updates.

## Security Considerations

**External input.** The script reads GitHub objects another fleet or a
person may have written: pull request titles, bodies, branch names, issue
assignees. It routes only on structured fields (numbers, states, logins,
`closingIssuesReferences`, merge state, head sha) and never interpolates a
title or body into a command, a koto key or a commit. URLs it prints come
from GitHub's own `url` field. Branch names it writes come from the
per-unit opener, not from GitHub input.

The roadmap file is input too: the issue number it names must parse as an
integer, and the issue's repository must be the roadmap's own repository,
where its milestone sub-issues live too, so an edited roadmap can't aim
writes at an unrelated issue. `next=` lines carry only fixed text,
numbers and GitHub URLs, never a title or body.

**Permissions.** It uses the login's existing `gh` authentication and the
same scopes the coordinator already needs for roadmap edits (contents and
pull requests write on the roadmap's repository, issues write for
assignment). It adds no token, setting or credential, reads no settings
file, and never prints the environment. The setting is read through the
per-unit work's reader, by named key.

**Write safety.** Every write that could race is pinned: update-branch
carries `expected_head_sha`, the Done and revert commits carry the file's
blob sha, the merge carries the checked head, so a concurrent change is
refused rather than overwritten. No write uses a force option, and nothing
it writes deletes a branch. A read that fails writes nothing; ownership
that can't be shown is treated as someone else's. Anyone with write access can
push to the held branch, so close-out checks the diff against the default
branch is exactly the Done move before it marks the pull request ready and
again before it merges; a stale `expected_head_sha` on refresh or on the
revert ends in exit 4, not a retry that could overwrite. The merge grant is
the only authority for the manager to merge.

**Accepted residual risk.** Anyone who can open a pull request in the
roadmap's repository can open one that closes the roadmap's issue, which
makes managers decline, and a low-numbered one wins the race rule. That is
the claim protocol working as designed (an unknown closing pull request is
someone else's claim), bounded by who can open pull requests there, and the
silent-claim report puts it in front of a person.

**Data exposure.** Nothing it writes to GitHub carries a run, session or
fleet identifier, a tool name or a marker; the identifying data stays in
the fleet's record and the koto session. Its stdout carries pull request
URLs and numbers, which are already public on the repository.

## Consequences

### Positive

- A roadmap's claim is visible on GitHub and survives a second machine.
- Progress reads on the default branch and milestone issues as it happens.
- The roadmap's end and its issue's close land in one reviewed change.

### Negative

- One check run per refresh on the held pull request.
- The roadmap's own Done moves from the author's hand to the held pull
  request when the setting is on.
- A manager that stops without a clean hand-back leaves the roadmap held
  until a person closes the pull request.

### Mitigations

- Refreshes happen only after confirmed merges, a handful per milestone.
- The Done move still goes to a reviewer before it merges, and a manager
  without a merge grant leaves it for whoever merges roadmap changes.
- A held pull request left open is the silent-claim case the assignment
  work already reports to a person.
