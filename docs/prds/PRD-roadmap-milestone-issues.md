---
schema: prd/v1
status: In Progress
problem: |
  A roadmap's milestones exist only as headings in a markdown file. Anyone
  who can't read that file, or can't reach the session driving it, finds
  nothing on GitHub saying a unit exists or how far it has come; the
  coordinator picks headings, the default planning path often leaves a pull
  request with no issue to reference, and the one command that files
  roadmap issues files them in the wrong place and leaks the file's path.
goals: |
  Every Active roadmap and each of its unfinished milestones is a GitHub
  issue that reads on its own, in the repository where its work lands. The
  skills that pick and drive work start from those issues, an issue's state
  follows the same checked verdict that moves the roadmap, and nothing the
  toolkit writes leaks a private document or identifies the tool.
absorbed:
  - docs/briefs/BRIEF-roadmap-milestone-issues.md
---

# PRD: Roadmap and milestone issues

## Status

In Progress

Absorbed [BRIEF-roadmap-milestone-issues](docs/briefs/BRIEF-roadmap-milestone-issues.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because a roadmap's milestones live only as headings in
a document, so anyone who can't read that document or reach the session
driving it finds nothing on GitHub saying a unit exists or how far it has
come, and the one command that files roadmap issues files them in the wrong
place and names the document in each body.

The outcome wanted is a roadmap that is one issue with one issue beneath it
per unfinished milestone, each readable on its own and living where its
work lands; a coordinator whose picks name issues; a session that never
starts work without one; and issue states that follow the same checked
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
populate --issues`, files every milestone's issue in the repository it runs
from rather than where the work lands, creates no issue for the roadmap,
and writes the roadmap's file path into each body. For a roadmap kept in a
private repository whose work lands in a public one, that is the wrong place
and a leak. The same command's generated table also renders a milestone
labelled with a short prefix (`TS2`) as `F2` when its title holds a comma,
and names every dependency by position (`F1`) instead of by label.

## Goals

A maintainer opens a roadmap's issue and sees one issue beneath it for each
milestone that isn't finished. Each says what the milestone delivers and how
anyone will know it's done, without the roadmap document, and lives where
its work lands.

A manager session asked for its next unit names an issue. A session asked
to start work that has no issue creates the issue first or declines.

When a milestone's checked verdict lands, its issue closes; when it is
reopened, its issue reopens. The roadmap's progress on the default branch
and its issues agree, and the check that says so runs as part of the
toolkit's own steps rather than as something a person remembers.

Nothing the toolkit writes into a public issue links to or names a private
document, and no issue or pull request text the toolkit writes for this
feature carries anything that identifies a tool, a set of sessions or a
run.

## User Stories

- As a maintainer who wasn't part of the planning, I want to open a
  roadmap's issue and see one issue per unfinished milestone, each readable
  on its own, so that I can follow the roadmap from GitHub alone.
- As a teammate on another machine who can't message the session driving a
  roadmap, I want each milestone to be an issue in the repository I work
  in, so that I can see what exists and what is finished without asking.
- As a manager session driving a roadmap, I want my pick to name the
  milestone's issue and my worker's brief to carry it, so that the worker's
  pull request references it and anyone watching GitHub sees which unit is
  in motion.
- As a roadmap author whose roadmap is private and whose work lands in a
  public repository, I want to write each milestone's public title and text
  once, in the roadmap, and have the toolkit refuse anything that would
  leak, so that I decide exactly what the public reads.
- As a reader of a public repository, I want an issue created from a
  private roadmap to state its own reason in plain words, so that I learn
  what the work is without being pointed at a document I can't open.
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
  matches `see M1.` but not `M10`, and the repository name `vision`
  matches `the vision repo` but not `envisioned`.
- **A finished milestone** is one whose status is a closing status.

**Issue state for each milestone status:**

| Milestone status on the default branch | Its issue |
|---|---|
| Not started | open |
| In progress | open, or closed by the merge of a pull request carrying the milestone's work while its verdict is owed |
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

**R3. Where a milestone's issue lives.** A milestone's issue lives in the
repository where its work lands. The roadmap author names that repository
with an optional per-milestone field in the roadmap document; with no such
field it is the roadmap's own repository. The field's syntax is the
design's to choose, and the roadmap validator accepts it. A repository
under a different GitHub owner than the roadmap's is refused for that
milestone, with the reason and the way forward (R23), and the other
milestones proceed.

**R4. Beneath the roadmap.** Each milestone issue whose repository has the
same visibility as the roadmap's is a sub-issue of its roadmap's issue,
using GitHub's own sub-issue relation, including when the two issues live
in different repositories of one owner. Reading the roadmap issue's
sub-issues through GitHub's API returns every such milestone issue the
roadmap records. A public milestone issue under a private roadmap is never
linked as a sub-issue: the two are paired only through the roadmap's
pointers, and nothing the toolkit writes in the private repository names
the public issue.

**R5. Readable on its own.** A milestone issue's title is the milestone's
title without its roadmap tag, and its body holds the milestone's Outcome
and Evidence text, under plain headings saying what the milestone delivers
and how its completion will be seen. A roadmap issue's body holds the
roadmap's `theme` frontmatter text. When R6 applies, the author's
public title and text take the place of all of these.

**R6. Visibility.** The rule depends on where the roadmap and the issue
live, read from GitHub when the issue step runs:

| Roadmap's repository | Milestone issue's repository | Rule |
|---|---|---|
| public | public | R5's text, no extra check |
| private | private | R5's text, no extra check |
| private | public | the author's public title and text, which must pass the leak check |
| public | private | refused: a public roadmap would record a private repository |
| either | internal, or visibility unreadable | refused, with the way forward |

The author writes the public title and text in an optional per-milestone
field of the roadmap; its syntax is the design's to choose, and the roadmap
validator accepts it. A milestone in the private-to-public row with no such
field, or whose text fails the leak check, is refused with the reason and
the way forward, and the other milestones proceed.

**The leak check** refuses public title or text that contains any of:
a substring `docs/`; a token ending `.md`; a match for the roadmap
repository's name, as `owner/repo` or as the bare repository name; a
substring naming a URL into the roadmap's repository; a `#n` issue
reference; or a match for the milestone's own or any sibling milestone's
roadmap tag. A bare `#n` is refused because in a public issue it would
resolve against the public repository, not the one the author meant.

**R7. Nothing identifies the tool or the run.** The text this feature
composes itself (everything in an issue title or body other than the
author's words copied from the roadmap, and the issue reference lines it
adds to pull request bodies) contains none of: the substring `<!--`; a match for
`shirabe`, `koto` or `niwa`; a `/` immediately followed by the name of a
skill in this repository's `skills/` directory; a run of 32 hexadecimal
characters; a match for `req-` followed by letters, digits and `-`; or a
match for the name of any koto session open when the text was written.
The feature adds no label, posts no comment, and sets no assignee.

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
next run, which looks for the issue by its exact R5 or R6 title and adopts
it instead of creating a second one. For a milestone it looks among the
issues in its target repository, open and closed, created by the same
GitHub account; for the roadmap's own issue, among every issue in the
roadmap's repository, open and closed, created by the same GitHub account. Two or more exact matches are refused with every
candidate named.

**R10. When issues are created.** The issue step runs, creating what is
missing, in three places: when a roadmap becomes Active, as part of that
transition; on each coordinator start or reconcile against an Active
roadmap; and when a person runs it by hand. The transition to Active is
the approval: the step asks no separate confirmation.

**R11. The coordinator's unit names its issue.** Each unit in the
coordinator's pick facts carries its milestone's issue as `owner/repo#n`.
A unit with no issue is never dispatched: the pick facts report it as
missing an issue, with the command that creates it, and naming it at
dispatch is refused with the same way forward. The worker's brief carries
the milestone's issue.

**R12. Work closes the milestone issue it carries.** A pull request that
carries a milestone's work closes the milestone's issue with
`Closes owner/repo#n`, so an in-flight milestone reads as claimed while
the pull request is open. A pull request that carries only part of a
milestone writes `Part of owner/repo#n` instead. No skill writes a closing
keyword against a roadmap's own issue except the pull request that records
the roadmap's end.

**R13. Issue state follows the checked verdict.** The confirmation step
that already removes a verdict's pending row once the verdict's roadmap
edit reads on the default branch also moves the milestone's issue to the
state the table above gives for the new status, in the same run. The
merge of the pull request that carries the milestone's work closes the
issue; the verdict decides everything after that. So a confirmed verified
verdict leaves it closed as completed, a confirmed drop sets its reason to
not planned, and a confirmed reopen or changes-needed verdict reopens it.
A dispatch never changes it. When moving the issue
fails, the confirmation still completes and prints the failure with its way
forward, and the agreement check (R14) reports the disagreement until it
is repaired.

**R14. Agreement can be checked and restored.** The issue step's read-only
check reports each milestone whose issue state differs from the table
above for its status on the default branch, each unfinished milestone
with no issue, and a roadmap issue whose state differs from R15. Its repair
moves each reported issue to the state the table gives and nothing else.
A milestone reading In progress whose issue was closed by the merge of a
pull request that names it with a closing keyword is reported as awaiting
its verdict, not as a disagreement; one closed any other way is a
disagreement. The repair never closes an issue whose milestone has an
open status, and never reopens one whose milestone has a closing status.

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
is adopted as that milestone's issue when R3 and R6 would allow an issue
there. When they wouldn't (another owner, or a public issue for a private
roadmap), it is not adopted, a new issue is created where R3 and R6 say,
and the old issue is named in the output for the author to close. Roadmaps
that aren't Active are left alone.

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
- [ ] A milestone with no repository field gets its issue in the roadmap's
  repository; one naming another repository of the same owner gets its
  issue there, and the GitHub sub-issues API for the roadmap issue lists
  it when the two share a visibility; a public milestone issue under a
  private roadmap is not listed, and no title, body or commit message the
  toolkit writes in the private repository contains its reference. (R3, R4)
