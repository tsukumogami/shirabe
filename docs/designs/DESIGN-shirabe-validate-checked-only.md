---
schema: design/v1
status: Planned
problem: |
  The per-file run of `shirabe validate` decides its exit code from the findings
  it keeps, so a `--check` subset that drops the SCHEMA skip, an empty argument
  list, and a missing non-Markdown path all fall through to a clean exit, and a
  missing file shares exit 1 with a bad flag. The lifecycle check roots chains
  only at a PLAN, so deleting the PLAN removes every obligation on a Planned
  DESIGN, and FC07 passes a roadmap whose diagram has no issue-keyed node. The
  fix has to change how the run accounts for its inputs, not only what it prints.
decision: |
  The per-file run gives every path one disposition before the `--check` filter
  runs (validated, not applicable, not checked, unreadable), and the exit code,
  the `skipped` list, a new `inputs` tally and a `checks_not_run` list are all
  read from those dispositions. The filter only decides what is reported, and the
  SCHEMA and IO findings pass through it. No inputs exits 4 with a message, an
  unreadable or non-regular path exits 3, a new L12 notice flags a Planned
  DESIGN no PLAN names, FC07 says when it examined nothing, and a tested script
  maps the reusable workflow's exit codes to fixed annotations, failing the step
  on 2 and 3 and passing it with a notice on 4. No new code is a wall: the
  contract guide gives the workflow skills a route past exit 3 and 4.
rationale: |
  Deciding what happened to an input before deciding what to show is what makes
  the outcome, the counts and the skipped list agree, and it fixes the subset,
  no-input and missing-path cases with one mechanism instead of three patches.
  L12 keys on the one status that asserts a PLAN exists, so the orphan rule and
  every chain obligation stay untouched; FC07 and L12 reuse existing severity
  classes. The script keeps annotation bytes stable while giving CI distinct
  titles, and its NUL-split, `--`-guarded file list closes the flag-injection
  path the old inline step had.
upstream: docs/prds/PRD-shirabe-validate-checked-only.md
decision_provenance: inline-resolved
---

# DESIGN: shirabe-validate-checked-only

## Status

Planned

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
  implied path `docs/plans/PLAN-<name>.md`; a notice in every posture, never
  an error; nothing for pre-plan states (R7).
- FC07 emits one notice per file containing `examined 0` and `issue-keyed` when
  the diagram has status-class assignments and FC07 examined none, in a full
  run and under `--check FC07`; nothing when it examined one or there are no
  assignments (R8).
- The reusable workflow annotates exit 2 as `Document violations` and exit 3
  as `Unreadable input` and fails the step for each, gives exit 4 a notice
  titled `Document not checked` and passes the step, does it in logic a test can drive outside GitHub Actions, and still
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
- **Small surface.** The change stays inside five source files of the two
  validator crates, one new script, two workflow files and one guide (listed in
  Solution Architecture). No new crate, no new flag.
- **Contributor-controlled input.** In CI the paths and their contents come
  from a pull request, so neither a file name nor a file type may be able to
  change what the validator checks or hang the job.
- **Testable at the binary.** Each behaviour is pinned by a test that runs the
  built binary in its own temporary directory.
- **Callers see one behaviour change, named.** Every newly non-zero case is
  listed in the pull request, so the design should make no exit change the PRD
  doesn't list.

## Considered Options

### Decision 1: How the per-file run accounts for each input

Resolved inline.

The exit code, the `summary.outcome` label, the envelope's `skipped` array and
the new `inputs` counts all have to agree, and the `--check` filter must not be
able to change whether an input counts as checked. Today the outcome is folded
from the findings the run keeps, after the filter, so a dropped SCHEMA finding
takes the "not checked" fact with it.

Key assumptions:

- The SCHEMA skip finding is the only signal that a routed input wasn't checked.
- `parse_doc` returns `ParseError::Io` for a read failure and `Yaml` or
  `Unclosed` for a frontmatter that won't parse, so the two can be told apart.

#### Chosen: a per-input disposition record

