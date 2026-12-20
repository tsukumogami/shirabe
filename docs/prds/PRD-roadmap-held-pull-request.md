---
schema: prd/v1
status: Done
problem: |
  With the one-login setting on, a unit is held only while an open pull
  request closes its issue. A manager driving a roadmap opens no such pull
  request, so another manager on the same login, on another machine, sees
  the roadmap as free and drives it too, and nothing on GitHub shows that the
  roadmap is taken.
goals: |
  A manager that takes a roadmap holds one pull request that closes the
  roadmap's issue for as long as it drives the roadmap, and that pull request
  merges last, after every milestone's own pull request in the same
  repository. Other managers on the login decline the roadmap and point at
  it. Milestone progress keeps reaching the default branch and the milestone
  issues while it is open, and every step either works without judgement or
  says what to do next.
absorbed:
  - docs/briefs/BRIEF-roadmap-held-pull-request.md
---

# PRD: a manager holds its roadmap through one pull request

## Status

Done

Absorbed [BRIEF-roadmap-held-pull-request](docs/briefs/BRIEF-roadmap-held-pull-request.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because, with the one-login setting on, a claim counts
only while a pull request closing the unit's issue is open, and a manager
driving a roadmap opens none. A second manager on the same login, on another
machine, then reads the roadmap as free and drives it too, since a manager
looks for a competing run only among its own host's sessions. The brief
framed that gap from the contributor's side, and noted that the pull
requests a manager already opens (one per roadmap edit) close nothing and
merge as they go. This document's Problem Statement states that in full.

The outcome it asked for: from the moment a manager takes a roadmap, a
draft pull request closing the roadmap's issue is open, reads as a person
would write it, and stays open as long as that manager drives the roadmap.
A second manager declines and points at it. Milestones keep landing as they
always have, each milestone's done edit reaching the default branch on its own while the
held pull request sits open and mergeable beside them, and when the last
milestone closes it merges and the roadmap's issue closes. A clean hand-back
closes it and unassigns the issue, so another manager can start from what
GitHub shows, and every failure stops short of guessing and says what to do
next. With the setting off nothing changes. That is this document's Goals.
Its journeys (taking a roadmap, a second manager, progress while held,
the roadmap finishing, handing back, and a manager that lost its record) are
the User Stories.

Its boundary kept the feature to opening, holding, refreshing, merging and
handing back the roadmap's held pull request, and how it coexists with the
milestones' own pull requests. It left out the setting, the fleet's record, the reading and
race rules and the per-unit opener (the per-unit held pull request work),
issue creation and assignment rules (earlier work), behaviour with the
setting off, review between fleets, taking over silent claims, handing
milestones to people, release, deployment, merge ordering and freezes, and
any GitHub App, per-fleet identity, label, bot comment, marker, tracker or
web surface. Requirements and Out of Scope carry that boundary.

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

Milestones get that pull request. A milestone's issue lives in the
repository that holds the roadmap, as a GitHub sub-issue of the roadmap's
issue, and with the setting on whoever takes a milestone holds it through a
draft pull request in that repository which closes the milestone's issue,
carries the milestone's done edit, and merges when the milestone is done.
A manager gets nothing at the roadmap level. With the setting on, a roadmap whose issue is assigned
to the login but closed by no open pull request reads as free, so a second
manager on the same login, on another machine, takes it and drives it too.
The manager has no way to see the first: it looks for a competing run only
among the koto sessions on its own host.

The pull requests a manager opens today don't close the gap. Each roadmap
edit (a reopen, a drop, and with the setting off a verdict) is a short-lived pull request that merges once
reviewed, each milestone's held pull request closes only that milestone's
issue, and none of them closes the roadmap's issue. The one pull request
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
- As the person who reviews roadmap edits, I want the roadmap's move to Done
  to reach me as the held pull request turning ready, with nothing else in
  its diff, so that I approve the roadmap's end the way I approve any other
  roadmap edit.
- As the contributor whose manager restarted without its record, I want it to
  leave alone a pull request it can't tell is its own and tell me, so that
  it never takes over work another fleet may hold.

## Requirements

Terms used below. The **fleet's record** is the per-fleet record of pull
requests the per-unit held pull request work defines; it is **unreadable**
when it is absent or fails to parse. A **closing pull request** of an issue
is an open pull request, draft or ready, that targets its repository's
default branch and that GitHub links to the issue as closing it. A
**milestone's held pull request** is the closing pull request that holds a
milestone's issue under the per-unit held pull request work: a draft in the
roadmap's repository that carries that milestone's done edit and merges
when the milestone is done. A **pending
roadmap edit** is a roadmap edit pull request the manager opened that hasn't
merged and been confirmed, which the coordinator shows today as a pending
Side effects row. A **verdict owed** is a milestone whose work landed and
whose checked verdict hasn't yet merged to the default branch, whether on
its held pull request or on a roadmap edit. **Mergeable**
means GitHub reports no conflicts with the default branch and no failing
required check. A **way-forward line** is a `next=` line naming a command to
run or the person's action that unblocks the step.

### Functional

**R1. The setting gates everything here.** Every behaviour in this document
applies only while the one-login setting is on for the contributor's login in
the workspace. With it off, a manager takes, holds, hands back and closes a
roadmap by assignment alone, exactly as before this work, and opens no held
pull request. The setting is read at each take, refresh, close-out and
hand-back; a manager that finds it changed mid-roadmap stops dispatching and
reports it with a way-forward line. With the setting off a hand-back only
unassigns: a held pull request recorded while it was on is reported by the
manager's next check, which stops the run, rather than closed.

**R2. Taking a roadmap opens its held pull request.** When a manager takes a
roadmap whose issue is free, it takes the issue by assignment and opens one
draft pull request, in the roadmap's repository against its default branch,
that closes the roadmap's issue, and lists it in the fleet's record as held.
All three happen before the manager dispatches any milestone; if any fails,
the manager dispatches nothing and prints a way-forward line. Running the
take again after a failure finishes it: an issue assigned to the login with
no closing pull request reads as free to this fleet, and a closing pull
request the take opened is listed in the record before the take reports
success.

**R3. A roadmap held elsewhere is declined.** When a closing pull request of
the roadmap's issue isn't listed as held in the fleet's record, the manager
declines the roadmap, prints the pull request's URL, and drives nothing: it
assigns nothing, opens nothing, and dispatches nothing. A manager that had
already assigned the issue when it lost the race removes its login only when
the holder is another account: on a shared login the assignment is the
holder's too. A closed, unmerged pull request doesn't hold the roadmap.

**R4. A roadmap held by this fleet is resumed.** When the fleet's record
lists a closing pull request of the roadmap's issue as held, a manager of
that fleet keeps holding it and opens no second one. A successor that takes
over the run, or that a start opens carrying its record, stays in the same
fleet and inherits the held pull request this way.

**R5. Two managers that take a roadmap at once settle it.** The manager
reads the issue's closing pull requests again right after opening its own
and once more before its first dispatch. If either read shows another
closing pull request with a lower number that isn't in its record, it closes
its own, marks it withdrawn in the record, and declines as in R3, naming the
pull request it yielded to. The lower number keeps the roadmap.

**R6. A lost record leaves earlier pull requests alone.** R6 is R16 applied
to the record: a manager whose fleet's record is unreadable treats every
closing pull request of the roadmap's issue as not its own (R3), and says it
can't tell whether the pull request was its own.

**R7. The held pull request carries nothing of the toolkit's.** It takes the
per-unit held pull request's early content: a title from the roadmap issue's
title, a body saying it closes that issue and nothing else, and a branch
opened from one commit that changes no file. Its title, body, branch name
and commit messages contain none of the content the per-unit work forbids:
no HTML comment, none of the words shirabe, koto or niwa, no run, session or
fleet identifier, and no `key=value` line. Until R10 its diff against the
default branch is empty. The early title and body are replaced before it, or
a milestone's held pull request, is marked ready: a Conventional Commits
title, and a body that says what the pull request does, keeps the closing
line, and has the `---` separator. Text a person already wrote there stays.

**R8. Progress lands while the roadmap is held.** A milestone's status on the
default branch changes only through its checked verdict, never through a
dispatch. With the setting on, a milestone's done edit lands when that
milestone's held pull request merges, beside the roadmap's held pull request
in the same repository; the manager's other roadmap edits (a reopen, a drop)
keep landing as their own pull requests. All of them merge while the
roadmap's held pull request is open. The roadmap's held pull request never
changes a milestone's section: it changes the roadmap's own status and, at
close-out, the table, graph and Progress rows that repeat each milestone's
status, and a milestone's held pull request changes only that milestone's
section, so neither can conflict with the other. Two milestones can be in
flight at once: one landing first never blocks the other's done edit.
The table and graph on the default branch agree with the milestones' Status
lines soon after each landing: the confirmation that finds a milestone's held
pull request merged opens a roadmap pull request correcting them when they're
behind.

**R9. The held pull request stays mergeable.** Before each dispatch, and
again at close-out just before R10's commit, the manager merges the default
branch into the held pull request's branch when it is behind, never by
rebasing or force-pushing; not at each confirmed edit, because the status
confirm runs from directive prose, so no state carries it. With an empty diff the update can't conflict.
When an update fails, the manager prints the reason and a way-forward line,
keeps driving the roadmap, and doesn't run R10 until an update succeeds.

**R10. It merges last.** Only when every milestone on the roadmap at the
default branch's head closes (Done or Dropped on a roadmap/v2 or v3, Verified
or Dropped on a roadmap/v4; a roadmap whose milestones are all Dropped
qualifies), no milestone's held pull request is open (every sub-issue of
the roadmap's issue is closed; the milestone issue work's sync closes a
Dropped milestone's issue as not planned, so an all-Dropped roadmap still
qualifies) and no roadmap edit is pending does the
manager commit the
roadmap's own move to Done onto the held pull request's branch and mark the
pull request ready. Its diff is then that move and the roadmap's table and
graph brought in line with its milestones, and nothing else. It merges
through the same merge-last step the capstone pull request takes: merged
only at the head it was checked at, by a merge commit or a squash, never a
rebase. The manager merges it only when the run holds a recorded merge grant
for roadmap edits; otherwise it leaves it ready and unmerged and prints that
it waits for whoever merges roadmap changes. A repository that allows only
rebase merges gets the same: the pull request is left ready and the manager
says why. Its merge closes the roadmap's
issue. The order in the roadmap's repository is therefore fixed: each
milestone's held pull request merges when that milestone is done, and the
roadmap's held pull request merges after all of them, last.

