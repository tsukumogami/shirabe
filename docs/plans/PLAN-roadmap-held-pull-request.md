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

With the one-login setting on, the manager that takes a roadmap holds one
pull request that closes the roadmap's issue for as long as it drives the
roadmap, keeps that pull request mergeable while each milestone's held pull
request, in the same repository, lands that milestone's done edit on the
default branch, and at close-out, once every milestone's held pull request
has merged, puts the roadmap's Done move on it and merges it last. A second manager on the same
login sees the open closing pull request and leaves the roadmap alone. With
the setting off nothing changes: assignment alone decides.

The work is one new script, `skills/coordinate/scripts/roadmap-held.sh`
(`take`, `check`, `refresh`, `close-out`, `hand-back`), its test suite, a
narrow set of state and gate additions in
`skills/coordinate/koto-templates/coordinate.md`, and three reference
updates. It reuses the per-unit held pull request work (its opener, local
record, withdraw, release and setting reader) and the assignment take and
release work, and adds no second claim mechanism.
`skills/coordinate/scripts/pick-facts.sh` and `roadmap-status.sh` are not
edited.

## Decomposition Strategy

Walking skeleton. Step 1 crosses the whole claim path for a roadmap: the
script reads a roadmap file, finds its issue, takes it, opens the held pull
request through the per-unit opener, reads it back with `check`, and hands
it back, all against a gh stub that records every call, so the test shows
the calls GitHub would see. Each later step adds one behaviour on that path:
declining and the race rule, keeping the pull request current, the close-out
and its merge, the return to draft, and finally the coordinate run calling
the script at the right states. The template wiring comes last so the shared
file changes once, in one narrow edit, after the script's behaviour is
fixed.

Shared files and the earlier work each step sits on:

- Steps 1 to 6 edit only the new script and its new test. They sit on the
  per-unit held pull request work (opener, record, withdraw, release,
  setting reader) and the assignment take and release scripts, calling them
  unchanged.
