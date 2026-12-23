---
schema: prd/v1
status: In Progress
problem: |
  A coordinator lineage cuts its context many times a day, by compaction
  or by handing over, and nothing in shared telemetry says what filled
  the context before a cut, what caused it, or which sources grow from
  one cut to the next. The one reading that exists was done by hand on
  the host that ran the sessions.
goals: |
  Every context cut of a coordinator lineage reaches the telemetry
  backend with its timing, its cause, its context at and after the cut
  and a breakdown of that context by source, captured by a script at no
  cost to the coordinator, so anyone on any machine can read a lineage's
  day, open one cut, and see whether a change moved what it meant to.
upstream: docs/briefs/BRIEF-coordinator-succession-context-breakdown.md
---

# PRD: Coordinator Succession Context Breakdown

## Status

In Progress

## Problem Statement

A coordinator run by `/shirabe:coordinate`, as a director or a manager,
lives longer than any other session in a workspace. Its context grows
until it's cut: the runtime compacts it in place, the coordinator hands
over to a successor, or the session dies. Each cut is paid twice, once in
the context the ending session re-read on every turn and again in the
read-in of the session that resumes or succeeds it.

The runtime's own telemetry reports tokens per request, so the backend
can show how big a coordinator's context was. It can't show what the
context was made of. Requests carry no source class, no file path and no
content, and nothing marks a cut, names its cause or lines one cut up
against the next. A hand analysis of coordinator transcripts on
2026-11-08 itemised context by source and found the large items were not
the ones anyone guessed: a harness baseline of about 59K tokens every
coordinator starts with, a 33K skill file one coordinator read whole, and
the coordinator's own writing after read-in. A merging director ended
read-in at a median of 172K, managers at 85K to 117K. That analysis ran
once, on the host, over sessions that ended cleanly, and nobody can
repeat it from elsewhere or use it to check a change.

## Goals

- A maintainer on any machine reads a coordinator lineage's cuts for a
  day, and one cut's breakdown by source, from the telemetry backend
  alone.
- The breakdown accounts for at least 90% of a cut's context and names
  its largest items, so it points at something specific to change.
- A change to one read shows on that source and no other.
- Every cut is recorded, including one where the session was killed.
- Producing the figures costs the coordinator no turns and no judgment.

## User Stories

- As a maintainer tuning a coordinator's handover point, I want one
  lineage's day of cuts with counts, intervals and context sizes, so that
  I can see how often it cuts and how big it is when it does.
- As a maintainer looking for the next thing to trim, I want one cut's
  context by source and its ten largest items, so that I know which read
  to shorten.
- As a maintainer weighing a change to koto's wait directive, I want the
  share of each cut's input re-read on wait ticks that carried no event,
  so that I can price the change against the estimate in shirabe#1232.
- As a reviewer who changed one read, I want to compare the breakdown
  before and after, so that I can confirm the change moved only that
  source.
- As a maintainer comparing a director with a manager, I want each
  lineage's read-in by part beside the earlier hand-measured figures, so
  that I can tell which part of read-in to cut for which role.
- As a maintainer auditing a lineage, I want a session that was killed to
  appear with its figures and a crash cause, so that the series has no
  silent gaps.

## Requirements

### Terms

- **Coordinator lineage**: one `/shirabe:coordinate` run's sessions, the
  first and every successor, with one role, director or manager.
- **Cut**: the end of a session's context. One of: the runtime compacts
  it in place, the coordinator hands over to a successor, the
  coordinator's run finishes, or the session stops with none of those.
- **Turn**: one main-thread request to the model. Subagent requests are
  not turns of the coordinator.
- **Tick**: one `koto next` call by the coordinator's session.
- **Context at a turn**: the tokens that turn's request read, cached or
  not, as the runtime reports them.
- **Interval**: from the session's start, or from its previous cut, to
  this cut. A successor's first interval starts at its own start.
