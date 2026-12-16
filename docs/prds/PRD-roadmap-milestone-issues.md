---
schema: prd/v1
status: Done
problem: |
  A roadmap's milestones exist only as headings in a markdown file. Anyone
  who can't read that file, or can't reach the session driving it, finds
  nothing on GitHub saying a unit exists or how far it has come; the
  coordinator picks headings, the default planning path often leaves a pull
  request with no issue to reference, and the one command that files
  roadmap issues files them in the wrong place and leaks the file's path.
goals: |
  Every Active roadmap and each of its unfinished milestones is a GitHub
  issue that reads on its own, all in the roadmap's own repository with each
  milestone issue beneath the roadmap's. The skills that pick and drive work
  start from those issues, an issue's state follows the same checked verdict
  that moves the roadmap, and nothing the toolkit writes leaks a private
  document or identifies the tool.
absorbed:
  - docs/briefs/BRIEF-roadmap-milestone-issues.md
---

# PRD: Roadmap and milestone issues

## Status

Done

Absorbed [BRIEF-roadmap-milestone-issues](docs/briefs/BRIEF-roadmap-milestone-issues.md); carried in Absorbed Brief.

Amended in place after it shipped: every milestone issue now lives in the
roadmap's own repository as a sub-issue of the roadmap's issue, wherever the
milestone's work is built, and no work pull request names or closes it.
[DESIGN-milestone-issue-placement](../designs/current/DESIGN-milestone-issue-placement.md)
replaced the per-milestone target repository, the publish route for private
roadmaps, the visibility-matched sub-issue link and the closing reference in
a worker's pull request. The requirements below describe the amended
behaviour; passages marked "as first shipped" record what it replaced.

## Absorbed Brief

The feature exists because a roadmap's milestones live only as headings in
a document, so anyone who can't read that document or reach the session
driving it finds nothing on GitHub saying a unit exists or how far it has
come, and the one command that files roadmap issues files them in the wrong
place and names the document in each body.

The outcome wanted is a roadmap that is one issue with one issue beneath it
per unfinished milestone, each readable on its own and living in the
roadmap's repository; a coordinator whose picks name issues; a session that
never starts work without one; and issue states that follow the same checked
verdict that moves the roadmap. The journeys behind it (a maintainer
following a roadmap from GitHub, a teammate on another machine, a manager
picking work, a public reader of a private roadmap's work, a session asked
to start without an issue, an owner with an older roadmap) are the User
Stories below, and the brief's boundary is the Requirements and the Out of
Scope list.

## Problem Statement

shirabe sequences work in roadmaps: markdown documents whose milestone
headings carry an Outcome, Evidence, Dependencies and a Status. `/coordinate`
builds its units from those headings on the default branch, dispatches
workers by topic slug, and moves a milestone's Status only when a checked
verdict's roadmap edit lands. Nothing about a milestone exists on GitHub as
an object someone can open, watch or point at.

That holds up while every actor is a session the coordinator can message.
A second set of sessions on another machine under another account can't be
messaged, and a teammate who doesn't run shirabe can't be reached at all.
Both can see GitHub, and on GitHub the milestone doesn't exist. People who
share roadmaps this way already file issues by hand to say what's being
worked on.

The gap shows inside one run too. `/plan` turns a roadmap into a split plan,
and a `coordinated` plan files no issue by default, so on the default path
a pull request delivering a milestone has no issue to close or reference.
The one command that creates issues from a roadmap, `shirabe roadmap
populate --issues`, files every milestone's issue in whatever repository it
runs from, creates no issue for the roadmap, and writes the roadmap's file
path into each body. Run from a public repository for a private roadmap,
that is the wrong place and a leak. The same command's generated table also
renders a milestone labelled with a short prefix (`TS2`) as `F2` when its
title holds a comma, and names every dependency by position (`F1`) instead
of by label.

## Goals

A maintainer opens a roadmap's issue and sees one issue beneath it for each
milestone that isn't finished. Each says what the milestone delivers and how
anyone will know it's done, without the roadmap document, and lives in the
roadmap's own repository, wherever the milestone's work is built.

A manager session asked for its next unit names an issue. A session asked
to start work that has no issue creates the issue first or declines.

