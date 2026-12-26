---
schema: design/v1
status: Planned
problem: |
  A coordinator has two ways to handle a question from below: settle it or pass
  it up. Nothing records "this is yours to decide", nothing reads whether a
  question on its way to a person asks for a decision the lane's manager should
  make, and three workflow steps go to the owner by construction. The texts that
  brief and guide a manager also tell it to ask. So decisions about one lane
  reach the owner, who has less evidence than the manager that asked.
decision: |
  Decide in the lane, return what arrives, and check what goes to a person. The
  brief and guidance name six decisions as the manager's. A new return command
  closes such a question with no answer recorded. A question on its way to a
  person declares what it asks and why only a person can answer, and one check
  judges that on every path. An unconfirmed result is held on its own unit, and a
  manager can settle a scope question about its own brief under a strict check.
rationale: |
  Wording removes most of these questions at the source but can't reach a brief
  already sent, the return catches what still arrives, and the check catches what
  nobody would notice. None of them takes a step: a merge still goes through the
  grant, the checks and GitHub's rules as before, so decisions move down while
  every permission stays where it is. The wording ships alone and first; the
  return waits for the fix that lets a run survive a question closed as moot.
upstream: docs/prds/PRD-tactical-decisions-stay-with-manager.md
decision_provenance: inline-resolved
---

# DESIGN: Tactical decisions stay with the manager

## Status

Planned

## Context and Problem Statement

A coordinator running a lane is its manager. The one that dispatched it is its
director. Six decisions about a lane belong to the manager: whether a pull request
or issue is reviewed, merged, closed or left open, the order of the work, and who
does it. Today those decisions travel up, for reasons spread over four layers.

**The text.** `render-brief.sh` writes "merge only after the coordinator's own message
clears that pull request" into every brief that names a grant, the merge grant included,
and "A merge, close or release isn't yours to take" into one that names none. A
coordinator's brief gets the same lines. `SKILL.md` and `loop.md` describe a director as
a relay for what its managers can't decide. Step 3 of `references/question-procedure.md`
lists the grounds that send a question up and never says which questions shouldn't be
asked.

