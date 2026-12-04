---
schema: design/v1
status: Proposed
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
  and gates across machines, naming by machine whatever it can't read. Launchers
  set each session's dispatcher at start, from the lane's owner on handover and
  from niwa's launch record on restart, with an explicit owner-typed adoption.
  Question lifecycle changes (carried, moot, settled on intent, acknowledged)
  are signed, append-only events on koto's decision record, and an owner answer
  carries an attestation signed on a machine the owner trusts.
rationale: |
  Children pointers are the only shape whose cost grows with the subtree rather
  than the store, and they extend mechanisms koto already ships; snapshots need a
  daemon and lose moved subtrees, and peer queries need a listener. Fixing
  placement at launch uses the one input koto already reads. Keeping the
  lifecycle on the decision record gives every machine one source of truth, and
  a signed attestation is the only way another machine can trust a pick it can't
  see.
upstream: docs/prds/PRD-fleet-pending-scope.md
decision_provenance: inline-resolved
---

# DESIGN: Fleet-wide pending scope

## Status

Proposed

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

Each child writes a pointer under its dispatcher's anchor in the bucket, using
the cross-prefix write, owed mark and ensure step koto already ships for its
`continued-by` and `holds` pointers. One koto walk, down those pointers from
wherever a session asks, backs every scoped read, the listing, reports, gates and
routing, and returns what it read plus the parts it couldn't, by machine (R3, R5,
R14, R16, R25, R30). The walk verifies every pointer against the child's own
dispatcher record before trusting it. Its cost grows with the subtree, not the
store, and every write happens inside commands sessions already run (R27). The
pointer shapes, the verification rule, the walk's rounds and deadlines, the
`expected` pointer for older machines (R15) and the `aimed-from/` answer hint
are specified in Solution Architecture.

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

Every event is signed with the writing machine's key (decision 4) and names the
writing session, and readers honour an event only from a trusted machine and a
writer the rule for its kind allows; any other is shown as an anomaly on the
question, which stays open:

- `carried` from the raiser, a session on the raiser's dispatcher chain, or the
  replacement run's open step for the same work, and only to a session in the same
  tree.
- `moot` from the raiser or a session on its dispatcher chain.
- `settled-on-intent` only from the root of the question's own tree, with the
  owner's quoted words and a link to where the owner said them. The owner ruled
  that it may close an owner-reserved question. It always shows as settled on the
  owner's intent, distinct from a verified answer, in every listing; a gate treats
  it as closed and reports its kind; and a later verified answer replaces it.

Because a session on a trusted machine can still write a wrongful `moot`,
`carried` or `settled-on-intent`, every question closed or moved by one of them
also appears in the owner's listing under "closed since you last looked", with its
writer and reason, until the owner acknowledges it, so no question leaves the
owner's view silently.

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
fails its binding. Removing a machine from the trusted list makes its later
answers unverified; answers it signed before removal keep their status and are
shown with the machine, so the owner can re-answer them. A reader on a version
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

### Overview

koto keeps the fleet's tree in the shared bucket as pointers each child writes
under its dispatcher, and serves every scoped read from one bounded walk down
those pointers. The launchers in niwa and shirabe set every session's dispatcher
correctly when it starts. Questions keep their whole life on koto's decision
record as events, including carrying, moot, settled-on-intent and verified
answers from another machine. shirabe's question commands call one koto read and
render what it returns, with no tree logic of their own.

### Components

- **koto: the dispatcher record.** A session's dispatcher is the latest of three
  records on the session itself: the dispatcher named in its anchor's creation
  event; a `dispatcher-corrected` entry, written only by the start hook from
  niwa's launch record and naming the old and new dispatcher (R11); and an
  `adopted-by` link, written only by the adoption command in a turn the owner
  typed (R2). A handover creates a new session whose creation event already names
  the lane's owner (decision 2), so it needs no correction.
- **koto: children pointers.** Whenever the dispatcher record changes (creation,
  correction, adoption), the session writes
  `<dispatcher>/ctx/koto/dispatched/<child>` with `{v, holder_session_id,
  machine, at}`, as a conditional create that never overwrites; an owed mark and
  an ensure step on the session's next command repair a failed write, and raise
  and pass-up refuse while a pointer is owed and the bucket answers. A pointer
  left under an earlier dispatcher fails verification and is ignored. A
  dispatcher-side `expected` pointer is written when the dispatcher's machine
  starts a launch or an adoption; it is superseded once the child's own pointer
  appears, and until then it names the child's machine as not read (R15).
