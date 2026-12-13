---
schema: design/v1
status: Draft
problem: |
  With the one-login setting on, a claim counts only while a pull request
  closing the unit's issue is open, and the coordinator opens no such pull
  request for the roadmap it drives. Its start reads only the roadmap's
  status and this host's sessions, its roadmap edits are short-lived pull
  requests that close nothing, and its close-out writes nothing on GitHub.
  The coordinator needs a take step, a held pull request kept current for
  weeks, a close-out that ends in that pull request merging, and a hand-back
  that ends it, all built from the per-unit held pull request's parts.
upstream: docs/prds/PRD-roadmap-held-pull-request.md
---

# DESIGN: a manager holds its roadmap through one pull request

## Status

Draft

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
  pull request that stops qualifying goes back to draft (R12).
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

The held branch must be mergeable over weeks while verdict edits land on the
default branch. This was resolved inline.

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

The take, the reads, the refresh, the close-out and the hand-back need a
home. This was resolved inline.

**Chosen: one new coordinator script, `roadmap-held.sh`, with one
subcommand per step, called from narrow template additions.** Its
subcommands are `take`, `check`, `refresh`, `close-out` and `hand-back`.
Each composes the per-unit scripts (setting read, record read and write,
opener, closing-pull-request read, withdraw, release, merge-last step) and
the assignment scripts, and adds only the roadmap-specific parts: locating
the roadmap's issue and repository, the milestone predicate, and the Done
commit. The template gains a `roadmap_take` state after `start`, a held
check before `dispatch` and after `roadmap_status`'s confirm, a
`roadmap_held_close` step inside `roadmap_close_step`, and a hand-back call
in `teardown_handoff`.

**Alternatives considered:**

- *Fold the steps into `roadmap-status.sh` and `closeout-read.sh`.*
  Rejected: both are shared with the other milestones of this effort, and
  growing them widens every concurrent change; `closeout-read.sh` is a
  read whose output other states route on, and adding writes to it changes
  its contract.
- *Prose steps the agent runs.* Rejected: R17 needs scripts whose exits a
  gate routes on.

### Decision 4: how close-out decides and writes the Done move

Close-out must know every milestone closes, and must write one file change
onto the held branch. This was resolved inline.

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
start ──> roadmap_take ──> start_posture ──> record_find ──> ... loop ...
              │                                     │
              │  (setting off: assignment only)     ├─ before dispatch:   roadmap-held.sh check
              │                                     ├─ after roadmap_status confirm:
              │                                     │                      roadmap-held.sh check + refresh
              │                                     ├─ roadmap_close (closeout-read ready)
              │                                     │   └─ roadmap_close_step: roadmap-held.sh close-out
              │                                     └─ teardown_handoff:  roadmap-held.sh hand-back
```

### Components

**`skills/coordinate/scripts/roadmap-held.sh`** (new). Subcommands:

- `take --session <s>`: reads the setting (off: runs the assignment take
  alone and prints `held=off`). Locates the roadmap's issue and repository
  from the roadmap file. Reads the issue: an assignee other than the login
  declines; reads the closing pull requests; a held one in the record
  resumes (`held=resumed pr=<url>`); any other closing pull request
  declines (`held=elsewhere pr=<url>`, exit 3). Otherwise runs the
  assignment take, then the per-unit opener against the issue, then
  re-reads the closing pull requests: a lower-numbered foreign one makes it
  call the per-unit withdraw and decline. Prints `held=taken pr=<url>`.
- `check --session <s> [--second-read]`: reads the setting and the held
  pull request. Prints `held=ok` or exits with one of `held=closed`,
  `held=merged`, `held=unlinked`, `held=setting-changed`, and with
  `--second-read` repeats the race read before the first dispatch.
- `refresh --session <s>`: calls update-branch with the expected head and
  waits, bounded, for the head to move. Prints `refreshed=<sha>` or
  `refresh=pending next=...` (non-fatal).
- `close-out --session <s> [--merge-grant]`: checks every milestone closes
  at the default branch's head and no edit is pending; refreshes; writes the
  Done move; marks the pull request ready; with the grant runs the per-unit
  merge-last step pinned to the head it checked, otherwise prints
  `held=ready-waiting`. A reopen or a failed required check found on a
  later run sends it back: a revert commit through the contents API and a
  return to draft (`held=back-to-draft`).
- `hand-back --session <s>`: refuses (exit 4, blockers listed) while a
  verdict is owed or an edit is pending; otherwise calls the per-unit
  release (close without comment, mark released) and the assignment
  release, skipping any step already done.

Exit codes: 0 success, 2 a GitHub or koto read failed (nothing written), 3
declined (held elsewhere, or can't tell), 4 refused (blockers), 5 a write
failed part way (rerun finishes it), 6 the held pull request was changed
under the manager. Every non-zero exit prints `next=`.

**Template additions** (`skills/coordinate/koto-templates/coordinate.md`):
a `roadmap_take` state between `start` and `start_posture`, entered at
roadmap scope only and sitting on the assignment work's take state; a gate
in `dispatch_check` that runs `check`; a `check` plus `refresh` after
`roadmap_status`'s confirm; a `close-out` call in `roadmap_close_step`; a
`hand-back` call in `teardown_handoff`. Each new route goes to an existing
blocked or done state with `next=` in the directive.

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

- the roadmap's issue number, readable from the roadmap file (milestone
  issues work);
- the five-state unit reading and the take and release scripts
  (assignment work);
- the setting read, the record read and write keyed by issue, the opener,
  the closing-pull-request read, the withdraw and release steps, and the
  merge-last step (per-unit held pull request work).

### Data Flow

The roadmap file on the default branch is the source of milestone state;
the fleet's record is the source of ownership; GitHub is the source of the
pull request's and issue's state. `roadmap-held.sh` writes only to GitHub
through the per-unit and assignment scripts, plus the Done and revert
commits on the held branch, and to the record through the per-unit record
script.

## Implementation Approach

### Phase 1: the script and its tests

Add `roadmap-held.sh` with `take`, `check` and `hand-back`, and
`roadmap-held_test.sh` running them against a gh stub that records calls.
These depend only on the earlier work's scripts.

### Phase 2: refresh and close-out

Add `refresh` and `close-out`, with tests for the update-branch call and
its timeout, the Done commit, the merge with and without a grant, and the
return to draft.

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
that can't be shown is treated as someone else's.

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
