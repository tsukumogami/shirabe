---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-work-repository-fit.md
milestone: "Work repository fit"
step_count: 6
---

# PLAN: Work repository fit

## Status

Active

## Scope Summary

A session in a repository that doesn't use shirabe reads that repository's
assignment as the only claim: it declines a free issue it can't assign
before writing, a milestone issue there doesn't inherit its roadmap's holder,
the roadmap sync leaves the issue alone, and nothing it writes there names
the toolkit. A roadmap's holder can publish a milestone to a work repository
or bind it to an existing issue there, and a guide tells shirabe users how
all of it works.

## Decomposition Strategy

Horizontal by layer, in dependency order. The claim library changes first,
since every take, the pick and publishing read through it. The text and sync
changes are independent of it and small. Publishing and binding build on the
library's repository boundary and the classifier's verdicts. The guide comes
last so it describes what landed.

## Steps

### Step 1: inheritance stops at the roadmap's repository

**Goal**: The classifier passes a parent's holder down only when the issue
and the parent are in the same repository, and every reader feeds it the two
repository names.

**Acceptance Criteria**:

- [x] `claim-state_test.sh` has cases where a milestone with no assignee and
  no closing pull request under an assigned roadmap reads free when the
  parent is in another repository, inherits when it is the same repository
  in different case, and inherits when either name is missing.
- [x] `unit-claim.sh read --parent` reads `nameWithOwner` for both
  repositories; a cross-repository case in `unit-claim_test.sh` reads free and
  the existing `via=roadmap` cases still pass with the fixture's default
  parent moved into the issue's repository.
- [x] `pick-facts.sh` reads the parent's `nameWithOwner`, and a
  cross-repository case in its suite reads free.
- [x] The `unit-claim` CI entry's commands and the pick-facts suite pass.

**Check**: `bash scripts/lib/claim-state_test.sh && bash scripts/unit-claim_test.sh && bash skills/coordinate/scripts/pick-facts_test.sh`.

**Dependencies**: None

**Files**: `scripts/lib/claim-state.sh`, `scripts/lib/claim-state_test.sh`, `scripts/lib/gh-issue-testlib.sh`, `scripts/unit-claim.sh`, `scripts/unit-claim_test.sh`, `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/pick-facts_test.sh`

### Step 2: a session declines a free issue it can't assign

**Goal**: The claim read reports whether the account can assign issues in the
issue's repository, and every take path and the pick decline a free issue it
can't assign, with no write and a reason the person can act on.

**Acceptance Criteria**:

- [x] The classifier's output carries `assignable`, false for READ, true for
  TRIAGE, WRITE, MAINTAIN, ADMIN and a missing value.
- [x] `unit-claim.sh read` prints `assignable=`; a free issue or a milestone
  owned through its roadmap in a READ repository prints
  `verdict=take-needs-assignment`, a `next=` naming the repository and login,
  and exits 14; an issue assigned to the login alone there exits 0 take-own.
- [x] `issue-take.sh read` stores `declined` with the reason on exit 14, and
  the /work-on take engine test shows no assignment written.
- [x] `take-check.sh` finishes take-held with the reason on exit 14, and the
  coordinate take engine test shows no write.
- [x] `work-on-open.sh` refuses with `refused=needs-assignment`; `claim-check.sh`
  records `needs-assignment` with the next step.
- [x] `pick-facts.sh` reads `viewerPermission`, marks such a unit
  `claim: "needs-assignment"` with a reason, doesn't offer it, and counts it
  with held units in the all-held verdict; `progress-view.sh` lists it with a
  reason.
- [x] With no permission returned, every path takes as before.

**Check**: the Step 1 suites plus `bash skills/execute/scripts/claim-check_test.sh`,
`bash skills/work-on/scripts/take-release_engine_test.sh`,
`bash skills/coordinate/scripts/take-release_engine_test.sh` and the
work-on-open and progress-view suites.

**Dependencies**: Step 1

**Files**: `scripts/lib/claim-state.sh`, `scripts/lib/claim-state_test.sh`, `scripts/lib/gh-issue-testlib.sh`, `scripts/unit-claim.sh`, `scripts/unit-claim_test.sh`, `skills/work-on/scripts/issue-take.sh`, `skills/work-on/scripts/work-on-open.sh`, `skills/coordinate/scripts/take-check.sh`, `skills/execute/scripts/claim-check.sh`, `skills/coordinate/scripts/pick-facts.sh`, `skills/coordinate/scripts/progress-view.sh`, and their tests

### Step 3: the work repository sees nothing of the toolkit, and the sync leaves its issues alone

**Goal**: The outside-check comment is reworded, the no-tool-content test
holds every default writer to the word list, and the roadmap sync writes
nothing to an issue outside the roadmap's repository.

**Acceptance Criteria**:

