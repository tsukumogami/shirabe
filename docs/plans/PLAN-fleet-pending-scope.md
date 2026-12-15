---
schema: plan/v1
status: Active
execution_mode: coordinated
split_mode_source: flag
split_rationale: |
  Hard Constraint. The work spans three repositories with a landing order:
  koto's tree, routing, events and answer trust must be released before niwa
  and shirabe can call them, and the live proof needs all three released on
  both machines. Each repository lands as one PR (coarsest legal grouping);
  shirabe's live-proof record is a second group behind the fleet-release gate.
tracking_level: none
upstream: docs/designs/DESIGN-fleet-pending-scope.md
milestone: "Fleet-wide pending scope"
issue_count: 10
---

# PLAN: Fleet-wide pending scope

## Status

Active

Progress as of 2026-12-05. The fleet was drained to zero that day, so work
paused at this point.

- Issues 1 to 6 landed in tsukumogami/koto#917, merged as e992994e, and
  shipped in koto v0.48.0. The koto-release gate is met.
- Issue 7 landed in tsukumogami/niwa#682, merged as dfc9a309.
- Issue 8 landed in #2594, merged as f802b9970. That PR also raises shirabe's
  koto floor to 0.48.0.
- Issue 9 is in review, tracked as #2720, which also amends two of its
  criteria: keyless answers on the raising machine keep working, and
  `pending` overlaps its follow-up reads.
- The fleet-release gate and Issue 10 haven't started.

What the next run needs to know:

- **Releases wait for hosts.** niwa dispatch now refuses a koto older than
  0.48.0, and shirabe's floor is 0.48.0. The next niwa and shirabe releases
  therefore wait until hosts have koto 0.48.0 installed.
