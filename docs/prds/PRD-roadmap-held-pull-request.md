---
schema: prd/v1
status: Draft
problem: |
  With the one-login setting on, a unit is held only while an open pull
  request closes its issue. A manager driving a roadmap opens no such pull
  request, so another manager on the same login, on another machine, sees
  the roadmap as free and drives it too, and nothing on GitHub shows that the
  roadmap is taken.
goals: |
  A manager that takes a roadmap holds one pull request that closes the
  roadmap's issue for as long as it drives the roadmap, and that pull request
  merges last. Other managers on the login decline the roadmap and point at
  it. Milestone progress keeps reaching the default branch and the milestone
  issues while it is open, and every step either works without judgement or
  says what to do next.
upstream: docs/briefs/BRIEF-roadmap-held-pull-request.md
---

# PRD: a manager holds its roadmap through one pull request

## Status

Draft

## Problem Statement

A manager is a shirabe coordinator session driving a roadmap: it picks
milestones, sends workers to them, checks what they ship, and records each
milestone's verdict on the roadmap. Ownership of the units it works on is
moving to plain GitHub objects. Each roadmap and each milestone has an
issue, and whoever is assigned the issue holds the unit. A contributor who
runs several fleets under one login turns on a per-user, per-workspace
setting, under which a claim counts only while a pull request that closes
the issue is open; each fleet knows its own pull requests from a local
record.

Workers get that pull request at the milestone level. A manager gets nothing
at the roadmap level. With the setting on, a roadmap whose issue is assigned
to the login but closed by no open pull request reads as free, so a second
manager on the same login, on another machine, takes it and drives it too.
The manager has no way to see the first: it looks for a competing run only
among the koto sessions on its own host.

The pull requests a manager opens today don't close the gap. Each roadmap
edit (a verdict, a reopen) is a short-lived pull request that merges once
reviewed, and none of them closes the roadmap's issue. The one pull request
in the toolkit that is opened first and merges after everything else, the
capstone pull request of a plan delivered through several pull requests,
lives at plan scope. And a pull request held for the roadmap's whole life
mustn't hold back what readers need to see as it happens: each milestone
finishing, on the default branch and on its issue.

## Goals

- A manager that takes a roadmap shows it on GitHub from that moment until it
  stops driving the roadmap, through one pull request that closes the
  roadmap's issue and merges last.
- A second manager on the same login declines the roadmap and points at that
  pull request.
- Milestone progress reaches the default branch and the milestone issues as
  milestones finish, never held back by the open pull request.
- Nothing on that pull request identifies a tool, a fleet or a run.
- Each step runs as a script that needs no judgement when things work, and
  every refusal or failure says what to do next.

## User Stories

- As a contributor running several fleets on one login, I want a manager
  that takes a roadmap to open a pull request closing the roadmap's issue
  before it dispatches anything, so that I can see on GitHub that the roadmap
  is taken.
- As that contributor starting a second manager on the same roadmap from
  another machine, I want it to decline and name the open pull request, so
  that two managers never drive one roadmap.
- As a reviewer reading the roadmap on the default branch after two
  milestones finish, I want the roadmap and the two milestone issues to show
  them finished while the manager's pull request is still open and
  mergeable, so that I can follow progress without waiting for the end.
- As the contributor, I want the manager's pull request to merge and the
  roadmap's issue to close when the last milestone finishes, so that the
  roadmap's end is recorded in one place.
- As the contributor handing a roadmap back, I want its pull request closed
  and the roadmap's issue unassigned, so that another manager can take the
  roadmap from where the default branch and the issues say it stands.
- As the contributor whose manager restarted without its record, I want it to
  leave a pull request it can't prove is its own alone and tell me, so that
  it never takes over work another fleet may hold.

## Requirements

### Functional

**R1. The setting gates everything here.** Every behaviour in this document
applies only while the one-login setting is on for the contributor's login in
the workspace. With it off, a manager takes, holds and releases a roadmap by
assignment alone, exactly as before this work, and opens no held pull
request.

**R2. Taking a roadmap opens its held pull request.** When a manager takes a
roadmap whose issue is free, it takes the issue by assignment and opens one
draft pull request, in the roadmap's repository against its default branch,
that closes the roadmap's issue. It records that pull request in the fleet's
record. Both happen before the manager dispatches any milestone; if either
fails, the manager dispatches nothing.

**R3. A roadmap held elsewhere is declined.** When an open pull request
closes the roadmap's issue and the fleet's record doesn't list it, the
manager declines the roadmap, prints the pull request's URL, and drives
nothing: it assigns nothing, opens nothing, and dispatches nothing.

**R4. A roadmap held by this fleet is resumed.** When the fleet's record
lists an open pull request that closes the roadmap's issue, a manager of that
fleet keeps holding it and opens no second one. A successor that takes over
the run inside the same fleet inherits the held pull request this way.

