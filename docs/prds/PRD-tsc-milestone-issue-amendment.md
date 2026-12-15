---
schema: prd/v1
status: In Progress
problem: |
  A roadmap's milestone issues are opened wherever a per-milestone line says
  the work will land, a private roadmap can publish a milestone into a public
  repository, and a milestone is linked under the roadmap issue only when the
  two repositories share a visibility. The roadmap issue doesn't show all its
  milestones, and a work pull request in another repository closes a
  milestone it doesn't own.
goals: |
  Every milestone issue of a roadmap lives in the roadmap's repository as a
  sub-issue of the roadmap issue, whatever the roadmap's visibility. Work
  pull requests elsewhere never name or close it; the roadmap's own
  repository decides when a milestone is done. The author answers no
  placement question, and running the issue sync again changes nothing.
absorbed:
  - docs/briefs/BRIEF-tsc-milestone-issue-amendment.md
---

# PRD: Milestone issues live with their roadmap

## Status

In Progress

Absorbed [BRIEF-tsc-milestone-issue-amendment](docs/briefs/BRIEF-tsc-milestone-issue-amendment.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists because a roadmap's milestone issues end up spread
across repositories, chosen one milestone at a time: the roadmap issue
doesn't show all its milestones, a work pull request in another repository
closes a milestone it doesn't own, and the author has to say where work
lands before anyone knows.

The outcome wanted is a roadmap issue with every milestone beneath it in
the roadmap's repository, a milestone that closes only through that
repository, and an author who is never asked where work lands. The
journeys behind it (a maintainer following a roadmap from GitHub, an
author activating a roadmap whose work spans repositories, a coordinator
handing a milestone to a worker elsewhere, an owner re-running the sync)
are the User Stories below, and the brief's boundary is the Requirements
and the Out of Scope list.

## Problem Statement

shirabe pairs every unfinished milestone of an Active roadmap with a GitHub
issue, and the roadmap with one of its own. The tool that does it,
`roadmap-issues.sh ensure`, opens a milestone's issue in the repository the
milestone's `**Issue:** owner/repo` line names, or in the roadmap's own
repository when there's no such line. A private roadmap's milestone that
names a public repository is published there from two author-written fields,
`**Public title:**` and `**Public text:**`, after a leak check. A milestone
issue is linked as a sub-issue of the roadmap issue only when both
repositories have the same visibility. When the coordinator dispatches a
milestone, the worker's brief names the milestone issue, tells the worker to
run `/work-on` on it, and tells the worker's pull request to carry a closing
reference to it.

Each piece has a cost. A maintainer opening the roadmap issue sees only the
milestones that landed in a repository of the same visibility; the rest sit
elsewhere with no link back. The author has to decide, while writing the
roadmap and before any work starts, which repository each milestone's work
will land in, and the guess is fixed once the issue exists. A merged work
pull request in another repository closes the milestone issue, so a change
that covers part of a milestone marks the whole milestone closed, in a
repository that doesn't hold the roadmap that says what done means. And the
publish route is the one place where an issue can be more visible than the
roadmap it belongs to, held safe only by a text check.

This amends the milestone-issue behavior that shipped in pull request
#2705. Its requirements document
(`docs/prds/PRD-roadmap-milestone-issues.md`) and design (`docs/designs/current/DESIGN-roadmap-milestone-issues.md`) still
describe the old placement and have to change with the code.

## Goals

A maintainer finds every milestone beneath the roadmap issue in the
roadmap's repository, a milestone closes only through the roadmap's own
repository, and the author never says where work lands. Two more goals
follow from it:

- An issue is never more visible than its roadmap, by construction rather
  than by a check on the text.
- The existing requirements, design and tests describe the new placement, so
  nobody reading them later rebuilds the old one.

## User Stories

The first four are the framing's journeys; the last came from research.

- As a maintainer following a roadmap from GitHub, I want every unfinished
  milestone listed as a sub-issue of the roadmap issue in the roadmap's
  repository, so that I don't have to search other repositories to see how
  far the roadmap has come.
- As a roadmap author activating a roadmap whose work will be built in other
  repositories, I want to be asked nothing about where any milestone lands,
  so that I write milestones and nothing else.
- As a coordinator handing a milestone to a worker in another repository, I
  want the worker's brief and pull request to leave the milestone issue
  alone, so that merging one piece of work doesn't close the milestone.
- As an owner re-running the issue sync after an edit or a failed run, I
  want it to find what already exists and create nothing twice, so that I
  can run it whenever I'm unsure.
- As the owner of a roadmap that already recorded milestone issues in other
  repositories under the old rule, I want the next sync to leave those
  issues where they are and keep their states in step with the roadmap, so
  that the amendment doesn't move, duplicate or re-link issues people
  already watch.

## Requirements

A few terms: a milestone is **paired** when its `**Issue:**` line records an
issue (`owner/repo#n`), and **unpaired** otherwise. The **roadmap's
repository** is the one `--repo` names, else the one `gh repo view`
resolves from the roadmap file's directory, the rule `ensure` uses today.
The **caller** is the GitHub login `gh` is authenticated as.

### Functional

**R1. Milestone issues are created in the roadmap's repository.** When
`ensure` creates or adopts an issue for an unfinished, unpaired milestone,
the target is the roadmap's repository, for public, private and internal
repositories alike. Nothing in the roadmap document changes the target.

**R2. Every created milestone issue is a sub-issue of the roadmap issue.**
After `ensure` creates or adopts a milestone issue, it links the issue as a
sub-issue of the roadmap's issue. No visibility comparison is made. An
adopted issue that already has a parent keeps it, and no link call is made
for it. When the link call fails, the pointer is still recorded, `ensure`
prints `failed link <TAG> <owner/repo#n> -- <command>` and exits 4, as it
does today.

**R3. The `**Issue:**` line only records.** A milestone's `**Issue:**` line
holds the recorded pointer, `owner/repo#n`. Any other value (a bare
`owner/repo`, an empty value, `#n` alone, a URL) no longer names a
repository: `ensure` treats the milestone as unpaired, creates its issue in
the roadmap's repository, and rewrites the line with the new pointer.
`shirabe validate` reports a milestone `**Issue:**` value that isn't
`owner/repo#n` as an FC21 error whose message says the line records the
issue `ensure` makes in the roadmap's repository. The rule covers milestone
sections only; the roadmap's frontmatter `issue:` keeps its current check.

**R4. The private-to-public route is gone.** `ensure` reads no
`**Public title:**` or `**Public text:**` field and runs no leak check.
`check` no longer prints `leak-drift`. The refusal reasons `owner`,
`visibility`, `public-field-missing` and `leak:<rule>` no longer exist, and
`ensure` no longer refuses a roadmap because of its repository's
visibility. `ambiguous` is the one refusal left. The validator no longer
recognizes the two public fields; a leftover line is an ordinary
unrecognized field line.

**R5. Adoption searches only the roadmap's repository.** Before creating a
milestone issue, `ensure` adopts an existing one only from the roadmap's
repository: a legacy `## Implementation Issues` entry pointing there, or the
one issue, open or closed, that the caller opened there with exactly the
milestone's title. Two or more such issues refuse the milestone as
`ambiguous`, naming each. A legacy entry pointing at any other repository
is reported `not-adopted <TAG> <owner/repo#n>` and a new issue is created in
the roadmap's repository.

**R6. Re-running is idempotent.** Run again on a roadmap whose unfinished
milestones are all paired, and whose issues in the roadmap's repository are
all linked, `ensure` and `sync` create no issue, make no sub-issue link
call, edit no roadmap line and open no pointer pull request. Pointers in
other repositories (R7) don't count against this. A recorded issue in the
roadmap's repository that is nobody's sub-issue (a link that failed
earlier) is linked on the next `ensure` or `sync`.

**R7. Pointers recorded under the old rule stay as they are.** A milestone
whose `**Issue:**` line already records an issue in another repository
keeps it. `ensure` doesn't move, recreate or re-adopt it, doesn't rewrite
its line, and doesn't link it. `check` and `sync` keep reading its state and
holding it to the milestone's status, as for any recorded issue.

**R8. A worker's brief doesn't name the milestone issue.** The brief the
coordinator renders for a roadmap unit contains no form of the milestone
issue's reference (`owner/repo#n`, `#n`, or its URL), no `/work-on` command
on it, no `Closes`, `Fixes` or `Resolves` line, and no `Part of` line. The
worker's pull request in a work repository therefore has nothing telling it
to name or close the milestone issue. Its own implementation issue, when it
has one, lives in the work repository, as `/plan` and free-form `/work-on`
already file it.

**R9. The pick still needs a paired unit.** The coordinator still offers
only paired roadmap units, `dispatch-worker.sh` still refuses an unpaired
one with `refused: unit <TAG> has no issue; run roadmap-issues.sh ensure
<roadmap>`, and the claim and take reads still read the milestone issue.

**R10. The roadmap's repository closes a milestone issue.** A milestone
issue closes in two ways only. `sync` closes it when the milestone's status
on the default branch is one the status table closes (Done, Shipped,
Closed, Completed and Verified as completed; Dropped as not planned), which
happens after a verdict's roadmap edit lands. Or a pull request in the
roadmap's own repository closes it. The existing agreement rule stays: an
In progress milestone whose issue a merged pull request closed reads as
`awaiting-verdict` in `check`, and `sync --confirmed` leaves it closed after
a verdict that closes the milestone and reopens it after one that doesn't.
Docs and script comments describe that pull request as one in the roadmap's
repository, not as the one carrying the milestone's work.

**R11. /roadmap asks nothing about where work lands.** No `/roadmap` phase,
prompt or format guidance asks the author for, or documents, a landing
repository, a per-milestone target or public fields.

**R12. The earlier requirements and design describe the new placement.**
`PRD-roadmap-milestone-issues.md` and `DESIGN-roadmap-milestone-issues.md`
are amended in place, in the same pull request as the code. In the PRD:
the goals, R3, R4, R5, R6, R7, R9, R11, R12, R13, R14 and R18, the
status-table In progress row, the stories about landing repositories and
public readers, the placement, visibility, coordinator and issue-state
acceptance criteria, and the decisions on where issues live, linking across
visibility and when a milestone issue closes. In the DESIGN: the `decision`
and `rationale` frontmatter, Decisions 1, 3, 4, 5 and 6, Decision Outcome,
the components, roadmap fields, refusal reasons, brief input and data flow
in Solution Architecture, Implementation Approach phases 2 and 4, Security
Considerations and Consequences. Both keep their statuses (Done, Current)
and paths.

**R13. Tests pin the new placement and nothing pins the old.** Tests,
fixtures, script cases and evals that assert the override, the publish
route, the visibility-match link rule, the leak check, `leak-drift`, or a
brief telling a worker to close the milestone issue are removed or
rewritten. A test runs `ensure` on a roadmap with at least two milestones
whose `**Issue:**` lines name other repositories and shows every milestone
issue created in the roadmap's repository as a sub-issue of the roadmap
issue.

### Non-functional

**R14. Nothing written identifies a tool, a fleet or a run.** Issue titles
and bodies, pull request titles and bodies, and commit messages the changed
code writes contain none of `shirabe`, `koto`, `niwa`, `claude`,
`roadmap-issues`, `coordinator`, `worker`, `fleet`, or a run id.

**R15. No reads of other repositories to place or link.** `ensure`,
`check` and `sync` make no GitHub call that reads a repository's visibility
(`gh api repos/<owner>/<repo>` or equivalent), for any repository, and no
call against a repository other than the roadmap's except reading and
setting the state of an issue recorded there (R7).

## Acceptance Criteria

Placement and linking:

- [ ] `ensure` on a public roadmap with M1 unpaired and M2 carrying
  `**Issue:** acme/secret` creates both milestone issues in the roadmap's
  repository, links each under the roadmap issue, records
  `**Issue:** <roadmap-repo>#n` on each, and the stub's call log has no call
  naming `acme/secret`. (R1, R2, R3, R13, R15)
- [ ] The same run with M2 carrying `**Issue:** other/widgets` (another
  owner) behaves the same, prints no `refused` line and exits 0. (R1, R4)
- [ ] `ensure` on a private roadmap whose M2 carries a bare public
  repository and `**Public title:**`/`**Public text:**` lines creates M2's
  issue in the roadmap's repository with the Outcome and Evidence as its
  body, links it, and neither the title nor the body contains the public
  fields' text. (R1, R2, R4)
- [ ] With `--repo` given, issues land in that repository; without it, in
  the repository `gh repo view` resolves from the roadmap's directory. (R1)
- [ ] `ensure` on a roadmap in an internal repository pairs it rather than
  refusing it. (R4)
- [ ] An adopted issue that already has another parent keeps it: the call
  log shows no sub-issue POST for it. (R2)
- [ ] When the stub fails the sub-issue POST, `ensure` records the pointer,
  prints `failed link`, exits 4, and the next `ensure` links it. (R2, R6)
- [ ] The stub's call log for `ensure`, `check` and `sync` over every case
  above contains no `repos/<owner>/<repo>` visibility read. (R15)

Adoption and refusals:

- [ ] An issue the caller opened with exactly M2's title in another
  repository isn't adopted; one in the roadmap's repository is, printing
  `adopted M2 <roadmap-repo>#n`. (R5)
- [ ] Two such issues in the roadmap's repository print `refused M2
  ambiguous` naming both, and exit 2. (R4, R5)
- [ ] A legacy `## Implementation Issues` entry pointing at the roadmap's
  repository is adopted; one pointing at another repository prints
  `not-adopted` and a new issue is created in the roadmap's repository. (R5)
- [ ] No run over any fixture prints `refused` with `owner`, `visibility`,
  `public-field-missing` or `leak:`, and `check` prints no `leak-drift`. (R4)

Re-runs and older roadmaps:

- [ ] A second `ensure` on the roadmap from the first criterion prints only
  `unchanged` lines, makes no create or sub-issue POST, and leaves the
  roadmap file byte-for-byte unchanged. (R6)
- [ ] A milestone recording `acme/build-kit#5` (another repository, no
  parent) is left as is by `ensure`: no create, no sub-issue POST, its line
  unchanged. `sync` moves its state to match its status. (R7)

Validator and documents:

- [ ] `shirabe validate` reports FC21 on milestone `**Issue:**` values
  `acme/search`, an empty value, `#4` and an issue URL, and accepts
  `acme/search#4`. (R3)
- [ ] `shirabe validate` doesn't report a repeated `**Public title:**`
  line. (R4)
- [ ] Outside test fixtures that exercise ignored public fields, `git grep`
  over `skills/roadmap`, `skills/coordinate`, `scripts/cases`,
  `crates/shirabe-validate` and the two amended documents finds none of
  `Public title`, `Public text`, `leak-drift`, `public-field-missing`,
  `landing repository`, `where its work lands` or `where the work lands`.
  (R4, R11, R12, R13)
- [ ] The `/roadmap` phase files ask no question about a repository. (R11)
- [ ] Each item R12 lists in the two documents no longer states the
  landing-repository target, the `**Issue:** owner/repo` override, the
  publish route, visibility-matched linking or a worker pull request closing
  the milestone issue; the documents keep statuses Done and Current and
  their paths, and `shirabe validate --lifecycle .` passes. (R12)

Coordinator:

- [ ] A brief rendered for a paired roadmap unit whose issue is
  `acme/widgets#42` contains none of `acme/widgets#42`, `#42`, the issue's
  URL, `/work-on acme/widgets#42`, `Closes`, `Fixes`, `Resolves` or
  `Part of`. (R8)
- [ ] Dispatching an unpaired unit is refused with `refused: unit <TAG> has
  no issue; run roadmap-issues.sh ensure <roadmap>`, as the existing
  dispatch-worker test asserts. (R9)
- [ ] `sync` closes a milestone issue as completed once the roadmap marks
  the milestone Done, and as not planned once it marks it Dropped. (R10)
- [ ] `check` on an In progress milestone whose issue a merged pull request
  in the roadmap's repository closed prints `awaiting-verdict`, and
  `sync --confirmed` after a closing verdict leaves it closed. (R10)

Text:

- [ ] Over every fixture run above, the pointer pull request's title, body
  and commit message, and every milestone issue's title and body, contain
  none of the strings R14 lists. (R14)

## Out of Scope

- Holding a milestone open through a draft pull request in the roadmap's
  repository, and the edit that marks it done. A separate change builds
  that; R10 keeps the merge-closed agreement rule so this change doesn't
  block it.
- Publishing a private roadmap's milestone into a public work repository by
  any route. A later change may add one.
- Where implementation issues are filed. `/plan` and free-form `/work-on`
  keep filing them in the work repositories.
- Moving, closing or re-linking milestone issues already recorded in other
  repositories (R7).
- The claim rules that read closing pull requests. They keep working; work
  pull requests simply stop producing that signal for milestone issues.

## Known Limitations

- A milestone of a private roadmap has no public issue at all until a later
  change adds a way to publish one. Public readers see the work only through
  the implementation issues and pull requests in public work repositories.
- A roadmap that recorded issues in other repositories under the old rule
  keeps a split view until someone moves those issues by hand.
- With work pull requests no longer closing it, a milestone issue reads as
  claimed through its assignee and the roadmap issue, not through an open
  closing pull request.
- An existing roadmap with a bare `**Issue:** owner/repo` line fails
  `shirabe validate` until the line is removed or `ensure` rewrites it.

## Decisions and Trade-offs

**A bare `**Issue:** owner/repo` line is an error, and `ensure` overwrites
it.** Alternatives: keep accepting it silently, or have `ensure` refuse the
milestone. Silent acceptance leaves a line that looks like it does something
and doesn't. A refusal would stall activation over a line that no longer
matters. Reporting it in the validator tells the author, and `ensure`
rewriting it with the real pointer means no run is blocked by it.

**Link repair only touches issues in the roadmap's repository.** GitHub
allows sub-issue links across repositories of one owner, so repair could
link legacy cross-repository pointers too. It doesn't, because a legacy
pointer may be a public issue made from a private roadmap, and linking it
now would put a private parent on a public issue. Every issue this change
creates is in the roadmap's repository, so the rule loses nothing.

**The merge-closed agreement rule stays.** It could go, since work pull
requests no longer close milestone issues. It stays because a pull request
in the roadmap's repository may still close one, and the separate change
that holds a milestone through a draft pull request there relies on it.

**The pick still requires a milestone issue.** The brief no longer names
the issue, so the requirement could be dropped. It stays because the claim
and take reads use the milestone issue to tell whether a unit is held.

**The earlier documents are amended, not replaced.** The PRD format allows
a new PRD with the old one marked Done; the design format would need a
successor and an archive move. Amending in place keeps one current
description and the paths other documents cite.
