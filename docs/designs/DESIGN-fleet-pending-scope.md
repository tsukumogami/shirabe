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

### Decision 1: How the tree spans machines

Delegated to /decision.

koto records a dispatch only on the child, as a `dispatched-by` link in the
child's own context. Links, anchors and decision records sync to the shared
bucket, keyed by workspace prefix and session, and reads of a named session work
across machines, but every read that enumerates sessions scans only the local
store. The minute-long reads come from sweeping every prefix, so nothing on the
hot path may enumerate the store. koto's holder-and-reports design already
planned a bucket-side `dispatched/` pointer under the dispatcher; only its local
half shipped.

Key assumptions:

- A healthy bucket answers a request in tens of milliseconds; if not, the walk
  names more branches as not read and a cached member set becomes required.
- Fleet trees stay about four levels deep; deeper trees reach the walk's
  request cap and the excess is named as not read.
- The credentials that already write pointers under another session's prefix
  can write `dispatched/` and `aimed-from/` there too.

#### Chosen: Dispatcher-side children pointers, walked down from the position

Each child anchor writes a pointer under its dispatcher's anchor in the bucket,
`<dispatcher>/ctx/koto/dispatched/<child>`, with body `{v, holder_session_id,
machine, at}`, beside its own `dispatched-by` link, which stays the authority.
The write uses the shape koto already ships for `continued-by` and `holds`: a
direct cross-prefix write, an owed mark when it fails, and an ensure step on the
child's next koto command. Raise and pass-up run the ensure first and refuse
while the pointer is owed and the bucket answers, so no question can exist that
its dispatcher can't reach. A pointer is written only for the dispatcher named
in the anchor's creation event; koto's own successor anchors (`-sN`) are
followed by their deterministic names, so routing reaches the live owner (R30).

A dispatcher-side "expected" pointer `{state: expected, machine}` is written
whenever the dispatcher's machine takes part in a launch or an adoption, and
niwa checks the koto version at dispatch, so a child on an older version is
named as not read on its machine (R15).

When an answer is filed at a session other than the raiser, the answering
command also writes an `aimed-from/` pointer under the raiser, a location hint
only: koto still decides openness on every read from the actual answer entries,
so a missing hint leaves a question open, never wrongly closed. The listing also
reads its own ancestors' answer areas once per listing.

One koto walk backs every scoped read: the listing, coordinator reports, gates
and the routing lookup. It walks down level by level, about six or seven
parallel rounds at depth four, with a 3-second request timeout, a 10-second
deadline per subtree and 20 seconds per listing. A stalled node marks itself and
everything below it as not read without holding up its siblings, and the walk
returns `{items, unread[]}` with unread parts grouped by machine, so no consumer
can count an unread part as zero (R3, R5, R14, R16, R25). Its cost grows with the
subtree, not the store, and every write happens inside commands sessions already
run (R27).

#### Alternatives Considered

- **Per-session summary records in the bucket**: a summary each session
  publishes and readers fetch per member. Rejected: it can't find a subtree's
  members without scanning the store, and placed under the dispatcher it is the
  chosen pointer with a larger body. Its question summary stays an optional later
  optimisation.
- **Per-machine tree snapshots**: each machine publishes its part of the tree,
  periodically or on every write. Rejected: koto and niwa have no daemon, so a
  timer depends on an agent keeping it alive (against R27); a root-keyed snapshot
  drops an adopted subtree's remote descendants without naming them; and a quiet
  machine with an owed write serves wrong answers unnamed.
- **Peer query**: the listing asks each machine directly. Rejected: koto and niwa
  have no listener, no peer addressing and no host-to-host authentication, and
  sleeping or NAT'd machines would turn every listing into a reachability
  problem.

### Decision 2: Where a session's place in the tree is fixed

Resolved inline.

koto takes a new anchor's dispatcher from `KOTO_DISPATCHER_ANCHOR` in the launch
environment and never reads a later `dispatched-by` link on an anchor. niwa
passes the launching shell's value through, so a lane successor records its
predecessor, and a retask lets the caller's value in.

Key assumptions:

- Every launch the fleet uses goes through niwa or shirabe's launchers, except a
  hand-run `claude respawn`, which the start hook's correction covers.
- niwa's per-dispatch launch record lasts as long as the dispatch.

#### Chosen: Launchers set the dispatcher at launch, plus an explicit adoption link

The successor launch sets `KOTO_DISPATCHER_ANCHOR` to the predecessor's
recorded dispatcher, read with `koto session origin`, and records `continues` as
today, so the successor is under the lane's owner (R7). Every restart path
(resume, retask, a copy in place of a session) restores the dispatcher from
niwa's launch record, as `niwa resume` already does, and retask stops passing the
caller's value (R10, R22). For a session started outside niwa, the start hook
compares the recorded dispatcher with the launch record and writes the correction
with an old/new entry (R11). An owner-placed adoption writes an `adopted-by`
link, which koto reads as a dispatch edge (R2).

