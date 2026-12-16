---
schema: prd/v1
status: Draft
problem: |
  shirabe decides who holds a roadmap or milestone from GitHub assignment and,
  with a per-user setting on, from an open pull request that closes the unit's
  issue. Those rules are written only inside the skills, so a teammate without
  the toolkit can't read what is free or take and release work in a way the
  skills respect, and a contributor who can't see a private roadmap's
  repository has no issue to take at all.
goals: |
  A teammate with only a GitHub account follows one short public page to see
  what is taken, take a unit, release one, and apply the extra rule for a login
  that runs several sessions. The holder of a roadmap can publish one free
  milestone to a work repository, where anyone who can see that repository can
  take it, and the original issue stops reading as free.
upstream: docs/briefs/BRIEF-tsc-convention-page.md
---

# PRD: Convention Page

## Status

Draft

## Problem Statement

shirabe keeps two parties off the same unit of work with plain GitHub objects.
Each roadmap has an issue, and each of its milestones has an issue beneath it,
a sub-issue in the same repository. Whoever is assigned a unit's issue holds
it. Whoever holds a roadmap holds every milestone under it that carries no
claim of its own. A closed issue is done. A person who runs several agent
sessions on one GitHub login can turn on a per-user setting, and from then on
an assignment to that login counts for those sessions only while an open pull
request that closes the issue exists.

Those rules are written down only inside the skills that apply them. A
teammate who doesn't run the toolkit sees an assigned issue and can't tell
whether it is held, whether a milestone with no assignee is free when its
roadmap is held, or how to give a unit back. Guessing wrong costs work: two
parties start the same milestone, or a hand-taken milestone is ignored because
it was taken the wrong way.

A second gap is visibility. A milestone's issue lives in the repository that
holds its roadmap. When that repository is private, a contributor who can see
only the public repository where the work lands has nothing to look at and
nothing to take. Copying the issue by hand makes a second unit that nothing
ties to the first, so the original still reads as free and someone else can
start it.

## Goals

- A teammate with only a GitHub account can, from one short public page, say
  for any roadmap or milestone issue whether it is free and who holds it, take
  it, and release it, all on the GitHub website.
- A person who runs several sessions on one login knows the one extra step that
  makes their claim count for those sessions.
- The page stays true as the skills change, because a change that makes them
  disagree fails a check.
- The holder of a roadmap can put one free milestone in front of a contributor
  who can't see the roadmap's repository, without anything private reaching
  that contributor, and the original issue stops reading as free.

## User Stories

- As a teammate without the toolkit, I want to read a roadmap's milestone
  issues on GitHub and tell which are free, so that I pick one nobody is
  working.
- As a teammate without the toolkit, I want to take a milestone by assigning
  myself, so that the agent sessions working the roadmap leave it alone.
- As a teammate who can't finish, I want to know exactly what to undo, so that
  the milestone reads as free again and the next person can take it.
- As a maintainer who runs several sessions on one login with the per-user
  setting on, I want to know what makes my hand-taken claim count, so that my
  own sessions don't pick up the milestone I'm working.
- As the holder of a private roadmap, I want to publish one free milestone to
  the public repository where its work lands, so that an outside contributor
  can see and take it without seeing anything private.
- As the holder of a roadmap, I want publishing to refuse a milestone someone
  already holds and tell me who, so that I don't hand out work that is taken.

## Requirements

### The page

**R1.** One public page explains, in this order: how to tell whether a
roadmap or milestone issue is free or taken and by whom; how to take one; how
to release one; and the extra rule for a login that runs several sessions with
the per-user setting on.

**R2.** Every step on the page can be done on the GitHub website with a
GitHub account and the repository access the step itself needs. The page
names no tool to install and names no toolkit component as something the
reader must have.

**R3.** The page names each way an issue can read (done, yours, held by
someone else, contested, free) as a term a reader can find, and says for each
what the reader may do with the issue.

**R4.** The page states the inherited rule: a milestone issue with no
assignee and no open closing pull request is held by whoever holds its
roadmap's issue, and says how to see the roadmap's issue from a milestone's
page.

**R5.** The page states that taking means assigning yourself before starting,
then reloading the issue and checking that you are the only assignee, and that
finding another account there means removing yourself and choosing other
work.

**R6.** The page states that releasing means removing only your own login from
the assignees, and closing, unmerged, any pull request you opened that closes
the issue. It also states that a unit assigned to another account is never
taken from them, however long it sits, and that the only way forward is to ask
that account to unassign.

