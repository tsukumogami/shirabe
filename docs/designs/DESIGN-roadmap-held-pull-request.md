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
  head shows every milestone closed. Verdict and reopen edits keep their own
  pull requests. One new script, roadmap-held.sh (take, check, refresh,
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
- Milestone status keeps changing only through checked verdict edits and
  reopens, which keep landing as their own pull requests (R8).
- After each confirmed roadmap edit and before close-out, the default branch
  is merged into the held branch, never rebased or force-pushed (R9).
- Close-out, once every milestone closes and no edit is pending, commits the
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
- **Progress stays on the default branch.** The verdict and reopen edits
  keep their flow; the held pull request must not delay them.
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
- *Carry every verdict edit.* Rejected: it holds milestone progress back
  until the end, which R8 forbids, and the verdict edits need a reviewer
  other than the manager one at a time.
- *Stay empty and merge empty.* Rejected: the roadmap's end would be
  recorded nowhere, and the roadmap's status would still need a separate
  edit after the issue closed.

### Decision 2: how the held branch is kept current

Resolved inline.

The held branch must be mergeable over weeks while verdict edits land on the
default branch.

**Chosen: GitHub's update-branch call, pinned to the expected head.** After
each confirmed roadmap edit and once more before the close-out commit, the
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
subcommands are `take`, `check`, `refresh`, `close-out`, `hand-back` and
`covers`.
Each composes the per-unit scripts (setting read, record read and write,
opener, closing-pull-request read, withdraw, release, merge-last step) and
the assignment scripts, and adds only the roadmap-specific parts: locating
the roadmap's issue and repository, the milestone predicate, and the Done
commit. The template gains a `roadmap_take` state after `record_find`, a held
check in `dispatch_check` and after `roadmap_status`'s confirm, a
`roadmap_held_close` state between `roadmap_close` and
`roadmap_close_step`, a hand-back gate in `teardown_handoff`, and a
`covers` gate before the assignment work's milestone take.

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

Close-out must know every milestone closes, and must write one file change
onto the held branch.

**Chosen: close-out runs after `closeout-read.sh` reads ready, re-reads
milestone statuses from the roadmap at the default branch's head, and
writes the Done move through the contents API.** `closeout-read.sh`'s ready
already means no verdict owed, no feature open, no side effect pending; the
close-out repeats the milestone check against the file at the default
branch's head (the same reading `roadmap-status.sh` uses: Done or Dropped on
v2 and v3, Verified or Dropped on v4) so the predicate is the roadmap's own,
not the record's. It then refreshes the branch, reads the roadmap file at
the held branch's head, applies `shirabe transition`'s Active-to-Done change
to that content, and writes it with one contents-API `PUT` carrying the
file's blob sha, so a concurrent change is refused rather than overwritten.
The merge-last step then runs with the milestone predicate as its "merged
after everything else" condition.

**Alternatives considered:**

- *Trust the record's verdict list.* Rejected: the record can be stale or
  missing for a successor, and the roadmap file is what reviewers read.
- *Open a separate Done edit through `roadmap-status.sh`.* Rejected: it
  would land the roadmap's end on a pull request that closes nothing and
  leave the held pull request merging empty.

## Decision Outcome

The roadmap's held pull request is the per-unit held pull request opened at
roadmap level: opened empty at take, refreshed by merging the default branch
into it after each confirmed roadmap edit, given the roadmap's move to Done
at close-out, and merged last through the capstone's merge-last step once
the roadmap file at the default branch's head shows every milestone closed.
Verdict and reopen edits keep their own pull requests and reach the default
branch as they do today. All of it runs from one new script,
`roadmap-held.sh`, whose subcommands compose the per-unit and assignment
scripts, called from six narrow additions to the coordinator's template.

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
start ──> start_posture ──> record_find ──> roadmap_take ──> ... loop ...
              │                                     │
              │  (setting off: assignment only)     ├─ before dispatch:   roadmap-held.sh check
              │                                     ├─ after roadmap_status confirm:
              │                                     │                      roadmap-held.sh check + refresh
              │                                     ├─ roadmap_close (closeout-read ready)
              │                                     │   └─ roadmap_held_close: roadmap-held.sh close-out
              │                                     │       └─ roadmap_close_step
              │                                     ├─ teardown_handoff:  roadmap-held.sh hand-back
              │                                     └─ before a milestone take: roadmap-held.sh covers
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
  (`held=elsewhere pr=<url>`). Otherwise it runs the assignment take, the
  per-unit opener, and the race read: a lower-numbered foreign closing pull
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
  branch's head doesn't close, an edit is pending, or the last refresh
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
- `covers --issue <owner/repo#N>`: the milestone cover rule. With the
  setting off it prints `covered=no` and exits 0. Otherwise it
  reads the milestone issue, and when it has no assignee and no open
  closing pull request, reads the closing pull requests of its roadmap's
  issue (the roadmap that lists it, through the milestone issues work).
  An open one the record doesn't list prints `covered=elsewhere pr=<url>`
  and exits 3; a milestone with a claim of its own, a roadmap with no open
  held pull request, or one this fleet holds prints `covered=no` and exits
  0. A milestone no roadmap lists prints `covered=no`. A milestone with an
  assignee but no open closing pull request is not covered; the per-unit
  reading decides it. A failed read exits 2 with `next=`; an unreadable
  record exits 3, since a pull request that can't be shown to be this
  fleet's is someone else's. It writes nothing. A milestone already claimed
  when the roadmap is taken keeps that claim, since `take` writes nothing
  to milestone issues. `covers` is a read at one moment, and the window
  between it and the take is accepted: a roadmap another fleet takes inside
  it finds the milestone already claimed by this take and leaves it with
  that claim, the same outcome as a milestone claimed before its roadmap is
  taken. Nothing here re-reads the roadmap issue to close the window.