- **Item**: one thing that entered the context: a tool call's result, a
  message from another session, a hook's output, a user or system line,
  or one of the coordinator's own replies.

### Functional

**R1. One record per cut.** Each cut of a coordinator lineage produces
exactly one cut record in the telemetry backend, whichever capture path
sees it first. A second path seeing the same cut adds nothing.

**R2. Identity.** Each record carries the session it ends, the role
(`director` or `manager`), and a lineage key that's identical for every
session of the lineage and doesn't use instance or session names. A
succession record also carries the successor's session once it starts.

**R3. Cause.** Each record carries exactly one cause:
- `finish` for a run that reached its end, and `crash` for a session
  that stopped with no handover, no compaction and no finish, whether or
  not an automatic compaction came before;
- otherwise `context-limit` for an automatic compaction: one the runtime
  started on its own, which its compaction record marks with the trigger
  `auto`;
- otherwise `compaction` for any other compaction in place, and
  `handover` for a handover the coordinator chose. A handover is never
  `context-limit`.

**R4. Timing and size.** Each record carries the interval's wall time,
its ticks and its turns, the context at the interval's last turn, and
the context at the first turn after the cut: the compacted session's
next turn or the successor's first. A crash or a finish has no after
figure, and the record marks it absent rather than leaving it blank or
zero. A `context-limit` cut has the after figure of the compaction or
handover it took.

**R5. Breakdown by source.** Each record splits the context at the
interval's last turn into these classes, in tokens, each item in exactly
one class:
- `read-in`, with parts `harness-baseline` (the context at the session's
  first turn), `skill-file`, `brief-and-rules` and `record-copy`; the
  parts sum to the class. In an interval that starts with a compaction
  in place, `read-in` holds what the compaction left, the context at the
  interval's first turn, as one part `compaction-carry`, and the four
  parts above are zero;
- `koto-directive`, `peer-message`, `record-read`, `pr-and-doc-read`,
  `hook-and-system`, `own-writing`;
- `other` for an item that fits none of these, and `unattributed` for
  growth no item accounts for.
The classes sum to the context at the interval's last turn. An item's
tokens are apportioned from the measured growth of the turn it entered,
since the runtime reports totals and not per-item counts.

**R6. Coverage.** For any cut whose transcript survives to capture, the
classes other than `other` and `unattributed` sum to at least 90% of the
context at the interval's last turn.

**R7. Largest items.** Each record lists the largest items in the
context at the interval's last turn, up to ten, by tokens, each with its
class and a label: the tool and its target for a tool result (a
repository-relative path, a pull request number, a command's program
name), the sender's session for a message, the hook's name for hook
output. When fewer than ten items exist, all are listed.

**R8. Wait-tick re-reads.** Each record carries the tokens re-read on
idle wait ticks: the sum of the context at every turn spent between a
`wait` tick that returned no event and the next tick. It also carries
that sum's share of the sum of the context at every turn in the
interval, and the count of idle wait ticks, so a reader can set the
tokens per idle tick beside the estimate in shirabe#1232.

**R9. Read-in end.** Each record whose interval starts a session carries
the context at the end of read-in, a point the design defines and holds
the same for every cut, and the `read-in` class's parts at that point.

**R10. Lineage queries.** From the backend alone a reader can, for one
lineage and a time window, list its cuts with cause, timing and sizes;
count cuts by cause; take the median minutes between cuts; and compare
each class between consecutive cuts.

**R11. Crash coverage.** A session that stops without a handover, a
compaction or a finish gets a record with cause `crash` (R3). Its timing and
sizes come from whatever survives, and its breakdown too when the
transcript does.

**R12. Join.** Each record carries the session and the cut's time, so a
reader can join it to the planned succession event and the planned
compaction figure on session and time within one minute. This feature
defines neither. R1 to R11 hold whether or not they exist yet.

### Non-functional

**R13. Off the host.** Every figure R10 lists is answerable from the
backend with nothing on the host that ran the session.

