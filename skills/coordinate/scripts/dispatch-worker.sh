#!/usr/bin/env bash
# dispatch-worker.sh -- launch one worker and get its holding onto the record
# first.
#
# A worker that has launched but hasn't opened a pull request exists nowhere
# GitHub can show, so the record is the only place a restart or a successor
# can find it. This script writes the holding BEFORE it launches the worker
# (dispatch status `dispatching`), launches it, then rewrites the row as
# `dispatched` or `dispatch-failed`. A coordinator that dies at any point
# leaves either no worker or a row that names it. The dispatch state's gate,
# holding-recorded.sh, reads that row from the record, never a claim.
#
# The coordinator runs this script itself, in the dispatch state. koto can't:
# `niwa dispatch` clones an instance before it returns, which runs close to
# or past a default action's 30 seconds, and its success launches a session
# no later signal can take back. See references/default-action-conversion.md.
#
# Inputs, read from the session's context (never from arguments):
#
#   coord/dispatch_check.json
#                      the detail dispatch_check sealed (deferral-check.sh):
#                      its `topic` is the topic a new dispatch takes, read
#                      only when its `verdict` is `ok`. Not dispatch_topic,
#                      which only the edge from pick writes, so a redispatch
#                      from failure would find the last unit pick chose there
#                      (shirabe#2756). A detail that is missing, unreadable,
#                      not a passing verdict or names no valid topic exits 2
#                      with nothing written
#   brief_input.json   the brief input (see render-brief.sh); its topic must
#                      equal that sealed topic, or report_topic under
#                      --rebrief and --releg.
#                      Its optional `grant` is what the worker is dispatched
#                      holding: the authorities for the landing steps the
#                      brief hands it (merge-pr, close-issue, cut-release),
#                      none when it hands it none, or `own`, which takes
#                      this coordinator's own grant (below) and is what the
#                      --successor mode sets for the successor it
#                      dispatches; here it is taken only for entry point
#                      coordinate, a lane, since a brief naming this run's
#                      own scope is refused (below). Anything else exits
#                      1 with nothing written. Its optional `continues` is
#                      the topic of the holding this dispatch continues,
#                      stranded, or dispatched on a request leg with its
#                      worker stopped (the handover, step 4a): that row
#                      alone is named in the brief (its branch and last
#                      pushed head, and the open questions its runs left)
#                      and retired once this one is dispatched, and its
#                      leg's request, still open, is abandoned with the
#                      rationale `superseded` before the new leg opens, so a
#                      result its worker promotes later never passes the
#                      wait (shirabe#2681). dispatch_check's detail names it
#                      for a redispatch, and an input that leaves it out
#                      gets it from there; one that names another exits 1.
#                      With neither, the dispatch takes no such row,
#                      whatever else is stranded on the unit. On a new
#                      dispatch, a `continues` that isn't a string, isn't a
#                      valid topic, is this topic, or names no such holding
#                      of the unit exits 1 with nothing written; a resumed
#                      `dispatching` run never refuses it and takes what it
#                      finds
#   the authority read one fresh read of the coordinator's own grant,
#                      `posture-read.sh --no-seal --detail`, made before a
#                      dispatch whose `grant` is a non-empty list or `own`
#                      (when niwa takes --grant) and recorded with
#                      `authority-refresh.sh --from-detail`; a dispatch with
#                      no grant reads nothing. `own` is that read's grant
#                      when its state is bound, and none when the answer is
#                      well formed and not bound or niwa isn't found. Under a
#                      bound read, a list naming an authority the read
#                      doesn't show exits 1 naming it; a read that failed,
#                      timed out (DISPATCH_POSTURE_SECONDS, 15) or was
#                      skipped with niwa present exits 1 naming the read, for
#                      a list and for `own`; either way nothing is written
#                      but the read's record, and nothing is launched. A run
#                      that only finishes a dispatch cut after its launch
#                      (step 7) passes no authority on: it says the refusal
#                      and finishes
#   the record's Run   its `coordinator` address (DC_RECORD_STATE --list),
#                      written into the input as reports_to, the address
#                      every brief tells its worker to report to; none
#                      exits 1 with nothing written
#   coord-log.sh       the run's scope, name and host, read only on a new
#   run-facts          dispatch whose entry point is coordinate and on a
#                      --rebrief whose input has role_change. A coordinate
#                      brief naming this run's own scope, as run-facts
#                      reports it, would start this run's successor, which
#                      only --successor dispatches, so it is refused, exit 1
#                      naming --successor, before the lock or any other read:
#                      at roadmap scope its first positional's scope slug
#                      (coord-log.sh slug, as the opener derives it) equals
#                      the one of the roadmap run-facts names; at discipline
#                      scope its entry_args hold `--discipline <name>` and
#                      `--host <owner/repo>`, the run's own, in either order.
#                      Facts that can't be read there exit 2, nothing written
#                      or launched: a run that can't tell whether a brief
#                      starts its successor doesn't launch it as a lane
#   the role           never the record's Run `role` row: the worker path
#                      reads none. The input's `role` is written over
#                      (input_role): manager for a coordinate brief on a new
#                      dispatch, a lane, and nothing for a worker or a
#                      --rebrief or --releg, so the invocation line carries
#                      `--role` only when this script set it.
#                      `held_rerender` and `role_change_by`
#                      are deleted from every input: only this script writes
#                      them (docs/designs/DESIGN-coordinator-named-roles.md,
#                      Decision 2). niwa dispatch is passed no --role of its
#                      own: the role travels in the prompt's invocation
#   role_change        --rebrief of a held coordinate lane only: the new role,
#                      manager or director, rendered as `--role <new>
#                      --role-change-by <the record's coordinator address>
#                      --role-change-source dispatcher` (PRD R5). Refused,
#                      exit 1 with nothing written, on a new dispatch, a
#                      successor, --releg, a worker holding, or any other
#                      value, or on a --rebrief of a brief naming this
#                      run's own scope
#   --session          the coordinator run itself, written into the input as
#                      dispatcher_session, over any value the input gave: the
#                      run a leg names as its requester, and the run a
#                      message-path worker records as its dispatcher
#                      (render-brief.sh), so a re-brief names the run that
#                      rendered it
#   report_topic       --rebrief: the worker whose report needs a fix;
#                      --releg: the worker whose leg was spent
#   coord/pick.json    the units pick_facts listed; the brief input's unit
#                      must be a form pick reads as covering one of them
#                      (dispatch-common.sh dc_unit_forms: a feature's tag or
#                      `<tag>: <title>`, an issue's `#<n>` or
#                      `<host>#<n>`), else exit 1 at step 3, before anything
#                      is written, naming the forms that would match. Read
#                      only for a new dispatch: a resumed one's holding
#                      already records its unit, and --rebrief writes no
#                      holding. A unit pick marked paused (its `paused`
#                      set, or `paused_all` set) exits 10 before anything is
#                      written: the dispatch check can't name a new
#                      dispatch's unit, so this is where a unit's pause holds
#                      one (docs/designs/current/DESIGN-coordinate-paused-state.md,
#                      Decision 1); so does a unit pick marked
#                      verdict_owed, a milestone whose verdict is owed
#                      (docs/designs/DESIGN-milestone-verdicts.md). A unit
#                      whose pick entry carries an explicit `"issue": null`
#                      (a roadmap unit that records no issue, which pick
#                      lists as unpaired) exits 1 before anything is
#                      written, printing `unit <TAG> has no issue; run
#                      roadmap-issues.sh ensure <roadmap>`, the roadmap the
#                      run's ROADMAP variable names (coord-log.sh vars);
#                      a unit with no `issue` key (a discipline or
#                      assigned unit) or one pick didn't list passes. The
#                      brief names no milestone issue: any `issue` field
#                      the brief input carries is dropped before the brief
#                      is rendered
#                      (docs/designs/DESIGN-milestone-issue-placement.md,
#                      Decision 3)
#
# The run, in order, under a per-topic lock:
#
#   1. Read the topic's holding. `dispatched`: print already-dispatched, exit
#      0, first finishing what a cut run owed when its marker is still owed
#      (step 7). When that visit was a redispatch, stderr and an entry in
#      the record say that nobody was launched, and `dispatched: paused` is
#      the answer that says so. `dispatch-failed` or `stranded`: exit 3 (such
#      a topic is re-dispatched under a new topic, which dispatch_check
#      gives a redispatch from failure). So does a `dispatched` holding on a
#      leg whose worker stopped, when the check that passed it was made
#      before dispatch_check gave new topics.
#      `dispatching`: an earlier run
#      stopped partway. When `niwa list --json` shows the topic's session, go
#      to step 7 and confirm, with the ids niwa printed taken from the cut
#      run's owed marker when it got as far as writing one. When it shows none,
#      the leg decides: bound or
#      resolved, a worker started, so the row is settled as dispatched with no
#      launch, under the session name that marker holds (already-dispatched
#      when it holds none); open and unbound, or a holding on the message
#      path, re-check and re-render the brief (steps 3 and 4, reusing the
#      recorded return path, so no second leg) and launch at step 6;
#      unreadable, exit 6 with what to check by hand. When it shows an
#      instance with no session recorded, or one half-made or half-removed, a
#      bound or resolved leg settles the row the same way, and anything else
#      exits 6 with no launch:
#      niwa lists a create whose lock it can't check as half-made, and a live
#      worker's instance as half-removed while a removal backs out. This
#      applies within the dispatch of the same topic in the same run; once
#      dispatch_check has seen the row, it refuses the
#      topic as duplicate-topic, and a later run's reconcile settles the row
#      instead (reconcile-settle.sh).
#   2. Refuse a topic a live session already uses (exit 5): koto session names
#      are machine-wide, so a second worker on one topic would collide.
#   3. Check the brief input (render-brief.sh), the entry point's target
#      requirement included. A refusal exits 1 with nothing written
#      anywhere; a target visibility that can't be read exits 2, also with
#      nothing written. On a resumed `dispatching` run the row and leg
#      already exist, so a refusal here (a target whose visibility changed
#      since) leaves them for the next run or reconcile. The brief itself is written after step 4, so
#      it shows the same invocation, --koto-leg included, as the prompt.
#   4. Open the leg, when references/entry-points.tsv gives the entry point
#      one: a one-leg koto request whose leg is the skill's own leg name,
#      admitting its templates and pinning the listed inputs. The return path
#      is `<request-id>:<leg>`, and `--koto-leg=<request-id>:<leg>` joins the
#      worker's invocation. Otherwise the return path is `message`.
#   4a. The handover, when `continues` names a holding still `dispatched` on
#      a leg (shirabe#3259). Before anything is written it's checked that no
#      other holding of the unit may have a worker (unit_held, for every
#      redispatch), that koto here has the leg and it holds no success that
#      `wait` hasn't taken in, that no other live holding is on its request,
#      that GitHub can show the unit's pull request and it isn't merged, that
#      the old worker's session on this machine has finished (a holding that
#      pairs with no session here may run on another machine, so it doesn't
#      count), that every koto session here can be read, and that each open
#      question the old worker's koto runs left can move here: one that waits
#      on a person can't, since the answer would go to the stopped session.
#      For an entry point other than /work-on and /coordinate it's checked too
#      that no live run and no open question of the old worker stands, whatever
#      its name, since any of them could be one the new worker's skills open
#      again (hand_names). Otherwise exit 10. Just before the new leg opens, the
#      questions are carried to this run (teardown-questions.sh), the old request is abandoned as superseded
#      and the old row is stranded. The questions are read twice, and koto may
#      be slow: once 50 seconds and a quarter of the launch's limit are gone
#      (170 with the default), nobody is launched, exit 10, and running it
#      again is safe. What was spent past 50 seconds comes off the launch's
#      limit, so that all of it fits in the ten minutes a shell may allow.
#      The old koto runs' names are kept in
#      coord/handover/<topic>.json, so that when the new worker is replaced
#      too, a question or a person's answer from an earlier one is still
#      found. A run cut in between is run again: each step finds what is done. The old koto runs, branch and instance stay
#      as they are, and the brief names the branch, the last pushed head, the
#      run, the questions, and each one a person answered that no run used.
#   5. Write ahead: the holding row with dispatch status `dispatching`, branch
#      empty (not yet known) and the pull request cell empty, the record's
#      "none yet". A run that stops between steps 4 and 5, this write failing
#      or refused included, releases the leg it opened: the request is
#      abandoned, its leg key marked `spent`, and stderr names both, so a
#      re-run of the topic starts with no leg left open (shirabe#1756). Once
#      the row is written, the topic's earlier leg keys still reading `open`
#      whose request is no longer open are marked `replaced` (shirabe#1759).
#   6. Launch: `niwa dispatch "<prompt>" --name <topic> --detach` from the
#      workspace root, under a deadline (DISPATCH_DEADLINE_SECS, default 480).
#      For an entry point whose opener takes it (scope, deliver, execute,
#      work-on), the invocation ends `--fleet=<id>`, beside any
#      `--koto-leg=`: this coordinator session's fleet_id
#      (scripts/fleet-id.sh get), minted first when it has none. An id that
#      can't be read or minted is exit 2 before the row is written. With
#      held pull requests on, a scope or deliver invocation then ends
#      `--issue=<owner/repo#n>` when coord/held.json records a held pull
#      request for the unit's issue, so the worker continues in it rather
#      than opening its own (work-on names the issue as its argument). The id
#      goes on the prompt's invocation only; the brief and the row don't
#      carry it, and nothing sends it to GitHub. The launch adds
#      `--brief <brief> --skill shirabe:<entry point>` when the installed
#      niwa lists both flags in `niwa dispatch --help`. When it lists
#      `--grant`, the worker's grant goes on as one `--grant <authority>` per
#      authority, and none at all for a worker granted nothing; when it
#      doesn't, no grant goes on and the brief says the worker holds no named
#      authority (the grant is settled before the brief renders, so the brief
#      names exactly what the launch asks for). A successor's `own` grant
#      (resolve_reasons) also carries, as one `--grant-reason
#      <authority>=<reason>` argument each, the reasons the fresh authority
#      read shows came from this coordinator's own dispatch flag
#      (`reason_source: dispatch`), only for an authority also on `--grant`
#      and only when the help lists --grant-reason; a role's reason is never
#      passed, since the successor reads it live from the role. When the
#      help lacks the flag, stderr says so and the brief says the successor
#      holds no reason for its direct grants. When it lists `--parent-from`
#      and this script runs inside a niwa instance (the first directory at or
#      above the current one holding .niwa/instance.json), `--parent-from
#      <that instance root>` goes on too, so the worker's record names this
#      coordinator's dispatch as its parent. niwa refuses a grant wider than
#      its dispatcher's; that refusal is the one this script reports as such
#      (exit 11), and nothing retries it with another grant. The input's
#      `launch` field (render-brief.sh holds each value to a fixed set, and a
#      profile to niwa's profile-name grammar) adds `--model <model>`,
#      `--permission-mode <mode>` and
#      `--accept-session-messages` (or `--accept-session-messages=false`), each
#      only when the help lists that flag; one it doesn't is left off with a
#      stderr line naming it. Every launch, a worker's or a coordinator's,
#      asks for `--purpose <purpose>`: the input's `launch.purpose`
#      (`delivery` or `evaluation`), else `delivery`. It too goes on only
#      when the help lists it, and is otherwise left off with one stderr line
#      naming it. With no `launch` the launch is otherwise as it was.
#      `--profile <name>` goes on when the help lists it: the input's
#      `launch.profile`, else `coordinator` for an entry point of coordinate
#      and nothing for any other worker. A coordinator's prompt starts with
#      its invocation on a line of its own, then `<authority> Work in
#      <owner/repo>. Stop at: <last checkpoint> Read <brief> for your
#      complete task brief, then do it.`, since under that profile the
#      leading slash command is the only way its skill loads. Any other
#      worker's prompt is `<authority> Run `<invocation>` in <owner/repo>,
#      and stop at: <last checkpoint> Read <brief> ...`, as before. When
#      niwa refuses the defaulted `coordinator` as a profile the workspace
#      doesn't declare, or one its agent can't take (it refuses before
#      provisioning anything), the launch runs once more without it; a
#      profile the input named is never dropped that way: niwa refusing it,
#      as one the workspace doesn't define, is a failed launch here (exit 4).
#   7. Confirm: on success, rewrite the row `dispatched` and print the session
#      name niwa reported, which the coordinator uses to message the worker
#      and never records. A rework Work row on the unit (a milestone a
#      confirmed changes-needed verdict or reopen sent back, whose text the brief
#      quoted) is removed then, with state-stored-set.sh --done --kind rework;
#      a failed removal is reported on stderr and the dispatch still
#      succeeds. On a failure or the deadline, look for the topic's
#      session in `niwa list --json` before concluding anything: found means
#      it launched (confirm it); not found means it didn't, unless its leg was
#      bound or resolved, which settles the row as in step 1 (rewrite the row
#      `dispatch-failed`, abandon the request, exit 4); a listing that can't be
#      read leaves `dispatching` and exits 6 for the next run or reconcile.
#      An instance listed as `half-made` or `half-removed` holds no worker, so
#      it is a failed launch too, and the message names each one left behind;
#      nothing here removes it. One listed as `being-made` may still get its
#      worker, so it leaves `dispatching` and exits 6. So does one listed after
#      a failed or stopped launch with no session recorded: whether its worker
#      started is unknown. A launch the deadline stopped is reported as that,
#      naming DISPATCH_DEADLINE_SECS.
#      A confirmed launch writes the worker's identity into its leg key
#      before the run exits (keep_identity, shirabe#2678): `harness_id`, the
#      id niwa's `Dispatched session` line names, and `dispatch_id`, niwa's
#      dispatch id from its listing row (read once for this when the confirm
#      came from niwa's output), each kept only when it matches its pattern. Output with no `Dispatched session` line
#      is reported on stderr and the key keeps no harness id. A re-leg, a
#      re-brief and a sent execution move the same worker, so rebind copies
#      both ids to the new key (carry_identity); a new worker's dispatch
#      writes its own. Neither id goes into the brief or the holding row.
#      When `niwa dispatch --help` lists --json, the launch passes it and
#      takes the session name and both ids from niwa's niwa.dispatch/v1
#      document, and the document's dispatch id, session name, instance
#      name, session id and workspace root are kept beside the holding
#      (state-holding.sh --identity), where worker-join.sh pairs the holding
#      with niwa's listing by them. A niwa without --json gives the same
#      values another way, on either return path: the session id from the
#      `Dispatched session` line, the session name from the `session name:`
#      line, and the dispatch id and instance name from the one listing row
#      whose session name is exactly that one; a value it can't find is left
#      out, never kept empty. A handover's re-leg replaces the kept identity
#      whole with the successor's (handover_identity).
#      A confirmed launch also sends one `dispatched` event through
#      scripts/emit-event.sh (docs/designs/DESIGN-fleet-cost-emit.md), run as
#      a child whose output and status are ignored: the leg's request and
#      leg, the time this run opened it (none on a resumed run, unless it
#      finishes an owed marker), the topic, the scope slug the session name
#      carries, this session, the roadmap pick_facts names (a new dispatch,
#      or the one an owed marker kept), the Unit's milestone tag, the
#      holding's entry point, repository and mode, the agent session id
#      niwa's `Dispatched session` line names, and the dispatch_id of the
#      listing row when the confirm came from the listing. A field the run
#      doesn't have is left out. Nothing that launches no worker (already
#      dispatched, --rebrief, --releg, --releg-imported, a sent execution)
#      sends it, except a run that finishes what a cut run left, which sends
#      the event the cut run owed: one on a `dispatched` holding with an owed
#      marker, or one on a `dispatching` holding whose session niwa lists or
#      whose leg shows a start, with or without a marker.
#      Before the row reads `dispatched`, what comes after it (the ids niwa
#      printed, the time the leg was opened, the roadmap) is kept in context
#      key coord/dispatch_owed/<topic>.json (owed_keep), and marked done at the
#      end. A run cut in between and started again finds the row `dispatched`
#      and the marker still owed: it does those steps from the marker, launches
#      nothing and prints `already-dispatched`.
#
# A holding's worker is found in niwa's listing as worker-join.sh pairs it
# (find_worker): by its kept identity, or before one is kept by its topic's
# slug as niwa cuts it at 40 characters, with the rows every other holding's
# identity pairs with left out. So a sibling whose topic shares its first 40
# characters neither blocks a launch nor is taken for this topic's worker,
# and two rows that still pair with the topic are ambiguous: a new dispatch
# refuses beside them (exit 5) and a settle stays `dispatching` (exit 6). A
# successor's session is matched by its whole name, never by prefix (see
# dc_session_matches). The name comes from the document --json prints, the
# `session name:` line of niwa's output, or the listing row's session_name.
#
# --rebrief re-renders a held worker's brief after a report that needs a fix.
# It reads report_topic, takes the repository, entry point and flags from that
# topic's holding row rather than from the brief input or the report, writes
# the brief over the old one, and launches nothing. A leg carries one result,
# which the report just used. A leg-bound /work-on worker is re-legged
# (shirabe#2675): its spent request is abandoned and /work-on gets a new leg,
# as --releg replaces one. Its input gets `fix_round: true`, so the brief,
# rendered with the new --koto-leg, tells a worker whose run already reached
# `done` to take a fix round bound to that leg (work-on's fix-round.sh
# --koto-leg), which keeps the verdicts the run was given. The holding's
# return path names the new leg, its `dispatched` date, which records when
# the worker was last briefed, is updated, and the spent leg's key is marked
# `replaced`. The fixed result comes back through the new leg, so wait_leg
# reads it and the land step reads the round from the session bound to it.
# The new request names the worker's run as `owner_run` in its own inputs
# (the session koto bound to the spent leg), and fix-round.sh refuses a round
# of any other run onto it (shirabe#2731).
# It prints brief=, leg= and, when the listing finds the worker, session=.
# A re-brief whose input has `report_only: true` asks for a report and no
# change (name the pull request, send the ready report again after a pause),
# so a /work-on worker isn't re-legged for it: it moves to the message path
# as below. The field is true or absent; anything else is refused (exit 1).
# A later re-brief of that worker for a fix re-legs it, from the leg the
# report-only one moved it off (dispatch-common.sh dc_rebriefed_leg).
# Any other leg-bound worker has no way to bind a new leg after its run
# ends, so it moves to the message path (its spent request is abandoned) and
# its `dispatched` date is updated; the leg's key keeps the session bound to
# it, stamped `rebriefed`, so the land step still reads the round the worker
# records there (stamp_rebriefed). A worker already on the message path stays
# there, its stamp moved to the new date with the holding's
# (restamp_rebriefed), unless it is that /work-on one. The script then prints brief= alone. The coordinator then
# sends the worker a message pointing at the brief. A held coordinate lane's re-brief
# carries no --role, since it isn't a new dispatch: the lane continues the
# role its record holds, so a plain re-brief never undoes a change. Its
# opener line tells it to write the invocation's tokens into a fresh args
# file first, and only an input's role_change puts a role, with the change
# flags, on its invocation line.
#
# A waiting unit is the exception (rebrief_waiting). When the holding's leg
# holds the worker's promoted result and its payload's `question` names one
# question or several (a run stopped at its waiting terminal), --rebrief
# reads each with koto decisions history. All still open: exit 9, nothing
# written, since the unit waits on them and is neither re-briefed nor redone.
# Any closed: the unit's entry point is run again under a new leg, as --releg
# replaces one: the request is opened, the brief is rendered with the new
# --koto-leg and `answered_question` naming the closed questions
# (render-brief.sh puts them in the Goal), and the holding's return path and
# date are rewritten, so the worker's next invocation continues its waiting
# run with the answer. It prints brief=, leg= and, when the listing finds the worker,
# session=. The input's own `answered_question` is never used: this script
# deletes it from every input and writes it only here, from koto.
#
# send_execution. A topic held `dispatched` at phase `scoping-ahead`, reached
# from a pick whose choice is send_execution for that topic (the latest
# `pick` evidence in the session log), is sent its execution rather than
# reported already dispatched (shirabe#553). The brief input is the
# execution's: its phase must read `executing` and its entry point must
# differ from the holding's, else exit 1 with nothing written. The brief is
# rendered from it; a new leg is opened when the execution's entry point
# takes one (the scoping leg is spent, and any request still open under the
# topic's coordinator is abandoned first), else the return path is
# `message`; and the holding is rewritten with the new entry point, mode,
# phase `executing`, return path and today's date, its unit, repository,
# branch and pull request kept. Nothing is launched: the coordinator messages
# the worker's existing session the brief, whose name is printed when the
# listing finds it. The record step then confirms the phase moved.
#
# --releg replaces a leg spent before its worker reported (shirabe#506): one
# cancelled, refused at the entry point's preflight, abandoned, or missing,
# with no promoted result on it. The holding must be `dispatched` on a leg.
# A holding that links a pull request is re-legged only when its leg was
# resolved with a result its worker's session did not promote, or abandoned
# (koto's refused init, a retired batch's cancellation; shirabe#2759), and
# its worker reads live in niwa's listing (worker-join.sh wj_liveness); its
# Pull request cell is kept. A worker gone, unread or ambiguous, or any other
# leg state, is exit 9 with nothing written for it. Its entry point, repository and flags come from the
# holding; the brief input supplies the rest of the brief, as for --rebrief.
# Every request still open under the topic's coordinator is abandoned, a new
# one-leg request is opened, the brief is rendered with the new
# --koto-leg, and the holding's return path and date are rewritten. The
# worker is not retired and nothing is launched: the coordinator messages its
# session the brief, to run its entry point again on the new leg. A leg still
# open, or one holding a promoted result (the worker reported), is not spent
# early: exit 9 with nothing written. Three legs are re-legged all the same.
# One holds a promoted result the owner refused at origin_hold, whose leg key
# reads origin_answer refuse (origin-hold.sh settle; shirabe#2682): the result
# stays on koto's record and the unit goes out on a new leg. The other two are
# legs a nested coordinator answers (shirabe#2681): one koto reads
# `bound_superseded`, whose request is abandoned with the rationale
# `superseded` and whose new leg's key holds no identity, and one whose
# promoted result is `outcome: handed_over` naming a valid successor topic and
# harness id, whose new leg's key holds the successor's id and which prints
# `successor=<topic>` before `brief=`. A refused result is re-legged as
# refused, even when it names a successor. A coordinate holding is re-rendered
# as held, so its brief takes no role.
#
# Every leg this script opens is written to the coordinator's own session as
# the key legs/<request>/<leg> (dispatch-common.sh dc_leg_put), state `open`,
# with the worker's topic and the leg's declaration (its templates and pinned
# inputs), on either store (PRD R13). A leg a new one replaces (--releg, an
# execution sent) is marked `replaced`, and a failed launch's leg `spent`. A
# leg opened by a run that exits before any holding names it (a dispatch, a
# --releg or a sent execution whose row write fails) has its request
# abandoned and its key marked `spent` too, whatever the exit code. A plain
# dispatch, once its row names the new return path, marks the topic's earlier
# keys still reading `open` `replaced` when their request is no longer open
# (the one it abandoned, or one an earlier re-dispatch left), as --releg does
# (replace_left_legs; shirabe#1759).
#
# --releg-imported <topic> re-attaches a worker that moved here with the
# coordinator's session (`koto session import`) to a new request on this host,
# whose request store never held the old one (docs/designs/DESIGN-coordinator-
# session-record.md, Decision 7). It reads no brief input and launches
# nothing. The holding must be dispatched on a leg whose key names <topic>,
# with the bound child's session name recorded (wait-target.sh writes it), and
# that session must be on this host, bound to no open leg here, compiled from
# one of the templates the holding's entry point admits, and holding the
# pinned inputs the key declared. The leg's name, its template set and the
# names of its pinned variables are recomputed from the holding's entry
# point, never read from the key. The pinned values do come from the key,
# which recorded them at dispatch: they were taken from the brief's
# positional argument (a topic slug or a PLAN's slug), which no holding cell
# carries. The child's own variables must equal them, and koto's `request
# attach` checks the child against the new request's declaration again. The steps, each idempotent: open the new request and
# write it into the old key as `releg-pending`; attach the child; write the
# new key `open` (from the old request); rewrite the holding's return path;
# mark the old key `relegged`. A re-run finds whichever step is missing and
# finishes it, so a crash leaves no leg bound to nothing and never two
# bindings. A refusal after the new request opened abandons it and sets the
# old key back to `open`.
#
# --successor dispatches this run's own successor, the coordinator that takes
# the run over (docs/designs/DESIGN-coordinate-successor-role.md). The
# coordinator runs it from the hub, or at discipline scope from rotation_end,
# at any unit state: it reads no pick fact, no coord/pick.json, no
# coord/dispatch_check.json and no brief_input.json, so an owed verdict, a pause, a
# parked decision or an empty scope doesn't stop it. Its
# input is successor_input.json, from the session's context: a brief input
# (render-brief.sh) with its topic, authority, goal, checkpoints, acceptance
# and any of the optional fields, and no role, scope or repository to type.
# The run, in order:
#
#   1. Read the input and the run's facts: the scope, name and host from
#      coord-log.sh run-facts and, at roadmap scope, the ROADMAP variable from
#      coord-log.sh vars. Facts that can't be read, a ROADMAP, discipline name
#      or host that fails its variable's pattern or starts with `-`, an input
#      entry point other than coordinate, an input `entry_args` or `repo` that
#      differs from the derived one token for token, an input `role_change`,
#      a role word in the coordinator's own text, a record with no
#      `coordinator` address, and a record with no Run
#      `role` row (the message names `state-stored-set.sh --session <run>
#      --run role`) each exit 1 with nothing written. The input then gets the
#      derived `entry_args` (`[<ROADMAP>]`, or `["--discipline",
#      <DISCIPLINE>, "--host", <HOST_REPO>]` at discipline scope) and `repo`
#      (HOST_REPO), `role` the record's row, `successor: true`, `grant: own`
#      (resolved as above), `unit` naming the scope, `phase: executing`, an
#      empty run mode, `reports_to` and `dispatcher_session`, over anything
#      it gave.
#      The role word is `managers?` or `directors?` as a whole word in any
#      case (what `grep -iw` calls a word: letters, digits and underscores),
#      so `co-director` is one and `directory` or `task_manager` isn't. The
#      nine fields the coordinator writes are read in this order:
#      `authority`, `goal`, `checkpoints`, `acceptance`, `decisions` (each
#      `decision` and `by`), `read_first`, `out_of_scope`, `standing_rules`
#      and `surfaces` (each `surface` and `coordinator`), and the first
#      string holding one names its field and the string, cut at 80
#      characters. A successor brief names its role only on its invocation
#      line, which this script builds from the record's role row; the topic
#      isn't read.
#   2. Under the run's lock ($BRIEFS/.successor.<run>.lock), settle the Run
#      `successor` row (dc_successor_settle): a `dispatching` row whose
#      session niwa lists is written `dispatched`, and a `dispatched` row
#      whose session a listing that was read doesn't show is written
#      `stranded`, each with its entry. An unlisted `dispatching` row, and
#      any row when the listing can't be read, stays as it is. A settle
#      write the record refuses exits 8 (no open record, or a directed
#      transition) or 2.
#   3. Then the row as settled decides. A `dispatching` or `dispatched` row
#      under another topic is a successor still pending: exit 12, nothing
#      written, printing `a successor is pending: ` and
#      dc_successor_pending_msg's sentence for the row and what the listing
#      showed. A listed row names its session; an unlisted `dispatching` row
#      names the --successor command and the topic that finish it; and when
#      the listing can't be read the sentence says whether the session is
#      live isn't known, so an unread listing never reads as a live
#      successor. The reconcile report's `Successor pending:` line ends in
#      the same sentence. A re-run with the row's own
#      topic resumes that dispatch: a listing that can't be read exits 6 with
#      the row unchanged; a `dispatched` row (confirmed before, or settled
#      just now) prints `session=<name>` and exits 0 with no launch, writing
#      only a new deadline when the run waits and keeps none (an earlier one
#      passed, or an older shirabe dispatched it);
#      an unlisted `dispatching` row is launched again under the same row,
#      with no second `dispatching` write, unless niwa is still making its
#      instance, lists one with no session name, half-made or half-removed, or
#      first lists it at a later read, which exit 6. A `dispatch-failed` or
#      `stranded`
#      row of this topic exits 3 (a new attempt takes a new topic), and one
#      of another topic lets a new topic through. Only a dispatch that would
#      launch gets past this, a new topic or an unlisted `dispatching` row
#      of this one, and it then runs `decision-next.sh --session <run>
#      --owed dispatch`, which seals and writes nothing. When that prints
#      `unrecorded-open`, `unrecorded-answer`, `unrecorded-evidence` or
#      `unrecorded-raise`, a decision arrival the record hasn't taken yet,
#      the mode stops with code 13, naming the rule and the write that
#      records it, with nothing written beyond the settle; any other line
#      (`none`, or a rule from `withdraw` on) lets it go on, so a parked
#      decision, a proposed entry or an owed verdict still doesn't stop a
#      successor. A `decision-next.sh` that exits non-zero exits 2 naming
#      that exit, also with nothing written beyond the settle. A live
#      session using the topic exits 5. The brief input is checked
#      (render-brief.sh --stdout, no --units): a refusal exits 1 with
#      nothing written.
#   4. Write ahead: the Run `successor` row reads `dispatching <topic>
#      <date>`, set by this run (state-stored-set.sh --successor), whose entry
#      names the topic, the brief's path and the role. A refusal of the write
#      exits 8 (no open record, or a directed transition) or 2 (the row as it
#      stands doesn't allow it, named on stderr).
#   5. Render the brief and launch `niwa dispatch` as a worker's step 6 does,
#      with `--skill shirabe:coordinate` and a coordinator's profile and
#      prompt: the invocation on its own line, then `<authority> Work in
#      <owner/repo>. Stop at: <last checkpoint> Read <brief> for your
#      complete task brief, then do it.`
#   6. Confirm as a worker's step 7 does, rewriting the row `dispatched` or
#      `dispatch-failed` (exit 4, or 11 for niwa's never-wider refusal); a
#      listing that can't be read leaves it `dispatching` (exit 6), and so does
#      a session with no name, since a successor is settled by its name. A
#      `dispatched` write the record refuses (10) because a successor took
#      the run over (coord-log.sh fence names it) is a success: the mode
#      prints `session=<name>` and `taken_over=<successor run>` and exits 0.
#      Refused with no fence, it exits 8.
#      The run then waits for its successor to take it over, no longer than
#      the deadline kept in its context (coord/handover_by, dispatch-common.sh
#      dc_handover_arm): written before the launch, so none runs without one
#      (a write that fails exits 2 with the row `dispatch-failed`), again at
#      the confirm, and dropped when the launch fails. One stderr line
#      names the time and the wait-watch.sh --check that says whether a
#      watcher is needed. A run dispatching from a state that closes it
#      (rotation_end, roadmap_close_step) ends instead of waiting and keeps
#      no deadline; its successor takes the ended run over.
#
# No Holdings row, leg or leg key is written for a successor, and no
# dispatched event is sent.
#
# Usage:
#   dispatch-worker.sh --session <koto-session> [--rebrief | --releg]
#   dispatch-worker.sh --session <koto-session> --releg-imported <topic>
#   dispatch-worker.sh --session <koto-session> --successor
#
# Output: `already-dispatched`, or `session=<name>` for a launched worker or
# successor (and `taken_over=<successor run>` after it when the successor's
# confirm met a takeover's fence), or
# `brief=<path>` for --rebrief, or `brief=<path>` and `leg=<request>:<leg>`
# (and `session=<name>` when the listing finds it) for --releg, a sent
# execution, a --rebrief of a leg-bound /work-on worker and a --rebrief of a
# waiting unit whose question was answered, or `leg=<request>:<leg>` and `child=<session>` for
# --releg-imported; reasons on stderr.
#
# Exit codes:
#   0  dispatched, confirmed, already dispatched, re-briefed, a leg
#      replaced (--releg), or an execution sent
#   1  brief refused, a grant the fresh authority read doesn't show or
#      a grant passed on a failed authority read (names the authority or the
#      read), a role_change refused, a coordinate brief on the
#      worker path naming this run's own scope, as coord-log.sh run-facts
#      reports it (the message names --successor, the one route to a
#      successor), a --successor input refused, whose run records no role
#      or whose run's facts can't be read, a --successor input whose coordinator's text names
#      manager or director (names the field), a send_execution brief input that isn't the
#      execution's, a /shirabe:deliver or /shirabe:scope brief for a unit
#      whose scoping landed (pick's follow_up), a new dispatch of a roadmap
#      unit that records no issue (pick's `"issue": null`), or a new dispatch whose
#      `continues` names no holding of its unit a dispatch can continue, or
#      another than dispatch_check's detail names; nothing written.
#      A plain dispatch whose grant is refused exits 0 instead when the
#      topic's holding reads `dispatching` or `dispatched` and it finishes
#      what a cut run owed for a worker that run launched (grant_refused)
#   2  usage, mismatched topic, no workspace root, a failed read or write,
#      or, on the worker path, coord-log.sh run-facts that can't be read
#      (names its exit) where a coordinate brief or a role_change needs it
#   3  the topic already failed or is stranded, or its worker on a leg
#      stopped; dispatch under a new topic, which submitting `dispatched:
#      failed` and then `redispatch` gives
#   4  the launch failed; the row says dispatch-failed. stderr names an
#      instance niwa left half made, and the deadline when it stopped niwa
#   5  a live session already uses the topic, niwa is still making an
#      instance for it (run this again once it's done), or niwa lists
#      something for it that can't be told apart: an instance with no session
#      recorded, or two rows that pair with it. Also an instance listed
#      as half-removed, whose session may still run: use another topic.
#      stderr says which
#   6  the launch outcome is unknown; the row stays dispatching (for a
#      --successor re-run of the row's own topic, niwa list can't be read
#      to settle it, niwa is still making its instance or lists one with no
#      session name, half-made or half-removed, and the row stays as it was).
#      Run this again to settle it; stderr names the instance and says what
#      to check when no re-run can settle the row
#   7  another run holds this topic's lock
#   8  the record refused the write (no open record, or a directed transition
#      in the run log): the run must restart before it writes again
#   9  --releg on a leg that isn't spent early (still open, holding the
#      worker's promoted result, or resolved by hand as a success), on a
#      holding that links a pull request unless its leg is spent and its
#      worker reads live, or for an entry point that takes no leg; a send_execution whose scoping leg a worker is still bound to;
#      a --rebrief of a unit whose leg's result waits on a question koto
#      still reads open; nothing written. --releg-imported refused: the holding isn't
#      dispatched on a leg, its leg key is missing, names another worker or
#      is in no state to re-leg, its request is held on this host, no child
#      is recorded, the child's name fails the grammar, it isn't on this
#      host, it is bound to another leg, its template or pinned inputs differ
#      from the declaration, or koto refused the attach; nothing is left
#      half-done
#   10 a new dispatch of a unit a pause holds, a decision parks or whose
#      milestone verdict is owed, as pick
#      marked it; nothing written (submit `dispatched: paused`). Also a
#      handover that can't be made, or not in time (step 4a): the message
#      starts `nobody was launched` and says what to do, and the record gets
#      the same text as an entry, once for each reason
#   11 niwa refused the launch because the grant asked for is wider than the
#      dispatcher's (every line of its refusal contains `is wider than the
#      dispatcher's grant:`, which is printed); the row says
#      dispatch-failed and the request is abandoned. Report the refusal:
#      don't dispatch the unit again asking for more
#   12 a successor is pending (names its status and topic): the Run
#      successor row reads dispatching or dispatched under another topic;
#      nothing written. stderr is `a successor is pending: ` and
#      dc_successor_pending_msg's sentence
#   13 a decision arrival is unrecorded (names the rule and the write that
#      records it); nothing written
#   14 --successor from rotation_end before the rotation's reasoning is
#      written (state-stored-set.sh --reasoning-file); nothing written. Once
#      it is, the confirmed dispatch submits the run's `reasoning: written`
#      itself and prints `ended=<state>` after `session=`. Without an `ended=`
#      line that step wasn't confirmed, and stderr says so
#
# Environment: KOTO, NIWA (the binaries), DC_RECORD_HOLDING (the record's
# script), DISPATCH_DEADLINE_SECS. bash 3.2; needs jq.
set -uo pipefail