- Step 7 edits `skills/coordinate/koto-templates/coordinate.md`, the one
  shared file in this plan. It adds a `roadmap_held_take` state after the
  assignment work's `take_roadmap_write`, a `check` gate in
  `dispatch_check`, `check` and `refresh` after `roadmap_status`'s confirm,
  a `roadmap_held_close` state before `roadmap_close_step`, and a
  `hand-back` gate in `teardown_handoff` before
  `release_roadmap_handed_over`. It sits on the assignment work's take and
  hand-back states in that template, routes a decline to its existing
  `done_declined` terminal, and adds routes to them without changing any
  route they already have except `take_roadmap`'s take-own route, retargeted
  to `roadmap_held_take`; `take_milestone` is not edited. Its gates follow the
  template's `coord-verdict.sh` pattern, with the new verdict codes added to
  that script's table and its shape tests. It also adds an engine test for the new routes and edits
  `skills/coordinate/references/landing-milestone-roadmap.md`,
  `skills/coordinate/references/loop.md` (its "Handing over" section) and
  `skills/roadmap/references/roadmap-format.md` (the roadmap's own Done).

## Steps

### Step 1: a manager takes a roadmap and holds one pull request that closes its issue

**Goal**: With the setting on, `roadmap-held.sh take` reads a roadmap file,
finds the roadmap's issue, takes it, opens the held pull request through the
per-unit opener, and records it; `check` reads it back and `hand-back`
releases it. The test runs on a fixture roadmap against a gh stub that
records each call.

**Acceptance Criteria**:
- [ ] On a fixture roadmap whose issue is unassigned with no closing pull
  request, `take` prints `held=taken pr=<url>` and exits 0, and the stub's
  call log shows the issue assigned to the login and one draft pull request
  opened whose body closes that issue.
- [ ] Run a second time in the same session, `take` prints
  `held=resumed pr=<url>`, exits 0 and opens nothing.
- [ ] `check` on the held pull request prints `held=ok` and exits 0.
- [ ] `hand-back` closes the pull request without a comment, removes the
  assignment, exits 0, and a second `hand-back` writes nothing and exits 0.
- [ ] With the setting off, `take` prints `held=off`, assigns the issue,
  and the call log shows no pull request opened.
- [ ] No title, body, branch name or commit message in the call log holds
  an HTML comment, any of the words shirabe, koto or niwa, the test's run
  or session id, or a line matching `^[a-z_]+=`.

**Check**: Run `bash skills/coordinate/scripts/roadmap-held_test.sh` and see
the cases named `take opens the held pull request`, `take resumes`,
`check reads ok`, `hand-back releases`, `setting off` and
`no identifying text` each report pass, and the suite exit 0.

**Dependencies**: None

**Files**: `skills/coordinate/scripts/roadmap-held.sh`,
`skills/coordinate/scripts/roadmap-held_test.sh`

### Step 2: a second manager on the same login leaves a held roadmap alone

**Goal**: `take` declines a roadmap someone else holds, and when two
managers open closing pull requests at once, the higher-numbered one
withdraws; every decline prints a way forward.

**Acceptance Criteria**:
- [ ] With an open closing pull request the record doesn't list, `take`
  prints `held=elsewhere pr=<url>`, exits 3, writes nothing, and prints a
  `next=` line.
- [ ] With the issue assigned to another login, `take` exits 3 and writes
  nothing.
- [ ] When the race read finds a lower-numbered foreign closing pull
  request after this manager opened its own, `take` withdraws its own
  through the per-unit withdraw and exits 3.
- [ ] When the race read finds only a higher-numbered foreign closing pull
  request, `take` keeps its own and prints `held=taken`.
- [ ] A failed GitHub read exits 2, writes nothing and prints `next=`.
- [ ] `check`, run before the session records any dispatch, repeats the
  race read: with a lower-numbered foreign closing pull request now present
  it withdraws its own and exits 3; with none it prints `held=ok`.

**Check**: Run `bash skills/coordinate/scripts/roadmap-held_test.sh` and see
the cases `declines held elsewhere`, `declines other assignee`,
`race: higher number withdraws`, `race: lower number keeps`, `second race read in check` and
`read failure writes nothing` each report pass.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/roadmap-held.sh`,
`skills/coordinate/scripts/roadmap-held_test.sh`

### Step 3: refresh keeps the held pull request current without rebasing or forcing

`refresh` calls update-branch pinned to the expected head, prints `refreshed=<sha>`, and maps a timeout to 11, a moved head or a conflict to 4 and a permission refusal to 2, each with `next=` (script and test only).

### Step 4: close-out writes Done on the held pull request and merges it last, or leaves it ready for a person

`close-out` refuses until every milestone is closed and a refresh landed, writes the Done move as `Mark the roadmap done` pinned to the blob sha, checks the diff is only that move, marks it ready, and merges with the grant or exits 10 naming why; the sub-issue guard joins this condition in step 6 (script and test only).

### Step 5: check returns a ready held pull request to draft when a milestone reopens

`check` returns the pull request to draft and then writes the revert commit (`Return the roadmap to active`) when the roadmap file at the held branch's head reads Done (ready, or a draft an interrupted return left; after a completed revert it prints `held=ok`) and the roadmap at the default branch's head no longer has every milestone closed or a required check failed on the Done commit, and reports a closed, merged-early or unlinked pull request or a changed setting with exits 6, 7, 8 and 9 and a `next=` each (script and test only).

### Step 6: close-out waits for every milestone's held pull request, and hand-back leaves them open

`close-out` reads the roadmap issue's sub-issues and refuses, naming the pull request, while any milestone's held pull request is open even if the roadmap file already reads that milestone closed, and `hand-back` closes only the roadmap's held pull request, leaving every milestone's held pull request and assignee as it was, so inherited claims lapse and delegated ones stay; its test also runs the per-unit reading against a held roadmap to check R19's three cases, adding no reader of its own (script and test only).

### Step 7: the coordinate run takes, checks, refreshes, closes out and hands back the roadmap at the right states

The template gains the held take state after the assignment take, the dispatch check gate, check and refresh after `roadmap_status`'s confirm, which follows every milestone's held pull request merge and every roadmap edit merge, the held close state and the hand-back gate, with an engine test, and the three references describe the roadmap's held pull request beside the milestones' and merging after them.

## Implementation Sequence

The assignment work (`scripts/unit-claim.sh` and its take and hand-back
states in `coordinate.md`) is on the default branch. Step 1 can't start
until the per-unit held pull request work (`held-setting.sh`,
`held-read.sh`, `held-open.sh`, `held-withdraw.sh`, `held-release.sh`,
`held-own.sh`) has landed there too, and step 6 needs milestone issues
created as sub-issues of the roadmap's issue in the roadmap's repository; this plan calls them unchanged, and the gh stub in step 1
mimics the GitHub calls they make.

| Step | Files | Depends on | Sits on |
|------|-------|------------|---------|
| 1 | `skills/coordinate/scripts/roadmap-held.sh`, `skills/coordinate/scripts/roadmap-held_test.sh` | none in this plan | per-unit opener, record, setting reader; `unit-claim.sh` |
| 2 | same two files | Step 1 | per-unit withdraw and closing-pull-request read |
| 3 | same two files | Step 2 | GitHub's update-branch API only |
| 4 | same two files | Step 3 | per-unit merge-last step |
| 5 | same two files | Step 4 | nothing new |
| 6 | same two files | Step 4 | the milestone issue work's sub-issues of the roadmap's issue |
| 7 | `skills/coordinate/koto-templates/coordinate.md`, `skills/coordinate/scripts/coordinate-roadmap-held_engine_test.sh` (new), the template's registries where the new states need entries (`directive-ceiling.tsv`, `entry-ceiling.tsv`, the template fingerprint, `coordinate-template-structure_engine_test.sh`, `skill-states_test.sh`), and the three references | Steps 2 to 6 | the assignment work's take and hand-back states |

Steps 3 to 7 stay one-line outlines here on purpose: this plan details only
its first two steps, and each later step is detailed, with its criteria and
check, after the step before it is done.

The steps run in order in one pull request. Steps 3 to 6 touch only the
script and its test, so their work can overlap once step 2 lands, but each
adds cases to the same test file, so running them one after another avoids
conflicts there. Step 7 waits for all of them: it is the only step that
edits `coordinate.md`, and it edits it once.
