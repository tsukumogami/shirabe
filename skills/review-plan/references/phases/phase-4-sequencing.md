# Phase 4: Sequencing / Priority Integrity (Category D)

This phase checks whether must-run QA scenarios have been deprioritized or deferred
in a way that removes end-to-end validation before implementation starts. A plan
that defers its only integration or QA issue to the end of the dependency graph
removes the safety net that catches cross-component failures.

## Inputs

Read the following from Phase 0 context:

- All issue body files (already read in Phase 0)
- Full dependency graph (from key `work/dependencies.md`, or the PLAN document)
- The rows under "Review Answers" in key `work/decomposition.md`, when that section
  exists: what `/plan` answered to earlier rounds' findings
- Complexity breakdown — critical count and which issues are critical
- Decomposition strategy (`walking-skeleton` or `horizontal`)
- Input type (gates behavior below)

## Behavior by Input Type

| Input type | Behavior |
|------------|----------|
| `design` | Full check |
| `prd` | Full check |
| `topic` | Full check |
| `roadmap` | Returns empty findings immediately (`critical_findings: []`) |

## Full Sequencing Check (design, prd, topic)

Run the following checks:

### 1. QA Scenario Deprioritization (Structural Deferral)

Identify issues that are explicitly QA-focused: issues with "test", "validate",
"verify", "scenario", or "QA" in their title, or issues whose acceptance criteria
describe integration or end-to-end validation behavior.

For each such issue, check its position in the dependency graph:

- If the QA issue is a leaf node (nothing depends on it) AND all implementation
  issues are complete before it runs, this is acceptable — the plan validates after
  building.
- If the QA issue has no dependencies on the implementation issues it is meant to
  validate, or if it is classified as `simple` or low-priority when it is the *only*
  integration validation in the plan, flag this as structural deferral.

**Key signal**: a plan where the only QA or integration issue carries `simple`
complexity and sits at the end of a chain where all implementation issues precede it
is not a structural deferral — the QA issue runs last but validates what precedes it.
A plan where the QA issue has no dependency relationship with the code it validates
is a structural deferral regardless of position.

### 2. Dependency Ordering Errors

Check the dependency graph for ordering violations that would allow an issue to
be implemented before its actual prerequisites are in place:

- In the graph Issue B depends on Issue A, but Issue B's acceptance criteria require
  a component that Issue A does not produce.
- In the graph Issue C has no dependency on Issue D, but Issue C's AC references behavior
  that Issue D is responsible for implementing.

These are dependency ordering errors — the dependency graph is wrong, not the
complexity classification.

**The graph decides which edges the plan has.** With a plan session, that is key
`work/dependencies.md`. An issue body's Dependencies and Downstream Dependencies
sections were written before it, and `/plan`'s Phase 7 replaces them with the
graph's edges when it files the issues. So a body that names other issues than the
graph does is not a finding by itself.

It can still point to one. When a body names a blocker the graph doesn't have, ask
whether the issue could be built correctly without that blocker done first. If it
couldn't, the graph lacks a real edge: raise a dependency ordering error on the
graph, naming both issues. If the blocker is no issue of the plan but work the plan
has to contain, an edge can't mend it: raise a structural deferral that quotes it,
since Phase 3 has to add the issue. If the issue could be built without it, or the
blocker is work outside the plan, raise nothing. Without this check the edge would
be dropped in Phase 7 with nobody having judged it.

**Distinguish from structural deferral**: a structural deferral is about QA priority
classification, or about needed work no issue covers; a dependency ordering error is about a missing or incorrect dependency
edge in the graph.

### 3. Findings Already Answered

Each row under "Review Answers" is a Category D finding from an earlier round and
what `/plan` did about it: the edge it changed, or why it kept the graph. This holds
for both kinds of finding above.

- **An edge was changed**: check that the graph has the change. If it does, the
  finding is closed.
- **The graph was kept**: read the reason. Raise the finding again only if the
  reason is wrong, and say in the `description` what it gets wrong. Repeating the
  finding without that sends the plan round again with nothing new to act on.
- **It isn't about an edge**: check that the issues now do what the row says. If
  they don't, or the row says they still don't, raise the finding again.

A finding no row covers is raised as usual.

## Finding Criteria

Produce a `critical_finding` with `category: "D"` when:

**Structural deferral** (routes to Phase 3):
- A QA or integration issue has no dependency relationship with the issues it validates
- A QA issue is classified `simple` and it is the only integration validation in the plan
  where a `critical` or `testable` classification is warranted
- A body names a blocker that is work this plan has to contain and no issue covers

**Dependency ordering errors** (routes to Phase 5):
- An issue's ACs reference behavior from another issue with no dependency in the graph
- A body names a blocker the graph lacks, and the issue can't be built correctly without it
- The dependency graph would allow parallel execution of issues that share a critical
  state dependency

## Output Format

Findings use the `review_result` `critical_findings` format:

```yaml
- category: "D"
  description: "..."          # name the issues, the edge and the problem; /plan's Phase 5 works from this
  affected_issue_ids: [3, 4]  # sequence numbers of the missequenced issues
  correction_hint: ""         # always empty for Category D
```

`references/templates/review-result-schema.md` says why `correction_hint` stays
empty and which phase re-runs instead.

If no findings: return `critical_findings: []` for this category.

When this phase raises both D subtypes, a structural deferral and a dependency
ordering error, the structural one takes precedence: Phase 5's Loop Target
Selection sends the plan back to `/plan`'s Phase 3 for it, not to Phase 5.

## Verdict Block

End the returned findings with a fenced block tagged `review-verdicts`
holding a JSON array with one `{"rule_id": "rs-062", "section", "verdict"}`
entry per section judged (`document` for the plan as a whole): `FAIL` where a
critical finding was raised, `PASS` otherwise
(`${CLAUDE_PLUGIN_ROOT}/references/review-verdicts.md`).