PROG=dispatch-worker
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=dispatch-common.sh
. "$HERE/dispatch-common.sh"
# shellcheck source=worker-join.sh
. "$HERE/worker-join.sh"
# shellcheck source=archive-common.sh
. "$HERE/archive-common.sh"

KOTO="${KOTO:-koto}"
# koto's session store, read for the runs a stopped worker left
# (teardown-pass.sh reads the same setting).
KOTO_SESSIONS="${TEARDOWN_KOTO_SESSIONS:-$HOME/.koto/sessions}"
NIWA="${NIWA:-niwa}"
# 480: a launch, the instance's setup included, takes four to five minutes on
# a busy machine, and one was still in setup when 300 ran out. A stop at 480,
# niwa's rollback (10 s) and the listing read that settles the row (at most
# 60 s; a successor makes two, seconds each on a listing that answers) come to
# 550, which leaves 50 s of the ten minutes a caller's shell may allow for the
# work before the launch: the first listing read, the authority read, the brief
# and the record's writes, seconds in all unless the machine is slow. A shell
# that stops this script first leaves the row dispatching, for a re-run to
# settle.
DEADLINE="${DISPATCH_DEADLINE_SECS:-480}"
# A handover also reads the old worker's questions before its launch, twice,
# and each read of koto can take many seconds where its store is large. Its
# launch starts within HAND_BY seconds or not at all, and gives up what was
# spent past those 50 (hand_in_time), so it keeps 360 of its 480 or more. A
# shorter launch would be stopped in setup, and a longer read cut by the shell.
HAND_FREE=50
HAND_BY=$((HAND_FREE + DEADLINE / 4))
RE_REQ="$DC_RE_REQ"
# The repository's one event helper, found from this script's own directory;
# nothing in the environment names another.
EMIT="$HERE/../../../scripts/emit-event.sh"
# The fleet id's one helper, found the same way.
FLEET_ID_SH="$HERE/../../../scripts/fleet-id.sh"

die() { printf '%s: %s\n' "$PROG" "$2" >&2; exit "$1"; }
usage() { die 2 "usage: $PROG --session <koto-session> [--rebrief | --releg | --releg-imported <topic> | --successor]"; }

SESSION=""
REBRIEF=0
RELEG=0
IMPORTED=""
SUCCESSOR=0
while [ $# -gt 0 ]; do
    case "$1" in
        --session) [ $# -ge 2 ] || usage; SESSION="$2"; shift 2 ;;
        --successor) SUCCESSOR=1; shift ;;
        --rebrief) REBRIEF=1; shift ;;
        --releg) RELEG=1; shift ;;
        --releg-imported) [ $# -ge 2 ] || usage; IMPORTED="$2"; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$SESSION" ] || usage
[ "$REBRIEF$RELEG" != 11 ] || usage
[ -z "$IMPORTED" ] || [ "$REBRIEF$RELEG" = 00 ] || usage
[ "$SUCCESSOR" = 0 ] || { [ "$REBRIEF$RELEG" = 00 ] && [ -z "$IMPORTED" ]; } || usage
command -v jq >/dev/null || die 2 "jq is not on PATH"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/dispatch-worker.XXXXXX") || die 2 "cannot make a scratch directory"
LOCK=""
# The leg open_leg opened that no holding names yet, as <request>:<leg>. A run
# that exits before its row is written releases it (release_unclaimed), under
# the lock still, so no leg is left open with nothing to answer it.
UNCLAIMED=""
cleanup() {
    [ -n "$UNCLAIMED" ] && release_unclaimed
    rm -rf "$WORK"
    [ -n "$LOCK" ] && rm -rf "$LOCK"
}
trap cleanup EXIT

ctx() { "$KOTO" context get "$SESSION" "$1"; }

# --- inputs ------------------------------------------------------------------------

# read_check: what else dispatch_check's detail says of this dispatch
# (deferral-check.sh): CHECK_CHOICE, the choice it was made for;
# CHECK_CONTINUES, the holding a redispatch continues; CHECK_HELD, the
# Dispatch status the row of the topic it was asked for had then, which is the
# old topic's when CHECK_WHY is set; CHECK_WHY, the reason, only when the
# topic is a new one; and CHECK_OLD, 1 for a redispatch's detail written
# before dispatch_check gave new topics, which has no `continues` key.
CHECK_CHOICE="" CHECK_CONTINUES="" CHECK_HELD="" CHECK_WHY="" CHECK_OLD=0
read_check() {
    local got
    got=$(jq -j '
        [(.choice // "" | tostring), (.continues // "" | strings), (.held // "" | strings),
         (.reason // "" | strings | if startswith("clear to dispatch under the new topic ") then . else "" end),
         (if .choice == "redispatch" and (has("continues") | not) then "1" else "0" end), "."] | join("\u001f")' \
        "$WORK/dispatch_check.json" 2>/dev/null) || return 0
    IFS=$'\037' read -r -d '' CHECK_CHOICE CHECK_CONTINUES CHECK_HELD CHECK_WHY CHECK_OLD _ <<<"$got" || :
}

# read_inputs: the brief input, the topic and the address every brief gives.
# --releg-imported renders no brief, so it reads none of them.
read_inputs() {
    INPUT="$WORK/brief_input.json"
    ctx brief_input.json >"$INPUT" || die 2 "cannot read brief_input.json from the session's context"
    jq -e 'type == "object"' "$INPUT" >/dev/null || die 2 "brief_input.json is not a JSON object"

    if [ "$REBRIEF" = 1 ] || [ "$RELEG" = 1 ]; then
        IN_TOPIC=$(jq -r '.topic // "" | strings' "$INPUT")
        TOPIC=$(ctx report_topic) || die 2 "cannot read report_topic from the session's context"
    else
        # The topic dispatch_check passed, never dispatch_topic: the pick edge
        # alone writes that key, so a redispatch reached from failure still
        # holds the last unit pick chose there (shirabe#2756). On a visit from
        # pick the sealed topic is the one pick just wrote, so the one read
        # covers both paths. The input's topic and the sealed one come from one
        # jq, separated by \037 and ended by a `.` field: `!bad` in the second
        # field (never a valid topic) is a detail that isn't JSON, and an
        # empty one, or an empty detail, passed nothing.
        local seal
        ctx coord/dispatch_check.json >"$WORK/dispatch_check.json" 2>/dev/null ||
            die 2 "cannot read coord/dispatch_check.json from the session's context"
        seal=$(jq -nj --rawfile d "$WORK/dispatch_check.json" '
            (if ($d | test("^\\s*$")) then {} else (try ($d | fromjson) catch "!bad") end) as $s
            | [(input | .topic // "" | strings // ""),
               (if $s == "!bad" then $s
                elif ($s | type) == "object" and $s.verdict == "ok" then ($s.topic // "" | strings // "")
                else "" end), "."] | join("\u001f")' "$INPUT" 2>/dev/null) ||
            die 2 "coord/dispatch_check.json is not dispatch_check's JSON detail"
        IFS=$'\037' read -r -d '' IN_TOPIC TOPIC _ <<<"$seal" || :
        [ "$TOPIC" != '!bad' ] || die 2 "coord/dispatch_check.json is not dispatch_check's JSON detail"
        [ -n "$TOPIC" ] || die 2 "coord/dispatch_check.json records no passed topic: dispatch_check did not pass this dispatch"
    fi
    dc_valid_topic "$TOPIC" || die 2 "the topic in context isn't a valid topic: $TOPIC"
    if [ "$REBRIEF" = 0 ] && [ "$RELEG" = 0 ]; then read_check; fi
    [ "$IN_TOPIC" = "$TOPIC" ] || die 2 "brief_input.json names topic [$IN_TOPIC], not [$TOPIC]${CHECK_WHY:+: $CHECK_WHY}"
    if [ -n "$CHECK_CONTINUES" ]; then
        jq -e --arg c "$CHECK_CONTINUES" '(.continues // "") | . == "" or . == $c' "$INPUT" >/dev/null ||
            die 1 "refused: brief_input.json's continues isn't [$CHECK_CONTINUES], the holding dispatch_check passed this redispatch to continue; name that one, or leave continues out"
        jq --arg c "$CHECK_CONTINUES" '.continues = $c' "$INPUT" >"$WORK/in.json" && mv "$WORK/in.json" "$INPUT" || die 2 "jq failed"
    fi

    # The address the brief tells the worker to report to is the record's:
    # its Run section's `coordinator`, the address messages to this
    # coordinator reach (shirabe#610). The koto session name in
    # dispatcher_session is no address. It is written into the input every
    # brief renders from, over any value the input gave; a record that names
    # no address refuses the dispatch.
    bash "$DC_RECORD_STATE" --list --session "$SESSION" >"$WORK/state.json" 2>"$WORK/state.err" ||
        die 2 "cannot read the record's Run section: $(head -1 "$WORK/state.err")"
    ADDRESS=$(jq -r '[(.run // [])[] | select(.key == "coordinator") | .value][0] // empty' "$WORK/state.json") ||
        die 2 "the record's Run section is not state-stored-set.sh's JSON"
    if [ -z "$ADDRESS" ]; then
        printf '%s: refused: the record names no coordinator address for the brief to give the worker; set it with state-stored-set.sh --session %s --run coordinator <address> --by <who>\n' "$PROG" "$SESSION" >&2
        exit 1
    fi
    # The dispatcher a brief names is this run, the one rendering it: a
    # message-path worker records it as its dispatcher, so after a re-brief,
    # or once a carried or imported run has taken over, it names the run that
    # rendered the new brief, whatever an older input said. A new leg's
    # --requested-by is read from the same field, so it names this run too.
    # answered_question, open_questions, answered_questions, fix_round and reasons_unpassed are
    # this script's alone (rebrief_waiting, from koto, a stopped worker's
    # handover, the /work-on re-leg, and resolve_reasons), so an input's own
    # are deleted.
    jq --arg a "$ADDRESS" --arg s "$SESSION" '.reports_to = $a | .dispatcher_session = $s | del(.answered_question, .open_questions, .answered_questions, .fix_round, .reasons_unpassed)' "$INPUT" >"$WORK/in.json" \
        && mv "$WORK/in.json" "$INPUT" || die 2 "jq failed"
    input_role
}

# input_role: the role of the coordinator a brief starts, written into the
# input as `role` over anything it gave, before resolve_grant
# (docs/designs/DESIGN-coordinator-named-roles.md, Decision 2). The render
# fields `held_rerender`, `role_change_by` and `successor` are this script's
# alone (`successor` only --successor's), so they are deleted from every
# input first. The worker path reads no Run `role` row. Then:
#   - an entry point other than coordinate: `role` is deleted, so a worker
#     brief has no role line, and the run's facts aren't read;
#   - coordinate on a new dispatch, naming this run's own scope (own_scope,
#     from coord-log.sh run-facts): refused, exit 1, since it would start
#     this run's successor, which only --successor dispatches;
#   - coordinate naming any other scope, on a new dispatch: a lane, `manager`;
#   - --rebrief and --releg: deleted here and settled again from the holding
#     row's entry point, in the jq that builds the re-render's input.
# The input's `role_change` (a --rebrief of a held coordinate lane only) is
# refused here on a new dispatch, a --releg, a brief naming this run's own
# scope, or with a value other than manager or director; on a worker holding
# the --rebrief refuses it. Each refusal exits 1 before anything is written
# or launched. The facts are read only for a coordinate brief on a new
# dispatch and for a role_change on a --rebrief, and when they can't be read
# there the dispatch exits 2 with nothing written. This runs inside
# read_inputs, so all of it comes before the topic's lock, the holding read,
# the live-session check and pick's unit checks.
input_role() {
    local ep change role
    ep=$(jq -r '.entry_point // "" | strings' "$INPUT") || die 2 "jq failed"
    if jq -e 'has("role_change")' "$INPUT" >/dev/null; then
        change=$(jq -r '.role_change | tojson | .[0:60]' "$INPUT")
        if ! jq -e '.role_change | IN("manager", "director")' "$INPUT" >/dev/null; then
            printf '%s: refused: role_change: manager or director, not %s\n' "$PROG" "$change" >&2
            exit 1
        elif [ "$RELEG" = 1 ]; then
            printf '%s: refused: role_change: %s goes only on a --rebrief of a held coordinate lane, never with --releg, which re-renders a coordinate lane as held\n' "$PROG" "$change" >&2
            exit 1
        elif [ "$REBRIEF" != 1 ]; then
            printf '%s: refused: role_change: %s on a new dispatch, which starts a lane as a manager; a change goes on a --rebrief of the held lane\n' "$PROG" "$change" >&2
            exit 1
        fi
        own_scope
        case "$OWN_SCOPE" in
            roadmap\ *)
                printf "%s: refused: role_change: %s on a brief whose positional names this run's own roadmap, a successor's, and a predecessor isn't above its successor\n" "$PROG" "$change" >&2
                exit 1 ;;
            discipline\ *)
                printf "%s: refused: role_change: %s on a brief whose entry_args name this run's own %s, a successor's, and a predecessor isn't above its successor\n" "$PROG" "$change" "$OWN_SCOPE" >&2
                exit 1 ;;
        esac
    fi
    if [ "$REBRIEF" = 1 ] || [ "$RELEG" = 1 ]; then
        jq 'del(.role, .held_rerender, .role_change_by, .successor)' "$INPUT" >"$WORK/in.json" && mv "$WORK/in.json" "$INPUT" || die 2 "jq failed"
        return 0
    fi
    if [ "$ep" != coordinate ]; then
        role=""
    else
        own_scope
        if [ -n "$OWN_SCOPE" ]; then
            printf "%s: refused: this coordinate brief names this run's own %s, so it would start this run's successor; dispatch a successor with dispatch-worker.sh --session %s --successor and its input in successor_input.json\n" "$PROG" "$OWN_SCOPE" "$SESSION" >&2
            exit 1
        fi
        role=manager
    fi
    jq --arg r "$role" 'del(.role, .held_rerender, .role_change_by, .role_change, .successor) | if $r == "" then . else .role = $r end' "$INPUT" >"$WORK/in.json" \
        && mv "$WORK/in.json" "$INPUT" || die 2 "jq failed"
}

# own_scope: whether the input's entry_args name this run's own scope, as
# coord-log.sh run-facts reports it, never as the session name carries it.
# OWN_SCOPE is `roadmap <the first positional>` when that positional's
# roadmap scope slug (coord-log.sh slug, as the opener derives it) equals the
# one of the roadmap run-facts names, `discipline <name> on <owner/repo>`
# when entry_args hold `--discipline <name>` and `--host <owner/repo>`, the
# run's own, in either order, and empty otherwise. Facts that can't be read,
# or that name no scope this script knows, exit 2 with nothing written.
OWN_SCOPE=""
own_scope() {
    local facts rc scope name host pos slug run_slug
    OWN_SCOPE=""
    facts=$(bash "$DC_COORD_LOG" run-facts --session "$SESSION" 2>"$WORK/facts.err")
    rc=$?
    [ "$rc" = 0 ] || die 2 "this run's facts can't be read (coord-log.sh run-facts exit $rc: $(head -1 "$WORK/facts.err")), so whether this coordinate brief starts this run's successor can't be told; nothing is written or launched"
    scope=$(jq -r '.scope // "" | strings' <<<"$facts") || die 2 "coord-log.sh run-facts printed no JSON"
    name=$(jq -r '.name // "" | strings' <<<"$facts")
    host=$(jq -r '.repo // "" | strings' <<<"$facts")
    [ -n "$name" ] || die 2 "coord-log.sh run-facts names no scope name"
    case "$scope" in
        roadmap)
            pos=$(jq -r '(.entry_args // [])[0] // "" | strings' "$INPUT") || pos=""
            case "$pos" in '' | -*) return 0 ;; esac
            slug=$(basename -- "$pos" .md)
            slug=$(bash "$HERE/coord-log.sh" slug --scope roadmap --name "${slug#ROADMAP-}") || die 2 "cannot derive the scope slug of $pos"
            run_slug=$(bash "$HERE/coord-log.sh" slug --scope roadmap --name "$name") || die 2 "cannot derive the scope slug of this run's roadmap $name"
            [ "$slug" != "$run_slug" ] || OWN_SCOPE="roadmap $pos"
            ;;
        discipline)
            if jq -e --arg d "$name" --arg h "$host" '(.entry_args // []) as $a
                | ($a | type) == "array"
                  and any(range(0; ($a | length) - 1); $a[.] == "--discipline" and $a[. + 1] == $d)
                  and any(range(0; ($a | length) - 1); $a[.] == "--host" and $a[. + 1] == $h)' "$INPUT" >/dev/null 2>&1; then
                OWN_SCOPE="discipline $name on $host"
            fi
            ;;
        *) die 2 "coord-log.sh run-facts names no scope this script knows: [${scope:0:40}]" ;;
    esac
}

# successor_inputs: --successor's input, its scope built from the run's facts
# (the header's step 1). Every refusal exits 1 before anything is written.
# RE_ROADMAP is the template's ROADMAP variable pattern (koto-templates/
# coordinate.md) without its empty alternative; keep the patterns in step.
RE_ROADMAP='^docs/roadmaps/(([^/.][^/]*|\.[^/.][^/]*|\.\.[^/]+)/)*ROADMAP-[A-Za-z0-9._-]+\.md$'
RE_HOST='^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'
# RE_DISCIPLINE and RE_HOST are the template's DISCIPLINE and HOST_REPO
# patterns, DISCIPLINE's without its empty alternative.
RE_DISCIPLINE='^[a-z0-9][a-z0-9-]*$'
successor_refuse() { printf '%s: refused: %s\n' "$PROG" "$1" >&2; exit 1; }
# successor_role_words: the nine fields the coordinator writes, in the
# header's order, name no role; the first string that does is refused (the
# header's step 1). Oniguruma's \b is grep -w's word edge: letters, digits
# and underscores are word characters.
successor_role_words() {
    local hit
    hit=$(jq -r '
        def strs($f; v): (v | strings | [$f, .]), (v | arrays | .[] | strings | [$f, .]);
        def pairs($f; ks): (.[$f] // [] | arrays | .[] | objects | . as $o | ks[] | $o[.] | strings | [$f, .]);
        [ strs("authority"; .authority), strs("goal"; .goal),
          strs("checkpoints"; .checkpoints), strs("acceptance"; .acceptance),
          pairs("decisions"; ["decision", "by"]),
          strs("read_first"; .read_first), strs("out_of_scope"; .out_of_scope),
          strs("standing_rules"; .standing_rules),
          pairs("surfaces"; ["surface", "coordinator"]) ]
        | map(select(.[1] | test("\\b(managers?|directors?)\\b"; "i")))
        | first // empty
        | "\(.[0]): a successor brief names its role only on its invocation line, and this text names manager or director: [\(.[1][0:80])]"' "$INPUT") ||
        die 2 "cannot read successor_input.json's fields"
    [ -z "$hit" ] || successor_refuse "$hit"
}
successor_inputs() {
    local ep facts vars scope name host roadmap args role rc
    INPUT="$WORK/successor_input.json"
    ctx successor_input.json >"$INPUT" || die 2 "cannot read successor_input.json from the session's context"
    jq -e 'type == "object"' "$INPUT" >/dev/null || die 2 "successor_input.json is not a JSON object"
    TOPIC=$(jq -r '.topic // "" | strings' "$INPUT")
    dc_valid_topic "$TOPIC" || die 2 "successor_input.json names no valid topic: [${TOPIC:0:80}]; a topic is $DC_TOPIC_GRAMMAR"
    ep=$(jq -r '.entry_point // "coordinate" | tostring' "$INPUT")
    [ "$ep" = coordinate ] || successor_refuse "entry_point: a successor runs /shirabe:coordinate, not ${ep:0:60}"
    if jq -e 'has("role_change")' "$INPUT" >/dev/null; then
        successor_refuse "role_change: a successor takes the role this run's record holds, and a predecessor isn't above its successor"
    fi
    successor_role_words
    facts=$(bash "$DC_COORD_LOG" run-facts --session "$SESSION" 2>"$WORK/facts.err")
    rc=$?
    [ "$rc" = 0 ] || successor_refuse "this run's facts can't be read (coord-log.sh run-facts exit $rc: $(head -1 "$WORK/facts.err")), so its successor's scope can't be built"
    scope=$(jq -r '.scope // "" | strings' <<<"$facts") || successor_refuse "coord-log.sh run-facts printed no JSON"
    name=$(jq -r '.name // "" | strings' <<<"$facts")
    host=$(jq -r '.repo // "" | strings' <<<"$facts")
    case "$scope" in
        roadmap)
            vars=$(bash "$DC_COORD_LOG" vars --session "$SESSION" 2>"$WORK/facts.err")
            rc=$?
            [ "$rc" = 0 ] || successor_refuse "this run's variables can't be read (coord-log.sh vars exit $rc: $(head -1 "$WORK/facts.err")), so its successor's scope can't be built"
            roadmap=$(jq -r '.ROADMAP // "" | strings' <<<"$vars") || successor_refuse "coord-log.sh vars printed no JSON"
            case "$roadmap" in -*) successor_refuse "ROADMAP: this run's roadmap starts with -: [${roadmap:0:80}]" ;; esac
            [[ $roadmap =~ $RE_ROADMAP ]] || successor_refuse "ROADMAP: this run's roadmap isn't a docs/roadmaps/.../ROADMAP-<name>.md path: [${roadmap:0:80}]"
            ;;
        discipline)
            case "$name" in -*) successor_refuse "DISCIPLINE: this run's discipline starts with -: [${name:0:80}]" ;; esac
            [[ $name =~ $RE_DISCIPLINE ]] || successor_refuse "DISCIPLINE: this run's discipline isn't a name matching $RE_DISCIPLINE: [${name:0:80}]"
            ;;
        *) successor_refuse "coord-log.sh run-facts names no scope this mode knows: [${scope:0:40}]" ;;
    esac
    case "$host" in -*) successor_refuse "repo: this run's host starts with -: [${host:0:80}]" ;; esac
    [[ $host =~ $RE_HOST ]] || successor_refuse "repo: this run's host isn't owner/repo: [${host:0:80}]"
    if [ "$scope" = roadmap ]; then
        args=$(jq -nc --arg r "$roadmap" '[$r]')
    else
        args=$(jq -nc --arg d "$name" --arg h "$host" '["--discipline", $d, "--host", $h]')
    fi
    if jq -e 'has("entry_args")' "$INPUT" >/dev/null && [ "$(jq -c '.entry_args' "$INPUT")" != "$args" ]; then
        successor_refuse "entry_args: the input gives $(jq -r '.entry_args | tojson | .[0:120]' "$INPUT"), and this run's own scope is $args"
    fi
    if jq -e 'has("repo")' "$INPUT" >/dev/null && [ "$(jq -r '.repo | tostring' "$INPUT")" != "$host" ]; then
        successor_refuse "repo: the input gives $(jq -r '.repo | tojson | .[0:80]' "$INPUT"), and this run's host is $host"
    fi
    bash "$DC_RECORD_STATE" --list --session "$SESSION" >"$WORK/state.json" 2>"$WORK/state.err" ||
        die 2 "cannot read the record's Run section: $(head -1 "$WORK/state.err")"
    ADDRESS=$(jq -r '[(.run // [])[] | select(.key == "coordinator") | .value][0] // empty' "$WORK/state.json") ||
        die 2 "the record's Run section is not state-stored-set.sh's JSON"
    [ -n "$ADDRESS" ] || successor_refuse "the record names no coordinator address for the brief to give the successor; set it with state-stored-set.sh --session $SESSION --run coordinator <address> --by <who>"
    role=$(jq -r '[(.run // [])[] | select(.key == "role") | .value][0] // empty | strings' "$WORK/state.json")
    [ -n "$role" ] || successor_refuse "role: a successor takes this run's role, the record's Run role row, and the record has none; set it with state-stored-set.sh --session $SESSION --run role <manager|director> --by <who named it>"
    jq --argjson a "$args" --arg h "$host" --arg r "$role" --arg u "$scope $name" --arg addr "$ADDRESS" --arg s "$SESSION" \
        'del(.held_rerender, .role_change_by, .role_change, .reasons_unpassed) + {entry_point: "coordinate", entry_args: $a, repo: $h,
          run_mode: "", role: $r, successor: true, grant: "own", unit: $u, phase: "executing",
          reports_to: $addr, dispatcher_session: $s}' "$INPUT" >"$WORK/in.json" && mv "$WORK/in.json" "$INPUT" || die 2 "jq failed"
}

