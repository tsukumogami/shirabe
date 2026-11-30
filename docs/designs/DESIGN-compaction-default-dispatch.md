---
schema: design/v1
status: Draft
problem: |
  A session that /coordinate dispatches gets a Claude Code compaction window
  only when its brief or its dispatcher names the right niwa dispatch
  profile, so whether a worker, a lane coordinator or a successor compacts
  in place depends on a sentence somebody remembered to write. Without the
  window a session hands over to a successor at a context size its brief
  states, which costs an instance and a cold start each time. The workspace
  owner has ruled that every session compacts in place and that this must
  be how /coordinate dispatches, not something a brief turns on.
---

# DESIGN: Compaction by default for every /coordinate dispatch

## Status

Draft

## Context and Problem Statement

The handoff brief work (`docs/designs/DESIGN-handoff-brief.md`,
`docs/plans/PLAN-handoff-brief.md`) shipped everything a session needs to
compact in place and find its way back: a compaction note kept in the
session's koto run, the `shirabe compaction pre-compact` and
`shirabe compaction re-anchor` hooks, a context reader that reports the size
after a cut, and a thrash check. niwa 0.45.0 added `auto_compact_window` to
dispatch profiles and a `[session] default_dispatch_profile`, rendering the
window into the launch `--settings` document's `env` block as
`CLAUDE_CODE_AUTO_COMPACT_WINDOW`.

What is missing is the last link: nothing makes a dispatched session carry
the window. Today, in this workspace's configuration (tsukumogami/dot-niwa,
`.niwa/workspace.toml`):

- three dispatch profiles exist: `worker` and `coordinator-window`, each
  with `auto_compact_window = 280000`, and `coordinator`, a turn-0 trim
  (denied tools, no bundled skills, no account connectors) with no window;
- no default profile is set, so a dispatch without `--profile` launches with
  no window;
- a dispatch takes one `--profile`, so a coordinator can have the trim or
  the window, not both.

On shirabe's side, `skills/coordinate/scripts/dispatch-worker.sh` picks the
profile in `launch_profile`: the brief input's `launch.profile` if it names
one, else `coordinator` for an entry point of `coordinate` (a lane
coordinator or a successor), else none. So a worker gets a window only when
its input names `worker`, and a coordinator never gets one unless its input
names `coordinator-window` and gives up the trim.

The result is that compaction is a per-brief opt-in. Briefs carry
hand-written context-size handover lines instead (hand over at about 180K,
stop all work at 210K), and a session that misses its line either overruns it
or is cut by the harness anyway. Compaction fires below the window, not at it:
tsukumogami/shirabe#2144 records a 140K window cutting at 121,577 tokens, the
worker identity read in `references/handoff-brief.md` cut at 252,957 under
280000, and at least ten more in-place cuts of windowed workers on two hosts
came at 245K to 250K, about 87% to 89% of the window. Every one recovered with
nothing lost. A measured trial of one lane coordinator at the same window
took eight cuts at about 247K to 251K, each landing at 92K to 98K, with no
work lost (the step 8 amendment in `PLAN-handoff-brief.md`).

The workspace owner ruled on 2026-11-21 that every session, workers first,
then lane coordinators, then supervising sessions, compacts in place by
default, and that a dispatched successor is only the fallback for a session
that can't continue. On 2026-11-29 the owner made it concrete: every session
should be running compaction, it should not depend on a brief, and it should
be the way the coordinate workflow dispatches new sessions. Context-size
handovers have already stopped on every lane under that ruling.

This design settles how that becomes the dispatch path's behaviour: where the
default lives, how a coordinator gets the window and the trim together, what
a dispatch does where no such profile exists, what replaces the handover
lines, what is left of the re-anchor ledger gap, and how this relates to the
open worker continuation design (tsukumogami/shirabe#1785).

Scope: the window that sessions launched by `/coordinate`'s
`dispatch-worker.sh` carry (workers, lane coordinators, successors), the
workspace configuration that backs it, and the text in the coordinate skill
that says when a session hands over. Out of scope: the handoff brief itself,
the mechanics of a dispatched successor or continuation (shirabe#1785), the
supervising sessions above lane coordinators, which aren't launched by
`dispatch-worker.sh`, and any niwa code change.

## Decision Drivers

- **No brief turns it on.** The window reaches every session `/coordinate`
  dispatches from the dispatch path itself; a brief that says nothing about
  context still gets a compacting session.
- **A coordinator keeps its trim.** The coordinator profile's turn-0 savings
  (about 51K down to about 21K tokens) are paid back on every turn of a
  tenure that can last days; the window must not cost them.
- **Every dispatch keeps working.** A workspace configuration change can
  break every dispatch in a fleet at once. A workspace without the profile, a
  niwa without profile support, or a harness that refuses one must still
  launch a session, as `launch_niwa` already does for the coordinator
  default.
- **Evidence over intent.** The window value and the stop rule follow what
  measured cuts did, not what the window was meant to do.
- **Generic layers stay generic.** niwa carries a dispatch-keyed Claude Code
  setting and knows nothing of shirabe; shirabe calls no niwa internals and
  reads no niwa file. The handoff brief design already holds this line.
- **Smallest change that holds.** Prefer configuration and a few lines in
  the dispatch script over new niwa features or new profiles.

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
