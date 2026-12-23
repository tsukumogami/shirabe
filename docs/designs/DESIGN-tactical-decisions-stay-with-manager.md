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

### Decision 1: How a question goes back to its lane

Resolved inline.

A director that receives "may this merge?" needs a third outcome beside settle and
pass up. It has to work on a question waiting on the director, one already passed
further up, and one raised straight to the owner. It must need no record that the
director is in doubt, choose no option, and leave the owner's answer visibly empty.
The raiser then has to learn that the decision is its own.

koto offers four ways to end or move a question. An `answer` picks something, and a
session's answer is refused once the question waits on a person. A `withdrawn`
answer is the raiser's alone. A `carry` moves the question to another session. A
`moot` closes it with a reason and no answer, and counts when written by the raiser,
a session continuing it, or one on its dispatcher chain. An isolated run showed a
director's moot closing a question in each of the three positions, with
`answer: null` and `closed_by` naming the director. It left no owner precedent.

Key assumptions:

- koto keeps printing a moot under `closed_by` with its session and reason, and
  never as an answer.
- A coordinate run survives a moot close, which needs the fix of #2835 first.

#### Chosen: a return command that writes a moot with a fixed first sentence

`shirabe question return <identity> --in <session> --decision <which> [--note
<text>]` closes the question with koto's moot. The command writes the first sentence
of the reason itself: that a session returned the question, which of the six
decisions it is, which manager decides it, and that the owner gave no answer. A note
follows, marked as the returning session's words. Coordinate runs recognise a return
by that sentence and by nothing else.

It adds one rule koto doesn't have. The caller must sit above the lane's manager on
the raiser's dispatcher chain, so a manager can't return its own worker's question:
that one it settles. The chain walk is `dispatch_chain`, which `withdraw --moot`
already uses, so no session gains the power to close a question it can't close today.

Until the command ships, the same result comes from two existing steps. The director
messages the manager, and the session that raised the question withdraws it with a
fixed reason. That needs no new code and doesn't touch the moot path.

#### Alternatives Considered

**Settle with the text "yours to decide"**: a director can do this today for a
question that waits on it. Rejected because the record would show a session's answer
that chose something, and koto refuses it once the question waits on the owner, which
is where most of these questions end up.

**Carry the question down to the manager**: the question would keep its identity and
land with the right session. Rejected because `shirabe` goes on treating a carried
owner question as the owner's, on purpose, so that a takeover can't turn it into a
session's. Relaxing that would weaken a protection.

**Keep only the interim, where the raiser withdraws**: no code at all. Rejected as
the lasting form because it fails when the raiser has ended, and the record names the
raiser as the one who closed it, not the director that judged it.

**A new kind of koto record**: the cleanest reading for every tool. Rejected here
because it changes koto, which is out of scope, and a moot with a fixed sentence says
the same thing. If koto later offers a disposition for it, the command can write that.

### Decision 2: Where the check on a question to a person lives

Resolved inline.

Four places can put a question in front of a person: `question raise`, `question
pass-up`, `need-check.sh` with the coordinate template's surfacing states, and
`question render`, which builds the owner's prompt. A rule kept in one of them is
bypassed through the others. The rule itself needs to know which decision is asked
for, and why a person has to make it. Neither is in a question's content today.

A check that reads the wording would refuse "should we document how merges work?"
and accept a merge question phrased as something else. So the asker has to declare.
Question content is stored once and a pass-up doesn't rewrite it, so a session that
passes up an older question needs its own place to declare.

Whether anyone on the chain may take a step can be read live. `niwa authority check
--json --session <id> -C <dir>` answers in about 35 ms and names the parent's session
and instance, so the chain can be walked with niwa as it is. Asked about a session in
the wrong instance, it answers `not-dispatched`, and niwa says that answer grants
nothing.

Key assumptions:

- A question's record names the agent session that raised it, in its decider.
- The parent instance named by niwa is on this host. When it isn't, the reading is
  unavailable, not empty.

#### Chosen: optional declarations, judged by one check in `shirabe`

Question content takes four optional keys: which tactical decision it asks for, or
`none`; the person's matter and what it states; whether the checks at the head were
read; and the unit it's about. `pass-up` takes the same as options and records them
with its ground. A new module, `question/tactical.rs`, holds the one check. `raise`,
`pass-up`, `return` and `render` call it directly, and `need-check.sh` calls it as
`shirabe question check`.