**R5. Two managers that take a roadmap at once settle it.** When a manager
finds, right after opening its held pull request, another open pull request
that closes the same issue and isn't in its record, the one whose pull
request has the higher number closes it, marks it withdrawn in its record,
and declines as in R3, naming the pull request it yielded to.

**R6. A lost record leaves earlier pull requests alone.** A manager whose
fleet's record is gone or unreadable treats every open pull request closing
the roadmap's issue as not its own (R3), and says it can't tell whether the
pull request was its own.

**R7. The held pull request carries nothing of the toolkit's.** Its title,
body, branch name and commit messages read as a person would write them and
name no tool, fleet, run or session. It takes the per-unit held pull request's
early content: a title from the roadmap issue's title, a body saying it
closes that issue, and a branch whose only commit beyond the default branch
changes no file. Until R10 it changes no file.

**R8. Progress lands while the roadmap is held.** A milestone's status on the
default branch changes only through a checked verdict's roadmap edit (or a
reopen), never through a merge or a dispatch, and those edits keep opening
and merging as their own pull requests while the held pull request is open.
The held pull request never carries a milestone's status, Delivered line,
Progress row or any other milestone edit.

**R9. The held pull request stays mergeable.** After each roadmap edit the
manager confirms on the default branch, and before R10, the manager brings
the held pull request's branch up to date with the default branch without
force-pushing. Through the whole roadmap the held pull request has no
conflicts with the default branch.

**R10. It merges last.** Only when every milestone on the roadmap at the
default branch's head closes (Done or Dropped on a roadmap/v2 or v3, Verified
or Dropped on a roadmap/v4) and no roadmap edit is pending does the manager
commit the roadmap's own move to Done onto the held pull request's branch and
mark the pull request ready. It then merges through the same merge-last step
the capstone pull request takes, when the run holds merge authority for
roadmap edits; otherwise the manager hands it, ready, to whoever merges
roadmap changes and says so. Its merge closes the roadmap's issue.

**R11. A held pull request closed by someone else stops the manager.** When
the manager finds its held pull request closed or merged before R10, or no
longer closing the roadmap's issue, it stops dispatching, reports which, and
neither reopens it nor opens another on its own.

**R12. A clean hand-back closes the pull request and unassigns the issue.**
A manager's clean hand-back of a roadmap (its run ends without closing the
roadmap, as the assignment work defines it) closes the held pull request
without a comment, marks it released in the fleet's record, and unassigns the
roadmap's issue, in that order. It is taken only when no verdict is owed and
no roadmap edit is pending, since those live only in the manager's own
record; while either is unmet it refuses and lists each blocker with the step
that clears it. Milestones still in flight stay with the workers that hold
them, and the hand-back lists each one.

**R13. The next manager starts from GitHub.** After a clean hand-back, a
manager from any fleet that takes the roadmap starts from the roadmap on the
default branch and from the issues and pull requests on GitHub, and needs
nothing from the previous manager's record.

**R14. One mechanism.** The roadmap's held pull request is the per-unit held
pull request at roadmap level: the same opener, record, reading rule, race
rule and merge-last step the capstone pull request uses, with the roadmap's
milestone statuses as the condition that must hold before it merges. No
second mechanism exists beside it.

### Non-functional

**R15. Deterministic steps with a way forward.** Reading the setting, reading
the fleet's record, reading or setting an assignee, finding or opening a pull
request, refreshing it, and closing or merging it each run as a script whose
happy path needs no agent judgement. Every refusal and every tool failure
prints one line naming the reason and a next step the calling agent can take,
and leaves GitHub and the record as they were or in a state the same script
can resume from.

**R16. Fail toward not working.** When a script can't tell whether a pull
request or an assignment is the fleet's own, it treats it as not its own,
leaves it alone, and says so.

**R17. Plain GitHub objects only.** The work adds one pull request per held
roadmap and nothing else on GitHub: no comment, label, marker, App, or
per-fleet identity.

## Acceptance Criteria

- [ ] With the setting on, a manager that takes a roadmap with a free issue
  leaves the issue assigned to the contributor's login and one open draft
  pull request in the roadmap's repository whose closing reference names the
  roadmap's issue, before its first dispatch.
- [ ] With the setting off, the same start opens no pull request and leaves
  only the assignment.
- [ ] A second manager on the same login, started on that roadmap from
  another fleet, prints the held pull request's URL, exits without
  dispatching, and leaves the issue's assignees and every pull request
  unchanged.
- [ ] A manager restarted in the first fleet with its record intact resumes
  the roadmap and opens no second pull request.
- [ ] A manager whose record is removed declines the roadmap, names the pull
  request, and says it can't tell whether it was its own.
- [ ] When two managers each open a held pull request for one roadmap, the
  one with the higher number is closed by its own manager, which then
  declines; the lower-numbered one stays open.
- [ ] The raw title, body, branch name and commit messages of a held pull
  request contain no tool name, fleet name, run or session id, or hidden
  comment, and its diff against the default branch is empty until the last
  milestone closes.
