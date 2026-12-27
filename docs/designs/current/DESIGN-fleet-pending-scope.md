---
schema: design/v1
status: Current
problem: |
  The pending listing scopes by koto's dispatch record, and that record is
  per-machine, follows a successor's launch environment to its finished
  predecessor, and is rewritten by restarts; the listing itself reads every
  owner question on the machine. Scope, routing and question lifecycle have to
  follow one tree that spans machines, handovers and restarts, with every rule
  enforced by koto, niwa and shirabe rather than by agents.
decision: |
  Each session writes a pointer under its dispatcher in the shared bucket, and
  one bounded koto walk down those pointers serves the listing, routing, reports
  and gates across machines, naming by machine whatever it can't read; routing
  sends a question to the raiser's live owner and refuses a recipient outside its
  tree. koto and niwa fix each session's dispatcher on every start: koto moves a
  successor under the lane's owner when it records continues, and niwa restores
  restarts from its launch record, with an explicit owner-typed adoption.
  Question lifecycle changes (carried, moot, settled on intent) are events on
  koto's decision record, and an owner answer carries an attestation signed on a
  machine the owner trusts. It's the smallest build that meets the PRD; further
  protections are deferred with named triggers.
rationale: |
  Children pointers are the only shape whose cost grows with the subtree rather
  than the store, and they extend mechanisms koto already ships; snapshots need a
  daemon and lose moved subtrees, and peer queries need a listener. Fixing
  placement in koto and niwa code that runs on every start keeps it out of any
  agent's memory. Keeping the
  lifecycle on the decision record gives every machine one source of truth, and
  a signed attestation is the only way another machine can trust a pick it can't
  see.
upstream: docs/prds/PRD-fleet-pending-scope.md
decision_provenance: inline-resolved
---

# DESIGN: Fleet-wide pending scope

## Status

Current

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

Beyond scope, the record has no question lifecycle (the PRD's R19 to R24 and
R28), verifies an answer only on the machine that recorded it (R12, R18), and
nothing bounds its reads to the PRD's 10 seconds per read and 20 per listing
(R14 to R16, R33). R27 requires every one of these to be done by the product,
with no step an agent has to remember.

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

Delegated to /decision. Settled there, and final: children pointers.

The choice was weighed with a validator for each alternative; its reasoning
follows.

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
  can write `dispatched/` there too.

#### Chosen: Dispatcher-side children pointers, walked down from the position

Each child writes a pointer under its dispatcher's anchor in the bucket, using
the cross-prefix write, owed mark and ensure step koto already ships for its
`continued-by` and `holds` pointers. One koto walk, down those pointers from
wherever a session asks, backs every scoped read, the listing, reports, gates and
routing, and returns what it read plus the parts it couldn't, by machine (R3, R5,
R14, R16, R25, R30). The walk verifies every pointer against the child's own
dispatcher record before trusting it. Its cost grows with the subtree, not the
store, and every write happens inside commands sessions already run (R27). The
same tree answers routing: a raise or pass-up with no named recipient goes to
the raiser's live owner on it (R30), and one naming a recipient outside the
raiser's tree is refused (R31). The pointer shapes, the verification rule and
the walk's rounds and deadlines are specified in Solution Architecture.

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

- Every session in a niwa workspace starts with niwa's start hook, which niwa
  installs in the workspace's settings; a session started elsewhere, or with
  hooks turned off, is the known limit named under Consequences.
- niwa's per-dispatch launch record lasts as long as the dispatch.

#### Chosen: koto and niwa fix the dispatcher at start, plus an explicit adoption link

No step here is a skill's or an agent's to remember; each is code that runs on
every start:

- **Handover (R7).** A successor records `continues <predecessor>` when its
  run opens, as today. koto, on recording that link, sets the successor's
  dispatcher to the predecessor's current dispatcher and writes a
  `dispatcher-corrected` entry naming the old and new. So whichever launcher
  started the successor, and whatever its environment said, it lands under the
  lane's owner.