#### Alternatives Considered

- **koto follows `continues` forward in the walk**: fixes a lane's scope after
  handovers but leaves the recorded dispatcher wrong (against R7) and doesn't
  touch restarts.
- **koto honours every later `dispatched-by` link on an anchor**: lets any session
  re-parent another, the same class of fault as the respawn rewrite.

### Decision 3: How the question lifecycle is recorded

Resolved inline.

The decision record is the one place every machine already reads for a
question, and its events sync with it.

Key assumptions:

- koto's event model admits new kinds without breaking older readers, which see
  an unknown kind and keep the question's last known state.
- The prerequisite fixes for moot on a retired raiser and for withdrawing with a
  reason land first, and their event shapes are reused.

#### Chosen: New koto decision events, written by shirabe commands

Each lifecycle change is an event on the question: `carried` (the question now
waits under another session, a replacement run or the dispatcher on retire,
naming the old and new holder and the reason; the raiser is unchanged; R20, R21,
R28); `moot` (a reason and an optional superseded-by reference, no option; R23);
and `settled-on-intent` (the owner's quoted words, the time, the relaying session
and a link to where the owner said them, overridden by a later verified answer;
R19). The raise event carries a `key` naming the unit and the decision; shirabe's
`raise` refuses a key already open in the same tree unless the raising links to
it with `links-to` (R24). shirabe's commands write the events, and listings read
them.

#### Alternatives Considered

- **shirabe-side lifecycle records**: a second record to sync across machines and
  keep consistent with koto's open state.
- **Re-raising the question under its new holder**: loses the original raiser and
  the question's age, and duplicates it (against R24).

### Decision 4: Verified owner answers across machines

Resolved inline.

The harness record that proves the owner's pick exists only on the machine where
the owner picked.

Key assumptions:

- Only `shirabe question answer` writes an answer event with a verification
  block.
- The shared store is written only by the owner's own sessions and machines.

#### Chosen: Verify on the answering machine and carry the result in the answer event

`answer` reads the stored question content from the shared store, finds the
question-tool call in the answering machine's harness record, and koto checks the
call's text and labels against the stored content, as it does on one machine
today. On a match the answer event carries a verification block: the answering
machine, the harness session, the call pointer, and a digest of the stored
content checked. A reader on any machine counts the answer as verified when the
block is present and the digest matches (R12, R18).

#### Alternatives Considered

- **Answer only on the raising machine**: contradicts R12.
- **Re-verify on read**: the reader can't see another machine's harness record.

### Decision 5: The scoped read shirabe uses

Resolved inline.

Today shirabe composes a machine-wide owner read with a local subtree read.

Key assumptions:

- Decision 1's walk fits the 10-second read bound.

#### Chosen: One koto read combining the owner filter with the subtree

koto accepts `--person owner` and `--at <position>` together on
`decisions open`, served by decision 1's walk, returning per question the raising
machine, its age, the session waiting on it, its lifecycle kind and whether its
raising run has ended, plus the unread parts by machine (R1, R6, R26). shirabe's
`pending`, `render --person owner` and the coordinate skill's report all call it.
`answer`, `settle` and `withdraw` read only the question's record and the chains
of the raiser, the addressee and the closing session (R33).

#### Alternatives Considered

- **shirabe composes the two reads itself**: one of them is machine-wide, and
  each consumer composes them its own way, which is how reports drifted from the
  listing.

## Decision Outcome

The five decisions fit as layers. koto keeps one tree for the whole fleet, built
from pointers each child writes under its dispatcher in the shared bucket and
walked down from wherever a session asks (decision 1); the launchers make sure
every pointer names the right dispatcher in the first place, whether a session is
dispatched, handed over, restarted, copied or adopted (decision 2). Questions live
in koto's decision record, which already syncs, and every change to a question,
carried, moot, settled on intent or linked as a duplicate, is an event on that
record (decision 3), so a reader on any machine sees the same state; an owner
answer carries proof of the pick from the machine where it was made (decision 4).
shirabe stops computing trees and calls one koto read that returns a subtree's
open owner questions with their machine, age, waiting session and kind, and the
parts not read by machine (decision 5).

The result meets the PRD's central demand: one tree, read the same way by the
listing, routing, reports and gates, crossing machines, surviving handovers and
restarts, and maintained entirely by commands sessions already run. One case is
outside any design that doesn't scan the store: a machine running only an older
koto, started from its own shell with nothing done on the dispatcher's side,
can't be named as not read. That limit is stated under Consequences.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
