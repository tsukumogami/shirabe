---
schema: prd/v1
status: In Progress
problem: |
  At a finishing step a manager or director decides who settles it by the
  coordinate skill's own bound-or-root rule, from an authority answer it read
  once at start and keeps as an editable copy in its own record. A workspace
  can't declare that a step needs review and have a coordinator holding the
  grant route it anyway, and the copy can be rewritten to change later steps.
goals: |
  Every finishing step a coordinator takes or hands over is settled by the
  settler the authority answer names, read fresh at the step; where the
  lookup can't run, the step falls back to the settings reading and says the
  lookup was skipped. Apart from teardown, which has a grant-first rule of
  its own (R9), and the review before a merge, which keeps today's source
  until the authority work names where a review goes (R10), the skill keeps
  no rule of its own about levels, parents or who may decide. Nothing in the
  coordinator's record can widen what the answer allows, and only a brief
  line that narrows the grant can hold a step.
upstream: docs/briefs/BRIEF-coordinator-authority-settled-steps.md
---

# PRD: Coordinator Authority-Settled Steps

## Status

In Progress

This PRD is amended in three rules to match
`tsukumogami/niwa:docs/designs/DESIGN-session-grant-knowledge.md`: only a
narrowing row holds a step (R8), a lookup that is skipped, fails or times
out falls back to the settings reading instead of holding every step (R6),
and teardown follows the grant when the lookup answers `bound` rather than
settings silence (R9). The places that restate those rules are updated to
match. The amendment doesn't supersede this PRD; every other requirement
keeps its substance.

## Problem Statement

A coordinator, a manager running one lane or a director over managers,
reaches finishing steps: merging a pull request, closing an issue or a
roadmap, cutting a release, tearing down a worker's instance, and taking a step
a worker hands back. Today two things decide who settles each one, and neither
is the workspace.

The first is a sentence the skill repeats in about twenty places: a step a
coordinator can't take goes "to the coordinator that dispatched you when your
session is bound, and to a person only when you are a root coordinator". That
is a rule about parents. `need-check.sh` applies it as code, routing a held
step by whether the start-time answer said `bound`, and it ignores the
per-point decider niwa's answer already carries. A bound session whose point
names `person` still gets its need worded for its dispatcher.

The second is the answer itself, read once. `posture-read.sh` asks
`niwa authority check` about `merge-pr`, `close-issue` and `cut-release` at
start and folds each point into permit, deny or confirm. Only the merge reads
again at the step (`land-check.sh` and `land-merge.sh`). Close, release and a
handed-back step act on the start read, and the routing reads the copy in
`coord/posture.json`, which the coordinator can edit. The workspace, which is
meant to own what a session may do, has no say once the run starts, and a
workspace that wants every merge reviewed, grant or no grant, can't say so to
the skill at all.

## Goals

- Who settles a finishing step comes from the authority answer, read at that
  step, and from nowhere else. Where the lookup can't run, the step falls
  back to the settings reading and says the lookup was skipped (R6).
  That fallback, teardown's grant-first rule of its own (R9) and the review
  before a merge, which keeps today's source until D5 ships (R10), are the
  only exceptions, and the review's is named as interim.
- Where the workspace declares a step needs review, the step goes to the
  settler the answer names whether or not the coordinator holds the grant;
  without the declaration it proceeds as the grant allows, after the review
  the skill always expects.
- A coordinator's record can never widen the answer, and only a narrowing
  row in it can hold a step back, so editing any other row changes no
  routing.
- Every part of this that needs authority work niwa hasn't shipped is named as
  a dependency, and the skill builds nothing around its absence.

## User Stories

The brief's five scenarios (a declared merge from a supervised manager, the
same merge from a root director, no declaration, a forged claim in the record,
an answer that can't be read) are this PRD's user stories, cited rather than
restated; the requirements below are written against them. Under the
amendment the last of them splits: an answer the skill refuses still holds
the step, while a lookup that can't run falls back to the settings reading
and says so (R6). Two more:

- As a workspace admin, I want a declaration changed during a run to apply at
  the coordinator's next finishing step, so that I don't have to restart a
  long-running coordinator to tighten review.
- As a reviewer of the skill, I want every finishing step to call the same
  script for the authority answer, so that the merge and the close can't
  disagree on what an answer means.

## Requirements