**R7.** The page has one section for the per-user setting. It says the
setting is chosen by the person who runs the sessions and changes only how
that person's sessions read work. With it on, an assignment to their login
with no open closing pull request reads as free to their sessions, and an open
pull request that closes the issue, targets the default branch and lives in
the issue's repository is what holds it. Releasing is closing that pull
request unmerged. The section names nothing the reader must install or
configure beyond what the person running the sessions already chose.

**R8.** The page tells a reader who finds a milestone issue closed with a
pointer to an issue in another repository that the milestone was published
there and is taken and released there. It also says that copying a milestone
issue to another repository by hand is not a way to share it: asking the
roadmap's holder to publish it is.

**R9.** The page is linked from the repository's README, so a reader who
lands on the repository can find it.

### Keeping the page in step

**R10.** An automated check fails when the page and the rules the skills apply
disagree on the set of ways an issue can read, or on the period after which a
held unit is reported as silent. The check fails, rather than passes, when it
can read nothing from either side.

**R11.** The check runs in continuous integration whenever the page or the
code that classifies a claim changes.

### Publishing a milestone

**R12.** A publish step takes a roadmap, one milestone of it, and a work
repository, and publishes that one milestone. It publishes nothing else and
moves no other milestone.

**R13.** Publishing is allowed only to the login that holds the roadmap's
issue. When the roadmap's issue is unassigned, or is held by another account,
publishing refuses and says who holds it, or that nobody does.

**R14.** Publishing reads the milestone's claim with the same rules the skills
use to pick work. It refuses when the milestone is done, contested, or held by
any claim of its own (an assignee or an open closing pull request), and the
refusal names the holder and whether the hold is an assignment or a pull
request. A milestone whose only claim is the one inherited from the
publisher's own hold on the roadmap counts as free for publishing.

**R15.** Publishing refuses when the claim can't be read, and changes nothing
on GitHub when it refuses.

**R16.** The published issue's title and body come from text the publisher
supplies for this purpose, not from the milestone's issue or the roadmap
document. Publishing refuses text that names the roadmap's repository, links
into it, references an issue or pull request in it, or names a path to a
document in it, and says which part of the text it refused.

**R17.** The published issue carries no link to, mention of, or reference to
the roadmap's repository or any document in it, and nothing that identifies a
tool, a session or a run. It has no labels and no hidden text.

**R18.** After the published issue exists, the original issue is closed as
not planned, with one comment that names the published issue. The original
then reads as done, not free, to every reader under either setting and on the
GitHub website.

**R19.** The roadmap's record of the milestone's issue points at the published
issue from then on, so the skills that keep a roadmap's issues in step with
its document follow the published issue and leave the closed original alone.

**R20.** A published milestone's issue doesn't inherit its roadmap's hold. It
is free until someone is assigned to it or opens a pull request that closes
it, and it is taken and released there by the same rules as any issue in that
repository.

**R21.** When any step after the published issue's creation fails, publishing
stops and reports what was done and what was not, naming the published issue,
so a person can finish or undo it by hand. A second run against the same
milestone doesn't create a second published issue.

### Non-functional

**R22.** Publishing writes only plain GitHub objects: one new issue, one
comment and a state change on the original, and the roadmap document edit. It
uses no GitHub App, label, or marker as a signal.

**R23.** The page is short: a reader can finish it in a few minutes. It
doesn't explain how the skills work inside.

## Acceptance Criteria

- [ ] A reviewer who hasn't used the toolkit follows the page and, using only
  the GitHub website, takes a free milestone and then releases it; after the
  release the milestone reads as free to the skills.
- [ ] Shown three issues (one free, one assigned to another account, one
  unassigned milestone under a held roadmap), the same reviewer says correctly
  for each whether it is free and who holds it, using only the page.
- [ ] A search of the page finds no instruction that needs a tool beyond the
  GitHub website and no toolkit component named as something the reader must
  have.
- [ ] The page names done, yours, held, contested and free, each with what the
  reader may do.
- [ ] The page's per-user setting section says that, with the setting on, an
  assignment to the login with no open closing pull request reads as free to
  that login's sessions, and that a draft pull request closing the issue holds
  it.
- [ ] The README links the page.
- [ ] Removing a claim state from the page, or adding one to the claim reader
  without the page, makes the check fail; changing the silence period in one
  place only makes it fail; the check fails when either file is missing or
  yields no states.
- [ ] The check runs in continuous integration on a pull request that touches
  the page or the claim reader.
- [ ] A maintainer holding a private roadmap publishes a free milestone to a
  public repository of the same owner; a reviewer reads the new issue and
  finds no link to, or mention of, the private repository or any of its
  documents, no labels and no hidden text.
