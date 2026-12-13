---
schema: prd/v1
status: Draft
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
upstream: docs/briefs/BRIEF-roadmap-milestone-issues.md
---

# PRD: Roadmap and milestone issues

## Status

Draft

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
and its issues agree with no step a person has to remember.

A reader of a public repository never meets a link to, or a mention of, a
private document in an issue the toolkit created, and no issue or pull
request the toolkit writes carries anything that identifies a tool, a set
of sessions or a run.

## User Stories

- As a maintainer who wasn't part of the planning, I want to open a
  roadmap's issue and see one issue per unfinished milestone, each readable
  on its own, so that I can follow the roadmap from GitHub alone.
- As a manager session driving a roadmap, I want my pick to name the
  milestone's issue and my worker's brief to carry it, so that the worker's
  pull request references it and anyone watching GitHub sees which unit is
  in motion.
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

### Functional

**R1. One issue per Active roadmap.** Every roadmap whose status is Active
has exactly one issue, in the repository that holds the roadmap document.
Draft roadmaps get none.

**R2. One issue per unfinished milestone.** Every milestone of an Active
roadmap whose status does not close it (it isn't Done, Verified or Dropped)
has exactly one issue. A milestone that is already finished when issues are
first created gets none.

**R3. Where a milestone's issue lives.** A milestone's issue lives in the
repository where its work lands. The roadmap author can say which
repository that is for each milestone; when the author says nothing, it is
the roadmap's own repository. A milestone's issue must be under the same
GitHub owner as the roadmap's issue; any other target is refused with the
reason and the way forward.

**R4. Beneath the roadmap.** Each milestone issue appears beneath its
roadmap's issue through GitHub's own parent and child relation between
issues, so a person with access to both sees the roadmap's issue list its
milestones and their progress.

**R5. Readable on its own.** A milestone issue's title and body say what
the milestone delivers and how anyone will know it is done, in words that
don't need the roadmap document. A roadmap issue's body says what the
roadmap is for.

**R6. No private document in public.** An issue created in a public
repository from a roadmap in a private repository names no private file,
path, repository or issue, and carries no link to one. Its text is one the
roadmap author wrote for that purpose. When the roadmap gives no such text,
or the text fails the leak check, creation is refused for that milestone
with the reason and the way forward, and the other milestones proceed.

**R7. Nothing identifies the tool or the run.** No issue title, issue body or
pull request text the toolkit writes for this feature carries a hidden
marker, a tool or skill name, a run or session id, or a name for a set of
sessions. No label, bot comment or assignment is used as part of the
protocol.

**R8. The roadmap records the pairing; the issue doesn't copy the
roadmap.** The roadmap document records which issue is the roadmap's and
which is each milestone's. That record is the only way the toolkit finds
an issue for a roadmap or milestone in normal operation. The issue's text is
written once, when the issue is created, and the toolkit never rewrites it
afterwards; the roadmap never records an issue's open or closed state. The
only thing kept in agreement between the two is whether the issue is open,
and it moves one way: from the roadmap's milestone status to the issue.

**R9. Creating issues is idempotent and recoverable.** Running the creation
step twice creates nothing the first run created. A run interrupted between
creating an issue and recording it in the roadmap is completed by the next
run, which finds the issue it created by exact title among the roadmap
issue's children (or, for the roadmap's own issue, among the repository's
open issues) and adopts it rather than creating a second one. Two or more
exact matches are refused with the candidates named.

**R10. When issues are created.** Issues are created when a roadmap
becomes Active, and on each coordinator start or reconcile against an
Active roadmap that has a milestone without one (a roadmap written before
this change, or a milestone added since). A person can run the same step by
hand. The roadmap becoming Active is the approval: no separate confirmation
is asked.

**R11. The coordinator's unit names its issue.** Each unit the
coordinator's pick sees carries its milestone's issue. A unit with no issue
is never dispatched: the pick reports it as missing an issue, with the step
that creates it, and dispatch refuses it if named. The worker's brief
carries the milestone's issue.