When a milestone's checked verdict lands, its issue closes; when it is
reopened, its issue reopens. A pull request carrying the milestone's work
in another repository doesn't close it. The roadmap's progress on the
default branch and its issues agree, and the check that says so runs as
part of the toolkit's own steps rather than as something a person
remembers.

No milestone issue is more visible than its roadmap, because it lives in
the roadmap's repository. Nothing the toolkit writes into a public issue
links to or names a private document, and no issue or pull request text the
toolkit writes for this feature carries anything that identifies a tool, a
set of sessions or a run.

## User Stories

- As a maintainer who wasn't part of the planning, I want to open a
  roadmap's issue and see one issue per unfinished milestone, each readable
  on its own, so that I can follow the roadmap from GitHub alone.
- As a teammate on another machine who can't message the session driving a
  roadmap, I want each milestone to be an issue beneath the roadmap's issue
  in the roadmap's repository, so that I can see what exists and what is
  finished without asking or searching other repositories.
- As a manager session driving a roadmap, I want my pick to name the
  milestone's issue, so that anyone watching GitHub sees which unit is in
  motion, and I want my worker's brief and pull request to leave that issue
  alone, so that merging one piece of work doesn't close the milestone.
- As a roadmap author whose roadmap's work will be built in other
  repositories, I want to be asked nothing about where any milestone's work
  goes, so that I write milestones and nothing else. (As first shipped,
  this story asked for author-written public fields on a private roadmap;
  [DESIGN-milestone-issue-placement](../designs/current/DESIGN-milestone-issue-placement.md)
  removed that route.)
- As a reader of a public work repository whose work a private roadmap
  tracks, I want nothing in that repository to name the private roadmap or
  its issues, so that I'm never pointed at something I can't open.
- As a maintainer asking a session to start work with no issue, I want the
  session to create the issue first or decline and say what's missing, so
  that work never starts invisible.
- As a reviewer following a milestone, I want its issue to close when, and
  only when, the checked verdict's roadmap edit reaches the default branch,
  so that the roadmap and its issues never disagree.
- As a roadmap owner with a roadmap written before this change, I want the
  first session that takes it up to give it the same issues a new roadmap
  gets, adopting any issues filed earlier, so that old and new roadmaps read
  the same on GitHub.

## Requirements

Terms used below:

- **The issue step** is the one command this feature adds for creating,
  checking and syncing a roadmap's issues. Its exact name and arguments are
  the design's to choose; every requirement that says "the issue step"
  means that command, whoever runs it.
- **Open status** and **closing status** follow the roadmap's milestone
  status vocabulary: a status closes when that vocabulary marks it as
  closing (`skills/roadmap/references/milestone-statuses.json`, its
  `closes` field). Today the closing statuses are Done, Shipped and Closed
  on `roadmap/v1`-`v3`, Verified on `roadmap/v4`, and Dropped on both. Not
  started, In progress and `roadmap/v4`'s Completed are open. This decides
  which milestones count as unfinished; the table below, not the `closes`
  field, decides each issue's state, so a Completed milestone's issue is
  closed while the roadmap still waits for its verification.
- **A term matches** text when it appears as a whole token: bounded on
  each side by the start or end of the text or by a character that is not
  a letter, digit, `-` or `_`. Matching ignores case. So the tag `M1`
  matches `see M1.` but not `M10`, and the repository name `atlas`
  matches `the atlas repo` but not `atlases`.
- **A finished milestone** is one whose status is a closing status.
- **The roadmap's repository** is the one the issue step's repository
  argument names, else the one GitHub resolves from the roadmap file's
  directory.

**Issue state for each milestone status:**

| Milestone status on the default branch | Its issue |
|---|---|
| Not started | open |
| In progress | open, or closed by the merge of a pull request in the roadmap's repository while its verdict is owed |
| Completed (`roadmap/v4`) | closed as completed |
| Done, Verified | closed as completed |
| Dropped | closed as not planned |

### Functional

**R1. One issue per Active roadmap.** Every roadmap whose status is Active
has exactly one issue, in the repository that holds the roadmap document.
Draft roadmaps get none. The issue's title is the roadmap's title.

