---
schema: prd/v1
status: Done
problem: |
  Sessions that can't message each other, and people who don't run shirabe,
  can't tell from GitHub who holds a roadmap or a milestone. No skill reads or
  sets an issue's assignee, so a session starts a unit a teammate took by hand,
  and a session that finishes or stops leaves nothing on GitHub saying whether
  the unit is free again.
goals: |
  The assignee of a roadmap's or a milestone's issue is who holds that unit.
  Every skill that picks or starts work checks it and never starts a unit
  assigned to a different account; taking a unit assigns it, a clean hand-back
  unassigns it, and a claim held elsewhere that has gone quiet is named in a
  manager's status for a person to act on, never taken.
absorbed:
  - docs/briefs/BRIEF-assignment-take-release.md
---

# PRD: Taking and releasing a unit by assignment

## Status

Done

Absorbed [BRIEF-assignment-take-release](docs/briefs/BRIEF-assignment-take-release.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because sessions that can't message each other, and
people who don't run shirabe, have no way to see on GitHub who is working a
roadmap or a milestone. A teammate who assigns themselves a milestone is
passed over by nothing: the next session that asks for work picks it, and a
session that finishes or stops leaves no sign of whether the unit is free.

The outcome a person should experience: open a roadmap's or a milestone's
issue and see who holds it, with nothing to install. A manager holds the
roadmap's issue and a worker or a person holds a milestone's. A session asked
to start a unit held by a different account declines and names the holder,
however long the unit has sat. A clean hand-back unassigns, so the next taker
can start. A claim held elsewhere that has gone quiet is named as silent in a
manager's status for a person to act on, and no session takes it, comments on
it or reassigns it. The journeys this covers (a manager taking a roadmap and
dispatching a milestone, a teammate taking a milestone by hand, a session
asked to work someone else's issue, a clean hand-back, and a claim going
quiet) are the User Stories below.

## Problem Statement

A roadmap in shirabe is driven by a manager session (`/coordinate`), which
dispatches worker sessions to its milestones. Inside one set of sessions on
one machine that works, because the manager can message its workers and read
their sessions. A second set of sessions under another GitHub account, or a
teammate who doesn't run shirabe, can't be reached that way. All of them can
see GitHub, and earlier work gives every roadmap and every milestone its own
issue there.

Nothing reads who an issue is assigned to. A teammate who assigns themselves
a milestone has said, in the one way every GitHub user knows, that they hold
it, and the next manager that asks for work dispatches it anyway. `/work-on`,
handed an issue someone else holds, starts on it. The one check a manager
makes before dispatching, a read of the pull requests that reference the
issue, sees only work that has already been pushed. And when a session
finishes or stops, nothing on GitHub changes, so a reader can't tell a held
unit from a free one or from one whose holder went quiet weeks ago.

## Goals

A person opening a roadmap's or a milestone's issue sees who holds the unit,
and every shirabe session reads it the same way: assigned to its own account
means its own, unassigned means free, assigned to anyone else means leave it
alone. Taking a unit assigns it before any work starts. Handing it back
cleanly unassigns it. A unit held elsewhere that has gone quiet shows up in a
manager's status, by name, for a person to decide about.

## User Stories

- As a maintainer starting a manager on a roadmap, I want the roadmap's issue
  and each milestone it dispatches to show as assigned, so that anyone on
  GitHub can see what is held without asking.
- As a teammate who assigns myself a milestone by hand, I want every shirabe
  session to leave it alone however long I take, so that I never find my work
  duplicated.
- As a maintainer who runs `/work-on` on an issue someone else holds, I want
  the session to decline before it writes anything and tell me who holds it,
  so that I can sort it out with them.
- As a maintainer whose session hands a milestone back, I want the issue
  unassigned, so that the next session or person can take it without asking
  me.
- As a maintainer reading a manager's status, I want to see which milestones
  are held by other accounts and which of those have gone quiet, so that I can
  decide whether to ask the holder or unassign them myself.
- As a maintainer running `/execute` on a plan, I want an issue in it that
  another account holds to be skipped and reported, so that the rest of the
  plan goes ahead without trampling that work.
- As a maintainer who finds a unit assigned both to my account and to a
  teammate's, I want every session to leave it alone and say so, so that the
  two of us settle it instead of a session guessing.
- As a maintainer whose session crashed, I want the next session on my
  account to pick up where it left off, so that a crash never strands a unit
  behind an assignment nobody will release.

## Requirements

### Functional

**R1. Reading a unit.** A unit's issue is read as exactly one of five states
against the session's own GitHub login, in this order:

1. `done`: the issue is closed, or a merged pull request closes it.
2. `contested`: it is assigned to that login and to at least one other
   account, or (R2) it is unassigned and an open pull request that closes it
   comes from an author who isn't one of the repository's collaborators.
3. `own`: it is assigned to that login and no one else.
4. `held`: it is assigned to one or more other accounts and not to that
   login.
5. `free`: it has no assignee, and nothing below the assignee (R2) claims it.

Below the assignee, R2 can make an unassigned issue read `held`, `contested`
or `own` through an open closing pull request or through its roadmap. Every
skill in this PRD uses this one reading. No skill starts work on a
`done` unit.

**R2. Below the assignee: the pull request, then the roadmap.** For an open issue
with no assignee, an open pull request that closes it keeps the unit from
being taken whenever its author is another account: it reads `held` by that
author when GitHub reports the author as the repository's owner, a member or
a collaborator, and `contested` when it doesn't (a fork's pull request from
an outside author, or a deleted account), so a person decides. A pull request
by the session's own login reads `free`. When a session can't be sure a unit
is free it leaves it alone; a unit waiting is the accepted cost. Closed, unmerged pull requests are
ignored. An assignee always decides before any pull request: an issue
assigned to the session's login reads `own` even when another account has an
open pull request that closes it. Today's before-dispatch timeline read
becomes part of this one reading, so a manager makes one read per unit, not
two.

