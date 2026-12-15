---
schema: prd/v1
status: Accepted
problem: |
  A coordinate manager with workers in flight waits on the wrong thing. Only
  a request leg's result reliably ends its wait; a pull request's checks
  finishing and a question raised to it ring nothing, and the one watch it
  does arm is easy to lose. Managers have sat 30 hours idle until the owner
  typed, and the one that polled instead found nothing on 53 of 72 wakes.
goals: |
  A manager with workers in flight acts within ten minutes of a worker's
  report, a pull request's checks finishing or a question reaching it, with
  no fixed-interval poll and nobody typing. With nothing arriving it wakes
  at most once every two hours, to check on silent workers, and it adds no
  wake path in niwa.
absorbed:
  - docs/briefs/BRIEF-cf1-manager-wait.md
---

# PRD: Coordinate Manager Wait

## Status

Accepted

The completeness, clarity and testability reviewers all passed it on a
second round. The downstream DESIGN owns the approach.

Absorbed [BRIEF-cf1-manager-wait](docs/briefs/BRIEF-cf1-manager-wait.md); carried in Absorbed Brief.

## Absorbed Brief

The feature exists so that the owner can dispatch a manager, walk away and
come back to a lane that kept moving. The brief framed the problem as a wait
that ends on the wrong thing: a manager's idle should end when a worker
reports, when a pull request's checks finish or when a question reaches it,
and today two of those ring nothing and the one watch that does is easy to
lose. This document's Problem Statement states that in full.

The outcome the brief set is the one a reviewer can check in a fresh
workspace: a manager dispatches one worker, the worker reports or raises a
question, and the manager acts within ten minutes with nobody typing, while a
manager with nothing to act on stays quiet. Its journeys (a report while the
owner is away, checks finishing on a pull request nobody is watching, a
question raised to the manager, and hours with nothing happening) are this
document's User Stories. Its boundary is this document's Out of Scope:
stalled sessions, any wake path in niwa, how a result reaches the record, the
worker's own CI wait, message delivery and per-wake cost all stay outside.

## Problem Statement

The owner dispatches managers that drive a scope with `/shirabe:coordinate`
and leaves them to run. A manager is idle most of the time, and that is
fine. What ends the idle is the problem.

The coordinate workflow's waiting step tells the manager to keep one
background `koto request watch` on its own session while a worker's request
leg is open, and treats a worker's message as its own wake. koto rings the
manager's wake file when a leg it requested resolves, so a leg-bound
worker's result does end the wait. Nothing else does:

- **Checks finishing.** No tool notices that a hosted CI run on a worker's
  pull request has ended. The manager waits for the worker to say so, and a
  worker that went idle without arming its own CI wait says nothing. One
  measured manager and its worker sat 22 hours on a run that had finished
  red.
- **Questions.** A worker raises a question with `shirabe question raise`,
  addressed to the session that dispatched it. koto records it, and rings a
  wake only for the raiser when the question is answered. The manager finds
  the question when something else happens to wake it.
- **The watch itself.** Arming, re-arming after each wake and replacing a
  dead watch are the manager's to remember, and nothing checks that a watch
  is running.

In measured runs from mid-December 2026, two managers sat 29.6 and 30.9
hours in idle that only an owner message ended. A third armed a 30-minute
poll; 53 of its 72 wakes found nothing, each re-reading a context of 150 to
185 thousand tokens. Once awake, a manager merges a median two minutes after
a pull request goes green, so every hour a lane spends in the wait is an
hour the owner's message, not the work, decided. R3 and R4 close the two
events that ring nothing; R1, R7 and R9 close the lost watch; R5 and R6
replace the poll.

## Definitions

- **Holding.** A row in the manager's record for one dispatched worker,
  with the worker's topic and, once it has one, the pull request it opened.
  The coordinate workflow's record already keeps these.
- **In flight.** A holding whose worker hasn't been torn down and whose
  pull request, if any, hasn't merged or closed.
- **Report.** Any result or checkpoint a worker sends back: through its
  request leg (a leg result) or as a message to the manager's session.
