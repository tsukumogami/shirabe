---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-roadmap-held-pull-request.md
milestone: "Roadmap held pull request"
step_count: 7
---

# PLAN: Roadmap held pull request

## Status

Active

## Scope Summary

With the one-login setting on, the manager that takes a roadmap opens one
pull request that closes the roadmap's issue, beside the milestones' held
pull requests in the roadmap's repository, keeps it current while each
milestone's held pull request lands that milestone's done edit on the
default branch, and at close-out, once every milestone's held pull request
has merged, puts the roadmap's Done move on it and merges it last. With the
setting off nothing changes.

The work is one new script, `skills/coordinate/scripts/roadmap-held.sh`
(`take`, `check`, `refresh`, `close-out`, `hand-back`), its test suite, four
check states in `skills/coordinate/koto-templates/coordinate.md` with their
verdict words, and three reference updates. It calls the held scripts under
`skills/execute/scripts/held/` and `scripts/held-setting.sh` unchanged, and
edits neither `take-check.sh`, `closeout-read.sh`, `pick-facts.sh` nor
`roadmap-status.sh`.

## Decomposition Strategy

Walking skeleton. Step 1 crosses the whole claim path for a roadmap: the
script reads the run's roadmap issue, opens the held pull request through
`held-open.sh`, records it, and reads it back with `check`, against the
coordinate gh stand-in with the held scripts stood in, so the test shows the
calls GitHub would see. Each later step adds one behaviour on that path:
the reports that stop the run, the refresh, the close-out and its merge,
the return to draft, the sub-issue guard and the hand-back gate, and last
the coordinate run calling the script at the right states. The template
changes once, in the last step, after the script's behaviour is fixed.

Steps 1 to 6 edit only the new script, its new test and, where a call needs
serving, the coordinate gh stand-in
(`skills/coordinate/scripts/testdata/gh`). Step 7 edits the shared
template and its registries.

## Steps

### Step 1: a manager takes a roadmap and holds one pull request that closes its issue

**Goal**: With the setting on, `roadmap-held.sh take` opens the roadmap's
held pull request through `held-open.sh` on `docs/roadmap-<n>` and records
it in `coord/held.json`; `check` reads it back.

**Acceptance Criteria**:
- [ ] `take` runs `held-open.sh --issue <roadmap issue> --branch
  docs/roadmap-<n> --session <s>`, prints `held=taken`, exits 0, and
  `coord/held.json` maps the roadmap's issue to the pull request.
- [ ] Run again, `take` passes `held-open.sh`'s reuse through and writes
  the same mapping.
- [ ] With the setting off, or a roadmap that names no issue, `take` prints
  `held=off`, exits 0 and calls no held script.
- [ ] `check` on an open recorded pull request prints `held=ok` and exits 0.
- [ ] With `--seal`, the verdict is one sealed token.

**Check**: `bash skills/coordinate/scripts/roadmap-held_test.sh` passes.

**Dependencies**: None

**Files**: `skills/coordinate/scripts/roadmap-held.sh`,
`skills/coordinate/scripts/roadmap-held_test.sh`

### Step 2: a decline and the reports that stop the run

**Goal**: `take` declines when `held-open.sh` exits 3 or 4, and `check`
reports a closed (6), merged (7) or unlinked (8) pull request, a changed
setting (9), and passes `held-check.sh`'s withdraw through as declined (3).

**Acceptance Criteria**:
- [ ] `held-open.sh` exit 3 or 4 makes `take` exit 3 with `next=` and write
  nothing to `coord/held.json`.
- [ ] `check` exits 6, 7 and 8 for a closed, merged and no-longer-closing
  pull request, 9 for a pull request recorded while the setting now reads
  off, and 3 when `held-check.sh` withdrew; each prints `next=`.
- [ ] A failed read exits 2 and writes nothing.

**Check**: `bash skills/coordinate/scripts/roadmap-held_test.sh` passes.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/roadmap-held.sh`,
`skills/coordinate/scripts/roadmap-held_test.sh`

### Step 3: refresh keeps the held pull request current without rebasing or forcing

**Goal**: `refresh` merges the default branch into the held branch through
GitHub's update-branch, pinned to `expected_head_sha`, and `check` runs it.

**Acceptance Criteria**:
- [ ] A held head that already contains the default branch calls no
  update-branch and prints `refreshed=<head>`.
- [ ] A behind head calls update-branch with the head it read and prints
  the new head; a head that doesn't move in the bounded wait exits 11; a
  422 exits 4; a 403 or 404 exits 2; each with `next=`.
- [ ] No call carries a force option or a rebase.

**Check**: `bash skills/coordinate/scripts/roadmap-held_test.sh` passes.

**Dependencies**: Step 2

**Files**: `skills/coordinate/scripts/roadmap-held.sh`,
`skills/coordinate/scripts/roadmap-held_test.sh`,
`skills/coordinate/scripts/testdata/gh`

### Step 4: close-out writes Done on the held pull request and merges it last, or leaves it ready

**Goal**: `close-out` refuses while a milestone doesn't close, refreshes,
commits the Done move as `Mark the roadmap done` through
`hl_contents_commit`, checks the diff is exactly that move, marks it ready,
and merges under the posture's `merge:permit`, else exits 10.

**Acceptance Criteria**:
- [ ] A milestone not closing on the default branch exits 4 naming it.
- [ ] The Done commit changes only the frontmatter `status` and the
  `## Status` line, and a second run skips the write.