- **koto: the walk.** One function replaces the local `origin::below` scan and the
  local enumerations behind `decisions open --at`, `open --person`, `hierarchy`
  and `reports`. From a position it walks down level by level (about six or seven
  parallel rounds at depth four), trusting a pointer only when it matches the
  child's current dispatcher record, validating prefix, ids and body size,
  bounding fan-out and depth, and tracking visited nodes. Each request times out
  at 3 seconds, each subtree at 10 and the listing at 20; when the listing
  deadline fires mid-round, every node not yet read is named unread with its
  machine (or "machine not known" when no pointer for it was read), and a stalled
  node never holds up its siblings. It returns `{items, unread[]}`. When a session
  ends, it writes an `ended` summary under itself with its count of open owner
  questions; the walk skips a subtree whose root has ended with none open and no
  live descendants, which bounds growth from finished children.
- **koto: question events.** New event kinds on the decision record: `carried`,
  `moot`, `settled-on-intent`, a `key` and `links-to` on raise, and an
  `acknowledged` event; `answer` carries a signed attestation; answering at a
  session other than the raiser writes an `aimed-from/` hint under the raiser. The
  record is append-only: each event names the hash of the one before it, so a
  deleted or rewritten event shows as a break the walk reports.
- **koto: trust and signing.** `koto owner trust` (in a turn the owner typed)
  generates or imports Ed25519 keys and edits the machine's local trust list;
  koto signs answers and lifecycle events with the machine key and checks
  signatures, writer rules and the hash chain on every read.
- **koto: bounded writes.** `answer`, `settle`, `withdraw` and the lifecycle
  commands read only the question's record and the chains of the raiser, the
  addressee and the closer.
- **koto: gates.** Gates that count open owner questions call the walk, report
  unread parts as unknown, report a question settled on intent by its kind, and
  refuse to run on a koto version without this change.
- **niwa: launch.** `niwa dispatch` passes `KOTO_DISPATCHER_PREFIX` beside
  `KOTO_DISPATCHER_ANCHOR` and checks the child's koto version; `niwa retask`,
  `niwa resume` and any copy in place of a session restore the dispatcher from
  the per-dispatch launch record instead of the caller's environment.
- **shirabe: successor launch and adoption.** The coordinate skill's handover and
  `dispatch-worker.sh --successor` set the successor's dispatcher to the
  predecessor's recorded dispatcher; a new adoption command writes `adopted-by`.
- **shirabe: question commands.** `pending`, `render --person owner` and the
  coordinate skill's report call koto's combined read and render items and unread
  machines, escaping and capping every field from another session and passing it
  to agents marked as untrusted data; `pending` shows a "closed since you last
  looked" section, cleared by an acknowledgement recorded only in a turn the owner
  typed; `raise` checks the key; `answer` verifies across machines;
  `withdraw --moot`, `settle --on-intent` and the retire and replacement steps
  write the lifecycle events.

### Key Interfaces

- `koto decisions open --person owner --at <position> --format v1` returns
  `{v, items: [{identity, question, raised_by, machine, age_seconds,
  waiting_on, kind, raiser_ended, key, links}], unread: [{machine, part,
  reason}]}`. An unread part is never empty.
- Pointer body under `dispatched/`: `{v, holder_session_id, machine, at}`;
  `expected` pointer: `{v, state: "expected", machine, at}`.
- Event shapes on the decision record: `carried {from, to, reason}`, `moot
  {reason, superseded_by?}`, `settled-on-intent {words, at, relayed_by,
  source_link}`, raise `{..., key, links_to?}`, answer `{..., attestation:
  {machine, harness_session, question, option, content_digest, at,
  sequence, signature}}`; every event also carries `written_by` and the writing
  machine's signature.
- Trusted machines: a list of machine public keys in each machine's local koto
  configuration, never in the bucket, changed only by `koto owner trust`, which
  runs only in a turn the owner typed; the signing key is an Ed25519 key in the
  same local configuration, readable only by the owner's account.
- Rendering: every field from another session (question text, labels, quoted
  words, reasons) is escaped and length-capped before it reaches the owner's
  prompt or listing, and is passed to agent consumers marked as untrusted data,
  never as instructions; machine labels are stable aliases, and links and harness
  references are opaque ids, never local paths.
- Environment at launch: `KOTO_DISPATCHER_ANCHOR`, `KOTO_DISPATCHER_PREFIX`,
  set by niwa and shirabe's launchers from the dispatcher (or, on handover, from
  the predecessor's recorded dispatcher; on restart, from niwa's launch record).

### Data Flow