- **Restarts (R10, R22).** niwa's resume, retask and any copy in place of a
  session restore the dispatcher from niwa's launch record, as `niwa resume`
  already does; retask stops passing the caller's value.
- **Starts outside niwa's launchers (R11).** niwa's start hook compares the
  recorded dispatcher with niwa's launch record on every session start and
  writes the correction, with an old/new entry, when they differ. With no launch
  record, the dispatcher is left as it is, as R11 says.
- **Adoption (R2).** An owner-placed adoption writes an `adopted-by` link, which
  koto reads as a dispatch edge.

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

koto writes each event's writing session from its own anchor, never from the
caller's arguments, and readers honour an event only from a writer the rule for
its kind allows; any other is shown as an anomaly on the question, which stays
open:

- `carried` from the raiser, a session on the raiser's dispatcher chain, or the
  replacement run's open step for the same work, and only to a session in the same
  tree.
- `moot` from the raiser or a session on its dispatcher chain.
- `settled-on-intent` only from the root of the question's own tree, with the
  owner's quoted words and a link to where the owner said them. The owner ruled
  that it may close an owner-reserved question. It always shows as settled on the
  owner's intent, distinct from a verified answer, in every listing; a gate treats
  it as closed and reports its kind; and a later verified answer replaces it.

Lifecycle events are not signed in this design. Writer rules stop an honest
session closing a question it shouldn't; they don't stop a hostile session that
names itself as an allowed writer. Signing them, an append-only hash chain and a
"closed since you last looked" view are deferred until use shows a wrongful
close (see Deferred work). The words in a `settled-on-intent` event are recorded
as the relaying session gives them; the product can't check that the owner said
them, which is a known limit named under Consequences.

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

- Every session in the fleet can write the shared bucket, including autonomous
  sessions that read untrusted content, so nothing that decides whose answer
  counts may rest on a writer's honesty.
- The owner enrolls each machine they answer from once, by a command run in a
  session they started.

#### Chosen: Verify on the answering machine and carry a signed attestation

`answer` reads the stored question content from the shared store, finds the
question-tool call in the answering machine's harness record, and koto checks the
call's text and labels against the stored content, as it does on one machine
today. On a match koto signs an attestation with the answering machine's key,
covering the question identity, the chosen option, the stored content's digest
and the time, and writes it on the answer event with the machine and the harness
session. The signing key is an Ed25519 key kept in the machine's local koto
configuration, readable only by the owner's account.

The trust anchor is not in the bucket. Each machine keeps the list of trusted
machine keys in its own local configuration, changed only by `koto owner trust`,
which runs only in a turn the owner typed (the same person-turn guard the
question prompt uses). Enrolling a new machine is done once on each machine the
owner uses. A reader counts an answer as verified only when the signature checks
against a key its own machine trusts and the digest matches the stored content;
a missing, unsigned or failing attestation reads as an unverified answer, never
as the owner's (R12, R18).

Each attestation carries the answer's sequence on the question, and the latest
verified answer wins; a replayed attestation for another question or option
fails its binding. Removing a machine from the trusted list makes every answer
it signed read as unverified, earlier ones included, because the signing time is
the machine's own claim and a compromised machine can backdate it. Those answers
are shown with the machine as signed by a removed machine, so the owner can
re-answer the ones still in effect. A reader on a version
without this change never counts any answer as the owner's for a gate, and gates
run on the current version.

#### Alternatives Considered

- **An unsigned digest of the checked content**: any session can compute it, and
  it isn't bound to the chosen option, so a forged block would pass as the owner's
  answer.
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
walked down from wherever a session asks, which also decides where a question
is routed (decision 1); koto and niwa make sure every pointer names the right
dispatcher in the first place, whether a session is dispatched, handed over,
restarted, copied or adopted (decision 2). Questions live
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

### Overview