`run_validate` gives each path exactly one disposition, decided before the
`--check` filter sees any finding: `Validated`, `NotApplicable` (exists, no
artifact prefix, not Markdown), `NotChecked` (routed, but the SCHEMA skip
fired, or its frontmatter wouldn't parse), or `Unreadable` (doesn't exist,
isn't a regular file, or can't be opened). A directory, a device or a FIFO is
`Unreadable` with a message saying what it is, so nothing but a regular file is
ever read. A frontmatter parse failure on an artifact file counts as
`NotChecked` in the tally, so the five counts always sum to `given`, but it
still merges `ToolError` into the outcome, as today. The outcome folds `Io` for any `Unreadable`, `Incomplete`
for any `NotChecked`, `Violations` for any kept error-level finding, and
`ToolError` for a parse failure; the severity order the enum already has (`Io`
above `ToolError` above `Violations` above `Incomplete` above `Clean`) gives the
PRD's precedence 3, 1, 2, 4, 0 unchanged. The `inputs` counts are tallies of
the dispositions. The `--check` filter now only decides which findings are
reported, and the SCHEMA finding is exempt from it, the same way the `IO`
finding already is, so the `skipped` array keeps the input.

#### Alternatives Considered

**Derive the counts from the findings vector after the loop.** Rejected: the
findings `--check` dropped are gone by then, which is the bug being fixed.

**Exempt SCHEMA from the filter and change nothing else.** Rejected: it fixes
the subset case alone and leaves the empty argument list, the silent skip of a
missing non-Markdown path and the counts unsolved.

### Decision 2: How a subset run knows which checks it left out

Resolved inline.

The PRD asks for the applicable checks a `--check` run didn't select, not every
code the binary knows. Nothing in the code says which codes a format can emit.

Key assumptions:

- Every selectable code `validate_file` and `validate_prose` can emit for a
  format can be listed statically.

#### Chosen: a static per-format list beside `is_known_check_code`

`validate.rs` gains `applicable_checks(format: Option<&FormatSpec>) -> Vec<&'static str>`,
returning the selectable codes a format's structural pass and the prose family
can emit; Markdown with no artifact prefix gets the prose family only.
`checks_not_run` is the sorted union of `applicable_checks` over the routed,
read inputs, minus the selected codes, and is empty when `--check` isn't given.
A unit test runs each format's existing test fixtures through `validate_file`
and asserts every emitted selectable code is in that format's list, so the
table can't silently fall behind a new check.

#### Alternatives Considered

**List every known code that wasn't selected.** Rejected: it names checks that
could never apply, such as plan checks on a brief, which the PRD rules out.

**Have each check report that it ran.** Rejected: it touches every check
function to serve a listing, a far larger change than the problem needs.

### Decision 3: Where the Planned-DESIGN-with-no-PLAN finding lives

Resolved inline.

The lifecycle check builds obligations only from chains rooted at a present PLAN
or ROADMAP, and the orphan rule tolerates a document no chain reaches. The new
finding has to fire on a DESIGN at Planned that no PLAN names, without changing
either of those.

Key assumptions:

- The inverse-upstream graph (`build_inverse_upstream`) records every referrer
  for both the scalar and list forms of `upstream:`, since it's built from the
  same `extract_upstreams` the chains use.
- Chain-targeted mode runs `emit_document_findings` over its own scope, so it
  reports the new code for the documents it covers.

#### Chosen: a new notice-only code, L12, emitted beside L11

`check_planned_design_without_plan(doc, idx, inv)` runs from
`emit_document_findings`, next to `check_location` (L07) and
`check_draft_design` (L11), over every document in scope. A document with format
Design and status Planned whose referrers in `inv` include no document of format
Plan gets one L12 finding: `DESIGN at status 'Planned' but no PLAN names it as
upstream; expected docs/plans/PLAN-<name>.md`, where `<name>` is the design's
file stem without the `DESIGN-` prefix. L12 joins the intrinsic-notice set
(`is_intrinsic_notice`), so it is a notice in every posture and changes no exit
code: the lifecycle check runs on every pull request, and an error would newly
redden pull requests that never touched the design. It gets an entry in `advisory.rs` beside L11, and stays out of the `--check`
registry like every other L-code.