**R12. Work references a milestone issue without closing it.** A pull
request that delivers part or all of a milestone references the milestone's
issue in a form that doesn't close it on merge. No skill writes a closing
keyword against a milestone or roadmap issue.

**R13. Issue state follows the checked verdict.** A milestone's issue
closes when the roadmap edit of a verified verdict is confirmed on the
default branch, and reopens when a reopen edit is confirmed. A
changes-needed verdict leaves it open. A merge, a dispatch, or a milestone
reading Completed (on a `roadmap/v4` roadmap) never changes it. A milestone
that reads Dropped on the default branch has its issue closed as not
planned.

**R14. Agreement can be checked and restored.** A read-only check reports
every milestone whose issue state disagrees with its status on the default
branch, and every unfinished milestone with no issue. A repair step closes
or reopens issues to match the default branch, and only ever moves an issue
toward what the roadmap already says.

**R15. The roadmap's issue closes with the roadmap.** The roadmap's issue
closes when the roadmap reads Done on the default branch, whether that
happens by the author's transition or by the completion cascade.

**R16. The completion cascade.** The cascade that deletes a finished
roadmap once every issue it references is closed treats the roadmap's own
issue as something it closes, not something that blocks it, and counts each
recorded milestone issue among the issues that must be closed first.
Milestone roadmaps stay outside the cascade, as today.

**R17. Starting work without an issue.** A `/work-on` run given a task with
no issue creates the issue first, in the repository it is working in, from
the task as stated, and then runs as an issue-backed run; when it can't
create one, it declines and says why and what to do. A coordinator never
dispatches a unit with no issue (R11).

**R18. Roadmaps written before this change.** The first creation step that
runs against an existing Active roadmap gives it the issues R1 and R2
require. Where an issue for a milestone was filed by the older populate
command and is recorded in the roadmap's generated table, that issue is
adopted, not duplicated, provided it lives where R3 and R6 allow. Roadmaps
that aren't Active are left alone.

**R19. The older filing command.** `shirabe roadmap populate --issues`
no longer files issues: it refuses, naming the step that does. The
issueless table and graph it generates stay. The `## Roadmap Issues:`
CLAUDE.md header no longer selects a filing mode.

**R20. Milestone labels in the generated table.** The generated
Implementation Issues table and Dependency Graph name a milestone that has
a prefix label (`TS2`) by that label, in its own row and in every
Dependencies cell and graph node, and a title with a comma or a `#` no
longer replaces the row's label with a position. The validator accepts
those labels where it accepts `F<n>` today.

**R21. A clean place for assignment.** The issue each unit carries is the
one place a later change reads to decide who holds the unit. Nothing in
this feature reads or writes an issue's assignees.

### Non-functional

**R22. Deterministic on the happy path.** Creating, finding, pairing,
checking and syncing issues run as scripts that need no agent judgement
when everything works. Their output lines and exit codes are documented.

**R23. Every refusal and failure has a way forward.** Each refusal and each
GitHub or git failure prints a documented line naming what failed and the
command or edit that continues the work. A failure partway through leaves
state the next run completes (R9), so a tooling failure never strands the
work.

**R24. Narrow changes where others will build.** The coordinator's pick
facts script, its workflow template, and its roadmap status script are also
changed by later work on assignment and held pull requests. This feature's
changes to them are as small as the requirements allow: added fields and
calls, no restructuring.

## Acceptance Criteria

- [ ] On a test roadmap with three milestones, one Done, activating it
  creates one roadmap issue in the roadmap's repository and two milestone
  issues, each shown as a child of the roadmap issue; the roadmap document
  records all three. (R1, R2, R4, R8, R10)
- [ ] A milestone the author assigns to another repository of the same
  owner gets its issue there; one assigned to a repository of another owner
  is refused with a message naming the owner mismatch and the fix, and the
  other milestones' issues are still created. (R3, R23)
- [ ] Each milestone issue's title and body, read without the roadmap,
  state what the milestone delivers and how its completion will be seen;
  neither contains the roadmap's file path. (R5, R8)
- [ ] For a roadmap in a private repository with a milestone landing in a
  public one: with an author-written public text, the public issue's title
  and body contain no private repository name, no path under `docs/`, no
  link into the private repository and no private issue reference; without
  that text, the milestone is refused with the way forward. (R6)
