---
schema: design/v1
status: Draft
problem: |
  A coordinator has two ways to handle a question from below: settle it or pass
  it up. Nothing records "this is yours to decide", nothing reads whether a
  question on its way to a person asks for a decision the lane's manager should
  make, and three workflow steps go to the owner by construction. The texts that
  brief and guide a manager also tell it to ask. So decisions about one lane
  reach the owner, who has less evidence than the manager that asked.
upstream: docs/prds/PRD-tactical-decisions-stay-with-manager.md
---

# DESIGN: Tactical decisions stay with the manager

## Status

Draft

## Context and Problem Statement

A coordinator running a lane is its manager. The one that dispatched it is its
director. Six decisions about a lane belong to the manager: whether a pull request
or issue is reviewed, merged, closed or left open, the order of the work, and who
does it. Today those decisions travel up, for reasons spread over four layers.

**The text.** `render-brief.sh` writes "merge only after the coordinator's own
message clears that pull request" into every brief whose grant doesn't include
merging, a coordinator's brief included. `SKILL.md` and `loop.md` describe a
director as a relay for what its managers can't decide. Step 3 of
`references/question-procedure.md` lists the grounds that send a question up and
never says which questions shouldn't be asked.

**The question commands.** `crates/shirabe/src/question/` can raise a question,
settle it, pass it up and withdraw it. A director's decision step in the coordinate
template offers `settle`, `escalate` and `hold`. Settling picks an option, so it
can't say "decide this yourself" without a false answer, and koto refuses a
session's answer once the question waits on a person. Passing up needs the
director's own undecided attempt, which is false when it isn't in doubt. The one
command that can close a question from above, `withdraw --moot`, leaves no answer,
and `koto_facts` in `state-decision.sh` stops on a closed question with none. The
run that holds the question then goes round between `decision_answer` and
`decision_next` for good (#2835).

**The gate on the way up.** `need-check.sh` tests a need before the coordinate
template surfaces it, but `shirabe question raise` and `pass-up` don't look at what
a question asks for. A merge question addressed to the owner is accepted from any
session. The authority that would show the manager may take the step can be read
live with `niwa authority check`, and only the coordinate scripts read it.

**The steps that ask a person by construction.** `origin_hold` puts a result it
can't tie to its worker to the owner even when GitHub shows the work merged, and
holds the whole run until the answer comes. An accepted result is then processed
for whichever worker reported last, because `coord-log.sh unit` recognises a leg's
report only when it arrives from `wait_leg` (#2971). `settle` refuses any question
with the ground `changes-scope`, including one about a brief the manager wrote
itself.

The design has to change all four without adding to what any session may do. The
merge gate, the grant, GitHub's own rules and the review of a verdict by someone
else all stay where they are.

## Decision Drivers

- **No grant widens and no gate weakens.** Deciding is separate from taking the
  step. Every change has to name the check that still decides the step.
- **The owner's answer is only ever the owner's.** Whatever closes or moves a
  question the owner was asked, the record must show who did it and leave the
  owner's answer empty.
- **A person's matters keep their speed.** A credential, an access request and a
  step denied to everyone reach the owner in no more commands than today.
- **What is declared decides, never prose.** A check that reads wording can be
  talked round, and it misfires on questions that only mention a merge.
- **A failed reading is not permission.** It isn't a reason to ask the owner
  either, unless no one else is left to ask.
- **Wording first.** Text can ship on its own and helps every running lane at its
  next brief. Template changes wait for other work on the same files.
- **Runs outlive releases.** Questions and runs opened before a change have to work
  after it, and koto stores question content once and never edits it.
- **shirabe only.** koto and niwa stay as they are. Where a change there would help,
  the design names it.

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