Holding a roadmap holds every milestone in it that has no claim of its own.
A milestone issue with no assignee and no open closing pull request takes
the claim of its roadmap's issue: `own` when that issue is assigned to the
session's login alone, `held` by its assignees when it is assigned to other
accounts only, and `contested` when it is assigned to the session's login
and another account. A closed or unassigned roadmap issue passes nothing
down. A manager's milestone's roadmap is the one whose file names its issue,
and the manager's read takes it from there. A session that opens an issue for
work on its own (`/work-on <issue>`) has no roadmap file in hand, so its read
takes the roadmap issue from the issue's parent on GitHub: when the issue is a
sub-issue of an issue in the same repository, that parent's claim passes down
the same way, so a held roadmap holds its unclaimed milestones on that path
too. A parent in another repository passes nothing down. Either way this is a
reading rule only, with no GitHub write of its own. A milestone already claimed when its roadmap is taken,
by an assignee or an open closing pull request, keeps its own claim. So a
milestone held through its roadmap has no pull request of its own, and a
milestone handed to someone or in work does; the manager's status tells the
two apart that way.

**R3. Never start a unit held elsewhere.** No skill starts, dispatches,
scopes ahead or resumes work on a unit that reads `held` or `contested`. This
holds however long the unit has sat with nothing on it.

**R4. A decline names the holder.** A session asked to work a unit that
reads `held` or `contested` declines before it opens a branch, writes a file
or dispatches a worker. It makes no GitHub write, except removing an
assignment it made itself moments earlier in the same take (R6). Its message
names each other assignee (or the author of the pull request that holds the
unit) and the way forward: the holder unassigns, or a person reassigns the
issue.

**R5. Taking assigns, before work starts.** A session that takes a `free`
unit assigns its issue to its own login before any branch, file, dispatch or
pull request exists for that unit. A unit already assigned to the session's
login is taken with no GitHub write. A milestone that reads `own` only
through its roadmap is assigned as R7 says, so the work shows on its issue.