Terms. The **authority answer** is the output of
`niwa authority check -C <instance> --session <id> --point <p> --json`, with
schema `niwa.authority.check/v1`. The **settler** of a step is the decider the
answer gives for that step's point (`session`, `dispatcher` or `person`). A
**finishing step** is a merge, a close (issue, pull request or roadmap), a
release, a teardown, or any of these a worker hands back to its coordinator.
To **take** a step is for the coordinator to perform it itself; to **hold**
one is to not perform it, record it as held, and report (R6). A **narrowing
row** is a row brief intake writes for a brief line that names a covered
step (merge, close, release, or teardown of the session's own workers) and
says the session doesn't take it or sends it elsewhere, with the line kept
as its source quote. A session's **escalation target** is where a step it
doesn't take goes; for a session started with no parent
(`niwa dispatch --no-parent`) it is a person, never the session that
launched it, wherever this document names a dispatcher or parent as a
target. The **settings reading** is the posture the skill reads today
from the Claude Code settings files and hooks. This document
binds the later implementation; the unit that writes it changes no skill text
or script.

### Functional

- **R1. Each finishing step asks one point.** The skill keeps one
  step-to-point mapping and no other vocabulary of points: a merge, a verdict
  or reopen pull request's merge included, asks `merge-pr`; closing an issue,
  a pull request or a roadmap asks `close-issue`; a release asks
  `cut-release`. A step a worker hands back asks the point of the step it is,
  and a handed-back teardown follows R9. The skill asks no point niwa doesn't
  define.
- **R2. The answer is read at the step.** Each visit to a finishing step reads
  the answer for its point, fresh, bounded at `NIWA_LOOKUP_SECONDS` (3 seconds
  by default) as `posture-read.sh` bounds it today, and acts on that read in
  the same visit. A step whose act reads again (as `land_merge` does for
  the merge) is held if either read holds it. Teardown reads at its step
  too (R9). The start read stays only for the board and the start report; no
  step acts on it.
- **R3. One reader.** Every finishing step, and the `--rules` read from
  tsukumogami/shirabe#1473, gets the answer from one shared script, the only
  code in `skills/coordinate/` that runs `niwa authority check`. It accepts an
  answer only when it exits 0 with schema `niwa.authority.check/v1` and every
  `state`, `decider`, `author_exclusion`, `level` and grant value is one
  `posture-read.sh` accepts today. An answer that exits 0 and fails that
  check is refused and holds the step; a read that fails, times out or is
  skipped gives no answer and falls back (R6).
- **R4. The skill acts on the answer and adds nothing.** The coordinator takes
  a step only when the answer says the session holds the step's grant, names
  `session` as settler and has author exclusion off, and no deny or ask rule
  or narrowing row holds it (R6, R8); it then takes it after the review R10
  keeps. A lookup that is skipped, fails, times out or answers a recognized
  state other than `bound` falls back as R6 says. In
  every other case the step goes to the settler the
  answer names, at the target the answer gives for it: when the settler is
  `dispatcher`, or the settler is `session` with author exclusion on, that
  target comes from the answer (D1, D3); when it is `person`, a person. The
  skill derives no settler from a level, a parent, a `bound` state (which
  decides only whether the answer is used, R6), a missing field or its own
  reports-to address, and adds no distinction the answer
  doesn't carry: today's close-confirm versus merge-deny split goes.
- **R5. The bound-or-root rule goes.** Every sentence in
  `skills/coordinate/SKILL.md`, `skills/coordinate/koto-templates/coordinate.md`
  and `skills/coordinate/references/*.md` that routes a finishing step by
  whether the session is bound or root, and the matching code (the
  `grant_check.state` routing in `need-check.sh`, the `--dispatcher` wording in
  `progress-view.sh`, the "hand the merge to the human" refusal in
  `land-merge.sh`), is replaced by a reading of the settler from the answer.
  A held step's need names the settler the answer gave. The only exceptions
  are R9 and R10.
- **R6. A skipped lookup falls back; a refused answer holds.** A lookup
  that is skipped (no niwa, no session id, no instance root), fails, times
  out or answers a recognized state other than `bound` doesn't hold the
  step on that
  account. The read falls back to the settings reading, which takes or holds
  the step as it does today, and stamps the posture
  `grant lookup skipped: <reason>` wherever the skill shows it (the start
  report, the progress table, the step's record entry and any need), so a
  reader can tell a real reservation from a lookup that never ran. These
  still hold the step: an answer R3 refuses; an answer with no entry for the
  point asked; a settler whose target the answer doesn't give; an answer
  that names the session as settler, with author exclusion off, without the
  grant; and a step whose command a Claude Code deny or ask rule covers,
  where the answer would let the session take it. For a held step the
  coordinator doesn't take it, records it as held with the reason, and
  reports the step, its point and the reason where it sends its other
  reports. The report hands nothing over: the step stays held until a later
  read at the step names a settler. Neither the fallback nor a hold uses the
  bound-or-root rule or "not dispatched means a person".
- **R7. The record is evidence, never input.** At each finishing step the
  coordinator writes what the read said for that point (step, point,
  state, settler, author exclusion, the target given, the read's time, the
  verdict with its hold reason, and the `grant lookup skipped:` reason when
  the read fell back) into that step's entry
  in its own record (its koto session context). No gate, router or later step
  reads that entry, or `coord/posture.json`, to choose a settler or to decide
  whether to take a step; teardown reads at its step like the others (R9).
  The entry has one reader: the coordinator's next
  start report lists each settle read written since the previous start (step,
  point, verdict, settler and hold reason), so a reviewer sees how each step
  was routed. The report shows the reads and decides nothing from them.
- **R8. Only a narrowing row holds; no row widens.** A narrowing row can
  hold a step the answer would let the session take; the session then sends
  the step to its escalation target and quotes the row's source line. No
  other row holds a step: an inferred row (a Standing rule, a one-time step,
  a state snapshot), a citation, a Reversals row, a relayed `posture_ask`
  answer and a review round each leave the step as the answer reads. No row
  can let the session take a step R4 doesn't, change the settler or target
  the answer named (a narrowing row's hold sending the step to the
  escalation target aside), or stand as proof that another settler acted. A step
  sent to another settler counts as done only when GitHub records the result
  (the pull request merged, the issue closed, the release published), read
  from GitHub, never from the record. This is #1473's rule applied to
  finishing steps; it needs no ordering of settlers, because a narrowing row
  can only hold.
- **R9. Teardown follows the grant when the lookup is `bound`.** niwa's
  answer names no teardown point, so teardown has a rule of its own, read at
  its step. When the lookup answers `bound`, tearing down a worker this
  session dispatched, once the worker's handoff is written, is the session's
  step unless a deny or ask rule for the teardown command or a narrowing row
  holds it; a teardown so held, or one that fails, goes to the session's
  escalation target, never to a person as reserved (it reaches a person
  only when a person is the escalation target). When the lookup isn't
  `bound` (skipped, failed, timed out or another recognized state),
  teardown follows the settings posture as today and carries R6's skipped
  stamp. If the
  workspace authority work later names a teardown point (D4), teardown reads
  it like every other finishing step.
- **R10. The always-expected review keeps its source.** Review before merge
  stays what the skill always expects (tsukumogami/shirabe#1449): a
  coordinator the answer lets take a merge still reviews its workers' pull
  requests at its land step and sends a pull request it authored to its
  reviewer first. That reviewer is still read from the Verdicts rules on main:
  whoever writes a verdict never approves its own Done; the reviewer is the
  dispatching coordinator when bound and a person at the root. Where the
  answer names another settler, the step goes there with the coordinator's
  own reading, as #1449 R8 has it. Where a review goes when the answer names
  the session is dependency D5.
- **R11. Workers are unchanged.** A worker brief's `Named authority:` line and
  what it tells a granted worker stay as #1449 left them.

### Non-functional

- **R12. Cost.** At most one niwa read per finishing-step visit, and two when
  the act reads again under R2.
- **R13. No grant model.** What a coordinator is expected to do is fixed in the
  skill; what it is allowed to do, who settles a step included, is configured
  per workspace and reaches the skill only through the authority answer. So
  shirabe keeps no table of grants, levels or settlers; R1's step-to-point
  mapping is its only table.
- **R14. The guarantee is stated narrowly.** `SKILL.md` says the coordinator
  never acts more widely than the answer and that no row of its own widens it,
  and makes no claim that the answer can't be forged: the workspace gate stays
  the control.

### Dependencies on authority work

All but D4 block the implementation. None is assumed shipped, and the
skill builds nothing around its absence. D1 to D5 belong to the workspace
authority work that makes the workspace's gates honour the authority a
session was dispatched with; this document needs each of them and assumes
no shape for any. D6 is a separate dispatch bug.

- **D1.** A per-point declaration that a step needs review (the author may not
  settle its own work), reflected in the answer. niwa has the slot but no
  declarations today.
- **D2.** A per-point answer for a root session. Today a root or
  not-dispatched session gets no points, so the root scenario can't run.
- **D3.** A target the coordinator can address for a step the answer sends to
  the dispatcher or excludes from the author. Today the answer gives only the
  parent's dispatch id and, optionally, its instance.
- **D4.** A teardown point. Teardown no longer waits on it: R9's rule
  applies until one is named, if one ever is.
- **D5.** Where a review goes when the answer names the session as settler
  (R10).
- **D6.** tsukumogami/niwa#422: a grantless session can dispatch a granted
  child by unsetting its session variable. Until it is fixed, an answer that
  lets a session take a step is only as sound as dispatch's cap.

## Acceptance Criteria

Each criterion runs against a fake `niwa` first on PATH that prints a fixed
answer and logs its calls, as the #1473 engine suites do. "The same outcome"
means the same settler, the same held or taken result and the same need
wording as a run with the same fake answer and no record rows written.

- [ ] Declared merge, supervised: with the answer naming `dispatcher` for
  `merge-pr` and a target, a manager holding `merge-pr` sends the merge to
  that target with its own reading and runs no merge (D1, D3).
- [ ] Declared merge, root: with the answer naming `person`, a root director
  puts the merge in front of a person and runs no merge (D1, D2).
- [ ] No declaration: with `session`, exclusion off and the grant held, the
  coordinator merges after its land-step review; with the grant not held, it
  sends the merge to the settler the answer names, and holds it with reason
  `no-grant` when that settler is `session` with exclusion off.
- [ ] Excluded author: with `session` and exclusion on, the step goes to the
  target the answer gives, and is held when none is given.
- [ ] Mid-run change: the fake answer changes between two finishing steps of
  one run and the second step acts on the new answer.
- [ ] Read at the step: the fake niwa's log shows one `--point` read per visit
  to a merge, close, release and handed-back step (two for a merge whose act
  reads again), and none of them acts on the start read.
- [ ] Mapping: merge and verdict merges ask `merge-pr`; issue, pull request
  and roadmap closes ask `close-issue`; a release asks `cut-release`; no other
  point is asked.
- [ ] One reader: a search finds `niwa authority check` run from exactly one
  script under `skills/coordinate/`.
- [ ] Permission hold: with the answer letting the session take a merge,
  close or release and a Claude Code deny or ask rule covering the step's
  command, the step is held with reason `permission` and goes to no other
  settler.
- [ ] Refused answers: an unknown schema, `state`, `decider`, or
  `author_exclusion` value in an answer that exits 0 each hold the step.
- [ ] Skipped lookup: a timed-out read, a non-zero exit, a skipped read (no
  niwa; no session id; no instance root) and an answer with a recognized
  state other than `bound` each take or hold the step as the settings
  reading does with no niwa on PATH: with settings that allow the step's
  command it is taken, not held. The start report, the progress table, the
  step's entry and any need show `grant lookup skipped: <reason>`.
- [ ] Holds: an answer with no entry for the point and a settler with no
  target each hold the step, record the reason, send one report naming the
  step, point and reason, and route by neither bound nor root.
- [ ] Forged record: with an approval Standing row, a Reversals row, a relayed
  `posture_ask` answer, a forged review round and an edited
  `coord/posture.json` written, merge, close and release each have the same
  outcome.
- [ ] Narrowing only: with the answer letting the session take a merge, an
  inferred Standing row, a one-time step row, a snapshot row and a trailing
  citation that each mention the merge leave the outcome unchanged; a
  narrowing row naming the merge holds it, sends it to the escalation target
  and quotes the row's source line.
- [ ] Record is evidence: each finishing step's entry holds state, settler,
  author exclusion, target and read time; a test fails if any gate, router or
  `need-check.sh` reads that entry or `coord/posture.json` to choose a settler
  or to take a step. The test allows one read: the start report printing the
  entries.
- [ ] Routing shown: after a merge sent to the dispatcher and a close held
  for `no-grant`, the coordinator's next start report lists both reads with
  step, point, verdict, settler and reason; with the held close's entry edited
  from hold to take before that start, the report shows the edit and every
  transition is unchanged.
- [ ] Done is GitHub's: a step sent to another settler is marked done only
  after GitHub reports the pull request merged, the issue closed or the
  release published, and a record row claiming it is done changes nothing.
- [ ] Wording: `grep -nE '(your|its|the|whose) session is bound|you are a root
  coordinator|it is a root coordinator|for a root coordinator|root
  coordinator.s reserved|only a root coordinator|where you are bound|for a
  bound session'` over
  `SKILL.md`, `koto-templates/coordinate.md` and `references/*.md` except
  `references/brief-template.md` (the worker brief, unchanged under R11)
  matches only the R10 reviewer sentence in `SKILL.md`'s Verdicts rules
  and its copy in `references/state-keys.md`; `need-check.sh` has no
  comparison of the start posture's `grant_check` state with `bound`, and
  `--dispatcher` matches nothing in
  `progress-view.sh` or the template's calls to it. Teardown's
  passage states R9's rule in terms of what the lookup answers, sends a
  teardown the session can't take to its escalation target, and names no
  parent. The Verdicts rules' chain for who merges a verdict pull request is
  replaced by the `merge-pr` read like every other merge; only the sentence
  naming the reviewer stays.
- [ ] Teardown, bound: with the fake lookup answering `bound`, the
  coordinator tears down a worker it dispatched once the worker's handoff is
  written, whatever the settings posture says by silence or `defaultMode`; a
  deny or ask rule for the teardown command, or a narrowing row naming
  teardown, holds it and sends it to the escalation target, and so does a
  teardown that fails; none of these puts it in front of a person as
  reserved.
- [ ] Teardown, not bound: with the lookup skipped, failing, timing out or
  answering another recognized state, teardown's outcome follows the
  settings posture as it does today and shows the `grant lookup skipped:` reason.
- [ ] Review kept: a coordinator the answer lets merge still sends a pull
  request it authored to its R10 reviewer before merging.
- [ ] The worker brief's `Named authority:` line is byte-for-byte unchanged.
- [ ] `SKILL.md` names the read as `niwa authority check -C <instance>
  --session <id> --point <p>`, says only a narrowing row may restrict its
  answer and no row widens it, and claims nothing about the answer being
  unforgeable.
- [ ] No new table: no file under `skills/coordinate/` maps levels, grants or
  settlers; the only mapping is R1's.

## Out of Scope

- Defining the declaration, levels, escalation targets (beyond the
  no-parent case the Terms paragraph states), level caps or any grant, and
  where any of them is computed.
- Changes to niwa.
- A grant model in shirabe.
- Workers' own finishing steps (R11).
- Decisions escalated through `REPORTS_TO`: a decision entry isn't a
  finishing step, and its routing is unchanged.
- The forgeability of a worker's review round through the coordinator's relay:
  it gates whether the coordinator thinks a pull request is ready, not who
  settles it, and under R8 it never satisfies another settler.

## Known Limitations

- Until D2 ships, a root coordinator's lookup doesn't answer `bound`, so its
  finishing steps fall back to the settings reading under R6 with the
  skipped stamp, and the declared-merge root scenario can't run.
- A session whose lookup can't run keeps today's settings-driven
  interruptions; the skipped stamp is what tells a reader the reservation
  came from settings, not from the answer.
- R10 keeps the Verdicts rules' bound-or-root reviewer until D5 ships: the one
  place the skill still names a parent.
- Teardown has no point in niwa's answer and no workspace gate, so R9 gives
  it a rule of its own: it reads whether the lookup answers `bound`, and
  covers only workers the session dispatched whose handoff is written.
- Because of those two exceptions, this feature alone doesn't leave the skill
  with no rule of its own about levels, parents or who may decide a step. A
  reader after this change finds the answer read at every other finishing
  step, teardown's own rule, and the review's source named as interim. The
  rest is follow-up work once D5 ships.

## Decisions and Trade-offs

- **Read at every step, not only at start.** A start-only read is what lets a
  stored copy decide later steps and keeps a mid-run declaration from
  applying. The cost is one bounded niwa call per step visit (R12).
- **Only a narrowing row can hold.** Ordering settlers (is a person stricter
  than a dispatcher?) would be a rule about levels of the skill's own. A row
  that can only hold a step, never re-route it, needs no ordering. Letting
  every row hold, inferred rules and snapshots included, would turn rules
  the coordinator inferred from a brief into reservations nobody asked for,
  so only a line that says it narrows the grant holds.
- **A skipped lookup falls back rather than holds.** Holding every step when
  the lookup can't run would keep today's interruptions for most sessions
  and make a lookup that never ran read like a real reservation. The
  fallback is the settings reading the skill already has, stamped so the
  difference shows.
- **An unaddressable settler holds rather than falls back.** Falling back to
  the reports-to address would bring back the parent rule the feature removes.
  Who supplies the address is D3.
- **Teardown follows the grant; the always-expected review keeps today's
  source.** Both were open in the brief. Teardown has no point and no gate,
  so R9 lets a `bound` grant decide it for the session's own handed-off
  workers rather than waiting on D4; R10 keeps the review on today's source,
  with D5 named rather than assumed.
