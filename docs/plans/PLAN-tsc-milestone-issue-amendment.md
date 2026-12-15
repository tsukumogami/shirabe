---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-tsc-milestone-issue-amendment.md
milestone: "Milestone issues live with their roadmap"
step_count: 5
---

# PLAN: Milestone issues live with their roadmap

## Status

Active

## Scope Summary

Every milestone issue `roadmap-issues.sh ensure` creates goes to the
roadmap's repository as a sub-issue of the roadmap issue. The `**Issue:**
owner/repo` override, the private-to-public publish route, the leak check and
the visibility-matched link rule are removed, the coordinator's worker brief
stops naming the milestone issue, the validator accepts only recorded
pointers, and the earlier requirements and design are amended in place. All
of it lands in one pull request.

## Decomposition Strategy

Walking skeleton. Step 1 runs `ensure` end to end against the GitHub stub on
`ROADMAP-two.md`, whose M2 names another repository: target selection,
creation, sub-issue linking and the roadmap edit, with the stub's call log
and the rewritten file as the evidence. Each later step adds one behavior on
top of it: the worker brief, the removal of the visibility and publish route,
the stricter validator, and the documents.

## Steps

### Step 1: ensure puts every new milestone issue in the roadmap's repository, linked

**Goal**: Running `ensure` against the gh stub on `ROADMAP-two.md`, whose M2 carries `**Issue:** acme/secret`, crosses target selection, issue creation, sub-issue linking and the roadmap edit. Both milestone issues are created in the roadmap's repository, both are linked to the roadmap issue, and M2's bare line is rewritten to a pointer.

**Acceptance Criteria**:

- [ ] On `ROADMAP-two.md` with M2 carrying `**Issue:** acme/secret`, the call log shows an issue creation for M2 against the roadmap repository, and no call in the log names `acme/secret`.
- [ ] The call log shows a `sub_issues` POST for each of the two new milestone issues, both under the roadmap issue's repository.
- [ ] M2's `**Issue:**` line in the file now holds the pointer to the issue just created (`owner/repo#n` for the roadmap repository), replacing the bare `acme/secret`.
- [ ] A second `ensure` run prints only `unchanged` lines, makes no creation call, and leaves the file byte-identical to its state after the first run.
- [ ] A bare same-owner value and a bare other-owner value on M2 each produce an issue in the roadmap repository, and the line is rewritten to the new pointer.
- [ ] With two milestones carrying bare values, both issues are created in the roadmap repository and both lines are rewritten.
- [ ] When the stub fails a sub-issue POST, the run records the pointer in the file, prints `failed link` for that milestone, and exits 4. The next run links that issue and exits 0.

**Check**: `bash skills/roadmap/scripts/roadmap-issues_test.sh` passes, including a new case whose call log shows M2 created against the roadmap repository, a `sub_issues` POST for it, no call naming `acme/secret`, and a second run printing only `unchanged` lines with the file byte-identical.

**Dependencies**: None

**Files**: `skills/roadmap/scripts/roadmap-issues.sh`, `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/roadmap/scripts/testdata/roadmap-issues/ROADMAP-two.md`

### Step 2: a worker's brief no longer names the milestone issue

**Goal**: Dispatching a paired roadmap unit renders a brief with no reference to its milestone issue, while pick still requires a paired unit and the unpaired refusal is unchanged.

**Acceptance Criteria**:

- [ ] Dispatching a paired roadmap unit whose issue is `acme/widgets#11` renders a brief that does not contain `acme/widgets#11`, `#11`, `/work-on acme/widgets#11` (the general `/work-on` guidance every brief carries stays), `Closes`, `Fixes`, `Resolves` or `Part of`.
- [ ] Dispatching a roadmap unit that records no issue exits 1 and prints `refused: unit <TAG> has no issue; run roadmap-issues.sh ensure <roadmap>` with the same wording as before.
- [ ] Dispatching a discipline or assigned unit, which has no `issue` key, still succeeds and renders its brief as before.
- [ ] The brief input written for a paired unit has no `issue` field, even when the caller supplied one, and the rendered Goal section has no issue line.
- [ ] A brief input that carries an `issue` field no longer produces an issue header or a validation error tied to that field.
- [ ] Pick still lists a paired unit with its `issue` in the unit facts, so claim and take reads behave as before.

**Check**: `bash skills/coordinate/scripts/dispatch-worker_test.sh` and `bash skills/coordinate/scripts/render-brief_test.sh` pass, the paired-unit case asserting the brief lacks `acme/widgets#11`, `#11`, `/work-on acme/widgets#11` (the general `/work-on` guidance every brief carries stays), `Closes`, `Fixes`, `Resolves` and `Part of`.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/dispatch-worker.sh`, `skills/coordinate/scripts/render-brief.sh`, `skills/coordinate/scripts/dispatch-worker_test.sh`, `skills/coordinate/scripts/render-brief_test.sh`

### Step 3: ensure and check stop reading visibility, publishing and leak-checking

An internal or private roadmap pairs like a public one, leftover public fields are ignored, check prints no leak-drift, link repair covers roadmap-repository issues only, and ambiguous is the one refusal left.

### Step 4: shirabe validate refuses any milestone Issue value but owner/repo#n

FC21 reports bare, empty, #n and URL values on a milestone Issue line, and a repeated Public title line is no longer reported.

### Step 5: every document describes milestone issues living with their roadmap

The roadmap format, coordinator references, comments, evals and the earlier PRD and DESIGN are amended in place, and the search for the removed terms comes back clean.

## Implementation Sequence

Steps run in order. Step 2 depends only on step 1 and can run beside step 3.