**R2. One issue per unfinished milestone.** Every milestone of an Active
roadmap that isn't finished has exactly one issue. A finished milestone
with no recorded issue gets none, whenever the issue step runs.

**R3. Where a milestone's issue lives.** Every milestone's issue lives in
the roadmap's repository, for public, private and internal repositories
alike, wherever the milestone's work will be built. Nothing in the roadmap
document changes that target, and the author is asked nothing about where
work goes. The milestone's issue field in the roadmap only records the
issue the issue step created or adopted, as `owner/repo#n`. Any other value
(a bare `owner/repo`, an empty value, `#n` alone, a URL) leaves the
milestone unpaired: the issue step creates its issue in the roadmap's
repository and replaces the value with the new pointer, and the roadmap
validator reports the value as an error. A milestone that already records
an issue in another repository, written under the earlier rule, keeps it:
the issue step doesn't move, recreate, re-adopt or link it, and still holds
its state to the milestone's status. (As first shipped, the author could
name another repository of the same owner per milestone, and another
owner's repository was refused;
[DESIGN-milestone-issue-placement](../designs/current/DESIGN-milestone-issue-placement.md)
replaced that override with this rule.)

**R4. Beneath the roadmap.** Every milestone issue the issue step creates
or adopts is a sub-issue of its roadmap's issue, using GitHub's own
sub-issue relation, with no visibility comparison: the two live in one
repository. An adopted issue that already has a parent keeps it. Reading
the roadmap issue's sub-issues through GitHub's API returns every milestone
issue the roadmap records in its own repository. A recorded issue there
that nobody parents, because an earlier link failed, is linked on the next
run. An issue recorded in another repository under the earlier rule is
never linked, so a private roadmap never becomes the parent of a public
issue.

**R5. Readable on its own.** A milestone issue's title is the milestone's
title without its roadmap tag, and its body holds the milestone's Outcome
and Evidence text, under plain headings saying what the milestone delivers
and how its completion will be seen. A roadmap issue's body holds the
roadmap's `theme` frontmatter text.

**R6. Visibility follows the roadmap.** Because every milestone issue lives
in the roadmap's repository, no milestone issue is more visible than its
roadmap, by construction rather than by a check on the text. The issue step
reads no repository's visibility, takes no author-written public fields,
and runs no check on issue text: every milestone issue carries R5's text.
It refuses no roadmap and no milestone because of visibility; the one
refusal left is two or more adoption matches (R9). A field line left from
the earlier format is an ordinary unrecognized field line.

As first shipped, this requirement read both repositories' visibility on
each run, published a private roadmap's milestone into a public repository
from author-written public fields that had to pass a text check (no
`docs/` path, `.md` name, roadmap repository name, URL into it, `#n` or
milestone tag), and refused a public roadmap naming a private repository,
an internal repository or an unreadable visibility.
[DESIGN-milestone-issue-placement](../designs/current/DESIGN-milestone-issue-placement.md)
removed that route and its check.

**R7. Nothing identifies the tool or the run.** The text this feature
composes itself (everything in an issue title or body other than the
author's words copied from the roadmap, and the title, body and commit
message of the pull request that records the pointers) contains none of:
the substring `<!--`; a match for `shirabe`, `koto` or `niwa`; a `/`
immediately followed by the name of a skill in this repository's `skills/`
directory; a run of 32 hexadecimal characters; a match for `req-` followed
by letters, digits and `-`; or a match for the name of any koto session
open when the text was written. The feature adds no issue reference to a
work pull request's body (R12), adds no label, posts no comment, and sets
no assignee.

**R8. The roadmap records the pairing; the issue doesn't copy the
roadmap.** The roadmap document records the roadmap's issue and each
milestone's issue as `owner/repo#n` references. That record is the only
way the toolkit finds an issue for a roadmap or milestone in normal
operation. An issue's text is written once, when the issue is created, and
the toolkit never rewrites it afterwards. The roadmap never records an
issue's open or closed state. The only thing kept in agreement between the
two is whether each issue is open, and it moves one way: from the
roadmap's status on the default branch to the issue, following the table
above.

