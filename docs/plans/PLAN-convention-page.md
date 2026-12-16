---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-convention-page.md
milestone: "Convention page"
step_count: 7
---

# PLAN: Convention page

## Status

Active

## Scope Summary

A public guide that lets someone read, take and release work on GitHub by
hand, held to the claim classifier by a test so the two can't drift; a
same-repository rule for claim inheritance; and a `publish` subcommand on
`roadmap-issues.sh` that moves one unheld milestone into a work repository
and carries nothing private with it.

## Decomposition Strategy

Walking skeleton. Step 1 crosses both paths the design opens on one real
input each: a free milestone published end to end over the stubbed `gh` the
roadmap tests already use, and a first guide page compared with the
classifier's declared readings by a test that CI runs. Later steps add the
refusals and the preview, the same-repository inheritance rule, re-runs after
a partial failure, the pointer pull request and the check change, the full
guide, and the /roadmap skill section, each on top of what already works.

## Steps

### Step 1: a free milestone publishes end to end, and the guide's readings are held to the classifier

**Goal**: The walking skeleton crosses both paths the design opens, on one real
input each. `roadmap-issues.sh publish --confirm --no-pr` runs against a fixture
roadmap with one free milestone under a roadmap issue the caller holds, over the
stubbed `gh` in `skills/roadmap/scripts/testdata/gh`, and makes every write. And
a first `docs/guides/taking-work-by-hand.md` with its `## Reading an issue`
section is compared with a `CS_STATES` list and `CS_SILENT_HOURS` in
`scripts/lib/claim-state.sh` by `scripts/taking-work-guide_test.sh`, run from the
`unit-claim` entry in `scripts/ci/static-checks.list`.

**Acceptance Criteria**:

- [ ] The stubbed `gh` answers the reads publishing makes (assignees,
  closing pull requests, the fields `unit-claim.sh read` asks for,
  `repo view --json` with visibility, issues enabled and archived, and
  `issue view` with comments), telling the roadmap-issues query shape
  apart from the one `unit-claim.sh read` sends, and appends each `issue create`, `issue
  comment` and `issue close` to a call log; the existing
  `roadmap-issues_test.sh` cases still pass over the extended stub.
- [ ] Over the stubbed `gh`, `publish <roadmap> <TAG> --repo <work repo>
  --title-file T --body-file B --confirm --no-pr` exits 0 and prints
  `published`, `commented`, `closed ... not-planned` and `recorded` lines in
  that order; the stub's call log shows the issue created in the work
  repository with exactly the supplied title and body and no label, one comment
  reading `Published as <owner>/<name>#<number>.` on the original, and the
  original closed with reason not planned.
- [ ] After that run the milestone's `**Issue:**` line in the working-tree
  roadmap names the published issue, no other line of the roadmap changed, and
  `roadmap-issues.sh resolve <roadmap> <TAG>` prints the published issue.
- [ ] `bash scripts/taking-work-guide_test.sh` exits 0 on the new page, and
  exits non-zero naming both sides when a reading is removed from the page,
  when `CS_SILENT_HOURS` is changed alone, when either file is missing, and
  when either side yields no readings or no period.
- [ ] `bash scripts/lib/claim-state_test.sh` exits 0 with a case that fails
  when the classifier emits a reading not in `CS_STATES` or `CS_STATES` lists a
  reading no fixture produces.
- [ ] The `unit-claim` entry's command runs the guide test, and its path list
  includes the page and the test, so a pull request touching only the page
  runs it.

**Check**: Run `bash skills/roadmap/scripts/roadmap-issues_test.sh` and see the
new publish case pass; run `bash scripts/taking-work-guide_test.sh` and see
exit 0, then delete the **contested** bullet from the page, re-run, and see it
fail naming `contested` as missing from the page.

**Dependencies**: None

**Files**: `scripts/lib/claim-state.sh`, `scripts/lib/claim-state_test.sh`, `docs/guides/taking-work-by-hand.md`, `scripts/taking-work-guide_test.sh`, `scripts/ci/static-checks.list`, `skills/roadmap/scripts/roadmap-issues.sh`, `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/roadmap/scripts/testdata/gh`

### Step 2: publishing refuses a taken milestone or unsafe text and previews without writing

**Goal**: Every read the design puts before a write runs, in order, and stops
the run at the first refusal with a message naming the reason; without
`--confirm` the step prints a preview and writes nothing.

**Acceptance Criteria**:

- [ ] Over the stubbed `gh`, publishing refuses and names the reason, with the
  call log showing no create, comment, close or edit, for: a roadmap issue
  assigned to another account (named), unassigned (`nobody holds the roadmap`),
  or assigned to the caller and another account (the other named); a milestone
  assigned to another account or to the caller (named, as an assignment); a
  milestone with an open closing pull request, the caller's included (author
  and number named); a closed milestone (done); a contested one; and an
  unreadable claim.
- [ ] A milestone with no assignee and no closing pull request under a roadmap
  the caller holds, which the classifier reads as `claim=own` with
  `via=roadmap`, is allowed.
- [ ] A work repository that doesn't exist, has issues disabled, is archived,
  is the roadmap's own repository written in a different case, or is private
  under a public roadmap repository is refused.
- [ ] Text containing the roadmap repository's `owner/name`, its bare name in
  any case, a URL into it, an `owner/name#n` reference to it, or a word ending
  in `.md` is refused with the matched part quoted; text with the name only
  inside a longer word, or a path not ending in `.md`, is accepted.
- [ ] Without `--confirm`, a publishable milestone prints the work
  repository's canonical name and visibility, the title and the body, exits 0,
  and the call log shows no write.

**Check**: Run `bash skills/roadmap/scripts/roadmap-issues_test.sh` and see
one passing case per refusal above, each asserting the message and an empty
write log, plus the preview case.

**Dependencies**: Step 1

**Files**: `skills/roadmap/scripts/roadmap-issues.sh`, `skills/roadmap/scripts/roadmap-issues_test.sh`, `skills/roadmap/scripts/testdata/gh`

### Step 3: a published issue reads free to every login while same-repository milestones keep inheriting

The classifier passes a parent's holder down only to an issue in the parent's own repository, compared case-insensitively, with the shared claim fixture's default parent moved into the issue's repository so existing roadmap cases still inherit.

### Step 4: a re-run after a failed write finishes without creating a second issue

A failure after the comment is finished by a re-run, and a same-title issue the comment never named is refused and named.

### Step 5: the repointed record reaches the default branch and check follows the published issue

The record change goes through the pointer pull request by default, and a published issue closed by a merged work-repository pull request reads awaiting-verdict.

### Step 6: the guide walks a reader through taking, releasing, the per-user setting and published milestones

The full page stays under 900 words with none of the banned words, and the README links it.

### Step 7: the roadmap skill tells a holder when to publish and to show the preview before confirming

The /roadmap SKILL.md section and its eval scenarios pass `scripts/check-skill.sh --changed roadmap`.

## Implementation Sequence

The steps run in order. Step 3 and step 5 need only the skeleton and can run
beside step 2; step 6 waits on step 3, and step 7 on steps 2 and 4.