#### Alternatives Considered

**Root a chain at a Planned DESIGN in `discover_chains`.** Rejected: it changes
the passing-state obligations every chain computes and collides with the orphan
rule's recorded decision.

**Require PRD Done and DESIGN Current once no PLAN exists.** Rejected: it fires
on chains the orphan rule tolerates on purpose, including one in this
repository's own corpus.

### Decision 4: How FC07 says it examined nothing

Resolved inline.

`class_vs_status_pass` only compares nodes whose id matches `^I[0-9]+$`. On a
roadmap whose nodes are named after features it compares nothing and emits
nothing.

Key assumptions:

- FC07 stays in `is_intrinsic_notice`, so every FC07 finding is a notice.

#### Chosen: an FC07 notice from `class_vs_status_pass`

The pass counts the diagram's status-class assignments and the issue-keyed ones
it compared. When there's at least one assignment and none was compared, it
emits one FC07 finding at line 1:
`FC07 skipped: examined 0 of <N> status-class assignments; no node is issue-keyed (I<number>)`.
Because FC07 is already an intrinsic notice, the finding never fails a run, and
because its code is FC07 it survives `--check FC07`. This copies the voice of
FC09's existing skipped notice.

#### Alternatives Considered

**Match feature-named nodes to table rows.** Rejected: roadmaps have no naming
convention that maps a node to a row, and the PRD defers it.

**Give the skip its own code.** Rejected: `--check FC07` would drop it, which is
the case the PRD asks to cover.

### Decision 5: Where the workflow's exit-code mapping lives

Resolved inline.

The reusable workflow has to turn exit 2, 3 and 4 into distinct error
annotations, and the PRD asks for that logic to run under a test outside GitHub
Actions.

Key assumptions:

- Calling repositories already check shirabe out at `.shirabe-src` in this
  workflow, so a script there is reachable from the step.

#### Chosen: a script in `scripts/` with a test beside it

`scripts/validate-docs-run.sh <base-sha> <head-sha>` computes the changed-file
list itself with `git diff -z --name-only --diff-filter=ACMR`, reads it into a
bash array split on NUL, and drops fixture paths as the workflow does today. A
failing `git diff` makes the script fail with its own error annotation rather
than look like an empty change set. With no paths left, it prints the existing
`::notice::No doc files changed in this PR` and exits 0 without calling the
validator. Otherwise it runs `shirabe validate <flags> -- "${files[@]}"`, so no
file name can be read as a flag, and maps each non-zero exit to an annotation
with a fixed title: error annotations for 2 `Document violations`, 3
`Unreadable input`, and 1 or any other code `Validator could not run`, each
exiting with the validator's code; and a notice titled `Document not checked`
for 4, after which the script exits 0. `scripts/validate-docs-run_test.sh` builds a
throwaway git repository in its own temporary directory, puts a stub `shirabe`
on PATH that records its arguments and exits a chosen code, and asserts the
title and exit for each code, that the stub isn't called when no document
changed, and that names beginning with `-` or containing spaces reach the stub
as single arguments after `--`.

#### Alternatives Considered

**A `case` statement inline in the workflow.** Rejected: no test can drive it
outside Actions.

**Have the CLI print error annotations for exit 3 and 4.** Rejected: it changes
annotation bytes for existing inputs, which the stability requirement forbids.

## Decision Outcome

The five choices share one idea: decide what happened to an input before
deciding what to show. The per-input disposition (Decision 1) is the single
record the exit code, the `skipped` array, the `inputs` counts and the
`checks_not_run` list (Decision 2) are all read from, and the `--check` filter
is demoted to a reporting filter that can't touch any of them. The
no-arguments case becomes a zero-input run with an explicit message and exit 4,
and a missing path of any extension becomes an `Unreadable` disposition and
exit 3, which also wires the `Io` variant that was reserved and never emitted.

The lifecycle finding (Decision 3) and the FC07 notice (Decision 4) apply the
same principle inside two checks: each says out loud the case it used to pass
in silence, through the existing severity machinery (intrinsic notice for both), so neither needs a new posture rule. The workflow
script (Decision 5) carries the distinction to the checks UI without touching
the CLI's annotation bytes.

