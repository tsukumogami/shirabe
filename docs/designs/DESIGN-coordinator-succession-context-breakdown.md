---
schema: design/v1
status: Draft
problem: |
  A coordinator's context is cut by a compaction in place, a handover to a
  successor, the run finishing, or the session dying, and no shirabe code
  notices any of them. The only per-request figures that leave a session are
  the runtime's token totals, which carry no source class and mark no cut, so
  nothing in the telemetry backend can say what filled a context before a cut,
  why it was cut, or which sources grow from one cut to the next.
upstream: docs/prds/PRD-coordinator-succession-context-breakdown.md
---

# DESIGN: Coordinator Succession Context Breakdown

## Status

Draft

## Context and Problem Statement

A coordinator run by `/shirabe:coordinate` is one koto run that several agent
sessions drive in turn. The first session opens it; a successor dispatched
with `dispatch-worker.sh --successor` takes the same run over, and the older
session's next write is refused with `session_superseded`. Between those
handovers the runtime may compact a session in place, the run may finish at
`rotation_end` or the teardown terminals, or the session may die and leave the
run where it stood. Each of those is a cut: the end of one session's context.

None of the four is visible to shirabe today. The coordinate template has no
state that marks a coordinator's own handover, compaction happens inside the
runtime between two of the coordinator's turns, and a killed session runs
nothing at all. The one place that sees a removed session is niwa's
`[session.on_reap]` step, which shirabe already serves with
`skills/coordinate/scripts/unit-removed.sh record`, inside a 10-second limit
and after the instance is gone. Its old end-of-life capture was retired
because detached sweeps piled up on the host, and the fleet-cost design that
replaced it set the rules every new event follows: telemetry is sent inline by
a script that already runs, the koto session is the only local storage,
nothing runs on the host to collect it, and `scripts/emit-event.sh` is the
only file allowed to run the shared sender (`check-event-sender-names.sh`
fails the build otherwise).

The data needed is all in two places on the host. The session's transcript
(the runtime's JSONL) has every main-thread request with its token totals, the
tool calls and results that entered the context, and a `compact_boundary`
record at each compaction; `scripts/context-size.sh` already reads its totals
and boundaries. The koto run's event log has every state entry with its time,
which says when the session ticked, when it waited and when it reached the
loop. The runtime's own telemetry has neither per-item sizes nor cut markers,
so the breakdown has to be computed on the host from these two sources and
leave as content-free numbers and labels.

What the requirements ask of the technical approach:

- **One record per cut, whichever path sees it.** Each cut produces exactly
  one record; a second capture path that sees the same cut adds nothing.
- **Identity without names.** Each record names the session it ends, the role
  (director or manager), a lineage key shared by every session of the run and
  built from no instance or session name, and, for a handover, the
  successor's session once it starts.
- **One cause per cut.** `finish` for a run that reached its end and `crash`
  for a session that stopped with no handover, compaction or finish, even
  after a context-limit notice; otherwise `context-limit` when the runtime's
  context-limit notice is in one of the interval's last five turns, the cut's
  own turn counting as the last; otherwise `compaction` or `handover`.
- **Timing and sizes.** The interval's wall time, ticks and turns, the context
  at its last turn, and the context at the first turn after the cut (the
  compacted session's next turn, or the successor's first), marked absent
  rather than zero for a finish or a crash.
- **A breakdown by source.** The context at the interval's last turn split
  into fixed classes, each item in exactly one: `read-in` (with parts
  `harness-baseline`, `skill-file`, `brief-and-rules` and `record-copy`, or a
  single `compaction-carry` part after a compaction in place),
  `koto-directive`, `peer-message`, `record-read`, `pr-and-doc-read`,
  `hook-and-system`, `own-writing`, `other` and `unattributed`, summing to the
  context. Per-item tokens are apportioned from each turn's measured growth.
  The named classes must reach 90% of the context whenever the transcript
  survives.
- **Largest items.** Up to ten items by tokens, each with its class and a
  label: tool and target for a tool result, sender for a message, hook name
  for hook output.
- **Idle wait ticks.** The tokens re-read on `wait` ticks that returned no
  event, that sum's share of the interval's total, and the count of such
  ticks.
- **Read-in end.** A fixed point, defined here, at which a session's read-in
  is measured, with the read-in parts at that point.
- **Readable off the host.** A reader on another machine lists a lineage's
  cuts, counts them by cause, takes the median time between cuts and compares
  classes across consecutive cuts from the backend alone, and joins a record
  to the planned succession event and compaction figure on session and time.
- **Deterministic, free to the coordinator, content-free.** A script computes
  every figure from the transcript and the event log with no model call; the
  coordinator spends no turn on it; no record holds message text, file
  contents, command output or prompt text, and a path outside the repository
  is a kind from a fixed list plus a file name.
- **On time, and harmless when it fails.** A record arrives within 15 minutes
  of its cut, a crash's within 15 minutes of removal or two hours after its
  last turn when the session is never removed, and a failing capture or an
  unreachable backend adds at most 5 seconds to a handover, compaction or
  teardown and never blocks it.

## Decision Drivers

- **Fit the sender contract as it is.** Events go through
  `scripts/emit-event.sh`, one scope with an allow-listed set of kinds and
  fields; every field is a scalar `id`, `name`, `pr`, `bool` or `int`, with no
  arrays, floats or free text. The sender stamps the sending session's id and
  the send time, which for a capture run by a successor or a removal step are
  not the cut's, so the cut's own session and time travel as fields.
- **No host job.** No detached process, timer or sweep daemon. Capture rides
  steps that already run: a koto state action inside a tick the coordinator
  already makes, a runtime hook, or the on-reap step.
- **The koto session is the only local store.** Anything capture must
  remember (which cuts it sent) lives in the coordinator run's koto context,
  which every session of the lineage shares.
- **Bounded time.** Every capture call runs under one deadline that keeps it
  inside the 5-second budget, and gives up quietly rather than blocking a
  tick, a hook or a reap.
- **The after figure arrives later than the cut.** The context after a
  compaction is only known at the compacted session's next turn, and after a
  handover at the successor's first. The trigger that sends a record has to
  run once that turn exists.
- **Transcripts are large.** A coordinator transcript can run to tens of
  megabytes, so the pass that finds pending cuts must be cheap and the full
  breakdown must run only when a cut is actually pending.
- **Testable with fixtures.** The breakdown is a pure function of a transcript
  and an event log, so it can be checked against saved fixtures without a
  live lineage, and the same input always gives the same record.

## Considered Options

Not written yet: a later /design phase replaces this line.

## Decision Outcome

Not written yet: a later /design phase replaces this line.

## Solution Architecture

Not written yet: a later /design phase replaces this line.

## Implementation Approach

Not written yet: a later /design phase replaces this line.

## Security Considerations

Not written yet: a later /design phase replaces this line.

## Consequences

Not written yet: a later /design phase replaces this line.