**R9. Creating issues is idempotent and recoverable.** Running the issue
step twice creates nothing the first run created and makes no edit. A run
interrupted between creating an issue and recording it is completed by the
next run, which looks for the issue by its exact R5 title and adopts it
instead of creating a second one. For a milestone and for the roadmap's own
issue alike, it looks only among the issues in the roadmap's repository,
open and closed, created by the same GitHub account. Two or more exact
matches are refused with every candidate named.

**R10. When issues are created.** The issue step runs, creating what is
missing, in three places: when a roadmap becomes Active, as part of that
transition; on each coordinator start or reconcile against an Active
roadmap; and when a person runs it by hand. The transition to Active is
the approval: the step asks no separate confirmation.

**R11. The coordinator's unit names its issue.** Each unit in the
coordinator's pick facts carries its milestone's issue as `owner/repo#n`.
A unit with no issue is never dispatched: the pick facts report it as
missing an issue, with the command that creates it, and naming it at
dispatch is refused with the same way forward. The worker's brief doesn't
name the milestone's issue in any form: no `owner/repo#n`, `#n` or URL, no
`/work-on` on it, and no `Closes`, `Fixes`, `Resolves` or `Part of` line.
The pick and the reads that tell whether a unit is held still use the
issue.

**R12. Work pull requests leave the milestone issue alone.** A pull request
carrying a milestone's work, wherever it lands, neither names nor closes
the milestone's issue; its own implementation issue, when it has one, lives
in its own repository. A milestone issue closes in two ways only: the
issue step's sync acts on a closing status on the default branch (R13), or
a pull request in the roadmap's own repository closes it. No skill writes a
closing keyword against a roadmap's own issue except the pull request that
records the roadmap's end. (As first shipped, a work pull request closed
the milestone's issue with `Closes owner/repo#n`, or wrote `Part of
owner/repo#n` for part of a milestone, so an in-flight milestone read as
claimed while that pull request was open. A partial change could then
close a whole milestone from a repository that doesn't hold the roadmap,
and [DESIGN-milestone-issue-placement](../designs/current/DESIGN-milestone-issue-placement.md)
removed it.)

**R13. Issue state follows the checked verdict.** The confirmation step
that already removes a verdict's pending row once the verdict's roadmap
edit reads on the default branch also moves the milestone's issue to the
state the table above gives for the new status, in the same run. So a
confirmed verified verdict closes the issue as completed, or leaves it
closed when a pull request in the roadmap's repository already closed it; a
confirmed drop closes it as not planned; and a confirmed reopen or
changes-needed verdict reopens it if it was closed. A dispatch never
changes it, and neither does the merge of a work pull request. When moving
the issue fails, the confirmation still completes and prints the failure
with its way forward, and the agreement check (R14) reports the
disagreement until it is repaired.

**R14. Agreement can be checked and restored.** The issue step's read-only
check reports each milestone whose issue state differs from the table
above for its status on the default branch, each unfinished milestone
with no issue, and a roadmap issue whose state differs from R15. Its repair
moves each reported issue to the state the table gives and nothing else.
A milestone reading In progress whose issue was closed by the merge of a
pull request in the roadmap's repository that names it with a closing
keyword is reported as awaiting its verdict, not as a disagreement; one
closed any other way is a disagreement. The repair never closes an issue
whose milestone has an open status, and never reopens one whose milestone
has a closing status.

**R15. The roadmap's issue follows the roadmap.** The roadmap's issue is
closed when the roadmap reads Done on the default branch, whether by the
author's transition or by the completion cascade, and open while it reads
Active. A roadmap in any other status has no expected issue state, and the
agreement check skips its issue.

**R16. The completion cascade.** The cascade that deletes a finished
roadmap once every issue it references is closed does not count the
roadmap's own issue as blocking. When it deletes the roadmap it closes the
roadmap's issue only if no open pull request closes that issue; when one
does, that pull request's merge closes it. It counts each recorded milestone issue among those that must be
closed first. Milestone roadmaps stay outside the cascade, as today.

**R17. Starting work without an issue.** A `/work-on` run given a task with
no issue creates an issue first, in the repository it is working in, with
the task's first line as the title and the task text as the body, and then
runs as an issue-backed run on that issue. When it can't create one, it
declines, printing the reason and the command that continues. A
coordinator never dispatches a unit with no issue (R11).

