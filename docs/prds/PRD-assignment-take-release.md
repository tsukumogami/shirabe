---
schema: prd/v1
status: Draft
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
upstream: docs/briefs/BRIEF-assignment-take-release.md
---

# PRD: Taking and releasing a unit by assignment

## Status

Draft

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
- As a maintainer whose session crashed, I want the next session on my
  account to pick up where it left off, so that a crash never strands a unit
  behind an assignment nobody will release.

## Requirements

### Functional

**R1. Reading an assignment.** A unit's issue is read as one of four states
against the session's own GitHub login: `own` (assigned to that login and no
one else), `free` (no assignee), `held` (assigned to one or more other
accounts and not to that login), or `contested` (assigned to that login and
to another account). Every skill in this PRD uses the same reading.

**R2. The pull-request read stays, below the assignee.** When the issue is
unassigned, a merged pull request that closes it reads as `done`, and an open
one that closes it, authored by another account, reads as `held` by that
pull request's author. An assignee always decides first. Today's
before-dispatch timeline read becomes part of this one reading, so a manager
makes one check, not two.

**R3. Never start a unit held elsewhere.** No skill starts, dispatches,
scopes ahead or resumes work on a unit that reads `held` or `contested`. This
holds however long the unit has sat with nothing on it.

**R4. A decline names the holder.** A session asked to work an issue that
reads `held` or `contested` declines before it opens a branch, writes a file,
dispatches a worker or changes anything on GitHub. Its message names each
assignee (or the author of the pull request that holds it) and the way
forward: the holder unassigns, or a person reassigns the issue.

**R5. Taking assigns, before work starts.** A session that takes a `free`
unit assigns its issue to its own login before any branch, file, dispatch or
pull request exists for that unit. A unit already `own` is taken without a
write.

**R6. A take is confirmed by reading it back.** After assigning, the session
reads the issue again. If its login is missing (GitHub drops an assignee who
lacks access to the repository), the take fails with the reason and the way
forward. If another account appears beside it, the session removes its own
assignment and declines as in R4, so two takers that race both back off
rather than both proceed.

**R7. Who takes what.** A manager taking a roadmap assigns the roadmap's
issue. A manager dispatching a worker to a milestone, for execution or for
scoping ahead, assigns the milestone's issue; the worker runs under the same
login, so the assignment names the account the work runs under. `/work-on`
handed an issue directly takes that issue. `/execute` running a plan checks
each issue before its work starts and assigns none of them: the milestone the
plan delivers is already held by whoever runs it.

**R8. Clean hand-back unassigns.** A session that hands a unit back through
its normal ending removes its own assignment: a manager that stops driving a
roadmap without closing it, a manager that retires a milestone's dispatch
with the milestone's work not landed, and a `/work-on` run that ends before
any pull request exists for its issue. A hand-back removes only the
session's own login, never another account's.

**R9. A unit that lands keeps its assignment.** When a milestone's work
lands or a roadmap closes, the assignment is left as it is; the closed issue
records who held it.