**R6. A take is confirmed by reading it back.** After assigning, the session
reads the issue again. If its login is missing (GitHub drops an assignee who
lacks access to the repository), the take fails with the reason and the way
forward. If another account appears beside it, the session removes its own
assignment and declines as R4 says, so two takers that race both back off
rather than both proceed.

**R7. Who takes what.** A manager taking a roadmap assigns the roadmap's
issue, and that assignment is the claim on every unclaimed milestone in it
(R2). A manager dispatching a worker to a milestone, for execution or for
scoping ahead, still assigns the milestone's issue before the worker is
launched, so a person opening the issue sees who is working it; that
assignment shows the work, and the roadmap's carries the claim. The worker
runs under the manager's login, so the assignment names the account the work
runs under. `/work-on` handed an issue directly takes that
issue. `/execute` running a plan reads each of the plan's issues before that
issue's work starts, skips and reports any that reads `held`, `contested` or
`done`, and assigns none of them: the milestone the plan delivers is already
held by whoever runs it.

**R8. Clean hand-back unassigns.** A clean hand-back is one of exactly
these, and each removes the session's own login from the issue:

- a manager whose run ends without closing its roadmap (it is stopped, or it
  hands the roadmap's close to a reviewer) unassigns the roadmap's issue;
- a manager that drops a milestone from its own work (ends its dispatch and
  doesn't redispatch it, because the milestone is put on hold or given back)
  unassigns that milestone's issue. This holds for a milestone dropped before
  its pull request opened too: its teardown names the milestone by its tag,
  and the tag's issue (the one the roadmap names for it) is where its handoff
  comment goes;
- a `/work-on` run that ends at a blocked or abandoned terminal before any
  pull request exists for its issue unassigns that issue, but only when that
  run made the assignment itself. A run that found the issue already
  assigned to its login (a manager's worker, whose milestone the manager
  took) leaves the assignment for the manager, as R10 says.

A hand-back removes only the session's own login; any other assignee is left
as it is. The handoff comment a manager writes on the issue says what the
work found and what remains, in the repository's terms, and names nothing
that identifies a tool, a set of sessions or a run: no worker topic, skill
name, session or job id, and no coordinator.

**R9. A unit that lands keeps its assignment.** When a milestone's work
lands, a roadmap closes, or a `/work-on` run ends with a pull request open or
merged, the assignment is left as it is.

**R10. Unclean stops leave the assignment.** Any ending R8 doesn't list is
unclean and leaves the assignment in place: a crash, a lost machine, a worker
that reports it can't continue, and a worker the manager redispatches. The
next session on the same login reads the unit as `own` and carries on with
it; a manager's reconcile lists each milestone assigned to its login with no live
worker in its record as its own to redispatch. Nothing releases another
account's unit after it stops.

**R11. What a manager shows about units it doesn't hold.** A manager's pick
facts and the status it reports to a person list each milestone of its
roadmap that reads `held` or `contested`, with each other assignee (or the
holding pull request's author, or the roadmap's assignee for a milestone
held through its roadmap), the issue, and the time since its last
activity. The pick never chooses one. When no milestone is left that reads
`free` or `own` with its roadmap dependencies landed, the manager reports
that nothing is free and names the held ones.

**R12. Silence.** A milestone that reads `held` is named as silent in the
manager's status once seven days (168 hours) or more have passed since its
last activity. The 168 hours are a default: a manager's record can set
another threshold (a whole number of hours, 0 included), and its pick facts
and status read that setting, so a walkthrough can show a silent claim
without waiting a week. Its last activity is the latest of the issue's update time and
the update time of each open pull request that references the issue, both as
GitHub stamps them. A milestone held only through its roadmap is never named
silent: it is waiting its turn in a roadmap someone holds, and nothing was
started on it. A `contested` unit is never named silent: it is listed as
contested for a person to resolve. Naming a unit silent writes nothing to
GitHub: no assignment, comment, label or dispatch.

**R13. A roadmap held elsewhere.** A manager asked to drive a roadmap whose
issue reads `held` or `contested` declines at start as R4 says and dispatches
nothing.

**R14. Nothing on GitHub names the tool.** The only GitHub writes this
feature makes are adding and removing the session's own login as an
assignee. It writes no comment, label, title, body text or marker. Text the
manager does write on an issue or pull request (a handoff comment) names no
tool, set of sessions or run either, as R8 says.

### Non-functional

**R15. Deterministic on the happy path.** Reading the login, reading a unit,
assigning, reading back and unassigning each run as a script whose output
lines and exit codes are documented in its header and exercised by its test,
and that needs no agent judgement when everything works.

**R16. Every refusal and failure has a way forward.** Each decline and each
GitHub failure (no network, rate limit, missing permission, unreadable login,
a list GitHub truncated, an issue in a repository the roadmap doesn't name)
prints a line naming what failed and either a command to re-run or the
person action that unblocks it. A failed read is never treated as `free`: the
unit is left alone and the session says so.

**R17. Narrow changes to shared files.** The manager's pick facts script, its
workflow template and its roadmap status script, and `/work-on`'s pickup and
pull-request steps, are changed by neighbouring work too. This feature
removes and renames no existing state, evidence field, pick-facts field or
script output line in them; it only adds.

**R18. Room for a later rule.** A later change lets one person's several
sets of sessions on one login tell their claims apart through pull requests,
behind a per-user setting. This feature reads no such setting, and the
decision that turns an assignee list into `own` lives in one function the
later change can refine. With that setting off, behaviour is exactly this
PRD's.

## Acceptance Criteria

Each criterion runs against a test repository with two accounts: the
session's login and a second account. Failure cases use a `gh` stand-in that
returns the named error. A walkthrough with one account may stand in for the
second through a test setting (`SHIRABE_TEST_LOGIN`) that names the login the
claim reads treat as the session's own; it is a test setting, not a feature,
and writes still go out under the account the token belongs to.

Reading:

- [ ] A closed issue reads `done` whatever its assignees; an open issue
  closed by a merged pull request reads `done`; neither is ever started.
- [ ] An open issue assigned to the session's login and the second account
  reads `contested`; to the session's login alone, `own`; to the second
  account alone, `held`; to no one, read with no roadmap above it, `free`.
- [ ] An unassigned issue with an open closing pull request by the second
  account, a collaborator, reads `held` by that account; with one by an
  author who isn't a collaborator, or by a deleted account, `contested`, and
  it is never taken or commented on; with one by the session's login,
  `free`; with only a closed unmerged one, `free`.
- [ ] An issue assigned to the session's login with an open closing pull
  request by the second account reads `own`.
- [ ] An unassigned milestone with no open closing pull request, read with
  its roadmap's issue assigned to the second account, reads `held` by that
  account through the roadmap; with the roadmap's issue assigned to the
  session's login, `own` through the roadmap; with both, `contested`; with
  the roadmap's issue unassigned or closed, `free`. The read makes no GitHub
  write.
- [ ] `/work-on <issue>` on an unassigned milestone that is a sub-issue of a
  roadmap issue assigned to the second account declines, naming that account
  and the roadmap issue; under a roadmap issue assigned to the session's
  login it goes on; under a parent in another repository the parent is
  ignored.
- [ ] A milestone assigned to the session's login, or with an open closing
  pull request by a collaborator, reads the same with its roadmap's issue
  assigned to the second account as without it.
- [ ] The manager makes one read per unit: its pick facts show the state for
  every milestone, and no separate timeline read remains in its dispatch
  steps.

Taking:

- [ ] A manager started on a roadmap with an unassigned issue assigns that
  issue to its login before its first pick; dispatching one milestone leaves
  that milestone's issue assigned to the same login before the worker is
  launched. Both issues show exactly one assignee.
- [ ] A scoping-ahead dispatch assigns the milestone's issue the same way.
- [ ] `/work-on <issue>` on an unassigned issue assigns it to the session's
  login before the branch is created.
- [ ] Taking a unit that already reads `own` makes no GitHub write (the `gh`
  stand-in records none).
- [ ] A take whose read-back shows the second account beside the session's
  login removes the session's login and declines naming that account; a take
  whose read-back lacks the session's login fails with the permission reason
  and a way forward.

Declining:

- [ ] `/work-on <issue>` on an issue assigned to the second account exits
  without creating a branch, a session or a commit and with no GitHub write,
  and its output names the second account and the way forward.
- [ ] With a milestone assigned by hand to the second account, the manager's
  pick never chooses it across repeated picks, including when its last
  activity is thirty days old, and its status lists it with that account as
  holder.
- [ ] An unassigned milestone with an open closing pull request by the second
  account is listed as held by that account and never picked.
- [ ] With the roadmap's issue assigned to the second account, the manager's
  pick never chooses any unassigned milestone in it, lists each as held
  through the roadmap with no pull request of its own, and never names one
  silent.
- [ ] With every unfinished milestone held by the second account, the
  manager's pick reports that nothing is free and names them.
- [ ] A manager asked to drive a roadmap whose issue is assigned to the
  second account stops at start, names the account, and dispatches nothing.
- [ ] `/execute` on a plan with one issue assigned to the second account
  skips and reports that issue, runs the others, and makes no assignee write.

Handing back:

- [ ] A manager stopped cleanly leaves the roadmap's issue unassigned, and a
  second manager on either login can then take it.
- [ ] A manager that puts a dispatched milestone on hold leaves that
  milestone's issue unassigned; when the issue was also assigned to the
  second account, that account stays assigned.
- [ ] A milestone dropped before its pull request opened, its teardown
  naming it by its tag (`Milestone 1`), is handed back with a handoff comment
  on the issue the roadmap names for that tag; a tag the pick doesn't list,
  or whose issue is in another repository, is refused.
- [ ] A handoff comment that names the worker's topic, its job, session or
  dispatch id, or the manager's session is refused until it is edited.
- [ ] A `/work-on` run that ends blocked before opening a pull request leaves
  its issue unassigned; a later `/work-on` on the issue takes it.
- [ ] A `/work-on` run that ends with a pull request open, and a milestone
  whose work lands, leave the assignee unchanged.

Stopping uncleanly:

- [ ] A manager whose process is killed after dispatching leaves both issues
  assigned; a new manager on the same login reads them as `own`, takes the
  roadmap without a write, and lists the milestone with no live worker for
  redispatch.
- [ ] A worker that reports it can't continue leaves the milestone's issue
  assigned, and its redispatch makes no assignee write.

Silence:

- [ ] A milestone held by the second account whose issue and referencing
  open pull requests were last updated 168 hours or more ago appears as
  silent in the manager's status; at 167 hours it is listed as held, not
  silent.
- [ ] Updating an open pull request that references a silent milestone's
  issue makes it read as held, not silent, on the next status.
- [ ] A `contested` milestone is listed as contested and never as silent.
- [ ] With the manager's silence threshold set to 2 hours, a milestone held
  by the second account and untouched for 2 hours appears as silent; set to
  0, a held milestone is silent at once.
- [ ] After a status names a silent milestone, the issue's assignees,
  comments and labels are unchanged (the `gh` stand-in records no write).

Failures and constraints:

- [ ] With the `gh` stand-in returning a network error, a rate-limit error, a
  permission error, and an unreadable login in turn, each check prints what
  failed and a way forward, and no unit is started or assigned.
- [ ] Across every scenario above, the `gh` stand-in records no write other
  than adding or removing the session's own login as an assignee.
- [ ] Each new script's header documents its output lines and exit codes, and
  its test exercises every documented exit code.
- [ ] A diff of the changed shared files shows no removed or renamed state,
  evidence field, pick-facts field or output line.
- [ ] The function that decides `own` is the only place an assignee list is
  compared with the session's login.

## Out of Scope

- Telling several sets of sessions on one login apart. Assignment can't do
  it; a later change adds a pull-request-held claim behind a per-user
  setting (R18 leaves room for it).
- Taking over a silent claim. The manager reports it; a person releases it.
- A manager assigning milestones to people, and review or approval between
  sets of sessions.
- Creating roadmap and milestone issues, which earlier work does, and the
  issues `/plan` files, which stay unassigned.
- Labels, comments, markers, a GitHub App, a separate identity per machine,
  a tracker or a web page.
- Release, deployment, merge ordering and freezes.

## Known Limitations

- An assignee is a convention, not a lock. A person or a tool that ignores
  it can still start a held unit.
- Two sessions on one login look identical: both read a unit assigned to
  that login as their own. Until the later per-user rule exists, someone
  running several sets of sessions on one login keeps them on different
  roadmaps.
- A take that races another account can leave both backing off. The unit
  then reads `free` again and the next pick takes it. A unit a manager run
  sees crowded twice isn't offered again in that run and is listed as raced
  for a person, so two managers can't trade one issue back and forth.
- A pull request from outside the repository's collaborators that says it
  closes an issue holds that unit back until a person closes the pull
  request or assigns the issue.
- A milestone's roadmap is known only from the roadmap's file. A public
  milestone issue whose roadmap lives in a private repository isn't linked
  to the roadmap's issue on GitHub, so a session given only the milestone's
  issue number (`/work-on` handed it, or `/execute`) can't see a hold it
  inherits and reads it `free` when nothing else claims it. The manager reads
  its milestones from the roadmap's file and sees the hold.
- Seven days is a fixed period. A unit that is slow by nature will be named
  silent while its holder is still on it; naming it changes nothing, so the
  cost is a line in a status report.

## Decisions and Trade-offs

**When in a pickup the assignment happens.** At the take, after the check
and before any branch, file, dispatch or pull request. Considered: at the
first commit, or at pull-request creation. Both leave a window in which the
unit looks free on GitHub while work on it exists locally, which is the
collision this feature removes. A scoping-ahead dispatch is a take for the
same reason: a worker is writing for that milestone.

**What a manager shows about milestones it doesn't hold.** Each one, with
its holder, its issue and its last activity, in both the pick's facts and
the status a person reads, with silent ones marked. Considered: hiding them,
which makes "nothing is free" unexplainable; and listing only silent ones,
which hides a teammate's healthy claim that explains why work isn't moving.

**How long counts as silent.** Seven days without any change GitHub stamps on
the issue or on an open pull request that references it. Considered: the
manager's own thirty-minute quiet window for its workers, which would flag a
teammate's ordinary evening; and fourteen days or longer, which lets a dead
claim block a roadmap for weeks. A week covers a normal working rhythm and
naming is free, so erring short is cheap.

**What a session does with a unit it holds when it stops uncleanly.**
Nothing: the assignment stays, and the next session on the same login reads
it as its own. Considered: a release on every exit path, which a crash can't
run anyway and which would free a unit whose half-done work sits on a branch;
and an expiry, which is a silent takeover by another name.

**One reading, the pull-request read kept below it.** The existing
before-dispatch read of referencing pull requests is folded into the single
state read (R2) instead of being replaced. It still catches work someone
pushed without assigning, and a merged pull request that already closed the
unit.

**`contested` is not `own`.** An issue assigned to the session's login and
another account is left alone. Failing toward not working costs a person one
unassignment; guessing costs duplicated work.

## Downstream Artifacts

- Design: `docs/designs/current/DESIGN-assignment-take-release.md` (planned)