A worker started by a manager on machine 2 writes its `dispatched/` pointer
under the manager's anchor on its first command. When it raises an owner
question, the raise event syncs with its decision record. The owner at the top
coordinator on machine 1 asks for pending questions: shirabe calls the combined
read; koto walks down from the coordinator through the pointers, reading each
member's decision areas, and returns the question with machine 2, its age and the
session waiting. The owner picks an answer in the rendered prompt; `answer`
verifies the pick against machine 1's harness record, writes the answer event with
its signed attestation and an `aimed-from/` hint under the worker, and the worker
reads the answer on its next read. When the worker's lane hands over, the
successor's launch names the lane's manager as its dispatcher; when the worker is
retired, its still-open questions get `carried` events to the manager.

## Implementation Approach

The prerequisite fixes already in flight on their own issues land first, as
they are.

### Phase 1: The tree, the read and the listing (koto, shirabe)

The dispatcher record's verification rule, children pointers with owed and
ensure handling, the `expected` pointer, the bounded walk returning
`{items, unread[]}` with its deadline behaviour and `ended` summaries, and the
combined `--person owner --at` read returning the fields that exist now (machine,
age, waiting session, raiser ended). shirabe's `pending`, `render --person owner`
and coordinate report switch to it at once, with rendering sanitation, so the
listing is scoped by tree and crosses machines before any later phase lands.

Deliverables:
- koto: pointer write, ensure step, walk, combined read, gate changes, with cases
  on two scratch homes sharing one bucket.
- shirabe: question commands and coordinate report on the new read; its own
  descent walk removed.

### Phase 2: Correct placement at launch (niwa, shirabe, koto)

niwa passes the dispatcher prefix, checks the koto version, and restores the
dispatcher from its launch record on retask, resume and copies; shirabe's
successor launch names the predecessor's dispatcher; the start-hook correction;
the adoption link and command.

Deliverables:
- niwa: dispatch and retask changes, version check.
- shirabe: successor launch, adoption command.
- koto: `dispatcher-corrected` and `adopted-by` in the dispatcher record.

### Phase 3: Trust and signing (koto)

Machine keys, `koto owner trust`, signature and writer-rule checks, and the
append-only hash chain, so the events of the next two phases are signed from
their first release.

Deliverables:
- koto: keys, trust list, signing and checking, hash chain.

### Phase 4: Question lifecycle (koto, shirabe)

`carried`, `moot`, `settled-on-intent`, `acknowledged`, the raise key and
`links-to`, retire and replacement steps that carry open questions, the "closed
since you last looked" section, and bounded answer, settle and withdraw; the
combined read gains `kind`, `key` and `links`.

Deliverables:
- koto: event kinds, bounded writes, read fields.
- shirabe: `raise --key`, `withdraw --moot`, `settle --on-intent`, retire and
  replacement steps, the closed section and acknowledgement.

### Phase 5: Answers across machines (koto, shirabe)

The signed attestation on answer events, the `aimed-from/` hint, and the
ancestor answer-area read in the listing.

Deliverables:
- koto: attestation, `aimed-from/`.
- shirabe: `answer` across machines and in attached background sessions, with
  the PRD's acceptance cases.

### Phase 6: Live proof

Releases installed on both machines, the five seeded questions, and the owner's
check at the top coordinator, a manager and a worker (R17).

## Security Considerations

**Threat model.** The design defends against any writer to the shared bucket,
including a session on another machine, and against honest sessions that close
or move a question by mistake. It does not defend against a hostile session
running under the owner's own account on a machine the owner trusts: such a
session can read that machine's signing key and trust list, and can already forge
today's single-machine answer verification by writing the harness record it is
checked against. On a trusted machine, "verified" therefore means "picked in the
prompt on a machine the owner trusts", and session-level writer rules are checked
against the session a signed event names, which another session on the same
machine could claim. This residual risk is the owner's to accept; it is named
again under Consequences.

The shared bucket is the trust boundary. Every session on every machine holds
credentials that can write under other sessions' prefixes, and some of those
sessions are autonomous agents that read untrusted content, so the design relies
on no writer's honesty for anything that decides whose answer counts or whether
a question is still open.

**Owner answers.** An answer is verified only when it carries an Ed25519
attestation, signed on a machine the reader's own machine trusts, covering the
question identity, the chosen option, the stored content's digest, the time and
the answer's sequence on the question. The trust list lives in each machine's
local configuration, not in the bucket, and changes only in a turn the owner
typed, so no session can add a key by writing to the bucket. A missing or failing
attestation reads as an unverified answer, and a replayed one fails its binding.
Residual risk: a compromised trusted machine can sign answers until the owner
removes it from the trust lists; its earlier answers stay shown with the machine
so the owner can re-answer them.

