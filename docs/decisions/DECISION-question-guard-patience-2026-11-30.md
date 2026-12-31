---
status: Accepted
decision: |
  The question guard allows a prompt in a turn no person typed (a background
  task's completion notice, a Stop hook's continuation, a message from another
  session, a scheduled wake-up, a harness notice) when the session's most
  recent entry labelled as typed is no more than 30 minutes old by the hook's
  clock. In an unattended session only a typed entry after the opening turn
  counts, so a dispatch brief never starts the clock. A missing or unreadable
  time denies, and a subagent's call is denied in every case. The guard and
  shirabe question render apply this one rule.
rationale: |
  Denying every turn no person typed refused prompts a person had just asked
  for, because the turn that reached the question was started by background
  work the person was waiting on. The record carries a timestamp on every
  entry, so a window on the person's own typing is read from structured fields
  alone and is bounded by construction: a session left alone stops opening
  prompts once the window passes. An open-request rule had no bound and, on
  the records measured, would have refused most of the prompts people went on
  to answer.
---

# DECISION: the question guard is patient with a person who just typed

## Status

Accepted on 2026-11-30. It amends requirement R27 of
`docs/prds/PRD-decision-escalation-ladder.md` ("A question prompt cannot open
in a turn the person did not start") for issue #2281. The PRD stands as the
record of what was promised; this record says what replaced the rule.

## Context

The guard (`shirabe hook question-guard`) denied a question prompt in any turn
whose starting entry the session record labels as not typed by a person. A
person typed to a background session, asked it to work two questions out and
then show them in the question tool, and stayed in the session. The session
started two background subagents; the second one's completion notice started
the turn that made the call, and the guard denied it about two minutes after
the person's own message. Sessions whose turns are started by messages from
other sessions saw the same while a person was present.

The rule exists so a prompt never opens in a session nobody is watching. A
turn a notice, a hook or another session started shortly after the person
typed in that same session is not that case.

## Decision

A turn labelled as not typed may open a prompt when the session's most recent
entry labelled as typed carries a `timestamp` no more than 30 minutes before
the hook's wall clock, and no more than a minute after it. The entry's time
and the hook's clock are read at different moments, and a clock corrected
between the two can put a fresh entry slightly ahead; a minute allows for
that, and a time further ahead is not trusted. The entry is a `user` entry the guard classifies as typed,
outside a compaction summary, a subagent's sidechain, and the entries a copy
of another session restates (whose `promptId` differs from their
`turnPromptId`; those keep their original time, so they could not refresh the
clock anyway).

- **Who counts as a person typing.** In an unattended session, only a typed
  entry placed after the opening turn (`turnIndex` 2 or more, and not the
  prompt that opened a copy). A dispatch brief carries a typed prompt's label
  and is always the opening turn, so it never starts the clock. In a session
  not read as unattended the opening turn counts too, as it is already
  allowed there.
- **The clock.** "Now" is the hook's wall clock; the typed time is that
  entry's own `timestamp`, an ISO 8601 UTC string with milliseconds and `Z`.
  A missing or unreadable time, a time further ahead than the skew, or no
  clock, is not recent, and the turn is denied.
- **Unchanged.** A subagent's call (`agent_id`) is denied in every case. A
  typed later turn is allowed in any session. A typed opening turn and a turn
  whose origin can't be read follow the run mode. `SHIRABE_PRE_ACTION_HOOK=off`
  turns the guard off.
- **One rule.** `shirabe question render --person owner` and `--need`, which
  `/shirabe:pending` runs, apply the same function to the latest turn of the
  session's own record. A background session reads as unattended for its
  whole life, so render no longer refuses a session only for reading
  unattended: a person's later turn, or a turn soon after one, prints the
  prompt there too.
- **Which moment counts for an answer.** The guard and `render` judge the
  moment a prompt opens. `shirabe question answer` runs after the pick, which
  can come hours later, so it records the pick when the rule holds as of now,
  as of the pick or as of the prompt's opening. The pick's own time counts because
  somebody who typed shortly before the pick was there to make it, whatever
  started the turn. The opening is read from the harness's
  record of the question tool's call: what the record held before the call, at
  the time of the call. An answer to a prompt the guard let open is therefore
  recorded however long the prompt stayed open, unless the record places the
  pick in a turn that began after the call, or in no turn. A pick that no longer
  passes when the command runs replaces no answer or close, and isn't recorded when
  koto couldn't read all of the question's records: the longer a prompt was
  open, the likelier the question was answered elsewhere meanwhile.
- **The deny reason** says that nobody may be there to answer, that the
  session should say in plain text what is waiting and let the person type,
  and that a prompt opens on the next turn they type.

### The value of N

The window is one named constant, `PATIENCE_MS` in
`crates/shirabe/src/question_guard.rs`. It was set against the question-tool
calls in 466 session records written before the guard existed, taking the 47
calls made in a notice or peer-message turn of a session with a typed turn
after its first. Measured from that typed turn to the call:

| Gap | Calls | Answered |
|---|---|---|
| 15 minutes or less | 21 | 16 |
| over 15, up to 30 | 7 | 7 |
| over 30, up to 60 | 6 | 6 |
| over 60 | 13 | 9 |

The table shows no point where answers stop: the calls between 30 and 60
minutes were answered too. What sets the value is that the window has to be
bounded, so a session left alone stops opening prompts, and that a wrong
deny is cheap, since the question goes out as text and the prompt opens when
the person next types. Within that, the window must cover the reported
pattern: a person asks for a decision to be worked out and waits while
research runs. Fifteen minutes would have refused all seven calls between 15
and 30 minutes, every one of them answered, five within five minutes of the
prompt opening. Thirty minutes keeps them. Beyond that the window would only
widen the time a prompt can open for a person who has left, and no window
can tell a person still waiting from one who has gone.

## Options Considered

- **Chosen: a time window on the most recent typed entry.** Read from one
  field every entry carries, and bounded.
- **An open request**: allow while no prompt has been answered since the last
  typed turn. It has no time bound, so a request left overnight still opens a
  prompt nobody answers; it needs every tool result parsed; and in 22 of the
  38 answered calls above a prompt had already been answered since the typed
  turn, so it would have refused them.
- **Both**: an open request bounded by a ceiling, or the window plus the
  request test. It keeps the open request's refusals and wider parse, while
  the time bound does the protecting.

## Consequences

The guard reads the whole record once, as before, and now also parses the
lines carrying a typed label; an over-long line carrying only a typed label
is skipped, never buffered. A session that runs unattended with no person
typing in the last 30 minutes, and a turn whose origin can't be read there,
are denied as before.

A person who left within the window may get a prompt that waits until they
return, and their pick is recorded then. A person who waits longer than the
window gets no prompt: 13 of the 47 calls measured came more than an hour
after the person typed, and they stay denied. In that case the session states in
text what is waiting on the person, records the question, and carries on; the
prompt opens on the person's next typed turn. A command-line prompt to an
existing background session (`claude --bg --resume <id> "<prompt>"`) carries a
person's later-turn fields, so it starts the clock, as it is already allowed
itself. A typed prompt longer than the guard's 4 MiB line limit, such as a very
large paste, is skipped rather than buffered, so it doesn't start the clock.

The coordinator skill's own instructions still tell a coordinator to put the
owner's questions only in a turn the owner typed. That is stricter than the
guard now is, never looser, so it opens no prompt the guard would deny;
bringing it in line changes the skill's brief template and its golden files,
and is left to its own change.

## References

- Issue #2281
- `docs/prds/PRD-decision-escalation-ladder.md` (R17, R27)
- `docs/spikes/SPIKE-question-guard-turn-origin.md`
- `crates/shirabe/src/question_guard.rs`
- `README.md` (The question guard)