- [ ] A milestone naming a repository of another owner is refused with a
  line naming the owner mismatch and the edit that fixes it, and the other
  milestones' issues are still created. (R3, R23)
- [ ] Each milestone issue's title equals the milestone's title without its
  tag, its body contains the milestone's Outcome and Evidence text, and
  neither contains the roadmap's file path. (R5, R8)
- [ ] The roadmap validator accepts a roadmap using the repository field
  and the public text field. (R3, R6)
- [ ] The roadmap issue's body is the roadmap's `theme` text and contains
  no file path. (R5)
- [ ] A milestone added to an Active roadmap after its issues exist gets
  an issue on the next run of the issue step unless it is already
  finished. (R2, R10)
- [ ] Running the issue step by hand, or a coordinator reconcile, on a
  roadmap whose issues all exist creates nothing. (R9, R10)

Visibility:

- [ ] For a private roadmap with a milestone landing in a public
  repository: with a public title and text that pass the leak check, the
  issue's title and body are exactly that text; without the field, the
  milestone is refused with the way forward; with text containing a
  `docs/` path, the roadmap repository's name, or a sibling's tag, it is
  refused naming the matched term. (R6, R23)
- [ ] For a public roadmap with a milestone landing in a public repository,
  and for a private roadmap with one landing in a private repository, no
  public text field is needed and the issue is created from R5's text.
  (R6)