# resolve_grant: what the worker is dispatched holding, settled before any
# brief renders. A grant that is a non-empty list or `own` is checked against
# one fresh read of the coordinator's own grant (authority_read), never the
# start read stored in context: niwa changes a running session's grant in
# place, so only a read made now shows what the coordinator can pass on. The
# input's `grant` is replaced by the grant the launch asks for, so the brief's
# authority line names exactly that: none when niwa can't take --grant, in
# which case nothing is read either. So a worker asking for a grant has the
# help read here, before its brief renders; any other dispatch reads it only
# at the launch (launch_flags), as before, and a dispatch with no grant makes
# no niwa call for it. A re-brief, a re-leg and a sent execution resolve the
# grant the same way, from the input, a fresh read and the help as they read
# now. --releg-imported renders no brief, so it skips this.
HELP=""
PROBED=0
GRANT='[]'
GRANT_ARGS=()
PARENT_ARGS=()
# probe_help: read `niwa dispatch --help` into HELP, once per run.
probe_help() {
    [ "$PROBED" = 1 ] && return 0
    HELP=$(dc_with_deadline 30 "$NIWA" dispatch --help 2>/dev/null) || HELP=""
    PROBED=1
}
# authority_read: one read of the coordinator's own grant, its detail in
# $WORK/authority.json, recorded on the run's authority entries
# (authority-refresh.sh --from-detail, which asks niwa nothing more). A side
# record: its failure never changes the dispatch. Prints the read's outcome:
# `bound <grant JSON>`, `answered` (well formed, not bound), `absent` (no
# niwa found) or `failed <why>` (a failed or skipped lookup, a read past its
# bound, or no detail).
authority_read() {
    local d="$WORK/authority.json"
    rm -f "$d"
    dc_with_deadline "${DISPATCH_POSTURE_SECONDS:-15}" dc_tree bash "$HERE/posture-read.sh" \
        --no-seal --detail "$d" </dev/null >/dev/null 2>"$WORK/authority.err"
    bash "$HERE/authority-refresh.sh" --session "$SESSION" --from-detail "$d" </dev/null >/dev/null 2>&1 || :
    jq -r '(.grant_check | objects) // {} | if .lookup == "answered" and .state == "bound" then
            "bound " + ([(.grant // [])[] | strings | select(IN("merge-pr", "close-issue", "cut-release"))] | unique | tojson)
        elif .lookup == "answered" then "answered"
        elif .niwa == "absent" then "absent"
        else "failed " + ((.why // "the read gave no answer") | tostring) end' "$d" 2>/dev/null ||
        echo "failed the read failed or ran past its bound and left no detail"
}

# grant_refused: the fresh read doesn't allow the grant, and the reason is on
# stderr. The run ends here, exit 1, before it takes a lock or writes to the
# holding (authority_read has already recorded the fresh read on the run's
# authority entries), unless this is a plain dispatch (not --successor,
# --rebrief or --releg) and the topic's holding reads `dispatching` or
# `dispatched`: an earlier run may have launched the worker and been cut
# before it finished, and finishing passes no authority on. Such a run goes
# on holding no authority: it makes the briefs directory, takes the topic's
# own lock (its exit releases it) and reads the holding again (under "read
# the holding"). When the cut run's worker is found launched, it finishes
# what that run owed, writing the row, the dispatched event and the rest of
# what after_dispatched or confirm writes, and exits 0; grant_finishes says
# on stderr that the owed work is done and nothing is launched.
# Otherwise it ends, exit 1 (grant_ok), with nothing written to the holding,
# at the first point that would launch a worker, send a scoping worker its
# execution or find nothing owed.
GRANT_REFUSED=0
grant_refused() {
    local row
    if [ "$SUCCESSOR$REBRIEF$RELEG" = 000 ] && row=$(dc_record_read "$SESSION" "$TOPIC"); then
        case "$(jq -r '.dispatch_status // "" | strings' <<<"$row")" in
            dispatching|dispatched) GRANT_REFUSED=1; return 0 ;;
        esac
    fi
    exit 1
}

# resolve_reasons: for `own`, the reasons this coordinator's direct grants
# carry on to its successor, read from the fresh authority read's detail
# ($WORK/authority.json, grant_check.reasons) and nowhere else: never the
# input, a handoff, a prior brief or a worker's output. posture-read.sh keeps
# a reason there only when niwa's check answer gives it `reason_source:
# dispatch` (the coordinator was dispatched with --grant-reason), already
# cleaned, and never one that looks like a credential; a role's reason isn't
# there, since the successor reads it live from the role, so nothing is ever
# passed for it. Each reason is cleaned again here (control and format
# characters dropped, whitespace collapsed, cut at 200 characters) and kept
# only for an authority in the grant the launch passes (`req`), so every
# `--grant-reason` pairs with a `--grant` on the same dispatch, as niwa
# requires. When the help lists --grant-reason, each goes on as one
# `--grant-reason <authority>=<reason>` argument (REASON_ARGS), never through
# a shell string. When it doesn't, none goes on, stderr says so, and the
# input gets `reasons_unpassed: true`, so the brief says the successor holds
# no reason for its direct grants; an input's own is deleted before this, so
# only this function sets it. The cleaning here repeats posture-read.sh's as
# a second guard on what reaches argv; the ANSI strip and the credential test
# live only there. A grant with no dispatch reason passes
# nothing and says nothing: a reason is optional everywhere.
REASON_ARGS=()
resolve_reasons() {
    local a r n kept=0
    REASON_ARGS=()
    n=$(jq -r --argjson g "$req" '(.grant_check.reasons_withheld // []) | arrays | map(strings | select(. as $a | $g | index($a))) | join(", ")' \
        "$WORK/authority.json" 2>/dev/null) || n=""
    [ -n "$n" ] && printf "%s: the reason for %s looks like a credential, so it isn't passed to the successor\n" "$PROG" "$n" >&2
    while IFS=$'\t' read -r a r; do
        [ -n "$a" ] && [ -n "$r" ] && REASON_ARGS+=(--grant-reason "$a=$r") && kept=1
    done <<EOF
$(jq -r --argjson g "$req" '(.grant_check.reasons // {}) | objects | to_entries[]
    | select(.key as $a | $g | index($a)) | select(.value | type == "string")
    | [.key, (.value | gsub("[\\s\u0085\u2028\u2029]+"; " ") | gsub("[\\p{Cc}\\p{Cf}]"; "") | sub("^ +"; "") | .[0:200] | sub(" +$"; ""))]
    | select(.[1] != "") | join("\t")' "$WORK/authority.json" 2>/dev/null)
EOF
    [ "$kept" = 1 ] || return 0
    help_lists --grant-reason && return 0
    printf '%s: this niwa dispatch takes no --grant-reason, so the successor is dispatched holding no reason for its direct grants\n' "$PROG" >&2
    REASON_ARGS=()
    jq '.reasons_unpassed = true' "$INPUT" >"$WORK/in.json" && mv "$WORK/in.json" "$INPUT" || die 2 "jq failed"
}

resolve_grant() {
    local req own=0 got held lacking
    req=$(jq -c '.grant // []' "$INPUT") || die 2 "jq failed"
    if [ "$req" = '"own"' ]; then
        if [ "$(jq -r '.entry_point // "" | strings' "$INPUT")" != coordinate ]; then
            printf '%s: refused: grant: own is only for a successor coordinator (entry point coordinate)\n' "$PROG" >&2
            exit 1
        fi
        own=1
        req='[]'
    elif ! jq -e 'type == "array" and all(.[]; IN("merge-pr", "close-issue", "cut-release")) and length == (unique | length)' <<<"$req" >/dev/null; then
        printf '%s: refused: grant: a list of distinct authorities from merge-pr, close-issue and cut-release, or own\n' "$PROG" >&2
        exit 1
    fi
    if [ "$own" = 1 ] || [ "$req" != '[]' ]; then
        probe_help
        case "$HELP" in
            *--grant*)
                got=$(authority_read)
                case "$got" in
                    bound\ *)
                        held=${got#bound }
                        if [ "$own" = 1 ]; then
                            req=$held
                            resolve_reasons
                        else
                            lacking=$(jq -nr --argjson r "$req" --argjson h "$held" '$r - $h | join(", ")')
                            if [ -n "$lacking" ]; then
                                printf "%s: refused: grant: the coordinator's fresh authority read doesn't hold %s, so the worker can't be dispatched holding it; drop it from the grant, or hand that step back to the coordinator\n" "$PROG" "$lacking" >&2
                                grant_refused
                                req='[]'
                            fi
                        fi
                        ;;
                    answered|absent)
                        [ "$own" = 1 ] && printf "%s: the coordinator's fresh authority read shows no bound grant, so the successor is dispatched holding no named authority\n" "$PROG" >&2
                        ;;
                    *)
                        printf "%s: refused: grant: the coordinator's fresh authority read failed (%s), so no authority is passed on; dispatch again at the next pass\n" "$PROG" "${got#failed }" >&2
                        grant_refused
                        req='[]'
                        ;;
                esac
                ;;
            *)
                printf '%s: this niwa dispatch takes no --grant, so the worker is dispatched holding no named authority\n' "$PROG" >&2
                req='[]'
                ;;
        esac
    fi
    GRANT=$req
    jq --argjson g "$req" '.grant = $g' "$INPUT" >"$WORK/in.json" && mv "$WORK/in.json" "$INPUT" || die 2 "jq failed"
}

# help_lists <flag>: the help lists <flag> as a flag of its own, at the start
# of its line, so neither a longer flag nor another flag's text naming it
# counts.
help_lists() {
    # The help's lines matched with bash's own regex, not grep: a launch asks
    # this for several flags, and each grep is a process.
    local re="^[[:space:]]*(-[A-Za-z], )?$1([[:space:]=]|\$)" line
    while IFS= read -r line; do
        [[ $line =~ $re ]] && return 0
    done <<<"$HELP"
    return 1
}

# launch_flag <flag> <argument...>: add the arguments to LAUNCH_ARGS when the
# help lists <flag>, else say it's dropped.
launch_flag() {
    local f=$1
    shift
    if help_lists "$f"; then
        LAUNCH_ARGS+=("$@")
    else
        printf '%s: this niwa dispatch takes no %s, so the worker is launched without it\n' "$PROG" "$f" >&2
    fi
}

# launch_flags: the flags that carry the grant and the parent, from the help:
# one `--grant <authority>` per authority, then resolve_reasons'
# `--grant-reason <authority>=<reason>` pairs, and `--parent-from` with the first
# directory at or above this one holding .niwa/instance.json. Then the input's
# launch field, which render-brief.sh has already held to its fixed sets:
# `--model <model>`, `--permission-mode <mode>`, and
# `--accept-session-messages` for true or `--accept-session-messages=false`
# for false, each only when the help lists it. Every launch also asks for
# `--purpose <purpose>`, the input's launch.purpose or else `delivery`, so a
# reader can tell a coordinated dispatch from an evaluation run; it too goes on
# only when the help lists it. The profile is launch_profile's.
LAUNCH_ARGS=()
launch_flags() {
    local a d v
    probe_help
    case "$HELP" in
        *--grant*)
            while IFS= read -r a; do
                [ -n "$a" ] && GRANT_ARGS+=(--grant "$a")
            done <<EOF
$(jq -r '.[]' <<<"$GRANT")
EOF
            # resolve_reasons' pairs, each already for an authority above.
            GRANT_ARGS+=(${REASON_ARGS[@]+"${REASON_ARGS[@]}"})
            ;;
    esac
    case "$HELP" in
        *--parent-from*)
            d=$(pwd -P)
            while [ "$d" != / ]; do
                if [ -f "$d/.niwa/instance.json" ]; then
                    PARENT_ARGS=(--parent-from "$d")
                    break
                fi
                d=$(dirname "$d")
            done
            ;;
    esac
    v=$(jq -r '.launch.model // empty | strings' "$INPUT") || die 2 "jq failed"
    [ -n "$v" ] && launch_flag --model --model "$v"
    v=$(jq -r '.launch.permission_mode // empty | strings' "$INPUT") || die 2 "jq failed"
    [ -n "$v" ] && launch_flag --permission-mode --permission-mode "$v"
    v=$(jq -r '.launch.accept_session_messages | booleans' "$INPUT") || die 2 "jq failed"
    case "$v" in
        true) launch_flag --accept-session-messages --accept-session-messages ;;
        false) launch_flag --accept-session-messages --accept-session-messages=false ;;
    esac
    v=$(jq -r '.launch.purpose // "delivery" | strings' "$INPUT") || die 2 "jq failed"
    launch_flag --purpose --purpose "$v"
    launch_profile
}

# launch_profile: the --profile the launch asks for, in PROFILE_ARGS. The
# input's launch.profile names one for any dispatch. With none, a coordinator
# (entry point coordinate: a lane or a successor) asks for niwa's coordinator
# profile, which starts it without the tools, skill listing and connectors it
# never calls, and any other worker asks for none (niwa then applies the
# workspace's `default_dispatch_profile`). Either goes on only when
# the help lists --profile. The coordinator default is the one profile asked
# for without being named, so it alone is DEFAULT_PROFILE=1: a workspace that
# declares no coordinator profile, or a harness with no profile support, has
# niwa refuse it before anything is provisioned, and launch_niwa then
# launches again without it.
PROFILE_ARGS=()
DEFAULT_PROFILE=0
launch_profile() {
    local p
    p=$(jq -r '.launch.profile // empty | strings' "$INPUT") || die 2 "jq failed"
    if [ -z "$p" ] && [ "$(jq -r '.entry_point // "" | strings' "$INPUT")" = coordinate ]; then
        p=coordinator
        DEFAULT_PROFILE=1
    fi
    [ -n "$p" ] || return 0
    if help_lists --profile; then
        PROFILE_ARGS=(--profile "$p")
    else
        DEFAULT_PROFILE=0
        printf '%s: this niwa dispatch takes no --profile, so the worker is launched without the %s profile\n' "$PROG" "$p" >&2
    fi
}

# dispatch_prompt <invocation> <brief>: the worker's prompt. A coordinator's
# starts with its invocation, on a line of its own: under the coordinator
# profile it can't call the Skill tool, so the leading slash command is what
# loads its skill, and the lines after it point at the brief. Any other
# worker's prompt carries the authority first and the invocation inside it.
dispatch_prompt() {
    jq -r --arg inv "$1" --arg brief "$2" '
        if .entry_point == "coordinate" then
            $inv + "\n\n" + .authority + " Work in " + .repo + ". Stop at: " + (.checkpoints | last)
            + " Read " + $brief + " for your complete task brief, then do it."
        else
            .authority + " Run `" + $inv + "` in " + .repo + ", and stop at: " + (.checkpoints | last)
            + " Read " + $brief + " for your complete task brief, then do it."
        end' "$INPUT"
}

# launch_niwa <prompt> <topic> <lineage...>: run niwa dispatch from the
# workspace root under the deadline, its output in LOG and its stderr in
# $WORK/niwa.err (passed on whole), its exit status in RC. The deadline's TERM
# reaches niwa alone, not its process group (dc_tree): niwa may start the
# worker's hand-off in that group, and a TERM to it could stop the worker
# being launched. The git commands niwa runs can outlive it until niwa stops
# them on TERM itself (tsukumogami/niwa#391). niwa's stderr is kept to tell
# its never-wider refusal from any other failure. When niwa refuses the
# default coordinator profile as undeclared, or as one the harness can't
# take, the launch runs once more without it (niwa then applies the
# workspace's `default_dispatch_profile`), since niwa refuses a profile
# before it provisions anything.
#
# A worker's launch (not a successor's) also passes --json when the help lists
# it: niwa then prints a niwa.dispatch/v1 document in place of its report, and
# launch_read reads the worker's identity from it (the confirm's name, and
# keep_identity for the record).
LOG=""
RC=0
JSON_ARGS=()

# What the launch reported, read once from LOG by launch_read when the launch
# ends, since the confirm, keep_identity and send_dispatched each ask for it:
# the `session` object of the niwa.dispatch/v1 document, compact
# (LAUNCH_DOC), and the session name, session id and dispatch id it names,
# or, with no document, the name and id from niwa's report lines. All empty
# before a launch and on a resumed run, which launches nothing, unless that run
# finishes an owed marker: owed_load then sets LAUNCH_DOC, LAUNCH_HID and
# LAUNCH_DID from it (LAUNCH_NAME stays empty).
LAUNCH_DOC="" LAUNCH_NAME="" LAUNCH_HID="" LAUNCH_DID=""
launch_read() {
    local _ out line name=0 hid=0 re_name='^[[:space:]]*session name: (.*)$'
    LAUNCH_DOC="" LAUNCH_NAME="" LAUNCH_HID="" LAUNCH_DID=""
    [ -n "${LOG:-}" ] && [ -f "$LOG" ] || return 0
    out=$(<"$LOG")
    # Only output that names the document's schema can hold one; niwa's
    # report lines are read without starting jq.
    case "$out" in
        *niwa.dispatch/v1*)
            LAUNCH_DOC=$(jq -cn 'first(inputs | select(type == "object" and .schema == "niwa.dispatch/v1"
                and (.session | type) == "object") | .session)' "$LOG" 2>/dev/null) ;;
    esac
    if [ -z "$LAUNCH_DOC" ]; then
        # The first `session name:` line and the first `Dispatched session`
        # line, the id without carriage returns or trailing whitespace.
        while IFS= read -r line; do
            if [ "$name" = 0 ] && [[ $line =~ $re_name ]]; then
                LAUNCH_NAME=${BASH_REMATCH[1]} name=1
            fi
            if [ "$hid" = 0 ] && [[ $line == "Dispatched session "* ]]; then
                LAUNCH_HID=${line#Dispatched session } hid=1
            fi
        done <<<"$out"
        LAUNCH_HID=${LAUNCH_HID//$'\r'/}
        while [[ $LAUNCH_HID == *[[:space:]] ]]; do LAUNCH_HID=${LAUNCH_HID%?}; done
        return 0
    fi
    # The three values separated by \037, ended by a `.` field so the last
    # keeps its own newlines; a value that isn't a string is empty.
    IFS=$'\037' read -r -d '' LAUNCH_NAME LAUNCH_HID LAUNCH_DID _ <<EOF || :
$(printf '%s' "$LAUNCH_DOC" | jq -j '[.session_name, .session_id, .dispatch_id, "."]
    | map(if type == "string" then . else "" end) | join("\u001f")')
EOF
}

launch_niwa() {
    local prompt=$1 topic=$2
    shift 2
    LOG="$WORK/niwa.out"
    (cd "$ROOT" && dc_with_deadline "$DEADLINE" "$NIWA" dispatch "$prompt" --name "$topic" --detach \
        ${1+"$@"} ${GRANT_ARGS[@]+"${GRANT_ARGS[@]}"} ${PARENT_ARGS[@]+"${PARENT_ARGS[@]}"} \
        ${PROFILE_ARGS[@]+"${PROFILE_ARGS[@]}"} ${LAUNCH_ARGS[@]+"${LAUNCH_ARGS[@]}"} \
        ${JSON_ARGS[@]+"${JSON_ARGS[@]}"}) >"$LOG" 2>"$WORK/niwa.err"
    RC=$?
    cat "$WORK/niwa.err" >&2
    if [ "$RC" -ne 0 ] && [ "$DEFAULT_PROFILE" = 1 ] &&
        grep -Eq 'unknown dispatch profile "coordinator"|--profile does not apply to' "$WORK/niwa.err"; then
        printf '%s: niwa refused the coordinator profile, so %s is launched without it\n' "$PROG" "$topic" >&2
        PROFILE_ARGS=()
        DEFAULT_PROFILE=0
        launch_niwa "$prompt" "$topic" ${1+"$@"}
        return
    fi
    launch_read
}

if [ -n "$IMPORTED" ]; then
    TOPIC=$IMPORTED
    dc_valid_topic "$TOPIC" || die 2 "--releg-imported names no valid topic: $TOPIC"
elif [ "$SUCCESSOR" = 1 ]; then
    successor_inputs
    resolve_grant
else
    read_inputs
    resolve_grant
fi

ROOT=$(dc_workspace_root) || die 2 "no workspace root found from $(pwd)"
BRIEFS="$ROOT/.niwa/dispatch-briefs"
mkdir -p "$BRIEFS" || die 2 "cannot create $BRIEFS"

# --- the per-topic lock --------------------------------------------------------------
#
# dispatch-common.sh's dc_lock_take: a lock whose owner is gone is taken over.
# Two runs that find the same dead owner at the same moment can both take over;
# the second's rm then removes the first's lock. That race needs two
# coordinators dispatching one topic at once, which the record's
# one-holding-per-topic already rules out, so it is left as is.
#
# A successor's lock is named for the run, so one run dispatches one
# successor at a time whatever topic it names.
LOCK_FILE="$BRIEFS/.$TOPIC.lock"
[ "$SUCCESSOR" = 0 ] || LOCK_FILE="$BRIEFS/.successor.$SESSION.lock"
dc_lock_take "$LOCK_FILE" || die 7 "another run holds the lock for $TOPIC (pid ${DC_LOCK_OWNER:-not yet written}; the lock is $LOCK_FILE)"
LOCK=$LOCK_FILE

# --- helpers ---------------------------------------------------------------------------

# find_session: print the topic's live session name; 0 found, 1 none, 2 the
# listing couldn't be read. A match leaves its listing row in
# $WORK/listed.json, which only the latest call's match leaves there, for the
# dispatched event's niwa dispatch id.
find_session() {
    local found
    rm -f "$WORK/listed.json"
    found=$(dc_find_session "$ROOT" "$TOPIC" "$WORK/listed.json") || return $?
    printf '%s\n' "${found%%	*}"
}

# open_step: the worker-join step, opened in this main shell before a read
# from `$(find_worker)`, so this run's reads share one step (one private
# directory and one idle pipe) rather than each subshell opening its own. A
# step that can't be opened here is left to find_worker, which then answers 2.
open_step() {
    wj_open "$WORK" "$ROOT" || :
}

# find_worker: the holding's worker, as worker-join.sh wj_liveness reads it
# from a fresh `niwa list --json`, for every check on a holding, and for a
# successor, which has none and is paired by its topic, once find_session has
# found no session of its name. It prints the paired row's session name
# and leaves the row in $WORK/listed.json, as find_session does. The holding
# is the topic's row with its kept identity (just the topic before one is
# written), its dispatch status left out so a resumed `dispatching` row is
# read rather than answered `dispatching`; the identities every other holding
# keeps are passed as claimed, so a sibling whose topic shares its first 40
# characters is never taken for this topic's worker. 0 live, 1 gone, 2 the
# listing couldn't be read, 3 two or more rows pair (ambiguous), 4 niwa is
# still making the one instance that pairs. On 1, the rows of the instances
# niwa left half made or half removed go to $WORK/left.json.
find_worker() {
    local rows claimed out verdict row name id keyed root
    rm -f "$WORK/listed.json" "$WORK/left.json"
    wj_open "$WORK" "$ROOT" || return 2
    wj_fresh
    rows=${ALL_ROWS:-}
    [ -n "$rows" ] || rows=$(dc_record_list "$SESSION" 2>/dev/null) || rows='[]'
    # The holding read as wj_liveness reads it, and the identities the other
    # holdings keep, in one jq: the cleaned identity, whether it is keyed, its
    # workspace root and the claims, separated by \037 and ended by a `.`
    # field, so wj_pair takes them without a second read of the holding. A
    # row that isn't a holding fails the read (2); records that can't be read
    # claim nothing.
    out=$(printf '%s' "$rows" | jq -jRs -L "$WJ_HERE" --arg t "$TOPIC" --argjson row "${ROW:-null}" 'include "state-schema";
        . as $rows
        | (if $row == null then {}
           elif ($row.identity | type) == "object" then $row.identity | identity_clean
           else {} end) as $id
        | [($id | tojson),
           (if ($id | has("dispatch_id") or has("instance_name")) then "keyed" else "topic" end),
           ($id.workspace_root // "" | tostring),
           (try ($rows | fromjson | [.[]? | select(.worker != $t) | .identity | objects]) catch [] | tojson),
           "."] | join("\u001f")') || return 2
    IFS=$'\037' read -r -d '' id keyed root claimed _ <<< "$out" || :
    # The answer's verdict, its row and the row's session name, one per line,
    # the last line a `.` so a name ending in a newline keeps it: wj_pair
    # prints it so itself (WJ_ANSWER_FORM=lines).
    out=$(WJ_ANSWER_FORM=lines wj_pair "$id" "$keyed" "$root" "$TOPIC" "$claimed") || return 2
    out=${out%.}
    verdict=${out%%$'\n'*}
    out=${out#*$'\n'}
    row=${out%%$'\n'*}
    name=${out#*$'\n'}
    name=${name%$'\n'}
    case "$verdict" in
        live\ *)
            printf '%s\n' "$row" >"$WORK/listed.json" || rm -f "$WORK/listed.json"
            [ -z "$name" ] || printf '%s\n' "$name"
            return 0
            ;;
        gone\ *\ *)
            verdict=${verdict#gone }
            printf '%s\n' "${verdict#* }" >"$WORK/left.json"
            return 1
            ;;
        gone\ *) return 1 ;;
        'unknown ambiguous') return 3 ;;
        'unknown being-made') return 4 ;;
        *) return 2 ;;
    esac
}

# worker_recorded: whether niwa recorded a session for the row the last
# find_worker found live. niwa writes the session's name and dispatch id once
# its worker runs, and leaves the name out for an agent that takes none; a
# launch stopped between the finished instance and that record leaves a row
# with neither, which says nothing about whether a worker started.
worker_recorded() {
    jq -e '[.session_name, .dispatch_id] | any(type == "string" and . != "")' "$WORK/listed.json" >/dev/null
}

# session_named: whether that row carries a session name. find_worker prints a
# name taken from the instance when it doesn't.
session_named() { jq -e '.session_name | type == "string"' "$WORK/listed.json" >/dev/null; }

# listed_rows <file>: `<name> (<state>, <path>)` for each row find_worker left
# in <file> ($WORK/listed.json or $WORK/left.json).
listed_rows() {
    jq -sj 'flatten | map("\(.name // "an unnamed instance") (\(.state
            // (if (.dispatch_id // "") != "" then "a session with no name" else "no session recorded" end)), \(.path // "no path"))")
        | join(", ") | gsub("[[:cntrl:]]"; "?")' "$1"
}

# unsettled <file>: why a dispatching row stays so while niwa lists those
# instances, and what to do. None of them shows that no worker runs: niwa
# lists a create whose lock it can't check as half-made, and a live worker's
# instance as half-removed until a removal that backs out has put it back.
unsettled() {
    printf "niwa lists %s, so whether a worker runs is unknown and nothing is launched beside it. Run this again in a few minutes; if nothing has changed, %s" \
        "$(listed_rows "$1")" "$(by_hand)"
}

# by_hand: how a person settles a row left dispatching that no re-run can.
by_hand() {
    if [ "$SUCCESSOR" = 1 ]; then
        printf 'look for a running session of %s: if there is none, record the row dispatch-failed (state-stored-set.sh --successor) and use a new topic; if one runs, leave the row and launch no other' "$TOPIC"
    else
        printf 'look for a session, branch or pull request of %s: if there is none, record the row dispatch-failed (state-holding.sh --row-file), abandon its request if it has one, and use a new topic; if there is one, record it dispatched' "$TOPIC"
    fi
}

# refuse_half_removed: exit 5 for a first launch when the last find_worker set
# aside a half-removed instance, whose session may still run. A half-made one
# doesn't refuse a first launch.
refuse_half_removed() {
    [ -s "$WORK/left.json" ] && jq -e 'any(.[]; .state == "half-removed")' "$WORK/left.json" >/dev/null || return 0
    die 5 "niwa lists $(listed_rows "$WORK/left.json"), whose session may still be running: nothing launched beside it; use another topic"
}

# launch_ended: how the launch ended, for a message.
launch_ended() {
    if [ "$RC" -eq 124 ]; then
        printf 'niwa dispatch was stopped at its %s s deadline (DISPATCH_DEADLINE_SECS)' "$DEADLINE"
    else
        printf 'niwa dispatch exited %s' "$RC"
    fi
}

# launch_failed <who>: that no worker started, and what niwa left behind.
launch_failed() {
    printf '%s and no worker started for %s' "$(launch_ended)" "$1"
    [ ! -s "$WORK/left.json" ] ||
        printf "; niwa left behind %s. Leave it where it is: it doesn't block a new topic" "$(listed_rows "$WORK/left.json")"
}

# write_row <json>: write the topic's row; maps the writer's refusal to exit 8.
write_row() {
    printf '%s\n' "$1" >"$WORK/row.json"
    dc_record_write "$SESSION" "$TOPIC" "$WORK/row.json"
    case "$?" in
        0) UNCLAIMED=""; return 0 ;;
        10) die 8 "the record refused the write for $TOPIC (no open record, or a directed transition in the run log)" ;;
        65) die 2 "the record refused the row for $TOPIC as malformed" ;;
        *) die 2 "writing the holding for $TOPIC failed" ;;
    esac
}

# with_status <row-json> <status>: the row with its dispatch status replaced.
with_status() { printf '%s' "$1" | jq -c --arg s "$2" '.dispatch_status = $s'; }

