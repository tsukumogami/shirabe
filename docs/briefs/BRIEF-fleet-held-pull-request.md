---
schema: brief/v1
status: Accepted
problem: |
  A contributor who runs several agent fleets under one GitHub login can't
  keep them off each other's work: an issue assigned to the login looks like
  every fleet's own, and the only thing telling their pull requests apart is
  a hidden marker the toolkit writes into pull request bodies.
outcome: |
  The contributor turns on one setting for their login in one workspace, and
  from then on no two of their fleets work the same unit. Each held unit shows
  one open pull request that closes its issue, from the moment it's taken
  until it merges, carrying nothing but what a person would write by hand.
motivating_context: |
  Assignment is becoming the way separate actors on a repository say who
  holds a roadmap or a milestone. That works between different accounts and
  fails for one person running fleets on two or three machines, which is the
  case that collides today.
---

# BRIEF: one held pull request per unit, for several fleets on one login

## Status

Accepted

## Problem Statement

shirabe is moving toward a simple rule for who holds work: every roadmap and
milestone has an issue, and whoever is assigned that issue owns the unit. A
session never starts a unit assigned to a different account. Between
different people, or between a person and a fleet on another account, that
rule is complete. Everyone can read an assignee.

It breaks for one contributor who runs more than one fleet under the same
GitHub login, on different machines or in different workspaces. Every one of
those fleets acts as that login. An issue assigned to the login reads as
"mine" to all of them, so assignment can't stop two of them from starting
the same milestone. And the fleets can't reach each other: they run under
different sessions, often on different hosts, so they can't message to sort
it out.

Today the toolkit tells its own pull requests apart with a hidden marker it
stamps into the pull request body, plus a rendered coordination body with run
and store lines that CI and recovery read back. That has three costs. It puts
tool-specific text on GitHub, where a person reading the repository sees
content that means nothing to them. It ties ownership to text anyone can
copy or edit. And it says nothing about a unit before its first push, which is
exactly the window in which a second fleet can pick the same unit.

The contributor is left choosing between running one fleet per login per
roadmap, or coordinating their fleets by hand, often by filing issues purely
to tell one fleet what the other holds.

## User Outcome

A contributor who runs several fleets on one login turns on one setting, for
their own login in one workspace. From then on, none of their fleets starts a
unit another of their fleets holds. They can see on GitHub which units are
held: each has an open pull request that closes its issue, opened as a draft
the moment a fleet takes the unit, and the same pull request carries the unit
through scoping, building and merge. Nothing on any of those pull requests,
in the title, body or comments, names a tool, a fleet or a run.

The contributor keeps their own hand in. Assigning a milestone to their login
without opening a pull request leaves it free for a fleet to take; opening a
draft pull request that closes an issue by hand keeps every fleet off it.
When two fleets grab the same unit in the same moment, one backs off on its
own and says so. When a fleet loses its local memory of what it opened, it
leaves its earlier pull requests alone and tells the contributor it can't
tell they were its own, rather than guessing.

A contributor who never turns the setting on sees no change at all.

## User Journeys

- **Taking a unit.** A fleet with the setting on picks a free milestone. Before
  any work exists, a draft pull request that closes the milestone's issue is
  open on GitHub. The contributor glancing at the issue sees it's held.
- **A second fleet asking for work.** Another fleet on the same login, on a
  different machine, asks for its next unit. It sees the open pull request it
  didn't open, passes over that milestone, and takes a different one or
  reports that nothing is free.
- **The contributor taking a unit by hand.** The contributor opens a draft pull
  request closing an issue, from the GitHub website. Neither fleet touches
  that unit. Separately, they assign a milestone to their login with no pull
  request; a fleet treats it as free and takes it.
- **A race.** Two fleets take the same free unit within moments and both open
  a pull request. The fleet whose pull request has the higher number closes it
  and picks something else.
- **Delivering a whole milestone.** A fleet scopes, builds and lands a
  milestone. One pull request is open from the start of scoping to the end;
  the contributor never sees a gap in which the unit looked free.
- **A plan across two repositories.** A fleet delivers a plan that lands in two
  repositories. One pull request holds the plan from the start and merges
  after the others.
- **A fleet that lost its record.** A fleet restarts with its earlier local
  state gone. It finds pull requests on its login it has no record of, leaves
  them alone, and says it can't tell whether they were its own.

## Scope Boundary

**In:**

- The opt-in setting, per user and per workspace, and what changes when it is
  on: a claim on an issue assigned to one's own login counts only while a pull
  request closing that issue is open.
- Each fleet's local record of the pull requests it opened, and reading
  ownership from that record alone.
- Opening the held pull request as a draft when a unit is taken, and keeping
  one pull request for the unit's whole life through scoping, building and
  merge, including a plan landed across several repositories.
- Retiring every piece of tool-identifying text the toolkit writes to pull
  requests today, and replacing whatever reads it back (recovery, CI, the
  validator) with something that doesn't need it.
- The race rule (the higher-numbered pull request withdraws) and the
  lost-record behavior (leave it alone and say so).
- Pull requests opened before the change: how a fleet treats them.

**Out:**

- The behavior with the setting off. It stays exactly what assignment alone
  gives; this work changes nothing there.
- How issues for roadmaps and milestones get created, and the take, check and
  release rules by assignment. Those are separate, earlier pieces of work this
  one builds on.
- A roadmap-level held pull request for a manager. It reuses this work's
  record and rule but is a separate piece.
- A GitHub App, a per-fleet GitHub identity, labels, bot comments or any
  marker used as a protocol, and any tracker or web surface.
- Review or approval between fleets, a fleet taking over a claim that has gone
  silent, and a manager handing milestones to people.
- Release, deployment, merge ordering and freezes.
- Plans worked one issue at a time by independent sessions keep a pull
  request per issue; nothing holds such a plan as a whole.