Every newly non-zero case is one the PRD lists for the pull request: no inputs
(0 to 4), a missing non-Markdown path (0 to 3), a subset run on a schema-less
document (0 to 4), and a missing or unreadable path or a directory (1 to 3). L12
adds a notice and changes no exit code.

A maintainer decision taken during implementation bounds all of this: a check
reports truthfully without adding a gate an agent can't get past. The codes
stay truthful, but none is wired into a step that stops an agent with no way on.
The reusable workflow fails only on 2 and 3, and no check is required, so a red
there blocks no merge; exit 4 is advisory in the workflow and in every skill
script that may call the validator with an empty file list; and the contract
guide gives the workflow skills a route past exit 3 and 4: the agent proceeds on
its own judgment and names the exit code and the reason in the pull request body
or its report, with no person's approval needed.

## Solution Architecture

### Overview

The change lives in the per-file loop of `run_validate`, two renderers in
`report.rs`, one helper in `validate.rs`, one lifecycle check, one structural
check, one new script, two workflow files and one guide. No new crate, flag or
mode.

### Components

- **`crates/shirabe/src/main.rs`, `run_validate`.** Gains a `Disposition` enum
  (`Validated`, `NotApplicable`, `NotChecked`, `Unreadable`) and an
  `InputTally` with the five counts. The no-files branch no longer returns
  early: it falls through to the same rendering with an empty findings list, a
  tally of zeros, the message set and outcome `Incomplete`, so JSON carries
  `message` and `inputs.given` 0 and the annotation and human formats print the
  message to stderr; it exits 4. The loop checks the path's metadata first: a
  missing path, a directory, any other non-regular file, or one whose metadata
  can't be read is `Unreadable`, gets an error-level `IO` finding naming the
  path, and merges `Io`. Then comes the non-Markdown skip (`NotApplicable`),
  then the read and validation. A routed input whose findings include `SCHEMA`,
  or whose frontmatter won't parse, is `NotChecked`. The `--check` filter passes
  `IO` and `SCHEMA` findings through unconditionally. Annotation output gains no
  tally line.
- **`crates/shirabe-validate/src/validate.rs`.** Adds `applicable_checks` and
  `L12` to the intrinsic-notice set. L12 stays out of
  `is_known_check_code`; the unknown-code message, which already names the
  lifecycle codes as not selectable, changes its range from `L01-L11` to
  `L01-L12`. The guide copies only the selectable part of that message.
- **`crates/shirabe-validate/src/report.rs`.** `render_json_with_advisory` and
  `render_human_with_advisory` take a `RunSummary` (tally, `checks_not_run`,
  optional `message`) as one more argument. JSON gains an `inputs` object, a
  `checks_not_run` array (only when `--check` was given) and a `message` string
  (only when set), each additive after the existing keys. Human output gains one
  count line after the findings, `Inputs: <given> given, <validated> validated,
  <not_applicable> not applicable, <not_checked> not checked, <unreadable>
  unreadable`, and, for a subset run, `Not run (not selected): <codes>`. The
  lifecycle, merge-gate and PR-body callers pass no summary and render as today.
- **`crates/shirabe-validate/src/lifecycle.rs`.** Adds
  `check_planned_design_without_plan`, called from `emit_document_findings`.
  Both lifecycle modes build the inverse-upstream graph from the whole root's
  index (`build_doc_index(root)` then `build_inverse_upstream`), and
  chain-targeted mode only narrows which documents are reported on, so a PLAN
  outside the target's chains still counts as naming the DESIGN.
- **`crates/shirabe-validate/src/advisory.rs`.** Adds the L12 hint: write the
  PLAN with `/plan`, or move the design to Current if its PLAN was already
  carried out.
- **`crates/shirabe-validate/src/checks.rs`, `class_vs_status_pass`.** Counts
  assignments and compared nodes, and emits the FC07 skipped notice.
- **`scripts/validate-docs-run.sh` and its `_test.sh`.** The exit-to-annotation
  mapping.
