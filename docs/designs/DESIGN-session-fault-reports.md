---
schema: design/v1
status: Draft
problem: |
  A session that meets a fault in shirabe has no path from its run to shirabe's
  public tracker that keeps the person's work out of the text. Nothing in
  shirabe checks a text for names and copied lines, stores one outside koto's
  session store, reads a person's reporting setting, or asks a run about faults
  before it closes.
upstream: docs/prds/PRD-session-fault-reports.md
---

# DESIGN: Reporting a fault in shirabe from the session that met it

## Status

Draft

## Context and Problem Statement

The requirements ask for a report that leaves the person's machine only when
their setting allows it, only after two checks passed on exactly the text that's
sent, and without the run they were in noticing more than one question. Four
parts of shirabe have to change or grow for that, and each has a property that
gets in the way.

**koto records what it sees.** A gate's output, a default action's output and
free-text evidence all end up in the session's state log, and a session can be
copied to shared storage. A report's text, or a line noted about a fault, can't
pass through any of them. So the text needs a place outside koto and a rule for
every command that handles it.

**Runs end in many ways.** Five skills have a koto template of their own with
several endings each: `scope`, `deliver`, `execute` (which has two, one for a
coordinated plan) and `work-on`. The other skills that run in a koto session, apart
from `coordinate`, share one template with a single working state. They close
through `scripts/skill-session.sh`, which discards the text koto gives. "Ask once
before the run closes" needs one answer that holds for both kinds, and for a run
that works inside another one in the same session.

**The checks need more than patterns.** Keys, addresses and paths have a shape.
The name of a repository or a customer has none, and neither does a sentence that
describes one. The machine can list the names it knows. For the rest a second
reader is needed, which never saw the conversation, and its answer has to be
bound to the text it read.

**Reports come back in as issues.** What one session files, another session reads
later through `/work-on`, `/explore` or a script. That text comes from a stranger
and mustn't start work or be followed as an instruction until someone with rights
in the repository has read it.

What the pieces have to do together: note or write a report, check it, find out
whether the fault is already known, decide by setting and limits whether it goes
out, is held or is dropped, send it at most once, and hand the session back to
the step it left. A held report has to be findable later by the person or by a
decider they named, and a finding someone could misuse must never take the public
route.

## Decision Drivers

- **No text in koto.** Not in evidence, output, notes or messages; only a random
  id and fixed words.
- **What passed is what's sent.** The mechanical check, the reader's answer, the
  chosen place and the person's yes all have to be tied to one exact text.
- **Doubt holds.** A failure of any part leaves the text on the machine. No
  failure blocks the calling run.
- **One question per run,** on every ending the run reaches by its own answer,
  without more stops for the person and without a new tick where one can be saved.
- **No new instructions in SKILL.md or reference files,** apart from the marking
  where a skill tells a session to read an issue itself. The words come from koto
  or from a script.
- **The version the run uses.** koto templates and scripts come from the plugin's
  folder; the `shirabe` program comes from PATH and can be older. The report has to
  state the first, and the feature has to survive the second.
- **Nothing in `/coordinate` changes yet,** `scripts/misbehavior.sh` stays as it
  is, and koto itself isn't changed.
- **Testable without GitHub, a person or an agent,** on Linux and macOS, with a
  stand-in for each.
- **Few GitHub calls,** and at most 60 seconds for a send.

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
