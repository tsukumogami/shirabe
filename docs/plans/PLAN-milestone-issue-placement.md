---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-milestone-issue-placement.md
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

**Goal**: An internal or private roadmap pairs like a public one, leftover public fields are ignored, check prints no leak-drift, link repair covers roadmap-repository issues only, and ambiguous is the one refusal left.

**Acceptance Criteria**:

- [ ] `ensure` on a roadmap whose repository the gh stub reports as `internal` creates and links its milestone issues in that repository and exits 0; no `refused roadmap visibility` line is printed.
- [ ] `ensure` on `ROADMAP-private.md`, whose milestones still carry `**Public title:**` and `**Public text:**` lines, creates each issue in the roadmap repository with the milestone's own title and body; neither public field's text appears in any call, and the lines are left in the file untouched.
- [ ] Across `ensure`, `check` and `sync`, the call log shows no `repos/<owner>/<repo>` visibility read.
- [ ] `check` on a roadmap whose recorded milestone issues sit in the roadmap repository prints no `leak-drift` line, whatever public fields or repository visibility the fixture holds.
- [ ] `sync` links a recorded issue that has no parent only when its repository is the roadmap issue's repository, printing `linked <owner/repo#n>`; a recorded legacy pointer in another repository, of the same owner or not, is left unlinked but still synced.
- [ ] An adopted issue that already has a parent is left unlinked.
- [ ] Two open issues with the same milestone title in the roadmap repository still refuse with `refused <TAG> ambiguous -- ...`, unchanged; no other `refused` line remains in `ensure`.
- [ ] A legacy entry pointing elsewhere is still reported `not-adopted <TAG> <owner/repo#n> -- close it by hand`.
- [ ] `ri_visibility`, `ri_leak_terms`, `ri_leak_run`, `ri_leak` and the perl leak rules are gone from `roadmap-issues-lib.sh`, and `ri_milestones` no longer emits `public_title` or `public_text`; `skills/work-on/scripts/run-cascade.sh`, which sources the library, still passes `run-cascade_test.sh`.
- [ ] The header and inline comments of `roadmap-issues.sh` no longer describe same-visibility linking, the visibility or leak refusals, or a placement rule other than the roadmap's repository.

**Check**: `bash skills/roadmap/scripts/roadmap-issues_test.sh` passes, including an internal-roadmap case that exits 0 with its issues created and linked, a private roadmap with leftover public fields whose calls never carry those fields, a call-log assertion over `ensure`, `check` and `sync` that no `repos/<owner>/<repo>` visibility read happens, and a `check` run that prints no `leak-drift`. `bash scripts/cases/roadmap-private-pointer-pr.sh` and `bash skills/work-on/scripts/run-cascade_test.sh` still pass, and `git grep -n 'ri_visibility\|ri_leak\|leak-drift' -- skills/roadmap/scripts` and `git grep -n -i 'visibility' -- skills/roadmap/scripts/roadmap-issues.sh skills/roadmap/scripts/roadmap-issues-lib.sh` comes back empty.

**Dependencies**: Step 1

**Files**: `skills/roadmap/scripts/roadmap-issues.sh`, `skills/roadmap/scripts/roadmap-issues-lib.sh`, `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/roadmap/scripts/testdata/roadmap-issues/ROADMAP-private.md`, `scripts/cases/roadmap-private-pointer-pr.sh`

### Step 4: shirabe validate refuses any milestone Issue value but owner/repo#n

**Goal**: FC21 reports bare, empty, #n and URL values on a milestone Issue line, and a repeated Public title line is no longer reported. The scripts already treat every non-pointer value as unpaired and ignore the public fields; this step holds a committed roadmap to the same contract.

**Acceptance Criteria**:

- [ ] A milestone `**Issue:**` of `acme/widgets` (bare, same owner), `other/widgets` (bare, other owner), an empty value, `#12` and `https://github.com/acme/widgets/issues/12` each produce an FC21 error naming the milestone, the value and its line; the message no longer describes `owner/repo` as where the issue lands.
- [ ] `acme/widgets#40` on a milestone line, and a frontmatter `issue: acme/widgets#1`, still validate clean; the existing malformed values (`owner/repo/extra`, `owner/..`, `owner/.`, `acme/widgets#0`) are still refused.
- [ ] A milestone with two `**Public title:**` (or two `**Public text:**`) lines produces no FC21 finding, and a roadmap carrying one of each validates clean; `public_title`, `public_text` and `public_repeats` are gone from `features.rs`, and FC21's public-field repeat check is gone from `checks.rs`.
- [ ] `roadmap-issues_test.sh`'s `SHIRABE_BIN` block also asserts that a bare `**Issue:** acme/widgets` is refused (exit 2, FC21 naming the field and line).
- [ ] No committed roadmap the repository validates (docs/roadmaps and any CI-validated fixture) carries a bare Issue value. The script fixtures `ROADMAP-two.md` and `ROADMAP-private.md` keep their bare values on purpose, since they exercise ensure's replacement, and are not swept into a validate run.
- [ ] `skills/work-on/scripts/run-cascade.sh` keeps reading a bare value tolerantly (it only collects pointer URLs); its code is unchanged here, and step 5 corrects its comment.

