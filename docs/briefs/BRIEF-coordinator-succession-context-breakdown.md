---
schema: brief/v1
status: Draft
problem: |
  A long-running coordinator cuts its context many times a day, by
  compacting in place or by handing over to a successor, and nobody can
  say from shared telemetry what filled its context before each cut, why
  the cut happened, or which sources grow from one cut to the next.
outcome: |
  Anyone who can query the telemetry backend, from any machine, opens a
  coordinator lineage's day and reads every cut: how long the session
  ran, its context at and after the cut, what caused it, and what filled
  it by source. A change to one read moves that source and no other.
motivating_context: |
  The only reading of what fills a coordinator's context so far was a
  one-off hand analysis of session transcripts, done on the machine the
  sessions ran on. It found the brief was not the main cost and that a
  harness baseline and the coordinator's own writing were, but nothing
  keeps that reading current or lets anyone elsewhere repeat it.
---

# BRIEF: Coordinator Succession Context Breakdown

## Status

Draft

## Problem Statement

A coordinator run by `/shirabe:coordinate`, as a director or as a
manager, is the longest-lived session in a workspace. Its context grows
until it is cut: the runtime compacts it in place, the coordinator hands
its work to a successor, or the session dies. Each cut is paid for twice.
The session that ends has re-read its whole context on every turn before
the cut, and the session that resumes or succeeds it spends tens of
thousands of tokens reading itself back in. A lineage that cuts every
half hour pays that read-in dozens of times a day.

What nobody can see is what the context was made of. The cost figures the
runtime already exports say how many tokens each request read and how
much was cached; they don't say whether those tokens were the harness's
own baseline, the skill file, a brief, koto's directives, messages from
other sessions, reads of pull requests and documents, hook output, or the
coordinator's own writing. They don't say what caused a cut, and they
don't line one cut up against the next, so a source that grows a little
more each time stays invisible.

The one reading that exists was done by hand. It parsed session
transcripts on the host that ran them and itemised context by source for
about a dozen coordinator tenures on 2026-11-08; its write-up is not
published, so the figures below are restated here as the baseline later
readings are set against. It overturned the obvious guess: the
brief a successor reads was a mid-sized slice, while a harness baseline of
about 59K tokens that every coordinator starts with, a 33K skill file read
whole by one coordinator, and the coordinator's own writing after read-in
were the large items. A merging director finished read-in at a median of
172K, against 85K to 117K for managers. That reading is a snapshot. It
can't be repeated from another machine, it covers no session that died
without a teardown, and it can't tell anyone whether a change made last
week moved anything. Decisions about how much a successor should read, how
deep a director's reading of a manager's work should go, and when a
coordinator should hand over are being made without it.

## User Outcome

A maintainer working on coordinator cost, on any machine, queries the
telemetry backend for one coordinator lineage over one day. They see how
many times it compacted and how many times it handed over, the median
time between cuts, and the context size at each cut, without touching the
host that ran the sessions.

They open one cut and read what filled the session's context by source:
the read-in and its parts, koto's directives, messages from other
sessions, reads of the coordinator's record, reads of pull requests and
documents, hook and system output, and the coordinator's own writing. The
classes add up to nearly all of the context, and the largest single items
are named, so "own writing" or "messages" is never the end of the answer.
They see the cut's cause and how the same sources compare with the
previous cut in the lineage.

When a reviewer changes what a coordinator reads at one step, the next
day's breakdown moves on that source and stays put on the others. The
figures are there whether the session handed over cleanly, compacted, or
was killed, and producing them costs the coordinator nothing it has to
think about.

## User Journeys

- **Reading a lineage's day.** A maintainer deciding whether a context
  limit is set too low queries one director lineage and one manager
  lineage for a day. They read cut counts by kind, the median minutes
  between cuts and the context at each cut, and compare the two
  lineages.
- **Opening one cut.** A maintainer looking for the next thing to trim
  opens a single handover. They read its input by source class, the ten
  largest items with what each was (the tool call, the sender of the
  message, the file or the pull request), and the read-in by part set
  beside the earlier hand-measured baseline.
- **Pricing idle wait ticks.** A maintainer weighing a cut to koto's wait
  directive reads how much of each cut's input was re-read on wait ticks
  that carried no event, beside the estimate in shirabe#1232.
- **Checking a change.** A reviewer who replaced a full document read
  with a one-line summary at one step compares the day before and the
  day after, and sees the change on that source and nowhere else.
- **Accounting for a crash.** A maintainer finds a session that was
  killed mid-run and reads its figures with the cause recorded as a
  crash, not as a gap in the series.

## Scope Boundary

**IN:**

- Every context cut of a coordinator lineage, director or manager:
  compactions in place and successions alike.
- Per cut: time since the previous cut, ticks and turns taken, context at
  the cut and after it, the cause (compaction, a context-limit notice, a
  handover the coordinator chose, or a crash), and the breakdown by
  source.
- At least these source classes: read-in (harness baseline, skill file,
  briefs and rules, copies of the record), koto directives, messages from
  other sessions, record reads, pull request and document reads, hook and
  system output, the coordinator's own writing. More classes when the
  data supports them.
- The ten largest items per cut, each named.
- Growth by source from one cut to the next within a lineage.
- Re-reads on wait ticks that carried no event.
- Figures that reach the telemetry backend even when the session ends
  without a teardown.
- Figures that are produced the same way every time, without the
  coordinator deciding to record them or spending turns on them.

**OUT:**

- The succession event itself (lineage, predecessor, successor, reason,
  tokens, turns, wall time and final context). That is separate planned
  telemetry work; this feature reads it and adds the breakdown beside it.
- A new compaction event. A compaction figure is planned elsewhere; this
  feature reads it beside the succession event and defines none.
- The definitions of the figures and the measurement pipeline. Those
  belong to the measurement definitions this repository's telemetry
  already follows; this feature says what must come out.
- Choosing or operating the telemetry backend.
- Worker sessions. Only coordinator lineages are in scope.
- Acting on the breakdown: changing what a coordinator reads, its
  handover point or koto's directives is follow-on work the figures
  inform.
- Storing the breakdown on the host as the place it's read from. A local
  copy may exist on the way, but the read happens in the backend.

## Open Questions

- Which source classes beyond the named seven are worth separating, and
  how is a tool result attributed when one call reads several kinds of
  thing?
- Which endings count as a crash, and how late may a crashed session's
  figures arrive before the series counts them as missing?
- If the succession event or the compaction figure isn't available when
  this is built, what does the breakdown join to?

## References

- `scripts/emit-event.sh` and `docs/designs/DESIGN-fleet-cost-emit.md`:
  the shared event sender coordinator telemetry already goes through.
- shirabe#1232: the wait state's repeated directive and its estimated
  cost per run.