TODAY=$(date -u +%Y-%m-%d)

# --- --successor -------------------------------------------------------------------------------

# successor_write <status> [<name>]: the Run `successor` row for this topic,
# set by this run; maps the writer's refusals to this script's exit codes.
# <name> is the launched session, which a fenced `dispatched` write prints.
successor_write() {
    bash "$DC_RECORD_STATE" --session "$SESSION" --successor "$1" "$TOPIC" --by "$SESSION" >/dev/null 2>"$WORK/succ.err"
    case "$?" in
        0) return 0 ;;
        10) [ "$1" != dispatched ] || successor_fenced "${2-}"
            die 8 "the record refused the successor row for $TOPIC (no open record, or a directed transition in the run log)" ;;
        # The row landed and only its entry didn't: the dispatch goes on, since
        # the row is what a restart reads, and the warning says what's missing.
        14) printf '%s: the successor row reads %s %s, but its entry wasn'"'"'t posted: %s\n' "$PROG" "$1" "$TOPIC" "$(head -1 "$WORK/succ.err")" >&2 ;;
        65) die 2 "the record refused the successor row $1 $TOPIC: $(sed -n 's/^state-stored-set: refused: //p' "$WORK/succ.err" | head -1)" ;;
        *) die 2 "writing the successor row $1 $TOPIC failed: $(head -1 "$WORK/succ.err")" ;;
    esac
}

# successor_fenced <name>: the `dispatched` confirm write was refused (10).
# When the run is fenced, a successor took it over (koto init --supersede),
# so the launch did what it was for: print the session <name> and the run
# that took over, and exit 0. Otherwise return, and the refusal stands.
successor_fenced() {
    local fence by
    fence=$(bash "$DC_COORD_LOG" fence --session "$SESSION" 2>/dev/null) || return 0
    by=$(jq -r '.by // "" | strings' <<<"$fence" 2>/dev/null) || return 0
    [[ $by =~ $DC_RE_SESSION ]] || return 0
    printf 'session=%s\ntaken_over=%s\n' "$1" "$by"
    exit 0
}

# successor_keep: the successor's identity in this coordinator's own context
# (shirabe#2681), so its close answers its leg handed_over: coord/successor,
# the successor's topic, and coord/successor_id, the harness id niwa's
# `Dispatched session` line names, kept only when it matches
# DC_RE_HARNESS_ID. The id is written to koto and never printed, sent or put
# in the record: the leg result carries it to the parent, which opens the
# successor's leg with it. No launch output (a confirm from the listing alone)
# or an id that isn't a session id keeps neither key, and the run closes as
# before. A write that fails is reported, never fatal.
successor_keep() {
    local hid
    [ -n "${LOG:-}" ] && [ -f "$LOG" ] || return 0
    hid=$(sed -n 's/^Dispatched session //p' "$LOG" | head -1 | tr -d '\r' | sed 's/[[:space:]]*$//')
    if ! [[ $hid =~ $DC_RE_HARNESS_ID ]]; then
        printf '%s: niwa printed no harness id for the successor %s: the run'"'"'s close names no successor\n' "$PROG" "$TOPIC" >&2
        return 0
    fi
    # The id first, then the topic: a run's close names a successor only once
    # its topic is kept, so a topic write that fails after the id leaves no
    # successor named, and an id write that fails writes no topic at all.
    printf '%s' "$hid" | "${KOTO:-koto}" context add "$SESSION" coord/successor_id >/dev/null 2>&1 &&
        printf '%s' "$TOPIC" | "${KOTO:-koto}" context add "$SESSION" coord/successor >/dev/null 2>&1 &&
        return 0
    printf '%s: could not keep the successor %s in the run'"'"'s context: its close names no successor\n' "$PROG" "$TOPIC" >&2
}

# run_state: the run's current state, or nothing when koto can't say (its
# stderr kept in $WORK/status.err; a run at no readable state is not at
# rotation_end).
run_state() {
    "$KOTO" status "$SESSION" </dev/null 2>"$WORK/status.err" | jq -r '.current_state // empty'
}

# rot_end_finish: a rotation dispatching its successor from rotation_end
# (ROT_END), its reasoning written, submits the `reasoning: written` it still
# owes as soon as the launch is kept, run as the agent runs this script, from
# the run's directory. The successor's start, which opens the next rotation,
# waits up to a minute for this before it cancels a run still at
# rotation_end (coordinate-open.sh, handing_over_ended); a tick that koto
# refuses because that start already ended or cancelled the run is said on
# stderr, and the hand-over stands. Only a tick that exited 0 and left
# rotation_end is reported as the end: a push_owed answer (exit 3) carries a
# `state` too, the one the run is still in, and its `applied` can be true for a
# write koto refused (tsukumogami/koto#1199), so neither says the step was taken.
rot_end_finish() {
    local out rc st why
    [ "${ROT_END:-0}" = 1 ] || return 0
    out=$("$KOTO" next "$SESSION" --with-data '{"reasoning":"written"}' --no-cleanup </dev/null 2>"$WORK/rot-end.err")
    rc=$?
    st=$(jq -r '.state // empty' <<< "$out")
    if [ "$rc" = 0 ] && [ -n "$st" ] && [ "$st" != rotation_end ]; then
        printf 'ended=%s\n' "$st"
    else
        why=$(jq -r '(.error | objects | .code) // .code // (.error | strings) // empty' <<< "$out")
        printf '%s: the successor is dispatched, but reasoning: written wasn'"'"'t confirmed for %s (koto exited %s, %s); if koto says it is cancelled or at a terminal state, the successor has started or the run has ended, and the hand-over is done; while `koto status %s` says rotation_end, run this dispatch again with the same topic, %s: it repeats this step and launches nothing\n' \
            "$PROG" "$SESSION" "$rc" "${why:-no code}" "$SESSION" "$TOPIC" >&2
        [ ! -s "$WORK/rot-end.err" ] || head -c 2000 "$WORK/rot-end.err" | sed "s/^/$PROG: koto said: /" >&2
    fi
}

# successor_confirm <name>: the launch confirmed.
successor_confirm() {
    successor_keep
    # The deadline written before the launch stands if this write fails.
    [ "${CLOSING:-0}" = 1 ] || dc_handover_arm "$SESSION" || :
    successor_write dispatched "$1"
    printf 'session=%s\n' "$1"
    handover_line
    rot_end_finish
    exit 0
}

# handover_line: on stderr, the deadline of a hand-over that waits on its
# successor, and the command that says whether its watcher is armed. Nothing
# when none waits.
handover_line() {
    local by
    by=$(dc_handover_by "$SESSION") && [ -n "$by" ] || return 0
    printf '%s: %s waits for its successor to take it over until %s: tick nothing, and arm the watcher as this says: bash %s/wait-watch.sh --check --session %s\n' \
        "$PROG" "$SESSION" "$(jq -rn --argjson t "$by" '$t | todate')" "$HERE" "$SESSION" >&2
}

# successor_failed: the launch never ran or failed: nothing is waited for and
# the row says so. The deadline goes first: a run cut between the two leaves
# the row `dispatching`, which a run again launches under the same row, rather
# than a `dispatch-failed` row with a deadline still waiting on it.
successor_failed() {
    "${KOTO:-koto}" context remove "$SESSION" "$DC_HANDOVER_KEY" </dev/null >/dev/null 2>&1 || :
    successor_write dispatch-failed
}

if [ "$SUCCESSOR" = 1 ]; then
    # The row as it stands, read again under the lock and settled against
    # niwa's listing first (dc_successor_settle): a listed `dispatching` row
    # becomes `dispatched`, an unlisted `dispatched` one `stranded`.
    SETTLED=$(dc_successor_settle "$SESSION" "$ROOT" 2>"$WORK/settle.err")
    SRC=$?
    [ ! -s "$WORK/settle.err" ] || sed "s/^/$PROG: settling the successor row: /" "$WORK/settle.err" >&2
    SROW=${SETTLED%%	*}
    SLISTED=${SETTLED#*	}
    [ "$SLISTED" != "$SETTLED" ] || SLISTED=""
    SSTATUS=${SROW%% *}
    STOPIC=${SROW#* }
    STOPIC=${STOPIC%% *}
    case "$SRC" in
        0 | 3) ;;
        10)
            # The settle's write was this topic's confirm: treated as one.
            if [ "$SSTATUS:$STOPIC" = "dispatching:$TOPIC" ] && [ -n "$SLISTED" ]; then
                successor_fenced "$SLISTED"
            fi
            die 8 "the record refused settling the successor row $SROW (no open record, or a directed transition in the run log)" ;;
        2) die 2 "cannot read the record's Run section to settle the successor row" ;;
        *) die 2 "the record refused settling the successor row $SROW (exit $SRC)" ;;
    esac
    RELAUNCH=0
    case "$SSTATUS" in
        dispatching | dispatched)
            if [ "$STOPIC" != "$TOPIC" ]; then
                # The one sentence the reconcile report's Successor pending:
                # line ends in, so an unreadable listing never reads as a
                # live successor here either.
                if [ "$SRC" = 3 ]; then SLISTING=unread
                elif [ -n "$SLISTED" ]; then SLISTING=listed
                else SLISTING=unlisted; fi
                SMSG=$(dc_successor_pending_msg "$SESSION" "$SROW" "$SLISTING" "$SLISTED") ||
                    SMSG="the Run successor row reads \`$SROW\`"
                die 12 "a successor is pending: $SMSG"
            fi
            [ "$SRC" = 0 ] || die 6 "niwa list can't be read to settle the successor $TOPIC; the row stays $SSTATUS"
            if [ "$SSTATUS" = dispatched ]; then
                # Confirmed already, or settled just now: nothing to write. A
                # re-run after a cut that came between the launch and the end
                # of a rotation_end run ends it now (rot_end_finish). A run that
                # drives on after an earlier deadline keeps none, so it gets a
                # new one: without it the wait the caller goes back to would
                # have no end. A run the successor has taken over can keep no
                # deadline, and has nothing left to wait for: a dispatch run
                # again names the run that took over (successor_fenced), as the
                # confirm does, instead of failing on the deadline.
                successor_fenced "$SLISTED"
                case "$(run_state)" in
                    rotation_end | roadmap_close_step | done_*) ;;
                    *) SBY=$(dc_handover_by "$SESSION") && { [ -n "$SBY" ] || dc_handover_arm "$SESSION"; } ||
                        die 2 "the hand-over's deadline couldn't be read or kept in $SESSION's context; run this again before waiting for the successor $TOPIC" ;;
                esac
                printf 'session=%s\n' "$SLISTED"
                handover_line
                if [ "$(run_state)" = rotation_end ] &&
                    bash "$HERE/state-stored-set.sh" --session "$SESSION" --reasoning-check >/dev/null 2>&1; then
                    ROT_END=1 rot_end_finish
                fi
                exit 0
            fi
            # An unlisted dispatching row of this topic: launch it again under
            # the same row, with no second dispatching write.
            RELAUNCH=1 ;;
        dispatch-failed | stranded)
            [ "$STOPIC" != "$TOPIC" ] || die 3 "the successor $TOPIC is $SSTATUS; dispatch the successor under a new topic" ;;
    esac
    # Only a dispatch that would launch is here. A decision arrival the record
    # hasn't taken yet holds it (the header's step 3); --owed seals and
    # writes nothing.
    OWED=$(bash "$HERE/decision-next.sh" --session "$SESSION" --owed dispatch 2>"$WORK/owed.err")
    ORC=$?
    [ "$ORC" = 0 ] || die 2 "decision-next.sh --owed dispatch exited $ORC ($(head -1 "$WORK/owed.err")), so whether a decision arrival is unrecorded isn't known; the successor $TOPIC isn't dispatched"
    case "$OWED" in
        unrecorded-open) OWRITE="state-decision.sh --session $SESSION --open-from-report --text-file <file> at decision_open" ;;
        unrecorded-answer) OWRITE="state-decision.sh --session $SESSION --answer --outcome <outcome> at decision_answer" ;;
        unrecorded-evidence) OWRITE="state-decision.sh --session $SESSION --evidence --source <source> --text <text> at decision_evidence" ;;
        unrecorded-raise) OWRITE="state-decision.sh --session $SESSION --open --question <question> --option <option> at decision_raise, or for a unit parked from pick state-stored-set.sh --session $SESSION --work \"<unit>\" --kind decision --who \"decision <n>\"" ;;
        *) OWRITE="" ;;
    esac
    [ -z "$OWRITE" ] || die 13 "a decision arrival is unrecorded ($OWED): record it with $OWRITE, then run the dispatch again"
    # A rotation at rotation_end writes its reasoning before its successor
    # exists: the write closes the rotation, so the successor opens the next
    # one instead of taking this run over, whose fence would refuse the write.
    ROT_END=0 CLOSING=0
    case "$(run_state)" in rotation_end) ROT_END=1 CLOSING=1 ;; roadmap_close_step) CLOSING=1 ;; esac
    if [ "$ROT_END" = 1 ]; then
        bash "$HERE/state-stored-set.sh" --session "$SESSION" --reasoning-check >/dev/null 2>&1 ||
            die 14 "$SESSION is at rotation_end with no reasoning written: write it with state-stored-set.sh --session $SESSION --reasoning-file <file> first, then run the dispatch again"
    fi
    NAME=$(find_session)
    case "$?" in
        0) die 5 "a live session already uses $TOPIC: $NAME" ;;
        1) ;;
        *) die 2 "niwa list can't be read to check $TOPIC is free" ;;
    esac
    # find_session reads session names alone, and an instance still being
    # made has none yet, so the row is read as a worker's is too: a relaunch
    # goes on only when nothing is listed for the topic, a new topic also
    # beside a half-made instance.
    NAME=$(find_worker)
    case "$?" in
        1)
            [ "$RELAUNCH" = 0 ] || [ ! -s "$WORK/left.json" ] ||
                die 6 "an earlier run left the successor $TOPIC dispatching and $(unsettled "$WORK/left.json")"
            refuse_half_removed
            ;;
        0)
            if [ "$RELAUNCH" = 1 ]; then
                session_named || die 6 "an earlier run left the successor $TOPIC dispatching and $(unsettled "$WORK/listed.json")"
                die 6 "an earlier run left the successor $TOPIC dispatching and niwa now lists its session $NAME: run this again to confirm it"
            fi
            die 5 "niwa lists an instance for $TOPIC: nothing launched beside it"
            ;;
        3) die 5 "two or more listed sessions pair with $TOPIC (ambiguous): nothing launched beside them" ;;
        4)
            [ "$RELAUNCH" = 0 ] || die 6 "an earlier run left the successor $TOPIC dispatching and niwa is still making an instance for it; run this again once it's done"
            die 5 "niwa is still making an instance for $TOPIC: nothing launched beside it; run this again once it's done"
            ;;
        *) die 2 "niwa list can't be read to check $TOPIC is free" ;;
    esac
    bash "$HERE/render-brief.sh" --input "$INPUT" --stdout >/dev/null
    case "$?" in
        0) ;;
        1) exit 1 ;;
        *) die 2 "rendering the brief failed" ;;
    esac
    [ "$RELAUNCH" = 1 ] || successor_write dispatching
    if [ "$CLOSING" = 0 ] && ! dc_handover_arm "$SESSION"; then
        successor_failed
        die 2 "the hand-over's deadline couldn't be kept in $SESSION's context, so the successor $TOPIC isn't launched; the row says dispatch-failed"
    fi
    BRIEF=$(bash "$HERE/render-brief.sh" --input "$INPUT" --workspace-root "$ROOT" --return-path message --targets-checked)
    if [ "$?" != 0 ]; then
        successor_failed
        die 2 "rendering the successor's brief failed; the row says dispatch-failed"
    fi
    INVOCATION=$(dc_invocation "$INPUT" message) || die 2 "building the invocation failed"
    PROMPT=$(dispatch_prompt "$INVOCATION" "$BRIEF") || die 2 "building the prompt failed"
    launch_flags
    LINEAGE=()
    case "$HELP" in
        *--brief*) case "$HELP" in *--skill*) LINEAGE=(--brief "$BRIEF" --skill shirabe:coordinate) ;; esac ;;
    esac
    launch_niwa "$PROMPT" "$TOPIC" ${LINEAGE[@]+"${LINEAGE[@]}"}
    if [ "$RC" -eq 0 ]; then
        NAME=$(sed -n 's/^[[:space:]]*session name: //p' "$LOG" | head -1)
        dc_session_matches "$TOPIC" "$NAME" && successor_confirm "$NAME"
    fi
    NAME=$(find_session)
    case "$?" in
        0) successor_confirm "$NAME" ;;
        1)
            # The second read finds what a session name alone can't, and is a
            # later one: the launch failed only when it shows no worker too.
            NAME=$(find_worker)
            case "$?" in
                1) ;;
                0)
                    # dc_successor_settle finds a successor by its session
                    # name alone, so one confirmed without a name would read
                    # stranded at the next settle.
                    session_named ||
                        die 6 "$(launch_ended) and the successor $TOPIC stays dispatching: $(unsettled "$WORK/listed.json")"
                    successor_confirm "$NAME"
                    ;;
                3) die 6 "$(launch_ended) and two or more listed sessions pair with the successor $TOPIC (ambiguous), which stays dispatching" ;;
                4) die 6 "$(launch_ended) and niwa is still making an instance for the successor $TOPIC, which stays dispatching; run this again once it's done" ;;
                *) die 6 "$(launch_ended) and niwa list can't be read; the successor $TOPIC stays dispatching" ;;
            esac
            successor_failed
            if [ "$RC" -ne 0 ] && grep -q "is wider than the dispatcher's grant:" "$WORK/niwa.err"; then
                die 11 "niwa refused the successor $TOPIC's grant as wider than this coordinator's own; report the refusal and don't dispatch it again asking for more"
            fi
            die 4 "$(launch_failed "the successor $TOPIC")"
            ;;
        *) die 6 "$(launch_ended) and niwa list can't be read; the successor $TOPIC stays dispatching" ;;
    esac
fi

# --- read the holding ---------------------------------------------------------------------

ROW=$(dc_record_read "$SESSION" "$TOPIC")
case "$?" in
    0) HAVE_ROW=1 ;;
    1) HAVE_ROW=0; ROW="" ;;
    10) die 8 "the record refused the read for $TOPIC (no open record, or a directed transition in the run log)" ;;
    *) die 2 "reading the holding for $TOPIC failed" ;;
esac
STATUS=""
[ "$HAVE_ROW" = 1 ] && STATUS=$(printf '%s' "$ROW" | jq -r '.dispatch_status // "" | strings')

# open_leg <entry> <positional> <why>: set RETURN_PATH for a worker on
# <entry>. When references/entry-points.tsv gives the entry point a leg, every
# request still open under the topic's coordinator is abandoned (with <why>
# as the rationale) and a one-leg request is opened, admitting the entry
# point's templates and pinning its inputs; otherwise the open requests are
# abandoned all the same and the return path is `message`. OPENED_AT is the Unix time the request was opened, for the
# dispatched event; a run that opens none leaves it empty, unless it finishes
# an owed marker, from which owed_load sets it.
OPENED_AT=""

# dispatch_leg <entry> <positional>: print the leg a worker on <entry> is
# dispatched with, or - when it reports by message. That is the entry point's
# leg in entry-points.tsv, except where the worker would never bind it, which
# would leave the leg open with nothing to resolve it and the wait holding.
dispatch_leg() {
    local leg
    leg=$(dc_entry_field "$1" "$DC_F_LEG") || return 1
    case "$1" in
        # /work-on answers its leg only for an issue or a task, never for a
        # PLAN path.
        work-on) case "$2" in *PLAN-*.md) leg=- ;; esac ;;
    esac
    printf '%s\n' "$leg"
}

open_leg() {
    local entry=$1 pos=$2 why=$3 leg templates pinned inputs pair var src val left old data dispatcher out req
    leg=$(dispatch_leg "$entry" "$pos") || die 2 "no entry-point row for $entry"
    [ "$leg" = - ] || grep -Eq "$DC_RE_LEG" <<<"$leg" || die 2 "entry-points.tsv names a malformed leg for $entry: $leg"
    # Any request still open under this topic's coordinator is one no new
    # row will name: left by an interrupted dispatch, or the leg this one
    # replaces. Abandon it before opening the one the row will name, and
    # before a return path with no leg too, so a leg the new path drops is
    # never left open with nothing to resolve it.
    left=$("$KOTO" request list --coordinator-of-record "coordinate-$TOPIC" --state open </dev/null) ||
        die 2 "koto request list failed for $TOPIC"
    while IFS= read -r old; do
        [ -n "$old" ] || continue
        grep -Eq "$RE_REQ" <<<"$old" || continue
        "$KOTO" request abandon-request "$old" --rationale "$why" </dev/null >/dev/null ||
            die 2 "could not abandon the open request $old for $TOPIC"
    done <<EOF
$(printf '%s' "$left" | jq -r --arg c "coordinate-$TOPIC" '(.requests // [])[] | select(.coordinator_of_record == $c and .request_state == "open") | .request_id')
EOF
    if [ "$leg" = - ]; then
        RETURN_PATH=message
        return 0
    fi
    templates=$(dc_entry_field "$entry" "$DC_F_TEMPLATES")
    pinned=$(dc_entry_field "$entry" "$DC_F_PINNED")
    inputs='{}'
    if [ "$pinned" != - ]; then
        IFS=, read -r -a PAIRS <<EOF
$pinned
EOF
        for pair in "${PAIRS[@]}"; do
            var=${pair%%=*}
            src=${pair#*=}
            case "$src" in
                arg) val="$pos" ;;
                plan-slug)
                    val=$(basename "$pos" .md)
                    val=${val#PLAN-}
                    ;;
                *) die 2 "entry-points.tsv names an unknown input source: $src" ;;
            esac
            inputs=$(printf '%s' "$inputs" | jq -c --arg k "$var" --arg v "$val" '.[$k] = $v')
        done
    fi
    # LEG_OWNER, set by a /work-on fix re-brief, names the worker's run in
    # the request's own inputs as owner_run. koto compares only a leg's
    # inputs against the binding session's variables, so this refuses no
    # bind by itself: work-on's fix-round.sh reads it and refuses a round of
    # any other run (wrong-owner, shirabe#2731). A session opened on the leg
    # with the plain invocation isn't checked: only a round is.
    data=$(jq -nc --arg leg "$leg" --arg t "$templates" --argjson in "$inputs" --arg owner "${LEG_OWNER:-}" \
        '{legs: [{name: $leg, role: $leg, template: ($t | split(",") | if length == 1 then .[0] else . end), inputs: $in}]}
         + (if $owner == "" then {} else {inputs: {owner_run: $owner}} end)')
    dispatcher=$(jq -r '.dispatcher_session' "$INPUT")
    out=$("$KOTO" request create --with-data "$data" \
        --requested-by "$dispatcher" --coordinator-of-record "coordinate-$TOPIC" </dev/null) ||
        die 2 "koto request create failed for $TOPIC"
    req=$(printf '%s' "$out" | jq -r '.request_id // "" | strings')
    grep -Eq "$RE_REQ" <<<"$req" || die 2 "koto request create printed no usable request id"
    RETURN_PATH="$req:$leg"
    UNCLAIMED=$RETURN_PATH
    OPENED_AT=$(date -u +%s)
    # The leg as a key of the coordinator's own session (PRD R13), before any
    # holding names it. From here until the row naming it is written, an exit
    # releases the leg (release_unclaimed). It also
    # holds the dispatch's unit, when its tag (the part before the first `: `)
    # has the shape the cost capture reads, so a capture after the holding is
    # gone still finds the milestone.
    local unit
    unit=$(jq -r '.unit // "" | strings | select(length <= 200 and (test("[[:cntrl:]]") | not))' "$INPUT") || unit=""
    [[ ${unit%%: *} =~ ^[A-Za-z0-9][A-Za-z0-9\ _.#/-]{0,63}$ ]] || unit=""
    # `opened` lets the land step tell a re-brief stamp on an earlier leg of
    # the topic from one this leg superseded (board-lib.sh bl_rebriefed_round).
    local newkey
    newkey=$(jq -nc --arg r "$req" --arg l "$leg" --arg t "$TOPIC" \
        --arg tp "$templates" --argjson in "$inputs" --arg u "$unit" \
        '{request: $r, leg: $l, topic: $t, state: "open", templates: ($tp | split(",")), inputs: $in}
         + (if $u == "" then {} else {unit: $u} end)') &&
        newkey=$(dc_leg_field "$newkey" opened "$(date -u +%Y-%m-%dT%H:%M:%SZ)") &&
        dc_leg_put "$SESSION" "$req" "$leg" "$newkey" ||
        die 2 "could not write the leg key for $TOPIC's leg $RETURN_PATH"
}

# mark_leg <return-path> <state>: set the state of the leg key a return path
# names, when it has one. A leg opened before leg keys existed has none, and a
# failed write is reported, never fatal: the holding already says what
# happened, and the key only adds to it.
mark_leg() {
    local rp=$1 st=$2 key
    case "$rp" in message | '') return 0 ;; esac
    key=$(dc_leg_get "$SESSION" "${rp%%:*}" "${rp#*:}")
    case "$?" in
        0) dc_leg_put "$SESSION" "${rp%%:*}" "${rp#*:}" "$(jq -c --arg s "$st" '.state = $s' <<<"$key")" && return 0 ;;
        1) return 0 ;;
    esac
    printf '%s: could not mark the leg key for %s %s\n' "$PROG" "$rp" "$st" >&2
}

# release_unclaimed: the run is exiting with the leg UNCLAIMED names open and
# no holding naming it: a holding write that failed, or any other stop between
# open_leg and the row (shirabe#1756). Nothing would ever answer that leg, so
# its request is abandoned and its key marked spent, the same end a failed
# launch's leg gets, and stderr says what was left behind. Each step is tried
# once and a failure is reported, never fatal: the run's exit code stays the
# one it was leaving with, and a request still open is abandoned by the next
# dispatch of the topic (open_leg).
release_unclaimed() {
    local rp=$UNCLAIMED req=${UNCLAIMED%%:*} leg=${UNCLAIMED#*:} key
    UNCLAIMED=""
    if "$KOTO" request abandon-request "$req" \
        --rationale "the dispatch of $TOPIC stopped before its holding was written" </dev/null >/dev/null; then
        printf '%s: released the leg %s, which no holding names: its request %s is abandoned\n' "$PROG" "$rp" "$req" >&2
    else
        printf '%s: could not abandon request %s, which no holding names: it stays open until the next dispatch of %s abandons it\n' \
            "$PROG" "$req" "$TOPIC" >&2
    fi
    key=$(dc_leg_get "$SESSION" "$req" "$leg")
    case "$?" in
        0)
            if dc_leg_put "$SESSION" "$req" "$leg" "$(jq -c '.state = "spent"' <<<"$key")"; then
                printf '%s: the leg key for %s is marked spent\n' "$PROG" "$rp" >&2
            else
                printf '%s: could not mark the leg key for %s spent: it still reads open\n' "$PROG" "$rp" >&2
            fi
            ;;
        1) printf '%s: %s has no leg key: none was written\n' "$PROG" "$rp" >&2 ;;
        *) printf '%s: could not read the leg key for %s: it may still read open\n' "$PROG" "$rp" >&2 ;;
    esac
}