- `hand-back`: refuses while a verdict is owed or an edit is pending;
  otherwise calls the per-unit release (close without comment, mark
  released) and the assignment release, skipping any step already done, and
  lists milestones still in flight, printing `held=released` and
  `in_flight=<n>`. With the setting off it still closes and releases any
  held pull request the record lists, then runs the assignment release. A
  pull request already closed, merged or no longer closing the issue counts
  as released, so `hand-back` never exits 3 or 6 to 9. It touches no
  milestone issue: delegated milestones keep their own pull requests and
  assignees and stay with their delegates, and the claims milestones
  inherited from the roadmap lapse because the held pull request they read
  through is closed.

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
each a state or gate that routes on the exits above with no catch-all:

- `roadmap_take`, a new state after `record_find` and before
  `reconcile_pass`, entered at roadmap scope only, sitting on the
  assignment work's take state. Its default action runs `take`; 0 goes on,
  3 goes to a new `done_declined` terminal, 2 and 5 retry with the action's
  `next=`, and 4 and 9 go to `roadmap_blocked`.
- A gate in `dispatch_check` running `check`: 0 goes on; 3 goes to
  `done_declined`; 4 and 6 to 9 go to `roadmap_blocked` with the exit
  named; 2 and 5 hold the dispatch and retry.
- After `roadmap_status`'s confirm, `check` with the same routes, then
  `refresh`: 0 and 11 go on (11 with a note); 2 and 4 go to
  `roadmap_blocked`, while the next edit still lands on the default branch.
- `roadmap_held_close`, a new state between `roadmap_close`'s ready route
  and `roadmap_close_step`. Its default action runs `close-out` with the
  merge grant when the run holds one; 0 and 10 go to `roadmap_close_step`;
  2, 5 and 11 retry the state; 4 and 6 to 9 go to `roadmap_blocked`.
  `close-out` never exits 3.
- In `teardown_handoff`, a gate running `hand-back`: 0 goes on; 4 stays in
  the state with the blockers; 2 and 5 retry.
- In the assignment work's milestone take, with the setting on, a gate
  running `covers` before the take: 0 goes on to the take; 3 declines the
  milestone as held elsewhere, the way a foreign closing pull request
  does; 2 holds the take and retries. The manager's own dispatches pass,
  since its own held pull request reads as `covered=no`.

`roadmap_close`, `roadmap_close_step`, `dispatch_check` and the others keep
every state, evidence field and exit they have; the new routes are
additions.

**What the held pull request carries on GitHub.** Its title, body, head
branch and commit messages come from the per-unit opener's early content,
and this design adds no line of its own to any of them: no declaration, no
`key=value` line, no index, no marker. The two commits this design writes
itself carry fixed plain messages: `Mark the roadmap done` for the Done move
and `Return the roadmap to active` for the revert. Whatever the per-unit work puts in
place of the coordination pull request's rendered body, and however it
names branches, the roadmap's held pull request takes unchanged.

**Reference updates.** `references/landing-milestone-roadmap.md` says the
verdict edits keep landing while the held pull request is open;
`references/loop.md` "Handing over" names the hand-back and says a
successor in the same fleet inherits the held pull request;
`skills/roadmap/references/roadmap-format.md` "The roadmap's own Done" says
that with the setting on the move to Done lands on the held pull request.

### Key Interfaces

The script's interface is its stdout `key=value` lines and exit codes, as
above. Its inputs are the session (for the record, the merge grant and the
roadmap path) and GitHub. It relies on these interfaces from earlier work:

- the roadmap's issue number, readable from the roadmap file, and the
  reverse lookup `covers` needs, the roadmap file on the default branch
  that lists a given milestone issue (milestone issues work); both read
  plain files and GitHub state, never a marker;
- the five-state unit reading and the take and release scripts
  (assignment work);
- the setting read, the record read and write keyed by issue, the opener,
  the closing-pull-request read, the withdraw and release steps, and the
  merge-last step (per-unit held pull request work), which that work names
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

### Phase 2: refresh, close-out and covers

Add `refresh` and `close-out`, and the return to draft in `check`, with
tests for the update-branch call and its timeout, the Done commit, the merge
with and without a grant, and the revert. These run against the gh stub;
the return to draft is exercised end to end only once Phase 3 wires the
template.

Add `covers` with tests for an unclaimed milestone under another fleet's
held roadmap, a milestone with its own claim, a roadmap this fleet holds,
and the state after a hand-back.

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
integer, and the issue's repository must be the roadmap's own repository or
the one the milestone issues work records for it, so an edited roadmap
can't aim writes at an unrelated issue. `next=` lines carry only fixed text,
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

- Refreshes happen only after confirmed edits, a handful per milestone.
- The Done move still goes to a reviewer before it merges, and a manager
  without a merge grant leaves it for whoever merges roadmap changes.
- A held pull request left open is the silent-claim case the assignment
  work already reports to a person.