- [ ] After that publish, the original issue is closed as not planned with a
  comment naming the published issue, and the skills' claim reader reports it
  as done, with the per-user setting off and on.
- [ ] After that publish, the roadmap's record of the milestone names the
  published issue, and the skills' roadmap issue check reports no
  disagreement for that milestone.
- [ ] After that publish, the published issue reads as free to the roadmap's
  holder and to anyone else until someone is assigned to it or opens a
  closing pull request in the work repository.
- [ ] Publishing a milestone assigned to another account refuses, names that
  account and says the hold is an assignment, and leaves GitHub unchanged.
- [ ] Publishing a milestone with an open closing pull request by another
  author refuses and names the author and the pull request.
- [ ] Publishing from a roadmap whose issue is held by another account
  refuses and names the holder; publishing from a roadmap whose issue is
  unassigned refuses and says nobody holds it.
- [ ] Publishing with text that contains the roadmap repository's name, a link
  into it, an issue reference into it, or a path to one of its documents
  refuses and names the offending part.
- [ ] Re-running publish for a milestone already published creates no second
  issue.
- [ ] Publishing when the claim can't be read refuses and changes nothing.

## Out of Scope

- GitHub Apps, per-session or per-fleet identities, labels, and hidden markers
  used as a protocol.
- Review between separate fleets, taking over a claim that has gone silent,
  and a manager handing milestones to named people.
- Changing the claim rules. The page describes the rules the skills apply; it
  adds and relaxes none.
- Publishing a whole roadmap, more than one milestone at a time, or a roadmap
  itself; syncing text between a published issue and its original after
  publishing.
- Un-publishing. Moving a published milestone back is done by hand.
- Copies of the page in other repositories, including the organization's
  community health files.
- Release, deployment, merge ordering, and freezes.

## Decisions and Trade-offs

**The accountable person is whoever holds the roadmap's issue.** Nothing
records a roadmap's owner today, and adding a field for it would be a new
marker. The roadmap issue's assignee is already how the skills read who drives
a roadmap, and holding it already holds the roadmap's unclaimed milestones, so
publishing one of them is that holder's call. The alternative, anyone with
write access to the roadmap's repository, would let someone give away a
milestone under a roadmap another person is driving.

**The original is closed as not planned, and the record moves.** Four plain
markers were weighed. Assigning the original to the publisher reads as the
publisher's own claim, and with the per-user setting on it reads as free to
every session on that login, so their own sessions could start it. A
sub-issue link between the two puts a private parent on a public issue or
pulls the original out from under its roadmap. An open pull request in the
roadmap's repository needs a branch and a lifecycle of its own just to say
"elsewhere". Closing reads as done to every reader under both settings and on
the website, and the comment tells a person where the work went. Closing
alone would be undone by the skills that hold a milestone issue open while
the milestone is unfinished, so the roadmap's record of the issue moves to the
published one.

**The published issue doesn't inherit the roadmap's hold.** The point of
publishing is that someone outside can take it. If the roadmap holder's hold
passed down, the holder's own sessions would read the published issue as
theirs and could start it before the contributor it was published for.

**The publisher writes the public text.** The milestone's own issue text and
the roadmap document are written for readers who can see the roadmap and may
cite private documents, so neither is copied. The publisher supplies a title
and body, and publishing refuses text that points back into the roadmap's
repository. A check on text is not a guarantee that nothing private is
described in other words; it catches the references a reader could follow,
and the publisher writes the rest knowing who will read it.

**The page describes the rules for everyone first and the per-user setting
second.** The setting changes how one person's sessions read work and nobody
else's. Putting the general rules first, and the setting in one section of its
own, keeps a reader who never uses it from having to understand it.

**The page uses the skills' own words for each claim reading.** That makes the
in-step check exact: it can compare the set of readings on the page with the
set the claim reader produces, instead of guessing from prose.

## Known Limitations

- With the per-user setting on, a person and their own sessions read an
  assignment differently from everyone else. The page can say so, but two
  readers of the same issue can still disagree until the person opens a
  closing pull request.
- The text check on published issues catches references, not descriptions. A
  publisher who describes a private document in their own words isn't stopped.
- A published milestone's issue closes when the pull request that does its
  work merges, before the roadmap records the milestone done; until then the
  roadmap's issue check reports it as waiting on that record.
- The per-user setting's reading rules, the milestone's held pull request and
  the roadmap's held pull request are still under review in open changes.
  The page's setting section describes those rules as they land; if they
  change before merging, the section changes with them.
