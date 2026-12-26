---
name: plan
description: >-
  Break work that is already decided into atomic issues someone can pick up in
  whatever order the dependencies allow, with the sequencing reasoning
  attached. Use it when the approach is settled and the open question is
  execution shape: "break this into issues", "file issues for this design",
  "what order should we do these in?", "this is too big for one PR, split it
  up", "what tasks do we need?", "how many issues is this?", or an accepted
  design handed over with "let's start building" — an agent that picks its
  own starting point ships the pieces in an order that does not build. Do NOT
  use it when the feature itself is not worked out and the requirements and
  approach are still open; that whole run is `/scope`, which calls this as its
  last hop. Do NOT use it to sequence FEATURES across an initiative rather
  than issues inside one (`/roadmap`), or to run the resulting plan
  (`/execute`).
argument-hint: '<doc-path-or-topic> [--upstream <roadmap-path>] [--walking-skeleton|--no-skeleton] [--strategic|--tactical] [--intent=continue|stop] [--coordinated|--no-coordinated] [--plan-version=v1|v2] [--auto]'
allowed-tools: Bash(${CLAUDE_PLUGIN_ROOT}/scripts/skill-preflight.sh *), Bash(true)
---

!`${CLAUDE_PLUGIN_ROOT}/scripts/skill-preflight.sh plan 2>&1 || true`

@.claude/shirabe-extensions/plan.md
@.claude/shirabe-extensions/plan.local.md

# Plan Skill

Plans turn accepted designs into implementable work. They define the decomposition
strategy, issue sequencing, and dependency graph that guide implementation through
/work-on. When planning a roadmap (plan version `v1`), the output is planning
issues (one per feature) rather than code-level issues.

**Writing style:** Read `skills/writing-style/SKILL.md` for guidance.

## Artifact Lifecycle

**Lifecycle:** Working. Completion condition: the work-on cascade verifies the PLAN-Active state's terminal contract and finalizes the chain.

The lifecycle states are `Draft -> Active -> Done -> DELETED`,
mirroring the working-artifact lifecycle template established in
`docs/designs/current/DESIGN-lifecycle-draft-ready-discipline.md`.

**Deleted by:** the work-on cascade's PLAN deletion step.

The PLAN file is removed from disk in the same atomic finalization
commit that transitions BRIEF/PRD to Done and DESIGN to Current.

## PLAN Doc Structure

Plans live at `docs/plans/PLAN-<topic>.md`. See the full specification at
`references/quality/plan-doc-structure.md`.

The required sections depend on the PLAN's shape: outline-shaped (every
`single-pr` PLAN, and a `multi-pr` or `coordinated` one at
`tracking_level: none`) or issue-carrying. The per-shape lists, which match
what `shirabe validate` checks, are under "Required Sections" in
`references/quality/plan-doc-structure.md`.

PLAN docs use a unified Draft -> Active -> Done -> DELETED lifecycle,
identical across execution modes. Only the Draft -> Active gate
differs, and it keys on **whether the transition will create GitHub
issues** -- the resolved Tracking Level -- not on `execution_mode`.
An activation that files issues requires approval, because that
is the moment remote artifacts appear; one that files none auto-fires
when /plan finishes authoring. So a `multi-pr` plan whose tracking
level is `none` auto-fires, and a `single-pr` plan whose level is
`issues` waits for approval. A committed PLAN at `status: Draft` is a
violation in either case. That includes a `/scope` run abandoned while `/plan`
was running: an abandoned run writes no PLAN at all, only its upstream
documents (`docs/decisions/DECISION-contradiction-scope-abandonment-draft-plan-2026-09-28.md`).

**Every path that files issues or a milestone asks first**, whatever the
mode: interactively the author answers the filing question, and "don't
file" writes the PLAN at tracking level `none` with outlines. **Under
`--auto` nobody is asked, so /plan files only when the repository's
CLAUDE.md declares `## Tracking Level: issues` or `issues-and-milestone`**
covering what the PLAN would file (an `issues` header covers no milestone).
Otherwise it writes the work items as outlines in the PLAN and files nothing,
even where the mode's default level would have filed. This is
`docs/decisions/DECISION-contradiction-plan-issue-filing-under-auto-2026-09-28.md`;
Phase 7's "Filing approval" step carries the procedure.