- **`.github/workflows/validate-docs.yml`.** The validate step calls the
  script with the pull request's base and head SHAs and passes visibility and
  custom statuses through the environment; it no longer builds `FILES` itself.
- **`.github/workflows/lifecycle.yml`.** Comments only: once the PLAN is
  deleted, the check flags a DESIGN still at Planned and doesn't verify that the
  PRD is Done or the DESIGN is Current.
- **`docs/guides/multi-consumer-cli-contract.md`.** The exit table gets codes 0
  to 4 and the precedence; each consumer (CI, the workflow skills, pre-commit
  hooks) gets an instruction for exit 3 and exit 4, and the workflow skills get
  the route past both described in Decision Outcome; the per-check section says
  SCHEMA can't be deselected and lists the selectable codes from the binary's
  unknown-code message.
- **`crates/shirabe/tests/cli.rs`.** `no_files_exits_zero_with_no_output`
  becomes `no_files_exits_four_and_says_nothing_was_checked`, and new tests pin
  each behaviour.

### Key Interfaces

- Exit codes for the per-file run: 0 clean, 1 tool error, 2 violations, 3
  unreadable input, 4 not checked; most severe wins in the order 3, 1, 2, 4, 0.
- JSON envelope (`shirabe-validate/v1`, additive):
  `"inputs": {"given": N, "validated": N, "not_applicable": N, "not_checked": N, "unreadable": N}`,
  `"checks_not_run": ["FC02", ...]`, `"message": "no files given: nothing was checked"`.
- Messages: `no files given: nothing was checked`;
  `<path>: no such file or directory` (or the OS error text) for an unreadable
  path; the existing directory message; the L12 and FC07 texts above.
- Script: `validate-docs-run.sh <base-sha> <head-sha>`, environment
  `SHIRABE_VISIBILITY` and `CUSTOM_STATUSES`, exits with the validator's code
  (0 when no document changed).

### Data Flow

Paths arrive from the command line (or, in CI, from `git diff` through the
script). Each path gets a disposition and, if read, a findings list. The
dispositions produce the tally and the outcome; the findings, filtered by
`--check` except for `IO` and `SCHEMA`, produce the reported list. The renderer
receives findings, outcome label and run summary, and the process exits with the
outcome's code. In CI the script reads that code and prints the matching error
annotation. Nothing is written to disk.

## Implementation Approach

### Phase 1: Per-input accounting in the per-file run

Add `Disposition`, `InputTally` and `RunSummary`; move the existence check ahead
of the non-Markdown skip; exempt `SCHEMA` from the `--check` filter; replace the
no-files early return; emit `Io` for unreadable paths and directories. Extend the
two renderers with the summary. Update the no-files test and add tests for the
subset skip, missing paths of both extensions, a directory, a FIFO, an
unreadable file (skipped when running as root), mixed-input precedence, the
counts in both formats and an unknown code. In the same phase, run the in-repo
callers' existing tests (the pre-commit hook path in `main.rs` and
`skills/scope/scripts/hop-complete.sh`), since this is the phase that changes
exit codes.

Deliverables:

- `crates/shirabe/src/main.rs`, `crates/shirabe-validate/src/report.rs`
- `crates/shirabe/tests/cli.rs`

### Phase 2: Listing the checks a subset left out

Add `applicable_checks` and its fixture-coverage unit test, compute
`checks_not_run`, and render it in JSON and human output. Test a `--check FC01`
run on a valid DESIGN.

Deliverables:

- `crates/shirabe-validate/src/validate.rs`, `crates/shirabe/src/main.rs`
- tests in `crates/shirabe/tests/cli.rs`

### Phase 3: L12 and the FC07 notice

Add `check_planned_design_without_plan`, the posture class and advisory entry,
and the FC07 counting. Test L12 in ready and draft posture and its three
negative trees, and FC07 on feature-keyed roadmap and plan diagrams and its two
negative cases.

Deliverables:

- `crates/shirabe-validate/src/lifecycle.rs`, `validate.rs`, `advisory.rs`,
  `checks.rs`