**The question commands.** `crates/shirabe/src/question/` can raise a question, settle
it, pass it up and withdraw it. A director's decision step in the coordinate template
offers `settle`, `escalate` and `hold`. Settling picks an option, so it can't say
"decide this yourself" without a false answer, and koto refuses a session's answer once
the question waits on a person. Passing up needs the director's own undecided attempt,
which is false when it isn't in doubt. The command that can close a question from above
without a person's ruling, `withdraw --moot`, leaves no answer, and `koto_facts` in
`state-decision.sh` stops on a closed question with none. The run that holds the
question then goes round between `decision_answer` and `decision_next` for good (#2835).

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

`shirabe question return <identity> --in <session> --decision <which> [--note <text>]`
closes the question with koto's moot. The command writes the first sentence of the
reason itself: that a session returned the question, which of the six decisions it is,
which manager decides it, and that the owner gave no answer. A note follows, marked as
the returning session's words. Coordinate runs recognise a return by that sentence.

It adds one rule koto doesn't have. The caller must sit above the lane's manager on the
raiser's dispatcher chain, so a manager can't return its own worker's question: that one
it settles. The chain walk is `dispatch_chain`, which `withdraw --moot` already uses, so
no session gains the power to close a question it can't close today.

Until the command ships, the same result comes from two existing steps. The director
messages the manager, and the session that raised the question withdraws it with a fixed
reason. That needs no new code and doesn't touch the moot path. It stays afterwards for
a session that took over from a director, which the command refuses.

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

At raise and pass-up to a person, a question that doesn't say which decision it asks for
is refused, unless it's a credential request, and so is a tactical decision with no
matter that holds up. The refusal names the manager as the one who decides. A question
to a coordinator is never refused by this rule. At render, an old request for a merge or
close that someone on the chain may take is left out of the owner's prompt when the
session can withdraw or return it, and stays in every listing.

At raise and pass-up, a failed reading affects only a denied step with no refusal
quoted. It's sent to the dispatcher, or accepted when there is none, and both say the
reading failed.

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
- Tying a result to its worker better is #2912's work, which is open. This decision
  covers only what happens when it can't be done.

#### Chosen: the hold moves onto the unit, and a merge closes it

Each held result gets its own record, keyed by the unit's topic, with its status, its
leg, when it was held and any question open about it. For a new held result, writing
that record is all `origin_hold` does before the run goes back to `wait`. From there
each look for new reports re-reads the held units. When a look finds that someone has to
be asked, it names the unit and enters `origin_hold` again, which raises the one
question about that unit.

A held unit then ends in one of four ways. When GitHub shows every pull request of the
unit merged, the manager closes the unit on that fact, the result stays marked
unconfirmed, and any open question about it is withdrawn. When GitHub can't be read, the
unit stays held and the next look tries again. In any other case the director reads it
first: it refuses the result, which frees the unit for a new attempt, or passes the
question up with its own reading. When koto shows no live session above the manager, the
manager asks the person itself. A director's accept is refused. And a verified person
can accept it, as today. A manager nobody dispatched asks the person who started it.

A pull request belongs to a unit when the unit's record named it before the result
arrived, or when its head is the branch recorded at dispatch, in the unit's own
repository and not in a fork. The unit closes when at least one belongs to it, every one
that does is merged, and each was merged after the unit's current dispatch. One that's
open, closed without merging, or merged before that dispatch stops the close. An accept
goes to `take_report` with the held unit's own topic and leg. #2971 is fixed ahead of
this work, on its own, and this keeps what it gives once each unit has its own record.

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

- A manager that took a run over is stopped by a reserved ground like any other. #2990
  made that so, and it's on `main`.
- A coordinator run's `record/holdings` key is the manager's own record of its units,
  and the binary can read it, as its dashboard does.

#### Chosen: a strict check inside `settle`, on facts koto and the record hold

`settle` takes `--inside-lane <unit>` and `--touches <text>`. With both, a question that
waits on this session and whose only recorded ground, of any kind, is `changes-scope` is
settled, when the settling session dispatched the raiser, nobody on the question's chain
recorded that the change reaches outside the lane, and the question names that unit and
the manager's record shows the raiser holding it. The settle records the manager as the
decider, the worker's ground by its entry, the unit, and what the change touches.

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
ships second, by itself. A small change that lets every release read the new declaration
keys goes out with it or right after. The return command follows both by at least one
release. Then held results, the check before a person is asked, which builds on them,
the scope settle, and last the remaining workflow text and a manager's standing. The
check comes in two halves with a release before each: every asker declares only once a
release holds the return, and the refusals start only once a release holds the
declarations.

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
the merge closes the unit, and otherwise the director reads it before a person does. A
manager settles a scope question about its own brief under a strict check.

### Rationale

The pieces cover each other's gaps. The wording removes most questions at the source
but can't reach a brief already sent. The return catches what still arrives, including
a question that declares itself as something else, and it needs a person or a director
to notice. The check catches what nobody would notice, but only what is declared.

They also agree on who decides and who acts. Nothing here takes a step. A returned
question tells the manager to decide. If the decision is to merge, `land` reads the
grant, the checks and GitHub's rules exactly as before. That is why the same design
can move decisions down and leave every permission where it is.

The assumptions were checked against each other. The return relies on moot closes being
safe, and the order puts #2835 first. The check at render tells a session to return a
request, and the return ships before it. The scope settle relies on grounds holding
after a takeover, which #2990 brought to `main`. A return refuses a question whose
matter holds up, so the declaration format ships with the return and not after it.
Readers of the format ship at least a release earlier.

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
grant named was true at dispatch, and that `niwa authority check` gives the current one,
which replaces the grant the brief names and nothing else. A line of the brief that
narrows the grant, or the word of the session's parent, still decides, as `loop.md` says
today. It also says that a step it can't take is handed up with the decision made. The
worker's authority line stays as it is today. The Manager and Director lists in
`skills/coordinate/SKILL.md`, `references/loop.md` and
`references/question-procedure.md` say the same thing from each side.

**`question/content.rs`.** Four optional keys join the closed list, written after the
present ones so that stored bytes of existing questions don't change:

| Key | Values |
|---|---|
| `asks` | `review`, `merge`, `close`, `leave-open`, `order`, `assign`, `none` |
| `matter` | `kind` (`credential`, `denied-step`, `earlier-answer`, `outward-facing`, `outside-lane` or `own-review`), `states`, and optionally `refusal` with the quoted text |
| `checks` | `read` or `not-read`, for a merge asked of a person |
| `unit` | the unit's topic in the manager's record |

The stored-content reader refuses a key it doesn't know, so a run on an older release
couldn't read a question that carries these. Readers therefore learn the four keys at
least one release before anything writes them. Until then `raise` refuses them as input.

A question with the present key `need: credential`, which covers access, needs none of
them. `need: reserved-step` counts as a denied step whose statement is its `needed` text.

**`question/tactical.rs`.** New. It holds the table of six matters, reads the
declaration, and returns one of `pass`, `tactical`, `incomplete` or `unavailable`,
with the reason. It never reads the question's prose.

**`question/authority.rs`.** New. It answers one question: may the asker, or any
coordinator above it, take this step on this repository? It finds the asker's agent
session from the question's decider, runs `niwa authority check --json` for it, and
walks up using the parent's session and instance from each answer. The result is `held`,
`not-held` or `unavailable`. The workspace's gate table comes before any grant. When it
refuses the step's operation, or niwa answers that it can't read the table, the step is
`not-held` for every session, since only a person can change that. A timeout, a parent
on another host, a missing directory, or `not-dispatched` for a session koto shows as
dispatched all give `unavailable`. A grant alone doesn't make a step `held`. For each
session on the chain that runs a coordinator, the reading also takes the narrowing rows
in force in that run's record, the ones `posture-read.sh --session` already puts ahead
of the grant. A row that takes the step away makes it `not-held` for that session. Rows
that can't be read give `unavailable`. A session nobody dispatched has no grant to read.
Its step is read as `posture-read.sh` reads it today, from the workspace's settings with
the narrowing rows of its run: `permit` is `held`, `deny` and `confirm` are `not-held`,
and `unread` is `unavailable`. niwa lists the gate table only in the answer for a
dispatched session, so that reading can say `permit` for a step the table refuses. For a
session nobody dispatched the table is read with `niwa gate explain --json`, given the
step's command and the session, inside the time limit the other reads share. A step the
table refuses there is `not-held`. So is any step when the table can't be read that way,
and the need then goes to the person, as it does today. We've read that command's help
and not run it, so change 4 first confirms that the installed niwa answers it for such a
session. Once #2926 has merged, its rows for the parent's word count the same way, as
that change reads them.

**`question return` and `question notice`.** New subcommands, under Key Interfaces. The
`pending` skill, which serves a session no workflow drives, offers the return too.

**Late answers.** When `question pending` or `decision_next` reads a question that was
returned, withdrawn, closed as moot or carried and has since got a verified answer, it
records a notice owed to the raiser and one to the manager, once per answer, in the
session that reads it. A notice already cleared isn't recorded again. Both are delivered
like the return's own.

**`question settle --inside-lane`.** The scoped settle of Decision 4.

**Coordinate scripts and template.** `state-decision.sh` learns to read a closed
question with no answer. `decision_verdict` gains `return`. `need-raise.sh` fills in
the declaration for a denied step from what `need-check.sh` already verified, so that
request takes no extra command. `origin-hold.sh` keeps one record per unit.
`coord-log.sh unit` takes a held unit's own topic, and its
leg when it has one. A new `refused-step.sh` tells a coordinator what to do with a step
the gate refused someone below it.

### Key Interfaces

**Return.**

```
shirabe question return <identity> --in <session>
    --decision <review|merge|close|leave-open|order|assign> [--note <text>]
```

The lane's manager is the first session, from the raiser up, whose run is on the
coordinate template. When none is, it's the raiser's dispatcher. The command refuses,
and writes nothing, when:

- the caller isn't above that manager, as the next paragraphs say, or is the manager
  under its other name, or the manager's two names can't be read;
- the question is closed;
- `--decision` is missing or isn't one of the six;
- the question carries `need: credential`, whatever else it says, or states a credential
  as its matter without asking for one of the six. It's a request only a person can
  meet;
- the question asks for one of the six and states a matter that passes its check, other
  than a credential, which is requested on its own;
- the question asks for none of the six and states a matter that passes its check;
- a `reserved-step` ground is recorded, stated or not, and the live reading shows that
  nobody on the chain may take the step, or the reading fails, or a refusal only a person
  can lift is quoted;
- a `contradicts-answer` or `outward-facing` ground is recorded with nothing stated for
  it. The refusal says to pass the question up, or to have the raiser withdraw it and
  raise it again without a ground that isn't true;
- the question asks for review of the manager's own work or of an unconfirmed result. A
  held result's question is known by the record or its label, as `settle` knows it
  below, so it's refused before it carries any declaration.

For these refusals the command reads every reserved ground on every counted attempt and
pass-up of the question, not only the first. An entry that can't be read, or that
carries a reserved ground and can't be tied to the raiser or a session on its dispatcher
chain, refuses the return. No flag sets a refusal aside.

**Who is above the manager.** A session above the manager on the raiser's dispatcher
chain, as koto's record gives it, and no other. It's the chain `withdraw --moot` walks
today. A message, or a session's word that it took over, counts for nothing.

What counts is how koto recorded the dispatcher, and this is read first. When it
recorded an anchor, a new run under that anchor may return a question by giving the
anchor's name as `--in`, as `withdraw --moot` lets it today. When it recorded a run, as
`/coordinate` does for a manager, only that run may return it. A later run under the
same anchor isn't on the chain, so it asks the manager to withdraw, like any other
session that took over. The refusal below is for a session outside what koto recorded.

**A session that took over from a director can't return a question.** koto counts some
of these closes, but `withdraw --moot` refuses the session today, so letting it return
would be a new power. It's the same with a takeover on koto's record and without one, as
after a carry. The command refuses before it writes anything. It says to ask the manager
to withdraw its own question, or to have its worker withdraw one the worker raised.
`decision_verdict` doesn't offer `return` to such a director and names that message
instead.

The manager may withdraw its own question on its own judgment after such a message, even
one from an address that isn't its dispatcher's. Taking back a question is the raiser's
own act and follows nobody's direction, so #2926's rule isn't touched. The entry settles
as withdrawn. The manager then decides the matter and records its decision.

When a worker raised the question and has ended, the manager answers it if it waits on
the manager. Otherwise it closes it by the second route, `withdraw --moot`, within that
route's limits and once #2835 is fixed. Where neither fits, the question can stay open.
The owner may then still be shown an old request that the new director can neither
withdraw nor return, which is the safe side.

If koto answers that a close didn't count, the command exits non-zero, says the question
wasn't returned and sends no notice.

Otherwise the command closes the question with koto's moot. The reason starts with this
sentence, which the command writes:

```
Returned to its lane by a session: <decision> is the decision of <manager>. The owner gave no answer.
```

A note follows under `Note from <session>:`. Coordinate runs read a moot as a return
when its reason starts with that sentence, whoever closed the question. They take the
reason from `closed_by`, where only a close koto counted shows. The return command
refuses every caller that isn't above the manager, and the run doesn't test that again,
because these checks prevent mistakes, not bad faith. Any other moot settles the entry
as withdrawn.

**Notice.** The command also records, in the returning session's context key
`record/owed-notices`, a notice owed to the next session down the chain. When the raiser
has ended, it's meant for the session continuing it, and when nothing continues it, for
the manager, which clears it. Whether the raiser is live is read again each time the
notice is passed on. `shirabe question notice <identity> --in <session> --sent` clears
it. A session that receives one and isn't the raiser records its own with `--owed-to
<next>` and passes it on under its own name. The listing and the board show every notice
that is still owed. In a coordinate run the reply step does both. A takeover and a carry
keep the key, as they keep everything under `record/`.

**What the record shows when a question the owner was asked is closed or moved.**

| Act | Who koto lets do it | What the record shows |
|---|---|---|
| Moot (a return is one, limited further to sessions above the manager) | the raiser, a session continuing it, or one on its dispatcher chain | `closed_by` with that session and the reason; `answer` is null |
| Withdraw | the raiser or a session continuing it | an answer of `withdrawn` by that session, with no text |
| Carry | the raiser, a session on its dispatcher chain, or a run that took its anchor over | the question still open, addressed elsewhere, with the session that moved it |
| Settle as moot, on the person's ruling | the session it waits on | that session's own answer, with the person's ruling as it quoted it; it isn't a moot close |
| Settle on the owner's intent | the session at the root of the question's tree | closed as `settled-on-intent`, with the owner's words as that session quoted them; `answer` is null |
| Owner's verified answer | a verified person | the owner's answer; it stands even after a moot |

All but the last are sessions' acts, and none of those fills in an answer from the
owner. The listing, the history and the precedent search read the owner's answers only
from the last row. A later verified answer overrides a return, and the raiser and the
manager are told of it. If the manager has already acted, it reports that to its
director.

**Check.** `shirabe question check --content <file> --to <target> --in <session>`
prints the same verdict `raise` would reach and writes nothing. `need-check.sh` calls
it. A question to a person passes when it has `need: credential` and no `asks`. Any other
is refused without `asks`. One that asks for one of the six and states only a credential
is refused, since a credential is requested on its own. A merge asked of a person is
refused by `raise` without `checks`. `pass-up` accepts it, and it's shown as "checks not
read". The prompt and the listings show the declared matter and what it states. An entry
of `question pending` holds what the question's own content declares in one object,
`declares`, since a need's entry already has an `asks` with another meaning. A pass-up
that declares something different doesn't change `declares`: it's listed beside it in
`passed_up_declares`, a list whose entries each name the session that passed the
question up. The entry's `passed_up` stays the true or false it is today.

`pass-up` takes `--asks`, `--matter`, `--states`, `--refusal`, `--checks` and
`--stuck-ground`, because it can't edit stored content. It always writes them as one
`declares:` part of its reason, empty when nothing is declared: compact JSON, before any
free text, with `;` escaped in every text it stores. Where the content and several
pass-ups declare different matters, one that passes in any of them counts. If any of them
declares one of the six, the question declares it, and a later `none` or a missing
`--asks` doesn't remove it.

`--stuck-ground <ground>` is the one pass-up accepted with a tactical decision and no
matter. It states that the named ground isn't true and that the raiser can't raise the
question again. It's accepted when no session dispatched the manager, the question is a
worker's, the ground is recorded, reserved, and not `changes-scope`, and `settle`'s own
ground check, run again here, refuses the question. The prompt then tells the person that
they're clearing a stuck record.

**Scoped settle.** `shirabe question settle <identity> --in <session> --inside-lane
<unit> --touches <text>` with the usual answer. It passes only when:

- the question waits on this session;
- the raiser's dispatcher is this session, under either of its two names or by a recorded
  takeover;
- every ground on every entry of the chain has been read, and each is `changes-scope`,
  recorded below this session. A ground recorded by a session above it, a second ground
  of any kind, or an entry that can't be read or tied to this session, refuses it;
- no declaration on the chain says the change reaches outside the lane;
- the question names the unit, and this run's `record/holdings` shows the raiser holding
  it. A question from before the `unit` key passes when its `waiting` entry names it.

The recorded reason begins `inside lane:` and not `ground:`, so later readers don't take
it for a ground.

After a handover with no recorded takeover, the settle is refused. Only when the question
is wholly inside the manager's lane and its only reserved ground is `changes-scope` does a
dispatched manager report it to its director. The director has the manager record its
decision, then closes the question with a moot that cites that entry. A coordinator on the
raiser's chain does that when the director isn't on it, and decides nothing itself. With
none live, the question stays open. A question that reaches outside the lane stays open
for the director to decide or take up, one with another true ground is passed up, and a
manager nobody dispatched sends its stuck scope question to nobody.

**Held result.** Key `record/held-results`, a new key apart from the merge holds in
`record/holds`, maps a unit's topic to its status, its leg when it came on one, the
report's text as it was held and where it came from, the time, and the identity of every
question about it. It isn't a section of the record. A carry and a takeover both keep
it. An accept puts the text and its source back before `take_report`, since the run's
own report keys may hold another worker's by then. When a new held result replaces an
entry, the manager's run, which raised them, first withdraws each open question the old
entry names, and no other, naming the new result. Then it writes the new entry. If a
withdrawal fails, the old entry stays, the new result's text and source are kept, and
the next look tries again. The same leg read again isn't a new result, so the entry and
its question stay. A message from a worker on a leg is held only when this host's store
doesn't hold that leg's request, where `report-source.sh` exits 5. On a host that holds
the request, an open leg (exit 1) and a spent one (exit 4) are handled as today and no
message is held. So the rules for a repeated message apply only without the request.
There, a message with the same text isn't a new result while the holding is still on the
same leg and the entry's answer hasn't been acted on. After a re-dispatch, or once an
answer was acted on, a message held this way is always a new result. A run that is on an
older record, with `origin_hold` and `origin_question` set, is read as one held unit
only while `origin_hold.answer` is empty. `origin-hold.sh settle` writes that answer and
nothing clears it, so a hold that has one is over, after a takeover too. Those older
keys, with `worker_report`, `report_source` and `report_topic`, aren't under `record/`,
and today a takeover doesn't carry them. `coordinate-open.sh` adds them to what it
carries, so a run that was already held keeps its hold, its question and its text when
another session takes it over.

The two answers count differently. `refuse` counts from a verified person, from a settle
by the session that dispatched the manager, or from a settle by a run that koto's
takeover record shows superseded it. The run it superseded has to be the coordinate run
that dispatched the manager, which is the one the manager's dispatched-by link names. An
anchor can hold other runs, and a takeover of one of those says nothing about this
manager. So when the link names an anchor, the run can be told only if that anchor held
a single coordinate run. When koto's record can't tell which run dispatched it, the
successor's `refuse` isn't counted. `accept` counts only from a verified person's answer
to this question, or from a settle whose basis is a verified person's `accept` of this
same held result: the same unit, and the same leg or message. An accept of an earlier
result of the unit doesn't count. The question it answered has to be one that the unit's
present entry names. The successor gets the refusal and nothing more: its `accept` is
refused like any director's. `settle` reads that entry from the run that raised the
question, or from the run koto records as having taken that one over, since a director
may be the one settling.

**What koto takes from a run that replaced the director's.** We ran koto 0.59.2 to see.
Each case had its own temporary home and store. A manager's run asked its director a
question, another run then replaced the director's run and answered with `koto decisions
answer`, and `koto decisions history` showed what koto made of it:

| The run that replaced the director's | Its answer |
|---|---|
| recorded takeover, held by the anchor that held the replaced run | taken, under the name the question waits on |
| recorded takeover, neither run held by an anchor | taken |
| recorded takeover, held by another anchor, as when another agent session opened it | taken, on the conditions below |
| recorded takeover, held by no anchor when the replaced run was | taken, on the conditions below |
| outside the dispatcher's anchor, no takeover on koto's record | refused, nothing written |
| outside the dispatcher's anchor, no takeover on record, and a key in its own context that claims one | refused, nothing written |

When the question waits on the old anchor, koto's source sets two conditions for a
successor outside it. The runs that anchor held must lead to one newest successor and no
other. And the anchor must be closed, or every other run under it must have ended. Where
they don't hold, koto refuses the answer and the unit waits for a person. When the
question waits on the dispatcher's anchor, a run that anchor holds needs no takeover: it
answers under the anchor's name as the same recorded session. That's about answers only.
Who may return a question is under "Who is above the manager". The engine tests of the
change that holds a unit run these cases against the koto that CI installs, so a later
koto that answers otherwise fails them.

**The name a refusal is written under.** koto takes a session's answer only under the
name the question waits on, or from a run continuing it. A question addressed to a
session's anchor isn't taken from the run that anchor holds, for the original director
as for a successor on the same anchor. So the settle step reads the question's
`addressee` from koto's history first. When that is one of this session's own two names,
it passes that name as `--in`. Otherwise it passes its run's name, which is what koto
takes from a successor under another anchor. With the wrong name `settle` exits non-zero
and writes nothing. It says which name the question waits on. When that name is this
session's other one, it prints the same command with that name in place. When it isn't,
it says the question waits on another session. `origin-hold.sh` reads the refusal the
same under either of the dispatcher's names.

**Who releases a held unit.** A session that replaced the director outside its anchor
and with no takeover on record has its `refuse` refused, whatever it says about itself.
While the session the question waits on is live, that session passes it up, and a
verified person refuses or accepts. When it's gone, the manager withdraws the question
and raises it again to a live session above it. That session can only pass it up.

**When a session above counts as gone.** Only when it, the newest run that superseded it
and the run that carried it have all ended. A director that was superseded by a live run
isn't gone, and a session koto can't read isn't taken for gone. The workflow text and
the check before a person both use this meaning.

The manager raises without `--to` first. `raise` finds the next session by itself in
some cases: shirabe's own walk steps past a dispatcher that koto shows superseded or
cancelled. It doesn't step past one recorded as an anchor, even a closed one, or past a
run that ended with neither on record. So the manager picks by hand only when `raise`
refuses, or when it names a session that has ended, and then it withdraws that question
first. No command checks that a session given with `--to` is live or above the manager,
so the workflow text says how to pick: follow `koto session origin` upward from the
manager's own run and take the first session that isn't gone, or the live run that took
its place.

Only when every session above is gone does the manager raise the question to the person,
with `--to person:owner`. It's the one case where a dispatched manager asks a person
about a held result, and the question says that no session above it is live. It lets the
manager ask and nothing more. Its own `refuse` and `accept` still don't count. A merge
GitHub shows closes the unit too. These routes are inferred from the present code and
haven't been run, so the change that holds a unit proves each with an engine test.

Two limits stay. The unit waits while koto can't read a session above the manager, and
while a director whose agent stopped still shows as running. In both, only a merge or an
answer to the question already open releases it.

`settle` knows a held-result question by the record and not by its options. It's one
when an entry of `record/held-results` in that run names its identity, or, on an older
record, when `origin_question` does. It's also taken for one when it has the label `leg
result origin`, which `origin-hold.sh` has always written. When it has the label and no
entry that names it can be read, an `accept` is refused. A question with neither is an
ordinary one, and an option called `accept` on it means nothing special. The matter
`own-review` isn't used for this, since this change can merge before the one that writes
it. A run that left the label out would gain nothing, because `origin-hold.sh` acts only
on a question its own entry names. `settle` refuses an `accept` that rests on any other
owner answer, or on none, writes nothing, and says to pass the question up. If one is
written through koto directly, `origin-hold.sh` reads it as no answer and the unit stays
held.

### Data Flow

**A merge question that reaches a director.** `decision_verdict` offers `return` to a
director on the raiser's dispatcher chain. The script runs the command, records in the
log which decision was returned, and sends the owed notice through the reply step the
workflow has.

At the manager, the closed question is read by `koto_facts`. If the manager raised it,
its entry returns to `decision_verdict` with "returned: yours to decide" as evidence,
and the manager decides. If a worker raised it, the manager opens an entry for the
decision, settles it and sends the worker the result. A returned question is acted on
when it arrives from the manager's dispatcher or as the outcome of the manager's own
question. A notice from any other address is reported and not decided, which is #2926's
rule.

**A question on its way to a person.** `raise` or `pass-up` parses the declaration and
calls the check. `incomplete` and `tactical` are refused with the missing part or the
manager's name. `unavailable`, which only a denied step with no quoted refusal can
give, is refused toward the dispatcher, or accepted when there is none. For a merge
the run itself surfaces, `need-check.sh` also asks `board-verdict.sh` for the checks
at the head and refuses anything but verified, naming the check. A job GitHub never
started goes up as an access request.

`render` applies the check to old open requests that a recorded need ties to a merge or
a close. It's left out of the prompt when the authority is `held`, the request states
nothing that would keep it a person's, and the session may withdraw it or return it,
which the output then says to do. When it may do neither, or the reading fails, it's
shown. Every listing shows it either way.

**A result that can't be tied to its worker.** `take_report` finds the origin
unconfirmed and enters `origin_hold`, which writes the unit's hold and returns to
`wait`.

`wait` runs nothing itself and sends every event through `resume_read`, so held units
get an event and a state of their own. At each look for reports, `wait`'s directive has
the session give the event `held` first when the record has a held unit this look hasn't
read. `resume-route.sh` gives that event a code of its own, 32, and `resume_read` sends
it to a new state, `held_read`. Its action, `origin-hold.sh read`, takes the held unit
read longest ago, reads GitHub and the answer to its question, and names one outcome:

| Outcome | Next state | What is set on the way |
|---|---|---|
| merged | the state the `merged` event reaches today | the unit's topic and every pull request that belongs to it, with the result left unconfirmed |
| accepted | `take_report` | the entry's topic, leg, text and source |
| refused | `leg_spent` | `report_topic`, with the worker's report cleared |
| ask | `origin_hold` | the unit to ask about, for which one question is raised and its identity stored |
| nothing new, or GitHub unread | `wait` | the time of the read |

`wait-target.sh select` passes over the leg of a held unit, so `leg_pick` doesn't choose
it again and the other legs are still watched.

Two of these edges hand a unit over to a script that finds its own today. On `ask`,
`origin-hold.sh enter` takes the unit that edge names and raises its question. It
doesn't pick one from `report_source`, `report_topic` or `wait_target`, as it does for a
new result. On `merged`, `merged-facts.sh` takes the unit and its pull requests from
what `held_read` sealed on this visit. Today it reads the unit only from the latest
`merged` event in `wait`, refuses a holding with no pull request link, and checks one
pull request. From `held_read` it checks each one it was given, and the unit goes on as
merged only when all of them are. So a unit matched only by its branch closes too. A
`merged` event from `wait` is read as today.

Both of that state's merge results go to `record`, whose action, `state-confirm.sh`,
reads one pull request today, finds the unit from the latest arrival and takes the
repository from the holding's link. On this path `merged-facts.sh` seals the unit, its
repository and one line for each pull request with its merged head, and
`state-confirm.sh` takes them from there. It looks up no arrival and needs no link in
the holding. When each was merged at the head the record had verified, it expects the
holding's pull request cell to be blank, as today. Otherwise the merge is recorded as
`unconfirmed`, and it expects a Side effects row for each pull request, with its
repository, number and merged head. `record`'s text says to write one for each.

The outcome comes from these rules, in order:

1. At least one pull request belongs to the unit, every one that does is merged, and
   each was merged after the unit's current dispatch: the unit closes on that fact. Its
   result stays unconfirmed, and any question about it is withdrawn, naming the merge.
   This comes first even when a person has refused the result, as long as the refusal
   hasn't been acted on. The refusal is about the result, and it stays on the record
   beside the merge. Once it has been acted on, the request is abandoned and the unit
   goes out again. A merge from before that new dispatch no longer counts.
2. GitHub can't be read: nothing changes. Each report names the unit and how long it has
   been held.
3. The question about it has a usable answer: the accept or the refusal is acted on.
4. Anything else: one question goes to the director, or to the person who started an
   undispatched manager. It goes to the person as well when koto shows no live session
   above a dispatched one. The director refuses the result or passes it up with its
   reading. An acceptance has to be a verified person's.

A refusal frees the unit. An acceptance enters `take_report` with the held unit's topic,
leg and held text set, and `coord-log.sh unit` uses those before it looks at who
reported last.

**A step the gate refused a worker.** `refused-step.sh` takes the refused step, its
repository and the quoted refusal, reads this coordinator's authority through
`posture-read.sh`, and prints one of three answers:

- `take`: the reading names that step for that repository, the gate table doesn't refuse
  it, and no narrowing row in this run's record takes it away. For a session nobody
  dispatched the table is read as `authority.rs` reads it. The coordinator takes it
  once, through its own gate and with no administrator or bypass option, and its next
  report quotes the worker's refusal.
- `up`: the reading doesn't name it or fails, this coordinator already tried, or only a
  person can lift the refusal, such as a GitHub rule that wants a person's review, an
  operation the gate table refuses, or any of the table's operations while it can't be
  read. The step goes up with the refusal quoted, as a denied step when it reaches a
  person. Where #2926's rule covers the step, because the parent directed it and a
  workspace gate refused it, the refusal goes in the next report, which goes to the
  person when the session has no parent session, and no question is raised.
- `back`: the step was handed up with its decision made, and the head has moved or a check
  isn't passing. It returns to the manager.

Nobody hands the step to a session at the same level. A worker's brief gains the worker's
half of this: report the refusal quoted, don't retry, don't ask another session.

**A manager's verdict pull request.** `milestone_verdict` and `milestone_reopen` name
the director as approver when one dispatched the manager, and otherwise the person who
started it. A manager with the merge grant merges at the approved head. `posture_ask` is
entered only when the authority can't be read. `loop.md` says that a manager nobody
dispatched reports to the person who started it, that its review of a worker's pull
request covers fit with the roadmap item and the lane's other work, and that it tears
down each finished worker.

### Why No Change Widens a Grant or Weakens a Gate

| Change | What still decides the step |
|---|---|
| Texts and briefs | the gate reads the live grant, `land` still wants verified checks at the head, and a brief line or a parent's word that narrows the grant still decides |
| #2835 fix | nothing is taken; it reads a close koto already accepted |
| Readers | nothing is taken; they store and list a declaration, and no command acts on it yet |
| Return | koto accepts the moot only from the chain that may write one today; a true or unjudged reserved ground refuses it; the manager's step still meets the gate |
| Check before a person | it only refuses; `unavailable` is never read as permission |
| Leaving a request out of the prompt | the request stays open and listed, and nothing is answered |
| Held result | a merge is GitHub's fact, not the result's; a director can only refuse, and only a verified person accepts |
| Scoped settle | it answers a question and grants no step; every other ground refuses as today |
| Refused step | the coordinator's own live grant and its own gate, tried once, and never for a refusal only a person can lift |
| Verdict approver | nobody approves what they wrote, and the merge needs the approved head |
| `posture_ask` | the live authority reading; when it fails the person is asked, as today |

Two changes let a session answer something it can't answer today. The scoped settle
covers only questions about the manager's own lane. A `refuse` of a held result, by the
director or by a session koto's record shows took it over, only sends the unit back to
work.

### Considered and Not Taken

- **A manager approves its own verdict pull request.** #2834 suggests a manager could
  land it alone. It would remove the only review of that work by someone else.
- **A director accepts an unconfirmed result.** Only a verified person does.
- **A scoped settle with no unit named.** It would rest on the manager's word alone.

## Implementation Approach

Eight changes, each one pull request except the fifth, which takes two. Each that
touches a file in the gate-script digest regenerates `coordinate.compat.json` after
`main` is taken in, since other open work edits the same record. Every suite that runs
koto sources `scripts/lib/koto-test-guard.sh`, which keeps it off the caller's koto
store and bucket.

**1. Wording.** `render-brief.sh`, the Manager and Director lists, `loop.md`,
`references/question-procedure.md`, and the tests that pin them. It covers the six
decisions, the person's matters, that a failing check is fixed and not asked about, when
`reserved-step` isn't true of a merge or close (#2979), the narrower meaning of
`changes-scope`, naming the unit, the interim return by the raiser's withdrawal, the
first route for a wrong ground, and the approver of a verdict. It says that it wins over
text not yet changed, and that a scope question no command can close stays open and goes
to no person. It changes no workflow template, needs nothing else, and can be released
alone.

**2. The #2835 fix.** `koto_facts` and `koto_settle` in `state-decision.sh` take the
session, identity and reason from `closed_by` when a closed question has no answer and
`closed_by` has `kind: moot`, and settle the entry as withdrawn. Any other kind is
refused as today, by name. `settled-on-intent` also comes with no answer, and it carries
the owner's words, so recording it as withdrawn would lose them. Tests cover the
script's exit and the loop between `decision_answer` and `decision_next`. The question
procedure gains the second route, `withdraw --moot` for the scope ground, with the
director's close.

**3. Readers.** `content.rs` reads and stores the four declaration keys, and
`question pending` lists them under `declares`. `raise` still refuses them. A run on a
release older than this one can't read a question that carries them: it reports the
question unreadable and leaves it open. Its `question pending` also prints a ready-made
command that withdraws the question as incomplete, and the guide says not to run it. No
coordinate file changes.

**4. The return.** `raise` accepts the four keys. `question return`, `question notice`,
`tactical.rs`, `authority.rs`, the late-answer notice, the `pending` skill, and `return`
in the coordinate template's `decision_verdict` with its notice, through
`state-decision.sh` and `decision-next.sh`. It starts by confirming that `niwa gate
explain --json` shows the gate table's answer for a session nobody dispatched. It ships
at least one release after changes 2 and 3. The command replaces the interim text for a
director on the raiser's chain. For a session that took over from one, the text keeps
the message and the raiser's withdrawal. `loop.md` says which returned questions a
manager acts on.

**5. The check before a person.** `raise`, `pass-up`, `render`, the listings,
`need-check.sh` and `need-raise.sh`. It takes two pull requests: first every script and
skill that asks a person says what it asks, then the refusals turn on. Between them
nothing is refused for want of a declaration, so no asker is caught half way. The first
builds on changes 4 and 6 and waits for a release that holds change 4, because an older
binary refuses `asks` as an unknown key. The second builds on the first and waits for a
release that holds it. #2926's refusal in `need-check.sh` stays beside it, whichever
merges first. Every script that puts a question to a person sends the declaration from
this change on: `state-decision.sh`'s pass-up, which takes it from the session and never
fills one in, `origin-hold.sh`, which sends none before this change, `question
provisional --review`, the question `loop.md` has a coordinator raise for a rule the
owner types, `/decision`'s question file, which `/design` and `/explore` raise
unchanged, and `/execute`'s `retire-batch.sh`, which raises a parked batch's open
questions again. That last one keeps what a question and its pass-ups declared, and
every reserved ground recorded for it, so a return refused before the carry is refused
after it. A question opened before this change declares nothing and was already before
the person, so it's carried with `asks: none`. A merge question with no `checks` is
carried as `not-read`. Before it withdraws anything, the script runs `question check`
from the old batch on each question as it would be raised, with what its pass-ups
declared. If one would be refused it stops, names that question and withdraws nothing,
so no question is lost between the two halves. The skills that write their own question,
`/execute`, `/scope` and `/work-on`, take the key from the question procedure, and so
does a worker from its brief.

**6. Held results.** `origin-hold.sh`, `coord-log.sh`, `merged-facts.sh`,
`state-confirm.sh`, `report-facts.sh`, `settle`'s refusal of an unbacked `accept`, and
the template's `origin_hold`, `wait` and `take_report`. It adds the `held` event and the
state `held_read`, which touches `resume-route.sh` and `wait-target.sh`, and it adds the
older hold keys to what a takeover carries. #2971 is fixed ahead of it, and its tests
keep passing here.

**7. The scoped settle.** `question settle`, its refusal texts, and the settle step in
`state-decision.sh`. It waits for change 4.

**8. The remaining workflow text.** The directives that still name the owner or a
coordinator's clearance, `milestone_verdict`, `milestone_reopen`, `posture_ask`,
`refused-step.sh` with its rule in `loop.md`, `brief-template.md` and the worker's brief,
a manager's standing in `loop.md`, the state-key reference, the command guide, and the
guidance for runs resumed on an older template.

Changes 2 and 4 to 8 edit the coordinate template or the scripts it runs. They start
once both the first code pull request and the second issue of draft #2901's plan have
merged. Change 1 is text only and change 3 touches no coordinate file, so neither waits
for it. Change 3 still ships with change 2 or after it.

## Security Considerations

This design changes who answers a question and who is asked. It takes no step for
anyone. The risks are a session closing or answering something it shouldn't, a person's
answer being faked, and a real request being lost.

**A session closes the owner's question to avoid the answer.** koto already lets a
session on the raiser's dispatcher chain close a question as moot, whoever it's
addressed to. The return adds conditions to that: the caller sits above the manager on
koto's record, names one of six decisions, and is refused when the question states a
matter that holds up. A request whose need is a credential is always refused, so a
return can't take one off the owner's queue. A recorded `reserved-step` ground is judged
by the live reading and never by the caller. A recorded `contradicts-answer` or
`outward-facing` ground with nothing stated refuses the return outright, because the
merge gate wouldn't catch a wrong choice there. No flag sets a refusal aside. The
manager can't return its own worker's question under either of its names. The close
carries the session's name and the sentence that the owner gave no answer. A merge or
close still meets the gate afterwards. What remains is that `withdraw --moot` is still
there without those conditions, as today.

**A close is read as the owner's answer.** `answer` stays null, and the sentence about
the owner is written by the command, before the session's note. A note that imitates the
sentence sits after `Note from <session>:`, and readers match only the start of the
reason. A session could run `withdraw --moot` with a reason that starts the same way, and
a run would take that for a return. The record still names the session that closed the
question and shows no answer from the owner. Free text can't add a `declares:` part or a
ground, since the commands always write that part first and escape the separator. A
verified answer that comes later stands.

**A false declaration.** An asker can say `none`, or claim an outward-facing action that
isn't one. The check doesn't judge truth. A person sees what was declared and what it
states. A director can return a question that declares `none` and asks for one of the
six. One that states an outward-facing action or a change outside the lane can't be
returned while that statement stands, so for a false one the raiser withdraws the
question and raises it again without the claim. Only when it can't does the person read
it. The declaration never lets anything through, so lying gets a question in front of
someone, which any session can do today without lying. The other direction matters more:
a real request marked tactical by mistake is refused with the missing part named, and a
credential needs no declaration at all.

**A quoted refusal that was never given.** A quote counts even when the reading permits
the step, because GitHub or the harness may refuse what niwa grants. The quote is shown
to the person, who can't be made to act by it, and the step they allow still meets
every gate.

**The authority reading is misread.** `niwa authority check` can answer about the wrong
session when the instance is wrong, and it answers `not-dispatched` rather than fail.
The reader takes the instance from the child's own parent link, treats a mismatch with
koto's record as `unavailable`, and never turns `unavailable` into permission. It puts
the gate table ahead of any grant, so a step the workspace refuses is never sent back to
a manager as its own to take. It reads each coordinator's narrowing rows too, so a step
a brief took away isn't sent back to a manager that may not take it. A narrowing line
nobody entered in a record can't be seen by this reading. The start of a run enters the
lines of its brief, and the session itself stays bound by them either way. The reading
only decides who is asked. No step uses it in place of the gate's own reading. It passes
a session id and a directory as separate arguments, never through a shell, and has a
timeout.

**A unit is closed on no merge, an old one, or someone else's.** At least one pull
request has to belong to the unit, and every one that does has to be merged after the
unit's current dispatch. It's either one the manager's record named before the result
arrived, or the branch recorded at dispatch, in the unit's own repository and not in a
fork. A link inside the unconfirmed result counts for nothing. The result stays
unconfirmed and isn't cited as evidence. A director can refuse a held result, which only
sends the unit back to work. Its accept is refused, also when it cites an owner's answer
about something else.

**A manager settles a real change of scope as if it were inside its lane.** The question
has to wait on this manager. The raiser names the unit, the manager's record has to show
the raiser holding it, and any note on the chain that the change reaches outside stops
the settle. Every recorded ground is read, not only the first, so a second one can't
hide behind `changes-scope`. A manager could still misjudge what a change touches. Its
statement is recorded with the answer, so its director can check it. The session can't
claim another manager's worker, because only koto's record of the dispatch or of a
takeover counts. Grounds hold after a takeover since #2990. The plain settle leaves one
case to koto, a ground recorded by a session above that is still in place. The scoped
settle reads that ground itself and refuses it.

**A refused step is taken by a session with more authority.** That can be how the
workspace is meant to work or a way round a gate. The coordinator reads its own live
grant, uses its own gate, tries once and reports the refusal it was handed. A refusal only
a person can lift is never tried again by a session, even one whose token could get past
the rule, and no administrator or bypass option is used. It doesn't hand the step to a
peer.

**Data and supply chain.** No new dependency, download or service. The new records hold
what questions hold today: text, links and session names, in koto's store. A quoted
refusal can contain a path or a command, so the procedure says to quote the refusal and
never a credential. Text from a question is shown as data and is never run. The
declaration is parsed as JSON with a closed list of keys and values, inside the
present 16 KiB limit.

**What remains.** Declarations and the statement of what a change touches are the
session's own word, recorded under its name and not checked for truth. A session above a
manager can take a question off the owner's queue on its own judgment that it's one of
the six. The owner isn't told at that moment. The history shows it, with the session's
name, and the owner can still answer. `withdraw --moot` can do the same with fewer
conditions, as it can today. A few scope questions stay open with nobody able to close
them. None of these lets a merge, a close or a release past its gate.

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
- A director that took over from another can't use the return, and neither can its own
  later run when koto recorded the earlier run and not its anchor. It asks the manager
  to withdraw the question.
- The coordinate template changes in six of the nine pull requests and its scripts in
  most of the others. Other work edits both too.

### Mitigations

- The matter and its statement are shown to the person, and a director can return a
  question that asks for one of the six and declares `none`.
- The reading runs only for a denied step and for old merge and close requests. It
  has a timeout, and a failed one never blocks any other question.
- The wording says it wins over older text, and it reaches a running lane with its next
  brief.
- A stuck scope question holds up no decision. The manager's recorded one stands and
  goes to the worker. The open question can hold up removing the finished worker's
  instance.
- The compatibility record is regenerated after `main` is taken in, in each pull
  request.