# replace_left_legs: once a holding names this dispatch's return path, end
# the topic's earlier legs that still read open (shirabe#1759). open_leg
# abandons every request still open under the topic's coordinator, and an
# earlier re-dispatch may have abandoned one without marking its key, so a
# leg key of this topic can read open with nothing left to answer it. Each
# such key whose request is no longer open is marked `replaced`, the end
# --releg gives the leg it replaces. It reads only this session's leg keys
# and this host's requests: a key of another topic or in any other state is
# never touched; one whose request is still open, or that this host's store
# doesn't hold (an imported leg, which reconcile-legs.sh ends), is left as it
# is. Every failure is reported on stderr and never fatal, as in mark_leg.
replace_left_legs() {
    local keys k req leg key
    keys=$("$KOTO" context list "$SESSION" --prefix legs/ </dev/null) &&
        keys=$(jq -r '.[]? | strings | select(test("^legs/[^/]+/[^/]+$"))' <<<"$keys") || {
        printf '%s: could not list the leg keys: an earlier leg of %s may still read open\n' "$PROG" "$TOPIC" >&2
        return 0
    }
    while IFS= read -r k; do
        [ -n "$k" ] || continue
        req=${k#legs/}
        leg=${req#*/}
        req=${req%%/*}
        [ "$req:$leg" = "$RETURN_PATH" ] && continue
        grep -Eq "$RE_REQ" <<<"$req" && grep -Eq "$DC_RE_LEG" <<<"$leg" || continue
        if ! key=$(dc_leg_get "$SESSION" "$req" "$leg"); then
            printf '%s: could not read the leg key for %s:%s\n' "$PROG" "$req" "$leg" >&2
            continue
        fi
        jq -e --arg t "$TOPIC" '.topic == $t and .state == "open"' <<<"$key" >/dev/null || continue
        request_view "$req"
        case "$?" in
            0) ;;
            1)
                printf '%s: the leg key for %s:%s reads open, but this host'"'"'s store doesn'"'"'t hold request %s: left for reconcile-legs.sh\n' \
                    "$PROG" "$req" "$leg" "$req" >&2
                continue
                ;;
            *)
                printf '%s: could not read request %s: the leg key for %s:%s may still read open\n' "$PROG" "$req" "$req" "$leg" >&2
                continue
                ;;
        esac
        if jq -e --arg l "$leg" '(.request // .) as $r
            | ($r.request_state // "open") == "open" and ($r.legs[$l].disposition // "") == "open"' <<<"$VIEW" >/dev/null; then
            printf '%s: the leg key for %s:%s reads open and its request is still open: left as it is\n' "$PROG" "$req" "$leg" >&2
            continue
        fi
        if dc_leg_put "$SESSION" "$req" "$leg" "$(jq -c '.state = "replaced"' <<<"$key")"; then
            printf '%s: the leg key for %s:%s, left open by an earlier dispatch of %s, is marked replaced\n' "$PROG" "$req" "$leg" "$TOPIC" >&2
        else
            printf '%s: could not mark the leg key for %s:%s replaced: it still reads open\n' "$PROG" "$req" "$leg" >&2
        fi
    done <<EOF
$keys
EOF
}

# leg_state <request> <leg>: how koto holds a worker's leg, one word: open
# (open, nobody attached), bound (open, the worker's session attached),
# superseded (bound, and koto says the bound session was superseded by one
# that can't answer the leg: koto's bound_superseded; a record without the
# field reads bound),
# promoted (the worker's own result), succeeded (resolved by hand as a
# success), spent (resolved otherwise: cancelled, refused at preflight; or
# abandoned, or open on a closed request), or missing (the request or the leg
# is gone). koto exits 2 for a request it doesn't hold, which reconcile-check.sh
# reads the same way; any other failed read exits 2 here. It runs in a
# command substitution, so call it as `x=$(leg_state ...) || exit 2`.
leg_state() {
    local view rc
    view=$("$KOTO" request get "$1" </dev/null)
    rc=$?
    [ "$rc" = 2 ] && { printf 'missing\n'; return 0; }
    [ "$rc" = 0 ] || die 2 "cannot read request $1 for $TOPIC"
    printf '%s' "$view" | jq -r --arg l "$2" '(.request // .) as $r | ($r.legs[$l] // null) as $g
        | if $g == null then "missing"
          elif $g.disposition == "open" and (($r.request_state // "open") == "open") then
            (if $g.bound_child == null then "open"
             elif $g.bound_superseded == true then "superseded"
             else "bound" end)
          elif $g.disposition == "resolved" and $g.result_source == "promoted" then "promoted"
          elif $g.disposition == "resolved" and (($g.result.status // "") == "success") then "succeeded"
          else "spent" end' || die 2 "koto's record of request $1 is not JSON"
}

# carry_identity <old return path>: the same worker moves from the leg <old>
# names to the one open_leg just opened (a re-leg, a re-brief, an execution
# sent), so its harness_id and dispatch_id follow it to the new key. Only a
# key of this topic is read, and only values matching their patterns are
# copied. A new worker's dispatch never comes here: its confirm writes its
# own ids (keep_identity). Failures are reported, never fatal.
carry_identity() {
    local old=$1 okey nkey f v n=0
    case "$old" in message | '') return 0 ;; esac
    case "$RETURN_PATH" in message | '') return 0 ;; esac
    okey=$(dc_leg_get "$SESSION" "${old%%:*}" "${old#*:}") || return 0
    [ "$(jq -r '.topic // "" | strings' <<<"$okey")" = "$TOPIC" ] || return 0
    nkey=$(dc_leg_get "$SESSION" "${RETURN_PATH%%:*}" "${RETURN_PATH#*:}") || {
        printf '%s: could not read the leg key for %s: the worker identity is not carried\n' "$PROG" "$RETURN_PATH" >&2
        return 0
    }
    for f in harness_id dispatch_id; do
        v=$(dc_leg_field "$okey" "$f") || v=""
        case "$f" in
            harness_id) [[ $v =~ $DC_RE_HARNESS_ID ]] || v="" ;;
            dispatch_id) [[ $v =~ $DC_RE_DISPATCH_ID ]] || v="" ;;
        esac
        [ -n "$v" ] || continue
        nkey=$(dc_leg_field "$nkey" "$f" "$v") || { n=-1; break; }
        n=1
    done
    [ "$n" = 0 ] && return 0
    [ "$n" = 1 ] && dc_leg_put "$SESSION" "${RETURN_PATH%%:*}" "${RETURN_PATH#*:}" "$nkey" && return 0
    printf '%s: could not carry the worker identity to the leg key for %s\n' "$PROG" "$RETURN_PATH" >&2
}
# rebind <input> <why> <row-jq> <need-leg>: never returns. Open the worker's new
# return path for the input's entry point, render its brief with it, and
# rewrite the holding through <row-jq> (given $rp, $ep, $mode, $d). Prints
# brief=, leg= and, when the listing finds the worker, session=. Launches
# nothing: the coordinator messages the worker's session the brief.
# LEG_IDENTITY decides what the new leg key holds: empty carries the old
# key's ids (the same worker), `none` carries nothing (a stranded leg, whose
# worker is gone), and a harness id writes that id (a handed_over leg: the
# successor's).
LEG_IDENTITY=""
rebind() {
    local input=$1 why=$2 rowjq=$3 needleg=$4 ep pos mode brief name
    ep=$(jq -r '.entry_point // "" | strings' "$input")
    pos=$(jq -r '.entry_args[0] // "" | strings' "$input")
    mode=$(dc_mode "$input")
    if [ "$needleg" = yes ] && [ "$(dispatch_leg "$ep" "$pos")" = - ]; then
        die 9 "/shirabe:$ep takes no request leg: $TOPIC has no leg to replace"
    fi
    # The brief is checked before the leg opens: a refused input opens nothing.
    bash "$HERE/render-brief.sh" --input "$input" --stdout >/dev/null
    case "$?" in
        0) ;;
        1) exit 1 ;;
        *) die 2 "rendering the brief failed" ;;
    esac
    open_leg "$ep" "$pos" "$why"
    case "$LEG_IDENTITY" in
        '') carry_identity "$(dc_rp_from_row "$(printf '%s' "$ROW" | jq -r '.return_path // "" | strings')")" ;;
        none) ;;
        *) keep_successor_identity "$LEG_IDENTITY" ;;
    esac
    brief=$(bash "$HERE/render-brief.sh" --input "$input" --workspace-root "$ROOT" --return-path "$RETURN_PATH" --targets-checked)
    case "$?" in
        0) ;;
        1) exit 1 ;;
        *) die 2 "rendering the brief failed" ;;
    esac
    write_row "$(printf '%s' "$ROW" | jq -c --arg rp "$(dc_rp_to_row "$RETURN_PATH")" --arg ep "$ep" --arg mode "$mode" --arg d "$TODAY" "$rowjq")"
    # A handover moves the holding to another worker: its identity is
    # replaced after the row is written, which keeps the identity it carries.
    case "$LEG_IDENTITY" in
        '' | none) ;;
        *) handover_identity "$LEG_IDENTITY" "${SUCC_TOPIC:-}" ;;
    esac
    mark_leg "$(dc_rp_from_row "$(printf '%s' "$ROW" | jq -r '.return_path // "" | strings')")" replaced
    printf 'brief=%s\n' "$brief"
    [ "$RETURN_PATH" = message ] || printf 'leg=%s\n' "$RETURN_PATH"
    open_step
    if name=$(find_worker); then printf 'session=%s\n' "$name"; fi
    exit 0
}

# keep_successor_identity <harness id>: the successor's harness id into the
# leg key open_leg just opened, so the parent's wait knows which session
# answers it. The id is never printed. Failures are reported, never fatal.
keep_successor_identity() {
    local key
    case "$RETURN_PATH" in message | '') return 0 ;; esac
    key=$(dc_leg_get "$SESSION" "${RETURN_PATH%%:*}" "${RETURN_PATH#*:}") &&
        key=$(dc_leg_field "$key" harness_id "$1") &&
        dc_leg_put "$SESSION" "${RETURN_PATH%%:*}" "${RETURN_PATH#*:}" "$key" && return 0
    printf '%s: could not keep the successor'"'"'s identity in the leg key for %s\n' "$PROG" "$RETURN_PATH" >&2
}

# handover_identity <harness id> <successor topic>: the holding's kept
# identity replaced whole by its successor's, so no value of the worker that
# handed over is left to pair the holding with a row that is gone. The
# session id is the result's. The dispatch id, session name and instance name
# come from the one listing row the successor's topic pairs with (rows other
# holdings keep left out), and only when wj_storable takes it: a parent field
# may name this manager or the worker that handed over (its kept session id or
# dispatch id), which is the session that dispatched the successor. With no
# such row the identity holds the session id alone. ROW gets the new identity
# too, so the session= line reads the successor. Failures are reported,
# never fatal.
SUCC_TOPIC=""
handover_identity() {
    local sid=$1 st=$2 old_sid old_did id rows claimed ans row
    old_sid=$(printf '%s' "$ROW" | jq -r '.identity.session_id // "" | strings' 2>/dev/null) || old_sid=""
    old_did=$(printf '%s' "$ROW" | jq -r '.identity.dispatch_id // "" | strings' 2>/dev/null) || old_did=""
    id=$(jq -nc -L "$HERE" --arg s "$sid" 'include "state-schema"; {session_id: $s} | identity_clean') || id='{}'
    if [ -n "$st" ] && wj_open "$WORK" "$ROOT"; then
        wj_fresh
        rows=${ALL_ROWS:-}
        [ -n "$rows" ] || rows=$(dc_record_list "$SESSION" 2>/dev/null) || rows='[]'
        claimed=$(printf '%s' "$rows" | jq -c --arg t "$TOPIC" '[.[]? | select(.worker != $t) | .identity | objects]' 2>/dev/null) || claimed='[]'
        ans=$(wj_liveness "$(jq -nc --arg t "$st" '{worker: $t}')" "$claimed") || ans=""
        row=$(printf '%s' "$ans" | jq -c 'select(.liveness == "live") | .row' 2>/dev/null) || row=""
        if [ -n "$row" ] && wj_storable "$row" "${CLAUDE_CODE_SESSION_ID:-}" "$old_sid" "$old_did"; then
            id=$(printf '%s' "$id" | jq -c --argjson r "$(wj_row_identity "$row" "$WJ_OWN_ROOT")" '$r + .') || id='{}'
        fi
    fi
    printf '%s\n' "$id" >"$WORK/identity.json"
    if bash "$DC_RECORD_HOLDING" --session "$SESSION" --topic "$TOPIC" --identity "$WORK/identity.json" >/dev/null 2>"$WORK/identity.err"; then
        ROW=$(printf '%s' "$ROW" | jq -c --argjson i "$id" 'if $i == {} then del(.identity) else .identity = $i end')
    else
        printf '%s: the successor'"'"'s identity for %s was not kept beside its holding: %s\n' "$PROG" "$TOPIC" \
            "$(head -1 "$WORK/identity.err" 2>/dev/null)" >&2
    fi
}

# --- --releg-imported -------------------------------------------------------------------------

# request_view <request>: koto's record of a request on this host, into VIEW.
# Returns 0 read, 1 this host's store doesn't hold it, 2 a failed read. koto
# answers a request its store doesn't hold with exit 2 (request_not_found),
# the code reconcile-check.sh's leg read and state-handover.sh read the
# same way.
request_view() {
    local rc
    VIEW=$("$KOTO" request get "$1" </dev/null)
    rc=$?
    [ "$rc" = 0 ] && return 0
    [ "$rc" = 2 ] && return 1
    return 2
}

# stamp_rebriefed <request>:<leg>: before a --rebrief moves the holding off
# the leg, write into the leg's key the session koto bound to it (`child`,
# from the key or else from the request) and `rebriefed`, the UTC time of the
# move. board-lib.sh's bl_rebriefed_round reads the round the worker recorded
# in that session from there once the holding names only the message path,
# so a round recorded before or after the re-brief, in the same session, is
# still found without a result block in the report. Only a key of this topic
# is stamped. Nothing here is fatal: a key that can't be stamped leaves the
# report's result block as the land step's one source, and stderr says so.
stamp_rebriefed() {
    local rp=$1 req=${1%%:*} leg=${1#*:} key child rc now
    key=$(dc_leg_get "$SESSION" "$req" "$leg")
    rc=$?
    case "$rc" in
        0) ;;
        1) printf '%s: the leg %s has no leg key: the land step reads %s'"'"'s round from its report only\n' "$PROG" "$rp" "$TOPIC" >&2; return 0 ;;
        *) printf '%s: could not read the leg key for %s: the land step reads %s'"'"'s round from its report only\n' "$PROG" "$rp" "$TOPIC" >&2; return 0 ;;
    esac
    [ "$(jq -r '.topic // "" | strings' <<<"$key")" = "$TOPIC" ] || {
        printf '%s: the leg key for %s names another worker: not stamped\n' "$PROG" "$rp" >&2; return 0; }
    child=$(dc_leg_field "$key" child) || child=
    if [ -z "$child" ] && request_view "$req"; then
        child=$(jq -r --arg l "$leg" '(.request // .) | .legs[$l].bound_child // "" | strings' <<<"$VIEW") || child=
    fi
    if [ -z "$child" ]; then
        printf '%s: no session is bound to %s: the land step reads %s'"'"'s round from its report only\n' "$PROG" "$rp" "$TOPIC" >&2
        return 0
    fi
    now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
    { key=$(dc_leg_field "$key" child "$child") && key=$(dc_leg_field "$key" rebriefed "$now") &&
        dc_leg_put "$SESSION" "$req" "$leg" "$key"; } ||
        printf '%s: could not stamp the leg key for %s: the land step reads %s'"'"'s round from its report only\n' "$PROG" "$rp" "$TOPIC" >&2
}

# restamp_rebriefed: a --rebrief of a worker already on the message path moves
# the holding's `dispatched` date, and the land step reads a stamp dated before
# it as stale. So the stamp in effect is written again, and the worker's
# session is still read. A stamp from an earlier dispatch of the topic is not
# in effect (dc_rebriefed_leg) and is left alone. Not fatal, as above.
restamp_rebriefed() {
    local key rp
    key=$(dc_rebriefed_leg "$SESSION" "$TOPIC" "$ROW")
    case "$?" in
        0) ;;
        1) return 0 ;;
        *) printf '%s: could not read the leg %s was moved off: the land step reads its round from its report only\n' "$PROG" "$TOPIC" >&2; return 0 ;;
    esac
    rp=$(jq -r '"\(.request):\(.leg)"' <<<"$key") || return 0
    stamp_rebriefed "$rp"
}

# child_facts <session>: the child session's template file and variables, from
# the header and the first initialization of its own log, as one JSON object
# {template, variables}. Returns 2 when the log can't be read.
child_facts() {
    local dir log
    dir=$("$KOTO" session dir "$1" </dev/null) || return 2
    log="$dir/koto-$1.state.jsonl"
    [ -r "$log" ] || return 2
    jq -sc '{template: (.[0].template_source_file // ""),
             variables: ([.[] | select(.type == "workflow_initialized")][0].payload.variables // {})}' "$log"
}

# bound_elsewhere <session> <pending-request> <relegged-request>: 0 when the
# session is bound to an open leg of any open request on this host other than
# this re-leg's own two (the pending new one, and the old one, which this
# host's store doesn't hold anyway). A
# request it can't read stops the run (exit 2) rather than being passed
# over: binding a session a second time is the one thing a re-leg must not do.
bound_elsewhere() {
    local list r v
    list=$("$KOTO" request list --state open </dev/null) || die 2 "koto request list failed"
    while IFS= read -r r; do
        [ -n "$r" ] && [ "$r" != "$2" ] && [ "$r" != "$3" ] || continue
        v=$("$KOTO" request get "$r" </dev/null) || die 2 "cannot read request $r to check what $1 is bound to"
        jq -e --arg c "$1" '(.request // .) | [.legs[]? | select(.disposition == "open" and .bound_child == $c)] | length > 0' <<<"$v" >/dev/null &&
            return 0
    done <<EOF
$(jq -r '(.requests // [])[] | .request_id' <<<"$list")
EOF
    return 1
}

if [ -n "$IMPORTED" ]; then
    [ "$HAVE_ROW" = 1 ] || die 9 "no holding for $TOPIC to re-leg"
    [ "$STATUS" = dispatched ] || die 9 "the holding for $TOPIC is $STATUS, not dispatched"
    RP=$(dc_rp_from_row "$(jq -r '.return_path // "" | strings' <<<"$ROW")")
    case "$RP" in message | '') die 9 "the holding for $TOPIC reports by message: it has no leg to re-leg" ;; esac
    REQ=${RP%%:*}
    LEG=${RP#*:}
    KEY=$(dc_leg_get "$SESSION" "$REQ" "$LEG")
    case "$?" in
        0) ;;
        1) die 9 "the leg $RP of $TOPIC has no leg key: no child was recorded, so it can't be re-legged" ;;
        *) die 2 "cannot read the leg key for $RP" ;;
    esac
    [ "$(jq -r '.topic // "" | strings' <<<"$KEY")" = "$TOPIC" ] ||
        die 9 "the leg key for $RP names worker [$(jq -r '.topic // ""' <<<"$KEY")], not the holding's $TOPIC"
    KSTATE=$(jq -r '.state // "" | strings' <<<"$KEY")
    CHILD=$(dc_leg_field "$KEY" child) || die 2 "the leg key for $RP is malformed"

    FROM=$(jq -r '.from // "" | strings' <<<"$KEY")
    case "$KSTATE" in
        open)
            request_view "$REQ"
            case "$?" in
                0)
                    # This host holds the leg's request. Either the holding
                    # was never moved, or a re-run finds the holding already
                    # on the new leg, whose key says where it came from: then
                    # only the old key's mark is left.
                    [ -n "$FROM" ] || die 9 "this host holds the request of $RP: $TOPIC is watched as before, not re-legged"
                    if OLD=$(dc_leg_get "$SESSION" "$FROM" "$LEG"); then
                        [ "$(jq -r '.state // ""' <<<"$OLD")" = relegged ] ||
                            dc_leg_put "$SESSION" "$FROM" "$LEG" "$(jq -c --arg n "$REQ" '.state = "relegged" | .new_request = $n' <<<"$OLD")" ||
                            die 2 "could not mark the leg key for $FROM:$LEG relegged"
                    fi
                    printf 'leg=%s\nchild=%s\n' "$RP" "$CHILD"
                    exit 0
                    ;;
                1) ;;
                *) die 2 "cannot read request $REQ" ;;
            esac
            NEW=""
            ;;
        releg-pending) NEW=$(jq -r '.new_request // "" | strings' <<<"$KEY") ;;
        *) die 9 "the leg key for $RP is $KSTATE: there is no leg to re-attach" ;;
    esac

    [ -n "$CHILD" ] || die 9 "no child session was recorded for $RP: $TOPIC can't be re-legged"
    [[ $CHILD =~ $DC_RE_SESSION ]] || die 9 "the child recorded for $RP isn't a koto session name"
    "$KOTO" session list </dev/null >"$WORK/sessions.json" || die 2 "koto session list failed"
    jq -e --arg c "$CHILD" 'any(.[]; .id == $c)' "$WORK/sessions.json" >/dev/null ||
        die 9 "the child $CHILD of $RP isn't on this host: $TOPIC can't be re-legged"

    # The declaration, recomputed from the holding's entry point: the leg it
    # answers, the templates it admits and the inputs it pins. Only the pinned
    # values come from the key, which recorded them at dispatch; the child's
    # own variables must equal them.
    EP=$(jq -r '.entry_point // "" | strings' <<<"$ROW")
    EP_LEG=$(dc_entry_field "$EP" "$DC_F_LEG") || die 9 "the holding's entry point $EP has no entry-point row"
    [ "$EP_LEG" = "$LEG" ] || die 9 "the holding's entry point $EP answers leg [$EP_LEG], not [$LEG]"
    TEMPLATES=$(dc_entry_field "$EP" "$DC_F_TEMPLATES") || die 2 "no templates for $EP"
    PINNED=$(dc_entry_field "$EP" "$DC_F_PINNED") || die 2 "no pinned inputs for $EP"
    INPUTS='{}'
    if [ "$PINNED" != - ]; then
        IFS=, read -r -a PAIRS <<<"$PINNED"
        for pair in "${PAIRS[@]}"; do
            var=${pair%%=*}
            val=$(jq -r --arg v "$var" '.inputs[$v] // "" | strings' <<<"$KEY")
            [ -n "$val" ] || die 9 "the leg key for $RP records no $var for the declaration"
            INPUTS=$(jq -c --arg k "$var" --arg v "$val" '.[$k] = $v' <<<"$INPUTS")
        done
    fi
    FACTS=$(child_facts "$CHILD") || die 2 "cannot read the log of $CHILD"
    CT=$(jq -r '.template' <<<"$FACTS")
    case ",$TEMPLATES," in
        *",$CT,"*) ;;
        *) die 9 "the child $CHILD runs template [$CT], which $EP's leg doesn't admit ($TEMPLATES)" ;;
    esac
    jq -e --argjson in "$INPUTS" '.variables as $v | all($in | to_entries[]; $v[.key] == .value)' <<<"$FACTS" >/dev/null ||
        die 9 "the child $CHILD's variables differ from the declaration $INPUTS"
    if bound_elsewhere "$CHILD" "$NEW" "$REQ"; then
        die 9 "the child $CHILD is bound to another leg on this host: $TOPIC can't be re-legged"
    fi

    # refuse_after_open <reason>: a refusal once the new request exists. The
    # request is abandoned and the old key goes back to open, so nothing is
    # left half-done and the classification can send the worker to message.
    refuse_after_open() {
        "$KOTO" request abandon-request "$NEW" --rationale "the re-leg of $TOPIC was refused" </dev/null >/dev/null ||
            printf '%s: could not abandon request %s\n' "$PROG" "$NEW" >&2
        dc_leg_put "$SESSION" "$REQ" "$LEG" "$(jq -c '.state = "open" | del(.new_request)' <<<"$KEY")" ||
            printf '%s: could not set the leg key for %s back to open\n' "$PROG" "$RP" >&2
        die 9 "$1"
    }

    # 1. The new request, written into the old key before anything is bound.
    # A pending one this host no longer holds is opened again.
    if [ -n "$NEW" ]; then
        request_view "$NEW"
        case "$?" in
            0) ;;
            1) NEW="" ;;
            *) die 2 "cannot read the pending request $NEW" ;;
        esac
    fi
    if [ -z "$NEW" ]; then
        # A request an earlier run opened under this topic and was stopped
        # before it recorded is named by no key: abandon it, so the one this
        # run opens is the topic's only open request here. The leg being
        # re-legged is never among them (this host's store doesn't hold its
        # request, which is how this run got here), and is skipped by name
        # all the same.
        LEFT=$("$KOTO" request list --coordinator-of-record "coordinate-$TOPIC" --state open </dev/null) ||
            die 2 "koto request list failed for $TOPIC"
        while IFS= read -r old; do
            [[ $old =~ $RE_REQ ]] || continue
            [ "$old" != "$REQ" ] || continue
            "$KOTO" request abandon-request "$old" --rationale "left by an interrupted re-leg of $TOPIC" </dev/null >/dev/null ||
                die 2 "could not abandon the open request $old for $TOPIC"
        done <<EOF
$(jq -r --arg c "coordinate-$TOPIC" '(.requests // [])[] | select(.coordinator_of_record == $c and .request_state == "open") | .request_id' <<<"$LEFT")
EOF
        DATA=$(jq -nc --arg leg "$LEG" --arg t "$TEMPLATES" --argjson in "$INPUTS" \
            '{legs: [{name: $leg, role: $leg, template: ($t | split(",") | if length == 1 then .[0] else . end), inputs: $in}]}')
        OUT=$("$KOTO" request create --with-data "$DATA" --requested-by "$SESSION" \
            --coordinator-of-record "coordinate-$TOPIC" </dev/null) || die 2 "koto request create failed for $TOPIC"
        NEW=$(jq -r '.request_id // "" | strings' <<<"$OUT")
        [[ $NEW =~ $RE_REQ ]] || die 2 "koto request create printed no usable request id"
        KEY=$(jq -c --arg n "$NEW" '.state = "releg-pending" | .new_request = $n' <<<"$KEY")
        dc_leg_put "$SESSION" "$REQ" "$LEG" "$KEY" || {
            "$KOTO" request abandon-request "$NEW" --rationale "the re-leg of $TOPIC could not be recorded" </dev/null >/dev/null ||
                printf '%s: could not abandon request %s\n' "$PROG" "$NEW" >&2
            die 2 "could not write the leg key for $RP"
        }
        request_view "$NEW" || die 2 "cannot read the new request $NEW"
    fi

    # 2. The child attached, unless an earlier run already did.
    BOUND=$(jq -r --arg l "$LEG" '(.request // .) | .legs[$l].bound_child // "" | strings' <<<"$VIEW")
    if [ -z "$BOUND" ]; then
        if ! "$KOTO" request attach --session "$CHILD" "$NEW" "$LEG" </dev/null >"$WORK/attach.out" 2>&1; then
            WHY=$(cut -c1-300 "$WORK/attach.out" | head -n 3)
            refuse_after_open "the attach of $CHILD to $NEW:$LEG was refused: $WHY"
        fi
    elif [ "$BOUND" != "$CHILD" ]; then
        refuse_after_open "the new request $NEW is bound to $BOUND, not $CHILD"
    fi

    # 3. The new leg's key, naming where it came from. The same worker moves,
    # so its identity comes with it (shirabe#2678): each id the old key
    # holds, when it still matches its pattern.
    HID=$(dc_leg_field "$KEY" harness_id) || HID=""
    [[ $HID =~ $DC_RE_HARNESS_ID ]] || HID=""
    DID=$(dc_leg_field "$KEY" dispatch_id) || DID=""
    [[ $DID =~ $DC_RE_DISPATCH_ID ]] || DID=""
    NEWKEY=$(jq -c --arg n "$NEW" --arg f "$REQ" --argjson in "$INPUTS" --arg t "$TEMPLATES" --arg h "$HID" --arg d "$DID" \
        '{request: $n, leg, topic, state: "open", templates: ($t | split(",")), inputs: $in, from: $f}
         + (if has("unit") then {unit} else {} end)
         + (if $h == "" then {} else {harness_id: $h} end) + (if $d == "" then {} else {dispatch_id: $d} end)' <<<"$KEY") &&
        NEWKEY=$(dc_leg_field "$NEWKEY" child "$CHILD") &&
        NEWKEY=$(dc_leg_field "$NEWKEY" opened "$(date -u +%Y-%m-%dT%H:%M:%SZ)") &&
        dc_leg_put "$SESSION" "$NEW" "$LEG" "$NEWKEY" ||
        die 2 "could not write the leg key for $NEW:$LEG"
    # 4. The holding's return path, then 5. the old key marked.
    write_row "$(jq -c --arg rp "$(dc_rp_to_row "$NEW:$LEG")" '.return_path = $rp' <<<"$ROW")"
    dc_leg_put "$SESSION" "$REQ" "$LEG" "$(jq -c '.state = "relegged"' <<<"$KEY")" ||
        die 2 "could not mark the leg key for $RP relegged"
    printf 'leg=%s:%s\nchild=%s\n' "$NEW" "$LEG" "$CHILD"
    exit 0
fi

# --- --releg ----------------------------------------------------------------------------------

if [ "$RELEG" = 1 ]; then
    [ "$HAVE_ROW" = 1 ] || die 2 "no holding for $TOPIC to re-bind"
    [ "$STATUS" = dispatched ] || die 2 "the holding for $TOPIC is $STATUS, not dispatched"
    LINKED=0
    [ -z "$(printf '%s' "$ROW" | jq -r '.pull_request // "" | strings')" ] || LINKED=1
    OLD_RP=$(dc_rp_from_row "$(printf '%s' "$ROW" | jq -r '.return_path // "" | strings')")
    case "$OLD_RP" in
        message | '') die 9 "the holding for $TOPIC reports by message: it has no leg to replace" ;;
    esac
    OLD_REQ=${OLD_RP%%:*}
    OLD_LEG=${OLD_RP#*:}
    # The spent leg, as koto holds it: open or bound is not spent, a
    # promoted result is the worker's report, and a hand-made success means
    # the work was done another way. A leg koto no longer has is missing,
    # which counts as spent.
    SPENT=$(leg_state "$OLD_REQ" "$OLD_LEG") || exit 2
    # A promoted result the owner refused at origin_hold (origin-hold.sh
    # settle wrote origin_answer refuse on the coordinator's own leg key) is
    # not the delegate's report as far as the run goes: the unit goes out on
    # a new leg, and the result stays on koto's record (shirabe#2682).
    if [ "$SPENT" = promoted ]; then
        OKEY=$(dc_leg_get "$SESSION" "$OLD_REQ" "$OLD_LEG")
        case "$?" in
            0) [ "$(dc_leg_field "$OKEY" origin_answer 2>/dev/null)" = refuse ] && SPENT=origin-refused ;;
            1) ;;
            *) die 2 "cannot read the leg key for $OLD_RP" ;;
        esac
    fi
    RELEG_WHY="the leg $OLD_RP of $TOPIC was spent before the worker reported; it is replaced"
    # A holding that links a pull request is re-legged only when its leg was
    # spent early (resolved with a result its worker's session did not
    # promote, or abandoned: koto's refused init, a retired batch's
    # cancellation) and its worker reads live (wj_liveness, through
    # find_worker). The pull request it linked stays linked: the rebind
    # rewrites only the Return path and Dispatched. Every other leg state
    # (open, bound, promoted, a hand-made success, superseded, missing) and a
    # worker gone, unread or ambiguous refuse, with nothing written.
    if [ "$LINKED" = 1 ]; then
        [ "$SPENT" = spent ] ||
            die 9 "the holding for $TOPIC links a pull request and its leg $OLD_RP is $SPENT, not spent before the worker reported: nothing to replace"
        find_worker >/dev/null
        case "$?" in
            0) ;;
            1) die 9 "the holding for $TOPIC links a pull request and its worker is gone: its leg isn't replaced" ;;
            4) die 9 "the holding for $TOPIC links a pull request and niwa is still making an instance for it: its leg isn't replaced; run this again once it's done" ;;
            3) die 9 "the holding for $TOPIC links a pull request and more than one worker pairs with it: its leg isn't replaced" ;;
            *) die 9 "the holding for $TOPIC links a pull request and its worker could not be read: its leg isn't replaced" ;;
        esac
    fi
    case "$SPENT" in
        open | bound) die 9 "the leg $OLD_RP of $TOPIC is still open: nothing to replace" ;;
        # A bound session superseded by one nobody dispatched, for any
        # worker's leg (a nested coordinator's first among them): the leg
        # can never be answered. RELEG_WHY is the rationale koto's
        # abandon-request records, and the bare word `superseded` is the one
        # the parent and the leg view read as this close (shirabe#2681), so
        # it is a value here, not prose. The new key holds no identity.
        superseded)
            RELEG_WHY=superseded
            LEG_IDENTITY=none ;;
        promoted)
            # A nested coordinator that handed over to a successor it
            # dispatched: the new leg is the successor's, its key holding the
            # successor's harness id from the result.
            HANDOVER=$("$KOTO" request get "$OLD_REQ" </dev/null | jq -r --arg l "$OLD_LEG" '(.request // .) | (.legs[$l] // {})
                | (.result.payload // {}) | if type == "object" and .outcome == "handed_over"
                  then "\(.successor // "" | strings)\t\(.successor_id // "" | strings)" else "" end' 2>/dev/null) || HANDOVER=""
            SUCC_TOPIC=${HANDOVER%%	*}
            SUCC_ID=${HANDOVER#*	}
            if [ -z "$HANDOVER" ] || ! [[ $SUCC_ID =~ $DC_RE_HARNESS_ID ]] || ! [[ $SUCC_TOPIC =~ $DC_RE_TOPIC ]]; then
                die 9 "the leg $OLD_RP of $TOPIC holds the worker's promoted result: it reported, so its leg isn't spent early"
            fi
            # The successor's id is trusted only from a result that is the
            # delegate's: leg-origin.sh confirms it, or the owner accepted it
            # at origin_hold (origin_answer accept on this leg's key).
            # Otherwise a session nobody launched could name the successor
            # the new leg's key keeps.
            if [ "$(dc_leg_field "${OKEY:-}" origin_answer 2>/dev/null)" != accept ] &&
                ! bash "$HERE/leg-origin.sh" "$SESSION" "$OLD_REQ:$OLD_LEG" --gate >/dev/null 2>&1; then
                die 9 "the leg $OLD_RP of $TOPIC was handed over by a result not confirmed as the delegate's: its successor isn't taken from it until the owner accepts it"
            fi
            RELEG_WHY="the leg $OLD_RP of $TOPIC was handed over to $SUCC_TOPIC"
            LEG_IDENTITY=$SUCC_ID
            printf 'successor=%s\n' "$SUCC_TOPIC" ;;
        succeeded) die 9 "the leg $OLD_RP of $TOPIC was resolved as a success: the work was done, so its leg isn't spent early" ;;
    esac
    # Entry point, repository and flags from the holding, as for --rebrief.
    # A coordinate lane on a leg (shirabe#2681) is re-rendered as a held lane,
    # with held_rerender and no role, so its next start continues the role its
    # record holds; any other worker renders no role field.
    jq --argjson row "$ROW" '.repo = $row.repo | .entry_point = $row.entry_point
        | .run_mode = $row.mode | .entry_args = [.entry_args[0]]
        | del(.role, .role_change_by, .held_rerender, .role_change)
        | if ($row.entry_point // "" | ltrimstr("/shirabe:")) == "coordinate" then .held_rerender = true else . end' "$INPUT" >"$WORK/releg.json" ||
        die 2 "cannot build the re-bound brief input"
    rebind "$WORK/releg.json" "$RELEG_WHY" \
        '.return_path = $rp | .dispatched = $d' yes
fi

# --- --rebrief --------------------------------------------------------------------------------

# rebrief_waiting <request> <leg>: returns when the holding's leg holds no
# waiting result, and otherwise never returns. A waiting result is the
# worker's promoted result whose payload's `question` names one question
# identity (<raiser session id>/<decision id>) or several separated by
# spaces. koto decisions history reads each: every one open, exit 9 with
# nothing written, since the unit waits on them; any closed, the unit's entry
# point runs again on a new leg (rebind, as --releg does), its brief input
# taking the holding's repository, entry point and flags and
# `answered_question` set to the closed identities, so the brief names them.
# A request or a history koto can't read exits 2, never read as no question
# or as an answer.
rebrief_waiting() {
    local view rc q id h st closed=""
    # The one identity shape (wait-target.sh RE_ID): the session id in koto's
    # name characters, its length unbounded as in state-decision.sh's
    # RE_IDENTITY, the decision id 1 to 20 digits.
    local re_id='[A-Za-z0-9][A-Za-z0-9._-]*/[0-9]{1,20}'
    view=$("$KOTO" request get "$1" </dev/null)
    rc=$?
    [ "$rc" = 2 ] && return 0
    [ "$rc" = 0 ] || die 2 "cannot read request $1 for $TOPIC"
    q=$(jq -r --arg l "$2" '(.request // .) | (.legs[$l] // {})
        | select(.disposition == "resolved" and .result_source == "promoted")
        | (.result.payload // {}) | if type == "object" then (.question // "") else "" end | strings' <<<"$view") ||
        die 2 "koto's record of request $1 is not JSON"
    [ -n "$q" ] || return 0
    if ! grep -Eq "^$re_id( $re_id)*\$" <<<"$q"; then
        printf '%s: the result on %s:%s names a question that is not an identity; re-briefed as any other\n' "$PROG" "$1" "$2" >&2
        return 0
    fi
    for id in $q; do
        h=$("$KOTO" decisions history "$id" </dev/null) ||
            die 2 "cannot read the history of question $id, which $TOPIC's result names: nothing re-briefed"
        st=$(jq -r 'if .open == true then "open" elif .open == false then "closed" else "" end' <<<"$h") || st=""
        case "$st" in
            open) ;;
            closed) closed="${closed:+$closed }$id" ;;
            *) die 2 "the history of question $id says neither open nor closed: nothing re-briefed" ;;
        esac
    done
    [ -n "$closed" ] ||
        die 9 "$TOPIC waits on question $q, still open: nothing re-briefed (the workflow submits sent: refused and waits); wait-target.sh offers its leg again once one is closed"
    jq --argjson row "$ROW" --arg q "$closed" '.repo = $row.repo | .entry_point = ($row.entry_point // "" | ltrimstr("/shirabe:"))
        | .run_mode = $row.mode | .entry_args = [.entry_args[0]]
        | del(.role, .role_change_by, .held_rerender, .role_change)
        | .answered_question = $q' "$INPUT" >"$WORK/answered.json" ||
        die 2 "cannot build the brief input for $TOPIC's answered question"
    rebind "$WORK/answered.json" "$TOPIC's question $closed was answered; its waiting run continues on a new leg" \
        '.return_path = $rp | .dispatched = $d' yes
}

if [ "$REBRIEF" = 1 ]; then
    [ "$HAVE_ROW" = 1 ] || die 2 "no holding for $TOPIC to re-brief"
    [ "$STATUS" = dispatched ] || die 2 "the holding for $TOPIC is $STATUS, not dispatched"
    # report_only: true or absent, written by the coordinator when the
    # re-brief asks the worker for a report and no change. Read here and
    # deleted from the input, so no brief renders it.
    REPORT_ONLY=$(jq -r 'if has("report_only") | not then "" elif .report_only == true then "true" else (.report_only | tojson) end' "$INPUT") ||
        die 2 "cannot read report_only from the brief input"
    case "$REPORT_ONLY" in
        '' | true) ;;
        *) printf '%s: refused: report_only: true or absent, never %s\n' "$PROG" "${REPORT_ONLY:0:40}" >&2; exit 1 ;;
    esac
    jq 'del(.report_only)' "$INPUT" >"$WORK/in.json" && mv "$WORK/in.json" "$INPUT" || die 2 "jq failed"
    # Repository and entry point come from the row, never from the report or
    # the brief input: a report is text the worker wrote.
    # Flags too: the holding's mode is the flags the worker was launched with,
    # and they become the re-brief's run mode, whatever the brief input says.
    # The role fields are settled from the row's entry point
    # (docs/designs/DESIGN-coordinator-named-roles.md, Decision 2): a held
    # coordinate lane is re-rendered with held_rerender and no role, so its
    # invocation carries no --role and its next start continues the role
    # its record holds, unless the input has role_change, which renders
    # --role <new> with --role-change-by this run's own address (the
    # reports_to above, never the input's) and --role-change-source
    # dispatcher (PRD R5). Any other entry point renders as it always has,
    # and refuses role_change.
    if [ "$(printf '%s' "$ROW" | jq -r '.entry_point // "" | strings | ltrimstr("/shirabe:")')" != coordinate ] &&
        jq -e 'has("role_change")' "$INPUT" >/dev/null; then
        printf '%s: refused: role_change: only a held coordinate lane takes it, and %s is held on /shirabe:%s\n' "$PROG" "$TOPIC" \
            "$(printf '%s' "$ROW" | jq -r '.entry_point // "" | strings')" >&2
        exit 1
    fi
    jq --argjson row "$ROW" --arg a "$ADDRESS" '.repo = $row.repo | .entry_point = $row.entry_point
        | .run_mode = $row.mode | .entry_args = [.entry_args[0]]
        | if ($row.entry_point // "" | ltrimstr("/shirabe:")) == "coordinate" then
            del(.role, .role_change_by) | .held_rerender = true
            | if has("role_change") then .role = .role_change | .role_change_by = $a else . end
          else del(.role, .role_change_by, .held_rerender) end
        | del(.role_change)' "$INPUT" >"$WORK/rebrief.json" ||
        die 2 "cannot build the re-brief input"
    ROW_RP=$(dc_rp_from_row "$(printf '%s' "$ROW" | jq -r '.return_path // "message" | strings')")
    # A waiting run: the leg holds the worker's promoted result naming the
    # question it raised. While koto reads that question open the unit waits
    # on it and nothing is re-briefed; once it is closed the unit's skill runs
    # again under a new leg, the brief naming the answered question.
    case "$ROW_RP" in
        message | '') ;;
        *) rebrief_waiting "${ROW_RP%%:*}" "${ROW_RP#*:}" ;;
    esac
    # A worker's leg carries one result, and the fix comes after it. A
    # /work-on worker can bind a new one: its fix round takes --koto-leg
    # (work-on's fix-round.sh), so it is re-legged (shirabe#2675). The input
    # gets fix_round, so its brief names that route. rebind checks the brief
    # first, so a refused input touches nothing, then open_leg abandons the
    # spent request (every request still open under the topic's coordinator)
    # and opens a new one for /work-on. rebind renders the brief with the new
    # --koto-leg, points the holding's return path at it and marks the spent
    # leg's key replaced. The fixed result then comes back through the new
    # leg, which wait_leg reads and the land step reads the round from.
    # rebind never returns.
    # A re-brief with report_only asks for a report, not a change (name the
    # pull request, send the ready report again after a pause), so it takes
    # no fix round: the worker goes to the message path below, as any other
    # entry point's does (shirabe#2731). A fix asked of that worker later
    # still needs a leg: its round is a new session, and the land step would
    # otherwise read the review round of the run the stamped key names, not
    # the fix's. So the row takes back, in memory, the leg the report-only
    # re-brief moved it off, and is re-legged from that one. The new leg
    # names its owner: the session koto bound to the spent leg, the worker's
    # run or its last round, as owner_run (open_leg), which fix-round.sh
    # checks. The session comes from the request, else from the leg's key. A
    # spent leg with neither leaves the new one unowned, and stderr says so.
    WORK_ON_FIX=""
    [ "$REPORT_ONLY" != true ] &&
        [ "$(jq -r '.entry_point // "" | strings | ltrimstr("/shirabe:")' "$WORK/rebrief.json")" = work-on ] &&
        WORK_ON_FIX=1
    if [ -n "$WORK_ON_FIX" ] && [ "$ROW_RP" = message ]; then
        STAMPED=$(dc_rebriefed_leg "$SESSION" "$TOPIC" "$ROW")
        case "$?" in
            0)
                ROW_RP=$(jq -r '"\(.request):\(.leg)"' <<<"$STAMPED") &&
                    ROW=$(jq -c --arg rp "$(dc_rp_to_row "$ROW_RP")" '.return_path = $rp' <<<"$ROW") ||
                    die 2 "cannot read the leg $TOPIC was moved off"
                ;;
            1) ;;
            *) die 2 "cannot tell whether $TOPIC was moved off a leg: nothing re-briefed" ;;
        esac
    fi
    if [ -n "$WORK_ON_FIX" ] && [ "$ROW_RP" != message ] && [ -n "$ROW_RP" ]; then
        jq '.fix_round = true' "$WORK/rebrief.json" >"$WORK/rebrief-fix.json" ||
            die 2 "cannot build the re-brief input"
        LEG_OWNER=""
        if request_view "${ROW_RP%%:*}"; then
            LEG_OWNER=$(jq -r --arg l "${ROW_RP#*:}" '(.request // .) | .legs[$l].bound_child // "" | strings' <<<"$VIEW") ||
                LEG_OWNER=""
        fi
        if [ -z "$LEG_OWNER" ] && SPENT_KEY=$(dc_leg_get "$SESSION" "${ROW_RP%%:*}" "${ROW_RP#*:}"); then
            LEG_OWNER=$(dc_leg_field "$SPENT_KEY" child) || LEG_OWNER=""
        fi
        [[ $LEG_OWNER =~ ^[A-Za-z0-9._-]+$ ]] || LEG_OWNER=""
        [ -n "$LEG_OWNER" ] ||
            printf '%s: no session is known for the spent leg %s: the new leg for %s names no owner\n' "$PROG" "$ROW_RP" "$TOPIC" >&2
        rebind "$WORK/rebrief-fix.json" "$TOPIC was re-briefed for a fix and reports on a new leg" \
            '.return_path = $rp | .dispatched = $d' no
    fi
    # Any other entry point's run has no route to a new leg once it ended, so
    # a re-briefed worker reports by message: the holding moves to the
    # message path and the spent request is abandoned. The brief says so by
    # showing the invocation without --koto-leg.
    BRIEF=$(bash "$HERE/render-brief.sh" --input "$WORK/rebrief.json" --workspace-root "$ROOT" --return-path message)
    case "$?" in
        0) ;;
        1) exit 1 ;;
        *) die 2 "rendering the brief failed" ;;
    esac
    # The holding no longer names the leg, so the land step finds the round
    # the worker recorded in its bound session through the leg's key
    # (board-lib.sh bl_rebriefed_round), stamped before the request goes.
    if [ "$ROW_RP" = message ]; then restamp_rebriefed; else stamp_rebriefed "$ROW_RP"; fi
    write_row "$(printf '%s' "$ROW" | jq -c --arg d "$TODAY" '.dispatched = $d | .return_path = "message"')"
    if [ "$ROW_RP" != message ]; then
        "$KOTO" request abandon-request "${ROW_RP%%:*}" \
            --rationale "$TOPIC was re-briefed and reports by message from here" </dev/null >/dev/null ||
            printf '%s: could not abandon the spent request %s\n' "$PROG" "${ROW_RP%%:*}" >&2
    fi
    printf 'brief=%s\n' "$BRIEF"
    exit 0