- [ ] A diff carrying any other change exits 4 and marks nothing ready.
- [ ] With `merge:permit`, it marks ready, merges through
  `merge-exec.sh` at the checked head, reads `MERGED` and runs
  `held-mark.sh --state merged`; without it,
  it marks ready and exits 10 naming why.
- [ ] A pull request a person already merged, with the roadmap Done on the
  default branch, reads `held=merged`.

**Check**: `bash skills/coordinate/scripts/roadmap-held_test.sh` passes.

**Dependencies**: Step 3

**Files**: `skills/coordinate/scripts/roadmap-held.sh`,
`skills/coordinate/scripts/roadmap-held_test.sh`,
`skills/coordinate/scripts/testdata/gh`

### Step 5: check returns a ready held pull request to draft when a milestone reopens

**Goal**: When the roadmap at the held head reads Done and a milestone on
the default branch no longer closes, `check` returns the pull request to
draft and then commits `Return the roadmap to active`.

**Acceptance Criteria**:
- [ ] A ready pull request carrying Done with a reopened milestone is made
  a draft before the revert commit, and `check` prints `held=ok`.
- [ ] A draft still carrying Done (an interrupted return) gets the revert.

**Check**: `bash skills/coordinate/scripts/roadmap-held_test.sh` passes.

**Dependencies**: Step 4

**Files**: `skills/coordinate/scripts/roadmap-held.sh`,
`skills/coordinate/scripts/roadmap-held_test.sh`,
`skills/coordinate/scripts/testdata/gh`

### Step 6: close-out waits for every milestone's held pull request, and hand-back is a gate

**Goal**: `close-out` reads the roadmap issue's sub-issues and refuses
while one is open, naming its own open closing pull request from
`held-read.sh`; `hand-back` refuses while the record holds a verdict owed
or a side effect in flight, and closes nothing.

**Acceptance Criteria**:
- [ ] An open sub-issue exits 4 with `blocker=` naming it and its own pull
  request (not the roadmap's, which `held-read.sh` prints `via=roadmap`).
- [ ] Every sub-issue closed lets the close-out go on.
- [ ] `hand-back` exits 4 listing a verdict-owed row or a pending side
  effect, and 0 (`held=clear`) on a clear record, making no GitHub call.

**Check**: `bash skills/coordinate/scripts/roadmap-held_test.sh` passes.

**Dependencies**: Step 4

**Files**: `skills/coordinate/scripts/roadmap-held.sh`,
`skills/coordinate/scripts/roadmap-held_test.sh`,
`skills/coordinate/scripts/testdata/gh`

### Step 7: the coordinate run takes, checks, closes out and hands back the roadmap at the right states

**Goal**: The template runs the script in four new check states, routed by
new verdict words.

**Acceptance Criteria**:
- [ ] `coord-verdict.sh` maps `held-off` to `held-clear` to 110 to 122, and
  its table test pins every new arm.
- [ ] `roadmap_held_take` follows `take_roadmap`'s take-own and
  `take_roadmap_write`'s take-confirmed; `roadmap_held_check` follows
  `dispatch_check`'s ok; `roadmap_held_close` follows `roadmap_close`'s
  ready; `roadmap_hand_back` follows `roadmap_close_step`'s handed_over.
- [ ] An engine test drives the shipped template through each new route.
- [ ] The template's registries, `coordinate.compat.json`, the suite lists
  and the eval cases name the new states and suites.
- [ ] The three references describe the roadmap's held pull request.

**Check**: `scripts/check-skill.sh --changed coordinate` passes.

**Dependencies**: Step 5, Step 6

**Files**: `skills/coordinate/koto-templates/coordinate.md`,
`skills/coordinate/koto-templates/coordinate.compat.json`,
`skills/coordinate/scripts/coord-verdict.sh`,
`skills/coordinate/scripts/coord-verdict-table_test.sh`,
`skills/coordinate/scripts/coordinate-roadmap-held_engine_test.sh` (new),
`skills/coordinate/scripts/take-release_engine_test.sh`, the template's
registries where the new states need entries
(`skills/coordinate/scripts/directive-ceiling.tsv`,
`skills/coordinate/scripts/entry-ceiling.tsv`,
`skills/coordinate/scripts/template-fingerprint.jq`), the suite lists under
`scripts/ci/` and `scripts/bash-floor/`, `skills/coordinate/check-skill.tsv`,
`skills/coordinate/evals/evals.json`,
`skills/coordinate/references/landing-milestone-roadmap.md`,
`skills/coordinate/references/loop.md` and
`skills/roadmap/references/roadmap-format.md`

## Implementation Sequence

The held pull request work (`scripts/held-setting.sh`, `scripts/fleet-id.sh`
and `skills/execute/scripts/held/`) and the assignment take and release
states are on the default branch, and `take-check.sh` already opens the
milestones' held pull requests and closes the recorded ones at every
release. This plan calls them unchanged.

| Step | Files | Depends on |
|------|-------|------------|
| 1 | `roadmap-held.sh`, `roadmap-held_test.sh` | none |
| 2 | same two files | Step 1 |
| 3 | same two files, `testdata/gh` | Step 2 |
| 4 | same three files | Step 3 |
| 5 | same three files | Step 4 |
| 6 | same three files | Step 4 |
| 7 | the template, its registries, the verdict table, the engine test, the lists, the evals and the references | Steps 1 to 6 |

The steps run in order in one pull request. Step 7 is the only step that
edits `coordinate.md`, and it edits it once.
