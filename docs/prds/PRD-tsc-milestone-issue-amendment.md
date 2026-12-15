---
schema: prd/v1
status: Draft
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
upstream: docs/briefs/BRIEF-tsc-milestone-issue-amendment.md
---

# PRD: Milestone issues live with their roadmap

## Status

Draft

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

This amends the milestone-issue behavior that shipped recently. Its
requirements document (`docs/prds/PRD-roadmap-milestone-issues.md`) and
design (`docs/designs/current/DESIGN-roadmap-milestone-issues.md`) still
describe the old placement and have to change with the code.

## Goals

The outcome is the one the brief states: a maintainer finds every milestone
beneath the roadmap issue in the roadmap's repository, a milestone closes
only through the roadmap's own repository, and the author never says where
work lands. Two more goals follow from it:

- An issue is never more visible than its roadmap, by construction rather
  than by a check on the text.
- The existing requirements, design and tests describe the new placement, so
  nobody reading them later rebuilds the old one.

## User Stories

The brief's four journeys (a maintainer following a roadmap from GitHub, an
author activating a roadmap whose work spans repositories, a coordinator
handing a milestone to a worker in another repository, and an owner
re-running the sync) are this PRD's stories; the requirements below cite
them by name rather than restating them. One more story comes from the
research:

- As the owner of a roadmap that already recorded milestone issues in other
  repositories under the old rule, I want the next sync to leave those
  issues alone and keep their states in step with the roadmap, so that the
  amendment doesn't move, duplicate or re-link issues people already watch.

## Requirements

### Functional

**R1. Milestone issues are created in the roadmap's repository.** When
`ensure` creates or adopts an issue for an unfinished milestone, the target
is the roadmap's own repository (the one `--repo` names, else the one the
roadmap's directory belongs to), for public and private roadmaps alike.
Nothing in the roadmap document changes the target.

**R2. Every created milestone issue is a sub-issue of the roadmap issue.**
After `ensure` creates or adopts a milestone issue, the issue is a sub-issue
of the roadmap's issue. No visibility comparison is made. An adopted issue
that already has a parent keeps it, as today.

**R3. The `**Issue:**` line only records.** A milestone's `**Issue:**` line
holds the recorded pointer, `owner/repo#n`. A value without an issue number
no longer names a repository: `ensure` treats the milestone as unpaired,
creates its issue in the roadmap's repository, and rewrites the line with
the new pointer. `shirabe validate` reports a milestone `**Issue:**` value
that isn't `owner/repo#n` as an FC21 error whose message says the line
records the issue `ensure` makes in the roadmap's repository.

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
repository: a legacy `## Implementation Issues` entry pointing there, or one
issue the caller opened there with exactly the milestone's title. A legacy
entry pointing anywhere else is reported `not-adopted` as today.

**R6. Re-running is idempotent.** A second `ensure` or `sync` on a roadmap
whose issues and links all exist creates no issue, adds no sub-issue link,
edits no roadmap line and opens no pointer pull request. A recorded issue
that is nobody's sub-issue (a link that failed earlier) is linked on the
next run if it's in the roadmap's repository.

**R7. Pointers recorded under the old rule stay as they are.** A milestone
whose `**Issue:**` line already records an issue in another repository keeps
it. `ensure` doesn't move, recreate or re-adopt it, and doesn't link it.
`check` and `sync` keep reading it and holding its state to the milestone's
status, as for any recorded issue.

**R8. A worker's brief doesn't name the milestone issue.** The brief the
coordinator renders for a roadmap unit contains no reference to the
milestone issue: no `/work-on` command on it, no closing reference and no
`Part of` line. The worker's pull request in a work repository therefore
neither names nor closes the milestone issue. Its own implementation issue,
when it has one, lives in the work repository, as `/plan` and free-form
`/work-on` already file it.

**R9. The pick still needs a paired unit.** The coordinator still offers
only roadmap units whose milestone records an issue, and `dispatch-worker.sh`
still refuses to dispatch an unpaired one; the claim and take reads still
use the milestone issue.

**R10. The roadmap's repository closes a milestone issue.** A milestone
issue closes when its milestone's status closes it in the roadmap on the
default branch, through `sync` after the verdict's roadmap edit lands, or
when a pull request in the roadmap's own repository closes it. The
agreement rule that accepts an issue closed by a merged pull request while
its verdict is owed stays, and its wording no longer assumes the pull
request carried the milestone's work in a work repository.