fi

# --- dispatch ---------------------------------------------------------------------------------

# send_execution: the pick the run came from, read from the session log. A
# log that can't be read exits 2 rather than reading as no send, which would
# print already-dispatched for a send that never happened.
pick_sends_execution() {
    local ent ev choice unit rc
    ent=$(bash "$HERE/coord-log.sh" entry --session "$SESSION" --state pick)
    rc=$?
    [ "$rc" = 1 ] && return 1
    [ "$rc" = 0 ] || die 2 "cannot read the session log for $TOPIC's pick"
    [ -n "$ent" ] || return 1
    ev=$(bash "$HERE/coord-log.sh" evidence --session "$SESSION" --state pick --after "${ent%% *}")
    rc=$?
    [ "$rc" = 1 ] && return 1
    [ "$rc" = 0 ] || die 2 "cannot read the session log for $TOPIC's pick"
    choice=$(printf '%s' "$ev" | jq -r '.fields.choice // "" | tostring')
    unit=$(printf '%s' "$ev" | jq -r '.fields.unit // "" | tostring')
    [ "$choice" = send_execution ] && [ "$unit" = "$TOPIC" ]
}

# What a confirmed launch still owes once its row reads `dispatched` (the ids
# beside the holding and on the leg key, the rows it replaces, the event) is
# kept in context key coord/dispatch_owed/<topic>.json before that row is
# written: niwa's output is the run's own and a cut loses it. `owed` is true
# until all of it is done. The marker names the return path and the session it
# was written for: a run confirming a listed session uses it only when both
# match, and a run on a `dispatched` holding only when the return path matches
# the row's. `launched` says whether the run that wrote it had niwa's output to
# read, not whether a worker was started: a run that confirmed the worker from
# the listing writes false.
# A marker that can't be written or read is never fatal: the worker is
# launched either way, as keep_identity treats a key it can't write.
OWED_KEY="coord/dispatch_owed/$TOPIC.json"
OWED_NAME="" FINISH=0
# owed_keep <session name>: write the marker from what this run holds.
owed_keep() {
    local had=false rm=""
    if [ -n "${LOG:-}" ] && [ -f "$LOG" ]; then had=true; fi
    if [ -n "${UNITS_FILE:-}" ] && [ -f "$UNITS_FILE" ]; then
        rm=$(jq -r 'select(.scope == "roadmap") | .name // empty | strings' "$UNITS_FILE") || rm=""
    fi
    jq -nc --argjson row "$ROW" --arg n "$1" --arg doc "$LAUNCH_DOC" --arg h "$LAUNCH_HID" --arg d "$LAUNCH_DID" \
        --argjson had "$had" --arg at "$OPENED_AT" --arg rm "$rm" '
        {owed: true, return_path: ($row.return_path // ""), name: $n, harness_id: $h, dispatch_id: $d, launched: $had,
         opened_at: $at, roadmap: $rm,
         document: (if $doc == "" then null else ($doc | fromjson
             | {dispatch_id, session_name, instance_name, session_id, workspace_root}) end)}' >"$WORK/owed.json" &&
        "$KOTO" context add "$SESSION" "$OWED_KEY" --from-file "$WORK/owed.json" </dev/null >/dev/null ||
        printf '%s: could not keep what the dispatch of %s owes: a run cut from here on loses it\n' "$PROG" "$TOPIC" >&2
}
# owed_load [<session name>]: take what the marker holds as this run's own
# launch reported it. 1 when nothing is owed for this row (and this session).
owed_load() {
    "$KOTO" context get "$SESSION" "$OWED_KEY" </dev/null >"$WORK/owed.json" 2>/dev/null || return 1
    jq -e --argjson row "$ROW" --arg n "${1:-}" '.owed == true and .return_path == ($row.return_path // "")
        and ($n == "" or .name == $n)' "$WORK/owed.json" >/dev/null || return 1
    OWED_NAME=$(jq -r '.name' "$WORK/owed.json")
    LAUNCH_DOC=$(jq -c '.document // empty' "$WORK/owed.json")
    LAUNCH_HID=$(jq -r '.harness_id' "$WORK/owed.json")
    LAUNCH_DID=$(jq -r '.dispatch_id' "$WORK/owed.json")
    OPENED_AT=$(jq -r '.opened_at' "$WORK/owed.json")
    UNITS_FILE="$WORK/owed-units.json"
    jq -c 'if .roadmap == "" then {} else {scope: "roadmap", name: .roadmap} end' "$WORK/owed.json" >"$UNITS_FILE"
    # niwa's output, down to the one line read from it after the launch.
    if [ "$(jq -r '.launched' "$WORK/owed.json")" = true ]; then
        LOG="$WORK/niwa.out"
        if [ -n "$LAUNCH_HID" ]; then printf 'Dispatched session %s\n' "$LAUNCH_HID"; fi >"$LOG"
    fi
    return 0
}
# owed_paid: nothing is owed any more. Left standing, the marker only has the
# next run of this dispatch do the same steps again.
owed_paid() {
    [ -s "$WORK/owed.json" ] || return 0
    jq -c '{owed: false, return_path}' "$WORK/owed.json" >"$WORK/paid.json" &&
        "$KOTO" context add "$SESSION" "$OWED_KEY" --from-file "$WORK/paid.json" </dev/null >/dev/null ||
        printf '%s: could not mark the dispatch of %s as done\n' "$PROG" "$TOPIC" >&2
}

# record_entry <text>: an entry in the record that says what this run didn't
# do, written once for the same text. A failure is reported, never fatal: the
# message on stderr says the same.
record_entry() {
    printf '%s\n' "$1" >"$WORK/entry.txt"
    if bash "$HERE/state-entry.sh" --session "$SESSION" --list 2>/dev/null |
        jq -e --arg t "$1" 'any(.[]; (.text // "" | rtrimstr("\n")) == $t)' >/dev/null 2>&1; then
        return 0
    fi
    bash "$HERE/state-entry.sh" --session "$SESSION" --text-file "$WORK/entry.txt" >/dev/null 2>"$WORK/entry.err" ||
        printf '%s: the record got no entry for this: %s\n' "$PROG" "$(head -1 "$WORK/entry.err")" >&2
}

# stood_before: whether $TOPIC's worker was launched before this redispatch,
# which only a holding on the message path is: any other gets a new topic.
stood_before() { [ -z "$CHECK_WHY" ] && [ "$CHECK_CHOICE" = redispatch ] && [ "$CHECK_HELD" = dispatched ]; }

# say_stood: that worker stands, and this run launched nobody.
say_stood() {
    local text="nobody was launched: $TOPIC was dispatched before this redispatch and reports by message, so its worker stands as it was"
    record_entry "$text"
    printf '%s: %s. Submit dispatched: paused. When that worker is gone, mark it with state-holding.sh --session %s --topic %s --strand and choose redispatch again\n' \
        "$PROG" "$text" "$SESSION" "$TOPIC" >&2
}

# already_dispatched: why this run launched nobody, with the answer to submit.
already_dispatched() {
    local RP SST
    RP=$(dc_rp_from_row "$(printf '%s' "$ROW" | jq -r '.return_path // "" | strings')")
    if [ "$CHECK_OLD" = 1 ] && [ "$RP" != message ] && [ -n "$RP" ]; then
        # The check that passed this redispatch kept the old topic.
        # Its worker may be one this visit launched, so only one that
        # stopped with no success to take in is handed on.
        SST=$(leg_end "${RP%%:*}" "${RP#*:}") || exit 2
        wj_open "$WORK" "$ROOT" || :
        case "$SST" in succeeded | missing) ;; *)
            if wj_jobs_finished "$(wj_holding_of "$TOPIC" "$(dc_record_list "$SESSION")")"; then
                record_entry "nobody was launched: the worker of $TOPIC stopped, and its topic isn't dispatched twice, so the unit goes out under a new topic"
                die 3 "nobody was launched: the worker of $TOPIC stopped, and a topic is never dispatched twice. Submit dispatched: failed, then choose redispatch for $TOPIC again: the check gives the unit a new topic, and its message names it"
            fi ;;
        esac
    fi
    if [ -n "$CHECK_WHY" ]; then
        # The check gave this topic because nothing had it yet, so the
        # worker it has now was launched since, in this visit. `held`
        # is the status of the topic it replaced.
        printf '%s: %s was launched by an earlier run in this same visit, and this run launched nobody: submit dispatched: sent\n' "$PROG" "$TOPIC" >&2
    elif stood_before; then
        say_stood
    else
        printf '%s: %s is dispatched already, and this run launched nobody: submit dispatched: sent only when an earlier run in this same visit launched it, else dispatched: paused\n' "$PROG" "$TOPIC" >&2
    fi
}

# --- the handover of a stopped worker's unit (step 4a) ------------------------------
#
# The holding `continues` names is still `dispatched` on a request leg. Its
# worker is replaced only when it's known to have stopped, and nothing of it
# is lost or left able to answer:
#
#   handover_check   reads only, before anything is written: the leg holds no
#                    success the wait hasn't taken in, its request is no other
#                    holding's, the unit's pull request isn't merged, the
#                    worker's job on this machine is finished, and its koto
#                    runs left no question this run can't carry
#   handover_make    just before the new leg opens: the job is read again,
#                    the open questions are carried to this run, the old
#                    request is abandoned as superseded and the old row is
#                    stranded. A run cut anywhere in it finds each finished
#                    step done and goes on
#
# From there the old row is a stranded one like any other. The old branch and
# instance aren't touched, nor the old koto runs beyond their questions: one
# may get this run as its dispatcher, when koto carries none without it.

# hand_refused <why>: the handover stops, exit 10, with nothing launched.
hand_refused() {
    # The entry leaves the new topic out: each redispatch gets another one, and
    # the same reason is entered once.
    record_entry "nobody was launched: unit [$UNIT_IN] was to be taken over from $CONTINUES, but $1"
    die 10 "nobody was launched: $TOPIC was to take over unit [$UNIT_IN] from $CONTINUES, but $1; submit dispatched: paused"
}

# hand_stopped: the old worker's job on this machine has finished. A holding
# that pairs with no job here is no proof: a worker on another machine, or
# one whose row doesn't say where it runs, reads the same.
hand_stopped() {
    wj_jobs_finished "$HAND_HOLDING"
    case "$?" in
        0) return 0 ;;
        1) [ "$WJ_JOBS_SEEN" = 0 ] ||
               hand_refused "the session of $CONTINUES still runs on this machine, or two sessions could be it. One that ended its turn and sits idle counts as running: stop it with niwa stop <its session name>, or let it finish, then choose redispatch again"
           # The redispatch of a stranded holding doesn't look for these.
           HAND_STANDS=""
           if hand_sessions; then hand_questions --check || :; hand_standing; fi
           hand_refused "no session of $CONTINUES is found on this machine, and it may still run on another one. Stop it there first. Once you know that it's stopped, $([ "$HAND_TAKEN" = 1 ] || printf 'end its leg with koto request abandon-request %s --rationale superseded, ' "${HAND_RP%%:*}")mark the holding with state-holding.sh --session $SESSION --topic $CONTINUES --strand, and choose redispatch again${HAND_STANDS:+. Before that, a new worker can't open the work while these of the old one stand:$HAND_STANDS Ending a run you didn't open is for your reviewer to decide}" ;;
        *) hand_refused "whether the session of $CONTINUES still runs can't be read on this machine. Choose redispatch again once claude agents --json --all answers" ;;
    esac
}

# hand_unwritten <list>: always 1. A line missing from a list here would hide
# a run, and with it a question.
hand_unwritten() { HAND_WHY="dispatch-worker.sh can't write its list $1"; return 1; }

# hand_sessions: the koto runs the old worker left, one name per line in
# $WORK/hand.sessions: the one koto bound to its leg, and those that ran in
# its instance, and with them the runs of the workers before it
# (hand_inherited), which are all that's read for a holding on the message
# path. A run the store doesn't hold is left out, since koto lists no
# question for it; stderr says so when it is the leg's or an earlier worker's.
hand_sessions() {
    local d root iname
    : >"$WORK/hand.sessions" || hand_unwritten hand.sessions || return 1
    HAND_CHILD=""
    hand_inherited || return 1
    case "$HAND_RP" in message | '') return 0 ;; esac
    if request_view "${HAND_RP%%:*}"; then
        # A re-briefed worker that stopped before it took its new leg is bound
        # to none; the request names its run (open_leg).
        HAND_CHILD=$(jq -r --arg l "${HAND_RP#*:}" '(.request // .) | .legs[$l].bound_child // .inputs.owner_run // "" | strings' <<<"$VIEW") || HAND_CHILD=""
    fi
    if [ -n "$HAND_CHILD" ]; then
        if [ -d "$KOTO_SESSIONS/$HAND_CHILD" ]; then
            printf '%s\n' "$HAND_CHILD" >>"$WORK/hand.sessions" || hand_unwritten hand.sessions || return 1
        else
            printf "%s: koto's store on this machine doesn't hold %s, the run of %s, so no question of it is looked for\n" "$PROG" "$HAND_CHILD" "$CONTINUES" >&2
        fi
    fi
    set --
    while IFS= read -r d; do [ -z "$d" ] || set -- ${1+"$@"} "$d"; done < <(wj_instance_dirs "$HAND_HOLDING")
    if [ $# -eq 0 ]; then
        # The instance is gone from the disk; its kept path still says which
        # runs were its own.
        root=$(jq -r '.identity.workspace_root // "" | strings' <<<"$HAND_HOLDING") || root=""
        iname=$(jq -r '.identity.instance_name // "" | strings' <<<"$HAND_HOLDING") || iname=""
        case "$iname" in */* | '' | . | ..) ;; *) [ -z "$root" ] || set -- "$root/$iname" ;; esac
    fi
    [ -d "$KOTO_SESSIONS" ] || return 0
    [ -r "$KOTO_SESSIONS" ] && [ -x "$KOTO_SESSIONS" ] || return 1
    # A run ac_koto_find can't read is skipped without a word, and may be the
    # old worker's.
    HAND_WHY=$(ac_koto_unread "$WORK" "$KOTO_SESSIONS")
    [ -z "$HAND_WHY" ] || return 1
    [ $# -gt 0 ] || return 0
    ac_koto_find "$WORK" "$KOTO_SESSIONS" "$@" || hand_unwritten koto.dirs || return 1
    while IFS= read -r d; do
        [ -z "$d" ] || printf '%s\n' "${d##*/}" >>"$WORK/hand.sessions" || hand_unwritten hand.sessions || return 1
    done <"$WORK/koto.dirs"
    sort -u -o "$WORK/hand.sessions" "$WORK/hand.sessions" || hand_unwritten hand.sessions
}

# hand_inherited: the runs of the workers $CONTINUES itself took over from,
# added to $WORK/hand.sessions. hand_keep wrote their names when $CONTINUES was
# dispatched, in this session or in one it carries, which a carry doesn't copy
# them from, so the sessions before this one are looked through too.
hand_inherited() {
    local s todo seen=" " key="coord/handover/$CONTINUES.json" more
    todo=$SESSION
    while [ -n "$todo" ]; do
        s=${todo%%[[:space:]]*}
        case "$todo" in *[[:space:]]*) todo=${todo#*[[:space:]]} ;; *) todo="" ;; esac
        case "$seen" in *" $s "*) continue ;; esac
        [ -n "$s" ] || continue
        seen="$seen$s "
        if "$KOTO" context get "$s" "$key" </dev/null >"$WORK/inherited.json" 2>/dev/null; then
            jq -r '.sessions[] | strings | select(test("^[A-Za-z0-9][A-Za-z0-9._-]*$"))' "$WORK/inherited.json" >"$WORK/inherited" 2>/dev/null || return 1
            while IFS= read -r s; do
                if [ -d "$KOTO_SESSIONS/$s" ]; then
                    printf '%s\n' "$s" >>"$WORK/hand.sessions" || hand_unwritten hand.sessions || return 1
                else
                    printf "%s: koto's store on this machine doesn't hold %s, the run of a worker before %s, so no question of it is looked for\n" "$PROG" "$s" "$CONTINUES" >&2
                fi
            done <"$WORK/inherited"
            return 0
        fi
        ! "$KOTO" context exists "$s" "$key" </dev/null >/dev/null 2>&1 || return 1
        # A run the store no longer holds reads as continuing none.
        more=$(bash "$HERE/state-read.sh" --predecessors --session "$s" 2>"$WORK/pred.err" </dev/null) || {
            HAND_WHY="the runs that $s continues can't be read ($(head -c 300 "$WORK/pred.err" | tr '\n' ' ' | sed 's/ *$//'))"
            return 1
        }
        todo="$todo $(tr '\n' ' ' <<<"$more")"
    done
}

# hand_keep: the names of the runs read for this handover, kept for the next
# one, before the row that says $TOPIC took over.
hand_keep() {
    [ -s "$WORK/hand.sessions" ] || return 0
    jq -Rnc --arg c "$CONTINUES" '{continues: $c, sessions: [inputs | select(. != "")]}' "$WORK/hand.sessions" >"$WORK/handover.json" &&
        "$KOTO" context add "$SESSION" "coord/handover/$TOPIC.json" --from-file "$WORK/handover.json" </dev/null >/dev/null ||
        die 2 "the runs of the workers before $TOPIC couldn't be kept, so nothing was launched; run this again"
}

# hand_questions [--check]: the open questions of those runs, carried to this
# run by the code the teardown uses (teardown-questions.sh), or, with
# --check, only read. One that waits on a person stops it either way. 1 when
# it refused, with its lines in HAND_WHY, or didn't end with its last line, so
# that some may be missing. Its reads get the time left before the launch.
hand_questions() {
    local rc left last=done
    [ -s "$WORK/hand.sessions" ] || return 0
    HAND_READ=1
    left=$((HAND_BY - SECONDS))
    [ "$left" -ge 1 ] || { HAND_WHY=$HAND_LATE; return 1; }
    [ "$left" -le 540 ] || left=540
    [ $# -eq 0 ] || last=check
    sort -u -o "$WORK/hand.sessions" "$WORK/hand.sessions" || hand_unwritten hand.sessions || return 1
    : >"$WORK/questions.out" || hand_unwritten questions.out || return 1
    # shellcheck disable=SC2046 # one session name per line, checked by the script
    KOTO="$KOTO" TEARDOWN_READS_SECS="$left" bash "$HERE/teardown-questions.sh" ${1+"$1"} --no-person --to "$SESSION" \
        --reason "the worker $CONTINUES stopped and $TOPIC takes over its unit, so the question moves to $SESSION, which dispatched it" \
        $(cat "$WORK/hand.sessions") >"$WORK/questions.out" 2>"$WORK/questions.err" </dev/null
    rc=$?
    case "$rc $(tail -n 1 "$WORK/questions.out")" in
        "0 teardown-questions: $last "*) return 0 ;;
        "0 "*) HAND_WHY="teardown-questions.sh ended without its last line, so some may be missing"; return 1 ;;
        "74 "*) HAND_WHY="teardown-questions.sh can't write its list questions.out"; return 1 ;;
    esac
    HAND_WHY=$(grep '^left ' "$WORK/questions.out" | tr '\n' ' ')
    HAND_WHY="$HAND_WHY$(sed -n 's/^teardown-questions: refused: //p' "$WORK/questions.out" | tail -1)"
    ! grep -q '^left [^ ]* waiting on person:' "$WORK/questions.out" ||
        HAND_WHY="$HAND_WHY. Once they have answered, or the question is closed, choose redispatch again: the new brief then names the answer"
    [ -n "$HAND_WHY" ] || HAND_WHY="teardown-questions.sh failed: $(head -c 300 "$WORK/questions.err" | tr '\n' ' ')"
    case "$HAND_WHY" in
        # The seconds it names differ from run to run, and an entry is made once.
        *" seconds for all of koto's reads were over"*)
            printf '%s: %s\n' "$PROG" "$HAND_WHY" >&2
            HAND_WHY=$HAND_LATE ;;
        *" seconds and was stopped"*) HAND_WHY="$HAND_WHY. Running this again is safe" ;;
    esac
    return 1
}
# hand_in_time: right before the launch of a dispatch that read those
# questions. Its limit is cut by what went past HAND_FREE.
HAND_READ=0
HAND_LATE="the $HAND_BY seconds a handover has before its launch were over. Nothing is lost, and running this again is safe"
hand_in_time() {
    [ "$HAND_READ" = 1 ] || return 0
    [ "$SECONDS" -lt "$HAND_BY" ] || hand_refused "$HAND_LATE"
    [ "$SECONDS" -le "$HAND_FREE" ] || DEADLINE=$((DEADLINE + HAND_FREE - SECONDS))
}