koto keeps the fleet's tree in the shared bucket as pointers each session writes
under its dispatcher, and serves every scoped read and every routing decision
from one bounded walk over those pointers. koto and niwa fix every session's
dispatcher when it starts. Questions keep their life on koto's decision record
as events: carried, moot, settled on intent, and answers verified on any machine
the owner trusts. shirabe's question commands call one koto read and render what
it returns, with no tree logic of their own.

### Components

- **koto: the dispatcher record.** A session's dispatcher is the latest of three
  records on the session's anchor: the dispatcher named in the anchor's creation
  event; a `dispatcher-corrected` entry naming the old and new dispatcher,
  written by koto when the anchor records `continues` (R7) and by niwa's start
  hook from niwa's launch record (R11); and an `adopted-by` link, written only
  by the adoption command in a turn the owner typed (R2).
- **koto: the anchor is the place (R32).** Pointers are written for anchors,
  never for workflow sessions. One anchor per harness session holds every
  workflow it drives through its existing `holds` pointers, so starting,
  finishing or replacing a workflow run never changes where the session sits.
  The walk reaches a session's questions through its anchor's `holds`.
- **koto: children pointers.** Whenever an anchor's dispatcher record changes
  (creation, correction, adoption), koto writes
  `<dispatcher>/ctx/koto/dispatched/<child>` with `{v, holder_session_id,
  machine, at}`, as a conditional create that never overwrites; an owed mark and
  an ensure step on the session's next command repair a failed write, and raise
  and pass-up refuse while a pointer is owed and the bucket answers. A pointer
  under an earlier dispatcher fails verification and is ignored. On its first
  run after the upgrade on each machine, koto's store migration writes the
  pointer for every local anchor that has a dispatcher, so sessions that predate
  the change are in the tree without running anything.
- **koto: the walk.** One function replaces the local `origin::below` scan and the
  local enumerations behind `decisions open --at`, `open --person`, `hierarchy`
  and `reports`. From a position it walks down level by level (about six or seven
  parallel rounds at depth four), trusting a pointer only when it matches the
  child's current dispatcher record, validating prefix, ids and body size,
  bounding fan-out and depth, and tracking visited nodes. Each request times out
  at 3 seconds, each subtree at 10 and the listing at 20; when the listing
  deadline fires mid-round, every node not yet read is named unread with its
  machine (or "machine not known" when no pointer for it was read), and a stalled
  node never holds up its siblings. It returns `{items, unread[]}`.
- **koto: routing (R30, R31).** Raise and pass-up resolve their recipient on the
  same record. With no named recipient, the recipient is the raiser's current
  dispatcher; when that session has ended, koto follows its `continued-by`
  pointer to the live successor, and when there is none, climbs to the next
  dispatcher, so a question never lands on a finished predecessor. A named
  recipient is accepted only when climbing its dispatcher chain and the raiser's
  reaches the same root, or when it is `person:owner`; anything else, including
  a name no anchor resolves to, is refused with the recipient named. Climbing
  reads named sessions only, so it is bounded by depth, not by the store.
- **koto: question events.** New event kinds on the decision record: `carried`,
  `moot`, `settled-on-intent`, and a `key` and `links-to` on raise; `answer`
  carries a signed attestation. koto writes each event's writing session from its
  own anchor, and readers apply the writer rules in decision 3. Answers are
  written beside the raiser, as koto does today, so the raiser and every listing
  find them by reading the raiser's record on any machine.
- **koto: answer trust (R12, R18).** `koto owner trust`, which runs only in a
  turn the owner typed, generates the machine's Ed25519 key and edits the
  machine's local list of trusted machine keys. koto signs an answer's
  attestation with the machine key and checks it on every read.
- **koto: bounded writes (R33).** `answer`, `settle`, `withdraw` and the lifecycle
  commands read only the question's record and the chains of the raiser, the
  addressee and the closer.
- **koto: gates.** Gates that count open owner questions call the walk, report
  unread parts as unknown, report a question settled on intent by its kind, and
  refuse to run on a koto version without this change.