**R11. /roadmap asks nothing about where work lands.** No `/roadmap` phase,
prompt or format guidance asks the author for, or documents, a landing
repository, a per-milestone target or public fields.

**R12. The earlier requirements and design describe the new placement.**
`PRD-roadmap-milestone-issues.md` and `DESIGN-roadmap-milestone-issues.md`
are amended in place, in the same pull request as the code: every
requirement, acceptance criterion, story, decision and section that states
the landing-repository target, the `**Issue:** owner/repo` override, the
publish route, the visibility-match link rule, or a worker pull request
closing the milestone issue is rewritten or removed. They keep their
statuses and locations.

**R13. Tests pin the new placement and nothing pins the old.** Tests,
fixtures, script cases and evals that assert the override, the publish
route, the visibility-match link rule, the leak check, `leak-drift`, or a
brief telling a worker to close the milestone issue are removed or
rewritten. A test shows a roadmap whose milestone work lands in other
repositories getting every milestone issue in the roadmap's repository as a
sub-issue of the roadmap issue.

### Non-functional

**R14. Nothing written identifies a tool, a fleet or a run.** Issue titles,
issue bodies, pull request titles and bodies, and commit messages the
changed code writes name no tool, coordinator, worker or run.

**R15. No new GitHub calls for placement.** `ensure`, `check` and `sync`
make no call that reads another repository's visibility or metadata to
decide placement or linking.

## Acceptance Criteria

Placement and linking:

- [ ] `ensure` on a public roadmap whose M2 carries `**Issue:** acme/secret`
  creates M2's issue in the roadmap's repository, links it under the roadmap
  issue, records `**Issue:** <roadmap-repo>#n` on M2, and makes no GitHub
  call naming `acme/secret`. (R1, R2, R3, R15)
- [ ] The same run with `**Issue:** other/widgets` (another owner) behaves
  the same way, with no `owner` refusal. (R1, R4)
- [ ] `ensure` on a private roadmap whose M2 carries a bare public
  repository and `**Public title:**`/`**Public text:**` lines creates M2's
  issue in the private roadmap's repository from its Outcome and Evidence,
  links it, and ignores the public fields. (R1, R2, R4)
- [ ] An own issue titled exactly like M2 in another repository isn't
  adopted; one in the roadmap's repository is. (R5)
- [ ] `ensure` on a roadmap in an internal repository pairs it rather than
  refusing it. (R4)

Re-runs and older roadmaps:

- [ ] A second `ensure` on the roadmap from the first criterion prints only
  `unchanged` lines, makes no create or sub-issue POST, and leaves the
  roadmap file byte-for-byte unchanged. (R6)
- [ ] A recorded milestone issue in the roadmap's repository with no parent
  is linked by the next `ensure` or `sync`; one recorded in another
  repository is not linked, and its state is still synced. (R6, R7)

Validator and documents:

- [ ] `shirabe validate` reports FC21 on a milestone `**Issue:** acme/search`
  line and accepts `**Issue:** acme/search#4`. (R3)
- [ ] `shirabe validate` doesn't report a repeated `**Public title:**` line.
  (R4)
- [ ] A search of `skills/roadmap`, `skills/coordinate`, `scripts/cases`,
  `crates/shirabe-validate` and the two amended documents finds no
  `Public title`, `Public text`, `leak-drift`, `public-field-missing`, or
  description of a milestone issue landing in a repository other than the
  roadmap's. (R4, R11, R12, R13)
- [ ] The amended PRD and DESIGN keep their statuses (Done, Current) and
  paths, and `shirabe validate --lifecycle .` passes on the branch. (R12)

Coordinator:

- [ ] A brief rendered for a paired roadmap unit contains neither the
  milestone issue's reference nor `Closes` nor `Part of`. (R8)
- [ ] Dispatching an unpaired unit is still refused with the same message.
  (R9)
- [ ] `roadmap-issues.sh check` on a milestone still In progress whose issue
  a merged pull request in the roadmap's repository closed prints
  `awaiting-verdict`, and `sync --confirmed` after a verified verdict leaves
  it closed. (R10)

Text and CI:

- [ ] The pointer pull request's title, body and commit message, and every
  milestone issue's title and body, contain no tool name, `coordinator`,
  `worker` or run id. (R14)
- [ ] CI is green on the pull request, including the lifecycle check. (R12,
  R13)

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