**R11. A held pull request closed by someone else stops the manager.** Before
each dispatch, after each confirmed roadmap edit and at close-out, the
manager reads its held pull request. When it finds it closed, merged before
R10, or no longer closing the roadmap's issue, it stops dispatching, prints
which of the three it found with a way-forward line, and neither reopens it
nor opens another.

**R12. A ready pull request that stops qualifying goes back.** When, after
R10 marks it ready and before it merges, a milestone stops closing (a reopen
lands) or a required check fails on the Done commit, the manager returns
the pull request to draft, then adds a commit that undoes the move to Done,
and keeps driving the roadmap; R10 runs again once its condition holds.

**R13. A clean hand-back closes the pull request and unassigns the issue.**
A manager's clean hand-back of a roadmap (its run ends without closing the
roadmap) removes the login from the roadmap's issue, then closes the held
pull request without a comment and marks it released in the fleet's record,
in that order. It runs only when the manager's record shows no verdict owed and
no roadmap edit pending. It reads both from that record, since a verdict
owed that hasn't yet reached a milestone's held pull request and a pending
roadmap edit are known nowhere else; while either is
unmet it refuses, changes nothing, and lists each blocker with the step that
clears it. Milestones still in flight stay with the workers that hold them,
their held pull requests left open, and the hand-back lists each one. A held pull request already marked ready
is closed the same way, Done commit included. Running the hand-back again
after a failure skips the steps already done and finishes the rest; a held
pull request already closed counts as done.

