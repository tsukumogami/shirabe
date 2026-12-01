---
schema: design/v1
status: Draft
problem: |
  When a session driven by shirabe's skills does something wrong, nothing in
  the toolkit asks it where it learned the wrong usage, and nothing stops the
  finding from being closed by correcting that one session's memory, brief
  or standing rule. The fix then lives only in the workspace that applied it:
  a fresh session in another workspace reads the same skill text, tool
  output, template or document and repeats the mistake. Every adopter
  inherits the gap, and every other delivery fix passes through it.
---

# DESIGN: Closing a misbehavior finding at its source

## Status

Draft

## Context and Problem Statement

A coordinator launches its workers the wrong way. Someone notices, and the
fix lands as a line in the brief its successor is handed. The successor
behaves. A coordinator started later in a workspace set up fresh with the
released tools reads the same `coordinate` skill text the first one read,
gets no brief line, and launches its workers the wrong way again. The skill
text the first coordinator learned from never changed, so the fix never
left the workspace that wrote it.

A second case is live as this design is written. Sessions chain a `koto
next` after a check with `;` or `&&`, so a check that fails still ticks the
workflow on. A line in each brief holds it for now: run the check as its own
command, read its exit, and tick only on a pass. That line is a stopgap. The
source is the product text that shows the chained form, and until that text
changes every session that wasn't handed the line can do it again.

Both cases fail the same way. A finding about a session's behavior has three
parts that matter after it closes: what the session itself says it read and
inferred the wrong usage from, the product change that removed that source,
and any local correction applied in the meantime. The toolkit records none
of the three. A coordinator's record keeps Standing rule rows with a Source
(`state-stored-set.sh --standing rule`, read through `--rules`), and a rule
it can't trace is written `inferred`, but that answers "why do you follow
this rule", not "where did you learn the wrong thing, and what fixed it".
`/work-on` keeps a findings ledger in `verdict_ledger.json`, but its findings
are a review panel's findings about a diff, raised and closed by reviewers
inside one run. Neither has a place for a finding about a session's
behavior, an account given by the session that misbehaved, or a closing
rule that tells a product fix from a local one.

So there is no step that asks, and no record that would show the answer.
Nothing refuses to close a finding whose only change is a memory note, a
brief line or a standing rule, and nothing can count how many findings
closed that way. The fix this design shapes lands in the `coordinate` and
`work-on` skills, which every adopter receives. This workspace's findings
are its first test, but the step has to work, and its evidence has to hold,
in a workspace set up fresh with the released tools and none of this
workspace's rule files.

The design settles three things the requirement leaves open: how the
session that misbehaved is asked where it inferred the wrong usage, and how
its answer is recorded; where findings are tracked and what a finding record
holds; and the closing step in `coordinate` and `work-on` that asks, traces
the source and refuses to close on a local change alone. It also says how a
reviewer reproduces each piece of evidence from a fresh workspace, and how
the share of findings closed only locally is read over four weeks.

### What a finding is here

A misbehavior finding is an observation that a session acted against what
its task called for, in a way a fresh session given the same task could
repeat: it launched workers wrongly, ticked a workflow on a failed check,
skipped a step its skill names. It is not a review finding about a diff
(the findings ledger's), not a CI failure, and not a defect in the code a
session wrote. One finding can have more than one source.

## Decision Drivers

- **The fix lands in the product.** A finding closes only on a change to a
  skill, tool, template, default or document that every adopter receives,
  with a pull request in the repository the source lives in. A change to a
  session's memory, a brief or a standing rule is at most a stopgap, and is
  recorded as one, beside the product fix.
- **The session's own account.** Where the wrong usage was learned is what
  the session that misbehaved says it read, recorded as its words, not the
  coordinator's guess. A coordinator's own reading is recorded as that, and
  marked so.
- **Works in a fresh workspace.** Every step, check and record works with
  the released tools in a workspace set up fresh, with no rule file, memory
  or brief line of this workspace. A reviewer can reproduce each piece of
  evidence there.
- **Reuse before adding.** The coordinate record, its Standing rows and
  their Source grammar, koto's decision record, `shirabe question` and the
  findings ledger already exist. A new structure has to earn its place over
  each.
- **Sources outside shirabe.** A source can be a koto template, niwa's
  output, or a document in another repository. The record has to name it
  and wait on a pull request there, without shirabe writing to that
  repository.
- **Readable over a window.** The share of findings closed in a four-week
  window with only a local change has to be readable from the record, not
  from someone's memory of it.
- **Public text.** A finding record can be read on a public host. It never
  carries a host path, a credential, a private repository's name or a
  session transcript.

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
