---
schema: design/v1
status: Draft
problem: |
  The per-file run of `shirabe validate` decides its exit code from the findings
  it keeps, so a `--check` subset that drops the SCHEMA skip, an empty argument
  list, and a missing non-Markdown path all fall through to a clean exit, and a
  missing file shares exit 1 with a bad flag. The lifecycle check roots chains
  only at a PLAN, so deleting the PLAN removes every obligation on a Planned
  DESIGN, and FC07 passes a roadmap whose diagram has no issue-keyed node. The
  fix has to change how the run accounts for its inputs, not only what it prints.
upstream: docs/prds/PRD-shirabe-validate-checked-only.md
---

# DESIGN: shirabe-validate-checked-only

## Status

Draft

## Context and Problem Statement

`shirabe validate` has five modes, and this design touches two of them: the
per-file run (positional paths) and the whole-tree lifecycle run
(`--lifecycle <root>`). It also touches one structural check, FC07, and this
repository's reusable `validate-docs.yml` workflow.

**How the per-file run decides its outcome today.** `run_validate` in
`crates/shirabe/src/main.rs` folds a `ValidateOutcome` (`Clean` 0, `ToolError`
1, `Violations` 2, `Io` 3, `Incomplete` 4) across every path. The outcome is
derived from the findings the run keeps, and four paths through the loop decide
it without any finding saying what happened:

- An empty argument list returns `Clean` before the loop starts.
- A path with no artifact prefix and no `.md` extension is skipped with
  `continue` before anything checks that it exists.
- A read failure or unparseable frontmatter on an artifact file both push an
  `IO` finding and merge `ToolError`, so "the file isn't there" and "the flag is
  wrong" share exit 1. A directory argument does the same. `Io` (3) is declared
  but never emitted.
- The `--check` filter runs before the SCHEMA-skip branch, so a subset that
  doesn't name SCHEMA drops the only finding that marks the input as unchecked,
  and the run exits 0 on a document nothing examined.

The JSON envelope already carries a `skipped` array, built by `skipped_inputs`
in `report.rs` from the SCHEMA findings, so a fix that keeps the SCHEMA finding
also fixes that array. There is no record of how many inputs the run was given
or what happened to each, and nothing lists the checks a subset left out.

**The lifecycle gap.** `discover_chains` in
`crates/shirabe-validate/src/lifecycle.rs` builds a chain only from a PLAN or
ROADMAP that's present, walking `upstream:` from there. Every L-code is
evaluated inside a chain. Once a finalising pull request deletes the PLAN, a
DESIGN at Planned and its PRD at In Progress belong to no chain, and the orphan
rule (`check_orphan`, recorded in
`docs/decisions/DECISION-orphan-doc-passing-state-rule-2026-06-06.md`) treats a
document with no chain as passing. Planned is the status `/plan` sets when it
writes a PLAN from the design, so a Planned DESIGN with no PLAN naming it is a
contradiction the tree states about itself.

**The FC07 gap.** `class_vs_status_pass` in `checks.rs` compares a diagram
node's status class with the issues-table row for that node, and only examines
nodes whose id matches `^I[0-9]+$`. A roadmap whose features have no issues yet
names its nodes after features (`F1`, `F2`), so FC07 examines nothing and emits
nothing, which renders as "All checks passed." FC09 already emits a notice when
it doesn't apply, and that is the voice to copy.

**The workflow gap.** `validate-docs.yml` runs the validator on the changed
documents and treats any non-zero exit as a failed step. The only explanation
of an exit 4 is a notice-level annotation.

The requirements this design answers, stated in full:

- A routed input whose `schema:` is missing or unrecognised makes the run exit 4
  and appears in the envelope's `skipped` list, whatever `--check` selects (R1).
- A `--check` run never refuses; its human output has a line starting
  `Not run (not selected):` naming the applicable checks it left out, and its
  JSON envelope has a `checks_not_run` array of them. Annotation output doesn't
  list them (R2).
- The JSON envelope has an `inputs` object with integer fields `given`,
  `validated`, `not_applicable`, `not_checked` and `unreadable`, and the human
  output has one line with the same counts (R3).
- A path that doesn't exist, can't be opened, or is a directory gets an error
  finding naming it and exits 3, whatever its extension; a path that exists and
  isn't a document is counted as not applicable (R4).
- No file arguments prints `no files given: nothing was checked` (stderr in
  annotation and human formats, the envelope's `message` in JSON, with
  `inputs.given` 0) and exits 4 (R5).
- The per-file exit codes are 0 clean, 1 the command couldn't run, 2
  violations, 3 an input couldn't be read, 4 not checked, and the most severe
  wins in the order 3, 1, 2, 4, 0. The lifecycle, merge-gate and PR-body modes
  keep their codes (R6).
- The lifecycle check reports a DESIGN at Planned that no PLAN under the same
  root names in its `upstream:`, with a message containing `no PLAN` and the
  implied path `docs/plans/PLAN-<name>.md`; an error in ready posture and a
  notice in draft; nothing for pre-plan states (R7).
- FC07 emits one notice per file containing `examined 0` and `issue-keyed` when
  the diagram has status-class assignments and FC07 examined none, in a full
  run and under `--check FC07`; nothing when it examined one or there are no
  assignments (R8).
- The reusable workflow annotates exit 2 as `Document violations`, exit 3 as
  `Unreadable input` and exit 4 as `Document not checked`, fails the step for
  each, does it in logic a test can drive outside GitHub Actions, and still
  skips the validator when no document changed (R9).
- The CLI contract guide and the lifecycle workflow's comments state the new
  behaviour and no more (R10, R11).
- Annotation bytes for existing inputs don't change apart from the new findings
  and messages, every behaviour has a binary-level test, and in-repo callers
  keep working (R12, R13, R15).

## Decision Drivers

- **Annotation bytes are a contract.** CI callers parse annotation lines, and
  the guide promises they're stable. New information goes into JSON, human
  output and stderr, or arrives as new findings, never as a change to an
  existing line.
- **One source for the outcome.** The exit code, the `summary.outcome` label,
  the `skipped` array and the new `inputs` counts must not be able to disagree,
  so they should come from one per-input record rather than from separate
  re-derivations.
- **Selection must not hide a skip.** Whatever `--check` does to reporting, the
  facts "this input was read" and "this input was checked" are decided before
  the filter.
- **The orphan rule stays.** The lifecycle change adds one finding keyed on a
  status that asserts a PLAN exists, and leaves the orphan tolerance and every
  existing L-code alone.
- **Small surface.** The change stays inside `main.rs`, `report.rs`,
  `validate.rs`, `lifecycle.rs`, `checks.rs`, one workflow and two guides. No
  new crate, no new flag.
- **Testable at the binary.** Each behaviour is pinned by a test that runs the
  built binary in its own temporary directory.
- **Callers see one behaviour change, named.** Every newly non-zero case is
  listed in the pull request, so the design should make no exit change the PRD
  doesn't list.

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
