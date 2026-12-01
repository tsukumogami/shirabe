---
schema: design/v1
status: Draft
problem: |
  /work-on's light review level almost never fires. The shipped rules let a
  change reach it only when every path is documentation or a test, every
  source file outside shirabe's own layout counts as unclassified, and the
  gate that was meant to widen the light cap measures a share of a handful
  of findings, so it can't pass. Meanwhile near-ceremonial seats sit on
  every panel, and a fix after an approved verdict re-runs seats whose
  verdict the fix didn't touch, in /work-on, in /design's final review and
  at the coordinator's land step alike.
---

# DESIGN: Review level by size and path risk

## Status

Draft

## Context and Problem Statement

`/work-on` sets a code change's review level from the facts of the change:
its size, the path classes it touches, and a few booleans
(`skills/work-on/references/review-levels.md`). The rules live in
`skills/work-on/references/review-level-rules.tsv`. Three levels exist:
`light` runs one seat, `standard` runs scrutiny and review (six seats), and
`full` adds a QA tester (seven). The light cap, shipped as the first step of
the lighter work-on runs design, lowers a `standard` floor to `light` for a
change of at most 200 lines and 5 files whose paths are all in the `docs` or
`test` class.

Light review reaches almost nobody. Across the review records of work-on runs
from 2026-10-10 to 2026-11-30 (887 runs with recorded facts), 754 ended at
`full`, 103 at `standard` and 20 at `light`. Since the release that set the
level from facts alone, 49 runs recorded a level and none was `light`. Three
things in the shipped rules explain it:

1. **The cap admits only documentation and tests.** A small script change is
   in the `executable` class, and a skill text change is in `instruction`.
   Both keep `standard`. Only 9 runs in two months were small enough and
   confined to docs and tests.
2. **Every source file outside shirabe's layout is unclassified.** The
   `executable` globs are `scripts/**`, `**/scripts/**` and `crates/**`. A
   Go file under `internal/` or a Rust file under `src/` matches no class, so
   it sets `unclassified`, which floors at `standard` and disqualifies the
   cap. In a repository set up fresh with the released plugin, no code
   change can ever be light.
3. **The gate for widening the cap can't be met.** The second cap step
   (`docs,test,executable,instruction`) waits for a seat analysis showing
   that fewer than 10% of the blocking findings in small changes came from
   seats the light panel lacks. Small changes produce so few blocking
   findings that the share is 0% or 100%: of the 55 small runs with no `full`
   rule whose paths fall in those four classes, 2 had a blocking finding, and
   both findings came from scrutiny seats. The share reads 100% while the
   rate is under 4% of runs.

Most runs are also large. The median change is about 560 lines over 7 files,
and `lines>400` was the first `full` cause for 521 of the 754 `full` runs.
That part is outside this design: the QA tester blocks on about 5% of its
runs and is load-bearing on large changes.

The panels carry ceremony beside the gates. Per seat-run, the review panel's
pragmatic seat blocked 1.0% of the time, against 6.0% for maintainer and 2.5%
for architect. The structural-format seats on the brief and design juries
fail 2% to 4% of the time and check what `shirabe validate` already checks.
`/design` runs a Phase 5 security researcher and then a Phase 6 security
seat over the same section.

Rounds also repeat verdicts. A blocked panel in `/work-on` already keeps
passed seats and runs one re-verifier, but three other places re-run every
seat after a fix:

- `/design` Phase 6: on `rerun`, `loop_back` or Continue-revising, the jury
  keys are removed and the whole jury runs again (6.2, 6.7).
- The coordinator's land step: a review round counts only at a fresh reviewed
  head (`skills/coordinate/scripts/land-check.sh`, step 4), so any commit
  after the round, a one-word fix included, needs a new round of at least
  three seats. 27 of 103 recorded rounds were re-rounds after a head move.
- `/execute`'s fix round after a conflicted rebase reviews the whole step
  again, by its own description "reviewed twice".

One document run in this repository took fourteen full rounds through the
first two together.

The October review of 168 panelled pull requests found that blocking
findings almost always led to a fix, and that about half were real behavior
defects. The gates work. This design removes the ceremony around them and
keeps every gate on risky paths.

## Decision Drivers

- **Keep every gate on risky paths.** CI on every pull request, the LLM
  review panels and the upstream documents stay. A change to an engine
  script, a koto template, a CI workflow or a security path keeps the full
  panel at any size.
- **Fix the cause, not the symptom.** Adding a level or a flag doesn't help
  when the rules never route to it. The change goes into the thresholds, the
  classes and the facts the floor reads.
- **Hold in a fresh repository.** Every fix lands in the product (a skill,
  script, template, default or document), and a repository set up with the
  released tools gets the behavior with no rule file of its own.
- **Evidence over intuition.** Each seat or round that leaves the default
  path cites its blocking rate or the review it duplicates. Each threshold
  is checked against recorded runs.
- **Measurable from what runs record.** The light share and the blocking
  rate on light-reviewed changes have to be readable from the review
  records after two weeks, without a new collection system.
- **A branch can't loosen its own review.** Rules are read from a copy the
  branch can't edit, as today.
- **Small, reversible steps.** Each change ships behind the rules file or a
  default a repository can override, with a tripwire that restores the
  heavier path.

## Considered Options

Not written yet: a later /design phase replaces this line.

## Decision Outcome

Not written yet: a later /design phase replaces this line.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