- **Question raised to the manager.** An open question in koto whose
  current addressee is the manager's session.
- **Checks finish.** Every check run and commit status on a pull request's
  head commit has reached a final state (success, failure, cancelled,
  skipped, neutral or timed out). A passed result is all of them success,
  skipped or neutral; anything else final is a failed result.
- **The wait.** The one background command the manager runs while work is
  in flight. Its exit is what ends the manager's idle.
- **Acting.** The manager's koto session records a tick of the waiting step
  with the event and its unit. That tick's timestamp in the session log is
  the end point of every ten-minute bound below. A wake **acted on
  nothing** when the tick it brought found no new report, checks finish or
  question for any holding and went straight back to waiting.
- **Wake cause.** What ended one wait: `report`, `checks`, `question` or
  `bound`, as the wait itself reports it, or `message` when the harness
  delivered a message to the manager's session before the wait ended.

## Goals

- The three events a manager waits on, a worker's report, a pull request's
  checks finishing and a question raised to it, each end its wait within ten
  minutes, with nobody typing.
- With nothing arriving, the manager wakes at most once every two hours,
  and each such wake checks its silent workers.
- The wait works the same in a workspace set up fresh with the released
  tools as in this one, with none of this workspace's rules.
- niwa gains no second way to wake a dispatched session.

## User Stories

- As the owner who dispatched a manager and walked away, I want the manager
  to act on a worker's finished report within ten minutes, so that the lane
  doesn't wait for me to come back and type.
- As a worker that pushed a fix and went idle waiting on CI, I want my
  manager to notice when the run finishes, so that a red run is sent back to
  me and a green one is followed up even if I never wake up to say so.
- As a worker that raised a question to my manager, I want the manager to
  answer it or send it on to whoever dispatched the manager within ten
  minutes, so that my next koto tick finds it handled.
- As the owner paying for a manager's tokens, I want a manager with nothing
  to act on to wake no more than once every two hours, so that six quiet
  hours cost at most three wakes.
- As a reviewer reading a manager run, I want each wake to record its cause
  and unit, so that I can count gaps and empty wakes with one command
  instead of reconstructing them from the transcript.

## Requirements

### Functional

- **R1. One wait while work is in flight.** While the manager has at least
  one holding in flight, exactly one wait is armed for its run. Arming a
  second while one is live doesn't start another. The wait ends on the
  first event in R2 to R4 or the bound in R6; events that arrive together
  are all found on the tick that follows, since the tick reads the record,
  not the wait's output alone.
- **R2. A worker's report ends the wait.** A leg result makes the manager
  act within ten minutes of koto recording the result. A report sent as a
  message makes it act within ten minutes of the harness delivering the
  message to the manager's session; a message the harness holds or loses is
  outside this work (see Out of Scope).
- **R3. Checks finishing end the wait.** When checks finish on the head of
  a pull request an in-flight holding links, the manager acts within ten
  minutes of the last check reaching its final state:
  - a failed result goes back to the holding's worker to take up;
  - a passed result on a pull request whose worker has already sent its
    ready report goes on to the coordinate workflow's land step;
  - a passed result before that report tells the worker its checks passed
    and its ready report is owed.
  Each distinct finish wakes the manager once: the same head finishing again
  after a re-run wakes it again, a new head pushed later is watched again,
  and a pull request merged or closed by anyone stops being watched. A check
  that never reaches a final state never wakes it; the bound in R6 still
  does.
- **R4. A question raised to the manager ends the wait.** A question raised
  to the manager makes it act within ten minutes of koto recording the
  question, given a koto release that carries the change in R11. Acting on
  it means taking it into the record, then answering it or sending it on to
  whoever dispatched the manager, as the coordinate workflow already does
  for a question it finds. One raised question wakes the manager once.
- **R5. No fixed-interval poll.** No step of the coordinate workflow tells
  the manager to arm a timer, a scheduled wake, a check-in or a polling
  loop. The only timed end of the wait is the bound in R6. The wait may read
  GitHub or koto on its own schedule, as long as no such read starts a turn
  of the manager's unless it found an event.