At raise and pass-up to a person, a missing declaration is refused, and so is a
tactical decision with no matter that holds up. The refusal names the manager as the
one who decides. A question to a coordinator is never refused by this rule. At render,
an old request for a merge or close that someone on the chain may take is left out of
the owner's prompt, and stays in every listing.

A failed reading affects only a denied step with no refusal quoted. It's sent to the
dispatcher, or accepted when there is none, and both say the reading failed.

#### Alternatives Considered

**Classify the prose**: no new keys, and it would cover old questions. Rejected
because it can be talked round by accident or on purpose, and a wrong refusal of a
real credential request is the failure this design most has to avoid.

**Check only in `need-check.sh`**: that is where the authority is read today.
Rejected because `question raise --to person:owner` doesn't go through it, and that
is the path the reported questions took.

**Redirect a refused question to the dispatcher**: the asker wouldn't have to do
anything. Rejected because the session that made the mistake would never see it, and
the next brief would repeat it.

**Refuse every question that has no declaration, in every listing**: simple and
strict. Rejected because questions already open would vanish from the owner's view
when some of them are real.

### Decision 3: How a held result stops holding the run and the owner

Resolved inline.

`origin_hold` is a state of the run. While a result waits there nothing else lands,
and its only question goes to the owner. The hold itself is right: a result that
can't be tied to its worker must not count as evidence. Three things around it are
wrong. A merge on GitHub settles whether the work landed and nobody looks. The first
reader is the owner even when a director is there. And the hold belongs to one unit
but stops them all.

