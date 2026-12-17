---
schema: prd/v1
status: In Progress
problem: |
  `shirabe validate` reports success in several cases where it checked nothing: a
  check subset that leaves out the schema check, a lifecycle run after the PLAN is
  deleted, a roadmap whose diagram check examines no node, a run with no files, and
  a missing path without a `.md` extension. The one exit code that does mean "not
  checked" is read as a defect by every pass/fail gate. Authors and CI jobs can't
  tell a wrong document from a run that never looked at it.
goals: |
  A clean exit from `shirabe validate` means every check that decides the answer
  ran on every input the run named. Every case where something wasn't checked says
  so in the output and doesn't exit clean, and the exit code alone separates a
  sound document, a defective one, an input the command couldn't read, and an input
  it read but didn't check.
absorbed:
  - docs/briefs/BRIEF-shirabe-validate-checked-only.md
---

# PRD: shirabe-validate-checked-only

## Status

In Progress

Absorbed [BRIEF-shirabe-validate-checked-only](docs/briefs/BRIEF-shirabe-validate-checked-only.md); carried in Absorbed Brief.

## Absorbed Brief

Why this feature exists. `shirabe validate` is the gate people and CI jobs
use to decide whether a workflow document meets its contract, and they read
one thing from it: the exit code, or the summary line beside it. Today that
signal can say clean when the validator never looked at the content, and
failed when the real answer is "not looked at". Two people pay for it: the
document author, whose local run gives false assurance about the CI run that
gates the merge, and the maintainer wiring the validator into CI or a script,
who can't tell a wrong document from an invocation that couldn't run.

The outcome they should get: a clean result means every check that bears on
the answer ran on every file named, a narrowed or unusable run names what it
left unchecked, and the exit code alone separates a sound document, a
defective one, an input that couldn't be read, and an input that wasn't
checked. The work covers the per-file run, the lifecycle check after a PLAN is
deleted, the roadmap diagram check, the exit-code vocabulary and its written
contract, and this repository's reusable validation workflow. It leaves the
test-suite runners, the mode-flag redesign, legacy-document migration and
other repositories' CI alone.

## Problem Statement

People and CI jobs use `shirabe validate` as the gate on whether a workflow
document meets its contract, and they read one thing: the exit code, or the
summary line printed with it. That signal can say "clean" when the validator never
looked at the content, and "failed" when the real story is "not looked at".

The gaps, each reproduced against the released binary (v0.67.0):