- **Known gap, tsukumogami/koto#920, now closed.** The combined read listed
  a question by who it now waits on, never by its raiser, so a question passed
  up out of a tree dropped out of its raiser's listing. koto 0.48.1 fixed it
  (tsukumogami/koto#929), and #2691 flipped the assertions that pinned the old
  behaviour in `question-ladder_engine_test.sh` and `pending_test.sh`.
- **Rendered prompts stay byte-exact.** koto refuses an answer whose prompt
  text or labels differ from the stored question. So `render --person owner`
  keeps the questions and labels byte-exact, marks them untrusted, and
  re-validates them on read: no control characters, length limits, and a
  secret scan. Only its plain text is escaped and capped. Issue 9's
  escaping criteria for `render` and `answer` should be read the same way.
- **Where positions and prefixes come from.** With no `--in`, `pending` and
  `render` use the calling session's own koto anchor. They don't use
  `KOTO_DISPATCHER_ANCHOR`, which names the dispatcher. koto's SessionStart
  hook exports the session's own `KOTO_DISPATCHER_PREFIX`, and niwa reads the
  prefix from the environment only.
- **One dispatcher per session in tests.** A session with two dispatched-by
  links resolves to the earliest one written, so a fixture that gives a
  session two dispatchers passes or fails on timing.
- **Run the live check at a real manager.** Issue 10's check at a manager has
  to run at a real `/shirabe:coordinate` manager. The run that built Issues 1
  to 8 managed its workers by hand under `/shirabe:deliver`, which only stands
  in for one.
- **Flakes filed during the run.** #2546 (coordinate reconcile race; one case
  is skipped until it's fixed), #2560, #2587, #2606, tsukumogami/niwa#683,
  tsukumogami/niwa#684 and tsukumogami/koto#909.

## Scope Summary

One fleet-wide tree in koto's shared bucket, built from children pointers and
read by one bounded walk, backs the pending listing, routing, reports and gates
across machines. koto and niwa fix every session's dispatcher at start, the
question lifecycle is recorded as koto decision events, and an owner answer
carries a signed attestation from a trusted machine. The work spans koto, niwa
and shirabe and ends with the owner's own check that /shirabe:pending, typed at
the top coordinator, a manager or a worker on either machine, lists exactly the
owner questions in that session's scope.

## Decomposition Strategy

**Walking skeleton.** The design adds one integration that crosses layers and
machines: bucket pointers, a walk over them, a combined read and the listing on
top. Issue 1 builds that path thinly in koto, so a question raised on one koto
home is listed from another home's position before anything thickens it.
Issues 2 to 6 then thicken koto one behaviour at a time: placement and
migration, routing, the dispatcher record, lifecycle events and answer trust.

The design's decisions fix the order. Decision 1 makes the children pointers
the single place a session's scope is read from, so every later koto issue
builds on issue 1's pointers and walk. Decision 2 puts the dispatcher record in
koto and asks niwa only to pass and restore it, so niwa's issue 7 waits on
koto's correction command (issue 4). Decision 3 records the question lifecycle
as koto events with writer rules, so shirabe's lifecycle commands (issue 9)
wait on them (issue 5), and Decision 4's signed answers (issue 6) build on
issue 5's `written_by` field. Decision 5 moves shirabe's listing onto koto's
combined read (issue 8), which needs the tree and routing in place.

The work lands coordinated, on the Hard Constraint branch: koto has to be
released before niwa and shirabe can call it, and the live proof needs all
three released on both machines. Each repository lands as one PR, the coarsest
legal grouping, and shirabe's live-proof record is a second group behind the
fleet-release gate.

## Issue Outlines

### Issue 1: feat(tree): list owner questions below a position across koto homes

**Repo**: tsukumogami/koto

**Group**: default

**Goal**: Children pointers under the dispatcher, a walk down them and `koto decisions open --person owner --at <position>` together list an owner question raised on a second koto home that shares the bucket, with each item's machine, age and waiting session.

**Acceptance Criteria**:
- [ ] On two scratch koto homes sharing one bucket, an anchor created on home B with `KOTO_DISPATCHER_ANCHOR` naming an anchor on home A (and `KOTO_DISPATCHER_PREFIX` naming A's workspace prefix; with the prefix unset, the child's own prefix is used) leaves an object at `<A-prefix>/<A-anchor>/ctx/koto/dispatched/<B-prefix>/<B-anchor>` whose JSON body carries `v`, `holder_session_id`, `machine` and `at`, with `machine` naming home B.
- [ ] Creating the same child pointer a second time, or a pre-existing object at that key, is never overwritten: the stored body's bytes are unchanged after the second create.
- [ ] With an owner question (recipient `person:owner`) raised in the child session on home B, `koto decisions open --person owner --at <A-anchor>` run on home A exits 0 and prints JSON `{v, items, unread}` whose `items` holds that question with `identity`, `question`, `raised_by`, `machine` (home B), `age_seconds` (a non-negative integer), `waiting_on` (`person:owner`) and `raiser_ended` (false while the raising session is live).
- [ ] The same read run on home A with `--at` naming a session that is not under A-anchor (a sibling root with no pointer chain to the child) does not list the home B question.
- [ ] An owner question raised in a session on home B that has no pointer under A-anchor (created without a dispatcher) is not listed by `--person owner --at <A-anchor>` on home A, while `koto decisions open --person owner` run on home B still lists it.
- [ ] A pointer planted under A-anchor whose child's own dispatcher record names a different dispatcher is ignored: the child's questions are absent from `items`, and the read still exits 0.
- [ ] A pointer key or body that fails validation (wrong prefix or id shape, control characters, body over the size cap, unparseable JSON) does not crash the read; the part appears in `unread` with its `machine` (or "machine not known") and a `reason`, never as an empty result.
- [ ] A child two levels down (A dispatches B1 on home B, B1 dispatches C on home A) has its owner question listed from `--at <A-anchor>`, so the walk follows pointers level by level across both homes; a pointer cycle planted between two anchors does not loop, and the read returns.
- [ ] `koto decisions open --person <handle>` alone and `--at <position>` alone keep their current output shape and exit codes; supplying neither still refuses as it does today.
- [ ] `--person` combined with `--at` on a position not in the local store refuses with the existing "no session or anchor named '<name>' in the local store" message and a non-zero exit.
- [ ] With the bucket unreachable, `--person owner --at <A-anchor>` exits 0 with every unread child named in `unread`, rather than returning an empty `items` with an empty `unread`.

**Downstream**:
- Must deliver: the pointer write at anchor creation with its key layout and body, the pointer-verification rule against the child's dispatcher record, and a single walk function returning `{items, unread[]}` that later code can extend with owed marks, the ensure step, migration, `holds` traversal and deadlines (required by Issue 2)
- Must deliver: a read of an anchor's current dispatcher record that works on a named session across machines, and the combined read's item shape with `waiting_on` and `raiser_ended`, so raise and pass-up can climb dispatcher chains and route on the same tree (required by Issue 3)

**Dependencies**: None

### Issue 2: feat(tree): keep the tree whole through anchors, owed writes, migration and deadlines

**Repo**: tsukumogami/koto

**Group**: default

**Goal**: Keep the fleet tree whole: pointers are written per anchor and workflows are reached through the anchor, a failed pointer write is repaired by the ensure step while raise and pass-up refuse, the store migration puts existing anchors in the tree, and the walk's 3, 10 and 20-second deadlines name every part it didn't read by machine.

**Acceptance Criteria**:
Pointers per anchor:

- [ ] Starting a workflow under an anchor whose dispatcher is set writes no `dispatched/` pointer for the workflow session; the only pointer under the dispatcher is the anchor's, with body `{v, holder_session_id, machine, at}`.
- [ ] An owner question raised in a workflow held by an anchor on home B is listed by `koto decisions open --person owner --at <dispatcher>` run on home A, reached through that anchor's held workflows.
- [ ] Finishing the workflow and starting a replacement workflow under the same anchor leaves the anchor's pointer unchanged, and an owner question raised in the replacement is listed from the dispatcher's position.
- [ ] A pointer write is a conditional create: a second write for the same key does not overwrite the first, and an existing pointer created by a different session (a holder that doesn't match the child's current dispatcher record) is ignored by the walk, with the child read as absent rather than as a member.
- [ ] A pointer left under an earlier dispatcher, after the child's dispatcher record names a newer one, is not followed from the earlier dispatcher's position.

Owed writes:

- [ ] When the pointer write fails (bucket refusing writes in the test), the command that created the anchor still succeeds and the anchor records an owed mark naming the pointer key.
- [ ] With the pointer owed and the bucket answering, `koto decisions raise` and pass-up from that session exit non-zero with a message that names the owed pointer and says the next command repairs it, and no raise event is written.
- [ ] With the pointer owed and the bucket unreachable, raise is not refused on the owed mark (the write stays owed).
- [ ] The next koto command run in the session writes the owed pointer, clears the mark, and a following raise succeeds and is listed from the dispatcher's position on the other home.

Store migration:

- [ ] On a home with anchors created before this change (dispatcher set, no `dispatched/` pointer), the first koto command after the upgrade writes a pointer for each such anchor, and their owner questions are then listed from their dispatcher's position on the other home.
- [ ] Anchors with no dispatcher get no pointer from the migration.
- [ ] A second run of the migration writes nothing new and doesn't fail on the pointers already present.

The walk's bounds and deadlines:

- [ ] A pointer whose body exceeds the size cap, or whose prefix or ids fail validation, is not followed, and its part appears in `unread[]` with its machine and a reason; it is never reported as an empty branch.
- [ ] A cycle in the pointers (a child that, through its pointers, leads back to an ancestor) is visited once and the walk terminates.
- [ ] A subtree past the depth or fan-out cap is named in `unread[]` with a reason naming the cap.
- [ ] With a bucket stub that stalls one node's request, the request times out at 3 seconds, that node is named in `unread[]` with its machine, and its siblings' items are still returned.
- [ ] With a stalled subtree, the subtree read stops at 10 seconds and is named in `unread[]`.
- [ ] With enough stalled nodes to reach the listing deadline, the read returns within 20 seconds plus a small margin, exit status 0, with every node not yet read named in `unread[]` with its machine, or `machine not known` when no pointer for it was read.
- [ ] Every entry in `unread[]` carries a non-empty `machine`, `part` and `reason`.
- [ ] Must deliver: one pointer-write function, keyed on a change to an anchor's dispatcher record, that issues the conditional create and sets or clears the owed mark, plus the walk's verification against the child's current dispatcher record, so correction on `continues`, the correction command and adoption write their pointers and have the stale one ignored (required by Issue 4).
- [ ] Must deliver: the `unread[]` contract of the combined read (`{machine, part, reason}`, never empty, `machine not known` when no pointer was read) and the 20-second listing deadline, held stable for shirabe's listing to render (required by Issue 8).
- [ ] E2E flow still works (do not break the skeleton)

**Downstream**:
- Must deliver: the pointer-write path keyed on any dispatcher-record change, with owed and ensure handling, and the walk's rule that a pointer is trusted only when it matches the child's current dispatcher (required by Issue 4).
- Must deliver: the combined read's `unread[]` shape and deadline behaviour, stable for rendering unread machines (required by Issue 8).

**Dependencies**: Issue 1

### Issue 3: feat(decisions): route raise and pass-up on the tree

**Repo**: tsukumogami/koto

**Group**: default

**Goal**: Route raise and pass-up on the dispatcher tree: a question with no named recipient goes to the raiser's live owner, following `continued-by` past a finished dispatcher and climbing when there is no successor, and a named recipient outside the raiser's tree, or one that resolves to no anchor, is refused with the recipient named.

**Acceptance Criteria**:
- [ ] On two scratch koto homes sharing one bucket, a raise with no named recipient from a worker whose dispatcher is live stores the question waiting on `session:<dispatcher anchor>`, the only form the design names besides `person:owner`, as `koto decisions show` reports, and `koto decisions open --person owner --at <dispatcher>` lists it with that `waiting_on`.
- [ ] When the raiser's dispatcher has ended and recorded a `continued-by` pointer, the same raise waits on the live successor, not the finished dispatcher; the case holds when the successor runs on the other koto home.
- [ ] When the raiser's dispatcher has ended with no successor, the raise waits on the next live dispatcher up the chain; when the chain ends with no live session, the raise is refused with exit code 2 and a message naming the finished sessions it climbed through, and nothing is written.
- [ ] A pass-up (`koto decisions readdress`) with no named recipient resolves the same way from the recording session's position, and `koto decisions show` reports the question's addressee history ending at the live owner.
- [ ] A named recipient whose dispatcher chain reaches the same root as the raiser's is accepted for both raise and pass-up, including a session on the other koto home, and a later read applies the pass-up so the question's history ends at that recipient.
- [ ] `person:owner` is accepted as a named recipient for both raise and pass-up regardless of the tree.
- [ ] A named recipient in a different tree is refused with exit code 2, a message naming the recipient and saying it is outside the raiser's tree, and nothing written to either session.
- [ ] A named recipient that no anchor resolves to is refused with exit code 2 and a message naming the recipient, and nothing is written.
- [ ] Pass-ups recorded before this change, judged against their stored `dispatcher` subject field, still apply on read exactly as before: an existing question's `koto decisions show` history is unchanged after the upgrade.
- [ ] The limit of twenty questions waiting on a person still refuses a raise or pass-up to `person:owner` at twenty, as it does today.
- [ ] Routing reads only named sessions: a case with a populated store and a four-level tree completes resolution without listing any prefix outside the raiser's and recipient's chains (checked by counting bucket list calls in the test backend).
- [ ] E2E flow still works (do not break the skeleton)
- [ ] Must deliver: a shared koto function that answers "is session X in the same tree as session Y" and "is X on Y's dispatcher chain" by climbing named sessions, used by routing and callable by the event writer rules (required by Issue 5)
- [ ] Must deliver: questions raised or passed up with no named recipient stored as waiting on the live owner's `session:<anchor>` recipient, never an `anchor:` form, so the combined read's `waiting_on` names it, and refusals carrying a stable error code and the recipient field so shirabe can show them (required by Issue 8)

**Downstream**:
- Must deliver: the in-tree and dispatcher-chain checks routing uses, exposed for the `carried` and `moot` writer rules (required by Issue 5)
- Must deliver: live-owner routing reflected in `waiting_on` on the combined read, and named-recipient refusals with a stable code (required by Issue 8)

**Dependencies**: Issue 1

### Issue 4: feat(session): fix the dispatcher on continues, correction and adoption

**Repo**: tsukumogami/koto

**Group**: default

**Goal**: koto keeps each session's dispatcher right after a handover, a launcher's correction and an owner's adoption: recording `continues` moves the successor under its predecessor's current dispatcher, a correction command applies an old/new pair a launcher supplies, and an `adopted-by` link is read as a dispatch edge, with each change writing the session's `dispatched/` pointer under its new dispatcher.

**Acceptance Criteria**:
*Correction on continues*

- [ ] On two scratch koto homes sharing one bucket, with a manager anchor M dispatching worker anchor W1 and W1 launching successor anchor W2 from its own shell (so W2's creation event names W1), recording `continues W1` on a workflow held by W2 makes `koto session origin W2` report `dispatcher: M`.
- [ ] The same recording appends a `dispatcher-corrected` entry on W2's anchor naming `old: W1` and `new: M`, readable from the other home.
- [ ] After the correction, `koto decisions open --person owner --at M` from the other home lists an owner question raised by W2, and the same read `--at W1` no longer lists it: the pointer under W1 fails verification against W2's current dispatcher record and is ignored, not deleted.
- [ ] When W1's own dispatcher has already been corrected or adopted, W2 takes W1's current dispatcher (the latest entry), not the one in W1's creation event.
- [ ] When the predecessor has no recorded dispatcher, recording `continues` succeeds as it does today and leaves W2's dispatcher unchanged, with no `dispatcher-corrected` entry written.
- [ ] When the successor already sits under the predecessor's current dispatcher, recording `continues` writes no `dispatcher-corrected` entry and no new pointer.
- [ ] The existing refusals of `koto session link --continues` (a name that fails the session-name rule or is SESSION's own, a name with no session, an anchor or close record, a session already continuing another) still exit 2 and write nothing, including no correction.

*Correction command for launchers*

- [ ] A koto command takes a session's anchor and an old/new dispatcher pair; when `old` matches the anchor's current dispatcher it writes a `dispatcher-corrected` entry naming both and exits 0, and `koto session origin` then reports the new dispatcher.
- [ ] When `old` doesn't match the current dispatcher, the command exits 2, names the dispatcher actually recorded, and writes nothing.
- [ ] When `new` equals the current dispatcher, the command exits 0 and writes nothing.
- [ ] A `new` that fails the session-name rule, names the anchor itself, or names no anchor exits 2 and writes nothing.
- [ ] The command accepts the dispatcher's workspace prefix beside its anchor name, so a dispatcher in another workspace on the bucket is recorded and pointed to under that prefix.

*Adoption link*

- [ ] Writing an `adopted-by` link on an anchor (through `koto session link` or a sibling flag) makes `koto session origin` report the adopter as the dispatcher, ahead of an earlier creation event or correction.
- [ ] After adoption, the combined read `--at <adopter>` from another home lists the adopted session's owner questions and its descendants', and the read at its old dispatcher no longer lists them.
- [ ] A later correction or `continues` on the adopted anchor applies against the adopter as `old`; the latest of the three entries always wins.

*Pointers and durability*

- [ ] Each of the three changes writes `<new-dispatcher>/ctx/koto/dispatched/<anchor>` as a conditional create; when that write fails, the anchor carries the owed mark, the next koto command by the session repairs it, and raise and pass-up refuse while it is owed and the bucket answers (the behaviour from issue 2).
- [ ] An existing pointer under the new dispatcher is never overwritten.
- [ ] A later `dispatched-by` link written on an anchor by `koto session link --dispatched-by` still changes neither `koto session origin` nor the walk.

*Skeleton*

- [ ] E2E flow still works (do not break the skeleton)

**Downstream**:
- Must deliver: the correction command, taking an anchor, the old/new dispatcher pair and the new dispatcher's prefix, with exit 0 on a match or a no-op and exit 2 naming the recorded dispatcher on a mismatch, so niwa's start hook can write the correction from its launch record (required by Issue 7)
- Must deliver: `koto session origin` reporting the latest dispatcher entry, so niwa can compare the recorded dispatcher with its launch record before correcting (required by Issue 7)
- Must deliver: a koto write for the `adopted-by` link on an anchor that shirabe's owner-typed adoption command calls, read by the walk and `koto session origin` as the dispatcher (required by Issue 9)
- Must deliver: successors placed under the lane's owner when `continues` is recorded, so questions carried on retire and replacement land in the right tree (required by Issue 9)

**Dependencies**: Issue 1, Issue 2

### Issue 5: feat(decisions): record carried, moot and settled-on-intent with writer rules

**Repo**: tsukumogami/koto

**Group**: default

**Goal**: Record a question's lifecycle on koto's decision record (`carried`, `moot`, `settled-on-intent`, and a `key` and `links_to` on raise), with koto setting `written_by` on every event, readers honouring each kind only from its allowed writers, the combined read returning `kind`, `key` and `links`, answer, settle and withdraw reading only the question's chains, and gates reporting unread parts and refusing an older koto.

**Acceptance Criteria**:
Writing the events

- [ ] Every new event and every raise written after this change carries `written_by` naming the writing session's own anchor; passing a different writer in the command's arguments either is refused or is ignored, and `koto decisions history <identity>` shows the anchor koto resolved, not the one passed.
- [ ] A raise with a key stores it, and `koto decisions history <identity>` shows the key; a raise with `links_to` naming another open question stores the link.
- [ ] A raise with a `links_to` naming an identity that resolves to no question is refused, naming the identity, and writes nothing.
- [ ] A `moot` event without a reason is refused with a message naming the missing reason, and writes nothing; one with a reason and an optional `superseded_by` is stored and shown by `history`.
- [ ] A `carried` event without `to` or without a reason is refused and writes nothing; a `carried` to a session outside the raiser's tree is refused naming that session.
- [ ] A `settled-on-intent` event missing the owner's quoted words or the source link is refused and writes nothing.
- [ ] Each command that writes a lifecycle event exits non-zero on refusal with a single-line message, and exits zero with the written event as JSON on success.

Writer rules on read

- [ ] A `carried` event from the raiser, a session on the raiser's dispatcher chain, or the replacement run's open step for the same work moves the question: the combined read shows `waiting_on` as the new holder and `raised_by` unchanged.
- [ ] A `moot` event from the raiser or a session on its dispatcher chain closes the question: it no longer appears in `koto decisions open --person owner --at <position>`, and `history` shows it closed as moot with its reason.
- [ ] A `settled-on-intent` event from the root of the question's own tree closes it as settled on the owner's intent, shown by its own kind in every read and never as an answer.
- [ ] A verified person answer recorded after a `settled-on-intent` replaces it: `history` shows the answer in effect and the settle-on-intent no longer in effect.
- [ ] Each of the three kinds written by a session outside its allowed writers (for example `moot` from a sibling worker, `settled-on-intent` from a manager that isn't the tree's root, `carried` from a sibling) leaves the question open in the combined read and is shown on the question as an anomaly naming the writer and the kind.
- [ ] An event of a kind the reader doesn't know leaves the question open, and its branch is named in `unread` rather than dropped.
- [ ] The existing `answered`, `settled` and `withdrawn` outcomes keep their current counting: a withdrawal without `--reason` is still refused ("a withdrawal needs --reason"), and a settle or withdrawal from outside the raiser and its continuing sessions still reads not counted with reason `not_raiser` (if those messages have been reworded by the prerequisite fixes, the reworded form holds unchanged).

The combined read

- [ ] `koto decisions open --person owner --at <position> --format v1` returns `kind`, `key` and `links` on every item: `kind` is `open`, `carried` or `settled-on-intent` for a listed question, `key` is the raise key or null, and `links` lists the `links_to` identities pointing at or from it.
- [ ] A question carried from a retired worker to its manager lists under the manager's `waiting_on` with `raised_by` still the retired worker and `raiser_ended` true, read from a second koto home sharing the bucket. A carried question that waited on the owner keeps `question.recipient` `person:owner` in its history, so a reader can still tell it is the owner's.

Bounded writes

- [ ] `koto decisions answer` (every outcome) and the lifecycle commands read only the question's record and the chains of the raiser, the addressee and the closing session: with a test probe on store scans, a run against a tree of 50 or more anchors performs no store-wide enumeration, and the command finishes within 10 seconds against a healthy bucket.

Gates

- [ ] A gate that counts open owner questions takes them from the walk: a branch the walk couldn't read is reported as unknown for its machine, not counted as zero open, and a question settled on the owner's intent is reported closed with its kind.
- [ ] A gate run on a koto store that holds events from a koto version without this change, or a gate invoked by a koto version without this change against records written by it, refuses to pass and names the version it needs.

Skeleton

- [ ] E2E flow still works (do not break the skeleton): an owner question raised on a second koto home sharing the bucket is still listed from the coordinator's position by `koto decisions open --person owner --at <position>`, with its machine, age and waiting session.

Downstream deliverables

- [ ] Must deliver: `written_by` set by koto on every decision event, including the answer event, and an answer event shape that accepts an added attestation field without breaking older readers (required by Issue 6).
- [ ] Must deliver: answer, settle and withdraw bounded to the question's record and the raiser, addressee and closer chains, so issue 6's verification reads stay within the same bound (required by Issue 6).
- [ ] Must deliver: koto commands that write `carried`, `moot` and `settled-on-intent` and accept a raise `key` and `links_to`, each with stable refusal messages and JSON output, and the combined read's `kind`, `key` and `links` fields (required by Issue 9).

**Downstream**:
- Must deliver: koto-set `written_by` on every event and an answer event that carries an attestation field, with answer reads bounded to the question's chains (required by Issue 6).
- Must deliver: the lifecycle write commands, the raise `key` and `links_to`, their refusals, and the combined read's `kind`, `key` and `links` (required by Issue 9).

**Dependencies**: Issue 1, Issue 2, Issue 3

### Issue 6: feat(decisions): verify owner answers across machines with signed attestations

**Repo**: tsukumogami/koto

**Group**: default

**Goal**: `koto owner trust` manages the machine key and local trust list in an owner-typed turn, an answer carries an Ed25519 attestation bound to question, option, content digest, time and sequence, and readers on any machine count it verified only against their own trust list.

**Acceptance Criteria**:
Key and trust list:

- [ ] On a koto home with no key, `koto owner trust` run in a turn the owner typed creates an Ed25519 signing key in the machine's local koto configuration, with file mode 0600 (readable only by the owner's account), and prints the machine's public key and its stable machine alias.
- [ ] `koto owner trust` adds and removes a named machine's public key on the local trust list, and a listing form prints each trusted machine's alias and public-key fingerprint; a second run on a machine that already has a key keeps the existing key.
- [ ] The private key never leaves the machine: no `koto owner trust` output, no error message, no log line, no event body and no object written to the bucket contains the private key's bytes, which a test checks by searching every output and every bucket object for them after enrolment and after an answer.
- [ ] The trust list changes only in a turn the owner typed: `koto owner trust` run from an agent-issued tool call, a background session or a session with no typed owner turn exits non-zero with a message saying the change needs a turn the owner typed, and the local trust list file is byte-for-byte unchanged afterwards.
- [ ] Writing a public key, a trust entry or any other object into the shared bucket never changes the local trust list: a test that plants a key under the bucket and then reads an answer signed by it reports the answer unverified.

Signing:

- [ ] When `answer` matches the question-tool call's text and labels against the stored question content (the existing check, unchanged), the answer event carries `attestation {machine, harness_session, question, option, content_digest, at, sequence, signature}` signed with the answering machine's key, where `sequence` is the answer's position among answers on that question.
- [ ] When the check does not match, or the machine has no key, `answer` writes no attestation, and every reader, including the answering machine, reports the answer as unverified with a reason naming which condition failed.

Verifying on read:

- [ ] On two scratch koto homes sharing one bucket, each trusting the other, an answer picked on home A reads with `reading` `verified` in `koto decisions show` on home B, and the same answer reads as unverified on a third home that has not trusted A.
- [ ] A forged attestation is refused: an answer event whose signature is altered, whose `option` or `content_digest` is changed after signing, or whose signing key is not on the reader's trust list reads as unverified, never as the owner's, with a reason naming the failed check.
- [ ] A replayed attestation is refused: an attestation copied from one question onto an answer to a different question, or onto a different option of the same question, fails its binding and reads as unverified.
- [ ] When the stored question content changes after the answer was signed, the digest no longer matches and the answer reads as unverified.
- [ ] Among verified answers on one question, the one with the highest `sequence` is in effect; an older verified answer re-written with a newer timestamp does not displace it.
- [ ] Removing machine A from home B's trust list makes every answer A signed read as unverified on B, including one whose attestation claims a time before the removal, and `koto decisions show` names A's machine alias as a removed signer on each, so the owner can re-answer them.
- [ ] Gates that count open owner questions treat an answer as closing a question only when it reads verified against the gate's own machine's trust list, and an answer missing an attestation leaves the gate's question open.

Compatibility:

- [ ] An answer event written by a koto without this change (no attestation) reads as unverified on a current koto rather than failing the read, and on the machine that recorded it the existing harness-record check still applies, so single-machine answers keep working.
- [ ] E2E flow still works (do not break the skeleton): `koto decisions open --person owner --at <position>` on one home still lists an owner question raised on a second home sharing the bucket, with its machine, age and waiting session, and an answered question drops out of the listing once its answer reads verified on the listing home.

Downstream:

- [ ] Must deliver: a `koto owner trust` command for enrolling and removing machine keys, the signed attestation on answer events, and a verified/unverified reading with a failure reason in `koto decisions show` and the combined read that shirabe's `answer` can call across machines and in attached background sessions (required by Issue 9).

**Downstream**:
- Must deliver: `koto owner trust`, signed answer attestations and a cross-machine verified reading with failure reasons (required by Issue 9).

**Dependencies**: Issue 1, Issue 5

### Gate: koto-release

**After**: Issue 1, Issue 2, Issue 3, Issue 4, Issue 5, Issue 6

**Before**: Issue 7, Issue 8, Issue 9

**Condition**: a koto release containing issues 1 to 6 is published and installable, and shirabe's koto entry floor and niwa's version check name it.

### Issue 7: feat(dispatch): keep each session's dispatcher through launch, restart and start hook

**Repo**: tsukumogami/niwa

**Group**: default

**Goal**: Keep each session's dispatcher correct from niwa's side: `niwa dispatch` passes the dispatcher prefix and refuses a koto without the tree, `niwa retask`, `niwa resume` and any copy started in place of a session restore the dispatcher from the per-dispatch launch record, and niwa's SessionStart hook writes koto's dispatcher correction when the recorded dispatcher differs from the launch record.

**Acceptance Criteria**:
- [ ] `niwa dispatch` launches the worker with both `KOTO_DISPATCHER_ANCHOR` and `KOTO_DISPATCHER_PREFIX` set from the dispatching session, and both names and values appear in the launch record's `env`; a test reads them back from the record and from the worker's environment.
- [ ] On a koto home that also holds the dispatcher, the dispatched worker's first koto command leaves a `dispatched/` pointer under the dispatcher's anchor, so `koto decisions open --person owner --at <dispatcher>` lists an owner question the worker raises.
- [ ] `niwa dispatch` onto a machine whose installed koto is older than the release carrying issues 1 to 6 exits non-zero before launching anything, and the refusal names the installed version and the required version; no launch record and no worker session are left behind.
- [ ] `niwa resume <target>` launches with `KOTO_DISPATCHER_ANCHOR` and `KOTO_DISPATCHER_PREFIX` taken from the launch record even when the calling shell exports different values; a test sets a conflicting value in the caller's environment and asserts the resumed worker sees the recorded one.
- [ ] `niwa retask <target>` no longer passes the caller's `KOTO_DISPATCHER_ANCHOR` or `KOTO_DISPATCHER_PREFIX`; with conflicting values in the caller's environment, the woken worker's dispatcher record still names the launch record's dispatcher.
- [ ] When a retask or wake starts a copy with a new session id that niwa keeps in place of the original, the copy's anchor records the launch record's dispatcher (either at creation or through a correction entry), and `koto decisions open --person owner --at <dispatcher>` lists the copy's questions.
- [ ] On SessionStart, when a launch record exists for the session and koto's recorded dispatcher differs from it, niwa's hook writes koto's correction with the old and new dispatcher; afterwards koto shows a `dispatcher-corrected` entry naming both, and a pointer exists under the new dispatcher.
- [ ] On SessionStart, when the recorded dispatcher already matches the launch record, the hook writes no correction entry; running the hook twice leaves exactly one correction entry from a prior mismatch, not two.
- [ ] On SessionStart with no launch record for the session, the hook leaves the dispatcher as it is and writes nothing to koto.
- [ ] A koto failure during the hook's correction (koto missing, bucket unreachable) does not fail the session start: the hook still emits its normal SessionStart output and reports the correction as not written in its notices.
- [ ] Existing `niwa resume` behaviour for launch records written before this change (no `KOTO_DISPATCHER_PREFIX` in `env`) is preserved: the resume still succeeds and restores the recorded `KOTO_DISPATCHER_ANCHOR`.
- [ ] `go test ./...` passes in the niwa repository.
- [ ] E2E flow still works (do not break the skeleton)

**Downstream**:
- Must deliver: a niwa release in which dispatch, resume, retask, copies and the SessionStart hook all place sessions under the launch record's dispatcher, with the koto version refusal in force, so every session in the live check sits in the tree the owner's listing walks (required by Issue 10, through the fleet-release gate).

**Dependencies**: Issue 1, Issue 4

### Issue 8: feat(pending): list a session's scope from koto's combined read

**Repo**: tsukumogami/shirabe

**Group**: default

**Goal**: Move `shirabe question pending`, `shirabe question render --person owner` and the coordinate skill's report onto koto's combined `decisions open --person owner --at <position>` read, so the listing is scoped by the session's tree across machines, groups items by who they wait on, marks finished raisers, names unread machines, sanitises every field from another session, and no longer builds its scope from a machine-wide owner read plus a local subtree read.

**Acceptance Criteria**:
- [ ] With a koto stand-in that logs its calls, one `shirabe question pending --in <session>` run makes exactly one `decisions open` call, and that call carries both `--person owner` and `--at <session's position>` with `--format v1`; the log shows no `decisions open --person=owner` call without `--at` and no `decisions open --at` call without the owner filter.
- [ ] An owner question raised in a different tree on the same machine, which the stand-in leaves out of the combined read's `items`, does not appear in `pending`'s output or in `render --person owner`'s prompt; before this change the machine-wide owner read listed it.
- [ ] An owner question the combined read returns with a `machine` other than the local one appears in `pending` and in `render --person owner`, showing its machine label, its age from `age_seconds` and the session in `waiting_on`.
- [ ] `pending` groups the listed questions by `waiting_on` in this order: waiting on the owner (`person:owner`), passed up to this session (`session:<this session's anchor>`), then everything else below; each group is present in the output and marked empty when it has no items, and the pending SKILL.md prints them under those headings in that order.
- [ ] An item whose `raiser_ended` is true is shown with its raiser marked as finished or retired, and `shirabe question answer` and `shirabe question settle` on that item succeed rather than refusing because the raiser has ended.
- [ ] An item whose `kind` is `settled-on-intent` is shown under its own heading as settled on the owner's intent, never in the answered or waiting groups; `render --person owner` does not offer it as an open prompt.
- [ ] When the combined read returns a non-empty `unread` array, `pending` exits 0 with `listing` set to `partial` and names each unread part with its machine and reason; `render --person owner` states in words how many parts couldn't be read and on which machines. Neither presents an unread part as empty or says nothing is pending.
- [ ] When the combined read itself fails or times out, `pending` exits non-zero with koto's error, never with an empty list.
- [ ] A question text, option label or reason from another session that contains terminal control sequences, markup or a prompt-like instruction comes out of `pending` and `render --person owner` escaped, and text past the fixed length cap comes out cut with a visible truncation marker; in `pending`'s JSON every such field is marked as untrusted data.
- [ ] The coordinate report run by `skills/coordinate/scripts/report-questions.sh` reads its questions through koto's walk-backed `decisions open` v1 read: a worker question raised on another machine under the reporting session is listed, and an unread part is reported as unknown for its machine, not as zero questions.
- [ ] With a koto older than the release the gate names, `shirabe question pending` and `render --person owner` exit non-zero with a message naming the koto version they need, and make no `decisions open` call.
- [ ] Removing the two-read composition removes no other listing part: `held`, `provisional`, `answered`, `unseen` and `incomplete` are still present in `pending`'s output for a session that has them.
- [ ] `cargo test -p shirabe` passes, and `scripts/check-skill.sh --changed pending` and `scripts/check-skill.sh --changed coordinate` exit 0 with the pending skill's eval scenarios updated for the grouped, cross-machine listing.
- [ ] E2E flow still works (do not break the skeleton)
- [ ] Must deliver: `pending` and `render --person owner` consuming the combined read's v1 items with `identity`, `raised_by`, `machine`, `waiting_on`, `kind`, `raiser_ended`, `key` and `links` carried through to the output, and a heading for settled-on-intent items (required by Issue 9)

**Downstream**:
- Must deliver: the tree-scoped, cross-machine listing that renders each item's `kind`, `key`, `links` and `raiser_ended` from koto's combined read, so the carried, moot, settled-on-intent and cross-machine answer events that Issue 9 writes show up in `pending` and `render --person owner` without another listing change (required by Issue 9)

**Dependencies**: Issue 1, Issue 2, Issue 3

### Issue 9: feat(question): carry, close and answer questions across the fleet

**Repo**: tsukumogami/shirabe

**Group**: default

**Goal**: `raise --key`, `withdraw --moot`, `settle --on-intent`, the retire and replacement steps carrying open questions, the owner-typed adoption command, and `answer` verified across machines and in attached background sessions all write koto's new events.

**Acceptance Criteria**:
Raise key and duplicates

- [ ] `shirabe question raise --key <unit>/<decision>` records the key on the raise event: `koto decisions history <identity>` prints the key (`koto decisions show` takes the session name and the decision id, `<NAME> <ID>`), and the item in `shirabe question pending`'s JSON output, its only format, carries the same `key`.
- [ ] A second `raise` with a key already open anywhere in the raiser's tree exits non-zero, names the open question's identity and its raiser, and writes nothing: `koto decisions list` for the second raiser is unchanged.
- [ ] The same second raise with `--links-to <identity>` naming the open question succeeds, and `pending` shows the new question with a link to the first, not as a separate unrelated item.

Moot and settled on intent

- [ ] `shirabe question withdraw <identity> --moot --reason <text>`, run by the raiser or a session on its dispatcher chain, writes a `moot` event with the reason (and `--superseded-by <identity>` when given); the question no longer appears among open items in `pending` at any session above it.
- [ ] `withdraw --moot` run by a session that is neither the raiser nor on its dispatcher chain exits non-zero, names the writer rule it fails, and writes nothing.
- [ ] `shirabe question settle <identity> --on-intent --words <quoted text> --source-link <id>`, run at the root of the question's own tree, writes a `settled-on-intent` event carrying the words, the time, the relaying session and the link.
- [ ] `settle --on-intent` without `--words` or `--source-link`, or run by any session other than the root of the question's tree, exits non-zero naming what is missing or which rule fails, and writes nothing.
- [ ] A question settled on intent appears in `pending` under its own heading as settled on the owner's intent, never under answered, and its JSON item's `kind` is `settled-on-intent`; after the owner later answers it in the rendered prompt and that answer reads verified, the item shows as answered and the intent close is no longer shown as its state.

Carrying questions on retire and replacement

- [ ] When the coordinate skill's teardown pass retires a worker with open questions it raised or that wait on it, it writes one `carried` event per question to the worker's dispatcher before the retire completes; `pending` at the dispatcher then lists each one, raised by the retired worker with the raiser marked finished or retired. A question that waited on the retired worker, or was passed up to it, is still answerable or settleable there. A question that waited on the owner stays the owner's: the carry changes which session holds it for listing, never its owner addressee, so `pending` lists it in the owner group at the dispatcher and above, `render --person owner` offers it, and an agent's `settle` refuses it, except through `settle --on-intent` at the root of its tree.
- [ ] A teardown pass whose `carried` write fails stops before retiring the worker, names the question it could not carry, and leaves the worker's record and the question's state unchanged.
- [ ] A replacement run's open step writes `carried` events moving its predecessor's open questions to the replacement, and the question appears once in `pending`, waiting on the replacement, with its original raiser and age; no second copy of the question is raised.
- [ ] A carry naming a destination outside the raiser's tree is refused with the destination named, and the question keeps its old holder.

Adoption

- [ ] The adoption command (for example `shirabe adopt <session> --under <dispatcher>`), run in a turn the owner typed, writes an `adopted-by` link, after which `koto decisions open --person owner --at <dispatcher>` and `pending` at that dispatcher list the adopted session's owner questions.
- [ ] The adoption command run from an agent-issued tool call, an unattended run or a background session with no owner-typed turn exits 9, the same refusal the question guard gives a prompt, and `koto session origin <session>` prints the same dispatcher afterwards as before.

Answers across machines

- [ ] A question raised on machine 2 and picked by the owner in the prompt `render --person owner` builds on machine 1 is recorded by `shirabe question answer`, and on machine 2 (which trusts machine 1's key) `koto decisions history <identity>` reads the answer as verified and `pending` at the raiser no longer lists the question as waiting.
- [ ] The same answer reads as unverified on a koto home that does not trust machine 1, and `pending` there keeps the question listed as waiting on the owner, showing that an answer is counted verified only from a trusted machine's attestation.
- [ ] `answer` run in an attached background session on a machine other than the raiser's records the pick with an attestation and reads verified on the raiser's machine.
- [ ] `answer` to a question raised on the same machine is recorded through the local harness record with no enrolled key, as before.
- [ ] `answer` to a question raised on another machine, run on a machine with no enrolled key, or where the pick's text or labels don't match the stored question, exits non-zero with a message naming the failed condition (for the missing key, the machine the question was raised on and `koto owner trust`), writes nothing, and the question stays listed as waiting on the owner. The signed path uses only what koto already provides (`koto owner trust`, signed attestations), tested with throwaway keys.

Pending reads

- [ ] `shirabe question pending` runs its follow-up `koto decisions history` and `koto session origin` reads overlapped, a bounded number at once, rather than one at a time behind the owner read: a test with ten or more such reads completes with a wall time below the sum of its calls' times, and the listing complete.

Fields from other sessions

- [ ] Every field one session shows from another (question text, labels, moot and carry reasons, settled-on-intent words, links) is escaped and length-capped in `pending`, `render` and `answer` output: a fixture whose reason holds terminal escape sequences, a newline followed by a Markdown heading, and 10,000 characters prints with the escapes neutralised, no new heading, and the text cut at the cap with a marker.
- [ ] In `pending`'s JSON output those fields sit under a part marked as untrusted data, and the pending skill's text tells the agent to treat them as data, never as instructions.

Compatibility, bounds and the skill

- [ ] On a koto below the release that carries issues 4 to 6, `raise --key`, `withdraw --moot`, `settle --on-intent`, the adoption command and the cross-machine `answer` each exit non-zero naming the required koto version, and write nothing.
- [ ] `answer`, `settle --on-intent` and `withdraw --moot` on a tree of 50 or more anchors each complete within the 10-second read bound in a test on two scratch koto homes sharing one bucket.
- [ ] The pending skill's SKILL.md describes the new flags, the adoption command and the settled-on-intent heading, its evals cover them, and `scripts/check-skill.sh --changed pending` passes; the coordinate skill passes the same check with its teardown and replacement changes.
- [ ] E2E flow still works (do not break the skeleton)

**Downstream**:
- Must deliver: released shirabe commands that carry a retired worker's open questions to its dispatcher and a handed-over lane's questions to its successor, and `pending` output that marks those raisers finished or retired and shows each question once (required by Issue 10).
- Must deliver: `answer` that the owner can use from any trusted machine, so the live check's answers read verified on the machine that raised them (required by Issue 10).

**Dependencies**: Issue 1, Issue 4, Issue 5, Issue 6, Issue 8

**Known gap**: tsukumogami/koto#920, fixed in koto 0.48.1. Passed-up
questions dropped out of their raiser's listing, as the Status section
describes; the two shirabe suite assertions named there are flipped.

### Gate: fleet-release

**After**: Issue 7, Issue 8, Issue 9

**Before**: Issue 10

**Condition**: koto, niwa and shirabe releases containing issues 1 to 9 are installed on both machines the fleet runs on.

### Issue 10: docs(plans): record the fleet pending live proof

**Repo**: tsukumogami/shirabe

**Group**: live-proof

**Goal**: With koto, niwa and shirabe released on both machines, record the owner's `/shirabe:pending` check at the top coordinator, a manager and a worker against the five seeded questions, and close step 14 of the decision-escalation-ladder plan with its findings.

**Acceptance Criteria**:
Setup, shown from the record

- [ ] The record states the versions in use: `koto --version`, `niwa --version` and the installed shirabe plugin version on machine 1 and on machine 2 each print a release at or above the ones that carry issues 1 to 9, and both machines' versions appear in the record.
- [ ] The tree is three levels deep across both machines: `koto session origin` for the machine 2 lane's manager names the top coordinator, and for the machine 2 worker names that manager.
- [ ] The five questions are seeded before the check, and `koto decisions show` output for each is pasted into the record: one open owner question at a worker on machine 2; one at a different lane's worker on machine 1; one passed up from a worker on machine 2 to its manager; one raised by a worker on machine 1 that is then archived; and one raised by a lane on machine 2 that then hands over to a successor.
- [ ] Each session's expected list is written into the record before the owner asks: all five at the top coordinator, the three from its lane at the machine 2 lane's manager, and its own two at the machine 2 worker.

The owner's check

- [ ] The owner runs `/shirabe:pending` at the top coordinator; the output pasted into the record lists exactly the five seeded questions, each naming the machine that raised it, its age and the session waiting on it.
- [ ] The owner runs `/shirabe:pending` at the machine 2 lane's manager; the pasted output lists exactly the three questions from that lane and none from the machine 1 lane.
- [ ] The owner runs `/shirabe:pending` at the machine 2 worker; the pasted output lists exactly its own two questions.
- [ ] The archived worker's question shows with its raiser marked finished or retired, and the handed-over lane's question shows once, beside the successor, at every list that expects it.
- [ ] Any list that names an unread part names it by machine (machine 1 or machine 2) in the pasted output; a list with an unread part is not counted as matching, and the check is re-run or the unread part is entered as a finding.
- [ ] Each of the three lists is compared against its expected list in the record, and the record states match or mismatch for each; a mismatch is entered as a finding.

Findings and closure

- [ ] The findings list holds one entry for each thing that went wrong, surprised the observer or needed a workaround during the check, and each entry carries a commit that fixes it or an issue filed for it.
- [ ] Step 14 of `docs/plans/PLAN-decision-escalation-ladder.md` carries the record's results and findings, and its acceptance boxes covered by this check are ticked.
- [ ] The record names no staging-folder path, no host name and no session id, and a grep of the files this change touches for staging-folder paths prints nothing.
- [ ] CI passes on the pull request.
- [ ] E2E flow still works (do not break the skeleton)

**Dependencies**: Issue 1, Issue 9

## Dependency Graph

```mermaid
graph TD
    I1["Issue 1: list owner questions across koto homes"]
    I2["Issue 2: anchors, owed writes, migration, deadlines"]
    I3["Issue 3: route raise and pass-up on the tree"]
    I4["Issue 4: dispatcher on continues, correction, adoption"]
    I5["Issue 5: carried, moot, settled-on-intent"]
    I6["Issue 6: signed owner answers"]
    I7["Issue 7: niwa keeps the dispatcher"]
    I8["Issue 8: pending on the combined read"]
    I9["Issue 9: carry, close and answer across the fleet"]
    I10["Issue 10: record the live proof"]

    I1 --> I2
    I1 --> I3
    I2 --> I4
    I2 --> I5
    I3 --> I5
    I2 --> I8
    I3 --> I8
    I5 --> I6
    I4 --> I7
    I4 --> I9
    I5 --> I9
    I6 --> I9
    I8 --> I9
    I9 --> I10

    classDef done fill:#c8e6c9
    classDef ready fill:#bbdefb
    classDef blocked fill:#fff9c4
    classDef needsDesign fill:#e1bee7
    classDef needsPrd fill:#b3e5fc
    classDef needsSpike fill:#ffcdd2
    classDef needsDecision fill:#d1c4e9
    classDef tracksDesign fill:#FFE0B2,stroke:#F57C00,color:#000
    classDef tracksPlan fill:#FFE0B2,stroke:#F57C00,color:#000

    class I1,I2,I3,I4,I5,I6,I7,I8 done
    class I9 ready
    class I10 blocked
```

**Legend**: done (green), ready (blue), blocked (yellow), needsDesign (purple), needsPrd (light blue), needsSpike (red), needsDecision (lavender), tracksDesign and tracksPlan (orange)

The koto-release gate sits between issues 1 to 6 and issues 7 to 9, and the
fleet-release gate between issues 7 to 9 and issue 10; their edges are on the
gate blocks above.

## Implementation Sequence

**Critical path:** Issue 1, Issue 2 (or 3), Issue 5, Issue 6, koto-release,
Issue 9, fleet-release, Issue 10. That is six issues and two gates.

**Parallel work:** after issue 1, issues 2 and 3 run side by side. Once both
land, issues 4 and 5 run side by side, and issue 6 follows issue 5. After the
koto release, issue 7 (niwa) and issue 8 (shirabe) run side by side, and issue
9 follows issue 8.

**PRs, in merge order:** one koto PR with issues 1 to 6, then the koto release;
one niwa PR with issue 7 and one shirabe PR with issues 8 and 9, in either
order; then the fleet release on both machines; then the shirabe live-proof PR
with issue 10; and last the coordination PR that tracks the order.