**R14. Deterministic.** A script computes every figure from the
session's transcript and its workflow's event log, with no model call.
The same transcript and log give the same record.

**R15. No coordinator cost.** Capture runs outside the coordinator's
turns, on a workflow transition, a runtime hook or a session-removal
step. The coordinator writes nothing and spends no turn to produce it.

**R16. Content-free.** No record carries message text, file contents,
command output or prompt text. A path outside the repository is labelled
by a kind from a fixed list the design sets (such as plugin file,
temporary file, other home file) and its file name only, never by a
home-directory path.

**R17. Delay.** A record reaches the backend within 15 minutes of its
cut. A crash's record arrives within 15 minutes of the session's removal,
or within two hours of its last turn when it is never removed and another
coordinator on the same machine is running its loop. Two cases are
exempt from these limits and are sent at the next chance instead: a
compaction followed by a wait that receives no event, sent on the
session's next pass through its loop, and a never-removed crash on a
machine where no other coordinator is running, sent when one next runs
there.

**R18. Fails quietly.** A capture that fails, or a backend that's
unreachable, makes a handover, compaction or teardown take at most 5
seconds longer than the same step with capture working and the backend
reachable, and never blocks it.

## Acceptance Criteria

Each criterion runs on a test lineage driven for the purpose unless it
says otherwise, and every backend query runs from a machine that never
ran the lineage.

- [ ] A query for one director lineage and one manager lineage over one
  day returns, for each, the count of cuts by cause, the median minutes
  between cuts and the context at each cut, and the counts match the
  cuts the test drove (R4, R10, R13).
- [ ] A lineage driven through three sessions in instances with
  different names shows one lineage key on all their records, a key that
  contains none of the instance or session names, the role on each, and
  each succession record's successor session equal to the next session
  (R2).
- [ ] Driving one compaction the coordinator asks for, one automatic
  compaction, one chosen handover, one finish and one kill gives five
  records with causes `compaction`, `context-limit`, `handover`, `finish`
  and `crash`. A handover taken with the context close to its limit
  still gives `handover`, and a kill right after an automatic compaction
  gives `context-limit` for the compaction and `crash` for the kill (R3).
- [ ] With both a transition and a removal step able to see one handover,
  and with both a runtime hook and a removal step able to see one
  compaction, the backend holds one record for each (R1).
- [ ] One record's interval wall time, ticks, turns, and before and after
  context match the same figures computed by hand from its transcript,
  and the `finish` and `crash` records mark the after figure absent
  (R4).
- [ ] For the interval after a driven compaction, the `read-in` class
  holds only `compaction-carry`, equal to the context at the interval's
  first turn, and the classes still sum to the context at its last turn
  (R5).
- [ ] For one succession, the classes sum to its context at the last
  turn, and the classes other than `other` and `unattributed` reach at
  least 90% of it (R5, R6).
- [ ] The same succession lists ten items in descending order of
  tokens, each with class and label, and a session with fewer than ten
  items lists all of them (R7).
- [ ] The `read-in` parts of every record in a day's test run sum to the
  `read-in` class (R5).
- [ ] A test session that reads a file holding a unique marker string,
  and receives a message holding another, produces a record in which
  neither string appears. The same session reads a file under the home
  directory outside the repository, and its label holds a kind from the
  design's list and the file name, with no home-directory path (R16).
- [ ] One query for one day returns, per role, the median context at
  read-in end and the median of each of its four parts, in tokens, in
  one result set, so the director row can be set beside the Problem
  Statement's 59K, 33K and 172K and the manager row beside 85K to 117K
  (R9, R10).
- [ ] A session with three idle wait ticks and one wait tick that
  delivered an event shows wait-tick re-reads equal to the hand-computed
  sum over the idle ticks' turns only, its share, and an idle-tick count
  of three. A session with no wait ticks shows zero for all three (R8).
