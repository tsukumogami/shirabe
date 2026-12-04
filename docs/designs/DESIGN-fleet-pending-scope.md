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

Pointers are created once and never overwritten (a conditional create), and the
walk trusts one only after checking it against the child's own `dispatched-by`
link. The walk validates each pointer's prefix and ids, bounds fan-out, depth and
body size, tracks the nodes it has visited, and reports a pointer that fails a
check as an anomaly in `unread[]` for its machine, never as an empty branch.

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

- **koto: children pointers.** On anchor creation and on adopt, handover and
  correction, the child writes `<dispatcher>/ctx/koto/dispatched/<child>` with
  `{v, holder_session_id, machine, at}`; an owed mark and an ensure step on the
  child's next command repair a failed write. A dispatcher-side `expected`
  pointer is written when the dispatcher's machine takes part in a launch or
  adoption.
- **koto: the walk.** One function replaces the local `origin::below` scan and the
  local enumerations behind `decisions open --at`, `open --person`, `hierarchy`
  and `reports`. It walks down from a position, verifies each pointer against the
  child's own `dispatched-by` link, reads held workflows' decision areas and answer
  entries, and returns `{items, unread[]}` within a 3-second request timeout, a
  10-second subtree deadline and a 20-second listing deadline.
- **koto: question events.** New event kinds on the decision record: `carried`,
  `moot`, `settled-on-intent`, and a `key` and `links-to` on raise; `answer`
  gains a verification block; answering at a session other than the raiser
  writes an `aimed-from/` hint under the raiser.
- **koto: bounded writes.** `answer`, `settle`, `withdraw` and the lifecycle
  commands read only the question's record and the chains of the raiser, the
  addressee and the closer.
- **niwa: launch.** `niwa dispatch` passes `KOTO_DISPATCHER_PREFIX` beside
  `KOTO_DISPATCHER_ANCHOR` and checks the child's koto version; `niwa retask`,
  `niwa resume` and any copy in place of a session restore the dispatcher from
  the per-dispatch launch record instead of the caller's environment.
- **shirabe: successor launch and adoption.** The coordinate skill's handover and
  `dispatch-worker.sh --successor` set the successor's dispatcher to the
  predecessor's recorded dispatcher; a new adoption command writes `adopted-by`.
- **shirabe: question commands.** `pending`, `render --person owner` and the
  coordinate skill's report call koto's combined read and render items and unread
  machines; `raise` checks the key; `answer` verifies across machines;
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
its verification block and an `aimed-from/` hint under the worker, and the worker
reads the answer on its next read. When the worker's lane hands over, the
successor's launch names the lane's manager as its dispatcher; when the worker is
retired, its still-open questions get `carried` events to the manager.

## Implementation Approach

The prerequisite fixes already in flight on their own issues land first, as
they are.

### Phase 1: The tree in the bucket (koto)

Children pointers with owed and ensure handling, the `expected` pointer, the
bounded walk returning `{items, unread[]}`, and the combined
`--person owner --at` read on it. The local scans are replaced. Raise and pass-up
refuse while a pointer is owed.

Deliverables:
- koto: pointer write, ensure step, walk, combined read, with cases on two
  scratch homes sharing one bucket.

### Phase 2: Correct placement at launch (niwa, shirabe)

niwa passes the dispatcher prefix, checks the koto version, and restores the
dispatcher from its launch record on retask, resume and copies; shirabe's
successor launch names the predecessor's dispatcher; the start-hook correction
writes an old/new entry; the adoption link and command.

Deliverables:
- niwa: dispatch and retask changes, version check.
- shirabe: successor launch, adoption command.
- koto: `adopted-by` read as a dispatch edge, correction entry.

### Phase 3: Question lifecycle events (koto, shirabe)

`carried`, `moot`, `settled-on-intent`, the raise key and `links-to`, retire and
replacement steps that carry open questions, and bounded answer, settle and
withdraw.

Deliverables:
- koto: event kinds and bounded writes.
- shirabe: `raise --key`, `withdraw --moot`, `settle --on-intent`, retire and
  replacement steps.

### Phase 4: Answers across machines (koto, shirabe)

The verification block on answer events, the `aimed-from/` hint, and the
ancestor answer-area read in the listing.

Deliverables:
- koto: verification block, `aimed-from/`.
- shirabe: `answer` across machines and in attached background sessions.

### Phase 5: shirabe on the new read

`pending`, `render --person owner` and the coordinate report call the combined
read and render items and unread machines; shirabe's own descent walk is
removed.

Deliverables:
- shirabe: question commands and coordinate report, with the PRD's acceptance
  cases.

### Phase 6: Live proof

Releases installed on both machines, the five seeded questions, and the owner's
check at the top coordinator, a manager and a worker (R17).

## Security Considerations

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
later verified answer replaces it. Since a session on a trusted machine can still
write a wrongful close, every question closed or moved this way stays in the
owner's listing under "closed since you last looked", with its writer and reason,
until the owner acknowledges it.

**Pointers.** Pointers are created once and never overwritten, checked against
the child's own link, and validated for prefix and id shape; the walk bounds
fan-out, depth and body size, tracks visited nodes, and reports a part it can't
read or that fails a check as unread for its machine, never as empty. Unknown
versions and event kinds leave a question open and its branch named as unread.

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
the owner's for a gate, and gates run on the current version, so mixed versions
can't downgrade a verified answer's meaning.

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
- A coordinator's tree grows with finished children, which the walk must visit
  because their questions stay open.
- A machine running only an older koto, started from its own shell with nothing
  done on the dispatcher's side, can't be named as not read; no design that
  avoids scanning the store can name it.
- Work spans three repositories with a strict order, so the feature lands only
  when all of it ships.
- Each remote answer adds one cross-prefix write.

### Mitigations

- The walk's deadlines name slow branches rather than wait on them; if branches
  are named under normal latency, question summaries in pointer bodies and a
  cached member set re-checked in one round are prepared remedies.
- niwa's koto version check at dispatch keeps new launches off older versions,
  shrinking the unnamed case to sessions started by hand on an old machine.
- The phases ship in order, each usable on its own: the tree and the read first,
  so the listing improves before the lifecycle work lands.
