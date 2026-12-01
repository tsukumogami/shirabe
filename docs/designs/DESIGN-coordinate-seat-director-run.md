---
schema: design/v1
status: Draft
problem: |
  The workspace's merge seat, the one coordinator that merges, runs as a
  plain session on no koto run. It has no record to compact back onto, no
  takeover path to hand off through, and the Milestone 14 role check has to
  exempt its lineage. A record-only director run opened beside running lanes
  showed the gap underneath: a director can hold only lanes it dispatched,
  can't land a lane's pull request, has no event for a reviewer's plain
  message, and after an hour and a half its record couldn't say what had
  happened in its lanes.
---

# DESIGN: Run the Merge Seat on a Koto Run as a Director

## Status

Draft

## Context and Problem Statement

The director-manager-split roadmap, Milestone 15, sets the outcome: "The
merge seat runs on koto with the director role in its record, which is what
it returns to after a compaction; when it is succeeded, at the fallback, its
successor launches as a director, starts from that run and reports as a
director; and the exemption Milestone 14 made for the seat's lineage is gone,
so no coordinator dispatch in the workspace, the seat's included, is accepted
without a role." Under Left open it names three questions for a design: how
the seat runs on koto; who merges lane worker pull requests under a director,
a director land path or merge grants for lanes; and how the seat keeps
merging while its run won't tick. tsukumogami/shirabe#2139 tracks this design.

The merge seat is the workspace's top coordinator. Lane coordinators report
to it, it merges their pull requests on a merge grant the workspace gives it
and no lane holds, it cuts releases, and it runs a set of scripts beside its
conversation: a watchdog, a janitor, a relay to sessions on other machines,
and a cap it moves by hand when lanes need more workers. None of that sits on
a koto run. The coordinate skill's compaction path returns a session to its
run through a compaction note kept in that run and the re-anchor hook
(`docs/designs/DESIGN-compaction-default-dispatch.md`); a session with no run
has nothing to return to, so compaction stays switched off for the seat until
this lands. Its succession is a hand-written brief rather than the takeover
path every other coordinator uses.

The coordinate skill already has a director role. `--role director` is
recorded once in the Run `role` row and carried through every continuation
(`docs/designs/DESIGN-coordinator-named-roles.md`); the Roles section of
`skills/coordinate/SKILL.md` says what a director owes: dispatch and brief
managers, be their reviewer, read their finished work, read for alignment
across lanes, decide which lanes advance and be the owner funnel. The
alignment review (`docs/designs/DESIGN-director-alignment-review.md`) gives
it the `alignment` entry, the copied `align-` hold and `alignment-read.sh`.

A record-only director run, opened with `--discipline <name> --role
director` beside lane coordinators that were already running, tested what
those pieces do for a seat. Its findings are on #2139 and are the measured
inputs of this design:

- Its `coord/pick.json` read `holdings: []` while five lane coordinators ran
  and reported to the session that opened it. A director's holdings come only
  from its own dispatches (#2330), so the align hold and the cap had nothing
  to act on.
- `alignment-call.sh` takes an align hold's receiver from the director's own
  Holdings rows, so it couldn't hold a lane's pull request. A merged event
  exists only for a pull request the run handed over (#1799), and an
  alignment read spans one roadmap (#1801).
- The cap counted 5 managers against 15 worker slots across the lanes
  (#1800).
- A plain informational message from the run's reviewer, entered as
  `decision`, went `wait` to `decision_apply` to `pick` to `wait`.
  `decision_apply`'s `none` writes nothing, and afterwards no entry, Standing
  row or context key held the message's text. Entered as `report`, it was
  refused at `take_report` because its topic isn't a holding.
- Each reviewer tick took three `koto next` calls that re-showed about 25 KB
  of directive (`decision_apply` 1,250 B, `pick` 10,623 B, `wait` 13,096 B),
  identical on all eight ticks. Context grew by +19,865 tokens on the first
  tick (one-off lane reads included), then by a mean of +3,301 over ticks 2
  to 4 and +3,143 over three watchdog ticks. That run filtered each directive
  to its state and byte count; reading the full text would add about 6-7K
  tokens a tick (inferred, not measured). Context stood at 187K after 1.5
  hours. Record writes took about 16 s each (#2332).
- After 1.5 hours the record held one Standing answer row. Over the same
  stretch five pull requests the run was watching merged and two issues
  closed, and none of that reached the record.

That last finding is the main gap. A director that watches lanes it didn't
dispatch ends up with a record that can't answer "what happened in my lanes
this hour", and a seat that compacts back onto that record would come back
knowing less than it knew before the cut.

The question for this design: how the seat opens, holds and resumes a
director run; what its record holds; who merges lane pull requests under it;
what stays outside the run; how it keeps merging when the run won't tick; how
a compacted seat and a fallback successor return to the run; and which of
the open gaps must close before the seat's first director run.

Out of scope: implementing any precondition, changing the coordinate
template, skill or scripts in this change, granting lanes merge authority
(an authority decision, not a build), moving lane caps through the director
on an authority the workspace manager grants, and the watchdog and keep-alive
scripts themselves.

## Decision Drivers

- **The record answers for the lanes.** After a cut, the seat's record has to
  say what it holds, what merged, what it called and what waits on a person.
  A record that holds only the seat's own dispatches fails the main gap.
- **Never two coordinators for one lane.** Taking a running lane must not
  start a second lane coordinator or fence the running one.
- **Merging never stalls.** The seat is the only session that merges. A run
  that won't tick can't be allowed to stop every merge in the workspace, and
  a merge made around the run has to reach the record later.
- **One holder of merge authority unless a person decides otherwise.** Who
  merges lane pull requests is a workspace authority decision; the design
  records a lean, not a grant.
- **Template edges, not opinion.** Where the question is whether an event is
  needed, the answer comes from what each edge out of `wait` writes.
- **A session that lives for days.** Per-tick context growth compounds over
  days, so every recurring cost is stated with its measured figure, and an
  unmeasured one is named as such.
- **Each lane's record is the lane's.** The director changes its own record;
  a lane's record changes only by the lane's own writes.
- **Public text.** No host, session, seat instance or lane coordinator is
  named; the merge seat is a role.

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
