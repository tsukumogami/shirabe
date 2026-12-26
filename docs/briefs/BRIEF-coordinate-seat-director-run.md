---
schema: brief/v1
status: Accepted
problem: |
  The merge seat runs on no koto run, so it has no record to compact back
  onto, no takeover path, and an exemption from the role check; and a
  director can't hold lanes it didn't dispatch, land their pull requests,
  or keep a reviewer's plain message.
outcome: |
  The merge seat runs on a director run it returns to after compaction, its
  fallback successor launches as a director from that run, and no
  coordinator dispatch, the seat's included, is accepted without a role.
---

# BRIEF: Coordinate Seat Director Run

## Status

Accepted

## Problem Statement

The merge seat is the workspace's top coordinator. Lane coordinators report
to it, it merges their pull requests on a merge grant no lane holds, it cuts
releases, and it runs a watchdog, a janitor and a relay beside its work. It
does all of this as a plain session. When it compacts, nothing records which
lanes it holds, which holds and pauses are in force, or what waits on a
person. A successor has no run to take over. The role check on coordinator
dispatches carries a standing exemption for the seat's lineage alone.

A director run opened beside the seat's running lanes, to record without
acting, showed the gaps. The run's holdings stayed empty with lanes running,
because a director holds only what it dispatched. There's no path for a
director to land a lane's pull request. A reviewer's message that decided
nothing left no trace in the record. After an hour and a half, the record
couldn't say what had happened in the seat's lanes.

## User Outcome

The merge seat runs on a coordinate run with the director role in its
record. It returns to that run after a compaction. At the fallback its
successor launches as a director, starts from that run and reports as a
director. The exemption for its lineage is gone, so no coordinator dispatch,
the seat's included, is accepted without a role.

## User Journeys

- The seat compacts in the middle of a working day. It comes back to a
  record that names the lanes it holds, the holds and pauses in force, the
  merges it made and what waits on a person.
- A lane reports a pull request ready. The seat lands it through its run,
  where a pause or a hold stops the merge, and the record shows the merge.
- The seat's run stops ticking while lane work is ready. The seat still
  merges by a sanctioned path, and the merge is in the record.
- The seat can't continue. Its successor takes the run over as a director
  and reports as one, and the lanes keep reporting to the new seat.
- A maintainer removes the lineage exemption from the role check, and a
  dispatch with no role is refused for every coordinator.

## Scope Boundary

In: how the seat opens, holds and resumes a director run, and what its
record holds; how a director holds lanes that are already running; whether
a reviewer's plain message needs its own event; who merges lane pull
requests, as a decision for a person; what stays outside the run; how the
seat keeps merging when its run won't tick; what the per-tick directive cost
means for a session that lives for days; which gaps close before the first
director run; and how the exemption is removed.

Out: building any of those gaps; changing the coordinate template, skill or
scripts in this change; granting lanes merge authority; and cleaning up
existing koto sessions.

## Downstream Artifacts

- [DESIGN-coordinate-seat-director-run](../designs/DESIGN-coordinate-seat-director-run.md)