**R14. The next manager starts from GitHub.** After a clean hand-back, a
manager from any fleet that takes the roadmap starts from the roadmap on the
default branch and from the issues and pull requests on GitHub, and needs
nothing from the previous manager's record.

**R15. One mechanism.** The roadmap's held pull request is the per-unit held
pull request at roadmap level: opened, read, withdrawn, released and merged
by the same scripts the capstone pull request uses, with the roadmap's
milestone statuses as the condition that must hold before it merges. No
script this work adds calls GitHub to open, close or merge a pull request
on its own; its own writes are limited to keeping the held branch current,
the Done and revert commits, and moving the held pull request between
draft and ready.

**R19. The held pull request claims the roadmap's unclaimed milestones.**
Holding a roadmap holds every milestone in it that has no claim of its own.
A milestone issue with no assignee and no open closing pull request takes
the claim of its parent, the roadmap's issue, and the roadmap's held pull
request is that claim:
a manager of another fleet that reads such a milestone while the roadmap's
held pull request is open treats it as held elsewhere and declines it,
exactly as R3 declines the roadmap. A milestone already claimed when the
roadmap is taken keeps its own claim; taking the roadmap writes nothing to
it. On hand-back, delegated milestones keep their own pull requests and
assignees and stay with their delegates; only the inherited claims lapse,
because the held pull request they read through is closed. A milestone with
an assignee but no open closing pull request is not covered: the per-unit
reading decides it, and with the setting on it reads as free. This milestone
cover rule is a read only: it adds no GitHub write to any milestone issue,
and it is the per-unit reading's, which follows a milestone issue's parent;
this work adds no reader of its own for it.