**R18. Roadmaps written before this change.** The first run of the issue
step against an Active roadmap written before this change gives it the
issues R1 and R2 require. An issue the older populate command filed for a
milestone, recorded in the roadmap's generated Implementation Issues table,
is adopted as that milestone's issue when it sits in the roadmap's
repository. One in any other repository is not adopted: a new issue is
created in the roadmap's repository, and the old issue is named in the
output for the author to close. Roadmaps that aren't Active are left alone.

**R19. The older filing command.** `shirabe roadmap populate --issues`
refuses without calling GitHub and names the issue step. The issueless
table and graph it generates are unchanged apart from R20. The
`## Roadmap Issues:` CLAUDE.md header no longer selects a filing mode; a
populate run with the header set behaves as one without it.

**R20. Milestone labels in the generated table.** A milestone heading's
label is the text before the heading's first colon, when it is a run of
letters followed by a run of digits (`TS2`, `M10`). The generated
Implementation Issues table and Dependency Graph name such a milestone by
its label in its own row, in every Dependencies cell and in its graph node,
whatever its title contains, commas and `#` included. The validator accepts
those labels wherever it accepts `F<n>` today.

**R21. A clean place for assignment.** The issue each unit carries in the
pick facts is the one place a later change reads to decide who holds the
unit. Nothing in this feature reads or writes an issue's assignees.

### Non-functional

**R22. Deterministic on the happy path.** Creating, finding, pairing,
checking and syncing issues each run to completion from a plain shell,
with no agent in the loop, when everything works. Each script's header
has a section listing every exit code it returns and the prefix of every
line it prints.

**R23. Every refusal and failure has a way forward.** Each refusal, and
each GitHub or git failure (authentication, permission, network, rate
limit, a missing repository), prints one line naming the operation that
failed and one concrete command or edit that continues the work. A failure
partway through leaves state the next run completes (R9).

**R24. Narrow changes where others will build.** The coordinator's pick
facts script, its workflow template and its roadmap status script are also
changed by later work on assignment and held pull requests. This feature's
changes to them add fields, calls and output lines; they rename or remove
no existing field, and change the meaning of no existing exit code. Their
existing test cases keep their assertions; new behaviour is tested in new
cases.

## Acceptance Criteria

Creation and placement:

- [ ] Activating a test roadmap with three milestones, one Done, creates
  one roadmap issue titled with the roadmap's title in the roadmap's
  repository and two milestone issues, and records all three as
  `owner/repo#n` in the roadmap; no confirmation is asked. (R1, R2, R8, R10)
- [ ] Running the issue step on a Draft roadmap creates no issue. (R1)
- [ ] A milestone that reads Dropped when issues are first created gets no
  issue. (R2)
- [ ] Every unfinished milestone gets its issue in the roadmap's
  repository, including one whose issue field holds a bare `owner/repo`
  naming another repository of the same owner or of another owner; the
  GitHub sub-issues API for the roadmap issue lists each of them, the bare
  value is replaced with the new pointer, and no GitHub call names the
  other repository. (R3, R4)
- [ ] A milestone whose issue field names another owner's repository
  prints no refusal, and its issue is created in the roadmap's repository
  like any other. (R3, R6, R23)
- [ ] A milestone that already records an issue in another repository keeps
  it: no create, no sub-issue link, its line unchanged, and sync still moves
  that issue's state to match the milestone's status. (R3, R4)
- [ ] Each milestone issue's title equals the milestone's title without its
  tag, its body contains the milestone's Outcome and Evidence text, and
  neither contains the roadmap's file path. (R5, R8)
- [ ] The roadmap validator accepts a milestone issue value `owner/repo#n`
  and reports a bare `owner/repo`, an empty value, `#4` and an issue URL.
  (R3)
- [ ] The roadmap issue's body is the roadmap's `theme` text and contains
  no file path. (R5)
- [ ] A milestone added to an Active roadmap after its issues exist gets
  an issue on the next run of the issue step unless it is already
  finished. (R2, R10)
- [ ] Running the issue step by hand, or a coordinator reconcile, on a
  roadmap whose issues all exist creates nothing. (R9, R10)

Visibility:

- [ ] On a private roadmap, every milestone issue is created in the private
  roadmap's repository from R5's text and linked under the roadmap's
  issue; a field line left from the earlier public fields changes neither
  the issue's repository nor its title and body. (R3, R4, R6)
- [ ] A roadmap in an internal repository is paired, not refused. (R6)
- [ ] No run of the issue step reads any repository's visibility, and no
  run prints a refusal other than the two-match refusal. (R6)
- [ ] For a fixture roadmap whose author text contains none of R7's
  patterns, the raw title and body of every issue the feature creates,
  and the title, body and commit message of the pointer pull request, match
  none of them; no label, comment or assignee was added. A milestone whose
  own Outcome names `shirabe` is created with that word intact. (R7)

Idempotence and recovery:

- [ ] Running the issue step a second time on the same roadmap creates no
  issue and makes no edit. (R9)
- [ ] After a milestone's Outcome is edited in the roadmap, no run of the
  issue step, the confirmation or the repair changes that issue's title
  or body, and the roadmap contains no open or closed state for any
  issue. (R8)
- [ ] An issue with the roadmap issue's exact title created by another
  GitHub account is not adopted. (R9)
- [ ] With a milestone issue created but not recorded, the next run records
  the existing issue and creates no second one; the same holds for the
  roadmap's own issue, including when that issue has been closed. An issue
  with the milestone's exact title in another repository is not adopted.
  (R9)
- [ ] With two exact-title matches, the run refuses and names both. (R9,
  R23)
- [ ] Against a stubbed `gh`, each of the five failure classes in R23
  (authentication, permission, network, rate limit, missing repository)
  makes the issue step exit non-zero and print one line naming the failed
  operation and one naming a command; a second run with the stub cleared
  completes the work. (R23)

Coordinator and work:

- [ ] A coordinator started on an Active roadmap whose milestones have no
  issues creates them before its first pick, and its pick facts show an
  `owner/repo#n` issue for every unfinished unit. (R10, R11, R18)
- [ ] The dispatched worker's brief for a paired unit contains no form of
  the unit's issue reference: not `owner/repo#n`, `#n` or its URL, no
  `/work-on` on it, and none of `Closes`, `Fixes`, `Resolves` or `Part
  of`. (R11, R12)
- [ ] A unit whose milestone has no issue is reported by the pick facts as
  missing one, with the command that creates it, and naming it at dispatch
  is refused with that command. (R11, R23)
- [ ] A worker's pull request carrying a milestone's work in a work
  repository carries no closing or `Part of` reference to the milestone's
  issue, and its merge leaves that issue's state unchanged. (R12)
- [ ] No file under `skills/` or `koto-templates/` writes a closing
  keyword before a roadmap's own issue reference. (R12)

Issue state:

- [ ] After a pull request in the roadmap's repository that closes a
  milestone's issue merges, the issue is closed and the agreement check
  reports `awaiting-verdict` for it, not a disagreement; after a confirmed
  verified verdict it stays closed as completed and the check reports
  nothing. (R13, R14)
- [ ] A milestone whose issue is open is closed as completed once its
  confirmed verdict marks it Done or Verified. (R13)
- [ ] After a confirmed reopen the issue is open; after a confirmed
  changes-needed verdict it is open (reopened if a pull request closed
  it); a dispatch of the unit leaves it open; a `roadmap/v4` milestone
  reading Completed has a closed issue, and the agreement check reports
  nothing for it. (R13, R14)
- [ ] A milestone that reads Dropped on the default branch has its issue
  closed as not planned after confirmation. (R13)
- [ ] With moving the issue failing during confirmation, the confirmation
  completes, prints the failure with its way forward, and the agreement
  check then reports that milestone. (R13, R23)
- [ ] With one milestone issue closed by hand while its milestone reads In
  progress, the agreement check reports it and the repair reopens it; with
  an unfinished milestone lacking an issue, the check reports it; with a
  milestone reading Done and its issue open, the repair closes it; with
  the roadmap reading Active and its issue closed, the check reports it
  and the repair reopens it. A repair run never closes an issue whose
  milestone has an open status, never edits a title or body, and a second
  repair run changes nothing. (R14, R15)
- [ ] After a milestone lands and its verdict is confirmed, the agreement
  check run against the default branch reports no findings. (R13, R14)