- **R6. A bound for when nothing arrives.** The wait ends after two hours
  with no event, and the manager runs the coordinate workflow's existing
  silence check (which flags a worker with no activity for 30 minutes) and
  arms the wait again. Because the wait is re-armed after every wake, the
  bound fires only after two hours in which nothing arrived. With no holding
  in flight, no wait is armed.
- **R7. Keeping the wait armed.** While a holding is in flight, every visit
  to the waiting step shows whether a wait is live for this run and, when
  none is, the single command that arms one. A wait that exits for any reason, including a crash, ends
  the manager's idle the same way an event does, so a dead wait is noticed
  and replaced on that tick.
- **R8. Each wake records its cause.** Each tick of the waiting step that a
  wake brought records the wake cause and the unit it concerns in the
  manager's koto session. One read-only command prints, for a run, every
  wake with its time, cause and unit, and whether the tick that followed
  acted.
- **R9. The wait lives in the manager's own session.** The wait is armed and
  heard inside the manager's own session. Nothing is added to niwa: no new
  command, setting or pass that wakes a dispatched session.
- **R10. A taken-over run stops waiting.** When another session takes the
  run over, koto rings the old session's wake file; the old session's next
  tick is refused as superseded, and the workflow tells it to arm nothing
  more. Its wait isn't re-armed.

### Non-functional

