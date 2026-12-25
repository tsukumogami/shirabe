# Phase 5: Dependency Mapping

Define the dependency graph between issues.

## Resume Check

If key `work/dependencies.md` exists in `plan-<topic>`, read it and skip to Phase 6.

## Prerequisites

Read:
- Key `work/decomposition.md` - Issue outlines with initial dependencies
- Key `work/manifest.json` - Generated issue bodies (keys `work/issue_<id>_body.md`) and complexity levels. Phase 4 writes it, and a review loop-back to this phase keeps it; this phase only corrects its `dependencies` fields (step 5.5a)
- Key `work/review_loopback.md`, when it exists - The findings of the review that sent the plan back (step 5.1a)

## Goal

Establish clear sequencing:
- Which issues block which others
- What can be parallelized
- Critical path through implementation

## Input Type Branching

Read `input_type` from key `work/decomposition.md`'s YAML frontmatter.

- **design** or **prd**: Follow the standard dependency flow (steps 5.1 through 5.6)
- **roadmap**: Follow the roadmap dependency import flow (step 5.R1), then rejoin at step 5.1a

**Plan version `v2`** (`plan_version: v2` in the decomposition frontmatter):
the entries are steps and their dependencies are `Step <N>` references to
earlier steps, never `<<ISSUE:N>>`. Run steps 5.1 to 5.6 over the steps,
writing `Step <N>` wherever the artifact below says `Issue <N>`; a dependency
on a later step is a decomposition problem, like a cycle. The artifact is for
this run only: a step plan carries no Dependency Graph, and an outline step's
dependencies are not written into the PLAN.

---

## Steps

### 5.R1 Import Roadmap Dependencies (input_type: roadmap only)

Import dependencies from the roadmap's Sequencing Rationale section (captured in key `work/analysis.md` under "Sequencing Rationale" and "Cross-Feature Dependencies"):

1. Read key `work/analysis.md` to get the Sequencing Rationale and Cross-Feature Dependencies
2. For each dependency relationship:
   - **Hard dependencies** (technical blockers explicitly stated in the Sequencing Rationale, e.g., "Feature B requires Feature A's API"): Map to `Blocked by <<ISSUE:N>>` edges
   - **Soft dependencies** (ordering preferences, e.g., "Feature B ideally follows Feature A"): Record as notes in the dependency artifact, NOT as `Blocked by` edges
3. Match feature names from the analysis artifact to issue IDs from the decomposition artifact
4. Update the issue outlines in key `work/decomposition.md` (get it, edit, add it back) if any hard dependencies were missing from Phase 3's initial mapping. Leave out an edge that a row under "Review Answers" in that key says was dropped or changed: the review's correction came after the roadmap, and importing the edge again would undo it

After importing, proceed to step 5.1a.

### 5.1 Identify Dependencies (input_type: design or prd)

For each issue, ask:
- Does this require another issue to be done first?
- Does this block other issues?
- Are there any circular dependencies? (these indicate a decomposition problem)

Review the dependencies declared in Phase 3 and verify they are still accurate after seeing the full issue bodies from Phase 4.

On a loop-back to Phase 4 or 5, and when Phase 7 sent the run back here, start from
the dependencies in the outlines. Step 5.5b and Phase 7 correct those, not the bodies,
so a body's own Dependencies section may be older than they are.

### 5.1a Answer the Review's Findings (every input type)

If key `work/review_loopback.md` exists, `/review-plan` sent this plan back. Read
every Category D finding in its `critical_findings`, whatever the `loop_target`
was: the `description` names the issue and what is wrong with its place in the
order. (`correction_hint` is always empty for Category D.) Without the key, skip
this step.

1. Read the rows under "Review Answers" in key `work/decomposition.md`, if that
   section exists. They say which edges earlier rounds changed, and why. Don't
   undo one unless a finding of this round says what is wrong with it. Rows of
   this round were written by an interrupted run: an edge they say was changed is
   already in the outlines, so keep it and keep the row.
2. Settle each Category D finding in one of three ways:
   - **The finding is right**: add, drop or change the edge it is about. If a row in
     key `work/added_work.md` names that edge, correct the row now: Phase 3 would give
     a new cut the old edge again. Take out a row that is only an edge; from a row
     of missing work take only the edge, and keep the work.
   - **The graph is right as it is**: keep it, and be able to say why the
     finding doesn't hold.
   - **It isn't about an edge** (the only integration check is classed too low,
     say): Phase 3 reads such a finding when it cuts the issues again. Say what
     the issues do about it now, or that they still don't.
3. Keep the outcome of each one for step 5.5b, which writes it down. No finding
   goes without an answer.

After a loop-back to Phase 1 or 3 the issues were cut again, so a finding's
numbers are the old plan's. Match it to the new issues by what its `description`
says. When the issue is gone, that is the answer.

### 5.2 Build Dependency Graph

Create a visual representation of dependencies:

```
Issue 1 (no deps)
Issue 2 (no deps)
├── Issue 3 (blocked by 1)
├── Issue 4 (blocked by 2)
    └── Issue 5 (blocked by 3, 4)
```

### 5.3 Identify Parallelization

Note which issues can be worked on simultaneously:
- Issues with no dependencies can start immediately
- Issues with same blockers can be parallelized after blocker completes

### 5.4 Calculate Critical Path

Identify the longest chain of dependencies - this determines minimum time to completion.

### 5.5 Validate Sequencing

Check for problems:
- [ ] No circular dependencies
- [ ] All blockers are in the issue list
- [ ] Critical path is reasonable (not too long)
- [ ] Some issues can start immediately (no "first issue" bottleneck)

### 5.5a Correct the Manifest's Dependencies

In key `work/manifest.json`, an entry may have a `dependencies` field: the
internal IDs the issue is blocked by. Phase 4 writes the field for roadmap input,
from the outlines as they stood before this phase. `create-issues-batch.sh` orders
the issues it creates by it, so an edge this phase adds, drops or changes has to be
corrected there too, or the issues are filed in the old order. No other phase does
it.

For each entry that has the field, compare it with the issue's blockers in the
graph from step 5.2. Where they differ, set the field to those blockers (get the
key, edit, add it back). Change no other field, and don't add `dependencies` to an
entry that has none.

Do this before step 5.6: once key `work/dependencies.md` exists, a resume skips
this phase.

### 5.5b Correct the Outlines and Record the Answers

Both edits are to key `work/decomposition.md`, for every input type. Make them in
one write (get the key, edit, add it back), before step 5.6 for the same reason as
step 5.5a.

**The outlines.** Compare each outline's `**Dependencies**` with its blockers in
the graph from step 5.2. Where they differ, set it to those blockers, in the form
Phase 3 uses (`None`, `Issue 1, 2`, or `Step 1` in a step plan). Change nothing
else in the outline. A later loop-back to Phase 4 writes the bodies again from
these outlines, and an edge left wrong here would come back with them.

**The answers.** If step 5.1a had findings, write one row for each at the end of
the key, under a `## Review Answers` heading that comes after every other section.
`Round` is the loopback key's `round`:

```markdown
## Review Answers

- Round 1, issue 3: "criteria use the store that issue 2 builds, no dependency declared". Changed: issue 3 is now blocked by 2.
- Round 1, issue 5: "could run beside issue 4 although both write the schema". Graph kept: issue 4 only reads the schema.
- Round 1, issue 6: "the only integration check is classed simple". Not about an edge: issue 6 is now classed testable.
```

Keep the rows of earlier rounds. If rows for this round are already there, an
interrupted run wrote them: end with one row per finding, not two. Write rows only, with no heading below
`## Review Answers`, since `### Issue <N>` headings are what the outlines are
counted by.

The answers belong in this key because every loop-back removes
`work/dependencies.md`. `/review-plan` reads them, so it doesn't raise an answered
finding again without saying what is wrong with the answer. A loop-back to Phase 1
or 3 removes this key and the answers with it, which is right: the issues and their
graph are then made anew.

The issue bodies stay as Phase 4 wrote them. Phase 7 sets their dependency sections
from the graph when it files them or writes them into the PLAN.

### 5.6 Write Artifact

Write key `work/dependencies.md` in `plan-<topic>` (`koto context add plan-<topic> work/dependencies.md`,
the content on stdin):

```markdown
# Plan Dependencies: <design-doc-name>

## Summary
- Total issues: <count>
- Issues with no dependencies: <count>
- Maximum dependency depth: <count>

## Dependency Graph

```
Issue 1 (skeleton, no deps)
├── Issue 2 (blocked by 1)
├── Issue 3 (blocked by 1)
    └── Issue 4 (blocked by 2, 3)
```

## Issue Dependencies

| Issue | Title | Blocked By | Blocks |
|-------|-------|------------|--------|
| 1 | <title> | None | 2, 3 |
| 2 | <title> | 1 | 4 |
| 3 | <title> | 1 | 4 |
| 4 | <title> | 2, 3 | None |

## Parallelization Opportunities

- **Immediate start**: Issues 1 (no dependencies)
- **After Issue 1**: Issues 2, 3 can be worked in parallel
- **After Issues 2, 3**: Issue 4

## Critical Path

Issue 1 -> Issue 2 -> Issue 4

Length: 3 issues

## Validation

- [x] No circular dependencies
- [x] All blockers exist in issue list
- [x] At least one issue has no dependencies
- [x] Critical path length is reasonable
```

## Quality Checklist

Before proceeding:
- [ ] All dependencies documented
- [ ] Dependency graph created
- [ ] No circular dependencies
- [ ] The outlines in `work/decomposition.md` name the same blockers as the graph
- [ ] On a loop-back, every Category D finding has a row under "Review Answers"

## Next Phase

Proceed to Phase 6: Review (`phase-6-review.md`)
