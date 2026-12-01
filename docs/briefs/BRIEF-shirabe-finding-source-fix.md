---
schema: brief/v1
status: Accepted
problem: |
  When a session does something wrong, nothing asks it where it learned the
  usage, and a finding can close on a fix to that session's memory or brief
  alone. A fresh session elsewhere reads the same skill text, tool output,
  template or document and repeats the mistake.
outcome: |
  A misbehavior finding is closed by changing the skill, tool, template or
  document the session learned the wrong usage from, so a fresh session in any
  workspace gets it right. Correcting that one session's memory or brief is at
  most a stopgap, recorded beside the product fix.
---

# BRIEF: Shirabe Finding Source Fix

## Status

Accepted

## Problem Statement

A coordinator that launches its workers the wrong way gets corrected with a
line in its successor's brief. The next coordinator, started in a fresh
workspace, never sees that brief, reads the same skill text the first one
learned from, and makes the same mistake. The fix lived in one workspace's
memory while the source that taught the behavior never changed.

Nothing in the coordinate or work-on skills asks the misbehaving session
where it learned the usage, records what it says, or refuses to close the
finding until the product changes. Every adopter of the skills inherits the
gap.

## User Outcome

When a session misbehaves, the finding records the session's own account of
where it inferred the wrong usage, the product change that removed that
source (a pull request in the repository the source lives in), and any local
stopgap named as one. The finding can't close on a memory, brief or standing
rule change alone.

## User Journeys

### A reviewer reads a finding's record

A reviewer takes a misbehavior finding after this lands and reads its record.
They see the session's account of where it learned the usage, the product
change that removed that source, and any local stopgap named as one.

### A reviewer checks it from a fresh workspace

A reviewer in a workspace set up fresh with the released tools closes a
finding through the coordinate skill. They see it ask the session where it
learned the usage and refuse to close on a memory or brief change alone. A
fresh session given the same task doesn't repeat the mistake.

### A reviewer reads the share over four weeks

A reviewer reads the misbehavior findings closed in a four-week window and
finds no more than a quarter fixed only in memory, briefs or standing rules.

## Scope Boundary

**In scope:**

- How the session that misbehaved is asked where it learned the usage, and
  how its answer is recorded.
- Where findings are tracked and what a finding record holds.
- The closing step the coordinate and work-on skills carry, including sources
  that live outside shirabe (koto, niwa, a document in another repository).
- How the four-week share of local-only fixes is read.

**Out of scope:**

- Fixing any particular misbehavior; each finding's product fix is its own
  change.

## Downstream Artifacts

- `docs/designs/DESIGN-shirabe-finding-source-fix.md`, the design that picks
  this framing up.