**R10. Unclean stops leave the assignment.** A session that stops without
reaching its normal ending (a crash, a lost machine, a worker that reports it
can't continue) leaves the assignment in place. The next session on the same
login reads the unit as `own` and carries on with it; a manager's reconcile
reports each such unit with no live worker as its own to redispatch. Nothing
releases another account's unit after it stops.

**R11. What a manager shows about units it doesn't hold.** A manager's pick
and its status list each milestone of its roadmap that reads `held` or
`contested`, with the holder, the issue, and how long since the last
activity. The pick never chooses one. When every remaining milestone is held
elsewhere, done or blocked, the manager reports that nothing is free rather
than waiting silently.

**R12. Silence.** A unit that reads `held` and has had no activity for seven
days is named as silent in the manager's status. Activity is any change
GitHub stamps on the issue (its update time) or on an open pull request that
references it. Naming a unit silent writes nothing: no assignment, comment,
label or dispatch. A person decides whether to unassign it.

**R13. A roadmap held elsewhere.** A manager asked to drive a roadmap whose
issue reads `held` or `contested` declines at start as R4 says and dispatches
nothing.

**R14. Nothing on GitHub names the tool.** The only things this feature
writes to GitHub are assignees. It writes no comment, label, title, body text
or marker, and nothing it writes names a tool, a set of sessions or a run.

### Non-functional

**R15. Deterministic on the happy path.** Reading the login, reading an
issue's state, assigning, reading back and unassigning each run as a script
that needs no agent judgement when everything works, with documented output
lines and exit codes.

**R16. Every refusal and failure has a way forward.** Each decline and each
GitHub failure (no network, rate limit, missing permission, unreadable
login) prints what failed and the command or person action that continues the
work. A failed read is never treated as `free`: the unit is left alone and
the session says so.

**R17. Narrow changes to shared files.** The manager's pick facts, its
workflow template and its roadmap status script, and `/work-on`'s pickup and
pull-request steps, are changed by neighbouring work too. This feature adds
fields and calls to them and restructures none.

**R18. Room for a later rule.** A later change lets one person's several
sets of sessions on one login tell their claims apart through pull requests,
behind a per-user setting. This feature neither reads that setting nor needs
it, and the place where an `own` reading is decided is one function the later
change can refine. With that setting off, behaviour is exactly this PRD's.

## Acceptance Criteria

- [ ] A manager started on a roadmap with an unassigned issue assigns that
  issue to its login before its first pick; dispatching one milestone leaves
  that milestone's issue assigned to the same login before the worker starts.
  Both issues show one assignee on GitHub.
- [ ] With a milestone assigned by hand to a second account, the manager's
  pick never chooses it, at any age, and its status lists it with that
  account as holder.
- [ ] With every unfinished milestone held by a second account, the
  manager's pick reports that nothing is free.
- [ ] `/work-on <issue>` on an issue assigned to a different account exits
  without creating a branch, a session or a commit and without any GitHub
  write, and its output names the assignee and the way forward.
- [ ] `/work-on <issue>` on an unassigned issue assigns it to the session's
  login before the branch is created.
- [ ] A take whose read-back shows a second assignee removes the session's
  own assignment and declines; a take whose read-back lacks the session's
  login fails with the permission reason and way forward.
- [ ] A manager that stops a roadmap cleanly leaves the roadmap's issue
  unassigned; a second manager on the same or another login can then take
  it.
- [ ] A `/work-on` run that ends before opening a pull request leaves its
  issue unassigned; a later `/work-on` on the issue takes it.
- [ ] A milestone assigned to a second account whose issue and referencing
  pull requests have not changed in seven days appears as silent in the
  manager's status, and the issue's assignees, comments and labels are
  unchanged afterwards.
- [ ] A unit with no activity for six days is listed as held, not silent.
- [ ] After a manager is killed mid-run, a new manager on the same login reads
  the roadmap and its dispatched milestones as its own and reports milestones
  with no live worker for redispatch.
- [ ] A manager asked to drive a roadmap whose issue is assigned to a second
  account stops at start, names the assignee, and dispatches nothing.
- [ ] An unassigned milestone with an open pull request that closes it,
  authored by a second account, is listed as held by that account and never
  picked.
- [ ] With GitHub unreachable, every check reports the failure and a way
  forward, and no unit is started.
- [ ] Every issue the feature touched has no comment, label or body change
  made by it.
- [ ] Each new script's refusals and failures are covered by a test that
  checks the printed way forward.

## Out of Scope

- Telling several sets of sessions on one login apart. Assignment can't do
  it; a later change adds a pull-request-held claim behind a per-user
  setting (R18 leaves room for it).
- Taking over a silent claim. The manager reports it; a person releases it.
- A manager assigning milestones to people, and review or approval between
  sets of sessions.
- Creating roadmap and milestone issues, which earlier work does.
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
  then reads `free` again and the next pick takes it.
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

- Design: `docs/designs/DESIGN-assignment-take-release.md` (planned)