# hand_names: whether the new worker can open its runs, read after
# hand_questions --check and before anything is written. koto keys a run on its
# name alone, and /deliver, /execute and the other topic-named skills open the
# old worker's names again: koto refuses a live run to another instance
# (origin_mismatch), and one that ended while a question it raised is open
# (holds_question). Which names the new worker's skills will open isn't known
# here, so every live run and every open question counts, one koto might not
# refuse included. Ending a run this session didn't open isn't this session's
# to do, so the refusal sends that to its reviewer. A new /work-on worker is
# told in its brief to name its run `<the old run>_2` when the name is taken
# (the line added with the stranded branch, below), and /coordinate's opener
# takes its run over, so neither is held here. A holding stranded before this
# doesn't come through here and is dispatched as it always was. hand_standing
# names what stands, in HAND_STANDS, and itself refuses only when koto can't
# say whether a run has ended.
hand_standing() {
    local s v log live="" open
    HAND_STANDS=""
    case "$(jq -r '.entry_point // "" | strings | ltrimstr("/shirabe:")' "$INPUT")" in work-on | coordinate) return 0 ;; esac
    while IFS= read -r s; do
        [ -n "$s" ] || continue
        # An anchor stands for the harness session; no skill opens it by name.
        for log in "$KOTO_SESSIONS/$s"/koto-*.state.jsonl; do
            [ "$(head -1 "$log" 2>/dev/null | jq -r '.kind // ""' 2>/dev/null)" != anchor ] || continue 2
        done
        v=$("$KOTO" status "$s" </dev/null 2>/dev/null | jq -r 'if (.is_terminal | type) == "boolean" then .is_terminal else empty end' 2>/dev/null)
        case "$v" in
            true) ;;
            # koto status reads a cancelled run as not finished; its log says.
            false) jq -e 'select(.type == "workflow_cancelled")' "$log" >/dev/null 2>&1 || live="$live${live:+, }$s" ;;
            *) hand_refused "koto can't read its worker's run $s, so whether a new worker could open the work can't be told. Run this again once koto status $s answers" ;;
        esac
    done <"$WORK/hand.sessions"
    open=$(sed -n -e 's/^open \([^ ]*\) waiting on .*/\1/p' -e 's/^left \([^ ]*\) waiting on .*/\1/p' "$WORK/questions.out" 2>/dev/null | sort -u | tr '\n' ' ')
    open=${open% }
    HAND_STANDS="${live:+ its live runs: $live.}${open:+ its open questions: $open.}"
}
hand_names() {
    hand_standing
    [ -n "$HAND_STANDS" ] || return 0
    hand_refused "a new worker can't open the work while these of the old one stand:$HAND_STANDS Ending a run you didn't open is for your reviewer to decide: put that need to them, naming each, and run this again, or choose redispatch again, once none stands${HAND_WHY:+. About the questions: $HAND_WHY}"
}

# hand_set: the holding CONTINUES names, as the reads below take it.
hand_set() {
    HAND_HOLDING=$(wj_holding_of "$CONTINUES" "$ALL_ROWS")
    HAND_RP=$(dc_rp_from_row "$(jq -r --arg c "$CONTINUES" '[.[] | select(.worker == $c)][0].return_path // "" | strings' <<<"$ALL_ROWS")")
}

# leg_end <request> <leg>: leg_state's word, with a promoted success read as
# `succeeded`; a promoted result that says otherwise stays `promoted`.
leg_end() {
    local st
    st=$(leg_state "$1" "$2") || exit 2
    if [ "$st" = promoted ]; then
        request_view "$1" || die 2 "cannot read request $1"
        [ "$(jq -r --arg l "$2" '(.request // .) | .legs[$l].result.status // ""' <<<"$VIEW")" != success ] || st=succeeded
    fi
    printf '%s\n' "$st"
}

# hand_taken: the wait took the leg's result in already, so it's never
# offered again (wait-target.sh's taken_legs).
hand_taken() {
    if "$KOTO" context get "$SESSION" taken_legs </dev/null >"$WORK/taken" 2>/dev/null; then
        grep -Fqx -- "$HAND_RP" "$WORK/taken"
        return
    fi
    ! "$KOTO" context exists "$SESSION" taken_legs </dev/null >/dev/null 2>&1 ||
        hand_refused "whether the result on its leg $HAND_RP was taken in can't be read. Run this again"
    return 1
}

# hand_merged: a unit whose pull request is merged has landed, so nobody is
# sent to do it again. The read runs in a subshell, since board-lib.sh and
# this script share names.
hand_merged() {
    local row why
    row=$(jq -c --arg c "$CONTINUES" '[.[] | select(.worker == $c)][0]' <<<"$ALL_ROWS") || die 2 "the holdings are not JSON"
    why=$(. "$HERE/board-lib.sh"; . "$HERE/unit-prs.sh"; up_merged_now "$row"; rc=$?; printf '%s' "$UP_WHY"; exit "$rc")
    case $? in
        0) hand_refused "its pull request $why is merged, so there's nothing left to hand on. At wait, submit event off-path for unit $CONTINUES: that settles the holding from what GitHub says" ;;
        1) ;;
        *) hand_refused "whether its pull request is merged can't be told: $why. Choose redispatch again once GitHub answers" ;;
    esac
}

HAND_TAKEN=0
handover_check() {
    local st req=${HAND_RP%%:*} leg=${HAND_RP#*:} live why=""
    st=$(leg_end "$req" "$leg") || exit 2
    case "$st" in
        succeeded)
            # A success taken in and then judged not done (a failed check, a
            # conflict) leaves work that a stopped worker won't do.
            hand_taken || hand_refused "its leg $HAND_RP holds a success: its worker's work is done, and the wait takes that result in"
            HAND_TAKEN=1 ;;
        missing) hand_refused "koto on this machine doesn't hold its leg $HAND_RP, so whether its worker answered can't be told. Hand the unit on from the machine that does" ;;
    esac
    live=$(jq -r --arg r "$req" --arg c "$CONTINUES" '[.[] | select(.dispatch_status != "stranded" and .worker != $c)
        | select((.return_path // "" | strings | ltrimstr("leg ") | split(":")[0]) == $r) | .worker // "" | strings] | join(" ")' <<<"$ALL_ROWS") ||
        die 2 "the holdings are not JSON"
    [ -z "$live" ] || hand_refused "its leg $HAND_RP is on a request the live holding $live also names, and closing it would end that holding's leg"
    wj_open "$WORK" "$ROOT" || :
    hand_merged
    hand_stopped
    hand_sessions || hand_refused "${HAND_WHY:-koto's session store $KOTO_SESSIONS can't be read}, so whether its worker left an open question can't be told. Run this again once it can be read"
    hand_questions --check || why=$HAND_WHY
    hand_names
    [ -z "$why" ] || hand_refused "a question its worker left can't move here: $why"
}

handover_make() {
    hand_stopped
    hand_questions || hand_refused "a question its worker left can't move here: $HAND_WHY"
    abandon_stranded_legs
    [ "$HAND_TAKEN" = 1 ] || mark_leg "$HAND_RP" spent
    bash "$DC_RECORD_HOLDING" --session "$SESSION" --topic "$CONTINUES" --strand >/dev/null 2>"$WORK/strand.err"
    case "$?" in
        0) ;;
        10) die 8 "the record refused the write for $CONTINUES (no open record, or a directed transition in the run log)" ;;
        *) die 2 "$CONTINUES couldn't be marked stranded, so nothing was launched: $(head -1 "$WORK/strand.err"). Run this again" ;;
    esac
    ALL_ROWS=$(dc_record_list "$SESSION") || die 2 "reading the holdings failed after $CONTINUES was stranded; run this again"
}

# grant_ok: ends a run whose grant was refused (grant_refused) where there is
# no launched worker left to finish.
grant_ok() { [ "$GRANT_REFUSED" = 0 ] || exit 1; }
grant_finishes() {
    [ "$GRANT_REFUSED" = 0 ] ||
        printf '%s: %s was launched by a run cut before it finished: what that run owed is done now, and nothing is launched or passed on\n' "$PROG" "$TOPIC" >&2
}
# The holding is read again under "read the holding", after grant_refused
# read it: a row gone in between leaves nothing to finish.
[ -n "$STATUS" ] || grant_ok
case "$STATUS" in
    dispatched)
        PHASE=$(printf '%s' "$ROW" | jq -r '.phase // "" | strings')
        if [ "$PHASE" = scoping-ahead ] && pick_sends_execution; then
            grant_ok
            # The execution's brief input, never the scoping's again.
            [ "$(jq -r '.phase // "" | strings' "$INPUT")" = executing ] ||
                { printf '%s: send_execution for %s: brief_input.json must be the execution'"'"'s (phase executing)\n' "$PROG" "$TOPIC" >&2; exit 1; }
            [ "$(jq -r '.entry_point // "" | strings' "$INPUT")" != "$(printf '%s' "$ROW" | jq -r '.entry_point // "" | strings')" ] ||
                { printf '%s: send_execution for %s: brief_input.json names the scoping entry point again\n' "$PROG" "$TOPIC" >&2; exit 1; }
            # A worker still attached to its scoping leg is still scoping:
            # its leg would be abandoned under it.
            SRP=$(dc_rp_from_row "$(printf '%s' "$ROW" | jq -r '.return_path // "" | strings')")
            case "$SRP" in
                message | '') ;;
                *) SST=$(leg_state "${SRP%%:*}" "${SRP#*:}") || exit 2
                   [ "$SST" = bound ] &&
                       die 9 "send_execution for $TOPIC: its worker is still attached to its scoping leg $SRP" ;;
            esac
            # The holding's unit and repository stay the holding's.
            jq --argjson row "$ROW" '.unit = $row.unit | .repo = $row.repo' "$INPUT" >"$WORK/execution.json" ||
                die 2 "cannot build the execution's brief input"
            rebind "$WORK/execution.json" "$TOPIC is sent its execution; its scoping leg is done" \
                '.entry_point = $ep | .mode = $mode | .phase = "executing" | .return_path = $rp | .dispatched = $d' no
        fi
        # An earlier run may have been cut after this row was written: what it
        # still owed is done below, once the stranded row it replaces is read.
        if owed_load; then
            FINISH=1
            grant_finishes
        else
            grant_ok
            already_dispatched
            printf 'already-dispatched\n'
            exit 0
        fi
        ;;
    dispatch-failed)
        die 3 "the dispatch of $TOPIC already failed; dispatch the unit under a new topic: submit dispatched: failed, then redispatch, and the check gives one"
        ;;
    stranded)
        die 3 "$TOPIC is stranded; dispatch the unit under a new topic: submit dispatched: failed, then redispatch, and the check gives one"
        ;;
esac

ENTRY=$(jq -r '.entry_point // "" | strings' "$INPUT")
REPO=$(jq -r '.repo // "" | strings' "$INPUT")

# leg_started <return path>: whether the leg of a row left dispatching shows
# that its worker started. Exit 0: the leg was bound or resolved. Exit 1: it is
# open and nobody bound it. Exit 2: it can't say, because the request can't be
# read, isn't held here, or ended with the leg unbound, or the answer leaves
# out who bound it (koto always says, null for nobody). leg_state can't answer
# this: its `spent` covers a refused leg and one abandoned unbound alike, and a
# failed read ends the run.
leg_started() {
    local view
    view=$("$KOTO" request get "${1%%:*}" </dev/null) || return 2
    case "$(printf '%s' "$view" | jq -r --arg l "${1#*:}" '(.request // .) as $r | $r.legs[$l] as $g
        | if $g == null then "unknown"
          elif $g.bound_child != null or $g.disposition == "resolved" then "started"
          elif $g.disposition == "open" and ($g | has("bound_child")) and ($r.request_state // "open") == "open" then "open"
          else "unknown" end' 2>/dev/null)" in
        started) return 0 ;;
        open) return 1 ;;
        *) return 2 ;;
    esac
}

# confirm <session name>: the worker launched. With no name (a leg that shows
# its worker started, and no session to name) no identity is kept, so stderr
# says a result the worker's session promotes will wait for the owner
# (origin_hold), and it prints already-dispatched.
confirm() {
    owed_keep "$1"
    write_row "$(with_status "$ROW" dispatched)"
    after_dispatched "$1"
    if [ -n "$1" ]; then
        printf 'session=%s\n' "$1"
    else
        printf "%s: the leg %s shows %s's worker started, so the row reads dispatched; its session isn't known, so a result it promotes will wait for the owner to accept it\n" "$PROG" "$RETURN_PATH" "$TOPIC" >&2
        printf 'already-dispatched\n'
    fi
    exit 0
}
# confirm_by_leg: confirm for a resumed row whose leg shows that its worker
# started, though no session of it can be named from the listing. The cut run's
# owed marker names it when that run got as far as writing one.
confirm_by_leg() {
    OWED_NAME=""
    owed_load || :
    grant_finishes
    confirm "$OWED_NAME"
}
# after_dispatched <session name>: everything a confirmed launch does once its
# row reads `dispatched`; with no name there is no identity to keep. Each step
# can be done again without harm but the event, which goes last: a run cut
# between it and the marker sends it twice, where the other order would lose it.
after_dispatched() {
    [ -z "$1" ] || keep_identity "$1"
    clear_rework "$(printf '%s' "$ROW" | jq -r '.unit // ""')"
    clear_follow_up "$(printf '%s' "$ROW" | jq -r '.unit // ""')"
    retire_stranded
    send_dispatched
    owed_paid
}
# keep_identity: write the launched worker's identity into the leg key its
# holding names (shirabe#2678), before the run exits, so the key holds it
# before the coordinator reaches wait_leg: harness_id, the id niwa's
# `Dispatched session` line names, and dispatch_id, the dispatch id of the
# listing row when the confirm came from the listing (compared by
# dc_rebriefed_leg).
# Each is kept only when it matches DC_RE_HARNESS_ID or DC_RE_DISPATCH_ID;
# any other value is kept as absent and never printed. A launch whose output
# has no `Dispatched session` line is reported, and its key keeps no harness
# id. A resumed run has no niwa output to read, unless it finishes an owed
# marker, from which owed_load rebuilds the one line read here. A holding on the message path
# has no key, and a key that can't be read or written is reported, never
# fatal: the worker is launched either way. A launch that printed niwa's
# niwa.dispatch/v1 document (--json) gives both ids from its `session` object
# instead, and its dispatch id, session name, instance name, session id and
# workspace root go beside the holding too (state-holding.sh --identity), on
# either return path; a write that fails is reported the same way.
#
# An older niwa with no --json (or a confirm from the listing) gives the same
# identity another way: the session id from the `Dispatched session` line,
# the session name the confirm names (<name>), the dispatch id and instance
# name from the one listing row whose session_name is exactly that name, never
# a row matching only the topic, and the workspace root the dispatch ran from.
# A value it can't find is left out (identity_clean drops an empty one), so the
# holding keeps what is known and nothing in its place.
keep_identity() {
    local name=${1:-} rp hid="" did="" key rc doc
    doc=$LAUNCH_DOC
    if [ -n "${LOG:-}" ] && [ -f "$LOG" ]; then
        hid=$LAUNCH_HID
    fi
    # niwa's document names the worker whole: its five values go beside the
    # holding (state-holding.sh --identity, which keeps those that hold their
    # shape), so every reader pairs the holding with niwa's listing by them.
    # An identity with nothing in it is no file at all, which the write below
    # skips as it skips an empty one.
    if [ -n "$doc" ]; then
        printf '%s' "$doc" | jq -c '{dispatch_id, session_name, instance_name, session_id, workspace_root}
            | with_entries(select(.value | type == "string")) | if . == {} then empty else . end' \
            >"$WORK/identity.json" || rm -f "$WORK/identity.json"
    else
        # The listing row named exactly by the confirmed session name: the
        # one find_worker kept when it names it, else one fresh read. The
        # build checks the kept row itself, so the usual case, a kept row
        # that names it, costs one jq: with a name to match, a missing,
        # unreadable or other row exits non-zero (3 for a row that doesn't
        # match), and only then is the listing read again and the identity
        # built from what that read paired.
        identity_build() {
            jq -nc -L "$HERE" --arg n "$name" --arg h "$hid" --arg r "$ROOT" --arg need "${1:-}" \
                --argjson row "$( [ -f "$WORK/listed.json" ] && printf '%s' "$(<"$WORK/listed.json")" || echo null)" 'include "state-schema";
                (($row | type) == "object" and $row.session_name == $n) as $m
                | if $need == "1" and ($m | not) then "no kept row\n" | halt_error(3) else . end
                | {session_name: $n, session_id: $h, workspace_root: $r}
                + (if $m then {dispatch_id: $row.dispatch_id, instance_name: $row.name} else {} end)
                | identity_clean | if . == {} then empty else . end' >"$WORK/identity.json" 2>/dev/null
        }
        if [ -n "$name" ] && ! { [ -f "$WORK/listed.json" ] && identity_build 1; }; then
            [ ! -e "$WORK/listed.json" ] || rm -f "$WORK/listed.json"
            if wj_open "$WORK" "$ROOT"; then
                wj_fresh
                wj_listing "$WJ_OWN_ROOT" >/dev/null
                [ "$WJ_OUTCOME" = good ] &&
                    jq -c --arg n "$name" '[.[] | objects | select(.session_name == $n)] | if length == 1 then .[0] else empty end' \
                        "$WJ_LISTING" >"$WORK/listed.json" 2>/dev/null && [ -s "$WORK/listed.json" ] || rm -f "$WORK/listed.json"
            fi
            identity_build || rm -f "$WORK/identity.json"
        elif [ -z "$name" ]; then
            identity_build || rm -f "$WORK/identity.json"
        fi
    fi
    if [ -s "$WORK/identity.json" ]; then
        bash "$DC_RECORD_HOLDING" --session "$SESSION" --topic "$TOPIC" --identity "$WORK/identity.json" >/dev/null 2>"$WORK/identity.err" ||
            printf '%s: the worker identity for %s was not kept beside its holding: %s\n' "$PROG" "$TOPIC" \
                "$(head -1 "$WORK/identity.err" 2>/dev/null)" >&2
    fi
    rp=$(dc_rp_from_row "$(printf '%s' "$ROW" | jq -r '.return_path // "" | strings')")
    case "$rp" in message | '') return 0 ;; esac
    if [ -n "${LOG:-}" ] && [ -f "$LOG" ]; then
        if [ -z "$hid" ]; then
            printf '%s: niwa printed no harness id for %s: its leg key keeps no worker identity\n' "$PROG" "$TOPIC" >&2
        elif ! [[ $hid =~ $DC_RE_HARNESS_ID ]]; then
            printf '%s: niwa printed a harness id for %s that is not a session id: it is not kept\n' "$PROG" "$TOPIC" >&2
            hid=""
        fi
    fi
    # The document names the dispatch id; otherwise it is the exact row's
    # above. A listing that can't be read, or has no row of that name, leaves
    # the dispatch id absent.
    if [ -n "$doc" ]; then
        did=$LAUNCH_DID
    elif [ -f "$WORK/listed.json" ]; then
        did=$(jq -r '.dispatch_id // "" | strings' "$WORK/listed.json") || did=""
    elif [ -n "${LOG:-}" ]; then
        printf '%s: niwa listing gave no row for %s: its leg key keeps no dispatch id\n' "$PROG" "$TOPIC" >&2
    fi
    [[ $did =~ $DC_RE_DISPATCH_ID ]] || did=""
    [ -n "$hid$did" ] || return 0
    key=$(dc_leg_get "$SESSION" "${rp%%:*}" "${rp#*:}")
    rc=$?
    if [ "$rc" = 0 ]; then
        { [ -z "$hid" ] || key=$(dc_leg_field "$key" harness_id "$hid"); } &&
            { [ -z "$did" ] || key=$(dc_leg_field "$key" dispatch_id "$did"); } &&
            dc_leg_put "$SESSION" "${rp%%:*}" "${rp#*:}" "$key" && return 0
    elif [ "$rc" = 1 ]; then
        printf '%s: %s has no leg key: its worker identity is not kept\n' "$PROG" "$rp" >&2
        return 0
    fi
    printf '%s: could not write the worker identity into the leg key for %s\n' "$PROG" "$rp" >&2
}
# send_dispatched: the dispatched event (the header's step 7), from what the
# run already holds: the holding row, the leg this run opened, niwa's output,
# the listing row find_worker or find_session kept, and coord/pick.json. It
# reads nothing new.
# Each field the run doesn't have is left out, and the helper runs as a child
# with no stream of this script's, its status ignored, so the confirm's output
# and exit code are the same whatever it does. A resumed run that finds its
# worker listed reaches confirm with UNITS_FILE and LOG unset, unless owed_load
# set them from an owed marker (LOG only when the cut run had niwa's output);
# a run finishing an owed marker on a `dispatched` holding has them the same
# way and reaches this through after_dispatched alone.
RE_MILESTONE_TAG='^[A-Za-z0-9][A-Za-z0-9 _.#/-]{0,63}$'
RE_ISSUE_REF='^[A-Za-z0-9_-][A-Za-z0-9_.-]*/[A-Za-z0-9_-][A-Za-z0-9_.-]*#[1-9][0-9]*$'
send_dispatched() {
    local rp unit ep repo mode req="" leg="" tag ms="" name roadmap="" ws="" wd="" slug kv f words w
    f=() words=()
    # One read of the row; a value that isn't a string, or holds a control
    # character, reads as empty.
    IFS=$'\037' read -r rp unit ep repo mode <<EOF
$(printf '%s' "$ROW" | jq -r '[.return_path, .unit, .entry_point, .repo, .mode]
    | map(if type == "string" and (test("[[:cntrl:]]") | not) then . else "" end) | join("\u001f")' 2>/dev/null)
EOF
    rp=$(dc_rp_from_row "$rp")
    case "$rp" in
        message | '') ;;
        *) req=${rp%%:*} leg=${rp#*:} ;;
    esac
    # The milestone: the Unit cut at its first `: `, when that has a tag's
    # shape and isn't an issue reference.
    tag=${unit%%: *}
    if [[ $tag =~ $RE_MILESTONE_TAG ]] && ! [[ $tag =~ $RE_ISSUE_REF ]]; then ms=$tag; fi
    if [ -n "${UNITS_FILE:-}" ] && [ -f "$UNITS_FILE" ]; then
        name=$(jq -r 'select(.scope == "roadmap") | .name // empty | strings' "$UNITS_FILE") || name=""
        [ -z "$name" ] || roadmap="ROADMAP-$name"
    fi
    if [ -n "$LAUNCH_DOC" ]; then
        ws=$LAUNCH_HID
        wd=$LAUNCH_DID
    else
        if [ -n "${LOG:-}" ] && [ -f "$LOG" ]; then
            ws=$(sed -n 's/^Dispatched session //p' "$LOG" | head -1)
        fi
        if [ -f "$WORK/listed.json" ]; then
            wd=$(jq -r '.dispatch_id // "" | strings' "$WORK/listed.json") || wd=""
        fi
    fi
    slug=$(dc_scope_slug "$SESSION") || slug=""
    # The row's mode is its flags (`--auto --no-merge`); the event carries them
    # as one name, `auto:no-merge`, since a value starting `--` is dropped.
    # Plain bash: paste isn't among the tools this script may run.
    read -ra words <<<"$mode" || :
    mode=""
    for w in ${words[@]+"${words[@]}"}; do
        w=${w#"${w%%[!-]*}"}
        [ -z "$w" ] || mode=${mode:+$mode:}$w
    done
    for kv in "unit.request=$req" "unit.requested_at=$OPENED_AT" "unit.leg=$leg" "unit.topic=$TOPIC" \
        "unit.scope_slug=$slug" "unit.koto_session=$SESSION" "unit.roadmap=$roadmap" "unit.milestone=$ms" \
        "unit.entry_point=$ep" "unit.repo=$repo" "unit.mode=$mode" "unit.worker_session=$ws" "unit.worker_dispatch=$wd"; do
        [ -n "${kv#*=}" ] && f+=("$kv")
    done
    bash "$EMIT" event --scope unit-cost --kind dispatched --koto-dir "$ROOT" ${f[@]+"${f[@]}"} </dev/null >/dev/null 2>&1 || :
}
# retire_stranded: remove the stranded row this dispatch replaced, the one its
# brief input names in `continues` (STRANDED holds it, or nothing). Another
# topic's stranded row on the same unit is never touched. The new worker is
# already launched, so a failed removal is reported, not fatal: the row stays
# stranded, which nothing dispatches or watches, until it is removed with the
# command the report names.
retire_stranded() {
    local old first
    [ -n "${STRANDED:-}" ] && [ "$STRANDED" != '[]' ] || return 0
    while IFS= read -r old; do
        [ -n "$old" ] || continue
        # A dispatch of $old cut before it got here left the row it replaced.
        first=$("$KOTO" context get "$SESSION" "coord/given/$old.json" </dev/null 2>/dev/null | jq -r '.continues // "" | strings' 2>/dev/null) || first=""
        [ -z "$first" ] || ! jq -e --arg f "$first" 'any(.[]; .worker == $f and .dispatch_status == "stranded")' <<<"${ALL_ROWS:-[]}" >/dev/null 2>&1 ||
            bash "$DC_RECORD_HOLDING" --session "$SESSION" --topic "$first" --retire >/dev/null 2>&1 ||
            printf '%s: the stranded row %s stands; remove it with state-holding.sh --session %s --topic %s --retire\n' "$PROG" "$first" "$SESSION" "$first" >&2
        bash "$DC_RECORD_HOLDING" --session "$SESSION" --topic "$old" --retire >/dev/null 2>"$WORK/retire.err" ||
            printf '%s: %s is dispatched, but the stranded row %s stands (%s); remove it with state-holding.sh --session %s --topic %s --retire\n' \
                "$PROG" "$TOPIC" "$old" "$(head -1 "$WORK/retire.err")" "$SESSION" "$old" >&2
    done <<EOF
$(jq -r '.[].worker' <<<"$STRANDED")
EOF
}
# clear_rework <unit cell>: a milestone a changes-needed verdict or a reopen sent back
# carries a rework row until a worker is dispatched for it, whose brief
# quoted the row (render-brief.sh); the dispatch confirmed, the row goes.
# The worker is already launched, so a failed removal is reported, not
# fatal: the row stays and the next brief for the unit quotes it again.
clear_rework() {
    local item
    item=$(jq -r --arg u "$1" '[(.work // [])[] | select(.kind == "rework") | .item as $x
        | select($x == $u or ($u | startswith($x + ": ")))][0].item // empty' "$WORK/state.json") || item=""
    [ -n "$item" ] || return 0
    bash "$DC_RECORD_STATE" --session "$SESSION" --done "$item" --kind rework >/dev/null 2>"$WORK/rework.err" ||
        printf '%s: %s is dispatched, but its rework row stands (%s); remove it with state-stored-set.sh --session %s --done "%s" --kind rework\n' \
            "$PROG" "$TOPIC" "$(head -1 "$WORK/rework.err")" "$SESSION" "$item" >&2
}
# names_scope <next>: whether a follow-up row's next step is a /scope
# invocation, by its leading word (/shirabe:scope or /scope), never a
# substring anywhere in the text.
names_scope() {
    local first
    read -r first _ <<<"$1"
    [ "$first" = /shirabe:scope ] || [ "$first" = /scope ]
}
# unit_rule: sets UNIT_HOST and UNIT_DEFS, what pick-facts.sh pairs a Unit
# cell with a unit by. The host is coord/pick.json's, as read for the gate, or
# read here on a resumed dispatch, which skips the gate. UNIT_DEFS starts a jq
# program: tag_key is state-common.sh's JQ_TAG_KEY, taken in a subshell, since
# sourcing that file here would reset this script's KOTO from KOTO_BIN;
# unit_key($h) is a cell's key. A cell may be the tag alone or `<tag>:
# <title>`, an issue `#12` or `<host>#12`, and `Feature 2` is a renamed
# roadmap's `Milestone 2` (dc_unit_forms and pick-facts.sh's header), so two
# cells are compared by unit_key and never as text. UNIT_UNREAD is 1 when the
# key can't be read, unless koto says it isn't there (exit 1): with no host the
# two spellings of an issue read as two units, so nothing is launched on it
# (pick_read).
unit_rule() {
    local pick rc
    UNIT_UNREAD=0
    if [ -s "$WORK/pick.json" ]; then pick=$(cat "$WORK/pick.json")
    elif ! pick=$(ctx coord/pick.json 2>/dev/null </dev/null); then
        pick='{}' rc=0
        "$KOTO" context exists "$SESSION" coord/pick.json </dev/null >/dev/null 2>&1 || rc=$?
        [ "$rc" = 1 ] || UNIT_UNREAD=1
    fi
    UNIT_HOST=$(printf '%s' "$pick" | jq -er 'objects | .host // "" | strings' 2>/dev/null) || { UNIT_HOST="" UNIT_UNREAD=1; }
    UNIT_DEFS=$(PROG=$PROG; . "$HERE/state-common.sh" >/dev/null 2>&1; printf '%s' "$JQ_TAG_KEY")'
        def unit_key($h): (split(": ")[0] // "") | (if $h != "" and startswith($h + "#") then .[($h | length):] else . end) | tag_key;'
}
pick_read() {
    [ "$UNIT_UNREAD" = 0 ] ||
        die 2 "nobody was launched: coord/pick.json, the units pick_facts listed, can't be read, so whether another holding has unit [$UNIT_IN] can't be told. Run this again once koto context get $SESSION coord/pick.json answers"
}
# clear_follow_up <unit cell>: a unit whose landed explore recommended /scope
# carries a follow-up row naming /scope. A holding's Work row at phase
# scoping doesn't take that row (state-stored-set.sh), so a /scope dispatch
# it names removes it here once confirmed; left standing, the record would
# still name /scope as the unit's next step after that step was dispatched,
# until the scope's own merge writes its execution follow-up. As with
# clear_rework, a failed removal is reported, not fatal.
#
# The row is found the way pick-facts.sh found the follow_up the gate let
# through: by tag_key, or by the pick's host prefixed to either side (an
# issue unit `#12` and its row `acme/widgets#12`). A narrower match would
# admit the dispatch and then leave the row standing.
clear_follow_up() {
    local row item
    [ "$ENTRY" = scope ] || return 0
    unit_rule
    row=$(jq -c --arg u "$1" --arg h "$UNIT_HOST" "$UNIT_DEFS"'
        ($u | split(": ")[0]) as $tag
        | [(.work // [])[] | select(.kind == "follow-up") | .item as $x
           | select(($x | tag_key) == ($tag | tag_key) or ($h != "" and (($h + $x) == $tag or $x == ($h + $tag))))][0] // empty' \
        "$WORK/state.json") || row=""
    [ -n "$row" ] || return 0
    names_scope "$(printf '%s' "$row" | jq -r '.next // ""')" || return 0
    item=$(printf '%s' "$row" | jq -r '.item')
    bash "$DC_RECORD_STATE" --session "$SESSION" --done "$item" --kind follow-up >/dev/null 2>"$WORK/follow-up.err" ||
        printf '%s: %s is dispatched, but its follow-up row stands (%s); remove it with state-stored-set.sh --session %s --done "%s" --kind follow-up\n' \
            "$PROG" "$TOPIC" "$(head -1 "$WORK/follow-up.err")" "$SESSION" "$item" >&2
}

# A unit whose earlier worker was stranded (state-holding.sh --strand) goes
# out again under this new topic, and the brief input names the stranded
# topic it continues in `continues`. The brief names that row's branch and
# last pushed head, so the new worker continues from what was pushed, and
# that row alone is retired once this one is dispatched (PRD R15;
# shirabe#732). A report from the retired topic then matches no holding. A
# unit can hold more than one topic, so a stranded row is taken only by the
# dispatch that names it (shirabe#1588): with no `continues`, STRANDED is
# empty and no stranded row is named or retired. On a new dispatch a
# `continues` naming no stranded holding of the unit is refused here, before
# anything is written; a resumed `dispatching` run already wrote its row, and
# may already have retired the one it continues, so it takes what it finds.
ALL_ROWS=$(dc_record_list "$SESSION")
case "$?" in
    0) ;;
    10) die 8 "the record refused the read for $TOPIC (no open record, or a directed transition in the run log)" ;;
    *) die 2 "reading the holdings failed" ;;
