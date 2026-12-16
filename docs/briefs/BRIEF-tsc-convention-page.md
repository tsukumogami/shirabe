---
schema: brief/v1
status: Accepted
problem: |
  The rules that keep two people or agent sessions off the same roadmap or
  milestone live only inside shirabe's skills, so someone without the toolkit
  can't tell what is free, can't take or give back a unit the sessions will
  respect, and can't reach a milestone whose roadmap repository they can't see.
outcome: |
  A teammate with only a GitHub account reads one short public page and can
  tell what is taken, take a unit, release one, and follow the extra rule for a
  login that runs several sessions. A roadmap's accountable person can publish
  one free milestone where that teammate can see it, and the original stops looking free.
motivating_context: |
  shirabe now records who holds a roadmap or a milestone with nothing but
  GitHub assignment and, when a per-user setting is on, an open pull request
  that closes the unit's issue. Those are plain GitHub objects, so a person
  could follow the same rules by hand, but nothing outside the skills says
  what the rules are.
---

# BRIEF: Convention Page

## Status

Accepted

The content-quality review passed. Three framing questions are left to the
documents below this one rather than answered here:

- Where the page lives, and what keeps it in step with the skills when they
  change. The design owns this.
- How a published milestone's original issue is marked so it no longer reads
  as free, using only plain GitHub objects. The design owns this.
- Who counts as accountable for a roadmap for the purpose of publishing, and
  how the step checks it. The PRD owns this.

## Problem Statement

shirabe coordinates work on roadmaps and milestones through ordinary GitHub
objects. Each roadmap has an issue, and each of its milestones has an issue
beneath it in the same repository. Whoever is assigned a unit's issue holds
that unit, and whoever holds a roadmap holds every milestone under it that
nobody else has taken. A person who runs several agent sessions on one GitHub
login can turn on a per-user setting, and from then on an assignment to that
login counts only while a pull request that closes the issue is open. These
are deliberately plain objects: no app, no label scheme, no hidden marker.

The rules that give those objects meaning, though, are written only inside
the skills that apply them. A teammate who doesn't run the toolkit sees an
assigned issue and can't tell whether it is held, whether an assignment with
no pull request counts, or whether a milestone with no assignee is free when
its roadmap is held. They don't know that unassigning is how a unit is given
back, or that opening a draft pull request is what makes a claim stick for a
shared login. Guessing wrong costs real work: two parties start the same
milestone, or a person's hand-taken milestone is ignored because they took it
the wrong way.

There is a second gap, and it is about visibility rather than knowledge. A
milestone's issue lives in the repository that holds its roadmap. When that
repository is private, a contributor who can see only the public repository
where the work lands has no issue to look at and nothing to take, even when
the milestone is free and the roadmap's owner would welcome the help. Copying
the issue by hand creates a second unit that nothing ties to the first, so the
original still looks free and someone else can start it.

## User Outcome

A teammate who has never installed the toolkit opens one short public page and,
using only the GitHub website, can look at a roadmap or milestone issue and say
whether it is free and who holds it. They can take a unit and know the
sessions will leave it alone, and they can give one back so the next person
can take it. When they share a login with several sessions, they know the one
extra step that makes their claim count. Nothing on the page asks them to
install anything or names a toolkit component they must have.

The person accountable for a roadmap can put a single free milestone in front
of a contributor who can't see the roadmap's repository. They publish it to a
work repository that contributor can see. The new issue reads on its own, with
no link to or mention of anything private, and the original issue no longer
looks free to anyone reading it. Asking to publish a milestone someone already
holds is refused, and the refusal says who holds it.

## User Journeys

### A teammate takes a milestone by hand

A teammate without the toolkit wants to help on a roadmap they can see. They
open the page, then the roadmap's issue on GitHub, and read each milestone
issue's assignees and linked pull requests. The page tells them which of those
are free. They assign themselves to one and start. Later the sessions asked for
work choose a different milestone, because the page's rule and theirs are the
same rule.

### A teammate gives a unit back

The same teammate can't finish. The page tells them how to release the unit
cleanly: unassign themselves, and close any pull request they opened that
closes the issue. The milestone reads as free again and anyone can take it.

### A person who runs several sessions on one login

A maintainer runs more than one agent session under the same GitHub login and
has the per-user setting on. They want to take a milestone by hand without a
session picking it up too. The page's extra rule tells them that, with the
setting on, an assignment to their login with no open pull request reads as
free, and that opening a draft pull request which closes the issue is what
holds it.

### A roadmap's owner publishes a milestone

The person accountable for a private roadmap wants an outside contributor to
take one of its milestones. They ask for that milestone to be published to the
public repository where its work will land. A new issue appears there that
explains the milestone without pointing at anything private, and the original
issue in the private repository is marked so it no longer reads as free. When
they try the same with a milestone someone already holds, publishing refuses
and names the holder.

## Scope Boundary

**In:**

- One short public page explaining how to see what is taken, take a unit,
  release one, and the extra rule for a login that runs several sessions,
  all doable by hand on the GitHub website.
- Keeping that page in step with the rules the skills apply, so it doesn't
  drift when the skills change.
- A publish step, run by the person accountable for a roadmap, that puts one
  free milestone into a work repository as a new issue, refuses a held one
  and names the hold, and marks the original issue so it is no longer free.
- Keeping the published issue free of any link to or mention of a private
  document.

**Out:**

- Any GitHub App, per-session or per-fleet identity, label scheme or hidden
  marker used as a protocol; the convention stays plain GitHub objects.
- Review between separate fleets, taking over a claim that has gone silent,
  and a manager handing milestones to named people.
- Changing the claim rules themselves. The page describes the rules the skills
  already apply; it doesn't add or relax one.
- Publishing a whole roadmap, publishing more than one milestone at a time, or
  syncing a published issue back and forth after it is created. Publishing is
  the only way a milestone issue appears outside the roadmap's repository, and
  it moves one milestone.
- Release, deployment, merge ordering and freezes.
