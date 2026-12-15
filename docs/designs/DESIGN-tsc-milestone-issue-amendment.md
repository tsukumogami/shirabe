---
schema: design/v1
status: Accepted
problem: |
  roadmap-issues.sh picks a repository per milestone from the `**Issue:**`
  line, checks visibility to decide whether to link or publish, and runs a
  leak check on public fields, while the coordinator's brief tells each
  worker to close the milestone issue from its own pull request. The result
  is milestone issues scattered across repositories, a roadmap issue that
  doesn't list them all, and milestone issues closed by work in repositories
  that don't own them. The script, its library, the validator, the
  coordinator's brief and the tests all have to move to one rule: every
  milestone issue lives in the roadmap's repository, under the roadmap issue.
decision: |
  `ensure` creates or adopts every unfinished, unpaired milestone's issue in
  the roadmap's repository and links it under the roadmap issue; any
  `**Issue:**` value that isn't `owner/repo#n` counts as unpaired and is
  overwritten. The visibility reads, the publish route, the leak check,
  `leak-drift` and every refusal but `ambiguous` are deleted, and link repair
  covers roadmap-repository issues only. `dispatch-worker.sh` stops writing
  the issue into the brief input and `render-brief.sh` drops the field, so no
  worker is told to close or name a milestone issue. FC21 accepts only
  `owner/repo#n` and stops parsing the public fields. Pointers already
  recorded elsewhere keep their state sync.
rationale: |
  One placement rule removes the reason for every visibility branch, so the
  code is deleted rather than disabled, and GitHub calls drop with it.
  Rewriting a stale bare line beats refusing it because older roadmaps keep
  working with no hand edit. Removing the brief field beats rendering a
  neutral line because the brief must not name the issue at all. The cost is
  that a private roadmap's milestones are no longer visible publicly and
  older split roadmaps stay split, both accepted and out of scope here.
upstream: docs/prds/PRD-tsc-milestone-issue-amendment.md
decision_provenance: inline-resolved
---

# DESIGN: Milestone issues live with their roadmap

## Status

Accepted

## Context and Problem Statement

`skills/roadmap/scripts/roadmap-issues.sh ensure` gives a roadmap and each
of its unfinished milestones a GitHub issue. Today it chooses where each
milestone issue goes one milestone at a time. A bare `**Issue:** owner/repo`
line sends the issue to that repository, and no line sends it to the
roadmap's. Before creating, it reads both repositories' visibility
(`ri_visibility`) and branches three ways: a same-visibility pair is created
and linked as a sub-issue, a private roadmap's milestone in a public
repository of the same owner is published from the author's
`**Public title:**` and `**Public text:**` fields after a leak check
(`ri_leak_terms`, `ri_leak_run`) and never linked, and anything else is
refused (`owner`, `visibility`, `public-field-missing`, `leak:<rule>`). It
also refuses outright a roadmap in an internal repository. `check` re-runs
the visibility and leak checks on published milestones and prints
`leak-drift`. `link_repair`, which links a recorded issue nobody parents,
applies the same owner-and-visibility condition.

The coordinator carries the milestone issue to the worker.
`skills/coordinate/scripts/dispatch-worker.sh` copies a paired unit's
`issue` from pick's facts into the brief input, and
`skills/coordinate/scripts/render-brief.sh` renders it as a Goal line that
gives the worker `/work-on owner/repo#n` and tells it to put
`Closes owner/repo#n` in its pull request. When the work lands in another
repository, that pull request closes a milestone it doesn't own.

The validator (`crates/shirabe-validate`, FC21) accepts both `owner/repo`
and `owner/repo#n` on a milestone's `**Issue:**` line and parses the two
public fields to report a repeat.

The requirements this design answers:

- Every milestone issue `ensure` creates or adopts is in the roadmap's
  repository (`--repo`, else `gh repo view` from the roadmap's directory)
  for public, private and internal repositories alike, and is linked as a
  sub-issue of the roadmap issue with no visibility comparison. An adopted
  issue that already has a parent keeps it. A failed link still records the
  pointer, prints `failed link <TAG> <owner/repo#n> -- <command>` and exits
  4.
- The `**Issue:**` line only records `owner/repo#n`. Any other value (bare
  `owner/repo`, empty, `#n`, a URL) is treated as unpaired: `ensure`
  creates the issue in the roadmap's repository and rewrites the line, and
  the validator reports the value under FC21.
- The publish route, the leak check, `leak-drift`, the public fields and the
  refusals `owner`, `visibility`, `public-field-missing` and `leak:<rule>`
  are gone. `ambiguous` is the only refusal left.
- Adoption looks only in the roadmap's repository. A legacy
  `## Implementation Issues` entry elsewhere is reported `not-adopted`.
- Re-runs are idempotent once every unfinished milestone is paired and every
  roadmap-repository issue is linked. Link repair covers roadmap-repository
  issues only.
- A milestone already pointing at an issue in another repository keeps it:
  no move, no re-create, no rewrite, no link, but `check` and `sync` still
  hold its state to the milestone's status.
- A worker's brief names no milestone issue in any form: no reference, no
  `/work-on` on it, no `Closes`, `Fixes`, `Resolves` or `Part of`. The pick
  still requires a paired unit, and the unpaired refusal is unchanged.
- A milestone issue closes only through `sync` acting on a closing status
  on the default branch, or a pull request in the roadmap's repository. The
  merge-closed `awaiting-verdict` rule stays.
- `/roadmap` asks nothing about where work lands.
- `docs/prds/PRD-roadmap-milestone-issues.md` and
  `docs/designs/current/DESIGN-roadmap-milestone-issues.md` are amended in
  place in the same pull request.
- Nothing the code writes names a tool, a coordinator, a worker or a run,
  and no GitHub call reads any repository's visibility or touches another
  repository except to read or set a recorded issue's state.

## Decision Drivers

- **One placement rule.** Every new milestone issue goes to one place, so
  nothing in the roadmap or the run can send it elsewhere.
- **Remove, don't disable.** The visibility and leak code exists only for
  the cross-repository route. Code left behind with no caller is code a
  reader has to reason about.
- **Older roadmaps keep working.** Roadmaps already carry pointers to other
  repositories and bare `owner/repo` lines. Neither may make `ensure` fail
  or move an issue people watch.
- **Idempotence and repair stay as they are.** The adopt-before-create,
  record-then-link and repair-on-next-run behavior is what makes reruns
  safe; the change narrows it, it doesn't redesign it.
- **Fewer GitHub calls.** Dropping visibility reads removes calls and their
  failure modes; nothing new may be added for placement.
- **Tests pin behavior.** Every removed rule has tests and fixtures pinning
  it; they go or are rewritten, and the new rule gets its own.
- **One pull request.** Script, library, validator, coordinator, docs and
  tests change together so CI, including the lifecycle check, stays green.

## Considered Options

### Decision 1: Where a milestone issue goes, and what a non-pointer Issue line means

Resolved inline.

`ensure` today reads the target from the `**Issue:**` line when it holds a
bare `owner/repo`. The requirement is one target for every new milestone
issue, and older roadmaps carry bare lines written under the old rule.

Key assumptions:

- `ROADMAP_REPO` already resolves from `--repo`, else from `gh repo view`
  run in the roadmap's directory, and nothing about that changes.
- The edits pass already rewrites an existing `**Issue:**` line in place
  (`set<TAB>line<TAB>text`), so replacing a bare value needs no new code.

#### Chosen: Always the roadmap's repository; anything but a pointer is unpaired

`TARGET` is `$ROADMAP_REPO` for every unfinished milestone without a
recorded pointer. A value `ri_pointer_ok` rejects (bare `owner/repo`,
empty, `#n`, a URL) is unpaired, and the issue `ensure` creates or adopts
replaces the line through the existing `set` edit. The `OWNER` comparison,
the `ri_repo_ok` target branch and the `owner` and `visibility` refusals
go. The author never has to touch a stale line: the next `ensure` fixes it.

#### Alternatives Considered

**Refuse a bare `owner/repo` until the author deletes it.** Rejected: a
line the old rule told authors to write would stop `ensure` on every older
roadmap, and the fix is an edit the script can make itself.

**Honor a bare `owner/repo` only when it equals the roadmap's repository.**
Rejected: it keeps a second meaning for the line and a branch to test, with
no behavior a reader gains from.

**Keep the bare line and add a separate pointer line.** Rejected: two
`**Issue:**` lines under one milestone, which FC21 and `state-common.sh`
both read as a single field.

### Decision 2: The visibility and leak machinery, and the link rule

Resolved inline.

The publish route, its leak check, `check`'s `leak-drift`, the
roadmap-visibility refusal and `link_repair`'s owner-and-visibility
condition all exist for milestones in other repositories, which the new
rule no longer creates.

Key assumptions:

- Nothing outside `roadmap-issues.sh`, its library and their tests calls
  `ri_visibility` or the `ri_leak*` functions (a `git grep` confirms it).
- GitHub links a sub-issue within one repository whatever that
  repository's visibility, so creation needs no visibility read.

#### Chosen: Delete it; link every roadmap-repository issue, repair only those

Remove `ri_visibility`, `ri_leak_terms`, `ri_leak_run` and the perl leak
rules from `roadmap-issues-lib.sh`, the `public_title` and `public_text`
fields from `ri_milestones`, `drift()` and its `leak-drift` output from
`check`, the `PUBLISH` branch and the roadmap-visibility refusal from
`ensure`. Every issue `ensure` creates is linked; an adopted one is linked
unless it already has a parent. `link_repair` links a recorded issue nobody
parents only when its repository is the roadmap issue's repository
(`${1%%#*} = ${PARENT%%#*}`), which needs no GitHub call beyond the issue
read it already follows.

#### Alternatives Considered

**Keep the library functions, unused, for a later private-to-public
route.** Rejected: dead code with live tests, and that route is out of
scope and would need its own design.

**Keep the refusal for a roadmap in an internal repository.** Rejected: it
existed because internal didn't fit the public/private pairing. With no
pairing, an internal roadmap's issues simply live in that internal
repository.

**Keep repairing links for issues in other repositories of the same
owner.** Rejected: it brings back the cross-repository link the amendment
removes, and it reads another repository.

### Decision 3: How the worker's brief stops naming the milestone issue

Resolved inline.

The pick has to keep requiring a paired unit, and the claim and take reads
still read the milestone issue, but the brief must name it in no form.

Key assumptions:

- `dispatch-worker.sh` is the only thing that writes `issue` into a brief
  input; nothing documents a hand-written brief using it.
- `pick-facts.sh` keeps `issue` in its units for the claim and take reads,
  independent of the brief.

#### Chosen: Stop writing it in, and remove the brief field

Delete the block in `dispatch-worker.sh` that copies the unit's issue into
the brief input; the unpaired refusal just above it stays word for word.
Remove the `issue` field from `render-brief.sh`: its header entry, its
validation line and the Goal line it renders. The unit facts keep `issue`,
so pick, claim and take behave as before.

#### Alternatives Considered

**Keep the field and render a neutral line ("tracked by owner/repo#n; don't
close it").** Rejected: it still names the issue, which the requirement
forbids, and invites a `Part of` reference.

**Keep the field for hand-written briefs.** Rejected: its only meaning is
"the issue this unit's pull request closes", which is exactly the behavior
being removed; a field with no producer and a forbidden meaning is a trap.

### Decision 4: What the validator and the format docs accept

Resolved inline.

FC21 accepts `owner/repo` and `owner/repo#n` on a milestone's `**Issue:**`
line, and the parser tracks the two public fields to report a repeat.

Key assumptions:

- No committed roadmap outside test fixtures and the format reference's
  example carries a bare `owner/repo` line (a `git grep` confirms it), so
  tightening FC21 breaks no roadmap in the repository.

#### Chosen: Only `owner/repo#n`, and no public fields

`issue_value_ok` loses its `pointer_only` switch and requires `#n` for both
callers. The FC21 message says the line records the issue `ensure` makes in
the roadmap's repository. `features.rs` drops `PublicTitle`, `PublicText`,
`public_title`, `public_text` and `public_repeats`, so a leftover line is an
ordinary unrecognized field line. `roadmap-format.md`,
`phases/phase-4-validate.md` and the roadmap skill's evals drop the
landing-repository and public-field text.

#### Alternatives Considered

**Warn rather than error on a bare `owner/repo`.** Rejected: the line would
mean nothing while still reading like an instruction. An error points the
author at `ensure`, which rewrites it.

**Keep parsing the public fields to warn they are obsolete.** Rejected:
code for a field one format briefly had, which a leftover line doesn't need
to be correct.

## Decision Outcome

The four decisions remove one idea, the per-milestone landing repository,
from every place it reached. `ensure` places every new milestone issue in
the roadmap's repository and rewrites any `**Issue:**` value that isn't a
pointer (Decision 1). With no issue ever created elsewhere, the
visibility reads, the publish route and the leak check have nothing left to
guard, so they go, and linking becomes unconditional inside the roadmap's
repository (Decision 2). The validator agrees with the script about what
the line may hold (Decision 4). On the coordinator's side, the brief stops
carrying the issue at all (Decision 3), so no worker's pull request can
close or name a milestone issue; the issue closes only when `sync` sees a
closing status on the default branch or a pull request in the roadmap's
repository closes it.

Two things stay deliberately. Pointers already recorded in other
repositories keep working for state sync, because `check` and `sync` read
any recorded issue and only `link_repair` and creation are narrowed. And the
merge-closed `awaiting-verdict` agreement rule stays: a pull request in the
roadmap's repository can still close a milestone issue before its verdict
lands, and the rule is what keeps `sync` from reopening it.

## Solution Architecture

### Overview

The change is subtractive. One placement rule replaces three branches in
`ensure`, a set of library functions and one `check` output are deleted,
link repair gets a same-repository condition, one brief field and its
producer are deleted, and the validator's accepted shape narrows.

### Components

- `skills/roadmap/scripts/roadmap-issues.sh`
  - `ensure`: drop the roadmap-visibility read and refusal; in the
    milestone loop, `TARGET=$ROADMAP_REPO`, and delete the `ri_repo_ok`,
    `OWNER`, `TVIS`/`PUBLISH` and public-field branches. Legacy adoption
    compares `${LEGACY%%#*}` with `$ROADMAP_REPO`. Title search uses the
    milestone's own title. The body is always the Outcome and Evidence.
    Linking runs for every created issue and every adopted one with no
    parent.
  - `link_repair`: the condition becomes "nobody parents it and it is in
    `${PARENT%%#*}`", with no `ri_visibility` call.
  - `check`/`sync`: delete `drift()`, its call, and `ROADMAP_VIS`.
  - Header comment: rewrite the placement, linking, adoption, refusal and
    output paragraphs; `leak-drift` and the four refusal reasons leave the
    output list. The merge-closed paragraph says "a merged pull request in
    the roadmap's repository".
- `skills/roadmap/scripts/roadmap-issues-lib.sh`: delete `ri_visibility`,
  `ri_leak_terms`, `ri_leak_run` and the perl rules; `ri_milestones` stops
  emitting `public_title` and `public_text`. `ri_repo_ok` stays, since
  `skills/work-on/scripts/run-cascade.sh` uses it to skip a bare value that
  names no issue; that comment drops "landing repository".
- `skills/coordinate/scripts/dispatch-worker.sh`: delete the block that
  writes the unit's `issue` into the brief input, and the header sentence
  about it. The `unpaired` refusal is untouched.
- `skills/coordinate/scripts/render-brief.sh`: delete the `issue` header
  entry, its validation line and its Goal line.
- `skills/coordinate/scripts/state-common.sh`: rule 8's comment drops "a
  line naming only the repository the issue will land in"; the reading is
  unchanged (anything but a pointer is null).
- `skills/coordinate/references/landing-milestone-roadmap.md`: the
  milestone-issue section says the issue closes through `sync` or a pull
  request in the roadmap's repository, not through the work's merge.
- `crates/shirabe-validate`: `checks.rs` `issue_value_ok` requires `#n`;
  FC21's message changes; `features.rs` drops the public fields; tests in
  `validate.rs` move to the new shape.
- `skills/roadmap/references/roadmap-format.md` (Issue pointers, FC21) and
  `skills/roadmap/references/phases/phase-4-validate.md`: the landing
  repository and public fields leave the format. These two are the only
  roadmap-skill files that describe either; no phase file or `SKILL.md`
  prompt asks the author for a repository, and the final search below
  confirms none is added.
- `skills/roadmap/evals/evals.json`: the scenarios that mention a landing
  repository or the public fields, evals 22 and 23 among them.
- `docs/prds/PRD-roadmap-milestone-issues.md` and
  `docs/designs/current/DESIGN-roadmap-milestone-issues.md`: amended in
  place, keeping status and path.

### Key Interfaces

- **`**Issue:**` line.** `owner/repo#n` only. `ensure` writes it; anything
  else is unpaired and overwritten by the next `ensure`; FC21 reports it.
- **`ensure` output.** `created`, `adopted`, `not-adopted`, `linked`,
  `unchanged`, `recorded`, `pr`, `pending`, `refused <TAG|roadmap>
  ambiguous -- <edit>`, `failed <what> ... -- <rerun>`. Exit codes stay:
  0 clean, 2 refused, 4 a failed GitHub or git step.
- **`check` output.** `awaiting-verdict`, `disagree`, `missing`; no
  `leak-drift`.
- **Brief input.** No `issue` field. The unit facts `dispatch-worker.sh`
  reads from pick keep `issue` and `unpaired`.

### Data Flow

1. `ensure` resolves `ROADMAP_REPO`, reads or adopts or creates the roadmap
   issue (`PARENT`), as today.
2. For each unfinished milestone: a recorded pointer is read; if it is in
   the roadmap's repository and nobody parents it, it is linked, otherwise
   it is `unchanged`. Any other milestone adopts a legacy entry in the
   roadmap's repository, or one same-title issue the caller opened there
   (two or more refuse it as `ambiguous`), or creates one there; the
   pointer goes into the edits list and the issue is linked unless an
   adopted issue already has a parent. A failed link stops the loop with
   `failed link` after the pointer is queued.
3. The edits are written, and without `--no-pr` the pointer pull request is
   opened in the roadmap's repository, as today.
4. The coordinator's pick offers only paired units; `dispatch-worker.sh`
   renders the brief with no issue in it; the worker's pull request lands
   in its work repository and touches no milestone issue.
5. The verdict's roadmap edit lands on the default branch;
   `roadmap-status.sh --confirm` runs `sync --tag <TAG> --confirmed`, which
   closes or reopens the milestone issue in the roadmap's repository.

## Implementation Approach

All phases land in one pull request; they are ordered so each commit
leaves its own tests passing. The validator goes first because
`roadmap-issues_test.sh` runs `shirabe validate` on the roadmap `ensure`
leaves behind and lists the `**Issue:**` values it expects FC21 to reject.
Once the validator refuses a bare `owner/repo`, the script phase can add
that value to the rejected list, and the results it validates hold only
pointers, which every version of FC21 accepts.

### Phase 1: Validator and format

Narrow FC21 and drop the public fields.

Deliverables:

- `crates/shirabe-validate/src/checks.rs`, `features.rs`, `validate.rs`
  tests (bare, empty, `#4`, URL refused; `acme/search#4` accepted; a
  repeated `**Public title:**` not reported).
- `skills/roadmap/references/roadmap-format.md`,
  `phases/phase-4-validate.md`.
- `skills/roadmap/evals/evals.json`: every scenario whose prompt or
  expectation mentions a landing repository or the public fields, evals 22
  and 23 among them, rewritten for the new placement.

### Phase 2: Placement and linking in roadmap-issues.sh

Rewrite target selection, delete the publish branch, the roadmap-visibility
refusal and `drift()`, and narrow `link_repair`. Delete the library's
visibility and leak functions and the public fields.

Deliverables:

- `skills/roadmap/scripts/roadmap-issues.sh`, `roadmap-issues-lib.sh`
- `skills/roadmap/scripts/roadmap-issues_test.sh`: remove the cases that
  pin the override, publishing, refusals other than `ambiguous`, the leak
  check and `leak-drift`; add cases for M2 with a bare other-owner or
  same-owner repository landing in the roadmap's repository and linked,
  two such milestones, an internal roadmap paired, a private roadmap with
  leftover public fields, a legacy entry elsewhere reported `not-adopted`,
  two same-title issues refused `ambiguous`, an adopted issue with a parent
  left unlinked, a failed link that exits 4 and is repaired next run, a
  legacy pointer elsewhere left alone but synced, a second run that changes
  nothing, and a call-log assertion that no `repos/<owner>/<repo>`
  visibility read happens.
- Fixtures `testdata/roadmap-issues/ROADMAP-two.md` and
  `ROADMAP-private.md` reworked or replaced.
- `scripts/cases/roadmap-private-pointer-pr.sh` rewritten for the new
  placement.

### Phase 3: The worker brief

Delete the issue injection in `dispatch-worker.sh` and the `issue` field in
`render-brief.sh`.

Deliverables:

- `skills/coordinate/scripts/dispatch-worker.sh`, `render-brief.sh`
- `render-brief_test.sh`: the issue-field cases go; `dispatch-worker_test.sh`
  asserts a paired unit's brief has none of `acme/widgets#11`, `#11`,
  `/work-on`, `Closes`, `Fixes`, `Resolves` or `Part of`, and keeps the
  unpaired refusal cases.
- `scripts/cases/coordinate-unpaired.sh` header comment.

### Phase 4: Docs and comments

Bring every remaining description in line.

Deliverables:

- `skills/coordinate/references/landing-milestone-roadmap.md`,
  `state-common.sh` rule 8 comment, `run-cascade.sh` comment.
- `docs/prds/PRD-roadmap-milestone-issues.md` and
  `docs/designs/current/DESIGN-roadmap-milestone-issues.md`, each item the
  amendment PRD lists, statuses Done and Current kept.
- A final `git grep` over `skills/roadmap`, `skills/coordinate`,
  `scripts/cases`, `crates/shirabe-validate` and the two documents for
  `Public title`, `Public text`, `leak-drift`, `public-field-missing`,
  `landing repository`, `where its work lands` and `where the work lands`,
  with only fixtures that exercise ignored fields left.

## Security Considerations

**Data exposure is the reason for the change.** The old publish route
copied text an author wrote in a private roadmap into a public issue and
relied on a text check to keep private content out. That route is removed,
not disabled: a private roadmap's milestone issues now live in the private
repository, so no text reaches a public issue through `roadmap-issues.sh`.
Every issue body is the milestone's own Outcome and Evidence, written into
a repository with the roadmap's own visibility.

**Everything now rests on resolving the roadmap's repository correctly.**
The visibility pairing and the leak check were a second line of defense: a
milestone issue whose repository read public got only the author's vetted
public text. Without them, `ensure` writes the Outcome and Evidence to
whatever `ROADMAP_REPO` resolves to (`--repo`, else `gh repo view` in the
roadmap's directory). A private roadmap in a clone whose default remote is a
public fork, or a caller passing a public `--repo`, would put private text
in a public issue. This is accepted, not mitigated: the roadmap's own issue
(its title and theme) has always gone to the same resolved repository with
no check, so the milestone issues now carry exactly the exposure the roadmap
issue already did, and the resolution is the one the pointer pull request
also relies on.

**Permission scope narrows for placement.** `ensure` still needs to create
issues and add sub-issues in the roadmap's repository, and it no longer
reads any repository's visibility, so a token scoped to the roadmap's
repository is enough to create and link. `check` and `sync` on a roadmap
with pointers recorded in other repositories under the old rule still need
access there: they read those issues' state and close or reopen them.

**A recorded pointer is a write target.** `ri_pointer_ok` checks a
pointer's shape, not its repository, so `sync` closes or reopens whatever
`owner/repo#n` a roadmap line records, in any repository the caller's token
can write. That is not new, and the requirement to keep syncing legacy
pointers keeps it. Its reach is the token's reach and the roadmap is
reviewed text on the default branch, so it is recorded here as residual
rather than restricted in this change.

**Input handling is unchanged.** Every pointer read from the roadmap or
returned by GitHub still passes `ri_pointer_ok` (`owner/repo#n`) before it
is used in a `gh` call, and GitHub's JSON is still read through `jq`. A
non-pointer `**Issue:**` value is no longer used as a repository name at
all, which removes a path where author text chose a `gh` target.

**The worker brief loses a reference, not a capability.** Dropping the
issue from the brief removes an instruction to touch an issue in another
repository, and with it the one way a public work pull request named an
issue in a private roadmap's repository. The worker gains no access. The
brief still carries the unit's name and goal, which a worker can echo into
a public pull request; that was true before this change and is unchanged.

**No dependency is added.** The perl leak rules are deleted, removing code
rather than adding any.

Residual risk, recorded rather than escalated, since each either predates
this change or is the accepted cost of removing the publish route: a
mis-resolved roadmap repository exposes milestone text as it already
exposed the roadmap issue; `sync` writes to any recorded pointer the token
can reach; and issues already published to public repositories under the
old route stay public, with no `leak-drift` left to flag a later private
edit to their milestone. Moving or closing those older issues is the
owner's call, by hand.

## Consequences

### Positive

- A roadmap issue lists every milestone created from now on as a sub-issue,
  so its progress reads from one place.
- No work pull request in another repository can close a milestone issue,
  so a milestone closes only when its verdict says so.
- `ensure` makes fewer GitHub calls (no visibility reads) and has one
  refusal left, so it fails in fewer ways.
- A few hundred lines of visibility and leak code, and their tests,
  are gone.

### Negative

- Milestone issues for public work tracked by a private roadmap are no
  longer visible to anyone outside the private repository.
- Roadmaps with pointers already in other repositories stay split until
  someone moves those issues by hand; they are never linked again.
- A worker no longer sees which issue tracks its milestone, so it can't
  cite it for context.
- An adopted issue under another parent stays there, so a roadmap issue can
  still miss a milestone the author adopted from elsewhere.

### Mitigations

- Publishing a private roadmap's milestone publicly is out of scope here
  and would need its own design; the removal leaves no half-working path.
- `check` and `sync` keep holding legacy pointers' states to the roadmap,
  so a split roadmap still reports and repairs drift.
- The brief still names the unit and its goal, which is what the worker
  needs; the milestone's state is the coordinator's concern.
- `adopted` prints the issue, so the author sees an adoption and can
  re-parent it by hand.