`coordinated` follows the same gate. An outline-shaped coordinated PLAN
(tracking level `none`, coordinated's default) files nothing, so it is
authored at `Active`. A coordinated PLAN at `issues` or
`issues-and-milestone` files issues only behind that filing approval.

### Plan Version

`/plan` writes one of two plan versions. `plan/v2` -- the default -- has
functional steps: step 1 a walking skeleton whose check runs it end to end,
steps 1 and 2 detailed with behavioural criteria and a check each, every later
step a one-line outline the plan's owner details when its turn comes, and no
issue or milestone filed. The format and its rules are in
`references/plan-format.md` under "plan/v2: Step Plans". `plan/v1` -- written
when asked for, and everything else in this file unless it says otherwise --
has issues as its entries.

The version resolves on a `flag > CLAUDE.md-header > default` stack, through
`scripts/resolve-plan-version.sh` in Phase 1:

- `--plan-version=v1|v2` on the command line;
- else a `## Plan Version: v1|v2` line in the repository root's CLAUDE.md
  (outside fenced code);
- else the default, `v2`, held as `DEFAULT_PLAN_VERSION` on one line of that
  script and nowhere else.

Any other value, or two `## Plan Version:` headers, stops the run before
anything is written, naming `v1` and `v2`. A step plan is `single-pr` or
`multi-pr` only and files nothing, so a roadmap input, a split that resolves
to `coordinated`, and a `## Tracking Level: issues|issues-and-milestone`
header need `v1`. When the `v2` came from the default, it gives way: the run
writes `plan/v1` and says so, naming why. When a flag or header asked for
`v2`, a roadmap or a coordinated split stops the run instead, and a Tracking
Level header is reported and not applied. Phase 1 records where the version
came from (`Plan Version Source`), and later steps and a resumed run decide
from that record: a resume keeps its recorded version, and one that asks for
a different version stops.

## Decomposition Strategies

### Walking Skeleton

A thin vertical slice that exercises the full pipeline end-to-end, followed by issues
that thicken each layer. Use walking skeleton when:

- The design spans multiple components that interact at runtime
- Integration risk is high (new APIs, new data flows, new infrastructure)
- Early feedback on the end-to-end path is more valuable than component depth
- The `--walking-skeleton` flag is passed

### Horizontal Decomposition

Layer-by-layer implementation where each issue builds one component fully before
moving to the next. Use horizontal when:

- Components have clear, stable interfaces between them
- One component is a prerequisite for all others (parser before validator)
- The design describes independent modules with minimal runtime interaction
- The `--no-skeleton` flag is passed

Default behavior when neither flag is set: evaluate the design's component coupling.
Tightly coupled components with unclear interfaces favor walking skeleton. Loosely
coupled components with well-defined boundaries favor horizontal.

## Execution Mode Decision (single-pr vs multi-pr vs coordinated)

**Default: the repo's Delivery Preference.** Resolve
`## Delivery Preference: consolidated|atomic` on the
`flag > CLAUDE.md-header > consolidated` stack. Under `consolidated` -- the
default, and what every repo gets without declaring anything -- reach for one PR.
Anchored on principle P1 (usable value is the unit of work) in
`${CLAUDE_PLUGIN_ROOT}/references/workflow-principles.md`.

**Escape only on a named branch.** The three branches are defined once in
`${CLAUDE_PLUGIN_ROOT}/references/split-triggers.md` (plan profile); this surface
names them, and that file defines them:

1. **Hard Constraint** -- a named, non-optional condition that makes one PR
   impossible: cross-repo landing order; a workflow that must reach the default
   branch before it can be invoked; a merge gate between steps.
2. **Incremental Value** -- each resulting unit is independently useful to a
   reader who meets it alone. "Could be separate PRs" is not the test.
3. **Stated Preference** -- the repo declared `atomic`, and the decomposition
   permits a split. This is where reviewability lives; say so in those terms
   rather than restating it as a value claim.

Whichever branch fires is named in the PLAN's `split_rationale` field, and `L09`
checks it is there. A `single-pr` PLAN under `consolidated` fires no branch and
records nothing; a `single-pr` PLAN under `atomic` *is* the departure and still
owes a branch.

A roadmap input is always multi-pr under **Incremental Value** -- not because the
input is a roadmap, but because each feature is a cohesive deliverable that lands
observable value on its own (P1 again). The mechanism "the input is a roadmap" is
not the reason; the value the feature delivers is.

### Coordinated Mode

`coordinated` lands the work as one PR per repository and PR group, in one or
more repositories, in a recorded merge order behind a coordination PR that
merges last. Its contract (lifecycle, grouping, merge order, done-signal) is
`${CLAUDE_PLUGIN_ROOT}/references/coordination-strategy.md`, which this skill
binds to rather than restates; the PLAN-side
authoring details (the Repo/Group annotation rows, gate-node declarations, and
the contraction + acyclicity behavior) live in
`references/quality/plan-doc-structure.md` under "Coordinated Mode."

Each PR node carries `REPO`, `PR_GROUP`, `ISSUES`, and `ISSUE_SOURCE`
vars; `references/plan-to-tasks-contract.md` documents them.

## Complexity Classification

Each issue gets a complexity (simple, testable, or critical) that determines its
acceptance criteria template. Assign during Phase 3; see `references/phases/phase-3-decomposition.md`
for the full criteria and AC templates.

## Placeholder Conventions

Issues reference each other as `<<ISSUE:N>>`, N being the 1-based local
sequence number (format in `references/templates/agent-prompt.md`). Phase 7
replaces these with actual GitHub issue numbers after creation. In single-pr
mode, placeholders map to outline headings in the PLAN doc's Issue Outlines section.

## Validation Rules by Consumer Phase

See `references/quality/consumer-validation-rules.md` for validation rules that consuming skills must apply to PLAN artifacts.

---

## Planning Workflow

When invoked as `/plan`, this skill drives decomposition of a source document into
implementable issues. The source can be a design doc, PRD, or roadmap. The workflow
produces either GitHub artifacts (multi-pr) or a self-contained PLAN document
(single-pr), depending on execution mode. Roadmaps produce planning issues (one per
feature) rather than code-level issues, and are planned under plan version `v1`.

### Input Detection

From `$ARGUMENTS` (after stripping flags):

1. **Empty** -- when the conversation already names the document or the
   work, use it; otherwise ask the user what to plan (document path or topic)
2. **Path matching a known pattern** -- use it as the source document:
   - `docs/designs/DESIGN-*.md` -- design doc (input_type: design)
   - `docs/prds/PRD-*.md` -- PRD (input_type: prd)
   - `docs/roadmaps/ROADMAP-*.md` -- roadmap (input_type: roadmap)
3. **Anything else** -- treat as a direct topic (input_type: topic): the author's topic: a slug used as given, or a
   description of the work the agent derives a slug from, as
   `${CLAUDE_PLUGIN_ROOT}/references/topic-derivation.md` says. No upstream
   document is required. Use when /explore produced a clear scope with no open
   decisions, or when planning a well-understood list of capabilities directly.

### Context Resolution

#### 1. Parse Flags

Check `$ARGUMENTS` for flags before extracting the document path. Flags may
appear in any order after the document path.

**Execution mode flags:**
- `--auto` -- non-interactive execution; follow `${CLAUDE_PLUGIN_ROOT}/references/decision-protocol.md`
  at all decision points; track decisions in key `work/decisions.md` in
  `plan-<topic>` (written once the session is open; see Session and Keys)
- `--interactive` -- force interactive (default)

If no mode flag, read CLAUDE.md `## Execution Mode:` header.

**Scope flags:**
- `--strategic` -- force strategic scope
- `--tactical` -- force tactical scope

**Decomposition flags:**
- `--walking-skeleton` -- force walking skeleton decomposition
- `--no-skeleton` -- force horizontal decomposition

**Upstream flag:**
- `--upstream <path>` -- the ROADMAP whose feature this plan implements. It is
  recorded in the produced PLAN's `upstream:` alongside the source document, and
  it is the reason the PLAN carries it rather than any durable artifact: a
  roadmap is deleted when its features land, and the PLAN is deleted by the same
  cascade and goes first, so the link cannot outlive its target. No durable
  document in the chain may name a roadmap.

**Intent and coordination flags** (direct-use flags; a parent such as `/scope`
forwards them verbatim when its caller passed them):
- `--intent=continue|stop` -- the caller's intent for the work after planning.
  Read only by step 5a, and only when the work splits: `continue` resolves a
  split to `coordinated`, `stop` to `multi-pr`. It never changes whether the work
  splits, and a PLAN that doesn't split is `single-pr` either way. A split
  that resolves to `coordinated` under the default version is planned as
  `plan/v1`; under a `v2` a flag or header asked for, it stops the run (see
  Plan Version).
- `--coordinated` -- resolve a split to `coordinated`, outranking `--intent` and
  the `CLAUDE.md` header.
- `--no-coordinated` -- resolve a split to `multi-pr`, outranking `--intent` and
  the `CLAUDE.md` header.

**Plan version flag:**
- `--plan-version=v1|v2` -- the plan version to write (see Plan Version
  above). Passed verbatim to `scripts/resolve-plan-version.sh` in Phase 1,
  which refuses any other value, an empty one included, before anything is
  written. Without it, a `## Plan Version:` CLAUDE.md header decides, then the
  default `v2`; a run given the flag never reads the header, so a malformed
  header does not stop it. With `v2`, the default included, `--no-skeleton` is
  refused in Phase 3: a step plan always starts from a walking skeleton, so a
  horizontal plan asks for `v1`. Neither check is part of the
  up-front validation below, but both stop the run before any file is written.

A run with none of `--intent`, `--coordinated` and `--no-coordinated` resolves
its split exactly as before those three existed. Validate them before anything
else runs, and before the `plan-<topic>` session is
opened or any key is written. Each of these is a rejection with an error naming the offending flag,
and the run stops without writing anything:

- an `--intent` value other than `continue` or `stop` (`--intent=bogus`, a bare
  `--intent`, `--intent=none`);
- `--intent` given more than once, even with the same value (e.g.
  `--intent=stop --intent=continue`);
- `--coordinated` together with `--no-coordinated`, or either given twice.

If conflicting flags are present (e.g., both `--strategic` and `--tactical`), error
and ask user to pick one. Remove flags from arguments before using the remainder as
the document path.

##### The `--upstream` contract

Same flag, same meaning, same discipline `/brief`, `/prd`, `/roadmap`,
`/strategy` and `/comp` already carry.

**Parse it, and the token after it, before the positional argument is
classified.** The value is never tested as a document path in the input-detection
table, never treated as a topic, and never used to derive the topic slug. That
last part is what keeps the produced PLAN at `PLAN-<topic>.md` rather than
`PLAN-<roadmap-slug>.md`, and it is why the roadmap cannot simply be handed over
positionally: the positional slot is the input classifier and the slug source at
once, so a roadmap there changes what `/plan` is planning.

**A bare `--upstream` is a rejection**, naming the missing argument, before any
phase runs. A second occurrence is rejected the same way: the field records one
roadmap, and silently keeping the last would hide which one the plan named.

**Validate the value in this order.** The order is not cosmetic -- running the
filesystem checks first would reject every cross-repo roadmap and make the
visibility check, the only one that can say anything about such a value,
unreachable.

1. **Cross-repo discrimination.** An `owner/repo:path` value names a file in
   another repository. It is not a working-tree path: skip canonicalization, the
   directory confinement, and the tracked-by-git check, keep the basename rule on
   its file component, and go straight to check 6.
2. **Canonicalize and bounds-check.** Resolve against the repo root, resolve
   symlinks fully, and reject a canonical path outside the working tree. Unlike
   most path arguments this one ends up in a committed field, so a symlink out of
   the tree or a `../`-shaped value is a rejection rather than a curiosity.
3. **Confine to `<repo-root>/docs/roadmaps/`.** Not any `docs/roadmaps/` path
   segment beneath the root -- a fixture tree has one of its own, and a roadmap
   path laundered out of one is exactly what this refuses.
4. **Enforce the `ROADMAP-` basename**, on the file component for a cross-repo
   value.
5. **Reject a path under `wip/`, and reject an untracked path.** Both are
   record-time checks and both apply here, because `/plan` records. (`/brief`
   drops the tracked-by-git half precisely because it does not.)
6. **Omit rather than record** when this repo is Public and the roadmap lives in
   a private repo. Do not write the entry, do not fail, and tell the author the
   link is being dropped and why. Public documents must not reference private
   ones, and no tooling enforces that for a cross-repo value -- `shirabe
   validate` resolves nothing for one, so a public PLAN naming a private roadmap
   validates clean and always will. This check lives here rather than only in a
   parent skill so a standalone `/plan` runs it too.

**Quote it and pass it after `--` in every command it reaches.** The value flows
into `git ls-files` in the Phase 7 hygiene step and inside `shirabe validate`'s
own `R6` upstream resolution; both pass it after `--` so neither a leading dash
nor a shell metacharacter in a filename can change what runs. Validation is not
the guarantee -- the argument boundary is.

#### 2. Detect Visibility

Read the repo's CLAUDE.md (or CLAUDE.local.md) and look for:
```
## Repo Visibility: Private
```
or
```
## Repo Visibility: Public
```

If not found, infer from repo path:
- `private/` in path -- Private
- `public/` in path -- Public
- Unknown -- default to Private (safer)

Visibility is immutable -- public repos must never accidentally include private
references. Flags can't override it.

After detecting visibility, load the appropriate content governance skill:
- **Private repos:** Read `skills/private-content/SKILL.md`
- **Public repos:** Read `skills/public-content/SKILL.md`

#### 3. Detect Default Scope

If no scope flag was provided, read default from CLAUDE.md:
```
## Default Scope: Strategic
```
or
```
## Default Scope: Tactical
```

If not found, default to Tactical.

#### 4. Determine Effective Scope

```
Effective Scope = Flag Override (if present) OR Default Scope
```

#### 5. Log Effective Context

Output before proceeding:
```
Planning in [Strategic|Tactical] scope with [Private|Public] visibility...
```

### Handoff Validation

Only plan documents with the right status: Accepted designs/PRDs, Active roadmaps.
Phase 1 (`references/phases/phase-1-analysis.md`) has the full validation table
with error messages per status. Direct topics skip status validation.

### Session and Keys

`/plan` keeps its working state as keys in its own koto session,
`plan-<topic>`, following
`${CLAUDE_PLUGIN_ROOT}/references/skill-session-convention.md`. It writes no
file to the staging folder, chained or direct. Topic is derived from the
source document filename: `DESIGN-foo-bar.md` produces topic `foo-bar`,
`ROADMAP-foo-bar.md` produces topic `foo-bar`; a direct topic is its own slug.
Once the flags above have validated and the topic is known, and before the
resume rows below, `/plan` opens the session and records whether it runs
under a parent:

```bash
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" open plan <topic>
"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" adopt plan <topic>
```

`open` attaches to a live `plan-<topic>` (an interrupted run, whose keys the
resume rows read), replaces a finished one (a fresh run), or creates it. Any
non-zero exit from either command stops the run with the script's message:
127 or 69 means koto is missing or too old, and the skill never falls back to
files. `adopt` exiting 3 is the two-parents case below.

| Key | Written at | Holds |
|-----|-----------|-------|
| `work/decisions.md` | Context Resolution, under `--auto` | the autonomous-decision ledger |
| `work/analysis.md` | Phase 1 | source path, input type, scope, `review_rounds` |
| `work/milestones.md` | Phase 2 | the milestone grouping |
| `work/decomposition.md` | Phase 3 | the strategy, execution mode and issue outlines. Phase 5 corrects the outlines' dependencies and records its answers to the review under "Review Answers". Phase 7 adds the edges and outlines a stop there settles |
| `work/issue_<id>_body.md` | Phase 4 | each generated issue body or outline, ingested from a scratch directory. Phase 7 corrects one when it settles an entry the graph can't match |
| `work/manifest.json` | Phase 4 | the issue manifest; each entry's `file` names its body key's last component (`issue_<id>_body.md`). Phase 5 corrects its `dependencies` fields |
| `work/dependencies.md` | Phase 5 | the dependency graph. Phase 7 sets the dependency sections of what it files or writes from it |
| `work/review.md`, `work/review_loopback.md` | Phase 6, by `/review-plan` | the review verdict (proceed or loop-back) |
| `work/added_work.md` | Phase 7 | work the plan has to contain that its cut missed, and the edges and notes settled in Phase 7, one row each. Phase 3 adds rows for review findings and carries out every row. Phase 5 corrects a row whose edge it drops. No loop-back removes it |
| `work/mapping.json` | Phase 7 | internal IDs to GitHub issue numbers, once issues are filed |

Keys are read and written with koto against `plan-<topic>`: `koto context
exists plan-<topic> <key>` tests one (exit 0 present, 1 absent), `koto context
get plan-<topic> <key>` prints it, `koto context add plan-<topic> <key>` stores
the content given on stdin (the whole content: to change part of it, get the
key, edit it, and add it back), `koto context list plan-<topic> --prefix
<prefix>` lists keys, and `koto context remove plan-<topic> <key>` removes one.
Generation agents never write keys: Phase 4 pins each body to a file in a
`skill-session.sh scratch` directory and ingests it, and Phase 7 materializes
the manifest and bodies into a scratch directory (`skill-session.sh get`) for
`create-issue.sh` and `create-issues-batch.sh`, whose interfaces take files.

`/review-plan`, which Phase 6 runs inline, names its files with `/plan`'s
prefix, so it reads and writes this same session: its verdict lands as
`work/review.md` or `work/review_loopback.md` here, and a loop-back removes
`/plan`'s keys back to the loop target.

**Closing.** A direct run closes its session when it finishes:
`"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" close plan-<topic> done`
at Phase 7's end (`abandoned` when the author abandons the plan). Under a
parent `/plan` never closes its own session: the parent closes it at its own
exit (`skill-session.sh close-children`), and the keys stay readable until
then.

### Resume Logic

Resume is based on the keys in `plan-<topic>` (Session and Keys above).

```
dispatch read plan <topic> prints parent=<session>
                                              -> run under that parent; see ${CLAUDE_PLUGIN_ROOT}/references/fixes/sub-agent-dispatch.md,
                                                 then continue down this ladder
if GitHub issues exist for this design        -> Resume at Phase 7 (verify/complete)
if key work/review.md exists                  -> Resume at Phase 7
if keys work/review_loopback.md and work/analysis.md exist
   and R == N + 1                             -> Resume at Phase 6 (a pending loop-back)
if key work/dependencies.md exists            -> Resume at Phase 6
if key work/manifest.json exists              -> Resume at Phase 5
if key work/decomposition.md exists           -> Resume at Phase 4
if key work/milestones.md exists              -> Resume at Phase 3
if key work/analysis.md exists                -> Resume at Phase 2
else                                          -> Start at Phase 1
```

To check for existing GitHub issues:
```bash
gh issue list --search "Design: <design-doc-path>" --json number,title,state
```

Each key row is `koto context exists plan-<topic> <key>`. When resuming, read
the existing key (`koto context get`) to restore context before continuing.

**A pending loop-back comes first.** R is `round` in key
`work/review_loopback.md` and N is `review_rounds` in key `work/analysis.md`, the
numbers Phase 6's Resume Check compares. A loop-back removes keys back to its
target and writes `review_rounds` last, so a run interrupted between the two holds
only the keys before the target. Routed by those keys it would rebuild from the
target phase and reach Phase 6 with the loop-back still pending, and the loop-back
would then remove the rebuilt work. The R == N + 1 row sends it to Phase 6 first,
where the loop-back finishes (it skips keys already removed) and writes the
counter; after that, R <= N and the key rows route the rebuild. With no
`work/analysis.md` the row doesn't apply: a loop-back to Phase 1 removes that key
last, so its removals are done and Phase 1 writes the counter.

**The recorded plan version, on every resume.** Whichever row a resume enters
at, once key `work/analysis.md` exists and this invocation carries
`--plan-version`, run Phase 1's version check for a resume (step 1.0a, "On a
resume") before going on. A different version stops the run. The same version
makes `Plan Version Source: flag` in `work/analysis.md`, so a later step 5a
reads the version as asked for. The rows above never skip this check.

**Running under a parent.** The first row runs
`"${CLAUDE_PLUGIN_ROOT}/scripts/skill-session.sh" dispatch read plan <topic>`
with the topic this run works on (derived from the source document's file
name, as above). A printed `parent=<session>` line means `/plan` runs under that parent (`scope-<topic>` or
`charter-<topic>`), with the parent's upfront decision in the `rationale=` and
`suppress_status_aware_prompt=` lines; what changes under a parent is in
`${CLAUDE_PLUGIN_ROOT}/references/fixes/sub-agent-dispatch.md`.
Four cases are no match. Three print nothing and exit 0, and the run is a
direct one with the rows below unchanged: no parent session, a finished parent
session, and a parent whose `chain/dispatch` key names another child. The
fourth, two parent sessions that both name `/plan`, exits 3: don't pick one
and don't run directly; stop and report both sessions, which the script names
on stderr, so the author can clear the stale key. Any other non-zero exit
stops the run with the script's message (`open` has already checked koto).
`adopt` has recorded the same match as `chain/parent` in `plan-<topic>`, or
removed a `chain/parent` an earlier chained run left.

The first row is not a resume point: the rest of the ladder applies the same
way under a parent, and the dispatch key only changes which steps the run
skips, as the next paragraph says.

**Under `/scope`'s dispatch key** `/plan` still reaches its own verdict (the Phase 6
review) and makes its own status transition (Phase 7's step 7.5), but skips
everything that publishes or routes: it pushes nothing, opens no pull request,
creates no branch, makes no cleanup commit, and asks no routing question, so
step 7.6 closes nothing (`/plan` never closes its own session under a parent;
`/scope` closes `plan-<topic>` at its exit) and step 7.8's upstream-issue
question and its `gh issue edit` are skipped. This is
shape 6, Parent-owned-publishing, in `${CLAUDE_PLUGIN_ROOT}/references/fixes/sub-agent-dispatch.md`,
recorded in `docs/decisions/DECISION-contradiction-child-steps-under-scope-2026-09-28.md`.
Under `--auto` it takes the recommended verdict, a choice cheap to undo since
nothing is published (`${CLAUDE_PLUGIN_ROOT}/references/question-procedure.md`,
"Cheap or costly"), and names it in its output.

### Workflow Phases

Under plan version `v2` (resolved in Phase 1), Phase 3 cuts the work into
steps, Phase 4 details steps 1 and 2 and writes the rest as one-line outlines,
and Phase 7 writes a `plan/v2` PLAN (`schema: plan/v2`, `step_count`,
`## Steps`, `tracking_level: none`) and files nothing, in `single-pr` and
`multi-pr` alike. The list below is the `v1` behaviour.

What Phases 4 and 7 produce depends on the execution mode:

- **single-pr**: Phase 4 agents produce structured outlines (not full issue bodies).
  Phase 7 writes them into the PLAN doc's Issue Outlines section. No GitHub issues or
  milestone created. The PLAN is authored at Active.
- **multi-pr**: Phase 4 agents produce full issue body files. At a filing tracking
  level, Phase 7 creates the GitHub issues (and milestone) behind the filing approval
  and populates the Implementation Issues table; at `none`, including an `--auto`
  run whose CLAUDE.md declares no filing level, it writes outlines and files
  nothing. PLAN status set to Active.
- **coordinated**: at tracking level `none` (its default) Phase 4 agents produce
  structured outlines and Phase 7 writes them, each with `**Repo**:` and
  `**Group**:`, into Issue Outlines with nothing filed. At `issues` or
  `issues-and-milestone` agents produce full issue bodies and Phase 7 files them
  behind the filing approval.

### Phase Execution

Execute phases sequentially by reading the corresponding phase file. Use the effective
scope from Context Resolution throughout.

1. **Analysis**: Resolve the plan version, then understand source document scope and components/features
   - Read: `references/phases/phase-1-analysis.md`
   - Artifact: key `work/analysis.md`

2. **Milestone**: Derive milestone from source document
   - Read: `references/phases/phase-2-milestone.md`
   - Artifact: key `work/milestones.md`

3. **Decomposition**: Break into atomic issues, then value confirmation (3.5a) + execution mode selection (3.6)
   - Read: `references/phases/phase-3-decomposition.md`
   - Artifact: key `work/decomposition.md` (includes value-guard result and execution mode decision)

4. **Generation**: Generate rich issue bodies via parallel agents
   - Read: `references/phases/phase-4-agent-generation.md`
   - Artifact: keys `work/issue_<id>_body.md` + `work/manifest.json`

5. **Dependencies**: Map issue dependencies and sequencing
   - Read: `references/phases/phase-5-dependencies.md`
   - Artifact: key `work/dependencies.md`

6. **Review**: AI validates completeness, sequencing, and complexity assignments
   - Read: `references/phases/phase-6-review.md`
   - Artifact: key `work/review.md` (or `work/review_loopback.md`)

7. **Creation**: Create PLAN doc and optional GitHub artifacts
   - Read: `references/phases/phase-7-creation.md`
   - Artifact: `docs/plans/PLAN-<topic>.md`
   - multi-pr: GitHub milestone + issues behind the filing approval; outlines at `none`
   - single-pr: PLAN doc with Issue Outlines, no GitHub artifacts unless a stated
     filing level is approved
   - coordinated: PLAN doc with Repo/Group-tagged outlines at `none`; issues with
     Repo/Group rows, behind a filing approval, only at `issues` levels

### Critical Requirements

- **Atomic Issues**: each issue should be independent and completable in one session
- **Topic Scoping**: all working state is keys in `plan-<topic>`, never files in the staging folder

### Output

Final artifacts depend on execution mode:

**multi-pr mode (design/prd/topic input):**
- `docs/plans/PLAN-<topic>.md` with status Active
- At a filing level, after the filing approval: a GitHub milestone (1:1 with the
  plan, at `issues-and-milestone`) and GitHub issues with complexity labels,
  acceptance criteria, and milestone assignment
- At `none`: Issue Outlines instead, and nothing filed
- Source design doc status updated to "Planned"

**single-pr mode:**
- `docs/plans/PLAN-<topic>.md` with status Active
- Issue Outlines section populated with structured outlines (goal, AC, dependencies)
- No GitHub issues or milestone created, unless a stated `issues` or
  `issues-and-milestone` level is approved at the filing approval
- Source design doc status updated to "Planned"
- Not available for roadmap input (roadmap mode is always multi-pr)

**plan/v2 (step plan), single-pr or multi-pr:**
- `docs/plans/PLAN-<topic>.md` with status Active, `schema: plan/v2`,
  `step_count`, and `tracking_level: none`
- A `## Steps` section: steps 1 and 2 detailed, later steps one-line outlines
- No GitHub issues or milestone, whatever CLAUDE.md's `## Tracking Level:` says
  (the run says it wrote `none`)
- Source design doc status updated to "Planned"

**coordinated mode, tracking level `none` (the default):**
- `docs/plans/PLAN-<topic>.md` with status Active, `execution_mode: coordinated`,
  `split_mode_source`, and `tracking_level: none`
- Issue Outlines, each with `**Repo**:` and `**Group**:`, plus any `### Gate:`
  blocks and a Dependency Graph
- No GitHub issues or milestone created
- Source design doc status updated to "Planned"

**coordinated mode, tracking level `issues` or `issues-and-milestone`:**
- `docs/plans/PLAN-<topic>.md` with status Active and the resolved `tracking_level`
- GitHub issues (and, at `issues-and-milestone`, a milestone), filed only after
  the filing approval
- An Implementation Issues table with a `_Repo: ... | Group: ..._` row under each
  issue and any `_Gate:` rows
- Source design doc status updated to "Planned"

---

## Team Shape

`/plan` spawns agents in one phase of its own. At Phase 4 it starts one
issue-body agent per outline Phase 3 emitted, all in a single message, and
validates what each returns. Those agents spawn nothing: each writes one
issue body and never calls koto.

Phase 6 runs `/review-plan` through the Skill tool, in your own context,
so it is a sub-skill rather than an agent `/plan` spawns. Any validator
agents `/review-plan` starts are its own, described in its SKILL.md, and
they spawn nothing either. The nesting rule behind both is in
[`parent-skill-pattern.md`](${CLAUDE_PLUGIN_ROOT}/references/parent-skill-pattern.md)
(`team_primitive`).

## Reference Files

| File | When to load |
|------|-------------|
| `references/templates/agent-prompt.md` | Phase 4 agent spawning (design/prd) |
| `references/templates/agent-prompt-planning.md` | Phase 4 agent spawning (roadmap) |
| `references/templates/ac-critical.md` | Phase 4 critical complexity |
| `references/templates/ac-simple.md` | Phase 4 simple complexity |
| `references/templates/ac-testable.md` | Phase 4 testable complexity |
| `references/templates/walking-skeleton-issue.md` | Phase 4 walking skeleton |
| `references/templates/step.md` | Phases 3, 4 and 7 under plan version `v2` |
| `references/quality/plan-doc-structure.md` | Phase 7 PLAN doc construction |
| `references/quality/plan-doc-examples.md` | Phase 7 (if examples needed) |
| `references/quality/consumer-validation-rules.md` | When implementing a consuming skill that must validate PLAN artifacts |
| `${CLAUDE_SKILL_DIR}/scripts/resolve-plan-version.sh` | Phase 1 step 1.0a (plan version) |
| `${CLAUDE_SKILL_DIR}/scripts/resolve-split-mode.sh` | Phase 3 step 5a (split mode) |
| `${CLAUDE_SKILL_DIR}/scripts/build-dependency-graph.sh` | Phase 5 |
| `${CLAUDE_SKILL_DIR}/scripts/create-issues-batch.sh` | Phase 7 multi-pr and coordinated filing (**stable sub-operation** via `${CLAUDE_PLUGIN_ROOT}/skills/plan/scripts/create-issues-batch.sh`) |
| `${CLAUDE_SKILL_DIR}/scripts/create-issue.sh` | Phase 7 multi-pr (**stable sub-operation** via `${CLAUDE_PLUGIN_ROOT}/skills/plan/scripts/create-issue.sh`) |
| `${CLAUDE_SKILL_DIR}/scripts/plan-to-tasks.sh` | When emitting koto task-entry JSON from a PLAN doc (**stable sub-operation** via `${CLAUDE_PLUGIN_ROOT}/skills/plan/scripts/plan-to-tasks.sh`) |
| `${CLAUDE_SKILL_DIR}/scripts/render-template.sh` | Phase 4 |
| `${CLAUDE_SKILL_DIR}/scripts/apply-complexity-label.sh` | Phase 7 multi-pr |
