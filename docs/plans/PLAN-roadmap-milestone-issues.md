---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-roadmap-milestone-issues.md
milestone: "Roadmap and milestone issues"
step_count: 8
---

# PLAN: Roadmap and milestone issues

## Status

Active

## Scope Summary

Every roadmap and each unfinished milestone gets a GitHub issue recorded in
the roadmap. One script creates, adopts, links, checks and syncs them. The
coordinator picks and briefs from those issues and never dispatches a unit
without one. A milestone's pull request closes its issue, and the confirmed
verdict decides whether it stays closed, why, or reopens. The populate
command stops filing issues and renders prefixed milestone labels correctly.

## Decomposition Strategy

Walking skeleton. Step 1 runs `roadmap-issues.sh ensure` on a fixture
roadmap with one Not started milestone in its own repository, against a
stubbed `gh`: it creates both issues, links the sub-issue, writes the
pointers into the roadmap, and `pick-facts.sh` then reports the unit's
issue. That crosses the roadmap file, GitHub, the pointers and the
coordinator's pick in one run. Each later step adds one behaviour on that
path: the verdict moving issue state, unpaired units refused, private
roadmaps publishing checked public text, the activation and reconcile
hooks, adoption and repair, the cascade and `/work-on`, and populate.

## Steps

### Step 1: A one-milestone roadmap gets its issues and the pick names them

**Goal**: Running `roadmap-issues.sh ensure --no-pr` on a roadmap with one unfinished milestone creates the roadmap's issue and the milestone's issue on GitHub, links the milestone issue as a sub-issue, writes both pointers into the roadmap, and the coordinator's pick facts then name the unit's issue. It crosses the roadmap file, GitHub (stubbed `gh` in tests), the roadmap's pointers and `coord/pick.json`, on a fixture roadmap with one Not started milestone in its own public repository.

**Acceptance Criteria**:
- [ ] On the fixture, `ensure --no-pr` prints `created roadmap owner/repo#n`, `created M1 owner/repo#m`, `linked M1 owner/repo#m` and `recorded <path>`, and exits 0.
- [ ] The roadmap afterwards reads `issue: owner/repo#n` in its frontmatter and `**Issue:** owner/repo#m` under M1, and `shirabe validate` on it exits 0.
- [ ] The roadmap issue's title is the roadmap's title and its body is the `theme` text; the milestone issue's title is the milestone title without its tag and its body is the Outcome and Evidence text, with no `<!--`, tool name, run id or label.
- [ ] The recorded sub-issue call names the roadmap issue as the parent and the milestone issue as the child, and no other issue.
- [ ] On a second fixture, a public roadmap whose added milestone M2 lands in a repository the stubbed `gh` reports as private, `ensure` creates no issue for M2, prints `refused M2 visibility -- edit the **Issue:** line of M2 to name a repository this roadmap may record`, still creates M1's issue, and exits 2 (the private-to-public path arrives in Step 4).
- [ ] A second `ensure --no-pr` on the result prints only `unchanged` lines, makes no `gh` write and leaves the file byte-for-byte the same.
- [ ] `pick-facts.sh` over the result reports `"issue": "owner/repo#m"` for unit M1, and every existing `pick-facts` test passes with its assertions unchanged.
- [ ] `shirabe validate` rejects `**Issue:** owner/repo/extra` and `**Issue:** owner/..`, naming the field and the line.

**Check**: `skills/roadmap/scripts/roadmap-issues_test.sh` runs the fixture through `ensure --no-pr` with a stubbed `gh` that records every call, asserts the lines, the file and the recorded calls (two `issue create`, one sub-issue add), runs `shirabe validate` on the result, then `skills/coordinate/scripts/pick-facts_test.sh`'s new case runs `pick-facts.sh` over it and asserts the unit's `issue`. Both suites pass, and `cargo test -p shirabe-validate` passes.

**Dependencies**: None

**Files**: `skills/roadmap/scripts/roadmap-issues.sh`, `skills/roadmap/scripts/roadmap-issues-lib.sh`, `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/coordinate/scripts/state-common.sh` (`lib_roadmap_features` emits `issue`), `skills/coordinate/scripts/pick-facts.sh` (additive `issue` field only; two later milestones also edit this file), `skills/coordinate/scripts/pick-slice.jq`, `skills/coordinate/scripts/pick-facts_test.sh`, `crates/shirabe-validate/src/checks.rs`, `skills/roadmap/references/roadmap-format.md`

### Step 2: After a merge closes a milestone's issue, the confirmed verdict keeps, re-reasons or reopens it

**Goal**: The verdict confirmation that already removes a verdict's pending row also moves the milestone's issue to the state its new status calls for, in the same run. A merge of the pull request that carries the milestone's work closes the issue; from then on the confirmed verdict decides whether it stays closed as completed, becomes closed as not planned, or reopens, and `check` reads a merge-closed milestone still In progress as awaiting its verdict.