### Non-functional

**R16. Fail toward not working.** When a script can't tell whether a pull
request or an assignment is the fleet's own (the record is unreadable, a
GitHub read fails, or the issue is assigned to another account), it treats
it as not its own, leaves it alone, prints a way-forward line, and makes no
GitHub write.

**R17. Deterministic steps with a way forward.** Reading the setting, reading
the fleet's record, reading or setting an assignee, finding or opening a pull
request, refreshing it, and closing or merging it each run as a script with
documented exit codes that prints `key=value` lines on success. Every
non-zero exit prints one line naming the call that failed and a way-forward
line. A read that fails changes nothing; a write that fails leaves a state
the same script finishes when run again.

**R18. Plain GitHub objects only.** The work adds one pull request per held
roadmap and nothing else on GitHub: no comment, label, marker, App, or
per-fleet identity.

## Acceptance Criteria

Each criterion runs against a test repository and a stubbed or real GitHub,
with the setting on unless it says otherwise; "the record" is the fleet's
record file.

- [ ] Take on a roadmap whose issue has no assignee and no closing pull
  request leaves the issue assigned to the login, exactly one draft closing
  pull request whose base is the default branch, and that pull request listed
  as held in the record, before the first dispatch is recorded.
- [ ] With the setting off, the same take leaves only the assignment and
  opens no pull request; the hand-back with the setting off only unassigns.
- [ ] A take whose pull request open is made to fail leaves no dispatch,
  prints a `next=` line, and run again ends with exactly one closing pull
  request listed as held; a take made to fail after the open but before the
  record write ends, run again, with that same pull request listed and no
  second one.
- [ ] Given an issue with a closing pull request not in the record (draft or
  ready, assigned or not), take prints that pull request's URL, exits
  non-zero, and leaves assignees, pull requests and the record unchanged.
- [ ] Given an issue whose only other pull request is closed and unmerged,
  take proceeds as for a free issue.
- [ ] Given a record listing the closing pull request as held, take resumes,
  opens no pull request and prints the existing one's URL.
- [ ] Given an unreadable record (file removed, or file holding invalid
  JSON) and a closing pull request by the same login, take declines, names
  the pull request, prints that it can't tell whether it was its own, and
  dispatches nothing.
- [ ] Given another fleet's closing pull request with a lower number opened
  between the take's open and its first re-read, the first re-read withdraws
  the take's own pull request.