- [ ] The roadmap's issue is open while the roadmap reads Active and closed
  once it reads Done, both when the author transitions it and when the
  cascade deletes it. (R15, R16)
- [ ] On a feature roadmap whose features are all Done and whose milestone
  issues are all closed, the cascade deletes the roadmap and closes its
  issue, or leaves it to an open pull request that closes it; with one milestone issue open, it does not delete it; a milestone
  roadmap is left alone. (R16)

Starting work, older roadmaps and the older command:

- [ ] `/work-on "<task text>"` with no issue creates an issue in the
  current repository titled with the task's first line and runs
  issue-backed on it; with issue creation failing, it declines with the
  reason and the command that continues. (R17)
- [ ] On an Active roadmap whose generated table lists issues from the
  older command in the roadmap's repository, the issue step adopts them and
  creates only the roadmap's issue; an older issue in any other repository
  is not adopted, a new one is created in the roadmap's repository, and the
  old one is named in the output. A Draft or Done roadmap is left
  untouched. (R18)
- [ ] `shirabe roadmap populate --issues` exits non-zero without calling
  GitHub and names the issue step; a populate run in a repository whose
  CLAUDE.md sets `## Roadmap Issues: required` produces the same output as
  one without the header. (R19)
- [ ] Populating a roadmap whose milestones are labelled `TS1` to `TS4`,
  one titled with a comma and one with `#12`, renders every row,
  Dependencies cell and graph node with its `TS` label, and
  `shirabe validate` passes on the result; a heading whose text before the
  colon isn't letters then digits (`TS-2`) keeps today's rendering. (R20)

Constraints:

- [ ] A test searching the changed files for `assignee`, `--assignee`,
  `--add-assignee` and `--remove-assignee` finds none. (R21)
- [ ] Each new script's header lists its exit codes and output line
  prefixes, and its tests exercise each listed exit code from a plain
  shell. (R22)
- [ ] The existing test cases of the pick facts script, the coordinator
  workflow template and the roadmap status script keep their assertions
  and pass; the new behaviour is asserted only in added cases. (R24)

## Out of Scope

- Taking and releasing a unit by assignment, and showing who holds what.
  A later change builds that; this feature only leaves the issue where it
  will be read (R21).
- Pull requests held open as a claim, review or approval between sets of
  sessions, and taking over a claim that has gone silent. These depend on
  assignment and come after it.
- A manager handing milestones to people. People pick work up from the
  issues; directing them is a separate decision.
- Release, deployment, merge ordering and freezes. They concern how work
  lands, not how it is found.
- A GitHub App, a separate GitHub identity per machine, labels or bot
  comments used as a protocol, and any tracker or web surface. The feature
  uses plain issues and sub-issues so anyone with GitHub can read it.
- Rewriting an issue's text after creation to follow edits to the
  roadmap. A second copy kept in sync would drift (see Decisions).
- Issues for plans' own work items, which `/plan` already governs.
- Milestone issues in any repository but the roadmap's, including under
  another GitHub owner. R3 places every new one in the roadmap's
  repository.
- Publishing a private roadmap's milestone into a public repository by any
  route. A later change may add one, with its own design.
- Moving, closing or re-linking milestone issues already recorded in other
  repositories under the earlier rule.
- Identifying text on pull request bodies the toolkit already writes
  outside this feature, such as scoping and coordination pull request
  record lines. R7 covers what this feature adds.

## Known Limitations

- A milestone of a private roadmap has no public issue. Public readers see
  the work only through the implementation issues and pull requests in the
  public work repositories.
- A roadmap that recorded milestone issues in other repositories under the
  earlier rule keeps a split view until someone moves those issues by hand;
  they are never linked under the roadmap's issue.
- With work pull requests no longer closing it, a milestone issue doesn't
  read as claimed through an open closing pull request.
- An older roadmap with a bare `owner/repo` value on a milestone's issue
  line fails `shirabe validate` until the issue step rewrites it.
- Fixing how prefix labels render changes the generated sections of every
  roadmap that uses them the next time populate runs, so the first roadmap
  edit after the change carries that churn.

## Decisions and Trade-offs

