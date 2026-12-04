---
schema: design/v1
status: Draft
problem: |
  The pending listing scopes by koto's dispatch record, and that record is
  per-machine, follows a successor's launch environment to its finished
  predecessor, and is rewritten by restarts; the listing itself reads every
  owner question on the machine. Scope, routing and question lifecycle have to
  follow one tree that spans machines, handovers and restarts, with every rule
  enforced by koto, niwa and shirabe rather than by agents.
upstream: docs/prds/PRD-fleet-pending-scope.md
---

# DESIGN: Fleet-wide pending scope

## Status

Draft

## Context and Problem Statement

`shirabe question pending` builds its list from two koto reads. `koto decisions
open --person owner` returns every owner question in the machine's local store,
whichever tree raised it, and `koto decisions open --at <position>` returns what
is open at and below a position, computed by koto from its local dispatch
record. koto accepts exactly one of the two flags, so no read answers "owner
questions under this session". `render --person owner` has the same scope, and
the coordinate skill reads `open --at` directly, so both inherit these limits.

The dispatch record has three faults the PRD's requirements address:

- **Per machine.** Links, anchors and decision records sync to koto's shared
  store, and reads of a named session (`origin`, `decisions show`/`list`) already
  work across machines, but every read that enumerates sessions (`open --at`,
  `open --person`, `hierarchy`, `chain`, `reports`) reads only the local store.
  So a coordinator on one machine never sees a session started on another (the
  PRD's R3 and R5 require that it does).
- **Handovers.** koto fixes an anchor's dispatcher when the anchor is created,
  from `KOTO_DISPATCHER_ANCHOR` (else `KOTO_ANCHOR`) in the launch environment,
  and a later `koto session link --dispatched-by` on an anchor is never read.
  niwa passes the launching shell's `KOTO_DISPATCHER_ANCHOR` through. A
  successor is launched from its predecessor's shell, so it records the
  predecessor (R7 requires the lane's owner instead). koto's below-walk follows
  the `continues` relation only backward, and shirabe's own descent walk not at
  all, so a lane's earlier workers drop out (R8).
- **Restarts.** `niwa resume` restores the original dispatcher from niwa's
  launch record; `niwa retask` lets the caller's `KOTO_DISPATCHER_ANCHOR` in;
  `claude respawn` is outside niwa altogether; and a retask can start a copy with
  a new session id (R10, R11, R22).

On top of scope, the PRD requires a question lifecycle the record doesn't have
today: an open owner question survives its raiser finishing, being archived or
being replaced, and moves to the raiser's dispatcher on retire (R20, R21, R28);
it can be closed as moot with a reason (R23) or as settled on the owner's
relayed intent (R19); a raiser-supplied key de-duplicates it (R24); its record
carries its settlement kind to every machine (R19); and an answer picked on any
machine, in a foreground or an attached background session, is verified only
when picked in the prompt rendered for that question (R12, R18). Routing has to
use the same tree (R30, R31), answers and settles have to stay bounded at 50 or
more anchors (R33), and every part of a scope that couldn't be read within 10
seconds per read and 20 per listing has to be named and never counted as zero
(R14 to R16, R25). R27 requires all of it to be done by the product, with no
step an agent has to remember.

Several faults are already being fixed on their own issues and are
prerequisites here, not part of this design: the attached-background answer on
one machine, withdrawal with a reason for a question decided outside the
prompt, moot handling for a retired raiser, pass-up routed to a finished
predecessor, settle timing out on long chains, and three related fixes. The
design builds on their merged behaviour.

## Decision Drivers

- **One tree everywhere.** The listing, the routing of raise and pass-up, a
  coordinator's report and every gate must read the same tree record (R25, R30),
  so a fix in one place can't leave another reading the old tree.
- **Cross-machine by default.** The tree must include sessions on every machine
  the fleet runs on, with a part that can't be read named per machine (R3, R14).
- **Deterministic in the product.** Placement, carrying questions across
  handovers, replacements and retirements, and every settlement kind are written
  by commands and launchers on every run (R27).
- **Bounded reads.** 10 seconds per read, 20 per listing, and answers and
  settles bounded at 50 or more anchors (R16, R33). The shared store already has
  reads of up to a minute, so the design can't add enumerations of the whole
  store to the hot path.
- **Compatible rollout.** Machines on earlier versions are reported as not read,
  never silently skipped (R15), and existing records are corrected only as
  sessions next start, restart or hand over (R11).
- **Verified answers stay strict.** An answer counts as the owner's only when
  picked in the prompt rendered from the stored question's exact text and labels
  (R12), wherever the prompt runs.
- **Small surface per repository.** koto owns the record and the scoped reads;
  niwa and shirabe's launchers set the dispatcher at launch; shirabe owns the
  listing, the prompts and the lifecycle commands.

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