- **niwa: launch and restart.** `niwa dispatch` passes `KOTO_DISPATCHER_PREFIX`
  beside `KOTO_DISPATCHER_ANCHOR` and refuses to launch onto a machine whose koto
  lacks the change, naming the version (R15); `niwa retask`, `niwa resume` and
  any copy in place of a session restore the dispatcher from the per-dispatch
  launch record instead of the caller's environment (R10, R22); niwa's start hook
  writes the correction (R11).
- **shirabe: adoption.** A new adoption command writes `adopted-by`, refused
  outside a turn the owner typed.
- **shirabe: question commands.** `pending`, `render --person owner` and the
  coordinate skill's report call koto's combined read and render items and unread
  machines, escaping and capping every field from another session and passing it
  to agents marked as untrusted data. `raise` checks the key (R24); `answer`
  verifies across machines; `withdraw --moot`, `settle --on-intent` and the
  retire and replacement steps write the lifecycle events.
- **shirabe: how the list renders (R29, R26).** `pending` groups by each item's
  `waiting_on`: first "Waiting on the owner" (`person:owner`), then "Passed up to
  you" (this session's anchor), then everything else below, each under its own
  heading and marked empty when it has none. Each item names its raiser; when
  `raiser_ended` is true the raiser is shown as finished or retired, and the item
  stays answerable or settleable there. A question settled on the owner's intent
  shows under its own heading as settled on their intent, never as answered.

### Key Interfaces

- `koto decisions open --person owner --at <position> --format v1` returns
  `{v, items: [{identity, question, raised_by, machine, age_seconds,
  waiting_on, kind, raiser_ended, key, links}], unread: [{machine, part,
  reason}]}`. `waiting_on` is `person:owner` or `session:<anchor>`. An unread
  part is never empty.
- Pointer body under `dispatched/`: `{v, holder_session_id, machine, at}`.
- Event shapes on the decision record: `carried {from, to, reason}`, `moot
  {reason, superseded_by?}`, `settled-on-intent {words, at, relayed_by,
  source_link}`, raise `{..., key, links_to?}`, answer `{..., attestation:
  {machine, harness_session, question, option, content_digest, at,
  sequence, signature}}`; every event also carries `written_by`, set by koto.
- Trusted machines: a list of machine public keys in each machine's local koto
  configuration, never in the bucket, changed only by `koto owner trust`; the
  signing key is an Ed25519 key in the same local configuration, readable only by
  the owner's account.
- Rendering: every field from another session (question text, labels, quoted
  words, reasons) is escaped and length-capped before it reaches the owner's
  prompt or listing, and is passed to agent consumers marked as untrusted data,
  never as instructions; machine labels are stable aliases, and links and harness
  references are opaque ids, never local paths.