**Lifecycle events.** Every event is signed by the writing machine, and
`carried` and `moot` are honoured only from the raiser, its dispatcher chain, or
the replacement run's open step, with `carried` only to a session in the same
tree; `settled-on-intent` only from the root of the question's own tree, naming
the owner's quoted words and their source. Any other writer's event shows as an
anomaly and leaves the question open. The owner ruled that settling on their
relayed intent may close a question reserved for them; it is always shown as
settled on their intent, never as their answer, gates report its kind, and their
later verified answer replaces it. Where the quoted words can be found in a turn
the owner typed in the harness record on the relaying machine, koto marks the
relay confirmed; otherwise it is marked an unconfirmed relay, and gates say so.
Since a session on a trusted machine can still write a wrongful close, every
question closed or moved this way stays in the owner's listing under "closed
since you last looked", with its writer and reason, until the owner acknowledges
it in a turn they typed.

**Record integrity.** Events are append-only, and each names the hash of the
one before it, so a deleted, reordered or rewritten event shows as a break the
walk reports for that question's machine. An adoption is recorded only in a
turn the owner typed, and a raise key belongs to the tree it was first raised in,
so a session elsewhere can't squat it.

**Pointers.** Pointers are created once and never overwritten, trusted only when
they match the child's current dispatcher record, and validated for prefix and id
shape; a pointer created first by someone else fails that match and is ignored.
The walk bounds fan-out, depth and body size, tracks visited nodes, and reports a
part it can't read or that fails a check as unread for its machine, never as
empty. Unknown versions and event kinds leave a question open and its branch named
as unread.

**What the bucket reveals.** Anyone with read access to the bucket can read
question text, the owner's quoted words, machine labels, the tree's shape and
session identifiers, much of which it already holds today. Bucket read access is
limited to the owner's own identities, which is a precondition of deploying this
design; machine labels are stable aliases, and links and harness references are
opaque ids rather than local paths. Text from other sessions is escaped and
length-capped before it reaches the owner, and reaches agents marked as untrusted
data. This design document itself is public and describes the mechanism, not any
key or bucket location.

**Rollout.** A reader on a version without this change never counts an answer as
the owner's for a gate, and a gate refuses to run on a koto version without this
change, so mixed versions can't downgrade a verified answer's meaning.

**Revocation.** Removing a machine from the trust lists makes its later answers
unverified. Answers it signed earlier keep their status and are shown with the
machine; because a compromised machine can claim any signing time, the owner
re-answers that machine's open answers rather than relying on their dates.

The design adds no downloads, executes nothing it fetches, and adds no
dependency beyond an Ed25519 signing primitive in koto.

## Consequences

### Positive

- One tree for the listing, routing, reports and gates, so a fix in one reader
  can't leave another on the old tree.
- Scope crosses machines by default for every session on a current release.
- Handovers, restarts, copies and adoptions keep each session's place without any
  step an agent has to remember.
- A question's whole life is on the record every machine reads, so no one asks the
  owner twice, and an answer picked anywhere counts.

### Negative

- About seven read rounds per listing at depth four, against two for a snapshot.
- A coordinator's tree grows with finished children.
- A machine running only an older koto, started from its own shell with nothing
  done on the dispatcher's side, can't be named as not read; no design that
  avoids scanning the store can name it.
- Work spans three repositories, so the whole feature lands only when all of it
  ships.
- Each remote answer adds one cross-prefix write.
- A hostile session under the owner's account on a trusted machine can forge
  verified answers and wrongful closes there (see the threat model).

### Mitigations

- Rounds: the walk's deadlines name slow branches rather than wait on them; if
  branches are named under normal latency, question summaries in pointer bodies
  and a cached member set re-checked in one round are prepared remedies.
- Finished children: `ended` summaries let the walk skip finished subtrees with
  nothing open.
- Older machines: niwa's koto version check at dispatch keeps new launches off
  older versions, shrinking the unnamed case to sessions started by hand on an old
  machine; no further mitigation is available without scanning the store.
- Three repositories: the phases ship in order and each is usable on its own; the
  first already scopes the listing by tree across machines.
- Extra write: one small write per remote answer; no mitigation needed.
- Hostile local session: every close or move stays in the owner's "closed since
  you last looked" section until they acknowledge it, and the owner can drop a
  machine from the trust lists; beyond that, the risk is accepted with the threat
  model.