- **A check subset hides a skipped document.** A DESIGN with its `schema:` line
  removed exits 4 under a full run, but `--check FC01` on the same file prints
  nothing and exits 0. The narrowed run drops the schema-skip finding before it
  decides the outcome, so the document is routed to a format and checked against
  nothing (#363).
- **A finalising pull request disarms the lifecycle check.** The lifecycle check
  roots chains only at a PLAN or ROADMAP that's present. Once the PLAN is deleted,
  a PRD at In Progress and a DESIGN at Planned carry no obligation and the check
  reports clean in ready posture, exactly when the chain is least finished (#380).
- **A roadmap diagram check examines nothing and passes.** On a roadmap whose
  features carry no issue links yet, the diagram-versus-status check (FC07) skips
  every node and answers "All checks passed." even when asked for by name (#330).
- **No input looks like a clean run.** `shirabe validate` with no file arguments
  prints nothing and exits 0. A path that doesn't exist and doesn't end in `.md`
  is skipped without a word and also exits 0 (#349; directory arguments are
  already refused, since #269).
- **"Not checked" reads as "failed".** Exit 4 means "routed, then not checked",
  but the reusable validation workflow and every other zero-or-non-zero gate treat
  it as a defect. The only explanation is a notice-level annotation that the
  checks UI barely shows (#388).

Callers can't separate "the document is wrong" from "the command couldn't run" or
"nothing was checked". A local run gives false assurance about the CI run that
gates the merge, and a red CI step doesn't say whether to fix the document or the
invocation.

## Goals

A document author who runs `shirabe validate` before pushing can trust a clean
result: every check that bears on the answer ran on every file named, so CI will
agree. When the author narrows a run, or hands it something it can't use, the
output names what went unchecked instead of reporting success.

A maintainer who wires the validator into CI, or a script that calls it, can
branch on the exit code alone and tell apart: checked and sound, checked and
defective, an input the command couldn't read, and an input it read but didn't
check. A red CI step then points at the document or at the invocation without
anyone reading annotation text.

## User Stories

- As a skill author validating a hand-written DESIGN with a few selected checks,
  I want a missing schema line to stop the run from reporting clean, so that I
  find it before CI does.
- As an implementer opening the finalising pull request that deletes the PLAN, I
  want the lifecycle check in ready posture to name the PLAN that's gone while the
  DESIGN still says Planned, so that the merge waits until the chain is closed.
- As a maintainer of a repository that calls the reusable validation workflow, I
  want a defective document, an unreadable path and an unchecked document to fail
  with different exit codes and their own error annotations, so that the failing
  step tells my contributors what to fix.
- As a script author who calls the validator on a list of paths, I want a path
  that doesn't exist to exit with a different code from a document that breaks a
  rule, so that my script can report a typo in the list separately from a defect.
- As a roadmap author whose features have no issues yet, I want the diagram check
  to tell me it examined no node, so that a stale diagram doesn't pass for a
  consistent one.
- As someone running the validator by hand, I want a run with no files to say
  nothing was checked, so that I don't mistake it for a pass.

## Requirements

Terms used below. A **routed** input is a file whose name matches an artifact
prefix, so the validator assigns it a format. A **deciding check** is the schema
routing gate for a routed input, plus every check selected for the run: all
applicable checks when `--check` isn't given, the named ones when it is. The
schema-bearing formats are brief, comp, design, plan, prd, roadmap, strategy and
vision.

### Functional

- **R1. Schema routing can't be deselected.** When a routed input's `schema:`
  value is missing or unrecognised, the run's outcome is not checked (exit 4) and
  the input appears in the JSON envelope's `skipped` list, whatever `--check`
  selects. This holds for all eight schema-bearing formats.
- **R2. A subset run states what it didn't check.** A run with `--check` runs, and
  doesn't refuse. Its human output carries a line beginning `Not run (not
  selected):` followed by the codes of the applicable checks that weren't
  selected, and its JSON envelope carries a `checks_not_run` array of those codes.
  Annotation output doesn't list them. Selecting checks never turns a schema skip
  (R1) or an unreadable input (R4) into a clean result.
- **R3. The output names what was considered and what was validated.** The JSON
  envelope carries an `inputs` object with five integer fields: `given` (paths
  named), `validated` (inputs checked by every deciding check), `not_applicable`
  (inputs that exist but aren't documents, such as a non-Markdown file with no
  artifact prefix), `not_checked` (routed inputs a deciding check didn't run on)
  and `unreadable`. The human output carries one line reporting the same five
  counts. Existing annotation lines for findings stay byte-for-byte as they are.
- **R4. An unreadable input has its own exit code.** A named path that doesn't
  exist, can't be opened for reading, or is a directory produces an error finding
  naming the path, and the run exits 3, whatever the path's extension. A path that
  exists and isn't a document is counted as not applicable and doesn't change the
  exit code.
- **R5. A run with no inputs says nothing was checked.** Per-file validation with
  no file arguments prints `no files given: nothing was checked` (to standard
  error in annotation and human formats, and as the envelope's `message` in JSON
  format, whose `inputs.given` is 0) and exits 4.
- **R6. Exit codes form one vocabulary for the per-file run.** 0 clean: every
  named input was read and checked by every deciding check, and no error-level
  finding. 1 the command couldn't run: a bad invocation, such as an unknown check
  code or conflicting modes. 2 violations: a checked document broke a rule. 3 an
  input couldn't be read. 4 not checked: an input was read but a deciding check
  didn't run on it, or nothing was given to check. When several apply, the most
  severe wins in this order: 3, 1, 2, 4, 0. The lifecycle, merge-gate and
  PR-body modes keep their existing codes, apart from the new finding in R7.
- **R7. The lifecycle check flags a Planned DESIGN with no PLAN.** When a DESIGN
  under the lifecycle root is at Planned and no PLAN under the same root names it
  in any entry of its `upstream:`, the lifecycle check reports a finding on the
  DESIGN whose message contains `no PLAN` and the PLAN path the DESIGN's name
  implies (`docs/plans/PLAN-<name>.md`). It's a notice in every posture, never an
  error, so it changes no exit code. Pre-plan states (a PRD at Accepted or In Progress whose
  DESIGN is Proposed or Accepted) produce no new finding.
- **R8. FC07 says when it examined nothing.** When a roadmap or plan has
  status-class assignments in its dependency diagram and FC07 examined none of
  them, FC07 emits one notice per file whose message contains `examined 0` and
  `issue-keyed`. It appears in a full run and under `--check FC07`. A document
  where FC07 examined at least one assignment, or whose diagram has no
  status-class assignments, gets no such notice.
- **R9. The reusable workflow keeps the distinction.** The reusable validate-docs
  workflow in this repository turns exit 2 into an error annotation titled
  `Document violations` and exit 3 into one titled `Unreadable input`, and fails
  the step for each. Exit 4 becomes a notice annotation titled `Document not
  checked` and the step passes. The logic
  that maps codes to annotations can run outside GitHub Actions, so a test can
  drive it. It still skips the validator, and passes, when a pull request changes
  no document.
- **R10. The contract guide matches the behaviour.** The multi-consumer CLI
  contract guide lists codes 0 to 4 with the meanings and precedence in R6; tells
  each of its three consumers (CI, the workflow skills, local pre-commit hooks)
  what to do with exit 3 and exit 4; gives the workflow skills a route past exit
  3 and exit 4 that an agent takes on its own judgment, with no person's approval
  needed: it proceeds and names the exit code and the reason in the pull request
  body or its report; states R1 and R2 in its per-check selection
  section; and lists the selectable check codes the binary accepts today.
- **R11. The lifecycle workflow claims only what it checks.** The lifecycle
  workflow's comments state that once the PLAN is deleted the check flags a
  DESIGN still at Planned, and that it doesn't verify the PRD is Done or the
  DESIGN is Current.

### Non-functional

- **R12. Annotation stability.** Apart from the findings and messages R1, R4, R5,
  R7 and R8 add, annotation-mode output for an existing input stays byte-for-byte
  the same; the existing annotation tests pass unchanged except those that pin
  behaviour this PRD changes.
- **R13. Tests pin each behaviour.** Each of R1 to R9 has an automated test that
  runs the validator binary (or, for R9, the workflow's mapping logic) and asserts
  the exit code and the substrings named above. Tests create their own temporary
  directories and remove only those.
- **R14. Callers are told.** The pull request that ships this names, as behaviour
  changes for callers, this closed list: no inputs (0 to 4); a missing path without
  a `.md` extension (0 to 3); a subset run on a schema-less document (0 to 4); a
  missing or unreadable path or a directory (1 to 3); the new L12 notice; and, in
  the reusable workflow, the new error annotations for exit 2 and 3 and a
  schema-less document's exit 4 now passing the step with a notice.
- **R15. In-repo callers keep working.** Every script and workflow in this
  repository that calls `shirabe validate` behaves as before on its existing
  tests, or is updated in the same change. A skill script that may call it with
  an empty file list treats exit 4 as advisory, so R5 fails no run that passes
  today.
- **R16. No new wall.** No exit code this PRD adds stops a skill step or a
  workflow step with no way on. Exit 4 is advisory wherever a skill or workflow
  acts on it, and wherever a skill acts on exit 3 the agent has the route R10
  names.

## Acceptance Criteria

- [ ] Using the binary built from this branch, a valid DESIGN with its `schema:`
  line removed, validated with `--check FC01 --format json`, exits 4 and its
  envelope's `skipped` list contains the file; with `--format human` the output
  contains the path and `not checked`.
- [ ] The same exit and `skipped` entry hold for one schema-less file of each of
  the eight schema-bearing formats, and for a DESIGN whose `schema:` is
  `design/v99`.
- [ ] A `--check FC01` run on a valid DESIGN exits 0; its human output contains a
  line beginning `Not run (not selected):` that includes `FC02`, and its envelope's
  `checks_not_run` includes `FC02` and not `FC01`.
- [ ] A `--format json` run over one valid DESIGN, one existing `.go` file, one
  schema-less DESIGN and one missing path exits 3 with `inputs` equal to
  `given 4, validated 1, not_applicable 1, not_checked 1, unreadable 1`; the human
  output's count line carries the same five numbers.
- [ ] A DESIGN whose `status:` is `Bogus` exits 2 under a full run; a missing
  `DESIGN-x.md` and a missing `notes.txt` each exit 3 with a finding naming the
  path; a directory argument exits 3 with a finding naming the directory; an
  existing file with its read permission removed exits 3 (the test is skipped when
  it runs as root).
- [ ] `--check FC1` exits 1, and so does `--lifecycle . docs/x.md`.
- [ ] Precedence: a missing path plus a `Bogus`-status DESIGN exits 3; a
  `Bogus`-status DESIGN plus a schema-less DESIGN exits 2; a schema-less DESIGN
  plus a valid one exits 4.
- [ ] `shirabe validate` with no file arguments exits 4 in annotation, human and
  JSON formats; the first two print `no files given: nothing was checked` to
  standard error and the JSON envelope carries that message with `inputs.given`
  equal to 0.
- [ ] A tree holding a PRD at In Progress and a DESIGN at Planned that names it,
  with no PLAN, checked with `--lifecycle . --mode ready`, exits 0 with a notice
  on the DESIGN containing `no PLAN` and `docs/plans/PLAN-<name>.md`; with
  `--mode draft` the same notice appears and the run exits 0.
- [ ] No such finding appears for the same tree with a PLAN naming the DESIGN in
  its `upstream:`, for a PRD at Accepted with a DESIGN at Accepted, or for a PRD
  at In Progress with a DESIGN at Proposed.
- [ ] A roadmap whose diagram assigns status classes only to nodes named `F1` and
  `F2` produces an FC07 notice containing `examined 0` and `issue-keyed`, in a full
  run and under `--check FC07`; the same holds for a plan with such a diagram; an
  issue-keyed roadmap whose classes all match, and a roadmap with no class
  assignments, produce no such notice.
- [ ] A test drives the reusable workflow's code-to-annotation logic with exit
  codes 2 and 3 and asserts the titles `Document violations` and `Unreadable
  input` and a failing result for each, and with exit 4 asserts a notice titled
  `Document not checked` and a passing result; with an empty
  changed-document set it asserts the validator isn't called and the step passes.
- [ ] The contract guide's exit table lists codes 0 to 4 with the R6 meanings and
  the precedence `3, 1, 2, 4, 0`; it names CI, the workflow skills and pre-commit
  hooks with an instruction for exit 3 and exit 4, and gives the workflow skills
  a route past both that needs no person's approval; its per-check section says
  schema routing can't be deselected; its list of selectable codes matches the
  binary's unknown-code message.
- [ ] The lifecycle workflow's comments contain a sentence saying the check
  doesn't verify a PRD is Done or a DESIGN is Current once the PLAN is deleted.
- [ ] The existing annotation-mode tests in `crates/shirabe/tests` pass, with only
  the no-files test changed; and the in-repo scripts that call `shirabe validate`
  pass their existing tests.
- [ ] The pull request body lists each behaviour change in R14 and closes #363,
  #380, #388, #349 and #330.

## Out of Scope

- **The shared test-suite runner, the eval runner and skipped-suite signalling.**
  Other work is changing how suites launch; this PRD only adds validator tests.
- **Rewriting the validator's mode flags into subcommands (#200).** This work fixes
  what a run reports, not how it's invoked.
- **Migrating schema-less legacy documents.** The skip becomes honest; no
  repository's corpus is swept.
- **Other repositories' CI and branch protection.** Callers see the behaviour
  change named in the pull request; their workflows are theirs to update.
- **A full terminal-state guarantee after the PLAN is gone.** Checking that a PRD
  is Done and a DESIGN is Current once no PLAN exists would fire on chains the
  orphan rule deliberately tolerates. R7 covers the status that asserts a PLAN
  exists; the rest stays with the recorded orphan rule.
- **Keying FC07 on feature labels.** Roadmaps have no node-naming convention for
  features without issues, so FC07 announces the gap rather than guessing a key.
- **Directory arguments beyond their exit code.** They're already refused; only
  their code moves to 3.

## Known Limitations

- Callers that pin the reusable workflow at `@main` get the new exit codes and
  annotations the moment this merges, with no opt-in window. A pull request that
  touches a schema-less document no longer fails the step: it passes with a
  notice that says the document wasn't checked, so a reader has to look at the
  annotations to see it.
- Unparseable frontmatter on an artifact file stays a tool error (exit 1). It's
  arguably a document defect, but moving it isn't needed to separate the cases
  this PRD targets.
- A selected check that doesn't apply to any input's format (for example a plan
  check on a brief) isn't reported and doesn't change the exit code; only
  applicable checks left out by `--check` are listed.
## Decisions and Trade-offs

- **A check reports truthfully without adding a gate an agent can't get past.**
  This is a maintainer decision made during implementation. The exit codes stay
  truthful, but no new non-zero code is wired into a step that stops an agent
  with no way on. So the reusable workflow fails only on exit 2 and 3, which
  block no merge because no check is required; exit 4 is a notice there and in
  every skill script that acts on it; L12 is a notice in every posture, since
  the lifecycle check runs on every pull request and an error would newly redden
  unrelated ones; and the contract guide gives the workflow skills a route past
  exit 3 and 4 that an agent takes on its own judgment and leaves a trace of.
- **Exit-code vocabulary: reuse the reserved 3, keep 4 for "not checked".** The
  alternatives were folding "not checked" into violations (2), which loses the
  distinction #388 asks for, or a flag that remaps exit 4, which leaves the default
  misleading. Code 3 was already reserved for I/O in the shared contract with
  `transition` and `finalize-chain`, so wiring it costs no new number, and a
  missing path is a fact about the input rather than about the invocation.
  "Nothing to check" takes 4 rather than 1 because the command ran correctly and
  simply has no verdict to give; a gate that wants to allow an empty set already
  checks for it before calling, as both in-repo callers do.
- **A subset run states what it skipped; it doesn't refuse.** Refusing would break
  the documented use of `--check` to run one check in isolation, which the scoping
  workflow and the format references rely on. Stating the deselected checks keeps
  that use, and making schema routing non-deselectable closes the hole where the
  narrowed run hid a document that was never checked.
- **The lifecycle fix keys on a Planned DESIGN.** Planned is the status `/plan`
  sets when it writes a PLAN from the design, so a Planned DESIGN with no PLAN is a
  contradiction the check can name without touching the orphan rule. Checking for
  PRD Done and DESIGN Current after the PLAN is gone was rejected: it fires on
  chains the recorded orphan rule tolerates on purpose, including one in this
  repository's own corpus. No Planned DESIGN in the corpus lacks a PLAN today.
- **FC07 announces instead of guessing.** Matching feature-named nodes to table
  rows would need a naming convention roadmaps don't have, and it would loosen
  several pinned exclusions. A notice in the voice FC09 already uses closes the
  silent pass at the cost of leaving those roadmaps unchecked.
- **The reusable workflow branches on the code rather than the CLI raising the
  skip notice to an error.** Annotation output is promised byte-stable, so the
  workflow is the place to turn the exit code into a visible error title.