**Check**: `cargo test -p shirabe-validate` passes, including the reworked `a_malformed_roadmap_issue_pointer_is_refused` covering bare, empty, `#n` and URL values, the flipped `roadmap_issue_pointers_validate_clean`, and the reworked public-field test showing a repeat is not reported; `SHIRABE_BIN=<branch build> bash skills/roadmap/scripts/roadmap-issues_test.sh` passes with the new bare-value rejection; `git grep -n 'public_title\|public_text\|public_repeats' -- crates` comes back empty.

**Dependencies**: Step 1

**Files**: `crates/shirabe-validate/src/checks.rs`, `crates/shirabe-validate/src/features.rs`, `crates/shirabe-validate/src/validate.rs`, `skills/roadmap/scripts/roadmap-issues_test.sh`

### Step 5: every document describes milestone issues living with their roadmap

**Goal**: The roadmap format, coordinator references, comments, evals and the earlier PRD and DESIGN are amended in place, and the search for the removed terms comes back clean. Every one of them describes one placement rule: every milestone issue lives in the roadmap's repository as a sub-issue of the roadmap issue, the Issue line holds only a recorded `owner/repo#n` pointer written by ensure, and there is no publish route, leak check, leak-drift, visibility refusal or `**Public title:**`/`**Public text:**` field.

**Acceptance Criteria**:

- [ ] `skills/roadmap/references/roadmap-format.md` drops the Public title and Public text fields from its milestone-field list and example, the `refused ... public-field-missing` and `refused ... leak:*` output lines, the public-title adoption wording, the `leak-drift` paragraph under check, the repeated-public-field validation bullet, and the `**Issue:**` line as a way to name a landing repository. It says a milestone carries no Issue line until ensure writes one, that ensure replaces any other value, and that FC21 accepts only `owner/repo#n`, matching FC21's message.
- [ ] `skills/roadmap/references/phases/phase-4-validate.md` no longer tells the author to fix a refusal by editing `**Public title:**`/`**Public text:**` or an Issue line naming another repository; `ambiguous` is the only ensure refusal it describes.
- [ ] `skills/coordinate/references/landing-milestone-roadmap.md` no longer says the worker pull request's merge closes the milestone issue, and says the milestone issue is closed by a pull request in the roadmap's repository; any other coordinator reference that names the milestone issue in a worker brief or a `Closes`/`Fixes` line is amended the same way.
- [ ] `skills/roadmap/evals/evals.json`: the scenario expecting `ensure` to refuse M2 as `leak:tag` is rewritten to expect M2's issue created in the roadmap repository and linked, and case 23 is renamed or re-described for the new placement, still running `scripts/cases/roadmap-private-pointer-pr.sh`.
- [ ] `skills/work-on/scripts/run-cascade.sh`'s `roadmap_pointer_urls` comment no longer calls a bare `owner/repo` the repository the issue lands in; the code stays tolerant of it.
- [ ] The header comment paragraphs of `skills/roadmap/scripts/roadmap-issues.sh` are rewrapped, the `world()` comment in `roadmap-issues_test.sh` no longer implies visibility matters or that the fixtures hold bare values, and the `Feature.issue` doc comment in `crates/shirabe-validate/src/features.rs` says it holds the value as written.
- [ ] `docs/prds/PRD-roadmap-milestone-issues.md` and `docs/designs/current/DESIGN-roadmap-milestone-issues.md` are amended in place to the new placement, pointing to `DESIGN-milestone-issue-placement.md` where they described the removed override, publish route and visibility match.

**Check**: `git grep -n -i 'leak-drift\|public title\|public text\|ri_leak\|ri_visibility\|refused roadmap visibility\|private-to-public' -- skills scripts crates docs/prds/PRD-roadmap-milestone-issues.md docs/designs/current/DESIGN-roadmap-milestone-issues.md` returns nothing about roadmap milestone issues (unrelated hits, such as the local `public_text` in `crates/shirabe/tests/dashboard_public.rs`, stay); `scripts/check-skill.sh --changed roadmap` and `--changed coordinate` pass; `bash skills/roadmap/scripts/roadmap-issues_test.sh` and `bash scripts/cases/roadmap-private-pointer-pr.sh` still pass; `shirabe validate` passes on every changed doc.

**Dependencies**: Step 2, Step 3, Step 4

**Files**: `skills/roadmap/references/roadmap-format.md`, `skills/roadmap/references/phases/phase-4-validate.md`, `skills/coordinate/references/landing-milestone-roadmap.md` (and any other coordinator reference naming the milestone issue), `skills/roadmap/evals/evals.json`, `skills/work-on/scripts/run-cascade.sh` (comment only), `skills/roadmap/scripts/roadmap-issues.sh` (comment only), `skills/roadmap/scripts/roadmap-issues_test.sh` (comment only), `crates/shirabe-validate/src/features.rs` (comment only), `docs/prds/PRD-roadmap-milestone-issues.md`, `docs/designs/current/DESIGN-roadmap-milestone-issues.md`

## Implementation Sequence

Steps run in order. Step 2 depends only on step 1 and can run beside step 3.
