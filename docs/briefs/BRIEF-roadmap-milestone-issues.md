---
schema: brief/v1
status: Draft
problem: |
  A roadmap's milestones exist only as headings in a markdown file. Anyone
  who can't read that file, or can't reach the session driving it, has
  nothing on GitHub that says a unit exists, and the default planning path
  often leaves a pull request with no issue to close.
outcome: |
  Every roadmap and each of its unfinished milestones is a GitHub issue
  that reads on its own. The coordinator names issues as its units, issue
  state agrees with the roadmap after each checked verdict, and a public
  issue never points at a private document.
motivating_context: |
  Sessions on different machines, and people who don't run shirabe, have
  started sharing the same roadmaps. Today they say who holds what by
  filing ad hoc issues by hand, because the units they share have no
  GitHub object of their own.
---

# BRIEF: Roadmap and milestone issues

## Status

Draft

## Problem Statement

shirabe sequences work in roadmaps: markdown documents whose milestone
headings carry an Outcome, Evidence, Dependencies and a Status. Every
skill that picks or drives that work reads those headings. `/coordinate`
builds its list of units from the headings of the roadmap on the default
branch and dispatches a worker by topic slug. The milestone's Status
moves only when a checked verdict's roadmap edit lands. None of it is on
GitHub as an object anyone can open, watch or point at.

That is fine while every actor is a session the coordinator can message.
It stops working at the edge of one machine. A second group of sessions
on another machine, under another account, can't be messaged and can't
read the first group's session state. A teammate who doesn't run shirabe
can't be reached at all. Both can see GitHub, and on GitHub a milestone
doesn't exist. People who share roadmaps this way have been filing issues
by hand to say what's being worked on, which is the gap showing.

The gap also shows inside one run. `/plan` sends a roadmap into a split
plan, and a `coordinated` plan files no issue by default, so on the
default path a pull request that delivers a milestone has no issue to
close or reference. The one tool that does create issues from a roadmap,
`shirabe roadmap populate --issues`, files every milestone's issue in the
roadmap's own repository whatever repository the work lands in, creates
no issue for the roadmap itself, and writes the roadmap's file path into
each body. For a roadmap kept in a private repository whose work lands in
a public one, that is both the wrong place and a leak.

So there is nothing on GitHub to assign, nothing a person outside the
toolkit can follow, and no stable thing the next piece of coordination
can be built on.

## User Outcome

A maintainer opens a roadmap's issue and sees one issue beneath it for
each milestone that isn't finished. Each of those issues says what the
milestone delivers in plain words, without the reader opening the roadmap
document, and lives in the repository where its work lands.

A manager session asked for its next unit answers with an issue, the
same object a person would open. A session asked to start work that has
no issue either creates the issue first or declines, so new work never
starts invisible.

When a milestone's checked verdict lands, its issue closes, and when a
milestone is reopened its issue reopens. A reviewer comparing the
roadmap's progress on the default branch with its issues finds them
agreeing, with no step a person has to remember.

A reader of a public repository never meets a link to, or a mention of,
a private document in an issue the toolkit created, even when the
roadmap that produced it is private. And none of these issues carries
anything that identifies the tool, the session or the run that wrote it.

## User Journeys

### A maintainer reads a roadmap from GitHub

A maintainer who wasn't part of the planning wants to know what a
roadmap promises and how far it has come. The trigger is opening the
roadmap's issue. The outcome shape is a parent issue with one issue
beneath it per unfinished milestone, each readable on its own, with
finished milestones' issues closed.

### A manager names its next unit

A coordinator driving a roadmap reaches its pick step. The trigger is a
free slot. The outcome shape is that the unit it names, and the brief
its worker receives, carry the milestone's issue, so the worker's pull
request can reference it and anyone watching GitHub sees which unit is
in motion.

### A public reader meets an issue from a private roadmap

A roadmap kept in a private repository has a milestone whose work lands
in a public one. The trigger is that milestone's issue being created.
The outcome shape is an issue in the public repository that states its
own reason in plain words and names no private file, repository path or
document.

### A session is asked to start work that has no issue

A maintainer asks a session to work a milestone or a task that has no
issue. The trigger is the request. The outcome shape is that the session
creates the issue first, through the same path the coordinator uses, or
declines and says what's missing. It never starts the work with nothing
on GitHub.

### A milestone lands and the two views agree

A reviewer follows a milestone whose work has merged and whose verdict
was checked. The trigger is the verdict's roadmap edit reaching the
default branch. The outcome shape is that the reviewer finds the
milestone's issue closed at that point, and not before: a merge or a
dispatch on its own never changes the issue.

### An existing roadmap gets its issues

A roadmap owner has a roadmap written before this change, with or
without issues filed by the older command, and a manager session takes
it up. The trigger is that first use. The outcome shape is the same issues a new
roadmap would get, created for its unfinished milestones only, with
issues an earlier run already filed adopted rather than duplicated.

## Scope Boundary

**In scope:**

- Creating, finding and pairing a roadmap's issue and its milestones'
  issues, including where each lives when milestones land in other
  repositories.
- Keeping a roadmap and its issues pointing at the same units without
  either becoming a second copy of the other.
- The coordinator's pick naming an issue rather than a heading, and its
  briefs carrying that issue.
- Closing and reopening a milestone's issue on the same checked verdict
  that moves its Status today.
- A session that is asked to start work with no issue creating it or
  declining.
- Roadmaps written before this change, and what becomes of the existing
  command that files a roadmap's issues today.
- What the completion cascade, which deletes a finished roadmap once the
  issues it references are closed, does once a roadmap has its own issue.
- The generated progress table naming milestones and their dependencies
  by the roadmap's own milestone labels, which it gets wrong today for
  roadmaps that label milestones with a short prefix.

**Out of scope:**

- Taking and releasing a unit by assignment. This work leaves a clean
  place for it and builds none of it.
- Pull requests held open as a claim, review or approval between groups
  of sessions, and taking over a claim that has gone silent.
- A manager handing milestones to people.
- Release, deployment, merge ordering and freezes.
- A GitHub App, a separate GitHub identity per machine, labels or bot
  comments used as a protocol, and any tracker or web surface.
- Hidden markers, tool names, run or session ids anywhere in an issue or
  pull request body.

## Open Questions

- Who creates the issues, and at which point in a roadmap's life?
- How does a roadmap name its issues, and its issues their place in the
  roadmap, without the issue copying the document or the document
  copying the issue's state?
- Where does a roadmap's own issue live when its milestones land in
  other repositories, and how is "beneath it" expressed on GitHub?
- What happens to roadmaps written before this change?