**Who creates the issues, and when.** Activation creates them, and the
coordinator's start or reconcile creates any that are missing. Considered:
only a person running a command (the populate model), which leaves roadmaps
with no issues whenever nobody remembers; only the coordinator, which
leaves a roadmap nobody coordinates invisible. Activation is the moment the
roadmap becomes something people work from, and the coordinator catch-up
covers roadmaps written before this change and milestones added by a
verdict's follow-ups. Treating activation as the approval follows from the
rule that every roadmap is an issue; a separate prompt would be a second
approval of the same thing.

**How a roadmap and its issues stay paired without copying each other.**
The roadmap records issue references; the issue carries its own text and
nothing else from the roadmap; only open or closed is kept in agreement, and
only from the roadmap to the issue. Considered: the issue naming the
roadmap (leaks a private path and dangles once the cascade deletes the
roadmap); matching by title search (fuzzy, lagging and not deterministic);
mirroring Outcome, Evidence and Status into the issue and keeping them in
sync (a second copy that drifts). Title matching survives only as the
recovery for an interrupted creation, scoped to one parent's children.

**Where milestone issues live when the work is built elsewhere.** In the
roadmap's repository, each as a sub-issue of the roadmap's issue, whatever
repository the work lands in. Considered: a list of issue links in the
roadmap issue's body, which the toolkit would have to rewrite as milestones
change and which reads as a second copy; and each milestone issue in the
repository where its work happens, which is how this feature first
shipped. That second option made the author guess, before any work
started, where each milestone's work would go; it left the roadmap issue
unable to list milestones in a repository of another visibility; and it
let a work pull request close a milestone it didn't own.
[DESIGN-milestone-issue-placement](../designs/current/DESIGN-milestone-issue-placement.md)
replaced it with the roadmap's repository.

**What happens to roadmaps written before this.** The same creation step
runs on first use and adopts issues the older command filed. Considered: a
one-time bulk migration (touches roadmaps nobody is working, and needs its
own approval); leaving old roadmaps issueless (keeps two kinds of roadmap
forever).

**Visibility isn't read.** Every milestone issue lives in its roadmap's
repository, so it has the roadmap's visibility without the issue step
reading any. As first shipped, the step read visibility from GitHub on
every run, refused a public roadmap that named a private repository
(the roadmap would have recorded `owner/private-repo#n`, naming a private
repository in a public document), and rejected declaring visibility in the
roadmap because a declaration can go stale and a wrong one is a leak. The
placement design removed the reads along with the per-milestone target.

**When a milestone issue closes.** Through the issue step's sync once the
checked verdict's status reaches the default branch, or through a pull
request in the roadmap's own repository; never through a work pull request
elsewhere. The merge-closed agreement rule stays for a pull request in the
roadmap's repository, which can close a milestone issue before its verdict
lands. As first shipped, the issue closed on the merge of the pull request
carrying the milestone's work, through its closing keyword, so an
in-flight milestone had an open pull request closing its issue, the signal
later claim work reads. That let a partial change close a whole milestone,
from a repository that doesn't hold the roadmap that says what done means,
and [DESIGN-milestone-issue-placement](../designs/current/DESIGN-milestone-issue-placement.md)
dropped it.

**Linking.** Every milestone issue the step creates or adopts is linked
under the roadmap's issue, with no visibility comparison, since both live
in one repository. An issue recorded in another repository under the
earlier rule is never linked, because it may be a public issue made from a
private roadmap, and linking it would put a private parent on a public
issue. As first shipped, a public milestone issue under a private roadmap
was paired only through the roadmap's pointers; a sub-issue link was
rejected then because it could put a private issue's existence, and
possibly its title, on a public page and timeline.

**Starting work with no issue.** `/work-on` creates the issue before it
opens its run, because a run can't change from a free-form task to an
issue-backed one once it has started. Considered: declining every
free-form task, which pushes the same step onto the person with no gain.

**The older populate command.** Its filing mode is retired rather than
repaired: it would have to learn a roadmap issue, placement, parent
relations and adoption, which is the whole new step. Its issueless table
stays and gets the label fix.

## Downstream Artifacts

- Design: `docs/designs/current/DESIGN-roadmap-milestone-issues.md` (planned)