**Acceptance Criteria**:
- [ ] With the milestone's issue closed by a merged pull request (the stub's last `ClosedEvent` names a merged pull request) and the roadmap edit to Done, Completed or Verified on the default branch, `roadmap-status.sh --confirm M1` removes the row, prints `unchanged owner/repo#m`, and the issue stays closed as completed.
- [ ] With the edit to Dropped and the issue closed as completed by the merge, the same command prints `closed owner/repo#m not-planned` (a different close reason counts as a change) and the issue's state reason is not planned.
- [ ] With the edit to Done and the milestone's issue still open (no pull request closed it), the same command prints `closed owner/repo#m completed` and the issue's state reason is completed.
- [ ] With a confirmed changes-needed verdict (status stays In progress) or a reopen to In progress, `--confirm M1` runs `sync --tag M1 --confirmed`, prints `reopened owner/repo#m`, and the issue is open.
- [ ] Between the merge and the confirmation, the milestone still reading In progress, `roadmap-issues.sh check` prints `awaiting-verdict M1 owner/repo#m` and exits 0, and `sync --tag M1` without `--confirmed` prints `unchanged owner/repo#m` and leaves the issue closed; after the confirmation `check` prints nothing for M1.
- [ ] An In progress milestone whose issue was closed by hand (the stub's last `ClosedEvent` has no pull request closer) makes `check` print `disagree M1 owner/repo#m open closed` and exit 1, and `sync` reopens it.
- [ ] A milestone whose pointer is recorded but whose issue is not linked as a sub-issue of the roadmap issue (the link failed after the create in Step 1's `ensure`) is linked on the next `ensure` or `sync`, which prints `linked owner/repo#m`; a second run prints `unchanged owner/repo#m`.
- [ ] With `gh` failing during the confirmation's sync, `--confirm` prints `issue-sync-failed M1 <reason> -- roadmap-issues.sh sync <roadmap> --tag M1 --confirmed`, its exit code is the same as with no failure, and every existing `roadmap-status` test passes with its assertions unchanged.

**Check**: New cases in `skills/coordinate/scripts/roadmap-status_test.sh` and `skills/roadmap/scripts/roadmap-issues_test.sh` drive each status through `--confirm` with a stubbed `gh` whose issue state and `gh api graphql` closed-event answers are fixtures, and assert the printed lines, the exit codes and the recorded `gh issue close`/`reopen` calls; both suites pass.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/roadmap-status.sh` (one call and one output line in `--confirm`; two later milestones also edit this file), `skills/coordinate/scripts/roadmap-status_test.sh`, `skills/roadmap/scripts/roadmap-issues.sh`, `skills/roadmap/scripts/roadmap-issues-lib.sh`, `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/coordinate/references/landing-milestone-roadmap.md`, `koto-templates/coordinate.md` (directive text only, no new state; two later milestones also edit this file)

### Step 3: An unpaired unit is never picked or dispatched, and the brief carries its issue

Pick-facts `unpaired`, dispatch-worker refuses a unit whose pick entry has `"issue": null` (not a missing key) with exit 1 and the ensure command, render-brief names the issue the work closes so the PR carries `Closes owner/repo#n`, progress-view shows it and the coordinator's exit-1 text says to run ensure, land its pointer PR and go back to pick (files: pick-facts.sh, pick-slice.jq, dispatch-worker.sh, render-brief.sh, progress-view.sh, their tests, koto-templates/coordinate.md exit-1 sentence only, coordinate evals).

### Step 4: A private roadmap's public milestone issue uses only checked author text

Visibility table, public fields, normalized leak check with rule-only refusals, no sub-issue link across visibility and no issue reference in private-side PR text (files: roadmap-issues-lib.sh, roadmap-issues_test.sh, checks.rs, roadmap-format.md).

### Step 5: Activation and the coordinator's reconcile give every Active roadmap its issues

Ensure in /roadmap activation PR and pointer PR at reconcile, sync at /roadmap done (files: roadmap SKILL.md, phase-4-validate.md, coordinate references/loop.md, roadmap evals).

### Step 6: Older roadmaps adopt their issues and drift is reported and repaired

Caller-authored exact-title adoption, two-match refusal, check and repair, leak-drift (files: roadmap-issues.sh, roadmap-issues-lib.sh, roadmap-issues_test.sh).

### Step 7: The cascade closes the roadmap's issue and free-form work creates or declines an issue

Run-cascade scans `**Issue:**` pointers beside its URL scan, never the roadmap's `issue:`, and closes the roadmap issue only when no open PR closes it, create-issue.sh --repo, /work-on free-form mode (files: run-cascade.sh, create-issue.sh, work-on SKILL.md, koto-templates/work-on.md, work-on and plan evals).

### Step 8: populate stops filing and renders prefixed labels

`populate --issues` exits 2 naming ensure, header ignored, prefix labels in rows, deps and graph, FC06 accepts them (files: populate.rs, table.rs, checks.rs, populate_cli.rs, roadmap_identity fixtures, claude-md-conventions.md).

## Implementation Sequence

The steps run in order. Step 8 depends on nothing and can run beside any
other step. Steps 3 and 4 need only Step 1, and Steps 5, 6 and 7 need
Step 2 (Step 5's `/roadmap done` runs the sync Step 2 adds), so each group
can run in any order once its dependency has landed.

Three files are shared with two later milestones: `pick-facts.sh`,
`koto-templates/coordinate.md` and `roadmap-status.sh`. Steps 1, 2 and 3
change them only by addition. `pick-facts.sh` gains an `issue` field and an
`unpaired` list. `roadmap-status.sh --confirm` gains one call and one output
line. `koto-templates/coordinate.md` changes directive text only, with no
new state or transition. No existing field, verdict code or test assertion
changes in any of the three.

Step 8 carries the populate table fault. A milestone heading with a prefix
label (`### M2: Search, index`) whose title holds a comma or `#N` is keyed
`F<n>` in the generated table, its Dependencies cell and its graph node.
`feature_aliases` and `render_issueless_diagram` in
`crates/shirabe/src/populate.rs` hardcode `F<id>`, and FC06's
`index_alias_resolves` accepts only `^F[0-9]+$`. The step uses the prefix
label as the alias everywhere and has FC06 accept it.
