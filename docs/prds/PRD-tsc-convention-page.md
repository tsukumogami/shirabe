---
schema: prd/v1
status: In Progress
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
absorbed:
  - docs/briefs/BRIEF-tsc-convention-page.md
---

# PRD: Convention Page

## Status

In Progress

Absorbed [BRIEF-tsc-convention-page](docs/briefs/BRIEF-tsc-convention-page.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because the rules that decide whether a roadmap or
milestone is free, held or done live only inside the skills. A teammate
without the toolkit can't read them, so they can't tell what is free or take
and release work in a way the skills respect, and a contributor who can't see
a private roadmap's repository has no issue to take at all. This document's
Problem Statement states that in full.

The outcome it asked for is a teammate with only a GitHub account who follows
one short page to see what is taken, take a unit and give it back, and a
person running several sessions on one login who knows what makes a
hand-taken claim count; and a roadmap's holder who publishes one free
milestone to the repository where its work lands, with the original no longer
reading as free and nothing private reaching the new issue. The Goals and User
Stories carry that, along with the four paths it was framed around: a
teammate taking a milestone by hand, the same teammate giving it back, a
person with several sessions on one login, and a roadmap's holder publishing a
milestone and being refused on a held one.

Its boundary holds the page, keeping the page in step with the skills, and the
one-milestone publish step that refuses a held milestone, marks the original
and keeps private references out; it pushes out GitHub Apps, per-fleet
identities and labels or markers as protocol, review between fleets, taking
over silent claims, handing milestones to people, changing the claim rules,
publishing more than one milestone or syncing after publishing, and release,
deployment, merge ordering and freezes. The Requirements and Out of Scope
sections carry those lines.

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
- The page's list of readings and its silence period can't drift from the
  skills' own, because a change that makes them disagree fails a check.
- The holder of a roadmap can put one free milestone in front of a contributor
  who can't see the roadmap's repository, without anything private reaching
  that contributor, and the original issue stops reading as free.

## User Stories

- As a teammate without the toolkit, I want to read a roadmap's milestone
  issues on GitHub and tell which are free, so that I pick one nobody is
  working.
- As a teammate without the toolkit, I want to take a milestone by assigning
  myself, so that the agent sessions working the roadmap leave it alone.
- As a teammate who can't finish, I want to know to remove my own login and
  close any pull request I opened that closes the issue, so that the
  milestone reads as free again and the next person can take it.
- As a maintainer who runs several sessions on one login with the per-user
  setting on, I want to know what makes my hand-taken claim count, so that my
  own sessions don't pick up the milestone I'm working.
- As the holder of a private roadmap, I want to publish one free milestone to
  the public repository where its work lands, so that an outside contributor
  can see and take it without seeing anything private.
- As an outside contributor who can see only the public repository, I want
  to find a published milestone's issue there and take it by assigning myself
  or opening a pull request that closes it, so that I can do the work without
  seeing anything private.
- As the holder of a roadmap, I want publishing to refuse a milestone someone
  already holds and tell me who, so that I don't hand out work that is taken.

## Requirements

### The page

**R1.** One page in the shirabe repository explains, in this order: how to
tell whether a roadmap or milestone issue is free or taken and by whom; how to
take one; how to release one; and the extra rule for a login that runs several
sessions with the per-user setting on. The page is under 900 words, counted
over the whole file as `wc -w` counts them.

**R2.** Every step on the page can be done on the GitHub website. Reading
needs read access to the issue's repository; taking and releasing need the
access GitHub requires to change an issue's assignees or to open and close a
pull request there. The page names no tool to install and names no toolkit
component as something the reader must have.

**R3.** The page names five readings of an issue, using these exact words as
terms a reader can find: **done** (the issue is closed, or a pull request that
closes it has merged), **own** (you are its only assignee), **held** (another
account is assigned, or, with nobody assigned, a collaborator has an open pull
request that closes it, or the milestone inherits its roadmap's holder),
**contested** (you and another account are both assigned, or an open pull
request that closes it comes from someone who isn't a collaborator), and
**free** (none of these). A collaborator is an account GitHub shows as the
repository's owner, a member of its organization, or a collaborator on it.
For each reading the page says what the reader may do.

**R4.** The page states the inherited rule: a milestone issue with no assignee
and no open closing pull request is held by whoever is assigned its roadmap's
issue. It says that a milestone's page on GitHub shows its roadmap's issue as
the parent issue.

**R5.** The page states that taking means assigning yourself before starting,
then reloading the issue and checking that you are the only assignee, and that
finding another account there too means removing yourself and choosing other
work.

**R6.** The page states that releasing means removing only your own login from
the assignees and closing, unmerged, any pull request you opened that closes
the issue. It states that a unit assigned to another account is never taken
from them, and that a held unit with no activity on its issue for seven days
is reported to a person as silent, never taken; asking the holder to unassign is the only way
forward.

**R7.** The page has one section for the per-user setting. It says the setting
is chosen by the person who runs the sessions and changes only how that
person's sessions read work. With it on, an assignment to their login with no
open closing pull request reads as free to their sessions; an open pull
request, draft or ready, that closes the issue, targets the default branch and
lives in the issue's repository holds it; and releasing is closing that pull
request unmerged. The section asks the reader to install or configure nothing.

**R8.** The page says that a milestone issue closed as not planned with a
comment naming an issue in another repository was published there, and is
taken and released there. It says that copying a milestone issue to another
repository by hand is not a way to share it, and that asking the roadmap's
holder to publish it is.

**R9.** The shirabe repository's README links the page.

### Keeping the page in step

**R10.** An automated check compares the page with the code that classifies a
claim. It fails when the set of readings on the page differs from the set the
classifier produces, or when the silence period on the page differs from the
classifier's. It fails, rather than passes, when either file is missing or
when it reads no readings or no period from either side.

**R11.** The check runs in continuous integration on every pull request that
changes the page, the classifier, or the check itself.

### Publishing a milestone

**R12.** A publish step takes a roadmap document, one milestone in it, a work
repository, and a title and body for the published issue. It publishes that
one milestone and changes no other milestone's issue or record.

**R13.** Publishing is allowed only to the login assigned to the roadmap's
issue, whatever the per-user setting says. When the roadmap's issue is
unassigned, publishing refuses and says nobody holds the roadmap; when any
other account is assigned, alone or beside the publisher, it refuses and
names the other accounts.

**R14.** Publishing reads the milestone's claim with the same classifier the
skills use to pick work, applying the rules every reader shares (the per-user
setting plays no part, so the publisher's own assignment reads as theirs, not
as free), and allows exactly two readings: free, and held only
through the publisher's own hold on the roadmap. It refuses done, contested,
and every hold that comes from the milestone's own assignee or its own open
closing pull request, including the publisher's own, and the refusal names
the holder and whether the hold is an assignment or a pull request (with its
number).

**R15.** Publishing refuses, and changes nothing on GitHub, when the claim
can't be read (any GitHub read the classifier needs fails, or the
milestone's or roadmap's issue doesn't exist), when the work repository doesn't exist or the publisher can't
open issues in it, or when the work repository is the roadmap's repository.

**R16.** Publishing refuses a title or body that contains the roadmap
repository's `owner/name`, its name as a whole word, a URL into it, an issue
or pull request reference written as `owner/name#n` that names it, or any
word ending in `.md`. Names match without regard to case; a whole word is
bounded by the start or end of the text or by a character that is not a
letter, digit, `-`, `_` or `.`. The refusal quotes the part it refused.

**R17.** The published issue's title and body are exactly the publisher's
text. Publishing adds no labels, no hidden text, and nothing of its own to
that issue.

**R18.** After the published issue exists, publishing comments once on the
original issue with exactly `Published as <owner>/<name>#<number>.`, naming
the published issue, and then closes the original as not planned. The
comment names no tool, session or run. The original then reads as done to
the classifier under either setting.

**R19.** Publishing then changes the roadmap document's record of the
milestone's issue to the published issue, so the skills that keep a roadmap's
issues in step with its document follow the published issue and leave the
closed original alone.

**R20.** A published milestone's issue doesn't inherit its roadmap's holder.
The classifier reads it as free until someone is assigned to it or opens a
pull request that closes it, and it is taken and released there like any
issue in that repository.

**R21.** Publishing runs its writes in this order: create the published issue,
comment on the original, close the original, change the record. Before
writing anything it reads, in this order, and takes the first that applies:

1. The record already names an issue outside the roadmap's repository:
   refuse, naming that issue.
2. The original carries the publisher's comment naming an issue in the work
   repository: finish whichever of the close and the record change haven't
   happened, for that issue, creating nothing.
3. The work repository has an open issue by the publisher whose title equals
   the supplied title (compared exactly, after trimming leading and trailing
   whitespace): refuse, naming that issue, because the comment step never ran
   for it and a person decides whether it is the published one.

When a write fails, publishing stops and reports which steps ran and which
didn't, naming the published issue when it exists.

### Non-functional

**R22.** Publishing writes only these GitHub objects: one new issue, one
comment and one close on the original, and the roadmap document edit. It uses
no GitHub App, label, or marker as a signal.

## Acceptance Criteria

### The page

- [ ] Given a fixture of eight issues (one closed; one assigned only to the
  reader; one assigned to another account; one assigned to the reader and to
  another account; one unassigned milestone whose roadmap issue is assigned to
  another account; one unassigned with an open closing pull request by a
  collaborator; one unassigned with an open closing pull request by a
  non-collaborator; one with no assignee and no pull request under an
  unassigned roadmap), a reviewer who hasn't read the skills, applying only the
  page's rules, gives the classifier's reading for each: done, own, held,
  contested, held, held, contested, free.
- [ ] The page contains the terms done, own, held, contested and free, each
  with a statement of what the reader may do.
- [ ] The page states the inherited rule and that the roadmap's issue shows as
  the milestone's parent issue.
- [ ] The page's take steps say to assign yourself, reload, check you are the
  only assignee, and remove yourself if another account is there.
- [ ] The page's release steps say to remove only your own login and close,
  unmerged, any closing pull request you opened; it says a unit assigned to
  another account is never taken and that seven days untouched is only
  reported.
- [ ] The page's per-user setting section says an assignment with no open
  closing pull request reads as free to that login's sessions, that a draft
  or ready pull request closing the issue against the default branch in the
  issue's repository holds it, and that releasing is closing it unmerged.
- [ ] The page states what a milestone closed as not planned with a pointer
  comment means, that copying an issue by hand is not sharing it, and that
  asking the roadmap's holder to publish it is.
- [ ] The page states that reading needs read access to the repository and
  that taking and releasing need the access GitHub requires to change
  assignees or to open and close a pull request.
- [ ] The page contains none of the words install, configure, terminal,
  command line, environment variable, shirabe, koto, niwa, plugin or skill,
  and no code block.
- [ ] The page is under 900 words, and its sections come in the order R1
  gives.
- [ ] The shirabe README contains a link to the page.

### The check

- [ ] Removing a reading from the page makes the check fail; adding a reading
  to the classifier without the page makes it fail.
- [ ] Changing the silence period in the classifier only, or on the page only,
  makes the check fail.
- [ ] The check fails when either file is missing, and when either yields no
  readings or no period.
- [ ] A pull request touching only the page runs the check in continuous
  integration, and so does one touching only the classifier.

### Publishing

- [ ] A maintainer assigned to a private roadmap's issue publishes a free
  milestone to a public repository; the new issue's title and body equal the
  supplied text, it has no labels, and its raw body holds no hidden text.
- [ ] After that publish, the original issue is closed as not planned with one
  comment naming the published issue and nothing else, and the classifier
  reads it as done with the per-user setting off and on.
- [ ] After that publish, the roadmap document's record of that milestone
  names the published issue, no other milestone's record changed, and the
  skills' roadmap issue check reports no disagreement for the milestone.
- [ ] After that publish, the classifier reads the published issue as free for
  the roadmap's holder and for any other login.
- [ ] Publishing a milestone that is unassigned and has no closing pull
  request, under a roadmap the publisher holds, succeeds, with the per-user
  setting off and with it on.
- [ ] A successful publish makes exactly these GitHub writes, in this order:
  create one issue in the work repository, add one comment to the original,
  close the original as not planned, change the roadmap document; it adds no
  label and installs or calls no GitHub App.
- [ ] Publishing a milestone assigned to another account refuses, names the
  account and says the hold is an assignment; publishing one assigned to the
  publisher refuses the same way.
- [ ] Publishing a milestone with an open closing pull request by a
  collaborator refuses and names the author and the pull request number.
- [ ] Publishing a closed milestone refuses as done; publishing a contested
  milestone refuses as contested.
- [ ] Publishing from a roadmap whose issue another account holds refuses and
  names the holder; from one whose issue is unassigned, refuses and says
  nobody holds it; from one whose issue is assigned to the publisher and
  another account, refuses and names the other account.
- [ ] Publishing a milestone that has its own open closing pull request under
  a roadmap the publisher holds refuses and names the pull request.
- [ ] Publishing to a repository that doesn't exist, that the publisher can't
  open issues in, or that is the roadmap's own repository refuses.
- [ ] Text containing the roadmap repository's `owner/name`, its bare name in
  any case, a URL into it, an `owner/name#n` reference to it, or a word ending
  in `.md` refuses and quotes the part refused.
- [ ] Text that contains the roadmap repository's name only inside a longer
  word, or a path that doesn't end in `.md`, is accepted.
- [ ] Each refusal leaves GitHub unchanged: no issue created, no comment, no
  state change, no document edit.
- [ ] Publishing when the classifier can't read the claim refuses and changes
  nothing.
- [ ] Re-running publish for a milestone whose record already names the
  published issue refuses and names it; re-running when an open issue by the
  publisher with the same title exists in the work repository refuses and
  names it.
- [ ] When closing the original fails after the published issue and comment
  exist, publishing reports which steps ran, names the published issue, and a
  re-run closes the original and changes the record without creating a second
  issue; the same holds when the record change is the step that fails.
- [ ] When the comment fails after the published issue exists, publishing
  reports it and names the issue; a re-run refuses, naming that issue as an
  open issue by the publisher with the same title, and creates nothing.
- [ ] The comment on the original is exactly `Published as <owner>/<name>#<number>.`
  for the published issue.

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