- [x] `ci-relevant.sh`'s comment no longer says "This run".
- [x] `no-tool-content_test.sh` greps every title, body and write argument
  for the word list and the phrase "this run" (the list kept in
  `scripts/lib/tool-words-testlib.sh`), covers `held-open.sh`, and fails
  when a planted capture carries one of the words; `ci-relevant_test.sh`
  holds the outside-check comment to the same list.
- [x] `roadmap-issues.sh sync` prints `left <ref> -- outside <repo>` for a
  disagreeing issue outside the roadmap's repository and the stub's log
  shows no write to it; `check` still prints `disagree` for it, and prints
  `awaiting-verdict` for one closed by a merged pull request in its own
  repository.

**Check**: `bash skills/execute/scripts/held/no-tool-content_test.sh && bash skills/roadmap/scripts/roadmap-issues_test.sh` and the ci-relevant suite.

**Dependencies**: None

**Files**: `skills/work-on/scripts/ci-relevant.sh`, `skills/work-on/scripts/ci-relevant_test.sh`, `scripts/lib/tool-words-testlib.sh`, `skills/execute/scripts/held/no-tool-content_test.sh`, `skills/roadmap/SKILL.md`, `skills/roadmap/scripts/roadmap-issues.sh`, `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/roadmap/scripts/testdata/gh`

### Step 4: a free milestone publishes to a work repository

**Goal**: `roadmap-issues.sh publish` runs every read, previews without
`--confirm`, and with it creates the issue, comments `Tracked in <ref>.`,
closes the original as not planned and repoints the record, finishing a
re-run after a partial failure without a second issue.

**Acceptance Criteria**:

- [x] Over the stubbed `gh`, a confirmed publish prints `published`,
  `commented`, `closed ... not-planned` and `recorded` in order; the log
  shows the issue created with exactly the supplied title and body and no
  label, the one comment, and the close with reason not planned; the record
  names the new issue and nothing else in the roadmap changed.
- [x] One refusal case each, with an empty write log: roadmap issue held by
  another, unassigned, or shared; milestone assigned to another or to the
  caller; an open closing pull request; done; contested; unreadable; a work
  repository missing, archived, issues off, the roadmap's own in another case,
  or private under a public roadmap; each text pattern of R15, with the
  accepted near-misses; a same-title open issue by the caller.
- [x] Without `--confirm`, the preview prints and the log shows no write.
- [x] A failed close, and separately a failed record change, after the
  comment: the re-run finishes without a second create; a failed comment: the
  re-run refuses, naming the issue.
- [x] Without `--no-pr`, the record change goes through the pointer pull
  request.

**Check**: `bash skills/roadmap/scripts/roadmap-issues_test.sh`.

**Dependencies**: Step 1

**Files**: `skills/roadmap/scripts/roadmap-issues.sh`, `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/roadmap/scripts/testdata/gh`

### Step 5: a milestone binds to an existing issue, and the roadmap skill says when to use either

**Goal**: `roadmap-issues.sh bind` shares publish's holder, claim and
repository reads, checks the target, writes nothing in the work repository,
and marks the original and the record the same way. The `/roadmap` skill
gains a section on publishing and binding.

**Acceptance Criteria**:

- [x] A confirmed bind prints `bound`, `commented`, `closed ... not-planned`
  and `recorded`; the stub's log shows no write of any kind to the work
  repository.
- [x] Bind refuses a pull request, a closed issue, a missing issue, an issue
  in the roadmap's repository and one another milestone records, and the
  same taken milestones and holders publish refuses, each with an empty log.
- [x] The preview writes nothing; a re-run after a failed close finishes it.
- [x] `skills/roadmap/SKILL.md` says when a holder publishes or binds, that
  the preview is shown to the holder before `--confirm`, and what is
  checked; `scripts/check-skill.sh --changed roadmap` passes with the new
  eval scenarios.

**Check**: `bash skills/roadmap/scripts/roadmap-issues_test.sh && bash scripts/check-skill.sh --changed roadmap`.

**Dependencies**: Step 4

**Files**: `skills/roadmap/scripts/roadmap-issues.sh`, `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/roadmap/scripts/testdata/gh`, `skills/roadmap/SKILL.md`, `skills/roadmap/evals/evals.json`, `scripts/cases/roadmap-publish-bind.sh`

### Step 6: shirabe users can read how claiming works in other repositories

**Goal**: A guide for shirabe users explains claiming, working in a
repository that doesn't use shirabe, and publishing and binding, and the
README links it.

**Acceptance Criteria**:

- [x] `docs/guides/claiming-work.md` covers assignment as the claim,
  inheritance within the roadmap's repository, getting assigned where the
  account can't assign, that a session adds nothing to a work repository's
  process, and publishing and binding; it links the held pull request guide.
- [x] `README.md` links the guide.

**Check**: read the guide against the PRD's Documentation criteria.

**Dependencies**: Step 2, Step 5

**Files**: `docs/guides/claiming-work.md`, `README.md`

## Implementation Sequence

Step 1, then Step 2. Step 3 is independent and can land at any point. Step
4 needs Step 1's boundary, Step 5 needs Step 4, and Step 6 comes last.
