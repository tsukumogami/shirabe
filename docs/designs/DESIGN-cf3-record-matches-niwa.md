---
schema: design/v1
status: Draft
problem: |
  The coordinate skill's scripts decide a manager's active count, the worker
  paired with each holding and each holding's branch and pull request from the
  record alone. The worker join goes through a topic cut to 40 characters, copied
  in three scripts, and the cap count never reads niwa, so a worker removed with
  niwa keeps its slot and two long, alike topics match each other's workers.
  Branch and pull request are written only when a report links a pull request
  and nothing refreshes them in the loop.
upstream: docs/prds/PRD-cf3-record-matches-niwa.md
---

# DESIGN: The coordinator's record matches niwa and GitHub

## Status

Draft

## Context and Problem Statement

A `/coordinate` manager keeps a record in its koto session. Each unit it hands
out has a holding: a row in `record/holdings` with the unit, the worker's topic,
the return path (`message` or a request leg), the repository, the branch, the
verified head, the dispatch status and the pull request. Three questions are
answered from that row on every loop, all inside
`skills/coordinate/scripts/`, and none of them touches a template state.

**How many workers are active.** `pick-facts.sh` (at the `pick_facts` state,
reached once per loop) and `deferral-check.sh` (the check before a dispatch)
both call `lib_parked` in `state-common.sh`. It marks each row parked, merged or
stopped, and every row that is none of the three counts against the cap.
"Stopped" comes from `dc_topic_stopped` in `dispatch-common.sh`, which needs a
finished Claude job under `~/.claude/jobs` whose name matches the topic. A
worker removed with niwa leaves no job, so it is never stopped, and nothing in
the cap path reads niwa at all. That's the stall in shirabe#2664: about seven
and a half hours at the cap with no live worker behind the slot.

**Which worker is a holding's.** Every join goes from the topic to niwa's
dispatch name: lowercased, folded to `[a-z0-9_]`, cut to 40 characters, then
`-` and an 8-hex token. `dc_niwa_slug` and `dc_session_matches` do it in
`dispatch-common.sh`, `rd_slug` copies it in `reconcile-deps.sh`, and
`teardown-handoff.sh` builds its own instance regex from the slug. Topics can be
64 characters, so two that share their first 40 reduce to the same slug and each
matches the other's worker. `dc_find_session` returns whichever row niwa lists
first and says nothing about a second. About a dozen callers sit on this join:
the cap count, the dispatch check, the reconcile report's host and teardown
kinds, the handover classifier, the teardown refusals, the merged-and-finished
set at handover, the dispatch-failed retire, the rebrief worker-gone check and
the teardown inventory. The only moment the manager knows the worker's exact
identity is the confirm step in `dispatch-worker.sh`, and today it keeps the
harness id and dispatch id only in a leg key, and keeps nothing for a
message-path holding.

**What branch and pull request a holding has.** `holding-link.sh` is the only
writer of those two cells, at `report_link`, once a report names a pull request.
`lib_parked` reads each linked pull request's state with one `gh pr view` per
row, but nothing rewrites the cells during the loop. A pull request a worker
opened before reporting, or one it closed and replaced, doesn't reach the
progress table until a later report links it. A failed `gh pr view` today makes
`pick-facts.sh` exit with "a holding's pull request read failed".

The PRD this design answers asks for the following, restated here so the design
stands on its own:

- Keep, for every confirmed dispatch on either return path, the worker's niwa
  `dispatch_id`, instance name, session name, Claude session id and the
  workspace root it was dispatched from, and replace all five on a re-dispatch
  or rebind (PRD R1).
- Pair a holding with a niwa listing row when the row's `dispatch_id`, top level
  or in its `authority` record, or its instance name equals the kept one; with a
  Claude job by kept session name or Claude session id; and with a report by the
  sender's session name. Topics must never pair two holdings with one worker
  (R2).
- For a holding with no kept identity, match by the reduced topic plus `-` and an
  8-hex token against a row's session name and the part of its instance name
  after `+`, read from the manager's own workspace root. One match is live and
  its identity is stored; two or more is unknown with reason *ambiguous*; none
  on a good read is gone (R3).
- A worker absent from a good listing of its kept workspace root is gone and
  frees its slot on the same step, with no record write (R4). A listing is good
  only when it exits zero within its deadline and prints a JSON array; anything
  else makes every holding judged from it unknown, with reason
  *listing-failed*, *listing-timeout*, *listing-invalid* or
  *workspace-unreadable*, and an unknown worker keeps its slot (R5). A holding
  still *dispatching* keeps its slot with reason *dispatching* (R6).
- The cap count, the dispatch check, the reconcile report, the handover
  classification, the teardown refusal and the merged-and-finished set all
  decide identity and liveness the same way (R7).
- At every step that reads the cap, read the open pull requests on each
  holding's branch and the linked pull request's state, and carry them into the
  pick facts and so the progress table; leave a merged holding's blank cell, show
  no pull request for a holding with no branch, and show a closed, unreplaced
  linked pull request as closed and still linked (R8).
- Write the holding only on drift, with a record entry naming the unit, field,
  old and new values and the reason: link an open pull request when none is
  linked, replace a closed linked one when exactly one other is open, and write
  only the entry when the linked one merged outside the run. Adopt only a pull
  request in one of the run's repositories, not from a fork, not linked by
  another holding, and with the holding's branch as its head; anything else, or
  more than one candidate, is a conflict shown in the facts and table with no
  entry (R9). A failed GitHub read keeps the stored values marked *stale* and
  changes no cell and no parked or merged standing (R10).
- The progress table names each worker by the session name niwa lists, shows its
  liveness and reason, and lists below it the workers niwa says this manager
  launched that no holding pairs with (R11). Restart and takeover apply the same
  reads before the first dispatch (R12).
- At most one niwa listing per kept workspace root, one open-pull-request
  listing per repository and one pull request read per linked pull request
  missing from those listings, per step, sharing a 20-second budget where each
  read's deadline is the smaller of 10 seconds and what's left (R13); delivered in
  scripts with no coordinate workflow state added, removed or re-routed (R14);
  and testable with the existing stand-ins for niwa, Claude and GitHub (R15).

## Decision Drivers

- **Fail closed.** Only a positive answer frees a slot or clears a cell. A failed,
  slow or malformed read must leave the manager where it was, and say why.
- **One join, everywhere.** The about-a-dozen callers have to agree on the same
  listing, so the identity match and the topic fallback live in one place and
  the three slug copies collapse into it.
- **No template change.** The coordinate templates stay as they are; scripts the
  states already run carry the behaviour (R14).
- **No niwa change.** niwa's `dispatch --detach --json` output and `list --json`
  rows already carry `dispatch_id`, `session_name`, `session_id`,
  `instance_name`, `workspace_root` and the `authority` record. A niwa that
  predates `--json` on dispatch must still work.
- **Record writes stay rare and checked.** Every record write goes through
  `state-holding.sh` and `state-write.sh`, which re-read and check provenance; a
  write on every step would cost a lock and a re-read each loop for nothing.
- **Bounded cost per step.** The loop runs every step, so the added reads must
  stay small (`niwa list --json` is 0.15 to 0.3 seconds; a repository's open pull
  requests about 0.9 seconds) and must never wait past the shared budget.
- **bash 3.2 and macOS.** The scripts run on macOS without GNU `timeout`; any
  deadline has to use the watcher pattern the scripts already have.
- **Testable offline.** `NIWA`, `DC_CLAUDE_CLI`, `DC_CLAUDE_HOME`, `testdata/gh`
  and `testdata/koto` already stand in for the outside world; new reads must go
  through them.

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
