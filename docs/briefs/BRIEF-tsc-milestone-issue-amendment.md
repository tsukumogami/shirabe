---
schema: brief/v1
status: Accepted
problem: |
  A roadmap's milestone issues end up spread across repositories, picked one
  milestone at a time, so the roadmap issue on GitHub doesn't show all of
  its milestones, a pull request in another repository closes a milestone
  it doesn't own, and the roadmap's author is asked where work lands.
outcome: |
  A maintainer opens a roadmap's issue and finds every milestone beneath it
  in the same repository, a milestone closes only when the roadmap's own
  repository records it done, and the author is never asked where work
  will land.
---

# BRIEF: Milestone issues live with their roadmap

## Status

Accepted

## Problem Statement

shirabe gives every milestone of an Active roadmap a GitHub issue, and the
roadmap itself has one. Today each milestone issue is opened in whichever
repository that milestone's work is expected to land in. The author names
that repository per milestone while writing the roadmap. A milestone from a
private roadmap can be published into a public repository, as long as its
text passes a public-content check. And a milestone issue is linked beneath
the roadmap issue only when the two repositories have the same visibility.

That spreads one roadmap across several places. Someone following it from
GitHub opens the roadmap issue and sees only the milestones that happened
to land in a repository of the same visibility; the rest sit elsewhere with
no link back. The author has to guess, before any work starts, which
repository each milestone's work will land in, and that guess becomes
permanent the moment the issue is created. A worker's pull request in a
work repository is told to close the milestone issue, so a milestone is
marked done by a change that only covers part of it, in a repository that
doesn't hold the roadmap that defines what done means.

The private-to-public route adds a second copy of a milestone's text that
has to be kept clean by a check, and it's the only place where an issue
can be more visible than the roadmap it belongs to.

## User Outcome

A maintainer who follows a roadmap on GitHub opens its issue and sees every
milestone listed beneath it, each one in the roadmap's own repository, no
matter where the work behind it ends up. Nothing about a milestone's
progress is hidden in a repository the reader didn't know to look in.

The roadmap author writes milestones and nothing else: no question about
where the work will land, no per-milestone repository to pick. Work still
lands wherever it needs to, through the implementation issues planning
files in the work repositories. Those issues and their pull requests
don't close the milestone. The milestone closes when a pull request in the
roadmap's repository records it done, so the roadmap stays the one place
that decides whether a milestone is finished.

An issue is never more visible than the roadmap it belongs to, and running
the issue sync again leaves things as they were.

## User Journeys

### A maintainer follows a roadmap from GitHub

A maintainer who doesn't run shirabe wants to know how far a roadmap has
come. They open the roadmap's issue and find every unfinished milestone as
a sub-issue in the same repository, including milestones whose work lands
in three other repositories. They don't have to search other repositories
to find the rest.

### An author activates a roadmap whose work spans repositories

An author finishes a roadmap whose milestones will be built in other
repositories and activates it. They aren't asked where any milestone's work
lands. Every milestone issue appears in the roadmap's repository, linked
beneath the roadmap issue, whether the repository is public or private.

### A coordinator hands a milestone to a worker in another repository

A coordinator dispatches a worker to build a milestone whose code lives in
a different repository. The worker's pull request carries its own
implementation issue and doesn't mention the milestone issue, so merging it
doesn't close the milestone. The milestone issue closes later, when a pull
request in the roadmap's repository records the milestone as done.

### An owner re-runs the issue sync

An owner whose roadmap already has its milestone issues runs the sync
again, after an edit or a failed run. It finds the issues and links that
exist and creates no second issue for any milestone and no second link
beneath the roadmap issue.

## Scope Boundary

**In scope:**

- Opening every milestone issue in the roadmap's own repository, beneath
  the roadmap issue, for public and private roadmaps alike.
- Removing the author's per-milestone choice of where an issue is opened,
  and every question the roadmap workflow asks about where work lands.
- Removing the route that publishes a private roadmap's milestone into a
  public repository, and the rule that links a milestone only when the two
  repositories' visibilities match.
- Stopping work pull requests in other repositories from closing or naming
  a milestone issue; a pull request in the roadmap repository closes it.
- Keeping the sync safe to run again: no duplicate issues, no duplicate
  links.
- Bringing the existing requirements and design for milestone issues, and
  the tests that pin the old placement, in line with the new placement in
  the same change.

**Out of scope:**

- Holding a milestone open through a draft pull request in the roadmap's
  repository and the edit that marks it done. That's a separate change and
  this one neither builds nor blocks it.
- Publishing a milestone from a private roadmap into a public work
  repository by some other route. That's a later change.
- Where implementation issues are filed. Planning keeps filing them in the
  work repositories, as it does today.
- Moving milestone issues that already exist in other repositories. Older
  roadmaps keep the issues their documents already record.
