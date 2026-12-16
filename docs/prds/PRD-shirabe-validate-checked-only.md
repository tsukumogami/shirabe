---
schema: prd/v1
status: Draft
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
upstream: docs/briefs/BRIEF-shirabe-validate-checked-only.md
---

# PRD: shirabe-validate-checked-only

## Status

Draft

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
- As a roadmap author whose features have no issues yet, I want the diagram check
  to tell me it examined no node, so that a stale diagram doesn't pass for a
  consistent one.
- As someone running the validator by hand, I want a run with no files to say
  nothing was checked, so that I don't mistake it for a pass.

## Requirements

### Functional

- **R1. Schema routing can't be deselected.** When a file is routed to a format by
  its name and its `schema:` value is missing or unrecognised, the run's outcome is
  incomplete (exit 4) and the skip is reported, whatever `--check` selects. This
  holds for all eight schema-bearing formats.
- **R2. A subset run states what it didn't check.** A run with `--check` runs, and
  doesn't refuse. Its human and JSON output name the checks that were not run
  because they weren't selected. Selecting checks never turns a schema skip
  (R1) or an unreadable input (R4) into a clean result.
- **R3. The output names what was considered and what was validated.** In the
  human and JSON formats, the run reports how many inputs it was given, how many it
  validated, how many it skipped as not applicable (for example a non-Markdown
  file with no artifact prefix), how many it routed but didn't check, and how many
  it couldn't read. The existing annotation lines for findings stay byte-for-byte
  as they are.
- **R4. An unreadable input has its own exit code.** A named path that doesn't
  exist, can't be read, or is a directory produces a finding naming the path and
  exits 3, whatever the file's extension. A path that exists and isn't a document
  is still skipped as not applicable.
- **R5. A run with no inputs says nothing was checked.** Per-file validation with
  no file arguments prints a message saying no files were given and nothing was
  checked, in every output format, and exits 4.
- **R6. Exit codes form one vocabulary.** The per-file run uses: 0 clean (every
  named input was read and checked, and no error-level finding); 1 the command
  couldn't run (bad invocation, unknown check code); 2 violations (a document was
  checked and broke a rule); 3 an input couldn't be read; 4 not checked (an input
  was read but a check that decides its verdict didn't run, or nothing was given
  to check). When several apply, the most severe wins in this order: 3, 1, 2, 4,
  0.
- **R7. The lifecycle check flags a Planned DESIGN with no PLAN.** When a DESIGN
  is at Planned and no present PLAN names it as upstream, the lifecycle check
  reports a finding on the DESIGN that names the missing PLAN. It's an error in
  ready posture and a notice in draft posture. Pre-plan states (a PRD at Accepted
  or In Progress whose DESIGN is Proposed or Accepted) produce no new finding.
- **R8. FC07 says when it examined nothing.** When a roadmap or plan has
  status-class assignments in its dependency diagram and FC07 examined none of
  them, FC07 emits a notice saying so and why. The notice appears in a full run and
  under `--check FC07`.
- **R9. The reusable workflow keeps the distinction.** The reusable
  validate-docs workflow in this repository reports exit 2, 3 and 4 each with its
  own error-level annotation that names the outcome, so the checks UI shows
  whether a document is defective, unreadable or unchecked. It still skips the
  validator when a pull request changes no document.
- **R10. The contract guide matches the behaviour.** The multi-consumer CLI
  contract guide states the vocabulary in R6, what each consumer should do with
  each code, the subset rule in R1 and R2, and the selectable check codes as they
  are today.
- **R11. The lifecycle workflow claims only what it checks.** The lifecycle
  workflow's description and comments describe the post-PLAN coverage R7 adds and
  no longer imply a full terminal-state guarantee for a chain whose PLAN is gone.

### Non-functional

- **R12. Annotation stability.** Apart from the new findings and messages R1, R4,
  R5, R7 and R8 add, annotation-mode output for an existing input stays
  byte-for-byte the same.
- **R13. Tests pin each behaviour.** Each of R1, R2, R4, R5, R7 and R8 has an
  automated test that runs the validator binary and asserts the exit code and the
  message. Tests create their own temporary directories and don't clean shared
  paths.
- **R14. Callers are told.** The pull request that ships this names, as a
  behaviour change for callers, every case that used to exit 0 and now doesn't
  (no inputs, a missing non-Markdown path, a subset run on a schema-less document,
  a Planned DESIGN with no PLAN in ready posture) and every case whose non-zero
  code changes (a missing or unreadable path moving from 1 to 3).

## Acceptance Criteria

- [ ] With the released binary built from this work, a valid DESIGN with its
  `schema:` line removed, validated with `--check FC01`, exits 4 and the output
  names the file as not checked.
- [ ] The same holds for each of the eight schema-bearing formats, and for an
  unrecognised `schema:` value.
- [ ] A `--check FC01` run on a valid DESIGN exits 0 and its human and JSON output
  list the checks that were not run.
- [ ] Human and JSON output of a run over one valid document, one non-Markdown
  file and one missing path report the counts given, validated, skipped as not
  applicable and unreadable, and the run exits 3.
- [ ] A document with an invalid `status:` value exits 2, and a path that doesn't
  exist exits 3, with and without a `.md` extension.
- [ ] A directory argument exits 3 with a finding naming the directory.
- [ ] `shirabe validate` with no file arguments prints a message containing
  "nothing was checked" and exits 4, in annotation, human and JSON formats.
- [ ] A tree holding a PRD at In Progress and a DESIGN at Planned that names it,
  with no PLAN, checked with `--lifecycle . --mode ready`, exits 2 with a finding
  on the DESIGN that names the missing PLAN; with `--mode draft` the same finding
  is a notice and the run exits 0.
- [ ] The same tree with a PLAN that names the DESIGN produces no such finding,
  and a tree holding only a PRD at Accepted and a DESIGN at Accepted produces none.
- [ ] A roadmap whose dependency diagram has status-class assignments on nodes
  that aren't issue-keyed produces an FC07 notice saying no assignment was
  examined, in a full run and under `--check FC07`.
- [ ] Running the reusable validate-docs workflow's validation step against a
  defective document, a missing path and a schema-less document yields three
  different exit codes and three different error annotation titles.
- [ ] The contract guide's exit-code table lists codes 0 to 4 with the meanings in
  R6, and its per-check selection section states that schema routing can't be
  deselected.
- [ ] The lifecycle workflow's comments no longer claim a terminal-state guarantee
  for a chain whose PLAN has been deleted.
- [ ] Annotation-mode output for the existing test fixtures is unchanged apart
  from the findings this work adds.
- [ ] The pull request body names each behaviour change listed in R14 and closes
  #363, #380, #388, #349 and #330.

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
  touches a schema-less document still fails, now with an annotation that says
  why.
- Unparseable frontmatter on an artifact file stays a tool error (exit 1). It's
  arguably a document defect, but moving it isn't needed to separate the cases
  this PRD targets.
- A selected check that doesn't apply to any input's format (for example a plan
  check on a brief) is listed as not run but doesn't change the exit code.

## Decisions and Trade-offs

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