- [ ] The raw title and body of every issue the feature creates, and the
  body of every pull request a worker opens for a milestone, contain no
  HTML comment, no skill or tool name, no session or run id, and no label
  was added by the feature. (R7)
- [ ] Running the creation step a second time on the same roadmap creates
  no issue and makes no edit. (R9)
- [ ] Interrupting the creation step after an issue is created but before
  the roadmap records it, then running it again, records the existing issue
  and creates no second one; with two exact-title matches it refuses and
  names both. (R9, R23)
- [ ] A coordinator started on an Active roadmap whose milestones have no
  issues creates them during start or reconcile, and its pick facts show an
  issue for every unfinished unit. (R10, R11, R18)
- [ ] Asked for its next unit, the coordinator names the milestone's issue
  as `owner/repo#n`; the dispatched worker's brief contains that reference.
  (R11)
- [ ] A unit whose milestone has no issue is reported by pick as missing
  one, with the command that creates it, and naming it at dispatch is
  refused. (R11, R23)
- [ ] A worker's pull request for a milestone references the milestone
  issue with a non-closing form, and merging it leaves the issue open.
  (R12, R13)
- [ ] After a verified verdict's roadmap edit merges and is confirmed, the
  milestone's issue is closed as completed; before the confirmation it is
  open. (R13)
- [ ] After a confirmed reopen, the issue is open; after a confirmed
  changes-needed verdict, it stays open; on a `roadmap/v4` roadmap a
  milestone reading Completed has an open issue. (R13)
- [ ] With one milestone issue closed by hand while its milestone reads In
  progress, the agreement check reports that milestone, and the repair step
  reopens it. (R14)
- [ ] After a milestone lands and is confirmed, the roadmap's Progress on
  the default branch and the open or closed state of every milestone issue
  agree, as the agreement check reports with no findings. (R13, R14)
- [ ] When the roadmap reads Done on the default branch, its issue is
  closed. (R15)
- [ ] On a feature roadmap whose features are all Done and whose milestone
  issues are all closed, the cascade deletes the roadmap and closes its
  issue; with one milestone issue open, it does not delete it. (R16)
- [ ] `/work-on "<task text>"` with no issue creates an issue in the
  current repository and opens an issue-backed run on it; with issue
  creation failing, it declines with the reason and the next step. (R17)
- [ ] On a roadmap whose generated table already lists issues from the
  older command, the creation step records those issues as the milestones'
  issues and creates only the roadmap's issue. (R18)
- [ ] `shirabe roadmap populate --issues` exits non-zero without calling
  GitHub and names the step that creates roadmap issues. (R19)
- [ ] Populating a roadmap whose milestones are labelled `TS1` to `TS4`,
  one with a comma in its title, renders every row, Dependencies cell and
  graph node with its `TS` label, and `shirabe validate` passes on the
  result. (R20)
- [ ] A search of the changed code finds no read or write of issue
  assignees. (R21)
- [ ] Each script's documented refusals and failures are covered by a test
  that checks the printed way forward. (R22, R23)

## Out of Scope

- Taking and releasing a unit by assignment, and showing who holds what.
  This feature leaves the issue where that will be read (R21) and builds
  none of it.
- Pull requests held open as a claim, review or approval between sets of
  sessions, and taking over a claim that has gone silent.
- A manager handing milestones to people.
- Release, deployment, merge ordering and freezes.
- A GitHub App, a separate GitHub identity per machine, labels or bot
  comments used as a protocol, and any tracker or web surface.
- Rewriting an issue's text after creation to follow edits to the roadmap.
- Issues for plans' own work items, which `/plan` already governs.
- Issues across GitHub owners.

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

**When a milestone issue closes.** On the confirmed roadmap edit of a
checked verdict, the same point at which the milestone's Status reads Done
or Verified. Considered: on the merge of the delivering pull request, which
is how GitHub's closing keywords work and is exactly the shortcut the
verdict exists to prevent; on Completed for `roadmap/v4`, which would close
an issue whose verdict is still owed.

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