- [ ] Given two closing pull requests, numbers N and N+1, where the record
  lists N+1 and not N, the take's second read closes N+1, marks it withdrawn
  in the record, prints N's URL, and leaves N open.
- [ ] The held pull request's title, body, branch name and commit messages
  match none of `<!--`, `shirabe`, `koto`, `niwa`, the run's id, the
  session's name, or `^[a-z_]+=` on any line, and `git diff` between the
  default branch and its head is empty until close-out.
- [ ] After two milestones' held pull requests merge with their done edits,
  the roadmap file on the default branch shows both at Done (or Verified),
  both milestone issues are closed, and the roadmap's held pull request is
  open, its diff still empty, with GitHub's merge state not
  `DIRTY` and no failing required check.
- [ ] With two milestones in flight, the second one's done edit goes on its
  held pull request after the first has landed, and merging it leaves both
  done on the default branch.
- [ ] After a milestone's held pull request merges and its landing is
  confirmed, a roadmap pull request corrects the table and graph, and the
  finished roadmap shows no landed milestone as "Not started".
- [ ] A coordinator following the verdict step's own words takes a held
  milestone from its landing back to waiting with no forced transition.
- [ ] With every milestone at Done on the default branch but one milestone's
  held pull request still open, close-out refuses, names that pull request,
  and writes nothing.
- [ ] After each dispatch's held check and after close-out's refresh, the
  default branch's head is an ancestor of the held branch's head, and the
  pull request's timeline has no force-push event.
- [ ] An update made to fail prints the reason and a `next=` line, the
  manager's next dispatch still runs, and close-out refuses until an update
  succeeds.
- [ ] Close-out with any milestone not closed, or with a pending roadmap
  edit, refuses, names each milestone or edit, and changes nothing; with all
  milestones Dropped it proceeds.
- [ ] When every milestone closes, close-out leaves the held pull request
  ready with a diff that is only the roadmap's status move to Done, with the
  table and graph corrected when they were behind; once it
  merges, the roadmap on the default branch reads Done and the roadmap's
  issue is closed.
- [ ] When close-out marks the held pull request ready, its title passes a
  Conventional Commits check and its body passes `shirabe validate --pr-body`
  and still closes the roadmap's issue.
- [ ] A milestone whose held pull request still has its early title or body
  isn't marked ready: the confirm commits nothing and says what to write.
- [ ] Close-out whose pull request doesn't show the Done commit yet waits for
  it and never reports its own commit as someone else's change.
- [ ] Without a recorded merge grant, close-out leaves the pull request ready
  and unmerged and prints that it waits for whoever merges roadmap changes,
  after naming each check that is failing on it.
- [ ] A reopen that lands while the held pull request is ready leaves it in
  draft with an empty diff, and the manager's next dispatch still runs.
- [ ] A required check made to fail on the Done commit leaves the held pull
  request in draft with an empty diff.
- [ ] A merge attempted after the held branch's head moved past the head the
  close-out checked is refused, and the pull request stays open.
- [ ] Given a roadmap issue assigned to another account and no closing pull
  request, take declines, names that account, and makes no GitHub write.
- [ ] A hand-back of a held pull request already marked ready closes it with
  the Done commit on it and unassigns the issue.
- [ ] A held pull request closed by hand, merged by hand, or edited so it no
  longer closes the issue makes the next check print which of the three it
  found, stop dispatching, and open or reopen no pull request.
- [ ] A hand-back with no verdict owed and no pending edit leaves the held
  pull request closed with no comment added, the pull request marked released
  in the record, and the login removed from the roadmap issue's assignees,
  each step observed after the one before it.
- [ ] A hand-back with a verdict owed or a pending edit refuses, lists each
  blocker and its clearing step, and changes nothing on GitHub or in the
  record.
- [ ] A hand-back with a milestone in flight lists it and leaves that
  milestone's issue assignees and pull request unchanged.
- [ ] A hand-back made to fail after unassigning and before closing the
  pull request, run again, ends with the pull request closed and released and
  no other change.
- [ ] A run started on a roadmap nobody holds, with the held scripts as
  shipped, takes it before it has dispatched anything.