esac
UNIT_IN=$(jq -r '.unit // ""' "$INPUT")
CONTINUES_BAD=""
jq -e '(.continues // "") | type == "string"' "$INPUT" >/dev/null || CONTINUES_BAD=1
CONTINUES=$(jq -r '.continues // "" | strings' "$INPUT")
STRANDED='[]'
[ -n "$UNIT_IN" ] || [ -n "$STATUS" ] || die 1 "refused: brief_input.json names no unit; give it the unit pick_facts listed"
unit_rule
[ -n "$STATUS" ] || pick_read
if [ -n "$CONTINUES" ]; then
    STRANDED=$(jq -c --arg u "$UNIT_IN" --arg c "$CONTINUES" --arg h "$UNIT_HOST" "$UNIT_DEFS"'
        [.[] | select(.dispatch_status == "stranded" and (.unit | unit_key($h)) == ($u | unit_key($h)) and .worker == $c)]' <<<"$ALL_ROWS") ||
        die 2 "the holdings are not JSON"
fi
# The holding of a worker on a leg that stopped, taken over by this dispatch
# (step 4a); it joins STRANDED here, and is stranded before the leg opens.
HANDOVER=0
if [ -z "$STATUS" ] && [ -n "$CONTINUES" ] && [ "$CONTINUES" != "$TOPIC" ] && [ "$STRANDED" = '[]' ]; then
    STRANDED=$(jq -c --arg u "$UNIT_IN" --arg c "$CONTINUES" --arg h "$UNIT_HOST" "$UNIT_DEFS"'
        [.[] | select(.dispatch_status == "dispatched" and (.unit | unit_key($h)) == ($u | unit_key($h)) and .worker == $c
            and (.return_path // "" | strings | startswith("leg ")))]' <<<"$ALL_ROWS") || die 2 "the holdings are not JSON"
    [ "$STRANDED" = '[]' ] || HANDOVER=1
fi
if [ -z "$STATUS" ]; then
    [ -z "$CONTINUES_BAD" ] ||
        die 1 "refused: brief_input.json's continues is not a string; name the stranded topic this dispatch continues, or leave it out"
    if [ -n "$CONTINUES" ]; then
        dc_valid_topic "$CONTINUES" ||
            die 1 "refused: continues [$CONTINUES] is not a valid topic, so it names no stranded holding of unit [$UNIT_IN]"
        [ "$CONTINUES" != "$TOPIC" ] ||
            die 1 "refused: continues [$CONTINUES] is this dispatch's own topic; a dispatch continues the stranded holding of another topic on unit [$UNIT_IN]"
        [ "$STRANDED" != '[]' ] ||
            die 1 "refused: continues [$CONTINUES] names no stranded holding of unit [$UNIT_IN], nor one dispatched on a request leg$(jq -r --arg c "$CONTINUES" --arg u "$UNIT_IN" --arg h "$UNIT_HOST" \
                "$UNIT_DEFS"'[.[] | select(.worker == $c)][0] // empty | if (.unit | unit_key($h)) != ($u | unit_key($h)) then " (its unit is [\(.unit)])" else " (it is \(.dispatch_status) on \(.return_path))" end' <<<"$ALL_ROWS"); name a topic the record shows so on that unit, or leave continues out"
    fi
fi
# unit_held: a redispatch launches nobody while another holding of the unit
# may have a worker, whatever topic it named and whichever steps were cut
# before. It reads the holdings themselves, as this run just read them, and
# comes before the first write. Not counted: the holding taken over, a
# stranded one, and one whose dispatch failed, which never had a worker. A
# redispatch that takes over nothing doesn't pass a stranded one either: its
# branch would be left behind. The stranded one can always be redispatched
# itself, whether its branch is there, is gone or was never recorded, and a
# redispatch whose input names it in `continues` isn't held. A first dispatch
# isn't held here either.
unit_held() {
    local held other st who branch
    [ "$CHECK_CHOICE" = redispatch ] || [ -n "$CONTINUES" ] || return 0
    pick_read
    held=$(jq -r --arg u "$UNIT_IN" --arg t "$TOPIC" --arg c "$CONTINUES" --arg h "$UNIT_HOST" "$UNIT_DEFS"'
        [.[] | select(.worker != $t and .worker != $c and (.unit | unit_key($h)) == ($u | unit_key($h)) and .dispatch_status != "dispatch-failed")]
        | ([.[] | select(.dispatch_status != "stranded")] + (if $c == "" then . else [] end))[0] // empty
        | "\(.worker) \(.dispatch_status)"' <<<"$ALL_ROWS") || die 2 "the holdings are not JSON"
    [ -n "$held" ] || return 0
    other=${held%% *} st=${held#* }
    who=$(wj_holding_of "$other" "$ALL_ROWS" | jq -r '.identity.session_name // "" | strings') || who=""
    record_entry "nobody was launched: unit [$UNIT_IN] is held by $other"
    if [ "$st" = stranded ]; then
        branch=$(jq -r --arg o "$other" '[.[] | select(.worker == $o) | .branch // "" | strings][0] // ""' <<<"$ALL_ROWS") || branch=""
        [ -n "$branch" ] && branch="its branch $branch" || branch="what it left, since the record holds no branch of it"
        die 10 "nobody was launched: unit [$UNIT_IN] was held by $other, which is stranded, and this redispatch doesn't take it over. Submit dispatched: paused, then choose redispatch for $other: its new worker is told to go on from $branch"
    fi
    die 10 "nobody was launched: unit [$UNIT_IN] is held by $other ($st), whose worker is ${who:-not named in the record}. Submit dispatched: paused; if that worker is the one to replace, choose redispatch for $other then"
}
# unit_same: a run that resumes a dispatch launches only on the unit of the row
# it wrote. The brief is written again for each run, and the worker would do
# what it names while the row holds another unit. A row that names no unit
# holds none, and is dispatched as before.
unit_same() {
    local unit
    unit=$(jq -r '.unit // "" | strings' <<<"$ROW") || die 2 "the holding of $TOPIC is not JSON"
    [ -n "$unit" ] || return 0
    pick_read
    jq -ne --arg r "$unit" --arg u "$UNIT_IN" --arg h "$UNIT_HOST" "$UNIT_DEFS"'($r | unit_key($h)) == ($u | unit_key($h))' >/dev/null ||
        die 1 "refused: $TOPIC was to be dispatched for unit [$unit], and brief_input.json now names unit [$UNIT_IN]. Correct the unit in brief_input.json and run this again"
}
# A resumed dispatch is held only where it would launch, below: its own worker
# may be there already.
[ -n "$STATUS" ] || unit_held

# The runs and questions of a worker on a leg, and of the workers before it. A
# stranded one's are read too: an earlier run may have been cut after it
# stranded the row. A run that resumes a dispatch says what it can't read, and
# stops only where it would launch (HAND_UNREAD), since a worker already
# launched has its brief.
HAND_RP=message HAND_CHILD="" HAND_WHY="" HAND_QUESTIONS="" HAND_ANSWERED="" HAND_UNREAD=""
if [ "$STRANDED" != '[]' ]; then
    hand_set
    if [ "$HANDOVER" = 1 ]; then
        handover_check
    else
        : >"$WORK/questions.out"
        if ! hand_sessions || ! hand_questions --check; then
            [ -n "$HAND_WHY" ] || HAND_WHY="the session store of koto can't be read"
            HAND_UNREAD="a question its worker left can't be read or moved here: $HAND_WHY"
            [ -n "$STATUS" ] || hand_refused "$HAND_UNREAD"
            printf '%s: the open questions of %s could not be read: %s\n' "$PROG" "$CONTINUES" "$HAND_WHY" >&2
        fi
    fi
    if [ -s "$WORK/questions.out" ]; then
        HAND_QUESTIONS=$(sed -n 's/^open \([^ ]*\) waiting on .*/\1/p' "$WORK/questions.out" | tr '\n' ' ')
        HAND_QUESTIONS=${HAND_QUESTIONS% }
        HAND_ANSWERED=$(sed -n 's/^answered \([^ ]*\) by .*/\1/p' "$WORK/questions.out" | tr '\n' ' ')
        HAND_ANSWERED=${HAND_ANSWERED% }
        [ -z "$HAND_ANSWERED" ] ||
            printf '%s: a person answered what the worker %s asked and no run has used the answer, so the brief names it: %s\n' "$PROG" "$CONTINUES" "$HAND_ANSWERED" >&2
    fi
fi
if [ "$STRANDED" != '[]' ]; then
    jq --argjson s "$STRANDED" --arg run "$HAND_CHILD" --arg qs "$HAND_QUESTIONS" --arg as "$HAND_ANSWERED" '(if $qs != "" then .open_questions = $qs else . end)
        | (if $as != "" then .answered_questions = $as else . end) | .decisions = ((.decisions // []) + [$s[]
        | ((.pushed_head // "") | if . == "" then null else . end) as $p
        | ((.verified_head // "") | if . == "" then null else . end) as $v
        | {decision: ("This unit was held by worker " + .worker + ", which was stranded: continue from its branch "
            + (if (.branch // "") == "" then "(it recorded none)" else "`" + .branch + "`" end)
            + (if ($p // $v) != null then ", last pushed head `" + ($p // $v) + "`" else ", with no pushed head recorded" end)
            + ", rather than starting over."
            + (if $run != "" then " Its koto run `" + $run + "` isn\u0027t yours: don\u0027t attach to it, resume it or remove it by hand. Where your skill lets you name your own run and that name is taken, use `" + $run + "_2`; where it doesn\u0027t, open yours as your skill says, and if koto refuses the name, stop and report the refusal." else "" end)),
           by: "the coordinator'"'"'s record"}])' "$INPUT" >"$WORK/in.json" && mv "$WORK/in.json" "$INPUT" ||
        die 2 "cannot add the stranded worker's branch to the brief input"
fi

if [ "$FINISH" = 1 ]; then
    after_dispatched "$OWED_NAME"
    already_dispatched
    printf 'already-dispatched\n'
    exit 0
fi

open_step
if [ "$STATUS" = dispatching ]; then
    RETURN_PATH=$(dc_rp_from_row "$(printf '%s' "$ROW" | jq -r '.return_path // "" | strings')")
    NAME=$(find_worker)
    case "$?" in
        0)
            if ! worker_recorded; then
                case "$RETURN_PATH" in
                    message | '') ;;
                    *) ! leg_started "$RETURN_PATH" || confirm_by_leg ;;
                esac
                die 6 "an earlier run left $TOPIC dispatching and $(unsettled "$WORK/listed.json")"
            fi
            # The marker, when the run that launched it got that far, still holds
            # the ids niwa printed; the listing alone names no harness id.
            owed_load "$NAME" || :
            grant_finishes
            confirm "$NAME"
            ;;
        1)
            # No worker listed now doesn't say none ran: one may have started,
            # finished and been swept since. The leg says so when it was bound
            # or resolved, and the row is settled as dispatched, for the leg's
            # result or reconcile's missing-worker path to take on. An open,
            # unbound leg, or a holding on the message path, which keeps no
            # trace, is launched on again when nothing at all is listed.
            case "$RETURN_PATH" in
                message | '') ;;
                *)
                    leg_started "$RETURN_PATH"
                    case "$?" in
                        0) confirm_by_leg ;;
                        1) ;;
                        *) grant_ok
                           die 6 "an earlier run left $TOPIC dispatching, niwa lists no worker for it, and its leg $RETURN_PATH can't be read or ended unbound, so whether one ran is unknown. Run this again if koto failed; otherwise $(by_hand)" ;;
                    esac
                    ;;
            esac
            grant_ok
            [ ! -s "$WORK/left.json" ] || die 6 "an earlier run left $TOPIC dispatching and $(unsettled "$WORK/left.json")"
            unit_same
            unit_held
            [ -z "$HAND_UNREAD" ] || hand_refused "$HAND_UNREAD"
            # One raised since the cut moves here too, before the launch.
            hand_questions || hand_refused "a question its worker left can't move here: $HAND_WHY"
            ;;
        4) die 6 "an earlier run left $TOPIC dispatching and niwa is still making an instance for it; run this again once it's done" ;;
        3) die 6 "an earlier run left $TOPIC dispatching and two or more listed sessions pair with it (ambiguous), so it can't be settled; run this again once niwa list shows only its worker" ;;
        *) die 6 "an earlier run left $TOPIC dispatching and niwa list can't be read to settle it" ;;
    esac
else
    NAME=$(find_worker)
    case "$?" in
        0)
            worker_recorded || die 5 "niwa lists $(listed_rows "$WORK/listed.json"), and whether its worker started is unknown: nothing launched beside it; use another topic, or run this again once it's gone"
            die 5 "a live session already uses $TOPIC: $NAME"
            ;;
        1) refuse_half_removed ;;
        4) die 5 "niwa is still making an instance for $TOPIC: nothing launched beside it; run this again once it's done" ;;
        # Two rows pair with the topic: one of them may be its worker, so
        # nothing is launched beside it.
        3) die 5 "two or more listed sessions pair with $TOPIC (ambiguous): nothing launched beside them" ;;
        *) die 2 "niwa list can't be read to check $TOPIC is free" ;;
    esac
    RETURN_PATH=""
fi

# The unit becomes the holding's Unit cell, and pick finds a unit's holding
# only by the forms pick-facts.sh reads, so render-brief.sh --units refuses
# any other form against the units pick_facts listed in this pass
# (coord/pick.json, which only pick-facts.sh writes, as pick_facts' action).
# A new dispatch with no coord/pick.json exits 2. A resumed dispatch's
# holding already records its unit, so it isn't checked again.
UNITS_FILE=""
if [ "$STATUS" != dispatching ]; then
    UNITS_FILE="$WORK/pick.json"
    ctx coord/pick.json >"$UNITS_FILE" || die 2 "cannot read coord/pick.json, the units pick_facts listed"
    # The unit pick listed under one of its forms (dc_unit_forms' rule) and
    # what pick_facts said holds it; pick's `paused` already lets a go-ahead's
    # unit through a pause on all. A unit pick didn't list falls back to
    # paused_all; render-brief.sh refuses it below anyway.
    jq -c --arg u "$(jq -r '.unit // ""' "$INPUT")" '
        (.host // "") as $h
        | [.units[]? | .unit as $x | select($x == $u or ($u | startswith($x + ": ")) or ($h != "" and ($h + $x) == $u))][0] as $m
        | {paused: (if $m == null then (.paused_all // null) else ($m.paused // null) end),
           awaiting: ($m.awaiting // null), follow_up: ($m.follow_up // null), verdict_owed: ($m.verdict_owed // false),
           unit: ($m.unit // null), issue: ($m.issue // null),
           unpaired: ($m != null and ($m | has("issue")) and $m.issue == null)}' "$UNITS_FILE" >"$WORK/unit-facts.json" \
        || die 2 "coord/pick.json is not pick_facts' JSON"
    # A roadmap unit that records no issue reaches no worker: pick lists it
    # as unpaired and never offers it, and this is the backstop. Only an
    # explicit null refuses (key presence, never `// null`), so a discipline
    # or assigned unit, which has no `issue` key, dispatches as before.
    if jq -e '.unpaired == true' "$WORK/unit-facts.json" >/dev/null; then
        # The roadmap path only fills the refusal's way forward; a failed read
        # keeps its diagnostics in the work dir and the line names <roadmap>.
        RM_PATH=$(bash "$DC_COORD_LOG" vars --session "$SESSION" 2>"$WORK/roadmap-vars.err" \
            | jq -r '.ROADMAP // "" | strings' 2>>"$WORK/roadmap-vars.err") || RM_PATH=""
        [[ $RM_PATH =~ $RE_ROADMAP ]] || RM_PATH="<roadmap>"
        printf '%s: refused: unit %s has no issue; run roadmap-issues.sh ensure %s\n' "$PROG" \
            "$(jq -r '.unit' "$WORK/unit-facts.json")" "$RM_PATH" >&2
        exit 1
    fi
    # The brief names no milestone issue: the issue lives with its roadmap
    # and closes through sync, never through the worker's pull request. Any
    # `issue` the caller gave is dropped from the brief input
    # (docs/designs/DESIGN-milestone-issue-placement.md, Decision 3).
    if jq -e 'has("issue")' "$INPUT" >/dev/null; then
        jq 'del(.issue)' "$INPUT" >"$WORK/in.json" && mv "$WORK/in.json" "$INPUT" \
            || die 2 "cannot drop the issue from the brief input"
    fi
    PAUSED=$(jq -r '.paused // empty' "$WORK/unit-facts.json")
    [ -z "$PAUSED" ] || die 10 "pause $PAUSED holds this unit, as pick_facts read it: nothing dispatched; submit dispatched: paused"
    # A milestone whose verdict is owed waits for that verdict, never a new
    # worker (docs/designs/DESIGN-milestone-verdicts.md, Decision 1).
    jq -e '.verdict_owed == true' "$WORK/unit-facts.json" >/dev/null \
        && die 10 "a verdict is owed on this milestone, as pick_facts read it: nothing dispatched until its verdict's roadmap edit is confirmed; submit dispatched: paused"
    # A unit parked on a decision waits for its answer like a pause; one
    # whose scoping landed is sent its execution, never scoped again. The
    # exception is a follow-up row that itself names /scope as the next step
    # (an explore landed and recommended it): entry scope goes through, and
    # confirm() removes the row (clear_follow_up). deliver stays refused.
    AWAITING=$(jq -r '.awaiting // empty' "$WORK/unit-facts.json")
    [ -z "$AWAITING" ] || die 10 "decision $AWAITING parks this unit until it is settled, as pick_facts read it: nothing dispatched; submit dispatched: paused"
    if jq -e '.follow_up != null' "$WORK/unit-facts.json" >/dev/null; then
        FU_ENTRY=$ENTRY # emptied below for a /scope the row names: no case arm matches ""
        [ "$ENTRY" = scope ] && names_scope "$(jq -r '.follow_up.next // ""' "$WORK/unit-facts.json")" && FU_ENTRY=""
        case "$FU_ENTRY" in
            deliver|scope)
                printf '%s: refused: this unit'\''s scoping landed as %s; brief its execution (%s), not /shirabe:%s\n' "$PROG" \
                    "$(jq -r '.follow_up.after' "$WORK/unit-facts.json")" "$(jq -r '.follow_up.next' "$WORK/unit-facts.json")" "$ENTRY" >&2
                exit 1
                ;;
        esac
    fi
fi

# Check the brief before anything else happens: a refused input opens no leg
# and writes nothing. It's rendered for real once the return path is known,
# so the brief shows the same invocation the prompt carries.
bash "$HERE/render-brief.sh" --input "$INPUT" --units "$UNITS_FILE" --stdout >/dev/null
case "$?" in
    0) ;;
    1) exit 1 ;;
    *) die 2 "rendering the brief failed" ;;
esac

# A stranded holding this dispatch continues may still have its leg open: its
# worker stopped answering, so nothing will resolve it, and a result promoted
# on it later must not pass the wait. Its request is closed first, with the
# rationale `superseded`, before the new leg opens (shirabe#2681). open_leg
# finds only this topic's own requests, so the old topic's are closed here.
abandon_stranded_legs() {
    local rp req st view live
    while IFS= read -r rp; do
        rp=$(dc_rp_from_row "$rp")
        case "$rp" in message | '') continue ;; esac
        req=${rp%%:*}
        grep -Eq "$RE_REQ" <<<"$req" || continue
        # A request a live holding (any holding not stranded, but for the one
        # taken over here) also names is
        # that holding's too: closing it would end a leg still answering.
        # No leg is open yet and nobody is launched, so the dispatch is
        # refused; a question carried before this stays carried, and a rerun
        # finds it so.
        live=$(jq -r --arg r "$req" --arg c "$CONTINUES" '[.[] | select(.dispatch_status != "stranded" and .worker != $c)
            | select((.return_path // "" | strings | ltrimstr("leg ") | split(":")[0]) == $r) | .worker // "" | strings] | join(" ")' <<<"$ALL_ROWS") ||
            die 2 "the holdings are not JSON"
        [ -z "$live" ] ||
            die 1 "refused: the stranded leg $rp of unit [$UNIT_IN] is on a request the live holding $live also names; closing it would end that holding's leg"
        view=$("$KOTO" request get "$req" </dev/null) || view=""
        st=$(jq -r '(.request // .) | .request_state // "" | strings' <<<"$view") || st=""
        [ "$st" = open ] || continue
        "$KOTO" request abandon-request "$req" --rationale superseded </dev/null >/dev/null ||
            die 2 "could not close the stranded leg $rp of unit [$UNIT_IN] as superseded"
    done <<EOF
$(jq -r '.[] | .return_path // "" | strings' <<<"$STRANDED")
EOF
}

# The leg, opened once: a resumed run reuses the recorded return path.
if [ -z "$RETURN_PATH" ]; then
    if [ "$HANDOVER" = 1 ]; then
        handover_make
    elif [ "$STRANDED" != '[]' ]; then
        hand_questions || hand_refused "a question its worker left can't move here: $HAND_WHY"
        abandon_stranded_legs
    fi
    [ "$STRANDED" = '[]' ] || hand_keep
    open_leg "$ENTRY" "$(jq -r '.entry_args[0]' "$INPUT")" "left by an interrupted dispatch of $TOPIC"
fi

# The brief, the worker's invocation and the prompt, all from the one builder.
BRIEF=$(bash "$HERE/render-brief.sh" --input "$INPUT" --units "$UNITS_FILE" --workspace-root "$ROOT" --return-path "$RETURN_PATH" --targets-checked)
case "$?" in
    0) ;;
    1) exit 1 ;;
    *) die 2 "rendering the brief failed" ;;
esac
INVOCATION=$(dc_invocation "$INPUT" "$RETURN_PATH") || die 2 "building the invocation failed"
# The fleet this coordinator roots: a worker whose opener takes --fleet= joins
# it (see step 6). The id is this session's fleet_id, minted here when it has
# none; it rides on the invocation only, never on the brief or the row.
case "$ENTRY" in
    scope | deliver | execute | work-on)
        FLEET_OUT=$(KOTO_BIN="$KOTO" bash "$FLEET_ID_SH" get "$SESSION" 2>/dev/null)
        FRC=$?
        if [ "$FRC" -eq 3 ]; then
            FLEET_OUT=$(KOTO_BIN="$KOTO" bash "$FLEET_ID_SH" mint "$SESSION" 2>/dev/null)
            FRC=$?
        fi
        FLEET=$(printf '%s\n' "$FLEET_OUT" | sed -n 's/^fleet_id=//p')
        [ "$FRC" -eq 0 ] && [ -n "$FLEET" ] \
            || die 2 "$SESSION's fleet id can't be read or minted (fleet-id.sh exit $FRC); nothing was written or launched"
        INVOCATION="$INVOCATION --fleet=$FLEET"
        ;;
esac
# The issue this run holds the unit by, for an opener that takes --issue=:
# with held pull requests on, take_milestone opened the unit's held pull
# request and recorded it in coord/held.json, and the worker's take finds
# that pull request by its issue. Without the flag its /scope reads held=off
# and opens a pull request of its own. The unit's issue is pick's, matched to
# the one key of coord/held.json with its number (and its repository, when
# pick's form names one). No match, or the setting off, adds nothing.
case "$ENTRY" in
    scope | deliver)
        if [ -s "$WORK/unit-facts.json" ] \
            && [ "$(bash "$HERE/../../../scripts/held-setting.sh" </dev/null 2>/dev/null)" = held=on ] \
            && "$KOTO" context exists "$SESSION" coord/held.json </dev/null >/dev/null; then
            ctx coord/held.json >"$WORK/held.json" || die 2 "cannot read coord/held.json, the pull requests this run holds units by"
            HELD_ISSUE=$(jq -r --slurpfile f "$WORK/unit-facts.json" '
                ($f[0].issue // "" | tostring) as $i
                | ($i | capture("^(?<r>[^#\\s]*)#?(?<n>[0-9]+)$")? // null) as $m
                | if $m == null then empty else
                    [keys[] | select(endswith("#" + $m.n) and ($m.r == "" or ascii_downcase == (($m.r + "#" + $m.n) | ascii_downcase)))]
                    | if length == 1 then .[0] else empty end
                  end' "$WORK/held.json") || die 2 "coord/held.json is not a map of issues to pull requests"
            [[ $HELD_ISSUE =~ ^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9._-]+#[1-9][0-9]*$ ]] \
                && INVOCATION="$INVOCATION --issue=$HELD_ISSUE"
        fi
        ;;
esac
PROMPT=$(dispatch_prompt "$INVOCATION" "$BRIEF") || die 2 "building the prompt failed"

# Write ahead, unless a resumed run's row is already there.
if [ "$STATUS" != dispatching ]; then
    ROW=$(jq -nc \
        --arg unit "$(jq -r '.unit' "$INPUT")" \
        --arg ep "$ENTRY" \
        --arg mode "$(dc_mode "$INPUT")" \
        --arg phase "$(jq -r '.phase' "$INPUT")" \
        --arg rp "$(dc_rp_to_row "$RETURN_PATH")" \
        --arg topic "$TOPIC" \
        --arg repo "$REPO" \
        --arg today "$TODAY" \
        '{unit: $unit, entry_point: $ep, mode: $mode, phase: $phase, dispatch_status: "dispatching",
          return_path: $rp, worker: $topic, repo: $repo, branch: "", verified_head: "",
          dispatched: $today, pull_request: ""}')
    write_row "$ROW"
fi

# The holding names this dispatch's return path now (or did already, on a
# resumed run): end the topic's earlier legs left open (shirabe#1759).
replace_left_legs

# The worker's lineage: the brief it runs and the skill it's asked to run, so
# niwa can put both on the worker's telemetry. niwa takes --brief and --skill
# from 0.28.0; an older niwa refuses flags it doesn't know, which would fail
# the dispatch, so they're added only when `niwa dispatch --help` lists both,
# and the launch is otherwise exactly what it was. The skill is the entry
# point's own name (the skill column of entry-points.tsv), which niwa requires
# as <plugin>:<name> in lowercase letters, digits and dashes. The help is read
# once per run (probe_help), with the grant's flags.
launch_flags
LINEAGE=()
case "$HELP" in
    *--brief*)
        case "$HELP" in
            *--skill*)
                LINEAGE=(--brief "$BRIEF")
                grep -Eq '^[a-z0-9][a-z0-9-]*$' <<<"$ENTRY" && LINEAGE+=(--skill "shirabe:$ENTRY")
                ;;
        esac
        ;;
esac

# Launch (launch_niwa), asking for niwa's document when it can print one.
help_lists --json && JSON_ARGS=(--json)
hand_in_time
launch_niwa "$PROMPT" "$TOPIC" ${LINEAGE[@]+"${LINEAGE[@]}"}
if [ "$RC" -eq 0 ]; then
    NAME=$LAUNCH_NAME
    if dc_session_matches "$TOPIC" "$NAME"; then
        confirm "$NAME"
    fi
    # Launched, but the name line is missing or unexpected: settle it from
    # the listing like any other unclear outcome.
fi

# The settle reads niwa afresh (find_worker), the rows other holdings' kept
# identities pair with left out, so the row it confirms is this launch's
# worker's and never a sibling's whose topic shares its first 40 characters.
open_step
NAME=$(find_worker)
case "$?" in
    0)
        # A launch niwa reported done has its worker, whatever the row lacks.
        [ "$RC" -eq 0 ] || worker_recorded ||
            die 6 "$(launch_ended) and $TOPIC stays dispatching: $(unsettled "$WORK/listed.json")"
        confirm "$NAME"
        ;;
    4) die 6 "$(launch_ended) and niwa is still making an instance for $TOPIC, which stays dispatching; run this again once it's done" ;;
    3) die 6 "$(launch_ended) and two or more listed sessions pair with $TOPIC (ambiguous); $TOPIC stays dispatching" ;;
    1)
        # The leg is read as a re-run reads it: one bound or resolved shows a
        # worker ran, though niwa failed and lists none. A leg that can't say
        # changes nothing: niwa's failure and its listing agree.
        case "$RETURN_PATH" in
            message) ;;
            *) ! leg_started "$RETURN_PATH" || confirm "" ;;
        esac
        write_row "$(with_status "$ROW" dispatch-failed)"
        case "$RETURN_PATH" in
            message) ;;
            *)
                "$KOTO" request abandon-request "${RETURN_PATH%%:*}" \
                    --rationale "the dispatch of $TOPIC failed" </dev/null >/dev/null ||
                    printf '%s: could not abandon request %s\n' "$PROG" "${RETURN_PATH%%:*}" >&2
                mark_leg "$RETURN_PATH" spent
                ;;
        esac
        if [ "$RC" -ne 0 ] && grep -q "is wider than the dispatcher's grant:" "$WORK/niwa.err"; then
            die 11 "niwa refused $TOPIC's grant as wider than this coordinator's own; report the refusal and don't dispatch it again asking for more"
        fi
        die 4 "$(launch_failed "$TOPIC")"
        ;;
    *)
        die 6 "$(launch_ended) and niwa list can't be read; $TOPIC stays dispatching"
        ;;
esac
