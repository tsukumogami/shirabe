---
schema: brief/v1
status: Draft
problem: |
  A clean result from `shirabe validate` doesn't promise that anything was checked.
  Several invocations report success after checking nothing, and the one exit code
  that means "not checked" looks like a defect to every pass/fail gate, so authors
  and CI jobs can't tell a wrong document from a run that never examined it.
outcome: |
  An author or CI job gets a clean result only when every check that decides the
  answer ran on every input the run named. When something wasn't checked, the run
  says what, and a script can tell a defective document from an input the command
  couldn't read by the exit code alone.
---

# BRIEF: shirabe-validate-checked-only

## Status

Draft

## Problem Statement

People and CI jobs treat `shirabe validate` as the gate on whether a workflow
document meets its contract. They read one thing: the exit code, or the summary
line next to it. Today that signal can say "clean" when the validator never looked
at the content, and it can say "failed" when the real story is "not looked at".
Neither reading is safe.

The gaps are concrete, and each one has been hit in practice:

- An author who narrows a run to a few checks gets a clean result for a document
  the validator couldn't route, because its schema line was missing and the
  narrowed run silently drops the notice that said so. The scoping workflow
  already guards against this by hand, and every other caller has to remember to.
- A finalising pull request deletes the PLAN, which is the only thing the
  lifecycle check roots a chain at. With the PLAN gone, the requirements and
  design documents left mid-flight are never evaluated, and the check goes green
  exactly when the chain is least finished.
- A roadmap whose features carry no issue links yet gets a clean answer from the
  diagram-versus-status check even when asked for that check by name, because the
  check examined zero nodes and said nothing about it.
- A run with no file arguments exits 0 with no output, and a path that doesn't
  exist is skipped without a word unless it happens to end in `.md`. Both look
  identical to a run that checked everything and found it sound.
- The one exit code that does mean "routed, then not checked" is non-zero, so
  every zero-or-non-zero gate reads it as a defect. Consumers see a red step whose
  only explanation is a notice-level annotation saying the file was skipped.

What these share is that the run's verdict is produced by something that didn't
check, and the verdict is all the caller can see. A local run gives false
assurance about the CI run that actually gates the merge, and a CI failure can't
be told apart from a CI run that couldn't do its job.

## User Outcome

A document author who runs `shirabe validate` before pushing can trust a clean
result: it means every check that bears on the answer ran on every file named, so
the CI run will agree. When the author narrows a run, or hands it something it
can't use, the output names what went unchecked instead of reporting success.

A maintainer who wires the validator into CI, or a script that calls it, can
branch on the exit code alone and get three distinct answers: the documents were
checked and are sound, the documents were checked and something is wrong with
them, or the command couldn't do its job on what it was given. A red CI step then
points at the document or at the invocation, and nobody has to read annotation
text to find out which.

## User Journeys

### An author validates a narrowed set of checks before pushing

A skill author has just written a DESIGN by hand and runs the validator with only
the checks they care about, to keep the output short. Today the missing schema
line means none of their checks ran, and the run reports clean. After this work
the run either refuses to call the result clean or states plainly which checks it
didn't run, so the author finds the missing line before CI does.

### A finalising pull request removes the PLAN

An implementer's last pull request on a feature deletes the PLAN, as the workflow
prescribes, but leaves the PRD at In Progress and the DESIGN outside the current
folder. The lifecycle check in ready posture runs in CI. Today it passes. After
this work it reports the chain as unfinished, naming the documents that aren't at
their terminal state and the PLAN that's gone, so the merge is held until the
chain is actually closed.

### A CI job tells a broken document from a broken invocation

A maintainer of another repository calls the reusable validation workflow, and a
pull request turns it red. Today a typo in a changed-file path, a document with a
bad status value, and a legacy document the validator skips can all produce a
failed step, and two of them can produce a passing one. After this work the exit
code alone separates "the document is wrong" from "the command couldn't run on
this input", and the job can report each with its own message.

### A roadmap author asks for the diagram check by name

A roadmap author whose features don't have issues yet asks the validator to
reconcile the dependency diagram's colours against feature status. Today the check
examines nothing and the run answers that all checks passed. After this work the
author is told the check didn't apply to any node, or the check actually compares
the feature-keyed nodes, so a stale diagram stops passing for consistent.

## Scope Boundary

**IN:**

- The per-file validation run: what counts as a clean result when some checks
  were deselected, when an input couldn't be read, or when no input was named.
- The lifecycle check's handling of a chain whose PLAN has been removed while its
  upstream documents are still mid-flight.
- The roadmap diagram-versus-status check announcing, or removing, the case where
  it examined nothing.
- The exit-code vocabulary that separates checked-and-sound, checked-and-wrong,
  and could-not-run, plus the written contract that tells each consumer what to do
  with each code.
- The reusable validation workflow in this repository, so its step reports the new
  distinction rather than collapsing it.
- Tests that pin each of the above against the behaviour a caller sees.

**OUT:**

- The shared test-suite runner, the eval runner and how they signal a skipped
  suite. That work is happening separately; this feature adds validator tests but
  changes nothing about how suites are launched.
- Rewriting the validator's mode flags into subcommands. The tangled modes are a
  known design debt, and this feature fixes what a run reports without
  reorganising how a run is invoked.
- Migrating legacy documents that lack a schema line. This feature makes the skip
  honest; it doesn't sweep any repository's corpus.
- Changes to other repositories' CI or to branch protection. Callers in other
  repositories will see a behaviour change, which the pull request names, but
  their workflows are theirs to update.
- Directory arguments. A directory passed as a file is already refused with an
  error, so there's nothing left to change there.

## Open Questions

- Which exit code each outcome takes, and whether the code that today means "not
  checked" keeps its number or folds into another, is left to the PRD.
- Whether a narrowed run that omits a deciding check refuses outright or runs and
  states what it skipped is left to the PRD.

## References

- shirabe issues #363, #380, #388, #349 and #330, the reports this brief frames.
- `docs/decisions/DECISION-orphan-doc-passing-state-rule-2026-06-06.md`, the
  recorded rule the lifecycle gap sits next to.
