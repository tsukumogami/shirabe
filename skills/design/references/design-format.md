# DESIGN Format Reference

Structure, lifecycle, validation rules, and quality guidance for
DESIGN documents. DESIGNs capture HOW a feature is built -- the
technical approach, trade-offs, and architecture -- between the
upstream PRD (WHAT) and the downstream PLAN (which atomic issues).

## Table of Contents

- [Frontmatter](#frontmatter)
- [Required Sections](#required-sections)
- [Context-Aware Sections](#context-aware-sections)
- [Implementation Issues Ownership](#implementation-issues-ownership)
- [Content Boundaries](#content-boundaries)
- [Lifecycle](#lifecycle)
- [Validation Rules](#validation-rules)
- [Quality Guidance](#quality-guidance)

## Frontmatter

Every DESIGN document begins with YAML frontmatter:

```yaml
---
schema: design/v1
status: Proposed
problem: |
  1 paragraph: what technical problem this solves.
decision: |
  1 paragraph: what approach was chosen and key properties.
rationale: |
  1 paragraph: why this approach over alternatives.
upstream: docs/prds/PRD-<name>.md           # optional
spawned_from:                               # optional
  issue: <number>
  repo: <owner/repo>
  parent_design: <relative-path>
motivating_context: |                       # optional
  Why this design exists -- the situation or signal that
  triggered the work. Distinct from `problem` (which states the
  technical gap) and from `rationale` (which justifies the chosen
  approach against alternatives).
user_visible_surface: true                  # optional, boolean
decision_provenance: inline-resolved        # optional
---
```

That is the finished shape, from `Proposed` on. **While drafting**, a
design reads `status: Draft` and holds only the fields it has settled:

```yaml
---
schema: design/v1
status: Draft
problem: |
  1 paragraph: what technical problem this solves.
upstream: docs/prds/PRD-<name>.md           # optional
---
```

`/design` writes this shape at Phase 0 and keeps it through step 6.4.
Step 6.5 adds `decision` and `rationale` and moves the design to
`Proposed`.

Required fields: `schema`, `status` and `problem` at `Draft`; from
`Proposed` on, `schema`, `status`, `problem`, `decision` and
`rationale`. Optional: `upstream`, `spawned_from`,
`motivating_context`, `user_visible_surface`, `decision_provenance`.

- **schema** -- `design/v1`. Pins the artifact-type contract. A design
  without `schema: design/v1` as its first key is skipped by every
  structural check (see "The declared schema" in
  `${CLAUDE_PLUGIN_ROOT}/references/pipeline-model.md`).
- **status** -- lifecycle state (`Draft`, `Proposed`, `Accepted`,
  `Planned`, `Current`, `Superseded`).
- **problem** -- the technical problem the design addresses, as 1
  paragraph using a YAML literal block scalar (`|`). The Context
  and Problem Statement body section elaborates the same content.
- **decision** -- the chosen approach and its key properties, as 1
  paragraph using `|`. Mirrors the Decision Outcome section.
- **rationale** -- why the chosen approach beats the alternatives,
  as 1 paragraph using `|`. Mirrors the Considered Options
  rejection logic.
- **upstream** -- path to the upstream PRD (or other parent
  artifact), repo-relative or cross-repo (`owner/repo:path`). Omit
  when no single upstream document exists, when the upstream is a
  private artifact a public DESIGN cannot name, or when Phase 0's
  cross-repo resolution returns "omit." See
  `${CLAUDE_PLUGIN_ROOT}/references/cross-repo-references.md`.
- **spawned_from** -- for a child design created from a
  needs-design issue: an object naming the source `issue` number,
  its `repo` (`owner/repo`), and the `parent_design` path. Triggers
  parent-doc update behavior at Phase 6.8.
- **motivating_context** -- 1 paragraph using `|`, naming the situation or
  signal that triggered the design. Optional; reach for it when the
  problem statement alone does not convey why the design exists
  *now*.
- **user_visible_surface** -- boolean, optional. `true` when this
  design introduces or changes CLI surface or behavior a user reads
  about in a guide (a `docs/guides/*` entry). `/design`'s authoring
  phase sets it; the downstream `/plan` reads it as the
  authoritative signal for its docs-coverage emit step (Phase 3
  decomposition). A design that omits the field defaults to
  "unknown" -- `/plan` then falls back to scanning the design body
  for a `docs/guides/*` reference. Set it `false` for designs that
  add no user-facing surface (internal refactors, infra) so the
  fallback scan is not consulted.
- **decision_provenance** -- `inline-resolved`, set when `/design`
  ran under a parent skill and resolved at least one standard-tier
  Phase 2 question inline instead of delegating it to `/decision`
  (critical-tier questions always go to `/decision`). Omit it when
  every question went to `/decision`. Each question's own provenance
  is the first line of its Considered Options entry.

A design's frontmatter keys appear in this order: `schema`, `status`,
`problem`, `decision`, `rationale`, `upstream`, `spawned_from`,
`motivating_context`, `user_visible_surface`, `decision_provenance`; a key
not in that list may sit anywhere and is ignored. Whichever of `problem`,
`decision`, `rationale` and `motivating_context` are present are each
written as a YAML literal block scalar, `key: |` (`|-` and `|+` count
too), never as a value on the key's own line or a folded `>` block; a key
written otherwise is an FC24 notice at its line. `shirabe validate` reports
the first key out of place as FC24, a notice that changes no exit status.

With `decision_provenance` set, each `###` heading between `## Considered
Options` and the next `##` heading (headings inside code blocks aside) has a
first non-blank line that, after leading spaces, starts with `Resolved
inline.` or `Delegated to /decision.`, matched case-sensitively with no
markup stripped. An entry with no body fails. `shirabe validate` reports
each failing entry at its heading as FC25, a notice that changes no exit
status.

**Two written shapes are supported for `upstream:`.** A scalar -- the
path on the key's own line -- and a sequence, written either as `- `
entries on the following lines or inline as `[<path>, <path>]`. Every
entry of a sequence is read, in written order, and a single-entry
sequence is still a sequence. Reach for the sequence when the document
genuinely has more than one parent; the scalar otherwise. Nothing else
is supported: a scalar is never split, so two paths on one line read as
one entry that resolves to nothing.

Frontmatter status must match the body `## Status` first line --
the validator's FC03 check compares the two case-insensitively
and the body's first non-blank line under `## Status` must be the
bare status word alone, prose pushed to a paragraph after a blank
line.

## Required Sections

Every DESIGN has these nine sections in order:

1. **Status** -- current lifecycle state. The first non-blank line
   is the bare status word alone; explanatory prose follows after a
   blank line.
2. **Context and Problem Statement** -- the technical landscape and
   the gap the design closes. Elaborates the frontmatter `problem`
   field.
3. **Decision Drivers** -- the constraints, requirements, and forces
   that shape the design space. Often numbered (D1, D2, ...) for
   cross-referencing.
4. **Considered Options** -- the alternatives evaluated. Each
   alternative is described with enough depth that a reader can
   understand what it proposed and why it was rejected. Rejected
   alternatives must NOT read as strawmen.
5. **Decision Outcome** -- the chosen approach. Mirrors the
   frontmatter `decision` field but with full prose elaboration.
6. **Solution Architecture** -- the technical structure: components,
   interfaces, data flow, key types. Diagrams welcome.
7. **Implementation Approach** -- the phased rollout plan. Names
   batches, sequencing, and the rationale for the chosen
   decomposition.
8. **Security Considerations** -- attack vectors considered,
   mitigations applied, residual risks accepted. "Not applicable"
   is a valid section content but must be justified.
9. **Consequences** -- positive consequences, negative consequences,
   and mitigations. Forces the design to be honest about its
   trade-offs.

### Section length budgets

Each required section has a word budget. The budgets were set against the
141 designs under `docs/designs/`, each near the length nine in ten of them
stay under, so a healthy design rarely goes past one:

| Section | Budget (words) | Median in the corpus |
|---------|----------------|----------------------|
| Status | 100 | 1 |
| Context and Problem Statement | 800 | 394 |
| Decision Drivers | 400 | 194 |
| Considered Options | 4500 | 1881 |
| Decision Outcome | 800 | 233 |
| Solution Architecture | 2500 | 811 |
| Implementation Approach | 900 | 299 |
| Security Considerations | 1200 | 577 |
| Consequences | 600 | 314 |

Status is a status word and at most a short paragraph, so its budget is
small. A section's words are counted from the line after its `## ` heading
to the next `## ` heading, or the end of the document, skipping code
blocks (fenced or indented), table rows and HTML comments; a `## ` line
inside a code block neither starts nor ends a section. Words are split on
whitespace. A section whose prose runs more than 50% over its budget gets
an FC26 notice from `shirabe validate` naming the section, at its heading;
one exactly half again over passes. The notice never changes the exit status.

### The stub marker

A Draft design carries all nine sections from its first commit. A
section the run hasn't reached yet holds this one line as its whole
body, and nothing else:

```text
Not written yet: a later /design phase replaces this line.
```

This is the only definition of the marker. Every other copy (the
Phase 0 skeletons, `/design`'s resume rows, the Phase 0 probe) is
checked against it by `skills/design/scripts/draft-skeleton_test.sh`.

- A section whose whole body is the marker counts as absent for every
  resume row and section check that reads sections. The marker
  anywhere else (pasted into a written section, say) means nothing.
- The phase that writes a section replaces the marker line; it never
  writes below it.
- `shirabe validate` reads a stubbed section as present, so FC04 and
  the document checks pass on it. Step 6.4 greps for the marker, and a
  design reaches 6.5 only once no section holds it.

## Context-Aware Sections

Some sections are conditionally required based on the design's
context. The validator does not enforce these; the Phase 6
architecture reviewer judges them, as its sixth question.

| Section | When required |
|---------|---------------|
| Market Context | When the design's decision space hinges on external products or industry conventions the reader needs to evaluate the choice. Public DESIGNs include this section sparingly (no competitive analysis -- COMP is the right artifact for that). |
| Required Tactical Designs | When this is a strategic-altitude DESIGN that decomposes into multiple tactical-altitude DESIGNs. Names the child DESIGNs and their scopes. |
| Upstream Design Reference | When the design lands as a child of a parent DESIGN (`spawned_from:` set in frontmatter). Names the parent and the slice this child operationalizes. |

The reviewer decides whether the design's context calls for a
section, and records one that is called for and missing as a FAIL on
the whole document. No validator check reports it.

## Implementation Issues Ownership

The Implementation Issues table is NOT owned by the DESIGN. It is
owned by the downstream PLAN, which writes it in its Phase 7 when the
PLAN files issues (a multi-pr PLAN, or a coordinated one at a filing
tracking level). A single-pr PLAN, and any PLAN at tracking level
`none`, carries Issue Outlines instead and has no table.

A DESIGN may reference the PLAN's table by anchor (`see
docs/plans/PLAN-<name>.md#implementation-issues`) or by file path,
but the DESIGN itself does not carry the table. The table's shape
contract lives in `skills/plan/references/plan-format.md`.

This separation is load-bearing: a DESIGN can land before a PLAN
exists, and the PLAN's table can change without forcing a DESIGN
revision. The DESIGN holds the architecture; the PLAN holds the
issue-level decomposition.

## Content Boundaries

A DESIGN does NOT contain:

- **Requirements articulation** -- belongs in the upstream PRD. The
  DESIGN cites requirements (R1, R2, ...) but does not introduce
  new ones.
- **Atomic issue decomposition** -- belongs in the downstream PLAN.
  The DESIGN names batches or phases; the PLAN names the issues
  within each.
- **Strategic justification** -- belongs in the VISION/STRATEGY.
  The DESIGN takes the strategic frame as given.
- **Competitive analysis as an artifact** -- belongs in a COMP
  (private only). A DESIGN may *cite* competitive findings briefly
  in Market Context, but the analysis itself lives in a COMP doc.

If a DESIGN draft starts introducing new requirements or atomic
implementation tasks, extract that content into the upstream PRD
or downstream PLAN and cite it.

## R25 wip-hygiene carve-out (inline clarification)

The wip-hygiene rule (`references/wip-hygiene.md`) forbids `wip/`
paths in committed prose. A DESIGN's references section, frontmatter
`upstream:`, and Implementation Approach must not point at `wip/...`
paths.

The single carve-out, per R25: a DESIGN that documents the
wip-hygiene rule itself, or quotes the rule in prose form, may name
`wip/` as a string in that prose. The validator and the Phase 6
reviewer distinguish path-shaped references (`see wip/foo.md`)
from rule-statement prose (`wip/ artifacts are tolerated on the
branch but...`). Path-shaped references fire; rule-statement prose
is acceptable.

The carve-out exists because the workspace-wide wip-hygiene rule
itself must be documentable somewhere, and the documentation
necessarily uses the literal string `wip/`. The Phase 6 reviewer's
grep step (`git grep -nE 'wip/' -- docs/designs/...`) catches
path-shaped references; the reviewer confirms each match is
rule-statement prose.

## Lifecycle

### States

| State | Meaning |
|-------|---------|
| Draft | Drafting is under way and the design isn't reviewable yet. Sections the run hasn't reached hold the stub marker; `decision` and `rationale` aren't written. |
| Proposed | Step 6.5 ran: every reviewer passed it and `decision` and `rationale` are written. Awaiting approval. |
| Accepted | Every reviewer passed it and the author approved it. Ready for PLAN authoring. |
| Planned | A PLAN has been authored against this DESIGN. |
| Current | The PLAN has shipped. The DESIGN documents the current architecture. |
| Superseded | Replaced by a successor DESIGN. The frontmatter names the successor. |

### Transitions

All transitions are executed by `shirabe transition`. Most
transitions hold the DESIGN in `docs/designs/`; the `Planned ->
Current` transition moves the file to `docs/designs/current/`, and
`any -> Superseded` moves it to `docs/designs/archive/`.

| Transition | Preconditions | Directory Movement |
|-----------|---------------|-------------------|
| Draft -> Proposed | Step 6.5 of `/design`: each reviewer's last verdict is a pass on the text as it stands (step 6.4a), `decision` and `rationale` are written, and no section holds the stub marker | None |
| Proposed -> Draft | A loop-back at 6.2, 6.4a or 6.7, or a resume that finds a `Proposed` written before the review ran. `shirabe transition` refuses `Draft` from any status other than `Proposed` | None |
| Proposed -> Accepted | Each reviewer's last verdict is a pass on the text as it stands, and the author approved (under `--auto`, the recommended verdict). `/design` makes this transition only through `skills/design/scripts/accept-design.sh accept`, which reads the recorded verdicts and refuses otherwise | None |
| Accepted -> Planned | A PLAN names this DESIGN as `upstream:` | None |
| Planned -> Current | The PLAN has shipped (all issues done) | Move to `docs/designs/current/` |
| any -> Superseded | A successor DESIGN names this one as `superseded_by:` | Move to `docs/designs/archive/` |

A reviewer who failed the design reads the fix and has to pass it; the other
reviewer doesn't read again. Text changed after the last pass is read by one
reviewer. A reviewer whose verdict is missing, can't be read or leaves
out a question of its prompt reviews the design again alone. Both do
when the fix changes the approach, when neither verdict can be used
(each would review it alone anyway), or when the text they read isn't on
record. Step 6.4a of `references/phases/phase-6-final-review.md` has the
procedure.

The directory move on `Planned -> Current` is load-bearing: it
distinguishes designs that documented historical decisions from
designs that document the current architecture. A reader scanning
`docs/designs/current/` sees only currently-applicable designs.

## Validation Rules

`shirabe validate` recognizes `DESIGN-*.md` files by longest-prefix
match and runs FC01-FC04 plus the Phase 6 jury's discretionary
checks. The `design/v1` FormatSpec declares:

- **Required fields:** `status` and `problem` at `Draft`; `status`,
  `problem`, `decision` and `rationale` at any other status.
- **Valid statuses:** `Draft`, `Proposed`, `Accepted`, `Planned`,
  `Current`, `Superseded`.
- **Required sections:** Status, Context and Problem Statement,
  Decision Drivers, Considered Options, Decision Outcome, Solution
  Architecture, Implementation Approach, Security Considerations,
  Consequences.
- **Issues table columns:** (none -- DESIGN does not carry an
  Implementation Issues table; the downstream PLAN owns that).

The validator-side contracts:

- **FC01** -- required fields present, for the document's status.
- **FC02** -- status is in the valid enum.
- **FC03** -- frontmatter status matches body `## Status` first
  line.
- **FC04** -- all nine required sections present.
- **FC15** -- the required sections appear in the canonical order above.
- **FC24** (notice) -- the frontmatter keys appear in the order
  [Frontmatter](#frontmatter) gives, and `problem`, `decision`,
  `rationale` and `motivating_context`, when present, are each a literal
  block scalar (`key: |`). One notice at the first key out of place, and
  one at each summary key written another way.
- **FC25** (notice) -- with `decision_provenance` set, each Considered
  Options entry opens with its provenance, as
  [Frontmatter](#frontmatter) describes.
- **FC26** (notice) -- no required section runs more than 50% over its
  word budget in [Section length budgets](#section-length-budgets). One
  notice per section, at its heading.
- **L11** -- the design is still at `Draft`. Reported by the lifecycle
  modes (`--lifecycle`, `--lifecycle-chain`), not by a plain
  `shirabe validate`: a notice while the pull request is a draft, an
  error once it is ready, by which point the design must be `Proposed`.

Phase 6 jury reviewers add discretionary rubric coverage:

- **Architecture reviewer** -- architecture clarity, missing
  components, sequencing, simpler alternatives, contradictions
  between passages, and section altitude: whether each section holds
  the content this reference prescribes, with the context-aware
  sections it calls for present.
- **Security reviewer** -- attack vectors, mitigations, residual
  risk.

No reviewer checks the document's shape. Section presence and order
belong to FC04 and FC15, frontmatter key order and the summary keys'
block shape to FC24, and section length to FC26.

## Quality Guidance

### Context and Problem Statement

- States a technical problem, not a smuggled solution. "The
  validator silently skips files with unknown schemas" is a
  problem; "we should add a SCHEMA-MISSING notice" is a solution.
- Stands alone. A reader landing on the DESIGN cold should grasp
  what's broken without reading the upstream PRD.
- Standing alone is scoped to **this section**. It is not licence
  to re-narrate the rest of the upstream. State the problem in
  full here, then cite everything the upstream already says --
  requirements by their numbers, goals and exclusions by
  reference -- rather than restating it. A DESIGN that opens by
  citing its PRD's requirement numbers loses nothing; one that
  re-narrates the PRD in full costs its reader a second read of
  a document they can open. Both shapes exist in this repo and
  both passed review, because until now no rule distinguished
  them.

### Decision Drivers

- Numbered (D1, D2, ...) for cross-referencing. The Considered
  Options section will reference drivers to explain why
  alternatives were rejected.
- Each driver is a real force constraining the design space, not a
  generic best-practice phrase. "Must preserve FC03 backward
  compatibility for v0.6 binaries" is a driver; "should be
  maintainable" is filler.

### Considered Options

- Each rejected alternative has genuine depth. A reader of just the
  rejection should understand what the alternative proposed and why
  it was rejected -- the rejection cites real weaknesses traced to
  the Decision Drivers, not surface-level dismissals.
- The chosen option is named in this section too (briefly), with
  the full elaboration in Decision Outcome.
- Under a parent skill, each question's entry opens with its
  provenance: `Resolved inline.` or `Delegated to /decision.`

### Decision Outcome

- Mirrors the frontmatter `decision` field. Divergence between the
  prose Decision Outcome and the YAML field signals one is stale.
- Names the key properties of the chosen approach in enough detail
  that a downstream PLAN author can decompose without re-reading
  Considered Options.

### Solution Architecture

- Concrete enough that a reader can sketch the implementation. Names
  the components, the interfaces, the data flow.
- Diagrams are welcome but not required. Prose can carry the
  architecture if it is precise.

### Implementation Approach

- Names the batches or phases of the rollout. Decomposition
  rationale (horizontal/vertical/walking skeleton) goes here.
- Sequencing is explicit. "Batch 1 unlocks Batch 2 because X" is
  better than "ship in order."

### Security Considerations

- Names the attack vectors considered. "Not applicable" is valid
  but must be justified (e.g., "the validator runs only on local
  files in CI; there is no remote attack surface").
- Mitigations cite real defenses, not generic boilerplate.

### Consequences

- Positive consequences are specific and concrete.
- Negative consequences are honest. A DESIGN with no negative
  consequences is hiding them.
- Mitigations are paired with each negative consequence.

### Common Pitfalls

- **Prose on the `## Status` first line.** Most common FC03
  failure. The first non-blank line under `## Status` must be the
  bare status word alone.
- **Strawman alternatives.** Rejected options described in two
  sentences with "this doesn't work because we don't want it"
  rejection logic. The Phase 6 strawman check catches this.
- **Drifting into PRD altitude.** A DESIGN that introduces new
  requirements has climbed up; extract those into the upstream PRD.
- **Carrying the Implementation Issues table.** The table lives in
  the downstream PLAN. A DESIGN holding the table fights the
  validator's table-ownership contract.
- **Path-shaped wip/ references.** The wip-hygiene rule forbids
  `wip/` paths in committed prose. Rule-statement prose is OK; path
  references are not (R25 carve-out clarification above).

## Contribution to the Chain

Every artifact type contributes one thing to the tactical chain, and a
document that absorbs an ancestor carries that ancestor's contribution
forward as a single section. This type's contribution is **HOW — the technical approach, the alternatives weighed, and why this one**.

A survivor that absorbed a DESIGN carries it as `## Absorbed Design`,
placed immediately after `## Status` and before the survivor's own first
other required section. Where a survivor carries more than one, they
appear in chain order. `shirabe validate` requires the sections a
document's `absorbed:` frontmatter implies (FC18), so this is enforced
rather than conventional.

**The contribution section has a two-sided adequacy test.** It is not
satisfied by presence:

- **Too long** if it reads as a rewrite of the absorbed document. The
  point of folding is compression; a section that reproduces the
  original has moved the document rather than distilled it.
- **Too thin** if a reader cannot follow *this* document's own argument
  without going and reading the absorbed one — which they cannot,
  because it is gone.

The second clause is the load-bearing one. It is phrased against the
survivor's own content rather than against an abstract standard of
sufficiency, so a one-line restatement of the topic fails it the moment
a later section leans on something the contribution never established.

What the machine can check is presence, ordering, and adjacency. Whether
the section actually carries the ancestor's contribution is a judgment,
made by the agent performing the fold against both documents while both
still exist.

A DESIGN can itself carry `## Absorbed Brief` and `## Absorbed PRD`, in that order.

**The absorbed case is an exception to the rule above.** A contribution
section carried under `absorbed:` restates material from a document that
no longer exists, which is the whole reason it is there. The
citation-not-duplication rule governs what this document says about
documents that are still on disk to be cited; it does not reach a
section whose subject was deleted by the fold that created it.