- [ ] The leak check, run alone on fixture text, refuses each listed term
  (a `docs/` path, a `.md` name, `owner/repo`, the bare repository name in
  another case, a URL into the repository, `#12`, the milestone's own tag,
  a sibling's tag) and passes text containing `M10` when the tag is `M1`
  and `envisioned` when the repository is `vision`. (R6)
- [ ] A milestone landing in an internal repository is refused with the
  way forward. (R6)
- [ ] For a public roadmap with a milestone naming a private repository,
  the milestone is refused with the way forward. (R6)
- [ ] For a fixture roadmap whose author text contains none of R7's
  patterns, the raw title and body of every issue the feature creates,
  and every issue reference line it adds to a pull request body, match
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
  roadmap's own issue, including when that issue has been closed. (R9)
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
- [ ] The dispatched worker's brief contains the unit's issue reference.
  (R11)
- [ ] A unit whose milestone has no issue is reported by the pick facts as
  missing one, with the command that creates it, and naming it at dispatch
  is refused with that command. (R11, R23)
- [ ] A worker's pull request carrying a milestone's work contains
  `Closes owner/repo#n` for the milestone's issue, and GitHub lists that
  issue among the pull request's closing references while it is open; a
  brief that hands out part of a milestone produces `Part of
  owner/repo#n` instead. (R12)
- [ ] No file under `skills/` or `koto-templates/` writes a closing
  keyword before a roadmap's own issue reference. (R12)

Issue state:

- [ ] After the milestone's pull request merges, its issue is closed and
  the agreement check reports `awaiting-verdict` for it, not a
  disagreement; after a confirmed verified verdict it stays closed as
  completed and the check reports nothing. (R13, R14)
- [ ] After a confirmed reopen the issue is open; after a confirmed
  changes-needed verdict it is open (reopened if the merge closed it); a
  dispatch of the unit leaves it open; a `roadmap/v4` milestone reading Completed has a closed issue, and
  the agreement check reports nothing for it. (R13, R14)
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
  older command in allowed places, the issue step adopts them and creates
  only the roadmap's issue; an older issue in a disallowed place is not
  adopted, a new one is created, and the old one is named in the output.
  A Draft or Done roadmap is left untouched. (R18)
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
- Issues across GitHub owners. GitHub's sub-issue relation doesn't cross
  owners, so R3 refuses them.
- Identifying text on pull request bodies the toolkit already writes
  outside this feature, such as scoping and coordination pull request
  record lines. R7 covers what this feature adds.

## Known Limitations

- The parent and child relation between a private roadmap issue and a
  public milestone issue is believed hidden from people without access to
  the private repository: a third-party probe found the parent reads as
  absent for them, and GitHub documents nothing either way. The page as a
  signed-out reader sees it hasn't been checked. A reference from a private
  repository also shows on a public issue's timeline with its details left
  out, so a reader can tell that something private referenced the issue,
  though not what.
- The creation step's text for a public issue from a private roadmap is
  only as good as what the author wrote; the leak check catches paths,
  repository names, links and issue references, not every private idea.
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

**Where a roadmap's issue lives when its milestones land elsewhere.** In
the roadmap's repository, with each milestone issue in its landing
repository beneath it through GitHub's parent and child relation, which
works across repositories of one owner. Considered: a list of issue links
in the roadmap issue's body, which the toolkit would have to rewrite as
milestones change and which reads as a second copy; filing everything in
the roadmap's repository, which hides the work from the repository where it
happens.

**What happens to roadmaps written before this.** The same creation step
runs on first use and adopts issues the older command filed. Considered: a
one-time bulk migration (touches roadmaps nobody is working, and needs its
own approval); leaving old roadmaps issueless (keeps two kinds of roadmap
forever).

**A public roadmap can't place an issue in a private repository.** The
roadmap would have to record `owner/private-repo#n`, naming a private
repository in a public document. Considered: allowing it and leaving the
reference out of the roadmap, which breaks R8's single record of the
pairing. Visibility is read from GitHub each time the issue step runs
rather than declared in the roadmap, because a declaration can go stale
and a wrong one is a leak.

**When a milestone issue closes.** On the merge of the pull request that
carries the milestone's work, through its closing keyword, with the
checked verdict deciding everything after: it keeps the issue closed, sets
the reason, or reopens it. Considered: closing only at the confirmed
verdict with a non-closing reference on every pull request, which keeps
the merge out of issue state but leaves an in-flight milestone with no
open pull request closing its issue, the signal that later work reads as
a claim.

**Linking across visibility.** A public milestone issue under a private
roadmap is paired only through the roadmap's pointers. Considered: a
sub-issue link, which would put a private issue's existence, and possibly
its title, on a public page and timeline in a way this feature can't
control.

**Starting work with no issue.** `/work-on` creates the issue before it
opens its run, because a run can't change from a free-form task to an
issue-backed one once it has started. Considered: declining every
free-form task, which pushes the same step onto the person with no gain.

**The older populate command.** Its filing mode is retired rather than
repaired: it would have to learn landing repositories, a roadmap issue,
parent relations, private-to-public text and adoption, which is the whole
new step. Its issueless table stays and gets the label fix.

## Downstream Artifacts

- Design: `docs/designs/DESIGN-roadmap-milestone-issues.md` (planned)