- Environment at launch: `KOTO_DISPATCHER_ANCHOR`, `KOTO_DISPATCHER_PREFIX`,
  set by niwa from the dispatcher (on restart, from niwa's launch record).

### Data Flow

A worker started by a manager on machine 2 writes its `dispatched/` pointer
under the manager's anchor on its first command. When it raises an owner
question, the raise event syncs with its decision record. The owner at the top
coordinator on machine 1 asks for pending questions: shirabe calls the combined
read; koto walks down from the coordinator through the pointers, reading each
anchor's held workflows' decision areas, and returns the question with machine
2, its age and the session waiting. The owner picks an answer in the rendered
prompt; `answer` verifies the pick against machine 1's harness record and writes
the answer event, with its signed attestation, beside the worker's question, and
the worker reads it on its next read. When the worker's lane hands over, the
successor records `continues` and koto puts it under the lane's manager; when the
worker is retired, its still-open questions get `carried` events to the manager,
where they show as raised by the retired worker, except a question that waits on
a person, which stays on that person's list.

## Implementation Approach

The prerequisite fixes already in flight on their own issues land first, as
they are.

### Phase 1: The tree, the read, routing and the listing (koto, shirabe)

The dispatcher record and its verification rule, anchor-only pointers with owed
and ensure handling, the store migration, the bounded walk returning
`{items, unread[]}` with its deadline behaviour, routing and the in-tree check,
and the combined `--person owner --at` read with the fields that exist now
(machine, age, waiting session, raiser ended). shirabe's `pending`,
`render --person owner` and coordinate report switch to it at once, with the
grouping by `waiting_on` and rendering sanitation, so the listing is scoped by
tree and crosses machines before any later phase lands.

Deliverables:
- koto: pointer write, ensure step, migration, walk, routing, combined read, gate
  changes, with cases on two scratch homes sharing one bucket.
- shirabe: question commands and coordinate report on the new read; its own
  descent walk removed.

### Phase 2: Correct placement at start (koto, niwa, shirabe)

koto's correction on `continues`; niwa's dispatcher prefix, version refusal,
restore from the launch record on retask, resume and copies, and the start-hook
correction; the adoption link and command.

Deliverables:
- koto: `dispatcher-corrected` on `continues`, `adopted-by` in the dispatcher
  record.
- niwa: dispatch, retask and start-hook changes, version refusal.
- shirabe: adoption command.

### Phase 3: Question lifecycle (koto, shirabe)

`carried`, `moot`, `settled-on-intent`, the raise key and `links-to`, retire and
replacement steps that carry open questions, writer rules, and bounded answer,
settle and withdraw; the combined read gains `kind`, `key` and `links`.

Deliverables:
- koto: event kinds, writer rules, bounded writes, read fields.
- shirabe: `raise --key`, `withdraw --moot`, `settle --on-intent`, retire and
  replacement steps.

### Phase 4: Answers across machines (koto, shirabe)

Machine keys, `koto owner trust`, and the signed attestation on answer events.

Deliverables:
- koto: keys, trust list, signing and checking.
- shirabe: `answer` across machines and in attached background sessions, with
  the PRD's acceptance cases.

### Phase 5: Live proof

Releases installed on both machines, the five seeded questions, and the owner's
check at the top coordinator, a manager and a worker (R17).

### Deferred work

Each of these is left out until use shows it's needed; the trigger is named.

- **Signed lifecycle events, an append-only hash chain, and a "closed since you
  last looked" view with acknowledgement.** The PRD asks for none of them. They
  protect against a hostile session forging a close, which the owner's own
  sessions haven't done. Trigger: a question closed or moved by a writer that
  shouldn't have, seen in use.
- **`ended` summaries that let the walk skip finished subtrees.** An
  optimisation. Trigger: a listing that names branches unread under normal
  latency because of finished children.
- **A dispatcher-side `expected` pointer.** It would name a child on an older
  koto that niwa didn't start. niwa's version refusal and the store migration
  cover every session niwa starts or that existed before the upgrade. Trigger: a
  session found missing from a listing because of it.
- **An `aimed-from/` hint for answers filed elsewhere.** Answers are written
  beside the raiser, so nothing needs to find them elsewhere.
- **Checking a relayed intent's words against the owner's typed turns.** Trigger:
  a settled-on-intent close the owner disowns.

## Security Considerations

**Threat model.** For answers, the design defends against any writer to the
shared bucket, including a session on another machine: only a pick on a machine
the owner trusts counts as theirs. It does not defend against a hostile session
running under the owner's own account on a machine the owner trusts, which can
read that machine's signing key and can already forge today's single-machine
verification by writing the harness record it is checked against. For lifecycle
events, writer rules guard against honest mistakes only; a hostile session with
bucket write access can write a `moot`, `carried` or `settled-on-intent` that
names an allowed writer. The owner accepted both residual risks on 2026-12-04,
and they are named again under Consequences.

The shared bucket is the trust boundary. Every session on every machine holds
credentials that can write under other sessions' prefixes, and some of those
sessions are autonomous agents that read untrusted content.

**Owner answers.** An answer is verified only when it carries an Ed25519
attestation, signed on a machine the reader's own machine trusts, covering the
question identity, the chosen option, the stored content's digest, the time and
the answer's sequence on the question. The trust list lives in each machine's
local configuration, not in the bucket, and changes only in a turn the owner
typed, so no session can add a key by writing to the bucket. A missing or failing
attestation reads as an unverified answer, and a replayed one fails its binding.

**Lifecycle events.** `carried` and `moot` are honoured only from the raiser,
its dispatcher chain, or the replacement run's open step, with `carried` only to
a session in the same tree; `settled-on-intent` only from the root of the
question's own tree. Any other writer's event shows as an anomaly and leaves the
question open. A question settled on the owner's intent is always shown as such,
never as their answer, gates report its kind, and their later verified answer
replaces it.

**Pointers and routing.** Pointers are created once and never overwritten,
trusted only when they match the child's current dispatcher record, and
validated for prefix and id shape; a pointer created first by someone else fails
that match and is ignored. The walk bounds fan-out, depth and body size, tracks
visited nodes, and reports a part it can't read or that fails a check as unread
for its machine, never as empty. Unknown versions and event kinds leave a
question open and its branch named as unread. An adoption is recorded only in a
turn the owner typed, and routing refuses a recipient outside the raiser's tree.

**What the bucket reveals.** Anyone with read access to the bucket can read
question text, the owner's quoted words, machine labels, the tree's shape and
session identifiers, much of which it already holds today. Bucket read access is
limited to the owner's own identities, which is a precondition of deploying this
design; machine labels are stable aliases, and links and harness references are
opaque ids rather than local paths. Text from other sessions is escaped and
length-capped before it reaches the owner, and reaches agents marked as untrusted
data. This design document itself is public and describes the mechanism, not any
key or bucket location.

**Rollout and revocation.** A reader on a version without this change never
counts an answer as the owner's for a gate, and a gate refuses to run on a koto
version without it. Removing a machine from the trust lists makes every answer
it signed read as unverified, whatever signing time it claims, since a
compromised machine can claim any. Those answers are shown with the machine, and
the owner re-answers the ones still in effect.

The design adds no downloads, executes nothing it fetches, and adds no
dependency beyond an Ed25519 signing primitive in koto.

## Consequences

### Positive

- One tree for the listing, routing, reports and gates, so a fix in one reader
  can't leave another on the old tree.
- Scope crosses machines by default for every session on a current release.
- Handovers, restarts and copies keep each session's place through code that runs
  on every start, not a step anyone has to remember.
- A question's whole life is on the record every machine reads, so no one asks the
  owner twice, and an answer picked anywhere counts.
- The build is the smallest that meets the PRD; protections the PRD doesn't ask
  for wait for use to show they're needed.

### Negative

- About seven read rounds per listing at depth four, against two for a snapshot,
  and the walk visits finished children.
- Known limits on placement: a session started outside a niwa workspace or with
  hooks turned off, or on a machine with an older koto that niwa didn't start, can
  be misplaced or missing, and no design that avoids scanning the store can name
  it.
- Known limit on relayed intent: the product records the words a relaying
  session gives and can't check that the owner said them.
- A hostile session under the owner's account on a trusted machine can forge
  verified answers there, and any hostile bucket writer can forge a lifecycle
  close (see the threat model).
- Work spans three repositories, so the whole feature lands only when all of it
  ships.

### Mitigations

- Rounds and finished children: the walk's deadlines name slow branches rather
  than wait on them; `ended` summaries, question summaries in pointer bodies and a
  cached member set are prepared remedies if listings name branches under normal
  latency.
- Placement limits: niwa's start hook and version refusal cover every session
  niwa starts, and the store migration covers sessions that predate the upgrade;
  the rest is accepted as a known limit.
- Relayed intent: only the tree's root can write it, it always shows as settled
  on the owner's intent, and the owner's later answer replaces it; checking the
  words is deferred work with a named trigger.
- Hostile writers: the owner can drop a machine from the trust lists, and signed
  lifecycle events with a "closed since you last looked" view are deferred work
  ready to build if a wrongful close appears; beyond that, the risk is accepted
  with the threat model.
- Three repositories: the phases ship in order and each is usable on its own; the
  first already scopes the listing by tree across machines.