- **R11. Tool independence.** The koto change R4 needs (a raised question
  rings its addressee's wake file) works with shirabe and niwa absent and
  names neither. Against a koto without the change, shirabe's wait still
  works for R2, R3 and R6, and a question is found on the manager's next
  wake for any other cause; nothing fails.
- **R12. No turn while nothing happens, and a GitHub budget.** The wait
  starts no turn of the manager's until it ends. Its GitHub reads stay at or
  under 360 requests an hour with ten pull requests in flight, and a
  rate-limit or read failure makes it back off rather than end with a
  `checks` cause; a failure that lasts to the bound ends the wait with
  `bound`, like any other two hours with no event.
- **R13. No permission prompt.** The command that arms the wait is one
  invocation of a script shipped in the plugin, with no pipe, loop, heredoc
  or inline interpreter, so a manager arms it under the same permission list
  it already runs coordinate's scripts with.

## Acceptance Criteria

The fresh-workspace criteria run against the first shirabe and koto
releases that carry this work, in a workspace created for the test with no
workspace rules beyond what those releases install.

- [ ] A manager dispatches one leg-bound worker; the worker reports. The
  manager's session log shows a waiting-step tick naming the worker's topic
  within ten minutes of koto's record of the leg result, and the manager's
  transcript shows no typed turn between the two.
- [ ] The same, with the worker reporting by message: the tick comes within
  ten minutes of the message's delivery in the manager's transcript.
- [ ] The worker raises a question addressed to the manager; within ten
  minutes of koto's record of the question the manager's session log shows
  the tick that takes it, then an answer or a question raised to the
  manager's own dispatcher, with no typed turn.
- [ ] The worker pushes a commit and goes idle; when checks finish red, the
  manager's tick naming the worker comes within ten minutes of the last
  check's completion time on GitHub, followed by a message to the worker.
  Checks finishing green before a ready report bring a message saying the
  report is owed; after one, the land step.
- [ ] A re-run of the same head's checks that finishes again brings a second
  wake; a head whose checks don't change after finishing brings none.
- [ ] A pull request merged or closed outside the run brings no further
  checks wake for it.
- [ ] With one worker in flight and no event for five hours, the wake
  record shows exactly two wakes, each with cause `bound`, each followed by
  a silence-check tick.
- [ ] With no holding in flight, the waiting step reports no wait armed and
  names no arming command.
- [ ] Arming the wait twice while one is live leaves one live wait.
- [ ] Killing the live wait brings a tick within ten minutes; the waiting
  step on that tick shows no wait armed and the arming command.
- [ ] A takeover of a waiting run brings the old session one refused tick
  and no further wait.
- [ ] `grep -niE 'schedulewakeup|cron|keep-alive|check-in|poll|sleep'`
  over `skills/coordinate/SKILL.md`, `skills/coordinate/koto-templates/`
  and `skills/coordinate/references/` finds no instruction to arm a timed
  wake; each hit is either the prohibition or unrelated.
- [ ] The arming command in the waiting step's text is a single script
  invocation with no `|`, `;`, `&&`, loop keyword, heredoc or interpreter
  flag.
- [ ] The wake-record command prints each wake's time, cause, unit and
  whether the following tick acted, for a finished run.
- [ ] A test of the wait against a stubbed GitHub that rate-limits shows it
  backing off and ending with no `checks` cause, and a count of its requests
  with ten pull requests stays at or under 360 an hour.
- [ ] `git diff` of the niwa repository between the releases before and
  after this work shows no change made for it.
- [ ] A koto test raises a question addressed to a session and sees that
  session's wake file change; koto's source for the change names neither
  shirabe nor niwa. A shirabe test runs the waiting step against a koto
  without the change and sees the report, checks and bound paths still work.
- [ ] A reviewer reading a manager run of at least 24 hours with at least
  three workers finds, with the wake-record command, no gap over ten minutes
  between a report, a checks finish or a question and the manager's tick on
  it, and fewer than one in ten wakes with cause `report`, `checks` or
  `question` followed by a tick that acted on nothing.

## Out of Scope

- **Stalled sessions.** Waking a session stuck on a permission prompt or a
  usage limit belongs to niwa's session watch. A manager stuck on a prompt
  can't take any wake this work arms.
- **A wake path in niwa.** niwa's observer is meant to be the only thing in
  niwa that wakes a dispatched session. Going through it would tie this work
  to observer milestones that record but don't act yet; the wait stays in
  the manager's own session instead.
- **How a delegate's result reaches the record.** Owned elsewhere; this work
  covers the manager waking on a result, not how it's recorded.
- **The worker's own CI wait.** A worker that idles on CI is a gap in the
  worker's workflow. This work makes the manager notice the finished run
  whether or not the worker does.
- **Message delivery between sessions.** A worker's message still wakes the
  manager the way the harness delivers it, so R2's bound for the message
  path starts at delivery. Held or lost messages are a harness problem this
  work doesn't change; a leg-bound worker's result doesn't depend on them.
- **Per-wake cost.** How much the waiting step sends on each tick is a
  separate piece of work.
- **The record agreeing with niwa about which workers exist.** A worker that
  died silently is caught by the silence check this work keeps; making the
  record match niwa is separate work.

## Known Limitations

- A manager session whose process is restarted loses its background wait
  without an exit notice. The next wake of any kind (a message, a typed
  turn) shows the wait missing and re-arms it, but until then the manager
  is back to waiting on a message.
- A question raised by a session on no leg of this run (a message-path
  worker, or a session further down) wakes the manager under R4 but is
  taken into the record only when its raiser's report arrives, as the
  workflow does today.

## Decisions and Trade-offs

- **The wait stays in the manager's session rather than going through
  niwa's observer.** The observer records what it would do and acts on
  nothing today, and its idle-wake work is parked. Routing through it would
  hold this work behind milestones nobody is building, and the brief forbids
  a second wake path in niwa. The cost: the manager must keep its own wait
  armed, which R7 makes checkable.
- **The bound stays two hours and re-arms after every wake.** Tying the
  bound to the 30-minute silence threshold would message every worker busy
  on a long task at 30 minutes and send it to the failure branch at 60. Two
  hours since the last event matches today's watch, fires only after a
  stretch in which nothing arrived, and always has the silence check to run.
- **Bound wakes are counted apart from event wakes.** A bound wake is the
  designed answer to silence, so the one-in-ten empty-wake test applies to
  wakes the wait ended on an event, which are the ones a false signal would
  waste.
- **Questions need a change in koto.** The alternative, relying on the
  worker's report message naming the question, fails exactly when messages
  are held or lost, and the record is where questions live. R11 keeps
  shirabe working until the change ships.