- [ ] After two milestones' verdict edits merge, the roadmap on the default
  branch reads both milestones finished, both milestone issues read closed,
  and the held pull request is open, has no conflicts, and its checks pass.
- [ ] Each confirmed roadmap edit is followed by the held pull request's
  branch containing the default branch's head, with no force push in its
  history.
- [ ] While any milestone doesn't close, the close-out step refuses, names
  the milestones that don't, and changes nothing.
- [ ] When the last milestone closes, the held pull request's diff is the
  roadmap's move to Done and nothing else; it is marked ready; once merged,
  the roadmap on the default branch reads Done and the roadmap's issue is
  closed.
- [ ] Without merge authority for roadmap edits, the close-out leaves the
  held pull request ready and unmerged and prints that it waits for whoever
  merges roadmap changes.
- [ ] A held pull request closed by hand mid-roadmap makes the manager stop
  dispatching and report it, and no new pull request is opened.
- [ ] A clean hand-back with no verdict owed and no roadmap edit pending
  leaves the held pull request closed with no comment added, the roadmap's
  issue without the contributor's login as assignee, and the pull request
  marked released in the fleet's record; a manager in another fleet can then take the
  roadmap under R2.
- [ ] A hand-back with a verdict owed or a roadmap edit pending refuses,
  lists each blocker and its clearing step, and changes nothing on GitHub.
- [ ] A hand-back with a milestone still in flight closes and unassigns as
  above, lists that milestone, and leaves the milestone's issue and pull
  request unchanged.
- [ ] Each script this work adds, given a GitHub read or write failure,
  exits non-zero with one line naming the failed call and the next step, and
  leaves GitHub and the record unchanged or resumable by running it again.
- [ ] No file this work adds opens a pull request, posts a comment, or edits
  an issue except through the per-unit held pull request's own steps and the
  assignment steps of the earlier work.

## Out of Scope

- The setting itself, the fleet's record, the reading rule, the race rule and
  the per-unit held pull request's opener: the per-unit held pull request work
  settles them, and this work uses them at roadmap level.
- Creating roadmap and milestone issues, and the take and release rules by
  assignment: earlier work settles them.
- Behaviour with the setting off.
- Review or approval between fleets, a fleet taking over a claim that went
  silent, and a manager handing milestones to people.
- Release, deployment, merge ordering across roadmaps, and freezes.
- Releasing milestones a worker holds when the roadmap is handed back; a
  worker's own hand-back covers them.
- Retiring the tool text on the roadmap edit pull requests a manager opens
  for verdicts and reopens; that follows whatever the per-unit work decides
  for pull requests the toolkit opens.

## Decisions and Trade-offs

**What the held pull request contains: nothing until the end, then the
roadmap's move to Done.** It opens on one commit that changes no file
(GitHub needs a commit to open a pull request) and carries the roadmap's own
move to Done only once every milestone closes. Alternatives: carrying the
Done edit from the start, which the roadmap's own validation rejects while a
milestone is open, so its checks would fail for the roadmap's whole life;
carrying nothing ever, which merges an empty change and records the
roadmap's end nowhere; carrying the verdict edits, which holds progress back
until the end. The roadmap's own Done has been the author's edit; with the
setting on it becomes the held pull request's, reviewed like any roadmap
edit before it merges.

**Verdict edits stay separate pull requests.** They already land on the
default branch independently, need someone other than the manager to
approve them, and are what readers follow. Folding them into the held pull
request would delay every one of them to the roadmap's end.

**Kept mergeable by bringing it up to date, not by keeping it small alone.**
A branch whose only change is empty can't conflict, but a repository that
requires branches to be up to date blocks a merge of a branch that is behind.
Refreshing after each confirmed roadmap edit keeps it mergeable in either
case, at the cost of one check run per refresh.

**The merge follows the existing authority for roadmap edits.** A manager
never merges roadmap edits unless its run is granted that; the held pull
request follows the same rule rather than adding a merge permission.

**A clean hand-back needs no record-only state.** A verdict owed and a
pending roadmap edit live only in the manager's own record, so a hand-back
that left one would leave work the next manager can't see. Milestones in
flight are different: their workers hold them on GitHub, so the hand-back
lists them and leaves them. Requiring nothing in flight at all was
considered and rejected: it would turn every stop during a long roadmap into
an unclean one, which keeps the roadmap held until a person steps in.

**A successor in the same fleet keeps the pull request; a hand-back closes
it.** A successor carries the fleet's record, so the pull request is still
provably its own; a hand-back releases the roadmap to anyone, so the claim
must end.

## Known Limitations

- A manager that stops without a clean hand-back leaves its held pull request
  open. Another fleet declines the roadmap until a person closes that pull
  request; this is the silent-claim case, which is reported, never taken.
- Each refresh runs the repository's checks on the held pull request once.
- The roadmap's issue must be one a pull request in the roadmap's repository
  can close; the earlier work that places roadmap issues settles that.