An accepted result also loses its unit. `coord-log.sh unit` answers with the leg only
when `take_report` was entered from `wait_leg`, and an accept enters it from
`origin_hold`, so the last worker to send a message is taken instead (#2971).

Key assumptions:

- The Holdings section's Branch column holds the branch recorded at dispatch.
- Tying a result to its worker better is #2912's work, scoped in draft #2978. This
  decision covers only what happens when it can't be done.

#### Chosen: the hold moves onto the unit, and a merge closes it

Each held result gets its own record, keyed by the unit's topic, with its status, its
leg, when it was held and any question open about it. Writing that record is all
`origin_hold` does before the run goes back to `wait`. From there each look for new
reports re-reads the held units.

A held unit then ends in one of four ways. When GitHub shows every pull request of
the unit merged, the manager closes the unit on that fact, the result stays marked
unconfirmed, and any open question about it is withdrawn. When GitHub can't be read,
the unit stays held and the next look tries again. In any other case the director
reads it first: it refuses the result, which frees the unit for a new attempt, or
passes the question up with its own reading. And a verified person can accept it, as
today. A manager nobody dispatched asks the person who started it.

A pull request counts for a unit only when the unit's record named it before the
result arrived, or its head is the branch recorded at dispatch in the unit's own
repository and not in a fork. An accept goes to `take_report` with the held unit's
own topic and leg, which fixes #2971 for results that came on a leg and by message.

#### Alternatives Considered

**Keep the state and only change who is asked**: a small edit to one question.
Rejected because the run would still stop for every other unit, now waiting on a
director.

**Let the director accept the result**: faster, and the director often knows.
Considered and not taken. Accepting says that a result came from the worker it
claims, and only a verified person says that today. Moving it to a session would
weaken a control.

**Close on any merged pull request the result names**: simpler matching. Rejected
because the unconfirmed result would then choose its own evidence.

### Decision 4: How a manager settles a scope question in its lane

Resolved inline.

`settle` refuses a question that carries `changes-scope`, recorded by the settling
session or one below it. The ground is reserved because changing what was agreed is
the owner's call. Workers use it for much less: a line in the brief that turned out
wrong, or a plan step that needs another function in the same file. The manager wrote
that brief. Today it can only pass the question up or have the worker raise it again.

The question is how to let the first kind through without letting a real change of
scope pass as one.

Key assumptions:

- #2982 is fixed first. Until then a manager that took a run over isn't stopped by
  any ground, and a relaxed check on top of that would hide it.
- A coordinator run's `record/holdings` key is the manager's own record of its units,
  and the binary can read it, as its dashboard does.

#### Chosen: a strict check inside `settle`, on facts koto and the record hold

`settle` takes `--inside-lane <unit>` and `--touches <text>`. With both, a question
whose only reserved ground is `changes-scope` is settled, when the settling session
dispatched the raiser, nobody on the question's chain recorded that the change
reaches outside the lane, and the question names that unit and the unit is in the
manager's own record. The settle records the manager as the decider, the worker's
ground by its entry, the unit, and what the change touches.

Any other ground refuses as today. So does each missing condition, by name, and every
refusal says how a question inside the lane can still be resolved. A change that
reaches outside goes to the manager's reviewer.

A manager has two names in koto, its run and its session's anchor. Both count as
"dispatched the raiser" when koto's record joins them. After a takeover, the new
manager counts only when koto recorded the takeover. A statement by the manager, or a
link it wrote itself, isn't enough.

#### Alternatives Considered

**Drop `changes-scope` from the grounds a manager is stopped by**: one line.
Rejected because the ground is true of some questions, and a manager would then settle
those too.

**Settle without the unit when the manager says it's inside**: covers questions that
name none. Considered and not taken. The unit is the only condition that ties the
question to the manager's record; without it the check rests on the manager's word.

**Leave it to the two manual routes**: the raiser withdraws and raises it again
without the ground, or the manager closes it as moot. Rejected as the lasting answer
because both leave a record that hides that the manager decided. They stay for the
cases the check refuses.

**Take the manager's word after a handover with no recorded takeover**: rejected
because any session could then claim any lane. A command that records a handover is
tsukumogami/niwa#1666.

### Decision 5: What ships in which order

Resolved inline.

The wording alone stops most of these questions, since a manager that reads its brief
and knows a decision is its own doesn't ask. It changes no workflow template. The rest
touches the coordinate template and scripts that other open work is changing too.
#2835 has to be fixed before anything new closes a question as moot, and a run keeps
the release it started on, so a fix and a command that needs it shouldn't arrive
together.

Key assumptions:

- A run that is live when the return command ships may still be on an older release.
  One release between the two makes that rarer. It doesn't rule it out.

#### Chosen: wording, then the #2835 fix, then one change per behaviour

The wording ships first and adds no instruction that needs the fix. The fix of #2835
ships second, by itself. The return command follows at least one release later. Then
the check before a person is asked, held results, the scope settle once #2982 is
fixed, and last the remaining workflow text and a manager's standing.

#### Alternatives Considered

**Fix #2835 in the wording change**: the interim could then use `--moot`. Rejected
because the first change would no longer be text only, and running coordinators on
older releases would still stop.

**One change for everything**: one review. Rejected because it would hold the wording
back behind template work, and nobody could review it well.

**The return command first**: it's what #2977 asks for by name. Rejected because it
would stop the runs it's meant to free.

## Decision Outcome

**Chosen: decide in the lane, return what arrives, and check what goes to a person**

### Summary

The texts say that six decisions are the manager's, and stop telling it to wait for
clearance. A director that still receives one returns it with `shirabe question
return`, which closes it as moot under a sentence the command writes, so the record
never shows an answer nobody gave. A question on its way to a person declares what it
asks for and which person's matter makes it a person's. One check in `shirabe` judges
that for every path, reading the live authority of the whole dispatcher chain for a
step said to be denied.

A result that can't be tied to its worker is held on its own unit. GitHub's record of
the merge closes the unit, and otherwise the director reads it before a person does.
A manager settles a scope question about its own brief under a strict check, once
#2982 is fixed.

### Rationale

The pieces cover each other's gaps. The wording removes most questions at the source
but can't reach a brief already sent. The return catches what still arrives, including
a question that declares itself as something else, and it needs a person or a director
to notice. The check catches what nobody would notice, but only what is declared.

They also agree on who decides and who acts. Nothing here takes a step. A returned
question tells the manager to decide. If the decision is to merge, `land` reads the
grant, the checks and GitHub's rules exactly as before. That is why the same design
can move decisions down and leave every permission where it is.

The assumptions were checked against each other. The return relies on moot closes
being safe, and the order puts #2835 first. The check at render tells a session to
return a request, and the return ships before it. The scope settle relies on grounds
holding after a takeover, and it waits for #2982. A return refuses a question whose
matter holds up, so the declaration format ships with the return and not after it.

## Solution Architecture

### Overview

The change has three layers. Text tells each session what is its own. The `shirabe
question` commands gain a declaration, one check on it, a return and a scoped settle.
The coordinate workflow uses those commands and stops asking a person at the steps
that did so by construction. koto stays the record, niwa stays the source of
authority, and GitHub stays the source of what merged.

### Components

**Texts.** `render-brief.sh` writes one authority paragraph for a coordinator and
another for a worker. The coordinator's says the six decisions are its own, that any
grant named was true at dispatch, that `niwa authority check` gives the current one
and wins, and that a step it can't take is handed up with the decision made. The
worker's keeps today's line. The Manager and Director lists in
`skills/coordinate/SKILL.md`, `references/loop.md` and
`references/question-procedure.md` say the same thing from each side.

**`question/content.rs`.** Four optional keys join the closed list, written after the
present ones so that stored bytes of existing questions don't change:

| Key | Values |
|---|---|
| `asks` | `review`, `merge`, `close`, `leave-open`, `order`, `assign`, `none` |
| `matter` | `kind` (one of the six), what it states, and `refusal` with the quoted text |
| `checks` | `read` or `not-read`, for a merge asked of a person |
| `unit` | the unit's topic in the manager's record |

**`question/tactical.rs`.** New. It holds the table of six matters, reads the
declaration, and returns one of `pass`, `tactical`, `incomplete` or `unavailable`,
with the reason. It never reads the question's prose.

**`question/authority.rs`.** New. It answers one question: may the asker, or any
coordinator above it, take this step on this repository? It finds the asker's agent
session from the question's decider, runs `niwa authority check --json` for it, and
walks up using the parent's session and instance from each answer. The result is
`held`, `not-held` or `unavailable`. A timeout, a parent on another host, a missing
directory, or `not-dispatched` for a session koto shows as dispatched all give
`unavailable`.

**`question return`.** New subcommand, described under Key Interfaces.

**`question settle --inside-lane`.** The scoped settle of Decision 4.

**Coordinate scripts and template.** `state-decision.sh` learns to read a closed
question with no answer. `decision_verdict` gains `return`. `need-raise.sh` fills in
the declaration for a denied step from what `need-check.sh` already verified, so that
request takes no extra command. `origin-hold.sh` keeps one record per unit.
`coord-log.sh unit` takes a held unit's own leg.

### Key Interfaces

**Return.**

```
shirabe question return <identity> --in <session>
    --decision <review|merge|close|leave-open|order|assign>
    [--despite-ground <ground>] [--note <text>]
```

The lane's manager is the first session, from the raiser up, whose run is on the
coordinate template. When none is, it's the raiser's dispatcher. The command refuses,
and writes nothing, when:

- the caller isn't above that manager on the raiser's dispatcher chain;
- the question is closed;
- `--decision` is missing or isn't one of the six;
- the question states a matter that passes its check, other than a credential;
- a denied step's authority can't be read;
- the question asks for review of the manager's own work or of an unconfirmed result;
- a reserved ground other than `changes-scope` is recorded with nothing stated for it,
  and `--despite-ground` doesn't name it. The flag records that the returning session
  judged the ground untrue.

Otherwise it closes the question with koto's moot. The reason starts with this
sentence, which the command writes:

```
Returned to its lane by a session: <decision> is the decision of <manager>. The owner gave no answer.
```

A note follows under `Note from <session>:`. The command prints the manager, the
raiser, whether each is live, and which session the caller has to notify.

**What the record shows when a question the owner was asked is closed or moved.**

| Act | Who koto lets do it | What the record shows |
|---|---|---|
| Return, or any moot | the raiser, a session continuing it, or one on its dispatcher chain | `closed_by` with that session and the reason; `answer` is null |
| Withdraw | the raiser or a session continuing it | an answer of `withdrawn` by that session, with no text |
| Carry | the raiser, or a session on its dispatcher chain | the question still open, addressed elsewhere, with the session that moved it |
| Owner's verified answer | a verified person | the owner's answer; it stands even after a moot |

Three of the four are sessions' acts and none fills in an answer from the owner. The
listing, the history and the precedent search read the owner's answers only from the
last row. A later verified answer overrides a return, and the raiser and the manager
are told of it. If the manager has already acted, it reports that to its director.

**Check.** `shirabe question check --content <file> --to <target> --in <session>`
prints the same verdict `raise` would reach and writes nothing. `need-check.sh` calls
it. `pass-up` takes `--asks`, `--matter`, `--states`, `--refusal`, `--checks` and
`--stuck-ground`, because it can't edit stored content. It records them as one
`declares:` part of its reason, compact JSON with `;` escaped, written before any free
text. Readers take the first such part.

`--stuck-ground` is the one pass-up accepted with a tactical decision and no matter.
It needs all of these: no session dispatched the manager, the question is a worker's,
`settle` refused it, and its record holds a reserved ground other than
`changes-scope`. The prompt then says that the ground looks wrong, that the worker
can't raise the question again, and that the person is clearing a stuck record.

**Scoped settle.** `shirabe question settle <identity> --in <session> --inside-lane
<unit> --touches <text>` with the usual answer. It passes only when the raiser's
dispatcher is this session, under either of its two names or by a recorded takeover;
`changes-scope` is the only reserved ground; no declaration on the chain says the
change reaches outside the lane; the question names the unit; and the unit is in this
run's `record/holdings`. A question from before the `unit` key passes when its
`waiting` entry names the unit. The recorded reason begins `inside lane:` and not
`ground:`, so later readers don't take it for a ground.

**Held result.** Key `record/holds` maps a unit's topic to its status, leg, time, and
the identity of any question about it. A run that is on an older record, with
`origin_hold` and `origin_question` set, is read as one held unit.

### Data Flow

**A merge question that reaches a director.** `decision_verdict` offers `return`. The
script runs the command and records in the log which decision was returned. If the
director is the raiser's dispatcher, it sends the notice through the reply step the
workflow has. Otherwise it sends to the next session down, which passes it on. The
notice counts as owed until it's sent, and the board shows it.

At the manager, the closed question is read by `koto_facts`. If the manager raised it,
its entry returns to `decision_verdict` with "returned: yours to decide" as evidence,
and the manager decides. If a worker raised it, the manager opens an entry for the
decision, settles it and sends the worker the result. Any other moot settles the
entry as withdrawn, with the closing session and its reason.

**A question on its way to a person.** `raise` or `pass-up` parses the declaration and
calls the check. `incomplete` and `tactical` are refused with the missing part or the
manager's name. `unavailable`, which only a denied step with no quoted refusal can
give, is refused toward the dispatcher, or accepted when there is none. For a merge
the run itself surfaces, `need-check.sh` also asks `board-verdict.sh` for the checks
at the head and refuses anything but verified, naming the check. A job GitHub never
started goes up as an access request.

`render` applies the check to old open requests that a recorded need ties to a merge
or a close. When the authority is `held`, and the request states nothing that would
keep it a person's, it's left out of the prompt and the output says whether to
withdraw or return it. Every listing still shows it.

**A result that can't be tied to its worker.** `take_report` finds the origin
unconfirmed and enters `origin_hold`, which writes the unit's hold and returns to
`wait`. At each look, the run reads GitHub for each held unit:

1. Every matching pull request is merged: the unit closes on that fact. Its result
   stays unconfirmed, and any question about it is withdrawn, naming the merge.
2. GitHub can't be read: nothing changes. The next report names the unit and how long
   it has been held.
3. Anything else: one question goes to the director, or to the person who started an
   undispatched manager. The director refuses the result or passes it up with its
   reading. An acceptance has to be a verified person's.

A refusal frees the unit. An acceptance enters `take_report` with the held unit's
topic and leg set, and `coord-log.sh unit` uses those before it looks at who reported
last.

**A step the gate refused a worker.** The coordinator reads its own authority for that
step and repository. If it holds it, the coordinator takes the step once and its next
report quotes the worker's refusal. If it doesn't, if the reading fails, or if its own
attempt is refused, the step goes up with the refusal quoted. A director that receives
a step takes it at the head the manager decided on. If the head moved or a check isn't
passing, it goes back to the manager.

**A manager's verdict pull request.** `milestone_verdict` and `milestone_reopen` name
the director as approver when one dispatched the manager, and otherwise the person who
started it. A manager with the merge grant merges at the approved head. `posture_ask`
is entered only when the authority can't be read.

### Why No Change Widens a Grant or Weakens a Gate

| Change | What still decides the step |
|---|---|
| Texts and briefs | the gate reads the live grant, and `land` still wants verified checks at the head |
| #2835 fix | nothing is taken; it reads a close koto already accepted |
| Return | koto accepts the moot only from the chain that may write one today; the manager's step still meets the gate |
| Check before a person | it only refuses; `unavailable` is never read as permission |
| Leaving a request out of the prompt | the request stays open and listed, and nothing is answered |
| Held result | a merge is GitHub's fact, not the result's; only a verified person accepts a result |
| Scoped settle | it answers a question and grants no step; every other ground refuses as today |
| Refused step | the coordinator's own live grant and its own gate, tried once |
| Verdict approver | nobody approves what they wrote, and the merge needs the approved head |

The scoped settle is the one change that lets a session answer something it can't
answer today. It covers only questions about the manager's own lane.

### Considered and Not Taken

- **A manager approves its own verdict pull request.** #2834 suggests a manager could
  land it alone. It would remove the only review of that work by someone else.
- **A director accepts an unconfirmed result.** Only a verified person does.
- **A scoped settle with no unit named.** It would rest on the manager's word alone.

## Implementation Approach

Seven changes, each one pull request. Every pull request that touches a file in the
gate-script digest regenerates `coordinate.compat.json` after `main` is taken in,
since other open work edits the same record.

**1. Wording.** `render-brief.sh`, the Manager and Director lists, `loop.md`,
`references/question-procedure.md`, and the tests that pin them. It covers the six
decisions, the person's matters, the narrower meaning of `changes-scope`, naming the
unit, the interim return by the raiser's withdrawal, the first route for a wrong
ground, reading grounds after a takeover, and the approver of a verdict. It says that a
scope question no command can close stays open and goes to no person. It changes no
workflow template, needs nothing else, and can be released alone.

**2. The #2835 fix.** `koto_facts` and `koto_settle` in `state-decision.sh` take the
session, identity and reason from `closed_by` when a closed question has no answer,
and settle the entry as withdrawn. Tests cover the script's exit and the loop between
`decision_answer` and `decision_next`. The question procedure gains the second route,
`withdraw --moot` for the scope ground.

**3. The return.** The command, the declaration keys, `tactical.rs`, `authority.rs`,
and `return` in the coordinate template's `decision_verdict` with its notice. It ships
at least one release after change 2. The interim text in the question procedure gives
way to the command.

**4. The check before a person.** `raise`, `pass-up`, `render`, the listings,
`need-check.sh` and `need-raise.sh`. It builds on change 3 and on #2926's refusal in
`need-check.sh`, which stays beside it.

**5. Held results.** `origin-hold.sh`, `coord-log.sh`, `report-facts.sh`, and the
template's `origin_hold`, `wait` and `take_report`. It closes #2971 and needs only
the template to be free.

**6. The scoped settle.** `question settle`, its refusal texts, and the settle step in
`state-decision.sh`. It waits for #2982 and for the `unit` key of change 3.

**7. The remaining workflow text.** The directives that still name the owner or a
coordinator's clearance, `milestone_verdict`, `milestone_reopen`, `posture_ask`, the
refused-step rules in `loop.md` and `brief-template.md`, the state-key reference, the
command guide, and the guidance for runs resumed on an older template.

Changes 3 to 7 edit the coordinate template or its scripts. They start once the first
code change and the second issue of the plan in draft PR #2901 have merged. Changes 1
and 2 don't edit the template and don't wait for it.

## Security Considerations

This design changes who answers a question and who is asked. It takes no step for
anyone. The risks are a session closing or answering something it shouldn't, a person's
answer being faked, and a real request being lost.

**A session closes the owner's question to avoid the answer.** koto already lets a
session on the raiser's dispatcher chain close a question as moot, whoever it's
addressed to. The return adds conditions to that: the caller sits above the manager,
names one of six decisions, and is refused when the question states a matter that
holds up. The close carries the session's name and the sentence that the owner gave no
answer. It lets no step through, because the step meets the gate afterwards. What
remains is that `withdraw --moot` is still there without those conditions, as today.

**A close is read as the owner's answer.** `answer` stays null, and the sentence about
the owner is written by the command, before the session's note. A note that imitates
the sentence sits after `Note from <session>:`, and readers match only the start of the
reason. A session could run `withdraw --moot` with a reason that starts the same way.
The run would treat it as a return, which tells the manager to decide something and
lets nothing through, and the record would still name the session. A verified answer
that comes later stands.

**A false declaration.** An asker can say `none`, or claim an outward-facing action
that isn't one. The check doesn't judge truth. A person sees what was declared and
what it states, and a director can return the question under its own judgment. The
declaration never lets anything through, so lying gets a question in front of someone,
which any session can do today without lying. The other direction matters more: a real
request marked tactical by mistake is refused with the missing part named, and a
credential needs no declaration at all.

**A quoted refusal that was never given.** A quote counts even when the reading permits
the step, because GitHub or the harness may refuse what niwa grants. The quote is shown
to the person, who can't be made to act by it, and the step they allow still meets
every gate.

**The authority reading is misread.** `niwa authority check` can answer about the wrong
session when the instance is wrong, and it answers `not-dispatched` rather than fail.
The reader takes the instance from the child's own parent link, treats a mismatch with
koto's record as `unavailable`, and never turns `unavailable` into permission. The
reading only decides who is asked. No step uses it in place of the gate's own reading.
It passes a session id and a directory as separate arguments, never through a shell,
and has a timeout.

**A unit is closed on someone else's merge.** The pull request has to be one the unit's
record named before the result arrived, or the branch recorded at dispatch, in the
unit's own repository and not in a fork. A link inside the unconfirmed result counts
for nothing. The result stays unconfirmed and isn't cited as evidence.

**A manager settles a real change of scope as if it were inside its lane.** The raiser
names the unit, the manager's record has to hold it, and any note on the chain that the
change reaches outside stops the settle. A manager could still misjudge what a change
touches. Its statement is recorded with the answer, so its director can check it. The
session can't claim another manager's worker, because only koto's record of the
dispatch or of a takeover counts. The change waits for #2982, without which grounds
stop holding after a takeover.

**A refused step is taken by a session with more authority.** That can be how the
workspace is meant to work or a way round a gate. The coordinator reads its own live
grant, uses its own gate, tries once and reports the refusal it was handed. It doesn't
hand the step to a peer.

**Data and supply chain.** No new dependency, download or service. The new records hold
what questions hold today: text, links and session names, in koto's store. A quoted
refusal can contain a path or a command, so the procedure says to quote the refusal and
never a credential. Text from a question is shown as data and is never run. The
declaration is parsed as JSON with a closed list of keys and values, inside the
present 16 KiB limit.

**What remains.** A wrong statement can be recorded, by the session named beside it. A
few scope questions stay open with nobody able to close them. Neither lets a step
through.

## Consequences

### Positive

- A manager decides its lane's work and reports it. The owner's queue holds what only
  a person can supply, and each question says what that is.
- A director has a true answer for a question that isn't its to decide.
- One unconfirmed result no longer stops a run's other work, and a merge settles it.
- Every path to a person goes through one check with one set of rules.

### Negative

- An asker has to fill in a declaration, and a wrong one passes when it claims
  another matter that needs only a statement.
- The authority reading starts one `niwa` process for each level of the chain.
- Runs keep the release they started on, so old and new behaviour live side by side.
- A few scope questions stay open with nobody able to close them, such as after a
  handover that no takeover recorded.
- The coordinate template changes in three of the seven pull requests and its scripts
  in most of the others. Other work edits both too.

### Mitigations

- The matter and its statement are shown to the person, and a director can return a
  question that declares itself as something else.
- The reading runs only for a denied step and for old merge and close requests. It
  has a timeout, and a failed one never blocks any other question.
- The wording says it wins over older text, and it reaches a running lane with its
  next brief.
- A stuck scope question holds up nobody. The manager's recorded decision stands and
  goes to the worker.
- The compatibility record is regenerated after `main` is taken in, in each pull
  request.
