---
schema: prd/v1
status: Done
problem: |
  A contributor who runs several agent fleets under one GitHub login can't keep
  them off each other's work once ownership is read from issue assignment: an
  issue assigned to the login reads as every fleet's own. The toolkit tells its
  own pull requests apart today with a hidden run marker and a rendered
  coordination body, which puts tool content on GitHub, reads ownership from
  text anyone can edit, and says nothing about a unit before its first push.
goals: |
  One opt-in setting, per user and per workspace, under which no two fleets on
  one login work the same unit. A held unit shows one open pull request that
  closes its issue from the moment it's taken until it merges. Each fleet knows
  its own pull requests from a local record, and nothing the toolkit writes to
  GitHub names a tool, a fleet or a run. With the setting off, behavior is what
  assignment alone gives.
absorbed:
  - docs/briefs/BRIEF-fleet-held-pull-request.md
---

# PRD: one held pull request per unit, for several fleets on one login

## Status

Done

Absorbed [BRIEF-fleet-held-pull-request](docs/briefs/BRIEF-fleet-held-pull-request.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because assignment, which is becoming the way separate
actors say who holds a roadmap or a milestone, can't tell one person's fleets
apart when they all act as one GitHub login, and the toolkit's own way of
telling its pull requests apart writes tool content to GitHub and says nothing
before a first push. This document's Problem Statement states that in full.

The outcome it asked for is one setting, for one login in one workspace, after
which no two of that person's fleets work the same unit, each held unit shows
one plain pull request closing its issue for its whole life, and the person can
still take or hold a unit by hand. Those are this document's Goals, and the
journeys it walked (taking a unit, a second fleet asking for work, a person
acting by hand, a race, a whole milestone, a plan across two repositories, a
fleet that lost its record) are its User Stories.

Its boundary kept the setting-off behavior, the earlier issue and assignment
work, a manager's roadmap-level pull request, any GitHub identity or marker,
review between fleets, takeover of silent claims, and release and merge
ordering out. Those are this document's Out of Scope.

## Problem Statement

shirabe is adopting a plain rule for who holds work: every roadmap and every
milestone has a GitHub issue, and whoever is assigned that issue owns the unit.
A session never starts a unit assigned to a different account. Between
different people, or a person and a fleet on another account, that rule is
complete.

It isn't complete for one contributor running several fleets under one login.
A fleet here is a coordinating session and the sessions it dispatches, or a
single session working on its own; fleets of one contributor often run on
different machines and can't message each other. Every one of them acts as the
same login, so an issue assigned to that login reads as "mine" to all of them,
and two can start the same milestone.

The toolkit's current way of telling its own pull requests apart doesn't help
and has its own cost. `/execute` stamps a hidden run marker into each pull
request body and reads it back to decide ownership. A coordinated plan's
coordination pull request carries a rendered body with a fixed declaration,
`store=` and `run=` lines, a PR index and a merge-order block, which CI, the
validator and a recovering run all read back. Scoping pull requests can carry
record lines too. All of that is tool content on GitHub that means nothing to a
person, ownership read from text anyone can copy, and nothing at all about a
unit before its first push, which is the window in which a second fleet picks
the same unit.

So the contributor runs one fleet per login per roadmap, or coordinates their
fleets by hand.

## Goals

- A contributor turns on one setting, for their own login in one workspace,
  and from then on none of their fleets starts a unit another of them holds.
- Anyone looking at GitHub can tell which units are held: each has an open pull
  request closing its issue, opened as a draft when the unit is taken and kept
  through scoping, building and merge.
- The contributor keeps their own hand in: a unit they assign to their login
  with no pull request is free to take, and a draft pull request they open by
  hand keeps every fleet off the unit.
- A fleet that can't tell whether a pull request is its own leaves it alone and
  says so; nothing is ever taken by guessing.
- Pull requests carry only what a person would write by hand.
- A contributor who never turns the setting on sees no change in behavior.

## User Stories

- As a contributor with the setting on, when one of my fleets takes a
  milestone, I want a draft pull request closing the milestone's issue to exist
  before any work is pushed, so that the unit is visibly held from the first
  moment.
- As a contributor running a second fleet on the same login on another
  machine, when it asks for its next unit I want it to pass over a milestone
  held by my first fleet and take another, or tell me nothing is free, so that
  the two never duplicate work.
- As a contributor, when I assign a milestone to my own login without opening
  a pull request, I want a fleet to treat it as free, and when I open a draft
  pull request closing an issue by hand, I want every fleet to leave that issue
  alone, so that I can steer my fleets from the GitHub website.
- As a contributor whose two fleets grab the same free unit within moments, I
  want the fleet whose pull request has the higher number to close it and pick
  something else, so that exactly one keeps the unit without my stepping in.
- As a contributor whose fleet takes a milestone, I want one draft pull
  request in the roadmap's repository holding it from the take to its done
  edit, so that the milestone never looks free in between and its work lands
  in the repositories it belongs to.
- As a contributor delivering a plan that lands in two repositories, I want one
  pull request holding the plan from the start, merging after the others.
- As a contributor whose fleet restarted with its earlier local state gone, I
  want it to leave pull requests it can't prove are its own alone and tell me
  it can't tell, so that it never closes or rewrites another fleet's work.
- As a reviewer reading any pull request the fleets opened, I want the raw
  body to carry no hidden comment or text naming a tool, a fleet or a run.
- As a contributor who never turns the setting on, I want taking and releasing
  units to work exactly as they do with assignment alone, so that the setting
  costs me nothing.
- As a maintainer of a repository that calls shirabe's reusable CI workflows,
  I want my checks to keep passing while the pull request format changes, so
  that I don't have to coordinate my merges with shirabe's.

## Requirements

Terms used below. A **fleet** is one coordinating session and every session it
dispatches, or one session working on its own; its sessions may run on
different machines. A **closing pull request** of an issue is an open pull
request, draft or ready, that targets its repository's default branch and that
GitHub links to the issue as closing it. **Taking** a unit is the step at
which a session commits to working it; **releasing** is handing it back
without finishing.

### The setting

- **R1.** There is one opt-in setting that turns the held-pull-request rule on.
  It is set per user and per workspace: it applies to every fleet that user
  runs in that workspace, on any of their machines, and to nobody else. The
  shared workspace configuration that every contributor's hosts apply does not
  hold it. The first release reads it from the session's environment, which a
  contributor sets locally per clone; carrying a personal overlay value into
  every clone and machine needs the workspace configuration to declare the
  key, and lands after it. The setting is off by default, and most setups
  never need it. The documentation tells a contributor to turn it on only
  when two or more fleets share one GitHub login and can't message each other
  directly, for example fleets under different Claude accounts or on machines
  that can't reach each other.
- **R2.** The accepted values are `on` and `off`. Unset or empty means `off`.
  Any other value stops the step that reads it, with a message naming the
  accepted values and where the setting is declared; it is never read as on or
  off by guessing.
- **R3.** With the setting off, taking, checking and releasing a unit behave
  exactly as assignment alone gives, and no pull request is opened when a unit
  is taken. Ownership of a pull request the toolkit opened comes from the
  fleet's record, falling back to the pull request's author login and branch
  as it does today.

### The reading rule (setting on)

- **R4.** An issue is held by this fleet when one of its closing pull requests
  is listed as held in this fleet's record.
- **R5.** An issue is held by someone else when it has a closing pull request
  that isn't in this fleet's record, whoever authored it and whether or not the
  issue is assigned. The fleet doesn't start, edit, close or comment on that
  issue or that pull request.
- **R6.** An issue with no closing pull request is free when it is unassigned or
  assigned to the fleet's own login, except that an unassigned milestone reads
  through its roadmap as R24 says. An issue assigned to a different account
  is never taken, whatever its pull requests show.
- **R7.** When a closing pull request authored by the fleet's own login isn't in
  the fleet's record, the fleet reports it as a pull request it can't tell is
  its own, naming its repository and number, and treats the issue as R5 says.
- **R24.** Holding a roadmap holds every milestone in it that has no claim of
  its own. A milestone issue with no assignee and no open closing pull request
  that holds (a fork's or another owner's holds nothing, as at issue level)
  takes the claim of its roadmap's issue, read with the same exclusions: when an
  open pull request closing the roadmap's issue is in this fleet's record, the
  milestone reads as held by this fleet; otherwise, when the roadmap's issue has
  an open closing pull request that holds and isn't in this fleet's record, the
  milestone reads as held by someone else, as R5 says; when it has none, the
  milestone reads as R6 says. The roadmap's issue is the milestone issue's
  parent: a milestone's issue is a GitHub sub-issue of the roadmap's issue, in
  the same repository. A milestone whose issue has no parent, or a parent in
  another repository, reads by its own issue alone, and so does a milestone
  with an assignee or its own open closing pull request, such as one delegated
  to a worker. This is a reading rule only: it writes nothing to GitHub, and
  the roadmap's held pull request itself is the later roadmap-level work's.
- **R25.** A milestone is held in the repository that holds its roadmap; R24
  is how it reads before it is taken. With
  the setting on, taking a milestone opens a draft pull request in that
  repository that closes the milestone's issue, even when the fleet works from
  another repository's checkout. Until the milestone ends the pull request
  changes nothing outside that milestone's section of the roadmap document; at
  the end it carries the milestone's done edit, and merges then. The work for
  the milestone lands in its own pull requests in the work repositories, a
  different unit: none of them closes or names the milestone's issue, and a
  plan's coordination pull request there holds that plan's own implementation
  issues.

### Taking and releasing a unit (setting on)

- **R8.** Taking a unit opens a draft pull request that closes the unit's issue
  before any of the unit's work is pushed, and writes it to the fleet's record
  as held before the fleet acts on the claim.
  A branch left on origin by an earlier hold, closed at a hand-back or a lost
  race, doesn't stop the next take, by the same fleet or another. A branch
  that carries changes, or that an open pull request uses, is never written
  to, deleted or forced; when a person has to step in, the message says
  exactly what to do.
- **R9.** The fleet reads the issue's closing pull requests again right after
  opening its own, and once more before it pushes the unit's first work. If
  either read shows another closing pull request with a lower number, the
  fleet closes its own, marks it withdrawn in its record, reports which pull
  request it yielded to, and doesn't work that issue. The lower number keeps
  the unit. The issue's assignment stays when the fleet that keeps the unit
  works under the same login, since removing it would unassign that fleet too;
  a fleet that yields to another account removes its own login.
- **R10.** The early pull request carries only ordinary content: a title taken
  from the unit's issue title, a body saying it closes that issue and that the
  description is written when there is work to show, and a branch whose only
  commit beyond the default branch is one empty commit. Whatever later rewrites
  that body, the line closing the issue stays until the pull request merges or
  is released: without it the unit would read as free.
- **R11.** Releasing a unit closes its held pull request without merging and
  marks it released in the record. A held pull request that merges is marked
  merged. Neither stays held.

### One pull request for a unit's life

- **R12.** A unit delivered from scoping to merge, or a plan executed as a
  whole, holds one pull request for its whole life. The scoping documents and,
  for a plan landing in one pull request, the implementation land on it. It
  turns from draft to ready when the work is done, as today. Going from
  scoping to execution doesn't change whose unit it is: one command that does
  both stays on the pull request by itself, and someone who starts the second
  step by hand is given the command that does. A milestone is held as R25 says.
- **R13.** A plan landing in several repositories holds one pull request,
  opened when the unit is taken, that closes the unit's issue and merges after
  every other pull request of the plan. The plan's other pull requests don't
  close the unit's issue. This held pull request is the plan's coordination
  pull request; no second one is opened beside it.
- **R14.** A plan worked one issue at a time by independent sessions keeps one
  pull request per issue, each held by the session working that issue; nothing
  holds the plan as a whole. Delivering or executing a whole plan never takes
  that shape.

### Nothing of the toolkit's on GitHub

- **R15.** Nothing the toolkit writes to an issue or pull request title, body or
  comment names a tool, a fleet, a run or a session. In particular none of
  these appears: an HTML comment; the words shirabe, koto or niwa; a run,
  session or fleet identifier; a `store=`, `run=`, `topic=`, `exit=`,
  `intent=` or `mode=` line; the coordination declaration; a PR index; a
  merge-order block. This holds with the setting off too.
- **R16.** Every reader of that content today gets what it needs from the
  fleet's record or from live GitHub state instead: the ownership lookup, a
  recovering coordinated run, the coordination merge-last check in the
  reusable CI workflow, the validator's coordination-body and merge-gate
  checks, and the scoping publish step's body rewrite.

### The fleet's record

- **R17.** Each fleet keeps a record of the pull requests it opened. The toolkit
  keeps it outside GitHub and never writes it there. For each pull request it
  holds the repository, the number, the issue it closes, the branch, and a
  state of held, withdrawn, released or merged. Every session of the fleet, on
  any machine the fleet runs on, reads the same record, and the session that
  opens, withdraws, releases or merges a held pull request writes it.
- **R18.** With the setting on, a pull request missing from the record is never
  treated as the fleet's own, and ownership is never rebuilt from anything on
  GitHub: such a pull request falls under R5, and under R7 when the fleet's
  own login authored it.
- **R19.** A pull request opened before this change is the fleet's own only when
  the run that opened it still holds the run identity it kept before the
  change; that run adopts the pull request into the record once and reads it
  from there afterwards. The toolkit removes old tool content from a body it
  owns the next time it rewrites that body. Every other pre-change pull request
  falls under R18.
- **R20.** The record and the reading rule are keyed by issue, not by the kind of
  unit, so a later roadmap-level held pull request can use both unchanged.

### Working without a person

- **R21.** Each check and step this adds (reading the setting, reading or setting
  an assignee, finding, opening, closing or recording a pull request, reading
  the record) is one script with documented exit codes. On success it prints
  `key=value` lines the caller acts on without interpreting prose. Every
  non-zero exit prints a `next=` line naming the command to run or the person's
  action to take.
- **R22.** A change to what shirabe's reusable CI workflows read lands in two
  stages. First the writers stop producing the old content while every reader
  still accepts it and does nothing when it's absent. Only once no open pull
  request written in the old shape remains do the readers that needed it go.
  No repository calling the workflows at `@main` fails a check at either stage.
- **R23.** An issue held under R5 that shows no activity for the silence period
  the assignment rule sets is reported to a person and never taken.

## Acceptance Criteria

The setting:

- [ ] With the setting unset, empty or `off`, the setting-reading script prints
  `held=off`; with `on`, `held=on`; with any other value it exits non-zero
  and its `next=` line names `on`, `off` and where the setting is declared.
- [ ] The setting is declared in a per-user, per-workspace configuration layer
  and not in the shared workspace configuration; setting it for one workspace
  leaves another workspace of the same user reading `held=off`.
- [ ] With the setting off, taking a unit opens no pull request, and every
  existing test of taking, checking and releasing by assignment passes
  unchanged.

The reading rule and taking:

- [ ] With the setting on, a fleet that takes a free milestone leaves a draft
  pull request closing the milestone's issue before any commit of the
  milestone's work is pushed; the branch's only commit beyond the default
  branch is empty, the title is the issue's title, and the pull request is
  in the fleet's record as held.
- [ ] With one fleet holding a milestone, a second fleet on the same login with
  its own record, asked for its next unit, picks a different milestone or
  reports that nothing is free, and names the held milestone's pull request as
  one it can't tell is its own.
- [ ] A roadmap or milestone handed back by one fleet is taken by a second
  fleet with an empty record, with no branch deleted by hand; when two fleets
  take it at once, one holds it and the other yields.
- [ ] A milestone assigned to the login by hand with no closing pull request is
  taken by a fleet asked for work, which opens its held pull request before
  the worker starts, so a second fleet of the login reads it as held; so is an unassigned one whose roadmap's issue
  has no open closing pull request.
- [ ] A worker a fleet dispatches for a milestone whose held pull request the
  fleet already opened, through `/scope`, `/deliver` or `/work-on`, pushes its
  work to that pull request and opens no pull request of its own.
- [ ] A milestone assigned to a different account is not taken, with or without
  a closing pull request.
- [ ] With a pull request closing a roadmap's issue held in one fleet's record,
  an unassigned milestone of that roadmap with no closing pull request of its
  own reads as held by that fleet and as held elsewhere by a second fleet on
  the same login, which doesn't take it. A milestone of the same roadmap
  assigned to a worker with its own open closing pull request reads by that
  pull request alone. No GitHub write happens in either read.
- [ ] A draft pull request opened by hand that closes an issue keeps both fleets
  off that issue: neither starts, edits, closes nor comments on it.
- [ ] Given two fleets that have each opened a pull request closing one issue
  (numbers 10 and 11 in a test fixture), the fleet holding 11 closes it, marks
  it withdrawn in its record and reports 10; pull request 10 stays open.
- [ ] Releasing a held unit closes its pull request unmerged and marks it
  released; a merged held pull request is marked merged.
- [ ] A held issue whose closing pull request shows no activity for the silence
  period is reported and not taken.

One pull request for a unit's life:

- [ ] A milestone taken with the setting on has exactly one closing pull
  request, in the roadmap's repository and the same number each time, when its
  issue is read after the take, after the first push of the milestone's work in
  a work repository, and just before the done edit merges; that pull request's
  diff touches only the milestone's section, the done edit is a commit on it,
  and no pull request in a work repository closes or names the milestone's
  issue.
- [ ] A plan landing in two repositories has one held pull request from the
  moment it's taken: it closes the unit's issue, it is the only open pull
  request of the run in its repository at setup, the plan's other pull
  requests don't close the issue, and it merges after both.
- [ ] After every step that rewrites a held pull request's body, up to the
  merge, the body still closes the unit's issue and another fleet still reads
  the unit as held.
- [ ] A plan worked by independent sessions has one pull request per issue and
  none closing the plan's own issue.

Nothing on GitHub, and the record:

- [ ] For every pull request and issue the fleets wrote in these tests, the raw
  title, body and comments contain none of the items R15 lists.
- [ ] Each reader R16 lists passes its tests with pull request bodies that carry
  none of the items R15 lists.
- [ ] A record entry holds the repository, number, issue, branch and state, and a
  session on a second machine of the same fleet reads the entry a session on
  the first machine wrote.
- [ ] A fleet started with no record, asked for work, leaves every closing pull
  request it finds alone, and reports each one its login authored as one it
  can't tell is its own.
- [ ] A run that started before the change and still holds its run identity
  finishes on its own pull request without opening a second one, and the body
  it last writes carries none of the items R15 lists.

Working without a person:

- [ ] Each new script, run against a stubbed `gh` that fails each read and each
  write it makes, exits non-zero and prints a `next=` line.
- [ ] A repository calling shirabe's reusable CI workflows at `@main` passes its
  checks on an open pull request in the old shape and on one in the new shape,
  with the workflows as they stand after the first stage and after the second.

## Out of Scope

- Behavior with the setting off beyond keeping tool content off GitHub. It
  stays what assignment alone gives.
- Creating issues for roadmaps and milestones, and taking, checking and
  releasing units by assignment. Those are earlier pieces of work this one
  builds on.
- A roadmap-level held pull request for a manager. It reuses this work's record
  and reading rule, and comes later.
- A GitHub App, a per-fleet GitHub identity, labels, bot comments or any marker
  used as a protocol, and any tracker or web surface.
- Review or approval between fleets, a fleet taking over a silent claim, and a
  manager handing milestones to people.
- Release, deployment, merge ordering across units, and freezes.
- Publishing a milestone to a work repository. A published milestone is held
  by the pull request that does its work, as any issue there is.

## Known Limitations

- GitHub links a closing pull request to its issue only when the pull request
  targets the default branch, so every held pull request does.
- A pull request in a private repository closing an issue in a public one is
  invisible to readers without access to the private repository. Such a unit
  looks free to them.
- GitHub's linked-pull-request view can lag a freshly opened pull request. The
  second read in R9, before the first work push, and the lower-number rule
  settle any double take this lets through.
- Branch names aren't in R14's list. The design covers them separately: the
  toolkit names a branch from the work and never pushes a session name.
- A fleet that loses its record leaves its own earlier pull requests alone until
  a person closes them or adopts them by hand.

## Decisions and Trade-offs

- **The setting lives in the contributor's personal workspace configuration.**
  It has to follow one user across their machines in one workspace and apply to
  nobody else. A host-level file applies to every workspace on that host; the
  shared workspace configuration applies to every contributor; a repository
  header applies to every contributor of that repository. The design names the
  exact key and each repository that changes.
- **The record is per fleet, not per host or per run.** A fleet can span
  machines and outlives any one run, so a per-host file splits it and a per-run
  key forgets what an earlier run of the same fleet opened. The design decides
  where it lives.
- **No tool content on GitHub holds with the setting off.** Keeping two body
  shapes would leave the old readers in place for most runs. Ownership with the
  setting off comes from the record, falling back to login and branch as
  today; only with the setting on does a missing record entry mean "not
  ours".
- **Lower number keeps the unit.** GitHub numbers pull requests in order, so
  exactly one of any pair wins without the fleets talking to each other.
- **Merge order across units stays out.** The plan's own held pull request
  merging after its other pull requests is kept, because it is what holding the
  plan means; ordering between units is not.
- **Assumptions about the earlier work.** This PRD assumes each roadmap and
  milestone has an issue whose number the taking session can read, that taking
  a unit assigns its issue to the taker's login, that a unit assigned to a
  different account is never started, and that releasing unassigns. The design
  names each assumption so it can be checked when that work settles.