- tests in `crates/shirabe/tests/`

### Phase 4: Workflow, guides and callers

Add the script and its test, call it from `validate-docs.yml`, reword
`lifecycle.yml`'s comments, and update the contract guide.

Deliverables:

- `scripts/validate-docs-run.sh`, `scripts/validate-docs-run_test.sh`
- `.github/workflows/validate-docs.yml`, `.github/workflows/lifecycle.yml`
- `docs/guides/multi-consumer-cli-contract.md`

## Security Considerations

In CI the validator's inputs come from a contributor's pull request: the file
names, the file types and the contents. This design adds code that reads, names
and passes those inputs, so it has to keep a contributor from changing what gets
checked, hanging the job, or forging workflow output.

**File names as flags.** Today the workflow expands an unquoted `$FILES` into
the command line, so a committed file named `--check=FC01` or `x.md --check=FC01`
reaches the binary as a flag and could narrow its own pull request's
validation. The new script closes this: it reads `git diff -z` into a
NUL-split array and passes the paths after `--`, so every name is one
positional argument whatever it contains. Its test asserts that a dash-leading
name and a name with a space reach the binary as single arguments after `--`.

**Failing open.** The old step piped `git diff` into `grep ... || true`, so a
failing diff looked like an empty change set and passed. The script treats a
failing `git diff` as an error with its own annotation, and maps every non-zero
validator exit, including 1 and any code above 4, to an error annotation and a
failed step. Only "no document changed" exits 0 without running the validator.

**Special files.** A pull request can commit a symlink to a device, a FIFO or a
directory. The per-file run now checks metadata before reading and reads only
regular files; anything else is an unreadable input with exit 3, so a link to
`/dev/zero` or a FIFO can't hang or exhaust the job. A symlink to a regular file
outside the work tree is still followed, as today: it's read as a document and
reported on, with no new exposure, since the job's checkout already holds it.

**Echoed paths and error text.** The new `IO` finding is error level and goes
through `format_error`, which strips newlines and carriage returns from the file
and message, so it can't start a new workflow command. The `no files given`
message and the script's annotation titles are fixed strings, and the script
never prints a file name itself. One gap predates this design: `sanitize` doesn't
escape `,` or `::` inside the `file=` property, so a crafted name can garble that
annotation's file link. It can't forge a separate command or change the exit
code; this design adds no new place where it matters.

**Trust and scope.** The script runs from the `.shirabe-src` checkout the
reusable workflow already makes and builds the binary from, at the same ref, so
it adds no new source of code. Nothing is written, fetched or executed by the
binary, the job's permissions are unchanged, and the output carries only paths
the caller passed, structural messages and counts.

Residual risk: the `file=` property escaping gap above, which is cosmetic and
predates this work. Nothing here needs escalating.

## Consequences

### Positive

- A clean exit from the per-file run now means every named input was read and
  checked by every check that decides its verdict, which is what callers already
  assumed.
- The exit code alone separates a sound document, a defective one, an unreadable
  input and an unchecked one, and the reusable workflow shows which.
- The outcome, `skipped`, `inputs` and `checks_not_run` come from one per-input
  record, so they can't disagree.
- A finalising pull request that deletes the PLAN but leaves its DESIGN at
  Planned no longer passes in silence: it gets an L12 notice.

### Negative

- Five cases change exit code, and callers pinned to `@main` get them at once.
- The per-format list of applicable checks is a second place to update when a
  check is added.
- L12 is a notice, so a Planned DESIGN with no PLAN still doesn't fail any run;
  someone has to read the annotation.
- A schema-less document's exit 4 no longer fails the reusable workflow's step,
  so that case is also visible only as a notice.
- FC07 still doesn't check feature-keyed roadmaps; it only says so.

### Mitigations

- The pull request names each changed exit code, and the contract guide tells
  each consumer what to do with exits 3 and 4.
- The fixture-coverage unit test fails when a format emits a code its list lacks.
- L12's advisory names the two ways to clear it.
- The FC07 notice names the reason, so a roadmap author knows the check didn't
  run rather than believing it passed.
