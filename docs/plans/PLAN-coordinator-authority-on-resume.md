---
schema: plan/v2
status: Active
execution_mode: single-pr
split_mode_source: none
tracking_level: none
upstream: docs/designs/DESIGN-coordinator-authority-on-resume.md
milestone: "Coordinator authority on resume"
step_count: 5
---

# PLAN: Coordinator authority on resume

## Status

Active

## Scope Summary

The coordinate skill stops deciding from the authority it read at start. A
resume passes through a new `resume_read` state that reads niwa's answer once
and records what changed; each merge, close and release reads again for its
own point and decides from that read and the workspace's rules; a dispatch
that passes authority reads first and passes only what it shows. Every read
goes through one new reader, `authority-read.sh`, and the run keeps an
append-only record of what it holds and since when.

This plan covers the whole design in one pull request. niwa#1020 (the
in-place authority change, its retask, the since-when times and the gate
operations under each point) and niwa#1004 have landed. Every step is tested against a test double of `niwa authority
check`, so no step needs a live niwa change to show its behaviour.

## Decomposition Strategy

Walking skeleton. Step 1 crosses the path a widened grant takes, end to end:
the double's answer goes through the new reader, the merge fold that no
longer lets a start deny veto a fresh answer, and the command's own check,
to a merge the run takes itself. Step 2 adds the narrowing side on the same
path and the close and release steps, with hand-offs that name every cause.
Steps 3 and 4 add the two other places the run reads (on resume, and before
a dispatch that passes authority), and step 5 brings the skill's prose in
line. Each step adds the skill's script eval cases for what it adds.

## Steps

### Step 1: a manager given merge-pr after start merges the next pull request itself

**Goal**: A coordinate run whose start read lacked `merge-pr`, and whose
`niwa authority check` now shows it held with decider `session`, takes the
next reviewed merge itself instead of handing it to a person. The path runs
through the new single reader, the merge fold and the command's check.

**Acceptance Criteria**:
- [ ] With a test double whose answer lacks `merge-pr` at start and holds it at land, the land check prints a `permit` merge verdict with source `grant`, and the merge command is invoked with `--authority-answer` naming the pre-command read.
- [ ] The same run makes exactly two `niwa authority check` calls between
  the land check and the merge command (the step read and the pre-command
  read), counted by the double.
- [ ] A search over `skills/coordinate/` and
  `skills/execute/scripts/merge-exec.sh` finds `niwa authority` run only by
  `authority-read.sh`, and no file that opens niwa's own record file.
- [ ] The existing posture-read and merge-exec script suites pass.

**Check**: Run `scripts/check-skill.sh --changed coordinate` and see the new
widened-grant case pass with the double's call count of 2; the summary line
reports no failure.

**Dependencies**: None

**Files**: `skills/coordinate/scripts/authority-read.sh`,
`skills/coordinate/scripts/posture-read.sh`,
`skills/coordinate/scripts/board-lib.sh`,
`skills/execute/scripts/merge-exec.sh`,
`skills/coordinate/scripts/state-stored-set.sh`,
`skills/coordinate/scripts/land-check.sh`,
`skills/coordinate/scripts/land-merge.sh`,
`skills/coordinate/scripts/board-lib_test.sh`

### Step 2: a step the run can no longer take is handed over naming every cause

**Goal**: The start read writes the baseline `coord/authority_read.json` and one `start` entry per held authority. When the step's own read doesn't let the session take a merge, a
close or a release, or a workspace rule names the step's command, or the
read fails, the run hands the step over and the hand-off text names each cause. Routing comes from the last accepted read, not the start
capture.

**Acceptance Criteria**:
- [ ] After start, `record/authority.jsonl` holds one `start` entry per authority the double's answer holds and one for the level, and `coord/authority_read.json` holds that answer as `accepted`.
- [ ] With the double holding `merge-pr` at start and not at land, the merge
  is handed over and the hand-off names "the grant holds" with what it holds
  and "needs merge-pr".
- [ ] With `close-issue` removed after start, the next close is handed over
  naming the grant; with it added after start, the next close is taken.
- [ ] With `merge-pr` held and a deny rule naming the merge command in the
  instance's settings, the merge is handed to a person and the hand-off
  names the deny rule as the cause, though the grant would allow it.
- [ ] With `merge-pr` held and the double's `merge-pr` point listing
  `pr-merge` as `refused` by the gate table, the merge is handed to a person
  without the merge command running, and the hand-off names the denied
  operation and the table entry.
- [ ] With the double's `close-issue` point listing `issue-close` refused and
  `pr-close` not, an issue close is handed over naming the deny and a pull
  request close is taken; an answer with `gate_table: unreadable` hands
  every step over naming the unreadable table.
- [ ] A run already in flight with no `coord/authority_read.json` (started
  before this change) routes a held step to a person, naming the missing
  baseline.
- [ ] With the double timing out at a close, the close isn't taken: it is handed to the person the last accepted read names, the hand-off names the timed-out read, and the next report says so; no earlier read is used to take it.
- [ ] A held step routes to the person, dispatcher or `reports-to` that the
  last accepted read names, read from `coord/authority_read.json`.

**Check**: Run `scripts/check-skill.sh --changed coordinate` and see the
lost-grant, workspace-rule, gate-table, close and unreadable cases pass;
quote each case's hand-off line.

**Dependencies**: Step 1

**Files**: `skills/coordinate/scripts/step-read.sh`,
`skills/coordinate/scripts/posture-read.sh`,
`skills/coordinate/scripts/need-check.sh`,
`skills/coordinate/scripts/board-lib.sh`,
`skills/coordinate/scripts/land-check.sh`,
`skills/coordinate/koto-templates/coordinate.md`

### Step 3: every resume reads once and records what the run holds and since when

A resume passes through `resume_read`, which reads once, writes `gained`, `lost`, `moved` or `unreadable` entries only on a difference, dated with niwa's `since` and `level_since` (a `lost` entry with the read's time), and the progress view prints each held authority with its held-since time from niwa. The unreadable-read path is tested through `resume_read` itself.

### Step 4: a dispatch passes only the authority the run holds now

A dispatch that passes authority reads first, passes only what that read shows, resolves `own` from it, refuses on a failed read, and a dispatch with no grant makes no read.

### Step 5: the skill's prose describes reading at resume and at each step

`SKILL.md`, `references/loop.md` and `references/state-keys.md` describe the resume read, the step reads, `coord/authority_read.json` and the authority entries.

## Implementation Sequence

The steps run in order. Step 4 depends only on step 1 and can run beside
steps 2 and 3; step 5 comes last.