- [ ] A run that takes another over, or that a start opens carrying its
  record, has the earlier run's fleet id, and its take keeps the held pull
  request and opens none.
- [ ] After a hand-back, a take from a second fleet with an empty record of
  its own succeeds, and its first pick offers no milestone the default
  branch's roadmap shows finished.
- [ ] Run against a GitHub stub that records every call, the scripts this
  work adds make no mutating call except assignment, and pull request open,
  close, update, ready and merge made through the per-unit held pull
  request's scripts; no comment, label or issue body edit appears.
- [ ] Given each GitHub read (assignee, closing pull requests, pull request
  state) made to fail, the calling script exits non-zero, prints a line
  naming the call and a `next=` line, and makes no GitHub write.
- [ ] Changing the setting between two dispatches makes the manager stop
  dispatching and print a `next=` line.
- [ ] While a roadmap's held pull request is open, a manager of another
  fleet reading one of its milestones that has no assignee and no open
  closing pull request declines it with a `next=` line naming the held pull
  request, and makes no GitHub write.
- [ ] A milestone that had an assignee or an open closing pull request when
  the roadmap was taken is unchanged by the take, and is read by its own
  claim, not the roadmap's.
- [ ] After a clean hand-back, a milestone delegated to a worker keeps its
  assignee and its open pull request, and a milestone that had no claim of
  its own reads as free.

## Out of Scope

- The setting itself, the fleet's record, the per-unit reading rule (R19's
  milestone cover rule extends it and doesn't change it), the race rule and
  the per-unit held pull request's opener: the per-unit held pull request work
  settles them, and this work uses them at roadmap level.
- Creating roadmap and milestone issues, and the take and release rules by
  assignment: earlier work settles them.
- Changes to behaviour with the setting off; R1 only keeps it as it is.
- Review or approval between fleets, a fleet taking over a claim that went
  silent, and a manager handing milestones to people.
- Release, deployment, merge ordering across roadmaps, and freezes.
- Releasing milestones a worker holds when the roadmap is handed back; a
  worker's own hand-back covers them.
- Opening, carrying and merging a milestone's held pull request, and placing
  milestone issues in the roadmap's repository as sub-issues of its issue:
  the per-unit held pull request work and the milestone issue work settle
  them, and this work only waits for them.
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

**Milestone done edits ride the milestones' own pull requests.** Each
milestone's held pull request already carries its done edit and merges when
the milestone is done, needs someone other than the manager to approve it,
and is what readers follow. Folding them into the roadmap's held pull
request would delay every one of them to the roadmap's end. The roadmap's
held pull request sits beside them in the same repository, touches only the
roadmap's own status, and merges after them.

**Kept mergeable by bringing it up to date, not by keeping it small alone.**
A branch whose only change is empty can't conflict, but a repository that
requires branches to be up to date blocks a merge of a branch that is behind.
Refreshing before each dispatch and at close-out keeps it mergeable in
either case, at the cost of one check run per refresh.

**The merge follows the existing authority for roadmap edits.** A manager
never merges roadmap edits unless its run is granted that; the held pull
request follows the same rule rather than adding a merge permission.

**A clean hand-back needs no record-only state.** A verdict owed is known
only to the manager's record until its done edit reaches a milestone's held
pull request, and a pending roadmap edit only to that record, so a hand-back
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

- R12's second case isn't built: a required check that fails on the Done
  commit doesn't return the held pull request to draft, and its acceptance
  criterion stays unticked. The merge is still refused and the run waits for
  a person; the design's Known limitations section says how.
- A manager that stops without a clean hand-back leaves its held pull request
  open. Another fleet declines the roadmap until a person closes that pull
  request; this is the silent-claim case, which is reported, never taken.
- Each refresh runs the repository's checks on the held pull request once.
- A repository that allows only rebase merges can't merge the held pull
  request, since its opening commit changes nothing; R10 reports that and
  hands it to a person.
- The roadmap's issue and its milestone sub-issues must be ones a pull
  request in the roadmap's repository can close; the work that places
  roadmap and milestone issues settles that.
