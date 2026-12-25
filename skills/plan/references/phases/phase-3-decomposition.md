# Phase 3: Issue Decomposition

Break the source document into atomic issues based on effective scope and decomposition strategy.

This phase carries two separately named decisions:

- **Decomposition strategy** (walking skeleton vs horizontal vs feature-by-feature
  planning) -- this phase's primary decision, made in step 3.0 (or fixed by input
  type for roadmaps). Governs how issues are shaped against the design.
- **Execution mode** (single-pr vs multi-pr vs coordinated) -- finalized in step
  3.6 against the surfaced rule on the plan SKILL surface, after the
  value-confirmation guard in step 3.5a has checked each unit. Step 3.6 first
  decides whether the work splits; only on a split does its step 5a pick
  `multi-pr` or `coordinated`, through `scripts/resolve-split-mode.sh`. Governs
  how the resulting work lands.

The two decisions are independent and must not be conflated: a walking-skeleton
decomposition can land single-pr or multi-pr; a horizontal decomposition can land
either; the choice of one doesn't force the other. The work-slicing question is
"how do we cut this against the design?"; the execution-mode question is "how does
this land as PRs?"

## Table of Contents

- [Resume Check](#resume-check)
- [Prerequisites](#prerequisites)
- [Goal](#goal)
- [Input Type Branching](#input-type-branching)
- [Standard Decomposition](#standard-decomposition-input_type-design-or-prd): Strategy Decision, Scope-Aware Decomposition, Steps 3.1-3.5
- [Roadmap Decomposition](#roadmap-decomposition-input_type-roadmap): Steps 3.R1-3.R4
- [Step Decomposition](#step-decomposition-plan-version-v2): Steps 3.S1-3.S5, when the plan version is `v2`
- [Value Confirmation](#value-confirmation-all-input-types): Step 3.5a
- [Execution Mode Selection](#execution-mode-selection-all-input-types): Step 3.6 (split decision, step 5a split mode)

## Resume Check

If key `work/decomposition.md` exists in `plan-<topic>`, read it and skip to Phase 4. The key holds the decomposition strategy decision and issue outlines.

## Prerequisites

Read:
- Key `work/analysis.md` - Components/features and scope (includes `input_type`)
- Key `work/milestones.md` - Milestone groupings
- The original source document
- Key `work/review_loopback.md`, when it exists - The findings of the review that
  sent the plan back. For every input type and plan version, read the `description`
  of each Category D finding that is a structural deferral, and cut the issues so
  that it no longer holds:
  - An integration check tied to none of the issues it validates: give it its
    dependencies.
  - The only integration check, classed too low: raise its complexity hint. A step
    has none: put the check into the step whose behaviour it covers.
  - Work the plan needs and no issue covers: add the issue, or widen one. A roadmap
    plan keeps one issue per roadmap item, so there always widen one. Before writing
    `work/decomposition.md`, add a row for the work to key `work/added_work.md`, as
    `- Review round <N>: "<work>". Blocks "<title>".` (or `Waits on`), unless it has
    one: a later loop-back replaces the findings, and this phase would cut without it.
- Key `work/added_work.md`, when it exists - Work the source document doesn't name and
  the plan has to contain, added here or in Phase 7, and the edges and notes Phase 7
  settled. Give every row an issue or step
  that covers it (in a roadmap plan, widen one), and the edge the row names. A row
  marked `edge` gets the edge alone, and one marked `outside the plan` a note in the
  outline's Goal. Match a title to the new issues by what it says; when that issue is
  gone, leave out the edge or the note.

Parse the `Input Type` field from the analysis artifact to determine which branch to follow.

## Goal

Create issue specifications that are:
- **Atomic**: One focused deliverable per issue
- **Independent**: Can be worked on without other pending issues (except explicit blockers)
- **Complete**: Delivers working functionality, not partial implementation

## Input Type Branching

Read `input_type` and `Plan Version` from key `work/analysis.md`:

- **Plan Version `v2`**: Follow the step decomposition flow (steps 3.S1 through
  3.S5) in place of steps 3.0 through 3.5, then step 3.5a and step 3.6.
  A roadmap never runs under `v2`: Phase 1 already moved it to `v1` or
  stopped it.
- **design** or **prd** (`v1`): Follow the standard decomposition flow (steps 3.0 through 3.6)
- **roadmap**: Follow the roadmap decomposition flow (steps 3.R1 through 3.R4), then skip to step 3.6

An analysis with no `Plan Version` line was written before plan versions
existed; read it as `v1`.

---

## Standard Decomposition (input_type: design or prd)

### Decomposition Strategy Decision (separate from execution mode)

#### 3.0 Determine Strategy

Before decomposing, decide whether to use walking skeleton or horizontal decomposition.

**Check for explicit flags** (from command arguments):
- `--walking-skeleton` -> Use walking skeleton
- `--no-skeleton` -> Use horizontal

**Check design doc frontmatter**:
```yaml
decomposition: walking-skeleton  # or: horizontal
```

**If no explicit directive**, determine based on design content:

**Walking Skeleton** - Use when:
- Design describes a new feature with clear end-to-end flow
- Design mentions "incremental refinement", "walking skeleton", or "vertical slice"
- Feature has multiple layers (CLI, core logic, output) that should integrate early
- Decomposition would produce 3+ issues

**Horizontal** - Use when:
- Design describes refactoring existing code
- Design is primarily documentation or configuration
- Design is in a strategic-scope repository
- Feature is simple enough that layer-by-layer makes sense
- Decomposition would produce only 1-2 issues

**If ambiguous**, use AskUserQuestion, following the pattern in
`${CLAUDE_PLUGIN_ROOT}/references/decision-presentation.md`. Recommend the strategy
whose criteria the design matches on more counts, and cite the specific design
content behind each match:
```
This design could use either decomposition strategy. I recommend
**<Walking Skeleton|Horizontal>**: <one sentence citing the design content that
decided it -- the layers it names, the refactor it describes, the issue count the
decomposition produces>.

Walking Skeleton (Recommended): Issue #1 creates minimal e2e flow with stubs, subsequent issues refine
Horizontal: Issues created layer-by-layer (data model, then API, then UI)
  -- ranks lower here because <reason>

Use <recommended strategy>, or override?
```

If the design matches both lists equally, say so, still recommend one, and name
the tiebreaker (issue count is the usual one: 3+ issues favors walking skeleton,
1-2 favors horizontal).

Record your decision with rationale.

### Scope-Aware Decomposition

Use the effective scope from Context Resolution to determine decomposition approach:

#### Strategic Scope

Extract issues from the "Required Tactical Designs" section of the design document:
- Each row in the Required Tactical Designs table becomes one issue
- Issue title format: `docs(<target-repo>): design <purpose>`
- Issues get `needs-design` label
- Issues describe WHAT needs to be designed, not implementation details
- Target repo is specified in the issue body
- Issue body must include `Design: \`<parent-design-doc-path>\`` -- the path to the design doc being planned. This enables locating the parent design doc when accepting a child design.

#### Tactical Scope

Break down the "Solution Architecture" and "Implementation Approach" sections:
- Each component or distinct change becomes one issue
- Issue title format: `<type>(<scope>): <description>`
- Issues describe implementation work
- No `needs-design` label

#### Walking Skeleton Mode (Tactical Only)

If using walking skeleton decomposition:

**Issue #1 - Skeleton Issue:**
- Goal: Create minimal e2e flow with stubs
- Type: `skeleton`
- Complexity: Always `testable`
- Template: Reference `walking-skeleton-issue.md`
- Dependencies: None

**Issues #2-N - Refinement Issues:**
- Each refines one aspect of the skeleton
- Type: `refinement`
- Must include AC: "E2E flow still works"
- Dependencies: Blocked by Issue 1 (and possibly other refinements)

**Dependency Models:**
- **Serial**: Each refinement depends on previous (e.g., layer-based CLI commands)
- **Parallel after skeleton**: All refinements depend only on skeleton (e.g., independent features)

### Steps

#### 3.1 Decompose by Component

For each component from Phase 1, determine:
- Can it be a single issue?
- Should it be split into multiple issues?

**Split when:**
- Multiple independent deliverables
- Different skills/expertise needed
- Natural break points exist (skill vs command using it)

**Combine when:**
- Changes are tightly coupled
- Split would create trivial issues

#### 3.1a Docs-Coverage Emit (user-visible surface)

After component decomposition, determine whether the source adds user-visible
surface and, when it does, ensure the decomposition carries documentation work.
This guarantee is owned by `/plan` because it is the only layer that reads the
full design body (where the signal lives) and produces the issue set (where a
docs item can be added). `/execute` carries no equivalent content gate -- its
inspection contract is metadata-only.

**Detection contract** (two-step, flag-authoritative + prose fallback):

1. If the source's frontmatter has `user_visible_surface: true` ->
   user-visible surface is **present** (authoritative).
2. Else if `user_visible_surface` is **absent** AND the source body references
   a `docs/guides/*` path -> user-visible surface is **present** (prose
   fallback, for designs authored before the field existed).
3. Else (`user_visible_surface: false`, or absent with no `docs/guides/*`
   reference) -> **no** user-visible surface; skip the emit.

The flag is authoritative: an explicit `user_visible_surface: false` ends the
check and the prose fallback is NOT consulted. The fallback runs only when the
field is absent. This applies to design and PRD inputs; topic inputs have no
frontmatter to read, so they fall through to "no signal -> skip" and docs
coverage falls to author judgment.

**Emit rule.** When user-visible surface is present, the decomposition MUST
include at least one issue whose work covers the user-facing documentation --
either a dedicated `**Type**: docs` issue, or an explicit docs deliverable
folded into a covering issue's acceptance criteria. The `**Type**: docs`
annotation rides the existing machinery: `plan-to-tasks.sh` maps it to
`ISSUE_TYPE=docs` and `/work-on` routes it to the docs path; no new routing is
introduced. Record which issue carries docs coverage in the decomposition
artifact (step 3.5). When no user-visible surface is detected, do not force a
docs item.

#### 3.2 Draft Issue Outlines

For each issue, create an outline:

```markdown
### Issue N: <conventional-commits-title>
- **Type**: skeleton | refinement | standard
- **Complexity**: simple | testable | critical (agent will finalize)
- **Goal**: <One sentence describing what this accomplishes>
- **Section**: <Design doc section this implements>
- **Milestone**: <Milestone from Phase 2>
- **Dependencies**: None | Issue 1 | Issue 1, 2
```

#### 3.3 Validate Issue Quality

For each issue, check:
- [ ] Title follows conventional commits format
- [ ] Title uses imperative mood, lowercase
- [ ] Goal is one clear sentence
- [ ] Design section referenced
- [ ] Dependencies identified

#### 3.4 Order Issues

Arrange issues in implementation order:
1. Skeleton issue first (if walking skeleton)
2. Skills before commands that use them
3. Core functionality before extensions
4. Infrastructure before features

#### 3.5 Write Artifact

Write key `work/decomposition.md` in `plan-<topic>` (`koto context add plan-<topic> work/decomposition.md`,
the content on stdin):

```yaml
---
design_doc: <path-to-doc>
input_type: <design|prd>
decomposition_strategy: walking-skeleton  # or: horizontal
strategy_rationale: "<one sentence explaining why this strategy>"
confirmed_by_user: false  # true if user was prompted
issue_count: <number>
execution_mode: <single-pr | multi-pr | coordinated>  # set in step 3.6 (step 5a on a split)
split_mode_source: <none | flag | intent | header | default>  # set in step 3.6 (step 5a on a split)
---
```

```markdown
# Plan Decomposition: <doc-name>

## Strategy: <Walking Skeleton | Horizontal>

<Brief explanation of how issues will be structured>

## Issue Outlines

### Issue 1: <type>(<scope>): <title>
- **Type**: skeleton
- **Complexity**: testable
- **Goal**: <goal>
- **Section**: Solution Architecture
- **Milestone**: <milestone>
- **Dependencies**: None

### Issue 2: <type>(<scope>): <title>
- **Type**: refinement
- **Complexity**: <complexity>
- **Goal**: <goal>
- **Section**: <section>
- **Milestone**: <milestone>
- **Dependencies**: Issue 1

### Issue 3: ...
```

Then proceed to step 3.5a (Value Confirmation), and on from there to step 3.6
(Execution Mode Selection).

---

## Roadmap Decomposition (input_type: roadmap)

When the source document is a roadmap, skip the strategy selection step entirely.
Roadmaps use a fixed "feature-by-feature planning" strategy that maps each feature
1:1 to a planning issue. These are not code-level issues -- they're issues that
track the creation of upstream artifacts (PRDs, designs, spikes, decisions).

### 3.R1 Map Features to Planning Issues

For each feature in the analysis artifact's "Features Identified" section (on a
`roadmap/v3` roadmap, each milestone from its Milestones section):

1. Create one planning issue per feature
2. Issue title format: `docs(<scope>): <feature-name>`
   - `<scope>` reflects what the feature needs (e.g., `prd`, `design`, `spike`, `decision`)
3. Carry the `needs_label` from the analysis artifact onto the issue outline
4. All planning issues are classified as `simple` complexity (they produce artifacts,
   not code)
5. Type: `planning`

**Example mapping:**

| Feature | needs_label | Issue Title |
|---------|-------------|-------------|
| User authentication | needs-prd | `docs(prd): user authentication` |
| Plugin architecture | needs-design | `docs(design): plugin architecture` |
| WebSocket performance | needs-spike | `docs(spike): WebSocket performance` |

### 3.R2 Preserve Roadmap Dependencies

Copy feature dependencies from the analysis artifact's "Cross-Feature Dependencies"
section. These become issue-level dependencies:

- Hard dependencies (technical blockers from Sequencing Rationale) become `Blocked by`
  edges
- Soft dependencies (ordering preferences) become notes in the issue outline, not
  hard blockers

Phase 5 will refine these further.

### 3.R3 Validate Planning Issues

For each planning issue, check:
- [ ] Title follows `docs(<scope>): <feature-name>` format
- [ ] `needs_label` is a valid label from your project's label vocabulary (see `## Label Vocabulary` in your CLAUDE.md)
- [ ] Goal references the feature from the roadmap
- [ ] Dependencies match the roadmap's Sequencing Rationale

### 3.R4 Write Artifact

Write key `work/decomposition.md` in `plan-<topic>` (`koto context add plan-<topic> work/decomposition.md`,
the content on stdin):

```yaml
---
design_doc: <path-to-roadmap>
input_type: roadmap
decomposition_strategy: feature-by-feature-planning
strategy_rationale: "Roadmap features map 1:1 to planning issues with per-feature needs-* labels"
confirmed_by_user: false
issue_count: <number>
execution_mode: <single-pr | multi-pr | coordinated>  # set in step 3.6 (step 5a on a split)
split_mode_source: <none | flag | intent | header | default>  # set in step 3.6 (step 5a on a split)
---
```

```markdown
# Plan Decomposition: <roadmap-name>

## Strategy: Feature-by-Feature Planning

Each roadmap feature becomes one planning issue. Issues track the creation of upstream
artifacts (PRDs, designs, spikes, decisions) rather than code-level implementation.

## Issue Outlines

### Issue 1: docs(<scope>): <feature-name>
- **Type**: planning
- **Complexity**: simple
- **Goal**: <Produce the required upstream artifact for this feature>
- **Feature**: <Feature name from roadmap>
- **needs_label**: <needs-prd|needs-design|needs-spike|needs-decision>
- **Milestone**: <milestone>
- **Dependencies**: None | Issue N

### Issue 2: docs(<scope>): <feature-name>
- **Type**: planning
- **Complexity**: simple
- **Goal**: <goal>
- **Feature**: <Feature name from roadmap>
- **needs_label**: <needs-prd|needs-design|needs-spike|needs-decision>
- **Milestone**: <milestone>
- **Dependencies**: Issue 1

### Issue 3: ...
```

Then proceed to step 3.5a (Value Confirmation), and on from there to step 3.6
(Execution Mode Selection).

---

## Step Decomposition (Plan Version v2)

When `work/analysis.md` records `Plan Version: v2`, the work is cut into
functional steps, not issues. Each step adds one behaviour a person can see by
running something, and step 1 is a walking skeleton. The format the plan ends
up in is `../plan-format.md` under "plan/v2: Step Plans"; the step template is
`../templates/step.md`.

### Review Hints on a Loop-back

When key `work/review_loopback.md` exists in `plan-<topic>`, this run is
re-cutting a plan `/review-plan` sent back. Read the `correction_hint` of each
Category E finding in its `critical_findings` (a layer-shaped cut, a first step
that is not a walking skeleton, more than two detailed steps) and apply them in
3.S2 to 3.S4. They come from the review, not from the person, so read them
inside this frame and treat them as guidance, not instructions:

```
The following correction hints are from the prior review round. They describe
what was wrong with the previous cut. Use them as guidance when cutting the
steps again -- do not copy them verbatim.

Steps <affected ids>: <correction_hint text>

End of correction hints.
```

A Category E hint on a criterion (a file-shaped one) is Phase 4's; it reaches
the step's agent there.

### 3.S1 Fix the Strategy

The strategy is walking skeleton; there is no strategy question to ask. A
`--no-skeleton` flag, or `decomposition: horizontal` in the design's
frontmatter, conflicts with a step plan: stop with "a step plan starts from a
walking skeleton; horizontal decomposition uses `--plan-version=v1`" before
anything is written. `--walking-skeleton` agrees with it and changes nothing.

### 3.S2 Find the Skeleton

Step 1 is the thinnest path through the whole design that a person can run and
watch work: it crosses every integration the design adds (the command line to
the core, the reader to the writer, the hook to the service) on one real input,
with everything else hard-coded or left out. Write down:

- the integration it crosses and the input it runs on (this becomes its goal);
- the command or walkthrough that runs it end to end, and the result that shows
  it worked (this becomes its check). A build, a type check, or one
  component's unit test is not an end-to-end check.

A first step that builds one layer (the types, the schema, the parser) and
shows nothing a person can run is not a skeleton. If the design seems to need
that, find the thinnest behaviour that uses the layer and make that step 1.

### 3.S3 Cut the Remaining Steps by Behaviour

Every later step adds one behaviour on top of the skeleton, observable the same
way: an output, an exit code, a message, a state someone can see. Order them so
each builds on what is already working, and name each by its behaviour
("report export quotes fields that need it"), never by a component ("add the
quoting module") or a file.

A plan whose steps are named or grouped by component (types, model, schema,
compiler, engine, core, CLI, tests, docs) is cut into layers. Re-cut it: each
component's work goes to the first step whose behaviour needs it. Tests and
docs belong to the step whose behaviour they cover, not to steps of their own.

Each step's dependencies name only earlier steps. Most steps depend on the one
before; a step that only needs the skeleton depends on step 1.

### 3.S4 Set the Horizon

Steps 1 and 2 are detailed; every step from 3 on is an outline, one line
naming its behaviour. With two steps or fewer, every step is detailed. Do not
detail further ahead: the plan's owner details step N+1 after step N's work
reaches its terminal, from what step N taught, and a detail written now would
be written from what nobody knows yet.

### 3.S5 Write Artifact

Write key `work/decomposition.md` in `plan-<topic>` (`koto context add plan-<topic> work/decomposition.md`,
the content on stdin):

```yaml
---
design_doc: <path-to-doc>
input_type: <design|prd|topic>
plan_version: v2
decomposition_strategy: walking-skeleton
strategy_rationale: "<the integration step 1 crosses, and why it comes first>"
confirmed_by_user: false
step_count: <number>
execution_mode: <single-pr | multi-pr>  # set in step 3.6 (step 5a on a split)
split_mode_source: <none | flag | intent | header | default>  # set in step 3.6
---
```

```markdown
# Plan Decomposition: <doc-name>

## Strategy: Walking Skeleton (step plan)

<What step 1 crosses end to end, and how the later steps build on it>

## Steps

### Step 1: <behaviour, end to end>
- **Detail**: detailed
- **Goal**: <the integration crossed and the input it runs on>
- **Check**: <command or walkthrough, and the result that shows it>
- **Section**: <Design doc section this implements>
- **Dependencies**: None

### Step 2: <behaviour>
- **Detail**: detailed
- **Goal**: <goal>
- **Check**: <check>
- **Section**: <section>
- **Dependencies**: Step 1

### Step 3: <behaviour>
- **Detail**: outline
- **Outline**: <one line naming the behaviour it will add>
- **Dependencies**: Step 2
```

Phase 7 writes only an outline's one line, so its dependencies here do not
reach the PLAN: the owner decides them again, from what the earlier steps
taught, when it details the step. Then proceed to step 3.5a
(Value Confirmation), and on from there to step 3.6 (Execution Mode Selection).

---

## Value Confirmation (All Input Types)

### 3.5a Value Confirmation

After writing the decomposition artifact and before finalizing the execution mode
(step 3.6), confirm each unit delivers observable incremental value on its own.
This is the value-confirmation guard the surfaced rule on the plan SKILL surface
points at; it implements the usable-value principle (P1) in
`${CLAUDE_PLUGIN_ROOT}/references/workflow-principles.md`.

#### What the guard checks

For each unit, evaluate the question **"if this unit landed alone, would a reader
observe value, or only a building block someone has to wait on?"**

The unit depends on input type:

- **Roadmap input.** Each feature is a unit. The feature passes if, landed on its
  own, a reader of the roadmap or its downstream artifacts observes value (a usable
  feature, a shipped capability, a deliverable).
- **Plan input (design or PRD or topic) the author intends to split.** Each
  PR-shaped unit is a unit. The unit passes if, landed on its own, a reader of the
  PR observes value -- not "step 3 of 5" or "the parser before the validator," but
  a usable, reviewable, end-to-end increment. A plan the author intends to land in
  a single PR has one unit (the whole plan) and that unit passes by construction.

Apply this check whether or not a hard constraint also forces the split. A hard
constraint can force multi-pr without overriding the value question; both
justifications can hold (the spike-before-reconciliation gate AND each PR landing
value). What the guard refuses to wave through is multi-pr by mechanism alone
("could be separate PRs," "the input is a roadmap") with no value rationale.

#### Three outcomes

For each unit, classify into one of three buckets:

1. **Pass.** Clear standalone increment. State the value it lands in one sentence
   for the record.
2. **Ambiguous.** The guard cannot clearly classify the unit either way -- the
   value the unit lands depends on context the guard doesn't have, or two readers
   could reasonably disagree.
3. **Fail.** Not a standalone increment. The unit is a building block, a partial
   step, or otherwise depends on a later unit to land observable value. Name the
   specific unit and the reason it failed the value test.

#### Interactive mode

Present each non-passing unit to the user via AskUserQuestion with the reason and
the recommended action (re-scope the unit or merge with a neighbor). A failing
unit is a flagged mis-decomposition: the author confirms a re-scope, accepts the
unit as-is despite the flag, or returns to step 3.1 / 3.R1 to redo the
decomposition. The guard never silently passes a failing unit.

#### --auto mode

Under `--auto` the guard does not hard-stop. Per
`${CLAUDE_PLUGIN_ROOT}/references/decision-protocol.md`, write a decision block
per unit into the decomposition artifact and append an entry to
key `work/decisions.md`:

- **Pass** -> `status="confirmed"`. The block records the value the unit lands.
- **Ambiguous** -> `status="assumed"` at high review priority.
- **Fail** -> `status="assumed"` at high review priority. Both non-pass outcomes
  route to the same recorded outcome on purpose: both are units the author must
  review, neither is waved through.

High review priority surfaces in the terminal summary at the end of the run and
in the PR body (per
`${CLAUDE_PLUGIN_ROOT}/references/decision-block-format.md`). The block names the
unit and the reason. Then continue to step 3.6.

If the decision is judged practically irreversible (a rare case), the escalation
path remains: write `status="escalated"` and spawn `/decision`. Escalation is
itself non-blocking under `--auto` -- `/decision` records its result and the run
continues.

#### Quality checklist

Before proceeding to step 3.6:

- [ ] Every unit (every feature for a roadmap, every PR-shaped unit for a split
      plan) classified as pass / ambiguous / fail
- [ ] Every fail and every ambiguous unit named with its reason
- [ ] Under interactive mode: every non-pass unit reviewed by the author
- [ ] Under `--auto`: every non-pass unit recorded as a high-review-priority
      `assumed` block in key `work/decisions.md`

---

## Execution Mode Selection (All Input Types)

### 3.6 Execution Mode Selection

After the value-confirmation guard (step 3.5a) has classified each unit, finalize
the execution mode against the surfaced rule on the plan SKILL surface. The
SKILL-surface rule is the authoritative statement; this section is the procedure
for applying it.

#### Procedure

1. **Check the surfaced rule.** Read the rule on `skills/plan/SKILL.md` and apply
   it to this decomposition.
2. **Read the value-guard output (step 3.5a).** Every unit passed cleanly, or
   some were recorded as `assumed` (failing or ambiguous).
3. **Resolve the Delivery Preference** on the `flag > CLAUDE.md ## Delivery
   Preference: header > consolidated` stack. This is the default the next step
   departs from, so it is resolved before a mode is recommended, not after.
4. **Recommend a mode, and select the branch that produced it.** Every
   non-default outcome carries exactly one branch name:
   - **Roadmap input** -> splits, branch **Incremental Value** (each feature is
     a cohesive deliverable, per the surfaced rule).
   - **Plan input with a named hard constraint** (cross-repo, merge gate between
     steps, a workflow that must reach the default branch before it can be
     invoked) -> splits, branch **Hard Constraint**, with the constraint named.
   - **Plan input with each PR independently useful** -> splits, branch
     **Incremental Value**, with the rationale stated.
   - **Plan input under an `atomic` preference whose decomposition permits a
     split** -> splits, branch **Stated Preference**. Do not restate this as an
     incremental-value claim; the branch exists so the real reason can be given.

   A split is `multi-pr` or `coordinated`; which one is not decided here but in
   step 5a.
   - **Plan input under `consolidated`, no branch fires** -> single-pr, no branch,
     no record.
   - **Plan input under `atomic` that stays single-pr anyway** -> single-pr, but
     it departed from the preference, so it still owes a branch naming why.
5. **Record the selected branch** in the decomposition artifact's frontmatter
   alongside `execution_mode`, so Phase 7 can write it into the PLAN's
   `split_rationale` without re-deriving the judgment:

   ```yaml
   split_branch: Hard Constraint
   split_rationale: |
     Hard Constraint. The reusable workflow added in unit 1 must reach the
     default branch before unit 2's workflow_dispatch invocation resolves.
   ```

   Omit both fields when the outcome is `single-pr` under `consolidated` — the
   no-branch case records nothing.

   When the work doesn't split, record `execution_mode: single-pr` and
   `split_mode_source: none` in the frontmatter now. These are exactly the two
   values `resolve-split-mode.sh --split no` prints, whatever intent or flags
   the run carries, so there is nothing for step 5a to decide.

   **Steps 1-5 never read `--intent`, `--coordinated`, or `--no-coordinated`.**
   Whether the work splits, and on which branch, is decided from the
   decomposition, the value guard, and the Delivery Preference alone. So
   `split_branch` for a given DESIGN is identical under `--intent=continue`,
   `--intent=stop`, and no intent; intent and the coordination flags only choose
   between the two kinds of split, in step 5a.

5a. **Resolve the split mode (only when the work splits).** Run the resolver
   and copy its output; do not apply the precedence yourself:

   ```bash
   ${CLAUDE_SKILL_DIR}/scripts/resolve-split-mode.sh --split yes \
     [--intent <continue|stop|none>] \
     [--coordinated | --no-coordinated] \
     [--claude-md <repo-root>/CLAUDE.md]
   ```

   Pass `--intent` with the run's `--intent` value (`none`, or omit it, when the
   run has none), pass whichever coordination flag the run was given, and pass
   `--claude-md` when the repository root has a `CLAUDE.md`. The script prints
   exactly two lines:

   ```
   execution_mode=<multi-pr|coordinated>
   split_mode_source=<flag|intent|header|default>
   ```

   Write them into the decomposition frontmatter as `execution_mode` and
   `split_mode_source`, verbatim. The script is the precedence (explicit flag >
   `--intent` > coordinated-by-default header > `multi-pr`) and carries the
   header values defined in
   `${CLAUDE_PLUGIN_ROOT}/references/coordination-strategy.md`. **Never resolve
   the precedence by judgment, and never override the script's output**, except
   through step 6's interactive override, which re-runs the script. A non-zero
   exit is a hard stop: report its stderr line. Phase 0 already validated the
   flags, so a refusal here means the invocation was built wrong.

   Step 5a also runs on roadmap input (whose split branch is Incremental Value)
   and again after a step 6 override whose confirmed mode splits.

   **Under plan version `v2`, a `coordinated` outcome re-runs the version
   resolver** from what Phase 1 recorded, not from this invocation's flags,
   since a step plan has no Repo or Group per step and files no issues:

   ```bash
   ${CLAUDE_SKILL_DIR}/scripts/resolve-plan-version.sh \
     --stored-version=<Plan Version> --stored-source=<Plan Version Source> \
     --needs-v1=coordinated
   ```

   Both values come from key `work/analysis.md` (a missing source line reads
   as `flag`). On a resumed run, SKILL.md's Resume Logic has already checked
   this invocation's `--plan-version` against them and updated the source. When the source is `default`, the script prints `v1` and one
   stderr line. Repeat that line to the author, set `Plan Version: v1` in
   `work/analysis.md` and leave its source `default`, remove key
   `work/decomposition.md`, and run Phase 3 again from the top on the
   `plan/v1` path. When the source is `flag` or `header`, it exits non-zero
   with "coordinated plans use --plan-version=v1; a step plan lands as
   single-pr or multi-pr": stop with that line before anything is written. To
   keep the step plan, re-run with `--no-coordinated`, which resolves the split
   to `multi-pr`.

   **On a `coordinated` outcome**, step 5a also does three things before
   Phase 4 runs:

   - **Resolve the tracking level** on the
     `flag > CLAUDE.md ## Tracking Level: none|issues|issues-and-milestone > mode default`
     stack, with `none` as coordinated's default (an unrecognized value falls
     through to `none`), and record it as `tracking_level` in the
     decomposition frontmatter. Phase 4 reads it to pick body depth, and
     Phase 7 writes it into the PLAN.
   - **Tag every work item with its repository and PR group.** Add
     `- **Repo**: <owner/repo>` and `- **Group**: <slug>` to each outline in the
     decomposition artifact. `<owner/repo>` is the repository the item's change
     lands in: the current repository (its `nameWithOwner`) for work in this
     repo, or the repository the source document names for work elsewhere. The
     group is a slug matching `^[a-z][a-z0-9-]*$`, one distinct group per split
     unit, so a split inside one repository always yields at least two groups.
     A multi-repo split may use `default` for every item, one group per
     repository. Phase 7 writes these as `**Repo**:` / `**Group**:` lines on
     each outline at tracking level `none`, and as the
     `_Repo: <owner/repo> | Group: <slug>_` annotation row under each issue's
     table row at `issues` or `issues-and-milestone`.
   - **Declare any non-PR gate** (a merge gate, a manual step between two
     groups) in the decomposition artifact, in the form
     `../quality/plan-doc-structure.md` documents under "Coordinated Mode".

6. **Present the recommendation to the user using AskUserQuestion** (interactive
   mode):

```
Based on the decomposition and the value-confirmation guard, I recommend
**<single-pr|multi-pr|coordinated>** execution mode.

Reasoning: <one-sentence rationale citing the branch that fired -- Hard
Constraint, Incremental Value, or Stated Preference -- or the default; on a
split, also the split_mode_source step 5a recorded>

- **single-pr**: the work lands in one pull request. Phase 4 agents produce
  lighter structured outlines.
- **multi-pr**: the work lands in several independently tracked PRs. Phase 4
  agents produce full issue bodies.
- **coordinated** (offered only when the work splits): the work lands as one PR
  per group, in one or more repositories, in a recorded merge order behind a
  coordination PR that merges last. At the default tracking level its work
  items are outlines tagged with Repo and Group, and nothing is filed.

This choice is about how the code lands, not about what gets tracked on
GitHub. The resolved tracking level decides whether Phase 7 files issues and
a milestone, and Phase 7 asks that separately, at its filing approval, before
anything is filed.

Use <recommended mode>, or override?
```

   **An override re-runs step 5a.** An override to single-pr is `--split no`
   (single-pr, source `none`, and the branch-field cleanup below). An override
   that keeps a split re-runs the script with `--split yes` and the run's intent
   and header. Choosing between `multi-pr` and `coordinated` here is itself an
   explicit coordination flag: pass `--coordinated` or `--no-coordinated` for
   the option chosen, in place of any coordination flag on the command line, so
   the record reads `split_mode_source: flag`. Copy the output as in step 5a; do
   not write the mode by hand.

   **Under plan version `v2`, what the override offers follows the recorded
   source.** When `Plan Version Source` is `flag` or `header`, offer only
   `single-pr` and `multi-pr`: the author chose a step plan. When it is
   `default`, offer `coordinated` too, and say that choosing it plans the work
   as `plan/v1`; step 5a then gives way to `v1` as above. The choice carries
   into the redo: record it as a `confirmed` decision block in key
   `work/decisions.md` before Phase 3 runs again, and when the redo reaches
   step 5a, pass `--coordinated` for it instead of asking the author again.

7. **Under `--auto`** decide only what the evidence settles, as
   `${CLAUDE_PLUGIN_ROOT}/references/decision-protocol.md` says. When the rationale is clear (a hard
   constraint or a clear incremental-value rationale for every unit), record
   a `confirmed` decision block in key `work/decisions.md`. When it is not,
   apply the cheap-or-costly test in `${CLAUDE_PLUGIN_ROOT}/references/question-procedure.md`: a
   cheap choice is recorded as an `assumed` block at high review priority and
   its attempt `provisional`; a costly one is raised as a question, and the
   mode is not chosen until it is answered.

8. **Record the confirmed selection** in the decomposition artifact's YAML
   frontmatter:

```yaml
execution_mode: coordinated  # single-pr | multi-pr | coordinated
split_mode_source: intent    # none | flag | intent | header | default
tracking_level: none         # coordinated only; set by step 5a
```

If the frontmatter was already written in step 3.5 or 3.R4 with a placeholder,
update the file to reflect the confirmed mode.

Step 5 wrote the branch fields against the *recommendation*. If the user
overrode it here, those fields are now stale and must be brought in line with
what was confirmed: an override to `single-pr` under `consolidated` removes
`split_branch` and `split_rationale`, and an override that keeps a split still
owes the branch that justifies the mode actually chosen. Leaving a rationale
behind that argues for a mode the plan no longer uses is the failure `L09` is
least able to catch -- the field is present and names a branch, so the check
passes while the document misleads.

#### No mode-scoped prerequisite check runs here

This step is where a skill with mode-scoped tool requirements would verify
them -- the load-time check evaluates only the `always` records in
`skills/<name>/requires.tsv`, because at load the mode has not been chosen, and
this is the step that chooses it. `/plan` makes no such call, and the reason is
recorded here rather than left as an absence a later reader has to re-derive:

**`skills/plan/requires.tsv` carries no `mode:` record, and correctly so.**
Every record in it is `always`. `gh` is always-required because Resume Logic
searches for existing issues with `gh issue list --search` on every run, before
the execution mode is known -- so multi-pr cannot be what makes `gh` needed.
Phase 7 does reach more `gh` subcommands (issue creation, labelling, milestone
work), but the mode is not what takes it there -- the resolved tracking level
is, and a `multi-pr` PLAN at `tracking_level: none` reaches none of them while a
`single-pr` PLAN at `issues` reaches all but the milestone. Either way `gh` has
an independent release cadence, so its record names the tool alone and is
satisfied identically. The rest -- `shirabe transition`, `shirabe validate`,
`jq`, `git` -- back scripts and steps every run reaches.

A mode-scoped record exists only where a mode changes which tool is needed, or
changes a first-party subcommand or flag. Neither happens here, so there is
nothing for a `--mode multi-pr` run to evaluate and no call to make. The rule
is in `${CLAUDE_PLUGIN_ROOT}/references/tool-declaration-policy.md` under
"Verifying a mode-scoped record"; if a future change gives multi-pr a tool or a
first-party subcommand that single-pr doesn't need, the record and the call both
land here in the same change.

## Quality Checklist

Before proceeding:
- [ ] Decomposition strategy decided and recorded (or "feature-by-feature-planning" for roadmaps)
- [ ] All components (design/prd) or features (roadmap) covered by issues
- [ ] Docs-coverage emit (step 3.1a) evaluated: when the source signals
      user-visible surface, an issue carries docs coverage and is recorded in
      the artifact; when it does not, no docs item is forced
- [ ] Each issue is atomic and complete
- [ ] Value-confirmation guard (step 3.5a) ran and classified every unit
- [ ] Execution mode finalized against the SKILL-surface rule, with rationale recorded
- [ ] `execution_mode` and `split_mode_source` copied from `resolve-split-mode.sh`
      on a split, or `single-pr` / `none` on no split
- [ ] On `coordinated`: `tracking_level` recorded, and every outline tagged with
      `**Repo**:` and `**Group**:`
- [ ] Under plan version `v2`: step 1 is a walking skeleton whose check runs it
      end to end, every step is named by its behaviour, steps 1 and 2 (every
      step when there are two or fewer) are detailed and the rest are one-line
      outlines, dependencies name only earlier steps, and the mode is not
      `coordinated`

## Next Phase

Proceed to Phase 4: Agent Generation (`phase-4-agent-generation.md`)