- [ ] A query over a lineage with three cuts returns each class's tokens
  at each cut beside the previous cut's, for the second and third cuts
  (R10).
- [ ] A coordinator killed with a signal and removed has a `crash`
  record within 15 minutes of removal, with timing, sizes and a
  breakdown that meets R6 when its transcript survives. One killed and
  never removed, while another coordinator on the same machine runs its
  loop, has a record within two hours of its last turn. One
  whose transcript is deleted before capture still has timing and cause
  (R11, R17).
- [ ] Every non-crash record in a day's test run arrives within 15
  minutes of its cut, apart from a compaction followed by a wait with no
  event, which arrives on the session's next loop pass (R17).
- [ ] A query joining one record to a succession event fixture on
  session and time within one minute returns exactly one match (R12).
- [ ] Running the capture twice over the same saved transcript gives
  identical records (R14).
- [ ] A test step's full document read is replaced by a one-line summary
  between two otherwise identical driven runs. The `pr-and-doc-read`
  class falls by at least 80% of the removed read's tokens, and every
  other class differs by less than 5% of its own tokens in the unchanged
  run (R5, R10).
- [ ] With the backend unreachable, and again with the capture made to
  fail, a handover and a compaction each take no more than 5 seconds
  longer than the same step with capture working and the backend
  reachable (R18).
- [ ] The test lineage's transcripts contain no turn whose tool calls
  produce a cut record (R15).

## Out of Scope

- **The succession event and the compaction figure.** Both are planned
  separately. This feature joins to them (R12) and defines neither.
- **Figure definitions and the measurement pipeline.** This PRD says
  what must come out. How each figure is named and versioned follows the
  definitions the telemetry already uses.
- **Choosing or running the backend.**
- **Worker sessions.** Only coordinator lineages are in scope.
- **Backfill.** Sessions that ended before the capture ships get no
  records.
- **Retention.** How long the backend keeps records follows its own
  settings.
- **Acting on the figures.** Changing a read, a handover point or koto's
  directives is follow-on work.
- **A host-side store as the place figures are read.** A capture may
  stage data locally on its way out; nothing reads it there.

## Decisions and Trade-offs

- **The BRIEF's question on extra source classes** is settled by R5: the
  named classes plus `other` and `unattributed`, with R6's 90% floor
  deciding whether more are needed. A tool call that reads several kinds
  of thing is attributed by its target, which the design defines.
- **The BRIEF's question on crash timing** is settled by R3 and R17: a
  crash is any stop with no handover, compaction or finish, and its
  record is due 15 minutes after removal, or two hours after the last
  turn for a session never removed, with the two exempt cases R17
  names. A longer window was
  rejected because a lineage's day would stay incomplete too long.
- **The BRIEF's question on what to join to** is settled by R12: the
  record stands on its own and joins by session and time once the
  succession event and compaction figure exist, so this feature doesn't
  wait for them.
- **An automatic compaction counts as `context-limit`, and nothing
  else does.** The runtime writes no context-limit notice a script can
  read, but it marks each compaction it starts on its own, so that mark
  is the signal. A compaction the coordinator asks for is `compaction`,
  and a handover is always `handover`, since the coordinator chooses it.
  A finish or a crash keeps its own cause even right after an automatic
  compaction, since a reader auditing gaps needs crashes counted as
  crashes. One cut has one cause.
- **Tokens per item are apportioned.** Requests report exact totals, not
  per-item tokens, so per-item figures are an estimate whose sum matches
  the measured total. Exact per-item counting was rejected because the
  runtime doesn't report it.
- **One trigger is not enough.** A workflow transition sees a chosen
  handover but not a compaction or a crash, so R15 allows a runtime hook
  and a session-removal step as well, and R1 requires one record per cut
  whichever fires.

## Known Limitations

- A crashed session whose transcript is gone before capture runs gets a
  record with timing and cause but no breakdown. R6's floor applies only
  when the transcript survives.
- Per-item token figures are estimates (see Decisions).
