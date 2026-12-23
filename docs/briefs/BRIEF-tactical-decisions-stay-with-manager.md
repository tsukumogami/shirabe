---
schema: brief/v1
status: Accepted
problem: |
  The owner gets asked questions that belong to the manager running the lane:
  may this merge, should this stay open, who does this next. The manager's
  own brief tells it to ask, every route it can take leads upward, and
  nobody above it has a way to send the question back.
outcome: |
  A manager decides how its lane's work gets reviewed, merged, closed and
  ordered, and work doesn't sit finished while a question climbs. The owner
  hears only about what needs a person, and a director that receives a
  lane's own decision returns it unanswered.
motivating_context: |
  Three directors, working separately, each passed merge and close questions
  to the owner on the same day. Issue #2977 traces that to the generated
  brief, the role lists, the question procedure and the coordinate workflow
  rather than to any one session. Five neighbouring issues describe a
  decision going to the wrong place at other steps.
---

# BRIEF: Tactical decisions stay with the manager

## Status

Accepted

Framed from issue #2977 and its first comment, with the issues that send the
same kind of decision to the wrong place: #2971, #2834, #2501, #2956, and the
parts of #2665 about reporting, review and merge posture.

## Problem Statement

A manager runs a lane. It hands units to workers, checks what they push, and
lands it. Whether a pull request is reviewed, merged, closed or left open,
what goes next and who does it are all calls about that lane, and the manager
is the session holding the facts to make them. Yet those calls keep arriving
in the owner's queue. The owner then answers a question they have less
evidence for than the session that asked it, and finished work waits until
they do.

Nobody in the chain is misbehaving. A manager that holds the merge grant is
told by its generated brief to wait for its coordinator's message before it
merges anything. The role lists say a director verifies what reaches the
owner, but not that some questions shouldn't reach the owner at all. The
question procedure lists the grounds for going up without first saying which
decisions never do. So the manager asks, and its director, who has only two
moves (settle it or pass it on), passes it on. Settling would mean deciding
for the lane, or recording a doubt the director doesn't have.

The same thing happens at narrower points. A worker's result that can't be
tied to its session stops the lane until the owner accepts it, even when
GitHub already shows the pull request merged (#2977's first comment). When
the owner does accept it, the result can be dropped while the record says it
landed (#2971). A milestone verdict waits for a reviewer when the manager may
merge it and nobody above is there to review (#2834). A dispatcher can't
answer a worker's question about the brief that dispatcher wrote (#2501). And
when the gate refuses a worker a step, nothing says whether its coordinator
should run that step or send it up (#2956), so coordinators guess, and one
wrong guess is a way around the gate.

There's a real line underneath all this. Some questions do need a person: a
credential, a step reserved to the owner, a judgment only the owner can make.
Today those arrive mixed in with the lane's own decisions, and the queue
gives the owner no way to tell them apart.

## User Outcome

A manager reads its brief and knows which decisions are its own. It reviews,
merges, closes and orders its lane's work within the authority it actually
holds, and tells its director only what reaches outside the lane, saying what
it affects. When it asks something that was its own to decide, the question
comes back promptly, marked as its own decision, and the record never shows
the owner answering something the owner didn't answer.

A director stops being a relay. It can return a lane's decision without
deciding it, and without claiming to be undecided.

The owner opens the queue and finds only what needs a person. A credential
request still gets there, as fast as before. A failing check never gets there
as a request to merge anyway.

None of this gives a session a permission it didn't have. A manager without
the merge grant still can't merge, and a step the gate refuses is still
refused.

## User Journeys

### A manager with the merge grant finishes a unit

A manager holds the merge grant for its repository. One of its workers
reports a pull request ready, with checks green and the review round passed.
The manager confirms that at the head it names, merges it, and moves to the
next unit. It asks nobody, and its next report says what landed.

### A director receives a lane's merge question

A manager that started under an older brief asks whether it may merge a
finished pull request, and the question reaches its director. The director
sees that the decision belongs to the lane and returns it. The question
leaves every queue above the manager, the manager learns the call is its own,
and the record says it was returned, not that anyone above answered it.

### A question that already reached the owner

A close-or-keep question was passed up before anyone caught it and now waits
on the owner. The manager's director finds it in the owner's listing and
returns it from there. The owner never has to read it, and a later reader of
the record can't mistake the return for the owner's word.

### A worker needs a credential

A worker's run stops because it needs a token only the owner can issue. It
raises the need, which goes to the owner without being challenged or
returned by anyone in between. The owner supplies it and the run continues.

### A merged unit whose result can't be confirmed

A manager reads a worker's result and can't tie it to the worker's session,
but GitHub shows the unit's pull request merged. The manager closes the unit
on that fact. The result stays marked unconfirmed and nobody cites it as
evidence. The rest of the lane keeps landing work in the meantime.

### A worker asks about its own brief

A worker finds that its brief leaves out a file the work clearly needs, and
asks whether to include it. The manager wrote that brief, so the manager
answers, on the record and in its own name. Had the worker asked to change
what the feature is for, the question would have gone past the manager.

### The gate refuses a worker's step

A worker is refused a step and reports the refusal. Its coordinator reads its
own authority afresh. If that names the step for that repository, the
coordinator runs it and quotes the refusal in its report. If it doesn't, the
step goes up with the refusal attached, and nobody tries another route.

## Scope Boundary

**In:**

- Who decides a lane's reviews, merges, closes, order of work and assignment,
  and where a manager and a director each read that.
- Returning a lane's own decision to the manager that asked, including one
  already waiting on the owner, and what the record then shows.
- Stopping a merge, close or leave-open question on its way to the owner
  unless it says what only a person can do or judge.
- What a manager's brief says about its decisions, its live authority, and
  whether it waits for clearance on its own lane's pull requests.
- A result that can't be tied to its worker: closing the unit when its pull
  request has merged, who reads it first when it hasn't, and making sure an
  accepted result is acted on.
- Who approves a milestone verdict when the manager may merge it and no
  director sits above.
- A dispatcher settling a scope question about the brief it wrote.
- What a coordinator does with a step the gate refused its worker.
- Who a manager reports to, what its review covers, and its posture on
  merging, closing and teardown.

**Out:**

- Granting anyone a new permission, or loosening any gate. The decisions move
  only within authority sessions already hold.
- Changing what needs a person. Credentials and steps reserved to the owner
  keep going to the owner.
- Merging past a failing check, by anyone's decision.
- How a result is tied to the worker that sent it (#2912), which draft pull
  request #2978 is scoping.
- The slow or hanging exit from a long coordinator run (#2976), which has its
  own fix under way.
- The rest of #2665: the manager's standing procedure beyond reporting,
  review coverage and posture.
- Changes to the workflow engine or the workspace manager. Where one is
  needed, the design names it as a dependency.
- Clearing the questions already in the owner's queue. This work makes a
  return possible; going through the backlog is an operating task.
