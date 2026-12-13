---
schema: brief/v1
status: Draft
problem: |
  With the one-login setting on, a unit counts as held only while an open
  pull request closes its issue. A manager driving a roadmap opens no such
  pull request, so a second manager on the same login sees the roadmap as
  free and starts driving it too.
outcome: |
  A manager that takes a roadmap holds one pull request closing the
  roadmap's issue for as long as it drives, and that pull request merges
  last. Other managers on the login leave the roadmap alone, and milestone
  progress keeps reaching the default branch and the issues throughout.
motivating_context: |
  Units of work are moving to plain GitHub ownership: an assigned issue says
  who holds a unit, and with the one-login setting on, an open pull request
  that closes the issue says which of one person's fleets holds it. Workers
  get that pull request at the milestone level. Nothing gives a manager the
  same thing for the roadmap it drives.
---

# BRIEF: a manager holds its roadmap through one pull request

## Status

Draft

## Problem Statement

A manager is a shirabe coordinator session driving a roadmap: it picks
milestones, sends workers to them, checks what they ship and records each
milestone's verdict on the roadmap. Ownership of the units it works on is moving to plain GitHub
objects. Each roadmap and each milestone has an issue, whoever is assigned
the issue holds the unit, and a contributor who runs several fleets under
one login turns on a setting under which a claim counts only while a pull
request that closes the issue is open. Each fleet knows its own pull
requests from a local record.

Milestones get that pull request from the worker that takes them. The
roadmap doesn't. A manager assigned to a roadmap's issue opens nothing that
closes it, so with the setting on the roadmap reads as free to every other
fleet on the login. A second manager on another machine, asked to drive the
same roadmap, has no way to see that one already is: today a manager
finds a competing run only among the koto sessions on its own host. Two
managers then pick, dispatch and record verdicts against one roadmap, and
the person running them finds out from the collisions.

The pull requests a manager does open today don't fill the gap. Each
roadmap edit (a milestone's verdict, a reopen) is its own short-lived pull
request that merges as soon as it's reviewed, and none of them closes the
roadmap's issue. The one pull request in the toolkit that is opened first
and merges after everything else, the coordination pull request of a plan
delivered across several pull requests, lives at plan scope and knows
nothing about a roadmap.

A held pull request can't simply hold back the roadmap's progress either.
Readers of the roadmap on the default branch, and of the milestone issues,
need to see milestones finish as they finish, not all at once when the
manager's work ends.

## User Outcome

A contributor with the setting on has a manager take a roadmap. From that
moment a draft pull request that closes the roadmap's issue is open, and it
stays open for as long as that manager drives the roadmap. It reads like
something a person would write: nothing in its title, body, branch or
commits names a tool, a fleet or a run.

When the contributor asks a second manager on the same login to drive that
roadmap, it declines and points at the open pull request. Meanwhile
milestones land as they always have: each checked verdict reaches the
default branch on its own, and the milestone issues show the same progress,
while the manager's pull request sits open and mergeable beside them. When
the last milestone closes, that pull request merges and the roadmap's issue
closes with it.

If the manager hands the roadmap back cleanly, its pull request is closed
and the roadmap's issue unassigned, and another manager can take the
roadmap from where the default branch and the issues say it stands. If a
step fails along the way (GitHub can't be read, the pull request was
closed by hand, the record that says which pull requests are the fleet's
own is gone), the manager stops short of guessing and says what to do next.

With the setting off, nothing changes: assignment alone decides who drives
a roadmap.

## User Journeys

- **Taking a roadmap.** A contributor starts a manager on a roadmap whose
  issue is free. Before the manager dispatches anything, the roadmap's issue
  is assigned to the contributor's login and a draft pull request closing it
  is open.
- **A second manager.** The contributor, on another machine with the same
  login, starts a manager on the same roadmap. It declines, names the open
  pull request, and drives nothing.
- **Progress while held.** Two milestones finish and their verdicts are
  checked. A reviewer reads the roadmap on the default branch and the two
  milestone issues and sees both finished, while the manager's pull request
  is still open and can be merged.
- **The roadmap finishes.** The last milestone's verdict lands. The manager's
  pull request merges, and the roadmap's issue closes.
- **Handing back.** The contributor has a manager hand a roadmap back. Its
  pull request is closed and the roadmap's issue unassigned; another manager
  then takes the roadmap and picks up from the milestones' state on GitHub.
- **A manager that lost its record.** A manager restarts on a host where its
  earlier record is gone. It finds a pull request closing the roadmap's issue
  that it can't prove is its own, leaves it alone, and says so.

## Scope Boundary

**In:**

- Opening the roadmap's held pull request when a manager takes a roadmap
  with the setting on, and what that pull request contains from opening to
  merge.
- Declining a roadmap whose issue is held by a pull request the fleet didn't
  open, and saying which pull request holds it.
- How the held pull request and the roadmap edits that record each
  milestone's verdict coexist, so progress keeps reaching the default branch.
- Keeping the held pull request mergeable over a roadmap that runs for weeks.
- Merging it last, once every milestone is finished, so the roadmap's issue
  closes.
- A clean hand-back: closing the pull request and unassigning the roadmap's
  issue, and what the next manager starts from.
- A documented way forward for every refusal and every tool failure these
  steps can hit.

**Out:**

- The setting itself, the fleet's record, the reading rule, the race rule and
  the early pull request's opener, which the per-unit held pull request work
  settles; this work reuses them at roadmap level.
- Creating the roadmap's and milestones' issues, and taking or releasing a
  unit by assignment; earlier work settles those.
- Behaviour with the setting off.
- Review or approval between fleets, taking over a claim that went silent,
  and a manager handing milestones to people.
- Release, deployment, merge ordering across roadmaps, and freezes.
- Any GitHub App, per-fleet identity, label scheme, bot comment or marker
  used as a protocol, and any tracker or web surface.

## Open Questions

- What the held pull request contains before the roadmap is finished, given
  GitHub needs a commit to open one.
- How it is kept mergeable while verdict edits land on the default branch
  for weeks.
- What the next manager inherits from the one before, both after a clean
  hand-back and after a successor takes over inside the same fleet.
