# Phase 7: PLAN Artifact Creation

Create the PLAN artifact and, when the resolved tracking level asks for them,
GitHub issues and a milestone. The branch taken depends on `execution_mode`
(`multi-pr`, `single-pr`, or `coordinated`).

## Table of Contents

- [Resume Check](#resume-check)
- [Prerequisites](#prerequisites), with [Check that the Keys Agree](#check-that-the-keys-agree) and [Set the Dependency Sections from the Graph](#set-the-dependency-sections-from-the-graph-every-mode), which every mode uses
- [multi-pr Mode](#multi-pr-mode): 7.1 Create GitHub Issues, 7.2 Write PLAN Artifact (roadmap population is handled by `/roadmap populate`, not this phase), 7.3 Verify Creation, 7.4 Validate Traceability
- [single-pr Mode](#single-pr-mode): 7.1 Write PLAN Artifact, 7.2 Suggest Next Steps
- [coordinated Mode](#coordinated-mode): 7.C1 Filing Approval, 7.C2 Create GitHub Issues, 7.C3 Write PLAN Artifact, 7.C4 Suggest Next Steps
- [plan/v2 Step Plan](#planv2-step-plan): 7.V1 Write PLAN Artifact, 7.V2 Suggest Next Steps (when the plan version is `v2`, whatever the mode)
- [Common Steps](#common-steps-all-modes): 7.5 Status Transition, 7.6 Cleanup, 7.7 Report Summary, 7.8 Upstream Issue Update

## Resume Check

**For roadmap input** (`input_type: roadmap`): The roadmap's reserved
Implementation Issues and Dependency Graph sections are populated by the
roadmap-native subcommand `shirabe roadmap populate` (via
`/roadmap populate <path> --no-issues`), NOT by this phase.
This phase still handles creating a PLAN document for a roadmap-scoped
slice when one is wanted; for populating the roadmap document itself,
exit and run `/roadmap populate <path> --no-issues`. Populate files no
issues: the roadmap's issue and its milestones' issues come from
`skills/roadmap/scripts/roadmap-issues.sh ensure <roadmap>`, which
`/roadmap` runs at activation.

**For every input type**: Check if `docs/plans/PLAN-<topic>.md` exists.

| Existing Status | Action |
|-----------------|--------|
| Active | Already written. If the upstream DESIGN is still `Accepted`, the run stopped before step 7.5: run 7.5 (the transition and the chain check), then continue from 7.6. Otherwise skip -- already complete |
| Done | Skip -- already complete |
| Draft | Ask user: continue editing or overwrite |
| _(does not exist)_ | Proceed normally |

## Prerequisites

Read the keys in `plan-<topic>` (`koto context get plan-<topic> <key>`):
- `work/analysis.md` -- design doc path and scope
- `work/milestones.md` -- milestone definitions
- `work/decomposition.md` -- issue outlines and strategy (includes `execution_mode` in YAML frontmatter)
- `work/manifest.json` -- generated issue bodies (keys `work/issue_<id>_body.md`) and their names
- `work/dependencies.md` -- dependency graph
- `work/review.md` -- review approval
- `work/added_work.md`, when it exists -- work the plan has to contain that its first cut missed, and edges and notes settled here

### Check that the Keys Agree

Do this right after the Resume Check. An edit made at "Set the Dependency Sections from
the Graph" may have been interrupted, and `work/review.md` then still approves the plan
as it was before. Create nothing from keys that don't agree. Take the first of these
that fails:

1. **Every row of key `work/added_work.md` that names missing work, when the key exists,
   has an outline that covers the work** (in a step plan, a step). If not, do steps 2 to 4 of "Adding missing work".
2. **Key `work/manifest.json` exists, every outline in `work/decomposition.md` has an
   entry in it, every entry has an outline, and every entry with `status: PASS` has its
   body key.** If not, remove `work/manifest.json`, every body key,
   `work/dependencies.md` and `work/review.md`, and go back to Phase 4.
3. **Key `work/dependencies.md` exists, and every outline names the blockers its row in
   the graph has.** If not, remove `work/dependencies.md` and `work/review.md`, and go
   back to Phase 5.

Remove in the order given, and `work/review.md` always last: while it exists, a resume
comes back to this check, which finishes what is left. A key already gone counts as
removed. Say which check failed and where the run goes back to. If issues of this plan
are already filed, remove nothing. When only the third check fails, and key
`work/dependencies.md` exists, go to "When the issues are already filed" below.
Otherwise stop and report what doesn't agree.

**When the issues are already filed.** Phase 5 once left the outlines as Phase 3 wrote
them, so a run from that time can have filed its issues and still have outlines that
differ from the graph. For every outline that differs, read the filed issue
(`"${CLAUDE_PLUGIN_ROOT}/scripts/fault-report.sh" issue <number>`). Key `work/mapping.json` gives its number, and turns the
numbers in its text back into the plan's ids. The graph holds when both of these are true:

- **It is newer than the outlines.** Phase 5 writes the outlines first and the graph after
  them, so the graph is the older one only when an edge was settled since: a row under
  "Review Answers", or an `edge` row in key `work/added_work.md`, says something else
  about the edge than the graph does.
- **The filed issues agree with it.** The Dependencies section of each one names exactly
  the blockers the graph has.

Then take one of two ways:

- **Both are true**: in one write to `work/decomposition.md`, set the `**Dependencies**` of
  those outlines to the graph's blockers. Print a line for each, repeat the lines in the
  7.7 report, and go on. The issues stay as they are, and none is filed again:

  ```
  Issue 3: outline corrected from "None" to "blocked by 2" (the plan's graph, and the filed issue)
  ```
- **One of them isn't, or `work/mapping.json` has no number for one of the issues**: change
  nothing and stop, under `--auto` too. Name each issue with the blockers its outline, the
  graph and the filed issue have, since the keys can't tell which of them holds.

  **Under `--auto`** nobody is there to answer: end the run with that message, and ask and
  edit nothing. Say in it how the run goes on: start `/plan` again with `--interactive` and
  answer. When the graph is right and newer than the outlines, and every number is known,
  correcting the filed issues by hand is enough: the Dependencies section of each named
  issue, and the Downstream Dependencies section of each blocker added or taken out. The
  next start then corrects the outlines itself.

  **In an interactive run** ask the author, and carry out the answer in this order, so that
  an interruption leaves a difference this check finds again:
  1. The filed issues, with `gh issue edit`. First the Downstream Dependencies section of
     each blocker added or taken out. Then the Dependencies section of every issue whose
     answer differs from the graph, and after those the Dependencies section of the rest.
     When `work/mapping.json` is missing, ask for the numbers of the filed issues at the
     stop, and store them under that key only now, after these edits.
  2. Key `work/dependencies.md`, both columns, in one write.
  3. The outlines, always last, in one write to `work/decomposition.md`. Correct a row
     under "Review Answers" that says otherwise.

  Then go on. File no issue a second time: create only those without a number in the
  mapping, one by one with `create-issue.sh --map`, since the batch script files them all.

Read `plan_version` from the decomposition artifact's YAML frontmatter first. When it is `v2`, skip "Resolve the Tracking Level first", "Filing approval" and the three mode sections, and go to [plan/v2 Step Plan](#planv2-step-plan), then the common steps. Otherwise (`v1`, or no `plan_version` field) read the `execution_mode` from the same frontmatter, then branch to the appropriate section below. Carry its `split_mode_source` (and, on a split, `split_rationale`) into the PLAN's frontmatter next to `execution_mode`: they are the record that lets a caller re-run `scripts/resolve-split-mode.sh` over the PLAN's split and compare.

### Resolve the Tracking Level first

Before either branch runs, resolve which GitHub artifacts this PLAN's work items
get. This is a **separate question from `execution_mode`** and is resolved on its
own stack:

```
flag > CLAUDE.md `## Tracking Level: none|issues|issues-and-milestone` > default
```

Where a level is stated it applies regardless of `execution_mode`. Where none is
stated, the default is derived from the mode -- `issues-and-milestone` for
`multi-pr`, `none` for `single-pr` and for `coordinated`. An unrecognized value
falls through to that default rather than being used.

**Under `--auto` the stack ends at CLAUDE.md.** An unattended run files only at
a level the repository's `## Tracking Level:` header declares, so with no
`issues` or `issues-and-milestone` header the level is `none`, whatever the mode
default would have been: a `multi-pr` PLAN under `--auto` in a repository that
declares nothing is written with outlines and files nothing. See "Filing
approval" below.

`coordinated` follows the same stack, with `none` as its default, and step 3.6's
step 5a has already resolved it into the decomposition artifact's
`tracking_level`, so Phase 4 could choose body depth; use that value.

**Always write the resolved value into the PLAN's `tracking_level` frontmatter
field, in every mode, `none` included.** The field selects the PLAN's shape
downstream: the validator and the task extractor read a `multi-pr` or
`coordinated` PLAN as outline-shaped only at an explicit `tracking_level: none`,
and read one with no field as issue-carrying, so an outline PLAN that omits it
fails both the validator and a parent's filing check. Task extraction also runs
against a committed PLAN, possibly long after authoring; if it re-resolved the
level from CLAUDE.md, a repo that later changed its header would silently
change how an already-written plan's work items key.

The resolved level, not the mode, decides what gets created:

| Level | What is created |
|---|---|
| `none` | No GitHub artifacts. Work items live in the PLAN's Issue Outlines. |
| `issues` | One GitHub issue per work item, assigned to no milestone. |
| `issues-and-milestone` | One issue per work item, all assigned to one milestone. |

Every combination of `{single-pr, multi-pr, coordinated}` and the three levels
is reachable. A `single-pr` PLAN with `issues` files them; a `multi-pr` PLAN with
`none` files nothing; a `coordinated` PLAN files nothing at its default `none`.
Whatever the mode, a PLAN files only behind the filing approval below.

### Filing approval (every path that files)

Filing creates remote artifacts, so every path that files issues or a milestone
runs this step first, **before the first `gh issue create` or milestone call**:
the multi-pr branch's 7.1, a single-pr PLAN at a stated `issues` or
`issues-and-milestone` level (which runs that same 7.1), and the coordinated
branch's 7.C2. A PLAN at `none` files nothing and skips it. The rule is
recorded in `docs/decisions/DECISION-contradiction-plan-issue-filing-under-auto-2026-09-28.md`.

- **Interactive:** ask with AskUserQuestion, naming the number of issues, the
  repositories they will be filed in, and whether a milestone will be created:

  ```
  The tracking level for this PLAN is <issues|issues-and-milestone>, so Phase 7
  will file <N> GitHub issues in <owner/repo>[, ...]<and create the milestone
  "<Milestone Name>">.

  - File them now (Recommended)
  - Don't file: write the PLAN at tracking level none, with outlines instead
  ```

  On "Don't file", set the tracking level to `none` and write the PLAN in its
  outline form: the multi-pr branch's 7.2 at `none`, the single-pr branch's
  7.1, or 7.C3's outline-shaped branch.
- **`--auto`:** nobody can be asked, so the repository's CLAUDE.md stands in
  for the approval. File only when its `## Tracking Level:` header declares
  `issues` or `issues-and-milestone` at or above the level this PLAN files at
  (`issues-and-milestone` covers both; `issues` covers issues without a
  milestone), and record a decision block in the run's decisions file (the
  one the `--auto` flag creates) naming the level, the header it came from, and the issues to be filed. With
  no such header, file nothing: set the level to `none` and write the work
  items as outlines, as the interactive "Don't file" does.

---

### Set the Dependency Sections from the Graph (every mode)

The mode sections below say when to run this step. The plan's edges are the ones in
key `work/dependencies.md`: that is what the review judged. Phase 4 wrote each
body's `## Dependencies` and `## Downstream Dependencies` before Phase 5 settled
them, so a body may still name other issues. Set the sections in the text about to be
filed or written into the PLAN, not in the body keys. Only settling an entry that can't
be matched, below, edits a body key.

**Match by id.** `<<ISSUE:3>>` in a body, `Issue 3` or `Step 3`, and a bare `3` in
the graph's table all mean the manifest entry whose `issue_id` is 3. **STOP** on
an entry that can't be matched: a blocker with no id (`Blocked by the auth work`),
or a blocker or dependent whose id is no entry in the manifest. Quote it, name the
issue, and file and write nothing. Don't drop the entry. It may be a real blocker
that has to go into the graph first. Text about dependents that gives no id is not
an entry: leave it as it is, a line about all refinement issues included.

Look through every section first, name all such entries at once, and decide what each
one is before changing any key. A change to the plan sends it through review again,
which may write the bodies anew, and an entry still open in a body would go with them.
Ask the author what each entry is, and wait for the answer. Under `--auto`, decide from
the source document and the outlines, and record a decision block per entry in the run's
decisions file. A run that ends before all of them are decided has changed nothing, and
a resume comes back to this step. An entry that a row of key `work/added_work.md` marked
`edge` or `outside the plan` already answers is decided: use the row and don't ask again.
An entry is one of these:

- **Not real**: the edge doesn't hold. In a step plan that includes work the step's own
  body already covers.
- **An issue of the plan**: the edge holds, and an issue of the plan is meant, one added
  for a row of `work/added_work.md` included.
- **Outside the plan**: the edge holds, but the plan needn't contain the work.
- **Missing work**: the edge holds, no issue covers the work, and the plan has to contain
  it.

Then take the one case that fits the whole stop:

- **There is missing work that can't be added, or, in a step plan, an edge that makes a
  step wait on a later one**: change nothing, and go to "When the work can't be added"
  below.
- **There is missing work**: go to "Adding missing work" below, which settles the other
  entries too.
- **There is none**:
  1. In one write to key `work/added_work.md`, add a row for each edge to an issue of the
     plan and each note on work outside it, unless it has one. A later loop-back to Phase 1
     or 3 removes the outlines and the bodies, and Phase 3 cuts again from these rows. They
     name no round, so they don't count toward the two rounds of missing work. End each
     with the words of the entry it answers:

     ```markdown
     - Phase 7, edge: "Add the schema" blocks "Write the importer". Answers "the schema work".
     - Phase 7, outside the plan: "vendor contract". Note for "Write the importer". Answers "the contract".
     ```
  2. In one write to `work/decomposition.md`, add each edge to the outline of the issue
     that is blocked: this issue for a blocker, the dependent for a dependent. Correct a row under "Review Answers" that says otherwise. Put a note on
     work outside the plan into the outline's Goal.
  3. In the body keys (`work/issue_<id>_body.md`), take out each entry that isn't real,
     write the id of each issue that is meant, and move work outside the plan to
     `## Context`, or to the Goal when the PLAN carries outlines or steps, which have no
     Context. Read each key with `skill-session.sh get`, edit the copy, and store it with
     `skill-session.sh put`: this phase reads the bodies from the keys, so an edit to a
     copy alone would be lost, and the phase would stop on the same entry again.
  4. When an edge was added, remove `work/dependencies.md` and then `work/review.md`, so
     that Phases 5 and 6 run again with it. Otherwise run this phase again.

**Adding missing work.** Keep this order, so that an interruption at any point loses
nothing:

1. In one write to key `work/added_work.md`, which no loop-back removes, add a row for
   every entry of this stop that is real. Name issues by title, since a new cut changes
   the numbers:

   ```markdown
   - Phase 7, round 1: "token refresh endpoint". Blocks "Cache the session store".
   - Phase 7, round 1, edge: "Add the schema" blocks "Write the importer".
   - Phase 7, round 1, outside the plan: "vendor contract". Note for "Write the importer".
   ```

   Write `Waits on` in place of `Blocks` for work that needs the issue first. The rows of
   one stop are one round, one higher than the last `Phase 7` round. Rows that name no
   round aren't one.
2. Remove `work/manifest.json`, every body key and `work/dependencies.md`.
3. In one write to `work/decomposition.md`, carry out the rows. Every row of missing
   work that no outline covers, whatever its round, gets an outline, ahead of "Review
   Answers", with the next free number, every field the other outlines have and its own
   blockers. Its goal says what the work is, and its section "none: added in review".
   Its `Group`, in a coordinated plan, is that of the issue it blocks, unless it lands
   in another repository. Raise `issue_count`, and set the `**Dependencies**` of the
   issue the work blocks, or of the new outline when the work waits. In a step plan add
   no step, since steps are numbered in order: widen the goal and check of the step that
   needs the work, or the one line of a step that is still an outline. In a roadmap plan
   add no issue either, since it has one per roadmap item: widen the one that needs the
   work. When a row names no issue any more, choose the step, or the `Group`, by what
   the work is. Then the `edge` and `outside the plan` rows of the last round, if that
   round's missing work was added just now, and every such row without a round that the
   outlines don't show yet: an edge goes into the outline of the blocked
   issue, with a "Review Answers" row that says otherwise corrected, and a note into the
   outline's Goal, which Phase 4 gives to the agent that writes the body.
4. Remove `work/review.md`. The run goes on at Phase 4, and Phases 4 to 6 treat the new
   outline like every other one.

**When the work can't be added.** That is so when rows of `Phase 7, round 2` exist, when
the plan's source is a roadmap, which has one issue per roadmap item, or when the work
has a row in `work/added_work.md` and its outline, but the bodies written from that
outline still don't cover it. An edge that makes a step wait on a later one stops here
too: the steps are in the wrong order, which this phase can't settle.

Stop, and name the missing work, every other real entry of this stop, such an edge
included, and every row in `work/added_work.md`, since a new run doesn't see that key.
All of it belongs in the source document, the order of the two steps included, and the
plan is made again from there. Tell the author that a fresh run starts once the source
document has it and the session is closed, with
`"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" close plan-<topic> abandoned`, and
leave the closing to them. Until then a resume stops here again. Under a parent, report
the stop to the parent instead: it closes the session at its own exit.

**Setting the sections.** Read only the sections that will be filed or written. In a
PLAN that carries outlines the downstream section is not written, so nothing in it stops
the phase or is reported.

Then, for each issue:

1. **Dependencies**: name exactly the issues in the graph's `Blocked By` column,
   as `Blocked by <<ISSUE:1>>, <<ISSUE:2>>`, or `None`. A note beside a blocker that
   stays (`(walking skeleton)`) stays with it.
2. **Downstream Dependencies**, in a body that has the section: name exactly the
   issues in the `Blocks` column. Keep the text about a dependent that stays. Take
   out a dependent the graph doesn't have, and its line when the line names no
   other. For one the section doesn't name by id, add `- Required by <<ISSUE:5>>:
   <its title>`. With no dependents and no other text left, write `None`.
3. **Say what was dropped.** For every blocker or dependent the body named and the
   graph doesn't have, print a line, and repeat the lines in the 7.7 report:

   ```
   Issue 3: dropped "blocked by 2" (not in the plan's graph)
   Issue 2: dropped "required by 3" (not in the plan's graph)
   ```

   In a step plan the lines say `Step` in place of `Issue`.

A section that already matches the graph stays as it is, so running this step twice
changes nothing. Acceptance criteria are not touched, including one that ends
`(required by <<ISSUE:5>>)`.

**In a step plan** the blockers are a detailed step's `**Dependencies**:` line,
written `None` or `Step 1, Step 2`, and there is no downstream section. An outline
step has no such line: set nothing and report nothing for it.

---

## multi-pr Mode

Steps 7.1 through 7.4 apply when `execution_mode: multi-pr`.

**Gated on the resolved tracking level, not on the mode.** Run 7.1 only when the
level is `issues` or `issues-and-milestone`, and only after the filing approval
above; under `none`, skip to 7.2 and write
the PLAN with its work items in an `## Issue Outlines` section, exactly as the
single-pr branch does. Under `issues`, create the issues without a milestone --
pass no `--milestone` flag to the batch script.

### 7.1 Create GitHub Issues Using Batch Script

Use the batch script to create all issues in dependency order.

**Script**: `${CLAUDE_SKILL_DIR}/scripts/create-issues-batch.sh`

Materialize the manifest and every issue body it lists into one private
directory outside the work tree, since the scripts take files; keep the path
`scratch` prints, `<issues-dir>`. The manifest's bare `file` names resolve
against the directory the manifest sits in, so the bodies land beside it:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" scratch          # prints <issues-dir>
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" get plan-<topic> work/manifest.json <issues-dir>
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" get plan-<topic> work/issue_<id>_body.md <issues-dir>   # each body the manifest lists
```

Run "Set the Dependency Sections from the Graph" above on the body files in `<issues-dir>`, before the batch script reads them.

Read key `work/milestones.md` for the milestone name and description, then run the batch script. The invocation varies by input type.

**For design/prd input types:**

```bash
${CLAUDE_SKILL_DIR}/scripts/create-issues-batch.sh \
  --manifest <issues-dir>/manifest.json \
  --milestone "<Milestone Name>" \
  --milestone-description "Design: \`<design-doc-path>\`" \
  --output-map <issues-dir>/mapping.json
```

**For roadmap input type:**

The milestone description references the roadmap (not a design doc). Per-issue `needs_label` values from the manifest are applied automatically by the batch script (see Issue 3: each manifest entry's `needs_label` field is merged with global labels).

```bash
${CLAUDE_SKILL_DIR}/scripts/create-issues-batch.sh \
  --manifest <issues-dir>/manifest.json \
  --milestone "<Milestone Name>" \
  --milestone-description "Roadmap: \`<roadmap-path>\`" \
  --output-map <issues-dir>/mapping.json
```

The manifest must include `needs_label` for each issue (populated during Phase 3 roadmap decomposition). The batch script applies these per-issue labels alongside any global `--labels`.

Options:
- `--milestone <name>` -- assign all issues to this milestone (created if it doesn't exist)
- `--milestone-description <desc>` -- milestone description (include source doc path)
- `--labels <labels>` -- comma-separated labels for all issues
- `--output-map <file>` -- write the final ID-to-GitHub-number mapping
- `--dry-run` -- preview without creating

**Strategic scope:** Add strategic labels:
```bash
${CLAUDE_SKILL_DIR}/scripts/create-issues-batch.sh \
  --manifest <issues-dir>/manifest.json \
  --milestone "<Milestone Name>" \
  --milestone-description "Design: \`<design-doc-path>\`" \
  --labels "needs-design,repo:<target-repo>" \
  --output-map <issues-dir>/mapping.json
```

#### Handle Failures

If the script reports failures:
1. Check error output for details
2. Fix the body in `<issues-dir>`, write it back to its key
   (`skill-session.sh put plan-<topic> work/issue_<id>_body.md
   <issues-dir>/issue_<id>_body.md`), and re-run, or create individually:

```bash
${CLAUDE_SKILL_DIR}/scripts/create-issue.sh \
  --file <issues-dir>/issue_<id>_body.md \
  --title "<title>" \
  --complexity <complexity> \
  --map <issues-dir>/mapping.json \
  --milestone "<Milestone Name>"
```

#### Store the Mapping

Once every issue is created, keep the mapping as a key and remove the directory:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" put plan-<topic> work/mapping.json <issues-dir>/mapping.json
rm -rf -- <issues-dir>
```

The Implementation Issues table (7.2b) is built from key `work/mapping.json`.

#### Placeholder Substitution

The batch script handles `<<ISSUE:N>>` placeholders in three passes:

1. **Create**: Issues created with placeholders intact. ID-to-GitHub-number mapping built as each issue is created.
2. **Update**: All issue bodies re-read, placeholders substituted using the complete mapping, GitHub issues updated via `gh issue edit`.
3. **Verify**: Each issue fetched and checked for unresolved placeholders.

This handles forward references -- an issue can reference any other issue in the batch.

#### Apply Complexity Labels

Complexity labels are applied via: `${CLAUDE_SKILL_DIR}/scripts/apply-complexity-label.sh`

### 7.2 Write Output Artifact

#### 7.2b Write PLAN Artifact

Create `docs/plans/PLAN-<topic>.md` with the following structure.

**Frontmatter:**

```yaml
---
schema: plan/v1
status: Active
execution_mode: multi-pr
split_mode_source: <flag | intent | default>   # from the decomposition artifact
split_rationale: |                             # from the decomposition artifact
  <branch>. <rationale>
tracking_level: <none | issues | issues-and-milestone>   # always written
upstream: <source-doc-path>   # design doc, PRD, or roadmap path
milestone: "<Milestone Name>"
issue_count: <N>
---
```

When `--upstream <roadmap-path>` was supplied, `upstream:` is a sequence: the
source document first, the ROADMAP second. The PLAN is the node that records
the crossing from the strategic chain into the tactical one, because it is a
working artifact the cascade deletes -- and deletes before the roadmap -- so
the link cannot outlive its target. No durable document in the chain may name
a roadmap.

```yaml
upstream:
  - <source-doc-path>
  - docs/roadmaps/ROADMAP-<name>.md
```

**Carry the design's decisions into the Decomposition Strategy rather than only
citing the design.** Where an issue's shape or its position in the sequence
follows from a decision the design made, say which decision and why it forces
that shape — not `per the DESIGN`, but the reasoning that makes this
decomposition the right one.

**Required sections** (in order):

1. **Status** -- `Active`
2. **Scope Summary** -- from key `work/analysis.md`
3. **Decomposition Strategy** -- from key `work/decomposition.md`:
   - design/prd: "Walking skeleton" or "Horizontal decomposition" with rationale
   - roadmap: "Feature-by-feature planning" with rationale
4. **Implementation Issues** -- table with GitHub issue links, dependencies, complexity. Include description rows below each issue. Follow the format in `../quality/plan-doc-structure.md`.
5. **Dependency Graph** -- Mermaid diagram following these rules:
   - Use `graph TD` (not `flowchart`)
   - Node IDs: `I<issue-number>`, labels in `["..."]`
   - Edges MUST be outside subgraphs
   - `classDef` definitions at the end -- include the full expanded set: `done`, `ready`, `blocked`, `needsDesign`, `needsPrd`, `needsSpike`, `needsDecision`, `tracksDesign`, `tracksPlan`
   - For roadmap planning issues: each node's initial class matches its `needs_label` (e.g., `needsPrd`, `needsDesign`)
   - Class assignments use `class` directive (not inline `:::`)
   - Include legend line after diagram
6. **Implementation Sequence** -- critical path, parallelization opportunities, recommended order

Reference `../quality/plan-doc-structure.md` for detailed format rules.

### 7.3 Verify Creation

```bash
gh issue list --milestone "<Milestone Name>"
```

Verify:
- [ ] All issues created
- [ ] Milestone assignments correct
- [ ] Dependencies reference correct issue numbers

### 7.4 Validate Traceability References

#### Strategic scope (design/prd input)

Verify every needs-design issue body contains a `Design:` reference line:

1. Read each body file from the manifest
2. Check for `Design: \`<path>\`` (backtick-quoted path to the parent design doc)
3. If missing, add it to the Context section and re-run the batch script for that issue

This reference is required to locate the parent design doc when accepting a child design.

#### Roadmap input

Verify every planning issue body contains both traceability references:

1. Read each body file from the manifest
2. Check for `Roadmap: \`<path>\`` (backtick-quoted path to the parent roadmap)
3. Check for `Feature: <feature-name>` identifying which roadmap feature this issue plans
4. If either is missing, add it to the Context section and re-run the batch script for that issue

These references enable traceability from planning issues back to the source roadmap and specific feature.

---

## single-pr Mode

Steps 7.1 through 7.2 apply when `execution_mode: single-pr`.

**Gated on the resolved tracking level, not on the mode.** Under the default
(`none` for single-pr) no GitHub milestone or issues are created, which is
today's behavior. Under a stated `issues` or `issues-and-milestone`, run the
filing approval above and, when it approves, the multi-pr branch's 7.1 to
create them, then continue here.

The PLAN itself records no issue numbers in that case. A single-pr PLAN keeps
its Issue Outlines and carries no Implementation Issues table (FC14 refuses
one), and its work items run from those outlines. The filed issues are found
from the issues themselves: each body names the design with a
`Design: <design-doc-path>` line, which the Resume Logic's
`gh issue list --search "Design: <design-doc-path>"` reads.

### 7.1 Write PLAN Artifact

Create `docs/plans/PLAN-<topic>.md` with the following structure.

PLANs whose activation creates no GitHub artifacts are authored directly at
`status: Active`: the Draft -> Active transition auto-fires as authoring
completes under the unified PLAN lifecycle. An activation that **will** create
GitHub issues requires the filing approval above first, whatever the
`execution_mode` -- the gate tracks the remote artifacts, not the mode.
A committed single-pr PLAN that lands on a branch at `status: Draft`
is a violation — the chain-aware `--lifecycle` check fails on it.

**Frontmatter:**

```yaml
---
schema: plan/v1
status: Active
execution_mode: single-pr
split_mode_source: none   # from the decomposition artifact
tracking_level: none      # or the stated filing level
upstream: <design-doc-path>
milestone: "<Milestone Name>"
issue_count: <N>
---
```

A `--upstream <roadmap-path>` makes `upstream:` a sequence, exactly as in the
multi-pr branch's 7.2b.

**Required sections** (in order):

1. **Status** -- `Active`
2. **Scope Summary** -- from key `work/analysis.md`
3. **Decomposition Strategy** -- from key `work/decomposition.md` (walking skeleton, horizontal, or feature-by-feature planning, with rationale)
4. **Issue Outlines** -- read from the body keys (`work/issue_<id>_body.md`), format as structured outlines with these subsections per issue:
   - **Goal** -- what the issue delivers
   - **Acceptance Criteria** -- how to verify completion
   - **Dependencies** -- which internal IDs this is blocked by, set by "Set the Dependency Sections from the Graph" above
5. **Implementation Sequence** -- critical path, parallelization opportunities, recommended order

No Implementation Issues table and no Dependency Graph in single-pr mode: one
pull request has no inter-PR order to draw, and the validator's FC14 reports a
populated `## Dependency Graph` in a single-pr PLAN.

### 7.2 Suggest Next Steps

Recommend running `/execute docs/plans/PLAN-<topic>.md` to begin implementation.
For a `multi-pr` PLAN the advice is `/work-on` instead, per issue (see 7.7).

---

## coordinated Mode

Steps 7.C1 through 7.C4 apply when `execution_mode: coordinated`. The
coordinated contract (lifecycle, grouping, merge order, done-signal) is
`${CLAUDE_PLUGIN_ROOT}/references/coordination-strategy.md`; this section only
writes the PLAN and, when asked, files its issues. It does not open the
coordination PR -- `/execute` does that when it runs the PLAN.

**Gated on the resolved tracking level**, which step 5a recorded as
`tracking_level` in the decomposition artifact:

- **`none` (the default):** skip 7.C1 and 7.C2 entirely and go to 7.C3. No
  `gh issue` command and no `gh api` milestone call runs on this path; the work
  items live only in the PLAN's Issue Outlines.
- **`issues` or `issues-and-milestone`:** run 7.C1, then 7.C2, then 7.C3.

### 7.C1 Filing Approval (tracking level `issues` or `issues-and-milestone` only)

Run the shared "Filing approval (every path that files)" step above. On approval,
continue to 7.C2; otherwise the level is `none`, so continue at 7.C3's
outline-shaped branch.

### 7.C2 Create GitHub Issues (tracking level `issues` or `issues-and-milestone` only)

Reuse the batch script exactly as the multi-pr branch's 7.1 does, materializing
the manifest and bodies into `<issues-dir>` first, running "Set the Dependency
Sections from the Graph" on the body files, and storing the mapping as key
`work/mapping.json` after:

```bash
${CLAUDE_SKILL_DIR}/scripts/create-issues-batch.sh \
  --manifest <issues-dir>/manifest.json \
  --milestone "<Milestone Name>" \
  --milestone-description "Design: \`<design-doc-path>\`" \
  --output-map <issues-dir>/mapping.json
```

At `issues`, pass no `--milestone` or `--milestone-description`, so no
milestone is created or assigned. Failure handling, placeholder substitution,
and complexity labels are as in multi-pr 7.1.

### 7.C3 Write PLAN Artifact

Create `docs/plans/PLAN-<topic>.md` at `status: Active` in both shapes: at
`none` nothing is filed, so the Draft -> Active transition auto-fires; at the
issue levels the filing was approved in 7.C1.

**Frontmatter:**

```yaml
---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: <flag | intent | header>   # from the decomposition artifact
split_rationale: |                            # from the decomposition artifact
  <branch>. <rationale>
tracking_level: <none | issues | issues-and-milestone>   # always written
upstream: <source-doc-path>
milestone: "<Milestone Name>"
issue_count: <N>
---
```

A `--upstream <roadmap-path>` makes `upstream:` a sequence, exactly as in the
other branches.

**At tracking level `none` -- the outline-shaped coordinated PLAN.** Required
sections, in order:

1. **Status** -- `Active`
2. **Scope Summary** -- from key `work/analysis.md`
3. **Decomposition Strategy** -- as in the other branches
4. **Issue Outlines** -- one `### Issue <N>: <title>` outline per work item,
   read from the body keys, each with:
   - **Goal**
   - **Acceptance Criteria**
   - **Dependencies** -- internal IDs only, never a gate; set by "Set the
     Dependency Sections from the Graph" above
   - `**Repo**: <owner/repo>` and `**Group**: <slug>`, from the decomposition
     artifact

   followed by one `### Gate: <name>` block per declared gate, with
   `**After**:`, `**Before**:`, and `**Condition**:` lines, in the form
   `../quality/plan-doc-structure.md` documents under "Coordinated Mode".
5. **Dependency Graph** -- same Mermaid rules as the multi-pr branch's 7.2b, but
   nodes use internal IDs (`I1`, `I2`, ...) instead of GitHub issue numbers
6. **Implementation Sequence**

No `## Implementation Issues` table: the validator treats a coordinated PLAN at
`tracking_level: none` as outline-shaped and reports FC14 when both outlines
and an issue table are populated.

**At `issues` or `issues-and-milestone` -- the issue-carrying coordinated PLAN.**
Required sections as in the multi-pr branch's 7.2b, with the Implementation
Issues table built from key `work/mapping.json` and, under each issue's
row, a `_Repo: <owner/repo> \| Group: <slug>_` annotation row, plus one
`_Gate: <name> \| After: ... \| Before: ..._` row per declared gate. No Issue
Outlines section. Follow `../quality/plan-doc-structure.md` for the exact row
format.

**Validate.** Step 7.4b's `shirabe validate` run must exit 0 on this PLAN, with
no FC04 or FC14 finding in either shape. An FC14 finding naming an outline's
missing or invalid `**Repo**:` / `**Group**:`, or a gate naming no outline, is
fixed in the PLAN before continuing.

### 7.C4 Suggest Next Steps

Recommend running `/execute docs/plans/PLAN-<topic>.md`, which cuts one branch
per PR node, opens the coordination PR, and lands the nodes in merge order.

---

## plan/v2 Step Plan

Steps 7.V1 and 7.V2 apply when the decomposition artifact records
`plan_version: v2`, in `single-pr` and `multi-pr` alike. A `coordinated` split
never reaches them: Phase 3's step 5a either stopped the run (a `v2` the flag
or a header asked for) or moved it to `v1` (a `v2` from the default). The format
is `../plan-format.md` under "plan/v2: Step Plans".

**A step plan files nothing.** No `gh issue create`, no milestone call, no
filing approval, no Implementation Issues table. The tracking level is always
`none`. A repository whose CLAUDE.md declares `## Tracking Level: issues` or
`issues-and-milestone` reaches this section only when the flag or a
`## Plan Version: v2` header asked for the step plan; with no version asked
for, Phase 1 moved the run to `v1` so the header's filing applies. Only that
header moves a default run; a filing level that reaches a step plan any other
way is handled here too. When one does reach here, do not apply the level:
write `tracking_level: none` and say so in the run's output, in these words or
close to them: "CLAUDE.md asks for `<level>`; this PLAN is a step plan, which
files no issues, so it was written with `tracking_level: none`." Under `--auto`,
record the same as a decision block in key `work/decisions.md`.

### 7.V1 Write PLAN Artifact

Create `docs/plans/PLAN-<topic>.md` at `status: Active`: nothing is filed, so
the Draft -> Active transition auto-fires as authoring completes.

**Frontmatter:**

```yaml
---
schema: plan/v2
status: Active
execution_mode: <single-pr | multi-pr>
split_mode_source: <none | flag | intent | header | default>   # from the decomposition artifact
split_rationale: |                                             # only when the rules above require it
  <branch>. <rationale>
tracking_level: none
upstream: <source-doc-path>
milestone: "<Milestone Name>"
step_count: <N>
---
```

No `issue_count`. A `--upstream <roadmap-path>` makes `upstream:` a sequence,
exactly as in the multi-pr branch's 7.2b.

**Required sections** (in order):

1. **Status** -- `Active`
2. **Scope Summary** -- from key `work/analysis.md`
3. **Decomposition Strategy** -- walking skeleton: what step 1 crosses end to
   end and on which input, and how the later steps build on it
4. **Steps** -- one block per step, copied from the body keys
   (`work/issue_<N>_body.md`) in step order, with each `**Dependencies**:` line
   set by "Set the Dependency Sections from the Graph": steps 1 and 2 detailed
   (every step when there are two or fewer), every later step its heading and
   one line
5. **Implementation Sequence** (optional) -- the steps run in order; say which
   can run beside another when the dependencies allow it

No Issue Outlines, no Implementation Issues table, no Dependency Graph.

Before 7.4b, read the Steps section against the rules `shirabe validate`
applies (FC22): numbering 1..n with no gap and no leading zero, `step_count`
equal to the steps written, each detailed step carrying `**Goal**:`, a
`- [ ]` criterion, `**Check**:` and `**Dependencies**:` (`None` or earlier
`Step <N>`s), each outline step exactly one non-blank line with no
`**Field**:` line, and no detailed step after an outline.

### 7.V2 Suggest Next Steps

Recommend running `/execute docs/plans/PLAN-<topic>.md` for a `single-pr` step
plan and `/work-on docs/plans/PLAN-<topic>.md` for a `multi-pr` one (`/execute`
does not run `multi-pr` plans), and say that the plan's owner details step 3
after step 2's work reaches its terminal, and each later step the same way, in a
commit that touches only the plan.

---

## Common Steps (All Modes)

These steps run after the mode-specific steps above.

### 7.4b Validate PLAN Doc Reference Hygiene

First commit the PLAN if this mode hasn't (`docs(plan): add PLAN for
<topic>`), record the sections it wrote and run the document check on the
written PLAN (`${CLAUDE_PLUGIN_ROOT}/references/doc-check-steps.md`):

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-events.sh" sections --doc docs/plans/PLAN-<topic>.md --format plan --skill plan
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-check.sh" --doc docs/plans/PLAN-<topic>.md --format plan --moment post_create --phase 7 --topic <topic> --skill plan
```

Exit 1 means a block-stage rule failed: treat its findings like the checks
below and fix them in the fix loop that follows.

Before transitioning the source doc's status (which marks the planning step
as "done" upstream), grep the PLAN artifact for non-durable or
visibility-violating references. Run from the repo root:

```bash
# 1. No wip/ paths anywhere in the PLAN body or frontmatter.
git grep -nE 'wip/' -- 'docs/plans/PLAN-<topic>.md'

# 2. Frontmatter, structure, and every upstream: entry. The field may be a
#    sequence -- a PLAN under a roadmap names its design and that roadmap --
#    and every entry is read, not just the first.
shirabe validate 'docs/plans/PLAN-<topic>.md'
```

The chain's status check runs after 7.5's transition, not here: it holds an
`Active` PLAN's DESIGN to `Planned`, which only 7.5 makes true.

**Match handling:**

- **Any `wip/...` hit in the body or frontmatter is a hard fail.** wip/ paths
  are non-durable: no workflow keeps a file there, so the PLAN doc's
  references would orphan once it is gone. The trigger violation
  this check exists to catch is acceptance-criteria prose that names a
  specific `wip/PR-<topic>.md` or `wip/<artifact>.md` path -- replace with
  a generic phrase that describes the artifact's purpose without naming a
  non-durable path. Example: instead of `A PR draft is committed to
  wip/PR-foo.md`, write `A PR draft exists locally (cleaned before merge)`.
- **Prose mentions of the wip-hygiene rule itself are acceptable.** If a
  matching line is *describing* the rule (e.g., "wip/ artifacts are tolerated
  on the branch but must be cleaned before the PR opens"), it is allowed.
  Path-shaped references (anything that resolves to a file location) are
  not.
- **Every `upstream:` entry must resolve.** `shirabe validate` reports an
  `R6` finding naming each entry that does not, and exits 2. For a
  `owner/repo:path` entry it skips the local checks, because there is no
  local path to resolve, so confirm visibility direction by hand against
  `${CLAUDE_PLUGIN_ROOT}/references/cross-repo-references.md` (public repos
  must not reference private repos). A `ROADMAP-` entry is held to `Active`
  by the lifecycle chain check that runs after 7.5's transition: a roadmap is Active for as long as any of
  its features is still being built, which is the whole window in which a PLAN
  naming it exists.
- **An exit 4 means the PLAN was not checked at all.** The filename routed it
  to the plan format but its `schema:` field is missing or is neither
  `plan/v1` nor `plan/v2`, so nothing above ran. (A `shirabe` older than the
  one that added `plan/v2` exits 4 on every step plan; update it.) Add the field and re-run; do not read the absence of
  findings as a pass.

**STOP if any check fails.** Fix the PLAN doc and re-run before proceeding to
status transition. Commit each fix (`docs(plan): fix PLAN for <topic>`), then
record what it answered and check the PLAN again:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-events.sh" fix --doc docs/plans/PLAN-<topic>.md --format plan --answers check_fail --skill plan
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-events.sh" sections --doc docs/plans/PLAN-<topic>.md --format plan --skill plan
"${CLAUDE_PLUGIN_ROOT}/scripts/doc-check.sh" --doc docs/plans/PLAN-<topic>.md --format plan --moment post_fix --phase 7 --topic <topic> --skill plan
```

Repeat while the post-fix check exits 1. On `doc-check: unresolved after 3
cycles`, stop: present the findings to the user, or under `--auto` end the run
and report them.

### 7.5 Source Document Status Transition

**For design docs and PRDs** (input_type: design or prd):

Transition the upstream design doc from Accepted to Planned:

```bash
shirabe transition <design-doc-path> Planned
```

**Important constraints** (implementation tracking lives in the PLAN artifact, not the design doc):
- This is a status-only change
- Do NOT insert an Implementation Issues section into the design doc
- Do NOT modify the design doc body
- Only the status line changes (Accepted -> Planned)

**For topic input** (input_type: topic): there is no source document, so
nothing is transitioned.

**For roadmaps** (input_type: roadmap):

Roadmaps stay at "Active" status. The PLAN artifact tracks the planning work, but the roadmap itself isn't transitioned -- it remains Active until all features are delivered. No status change is needed.

This step is the only place `/plan` moves its upstream DESIGN, on a direct run
and under a parent's dispatch key alike; Phase 1 never transitions it.

**Then check the chain**, from the repo root:

```bash
shirabe validate --lifecycle-chain 'docs/plans/PLAN-<topic>.md'
```

It confirms every upstream is at a status a PLAN may be built from: an `Active`
PLAN over a DESIGN still at `Accepted` fails `L01`, so a failure here usually
means the transition above did not run. **STOP if it fails**, fix the cause,
and re-run before cleanup.

### 7.6 Close the Session

`/plan` kept its working state as keys in `plan-<topic>` and wrote no file to
the staging folder, so there are no working files to delete and no cleanup
commit.

Under `/scope`'s dispatch key, skip this step: `/plan` never closes its own
session under a parent, and `/scope` closes `plan-<topic>` at its own exit.

On a direct run, close the session on success:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" close plan-<topic> done
```

It prints `closed=done` (or `closed=noop` when the session was already
finished), and the keys stay readable after the close. Do NOT close on
failure -- a live session is what the next run resumes from.

### 7.7 Report Summary

Summarize what was created. When "Set the Dependency Sections from the Graph"
dropped anything, list its lines under a `### Dropped Dependencies` heading, in
every mode. List the outlines corrected at "Check that the Keys Agree" the same way,
under `### Corrected Outlines`:

**multi-pr:**
```markdown
## Created Artifacts

### Milestone: [<Name>](<milestone-url>)

| Issue | Dependencies | Complexity |
|-------|--------------|------------|
| [#N: <title>](<url>) | None | simple |
| [#M: <title>](<url>) | [#N](<url>) | testable |

### Dependency Graph

[Mermaid diagram]

**Legend**: Green = done, Blue = ready, Yellow = blocked, Purple = needs-design, Orange = tracks-design

### Next Steps
Start with issues that have no dependencies (marked `ready` in diagram), running
`/work-on` on each:
- [#N](<url>): <title>
```

**single-pr:**
```markdown
## Created Artifacts

PLAN document: `docs/plans/PLAN-<topic>.md`
Design doc status: Planned

### Next Steps
Run `/execute docs/plans/PLAN-<topic>.md` to begin implementation.
```

**plan/v2 (step plan):**
```markdown
## Created Artifacts

PLAN document: `docs/plans/PLAN-<topic>.md` (plan/v2, <single-pr|multi-pr>, tracking level: none)
Design doc status: Planned
Steps: <N> (<D> detailed, <O> outline)

### Next Steps
Run `/execute docs/plans/PLAN-<topic>.md` (single-pr) or
`/work-on docs/plans/PLAN-<topic>.md` (multi-pr). The plan's owner details step 3
after step 2's work reaches its terminal, in a commit touching only the plan.
```

**coordinated:**
```markdown
## Created Artifacts

PLAN document: `docs/plans/PLAN-<topic>.md` (tracking level: <none|issues|issues-and-milestone>)
Design doc status: Planned
Split mode: coordinated (split_mode_source: <flag|intent|header>)

| Work item | Repo | Group | Dependencies |
|-----------|------|-------|--------------|
| Issue 1 (or #N): <title> | <owner/repo> | <slug> | None |

### Next Steps
Run `/execute docs/plans/PLAN-<topic>.md` to begin implementation.
```

### 7.8 Upstream Issue Update

**Skip this step under `/scope`'s dispatch key**: ask
nothing and run no `gh issue edit`. It is a routing prompt and a GitHub write,
and under `/scope` both belong to the parent (shape 6, Parent-owned-publishing,
in `${CLAUDE_PLUGIN_ROOT}/references/fixes/sub-agent-dispatch.md`; recorded in
`docs/decisions/DECISION-contradiction-child-steps-under-scope-2026-09-28.md`).

**Skip it for a `plan/v2` step plan** too: it filed no issues, so there is
nothing to link.

Otherwise, ask the user if there's an upstream issue that should be updated:

```
Is there an upstream issue that should be updated to link to these newly created issues?

If yes, provide the issue reference in <owner>/<repo>#<number> format.
```

**If user provides an upstream issue:**

1. **Verify visibility direction**: Only update if the upstream issue is in a repo with SAME or MORE PRIVATE visibility. Never add references from public issues to private issues.

2. **Append implementation tracking**:
   ```bash
   CURRENT_BODY=$(gh issue view <number> --repo <owner>/<repo> --json body --jq '.body')

   gh issue edit <number> --repo <owner>/<repo> --body "$CURRENT_BODY

   ---
   ## Implementation Issues (in <current-repo>)

   - [#<N>](<issue-url>): <title>
   - [#<N>](<issue-url>): <title>
   "
   ```

3. **If the upstream issue still has `needs-design` label**, remove it now.

**Visibility rule**: Public issues must NEVER reference private issues. Only private issues can reference public issues.

**Strategic scope note:** When the milestone and issues were filed, note that these are placeholder issues with `needs-design` label. The user should run `/work-on` on individual issues to create tactical designs when ready.

## Quality Checklist

Before completing:
- [ ] PLAN artifact created at `docs/plans/PLAN-<topic>.md`
- [ ] Frontmatter includes all required fields (`schema`, `status`, `execution_mode`, `milestone`, `issue_count`) and `tracking_level`, `none` included
- [ ] plan/v2: `schema: plan/v2`, `step_count` in place of `issue_count`,
  `tracking_level: none`, a `## Steps` section, no issue or milestone filed,
  and an ignored filing level named in the output
- [ ] multi-pr: status is Active; at a filing level, all issues created (and the
  milestone assigned at `issues-and-milestone`); at `none`, outlines and nothing filed
- [ ] any PLAN that filed: the filing approval ran before the first
  `gh issue create`, and under `--auto` the level came from a CLAUDE.md
  `## Tracking Level:` header that covers it
- [ ] coordinated: `tracking_level` written; at `none` no `gh issue` or milestone
  call ran and every outline carries `**Repo**:` and `**Group**:`; at `issues`
  levels the filing was approved before the first `gh issue create`
- [ ] Every filed body, outline or detailed step names the blockers in
  `work/dependencies.md`, and every dropped edge is in the report
- [ ] PLAN doc reference hygiene (step 7.4b) passed: no `wip/...` paths in
  frontmatter or body prose; `upstream:` resolves on disk or is a valid
  public cross-repo reference
- [ ] The lifecycle-chain check passed after 7.5's transition

## Next Phase

This is the final phase of the /plan command.
